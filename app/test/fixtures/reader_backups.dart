// Small backups made the way ReadEra and Moon+ Reader make theirs, as far
// as open-source tools that read real ones show (see
// lib/reader_backup_import.dart): built here, in the test, so that what each
// holds can be read beside what is expected of it.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:sqlite3/sqlite3.dart';

/// A short book, as Markdown: "The Sea.md".
const seaBook = '# Chapter 1\n'
    'The sea was calm that morning.\n\n'
    'Nobody on the shore had seen the strange ship before.\n\n'
    '# Chapter 2\n'
    'It came closer with every hour.\n\n'
    'By noon the harbour master was worried.\n\n'
    'At dusk its sails were the colour of rust.\n';

List<int> zipOf(Map<String, List<int>> files) {
  final zip = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    zip.addFile(ArchiveFile.bytes(key, value));
  }
  return ZipEncoder().encodeBytes(zip);
}

/// One ReadEra doc: The Sea, with two citations (one with a note), a
/// bookmark and a place 60% through.
Map<String, Object?> readEraSea({int size = 0, String md5 = ''}) => {
      'uri': 'sha-1:5a1d0e7c0f3b2a1e9d8c7b6a5f4e3d2c1b0a9f8e',
      'data': {
        'doc_title': 'The Sea',
        'doc_authors': 'Ann Shore',
        'doc_file_name_title': 'Ann Shore - The Sea',
        'doc_format': 'EPUB',
        'doc_file_size': size,
        'doc_md5': md5,
        'doc_active': 1,
        'doc_delete_time': 0,
        'doc_last_read_time': 1700000000000,
        'doc_position': jsonEncode({'ratio': 0.6, 'configHash': -166378613, 'page': 6, 'pagesCount': 10}),
      },
      'citations': [
        {
          'note_uri': '0b0e7a52-6d4c-4bb8-9a3c-1f6a1c5b2d11',
          'note_type': 3,
          'note_body': 'Nobody on the shore had seen the strange ship before.',
          'note_extra': 'Whose ship?',
          'note_mark': 1,
          'note_page': 1,
          'note_index': 0.25,
          'note_data': jsonEncode({'ratio': 0.25, 'page': 1, 'xPath': '/body/DocFragment[1]/body/p[2]/text().0'}),
          'note_insert_time': 1614816000000,
          'note_modified_time': 1614816000000,
        },
        {
          'note_uri': '7c2f0d1e-1a2b-4c3d-8e9f-0a1b2c3d4e5f',
          'note_type': 3,
          'note_body': 'It came closer with every hour.',
          'note_extra': '',
          'note_mark': 0,
          'note_insert_time': 1614902400000,
        },
      ],
      'bookmarks': [
        {
          'note_uri': '9d8c7b6a-5f4e-4d3c-2b1a-0f9e8d7c6b5a',
          'note_type': 2,
          'note_body': 'Bookmark 1',
          'note_extra': '',
          'note_data': jsonEncode({'ratio': 0.95, 'page': 9, 'pagesCount': 10}),
          'note_insert_time': 1614988800000,
        },
      ],
      'reviews': [],
      'links': [],
    };

/// A doc ReadEra removed (doc_delete_time set): left out.
const readEraRemoved = {
  'uri': 'sha-1:0000000000000000000000000000000000000000',
  'data': {'doc_title': 'Gone', 'doc_delete_time': 1700000000000},
  'citations': [
    {'note_body': 'Words of a removed book.', 'note_mark': 2},
  ],
};

/// A doc of a book not in the library.
const readEraDune = {
  'uri': 'sha-1:1111111111111111111111111111111111111111',
  'data': {
    'doc_title': 'Dune',
    'doc_authors': 'Frank Herbert',
    'doc_file_name_title': 'Dune',
    'doc_format': 'EPUB',
    'doc_file_size': 123456,
    'doc_position': '{"ratio":0.1}',
  },
  'citations': [
    {'note_body': 'Fear is the mind-killer.', 'note_mark': 2, 'note_insert_time': 1614816000000},
  ],
  'bookmarks': [],
};

/// ReadEra's older backup: library.json, with meta.json beside it.
List<int> readEraBackup(List<Map<String, Object?>> docs) => zipOf({
      'library.json': utf8.encode(jsonEncode({'docs': docs, 'colls': [], 'words': []})),
      'meta.json': utf8.encode(jsonEncode({'appname': 'ReadEra Premium - 24.01.10+1300'})),
      'prefs.xml': utf8.encode('<?xml version="1.0" encoding="utf-8"?><map></map>'),
    });

/// ReadEra's newer backup: docs_1.json, docs_2.json… each a list of docs.
List<int> readEraBackupInParts(List<List<Map<String, Object?>>> parts) => zipOf({
      for (final (i, docs) in parts.indexed) 'docs_${i + 1}.json': utf8.encode(jsonEncode(docs)),
      'colls.json': utf8.encode('[]'),
      'meta.json': utf8.encode(jsonEncode({'appname': 'ReadEra Premium - 26.09.29+2320'})),
    });

/// ReadEra's quotes of a book, shared as text.
const readEraQuotesText = 'The Sea\n'
    'Ann Shore\n'
    '\n'
    'Nobody on the shore had seen the strange ship before.\n'
    '--\n'
    'Whose ship?\n'
    '*****\n'
    'It came closer with every hour.\n';

/// Moon+ Reader's mrbooks.db, made in [dir]: notes (two highlights, a note
/// on one, a bookmark, a book not in the library) and books (the authors).
List<int> moonDatabase(Directory dir) {
  final path = '${dir.path}/mrbooks-${DateTime.now().microsecondsSinceEpoch}.db';
  final db = sqlite3.open(path);
  db.execute('CREATE TABLE notes (_id integer primary key autoincrement, book text, filename text, lowerFilename text, '
      'lastChapter NUMERIC, lastSplitIndex NUMERIC, lastPosition NUMERIC, highlightLength NUMERIC, '
      'highlightColor NUMERIC, time NUMERIC, bookmark text, note text, original text, underline NUMERIC, '
      'strikethrough NUMERIC, bak text)');
  db.execute('CREATE TABLE books (_id integer primary key autoincrement, book text, filename text, lowerFilename text, '
      'author text, description text, category text, thumbFile text, coverFile text, addTime NUMERIC, '
      'favorite text, downloadUrl text, rate text, bak1 text, bak2 text)');
  const sea = '/storage/emulated/0/Books/The Sea.epub';
  const dune = '/storage/emulated/0/Books/Dune.epub';
  final add = db.prepare('INSERT INTO notes (book, filename, lowerFilename, lastChapter, lastSplitIndex, lastPosition, '
      'highlightLength, highlightColor, time, bookmark, note, original, underline, strikethrough, bak) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)');
  // Green (0xFF8BC34A as a signed int), with a note; its words over a line
  // break, as Moon+ keeps one.
  add.execute(['The Sea', sea, sea.toLowerCase(), 0, 0, 31, 53, 0xFF8BC34A - 0x100000000, 1614816000000, '',
    'Whose ship?', 'Nobody on the shore had seen the<BR>strange ship before.', 0, 0, '']);
  // Yellow (-256), underlined.
  add.execute(['The Sea', sea, sea.toLowerCase(), 1, 0, 0, 31, -256, 1614902400000, '', '',
    'It came closer with every hour.', 1, 0, '']);
  // A bookmark: its words the start of the place it marks.
  add.execute(['The Sea', sea, sea.toLowerCase(), 1, 0, 70, 0, 0, 1614988800000, 'At dusk its sails were the colour of rust.',
    '', '', 0, 0, '']);
  add.execute(['Dune', dune, dune.toLowerCase(), 3, 0, 10, 24, -256, 1614816000000, '', '',
    'Fear is the mind-killer.', 0, 0, '']);
  add.close();
  db.execute("INSERT INTO books (book, filename, lowerFilename, author) VALUES ('The Sea', '$sea', '${sea.toLowerCase()}', 'Ann Shore')");
  db.close();
  final bytes = File(path).readAsBytesSync();
  File(path).deleteSync();
  return bytes;
}

/// Moon+ Reader's positions10.xml: The Sea 60% through, a PDF's page, and
/// the view state Moon+ keeps beside a PDF's place (not a place).
const moonPositionsXml = "<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n"
    '<map>\n'
    '    <string name="/storage/emulated/0/books/the sea.epub">1@0#12:60.0%</string>\n'
    '    <string name="/storage/emulated/0/books/notes &amp; letters.pdf">17:4.1%</string>\n'
    '    <string name="/storage/emulated/0/books/notes &amp; letters.pdfpdf">1.0#3600.0:0.0@false*19</string>\n'
    '</map>\n';

/// Moon+ Reader's backup: each file as "<package>/<n>.tag", their real
/// paths in "<package>/_names.list", a line each.
List<int> moonBackup(Directory dir, {List<int>? database, String package = 'com.flyersoft.moonreaderp'}) {
  final names = [
    '/data/data/$package/shared_prefs/${package}_preferences.xml',
    '/data/data/$package/databases/mrbooks.db-journal',
    '/data/data/$package/databases/mrbooks.db',
    '/data/data/$package/shared_prefs/positions10.xml',
  ];
  final contents = [
    utf8.encode('<map></map>'),
    <int>[],
    database ?? moonDatabase(dir),
    utf8.encode(moonPositionsXml),
  ];
  return zipOf({
    '$package/_names.list': utf8.encode(names.join('\n')),
    for (var i = 0; i < names.length; i++) '$package/${i + 1}.tag': contents[i],
  });
}

/// Moon+ Reader's notes of a book exported as .mrexpt: three lines of
/// settings, then each note's fields a line each, notes apart by "#".
const moonExport = '1\n'
    'indent:false\n'
    'trim:false\n'
    '#\n'
    '1\n'
    'The Sea\n'
    '/storage/emulated/0/Books/The Sea.epub\n'
    '/storage/emulated/0/books/the sea.epub\n'
    '0\n'
    '0\n'
    '31\n'
    '53\n'
    '-7617718\n'
    '1614816000000\n'
    '\n'
    'Whose ship?\n'
    'Nobody on the shore had seen the strange ship before.\n'
    '0\n'
    '0\n'
    '\n'
    '#\n'
    '2\n'
    'The Sea\n'
    '/storage/emulated/0/Books/The Sea.epub\n'
    '/storage/emulated/0/books/the sea.epub\n'
    '1\n'
    '0\n'
    '0\n'
    '31\n'
    '-256\n'
    '1614902400000\n'
    '\n'
    '\n'
    'It came closer with every hour.\n'
    '0\n'
    '0\n'
    '\n';
