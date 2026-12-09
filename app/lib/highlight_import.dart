import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'library_store.dart';
import 'marks.dart';

/// Highlights and notes brought from another reading app (Kindle's
/// My Clippings.txt, KOReader's notes beside each book), kept as quotes in
/// the book they were made in, at the sentence they were made at.
///
/// A highlight carries only its words and its book's title (and author), so
/// each is put in the library's book of that title, at the place in its
/// text where those words are. One whose book is not in the library, or
/// whose words its text does not have (another edition), is counted and
/// left out; nothing is guessed.

/// One highlight (or a note on its own) as another app kept it.
class ForeignHighlight {
  const ForeignHighlight({
    required this.title,
    required this.text,
    this.author = '',
    this.note,
    this.added,
    this.location = '',
    this.chapter = '',
    this.otherTitle = '',
  });

  final String title;

  /// The title another way, tried when [title] finds no book: the file's
  /// own words when [title] is them cleaned up ("Highlights from Dune":
  /// "Dune"), or them cleaned when cleaning could break a real title
  /// ("Notes from Underground" is [title], "Underground" this).
  final String otherTitle;
  final String author;

  /// The words highlighted; empty for a note made without one.
  final String text;
  final String? note;
  final DateTime? added;

  /// Where the app placed it ("Location 170-172", a page): to tie a note to
  /// its highlight.
  final String location;

  /// The chapter the app said it is in, when it said one.
  final String chapter;

  ForeignHighlight withNote(String? note) => ForeignHighlight(
      title: title,
      author: author,
      text: text,
      note: note,
      added: added,
      location: location,
      chapter: chapter,
      otherTitle: otherTitle);
}

// ---------------------------------------------------------------------------
// Kindle: My Clippings.txt

/// The entries of a Kindle's `documents/My Clippings.txt`: a title line
/// ("The Hobbit (J. R. R. Tolkien)"), a line saying what it is and where
/// ("- Your Highlight on page 12 | Location 170-172 | Added on …", in the
/// Kindle's language), a blank line, the words, and a line of ten "=".
///
/// Notes are joined to the highlight they were made on (the Kindle keeps
/// them apart, at the highlight's last location); bookmarks are left out,
/// and a highlight kept twice (made again, longer) only once, its longest.
List<ForeignHighlight> parseKindleClippings(String raw) {
  final text = raw.replaceFirst(String.fromCharCode(0xFEFF), '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final highlights = <ForeignHighlight>[];
  final notes = <({String title, String location, String text})>[];
  for (final block in text.split(RegExp(r'^==========\s*$', multiLine: true))) {
    final lines = block.split('\n').map((l) => l.trim()).toList();
    while (lines.isNotEmpty && lines.first.isEmpty) {
      lines.removeAt(0);
    }
    if (lines.length < 2) continue;
    final head = lines[0];
    final info = lines[1];
    if (!info.startsWith('-')) continue;
    final body = lines.skip(2).join('\n').trim();
    final (title, author) = _titleAndAuthor(head);
    final kind = _clippingKind(info);
    final location = _location(info);
    if (kind == _Clip.bookmark || title.isEmpty) continue;
    if (kind == _Clip.note) {
      if (body.isNotEmpty) notes.add((title: title, location: location, text: body));
      continue;
    }
    if (body.isEmpty) continue;
    highlights.add(ForeignHighlight(title: title, author: author, text: body, location: location, added: _added(info)));
  }
  // A highlight made again over the same place: the longest.
  final kept = <ForeignHighlight>[];
  for (final h in highlights) {
    final i = kept.indexWhere((k) => k.title == h.title && (k.text.contains(h.text) || h.text.contains(k.text)));
    if (i < 0) {
      kept.add(h);
    } else if (h.text.length > kept[i].text.length) {
      kept[i] = h;
    }
  }
  // A note is kept at its highlight's last location ("Location 172").
  for (final n in notes) {
    final i = kept.indexWhere((k) => k.title == n.title && _endOf(k.location) == _endOf(n.location) && _endOf(n.location).isNotEmpty);
    if (i >= 0) {
      kept[i] = kept[i].withNote([if (kept[i].note != null) kept[i].note!, n.text].join('\n'));
    } else {
      kept.add(ForeignHighlight(title: n.title, text: '', note: n.text, location: n.location));
    }
  }
  return kept;
}

enum _Clip { highlight, note, bookmark }

/// What the info line says the entry is. The Kindle writes it in its own
/// language: the common words for a note and a bookmark in each, a
/// highlight otherwise.
_Clip _clippingKind(String info) {
  final first = info.split('|').first.toLowerCase();
  const note = ['note', 'notiz', 'nota', 'remarque', 'notitie', 'заметка', 'メモ', '笔记', '筆記', 'anteckning'];
  const bookmark = ['bookmark', 'lesezeichen', 'marcador', 'signet', 'segnalibro', 'bladwijzer', 'закладка', 'ブックマーク', '书签', '書籤', 'bokmärke', 'marque-page'];
  if (bookmark.any(first.contains)) return _Clip.bookmark;
  if (note.any(first.contains)) return _Clip.note;
  return _Clip.highlight;
}

/// Where the entry is: the last field before the date with numbers in it
/// ("Location 170-172" after "page 12", or "page 12" alone).
String _location(String info) {
  final parts = info.split('|');
  final before = parts.length > 1 ? parts.sublist(0, parts.length - 1) : parts;
  for (final p in before.reversed) {
    final m = RegExp(r'\d+(?:\s*-\s*\d+)?').firstMatch(p);
    if (m != null) return m.group(0)!.replaceAll(' ', '');
  }
  return '';
}

/// The last location of [location] ("170-172": "172").
String _endOf(String location) => location.split('-').last;

DateTime? _added(String info) {
  final last = info.split('|').last;
  final m = RegExp(r'(\d{1,2}) (\w+) (\d{4})|(\w+) (\d{1,2}), (\d{4})').firstMatch(last);
  if (m == null) return null;
  const months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
  final day = int.tryParse(m.group(1) ?? m.group(5) ?? '');
  final month = months.indexOf((m.group(2) ?? m.group(4) ?? '').toLowerCase().padRight(3).substring(0, 3)) + 1;
  final year = int.tryParse(m.group(3) ?? m.group(6) ?? '');
  if (day == null || year == null || month == 0) return null;
  return DateTime(year, month, day);
}

/// "The Hobbit (J. R. R. Tolkien)": the title, and the author in the last
/// brackets ("Tolkien, J. R. R." turned round).
(String, String) _titleAndAuthor(String head) {
  final m = RegExp(r'^(.*)\(([^()]*)\)\s*$').firstMatch(head);
  if (m == null) return (head.trim(), '');
  var author = m.group(2)!.trim();
  final comma = RegExp(r'^([^,;]+),\s*([^,;]+)$').firstMatch(author);
  if (comma != null) author = '${comma.group(2)} ${comma.group(1)}';
  return (m.group(1)!.trim(), author);
}

// ---------------------------------------------------------------------------
// KOReader: book.sdr/metadata.<ext>.lua

/// The highlights and notes in a KOReader sidecar (`metadata.epub.lua`
/// beside the book, in its `.sdr` folder): its `annotations` (each with
/// `text`, `note`, `chapter`, `datetime`; one without `pos0` is a bookmark,
/// left out), or the older `highlight` and `bookmarks` lists, with the
/// book's title and authors from `doc_props`. [fileName] names the book
/// when the sidecar does not.
List<ForeignHighlight> parseKoreaderSidecar(String lua, {String fileName = ''}) {
  final table = LuaTable.parse(lua);
  if (table is! Map) return const [];
  final props = table['doc_props'] is Map ? table['doc_props'] as Map : const {};
  var title = '${props['title'] ?? ''}'.trim();
  final author = '${props['authors'] ?? ''}'.split('\n').first.trim();
  if (title.isEmpty) title = _titleFromSidecar(fileName);
  final out = <ForeignHighlight>[];
  void add(Map a) {
    final text = '${a['text'] ?? ''}'.trim();
    final note = '${a['note'] ?? ''}'.trim();
    if (text.isEmpty && note.isEmpty) return;
    out.add(ForeignHighlight(
      title: title,
      author: author,
      text: text,
      note: note.isEmpty ? null : note,
      added: DateTime.tryParse('${a['datetime'] ?? ''}'.replaceFirst(' ', 'T')),
      location: '${a['pageno'] ?? a['page'] ?? ''}',
    ));
  }

  final annotations = table['annotations'];
  if (annotations is Map || annotations is List) {
    for (final a in _items(annotations)) {
      // A bookmark: a place, no words.
      if (a['pos0'] == null && a['drawer'] == null) continue;
      add(a);
    }
    return out;
  }
  // Before 2024: highlights by page, and bookmarks carrying the notes.
  final notes = <String, String>{};
  for (final b in _items(table['bookmarks'])) {
    final n = '${b['text'] ?? ''}';
    final said = '${b['notes'] ?? ''}'.trim();
    if (b['highlighted'] == true && n.trim().isNotEmpty && n.trim() != said) notes[said] = n.trim();
  }
  final pages = table['highlight'];
  for (final page in _items(pages)) {
    for (final h in _items(page)) {
      final text = '${h['text'] ?? ''}'.trim();
      add({...h, 'note': notes[text]});
    }
  }
  return out;
}

Iterable<Map> _items(Object? t) sync* {
  if (t is List) {
    for (final v in t) {
      if (v is Map) yield v;
    }
  } else if (t is Map) {
    final keys = t.keys.toList()..sort((a, b) => a is num && b is num ? a.compareTo(b) : '$a'.compareTo('$b'));
    for (final k in keys) {
      if (t[k] is Map) yield t[k] as Map;
    }
  }
}

/// "metadata.epub.lua" in "Dune.sdr": "Dune".
String _titleFromSidecar(String path) {
  final parts = path.replaceAll('\\', '/').split('/');
  for (final p in parts.reversed) {
    if (p.endsWith('.sdr')) return p.substring(0, p.length - 4);
  }
  return '';
}

/// The Lua a KOReader sidecar is: `return { ... }`, a table of strings,
/// numbers, booleans and tables, keyed by `["name"]`, `[1]` or a bare name.
/// Read into Maps, Lists (a table of 1..n only), Strings, nums and bools.
class LuaTable {
  LuaTable._(this._s);

  final String _s;
  int _i = 0;

  static Object? parse(String source) {
    final p = LuaTable._(source);
    p._space();
    if (p._s.startsWith('return', p._i)) p._i += 6;
    p._space();
    try {
      return p._value();
    } on FormatException {
      return null;
    }
  }

  void _space() {
    while (_i < _s.length) {
      final c = _s[_i];
      if (c == ' ' || c == '\n' || c == '\r' || c == '\t') {
        _i++;
      } else if (_s.startsWith('--', _i)) {
        final end = _s.indexOf('\n', _i);
        _i = end < 0 ? _s.length : end;
      } else {
        break;
      }
    }
  }

  Object? _value() {
    _space();
    if (_i >= _s.length) throw const FormatException('end');
    final c = _s[_i];
    if (c == '{') return _table();
    if (c == '"' || c == "'") return _string();
    if (_s.startsWith('[[', _i) || _s.startsWith('[=', _i)) return _longString();
    if (_s.startsWith('true', _i)) {
      _i += 4;
      return true;
    }
    if (_s.startsWith('false', _i)) {
      _i += 5;
      return false;
    }
    if (_s.startsWith('nil', _i)) {
      _i += 3;
      return null;
    }
    final m = RegExp(r'-?(0x[0-9a-fA-F]+|\d+\.?\d*(?:[eE][-+]?\d+)?)').matchAsPrefix(_s, _i);
    if (m == null) throw FormatException('value at $_i');
    _i = m.end;
    final n = m.group(0)!;
    if (n.contains('0x')) {
      final v = int.parse(n.replaceFirst('-', '').substring(2), radix: 16);
      return n.startsWith('-') ? -v : v;
    }
    return num.parse(n);
  }

  Object _table() {
    _i++; // {
    final map = <Object, Object?>{};
    var next = 1;
    while (true) {
      _space();
      if (_i >= _s.length) throw const FormatException('table');
      if (_s[_i] == '}') {
        _i++;
        break;
      }
      Object key;
      if (_s[_i] == '[' && !_s.startsWith('[[', _i) && !_s.startsWith('[=', _i)) {
        _i++;
        key = _value() ?? 'nil';
        _space();
        if (_i >= _s.length || _s[_i] != ']') throw FormatException('] at $_i');
        _i++;
        _space();
        if (_i >= _s.length || _s[_i] != '=') throw FormatException('= at $_i');
        _i++;
      } else {
        final name = RegExp(r'[A-Za-z_][A-Za-z0-9_]*\s*=(?!=)').matchAsPrefix(_s, _i);
        if (name != null) {
          key = name.group(0)!.split('=').first.trim();
          _i = name.end;
        } else {
          key = next++;
        }
      }
      map[key is double && key == key.roundToDouble() ? key.toInt() : key] = _value();
      _space();
      if (_i < _s.length && (_s[_i] == ',' || _s[_i] == ';')) _i++;
    }
    // 1..n and nothing else: a list.
    final n = map.length;
    if (n > 0 && List.generate(n, (i) => i + 1).every(map.containsKey)) {
      return [for (var i = 1; i <= n; i++) map[i]];
    }
    return map;
  }

  String _string() {
    final quote = _s[_i++];
    final b = StringBuffer();
    while (_i < _s.length) {
      final c = _s[_i++];
      if (c == quote) return b.toString();
      if (c != r'\') {
        b.write(c);
        continue;
      }
      if (_i >= _s.length) break;
      final e = _s[_i++];
      switch (e) {
        case 'n':
          b.write('\n');
        case 't':
          b.write('\t');
        case 'r':
          b.write('\r');
        case '\n':
          b.write('\n');
        case 'a' || 'b' || 'f' || 'v':
          break;
        default:
          final digits = RegExp(r'\d{1,3}').matchAsPrefix(_s, _i - 1);
          if (digits != null) {
            // \ddd: a byte; KOReader writes UTF-8 as itself, so these are
            // only control characters.
            b.writeCharCode(int.parse(digits.group(0)!));
            _i = digits.end;
          } else {
            b.write(e);
          }
      }
    }
    throw const FormatException('string');
  }

  String _longString() {
    final open = RegExp(r'\[(=*)\[').matchAsPrefix(_s, _i)!;
    final close = ']${open.group(1)}]';
    final end = _s.indexOf(close, open.end);
    if (end < 0) throw const FormatException('long string');
    var text = _s.substring(open.end, end);
    if (text.startsWith('\n')) text = text.substring(1);
    _i = end + close.length;
    return text;
  }
}

// ---------------------------------------------------------------------------
// Kobo: .kobo/KoboReader.sqlite on the e-reader
//
// The query follows calibre's Kobo driver and export-kobo: Bookmark rows
// (a highlight has Text; a note has an Annotation too; a dog-ear has
// neither) joined to their book's row in content by VolumeID, which gives
// its Title and Attribution (author). A sideloaded book's VolumeID is its
// file ("file:///mnt/onboard/.../Dune.epub"), named after it when its
// row has no title. Columns differ between firmwares (Hidden, Type), so
// those are asked about first.

/// The highlights and notes in a Kobo's database, read only.
List<ForeignHighlight> readKoboDatabase(String path) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    final cols = {for (final r in db.select('PRAGMA table_info(Bookmark)')) '${r['name']}'};
    if (!cols.contains('VolumeID') || !cols.contains('Text')) return const [];
    final hidden = cols.contains('Hidden') ? "AND (b.Hidden IS NULL OR b.Hidden IN ('false', 0))" : '';
    final dogears = cols.contains('Type') ? "AND (b.Type IS NULL OR b.Type != 'dogear')" : '';
    final note = cols.contains('Annotation') ? 'b.Annotation' : 'NULL';
    final created = cols.contains('DateCreated') ? 'b.DateCreated' : 'NULL';
    final order = cols.contains('ChapterProgress') ? 'b.VolumeID, b.ContentID, b.ChapterProgress' : 'b.VolumeID';
    final rows = db.select(
      'SELECT b.VolumeID AS volume, b.Text AS text, $note AS note, $created AS created, '
      'book.Title AS title, book.Attribution AS author '
      'FROM Bookmark b LEFT JOIN content book ON book.ContentID = b.VolumeID '
      "WHERE ((b.Text IS NOT NULL AND b.Text != '') OR ($note IS NOT NULL AND $note != '')) $hidden $dogears "
      'ORDER BY $order',
    );
    String? text(Object? v) {
      final s = v is String ? v.trim() : '';
      return s.isEmpty ? null : s;
    }

    return [
      for (final r in rows)
        ForeignHighlight(
          title: text(r['title']) ?? _koboFileTitle('${r['volume']}'),
          author: (text(r['author']) ?? '').split(',').first.trim(),
          text: text(r['text']) ?? '',
          note: text(r['note']),
          added: DateTime.tryParse('${r['created'] ?? ''}'),
        ),
    ];
  } finally {
    db.close();
  }
}

/// "file:///mnt/onboard/Herbert/Dune - Frank Herbert.epub": "Dune".
String _koboFileTitle(String volume) {
  final name = Uri.decodeComponent(volume.split('/').last);
  final dot = name.lastIndexOf('.');
  final bare = dot > 0 ? name.substring(0, dot) : name;
  return bare.split(' - ').first.trim();
}

// ---------------------------------------------------------------------------
// Libby: Reading Journey, Export Reading Data, Data (JSON)
//
// {"readingJourney": {"title": {"text": ...}, "author": ...},
//  "highlights": [{"quote", "note"?, "chapter", "percent", "timestamp"}]}
// as Libby writes it. Its title may be a plain string; a highlight may be a
// note alone.

List<ForeignHighlight> parseLibbyJourney(String raw) {
  final Object? j;
  try {
    j = jsonDecode(raw.replaceFirst(String.fromCharCode(0xFEFF), ''));
  } on FormatException {
    return const [];
  }
  if (j is! Map) return const [];
  final journey = j['readingJourney'] is Map ? j['readingJourney'] as Map : const {};
  final t = journey['title'];
  final title = (t is Map ? '${t['text'] ?? ''}' : '${t ?? ''}').trim();
  final author = '${journey['author'] ?? ''}'.trim();
  final list = j['highlights'];
  if (list is! List || title.isEmpty) return const [];
  return [
    for (final h in list)
      if (h is Map && ('${h['quote'] ?? ''}'.trim().isNotEmpty || '${h['note'] ?? ''}'.trim().isNotEmpty))
        ForeignHighlight(
          title: title,
          author: author,
          text: '${h['quote'] ?? ''}'.trim(),
          note: '${h['note'] ?? ''}'.trim().isEmpty ? null : '${h['note']}'.trim(),
          added: h['timestamp'] is num ? DateTime.fromMillisecondsSinceEpoch((h['timestamp'] as num).toInt()) : null,
        ),
  ];
}

// ---------------------------------------------------------------------------
// Google Play Books: the book's Doc in Drive's "Play Books Notes" folder,
// downloaded (File, Download) as Word (.docx) or Markdown (.md).
//
// The Doc: a table at its head, the cover and then the title in italics
// with the author and publisher; then every highlight twice (by colour,
// then by chapter), each in a table cell of its own: the words highlighted
// in italics, the note, the date ("April 27, 2021") and the page as a link.
// Its headings are in the reader's language, so nothing goes by them: the
// cells are read, the first with italics and no date is the title, and a
// highlight met twice is kept once.

/// A table cell of the Doc: its runs of text, each italic or not.
typedef _Cell = List<({String text, bool italic})>;

List<ForeignHighlight> parsePlayBooksNotes(List<int> bytes, {String fileName = ''}) {
  final zipped = bytes.length > 2 && bytes[0] == 0x50 && bytes[1] == 0x4B;
  final cells = zipped ? _docxCells(bytes) : _markdownCells(utf8.decode(bytes, allowMalformed: true));
  return _playBooksFrom(cells, fileName: fileName);
}

/// A date as the Doc writes one, in English or another language's order.
final _docDate = RegExp(r'(\p{L}+\.? \d{1,2}, \d{4}|\d{1,2}\.? \p{L}+\.? \d{4}|\d{4}[-/.]\d{1,2}[-/.]\d{1,2})', unicode: true);

List<ForeignHighlight> _playBooksFrom(List<_Cell> cells, {required String fileName}) {
  String join(Iterable<String> parts) => parts.join(' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  var title = '', author = '';
  final found = <({String text, String? note})>[];
  final seen = <String>{};
  for (final cell in cells) {
    final italic = join(cell.where((r) => r.italic).map((r) => r.text));
    final plain = join(cell.where((r) => !r.italic).map((r) => r.text));
    final date = _docDate.allMatches(plain).lastOrNull;
    if (date == null) {
      // The head: the title in italics, then its author.
      if (title.isEmpty && italic.isNotEmpty) {
        title = italic;
        author = plain.split(' ').take(2).join(' ');
      }
      continue;
    }
    // A bookmark: a place, no words.
    if (italic.isEmpty) continue;
    // The note is what is left before the date; the page comes after it.
    final note = plain.substring(0, date.start).trim();
    if (!seen.add(normaliseForMatch(italic))) continue;
    found.add((text: italic, note: note.isEmpty ? null : note));
  }
  // Without a title cell, the file's name ("Notes from Dune").
  if (title.isEmpty) {
    title = fileName
        .replaceAll(RegExp(r'\.(docx|md)$', caseSensitive: false), '')
        .replaceFirst(RegExp(r'^Notes from ', caseSensitive: false), '')
        .trim();
  }
  return [for (final h in found) ForeignHighlight(title: title, author: author, text: h.text, note: h.note)];
}

/// The cells of a .docx's tables, each run marked italic or not (w:i in its
/// run's properties), a hyperlink's runs included.
List<_Cell> _docxCells(List<int> bytes) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(bytes);
  } on Object {
    return const [];
  }
  final doc = zip.findFile('word/document.xml');
  if (doc == null) return const [];
  final xml = utf8.decode(doc.content, allowMalformed: true);
  final cells = <_Cell>[];
  for (final tc in RegExp(r'<w:tc>([\s\S]*?)</w:tc>').allMatches(xml)) {
    final runs = <({String text, bool italic})>[];
    for (final p in RegExp(r'<w:p[ >][\s\S]*?</w:p>').allMatches(tc.group(1)!)) {
      for (final r in RegExp(r'<w:r[ >]([\s\S]*?)</w:r>').allMatches(p.group(0)!)) {
        final body = r.group(1)!;
        final italic = RegExp(r'<w:i(?: w:val="(?:true|1|on)")?\s*/>').hasMatch(body);
        final text = [for (final t in RegExp(r'<w:t(?: [^>]*)?>([\s\S]*?)</w:t>').allMatches(body)) _unxml(t.group(1)!)].join();
        if (text.isNotEmpty) runs.add((text: text, italic: italic));
      }
      runs.add((text: ' ', italic: false));
    }
    cells.add(runs);
  }
  return cells;
}

String _unxml(String s) =>
    s.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&apos;', "'").replaceAll('&amp;', '&');

/// The cells of a Markdown download's tables ("| ... |" rows), the
/// *italic* parts marked; pictures, links' addresses and escapes left out.
List<_Cell> _markdownCells(String md) {
  final cells = <_Cell>[];
  for (final line in md.split('\n')) {
    final l = line.trim();
    if (!l.startsWith('|') || RegExp(r'^\|[\s:|-]+\|?$').hasMatch(l)) continue;
    final inner = l.substring(1, l.endsWith('|') && l.length > 1 ? l.length - 1 : l.length);
    for (var cell in inner.split(RegExp(r'(?<!\\)\|'))) {
      cell = cell
          .replaceAll(RegExp(r'!\[[^\]]*\]\[[^\]]*\]|!\[[^\]]*\]\([^)]*\)'), '')
          .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m.group(1)!)
          .replaceAllMapped(RegExp(r'\\([\\`*_{}\[\]()#+\-.!$|~])'), (m) => m.group(1)!);
      if (cell.trim().isEmpty) continue;
      final runs = <({String text, bool italic})>[];
      var at = 0;
      for (final m in RegExp(r'\*([^*]+)\*').allMatches(cell)) {
        if (m.start > at) runs.add((text: cell.substring(at, m.start), italic: false));
        runs.add((text: m.group(1)!, italic: true));
        at = m.end;
      }
      if (at < cell.length) runs.add((text: cell.substring(at), italic: false));
      cells.add(runs);
    }
  }
  return cells;
}

// ---------------------------------------------------------------------------
// Files whose layout is not published: Libby's Spreadsheet export, kobo.com's
// Export annotations as text or Markdown, and lists like them (Readwise's
// CSV, one's own). Nothing here goes by a column's order or a line's place:
// what each part is comes from what it plainly says, and what cannot be
// told is taken as highlighted words.

/// A file of highlights that cannot be read, with why, said plainly.
class HighlightFileException implements Exception {
  const HighlightFileException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Text from a file's bytes: UTF-8 (a BOM or none, bad bytes let through),
/// or UTF-16 when a BOM says so (Excel's "Unicode text").
String decodeHighlightFile(List<int> bytes) {
  if (bytes.length >= 2 && (bytes[0] == 0xFF && bytes[1] == 0xFE || bytes[0] == 0xFE && bytes[1] == 0xFF)) {
    final little = bytes[0] == 0xFF;
    final units = <int>[
      for (var i = 2; i + 1 < bytes.length; i += 2) little ? bytes[i] | bytes[i + 1] << 8 : bytes[i] << 8 | bytes[i + 1],
    ];
    return String.fromCharCodes(units);
  }
  return utf8.decode(bytes, allowMalformed: true).replaceFirst(String.fromCharCode(0xFEFF), '');
}

/// The rows of a CSV file. Fields are split at [separator], or at whichever
/// of , ; and tab one of its first lines has most of; a "quoted" field keeps
/// its separators, line breaks and doubled quotes. A BOM, Excel's "sep=;"
/// line and empty rows are left out.
List<List<String>> parseCsv(String raw, {String? separator}) {
  var s = raw.replaceFirst(String.fromCharCode(0xFEFF), '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final sepLine = RegExp(r'^sep=(.)\n', caseSensitive: false).firstMatch(s);
  if (sepLine != null) {
    separator ??= sepLine.group(1);
    s = s.substring(sepLine.end);
  }
  final sep = separator ?? _csvSeparator(s);
  final rows = <List<String>>[];
  var row = <String>[];
  final field = StringBuffer();
  var quoted = false;
  void endField() {
    row.add(field.toString());
    field.clear();
  }

  void endRow() {
    endField();
    if (row.any((f) => f.trim().isNotEmpty)) rows.add(row);
    row = <String>[];
  }

  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (quoted) {
      if (c != '"') {
        field.write(c);
      } else if (i + 1 < s.length && s[i + 1] == '"') {
        field.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && field.toString().trim().isEmpty) {
      // Spaces before an opening quote are not part of the field.
      field.clear();
      quoted = true;
    } else if (c == sep) {
      endField();
    } else if (c == '\n') {
      endRow();
    } else {
      field.write(c);
    }
  }
  if (field.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}

/// The separator a CSV uses: of , ; and tab, the one that parts the most of
/// its first ten lines into as many fields each (a header and its rows),
/// then the one it has most of. Commas inside a tab-separated row, or a
/// title line above the header, do not outvote it.
String _csvSeparator(String s) {
  const seps = [',', ';', '\t'];
  final perLine = <Map<String, int>>[];
  var counts = {for (final k in seps) k: 0};
  var quoted = false;
  for (var i = 0; i < s.length && perLine.length < 10; i++) {
    final c = s[i];
    if (c == '"') {
      quoted = !quoted;
    } else if (!quoted && c == '\n') {
      perLine.add(counts);
      counts = {for (final k in seps) k: 0};
    } else if (!quoted && counts.containsKey(c)) {
      counts[c] = counts[c]! + 1;
    }
  }
  if (perLine.length < 10) perLine.add(counts);
  var best = ',';
  var bestSame = 0, bestTotal = 0;
  for (final sep in seps) {
    final lines = <int, int>{};
    var total = 0;
    for (final line in perLine) {
      final n = line[sep]!;
      total += n;
      if (n > 0) lines[n] = (lines[n] ?? 0) + 1;
    }
    final same = lines.values.fold(0, (a, b) => a > b ? a : b);
    if (same > bestSame || same == bestSame && total > bestTotal) {
      (best, bestSame, bestTotal) = (sep, same, total);
    }
  }
  return best;
}

enum _Col { text, note, chapter, location, date, colour, title, author }

/// Header names each column goes by, made plain (lower case, words only).
const _headerNames = <_Col, List<String>>{
  _Col.text: [
    'highlight', 'highlights', 'highlight text', 'highlighted text', 'quote', 'quotation', 'text', 'passage',
    'excerpt', 'selection', 'selected text', 'clipping', 'content',
  ],
  _Col.note: [
    'note', 'notes', 'annotation', 'annotations', 'comment', 'comments', 'my note', 'my notes', 'your note',
    'note text',
  ],
  _Col.chapter: ['chapter', 'chapter title', 'chapter name', 'section', 'part'],
  _Col.location: ['location', 'position', 'page', 'page number', 'pages', 'percent', 'percentage', 'progress', 'loc'],
  _Col.date: [
    'date', 'created', 'created at', 'created on', 'creation date', 'date created', 'timestamp', 'time', 'datetime',
    'highlighted at', 'highlighted on', 'date highlighted', 'highlighted', 'added', 'added on', 'date added',
  ],
  _Col.colour: ['color', 'colour', 'highlight color', 'highlight colour', 'style'],
  _Col.title: ['title', 'book', 'book title', 'book name', 'title of book'],
  _Col.author: ['author', 'authors', 'book author', 'book authors', 'by', 'writer'],
};

/// Words a header has when it is not named exactly ("Date of highlight",
/// "Highlight Colour"), tried for each column in this order, the columns
/// left over last going to the words highlighted.
const _headerWords = <_Col, Set<String>>{
  _Col.date: {'date', 'timestamp', 'created', 'datetime', 'time'},
  _Col.colour: {'color', 'colour'},
  _Col.note: {'note', 'notes', 'annotation', 'annotations', 'comment', 'comments'},
  _Col.chapter: {'chapter'},
  _Col.title: {'title'},
  _Col.author: {'author', 'authors'},
  _Col.location: {'location', 'page', 'position', 'percent', 'progress'},
  _Col.text: {'highlight', 'highlights', 'highlighted', 'quote', 'passage', 'excerpt', 'text', 'clipping', 'selection'},
};

String _plainHeader(String h) => h.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

/// Which column of [header] each thing is in: by its name first, then by a
/// word in it. A header with "id", "url", "type" or "tags" in it is none.
Map<_Col, int> _columns(List<String> header) {
  final names = header.map(_plainHeader).toList();
  final found = <_Col, int>{};
  for (final MapEntry(key: col, value: known) in _headerNames.entries) {
    for (final name in known) {
      final i = names.indexOf(name);
      if (i >= 0 && !found.containsValue(i)) {
        found[col] = i;
        break;
      }
    }
  }
  for (final MapEntry(key: col, value: words) in _headerWords.entries) {
    if (found.containsKey(col)) continue;
    for (final (i, name) in names.indexed) {
      final has = name.split(' ').toSet();
      if (found.containsValue(i) || has.intersection(const {'id', 'url', 'type', 'tags', 'tag'}).isNotEmpty) continue;
      if (has.intersection(words).isNotEmpty) {
        found[col] = i;
        break;
      }
    }
  }
  return found;
}

/// The highlights in a CSV: Libby's Spreadsheet export (one book's), or a
/// sheet of many books' with a title column (Readwise's: Highlight, Title,
/// Author, URL, Note, Location, Date). Each column is found by its header's
/// name; a row with neither words nor a note is left out. Lines above the
/// header ("Title,Dune" or the title alone) can name the book; [fileName]
/// names it when nothing else does.
///
/// Throws [HighlightFileException] naming the headers when none of them is
/// a column of highlighted words.
List<ForeignHighlight> parseHighlightsCsv(String raw, {String fileName = ''}) {
  final rows = parseCsv(raw);
  if (rows.isEmpty) return const [];
  var at = -1;
  Map<_Col, int> cols = const {};
  for (var i = 0; i < rows.length && i < 10; i++) {
    final c = _columns(rows[i]);
    if (c.containsKey(_Col.text)) {
      (at, cols) = (i, c);
      break;
    }
  }
  if (at < 0) {
    final header = rows.firstWhere((r) => r.length > 1, orElse: () => rows.first);
    final names = [for (final h in header) if (h.trim().isNotEmpty) h.trim()];
    throw HighlightFileException(
      'No column of highlighted words in that file. Its columns: ${names.take(12).join(', ')}'
      '${names.length > 12 ? '…' : ''}. One should be named Highlight, Quote or Text.',
    );
  }
  // Above the header: the book's title and author, labelled or alone.
  var title = '', author = '', other = '';
  for (final r in rows.take(at)) {
    final cells = [for (final c in r) if (c.trim().isNotEmpty) c.trim()];
    if (cells.isEmpty) continue;
    final label = RegExp(r'^([^:]{1,20}):\s*(.+)$').firstMatch(cells.first);
    final (key, value) = cells.length > 1
        ? (_plainHeader(cells[0]), cells[1])
        : label != null
            ? (_plainHeader(label.group(1)!), label.group(2)!.trim())
            : ('', cells.first);
    if (_headerNames[_Col.author]!.contains(key)) {
      author = value;
    } else if (_headerNames[_Col.title]!.contains(key) || key.isEmpty && title.isEmpty) {
      (title, author, other) = _headLine(value, author);
    } else if (key.isEmpty && author.isEmpty && _authorLine(value) != null) {
      author = _authorLine(value)!;
    }
  }
  if (title.isEmpty) {
    final named = bookFromFileName(fileName);
    (title, other) = (named.title, named.other);
    if (author.isEmpty) author = named.author;
  }
  String get(List<String> row, _Col col) {
    final i = cols[col];
    return i == null || i >= row.length ? '' : row[i].trim();
  }

  final out = <ForeignHighlight>[];
  for (final row in rows.skip(at + 1)) {
    final text = get(row, _Col.text);
    final note = get(row, _Col.note);
    if (text.isEmpty && note.isEmpty) continue;
    // The header again (sheets joined together).
    if (_plainHeader(text) == _plainHeader(rows[at][cols[_Col.text]!])) continue;
    final rowTitle = get(row, _Col.title);
    final rowAuthor = get(row, _Col.author);
    out.add(ForeignHighlight(
      title: rowTitle.isNotEmpty ? rowTitle : title,
      otherTitle: rowTitle.isNotEmpty ? '' : other,
      author: rowAuthor.isNotEmpty ? rowAuthor : author,
      text: text,
      note: note.isEmpty ? null : note,
      added: _looseDate(get(row, _Col.date)),
      location: get(row, _Col.location),
      chapter: get(row, _Col.chapter),
    ));
  }
  return out;
}

/// The book a file is named after: "Dune - highlights.csv", "Notes from
/// Dune.txt", "libby-highlights-dune.csv": "Dune" (or "dune"); "Dune -
/// Frank Herbert.txt" with its author. The words exports add, a date and
/// the extension left out; the title empty when nothing is left that has
/// letters. [other] is the title to try when that finds no book (see
/// [ForeignHighlight.otherTitle]): the name as it was, or for "Notes from
/// Underground.txt", kept whole, the name without "Notes from".
({String title, String author, String other}) bookFromFileName(String fileName) {
  var name = fileName.replaceAll('\\', '/').split('/').last;
  name = name.replaceFirst(RegExp(r'\.[A-Za-z0-9]{1,5}$'), '').replaceAll('_', ' ').trim();
  final base = name;
  name = name
      .replaceFirst(RegExp(r'^(highlights|annotations|quotes)\s+(from|for|on|of)\s+', caseSensitive: false), '')
      .replaceAll(RegExp(r'\d{4}-\d{1,2}-\d{1,2}(T[\d:.]+Z?)?|\b\d{6,}\b'), ' ')
      .replaceAll(
          RegExp(r'(^|[\s\-–—.(\[]+)(libby|kobo|readwise|export(ed)?|highlights?|annotations?|clippings|reading data)(?=$|[\s\-–—.)\]]+)',
              caseSensitive: false),
          ' ')
      .replaceAll(RegExp(r'\s*[-–—]\s*(notes)?\s*$|^\s*[-–—]\s*', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (!RegExp(r'\p{L}', unicode: true).hasMatch(name)) return (title: '', author: '', other: '');
  var (title, author) = (name, '');
  final parts = name.split(RegExp(r'\s+[-–—]\s+'));
  if (parts.length > 1 && _authorLine(parts.last) != null) {
    (title, author) = (parts.sublist(0, parts.length - 1).join(' - '), parts.last);
  }
  return (title: title, author: author, other: _otherTitle(title, base));
}

/// The title to try when [title] finds no book: without a "Notes from"
/// (or on, of, for, in) it starts with, which real titles start with too
/// ("Notes from Underground", "Notes of a Native Son") and so is not taken
/// off first; else [raw], the words it was cleaned from; else none.
String _otherTitle(String title, String raw) {
  final bare = title.replaceFirst(RegExp(r'^notes\s+(from|for|on|of|in)\s+', caseSensitive: false), '').trim();
  if (bare != title && bare.isNotEmpty) return bare;
  return title != raw.trim() ? raw.trim() : '';
}

/// A date as a file may write it: an ISO date (with its time), "March 4,
/// 2025", "4 March 2025", or a number of seconds or milliseconds since
/// 1970. Null when it is none of these.
DateTime? _looseDate(String s) {
  s = s.trim();
  if (s.isEmpty) return null;
  final n = num.tryParse(s);
  if (n != null) {
    if (n > 1e11) return DateTime.fromMillisecondsSinceEpoch(n.toInt());
    if (n > 1e8) return DateTime.fromMillisecondsSinceEpoch((n * 1000).toInt());
    return null;
  }
  return _dateIn(s)?.date;
}

final _isoDate = RegExp(r'\d{4}-\d{2}-\d{2}(?:[T ]\d{2}:\d{2}(?::\d{2}(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?)?');
final _wordDate = RegExp(
  r'(\d{1,2})(?:st|nd|rd|th)?\.?\s+(?:of\s+)?(\p{L}{3,})\.?,?\s+(\d{4})|(\p{L}{3,})\.?\s+(\d{1,2})(?:st|nd|rd|th)?,?\s+(\d{4})',
  unicode: true,
);
final _numberDate = RegExp(r'\b(\d{4}/\d{1,2}/\d{1,2}|\d{1,2}[/.]\d{1,2}[/.]\d{2,4})\b');

/// The first date in [s] and where it is; its value null when it cannot be
/// told (3/4/2025, a month not in English).
({int start, int end, DateTime? date})? _dateIn(String s) {
  final iso = _isoDate.firstMatch(s);
  if (iso != null) return (start: iso.start, end: iso.end, date: DateTime.tryParse(iso.group(0)!));
  final w = _wordDate.firstMatch(s);
  if (w != null) {
    const months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
    final day = int.parse(w.group(1) ?? w.group(5)!);
    final month = months.indexOf((w.group(2) ?? w.group(4)!).toLowerCase().substring(0, 3)) + 1;
    final year = int.parse(w.group(3) ?? w.group(6)!);
    return (start: w.start, end: w.end, date: month == 0 || day > 31 ? null : DateTime(year, month, day));
  }
  final d = _numberDate.firstMatch(s);
  if (d != null) {
    final p = d.group(0)!.split('/');
    final date = p.length == 3 && p[0].length == 4 ? DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2])) : null;
    return (start: d.start, end: d.end, date: date);
  }
  return null;
}

/// A book's head line: "Dune (Frank Herbert)", "Dune by Frank Herbert",
/// "Highlights from Dune": its title and author ([author] when it says
/// none), and the title to try when that finds no book (the line as it
/// was, or "Notes from Underground" without its "Notes from").
(String, String, String) _headLine(String line, String author) {
  final raw = line.trim();
  // "Notes from" is not taken off here: real titles start with it.
  var l = raw
      .replaceFirst(
          RegExp(r'^((my\s+)?(highlights|annotations)|my\s+notes)(\s+and\s+\w+)?\s+(from|for|on|of|in)\s+', caseSensitive: false), '')
      .replaceFirst(RegExp(r'\s*[-–—:]\s*(my\s+)?(notes|highlights|annotations)(\s+and\s+\w+)?$', caseSensitive: false), '')
      .trim();
  if (l.isEmpty) l = raw;
  var by = author;
  // Two to four names after "by" ("Stand by Me" is a title).
  final named = RegExp(r'^(.+?)\s+by\s+((?:\p{Lu}[\p{L}.’' "'" r'-]*\s*){2,4})$', unicode: true).firstMatch(l);
  if (named != null) {
    (l, by) = (named.group(1)!.trim(), named.group(2)!.trim());
  } else if (l.endsWith(')')) {
    final (t, a) = _titleAndAuthor(l);
    if (a.isNotEmpty) {
      (l, by) = (t, a);
    }
  }
  return (l, by, _otherTitle(l, raw));
}

// -- Plain text and Markdown

/// What a line of a highlights text is.
enum _Line { text, note, title, author, chapter, meta, skip }

/// The highlights in a text or Markdown file of them: kobo.com's Export
/// annotations (.txt or .md), or any list like it. Read as:
///
/// - the book: "Title:" and "Author:" lines, a Markdown "# Title", or a
///   short head of one to three lines (title, then author) above the rest;
///   [fileName] when none of these says it. A later "Title:" (or heading as
///   high as the title's) starts another book.
/// - highlights apart by blank lines or lines of ---, === or *** (and the
///   like); each paragraph left is one highlight.
/// - a note after "Note:", "Notes:", "Annotation:" or "Comment:"; one on its
///   own goes with the highlight before it. Where lines of --- part the
///   highlights, a note runs to the next of them.
/// - chapters: "Chapter 3", "Part One: …", "Prologue", "Chapter: …", and
///   Markdown headings under the title's.
/// - a line of only a date, a page, a location, a percentage or a colour
///   ("Page 12 | March 4, 2025") goes with its highlight.
List<ForeignHighlight> parseHighlightsText(String raw, {String fileName = ''}) {
  final text = raw.replaceFirst(String.fromCharCode(0xFEFF), '').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  // A PDF or other file picked by mistake.
  if (text.startsWith('%PDF') || text.contains(String.fromCharCode(0))) return const [];
  final rule = RegExp(r'^\s*([-=*_~#·•+–—])(\s*\1){2,}\s*$');
  final heading = RegExp(r'^\s{0,3}(#{1,6})\s+(.*?)[\s#]*$');
  // Blocks: lines between blank lines and rules; a heading is one alone.
  final blocks = <({List<String> lines, int level, bool ruleAfter})>[];
  var lines = <String>[];
  var rules = 0;
  void end({bool ruled = false}) {
    if (lines.isNotEmpty) blocks.add((lines: lines, level: 0, ruleAfter: ruled));
    if (ruled && lines.isEmpty && blocks.isNotEmpty && !blocks.last.ruleAfter) {
      final b = blocks.removeLast();
      blocks.add((lines: b.lines, level: b.level, ruleAfter: true));
    }
    lines = <String>[];
  }

  for (final src in text.split('\n')) {
    if (rule.hasMatch(src)) {
      rules++;
      end(ruled: true);
      continue;
    }
    final h = heading.firstMatch(src);
    if (h != null) {
      end();
      final words = _unmark(h.group(2)!);
      if (words.isNotEmpty) blocks.add((lines: [words], level: h.group(1)!.length, ruleAfter: false));
      continue;
    }
    final line = _unmark(src);
    if (line.isEmpty) {
      end();
    } else {
      lines.add(line);
    }
  }
  end();
  if (blocks.isEmpty) return const [];
  // Rules between most highlights: a note runs on to the next one.
  final byRules = rules >= 2;

  final out = <_Draft>[];
  var title = '', author = '', other = '', chapter = '';
  int? titleLevel;
  var started = false; // a highlight of this book met
  var begun = false; // anything but empty headings met
  var meta = _Meta();
  _Draft? last; // the highlight a note or a line of meta goes with
  var noteOpen = false; // a note running past a blank line, to the next rule

  void newBook(String t, String a, String o) {
    (title, author, other, chapter) = (t, a, o, '');
    started = false;
    last = null;
    noteOpen = false;
    meta = _Meta();
  }

  for (final (bi, block) in blocks.indexed) {
    // A Markdown heading: the title, another book's, or a chapter.
    if (block.level > 0) {
      final head = block.lines.single;
      noteOpen = false;
      if (_isNoise(head)) continue;
      begun = true;
      final ch = _chapterHeading(head);
      if (ch == null && (titleLevel == null && out.isEmpty || titleLevel != null && block.level <= titleLevel)) {
        titleLevel ??= block.level;
        final (t, a, o) = _headLine(head, '');
        newBook(t, a, o);
      } else {
        chapter = ch ?? head;
      }
      continue;
    }
    // The head: a short title and author above the rest, unlabelled.
    if (!begun && bi < blocks.length - 1 && _isHead(block.lines)) {
      begun = true;
      final (t, a, o) = _headLine(block.lines.first, '');
      var by = a;
      if (by.isEmpty && block.lines.length > 1 && _authorLine(block.lines[1]) != null) by = _authorLine(block.lines[1])!;
      newBook(t, by, o);
      continue;
    }
    // Headings that say nothing, and an export's date above it all.
    final quiet = block.lines.every((l) => const {_Line.skip, _Line.meta}.contains(_lineKind(l, _Meta()).$1));
    if (quiet && !begun) continue;
    begun = true;
    // Right under the title: its author alone.
    if (!started &&
        title.isNotEmpty &&
        author.isEmpty &&
        block.lines.length == 1 &&
        _lineKind(block.lines.single, _Meta()).$1 == _Line.text &&
        _authorLine(block.lines.single) != null) {
      author = _authorLine(block.lines.single)!;
      continue;
    }
    final words = <String>[];
    final note = <String>[];
    var inNote = noteOpen;
    final here = _Meta();
    for (final line in block.lines) {
      final (kind, value) = _lineKind(line, here);
      switch (kind) {
        case _Line.title:
          final (t, a, o) = _headLine(value, '');
          newBook(t, a, o);
          inNote = false;
        case _Line.author:
          author = value;
        case _Line.chapter:
          chapter = value;
          inNote = false;
        case _Line.meta || _Line.skip:
          break;
        case _Line.note:
          inNote = true;
          if (value.isNotEmpty) note.add(value);
        case _Line.text:
          (inNote ? note : words).add(value);
      }
    }
    final notes = note.isEmpty ? null : note.join('\n');
    if (words.isNotEmpty) {
      final d = _Draft(title, author, words.join('\n'), chapter)
        ..other = other
        ..note = notes
        ..added = here.date ?? meta.date
        ..location = here.location.isNotEmpty ? here.location : meta.location;
      out.add(d);
      last = d;
      started = true;
      meta = _Meta();
    } else if (notes != null) {
      final to = last;
      if (to != null) {
        to.note = to.note == null ? notes : '${to.note}\n$notes';
      } else {
        out.add(_Draft(title, author, '', chapter)
          ..other = other
          ..note = notes);
        started = true;
      }
    } else if (here.date != null || here.location.isNotEmpty) {
      // Meta alone: the highlight before's, if it has none; else the next's.
      final to = last;
      if (to != null && to.added == null && to.location.isEmpty) {
        to
          ..added = here.date
          ..location = here.location;
      } else {
        meta = here;
      }
    }
    noteOpen = byRules && inNote && !block.ruleAfter;
  }
  final named = bookFromFileName(fileName);
  return [
    for (final d in out)
      ForeignHighlight(
        title: d.title.isEmpty ? named.title : d.title,
        otherTitle: d.title.isEmpty ? named.other : d.other,
        author: d.title.isEmpty && d.author.isEmpty ? named.author : d.author,
        text: d.text,
        note: d.note,
        added: d.added,
        location: d.location,
        chapter: d.chapter,
      ),
  ];
}

class _Draft {
  _Draft(this.title, this.author, this.text, this.chapter);

  final String title, author, text, chapter;
  String other = '';
  String? note;
  DateTime? added;
  String location = '';
}

/// A date and place said on lines of their own.
class _Meta {
  DateTime? date;
  String location = '';
}

/// A line without Markdown's marks: a quote's ">", a list's "- ", bold and
/// italics, a picture, a link's address; trimmed.
String _unmark(String line) {
  var l = line.trim();
  l = l.replaceFirst(RegExp(r'^(>\s*)+'), '');
  l = l.replaceFirst(RegExp(r'^[-*+•]\s+'), '');
  l = l
      .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m.group(1)!)
      .replaceAll('**', '')
      .replaceAll('__', '');
  final wrapped = RegExp(r'^([*_])(.+)\1$').firstMatch(l);
  if (wrapped != null) l = wrapped.group(2)!;
  return l.trim();
}

/// What [line] is, and what it says past its label. A line of meta's date
/// and place go into [meta].
(_Line, String) _lineKind(String line, _Meta meta) {
  final label = RegExp(r'^([\p{L} ]{1,24}?)\s*[:：]\s*(.*)$', unicode: true).firstMatch(line);
  if (label != null) {
    final key = _plainHeader(label.group(1)!);
    final value = label.group(2)!.trim();
    if (const {'title', 'book', 'book title'}.contains(key) && value.isNotEmpty) return (_Line.title, value);
    if (const {'author', 'authors', 'by', 'written by'}.contains(key) && value.isNotEmpty) return (_Line.author, value);
    if (const {'chapter', 'section', 'chapter title'}.contains(key) && value.isNotEmpty) return (_Line.chapter, value);
    if (const {'note', 'notes', 'my note', 'your note', 'annotation', 'annotations', 'comment', 'comments'}.contains(key)) {
      return (_Line.note, value);
    }
    if (const {'highlight', 'highlighted text', 'quote', 'text', 'passage', 'excerpt'}.contains(key)) {
      return (_Line.text, value);
    }
  }
  if (_isNoise(line)) return (_Line.skip, '');
  final ch = _chapterHeading(line);
  if (ch != null) return (_Line.chapter, ch);
  if (_isMeta(line, meta)) return (_Line.meta, '');
  return (_Line.text, line);
}

/// Headings a list of highlights has that say nothing ("Highlights",
/// "My notes", "12 annotations").
bool _isNoise(String line) {
  final p = _plainHeader(line);
  return RegExp(
    r'^((my|your|all|all your|exported)\s+)?(highlights|notes|annotations|bookmarks|highlights and notes|notes and highlights|annotations and highlights|highlights and annotations)(\s+\d+)?$|^\d+\s+(highlights?|notes?|annotations?)$|^(exported\s+)?(from\s+)?kobo( com)?( annotations)?$',
  ).hasMatch(p);
}

const _numberWords =
    'one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty';

/// A chapter heading ("Chapter 3", "CHAPTER IV: The Storm", "Part One",
/// "Prologue"): itself, or null.
String? _chapterHeading(String line) {
  if (line.length > 80) return null;
  final numbered = RegExp(
    [
      r'^(chapter|chap\.|part|book|section|ch\.)\s+(\d+|[ivxlcdm]+|',
      _numberWords,
      r')\b(\s*[:.\-–—]\s*\S.*|\s+[\p{Lu}\d"“‘' "'" r'].*)?$',
    ].join(),
    caseSensitive: false,
    unicode: true,
  ).firstMatch(line);
  if (numbered != null) {
    // "Chapter 3: The Storm" is a heading; "Part I Was Never Told." words.
    final rest = (numbered.group(3) ?? '').trim();
    if (rest.isEmpty || RegExp(r'^[:.\-–—]').hasMatch(rest)) return line;
    return rest.split(RegExp(r'\s+')).length <= 8 && !RegExp(r'[.,;!?]$').hasMatch(rest) ? line : null;
  }
  final named = RegExp(
    r'^(prologue|epilogue|introduction|preface|foreword|afterword|acknowledgements|acknowledgments|appendix|interlude|dedication|glossary|conclusion)(\s+(\d+|[ivxlcdm]+|[a-z]))?(\s*[:.\-–—]\s*\S.*)?$',
    caseSensitive: false,
  );
  return named.hasMatch(line) ? line : null;
}

/// Whether [line] says only when and where ("Page 12 | March 4, 2025",
/// "Location 170-172", "45%", "Highlighted on 4 March 2025", "Yellow"); its
/// date and place are put in [meta].
bool _isMeta(String line, _Meta meta) {
  if (line.length > 100) return false;
  final l = line.replaceAll(RegExp(r'^[(\[]+|[)\]]+$'), '').trim();
  final parts = l.split(RegExp(r'\s*[|·•]\s*|\s+[-–—]\s+')).where((p) => p.trim().isNotEmpty).toList();
  if (parts.isEmpty) return false;
  DateTime? date;
  var place = '';
  final location = RegExp(
    r'^(page|pages|p\.|pg\.?|location|loc\.?|position|pos\.?|progress|percent)\s*:?\s*(\d+(?:\.\d+)?(?:\s*[-–]\s*\d+)?\s*%?(?:\s+of\s+\d+)?)$',
    caseSensitive: false,
  );
  final percent = RegExp(r'^(\d{1,3}(?:\.\d+)?\s*%)(\s+(read|through|complete|of the book|into the book))?$', caseSensitive: false);
  const colours = {'yellow', 'blue', 'pink', 'green', 'orange', 'purple', 'red', 'grey', 'gray', 'violet'};
  const kinds = {'highlight', 'note', 'annotation', 'bookmark'};
  for (var p in parts) {
    p = p.trim();
    final lower = p.toLowerCase();
    final loc = location.firstMatch(p) ?? percent.firstMatch(p);
    if (loc != null) {
      place = place.isEmpty ? p : place;
      continue;
    }
    if (colours.contains(lower) || kinds.contains(lower) || RegExp(r'^colou?r\s*:\s*\p{L}+$', unicode: true).hasMatch(lower)) {
      continue;
    }
    if (_chapterHeading(p) != null) continue;
    final d = _datePart(p);
    if (d != null) {
      date ??= d.date;
      continue;
    }
    return false;
  }
  meta.date ??= date;
  if (meta.location.isEmpty) meta.location = place;
  return true;
}

/// [part] as a date alone ("Highlighted on Tuesday, March 4, 2025 9:14 PM",
/// "2025-03-04"): the date (its value null when it cannot be told), or
/// null when it is more than a date.
({DateTime? date})? _datePart(String part) {
  final p = part.replaceFirst(
    RegExp(r'^(date|created|added|highlighted|annotated|saved|exported|modified|last read|on|at)(\s+(on|at))?\s*:?\s*',
        caseSensitive: false),
    '',
  );
  final d = _dateIn(p);
  if (d == null) return null;
  final rest = (p.substring(0, d.start) + p.substring(d.end))
      .replaceAll(RegExp(r'\d{1,2}:\d{2}(:\d{2})?\s*([ap]\.?m\.?)?', caseSensitive: false), ' ')
      .replaceAll(
          RegExp(r'\b(monday|tuesday|wednesday|thursday|friday|saturday|sunday|mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun|at|on)\b\.?',
              caseSensitive: false),
          ' ');
  if (RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(rest)) return null;
  return (date: d.date);
}

/// Whether [lines], the first block of a file, are its head (the title, an
/// author, perhaps a date) and not a highlight: one to three short lines,
/// none ending as a sentence or quoted.
bool _isHead(List<String> lines) {
  if (lines.isEmpty || lines.length > 3) return false;
  final first = lines.first;
  if (!RegExp(r'^[\p{Lu}\d]', unicode: true).hasMatch(first)) return false;
  final words = first.split(RegExp(r'\s+'));
  if (first.length > 100 || words.length > (lines.length == 1 ? 8 : 15)) return false;
  // A title alone is in title case ("How to Take Smart Notes"), as a
  // short highlight ("the spice must flow") is not.
  final long = words.where((w) => w.length > 3).toList();
  if (lines.length == 1 && long.where((w) => RegExp(r'^\p{Lu}', unicode: true).hasMatch(w)).length * 2 < long.length) {
    return false;
  }
  for (final l in lines) {
    if (RegExp(r'[.,;:"”’»]$').hasMatch(l) || RegExp(r'^["“‘«' "'" r']').hasMatch(l)) return false;
    final (kind, _) = _lineKind(l, _Meta());
    if (kind != _Line.text && kind != _Line.meta) return false;
  }
  if (lines.length > 1 && _authorLine(lines[1]) == null && !_isMeta(lines[1], _Meta())) return false;
  return !_isMeta(first, _Meta());
}

/// [line] as an author's name ("by Frank Herbert", "Frank Herbert"), or
/// null: a few words, each starting with a capital.
String? _authorLine(String line) {
  final l = line.replaceFirst(RegExp(r'^(by|written by)\s+', caseSensitive: false), '').trim();
  if (l.isEmpty || l.length > 60 || RegExp(r'[.,;:!?]$').hasMatch(l) && !RegExp(r'\p{Lu}\.$', unicode: true).hasMatch(l)) return null;
  final words = l.split(RegExp(r'\s+'));
  // One word alone ("Prologue") is a name only after "by".
  if (words.length > 6 || words.length < 2 && l == line.trim()) return null;
  // "A New Hope" is a title.
  if (const {'a', 'an', 'the', 'of'}.contains(words.first.toLowerCase())) return null;
  const small = {'de', 'van', 'von', 'der', 'la', 'le', 'du', 'da', 'and', '&'};
  final named = words.every((w) => RegExp(r'^[\p{Lu}(]', unicode: true).hasMatch(w) || small.contains(w));
  return named ? l : null;
}

// ---------------------------------------------------------------------------
// Putting them in the library

/// What an import of highlights did.
class HighlightReport {
  const HighlightReport({
    required this.added,
    required this.already,
    required this.notFound,
    required this.missingBooks,
    required this.books,
  });

  /// Quotes added.
  final int added;

  /// Already kept here (imported before, or saved by hand).
  final int already;

  /// In a book here, but its words are not in this edition's text.
  final int notFound;

  /// Titles of the books not in the library.
  final List<String> missingBooks;

  /// Books that got quotes.
  final int books;

  String get summary {
    final parts = <String>[
      if (added > 0) 'Added ${_n(added, 'quote')} to ${_n(books, 'book')}.' else 'No new quotes.',
      if (already > 0) '$already already here.',
      if (notFound > 0) "${_n(notFound, 'quote')} not found in the book's text (another edition?).",
      if (missingBooks.isNotEmpty)
        '${_n(missingBooks.length, 'book')} not in your library: ${missingBooks.take(3).join(', ')}'
            '${missingBooks.length > 3 ? '…' : ''}. Add ${missingBooks.length == 1 ? 'it' : 'them'} and import again.',
    ];
    return parts.join(' ');
  }

  static String _n(int n, String one, [String? many]) => '$n ${n == 1 ? one : (many ?? '${one}s')}';
}

/// Words as compared: lower case, letters and digits only, one space
/// between (curly and straight quotes, dashes and line breaks alike).
String normaliseForMatch(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

/// The library book [title] by [author] is, or null: the same title once
/// both are made plain (a subtitle after a colon aside), the author's
/// surname in its authors when both say one.
LibraryEntry? matchBook(List<LibraryEntry> entries, String title, String author) {
  String plain(String t) => normaliseForMatch(t.split(RegExp(r'[:(\[]')).first);
  final want = plain(title);
  if (want.isEmpty) return null;
  final surname = normaliseForMatch(author).split(' ').where((w) => w.length > 1).lastOrNull;
  bool byAuthor(LibraryEntry e) =>
      surname == null || e.authors.isEmpty || normaliseForMatch(e.authors.join(' ')).contains(surname);
  // A book renamed here is still the book its own title names elsewhere.
  Iterable<String> titles(LibraryEntry e) => [e.title, if (e.ownTitle != null) e.ownTitle!].map(plain);
  final same = entries.where((e) => titles(e).contains(want)).toList();
  final firm = same.where(byAuthor).firstOrNull ?? (same.length == 1 ? same.first : null);
  if (firm != null) return firm;
  // "The Hobbit, or There and Back Again" and "The Hobbit".
  if (want.length < 6) return null;
  return entries
      .where((e) =>
          titles(e).any((t) => t.length >= 6 && (t.startsWith(want) || want.startsWith(t))) && byAuthor(e))
      .firstOrNull;
}

/// The library book [h] was made in: by its title, else by its other one
/// (a title cleaned up, or the words it was cleaned from).
LibraryEntry? bookOf(List<LibraryEntry> entries, ForeignHighlight h) =>
    matchBook(entries, h.title, h.author) ??
    (h.otherTitle.isEmpty ? null : matchBook(entries, h.otherTitle, h.author));

/// Where [text] is in [units]: the first sentence it starts in, and how many
/// it runs over; null when its words are not there. Its first words are
/// looked for (a highlight may run past what this edition has), the first
/// 80 letters, then the first 30. Where they are found more than once (a
/// single word, a short phrase), the place [cost] rates lowest is taken, a
/// sentence's cost by where the other app said it was; the first without.
({int unit, int span})? placeIn(List<Speakable> units, String text, {int Function(int unit)? cost}) {
  final found = findIn(units, text, cost: cost == null ? null : (u, _) => cost(u));
  return found == null ? null : (unit: found.unit, span: found.span);
}

/// Where each of [units] starts in the words [findIn] looks through: each
/// sentence made plain ([normaliseForMatch]), a space after each.
List<int> plainStarts(List<Speakable> units) {
  final starts = <int>[];
  var at = 0;
  for (final u in units) {
    starts.add(at);
    at += normaliseForMatch(u.text).length + 1;
  }
  return starts;
}

/// Whether [text]'s words are in [units] once and only once, as whole
/// words (so a highlight of them places itself for sure).
bool foundOnce(List<Speakable> units, String text) {
  final want = normaliseForMatch(text);
  if (want.isEmpty) return false;
  final hay = ' ${[for (final u in units) normaliseForMatch(u.text)].join(' ')} ';
  final first = hay.indexOf(' $want ');
  return first >= 0 && hay.indexOf(' $want ', first + 1) < 0;
}

/// As [placeIn], with [at] where the words begin (in the plain words of
/// [plainStarts]), and [cost] told that too.
({int unit, int span, int at})? findIn(List<Speakable> units, String text, {int Function(int unit, int at)? cost}) {
  final want = normaliseForMatch(text);
  if (want.isEmpty) return null;
  final starts = <int>[];
  final all = StringBuffer();
  for (final u in units) {
    starts.add(all.length);
    all
      ..write(normaliseForMatch(u.text))
      ..write(' ');
  }
  final hay = all.toString();
  int unitAt(int offset) {
    var lo = 0, hi = starts.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) ~/ 2;
      if (starts[mid] <= offset) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  for (final take in [want.length, 80, 30]) {
    if (take > want.length || take < 12 && take != want.length) continue;
    final look = want.substring(0, take);
    var at = hay.indexOf(look);
    if (at < 0) continue;
    if (cost != null) {
      // Whole words before part of a longer one ("not", not "nothing"),
      // then the nearest.
      bool whole(int i) =>
          (i == 0 || hay.codeUnitAt(i - 1) == 32) &&
          (take < want.length || i + take >= hay.length || hay.codeUnitAt(i + take) == 32);
      int score(int i) => cost(unitAt(i), i) + (whole(i) ? 0 : 1 << 30);
      var best = score(at);
      for (var next = hay.indexOf(look, at + 1), seen = 0; next >= 0 && seen < 5000; seen++) {
        final c = score(next);
        if (c < best) {
          best = c;
          at = next;
        }
        next = hay.indexOf(look, next + 1);
      }
    }
    final first = unitAt(at);
    final last = unitAt((at + want.length - 1).clamp(0, hay.length - 1));
    return (unit: first, span: (last - first + 1).clamp(1, 50), at: at);
  }
  return null;
}

/// Put [highlights] into the library's books as quotes. [onProgress] is
/// told each book as it is opened.
Future<HighlightReport> importHighlights(
  LibraryStore store,
  List<ForeignHighlight> highlights, {
  void Function(String title, int done, int total)? onProgress,
}) async {
  final entries = (await store.index(all: true)).entries;
  final byBook = <String, List<ForeignHighlight>>{};
  final missing = <String>{};
  final entryOf = <String, LibraryEntry>{};
  for (final h in highlights) {
    final e = bookOf(entries, h);
    if (e == null) {
      missing.add(h.title);
      continue;
    }
    entryOf[e.id] = e;
    byBook.putIfAbsent(e.id, () => []).add(h);
  }
  var added = 0, already = 0, notFound = 0, books = 0, done = 0;
  for (final MapEntry(key: id, value: list) in byBook.entries) {
    final entry = entryOf[id]!;
    onProgress?.call(entry.title, done++, byBook.length);
    final ReadingLayout layout;
    try {
      layout = await store.loadLayout(id);
    } on Object {
      notFound += list.length;
      continue;
    }
    final kept = {
      for (final m in MarkStore.instance.forBook(id))
        if (m.kind == MarkKind.quote) normaliseForMatch(m.text),
    };
    var got = 0;
    for (final h in list) {
      final words = h.text.isEmpty ? '' : h.text;
      if (words.isEmpty) {
        // A note made without a highlight: nothing to place it by.
        notFound++;
        continue;
      }
      final place = placeIn(layout.units, words);
      if (place == null) {
        notFound++;
        continue;
      }
      final said = [for (var u = place.unit; u < place.unit + place.span && u < layout.units.length; u++) layout.units[u].text]
          .join(' ');
      final key = normaliseForMatch(said);
      if (kept.contains(key) || kept.contains(normaliseForMatch(words))) {
        already++;
        continue;
      }
      await MarkStore.instance.add(
        bookId: id,
        bookTitle: entry.title,
        kind: MarkKind.quote,
        at: cursorOf(layout.units[place.unit]),
        span: place.span,
        text: said,
        chapter: layout.chapterTitle(layout.chapterOfUnit(place.unit)),
        note: h.note,
      );
      kept.add(key);
      got++;
    }
    added += got;
    if (got > 0) books++;
  }
  return HighlightReport(
    added: added,
    already: already,
    notFound: notFound,
    missingBooks: missing.toList()..sort(),
    books: books,
  );
}
