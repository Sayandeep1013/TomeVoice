// A book's real pages as its reader sets them: their own margins (one set
// for every page, mirrored on facing pages if asked), the cut those make,
// how much faint print is darkened (the Contrast matrix), all kept with the
// book's settings; and the columns a PDF's text is read in, kept with the
// book in the library.

import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/novel_move.dart' show movePrefs;
import 'package:tomevoice_spike/page_crop.dart';
import 'package:tomevoice_spike/pdf_look.dart';
import 'package:tomevoice_spike/prefs.dart';

/// [rgb] (0 to 1 each) through colour matrix [m], as the screen draws it:
/// clamped to what can be shown.
List<double> through(List<double> m, List<double> rgb, {bool clamp = true}) => [
      for (var r = 0; r < 3; r++)
        () {
          final v = m[r * 5] * rgb[0] + m[r * 5 + 1] * rgb[1] + m[r * 5 + 2] * rgb[2] + m[r * 5 + 4] / 255;
          return clamp ? v.clamp(0.0, 1.0) : v;
        }(),
    ];

Matcher rectNear(Rect want) => predicate<Rect?>(
      (r) =>
          r != null &&
          (r.left - want.left).abs() < 1e-9 &&
          (r.top - want.top).abs() < 1e-9 &&
          (r.right - want.right).abs() < 1e-9 &&
          (r.bottom - want.bottom).abs() < 1e-9,
      'the same as $want',
    );

void main() {
  group('your own margins', () {
    const m = OwnMargins(left: 0.1, top: 0.05, right: 0.2, bottom: 0.08);

    test('every page is cut where they say; mirrored, an odd page swaps left and right', () {
      expect(m.partOf(0), rectNear(const Rect.fromLTRB(0.1, 0.05, 0.8, 0.92)));
      expect(m.partOf(1), rectNear(const Rect.fromLTRB(0.1, 0.05, 0.8, 0.92)), reason: 'not mirrored');
      const mirrored = OwnMargins(left: 0.1, top: 0.05, right: 0.2, bottom: 0.08, mirror: true);
      expect(mirrored.partOf(2), rectNear(const Rect.fromLTRB(0.1, 0.05, 0.8, 0.92)));
      expect(mirrored.partOf(3), rectNear(const Rect.fromLTRB(0.2, 0.05, 0.9, 0.92)));
      expect(mirrored.partOf(3).width, closeTo(mirrored.partOf(2).width, 1e-12), reason: 'every page one shape');
    });

    test("set on a mirrored odd page, its left is the book's right", () {
      const mirrored = OwnMargins(left: 0.1, top: 0.05, right: 0.2, bottom: 0.08, mirror: true);
      final set = mirrored.setOn(1, left: 0.3);
      expect(set.right, 0.3);
      expect(set.left, 0.1);
      expect(set.partOf(1).left, closeTo(0.3, 1e-12), reason: 'on the page it was set on, where it was dragged');
      expect(mirrored.setOn(0, left: 0.3).left, 0.3, reason: 'an even page as it is');
      expect(m.setOn(1, left: 0.3).left, 0.3, reason: 'not mirrored: as it is');
    });

    test('no side past two fifths, and a quarter of the page always left either way', () {
      final wide = m.setOn(0, left: 0.9);
      expect(wide.left, OwnMargins.most);
      final both = const OwnMargins(left: 0.4, right: 0.3).setOn(0, right: 0.4);
      expect(both.right, 0.4, reason: 'the side being set is as set');
      expect(both.left + both.right, closeTo(OwnMargins.mostAcross, 1e-12), reason: 'the other gives way');
      final loaded = OwnMargins.fromJson({'l': 0.4, 'r': 0.4, 't': -1, 'b': 'x'});
      expect(loaded.left + loaded.right, closeTo(OwnMargins.mostAcross, 1e-12));
      expect(loaded.left, closeTo(loaded.right, 1e-12), reason: 'neither set just now: both give way');
      expect(loaded.top, 0);
      expect(loaded.bottom, const OwnMargins().bottom, reason: 'a value not known is the usual');
    });

    test('fitted to the print: a little room round it', () {
      final fit = OwnMargins.around(const Rect.fromLTRB(0.12, 0.08, 0.86, 0.9), 0);
      expect(fit.left, closeTo(0.105, 1e-9));
      expect(fit.top, closeTo(0.065, 1e-9));
      expect(fit.right, closeTo(0.125, 1e-9));
      expect(fit.bottom, closeTo(0.085, 1e-9));
      // Found on a mirrored odd page: kept as the book's even page has it.
      final odd = OwnMargins.around(const Rect.fromLTRB(0.12, 0.08, 0.86, 0.9), 1, mirror: true);
      expect(odd.left, closeTo(0.125, 1e-9));
      expect(odd.partOf(1).left, closeTo(0.105, 1e-9));
      // A print to the very edge is cut at nothing, not past it.
      expect(OwnMargins.around(const Rect.fromLTRB(0, 0, 1, 1), 0), const OwnMargins(left: 0, top: 0, right: 0, bottom: 0));
    });

    test('kept as numbers and read back the same', () {
      const mirrored = OwnMargins(left: 0.1, top: 0.05, right: 0.2, bottom: 0.08, mirror: true);
      expect(OwnMargins.fromJson(mirrored.toJson()), mirrored);
      expect(OwnMargins.fromJson(m.toJson()), m);
      expect(OwnMargins.fromJson(null), const OwnMargins());
    });

    test('their cut: every page of the book by its box, its print never looked at', () {
      const letter = 612 / 792;
      const mirrored = OwnMargins(left: 0.1, top: 0.05, right: 0.2, bottom: 0.08, mirror: true);
      final plan = mirrored.planFor(letter);
      expect(plan.fixed, isTrue);
      expect(plan.shownAspect, closeTo(letter * 0.7 / 0.87, 1e-9));
      // A print past the box (a picture to the edges) does not move it, or
      // show the page whole, as TomeVoice's own cut would.
      expect(plan.cropFor(0, const Rect.fromLTRB(0, 0, 1, 1), letter), rectNear(mirrored.partOf(0)));
      expect(plan.cropFor(3, const Rect.fromLTRB(0.05, 0.05, 0.6, 0.6), letter), rectNear(mirrored.partOf(3)));
      expect(plan.cropFor(2, null, letter), rectNear(mirrored.partOf(2)));
      // A page of another shape (a fold-out) still shows whole.
      expect(plan.cropFor(0, null, 1.5), isNull);
      // Not the same as TomeVoice's own cut of the same boxes.
      final found = CropPlan(even: plan.even, odd: plan.odd, aspect: letter);
      expect(found == plan, isFalse);
      expect(found.cropFor(0, const Rect.fromLTRB(0, 0, 1, 1), letter), isNull);
    });
  });

  group("a book's look, kept with the settings", () {
    setUp(ListeningPrefs.reset);

    test('a book not set goes as Crop margins goes; its own choice is its own', () {
      final p = ListeningPrefs();
      expect(p.marginsFor('a'), PageMargins.off, reason: 'off unless chosen');
      p.pdfCrop = true;
      expect(p.marginsFor('a'), PageMargins.auto);
      expect(p.marginsFor(null), PageMargins.auto);
      p.setPdfLook('b', const PdfLook(margins: PageMargins.own, own: OwnMargins(left: 0.2)));
      expect(p.marginsFor('b'), PageMargins.own);
      expect(p.marginsFor('a'), PageMargins.auto);
      expect(p.pdfCrop, isTrue, reason: 'your own margins are for that book only');
    });

    test('Whole or Cut for a book is what the books not set yet start with', () {
      final p = ListeningPrefs();
      p.setPdfLook('a', const PdfLook(margins: PageMargins.auto));
      expect(p.pdfCrop, isTrue);
      expect(p.marginsFor('other'), PageMargins.auto);
      p.setPdfLook('b', const PdfLook(margins: PageMargins.off));
      expect(p.pdfCrop, isFalse);
      expect(p.marginsFor('a'), PageMargins.auto, reason: 'a book set keeps its own');
      // Its contrast changed, its margins not: the default stays.
      p.setPdfLook('a', p.pdfLookOf('a').copyWith(contrast: 0.4));
      expect(p.pdfCrop, isFalse);
    });

    test('kept in prefs.json and read back; a book with nothing of its own is not kept', () {
      final p = ListeningPrefs()
        ..setPdfLook(
            'a',
            const PdfLook(
              margins: PageMargins.own,
              own: OwnMargins(left: 0.12, top: 0.04, right: 0.1, bottom: 0.06, mirror: true),
              contrast: 0.6,
            ))
        ..setPdfLook('b', const PdfLook(contrast: 0.3))
        ..setPdfLook('c', const PdfLook());
      expect(p.pdfLookByBook.keys, ['a', 'b']);
      final back = ListeningPrefs.fromJson(p.toJson());
      expect(back.pdfLookOf('a'), p.pdfLookOf('a'));
      expect(back.pdfLookOf('b'), const PdfLook(contrast: 0.3));
      expect(back.pdfLookOf('c'), const PdfLook());
      // Taken back to nothing, it goes.
      back.setPdfLook('b', back.pdfLookOf('b').copyWith(contrast: 0));
      expect(back.pdfLookByBook.containsKey('b'), isFalse);
      // From before there were looks, and a look that makes no sense.
      expect(ListeningPrefs.fromJson(const {}).pdfLookByBook, isEmpty);
      final odd = ListeningPrefs.fromJson({
        'pdfLookByBook': {
          'x': {'margins': 'sideways', 'contrast': 7},
          'y': 'nonsense',
        },
      });
      expect(odd.pdfLookOf('x'), const PdfLook(contrast: 1));
      expect(odd.pdfLookByBook.containsKey('y'), isFalse);
    });

    test("a book's file replaced, its look goes with it", () {
      final p = ListeningPrefs()..setPdfLook('old', const PdfLook(margins: PageMargins.auto, contrast: 0.5));
      expect(movePrefs(p, 'old', 'new'), isTrue);
      expect(p.pdfLookOf('new'), const PdfLook(margins: PageMargins.auto, contrast: 0.5));
      expect(p.pdfLookByBook.containsKey('old'), isFalse);
    });
  });

  group('Contrast', () {
    test('at nothing, the page as printed', () {
      expect(contrastMatrix(0), identityMatrix);
      expect(contrastMatrix(-1), identityMatrix);
      expect(contrastMatrix(double.nan), identityMatrix);
    });

    test('faint print darker, the paper whiter, black and white as they are', () {
      final m = contrastMatrix(1);
      expect(m, hasLength(20));
      expect(m.sublist(15), [0, 0, 0, 1, 0], reason: 'alpha is left as it is');
      expect(through(m, [1, 1, 1]), [1, 1, 1]);
      expect(through(m, [0, 0, 0]), [0, 0, 0]);
      // A pale page: grey paper and grey print.
      final paper = through(m, [0.8, 0.8, 0.8]);
      final print = through(m, [0.5, 0.5, 0.5]);
      expect(paper.first, closeTo(1, 1e-6), reason: 'paper a fifth down from white is white');
      expect(print.first, lessThan(0.3), reason: 'a middle grey is near black');
      // A yellowed scan's paper goes nearly white with its print.
      final yellowed = through(m, [0.86, 0.82, 0.66]);
      expect(yellowed.reduce((a, b) => a < b ? a : b), greaterThan(0.9));
      // The exact weights: seven tenths greyed, then spread threefold from
      // seven tenths of white.
      expect(m[0], closeTo(3 * (0.7 * 0.2126 + 0.3), 1e-12));
      expect(m[1], closeTo(3 * 0.7 * 0.7152, 1e-12));
      expect(m[4], closeTo(-2 * 0.7 * 255, 1e-9));
    });

    test('stronger, further: the paper whiter and the print darker step by step', () {
      double grey(double s, double v) => through(contrastMatrix(s), [v, v, v], clamp: false).first;
      for (final (weak, strong) in [(0.2, 0.5), (0.5, 0.8), (0.8, 1.0)]) {
        expect(grey(strong, 0.85), greaterThan(grey(weak, 0.85)), reason: 'paper at $weak and $strong');
        expect(grey(strong, 0.4), lessThan(grey(weak, 0.4)), reason: 'print at $weak and $strong');
      }
      // A grey stays a grey: no colour comes into it.
      final g = through(contrastMatrix(0.6), [0.55, 0.55, 0.55], clamp: false);
      expect(g[0], closeTo(g[1], 1e-9));
      expect(g[1], closeTo(g[2], 1e-9));
    });

    test('made clearer and drawn dark in one filter: the same as one after the other', () {
      const night = <double>[
        0.72, 0, 0, 0, 0, //
        0, 0.72, 0, 0, 0,
        0, 0, 0.72, 0, 0,
        0, 0, 0, 1, 0,
      ];
      final clearer = contrastMatrix(0.7);
      expect(combinedMatrix(identityMatrix, clearer), clearer);
      expect(combinedMatrix(clearer, identityMatrix), clearer);
      final both = combinedMatrix(night, clearer);
      for (final c in [
        [0.9, 0.85, 0.7],
        [0.3, 0.3, 0.35],
        [0.6, 0.2, 0.1],
      ]) {
        final once = through(both, c, clamp: false);
        final twice = through(night, through(clearer, c, clamp: false), clamp: false);
        for (var i = 0; i < 3; i++) {
          expect(once[i], closeTo(twice[i], 1e-9));
        }
      }
    });
  });

  group('columns, kept with the book', () {
    LibraryEntry pdf({PdfColumns columns = PdfColumns.auto, int parser = pdfParserVersion}) => LibraryEntry(
          id: 'p',
          title: 'A Paper',
          authors: const [],
          source: SourceKind.pdf,
          wordCount: 1000,
          sourcePath: '/books/p/source.pdf',
          addedAt: DateTime(2026, 1, 1),
          pdfParser: parser,
          pdfColumns: columns,
        );

    test('kept in the index, and read back; one from before is Auto', () {
      final two = pdf(columns: PdfColumns.two);
      expect(two.toJson()['columns'], 'two');
      expect(LibraryEntry.fromJson(two.toJson()).pdfColumns, PdfColumns.two);
      expect(pdf().toJson().containsKey('columns'), isFalse);
      expect(LibraryEntry.fromJson(pdf().toJson()).pdfColumns, PdfColumns.auto);
    });

    test('made again (imported again, its file replaced), it keeps them, and is read in them when it opens', () {
      final made = pdf().organisedAs(pdf(columns: PdfColumns.one));
      expect(made.pdfColumns, PdfColumns.one);
      expect(made.pdfParser, 0, reason: 'read in Auto just now: read again in its own when it opens');
      final same = pdf().organisedAs(pdf());
      expect(same.pdfParser, pdfParserVersion, reason: 'read as it should be already');
    });
  });
}
