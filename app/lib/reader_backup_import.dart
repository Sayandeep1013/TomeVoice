import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' show md5;
import 'package:sqlite3/sqlite3.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'highlight_import.dart';
import 'library_store.dart';
import 'marks.dart';

/// Everything another reading app on the phone kept of its books (ReadEra,
/// Moon+ Reader): their highlights with colours and notes, bookmarks, and
/// where each was being read, brought into the same books here.
///
/// Neither app publishes its backup's layout. What is read here follows
/// open-source tools that read them (named at each), and every field is
/// read loosely: one missing or of another kind is passed over, never the
/// whole book with it. A backup that cannot be read (locked with a
/// password, another app's file, a newer layout) says so plainly.

// ---------------------------------------------------------------------------
// What a backup holds

/// Where a book was being read in another app: as far through the whole
/// book ([fraction], 0 to 1), or through chapter [chapter] (0 the first, in
/// the app's own count of the book's files) as far as [chapterFraction], or
/// [chapterOffset] letters in.
class ForeignPlace {
  const ForeignPlace({this.fraction, this.chapter, this.chapterFraction, this.chapterOffset});

  final double? fraction;
  final int? chapter;
  final double? chapterFraction;
  final int? chapterOffset;

  bool get isEmpty => fraction == null && chapter == null;
}

/// A highlight (with its note) or a bookmark, as another app kept it.
class ForeignMark {
  const ForeignMark({
    required this.bookmark,
    this.text = '',
    this.note,
    this.colour,
    this.added,
    this.place,
    this.underline = false,
  });

  /// A bookmark: a place to come back to; a highlight otherwise.
  final bool bookmark;

  /// The words highlighted (a bookmark's, when the app kept them).
  final String text;
  final String? note;

  /// Its colour as the app kept it, 0xAARRGGBB; null when none was kept.
  final int? colour;
  final DateTime? added;

  /// Where it is: for one whose words cannot say (a bookmark), and for a
  /// highlight whose words are in the book more than once (one word).
  final ForeignPlace? place;

  /// Underlined there (Moon+ Reader's underline, strikethrough or squiggly
  /// style), not washed: it is underlined here too.
  final bool underline;
}

/// A book in another app's backup: how to know it here, and what was made
/// in it there.
class ForeignBook {
  const ForeignBook({
    required this.title,
    this.author = '',
    this.fileName = '',
    this.fileSize,
    this.fileMd5,
    this.marks = const [],
    this.place,
  });

  final String title;
  final String author;

  /// The book's file as the app had it: its name, size and MD5.
  final String fileName;
  final int? fileSize;
  final String? fileMd5;
  final List<ForeignMark> marks;
  final ForeignPlace? place;

  /// The name it is reported by: its title, or its file's name.
  String get name => title.isNotEmpty ? title : bookFromFileName(fileName).title;
}

/// A backup that cannot be read, with why, said plainly.
class ReaderBackupException implements Exception {
  const ReaderBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The reading apps whose backups are read here.
enum ReaderApp {
  readEra('ReadEra', 'backup (.bak) or exported quotes (.txt)'),
  moonReader('Moon+ Reader', 'backup (.mrpro or .mrstd) or exported notes');

  const ReaderApp(this.label, this.fileWords);

  final String label;

  /// What the file picked should be, said plainly.
  final String fileWords;
}

/// The books in [app]'s file at [path]: its backup, or its highlights as it
/// exports them as text. [temp] is where a database inside a backup is put
/// to be read (and taken away after). Throws [ReaderBackupException] saying
/// why when it cannot be read.
List<ForeignBook> readReaderAppFile(ReaderApp app, String path, {String fileName = '', required Directory temp}) {
  final bytes = File(path).readAsBytesSync();
  return switch (app) {
    ReaderApp.readEra => readReadEraFile(bytes, fileName: fileName),
    ReaderApp.moonReader => readMoonReaderFile(bytes, fileName: fileName, temp: temp),
  };
}

/// [readReaderAppFile] on an isolate of its own: a backup can be large. Its
/// closure is made here, where it holds only these (one made in a widget's
/// method carried the whole method's context, and could not be sent).
Future<List<ForeignBook>> readReaderAppFileOff(ReaderApp app, String path, {String fileName = '', required String temp}) =>
    Isolate.run(() => readReaderAppFile(app, path, fileName: fileName, temp: Directory(temp)));

bool _isZip(List<int> b) => b.length > 4 && b[0] == 0x50 && b[1] == 0x4B;

/// A zip whose first entry is locked with a password (bit 0 of its flags).
bool _zipLocked(List<int> b) => _isZip(b) && b.length > 8 && b[2] == 0x03 && b[3] == 0x04 && b[6] & 1 == 1;

const _sqliteHead = 'SQLite format 3';
bool _isSqlite(List<int> b) => b.length > 16 && String.fromCharCodes(b.sublist(0, 15)) == _sqliteHead;

Archive _unzip(List<int> bytes, String app) {
  if (_zipLocked(bytes)) {
    throw ReaderBackupException(
        'That $app backup is locked with a password, so it cannot be read here. Make a backup without one and choose it again.');
  }
  try {
    final zip = ZipDecoder().decodeBytes(bytes);
    // Entries, but no list of them at the end: the file stops short (a zip
    // without its end reads as empty).
    if (zip.files.isEmpty && bytes.length > 30 && bytes[2] == 0x03 && bytes[3] == 0x04) throw const FormatException('cut short');
    return zip;
  } on Object {
    throw ReaderBackupException(
        'That $app backup could not be opened: it may be cut short (a backup not finished, or not fully copied). '
        'Make a new one and choose it again.');
  }
}

String _text(Object? v) => v is String ? v.trim() : (v is num ? '$v' : '');
int? _int(Object? v) => v is int ? v : (v is num ? v.toInt() : int.tryParse('${v ?? ''}'.trim()));
double? _double(Object? v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}'.trim());

DateTime? _millis(Object? v) {
  final n = _int(v);
  return n == null || n <= 0 ? null : DateTime.fromMillisecondsSinceEpoch(n, isUtc: true);
}

/// A fraction through a book worth keeping: more than none, at most all.
ForeignPlace? _through(double? f) => f == null || !f.isFinite || f <= 0 ? null : ForeignPlace(fraction: f > 1 ? 1.0 : f);

// ---------------------------------------------------------------------------
// ReadEra
//
// Its backup (the menu, Settings, Backup & Restore, Create a backup; saved
// in ReadEra/Backups when Auto Backup is on) is a zip ("ReadEra_….bak")
// with library.json, {"docs": [...]}, or in newer versions docs_1.json,
// docs_2.json… each a list of docs. A doc:
//
//   {"uri": "sha-1:…",
//    "data": {"doc_title", "user_title", "doc_authors", "user_authors",
//             "doc_file_name_title" (its file's name, no ending), "doc_format"
//             ("EPUB"), "doc_file_size", "doc_md5", "doc_delete_time" (not
//             0: removed), "doc_position": "{\"ratio\":0.0288,\"page\":6,…}"},
//    "citations": [{"note_body" (the words), "note_extra" (the note),
//                   "note_mark" (a colour, 0 to 4), "note_insert_time",
//                   "note_data": "{\"ratio\":…}"}],
//    "bookmarks": [{"note_body": "Bookmark 1", "note_data", …}]}
//
// As Readest's readera.ts (built from a real backup) and readera-cites'
// readEraIntake.js read it. Which colour each note_mark is, is not written
// anywhere in the backup: Readest's order is taken (yellow, green, blue,
// red, violet); the two tools agree on 0 yellow and 2 blue.

const _readEraColours = [0xFFFFEB3B, 0xFF4CAF50, 0xFF2196F3, 0xFFF44336, 0xFF9C27B0];

/// The books in a ReadEra file: its backup (a zip), or its quotes shared as
/// text (Share, Export as TXT).
List<ForeignBook> readReadEraFile(List<int> bytes, {String fileName = ''}) {
  if (!_isZip(bytes)) {
    return parseReadEraQuotes(decodeHighlightFile(bytes), fileName: fileName);
  }
  final zip = _unzip(bytes, 'ReadEra');
  final docs = <Object?>[];
  final library = zip.files.where((f) => f.isFile && RegExp(r'(^|/)library\.json$').hasMatch(f.name)).firstOrNull;
  if (library != null) {
    final j = _json(library.content);
    if (j is Map && j['docs'] is List) docs.addAll(j['docs'] as List);
  } else {
    final parts = [
      for (final f in zip.files.where((f) => f.isFile))
        if (RegExp(r'(^|/)docs_(\d+)\.json$').firstMatch(f.name) case final m?) (int.parse(m.group(2)!), f),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final (_, f) in parts) {
      final j = _json(f.content);
      if (j is List) docs.addAll(j);
    }
    if (parts.isEmpty) {
      throw const ReaderBackupException(
          'That is not a ReadEra backup: it has no library in it. In ReadEra: the menu, Settings, Backup & Restore, Create a backup.');
    }
  }
  return [for (final d in docs) if (readEraDoc(d) case final b?) b];
}

Object? _json(List<int> bytes) {
  try {
    return jsonDecode(utf8.decode(bytes, allowMalformed: true).replaceFirst(String.fromCharCode(0xFEFF), ''));
  } on FormatException {
    return null;
  }
}

Map _jsonMap(Object? v) {
  if (v is Map) return v;
  if (v is String && v.trim().startsWith('{')) {
    final j = _json(utf8.encode(v));
    if (j is Map) return j;
  }
  return const {};
}

/// One doc of a ReadEra backup, or null for one removed or unreadable.
ForeignBook? readEraDoc(Object? doc) {
  if (doc is! Map) return null;
  final data = doc['data'] is Map ? doc['data'] as Map : const {};
  if ((_int(data['doc_delete_time']) ?? 0) != 0) return null;
  String first(List<String> keys) => keys.map((k) => _text(data[k])).firstWhere((s) => s.isNotEmpty, orElse: () => '');
  final name = _text(data['doc_file_name_title']);
  final format = _text(data['doc_format']).toLowerCase();
  final marks = <ForeignMark>[];
  for (final c in doc['citations'] is List ? doc['citations'] as List : const []) {
    if (c is! Map) continue;
    final text = _text(c['note_body']);
    final note = _text(c['note_extra']);
    if (text.isEmpty && note.isEmpty) continue;
    final mark = _int(c['note_mark']);
    marks.add(ForeignMark(
      bookmark: false,
      text: text,
      note: note.isEmpty ? null : note,
      colour: mark != null && mark >= 0 && mark < _readEraColours.length ? _readEraColours[mark] : null,
      added: _millis(c['note_insert_time']) ?? _millis(c['note_timestamp']),
      place: _through(_double(_jsonMap(c['note_data'])['ratio'])),
    ));
  }
  for (final b in doc['bookmarks'] is List ? doc['bookmarks'] as List : const []) {
    if (b is! Map) continue;
    final place = _through(_double(_jsonMap(b['note_data'])['ratio']));
    if (place == null) continue;
    final note = _text(b['note_extra']);
    marks.add(ForeignMark(
      bookmark: true,
      note: note.isEmpty ? null : note,
      added: _millis(b['note_insert_time']) ?? _millis(b['note_timestamp']),
      place: place,
    ));
  }
  final title = first(['user_title', 'doc_title']);
  if (title.isEmpty && name.isEmpty) return null;
  return ForeignBook(
    title: title,
    author: first(['user_authors', 'doc_authors']).split(RegExp(r'[,;&\n]')).first.trim(),
    fileName: name.isEmpty ? '' : (format.isEmpty ? name : '$name.$format'),
    fileSize: _int(data['doc_file_size']),
    fileMd5: RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(_text(data['doc_md5'])) ? _text(data['doc_md5']).toLowerCase() : null,
    marks: marks,
    place: _through(_double(_jsonMap(data['doc_position'])['ratio'])),
  );
}

/// ReadEra's quotes of one book shared as text: its title and author, a
/// blank line, then each quote, a line "--" and its note after it when it
/// has one, the quotes apart by lines of "*****".
List<ForeignBook> parseReadEraQuotes(String raw, {String fileName = ''}) {
  final text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  if (text.isEmpty || text.contains(String.fromCharCode(0))) return const [];
  final blocks = text.split(RegExp(r'^\s*\*{3,}\s*$', multiLine: true));
  var head = blocks.first.trim();
  var title = '', author = '';
  // The head: its title and author, before the first quote.
  final lines = head.split('\n');
  final blank = lines.indexWhere((l) => l.trim().isEmpty);
  if (blank > 0 && blank <= 3) {
    title = lines.first.trim();
    if (blank > 1) author = lines[1].trim();
    head = lines.sublist(blank + 1).join('\n').trim();
  }
  if (title.isEmpty) {
    final named = bookFromFileName(fileName);
    (title, author) = (named.title, named.author);
  }
  final marks = <ForeignMark>[];
  for (final b in [head, ...blocks.skip(1)]) {
    final parts = b.trim().split(RegExp(r'^\s*--\s*$', multiLine: true));
    final words = parts.first.trim();
    final note = parts.length > 1 ? parts.sublist(1).join('\n').trim() : '';
    if (words.isEmpty && note.isEmpty) continue;
    marks.add(ForeignMark(bookmark: false, text: words, note: note.isEmpty ? null : note));
  }
  if (marks.isEmpty || title.isEmpty) return const [];
  return [ForeignBook(title: title, author: author, marks: marks)];
}

// ---------------------------------------------------------------------------
// Moon+ Reader
//
// Its backup (Options, Backup, Local storage; saved in Books/MoonReader/Backup) is a zip
// (".mrpro", ".mrstd" from the free app) whose files are stored as
// "<package>/1.tag", "2.tag"…, named in "<package>/_names.list", one real
// path a line (the first line 1.tag's). What is read here:
//
// - databases/mrbooks.db, SQLite: its table notes (book, filename,
//   lastChapter, lastSplitIndex, lastPosition, highlightLength,
//   highlightColor (signed 32-bit ARGB), time (ms), bookmark (not empty: a
//   bookmark), note, original (the words, "<BR>" for a line break)), and
//   books (filename, author) for authors.
// - shared_prefs/positions10.xml (another number in older versions):
//   <string name="/sdcard/books/dune.epub">4@0#2017:5.2%</string>, the
//   book's place (chapter@part#letter:percent%; a PDF's page:percent%).
//
// As BurmaReader's moon.rs, book-highlights-manager's backup.go and
// moon-vocab (each tested on real backups) read it. Columns differ between
// versions, so only those the table has are asked for.

/// The books in a Moon+ Reader file: its backup (a zip), mrbooks.db itself,
/// or its notes exported as text (.mrexpt, or shared as .txt).
List<ForeignBook> readMoonReaderFile(List<int> bytes, {String fileName = '', required Directory temp}) {
  if (_isSqlite(bytes)) return _moonDatabase(bytes, const {}, temp);
  if (!_isZip(bytes)) {
    final text = decodeHighlightFile(bytes);
    if (text.contains(String.fromCharCode(0))) {
      throw const ReaderBackupException(
          'That file is not a Moon+ Reader backup this app can read: it may be locked, or made by a newer Moon+ Reader. '
          'In Moon+ Reader: Options, Backup, Local storage, then choose the file it saves in Books/MoonReader/Backup.');
    }
    return parseMoonReaderNotes(text, fileName: fileName);
  }
  final zip = _unzip(bytes, 'Moon+ Reader');
  // Each stored file by its real path.
  final byPath = <String, ArchiveFile>{};
  for (final list in zip.files.where((f) => f.isFile && f.name.endsWith('_names.list'))) {
    final dir = list.name.substring(0, list.name.length - '_names.list'.length);
    final names = utf8.decode(list.content, allowMalformed: true).replaceAll('\r', '').split('\n');
    for (final (i, n) in names.indexed) {
      final f = zip.findFile('$dir${i + 1}.tag');
      if (n.trim().isNotEmpty && f != null) byPath[n.trim()] = f;
    }
  }
  for (final f in zip.files) {
    if (f.isFile) byPath.putIfAbsent(f.name, () => f);
  }
  ArchiveFile? find(bool Function(String path) test) =>
      byPath.entries.where((e) => test(e.key.replaceAll('\\', '/'))).map((e) => e.value).firstOrNull;
  var db = find((p) => p.endsWith('/mrbooks.db') || p == 'mrbooks.db');
  // Without its name (a list missing): the stored file that is a database.
  db ??= zip.files.where((f) => f.isFile && _isSqlite(f.content)).firstOrNull;
  final positions = find((p) => RegExp(r'(^|/)positions\d*\.xml$').hasMatch(p));
  final places = positions == null ? const <String, ForeignPlace>{} : moonPositions(utf8.decode(positions.content, allowMalformed: true));
  if (db == null) {
    if (places.isNotEmpty) return [for (final e in places.entries) ForeignBook(title: '', fileName: e.key, place: e.value)];
    throw const ReaderBackupException(
        'That is not a Moon+ Reader backup this app can read: it has no book database in it. '
        'In Moon+ Reader: Options, Backup, Local storage, then choose the file it saves in Books/MoonReader/Backup.');
  }
  final content = db.content;
  if (!_isSqlite(content)) {
    throw const ReaderBackupException(
        "That Moon+ Reader backup's database is locked or in a layout not known here, so it cannot be read. "
        "If you can, export a book's notes from Moon+ instead and choose that file.");
  }
  return _moonDatabase(content, places, temp);
}

/// A Moon+ Reader bookmark from what it keeps of it: the start of the page
/// it marks, after how far through the book it is and cut off with dots
/// ("(2.1%) felt the smallest interest, and from none received either
/// attention or pleasure. Miss Bennet he..."). Its words are found in the
/// text; its percentage places it if they are not.
ForeignMark moonBookmark(String said, {String? note, DateTime? added}) {
  final percent = RegExp(r'^\((\d+(?:\.\d+)?)%\)\s*').firstMatch(said);
  final words = said.substring(percent?.end ?? 0).replaceFirst(RegExp(r'\s*(\.\.\.|…)$'), '').trim();
  return ForeignMark(
    bookmark: true,
    text: words,
    note: note,
    added: added,
    place: percent == null ? null : _through(double.parse(percent.group(1)!) / 100),
  );
}

/// Where Moon+ Reader says a highlight is: [position] letters into its
/// file [chapter].
ForeignPlace? _moonNear(int? chapter, int? position) =>
    chapter == null || chapter < 0 ? null : ForeignPlace(chapter: chapter, chapterOffset: position ?? 0);

/// The places in Moon+ Reader's positions….xml, by the book's file (its
/// path in lower case, as Moon+ keys it).
Map<String, ForeignPlace> moonPositions(String xml) {
  final out = <String, ForeignPlace>{};
  for (final m in RegExp(r'<string name="([^"]*)">([^<]*)</string>').allMatches(xml)) {
    final place = moonPlace(_unxml(m.group(2)!));
    if (place != null) out[_unxml(m.group(1)!).toLowerCase()] = place;
  }
  return out;
}

/// A Moon+ Reader place, "4@0#2017:5.2%" (a PDF's "17:4.1%"; a synced .po
/// file's with its time first, "1499405761647*0@0#16087:54.7%"): as far
/// through the book as its percentage says.
ForeignPlace? moonPlace(String value) {
  final m = RegExp(r'^(?:\d+\*)?(\d+)(?:@\d+#\d+)?:(\d+(?:\.\d+)?)%$').firstMatch(value.trim());
  if (m == null) return null;
  return _through(double.parse(m.group(2)!) / 100);
}

String _unxml(String s) =>
    s.replaceAll('&lt;', '<').replaceAll('&gt;', '>').replaceAll('&quot;', '"').replaceAll('&apos;', "'").replaceAll('&#39;', "'").replaceAll('&amp;', '&');

List<ForeignBook> _moonDatabase(List<int> bytes, Map<String, ForeignPlace> places, Directory temp) {
  temp.createSync(recursive: true);
  final file = File('${temp.path}/moon-${DateTime.now().microsecondsSinceEpoch}.db')..writeAsBytesSync(bytes, flush: true);
  try {
    final db = sqlite3.open(file.path, mode: OpenMode.readOnly);
    try {
      return moonBooksFrom(db, places);
    } finally {
      db.close();
    }
  } on ReaderBackupException {
    rethrow;
  } on Object {
    throw const ReaderBackupException(
        "That Moon+ Reader backup's database could not be read: it may be damaged or locked. Make a new backup and choose it again.");
  } finally {
    try {
      file.deleteSync();
    } on FileSystemException {
      // Swept with the rest of incoming/.
    }
  }
}

/// The books of Moon+ Reader's mrbooks.db, open in [db], with [places].
List<ForeignBook> moonBooksFrom(Database db, Map<String, ForeignPlace> places) {
  Set<String> columns(String table) => {for (final r in db.select('PRAGMA table_info($table)')) '${r['name']}'};
  final cols = columns('notes');
  if (!cols.contains('filename') && !cols.contains('book')) {
    throw const ReaderBackupException(
        "That Moon+ Reader backup's database has no notes in a layout known here (a newer Moon+ Reader?), so nothing could be read.");
  }
  String col(String name) => cols.contains(name) ? name : 'NULL';
  final authors = <String, String>{};
  final titles = <String, String>{};
  for (final table in ['books', 'tmpbooks']) {
    final c = columns(table);
    if (!c.contains('filename')) continue;
    for (final r in db.select('SELECT filename, ${c.contains('book') ? 'book' : 'NULL'} AS book, '
        '${c.contains('author') ? 'author' : 'NULL'} AS author FROM $table')) {
      final key = _text(r['filename']).toLowerCase();
      if (key.isEmpty) continue;
      if (_text(r['author']).isNotEmpty) authors.putIfAbsent(key, () => _text(r['author']));
      if (_text(r['book']).isNotEmpty) titles.putIfAbsent(key, () => _text(r['book']));
    }
  }
  final rows = db.select('SELECT ${col('book')} AS book, ${col('filename')} AS filename, ${col('lastChapter')} AS chapter, '
      '${col('lastPosition')} AS position, ${col('highlightLength')} AS length, ${col('highlightColor')} AS colour, '
      '${col('time')} AS time, '
      '${col('bookmark')} AS bookmark, ${col('note')} AS note, ${col('original')} AS original, '
      '${col('underline')} AS underline, ${col('strikethrough')} AS strikethrough FROM notes '
      'ORDER BY ${cols.contains('_id') ? '_id' : 'rowid'}');
  final books = <String, ({String title, String file, List<ForeignMark> marks})>{};
  for (final r in rows) {
    final file = _text(r['filename']);
    final key = file.isNotEmpty ? file.toLowerCase() : _text(r['book']).toLowerCase();
    if (key.isEmpty) continue;
    final book = books.putIfAbsent(key, () => (title: _text(r['book']), file: file, marks: []));
    final words = _text(r['original']).replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n').trim();
    final note = _text(r['note']).replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n').trim();
    final colour = _int(r['colour']);
    final added = _millis(r['time']);
    final isBookmark = _text(r['bookmark']).isNotEmpty || (words.isEmpty && note.isEmpty) || (_int(r['length']) == 0 && words.isEmpty);
    if (isBookmark) {
      // Its words (the start of the page it marks), found in the text;
      // Moon+'s chapter count is not this book's, so nothing else places it.
      final said = _text(r['bookmark']);
      if (said.isNotEmpty) book.marks.add(moonBookmark(said, note: note.isEmpty ? null : note, added: added));
      continue;
    }
    book.marks.add(ForeignMark(
      bookmark: false,
      text: words,
      note: note.isEmpty ? null : note,
      colour: colour == null || colour == 0 ? null : colour & 0xFFFFFFFF,
      added: added,
      underline: (_int(r['underline']) ?? 0) != 0 || (_int(r['strikethrough']) ?? 0) != 0,
      place: _moonNear(_int(r['chapter']), _int(r['position'])),
    ));
  }
  for (final key in places.keys) {
    books.putIfAbsent(key, () => (title: titles[key] ?? '', file: key, marks: []));
  }
  return [
    for (final MapEntry(:key, :value) in books.entries)
      ForeignBook(
        title: value.title.isNotEmpty ? value.title : (titles[key] ?? ''),
        author: authors[key] ?? '',
        fileName: value.file,
        marks: value.marks,
        place: places[key],
      ),
  ];
}

/// Moon+ Reader's notes exported as text: its .mrexpt file (three lines of
/// settings, then each note's fields a line each, in the notes table's
/// order, the notes apart by lines of "#"), or its notes shared as plain
/// text (the title, then "◆ chapter" and "◼ highlight" lines; read loosely,
/// as any list of highlights is, when it is not in that shape).
List<ForeignBook> parseMoonReaderNotes(String raw, {String fileName = ''}) {
  final text = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final records = text.split(RegExp(r'^#$', multiLine: true));
  if (records.length > 1) {
    final books = <String, ({String title, String file, List<ForeignMark> marks})>{};
    for (final rec in records.skip(1)) {
      final f = rec.split('\n');
      if (f.isNotEmpty && f.first.isEmpty) f.removeAt(0);
      // _id, book, filename, lowerFilename, chapter, split, position,
      // length, colour, time, bookmark, note, original, underline, …
      if (f.length < 13 || int.tryParse(f[0].trim()) == null) continue;
      String at(int i) => f[i].replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n').trim();
      final key = (at(2).isNotEmpty ? at(2) : at(1)).toLowerCase();
      final book = books.putIfAbsent(key, () => (title: at(1), file: at(2), marks: []));
      final words = at(12), note = at(11);
      if (at(10).isNotEmpty || words.isEmpty && note.isEmpty) {
        if (at(10).isNotEmpty) book.marks.add(moonBookmark(at(10), added: _millis(at(9))));
        continue;
      }
      final colour = int.tryParse(at(8));
      book.marks.add(ForeignMark(
        bookmark: false,
        text: words,
        note: note.isEmpty ? null : note,
        colour: colour == null || colour == 0 ? null : colour & 0xFFFFFFFF,
        added: _millis(at(9)),
        underline: f.length > 13 && (int.tryParse(at(13)) ?? 0) != 0,
        place: _moonNear(int.tryParse(at(4)), int.tryParse(at(6))),
      ));
    }
    if (books.isNotEmpty) {
      return [for (final b in books.values) ForeignBook(title: b.title, fileName: b.file, marks: b.marks)];
    }
  }
  // Shared as text: "Dune (Highlight: 3, Note: 1)", a line of dashes,
  // "◆ Chapter 1", "◼ the words highlighted".
  final lines = text.split('\n');
  if (lines.any((l) => l.trimLeft().startsWith('◼'))) {
    var title = lines.firstWhere((l) => l.trim().isNotEmpty, orElse: () => '').trim();
    title = title.replaceFirst(RegExp(r'\s*\((highlight|note)[^()]*\)\s*$', caseSensitive: false), '').trim();
    final marks = <ForeignMark>[];
    String? words;
    final note = <String>[];
    void end() {
      if (words != null && words!.isNotEmpty) {
        marks.add(ForeignMark(bookmark: false, text: words!, note: note.isEmpty ? null : note.join('\n')));
      }
      words = null;
      note.clear();
    }

    for (final l in lines.skip(1)) {
      final t = l.trim();
      if (t.startsWith('◼')) {
        end();
        words = t.replaceFirst(RegExp(r'^◼\S*\s*'), '');
      } else if (t.startsWith('◆') || RegExp(r'^[-=]{3,}$').hasMatch(t)) {
        end();
      } else if (t.isNotEmpty && words != null) {
        note.add(t);
      }
    }
    end();
    if (title.isEmpty) title = bookFromFileName(fileName).title;
    return marks.isEmpty || title.isEmpty ? const [] : [ForeignBook(title: title, marks: marks)];
  }
  // Anything else: read as any list of highlights is.
  final byTitle = <String, List<ForeignHighlight>>{};
  for (final h in parseHighlightsText(text, fileName: fileName)) {
    if (h.title.trim().isNotEmpty) byTitle.putIfAbsent(h.title, () => []).add(h);
  }
  return [
    for (final MapEntry(key: title, value: list) in byTitle.entries)
      ForeignBook(
        title: title,
        author: list.first.author,
        marks: [for (final h in list) ForeignMark(bookmark: false, text: h.text, note: h.note, added: h.added)],
      ),
  ];
}

// ---------------------------------------------------------------------------
// Colours

/// The highlighter colour here nearest [argb]: by its hue, yellows and
/// oranges yellow, greens green, cyans and blues blue, purples violet, reds
/// and pinks red. Greys (no colour) take the book's accent, as a quote made
/// here does.
MarkColour nearestMarkColour(int? argb) {
  if (argb == null) return MarkColour.accent;
  final r = (argb >> 16 & 0xFF) / 255, g = (argb >> 8 & 0xFF) / 255, b = (argb & 0xFF) / 255;
  final hi = math.max(r, math.max(g, b)), lo = math.min(r, math.min(g, b));
  final chroma = hi - lo;
  if (hi == 0 || chroma / hi < 0.2 || chroma < 0.08) return MarkColour.accent;
  double hue;
  if (hi == r) {
    hue = 60 * (((g - b) / chroma) % 6);
  } else if (hi == g) {
    hue = 60 * ((b - r) / chroma + 2);
  } else {
    hue = 60 * ((r - g) / chroma + 4);
  }
  if (hue < 0) hue += 360;
  if (hue >= 22 && hue < 75) return MarkColour.yellow;
  if (hue >= 75 && hue < 170) return MarkColour.green;
  if (hue >= 170 && hue < 265) return MarkColour.blue;
  if (hue >= 265 && hue < 320) return MarkColour.violet;
  return MarkColour.red;
}

// ---------------------------------------------------------------------------
// Finding the book here

/// The library book [b] is: by its title and author (as highlights are),
/// then by its file's name, then by its file: the one book here whose file
/// has the same size (and, when the app kept one, the same MD5). [sizeOf]
/// gives a library book's file size, null when it has none.
LibraryEntry? matchForeignBook(
  List<LibraryEntry> entries,
  ForeignBook b, {
  int? Function(LibraryEntry e)? sizeOf,
  String? Function(LibraryEntry e)? md5Of,
}) {
  if (b.title.isNotEmpty) {
    final byTitle = matchBook(entries, b.title, b.author);
    if (byTitle != null) return byTitle;
  }
  if (b.fileName.isNotEmpty) {
    final named = bookFromFileName(b.fileName);
    final author = b.author.isNotEmpty ? b.author : named.author;
    final byName = (named.title.isEmpty ? null : matchBook(entries, named.title, author)) ??
        (named.other.isEmpty ? null : matchBook(entries, named.other, author));
    if (byName != null) return byName;
  }
  final size = b.fileSize;
  if (size == null || size <= 0 || sizeOf == null) return null;
  final same = entries.where((e) => sizeOf(e) == size).toList();
  if (same.length == 1 && (b.fileMd5 == null || md5Of == null)) return same.single;
  final hash = b.fileMd5?.toLowerCase();
  if (hash == null || md5Of == null) return null;
  return same.where((e) => md5Of(e) == hash).firstOrNull;
}

/// How far a place in [layout] is from [place]: for a highlight whose words
/// are in the book more than once, told the sentence and where in the plain
/// words ([plainStarts], [starts] if made already) they begin. Through the
/// whole book, in sentences. In another app's file and letters (its files
/// counted as this book's may be one off, a cover counted or not), by
/// letters into its file among the files either side, [shift] letters on
/// (what the other app counts that this book does not: see [letterDrift]),
/// and far for any other file.
int Function(int unit, int at) nearCost(ReadingLayout layout, ForeignPlace place, {int shift = 0, List<int>? starts}) {
  final chapter = place.chapter, offset = place.chapterOffset;
  if (place.fraction != null || chapter == null || offset == null) {
    final target = unitOfPlace(layout, place);
    return target == null ? (_, __) => 0 : (u, _) => (u - target).abs();
  }
  final units = layout.units;
  final plain = starts ?? plainStarts(units);
  final firstOf = <int, int>{};
  for (var i = 0; i < units.length; i++) {
    firstOf.putIfAbsent(units[i].sectionIndex, () => plain[i]);
  }
  const far = 1 << 40;
  return (u, at) {
    final section = units[u].sectionIndex;
    if ((section - chapter).abs() > 1) return far;
    return (at - firstOf[section]! - offset - shift).abs();
  };
}

/// A highlight placed for sure (its words in the book once, whatever its
/// length: "meanness" serves as well as a sentence) that says how
/// many letters into its file another app counted it: [delta] letters more
/// here than there.
typedef LetterAnchor = ({int chapter, int offset, int delta});

/// How many letters to move [offset] into file [chapter], as another app
/// counted them, to be where this book's words are, by [anchors] in that
/// file: scaled between the two either side of it, or as the two nearest
/// go on, or moved as the one there is. The apps count differently (Moon+
/// Reader takes in a book's hidden page marks), more so further into a file.
int letterDrift(List<LetterAnchor> anchors, int chapter, int offset) {
  final here = [for (final a in anchors) if (a.chapter == chapter) a]..sort((a, b) => a.offset.compareTo(b.offset));
  if (here.isEmpty) return 0;
  final after = here.indexWhere((a) => a.offset >= offset);
  final LetterAnchor base, other;
  if (after > 0) {
    base = here[after - 1];
    other = here[after];
  } else if (here.length == 1) {
    return here.single.delta;
  } else if (after == 0) {
    base = here[0];
    other = here[1];
  } else {
    base = here[here.length - 1];
    other = here[here.length - 2];
  }
  if (other.offset == base.offset) return base.delta;
  final rate = ((other.offset + other.delta) - (base.offset + base.delta)) / (other.offset - base.offset);
  return (base.delta + (offset - base.offset) * (rate.clamp(0.8, 1.25) - 1)).round();
}

/// The sentence of [layout] that [place] is at: through the whole book by
/// its words (the other app counted letters or pages, so this is near, not
/// exact), or through its chapter when only that was kept. Null when it
/// says neither, or a chapter this book does not have.
int? unitOfPlace(ReadingLayout layout, ForeignPlace place) {
  if (layout.isEmpty) return null;
  final fraction = place.fraction;
  if (fraction != null && fraction.isFinite) {
    return _unitAtWords(layout, 0, layout.units.length, fraction.clamp(0.0, 1.0).toDouble());
  }
  final chapter = place.chapter;
  if (chapter == null || chapter < 0 || chapter >= layout.chapters.length) return null;
  final (first, count) = layout.chapterRange(chapter);
  if (count <= 0) return first.clamp(0, layout.units.length - 1);
  final within = place.chapterFraction ?? 0.0;
  return _unitAtWords(layout, first, first + count, within.isFinite ? within.clamp(0.0, 1.0).toDouble() : 0.0);
}

/// The first sentence between [from] and [to] that [fraction] of their
/// words reaches.
int _unitAtWords(ReadingLayout layout, int from, int to, double fraction) {
  final words = layout.wordsBefore;
  if (words.length <= to || words[to] == words[from]) {
    return (from + ((to - from) * fraction).floor()).clamp(from, math.max(from, to - 1));
  }
  final want = words[from] + (words[to] - words[from]) * fraction;
  var lo = from, hi = to - 1;
  while (lo < hi) {
    final mid = (lo + hi + 1) >> 1;
    if (words[mid] <= want) {
      lo = mid;
    } else {
      hi = mid - 1;
    }
  }
  return lo;
}

// ---------------------------------------------------------------------------
// Putting them in the library

/// What an import of another app's backup did.
class ReaderImportReport {
  const ReaderImportReport({
    required this.app,
    required this.matched,
    required this.missingBooks,
    this.quotes = 0,
    this.bookmarks = 0,
    this.already = 0,
    this.notFound = 0,
    this.unplaced = 0,
    this.placesMoved = 0,
    this.placesKept = 0,
  });

  final String app;

  /// Books of the backup found here.
  final int matched;

  /// Names of the backup's books (with something in them) not in the library.
  final List<String> missingBooks;
  final int quotes;
  final int bookmarks;

  /// Highlights and bookmarks already here (imported before, or made here).
  final int already;

  /// Highlights whose words this edition's text does not have (or a note
  /// made without any).
  final int notFound;

  /// Bookmarks whose place cannot be found here.
  final int unplaced;

  /// Places moved on to where the other app was.
  final int placesMoved;

  /// Places left where they are: further on here than there.
  final int placesKept;

  String get summary {
    String n(int k, String one, [String? many]) => '$k ${k == 1 ? one : (many ?? '${one}s')}';
    if (matched == 0 && missingBooks.isEmpty) return 'No highlights, bookmarks or places in that $app backup.';
    final added = [
      if (quotes > 0) n(quotes, 'quote'),
      if (bookmarks > 0) n(bookmarks, 'bookmark'),
    ];
    return [
      if (matched > 0) '${n(matched, 'book')} matched.',
      if (added.isNotEmpty) 'Added ${added.join(' and ')}.' else if (matched > 0) 'No new quotes or bookmarks.',
      if (already > 0) '$already already here.',
      if (notFound > 0) "${n(notFound, 'highlight')} not found in the book's text (another edition?).",
      if (unplaced > 0) '${n(unplaced, 'bookmark')} could not be placed.',
      if (placesMoved > 0) '${n(placesMoved, 'book')} now open where you were in $app.',
      if (placesKept > 0) "${n(placesKept, 'place')} left as ${placesKept == 1 ? 'it is' : 'they are'}: you are further on here.",
      if (missingBooks.isNotEmpty)
        '${n(missingBooks.length, 'book')} not in your library: ${missingBooks.take(3).join(', ')}'
            '${missingBooks.length > 3 ? '…' : ''}. Add ${missingBooks.length == 1 ? 'it' : 'them'} first, then import again.',
    ].join(' ');
  }
}

/// Put [books], from [app]'s backup, into the library's books: each
/// highlight as a quote (its colour the nearest here, its note and when it
/// was made kept), each bookmark as a bookmark, and the place each was read
/// to, when that is further than the place here (a place is never moved
/// back: the further one wins, as a backup restored here does). Importing
/// the same backup again adds nothing twice.
Future<ReaderImportReport> importReaderBackup(
  LibraryStore store,
  List<ForeignBook> books, {
  required String app,
  void Function(String title, int done, int total)? onProgress,
}) async {
  final entries = (await store.index(all: true)).entries;
  final sizes = <String, int?>{};
  final hashes = <String, String?>{};
  int? sizeOf(LibraryEntry e) => sizes.putIfAbsent(e.id, () {
        try {
          final f = File(e.sourcePath);
          return e.sourcePath.isEmpty || !f.existsSync() ? null : f.lengthSync();
        } on FileSystemException {
          return null;
        }
      });
  String? md5Of(LibraryEntry e) => hashes.putIfAbsent(e.id, () {
        try {
          return md5.convert(File(e.sourcePath).readAsBytesSync()).toString();
        } on Object {
          return null;
        }
      });

  final useful = [for (final b in books) if (b.marks.isNotEmpty || (b.place != null && !b.place!.isEmpty)) b];
  final found = <String, ({LibraryEntry entry, List<ForeignBook> books})>{};
  final missing = <String>{};
  for (final b in useful) {
    final e = matchForeignBook(entries, b, sizeOf: sizeOf, md5Of: md5Of);
    if (e == null) {
      if (b.name.isNotEmpty) missing.add(b.name);
      continue;
    }
    found.putIfAbsent(e.id, () => (entry: e, books: [])).books.add(b);
  }

  var quotes = 0, bookmarks = 0, already = 0, notFound = 0, unplaced = 0, moved = 0, kept = 0, done = 0;
  final made = <Mark>[];
  final now = DateTime.now();
  var seq = 0;
  String newId() =>
      '${now.microsecondsSinceEpoch.toRadixString(36)}r${(seq++).toRadixString(36)}${math.Random().nextInt(1 << 16).toRadixString(36)}';

  for (final (:entry, books: list) in found.values) {
    onProgress?.call(entry.title, done++, found.length);
    final ReadingLayout layout;
    try {
      layout = await store.loadLayout(entry.id);
    } on Object {
      notFound += list.fold<int>(0, (n, b) => n + b.marks.length);
      continue;
    }
    if (layout.isEmpty) continue;
    final here = MarkStore.instance.forBook(entry.id);
    final keptQuotes = {for (final m in here) if (m.kind == MarkKind.quote) normaliseForMatch(m.text)};
    final keptBookmarks = {for (final m in here) if (m.kind == MarkKind.bookmark) unitAtCursor(layout.units, m.at)};

    Mark mark(MarkKind kind, int unit, int span, ForeignMark f) {
      final end = (unit + span).clamp(unit + 1, layout.units.length);
      final note = f.note?.trim();
      return Mark(
        id: newId(),
        bookId: entry.id,
        bookTitle: entry.title,
        kind: kind,
        at: cursorOf(layout.units[unit]),
        span: end - unit,
        text: [for (var u = unit; u < end; u++) layout.units[u].text].join(' '),
        chapter: layout.chapterTitle(layout.chapterOfUnit(unit)),
        note: note == null || note.isEmpty ? null : note,
        colour: kind == MarkKind.quote ? nearestMarkColour(f.colour) : MarkColour.accent,
        underline: kind == MarkKind.quote && f.underline,
        created: (f.added ?? now).toUtc(),
      );
    }

    // Highlights whose words are in the book once, where the other app
    // counted letters into a file: how its count differs from this book's.
    final plain = plainStarts(layout.units);
    final anchors = <LetterAnchor>[];
    for (final f in [for (final b in list) ...b.marks]) {
      final chapter = f.place?.chapter, offset = f.place?.chapterOffset;
      if (f.bookmark || chapter == null || offset == null || !foundOnce(layout.units, f.text)) continue;
      final found = findIn(layout.units, f.text);
      if (found == null) continue;
      final section = layout.units[found.unit].sectionIndex;
      final sectionStart = plain[layout.units.indexWhere((u) => u.sectionIndex == section)];
      anchors.add((chapter: chapter, offset: offset, delta: found.at - sectionStart - offset));
    }

    for (final f in [for (final b in list) ...b.marks]) {
      if (f.bookmark) {
        int? unit;
        if (f.text.trim().isNotEmpty) unit = placeIn(layout.units, f.text)?.unit;
        if (unit == null && f.place != null) unit = unitOfPlace(layout, f.place!);
        if (unit == null) {
          unplaced++;
        } else if (!keptBookmarks.add(unit)) {
          already++;
        } else {
          made.add(mark(MarkKind.bookmark, unit, 1, f));
          bookmarks++;
        }
        continue;
      }
      if (f.text.trim().isEmpty) {
        // A note made without a highlight: nothing to place it by.
        notFound++;
        continue;
      }
      final near = f.place;
      final place = findIn(
        layout.units,
        f.text,
        cost: near == null
            ? null
            : nearCost(
                layout,
                near,
                starts: plain,
                shift: near.chapter == null || near.chapterOffset == null
                    ? 0
                    : letterDrift(anchors, near.chapter!, near.chapterOffset!),
              ),
      );
      if (place == null) {
        notFound++;
        continue;
      }
      final m = mark(MarkKind.quote, place.unit, place.span, f);
      if (keptQuotes.contains(normaliseForMatch(m.text)) || keptQuotes.contains(normaliseForMatch(f.text))) {
        already++;
        continue;
      }
      keptQuotes.add(normaliseForMatch(m.text));
      made.add(m);
      quotes++;
    }

    // The place: the furthest of the backup's for this book, if further
    // than here.
    int? furthest;
    for (final b in list) {
      final p = b.place;
      final u = p == null || p.isEmpty ? null : unitOfPlace(layout, p);
      if (u != null && (furthest == null || u > furthest)) furthest = u;
    }
    if (furthest != null) {
      final progress = progressFraction(layout.units, furthest);
      final hereUnit = layout.unitForCursor(entry.cursor, saved: entry.openedAt != null || entry.progress > 0);
      if (furthest <= hereUnit) {
        if (entry.openedAt != null || entry.progress > 0) kept++;
      } else {
        await store.saveCursor(entry.id, cursorOf(layout.units[furthest]), progress,
            where: layout.chapterTitle(layout.chapterOfUnit(furthest)));
        moved++;
      }
    }
  }
  await MarkStore.instance.addAll(made);
  if (moved > 0) await store.settlePlaces();
  return ReaderImportReport(
    app: app,
    matched: found.length,
    missingBooks: missing.toList()..sort(),
    quotes: quotes,
    bookmarks: bookmarks,
    already: already,
    notFound: notFound,
    unplaced: unplaced,
    placesMoved: moved,
    placesKept: kept,
  );
}
