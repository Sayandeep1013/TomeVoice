// Backup and restore, on folders in temp: the zip itself is written and read
// by Kotlin, so these cover what Dart does with an unpacked backup: point its
// paths at this phone's folder, replace the library, or add to it.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ReadingCursor;
import 'package:tomevoice_spike/ai/chat/chat_store.dart' show ChatStore;
import 'package:tomevoice_spike/ai/memory/series_store.dart' show SeriesStore;
import 'package:tomevoice_spike/app_update.dart';
import 'package:tomevoice_spike/backup.dart';
import 'package:tomevoice_spike/journal.dart' show JournalStore;
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/safe_file.dart';
import 'package:tomevoice_spike/sources/models.dart' show PluginInfo;
import 'package:tomevoice_spike/sources/source_store.dart';
import 'package:tomevoice_spike/stats.dart';
import 'package:tomevoice_spike/sync.dart';
import 'package:tomevoice_spike/vocabulary.dart' show VocabularyStore;

void main() {
  late Directory tmp;
  late Directory root;
  late Directory staging;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tv_backup');
    root = Directory('${tmp.path}/files')..createSync();
    staging = stagingDir(root)..createSync();
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  void put(Directory dir, String rel, Object json) {
    final f = File('${dir.path}/$rel')..createSync(recursive: true);
    f.writeAsStringSync(json is String ? json : jsonEncode(json));
  }

  Map<String, Object?> read(Directory dir, String rel) =>
      Map<String, Object?>.from(jsonDecode(File('${dir.path}/$rel').readAsStringSync()) as Map);

  Map<String, Object?> book(String id, {double progress = 0, String? category, String? root}) => {
        'id': id,
        'title': 'Book $id',
        'progress': progress,
        'cursor': {'sectionIndex': (progress * 10).round(), 'blockIndex': 0, 'sentenceIndex': 0},
        if (category != null) 'category': category,
        if (root != null) 'sourcePath': '$root/books/$id/source.epub',
      };

  StagedBackup staged({String from = '/old/files'}) => StagedBackup(
        staging,
        BackupInfo(format: backupFormat, created: DateTime(2026, 10, 24), root: from, books: 1, chapters: true),
      );

  test('paths are pointed at the folder the backup is restored into', () async {
    put(staging, 'library.json', {
      'books': [book('a', root: '/old/files')],
    });
    await checkStaged(staged(), root);
    final books = read(staging, 'library.json')['books'] as List;
    expect((books.single as Map)['sourcePath'], '${root.path}/books/a/source.epub');
  });

  test('a backup from a newer format is refused', () async {
    put(staging, 'library.json', {'books': []});
    final newer = StagedBackup(
      staging,
      BackupInfo(format: backupFormat + 1, created: DateTime(2026), root: '', books: 0, chapters: true),
    );
    expect(() => checkStaged(newer, root), throwsFormatException);
  });

  test('replace swaps the whole library and leaves nothing behind', () async {
    put(root, 'library.json', {
      'books': [book('mine')],
    });
    put(root, 'books/mine/cursor.json', {'x': 1});
    put(root, 'prefs.json', {'palette': 'forest'});
    put(staging, 'library.json', {
      'books': [book('theirs')],
    });
    put(staging, 'books/theirs/cursor.json', {'x': 2});
    put(staging, 'prefs.json', {'palette': 'ocean'});

    await replaceLibrary(root, staged());

    final books = read(root, 'library.json')['books'] as List;
    expect([for (final b in books) (b as Map)['id']], ['theirs']);
    expect(read(root, 'prefs.json')['palette'], 'ocean');
    expect(Directory('${root.path}/books/mine').existsSync(), isFalse);
    expect(staging.existsSync(), isFalse);
    expect(Directory('${root.path}/.before-restore').existsSync(), isFalse);
  });

  group('a replace stopped part way', () {
    void journal(Map<String, Object?> j) => put(root, '.restore-journal.json', j);

    test('is undone at the next start', () async {
      // Stopped after "books" went aside and the backup's list came in.
      put(root, '.before-restore/library.json', {
        'books': [book('mine')],
      });
      put(root, '.before-restore/books/mine/cursor.json', {'x': 1});
      put(root, 'prefs.json', {'palette': 'forest'});
      put(root, 'library.json', {
        'books': [book('theirs')],
      });
      journal({
        'aside': ['library.json', 'books', 'prefs.json'],
        'in': ['library.json'],
        'done': false,
      });

      await clearStaleRestore(root);

      expect([for (final b in read(root, 'library.json')['books'] as List) (b as Map)['id']], ['mine']);
      expect(read(root, 'books/mine/cursor.json')['x'], 1);
      expect(read(root, 'prefs.json')['palette'], 'forest', reason: 'never moved, so left alone');
      expect(Directory('${root.path}/.before-restore').existsSync(), isFalse);
      expect(File('${root.path}/.restore-journal.json').existsSync(), isFalse);
    });

    test('that got all the way through is finished', () async {
      put(root, '.before-restore/library.json', {
        'books': [book('mine')],
      });
      put(root, 'library.json', {
        'books': [book('theirs')],
      });
      journal({
        'aside': ['library.json'],
        'in': ['library.json'],
        'done': true,
      });

      await clearStaleRestore(root);

      expect([for (final b in read(root, 'library.json')['books'] as List) (b as Map)['id']], ['theirs']);
      expect(Directory('${root.path}/.before-restore').existsSync(), isFalse);
      expect(File('${root.path}/.restore-journal.json').existsSync(), isFalse);
    });

    test('by an older app is put back where nothing took its place, and never deleted', () async {
      // No journal: the hidden folder is the library as it was.
      put(root, '.before-restore/books/mine/cursor.json', {'x': 1});
      put(root, '.before-restore/library.json', {
        'books': [book('mine')],
      });
      put(root, 'library.json', {
        'books': [book('theirs')],
      });
      await clearStaleRestore(root);
      expect(read(root, 'books/mine/cursor.json')['x'], 1);
      // A replace now keeps what could not be put back, under another name.
      put(staging, 'library.json', {
        'books': [book('new')],
      });
      await replaceLibrary(root, staged());
      final kept = root.listSync().map((e) => e.uri.pathSegments.lastWhere((s) => s.isNotEmpty));
      expect(kept.where((n) => n.startsWith('.before-restore-')), hasLength(1));
    });
  });

  group('while a restore is under way', () {
    tearDown(() {
      RestoreGate.open();
      MarkStore.instance.reset();
      StatsStore.instance.reset();
      ListeningPrefs.reset();
    });

    test('nothing is written into the library, and no sync starts', () async {
      const id = '0123456789abcdef';
      final store = LibraryStore(root);
      await MarkStore.instance.attach(root);
      await StatsStore.instance.attach(root);
      final prefs = await ListeningPrefs.load(root.path);
      prefs
        ..webdavOn = true
        ..webdavUrl = 'http://127.0.0.1:9/dav/';
      // As the restore shuts everything: the store held, and the gate shut.
      store.hold();
      await RestoreGate.close();
      await store.saveCursor(id, const ReadingCursor(blockIndex: 3), 0.5);
      await MarkStore.instance.add(
        bookId: id,
        bookTitle: 'A book',
        kind: MarkKind.quote,
        at: const ReadingCursor(blockIndex: 3),
        text: 'A line.',
      );
      StatsStore.instance.addTime(id, const Duration(minutes: 3), listening: true);
      await StatsStore.instance.flush();
      prefs.save();
      final sync = await BookSync.instance.syncNow(store: store);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(sync.problem, isNull, reason: 'not even tried');
      expect([for (final f in root.listSync(recursive: true)) if (f is File) f.path], isEmpty);
      expect(Directory('${root.path}/books').existsSync(), isFalse);
    });

    test('a write under way as it shuts lands first', () async {
      final index = File('${root.path}/library.json');
      final writing = writeSafely(index, '{"books": []}');
      await RestoreGate.close();
      expect(index.readAsStringSync(), '{"books": []}');
      await writing;
    });
  });

  group('a backup with a dot-file or dot-folder at its top', () {
    // As a crafted zip unpacks: the restore's own folder and journal.
    void crafted() {
      put(staging, 'library.json', {
        'books': [book('theirs')],
      });
      put(staging, '.before-restore/library.json', {'books': []});
      put(staging, '.restore-journal.json', {
        'aside': [],
        'in': ['books', 'library.json'],
        'done': false,
      });
    }

    test('is refused', () async {
      crafted();
      await expectLater(checkStaged(staged(), root), throwsA(isA<FormatException>()));
    });

    test('never makes a replace delete the library: none is brought in', () async {
      put(root, 'library.json', {
        'books': [book('mine')],
      });
      put(root, 'books/mine/cursor.json', {'x': 1});
      crafted();
      await replaceLibrary(root, staged());
      expect([for (final b in read(root, 'library.json')['books'] as List) (b as Map)['id']], ['theirs']);
      expect(Directory('${root.path}/.before-restore').existsSync(), isFalse);
      expect(File('${root.path}/.restore-journal.json').existsSync(), isFalse);
    });

    test('an undo never deletes the folder the library was moved aside to', () async {
      put(root, '.before-restore/library.json', {
        'books': [book('mine')],
      });
      put(root, '.before-restore/books/mine/cursor.json', {'x': 1});
      put(root, 'library.json', {
        'books': [book('theirs')],
      });
      put(root, '.restore-journal.json', {
        'aside': ['library.json', 'books'],
        'in': ['.before-restore', 'library.json'],
        'done': false,
      });
      await clearStaleRestore(root);
      expect([for (final b in read(root, 'library.json')['books'] as List) (b as Map)['id']], ['mine']);
      expect(read(root, 'books/mine/cursor.json')['x'], 1);
      expect(Directory('${root.path}/.before-restore').existsSync(), isFalse);
    });
  });

  test('a backup whose books do not read as the library reads them is refused', () async {
    put(staging, 'library.json', {
      'books': [
        {'id': 'b${'0' * 15}', 'title': 'Odd', 'progress': 'half'},
      ],
    });
    await expectLater(checkStaged(staged(), root), throwsA(isA<FormatException>()));
  });

  test("replace keeps this phone's natural voices and its update choice", () async {
    put(root, 'library.json', {
      'books': [book('mine')],
    });
    put(root, 'voices/piper-en_US-kristin-medium/tokens.txt', 'a 1');
    put(root, 'app_update.json', {'check': false});
    put(staging, 'library.json', {
      'books': [book('theirs')],
    });
    // A backup made before voices were left out still has some.
    put(staging, 'voices/piper-en_US-ryan-high/tokens.txt', 'b 2');

    await replaceLibrary(root, staged());

    expect(File('${root.path}/voices/piper-en_US-kristin-medium/tokens.txt').readAsStringSync(), 'a 1');
    expect(Directory('${root.path}/voices/piper-en_US-ryan-high').existsSync(), isFalse);
    expect(read(root, 'app_update.json')['check'], false);
    expect(staging.existsSync(), isFalse);
  });

  test("replace keeps this phone's OCR language data and the scan it is reading", () async {
    put(root, 'library.json', {
      'books': [book('mine')],
    });
    put(root, 'ocr/tessdata/ben.traineddata', 'model');
    put(root, 'ocr/jobs/scan/pages/0.txt', 'page one');
    put(staging, 'library.json', {
      'books': [book('theirs')],
    });
    // A backup never carries any (LibraryBackup.kt leaves ocr/ out); one
    // that did is not taken.
    put(staging, 'ocr/tessdata/hin.traineddata', 'other');

    await replaceLibrary(root, staged());

    expect(File('${root.path}/ocr/tessdata/ben.traineddata').readAsStringSync(), 'model');
    expect(File('${root.path}/ocr/jobs/scan/pages/0.txt').readAsStringSync(), 'page one');
    expect(File('${root.path}/ocr/tessdata/hin.traineddata').existsSync(), isFalse);
    expect([for (final b in read(root, 'library.json')['books'] as List) (b as Map)['id']], ['theirs']);
  });

  test('every backup leaves out just what a restore keeps on the phone', () {
    // LibraryBackup.kt writes the zip (by hand and automatic): its
    // KEPT_ON_PHONE must name what keptOnPhone does, or a backup carries a
    // phone's own file (the tap log did) or leaves out one it should carry.
    // Tests run in app/, as launcher_icon_test reads the res folder.
    const dir = 'android_overlay/app/src/main/kotlin/app/tomevoice/tomevoice_spike';
    final kotlin = File('$dir/LibraryBackup.kt').readAsStringSync();
    final list = RegExp(r'val KEPT_ON_PHONE = setOf\(([^)]*)\)').firstMatch(kotlin);
    if (list == null) fail('KEPT_ON_PHONE not found in LibraryBackup.kt');
    String name(String item) {
      final quoted = RegExp(r'^"([^"]*)"$').firstMatch(item);
      if (quoted != null) return quoted[1]!;
      // A constant of another file, such as ErrorLog.FILE.
      final ref = RegExp(r'^(\w+)\.(\w+)$').firstMatch(item);
      if (ref == null) fail('cannot read $item in KEPT_ON_PHONE');
      final other = File('$dir/${ref[1]}.kt').readAsStringSync();
      final value = RegExp('const val ${ref[2]} = "([^"]*)"').firstMatch(other);
      if (value == null) fail('${ref[2]} not found in ${ref[1]}.kt');
      return value[1]!;
    }

    final names = [for (final item in list[1]!.split(',')) if (item.trim().isNotEmpty) name(item.trim())];
    expect(names, unorderedEquals(keptOnPhone));
  });

  test("every backup leaves out an audiobook's audio files, as a restore keeps them", () {
    // KEPT_IN_BOOKS in LibraryBackup.kt must name what keptInBooks does:
    // an audiobook's files are gigabytes, never in a backup (an automatic
    // one above all), and a replace keeps those on the phone.
    const dir = 'android_overlay/app/src/main/kotlin/app/tomevoice/tomevoice_spike';
    final kotlin = File('$dir/LibraryBackup.kt').readAsStringSync();
    final list = RegExp(r'val KEPT_IN_BOOKS = setOf\(([^)]*)\)').firstMatch(kotlin);
    if (list == null) fail('KEPT_IN_BOOKS not found in LibraryBackup.kt');
    final names = [
      for (final item in list[1]!.split(','))
        if (item.trim().isNotEmpty) RegExp(r'^"([^"]*)"$').firstMatch(item.trim())?[1] ?? 'unreadable: $item',
    ];
    expect(names, unorderedEquals(keptInBooks));
    expect(keptInBooks, contains('tracks'));
    // Left out by the book folder's own part, as skip() reads it.
    expect(kotlin, contains('it[2] in KEPT_IN_BOOKS'));
  });

  test("a replace keeps an audiobook's audio files on the phone; its place is the backup's", () async {
    put(root, 'library.json', {
      'books': [book('heard'), book('gone')],
    });
    put(root, 'books/heard/audiobook.json', {'title': 'Mine'});
    put(root, 'books/heard/tracks/001.mp3', 'audio');
    put(root, 'books/gone/tracks/001.mp3', 'gone too');
    put(staging, 'library.json', {
      'books': [book('heard', progress: 0.5), book('away')],
    });
    // The backup has its audiobook.json, never its files.
    put(staging, 'books/heard/audiobook.json', {'title': 'Theirs'});
    put(staging, 'books/away/audiobook.json', {'title': 'Away'});

    await replaceLibrary(root, staged());

    expect(File('${root.path}/books/heard/tracks/001.mp3').readAsStringSync(), 'audio');
    expect(read(root, 'books/heard/audiobook.json')['title'], 'Theirs');
    expect(((read(root, 'library.json')['books'] as List).first as Map)['progress'], 0.5);
    expect(Directory('${root.path}/books/away/tracks').existsSync(), isFalse,
        reason: 'not on this phone: shown so until added again');
    expect(Directory('${root.path}/books/gone').existsSync(), isFalse, reason: 'a book the backup lacks goes');
  });

  test("Android's own backup and phone-to-phone transfer never take keys or caches", () {
    const dir = 'android_overlay/app/src/main/res/xml';
    final rules = File('$dir/data_extraction_rules.xml').readAsStringSync();
    final full = File('$dir/backup_rules.xml').readAsStringSync();
    String section(String text, String tag) {
      final m = RegExp('<$tag>(.*?)</$tag>', dotAll: true).firstMatch(text);
      if (m == null) fail('<$tag> not found');
      return m[1]!;
    }

    List<(String, String, String)> rows(String text) => [
          for (final m in RegExp(r'<(include|exclude) domain="(\w+)" path="([^"]+)"').allMatches(text))
            (m[1]!, m[2]!, m[3]!),
        ];

    // Cloud backup (and Android 11's) name what they take: only includes,
    // and no cache or key among them.
    const caches = ['elevenlabs/', 'cloud_voices/', 'memory_series/', 'incoming/', '.restore/', 'voices/'];
    for (final text in [section(rules, 'cloud-backup'), section(full, 'full-backup-content')]) {
      final taken = rows(text);
      expect(taken.every((r) => r.$1 == 'include'), isTrue);
      for (final r in taken) {
        expect(caches.any((c) => r.$3.startsWith(c)) || r.$3.startsWith('.'), isFalse, reason: r.$3);
      }
      expect([for (final r in taken) r.$3], containsAll(['journal.json', 'marks.json', 'vocabulary.json', 'chats/']));
    }

    // A transfer takes everything else: the keys and the caches stay out,
    // where the library is and in the app's own storage.
    final left = rows(section(rules, 'device-transfer'));
    expect(left.every((r) => r.$1 == 'exclude'), isTrue);
    for (final key in ['.secrets.json', '.ai_usage.json', '.ai_log.json', 'sources/cookies.json']) {
      expect(left, contains(('exclude', 'file', key)));
    }
    for (final cache in ['elevenlabs/', 'cloud_voices/', 'memory_series/', 'incoming/', '.restore/']) {
      expect(left, containsAll([('exclude', 'file', cache), ('exclude', 'external', cache)]), reason: cache);
    }
  });

  test('add keeps my books, adds theirs, and keeps the further place', () async {
    put(root, 'library.json', {
      'categories': [
        {'id': 'reading', 'name': 'Reading'},
      ],
      'books': [book('both', progress: 0.2), book('mine', progress: 0.5)],
    });
    put(root, 'books/both/cursor.json', {'progress': 0.2});
    put(root, 'books/both/ch/1.json', {'n': 'mine'});
    put(root, 'prefs.json', {'palette': 'forest'});

    put(staging, 'library.json', {
      'categories': [
        {'id': 'r2', 'name': 'reading'},
        {'id': 'later', 'name': 'Later'},
      ],
      'books': [
        book('both', progress: 0.7, category: 'r2'),
        book('theirs', category: 'later'),
      ],
    });
    put(staging, 'books/both/cursor.json', {'progress': 0.7});
    put(staging, 'books/both/ch/1.json', {'n': 'theirs'});
    put(staging, 'books/both/ch/2.json', {'n': 'theirs'});
    put(staging, 'books/theirs/cursor.json', {'progress': 0});
    put(staging, 'prefs.json', {'palette': 'ocean'});

    final report = await addToLibrary(root, staged());

    expect(report.added, 1);
    expect(report.updated, 1);
    final index = read(root, 'library.json');
    final byId = {for (final b in index['books'] as List) (b as Map)['id']: b};
    expect(byId.keys, unorderedEquals(['both', 'mine', 'theirs']));
    expect(byId['both']!['progress'], 0.7);
    expect(read(root, 'books/both/cursor.json')['progress'], 0.7);
    // A chapter already here stays; a missing one is added.
    expect(read(root, 'books/both/ch/1.json')['n'], 'mine');
    expect(read(root, 'books/both/ch/2.json')['n'], 'theirs');
    expect(File('${root.path}/books/theirs/cursor.json').existsSync(), isTrue);
    // "reading" is the same shelf as "Reading"; "Later" is new.
    final cats = [for (final c in index['categories'] as List) (c as Map)['name']];
    expect(cats, ['Reading', 'Later']);
    expect(byId['theirs']!['category'], 'later');
    // Settings stay this phone's.
    expect(read(root, 'prefs.json')['palette'], 'forest');
    expect(staging.existsSync(), isFalse);
  });

  group('add brings what the books came with', () {
    Map<String, Object?> mark(String id, String created) => {
          'id': id,
          'book': 'b1',
          'bookTitle': 'Book',
          'kind': 'quote',
          'at': {'sectionIndex': 0, 'blockIndex': 0, 'sentenceIndex': 0},
          'text': 'A line.',
          'created': created,
        };

    void stage() {
      staging.createSync(recursive: true);
      put(staging, 'library.json', {'books': []});
      put(staging, 'marks.json', [mark('q-old', '2026-09-01T10:00:00.000'), mark('q-new', '2026-10-20T10:00:00.000')]);
      put(staging, 'stats.json', {
        'goalMinutes': 20,
        'days': {
          '2026-10-01': {'listen': 600000, 'books': {'b1': 600000}},
          '2026-10-02': {'listen': 60000},
        },
      });
      put(staging, 'rules.json', {
        'say': [
          {'from': 'Sunny', 'to': 'Sonny'},
          {'from': 'Klein', 'to': 'Kline', 'book': 'b1'},
        ],
        'skip': [
          {'text': 'Read at site X'},
        ],
      });
      put(staging, 'prefs.json', {'palette': 'ocean'});
    }

    setUp(() {
      put(root, 'library.json', {'books': []});
      put(root, 'marks.json', [mark('q-mine', '2026-10-10T10:00:00.000')]);
      put(root, 'stats.json', {
        'days': {
          '2026-10-02': {'listen': 120000, 'read': 5000},
        },
      });
      put(root, 'rules.json', {
        'say': [
          {'from': 'sunny', 'to': 'Sun-ee'},
        ],
      });
      put(root, 'prefs.json', {'palette': 'forest'});
      stage();
    });

    test('quotes, days of stats and reading rules, each once', () async {
      final report = await addToLibrary(root, staged());
      expect(report.marks, 2);
      expect(report.days, 1, reason: 'one new day; the day on both had less listening there');
      expect(report.rules, 2, reason: "this phone's own fix for Sunny wins");
      final marks = [for (final m in jsonDecode(File('${root.path}/marks.json').readAsStringSync()) as List) (m as Map)['id']];
      expect(marks, ['q-new', 'q-mine', 'q-old'], reason: 'newest first');
      final days = read(root, 'stats.json')['days'] as Map;
      expect((days['2026-10-01'] as Map)['listen'], 600000);
      expect((days['2026-10-02'] as Map)['listen'], 120000);
      expect((days['2026-10-02'] as Map)['read'], 5000);
      expect(read(root, 'stats.json')['goalMinutes'], 20);
      final rules = read(root, 'rules.json');
      expect([for (final r in rules['say'] as List) (r as Map)['to']], ['Sun-ee', 'Kline']);
      expect((rules['skip'] as List).single, {'text': 'Read at site X'});
      expect(read(root, 'prefs.json')['palette'], 'forest');
      expect(addSummary(report),
          'Added 2 quotes and bookmarks, 2 reading rules and 1 day of stats from the backup.');

      // The same backup added again counts nothing twice.
      stage();
      final again = await addToLibrary(root, staged());
      expect((again.marks, again.days, again.rules), (0, 0, 0));
      expect((read(root, 'stats.json')['days'] as Map)['2026-10-01'], {'listen': 600000, 'books': {'b1': 600000}});
      expect(addSummary(again), 'Nothing new to add from the backup.');
    });

    test('a rule here in another case, or with a space more, is not taken again', () async {
      put(root, 'rules.json', {
        'say': [
          {'from': 'sunny', 'to': 'Sun-ee'},
          {'from': 'klein', 'to': 'Kline', 'book': 'b1'},
        ],
        'skip': [
          {'text': 'read at site x'},
        ],
      });
      final report = await addToLibrary(root, staged());
      expect(report.rules, 0);
      expect((read(root, 'rules.json')['skip'] as List).single, {'text': 'read at site x'});
    });

    test('a quote that does not read as one is not added', () async {
      put(staging, 'marks.json', [
        mark('q-good', '2026-10-20T10:00:00.000Z'),
        {...mark('q-bad', '2026-10-21T10:00:00.000Z'), 'text': 7},
        {'id': 'q-shapeless'},
      ]);
      final report = await addToLibrary(root, staged());
      expect(report.marks, 1);
      final marks = [for (final m in jsonDecode(File('${root.path}/marks.json').readAsStringSync()) as List) (m as Map)['id']];
      expect(marks, ['q-good', 'q-mine']);
    });

    test("the backup's settings only when asked", () async {
      final report = await addToLibrary(root, staged(), settings: true);
      expect(report.settings, isTrue);
      expect(read(root, 'prefs.json')['palette'], 'ocean');
      expect(addSummary(report), endsWith("The backup's settings are in use."));
    });

    test('the summary is there once, after the app starts again', () async {
      await saveRestoreReport(root, 'Added 2 books from the backup.');
      expect(await takeRestoreReport(root), 'Added 2 books from the backup.');
      expect(await takeRestoreReport(root), isNull);
    });
  });

  test("add puts both phones' tags on a book in both; a series given here stays, one missing comes", () async {
    put(root, 'library.json', {
      'books': [
        {...book('both'), 'tags': ['Fantasy', 'Mine'], 'series': 'Saga', 'seriesIndex': 2},
        // Taken out of its series here: it stays out.
        {...book('cleared'), 'series': ''},
        book('bare'),
      ],
    });
    put(staging, 'library.json', {
      'books': [
        {...book('both'), 'tags': ['fantasy', 'Theirs'], 'series': 'Other Saga', 'seriesIndex': 5, 'print': 'AAAA'},
        {...book('cleared'), 'series': 'Back Again', 'seriesIndex': 1},
        {...book('bare'), 'series': 'Found There', 'seriesIndex': 3, 'tags': ['Lent']},
        {...book('new'), 'tags': ['Brought'], 'series': 'New Saga', 'seriesIndex': 1},
      ],
    });

    final report = await addToLibrary(root, staged());

    final byId = {for (final b in read(root, 'library.json')['books'] as List) (b as Map)['id']: b};
    expect(byId['both']!['tags'], ['Fantasy', 'Mine', 'Theirs'], reason: 'each tag once, as spelled here');
    expect((byId['both']!['series'], byId['both']!['seriesIndex']), ('Saga', 2));
    expect(byId['both']!['print'], 'AAAA', reason: 'a print of the same text, made there');
    expect((byId['cleared']!['series'], byId['cleared']!.containsKey('seriesIndex')), ('', false));
    expect((byId['bare']!['series'], byId['bare']!['seriesIndex']), ('Found There', 3));
    expect(byId['bare']!['tags'], ['Lent']);
    expect(byId['new']!['tags'], ['Brought']);
    expect(byId['new']!['series'], 'New Saga');
    expect(report.updated, 2, reason: 'the two books given something; the one left alone is not');

    // As the library reads it.
    final entries = {for (final e in await LibraryStore(root).list(all: true)) e.id: e};
    expect(entries['both']!.tags, ['Fantasy', 'Mine', 'Theirs']);
    expect(entries['cleared']!.seriesName, isNull);
    expect((entries['bare']!.seriesName, entries['bare']!.seriesIndex), ('Found There', 3.0));
  });

  test("the same backup added twice changes nothing the second time", () async {
    put(root, 'library.json', {
      'books': [
        {...book('both'), 'tags': ['Mine']},
      ],
    });
    Map<String, Object?> theirs() => {
          'books': [
            {...book('both'), 'tags': ['Theirs'], 'series': 'Saga', 'seriesIndex': 1},
          ],
        };
    put(staging, 'library.json', theirs());
    expect((await addToLibrary(root, staged())).updated, 1);
    staging.createSync(recursive: true);
    put(staging, 'library.json', theirs());
    expect((await addToLibrary(root, staged())).updated, 0);
    final both = (read(root, 'library.json')['books'] as List).single as Map;
    expect(both['tags'], ['Mine', 'Theirs']);
    expect(both['series'], 'Saga');
  });

  test('a secret shelf in a backup never merges into an open one here', () async {
    put(root, 'library.json', {
      'categories': [
        {'id': 'later', 'name': 'Later'},
      ],
      'books': [],
    });
    put(staging, 'library.json', {
      'categories': [
        {'id': 'later', 'name': 'Later', 'secret': true},
      ],
      'books': [book('hidden', category: 'later')],
    });
    await addToLibrary(root, staged());
    final index = read(root, 'library.json');
    final cats = [for (final c in index['categories'] as List) Map<String, Object?>.from(c as Map)];
    final secret = cats.singleWhere((c) => c['secret'] == true);
    expect(secret['id'], isNot('later'));
    expect(cats.where((c) => c['id'] == 'later').single['secret'], isNull);
    final hidden = (index['books'] as List).cast<Map>().singleWhere((b) => b['id'] == 'hidden');
    expect(hidden['category'], secret['id']);
  });

  group('add brings the sources the app lacks', () {
    Map<String, Object?> source(String id, String name) =>
        {'id': id, 'name': name, 'site': 'https://$id.example', 'version': '1.0.0', 'url': 'https://a/$id.js', 'repo': 'https://a/plugins.json'};

    /// The backup's sources/, as LibraryBackup.kt writes it: lists, what was
    /// installed and its settings (plugin code only in old backups).
    void stage() {
      staging.createSync(recursive: true);
      put(staging, 'library.json', {'books': []});
      put(staging, 'sources/installed.json', [source('royalroad', 'Royal Road'), source('novelbin', 'Novel Bin')]);
      put(staging, 'sources/repos.json', ['https://a/plugins.json', 'https://b/plugins.json']);
      put(staging, 'sources/plugins/novelbin.js', 'code');
      put(staging, 'sources/storage-novelbin.json', {'k': 1});
    }

    List<Object?> ids(List<PluginInfo> ps) => [for (final p in ps) p.id];

    setUp(() {
      put(root, 'library.json', {'books': []});
      stage();
    });

    test("into the store the app reads, open meanwhile: only what it lacks, and none the second time", () async {
      // The store lives in internal storage, not the library's folder (see
      // SourceStore.open): Add merged into the library's folder, which
      // nothing reads, and counted every source of the backup every time.
      final internal = Directory('${tmp.path}/internal');
      put(internal, 'sources/installed.json', [source('royalroad', 'Royal Road')]);
      put(internal, 'sources/repos.json', ['https://a/plugins.json']);
      put(internal, 'sources/moved.json', {'at': '2026-10-01T10:00:00.000'});
      final store = await SourceStore.inUse(internal, legacyRoot: root);
      expect(store.dir.path, '${internal.path}/sources');
      expect(ids(await store.installed()), ['royalroad'], reason: 'read, and kept in memory');
      final told = store.changes.value;

      final report = await addToLibrary(root, staged(), sources: store);

      expect(report.sources, 1, reason: 'Royal Road is installed already');
      expect(addSummary(report), 'Added 1 source from the backup.');
      expect(ids(await store.installed()), ['royalroad'], reason: 'nothing installed is lost or doubled');
      expect(ids(await store.restored()), ['novelbin'], reason: 'installed again from its list, never its code from the file');
      expect(await store.repos(), ['https://a/plugins.json', 'https://b/plugins.json']);
      expect(File('${store.dir.path}/storage-novelbin.json').existsSync(), isTrue);
      expect(File('${store.dir.path}/plugins/novelbin.js').existsSync(), isFalse);
      expect(Directory('${root.path}/sources').existsSync(), isFalse, reason: 'nothing left where nobody reads it');
      expect(store.changes.value, greaterThan(told), reason: 'the open store hears of it');

      stage();
      final again = await addToLibrary(root, staged(), sources: store);
      expect(again.sources, 0);
      expect(addSummary(again), 'Nothing new to add from the backup.');
      expect(ids(await store.restored()), ['novelbin'], reason: 'waiting once');
      expect(ids(await store.installed()), ['royalroad']);
    });

    test('with no store given, the one in the library\'s folder, the same way', () async {
      put(root, 'sources/installed.json', [source('royalroad', 'Royal Road')]);
      put(root, 'sources/repos.json', ['https://a/plugins.json']);
      expect((await addToLibrary(root, staged())).sources, 1);
      stage();
      expect((await addToLibrary(root, staged())).sources, 0, reason: 'Add twice: the second time adds no source');
      final store = SourceStore(root);
      expect(ids(await store.installed()), ['royalroad']);
      expect(ids(await store.restored()), ['novelbin']);
    });

    test('a store not moved out of the library\'s folder yet is the one there', () async {
      final internal = Directory('${tmp.path}/internal')..createSync();
      put(root, 'sources/installed.json', [source('royalroad', 'Royal Road')]);
      expect((await SourceStore.inUse(internal, legacyRoot: root)).dir.path, '${root.path}/sources');
      Directory('${root.path}/sources').deleteSync(recursive: true);
      expect((await SourceStore.inUse(internal, legacyRoot: root)).dir.path, '${internal.path}/sources');
    });
  });

  test('backup file names carry the date', () {
    expect(backupFileName(DateTime(2026, 3, 7)), 'TomeVoice-backup-2026-03-07.zip');
  });

  test('versions compare as numbers', () {
    expect(compareVersions('0.10.0', '0.9.9'), greaterThan(0));
    expect(compareVersions('0.6', '0.6.0'), 0);
    expect(compareVersions('0.5.1', '0.6.0'), lessThan(0));
    expect(compareVersions('1.0.0+7', '1.0.0'), 0);
  });

  test('a new version is offered until skipped, and Later waits three days', () async {
    const v5 = AppUpdate(version: '1.0.5', url: 'u', title: 't');
    const v6 = AppUpdate(version: '1.0.6', url: 'u', title: 't');
    final now = DateTime(2026, 10, 24, 18);
    expect(await AppUpdates.shouldOffer(root, v5, now: now), isTrue);

    await AppUpdates.putOff(root, v5, now: now);
    expect(await AppUpdates.shouldOffer(root, v5, now: now.add(const Duration(days: 2))), isFalse);
    expect(await AppUpdates.shouldOffer(root, v5, now: now.add(const Duration(days: 3))), isTrue);
    expect(await AppUpdates.shouldOffer(root, v6, now: now), isTrue, reason: 'a newer one is offered at once');
    expect(await AppUpdates.shouldOffer(root, v5, now: now.subtract(const Duration(days: 30))), isTrue,
        reason: 'a clock wound back does not put it off for ever');

    await AppUpdates.skip(root, v5);
    expect(await AppUpdates.shouldOffer(root, v5, now: now.add(const Duration(days: 30))), isFalse);
    expect(await AppUpdates.shouldOffer(root, v6, now: now), isTrue, reason: 'the next release asks again');
  });

  group('replace with a backup that left things out', () {
    Map<String, Object?> novel(List<String> paths) => {
          'plugin': {'id': 'p', 'name': 'P', 'site': 's', 'lang': 'English', 'version': '1', 'url': 'u'},
          'novel': {'path': '/n', 'name': 'N'},
          'chapters': [for (final p in paths) {'name': p, 'path': p}],
        };

    void mineWithSecret() {
      put(root, 'library.json', {
        'categories': [
          {'id': 'later', 'name': 'Later'},
          {'id': 'hush', 'name': 'Hush', 'secret': true},
        ],
        'books': [book('web'), book('gone'), book('hidden', category: 'hush')],
      });
      put(root, 'books/hidden/cursor.json', {'x': 'hidden'});
      put(root, 'books/gone/cursor.json', {'x': 'gone'});
      put(root, 'books/web/novel.json', novel(['/c0', '/c1', '/c2', '/c3']));
      put(root, 'books/web/ch/0.json', {'n': 'c0'});
      put(root, 'books/web/ch/2.json', {'n': 'c2'});
      put(root, 'books/web/ch/3.json', {'n': 'c3'});
      put(root, 'marks.json', [
        {'id': 'q-hidden', 'book': 'hidden', 'created': '2026-10-02T10:00:00.000'},
        {'id': 'q-web', 'book': 'web', 'created': '2026-10-01T10:00:00.000'},
      ]);
      put(root, 'journal.json', [
        {'id': 'j-hidden', 'book': 'hidden', 'created': '2026-10-03T10:00:00.000'},
      ]);
    }

    // As an automatic backup is by default: no secret shelf, no chapters;
    // the site put a chapter in at 2 since.
    void autoBackup() {
      put(staging, 'library.json', {
        'categories': [
          {'id': 'later', 'name': 'Later'},
        ],
        'books': [book('web')],
      });
      put(staging, 'books/web/novel.json', novel(['/c0', '/c1', '/new', '/c2']));
      put(staging, 'marks.json', [
        {'id': 'q-web', 'book': 'web', 'created': '2026-10-01T10:00:00.000'},
      ]);
    }

    StagedBackup lean() => StagedBackup(
          staging,
          BackupInfo(format: backupFormat, created: DateTime(2026, 10, 24), root: '/old/files', books: 1, chapters: false),
        );

    test('the confirm says what goes and what stays', () async {
      mineWithSecret();
      autoBackup();
      final p = await replacePreview(root, lean());
      expect((p.gone, p.secretKept, p.chaptersKept), (1, 1, true));
      final words = replaceWarning(made: '24 Oct 2026', gone: 1, secretKept: 1, chaptersKept: true);
      expect(words, contains("1 book on this phone that the backup doesn't have will be removed"));
      expect(words, contains('so yours (1 book) is kept'));
      expect(words, contains('downloaded chapters'));
    });

    test('keeps the secret shelf and the downloaded chapters the backup never had', () async {
      mineWithSecret();
      autoBackup();
      final r = await replaceLibrary(root, lean());
      expect(r.secretBooks, 1);
      expect(r.chapters, 1, reason: 'only chapter 0 is the same chapter in both lists');

      final index = read(root, 'library.json');
      final ids = [for (final b in index['books'] as List) (b as Map)['id']];
      expect(ids, ['web', 'hidden']);
      final cats = [for (final c in index['categories'] as List) Map<String, Object?>.from(c as Map)];
      expect(cats.singleWhere((c) => c['secret'] == true)['id'], 'hush');
      expect(read(root, 'books/hidden/cursor.json')['x'], 'hidden');
      expect(Directory('${root.path}/books/gone').existsSync(), isFalse);
      expect(read(root, 'books/web/ch/0.json')['n'], 'c0');
      expect(File('${root.path}/books/web/ch/2.json').existsSync(), isFalse, reason: 'chapter 2 is another chapter now');
      final marks = [for (final m in jsonDecode(File('${root.path}/marks.json').readAsStringSync()) as List) (m as Map)['id']];
      expect(marks, ['q-hidden', 'q-web']);
      final journal = jsonDecode(File('${root.path}/journal.json').readAsStringSync()) as List;
      expect([for (final j in journal) (j as Map)['id']], ['j-hidden']);
      expect(replaceSummary('24 Oct 2026', r), contains('Kept from before: your secret shelf (1 book) and 1 downloaded chapter.'));

      // The replaced library is kept a day, then goes.
      String? kept() => [
            for (final e in root.listSync())
              if (e.uri.pathSegments.lastWhere((s) => s.isNotEmpty).startsWith('.replaced-library-'))
                e.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
          ].firstOrNull;
      expect(kept(), isNotNull);
      expect(File('${root.path}/${kept()}/books/gone/cursor.json').existsSync(), isTrue);
      await clearStaleRestore(root);
      expect(kept(), isNotNull, reason: 'not yet a day');
      await clearStaleRestore(root, now: DateTime.now().add(replacedKept + const Duration(minutes: 1)));
      expect(kept(), isNull);
    });

    test('a backup with a secret shelf of its own is taken as it is', () async {
      mineWithSecret();
      put(staging, 'library.json', {
        'categories': [
          {'id': 'shh', 'name': 'Shh', 'secret': true},
        ],
        'books': [book('web', category: 'shh')],
      });
      final r = await replaceLibrary(root, staged());
      expect(r.secretBooks, 0);
      expect([for (final b in read(root, 'library.json')['books'] as List) (b as Map)['id']], ['web']);
    });
  });

  group('AI memories in a backup', () {
    // A memory kept from a removed book, as LibraryStore keeps it.
    void keep(Directory dir, String id, {String db = 'db', String at = '2026-11-01T10:00:00.000'}) {
      put(dir, 'kept-memories/$id/memory.db', db);
      put(dir, 'kept-memories/$id/kept.json', {'title': 'Book $id', 'author': '', 'chapters': 9, 'keptAt': at});
    }

    String? text(Directory dir, String rel) {
      final f = File('${dir.path}/$rel');
      return f.existsSync() ? f.readAsStringSync() : null;
    }

    void library(Directory dir, List<String> ids) => put(dir, 'library.json', {
          'categories': [
            {'id': 'later', 'name': 'Later'},
          ],
          'books': [for (final id in ids) book(id)],
        });

    StagedBackup lean() => StagedBackup(
          staging,
          BackupInfo(format: backupFormat, created: DateTime(2026, 10, 24), root: '/old/files', books: 1, chapters: false),
        );

    test("replace with a backup that has none keeps this phone's, and says so", () async {
      library(root, ['here']);
      keep(root, 'removed', db: 'mine');
      keep(root, 'back', db: 'back-mine');
      // The backup has the book "back" again, with no memory of its own.
      library(staging, ['here', 'back']);
      put(staging, 'books/back/cursor.json', {'x': 1});

      final p = await replacePreview(root, lean());
      expect(p.memoriesKept, 2);
      final words = replaceWarning(
        made: '24 Oct 2026',
        gone: p.gone,
        secretKept: p.secretKept,
        chaptersKept: p.chaptersKept,
        memoriesKept: p.memoriesKept,
      );
      expect(words, contains('so yours (2 AI memories) stay for when those books come back'));

      final r = await replaceLibrary(root, lean());
      expect(r.memories, 2);
      expect(text(root, 'kept-memories/removed/memory.db'), 'mine');
      expect(text(root, 'books/back/memory.db'), 'back-mine', reason: 'its book is in the library again');
      expect(Directory('${root.path}/kept-memories/back').existsSync(), isFalse);
      expect(replaceSummary('24 Oct 2026', r), contains('2 AI memories from removed books'));
    });

    test("replace with a backup that has its own takes the backup's", () async {
      library(root, ['here']);
      keep(root, 'mine-only', db: 'mine');
      library(staging, ['here']);
      keep(staging, 'theirs-only', db: 'theirs');

      final p = await replacePreview(root, lean());
      expect(p.memoriesKept, 0);
      final r = await replaceLibrary(root, lean());
      expect(r.memories, 0);
      expect(text(root, 'kept-memories/theirs-only/memory.db'), 'theirs');
      expect(Directory('${root.path}/kept-memories/mine-only').existsSync(), isFalse);
    });

    test('add brings memories not here and never overwrites a newer or a book’s own', () async {
      library(root, ['both', 'own', 'mineback']);
      put(root, 'books/own/memory.db', 'own-here');
      keep(root, 'older', db: 'older-here', at: '2026-11-01T10:00:00.000');
      keep(root, 'newer', db: 'newer-here', at: '2026-11-20T10:00:00.000');
      keep(root, 'returns', db: 'returns-here');

      library(staging, ['both', 'own', 'returns']);
      put(staging, 'books/both/memory.db', 'both-theirs');
      put(staging, 'books/own/memory.db', 'own-theirs');
      put(staging, 'books/returns/cursor.json', {'x': 1});
      keep(staging, 'fresh', db: 'fresh-theirs');
      keep(staging, 'older', db: 'older-theirs', at: '2026-11-10T10:00:00.000');
      keep(staging, 'newer', db: 'newer-theirs', at: '2026-11-10T10:00:00.000');
      keep(staging, 'mineback', db: 'mineback-theirs');

      final r = await addToLibrary(root, staged());
      // A book in both with no memory here takes the backup's; one with its
      // own keeps it.
      expect(text(root, 'books/both/memory.db'), 'both-theirs');
      expect(text(root, 'books/own/memory.db'), 'own-here');
      // Kept memories: one not here comes; a later one replaces an earlier;
      // an earlier one does not.
      expect(text(root, 'kept-memories/fresh/memory.db'), 'fresh-theirs');
      expect(text(root, 'kept-memories/older/memory.db'), 'older-theirs');
      expect(text(root, 'kept-memories/newer/memory.db'), 'newer-here');
      // The backup's kept memory of a book this library has goes into it.
      expect(text(root, 'books/mineback/memory.db'), 'mineback-theirs');
      expect(Directory('${root.path}/kept-memories/mineback').existsSync(), isFalse);
      // This phone's kept memory of a book the backup brought back goes in.
      expect(text(root, 'books/returns/memory.db'), 'returns-here');
      expect(Directory('${root.path}/kept-memories/returns').existsSync(), isFalse);
      expect(r.memories, 4);
      expect(addSummary(r), contains('4 AI memories'));
    });

    test('a library with no memories restores as before', () async {
      library(root, ['a']);
      library(staging, ['a', 'b']);
      final r = await addToLibrary(root, staged());
      expect(r.memories, 0);
      expect(Directory('${root.path}/kept-memories').existsSync(), isFalse);
      expect(addSummary(r), isNot(contains('memor')));
    });
  });

  test("add keeps a book's folder here that the list had lost, with its chapters and later place", () async {
    // library.json was set aside as unreadable: the folders are still here.
    put(root, 'library.json', {'books': []});
    put(root, 'books/web/cursor.json', {
      'cursor': {'sectionIndex': 9},
      'progress': 0.9,
      'at': '2026-10-30T10:00:00.000',
    });
    put(root, 'books/web/ch/5.json', {'n': 'mine'});
    put(staging, 'library.json', {
      'books': [book('web', progress: 0.1)],
    });
    put(staging, 'books/web/cursor.json', {
      'cursor': {'sectionIndex': 1},
      'progress': 0.1,
      'at': '2026-10-01T10:00:00.000',
    });
    put(staging, 'books/web/cover.jpg', 'cover');
    put(staging, 'books/web/ch/1.json', {'n': 'theirs'});

    final report = await addToLibrary(root, staged());

    expect(report.added, 1);
    expect(read(root, 'books/web/ch/5.json')['n'], 'mine');
    expect(read(root, 'books/web/ch/1.json')['n'], 'theirs');
    expect(File('${root.path}/books/web/cover.jpg').readAsStringSync(), 'cover');
    expect(read(root, 'books/web/cursor.json')['progress'], 0.9);
    final entry = (read(root, 'library.json')['books'] as List).single as Map;
    expect(entry['progress'], 0.9);
  });

  group('add brings the journal, Vocabulary, AI chats, memory series and days to finish by', () {
    const cursor = {'sectionIndex': 0, 'blockIndex': 0, 'sentenceIndex': 0};
    Map<String, Object?> entry(String id, String book, String created, {String? edited, String page = 'A page.'}) => {
          'id': id,
          'book': book,
          'title': 'Book $book',
          'created': created,
          if (edited != null) 'edited': edited,
          'stamp': {'at': cursor, 'chapter': 0},
          'page': page,
        };
    Map<String, Object?> seen(String book, String sentence, String when) =>
        {'book': book, 'title': 'Book $book', 'sentence': sentence, 'at': cursor, 'when': when};
    Map<String, Object?> chat(String id, String updated, String said) => {
          'id': id,
          'title': said,
          'books': ['b1'],
          'created': '2026-10-01T10:00:00.000Z',
          'updated': updated,
          'messages': [
            {'by': 'me', 'text': said, 'at': '2026-10-01T10:00:00.000Z'},
          ],
        };
    List<Object?> list(String rel) => jsonDecode(File('${root.path}/$rel').readAsStringSync()) as List;

    void stage() {
      staging.createSync(recursive: true);
      put(staging, 'library.json', {'books': []});
      put(staging, 'journal.json', [
        entry('j-new', 'b1', '2026-10-20T10:00:00.000Z'),
        entry('j-both', 'b1', '2026-10-05T10:00:00.000Z', edited: '2026-10-21T10:00:00.000Z', page: 'Changed there.'),
        // Of a book this library does not have: kept, as the Journal keeps it.
        entry('j-gone', 'removed', '2026-09-01T10:00:00.000Z'),
        {'id': 'j-shapeless'},
      ]);
      put(staging, 'vocabulary.json', {
        'version': 1,
        'words': [
          {
            'word': 'ephemeral',
            'seen': [seen('b2', 'An ephemeral thing.', '2026-10-02T10:00:00.000Z')],
            'added': '2026-09-20T10:00:00.000Z',
            'meaning': 'short-lived',
            'box': 5,
            'due': '2026-12-01T10:00:00.000Z',
          },
          {
            'word': 'laconic',
            'seen': [seen('b2', 'A laconic reply.', '2026-10-03T10:00:00.000Z')],
            'added': '2026-10-03T10:00:00.000Z',
          },
        ],
      });
      put(staging, 'chats/c-new.json', chat('c-new', '2026-10-20T10:00:00.000Z', 'Who is Sunny?'));
      put(staging, 'chats/c-both.json', chat('c-both', '2026-10-22T10:00:00.000Z', 'Said there later'));
      put(staging, 'chats/c-old.json', chat('c-old', '2026-10-01T10:00:00.000Z', 'Said there before'));
      put(staging, 'chats/notes.json', [
        {'id': 'n-new', 'text': 'Likes slow books.', 'made': '2026-10-20T10:00:00.000Z'},
        {'id': 'n-same', 'text': 'likes short answers', 'made': '2026-10-21T10:00:00.000Z'},
      ]);
      put(staging, 'memory_series.json', [
        {'id': 's-both', 'name': 'Saga', 'books': ['b1', 'b2', 'b3']},
        {'id': 's-new', 'name': 'Other', 'books': ['b4', 'b9', 'b5']},
        {'id': 's-taken', 'name': 'Taken', 'books': ['b9', 'b6']},
      ]);
      put(staging, 'stats.json', {
        'finishBy': {'b1': '2026-12-31', 'b2': '2026-12-24', 'b3': 'soon'},
      });
    }

    setUp(() {
      put(root, 'library.json', {'books': []});
      put(root, 'journal.json', [
        entry('j-mine', 'b1', '2026-10-10T10:00:00.000Z'),
        entry('j-both', 'b1', '2026-10-05T10:00:00.000Z', page: 'Written here.'),
      ]);
      put(root, 'vocabulary.json', {
        'version': 1,
        'words': [
          {
            'word': 'Ephemeral',
            'seen': [seen('b1', 'Ephemeral, it was.', '2026-10-01T10:00:00.000Z')],
            'added': '2026-10-01T10:00:00.000Z',
            'box': 1,
            'due': '2026-10-30T10:00:00.000Z',
          },
        ],
      });
      put(root, 'chats/c-both.json', chat('c-both', '2026-10-10T10:00:00.000Z', 'Said here'));
      put(root, 'chats/c-old.json', chat('c-old', '2026-10-10T10:00:00.000Z', 'Said here later'));
      put(root, 'chats/notes.json', [
        {'id': 'n-mine', 'text': 'Likes short answers', 'made': '2026-10-10T10:00:00.000Z'},
      ]);
      put(root, 'memory_series.json', [
        {'id': 's-both', 'name': 'Saga', 'books': ['b1', 'b3']},
        {'id': 's-mine', 'name': 'Mine', 'books': ['b9', 'b7']},
      ]);
      put(root, 'stats.json', {
        'goalMinutes': 10,
        'finishBy': {'b1': '2026-11-30'},
        'days': {},
      });
      stage();
    });

    tearDown(() {
      JournalStore.instance.reset();
      VocabularyStore.instance.reset();
      ChatStore.instance.reset();
      SeriesStore.instance.reset();
      StatsStore.instance.reset();
    });

    test('each once, what this phone has kept', () async {
      final report = await addToLibrary(root, staged());

      expect(report.journal, 3, reason: 'two new, one changed there later; the shapeless one is not an entry');
      expect([for (final j in list('journal.json')) (j as Map)['id']], ['j-new', 'j-mine', 'j-both', 'j-gone'],
          reason: 'newest first');
      await JournalStore.instance.attach(root);
      expect(JournalStore.instance.all.singleWhere((e) => e.id == 'j-both').page, 'Changed there.');
      expect(JournalStore.instance.forBook('removed'), hasLength(1));

      expect(report.words, 2, reason: 'one new word, one gaining a place and a meaning');
      await VocabularyStore.instance.attach(root);
      final ephemeral = VocabularyStore.instance.byWord('ephemeral')!;
      expect(ephemeral.word, 'Ephemeral', reason: 'as spelled here');
      expect((ephemeral.box, ephemeral.due), (1, DateTime.utc(2026, 10, 30, 10)), reason: "this phone's review stays");
      expect(ephemeral.meaning, 'short-lived');
      expect([for (final s in ephemeral.seen) s.bookId], ['b1', 'b2']);
      expect(ephemeral.added, DateTime.utc(2026, 9, 20, 10));
      expect(VocabularyStore.instance.byWord('laconic'), isNotNull);

      expect(report.chats, 2, reason: 'a new chat, and one said in there later');
      await ChatStore.instance.attach(root);
      expect(ChatStore.instance.byId('c-new')?.opening, 'Who is Sunny?');
      expect(ChatStore.instance.byId('c-both')?.opening, 'Said there later');
      expect(ChatStore.instance.byId('c-old')?.opening, 'Said here later', reason: 'said here later');
      expect([for (final n in ChatStore.instance.notes) n.id], ['n-new', 'n-mine'],
          reason: 'the same words are kept once, newest first');
      expect(report.notes, 1, reason: 'only the note with new words came, and is counted');

      expect(report.series, 2);
      await SeriesStore.instance.attach(root);
      expect(SeriesStore.instance.byId('s-both')?.books, ['b1', 'b2', 'b3'], reason: 'b2 after the book it follows');
      expect(SeriesStore.instance.byId('s-new')?.books, ['b4', 'b5'], reason: 'b9 is in a series here');
      expect(SeriesStore.instance.byId('s-mine')?.books, ['b9', 'b7']);
      expect(SeriesStore.instance.byId('s-taken'), isNull, reason: 'one book left is no series');

      expect(report.finishBy, 1);
      expect(report.days, 0);
      await StatsStore.instance.attach(root);
      expect(StatsStore.instance.finishBy, {'b1': '2026-11-30', 'b2': '2026-12-24'},
          reason: 'a day set here stays; one that is not a day never comes');
      expect(read(root, 'stats.json')['goalMinutes'], 10);

      final said = addSummary(report);
      for (final part in [
        '3 journal entries',
        '2 Vocabulary words',
        '1 day to finish a book by',
        '2 AI chats',
        '1 AI note about you',
        '2 memory series',
      ]) {
        expect(said, contains(part));
      }

      // The same backup added again adds nothing.
      stage();
      final again = await addToLibrary(root, staged());
      expect((again.journal, again.words, again.chats, again.notes, again.series, again.finishBy), (0, 0, 0, 0, 0, 0));
      expect(addSummary(again), 'Nothing new to add from the backup.');
    });

    test('a chat file named as no chat is, or naming another, is not taken', () async {
      put(staging, 'chats/odd name.json', chat('odd name', '2026-10-30T10:00:00.000Z', 'A'));
      put(staging, 'chats/c-liar.json', chat('c-other', '2026-10-30T10:00:00.000Z', 'B'));
      put(root, 'chats/c-broken.json', '{not json');
      put(staging, 'chats/c-broken.json', chat('c-broken', '2026-10-30T10:00:00.000Z', 'C'));
      final report = await addToLibrary(root, staged());
      expect(report.chats, 2);
      expect(File('${root.path}/chats/odd name.json').existsSync(), isFalse);
      expect(File('${root.path}/chats/c-liar.json').existsSync(), isFalse);
      expect(File('${root.path}/chats/c-broken.json').readAsStringSync(), '{not json',
          reason: 'one here that cannot be read is never written over');
    });

    test("a phone with none of them takes the backup's whole", () async {
      for (final rel in ['journal.json', 'vocabulary.json', 'memory_series.json', 'stats.json']) {
        File('${root.path}/$rel').deleteSync();
      }
      Directory('${root.path}/chats').deleteSync(recursive: true);
      final report = await addToLibrary(root, staged());
      expect((report.journal, report.words, report.chats, report.series, report.finishBy), (3, 2, 3, 2, 2));
      expect(list('chats/notes.json'), hasLength(2));
      expect(report.notes, 2);
      expect(addSummary(report), contains('2 AI notes about you'));
    });

    test('notes alone are counted, and said', () async {
      // Only notes new here: the backup's chats are all here already.
      for (final name in ['c-new', 'c-both', 'c-old']) {
        File('${staging.path}/chats/$name.json').deleteSync();
      }
      for (final rel in ['journal.json', 'vocabulary.json', 'memory_series.json', 'stats.json']) {
        File('${staging.path}/$rel').deleteSync();
      }
      final report = await addToLibrary(root, staged());
      expect((report.chats, report.notes), (0, 1));
      expect(addSummary(report), 'Added 1 AI note about you from the backup.');
    });
  });
}
