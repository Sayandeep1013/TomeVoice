import 'stardict.dart';

// An entry's fields as text to lay out: plain meanings as they are, the
// markup kinds (HTML, Pango, XDXF) read for their bold, italics, examples
// and line breaks, and everything else in them (colours, links, pictures,
// scripts) let go. Plain values, so the sheet styles them as the app does.

/// A piece of an entry's text and how it is set.
class DictRun {
  const DictRun(this.text, {this.bold = false, this.italic = false, this.quiet = false});

  final String text;
  final bool bold;
  final bool italic;

  /// Said less loudly: phonetics, abbreviations, notes.
  final bool quiet;

  bool sameLook(DictRun o) => o.bold == bold && o.italic == italic && o.quiet == quiet;

  @override
  String toString() => '${bold ? '*' : ''}${italic ? '_' : ''}${quiet ? '~' : ''}$text';
}

/// [fields] laid out: phonetics first as [quiet] runs in slashes, then the
/// meanings, a blank line between fields. Lines and spaces tidied.
List<DictRun> entryRuns(List<DictField> fields) {
  final out = <DictRun>[];
  void gap() {
    if (out.isNotEmpty) out.add(const DictRun('\n\n'));
  }

  for (final f in fields) {
    switch (f.type) {
      case 't' || 'y':
        final t = f.text.trim();
        if (t.isEmpty) continue;
        gap();
        out.add(DictRun('/$t/', quiet: true));
      case 'm' || 'l' || 'n':
        final t = _tidy(f.text);
        if (t.isEmpty) continue;
        gap();
        out.add(DictRun(t));
      case 'h':
        final runs = markupRuns(f.text, html: true);
        if (runs.isEmpty) continue;
        gap();
        out.addAll(runs);
      case 'g' || 'x' || 'k':
        final runs = markupRuns(f.text, html: false, xdxf: f.type == 'x');
        if (runs.isEmpty) continue;
        gap();
        out.addAll(runs);
      case 'w':
        final t = _tidy(_wiki(f.text));
        if (t.isEmpty) continue;
        gap();
        out.add(DictRun(t));
      default:
        // 'r' (a list of resource files) and kinds not known: not shown.
        continue;
    }
  }
  return _join(out);
}

/// The plain text of [fields], for a word's meaning kept in Vocabulary or
/// read aloud.
String entryPlainText(List<DictField> fields) => entryRuns(fields).map((r) => r.text).join();

/// MediaWiki's marks gone: '''bold''', ''italic'', [[link|word]].
String _wiki(String s) => s
    .replaceAll(RegExp("'{2,}"), '')
    .replaceAllMapped(RegExp(r'\[\[(?:[^\]|]*\|)?([^\]]*)\]\]'), (m) => m[1]!)
    .replaceAll(RegExp(r'\{\{[^}]*\}\}'), '');

String _tidy(String s) => s
    .replaceAll('\r\n', '\n')
    .replaceAll(RegExp(r'[ \t]+\n'), '\n')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

const _skipWhole = {'script', 'style', 'head', 'title', 'rref', 'iref', 'audio', 'video', 'object'};
const _boldTags = {'b', 'strong', 'kref', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'big', 'dt'};
const _italicTags = {'i', 'em', 'ex', 'cite', 'var', 'abr', 'abbr', 'dfn'};
const _quietTags = {'abr', 'abbr', 'co', 'small', 'sub', 'sup', 'gr'};
final _spanBold = RegExp(r"""weight\s*[=:]\s*["']?(bold|[6-9]00)""");
final _spanItalic = RegExp(r"""style\s*[=:]\s*["']?italic""");
const _breakBefore = {'p', 'div', 'li', 'blockquote', 'dd', 'dt', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'ol', 'ul', 'table', 'def'};

/// Markup ([html]: HTML; else Pango's, or [xdxf]) as runs. Newlines in the
/// text break lines in Pango and XDXF, as StarDict shows them; in HTML only
/// its tags do.
List<DictRun> markupRuns(String text, {required bool html, bool xdxf = false}) {
  final out = <DictRun>[];
  var bold = 0, italic = 0, quiet = 0, skip = 0;
  String? skipping;
  final listNumbers = <int?>[];
  // Each open tag and what it changed, so its end undoes just that (a
  // Pango <span weight="bold"> ends in a bare </span>).
  final open = <({String name, int bold, int italic, int quiet})>[];
  void begin(String name, {int b = 0, int i = 0, int q = 0}) {
    bold += b;
    italic += i;
    quiet += q;
    open.add((name: name, bold: b, italic: i, quiet: q));
  }

  void end(String name) {
    final at = open.lastIndexWhere((t) => t.name == name);
    // An end with no start is let be.
    if (at < 0) return;
    final t = open.removeAt(at);
    bold -= t.bold;
    italic -= t.italic;
    quiet -= t.quiet;
  }

  void put(String s) {
    if (s.isEmpty) return;
    out.add(DictRun(s, bold: bold > 0, italic: italic > 0, quiet: quiet > 0));
  }

  for (final m in RegExp(r'<!--.*?-->|<[^>]*>|[^<]+|<', dotAll: true).allMatches(text)) {
    final token = m[0]!;
    if (token.startsWith('<!--')) continue;
    if (token.length > 1 && token.startsWith('<')) {
      final tag = RegExp(r'^<\s*(/?)\s*([A-Za-z][\w:-]*)').firstMatch(token);
      if (tag == null) continue;
      final closing = tag[1] == '/';
      final name = tag[2]!.toLowerCase();
      final selfClosing = token.endsWith('/>');
      if (skipping != null) {
        if (name == skipping) {
          if (closing) {
            if (--skip == 0) skipping = null;
          } else if (!selfClosing) {
            skip++;
          }
        }
        continue;
      }
      // XDXF repeats the headword in <k>: shown above the entry already.
      if (!closing && !selfClosing && (_skipWhole.contains(name) || (xdxf && name == 'k'))) {
        skipping = name;
        skip = 1;
        continue;
      }
      if (name == 'br' || (html && name == 'tr' && closing)) {
        put('\n');
        continue;
      }
      if (html && (name == 'td' || name == 'th') && closing) {
        put('  ');
        continue;
      }
      // XDXF's transcription, as phonetics are shown.
      if (xdxf && name == 'tr') {
        if (closing) {
          put(']');
          end(name);
        } else if (!selfClosing) {
          begin(name, q: 1);
          put('[');
        }
        continue;
      }
      if (name == 'ol' || name == 'ul') {
        if (closing) {
          if (listNumbers.isNotEmpty) listNumbers.removeLast();
        } else {
          listNumbers.add(name == 'ol' ? 0 : null);
        }
      }
      // A list item's end breaks no line: the next one's start does.
      if (_breakBefore.contains(name) && !(name == 'li' && closing)) put('\n');
      if (name == 'li' && !closing) {
        final n = listNumbers.isEmpty ? null : listNumbers.last;
        if (n != null) {
          listNumbers[listNumbers.length - 1] = n + 1;
          put('${n + 1}. ');
        } else {
          put('• ');
        }
      }
      if (selfClosing) continue;
      if (closing) {
        end(name);
        continue;
      }
      // Pango's <span weight="bold" style="italic">, and HTML's
      // style="font-weight: bold; font-style: italic".
      final span = name == 'span' || name == 'font';
      final b = _boldTags.contains(name) || (span && _spanBold.hasMatch(token));
      final i = _italicTags.contains(name) || (span && _spanItalic.hasMatch(token));
      begin(name, b: b ? 1 : 0, i: i ? 1 : 0, q: _quietTags.contains(name) ? 1 : 0);
      continue;
    }
    if (skipping != null) continue;
    var s = decodeEntities(token);
    s = html ? s.replaceAll(RegExp(r'\s+'), ' ') : s.replaceAll('\r\n', '\n').replaceAll(RegExp(r'[ \t]+'), ' ');
    put(s);
  }
  return _join(out);
}

/// Runs set alike joined, and the lines tidied: no space at a line's ends,
/// at most one blank line, none at the start or end.
List<DictRun> _join(List<DictRun> runs) {
  final joined = <DictRun>[];
  for (final r in runs) {
    if (joined.isNotEmpty && joined.last.sameLook(r)) {
      joined[joined.length - 1] = DictRun(joined.last.text + r.text, bold: r.bold, italic: r.italic, quiet: r.quiet);
    } else {
      joined.add(r);
    }
  }
  // Tidied across runs: the whole text's lines, each run cut back to its share.
  final whole = joined.map((r) => r.text).join();
  final keep = List<bool>.filled(whole.length, true);
  // Spaces before and after a newline.
  for (final m in RegExp(r'[ \t]+(?=\n)|(?<=\n)[ \t]+').allMatches(whole)) {
    for (var i = m.start; i < m.end; i++) {
      keep[i] = false;
    }
  }
  // Three or more newlines (spaces between them already gone): two.
  for (final m in RegExp(r'\n(?:[ \t]*\n){2,}').allMatches(whole)) {
    var newlines = 0;
    for (var i = m.start; i < m.end; i++) {
      if (whole[i] == '\n' && ++newlines <= 2) continue;
      keep[i] = false;
    }
  }
  // None at the start or the end.
  for (var i = 0; i < whole.length && (whole[i].trim().isEmpty); i++) {
    keep[i] = false;
  }
  for (var i = whole.length - 1; i >= 0 && (whole[i].trim().isEmpty); i--) {
    keep[i] = false;
  }
  final out = <DictRun>[];
  var at = 0;
  for (final r in joined) {
    final b = StringBuffer();
    for (var i = 0; i < r.text.length; i++) {
      if (keep[at + i]) b.write(r.text[i]);
    }
    at += r.text.length;
    final t = b.toString();
    if (t.isNotEmpty) out.add(DictRun(t, bold: r.bold, italic: r.italic, quiet: r.quiet));
  }
  return out;
}

final _named = <String, String>{
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': String.fromCharCode(0x00A0),
  'ndash': String.fromCharCode(0x2013),
  'mdash': String.fromCharCode(0x2014),
  'hellip': String.fromCharCode(0x2026),
  'lsquo': String.fromCharCode(0x2018),
  'rsquo': String.fromCharCode(0x2019),
  'ldquo': String.fromCharCode(0x201C),
  'rdquo': String.fromCharCode(0x201D),
  'middot': String.fromCharCode(0x00B7),
  'bull': String.fromCharCode(0x2022),
  'copy': String.fromCharCode(0x00A9),
  'reg': String.fromCharCode(0x00AE),
  'deg': String.fromCharCode(0x00B0),
  'laquo': String.fromCharCode(0x00AB),
  'raquo': String.fromCharCode(0x00BB),
  'times': String.fromCharCode(0x00D7),
  'shy': '',
};

/// HTML's character references in [s] as the characters.
String decodeEntities(String s) {
  if (!s.contains('&')) return s;
  return s.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|[A-Za-z]+);'), (m) {
    final e = m[1]!;
    if (e.startsWith('#')) {
      final code = e[1] == 'x' || e[1] == 'X' ? int.tryParse(e.substring(2), radix: 16) : int.tryParse(e.substring(1));
      if (code == null || code <= 0 || code > 0x10FFFF) return m[0]!;
      return String.fromCharCode(code);
    }
    return _named[e.toLowerCase()] ?? m[0]!;
  });
}
