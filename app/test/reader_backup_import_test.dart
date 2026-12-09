// Another reading app's backup (ReadEra, Moon+ Reader) brought in: its
// books found here, their highlights placed as quotes in the nearest colour,
// bookmarks kept, and the place moved on only where the other app was
// further. Importing twice adds nothing twice.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show md5;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show BlockRole, ReadingCursor, Speakable;
import 'package:tomevoice_spike/highlight_import.dart' show findIn, foundOnce, placeIn, plainStarts;
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/reader_backup_import.dart';
import 'package:tomevoice_spike/speech_service.dart';

import 'fixtures/reader_backups.dart';

void main() {
  group('colours', () {
    test('each to the nearest highlighter colour here; reds, purples and greys to the accent', () {
      expect(nearestMarkColour(0xFFFFEB3B), MarkColour.yellow); // yellow
      expect(nearestMarkColour(0xFFFF9800), MarkColour.yellow); // orange
      expect(nearestMarkColour(0xFF4CAF50), MarkColour.green);
      expect(nearestMarkColour(0xFF8BC34A), MarkColour.green); // light green
      expect(nearestMarkColour(0xFF2196F3), MarkColour.blue);
      expect(nearestMarkColour(0xFF00BCD4), MarkColour.blue); // cyan
      expect(nearestMarkColour(0xFFF44336), MarkColour.red);
      expect(nearestMarkColour(0xFFE91E63), MarkColour.red); // pink
      expect(nearestMarkColour(0xFF9C27B0), MarkColour.violet); // purple
      expect(nearestMarkColour(0xFF9E9E9E), MarkColour.accent); // grey
      expect(nearestMarkColour(null), MarkColour.accent);
      // Without its alpha, as some apps keep it.
      expect(nearestMarkColour(0xFFEB3B), MarkColour.yellow);
    });

    // As a real Moon+ Reader backup (free app, December 2026) kept them: its
    // light blue half see-through, its orange as a signed 32-bit number, and
    // the place "chapter@part#letter:percent%".
    test("Moon+ Reader's own values, from a real backup", () {
      expect(nearestMarkColour(1996532479), MarkColour.blue); // 0x7700AAFF
      expect(nearestMarkColour(-28160), MarkColour.yellow); // 0xFFFF9200
      expect(moonPlace('5@0#5484:2.1%')!.fraction, closeTo(0.021, 1e-9));
      final b = moonBookmark('(2.1%) felt the smallest interest, and from none received either attention or '
          'pleasure. Miss Bennet he...');
      expect(b.bookmark, isTrue);
      expect(b.text, 'felt the smallest interest, and from none received either attention or pleasure. Miss Bennet he');
      expect(b.place!.fraction, closeTo(0.021, 1e-9));
      expect(moonBookmark('No percentage here').place, isNull);
    });
  });

  group('a word found more than once', () {
    Speakable at(int section, int i, String text) => Speakable(
        sectionIndex: section, blockIndex: i, sentenceIndex: 0, text: text, role: BlockRole.paragraph, blockId: 's${section}b$i');
    final units = [
      at(1, 0, 'Nothing was certain.'),
      at(1, 1, 'It was not very far.'),
      at(1, 2, 'Another day came and went.'),
      at(1, 3, 'I will not admit that one speech is false.'),
      at(2, 0, 'She did not answer him.'),
    ];

    test('the first, with nothing to go by', () {
      expect(placeIn(units, 'not')?.unit, 0); // in "Nothing", as before
    });

    test('a whole word nearest where the other app said it was', () {
      // By sentence: the one nearest the place.
      expect(placeIn(units, 'not', cost: (u) => (u - 3).abs())?.unit, 3);
      expect(placeIn(units, 'not', cost: (u) => (u - 0).abs())?.unit, 1, reason: 'a whole word before part of one');
      // Moon+ Reader's way: letters into its file. "I will not" begins 70
      // letters into file 1; a file two off is far whatever its letters.
      int letters(int offset, int file) {
        var before = 0;
        final firstOf = <int, int>{};
        final starts = <int>[];
        for (var i = 0; i < units.length; i++) {
          firstOf.putIfAbsent(units[i].sectionIndex, () => before);
          starts.add(before);
          before += units[i].text.length + 1;
        }
        return placeIn(units, 'not', cost: (u) {
          final s = units[u].sectionIndex;
          if ((s - file).abs() > 1) return 1 << 40;
          return (starts[u] - firstOf[s]! - offset).abs();
        })!.unit;
      }

      expect(letters(70, 1), 3);
      expect(letters(5, 2), 4);
    });

    test("another app's letters, moved as the nearest highlight found for sure says", () {
      // Where words begin in the plain words looked through.
      expect(findIn(units, 'admit')!.at, plainStarts(units)[3] + 'i will not '.length);
      // A word in the book once places itself; one more than once does not,
      // and part of a longer word does not count.
      expect(foundOnce(units, 'admit'), isTrue);
      expect(foundOnce(units, 'not'), isFalse);
      expect(foundOnce(units, 'certain'), isTrue);
      expect(foundOnce(units, 'other'), isFalse, reason: 'only in "Another"');
      final anchors = <LetterAnchor>[
        (chapter: 1, offset: 100, delta: -20),
        (chapter: 1, offset: 900, delta: -60),
        (chapter: 2, offset: 50, delta: 5),
      ];
      // Between two: here 5 in 100 fewer letters than the other app counts.
      expect(letterDrift(anchors, 1, 850), -58);
      expect(letterDrift(anchors, 1, 150), -23);
      // Past the last, and before the first, as the two nearest go on.
      expect(letterDrift(anchors, 1, 1000), -65);
      expect(letterDrift(anchors, 1, 0), -15);
      // One alone moves all alike.
      expect(letterDrift(anchors, 2, 4000), 5);
      expect(letterDrift(anchors, 3, 10), 0, reason: 'none in that file');
      // As on a real Moon+ Reader backup: "Swiftian quality" at 13369 and
      // "meanness" at 14229 there are 818 plain letters apart here, and the
      // note on "not" at 14736 belongs 482 past "meanness" ("I will not
      // admit"), not 608 ("should not wonder").
      final real = <LetterAnchor>[(chapter: 1, offset: 13369, delta: 0), (chapter: 1, offset: 14229, delta: -42)];
      expect(14736 + letterDrift(real, 1, 14736) - (14229 - 42), closeTo(482, 3));
    });
  });

  group('into the library', () {
    late Directory dir;
    late LibraryStore store;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('tv_reader_import');
      store = LibraryStore(dir);
      MarkStore.instance.reset();
    });

    tearDown(() {
      MarkStore.instance.reset();
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may still hold a file open; the temp folder is swept.
      }
    });

    PickedFile file(String name, String text) {
      final f = File('${dir.path}/incoming/${DateTime.now().microsecondsSinceEpoch}/$name')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
      return PickedFile(path: f.path, name: name);
    }

    test('found by title, by file name, or by file size; one not here is named', () async {
      final sea = await store.importFile(file('The Sea.md', seaBook));
      final entries = (await store.index(all: true)).entries;
      int? sizeOf(LibraryEntry e) => File(e.sourcePath).lengthSync();
      expect(matchForeignBook(entries, const ForeignBook(title: 'The Sea'), sizeOf: sizeOf)?.id, sea.id);
      expect(matchForeignBook(entries, const ForeignBook(title: '', fileName: '/sdcard/Books/The_Sea.md'))?.id, sea.id);
      final size = File(sea.sourcePath).lengthSync();
      expect(matchForeignBook(entries, ForeignBook(title: 'Untitled', fileName: 'x.md', fileSize: size), sizeOf: sizeOf)?.id,
          sea.id);
      expect(matchForeignBook(entries, const ForeignBook(title: 'Dune', fileName: 'Dune.epub', fileSize: 12), sizeOf: sizeOf),
          isNull);
    });

    test('highlights as quotes with colour, note and date; bookmarks; the place moved on; twice adds nothing', () async {
      final sea = await store.importFile(file('The Sea.md', seaBook));
      final books = [
        ForeignBook(
          title: 'The Sea',
          marks: [
            ForeignMark(
                bookmark: false,
                text: 'Nobody on the shore had seen the strange ship before.',
                note: 'Whose ship?',
                colour: 0xFF8BC34A,
                added: DateTime.utc(2021, 3, 4)),
            const ForeignMark(bookmark: false, text: 'It came closer with every hour.', colour: 0xFFFFEB3B, underline: true),
            const ForeignMark(bookmark: false, text: 'Words this edition does not have.'),
            const ForeignMark(bookmark: true, place: ForeignPlace(chapter: 1, chapterFraction: 0.9)),
          ],
          place: const ForeignPlace(fraction: 0.6),
        ),
        const ForeignBook(title: 'Dune', author: 'Frank Herbert', marks: [ForeignMark(bookmark: false, text: 'Fear is the mind-killer.')]),
      ];
      final first = await importReaderBackup(store, books, app: 'ReadEra');
      expect(first.matched, 1);
      expect(first.quotes, 2);
      expect(first.bookmarks, 1);
      expect(first.notFound, 1);
      expect(first.placesMoved, 1);
      expect(first.missingBooks, ['Dune']);
      expect(first.summary, contains('1 book not in your library: Dune'));

      final marks = MarkStore.instance.forBook(sea.id);
      final ship = marks.firstWhere((m) => m.text.contains('strange ship'));
      expect(ship.kind, MarkKind.quote);
      expect(ship.colour, MarkColour.green);
      expect(ship.note, 'Whose ship?');
      expect(ship.created, DateTime.utc(2021, 3, 4));
      expect(ship.chapter, 'Chapter 1');
      expect(marks.firstWhere((m) => m.text.startsWith('It came')).colour, MarkColour.yellow);
      expect(marks.firstWhere((m) => m.text.startsWith('It came')).underline, isTrue);
      expect(ship.underline, isFalse);
      final bookmark = marks.singleWhere((m) => m.kind == MarkKind.bookmark);
      expect(bookmark.chapter, 'Chapter 2');

      final moved = (await store.index(all: true)).entries.singleWhere((e) => e.id == sea.id);
      expect(moved.progress, greaterThan(0.4));
      expect(moved.where, isNotNull);

      final again = await importReaderBackup(store, books, app: 'ReadEra');
      expect(again.quotes, 0);
      expect(again.bookmarks, 0);
      expect(again.already, 3);
      expect(again.placesMoved, 0);
      expect(again.placesKept, 1);
      expect(MarkStore.instance.forBook(sea.id), hasLength(3));
    });

    test('a place behind the one here is left where it is', () async {
      final sea = await store.importFile(file('The Sea.md', seaBook));
      final layout = await store.loadLayout(sea.id);
      final last = layout.units.length - 1;
      final at = layout.units[last];
      await store.saveCursor(
          sea.id, ReadingCursor(sectionIndex: at.sectionIndex, blockIndex: at.blockIndex, sentenceIndex: at.sentenceIndex), 1.0);
      final report = await importReaderBackup(
          store, const [ForeignBook(title: 'The Sea', place: ForeignPlace(fraction: 0.2))],
          app: 'Moon+ Reader');
      expect(report.placesMoved, 0);
      expect(report.placesKept, 1);
      expect(report.summary, contains('you are further on here'));
      final entry = (await store.index(all: true)).entries.singleWhere((e) => e.id == sea.id);
      expect(entry.progress, 1.0);
    });

    test("a ReadEra backup end to end, found by its file's size and MD5 when its title is another", () async {
      final sea = await store.importFile(file('The Sea.md', seaBook));
      final bytes = File(sea.sourcePath).readAsBytesSync();
      final doc = readEraSea(size: bytes.length, md5: md5.convert(bytes).toString());
      final renamed = {
        ...doc,
        'data': {...(doc['data']! as Map), 'doc_title': 'La Mer', 'doc_file_name_title': 'la-mer'},
      };
      final path = '${dir.path}/ReadEra-Premium_2026-08-31_13.56.bak';
      File(path).writeAsBytesSync(readEraBackup([renamed]));
      final books = readReaderAppFile(ReaderApp.readEra, path, temp: dir);
      final report = await importReaderBackup(store, books, app: 'ReadEra');
      expect(report.matched, 1);
      expect(report.quotes, 2);
      expect(report.bookmarks, 1);
      expect(report.placesMoved, 1);
      expect(MarkStore.instance.forBook(sea.id).where((m) => m.kind == MarkKind.quote).map((m) => m.colour).toSet(),
          {MarkColour.green, MarkColour.yellow});
    });

    test('a Moon+ Reader backup end to end; twice adds nothing', () async {
      final sea = await store.importFile(file('The Sea.md', seaBook));
      final path = '${dir.path}/2026-12-01.mrpro';
      File(path).writeAsBytesSync(moonBackup(dir));
      final books = readReaderAppFile(ReaderApp.moonReader, path, temp: Directory('${dir.path}/incoming'));
      final first = await importReaderBackup(store, books, app: 'Moon+ Reader');
      expect(first.matched, 1);
      expect(first.quotes, 2);
      expect(first.bookmarks, 1);
      expect(first.placesMoved, 1);
      expect(first.missingBooks, ['Dune', 'notes & letters']);
      final marks = MarkStore.instance.forBook(sea.id);
      expect(marks.firstWhere((m) => m.text.contains('strange ship')).colour, MarkColour.green);
      expect(marks.firstWhere((m) => m.kind == MarkKind.bookmark).text, startsWith('At dusk'));
      // The database put beside to be read is gone.
      expect(Directory('${dir.path}/incoming').listSync().whereType<File>().where((f) => f.path.endsWith('.db')), isEmpty);

      final again = await importReaderBackup(store, readReaderAppFile(ReaderApp.moonReader, path, temp: dir), app: 'Moon+ Reader');
      expect(again.quotes + again.bookmarks + again.placesMoved, 0);
      expect(MarkStore.instance.forBook(sea.id), hasLength(3));
    });
  });

  group("ReadEra's backup", () {
    test('library.json: titles, authors, files, places, quotes with colour and note, bookmarks; removed docs left out', () {
      final books = readReadEraFile(readEraBackup([readEraSea(size: 4920, md5: 'ABCDEF0123456789ABCDEF0123456789'), readEraRemoved, readEraDune]));
      expect(books.map((b) => b.title), ['The Sea', 'Dune']);
      final sea = books.first;
      expect(sea.author, 'Ann Shore');
      expect(sea.fileName, 'Ann Shore - The Sea.epub');
      expect(sea.fileSize, 4920);
      expect(sea.fileMd5, 'abcdef0123456789abcdef0123456789');
      expect(sea.place?.fraction, 0.6);
      final quotes = sea.marks.where((m) => !m.bookmark).toList();
      expect(quotes.map((m) => (m.text, m.note)), [
        ('Nobody on the shore had seen the strange ship before.', 'Whose ship?'),
        ('It came closer with every hour.', null),
      ]);
      expect(nearestMarkColour(quotes.first.colour), MarkColour.green);
      expect(nearestMarkColour(quotes.last.colour), MarkColour.yellow);
      expect(quotes.first.added, DateTime.utc(2021, 3, 4));
      final bookmark = sea.marks.singleWhere((m) => m.bookmark);
      expect(bookmark.text, isEmpty, reason: '"Bookmark 1" is a label, not words of the book');
      expect(bookmark.place?.fraction, 0.95);
    });

    test('docs_1.json, docs_2.json…: the newer layout, read in order', () {
      final books = readReadEraFile(readEraBackupInParts([
        [readEraSea()],
        [readEraDune],
      ]));
      expect(books.map((b) => b.title), ['The Sea', 'Dune']);
    });

    test('its quotes shared as text', () {
      final books = readReadEraFile(readEraQuotesText.codeUnits);
      expect(books.single.title, 'The Sea');
      expect(books.single.author, 'Ann Shore');
      expect(books.single.marks.map((m) => (m.text, m.note)), [
        ('Nobody on the shore had seen the strange ship before.', 'Whose ship?'),
        ('It came closer with every hour.', null),
      ]);
    });

    test('a zip without a library, one cut short, and one locked with a password say so', () {
      expect(() => readReadEraFile(zipOf({'notes.txt': 'hello'.codeUnits})),
          throwsA(isA<ReaderBackupException>().having((e) => e.message, 'message', contains('not a ReadEra backup'))));
      final whole = readEraBackup([readEraSea()]);
      expect(() => readReadEraFile(whole.sublist(0, whole.length ~/ 2)),
          throwsA(isA<ReaderBackupException>().having((e) => e.message, 'message', contains('cut short'))));
      final locked = [...whole]..[6] |= 1;
      expect(() => readReadEraFile(locked),
          throwsA(isA<ReaderBackupException>().having((e) => e.message, 'message', contains('password'))));
    });
  });

  group("Moon+ Reader's backup", () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('tv_moon'));
    tearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Swept with the temp folder.
      }
    });

    test('files by _names.list: notes with colours, notes and bookmarks; authors; places from positions10.xml', () {
      final books = readMoonReaderFile(moonBackup(dir), temp: dir);
      final sea = books.firstWhere((b) => b.title == 'The Sea');
      expect(sea.author, 'Ann Shore');
      expect(sea.fileName, '/storage/emulated/0/Books/The Sea.epub');
      expect(sea.place?.fraction, closeTo(0.6, 1e-9));
      final quotes = sea.marks.where((m) => !m.bookmark).toList();
      expect(quotes.map((m) => (m.text, m.note)), [
        ('Nobody on the shore had seen the\nstrange ship before.', 'Whose ship?'),
        ('It came closer with every hour.', null),
      ]);
      expect(quotes.first.colour, 0xFF8BC34A);
      expect(quotes.last.colour, 0xFFFFFF00);
      expect([for (final q in quotes) q.underline], [false, true]);
      expect(quotes.first.added, DateTime.utc(2021, 3, 4));
      expect(sea.marks.singleWhere((m) => m.bookmark).text, 'At dusk its sails were the colour of rust.');
      expect(books.firstWhere((b) => b.title == 'Dune').marks.single.text, 'Fear is the mind-killer.');
      // A book with only a place; the PDF's view state beside it is none.
      final pdf = books.singleWhere((b) => b.fileName.contains('letters'));
      expect(pdf.place?.fraction, closeTo(0.041, 1e-9));
      expect(pdf.name, 'notes & letters');
    });

    test('the free app\'s package, and mrbooks.db chosen on its own', () {
      final free = readMoonReaderFile(moonBackup(dir, package: 'com.flyersoft.moonreader'), temp: dir);
      expect(free.map((b) => b.title), containsAll(['The Sea', 'Dune']));
      final db = readMoonReaderFile(moonDatabase(dir), temp: dir);
      expect(db.map((b) => b.title), ['The Sea', 'Dune']);
      expect(db.first.place, isNull);
    });

    test('places as Moon+ writes them', () {
      expect(moonPlace('4@0#2017:5.2%')?.fraction, closeTo(0.052, 1e-9));
      expect(moonPlace('17:4.1%')?.fraction, closeTo(0.041, 1e-9));
      expect(moonPlace('1499405761647*0@0#16087:54.7%')?.fraction, closeTo(0.547, 1e-9));
      expect(moonPlace('1.0#3600.0:0.0@false*19'), isNull);
      expect(moonPlace('0@0#0:0.0%'), isNull);
    });

    test('a database that is not SQLite (locked, or a newer layout) and one without notes say so plainly', () {
      expect(
          () => readMoonReaderFile(moonBackup(dir, database: List.filled(4096, 7)), temp: dir),
          throwsA(isA<ReaderBackupException>().having((e) => e.message, 'message', contains('locked or in a layout'))));
      final path = '${dir.path}/other.db';
      final db = sqlite3.open(path)..execute('CREATE TABLE things (name text)');
      db.close();
      expect(
          () => readMoonReaderFile(File(path).readAsBytesSync(), temp: dir),
          throwsA(isA<ReaderBackupException>().having((e) => e.message, 'message', contains('no notes'))));
      expect(() => readMoonReaderFile(List.filled(64, 0), temp: dir), throwsA(isA<ReaderBackupException>()));
    });

    test('its notes exported as .mrexpt, and shared as text', () {
      final books = readMoonReaderFile(moonExport.codeUnits, temp: dir);
      expect(books.single.title, 'The Sea');
      expect(books.single.marks.map((m) => (m.text, m.note, nearestMarkColour(m.colour))), [
        ('Nobody on the shore had seen the strange ship before.', 'Whose ship?', MarkColour.green),
        ('It came closer with every hour.', null, MarkColour.yellow),
      ]);
      const shared = 'The Sea (Highlight: 2, Note: 1)\n'
          '--------------------\n'
          '◆ Chapter 1\n'
          '◼︎ Nobody on the shore had seen the strange ship before.\n'
          'Whose ship?\n'
          '◆ Chapter 2\n'
          '◼︎ It came closer with every hour.\n';
      final text = readMoonReaderFile(utf8.encode(shared), temp: dir);
      expect(text.single.title, 'The Sea');
      expect(text.single.marks.map((m) => (m.text, m.note)), [
        ('Nobody on the shore had seen the strange ship before.', 'Whose ship?'),
        ('It came closer with every hour.', null),
      ]);
    });
  });
}
