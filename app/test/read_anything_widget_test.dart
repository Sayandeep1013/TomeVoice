// The library's ways in for anything to read: Add books > Paste a link or
// text, and words or a link shared to TomeVoice while it runs or as it
// starts. Each arrives the way an opened file does: on its shelf, with its
// page open.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/book_screen.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/home_shell.dart' show libraryAttached;
import 'package:tomevoice_spike/main.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/ocr.dart' show OcrData;
import 'package:tomevoice_spike/ocr_jobs.dart';
import 'package:tomevoice_spike/paste_sheet.dart' show PasteSheet;
import 'package:tomevoice_spike/pictures_sheet.dart' show PicturesSheet;
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/shared_text.dart';
import 'package:tomevoice_spike/speech_service.dart';

const _channel = MethodChannel('tomevoice/tts');

late Directory _tmp;
Map<String, Object?>? _pendingShare;
String? _clipboard;
String? _clipboardHtml;
var _clipboardReads = 0;

/// Pictures the picker hands back, and the paths and title bound into a PDF.
List<Map<String, Object?>> _pictures = const [];
List<String>? _bound;
String? _boundTitle;

/// Photos the camera app hands back, one a takePhoto, and the calls made of
/// the camera (takePhoto with whether it was a book's first, dropPhotos).
List<Map<String, Object?>> _photos = [];
List<String> _camera = [];

/// Files a share that started the app brought (MainActivity's pendingOpen).
List<Map<String, Object?>>? _pendingOpen;

/// What MainActivity does with files shared to the running app: keeps them
/// as pending and sends them as one event.
Future<void> _shareFiles(List<Map<String, Object?>> files) {
  _pendingOpen = files;
  return TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
    'tomevoice/tts',
    const StandardMethodCodec().encodeMethodCall(MethodCall('platformEvent', {'type': 'openFiles', 'files': files})),
    (_) {},
  );
}

/// What MainActivity does when something is shared to the running app: it
/// keeps the share as pending and sends it as an event.
Future<void> _share(Map<String, Object?> share) {
  _pendingShare = share;
  return TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
    'tomevoice/tts',
    const StandardMethodCodec().encodeMethodCall(MethodCall('platformEvent', {'type': 'sharedText', ...share})),
    (_) {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    MarkStore.instance.reset();
    _tmp = Directory.systemTemp.createTempSync('tv_read_anything');
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    resetShareQueue();
    _pendingShare = null;
    _clipboard = null;
    _clipboardHtml = null;
    _clipboardReads = 0;
    _pictures = const [];
    _bound = null;
    _boundTitle = null;
    _photos = [];
    _camera = [];
    _pendingOpen = null;
    OcrData.instance.attach(_tmp);
    OcrJobs.instance.reset();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      switch (call.method) {
        case 'outputDir':
          return _tmp.path;
        case 'launchArgs':
          return <String, Object?>{};
        case 'listEngines':
          return [
            {'name': 'com.google.android.tts', 'label': 'Google TTS'},
          ];
        case 'listVoices':
          return [
            {'name': 'en-gb-x-gba-local', 'locale': 'en-GB', 'quality': 300, 'networkRequired': false, 'installed': true},
          ];
        case 'pendingShare':
          final share = _pendingShare;
          _pendingShare = null;
          return share;
        // What MainActivity reads off the clipboard: words, and HTML.
        case 'clipboard':
          _clipboardReads++;
          return _clipboard == null ? null : {'text': _clipboard, 'html': _clipboardHtml};
        case 'pickPictures':
          return _pictures;
        case 'takePhoto':
          _camera.add((call.arguments as Map)['fresh'] == true ? 'first photo' : 'another photo');
          return _photos.isEmpty ? null : _photos.removeAt(0);
        case 'dropPhotos':
          _camera.add('drop');
          return null;
        case 'pendingOpen':
          final files = _pendingOpen;
          _pendingOpen = null;
          return files;
        // ImagesPdf.kt: a PDF of the pictures' pages (no text on them). A
        // HEIC photo is one an Android 8 phone cannot read: left out.
        case 'bindPictures':
          final args = call.arguments as Map;
          final paths = [for (final p in args['paths'] as List) p.toString()];
          final heic = [for (final p in paths) if (p.endsWith('.heic')) p.split('/').last];
          _bound = [for (final p in paths) if (!p.endsWith('.heic')) p];
          _boundTitle = args['title']?.toString();
          final pdf = File('${_tmp.path}/incoming/bound/${args['name']}')
            ..createSync(recursive: true)
            ..writeAsStringSync('%PDF-1.4 ${_bound!.join(' ')}');
          return {'path': pdf.path, 'pages': _bound!.length, 'skipped': <String>[], 'heic': heic};
        case 'extractPdf':
          final pages = _bound?.length ?? 1;
          return {
            'text': List.filled(pages, String.fromCharCode(0x0C)).join(),
            'pages': pages,
            'title': _boundTitle,
            'author': null,
            'outline': const [],
            'layout': [for (var p = 0; p < pages; p++) <int>[]],
          };
      }
      return null;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.getData') {
        _clipboardReads++;
        return _clipboard == null ? null : {'text': _clipboard};
      }
      return null;
    });
  });

  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    OcrJobs.instance.reset();
    try {
      _tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
  }

  /// Let real file IO and isolates run until [until] (each isolate a book
  /// is parsed on takes a while to start in a debug test), then settle. The
  /// clock moves too: a book's page fills in once it has slid in.
  Future<void> settle(WidgetTester tester, bool Function() until) async {
    // The shelf shows before what is attached behind it, which the menus wait for.
    for (var i = 0; i < 1200 && !(until() && libraryAttached); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(until() && libraryAttached, isTrue, reason: 'waited 30 s');
    await tester.pumpAndSettle();
  }

  bool emptyShelf() => find.text('Your shelf is empty').evaluate().isNotEmpty;

  /// A book's page, its book loaded (finding a chapter is offered only then).
  bool bookOpen() =>
      find.byType(BookScreen).evaluate().isNotEmpty && find.byTooltip('Find a chapter').evaluate().isNotEmpty;

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  Future<List<LibraryEntry>> books(WidgetTester tester) async =>
      (await tester.runAsync(() => LibraryStore(_tmp).list(all: true)))!;

  Future<void> openPaste(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Add books'));
    await tester.pumpAndSettle();
    expect(find.text('Books on this phone'), findsOneWidget);
    await tester.tap(find.text('Paste a link or text'));
    await tester.pumpAndSettle();
  }

  /// The paste sheet's field (the shelf may have a search field of its own).
  Finder pasteField() => find.descendant(of: find.byType(PasteSheet), matching: find.byType(TextField));

  String field(WidgetTester tester) => tester.widget<TextField>(pasteField()).controller!.text;

  testWidgets('Add books > Paste a link or text opens clean; Paste puts the copied words in, to change',
      (tester) async {
    phone(tester);
    _clipboard = 'Words to listen to\n\nThe first paragraph of something copied from a notes app, long enough to read.';
    await tester.pumpWidget(const SpikeApp());
    await settle(tester, emptyShelf);
    expect(_clipboardReads, 0, reason: 'the clipboard is not read before Paste is chosen');

    await openPaste(tester);
    expect(field(tester), isEmpty, reason: 'copied words are not put in until Paste');
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(field(tester), _clipboard, reason: 'Paste puts the copy in the field, to change');
    expect(find.textContaining('added as a book'), findsOneWidget);

    // Closed: nothing made.
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(await books(tester), isEmpty);

    await openPaste(tester);
    // Changed before it goes in: the book is of the words as changed.
    await tester.enterText(pasteField(), 'Changed words\n\n$_clipboard');
    await tester.pump();
    await tester.tap(find.text('Add as book'));
    await settle(tester, bookOpen);
    expect(find.byType(BookScreen), findsOneWidget);
    final shelf = await books(tester);
    expect(shelf.single.title, 'Changed words');
    expect(shelf.single.sourcePath, endsWith('.txt'));
    await finish(tester);
  });

  testWidgets('a link in the field is opened, and can be put right first', (tester) async {
    phone(tester);
    _clipboard = 'Read this: https://news.example/a?utm_source=share';
    await tester.runAsync(() async {
      final store = LibraryStore(_tmp);
      const page = '<html><body><h1>Known article</h1>'
          '<p>Text of an article read before, long enough to be a book of its own.</p></body></html>';
      await store.importMade(
        id: articleIdOf(Uri.parse('https://news.example/b')),
        name: 'Known article.html',
        bytes: Uint8List.fromList(utf8.encode(page)),
        category: await articleShelf(store),
      );
    });
    await tester.pumpWidget(const SpikeApp());
    await settle(tester, () => find.text('Articles').evaluate().isNotEmpty);
    await openPaste(tester);
    expect(field(tester), _clipboard, reason: 'a copied link is put in at once, to put right');
    expect(find.text('Open'), findsOneWidget, reason: 'a link opens, it is not made a book of words');
    expect(find.textContaining('news.example as an article'), findsOneWidget);
    // The wrong page was copied: changed to the one wanted.
    await tester.enterText(pasteField(), 'https://news.example/b');
    await tester.pump();
    await tester.tap(find.text('Open'));
    await settle(tester, bookOpen);
    expect(find.text('Known article'), findsWidgets);
    expect(await books(tester), hasLength(1), reason: 'the article read before, opened with no network');
    await finish(tester);
  });

  testWidgets('words copied with their look keep it; changed, they go in as plain words', (tester) async {
    phone(tester);
    _clipboard = 'Chapter One\nIt was a bright cold day in April, and the clocks were striking thirteen once more.';
    _clipboardHtml = '<meta charset="utf-8"><h1>Chapter One</h1><p>It was a <b>bright</b> cold day in April, '
        'and the clocks were striking thirteen once more.</p>';
    await tester.pumpWidget(const SpikeApp());
    await settle(tester, emptyShelf);
    await openPaste(tester);
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(find.textContaining('with the headings, bold and lists'), findsOneWidget);
    await tester.tap(find.text('Add as book'));
    await settle(tester, bookOpen);
    var shelf = await books(tester);
    expect(shelf.single.sourcePath, endsWith('.html'), reason: 'made from the HTML it was copied with');
    expect(shelf.single.title, 'Chapter One');
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    _clipboard = 'Second copy\nNothing but a few words here, copied from a page with their look on them.';
    _clipboardHtml = '<p><i>Second copy</i></p><p>Nothing but a few words here, copied from a page with their look on them.</p>';
    await openPaste(tester);
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    await tester.enterText(pasteField(), '${_clipboard!} And one more.');
    await tester.pump();
    expect(find.textContaining('Changed here, so it goes in as plain words.'), findsOneWidget);
    await tester.tap(find.text('Add as book'));
    await settle(tester, bookOpen);
    shelf = await books(tester);
    expect(shelf.where((e) => e.title == 'Second copy').single.sourcePath, endsWith('.txt'));
    await finish(tester);
  });

  testWidgets('an empty clipboard leaves the field empty, to type in', (tester) async {
    phone(tester);
    await tester.pumpWidget(const SpikeApp());
    await settle(tester, emptyShelf);
    // The empty shelf's own button opens the same menu.
    await tester.tap(find.text('Add books'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paste a link or text'));
    await tester.pumpAndSettle();
    expect(field(tester), isEmpty);
    FilledButton add() => tester.widget<FilledButton>(find.ancestor(of: find.text('Add as book'), matching: find.byWidgetPredicate((w) => w is FilledButton)));
    expect(add().onPressed, isNull, reason: 'nothing to add yet');
    await tester.tap(find.text('Paste'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing to paste. Copy a link or some text first.'), findsOneWidget);
    await tester.enterText(pasteField(), 'Typed by hand');
    await tester.pump();
    expect(add().onPressed, isNotNull);
    expect(await books(tester), isEmpty);
    await finish(tester);
  });

  /// A picture copied in under incoming/, as the picker or a share leaves
  /// one (only a JPEG's first bytes: never drawn).
  Map<String, Object?> picture(String name, {String folder = 'incoming'}) {
    final f = File('${_tmp.path}/$folder/${name.hashCode}/$name')
      ..createSync(recursive: true)
      ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0, ...utf8.encode(name)]);
    return {'path': f.path, 'name': name, 'mime': 'image/jpeg'};
  }

  /// The pages sheet's name field.
  Finder nameField() => find.descendant(of: find.byType(PicturesSheet), matching: find.byType(TextField));

  /// The file names of the pages bound, in their order.
  List<String> boundNames() => [for (final p in _bound!) p.split('/').last];

  /// The pages sheet's Make the book, settled until the book's OCR is offered.
  Future<void> makeTheBook(WidgetTester tester) async {
    await tester.tap(find.text('Make the book'));
    await settle(tester, () => find.text('Listen to a scan?').evaluate().isNotEmpty);
  }

  Future<void> openPictures(WidgetTester tester, String how) async {
    await tester.tap(find.text('Add books'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pictures of pages'));
    await tester.pumpAndSettle();
    expect(find.text('Choose pictures'), findsOneWidget);
    expect(find.text('Take photos'), findsOneWidget);
    await tester.tap(find.text(how));
    await tester.pumpAndSettle();
  }

  testWidgets('Add books > Pictures of pages: named, bound in page order, then offered OCR', (tester) async {
    phone(tester);
    _pictures = [picture('IMG_page10.jpg'), picture('IMG_page2.jpg'), picture('IMG_page1.jpg')];
    await tester.pumpWidget(const SpikeApp());
    await settle(tester, emptyShelf);
    await openPictures(tester, 'Choose pictures');
    expect(find.text('Name this book'), findsOneWidget);
    expect(find.textContaining('The 3 pictures become its pages'), findsOneWidget);
    expect(find.text('IMG_page1.jpg'), findsOneWidget, reason: 'each page shown, by its name');
    await tester.enterText(nameField(), "Grandma's letters");
    await tester.pump();
    await tester.tap(find.text('Make the book'));
    await settle(tester, () => find.text('Listen to a scan?').evaluate().isNotEmpty);
    expect([for (final p in _bound!) p.split('/').last], ['IMG_page1.jpg', 'IMG_page2.jpg', 'IMG_page10.jpg']);
    expect(_boundTitle, "Grandma's letters");
    expect(find.textContaining('its 3 pages are pictures'), findsOneWidget);
    final shelf = await books(tester);
    expect(shelf.single.title, "Grandma's letters");
    expect(shelf.single.scan, isTrue, reason: 'it opens as its pages until OCR reads them');
    for (final p in _pictures) {
      expect(File(p['path']! as String).existsSync(), isFalse, reason: 'the copies go once bound');
    }
    // Not now: its page opens, as a picked file's does (its pages go on
    // loading there, so the clock is moved on by hand, not settled).
    await tester.tap(find.text('Not now'));
    for (var i = 0; i < 40 && find.byType(BookScreen).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(BookScreen), findsOneWidget);
    await finish(tester);
  });

  testWidgets('the pages sheet: a page taken out, one dragged to its place, an empty name refused', (tester) async {
    phone(tester);
    _pictures = [picture('IMG_page1.jpg'), picture('IMG_page2.jpg'), picture('IMG_page3.jpg')];
    await tester.pumpWidget(const SpikeApp());
    await settle(tester, emptyShelf);
    await openPictures(tester, 'Choose pictures');
    expect(find.text('3 PAGES'), findsOneWidget);

    // Page 2 taken out.
    await tester.tap(find.byTooltip('Take out page 2'));
    await tester.pumpAndSettle();
    expect(find.text('IMG_page2.jpg'), findsNothing);
    expect(find.text('2 PAGES'), findsOneWidget);

    // The first page dragged by its handle past the last.
    final gesture = await tester.startGesture(tester.getCenter(find.byIcon(Icons.drag_indicator_rounded).first));
    for (var i = 0; i < 6; i++) {
      await gesture.moveBy(const Offset(0, 40));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    // No name, no book.
    FilledButton make() => tester.widget<FilledButton>(
        find.ancestor(of: find.text('Make the book'), matching: find.byWidgetPredicate((w) => w is FilledButton)));
    await tester.enterText(nameField(), '  ');
    await tester.pump();
    expect(make().onPressed, isNull, reason: 'a book has a name');
    await tester.enterText(nameField(), 'Three pages less one');
    await tester.pump();
    expect(make().onPressed, isNotNull);
    await makeTheBook(tester);
    expect(boundNames(), ['IMG_page3.jpg', 'IMG_page1.jpg'], reason: 'in the order the sheet left them');
    expect(_boundTitle, 'Three pages less one');
    for (final p in _pictures) {
      expect(File(p['path']! as String).existsSync(), isFalse, reason: 'every copy goes, the one taken out too');
    }
    await finish(tester);
  });

  testWidgets('Take photos: one after another, in the order taken, then gone from the cache', (tester) async {
    phone(tester);
    // Named so that their names' order is not the order they were taken in.
    _photos = [picture('Photo_b.jpg', folder: 'cache/camera'), picture('Photo_a.jpg', folder: 'cache/camera')];
    await tester.pumpWidget(const SpikeApp());
    await settle(tester, emptyShelf);
    await openPictures(tester, 'Take photos');
    expect(_camera, ['first photo']);
    expect(find.text('Name this book'), findsOneWidget);
    expect(find.text('1 PAGE'), findsOneWidget);
    await tester.tap(find.text('Take another'));
    await tester.pumpAndSettle();
    expect(_camera, ['first photo', 'another photo']);
    expect(find.text('2 PAGES'), findsOneWidget);
    // The camera closed with no photo: nothing added.
    await tester.tap(find.text('Take another'));
    await tester.pumpAndSettle();
    expect(find.text('2 PAGES'), findsOneWidget);
    await tester.enterText(nameField(), 'Notes from class');
    await tester.pump();
    await makeTheBook(tester);
    expect(boundNames(), ['Photo_b.jpg', 'Photo_a.jpg']);
    expect(_camera.last, 'drop', reason: 'the photos go once the book is made');
    expect((await books(tester)).single.title, 'Notes from class');
    await finish(tester);
  });

  testWidgets('Take photos, then closing the sheet: no book, and the photos go', (tester) async {
    phone(tester);
    _photos = [picture('Photo_1.jpg', folder: 'cache/camera')];
    await tester.pumpWidget(const SpikeApp());
    await settle(tester, emptyShelf);
    await openPictures(tester, 'Take photos');
    expect(find.text('Name this book'), findsOneWidget);
    // A tap above the sheet asks first: the photos would be lost.
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.text('Discard the photos?'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Cancel')));
    await tester.pumpAndSettle();
    expect(find.text('Name this book'), findsOneWidget, reason: 'kept, photos and all');
    expect(_camera, ['first photo']);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Name this book'), findsNothing);
    expect(_camera, ['first photo', 'drop']);
    expect(await books(tester), isEmpty);

    // Back from the camera with none at all: nothing to name.
    await openPictures(tester, 'Take photos');
    expect(find.text('Name this book'), findsNothing);
    expect(_camera.last, 'drop');
    await finish(tester);
  });

  testWidgets('pictures shared from a gallery come to the pages sheet; HEIC ones on Android 8 are named', (tester) async {
    phone(tester);
    await tester.pumpWidget(const SpikeApp());
    await settle(tester, emptyShelf);
    await _shareFiles([
      picture('scan_2.jpg'),
      picture('scan_1.jpg'),
      {...picture('IMG_0001.heic'), 'mime': 'image/heic'},
    ]);
    await settle(tester, () => find.text('Name this book').evaluate().isNotEmpty);
    expect(find.text('3 PAGES'), findsOneWidget);
    expect(_pendingOpen, isNull, reason: 'the pending copy was taken, so it is not made again later');
    await makeTheBook(tester);
    expect(boundNames(), ['scan_1.jpg', 'scan_2.jpg'], reason: 'by their names at first');
    // Said at the top of the OCR sheet that opens at once: a message at the
    // foot of the screen was under the sheet, never seen.
    final left = find.textContaining('HEIC photos need Android 9 or later: 1 left out.');
    expect(left, findsOneWidget);
    final sheet = find.ancestor(of: find.text('Listen to a scan?'), matching: find.byType(BottomSheet));
    expect(find.descendant(of: sheet, matching: left), findsOneWidget);
    expect(left.hitTestable(), findsOneWidget, reason: 'nothing over it');
    expect(find.byType(SnackBar), findsNothing, reason: 'not said again under the sheet');
    await finish(tester);
  });

  testWidgets('pictures shared as the app started come to the pages sheet once the shelf is up', (tester) async {
    phone(tester);
    _pendingOpen = [picture('page_b.png'), picture('page_a.png')];
    await tester.pumpWidget(const SpikeApp());
    await settle(tester, () => find.text('Name this book').evaluate().isNotEmpty);
    expect(_pendingOpen, isNull, reason: 'taken, so not made again');
    expect(find.text('2 PAGES'), findsOneWidget);
    await makeTheBook(tester);
    expect(boundNames(), ['page_a.png', 'page_b.png']);
    await finish(tester);
  });

  testWidgets('words shared while TomeVoice runs arrive as an opened file does, once', (tester) async {
    phone(tester);
    await tester.pumpWidget(const SpikeApp());
    await settle(tester, emptyShelf);
    const share = {
      'id': 'share-1',
      'text': 'Shared from a notes app\n\nA few sentences somebody chose and shared to TomeVoice to hear them read.',
      'subject': '',
    };
    await _share(share);
    await settle(tester, bookOpen);
    expect(find.text('Shared from a notes app'), findsWidgets);
    expect(_pendingShare, isNull, reason: 'the pending copy was taken, so it is not read again later');

    // The same share again is not read twice.
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await _share(share);
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.byType(BookScreen), findsNothing);
    expect(await books(tester), hasLength(1));
    await finish(tester);
  });

  testWidgets('a share that started the app is read once the shelf is up', (tester) async {
    phone(tester);
    _pendingShare = {
      'id': 'launch',
      'text': 'Started with words\n\nSome words that opened the app, long enough to be read aloud to someone.',
      'subject': 'Ignored for words',
    };
    await tester.pumpWidget(const SpikeApp());
    await settle(tester, bookOpen);
    expect(find.byType(BookScreen), findsOneWidget);
    expect(find.text('Started with words'), findsWidgets);
    await finish(tester);
  });

  testWidgets('a link already read opens its article at once, with no network', (tester) async {
    phone(tester);
    await tester.runAsync(() async {
      final store = LibraryStore(_tmp);
      const page = '<html><body><h1>Known article</h1>'
          '<p>Text of an article read before, long enough to be a book of its own.</p></body></html>';
      await store.importMade(
        id: articleIdOf(Uri.parse('https://news.example/a')),
        name: 'Known article.html',
        bytes: Uint8List.fromList(utf8.encode(page)),
        category: await articleShelf(store),
      );
    });
    await tester.pumpWidget(const SpikeApp());
    // Its shelf, made for it.
    await settle(tester, () => find.text('Articles').evaluate().isNotEmpty);
    await _share({
      'id': 'again',
      'text': 'https://www.news.example/a/?utm_source=share',
      'subject': 'Known article',
    });
    await settle(tester, bookOpen);
    expect(find.text('Known article'), findsWidgets);
    expect(await books(tester), hasLength(1));
    await finish(tester);
  });
}
