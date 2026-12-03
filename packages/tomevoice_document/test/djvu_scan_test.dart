// A DjVu with no text layer, drawn for OCR: its pages' black-and-white
// layer (JB2, lib/src/formats/jb2.dart) and its greyscale or colour picture
// (IW44, iw44.dart), and the PDF of pictures they are made into for the
// app's OCR (bitonal_pdf.dart). The real page is a public-domain scan (see
// test/fixtures/README.md); the rest is made here, by the encoder in
// djvu_fixture.dart.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tomevoice_document/src/formats/iw44.dart';
import 'package:tomevoice_document/src/formats/jb2.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'djvu_fixture.dart';

Uint8List _fixture(String name) => File('test/fixtures/$name').readAsBytesSync();

/// The chunks of a one-page DjVu (FORM:DJVU), by id, in order.
List<({String id, Uint8List data})> _chunks(Uint8List b) {
  final out = <({String id, Uint8List data})>[];
  var pos = 16;
  while (pos + 8 <= b.length) {
    final id = String.fromCharCodes(b, pos, pos + 4);
    final size = (b[pos + 4] << 24) | (b[pos + 5] << 16) | (b[pos + 6] << 8) | b[pos + 7];
    out.add((id: id, data: Uint8List.sublistView(b, pos + 8, pos + 8 + size)));
    pos += 8 + size + (size & 1);
  }
  return out;
}

/// The scanned page with only the chunks [keep] says.
Uint8List _scanWith(bool Function(String id) keep) => djvuFile(form('DJVU', [
      for (final c in _chunks(_fixture('game-of-comedy-p8-scan.djvu')))
        if (keep(c.id)) chunk(c.id, c.data),
    ]));

int _black(Uint8List packed) {
  var n = 0;
  for (final b in packed) {
    for (var v = b; v != 0; v &= v - 1) {
      n++;
    }
  }
  return n;
}

bool _isBlack(BitonalPage p, int x, int y) => p.bits[y * ((p.width + 7) >> 3) + (x >> 3)] & (0x80 >> (x & 7)) != 0;

final _o = Glyph([
  '.####.',
  '##..##',
  '##..##',
  '##..##',
  '.####.',
]);

final _l = Glyph([
  '##',
  '##',
  '##',
  '##',
  '##',
  '##',
]);

final _bar = Glyph([
  '#########',
  '#########',
]);

/// [_o] with a tail: a "Q", coded as a change to it.
final _q = Glyph([
  '.####..',
  '##..##.',
  '##..##.',
  '##.###.',
  '.######',
]);

/// A page [width] by [height] drawn by placing [marks] (glyph, left,
/// bottom), as the decoder must draw it: rows from the top.
Set<(int, int)> _expected(int height, List<(Glyph, int, int)> marks) => {
      for (final (g, left, bottom) in marks)
        for (var y = 0; y < g.height; y++)
          for (var x = 0; x < g.width; x++)
            if (g.at(x, y) == 1) (left + x, height - 1 - (bottom + y)),
    };

Set<(int, int)> _drawn(BitonalPage p) => {
      for (var y = 0; y < p.height; y++)
        for (var x = 0; x < p.width; x++)
          if (_isBlack(p, x, y)) (x, y),
    };

void main() {
  group('a real scanned page', () {
    final bytes = _fixture('game-of-comedy-p8-scan.djvu');

    test('its black-and-white layer is drawn, the ink where its text layer has its lines', () {
      final watch = Stopwatch()..start();
      final page = DjvuPictures(bytes).draw(0);
      final ms = watch.elapsedMilliseconds;
      // A 500 dpi scan is kept at its size.
      expect((page.width, page.height, page.dpi, page.rotate), (2105, 3547, 500.0, 0));
      expect(_black(page.bits), 535005);
      // Every line the text layer has (its place in points, from the top)
      // holds ink, and almost all the ink is in a line: the shapes are put
      // where the page has them.
      final lines = readDjvuText(bytes).layout.single;
      expect(lines.length ~/ 5, greaterThan(40));
      const scale = 500 / 72;
      final inLine = List.generate(page.height, (_) => <(int, int)>[]);
      for (var i = 0; i + 4 < lines.length; i += 5) {
        final left = (lines[i] * scale).round() - 12;
        final right = ((lines[i] + lines[i + 2]) * scale).round() + 12;
        final foot = (lines[i + 1] * scale).round() + 20;
        final top = foot - (lines[i + 3] / 10 * 1.2 * scale).round() - 40;
        var ink = 0;
        for (var y = top < 0 ? 0 : top; y <= foot && y < page.height; y++) {
          inLine[y].add((left, right));
          for (var x = left; x <= right; x++) {
            if (_isBlack(page, x, y)) ink++;
          }
        }
        expect(ink, greaterThan(100), reason: 'line ${i ~/ 5}');
      }
      var inside = 0;
      for (var y = 0; y < page.height; y++) {
        for (var x = 0; x < page.width; x++) {
          if (_isBlack(page, x, y) && inLine[y].any((r) => x >= r.$1 && x <= r.$2)) inside++;
        }
      }
      expect(inside / _black(page.bits), greaterThan(0.97));
      // Off the UI thread on the phone, but quick even here.
      printOnFailure('drawn in $ms ms');
      expect(ms, lessThan(10000));
    });

    test('a page past 540 dpi is drawn at half its size or less', () {
      final page = DjvuPictures(bytes).draw(0, maxDpi: 300);
      expect((page.width, page.height, page.dpi), (1053, 1774, 250.0));
      final ink = _black(page.bits);
      expect(ink, greaterThan(535005 ~/ 6));
      expect(ink, lessThan(535005 ~/ 3));
    });

    test('its greyscale and colour layer (IW44) decodes: the paper behind the print', () {
      final picture = Iw44Picture();
      for (final c in _chunks(bytes)) {
        if (c.id == 'BG44') picture.add(c.data);
      }
      expect((picture.width, picture.height), (702, 1183));
      final grey = picture.grey();
      // Paper: light, all of it, with the gutter's shadow at the right.
      final mean = grey.fold<int>(0, (n, v) => n + v) / grey.length;
      expect(mean, closeTo(165.70, 0.01));
      int column(int x) => [for (var y = 0; y < 1183; y++) grey[y * 702 + x]].reduce((a, b) => a + b) ~/ 1183;
      expect(column(350), greaterThan(150));
      expect(column(700), lessThan(column(350) - 20));
    });

    test('a page kept as a photograph alone (IW44, no JB2) is drawn from it', () {
      final photo = _scanWith((id) => id == 'INFO' || id == 'BG44');
      final pictures = DjvuPictures(photo);
      expect(pictures.drawable, 1);
      final page = pictures.draw(0);
      expect((page.width, page.height), (702, 1183));
      expect(page.dpi, closeTo(500 * 702 / 2105, 0.01));
      // Past maxDpi it is drawn smaller from the start, not drawn whole and
      // then shrunk.
      final half = pictures.draw(0, maxDpi: 100);
      expect((half.width, half.height), (351, 592));
      expect(half.dpi, closeTo(500 * 702 / 2105 / 2, 0.01));
    });

    test('drawn at half or a quarter, an IW44 picture is the whole one made smaller', () {
      Iw44Picture picture() {
        final p = Iw44Picture();
        for (final c in _chunks(bytes)) {
          if (c.id == 'BG44') p.add(c.data);
        }
        return p;
      }

      final whole = picture().grey();
      for (final f in [2, 4]) {
        final small = picture().grey(factor: f);
        final w = (702 + f - 1) ~/ f, h = (1183 + f - 1) ~/ f;
        expect(small.length, w * h);
        // Each pixel near the mean of the square it stands for.
        var off = 0;
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            var sum = 0, n = 0;
            for (var dy = 0; dy < f && y * f + dy < 1183; dy++) {
              for (var dx = 0; dx < f && x * f + dx < 702; dx++) {
                sum += whole[(y * f + dy) * 702 + x * f + dx];
                n++;
              }
            }
            off += (small[y * w + x] - sum ~/ n).abs();
          }
        }
        expect(off / (w * h), lessThan(4), reason: 'factor $f');
      }
      final drawn = picture()..grey();
      expect(() => drawn.add(Uint8List(10)), throwsStateError);
    });
  });

  group('a DjVu with no text layer', () {
    test('of scanned pages is refused as one to draw and read with OCR', () {
      final scan = _scanWith((id) => id != 'TXTz');
      expect(
        () => parseDjvu(scan, id: 'x'),
        throwsA(isA<DjvuScanException>().having((e) => e.pages, 'pages', 1)),
      );
      expect(() => ingestBytes(scan, filename: 'scan.djvu'), throwsA(isA<DjvuScanException>()));
    });

    test('with no pictures to draw is refused as pictures only, not offered', () {
      final empty = _scanWith((id) => id == 'INFO');
      expect(
        () => parseDjvu(empty, id: 'x'),
        throwsA(isA<UnsupportedDocumentException>()
            .having((e) => e, 'kind', isNot(isA<DjvuScanException>()))
            .having((e) => e.message, 'message', contains('pictures only'))),
      );
    });

    test('with its text layer, it is read by it, as before', () {
      expect(parseDjvu(_fixture('game-of-comedy-p8-scan.djvu'), id: 'x').isEmpty, isFalse);
    });
  });

  group('JB2 made here', () {
    test('every kind of record: new shapes, copies, refinements, specks, comments, a reset', () {
      final w = Jb2Writer(width: 60, height: 40)..start();
      w.comment('made in a test');
      w.newMark(_o, left: 2, bottom: 30); // library 0
      w.newMark(_l, left: 10, bottom: 29); // library 1
      w.copy(0, 14, 30);
      w.newMark(_bar, left: 22, bottom: 31, imageOnly: true);
      w.newMark(_l, libraryOnly: true); // library 2
      w.reset();
      w.copy(2, 2, 18); // a new line
      w.refine(0, _q, left: 6, bottom: 18); // library 3
      w.copy(3, 15, 18);
      w.refine(1, _l, left: 24, bottom: 19, imageOnly: true);
      w.nonMark(_bar, 40, 2);
      final data = w.finish();

      final image = decodeJb2Image(data);
      expect((image.width, image.height, image.marks), (60, 40, 9));
      final page = (width: 60, height: 40, dpi: 300.0, rotate: 0, bits: image.render());
      expect(
        _drawn(page),
        _expected(40, [
          (_o, 2, 30),
          (_l, 10, 29),
          (_o, 14, 30),
          (_bar, 22, 31),
          (_l, 2, 18),
          (_q, 6, 18),
          (_q, 15, 18),
          (_l, 24, 19),
          (_bar, 40, 2),
        ]),
      );
    });

    test('a book whose pages share a shape dictionary (Djbz, by INCL)', () {
      final dict = Jb2Writer(width: 0, height: 0)..start();
      dict.newMark(_o, libraryOnly: true);
      dict.newMark(_l, libraryOnly: true);
      dict.refine(0, _q, libraryOnly: true);
      final shared = dict.finish();
      expect(decodeJb2Dictionary(shared).map((s) => (s.width, s.height)), [(6, 5), (2, 6), (7, 5)]);

      Uint8List page(List<(int, int, int)> copies) {
        final w = Jb2Writer(width: 50, height: 20, inherited: [_o, _l, _q])..start();
        for (final (shape, left, bottom) in copies) {
          w.copy(shape, left, bottom);
        }
        w.newMark(_bar, left: 30, bottom: 2);
        return w.finish();
      }

      final book = bundle([
        (id: 'dict.iff', type: 0, title: null, form: form('DJVI', [chunk('Djbz', shared)])),
        (
          id: 'p1.djvu',
          type: 1,
          title: null,
          form: form('DJVU', [
            info(width: 50, height: 20),
            chunk('INCL', ascii.encode('dict.iff')),
            chunk('Sjbz', page([(0, 2, 10), (1, 10, 9)])),
          ]),
        ),
        (
          id: 'p2.djvu',
          type: 1,
          title: null,
          form: form('DJVU', [
            info(width: 50, height: 20),
            chunk('INCL', ascii.encode('dict.iff')),
            chunk('Sjbz', page([(2, 3, 10), (2, 12, 10)])),
          ]),
        ),
      ]);
      // No text: offered for OCR, both pages drawn from the one dictionary.
      expect(() => parseDjvu(book, id: 'x'), throwsA(isA<DjvuScanException>().having((e) => e.pages, 'pages', 2)));
      final pictures = DjvuPictures(book);
      expect(pictures.pageCount, 2);
      expect(_drawn(pictures.draw(0)), _expected(20, [(_o, 2, 10), (_l, 10, 9), (_bar, 30, 2)]));
      expect(_drawn(pictures.draw(1)), _expected(20, [(_q, 3, 10), (_q, 12, 10), (_bar, 30, 2)]));
    });

    test('a damaged page among good ones is left white, and the pages after it are drawn', () {
      Uint8List good(int left) => (Jb2Writer(width: 50, height: 20)..start()..newMark(_o, left: left, bottom: 5)).finish();
      final noise = [for (var i = 0; i < 300; i++) (i * 151 + 7) & 0xFF];
      Part page(String id, List<int> sjbz) => (
            id: id,
            type: 1,
            title: null,
            form: form('DJVU', [info(width: 50, height: 20), chunk('Sjbz', sjbz)]),
          );
      final book = bundle([page('p1.djvu', good(3)), page('p2.djvu', noise), page('p3.djvu', good(20))]);
      final pictures = DjvuPictures(book);
      expect(() => pictures.draw(1), throwsA(anything));
      final drawn = [for (var i = 0; i < 3; i++) pictures.drawOrBlank(i)];
      expect(_drawn(drawn[0]), _expected(20, [(_o, 3, 5)]));
      expect(_drawn(drawn[1]), isEmpty);
      expect((drawn[1].width, drawn[1].height), (50, 20));
      expect(_drawn(drawn[2]), _expected(20, [(_o, 20, 5)]));
    });

    test('damaged data is a FormatException, not a hang or a crash', () {
      final w = Jb2Writer(width: 60, height: 40)..start();
      w.newMark(_o, left: 2, bottom: 30);
      final data = w.finish();
      expect(() => decodeJb2Image(Uint8List.sublistView(data, 0, 3)), throwsFormatException);
      // A page that needs a dictionary it is not given.
      final needs = (Jb2Writer(width: 10, height: 10, inherited: [_o])..start()).finish();
      expect(() => decodeJb2Image(needs), throwsFormatException);
      // Random bytes.
      final noise = Uint8List.fromList([for (var i = 0; i < 400; i++) (i * 73 + 41) & 0xFF]);
      expect(() => decodeJb2Image(noise), throwsFormatException);
    });
  });

  group('a PDF of pictures', () {
    Uint8List write(List<BitonalPage> pages, {List<PdfBookmark> outline = const [], String? title}) {
      final out = BytesBuilder();
      final pdf = BitonalPdfWriter(out.add, deflate: (d) => Uint8List.fromList(zlib.encode(d)));
      pages.forEach(pdf.addPage);
      pdf.finish(title: title, outline: outline);
      return out.takeBytes();
    }

    test('each page its picture, at its resolution, in a file whose table of objects is right', () {
      final drawn = DjvuPictures(_fixture('game-of-comedy-p8-scan.djvu')).draw(0);
      final turned = (width: 16, height: 8, dpi: 72.0, rotate: 90, bits: Uint8List(16));
      final bytes = write(
        [drawn, turned],
        title: 'A Game of Comedy',
        outline: const [
          (title: 'Scene', page: 0, level: 0),
          (title: 'Enter Fromont', page: 1, level: 1),
        ],
      );
      final text = latin1.decode(bytes);
      expect(text, startsWith('%PDF-1.4\n'));
      expect(text, endsWith('%%EOF\n'));
      expect(text, contains('/Type /Pages /Kids [4 0 R 7 0 R] /Count 2'));
      // 2105 by 3547 pixels at 500 to the inch, in points.
      expect(text, contains('/MediaBox [0 0 303.12 510.77]'));
      expect(text, contains('/MediaBox [0 0 16 8] /Rotate 90'));
      expect(text, contains('/Outlines'));
      expect(text, contains('/Count -1'));
      // Each object where the table says it is.
      final xref = int.parse(RegExp(r'startxref\n(\d+)').firstMatch(text)!.group(1)!);
      final rows = text.substring(xref).split('\n');
      final count = int.parse(rows[1].split(' ')[1]);
      for (var n = 1; n < count; n++) {
        final at = int.parse(rows[2 + n].substring(0, 10));
        expect(text.substring(at), startsWith('$n 0 obj'), reason: 'object $n');
      }
      // The picture is the page's, black as 0 (PDF's grey).
      final start = text.indexOf('/Width 2105 /Height 3547');
      final stream = text.indexOf('stream\n', start) + 7;
      final length = int.parse(RegExp(r'/Length (\d+)').firstMatch(text.substring(start))!.group(1)!);
      final inverted = zlib.decode(bytes.sublist(stream, stream + length));
      expect(inverted.length, drawn.bits.length);
      for (var i = 0; i < inverted.length; i += 997) {
        expect(inverted[i], ~drawn.bits[i] & 0xFF);
      }
      // The same pages make the same file.
      expect(write([drawn, turned], title: 'A Game of Comedy'), write([drawn, turned], title: 'A Game of Comedy'));
    });
  });
}
