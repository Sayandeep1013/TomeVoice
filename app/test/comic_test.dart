// Comics: a CBZ, CBT or CBR brought in as a book of its pages, and its
// reader: pages turned by a tap at the side, right to left for manga, a long
// strip for webtoons, the place kept as a page.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/comic_archive.dart';
import 'package:tomevoice_spike/comic_reader.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/ocr.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/safe_file.dart' show safeWritesSettled;
import 'package:tomevoice_spike/speech_service.dart';

/// A real PNG of [width] by [height] grey pixels.
Uint8List _png(int width, int height) {
  final raw = <int>[
    for (var y = 0; y < height; y++) ...[0, for (var x = 0; x < width; x++) 0x80],
  ];
  final out = BytesBuilder()..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void chunk(String type, List<int> data) {
    final t = ascii.encode(type);
    out
      ..add(_be32(data.length))
      ..add(t)
      ..add(data)
      ..add(_be32(_crc32([...t, ...data])));
  }

  chunk('IHDR', [..._be32(width), ..._be32(height), 8, 0, 0, 0, 0]);
  chunk('IDAT', zlib.encode(raw));
  chunk('IEND', const []);
  return out.toBytes();
}

List<int> _be32(int v) => [(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];

int _crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c ^= b;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
  }
  return c ^ 0xFFFFFFFF;
}

const _info = '''<?xml version="1.0"?>
<ComicInfo>
  <Series>Moon Gate</Series>
  <Number>3</Number>
  <Title>The Tide</Title>
  <Writer>Ana Lima</Writer>
  <LanguageISO>en</LanguageISO>
  <Manga>YesAndRightToLeft</Manga>
</ComicInfo>''';

/// Three pages, out of order as zips keep them, and a ComicInfo.
Map<String, List<int>> _files({bool info = true, int pages = 3, int width = 40, int height = 60}) => {
      for (var i = pages; i >= 1; i--) 'p$i.png': _png(width + i, height + i),
      if (info) 'ComicInfo.xml': utf8.encode(_info),
    };

Uint8List _zip(Map<String, List<int>> files) {
  final a = Archive();
  for (final e in files.entries) {
    a.addFile(ArchiveFile.bytes(e.key, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(a));
}

Uint8List _tar(Map<String, List<int>> files) {
  final a = Archive();
  for (final e in files.entries) {
    a.addFile(ArchiveFile.bytes(e.key, e.value));
  }
  return Uint8List.fromList(TarEncoder().encode(a));
}

/// A store whose places being saved can be waited for (see [idle]).
class _Store extends LibraryStore {
  _Store(super.root);

  final _saving = <Future<void>>{};

  @override
  Future<void> saveCursor(
    String id,
    ReadingCursor cursor,
    double progress, {
    String? where,
    DateTime? at,
    ReadingLayout? layout,
    ReadingCursor? from,
  }) {
    final saving = super.saveCursor(id, cursor, progress, where: where, at: at, layout: layout, from: from);
    _saving.add(saving);
    return saving.whenComplete(() => _saving.remove(saving));
  }

  /// Every place being saved, and every file being written, finished.
  Future<void> idle() async {
    Future<void> done() async {
      while (_saving.isNotEmpty) {
        await Future.wait([for (final f in _saving) f.catchError((Object _) {})]);
      }
      try {
        await settlePlaces();
      } on Object {
        // Its folder gone already: nothing left to write.
      }
      await safeWritesSettled();
    }

    await done().timeout(const Duration(seconds: 10), onTimeout: () {});
  }
}

/// Pump, with real time between for the reader's files, isolates and OCR,
/// until [until] holds (after a dozen rounds at least) or [cap] of real time
/// has passed: a fixed wait was sometimes too short on a busy CI machine.
Future<void> _settle(WidgetTester tester, {bool Function()? until, Duration cap = const Duration(seconds: 5)}) async {
  final watch = Stopwatch()..start();
  for (var round = 1;; round++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
    if (round >= 12 && (until == null || until())) return;
    if (watch.elapsed >= cap) return;
  }
}

/// The reader closed, and what it began to write as it closed finished.
Future<void> _close(WidgetTester tester, _Store store) async {
  await tester.pumpWidget(const SizedBox());
  await _settle(tester);
  await tester.runAsync(store.idle);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('import', () {
    late Directory tmp;
    late LibraryStore store;
    var n = 0;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('tv_comic');
      store = LibraryStore(tmp);
    });

    tearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may still hold a file open; the temp folder is swept.
      }
    });

    PickedFile copyIn(String name, List<int> bytes, {String? mime}) {
      final f = File('${tmp.path}/incoming/${n++}/$name')..createSync(recursive: true);
      f.writeAsBytesSync(bytes);
      return PickedFile(path: f.path, name: name, mime: mime);
    }

    test('a comic imported as the import screen does: its callbacks hold what no isolate takes', () async {
      // The screen's callbacks close over its state; one holding a port is as
      // unsendable. A closure handed to an isolate from inside importFile
      // carried them, and every comic picked in the app failed.
      final port = ReceivePort();
      addTearDown(port.close);
      var told = 0;
      final entry = await store.importFile(
        copyIn('held.cbz', _zip(_files())),
        onProgress: (done, total) => told += port.hashCode == 0 ? 0 : 1,
        onNote: (_) => port.hashCode,
        onScan: (_) => port.hashCode,
      );
      expect(entry.source, SourceKind.comic);
      expect(told, greaterThanOrEqualTo(0));
    });

    test('a CBZ is a book of its pages, named by its ComicInfo, its first page its cover', () async {
      final bytes = _zip(_files());
      final entry = await store.importFile(copyIn('moon-gate-03.cbz', bytes));
      expect(entry.source, SourceKind.comic);
      expect(entry.id, bookIdOf(bytes), reason: 'the id is its bytes\', read a piece at a time');
      expect(entry.formatLabel, 'COMIC');
      expect(entry.title, 'Moon Gate 3: The Tide');
      expect(entry.authors, ['Ana Lima']);
      expect(entry.series, 'Moon Gate');
      expect(entry.seriesIndex, 3);
      expect(entry.wordCount, 0);
      expect(entry.sourcePath, endsWith('source.cbz'));
      expect(File(entry.cover!).readAsBytesSync(), _files()['p1.png'], reason: 'the first page, as the cover');
      expect(File('${tmp.path}/incoming/0/moon-gate-03.cbz').existsSync(), isFalse, reason: 'the picker\'s copy goes');

      final book = (await store.loadLayout(entry.id)).book;
      expect(book.sections.single.blocks.map((b) => b.text), ['Page 1', 'Page 2', 'Page 3']);

      final comic = await loadComicPages(store.bookDir(entry.id), entry.sourcePath);
      expect(comic.pages.map((p) => p.name), ['p1.png', 'p2.png', 'p3.png']);
      expect(comic.sizes, [(width: 41, height: 61), (width: 42, height: 62), (width: 43, height: 63)]);
      expect(comic.rightToLeft, isTrue, reason: 'Manga=YesAndRightToLeft');
      expect(comic.strip, isFalse);
      expect(await readComicPage(comic, 2), _files()['p3.png']);
    });

    test('imported again, a comic keeps its page', () async {
      final bytes = _zip(_files());
      final entry = await store.importFile(copyIn('a.cbz', bytes));
      await store.saveCursor(entry.id, comicCursorAt(2), 1, where: 'Page 3 of 3');
      final again = await store.importFile(copyIn('a.cbz', bytes));
      expect(again.id, entry.id);
      expect((await store.cursorFor(entry.id)).blockIndex, 2);
    });

    test('a CBT, and a CBZ called .cbr, are known by what they are', () async {
      final tar = await store.importFile(copyIn('strip.cbt', _tar(_files(info: false, width: 20, height: 90))));
      expect(tar.source, SourceKind.comic);
      expect(tar.sourcePath, endsWith('source.cbt'));
      expect(tar.title, 'strip');
      final strip = await loadComicPages(store.bookDir(tar.id), tar.sourcePath);
      expect(strip.strip, isTrue, reason: 'pages over twice as tall as wide: a long strip');
      expect(strip.rightToLeft, isFalse);

      final misnamed = await store.importFile(copyIn('old.cbr', _zip(_files(info: false))));
      expect(misnamed.source, SourceKind.comic);
      expect(misnamed.sourcePath, endsWith('source.cbz'));
    });

    test('a zip of pictures is a comic whatever it is called; an EPUB is not', () async {
      expect(comicContainerOfFile(copyIn('pics.zip', _zip(_files())).path, name: 'pics.zip'), ComicContainer.zip);
      final epub = _zip({
        'mimetype': utf8.encode('application/epub+zip'),
        'META-INF/container.xml': utf8.encode('<container/>'),
        'cover.png': _png(2, 2),
      });
      expect(comicContainerOfFile(copyIn('book.zip', epub).path, name: 'book.zip'), isNull);
      expect(comicContainerOfFile(copyIn('notes.txt', utf8.encode('Hello there.')).path), isNull);
    });

    test('a comic that fails to import leaves no half-made book; one there before is kept', () {
      final books = Directory('${tmp.path}/books')..createSync(recursive: true);
      // No pictures: refused once its folder is made.
      final bad = _zip({'readme.txt': utf8.encode('Nothing to see.')});
      final id = bookIdOf(bad);
      final file = copyIn('bad.cbz', bad);
      expect(() => importComicForTest(books.path, file.path, owned: true), throwsA(isA<ParseException>()));
      expect(Directory('${books.path}/$id').existsSync(), isFalse);

      // Imported before (its folder there): kept as it was.
      final mark = File('${books.path}/$id/book.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('{}');
      expect(() => importComicForTest(books.path, file.path), throwsA(isA<ParseException>()));
      expect(mark.existsSync(), isTrue);
      expect(Directory('${books.path}/$id').listSync().map((e) => e.uri.pathSegments.last), ['book.json']);

      // A good one is moved in, not copied: the picker's copy is gone.
      final good = copyIn('good.cbz', _zip(_files()));
      final entry = importComicForTest(books.path, good.path, owned: true);
      expect(File(entry.sourcePath).existsSync(), isTrue);
      expect(File(good.path).existsSync(), isFalse);
      expect(File('${entry.sourcePath}.part').existsSync(), isFalse);
    });

    test('a CBR is unpacked by the phone: without it, a plain message', () async {
      final rar = [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00, ...List.filled(600, 0)];
      await expectLater(
        store.importFile(copyIn('x.cbr', rar)),
        throwsA(isA<ParseException>().having((e) => e.message, 'message', contains('RAR'))),
      );
    });
  });

  testWidgets('Read aloud gets past reading the first page: its words reach the voice', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('tv_comic_voice');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may still hold a file open; the temp folder is swept.
      }
    });
    ListeningPrefs.reset();
    // The English text data there, as if downloaded (only its size is looked at).
    final eng = ocrLanguageByCode('eng')!;
    final data = File('${dir.path}/ocr/tessdata/eng.traineddata')..createSync(recursive: true);
    final raf = data.openSync(mode: FileMode.write)..truncateSync(eng.bytes);
    raf.closeSync();
    var asked = 0;
    const channel = MethodChannel('tomevoice/tts');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'outputDir':
          return dir.path;
        case 'comicOcr':
          asked++;
          return {
            'width': 300,
            'height': 600,
            'lines': [
              {'t': 'THE KEEPER WAS ALONE', 'l': 20, 'tp': 20, 'r': 280, 'b': 50, 'c': 95},
            ],
          };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final store = _Store(dir);
    // Before the folder goes (tear-downs run last first): a write the
    // reader began as it closed never outlives this test into the next.
    addTearDown(store.idle);
    late LibraryEntry entry;
    late ComicPages pages;
    await tester.runAsync(() async {
      final f = File('${dir.path}/incoming/1/voice.cbz')..createSync(recursive: true);
      f.writeAsBytesSync(_zip(_files(info: false)));
      entry = await store.importFile(PickedFile(path: f.path, name: 'voice.cbz'));
      pages = await loadComicPages(store.bookDir(entry.id), entry.sourcePath);
    });

    Future<void> settle({bool Function()? until}) => _settle(tester, until: until);

    await tester.pumpWidget(MaterialApp(home: ComicReaderScreen(store: store, entry: entry, pages: pages)));
    await settle();
    await tester.tap(find.text('Read aloud'));
    await settle(until: () => asked >= 1 && find.text('Reading the words on page 1…').evaluate().isEmpty);
    expect(asked, greaterThanOrEqualTo(1), reason: 'the first page read for its words');
    // A page's read once waited on itself (its own future handed back to
    // whenComplete), and this stayed up for good.
    expect(find.text('Reading the words on page 1…'), findsNothing);

    await _close(tester, store);
  });

  testWidgets('Play for a comic already open reads it there: no second reader is opened over it', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('tv_comic_play_open');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may still hold a file open; the temp folder is swept.
      }
    });
    ListeningPrefs.reset();
    final eng = ocrLanguageByCode('eng')!;
    final data = File('${dir.path}/ocr/tessdata/eng.traineddata')..createSync(recursive: true);
    final raf = data.openSync(mode: FileMode.write)..truncateSync(eng.bytes);
    raf.closeSync();
    var asked = 0;
    const channel = MethodChannel('tomevoice/tts');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'outputDir':
          return dir.path;
        case 'comicOcr':
          asked++;
          return {
            'width': 300,
            'height': 600,
            'lines': [
              {'t': 'THE KEEPER WAS ALONE', 'l': 20, 'tp': 20, 'r': 280, 'b': 50, 'c': 95},
            ],
          };
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final store = _Store(dir);
    // Before the folder goes (tear-downs run last first): a write the
    // reader began as it closed never outlives this test into the next.
    addTearDown(store.idle);
    late LibraryEntry entry;
    late ComicPages pages;
    await tester.runAsync(() async {
      final f = File('${dir.path}/incoming/1/open.cbz')..createSync(recursive: true);
      f.writeAsBytesSync(_zip(_files(info: false)));
      entry = await store.importFile(PickedFile(path: f.path, name: 'open.cbz'));
      pages = await loadComicPages(store.bookDir(entry.id), entry.sourcePath);
    });

    Future<void> settle({bool Function()? until}) => _settle(tester, until: until);

    await tester.pumpWidget(MaterialApp(home: ComicReaderScreen(store: store, entry: entry, pages: pages)));
    await settle();
    expect(find.text('Read aloud'), findsOneWidget);
    expect(asked, 0, reason: 'open, not reading aloud');
    // Not this comic: nothing is open on it, and nothing is done.
    expect(playInOpenComic('another-book'), isFalse);

    // Something opened over the reader (the comic's page, say), and Play
    // pressed there, as the shelf's player and the book's page call it.
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Over the reader')))));
    await settle();
    expect(find.text('Over the reader'), findsOneWidget);
    unawaited(openComic(tester.element(find.text('Over the reader')), store, entry, autoplay: true));
    await settle(until: () => asked >= 1 && find.text('Over the reader').evaluate().isEmpty);

    // The reader open already is brought back and reads; no second one.
    expect(find.text('Over the reader'), findsNothing);
    expect(find.byType(ComicReaderScreen, skipOffstage: false), findsOneWidget);
    expect(asked, greaterThanOrEqualTo(1), reason: 'the open reader began to read its page aloud');

    // Play from outside the app (a headset, the resume card): the same.
    expect(playComicFromOutside(nav, store, entry), isTrue);
    await settle();
    expect(find.byType(ComicReaderScreen, skipOffstage: false), findsOneWidget);

    await _close(tester, store);
    // Closed, the reader is no longer there to read in.
    expect(playInOpenComic(entry.id), isFalse);
  });

  testWidgets('the reader turns pages by a tap at the side, keeps the page, and turns right to left',
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('tv_comic_reader');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may still hold a file open; the temp folder is swept.
      }
    });
    ListeningPrefs.reset();
    const channel = MethodChannel('tomevoice/tts');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => call.method == 'outputDir' ? dir.path : null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final store = _Store(dir);
    // Before the folder goes (tear-downs run last first): a write the
    // reader began as it closed never outlives this test into the next.
    addTearDown(store.idle);
    late LibraryEntry entry;
    late ComicPages pages;
    await tester.runAsync(() async {
      final f = File('${dir.path}/incoming/1/ltr.cbz')..createSync(recursive: true);
      f.writeAsBytesSync(_zip(_files(info: false)));
      entry = await store.importFile(PickedFile(path: f.path, name: 'ltr.cbz'));
      pages = await loadComicPages(store.bookDir(entry.id), entry.sourcePath);
    });

    Future<void> settle({bool Function()? until}) => _settle(tester, until: until);

    await tester.pumpWidget(MaterialApp(home: ComicReaderScreen(store: store, entry: entry, pages: pages)));
    await settle();
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.text('Read aloud'), findsOneWidget);
    expect(tester.widget<PageView>(find.byType(PageView)).reverse, isFalse);
    // The pages fill the screen.
    final size = tester.getSize(find.byType(PageView));
    expect(size, tester.view.physicalSize / tester.view.devicePixelRatio);

    // A tap at the right side turns on.
    await tester.tapAt(Offset(size.width * 0.9, size.height * 0.5));
    await tester.pump(const Duration(milliseconds: 400));
    await settle();
    expect(find.text('2 / 3'), findsOneWidget);
    // The page is kept, a moment after.
    await tester.pump(const Duration(seconds: 1));
    await settle();
    final place = await tester.runAsync(() => store.cursorFor(entry.id));
    expect(place!.blockIndex, 1);
    final kept = (await tester.runAsync(() => store.list(all: true)))!.single;
    expect(kept.progress, 0.5);

    // Right to left: the pages run the other way, and that is kept.
    await tester.tap(find.byTooltip('How it shows'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Right to left'));
    await settle();
    expect(tester.widget<PageView>(find.byType(PageView)).reverse, isTrue);
    // Kept: the write is begun as the choice is made, and may finish a
    // moment after the screen has settled, so it is read until it says so.
    final view = await tester.runAsync(() async {
      final watch = Stopwatch()..start();
      for (;;) {
        final v = await ComicView.read(store.bookDir(entry.id));
        if (v.rightToLeft == true || watch.elapsed > const Duration(seconds: 5)) return v;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    expect(view!.rightToLeft, isTrue);

    // A long strip: every page one under the other.
    await tester.tap(find.text('Long strip'));
    await settle();
    expect(find.byKey(const ValueKey('comic-strip')), findsOneWidget);
    expect(find.byType(PageView), findsNothing);

    await _close(tester, store);
  });
}
