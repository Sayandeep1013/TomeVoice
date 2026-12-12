import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

/// What the font of a Bengali PDF made by calibre (Kalpurush) calls the
/// shapes the PDF gives no letters for, by the mark PdfGlyphs.kt puts in the
/// text for each.
const _glyphs = {
  0xEB06: 'u09B0_u09CD',
  0xEB09: 'u0995_u09CD_u09B7',
  0xEB0E: 'u09C7.init',
  0xEB0F: '#150@Kalpurush/586',
  0xEB16: 'u09A8_u09CD_u09A4',
  0xEB1E: 'u09AA_u09F0_u09CD',
  0xEB27: 'u09B8_u09CD_u09A4_u09F0_u09CD',
  0xEB2A: '#320@Kalpurush/586',
  0xEB3C: 'u09B6_u09CD_u09A8',
  0xEB3D: 'u099C_u09CD_u099E',
  0xEB4A: 'u09C8.init',
};

final _ff = String.fromCharCode(0x0C);

/// The platform's map for one page of [lines], placed one under another.
Map<String, Object?> _page(
  List<String> lines, {
  Map<Object, String>? glyphs = _glyphs,
  List<int> raised = const [],
  List<int> gaps = const [],
}) =>
    {
      'text': '$pdfParagraphMark${lines.join('\n')}$_ff',
      'pages': 1,
      'title': null,
      'layout': [
        [
          for (var i = 0; i < lines.length; i++) ...[72, 100 + 20 * i, 400, 120, lines[i].length],
        ],
      ],
      'raised': [raised],
      'gaps': [gaps],
      if (glyphs != null) 'glyphs': glyphs,
    };

String _textOf(Map<String, Object?> pdf) =>
    (pdf['text']! as String).replaceAll(pdfParagraphMark, '').replaceAll(_ff, '');

void main() {
  group("a Bengali PDF's text", () {
    // Lines of Sukumar Ray's stories (he died in 1923) as a calibre PDF of
    // them has them: the shapes as drawn, the joined ones as marks.
    const drawn = [
      'গিরব চাষা, তার নােম মহাজন নািলশ কেরেছ। \u{EB0E}বচারা',
      'চাষার আর র\u{EB09}া নাই। আপিন কত\u{EB06}া িজ\u{EB3D}াসা আর \u{EB1E}\u{EB3C}',
      'হঠাৎ অতিক\u{EB06}েত শে\u{EB2A} \u{EB0E}কৗশলটাই',
      'অে\u{EB27}শে\u{EB27} \u{EB4A}সন\u{EB0F}সামে\u{EB16}',
    ];
    const typed = [
      'গরিব চাষা, তার নামে মহাজন নালিশ করেছে। বেচারা',
      'চাষার আর রক্ষা নাই। আপনি কর্তা জিজ্ঞাসা আর প্রশ্ন',
      'হঠাৎ অতর্কিতে শব্দে কৌশলটাই',
      'অস্ত্রেশস্ত্রে সৈন্যসামন্তে',
    ];

    test('comes as it is typed: signs after their letters, no joined letter lost', () {
      final mended = mendIndicPdf(_page(drawn));
      expect(_textOf(mended).split('\n'), typed);
      expect(mended.containsKey('glyphs'), isFalse);
    });

    test('a sign a title sets a little way off is on its letter again', () {
      final mended = mendIndicPdf(_page([...drawn, 'ব\u{EB0F} ােঙর রাজা', '\u{EB0E}ব\u{EB0F} ামেকেশর']));
      expect(_textOf(mended).split('\n').skip(4), ['ব্যাঙের রাজা', 'ব্যোমকেশের']);
    });

    test('its layout still agrees with it, so its lines keep their places', () {
      final mended = mendIndicPdf(_page(drawn));
      final layout = pdfLayoutFromPlatform(mended['layout'])!.single;
      expect([for (var i = 0; i < typed.length; i++) layout[i * 5 + 4]], [for (final l in typed) l.length]);
      expect([for (var i = 0; i < typed.length; i++) layout[i * 5 + 1]], [100, 120, 140, 160], reason: 'where they sit');
    });

    test("a note's mark and a wide gap stay on the words they were on", () {
      // "কর্তা¹", the mark raised, then a gap before the last word.
      const line = 'আপিন কত\u{EB06}া1 \u{EB1E}\u{EB3C} \u{EB0E}বচারা';
      final mark = line.indexOf('1');
      final word = line.lastIndexOf(' ') + 1;
      final mended = mendIndicPdf(_page(
        [drawn.first, line],
        raised: [1, mark, 1],
        gaps: [1, word, 300, 330],
      ));
      final out = _textOf(mended).split('\n').last;
      expect(out, 'আপনি কর্তা1 প্রশ্ন বেচারা');
      final raised = pdfRaisedFromPlatform(mended['raised'])!.single;
      expect(raised.first, 1);
      expect(out.substring(raised[1], raised[1] + raised[2]), '1');
      final gap = pdfGapsFromPlatform(mended['gaps'])!.single;
      expect(out.substring(gap[1]), 'বেচারা');
      expect(gap.sublist(2), [300, 330]);
    });

    test('names kept as JSON (a dumped extraction) read the same', () {
      final mended = mendIndicPdf(_page(drawn, glyphs: {for (final e in _glyphs.entries) '${e.key}': e.value}));
      expect(_textOf(mended).split('\n'), typed);
    });

    test('is a book of proper words, in Bengali', () {
      final mended = mendIndicPdf(_page(drawn));
      final book = ingestPdfText(
        id: 'ray',
        pages: (mended['text']! as String).split(_ff),
        layout: pdfLayoutFromPlatform(mended['layout']),
        filename: 'ray.pdf',
      );
      expect(book.metadata.language, 'bn');
      final all = [
        for (final s in book.sections)
          for (final b in s.blocks) b.text,
      ].join(' ');
      expect(all, contains('গরিব চাষা, তার নামে মহাজন নালিশ করেছে।'));
      expect(all, contains('রক্ষা নাই।'));
    });

    test('a shape the font says nothing of is left out, as it was before', () {
      final mended = mendIndicPdf(_page(
        [...drawn, 'ক\u{EB7F}খ'],
        glyphs: {..._glyphs, 0xEB7F: '#12@SomeFont/300'},
      ));
      expect(_textOf(mended).split('\n'), [...typed, 'কখ']);
    });
  });

  test('a PDF that spells its joined letters is only put in order', () {
    // As Word writes one: every shape has its letters, in drawn order.
    const drawn = 'িতিন বলেলন, ধমর্ আর কমর্ েকাথায়?';
    final mended = mendIndicPdf(_page([drawn], glyphs: null));
    expect(_textOf(mended), 'তিনি বললেন, ধর্ম আর কর্ম কোথায়?');
  });

  test('a Hindi one too', () {
    const drawn = 'िकताब पढ़ने िदन धमर् की बात िलखी';
    final mended = mendIndicPdf(_page([drawn], glyphs: null));
    expect(_textOf(mended), 'किताब पढ़ने दिन धर्म की बात लिखी');
  });

  test('text in the order it is typed is left alone, to the letter', () {
    for (final line in [
      'গরিব চাষা, তার নামে মহাজন নালিশ করেছে। র্ আর ি দুটি চিহ্ন।',
      'किताब पढ़ने के दिन, धर्म की बात।',
      'The gulls went home along the shingle.',
      'ধর্মের কর্ ধরে টান দিল, কড়্‌কড়্‌ শব্দে।',
    ]) {
      final pdf = _page([line], glyphs: null);
      expect(mendIndicPdf(pdf), same(pdf), reason: line);
    }
    expect(mendIndicPdf(const {'text': null}), const {'text': null});
  });

  group("a font's name for a shape", () {
    test('says the letters it joins', () {
      expect(indicGlyphText('u09B2_u09CD_u09AA'), 'ল্প');
      expect(indicGlyphText('u09B8_u09CD_u09A4_u09C1'), 'স্তু');
      expect(indicGlyphText('u09B6_afii61664_u09C1'), 'শু');
      expect(indicGlyphText('u09C7.init'), 'ে');
      expect(indicGlyphText('uni0915094D0937'), 'क्ष');
    });

    test('a র, ব or য hung on a letter is typed after the joiner', () {
      expect(indicGlyphText('u09AA_u09F0_u09CD'), 'প্র');
      expect(indicGlyphText('u09B8_u09AC_u09CD'), 'স্ব');
      expect(indicGlyphText('u09A8_u09CD_u09A4_u09F0_u09CD'), 'ন্ত্র');
      expect(indicGlyphText('u09AC_u09CD_u09A6'), 'ব্দ', reason: 'the ব itself first');
    });

    test('one that says nothing is nothing', () {
      for (final name in ['', '.notdef', 'glyph12', 'k_ss', '#150@Kalpurush/600', 'u12345']) {
        expect(indicGlyphText(name), '', reason: name);
      }
      expect(indicGlyphText('#150@Kalpurush/586'), '্য');
    });
  });
}
