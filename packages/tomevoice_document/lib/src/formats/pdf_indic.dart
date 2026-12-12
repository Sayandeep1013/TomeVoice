import 'pdf.dart' show pdfGapsFromPlatform, pdfLayoutFromPlatform, pdfParagraphMark, pdfRaisedFromPlatform;

/// A Bengali or Hindi PDF's text as it is typed, from the text as it is
/// drawn.
///
/// A PDF keeps the shapes a page is drawn with, not the letters they spell.
/// In these scripts the two part ways twice:
///
/// - **A letter drawn before the one it follows.** ি, ে and ৈ stand to the
///   left of their consonant and are typed after it; the hook of a র্ stands
///   over the consonant it is typed before. A PDF's text has them as drawn:
///   গরিব comes out as গিরব.
/// - **Joined letters nobody named.** Many PDFs (calibre's, for one) say what
///   each plain letter's shape stands for and nothing of the joined ones, and
///   a shape without a meaning has no text: রক্ষা came out as "র া". The font
///   inside such a PDF often still names every shape after what it joins
///   ("u0995_u09CD_u09B7": ক, the joiner, ষ), and PdfText.kt hands those over:
///   a private-use mark in the text for each, and the names by mark
///   ("glyphs").
///
/// [pdf] is the map PdfText.kt gives; the answer is the same map with the
/// text put right and, so that they still agree with it, the lengths in its
/// layout and the places in its raised runs and gaps. A PDF with nothing to
/// mend comes back as it is.
Map<String, Object?> mendIndicPdf(Map<String, Object?> pdf) {
  final text = pdf['text'];
  if (text is! String) return pdf;
  final glyphs = <int, String>{};
  final named = pdf['glyphs'];
  if (named is Map) {
    for (final e in named.entries) {
      final mark = e.key is int ? e.key as int : int.tryParse('${e.key}');
      if (mark != null) glyphs[mark] = indicGlyphText('${e.value}');
    }
  }
  if (glyphs.isEmpty && !_indic.hasMatch(text)) return pdf;

  final drawn = _isDrawn(glyphs.isEmpty ? text : _named(text, glyphs));
  if (glyphs.isEmpty && !drawn) return pdf;
  String mend(String s) {
    final t = glyphs.isEmpty ? s : _named(s, glyphs);
    return (drawn ? indicFromDrawn(t) : t).replaceAll(_reph, _bengaliReph);
  }

  final ff = String.fromCharCode(0x0C);
  final pages = text.split(ff);
  final layout = pdfLayoutFromPlatform(pdf['layout']);
  final raised = pdfRaisedFromPlatform(pdf['raised']);
  final gaps = pdfGapsFromPlatform(pdf['gaps']);
  final outPages = <String>[];
  final outLayout = <List<int>>[...?layout];
  final outRaised = <List<int>>[...?raised];
  final outGaps = <List<int>>[...?gaps];
  for (var p = 0; p < pages.length; p++) {
    // The lines as the layout counts them: the ones with something in them,
    // a paragraph's mark no part of the line it opens.
    final at = p < outLayout.length ? [...outLayout[p]] : null;
    final runs = p < outRaised.length ? [...outRaised[p]] : null;
    final wide = p < outGaps.length ? [...outGaps[p]] : null;
    var line = 0;
    final chunks = <String>[];
    for (final chunk in pages[p].split(pdfParagraphMark)) {
      final lines = <String>[];
      for (final l in chunk.split('\n')) {
        if (l.isEmpty) {
          lines.add(l);
          continue;
        }
        final mended = mend(l);
        lines.add(mended);
        if (mended != l) {
          int moved(int i) {
            if (i <= 0) return i;
            if (i >= l.length) return mended.length;
            final to = mend(l.substring(0, i)).length;
            return to > mended.length ? mended.length : to;
          }

          final n = line * 5 + 4;
          if (at != null && n < at.length && at[n] == l.length) at[n] = mended.length;
          if (runs != null) {
            for (var k = 0; k + 2 < runs.length; k += 3) {
              if (runs[k] != line) continue;
              final start = moved(runs[k + 1]);
              final end = moved(runs[k + 1] + runs[k + 2]);
              runs[k + 1] = start;
              runs[k + 2] = end - start;
            }
          }
          if (wide != null) {
            for (var k = 0; k + 3 < wide.length; k += 4) {
              if (wide[k] == line) wide[k + 1] = moved(wide[k + 1]);
            }
          }
        }
        line++;
      }
      chunks.add(lines.join('\n'));
    }
    outPages.add(chunks.join(pdfParagraphMark));
    if (at != null) outLayout[p] = at;
    if (runs != null) outRaised[p] = runs;
    if (wide != null) outGaps[p] = wide;
  }
  return {
    ...pdf,
    'text': outPages.join(ff),
    if (layout != null) 'layout': outLayout,
    if (raised != null) 'raised': outRaised,
    if (gaps != null) 'gaps': outGaps,
  }..remove('glyphs');
}

/// Whether [mendIndicPdf] may have anything to do for [pdf]: it has letters of
/// these scripts.
bool pdfHasIndic(Map<String, Object?> pdf) {
  final text = pdf['text'];
  return text is String && _indic.hasMatch(text);
}

/// What the shape a font calls [name] stands for: "u09B2_u09CD_u09AA" is ল,
/// the joiner and প (ল্প). Empty when the name does not say.
///
/// Two habits of the Bengali fonts that name shapes this way are read here: a
/// র, ব or য hung below or after a letter is named joiner last
/// ("u09AA_u09F0_u09CD" is প্র; its র is the Assamese one, U+09F0), and the
/// shape called "u09B0_u09CD" is the hook over a letter. A shape with no
/// name of its own comes as its number in the font ("#150@Kalpurush/586"),
/// and is known by [_unnamed] or not at all.
String indicGlyphText(String name) {
  final known = _unnamed[name];
  if (known != null) return known;
  final dot = name.indexOf('.');
  final parts = (dot > 0 ? name.substring(0, dot) : name).split('_');
  final codes = <int>[];
  for (final part in parts) {
    // Which of two forms a letter takes, said with a zero-width joiner: not
    // a letter itself.
    if (part == 'afii61664' || part == 'afii301') continue;
    final m = _unicodeName.firstMatch(part);
    if (m == null) return '';
    final hex = m[1]!;
    for (var i = 0; i < hex.length; i += 4) {
      codes.add(int.parse(hex.substring(i, i + 4), radix: 16));
    }
  }
  if (codes.length == 2 && codes[0] == 0x09B0 && codes[1] == _joiner) return _reph;
  final out = <int>[];
  for (var i = 0; i < codes.length; i++) {
    final c = codes[i];
    final hung = c == 0x09F0 || c == 0x09AC || c == 0x09AF;
    if (hung && out.isNotEmpty && out.last != _joiner && i + 1 < codes.length && codes[i + 1] == _joiner) {
      out
        ..add(_joiner)
        ..add(c == 0x09F0 ? 0x09B0 : c);
      i++;
    } else {
      out.add(c);
    }
  }
  return String.fromCharCodes(out);
}

/// [s] in the order it is typed in, from the order it is drawn in.
String indicFromDrawn(String s) {
  var t = s;
  for (final script in _scripts) {
    if (!script.any.hasMatch(t)) continue;
    // A sign set a little way off from its letter, in a title's large type:
    // the extractor took the gap for a space, and no word begins with one.
    t = t.replaceAll(script.apart, '');
    // The hook of a র্, drawn after the letters it stands over: typed before
    // them. One the PDF spells as plain letters is a hook only where a vowel
    // sign or the word's end follows, which no joined letter is.
    t = t.replaceAllMapped(script.hook, (m) => '${script.ra}${m[1]}${m[2]}');
    t = t.replaceAllMapped(script.before, (m) => '${m[2]}${m[1]}');
  }
  // A vowel drawn on both sides of its letter is one sign when typed.
  return t.replaceAll(_o, '\u{09CB}').replaceAll(_au, '\u{09CC}');
}

/// Whether [text] is in drawn order: words that begin with a sign that can
/// only follow a letter. Typed text has none; drawn, a fifth of all words
/// have one. A few are let be: a primer lists its signs by themselves.
bool _isDrawn(String text) {
  var words = 0;
  var wrong = 0;
  for (final m in _word.allMatches(text)) {
    words++;
    if (_startsBefore.hasMatch(m[0]!)) wrong++;
  }
  return wrong >= 2 && wrong * 50 >= words;
}

String _named(String s, Map<int, String> glyphs) {
  final out = StringBuffer();
  for (final c in s.codeUnits) {
    final t = glyphs[c];
    if (t == null) {
      out.writeCharCode(c);
    } else {
      out.write(t);
    }
  }
  return out.toString();
}

/// The shapes a widely used font has no name for, by their number in it and
/// how many shapes it has (another version of it numbers them otherwise).
/// Kalpurush's: each looked at, and read in a book's words.
const _unnamed = {
  '#150@Kalpurush/586': '\u{09CD}\u{09AF}', // ্য
  '#316@Kalpurush/586': '\u{09AC}\u{09CD}\u{099C}', // ব্জ
  '#320@Kalpurush/586': '\u{09AC}\u{09CD}\u{09A6}', // ব্দ
  '#322@Kalpurush/586': '\u{09AC}\u{09CD}\u{09A7}', // ব্ধ
  '#454@Kalpurush/586': '\u{09CE}', // ৎ
  '#461@Kalpurush/586': '\u{09AC}\u{09CD}', // ব্
  // The joiner seen below the র, not its hook: a zero-width non-joiner
  // keeps it so.
  '#465@Kalpurush/586': '\u{09B0}\u{09CD}\u{200C}', // র্
};

const _joiner = 0x09CD;

/// Stands for the hook of a র্ until it is put before its letters.
const _reph = '\u{E9FF}';
const _bengaliReph = '\u{09B0}\u{09CD}';

final _unicodeName = RegExp(r'^u(?:ni)?((?:[0-9A-Fa-f]{4})+)$');
final _indic = RegExp('[\u{0900}-\u{097F}\u{0980}-\u{09FF}]');
final _word = RegExp('[\u{0900}-\u{0963}\u{0971}-\u{097F}\u{0980}-\u{09E3}\u{09F0}\u{09F1}$_reph]+');
final _startsBefore = RegExp('^[\u{093F}\u{09BF}\u{09C7}\u{09C8}]');
const _o = '\u{09C7}\u{09BE}';
const _au = '\u{09C7}\u{09D7}';

final _scripts = [
  // Bengali and Assamese.
  _Script(
    range: '\u{0980}-\u{09FF}',
    consonants: '\u{0995}-\u{09B9}\u{09CE}\u{09DC}\u{09DD}\u{09DF}\u{09F0}\u{09F1}',
    nukta: '\u{09BC}',
    joiner: '\u{09CD}',
    before: '\u{09BF}\u{09C7}\u{09C8}',
    after: '\u{09BE}\u{09C0}-\u{09C4}\u{09D7}',
    ra: _bengaliReph,
  ),
  // Devanagari: Hindi, Marathi, Nepali.
  _Script(
    range: '\u{0900}-\u{097F}',
    consonants: '\u{0915}-\u{0939}\u{0958}-\u{095F}',
    nukta: '\u{093C}',
    joiner: '\u{094D}',
    before: '\u{093F}',
    after: '\u{093E}\u{0940}-\u{094C}',
    ra: '\u{0930}\u{094D}',
  ),
];

class _Script {
  factory _Script({
    required String range,
    required String consonants,
    required String nukta,
    required String joiner,
    required String before,
    required String after,
    required String ra,
  }) {
    // Letters joined into one shape, or one by itself.
    final cluster = '[$consonants]$nukta?(?:$joiner[$consonants]$nukta?)*';
    return _Script._(
      any: RegExp('[$range]'),
      apart: RegExp('(?<=[$consonants$nukta]) +(?=[$after])'),
      // Its hook named, or spelled out where nothing is joined to it.
      hook: RegExp('($cluster)([$after]?)(?:$_reph|$ra(?![$consonants\u{200C}]))'),
      before: RegExp('([$before])($cluster)'),
      ra: ra,
    );
  }

  const _Script._({
    required this.any,
    required this.apart,
    required this.hook,
    required this.before,
    required this.ra,
  });

  final RegExp any;
  final RegExp apart;
  final RegExp hook;
  final RegExp before;
  final String ra;
}
