// Widget tests for the library, the reading surface and the listening sheet,
// plus the library store's background-isolate import path.
//
// The screens talk to the platform (voices, player, storage), so the method
// channel is mocked. These are structure and wiring checks; the audio pipeline
// is tested in packages/tomevoice_audio and ingestion in
// packages/tomevoice_document, where they run without Flutter.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:tomevoice_audio/tomevoice_audio.dart' show PipelineSettings;
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/vocabulary.dart';
import 'package:tomevoice_spike/app_update.dart';
import 'package:tomevoice_spike/book_card.dart';
import 'package:tomevoice_spike/book_screen.dart';
import 'package:tomevoice_spike/brand.dart';
import 'package:tomevoice_spike/chapter_finder.dart';
import 'package:tomevoice_spike/library_screen.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/listening_session.dart';
import 'package:tomevoice_spike/home_shell.dart' show libraryAttached;
import 'package:tomevoice_spike/main.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/neural_voices.dart' show isNeural, wavBytes;
import 'package:tomevoice_spike/page_curl.dart';
import 'package:tomevoice_spike/page_tone.dart';
import 'package:tomevoice_spike/page_style.dart';
import 'package:tomevoice_spike/paged_view.dart';
import 'package:tomevoice_spike/pages_view.dart';
import 'package:tomevoice_spike/player_controls.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/scheduler.dart';
import 'package:tomevoice_spike/settings_screen.dart';
import 'package:tomevoice_spike/sources/models.dart';
import 'package:tomevoice_spike/sources/source_engine.dart';
import 'package:tomevoice_spike/sources/source_store.dart';
import 'package:tomevoice_spike/speech_service.dart';
import 'package:tomevoice_spike/theme.dart';
import 'package:tomevoice_spike/update_flow.dart';
import 'package:tomevoice_spike/ui.dart';
import 'package:tomevoice_spike/voices.dart';
import 'package:tomevoice_spike/skeleton.dart';

const _channel = MethodChannel('tomevoice/tts');

late Directory _tmp;
final _calls = <String>[];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    // Bookmarks and quotes live in one store for the app: none carried over.
    MarkStore.instance.reset();
    VocabularyStore.instance.reset();
    _tmp = Directory.systemTemp.createTempSync('tomevoice_test');
    _calls.clear();
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      _calls.add(call.method);
      return switch (call.method) {
        'launchArgs' => <String, Object?>{},
        'listEngines' => [
            {'name': 'com.google.android.tts', 'label': 'Google TTS'},
          ],
        'listVoices' => [
            {
              'name': 'ar-language',
              'locale': 'ar',
              'quality': 500,
              'networkRequired': false,
              'installed': true,
            },
            {
              'name': 'en-gb-x-gba-local',
              'locale': 'en-GB',
              'quality': 300,
              'networkRequired': false,
              'installed': true,
            },
            {
              'name': 'en-us-x-iol-network',
              'locale': 'en-US',
              'quality': 500,
              'networkRequired': true,
              'installed': true,
            },
          ],
        'outputDir' => _tmp.path,
        'playerPosition' => 0,
        'pdfInfo' => {
            'pages': 2,
            'sizes': [612, 792, 612, 792],
          },
        'pdfRender' => '${_tmp.path}/page.jpg',
        'playerEnqueue' => 0,
        _ => null,
      };
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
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

  Future<void> pumpReader(WidgetTester tester, Book book) async {
    phone(tester);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(useMaterial3: true, brightness: Brightness.light),
      home: ReaderScreen(layout: ReadingLayout.build(book)),
    ));
    await tester.pumpAndSettle();
  }

  /// Dispose the tree and let any snack bar or scheduler timer run out.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  /// Text of every span drawn with a background wash: the spoken sentence.
  String washed(WidgetTester tester) {
    final out = StringBuffer();
    for (final t in tester.widgetList<Text>(find.byType(Text))) {
      t.textSpan?.visitChildren((span) {
        if (span is TextSpan && span.style?.backgroundColor != null) {
          out.write(span.text ?? '');
        }
        return true;
      });
    }
    return out.toString();
  }

  /// Two books in the store, pumped as the app; returns their entries.
  Future<List<LibraryEntry>> pumpShelf(WidgetTester tester,
      {bool openFirst = false, bool secondToLater = false}) async {
    phone(tester);
    late List<LibraryEntry> made;
    await tester.runAsync(() async {
      final store = LibraryStore(_tmp);
      made = [];
      for (final name in ['alpha.txt', 'beta.txt']) {
        final f = File('${_tmp.path}/incoming/$name')
          ..createSync(recursive: true)
          ..writeAsStringSync('Chapter 1\n\n${'The $name story goes on. ' * 40}\n\n'
              'Chapter 2\n\n${'It keeps going here. ' * 40}');
        made.add(await store.importFile(PickedFile(path: f.path, name: name)));
      }
      if (secondToLater) await store.moveBooks({made.last.id}, 'later');
      if (openFirst) {
        final layout = await store.loadLayout(made.first.id);
        await store.saveCursor(made.first.id, cursorOf(layout.units[3]), 0.3, where: 'Chapter 1');
      }
    });
    await tester.pumpWidget(const SpikeApp());
    // The shelf, and what is attached behind it.
    for (var i = 0; i < 400 && (find.byType(BookCover).evaluate().isEmpty || !libraryAttached); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    return made;
  }

  /// Let real file IO and isolates finish, then settle the frame.
  Future<void> settleIo(WidgetTester tester, {bool Function()? until}) async {
    for (var i = 0; i < 400 && !(until?.call() ?? false); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  final chaptered = ingestString(
    'Title sheet\n\n'
    '# Chapter 1: Alpha\n\n'
    'First chapter has enough text that it counts as a real chapter to read.\n\n'
    '# Chapter 2: Beta\n\n'
    'Second chapter also has enough text that turning the page shows new sentences.',
    filename: 'novel.md',
  );

  group('library', () {
    testWidgets('an empty shelf says what to do', (tester) async {
      phone(tester);
      await tester.pumpWidget(const SpikeApp());
      // The shelf reads library.json with real file IO; each hop needs the
      // real event loop, then a pump to deliver it to the widget.
      for (var i = 0; i < 400 && find.text('Your shelf is empty').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.text('Library'), findsOneWidget);
      expect(find.text('Your shelf is empty'), findsOneWidget);
      expect(find.text('Add books'), findsOneWidget, reason: 'the empty shelf says how to start');
      expect(find.byTooltip('Add books'), findsOneWidget, reason: 'and the header always can');
      expect(find.text('PDF'), findsOneWidget);

      // The menu at the top left holds the rest of the app.
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      expect(find.byType(BrandMark), findsWidgets);
      expect(find.text('TomeVoice'), findsOneWidget);
      // The menu scrolls: the last of it may be below the fold.
      for (final place in ['History', 'Categories', 'Settings', 'About']) {
        expect(find.text(place, skipOffstage: false), findsOneWidget, reason: place);
      }
      await finish(tester);
    });

    testWidgets('a screen opened from the menu has Menu where others have Back, and Back still leaves it',
        (tester) async {
      phone(tester);
      await tester.pumpWidget(const SpikeApp());
      Future<void> settle() async {
        for (var i = 0; i < 15; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      for (var i = 0; i < 400 && find.text('Your shelf is empty').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Categories'));
      await settle();
      expect(find.text('Your shelf is empty'), findsNothing, reason: 'Categories is up');
      expect(find.byTooltip('Back'), findsNothing);
      expect(find.byTooltip('Menu'), findsOneWidget, reason: 'as on the library');

      // Its Menu opens the menu, with Categories lit; another place from it
      // takes its place.
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      expect(find.byType(BrandMark), findsWidgets);
      await tester.tap(find.text('Saved'));
      await settle();
      expect(find.byTooltip('Menu'), findsOneWidget);
      expect(find.byTooltip('Back'), findsNothing);

      // Back from it: the library, not Categories.
      await tester.binding.handlePopRoute();
      await settle();
      expect(find.text('Your shelf is empty'), findsOneWidget);
      await finish(tester);
    });
  });

  group('library rows', () {
    testWidgets('each book says what it is, how long, and where you are', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3.0; // a 360 dp wide phone
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        final store = LibraryStore(_tmp);
        for (final name in ['first.txt', 'second.md']) {
          final f = File('${_tmp.path}/incoming/$name')
            ..createSync(recursive: true)
            // Different text per file: the book id is a hash of the contents.
            ..writeAsStringSync('${'A sentence with several words in it. ' * 400}\n\nThe end of $name.');
          await store.importFile(PickedFile(path: f.path, name: name));
        }
      });
      await tester.pumpWidget(const SpikeApp());
      for (var i = 0; i < 400 && find.byType(BookCover).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.byType(BookCover), findsNWidgets(2));
      expect(find.text('TXT'), findsWidgets);
      expect(find.text('MD'), findsWidgets);
      expect(find.text('ENGLISH'), findsWidgets);
      expect(find.text('17 M'), findsWidgets, reason: '2,804 words at 165 wpm');
      expect(find.text('NEW'), findsNWidgets(2), reason: 'tiles mark unopened books');
      expect(find.byType(BookTile), findsNWidgets(2), reason: 'covers are the default view');
      expect(find.byTooltip('Add books'), findsOneWidget);
      expect(find.byType(ContinueDock), findsNothing, reason: 'nothing has been opened yet');
      await finish(tester);
    });

    testWidgets('the list view spells out where you are', (tester) async {
      File('${_tmp.path}/prefs.json').writeAsStringSync('{"gridView": false}');
      await pumpShelf(tester);
      expect(find.byType(BookRow), findsNWidgets(2));
      expect(find.textContaining('NOT STARTED'), findsNWidgets(2));
      await finish(tester);
    });
  });

  group('covers', () {
    testWidgets('a wrong picture is one tap from being replaced', (tester) async {
      phone(tester);
      await tester.runAsync(() async {
        final store = LibraryStore(_tmp);
        final f = File('${_tmp.path}/incoming/book.txt')
          ..createSync(recursive: true)
          ..writeAsStringSync('A book about covers and choosing them well. The end.');
        final e = await store.importFile(PickedFile(path: f.path, name: 'book.txt'));
        final pic = File('${_tmp.path}/incoming/wrong.jpg')..writeAsBytesSync([1, 2, 3]);
        await store.setCover(e.id, CoverMode.custom, picture: PickedFile(path: pic.path, name: 'wrong.jpg'));
      });
      await tester.pumpWidget(const SpikeApp());
      await settleIo(tester, until: () => find.text('book').evaluate().isNotEmpty);

      await tester.tap(find.text('book'));
      await settleIo(tester,
          until: () =>
              find.text('Chapters').evaluate().isNotEmpty &&
              (find.byType(CircularProgressIndicator).evaluate().isEmpty && find.byType(Skeleton).evaluate().isEmpty));
      expect(find.byTooltip('Find a chapter'), findsOneWidget);
      await tester.tap(find.byTooltip('Book options'));
      await tester.pumpAndSettle();
      expect(find.text('Find a passage'), findsOneWidget);
      await tester.tap(find.text('Change cover'));
      await tester.pumpAndSettle();
      expect(find.text('Choose a different picture'), findsOneWidget);

      await tester.tap(find.text('Choose a different picture'));
      await tester.pumpAndSettle();
      expect(_calls, contains('pickImage'));
      await finish(tester);
    });
  });

  group('reading surface', () {
    testWidgets('shows the book, its title and the player', (tester) async {
      await pumpReader(tester, specimenBook());

      expect(find.text('Specimen'), findsOneWidget);
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(find.byTooltip('Speed'), findsOneWidget);
      expect(find.byTooltip('Voice'), findsOneWidget);
      expect(find.textContaining('LEFT'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('swiping the player up opens Now Playing; close goes back', (tester) async {
      await pumpReader(tester, specimenBook());
      await tester.fling(find.byTooltip('Speed'), const Offset(0, -300), 1500);
      await tester.pumpAndSettle();
      expect(find.text('NOW READING'), findsOneWidget);
      // The page around the voice, the sentence to be read lit in it: in
      // the light theme's full ink, the rest dimmed.
      final ink = Skin.inkOn(tester.element(find.text('NOW READING')));
      bool lit(InlineSpan? s) =>
          s is TextSpan &&
          ((s.style?.color == ink && s.toPlainText().contains('quick brown fox')) ||
              (s.children ?? const []).any(lit));

      expect(tester.widgetList<Text>(find.textContaining('quick brown fox')).any((t) => lit(t.textSpan)), isTrue);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('NOW READING'), findsNothing);
      await finish(tester);
    });

    testWidgets('on its side, the player floats over the foot of the text', (tester) async {
      tester.view.physicalSize = const Size(4400, 1080);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(useMaterial3: true, brightness: Brightness.light),
        home: ReaderScreen(layout: ReadingLayout.build(specimenBook())),
      ));
      await tester.pumpAndSettle();
      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      // One row along the foot: play low on the screen, with sleep and save
      // beside it.
      expect(tester.getCenter(find.byTooltip('Play')).dy, greaterThan(size.height * 0.7));
      expect(find.byTooltip('Sleep timer'), findsOneWidget);
      expect(find.byTooltip('Save this line'), findsOneWidget);
      // The text keeps the height, and a comfortable line on the wide screen.
      final text = tester.getRect(find.textContaining('quick brown fox').first);
      expect(text.top, lessThan(200));
      final reader = tester.element(find.byType(ReaderScreen));
      final look = PageStyle.of(reader, ListeningPrefs.memory).look;
      final padding = tester.widget<ScrollablePositionedList>(find.byType(ScrollablePositionedList)).padding!.resolve(TextDirection.ltr);
      expect(look.lineWidth, lessThan(size.width - 2 * look.margin));
      expect(text.width, lessThanOrEqualTo(look.lineWidth + 0.01));
      expect(padding.left, closeTo((size.width - look.lineWidth) / 2, 0.01));
      expect(padding.right, padding.left);
      await finish(tester);
    });

    testWidgets('holding a sentence offers to keep it, and keeps it', (tester) async {
      await pumpReader(tester, specimenBook());
      final before = MarkStore.instance.all.length;
      await tester.longPress(find.textContaining('Pack my box').first);
      await tester.pumpAndSettle();
      expect(find.text('Read from here'), findsOneWidget);
      expect(find.text('Save as a quote'), findsOneWidget);
      expect(find.text('Bookmark here'), findsOneWidget);
      expect(find.textContaining('Fix how'), findsNothing, reason: 'it waits under More');
      expect(find.text('More'), findsOneWidget);
      await tester.tap(find.text('Save as a quote'));
      await tester.pumpAndSettle();
      // The sheet: take in the next sentence too, add a note, save.
      expect(find.text('Save a quote'), findsOneWidget);
      await tester.tap(find.byTooltip('One sentence more after'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'Every pangram at once');
      await tester.tap(find.text('Save 2 sentences'));
      await tester.pumpAndSettle();
      expect(MarkStore.instance.all.length, before + 1);
      final saved = MarkStore.instance.all.first;
      expect(saved.kind, MarkKind.quote);
      expect(saved.span, 2);
      expect(saved.note, 'Every pangram at once');
      await finish(tester);
    });

    testWidgets('a held word can be looked up, and its sentence translated', (tester) async {
      await pumpReader(tester, specimenBook());
      await tester.longPress(find.textContaining('Pack my box').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      final lookUp = find.textContaining(RegExp(r'^Look up "'));
      expect(lookUp, findsOneWidget);
      await tester.tap(lookUp);
      await tester.pumpAndSettle();
      // TomeVoice's own sheet first: no dictionary added yet, so it says
      // where to add one, and the phone's dictionary app is a tap away.
      expect(_calls, isNot(contains('lookUp')));
      expect(find.textContaining('Settings > Dictionaries > Add'), findsOneWidget);
      await tester.tap(find.text('Dictionary app'));
      await tester.pumpAndSettle();
      expect(_calls, contains('lookUp'));
      // No dictionary app answered (the test's phone has none): it says so.
      expect(find.textContaining('No app on this phone looks words up'), findsOneWidget);
      await tester.longPress(find.textContaining('Pack my box').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Translate'));
      await tester.pumpAndSettle();
      expect(_calls, contains('translate'));
      await finish(tester);
    });

    testWidgets('book text is set in the reading face', (tester) async {
      await pumpReader(tester, specimenBook());
      final text = tester.widget<Text>(find.textContaining('quick brown fox').first);
      expect(text.style?.fontFamily, 'Newsreader');
      expect(text.style?.fontSize, greaterThanOrEqualTo(18));
      await finish(tester);
    });

    testWidgets('the sentence to be read is marked, and next moves it', (tester) async {
      await pumpReader(tester, specimenBook());
      expect(washed(tester), startsWith('The quick brown fox'));

      await tester.tap(find.byTooltip('Next sentence'));
      await tester.pumpAndSettle();
      expect(washed(tester), startsWith('Pack my box'));

      await tester.tap(find.byTooltip('Previous sentence'));
      await tester.pumpAndSettle();
      expect(washed(tester), startsWith('The quick brown fox'));
      await finish(tester);
    });

    testWidgets('press and hold, Read from here, reads from there; a tap does not', (tester) async {
      await pumpReader(tester, specimenBook());
      final target = find.textContaining('Press and hold any sentence');
      await tester.dragUntilVisible(target, find.byType(ScrollablePositionedList), const Offset(0, -200));
      await tester.pumpAndSettle();
      final before = washed(tester);
      await tester.tap(target);
      await tester.pump(const Duration(milliseconds: 50));
      expect(washed(tester), before);
      await tester.longPress(target);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Read from here'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(washed(tester), anyOf(startsWith('Open the library'),
          startsWith('Playback walks'), startsWith('Press and hold any sentence')));
      await finish(tester);
    });

    testWidgets('opens on the first chapter, not a cover sheet', (tester) async {
      await pumpReader(tester, chaptered);
      expect(find.textContaining('Chapter 1: Alpha'), findsWidgets);
      expect(find.text('Title sheet'), findsNothing);
      // A title with its own number gets no second one above it.
      expect(find.text('CHAPTER 2'), findsNothing);

      await tester.tap(find.byTooltip('Next chapter'));
      await tester.pumpAndSettle();
      expect(washed(tester), 'Chapter 2: Beta');
      await finish(tester);
    });

    testWidgets('contents lists chapters and jumps to one', (tester) async {
      await pumpReader(tester, chaptered);
      await tester.tap(find.byKey(const ValueKey('contents')));
      await tester.pumpAndSettle();

      expect(find.text('Contents'), findsOneWidget);
      await tester.tap(find.text('Chapter 2: Beta').last);
      await tester.pumpAndSettle();
      expect(washed(tester), 'Chapter 2: Beta');
      await finish(tester);
    });

    testWidgets('looking ahead names the chapter on screen; Play goes back to the voice', (tester) async {
      phone(tester);
      // Long enough that the second chapter can sit at the top of the screen.
      final para = List.filled(30, 'A long paragraph of the story goes on here for a while.').join(' ');
      final layout = ReadingLayout.build(ingestString(
        '# Alpha\n\n${List.filled(12, para).join('\n\n')}\n\n'
        '# Beta\n\n${List.filled(12, para).join('\n\n')}',
        filename: 'novel.md',
      ));
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(useMaterial3: true, brightness: Brightness.light),
        // A web novel's numbers, and the second chapter looked ahead to.
        home: ReaderScreen(layout: layout, chapterNumberOf: (c) => c + 3221, viewSection: layout.chapters[1]),
      ));
      await tester.pumpAndSettle();

      expect(find.text('CHAPTER 3222'), findsOneWidget);
      expect(find.text('BETA'), findsOneWidget);
      expect(find.textContaining('3222/'), findsOneWidget);
      expect(find.text('Back to reading'), findsOneWidget);
      // The place being read is off screen, where it was.
      expect(washed(tester), isEmpty);

      await tester.tap(find.byTooltip('Play'));
      // The page travels back: a fade, a jump, a frame, then it scrolls up.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('ALPHA'), findsOneWidget);
      expect(find.textContaining('3221/'), findsOneWidget);
      expect(washed(tester), 'Alpha');
      await finish(tester);
    });
  });

  group('reading without the voice', () {
    /// Two chapters long enough to scroll and to fill several pages.
    ReadingLayout longBook() {
      final para = List.filled(30, 'A long paragraph of the story goes on here for a while.').join(' ');
      return ReadingLayout.build(ingestString(
        '# Alpha\n\n${List.filled(12, para).join('\n\n')}\n\n'
        '# Beta\n\nBeta opens here. ${List.filled(12, para).join('\n\n')}',
        filename: 'novel.md',
      ));
    }

    Future<void> pumpLong(WidgetTester tester, ReadingLayout layout) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(useMaterial3: true, brightness: Brightness.light),
        home: ReaderScreen(layout: layout),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('scrolling on moves the place, with no way back to a voice', (tester) async {
      final layout = longBook();
      await pumpLong(tester, layout);
      expect(find.textContaining('1/2'), findsOneWidget);
      await tester.fling(find.byType(ScrollablePositionedList), const Offset(0, -3000), 3000);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      // Read on by scrolling: there is no voice to go back to, the place is
      // where the reader is, and the wash does not follow the eyes about.
      expect(find.text('Back to reading').hitTestable(), findsNothing);
      expect(washed(tester), isEmpty);
      final beta = find.text('Beta', findRichText: true);
      await tester.dragUntilVisible(beta, find.byType(ScrollablePositionedList), const Offset(0, -600), maxIteration: 100);
      await tester.pumpAndSettle();
      // Bring the new chapter's first lines up to where the eye reads.
      final top = tester.getTopLeft(find.byType(ScrollablePositionedList)).dy;
      await tester.drag(find.byType(ScrollablePositionedList), Offset(0, top + 40 - tester.getTopLeft(beta).dy));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.textContaining('2/2'), findsOneWidget);
      // Play reads from there.
      await tester.tap(find.byTooltip('Play'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(washed(tester), isNotEmpty);
      await finish(tester);
    });

    testWidgets('pages: a tap at the side turns, the middle shows the bars', (tester) async {
      ListeningPrefs.memory.pages = true;
      final layout = longBook();
      await pumpLong(tester, layout);
      expect(find.byType(PagedBook), findsOneWidget);
      expect(find.textContaining(RegExp(r'^1 / \d+$')), findsOneWidget);
      expect(find.textContaining('MIN LEFT IN CHAPTER'), findsOneWidget);

      final size = tester.getSize(find.byType(PagedBook));
      final middle = tester.getCenter(find.byType(PagedBook));
      await tester.tapAt(Offset(size.width - 20, middle.dy));
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^2 / \d+$')), findsOneWidget);
      await tester.tapAt(Offset(20, middle.dy));
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^1 / \d+$')), findsOneWidget);

      // Play remains reachable in the compact player; a middle tap opens
      // the full controls and the top bar.
      expect(find.byTooltip('Play').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Expand player').hitTestable(), findsOneWidget);
      await tester.tapAt(middle);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Play').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Expand player'), findsNothing);
      expect(find.byTooltip('Search').hitTestable(), findsOneWidget);
      await finish(tester);
    });

    testWidgets('pages turn into the next chapter and back', (tester) async {
      ListeningPrefs.memory.pages = true;
      ListeningPrefs.memory.pageTurn = 'none';
      final layout = longBook();
      await pumpLong(tester, layout);
      final total = int.parse(RegExp(r'/ (\d+)$')
          .firstMatch(tester.widget<Text>(find.textContaining(RegExp(r'^1 / \d+$'))).data!)!
          .group(1)!);
      final size = tester.getSize(find.byType(PagedBook));
      final y = tester.getCenter(find.byType(PagedBook)).dy;
      for (var i = 0; i < total; i++) {
        await tester.tapAt(Offset(size.width - 20, y));
        await tester.pumpAndSettle();
      }
      expect(find.text('BETA'), findsWidgets);
      expect(find.textContaining('2/2'), findsOneWidget);
      await tester.tapAt(Offset(20, y));
      await tester.pumpAndSettle();
      expect(find.text('$total / $total'), findsOneWidget);
      expect(find.textContaining('1/2'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a page curls over: half turned, the next shows beneath', (tester) async {
      ListeningPrefs.memory.pages = true;
      await pumpLong(tester, longBook());
      expect(find.byType(PageCurl), findsOneWidget);
      final size = tester.getSize(find.byType(PagedBook));
      final y = tester.getCenter(find.byType(PagedBook)).dy;
      await tester.tapAt(Offset(size.width - 20, y));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 280));
      // Mid-turn: the turning page, its back and the page beneath.
      expect(find.textContaining(RegExp(r'^1 / \d+$')), findsWidgets);
      expect(find.textContaining(RegExp(r'^2 / \d+$')), findsWidgets);
      expect(find.byType(ClipPath), findsWidgets);
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^1 / \d+$')), findsNothing);
      expect(find.textContaining(RegExp(r'^2 / \d+$')), findsOneWidget);
      // A drag back turns it back.
      await tester.dragFrom(Offset(60, y), Offset(size.width * 0.8, 0));
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^1 / \d+$')), findsOneWidget);
      await finish(tester);
    });

    testWidgets('on its side, two pages lie open and turn together', (tester) async {
      ListeningPrefs.memory.pages = true;
      tester.view.physicalSize = const Size(2340, 1080);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(useMaterial3: true, brightness: Brightness.light),
        home: ReaderScreen(layout: longBook()),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^1 / \d+$')), findsOneWidget);
      expect(find.textContaining(RegExp(r'^2 / \d+$')), findsOneWidget);
      final box = tester.getRect(find.byType(PagedBook));
      await tester.tapAt(Offset(box.right - 30, box.center.dy));
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'^3 / \d+$')), findsOneWidget);
      expect(find.textContaining(RegExp(r'^4 / \d+$')), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a page tone lays its paper under the text', (tester) async {
      // The page's ground, and the same drawn again in the fades at the
      // text's edges.
      Iterable<PageTone> tones() => tester.widgetList<PageGround>(find.byType(PageGround)).map((g) => g.tone);
      ListeningPrefs.memory.pageTone = 'papyrus';
      await pumpLong(tester, longBook());
      expect(tones(), everyElement(PageTone.papyrus));
      ListeningPrefs.memory
        ..pageTone = 'app'
        ..save();
      await tester.pumpAndSettle();
      expect(tones(), everyElement(PageTone.app));
      await finish(tester);
    });

    testWidgets('turning the phone keeps the scroll where it was read to', (tester) async {
      // On its side the reader's parts sat in another order, so the text
      // was built afresh at the place the book was opened.
      await pumpLong(tester, longBook());
      final list = find.byType(ScrollablePositionedList);
      final beta = find.text('Beta', findRichText: true);
      await tester.dragUntilVisible(beta, list, const Offset(0, -600), maxIteration: 100);
      final top = tester.getTopLeft(list).dy;
      await tester.drag(list, Offset(0, top + 40 - tester.getTopLeft(beta).dy));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.textContaining('2/2'), findsOneWidget);
      // The place stayed in the second chapter all along; what is on the
      // screen went back to the first.
      final opening = find.textContaining('Beta opens here', findRichText: true);
      expect(opening, findsOneWidget);
      for (final size in const [Size(2340, 1080), Size(1080, 2340)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pumpAndSettle();
        expect(opening, findsOneWidget, reason: 'the second chapter still on screen at $size');
        expect(find.textContaining('2/2'), findsOneWidget, reason: 'at $size');
      }
      await finish(tester);
    });

    testWidgets('a footnote is on the page, in both modes, but not among what is read', (tester) async {
      const html = '<html><body><h1>One</h1>'
          '<p>It was a dark night.<a role="doc-noteref" href="#n1">1</a> Then it rained for a long while.</p>'
          '<aside role="doc-footnote" id="n1"><p>A note on the night.</p></aside>'
          '<p>The morning came at last and the road was dry again.</p></body></html>';
      final layout = ReadingLayout.build(ingestString(html, filename: 'note.html'), displayOnly: true);
      expect(layout.units.map((u) => u.text).join(' '), isNot(contains('A note on the night')));
      expect(layout.items.where((i) => i.displayOnly), hasLength(1));
      final semantics = tester.ensureSemantics();
      await pumpLong(tester, layout);
      expect(find.textContaining('A note on the night'), findsOneWidget);
      ListeningPrefs.memory
        ..pages = true
        ..save();
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel(RegExp('A note on the night')), findsWidgets);
      semantics.dispose();
      await finish(tester);
    });

    testWidgets('an Arabic book is set right to left', (tester) async {
      final para = List.filled(10, 'هذه جملة من القصة تستمر قليلا.').join(' ');
      await pumpLong(tester, ReadingLayout.build(ingestString('# الفصل\n\n$para\n\n$para', filename: 'book.md')));
      final para0 = find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().startsWith('هذه')).first;
      expect(Directionality.of(tester.element(para0)), TextDirection.rtl);
      // The reader's own bars stay as they are.
      expect(Directionality.of(tester.element(find.byType(ScrollablePositionedList))), TextDirection.rtl);
      expect(Directionality.of(tester.element(find.byType(ReaderScreen))), TextDirection.ltr);
      await finish(tester);
    });

    testWidgets("the scroll is in the page tone's ink, whatever the phone's theme", (tester) async {
      // A paper tone on a phone that has gone dark (and the dim one on a light
      // phone): the text took the app's ink, near-white on cream paper.
      Color inkOfText() {
        final para = find.byWidgetPredicate((w) =>
            w is RichText && w.text.toPlainText().startsWith('A long paragraph of the story'));
        return (tester.widget<RichText>(para.first).text as TextSpan).style!.color!;
      }

      for (final (tone, brightness) in [
        (PageTone.papyrus, Brightness.dark),
        (PageTone.eink, Brightness.dark),
        (PageTone.dusk, Brightness.light),
      ]) {
        ListeningPrefs.memory.pageTone = tone.id;
        phone(tester);
        await tester.pumpWidget(MaterialApp(
          key: ValueKey(tone.id),
          theme: ThemeData(useMaterial3: true, brightness: brightness),
          home: ReaderScreen(layout: longBook()),
        ));
        await tester.pumpAndSettle();
        expect(inkOfText(), tone.ink, reason: '${tone.id} on a ${brightness.name} phone');
      }
      await finish(tester);
    });

    testWidgets('a new page tone keeps the page turned to', (tester) async {
      // Pages turned on while reading, so they first opened at that place.
      ListeningPrefs.memory.pageTurn = 'none';
      await pumpLong(tester, longBook());
      ListeningPrefs.memory
        ..pages = true
        ..save();
      await tester.pumpAndSettle();
      final size = tester.getSize(find.byType(PagedBook));
      final y = tester.getCenter(find.byType(PagedBook)).dy;
      for (var i = 0; i < 2; i++) {
        await tester.tapAt(Offset(size.width - 20, y));
        await tester.pumpAndSettle();
      }
      expect(find.textContaining(RegExp(r'^3 / \d+$')), findsOneWidget);
      final book = tester.state(find.byType(PagedBook));
      // Theme to Papyrus (a vignette), to Ink (none), and back to Theme.
      for (final tone in ['papyrus', 'ink', 'app']) {
        ListeningPrefs.memory
          ..pageTone = tone
          ..save();
        await tester.pumpAndSettle();
        expect(find.textContaining(RegExp(r'^3 / \d+$')), findsOneWidget, reason: tone);
        expect(tester.state(find.byType(PagedBook)), same(book), reason: tone);
      }
      await finish(tester);
    });

    testWidgets('pages and scroll keep the place between them', (tester) async {
      final layout = longBook();
      await pumpLong(tester, layout);
      await tester.tap(find.byKey(const ValueKey('contents')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Beta').last);
      await tester.pumpAndSettle();
      // A jump while reading leaves a way back.
      expect(find.text('Back to where you were'), findsOneWidget);

      ListeningPrefs.memory
        ..pages = true
        ..save();
      await tester.pumpAndSettle();
      expect(find.byType(PagedBook), findsOneWidget);
      expect(find.textContaining('2/2'), findsOneWidget);

      ListeningPrefs.memory
        ..pages = false
        ..save();
      await tester.pumpAndSettle();
      expect(find.byType(PagedBook), findsNothing);
      expect(find.textContaining('2/2'), findsOneWidget);

      await tester.tap(find.text('Back to where you were'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.textContaining('1/2'), findsOneWidget);
      expect(find.text('Back to where you were'), findsNothing);
      await finish(tester);
    });

    testWidgets('a page is bookmarked from the bar, shows a ribbon, and is listed', (tester) async {
      ListeningPrefs.memory.pages = true;
      final layout = longBook();
      await pumpLong(tester, layout);
      final middle = tester.getCenter(find.byType(PagedBook));
      final size = tester.getSize(find.byType(PagedBook));
      // Turn on a page, then bring the bars up.
      await tester.tapAt(Offset(size.width - 20, middle.dy));
      await tester.pumpAndSettle();
      await tester.tapAt(middle);
      await tester.pumpAndSettle();

      expect(find.byTooltip('Bookmark this page'), findsOneWidget);
      await tester.tap(find.byTooltip('Bookmark this page'));
      await tester.pumpAndSettle();
      expect(MarkStore.instance.forBook(layout.book.id).where((m) => m.kind == MarkKind.bookmark), hasLength(1));
      expect(find.byTooltip('Remove bookmark'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == 'Bookmarked'), findsWidgets, reason: 'the ribbon on the page');

      // Back a page: not bookmarked there.
      await tester.tapAt(Offset(20, middle.dy));
      await tester.pumpAndSettle();
      await tester.tapAt(middle);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Bookmark this page'), findsOneWidget);

      // The list, and a jump back to it with the way back.
      final bookmark = find.descendant(of: find.byTooltip('Bookmark this page'), matching: find.byType(InkWell)).first;
      await tester.longPress(bookmark);
      await tester.pumpAndSettle();
      expect(find.text('Bookmarks'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.bookmark_rounded).last);
      await tester.pumpAndSettle();
      expect(find.text('Back to where you were'), findsOneWidget);
      expect(find.byTooltip('Remove bookmark'), findsOneWidget);

      // Off again, with Undo.
      await tester.tap(find.byTooltip('Remove bookmark'));
      await tester.pumpAndSettle();
      expect(MarkStore.instance.forBook(layout.book.id), isEmpty);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(MarkStore.instance.forBook(layout.book.id), hasLength(1));
      await finish(tester);
    });

    testWidgets('in pages the pills come and go with the bars', (tester) async {
      ListeningPrefs.memory.pages = true;
      final layout = longBook();
      await pumpLong(tester, layout);
      final middle = tester.getCenter(find.byType(PagedBook));
      final size = tester.getSize(find.byType(PagedBook));
      await tester.tapAt(middle);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('contents')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Beta').last);
      await tester.pumpAndSettle();
      expect(find.text('Back to where you were').hitTestable(), findsOneWidget);
      // A page turned: the bars go, and the pill with them.
      await tester.tapAt(Offset(size.width - 20, middle.dy));
      await tester.pumpAndSettle();
      expect(find.text('Back to where you were').hitTestable(), findsNothing);
      await tester.tapAt(middle);
      await tester.pumpAndSettle();
      expect(find.text('Back to where you were').hitTestable(), findsOneWidget);
      await finish(tester);
    });

    testWidgets('on the scroll a paragraph is bookmarked and its ribbon shows', (tester) async {
      final layout = longBook();
      await pumpLong(tester, layout);
      await tester.tap(find.byTooltip('Bookmark this page'));
      await tester.pumpAndSettle();
      // (The list keeps a second, hidden copy of its rows.)
      expect(find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == 'Bookmarked'), findsWidgets);
      expect(find.byTooltip('Remove bookmark'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove bookmark'));
      await tester.pumpAndSettle();
      expect(find.byWidgetPredicate((w) => w is Icon && w.semanticLabel == 'Bookmarked'), findsNothing);
      await finish(tester);
    });

    testWidgets('indented paragraphs have no gap and an indent', (tester) async {
      final blankLine = String.fromCharCodes([10, 10]);
      ListeningPrefs.memory.indent = true;
      final layout = ReadingLayout.build(ingestString(
        ['# Alpha', 'The first paragraph.', 'The second paragraph.', 'The third paragraph.'].join(blankLine),
        filename: 'short.md',
      ));
      await pumpLong(tester, layout);
      // The second paragraph of a chapter opens with the indent's space.
      final indents = find.byWidgetPredicate((w) => w is SizedBox && w.width != null && w.width! > 20 && w.height == null);
      expect(indents, findsWidgets);
      await finish(tester);
    });
  });

  group('reading on after leaving', () {
    /// The speech mock, but with sound: every sentence a short silent WAV,
    /// and the playback head never moving, so a book stays in mid-reading.
    void withSound() {
      var n = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
        _calls.add(call.method);
        return switch (call.method) {
          'synthesise' => () {
              final f = File('${_tmp.path}/s${n++}.wav')..writeAsBytesSync(wavBytes(Float32List(2400), 24000));
              return <String, Object?>{'wavPath': f.path, 'engineId': 'test', 'rangeEvents': const []};
            }(),
          'outputDir' => _tmp.path,
          'playerPosition' => 0,
          'playerEnqueue' => 0,
          'listEngines' => const [],
          'listVoices' => const [],
          _ => null,
        };
      });
    }

    Future<NavigatorState> pumpShelf(WidgetTester tester) async {
      phone(tester);
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(navigatorKey: nav, home: const Scaffold(body: Text('Shelf'))));
      return nav.currentState!;
    }

    testWidgets('back while it reads: the voice reads on; the book opened again takes it back', (tester) async {
      withSound();
      final store = LibraryStore(_tmp);
      final layout = ReadingLayout.build(specimenBook());
      final nav = await pumpShelf(tester);
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(layout: layout, store: store))));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Play'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byTooltip('Pause'), findsOneWidget);

      await nav.maybePop();
      await tester.pumpAndSettle();
      expect(find.text('Shelf'), findsOneWidget);
      final bg = BackgroundReading.current.value;
      expect(bg, isNotNull, reason: 'Back did not stop the voice');
      expect(bg!.bookId, layout.book.id);
      expect(bg.playing, isTrue);
      final player = bg.player;

      // Paused and played again from outside the book (the library's player).
      await bg.pause();
      expect(bg.playingNow.value, isFalse);
      await bg.resume();
      expect(bg.playingNow.value, isTrue);

      // The book again: the same voice, still reading, taken back.
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(layout: layout, store: store))));
      await tester.pumpAndSettle();
      expect(BackgroundReading.current.value, isNull);
      expect(find.byTooltip('Pause'), findsOneWidget);
      expect(player.isPlaying, isTrue);
      await player.stop();
      await finish(tester);
    });

    testWidgets('a chapter picked in Contents while paused is only looked at, with the way back', (tester) async {
      // Paused counts as listening (the owner's choice, 18 November): the
      // voice keeps its place, and Back to reading returns to it.
      withSound();
      final store = LibraryStore(_tmp);
      final nav = await pumpShelf(tester);
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(layout: ReadingLayout.build(chaptered), store: store))));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Play'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('contents')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chapter 2: Beta').last);
      await tester.pumpAndSettle();
      // Looking, not moved: the way back is to the voice, not to a place
      // left behind.
      expect(find.text('Back to reading'), findsOneWidget);
      expect(find.text('Back to where you were'), findsNothing);
      await finish(tester);
    });

    testWidgets("the pen over the player (its own button, the player's controls in their places) opens the book's journal at the voice's chapter", (tester) async {
      withSound();
      final store = LibraryStore(_tmp);
      final nav = await pumpShelf(tester);
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(layout: ReadingLayout.build(chaptered), store: store))));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Write in your journal'));
      await tester.pumpAndSettle();
      expect(find.text('HOW AM I FEELING?'), findsOneWidget);
      expect(find.textContaining('WRITING AT CHAPTER'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('HOW AM I FEELING?'), findsNothing);
      await finish(tester);
    });

    testWidgets("while another chapter is looked at, the player names the voice's", (tester) async {
      withSound();
      final store = LibraryStore(_tmp);
      final long = ingestString(
        [
          for (final (n, name) in [(1, 'Alpha'), (2, 'Beta'), (3, 'Gamma')]) ...[
            '# Chapter $n: $name',
            for (var p = 0; p < 30; p++) 'Paragraph $p of chapter $n goes on long enough to fill a line or two of the page.',
          ],
        ].join('\n\n'),
        filename: 'long.md',
      );
      final nav = await pumpShelf(tester);
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(layout: ReadingLayout.build(long), store: store))));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Play'));
      await tester.pump(const Duration(milliseconds: 300));
      // Playing, the voice's glow never settles: frames enough for a sheet.
      Future<void> frames() async {
        for (var i = 0; i < 16; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      await tester.tap(find.byKey(const ValueKey('contents')));
      await frames();
      await tester.tap(find.text('Chapter 3: Gamma').last);
      await frames();
      expect(find.text('Back to reading'), findsOneWidget);
      expect(find.textContaining('READING CHAPTER 1'), findsOneWidget, reason: "the voice's chapter, named");
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump(const Duration(milliseconds: 300));
      await finish(tester);
    });

    testWidgets('another book played stops the one in the background; off, Back stops', (tester) async {
      withSound();
      final store = LibraryStore(_tmp);
      final a = ReadingLayout.build(specimenBook());
      final b = ReadingLayout.build(chaptered);
      final nav = await pumpShelf(tester);
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(layout: a, store: store))));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Play'));
      await tester.pump(const Duration(milliseconds: 300));
      await nav.maybePop();
      await tester.pumpAndSettle();
      expect(BackgroundReading.current.value?.bookId, a.book.id);

      // Another book opened: the first reads on until this one plays.
      unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(layout: b, store: store))));
      await tester.pumpAndSettle();
      expect(BackgroundReading.current.value?.bookId, a.book.id);
      await tester.tap(find.byTooltip('Play'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(BackgroundReading.current.value, isNull);

      // With the setting off, Back stops it.
      ListeningPrefs.memory.keepReading = false;
      await nav.maybePop();
      await tester.pumpAndSettle();
      expect(BackgroundReading.current.value, isNull);
      await finish(tester);
    });
  });

  group('listening controls', () {
    // A player the tests can steer: the head where they put it, the phone's
    // answer to a request for its audio, and every card update kept.
    var head = 0;
    var queued = 0;
    var focus = 'granted';
    final sessions = <Map<Object?, Object?>>[];

    /// [tone]: each sentence a second of sound, so its words have places.
    void withPlayer({bool tone = false}) {
      head = 0;
      queued = 0;
      focus = 'granted';
      sessions.clear();
      var n = 0;
      final said = tone
          ? Float32List.fromList([for (var i = 0; i < 24000; i++) 0.5 * math.sin(i * 2 * math.pi * 220 / 24000)])
          : Float32List(2400);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
        _calls.add(call.method);
        return switch (call.method) {
          'synthesise' => () {
              final f = File('${_tmp.path}/s${n++}.wav')..writeAsBytesSync(wavBytes(said, 24000));
              return <String, Object?>{'wavPath': f.path, 'engineId': 'test', 'rangeEvents': const []};
            }(),
          'playerEnqueue' => () {
              final start = queued;
              queued += ((call.arguments as Map)['pcm'] as Uint8List).length ~/ 2;
              return start;
            }(),
          'playerStop' => () {
              queued = 0;
              head = 0;
              return null;
            }(),
          'playerPosition' => head,
          'requestFocus' => focus,
          'session' => () {
              sessions.add(call.arguments as Map);
              return null;
            }(),
          'outputDir' => _tmp.path,
          'listEngines' => const [],
          'listVoices' => const [],
          _ => null,
        };
      });
    }

    /// A platform event, as the phone sends one.
    Future<void> event(WidgetTester tester, Map<String, Object?> e) async {
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'tomevoice/tts',
        const StandardMethodCodec().encodeMethodCall(MethodCall('platformEvent', e)),
        (_) {},
      );
      await tester.pump();
    }

    /// Let real IO and isolates (the render after each sentence) run, a frame
    /// between, until [until] holds. (Not pumpAndSettle: the ring round Play
    /// turns for as long as a sentence is being made.)
    Future<void> io(WidgetTester tester, bool Function() until) async {
      for (var i = 0; i < 400 && !until(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 20));
      }
    }

    Future<void> playing(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Play'));
      await tester.pump();
      await io(tester, () => _calls.contains('playerEnqueue'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byTooltip('Pause'), findsOneWidget);
    }

    Future<void> openReader(WidgetTester tester, Book book, {LibraryStore? store}) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(home: ReaderScreen(layout: ReadingLayout.build(book), store: store)));
      await tester.pumpAndSettle();
    }

    testWidgets('nothing is polled while paused', (tester) async {
      withPlayer();
      await openReader(tester, specimenBook());
      await playing(tester);
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump(const Duration(seconds: 1));
      final polled = _calls.where((c) => c == 'playerPosition').length;
      await tester.pump(const Duration(seconds: 3));
      expect(_calls.where((c) => c == 'playerPosition').length, polled,
          reason: 'the 40 ms poll ran on while paused');
      await finish(tester);
    });

    testWidgets('Pause lets the word being said finish', (tester) async {
      withPlayer(tone: true);
      await openReader(tester, specimenBook());
      await playing(tester);
      head = 100;
      await tester.pump(const Duration(milliseconds: 80));
      _calls.clear();
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byTooltip('Play'), findsOneWidget, reason: 'the button answers at once');
      expect(_calls, isNot(contains('playerPause')), reason: 'cut in the middle of a word');
      head = 24000;
      await tester.pump(const Duration(milliseconds: 60));
      expect(_calls, contains('playerPause'));
      await finish(tester);
    });

    testWidgets('Play during a call waits for it to end, then reads', (tester) async {
      withPlayer();
      focus = 'delayed';
      await openReader(tester, specimenBook());
      await tester.tap(find.byTooltip('Play'));
      await tester.pump();
      await io(tester, () => _calls.contains('playerEnqueue'));
      expect(find.byTooltip('Play'), findsOneWidget, reason: 'it read over the call');
      expect(_calls, isNot(contains('playerResume')));

      focus = 'granted';
      await event(tester, {'type': 'focusGain'});
      await tester.pump(const Duration(milliseconds: 100));
      expect(_calls, contains('playerResume'));
      expect(find.byTooltip('Pause'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('with the audio refused, Play says so instead of reading over it', (tester) async {
      withPlayer();
      focus = 'failed';
      await openReader(tester, specimenBook());
      await tester.tap(find.byTooltip('Play'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(find.textContaining("The phone's audio is taken"), findsOneWidget);
      await finish(tester);
    });

    testWidgets('after a short interruption it goes on from the sentence\'s start; after a long one it waits',
        (tester) async {
      withPlayer();
      await openReader(tester, specimenBook());
      await playing(tester);
      head = 100;
      await tester.pump(const Duration(milliseconds: 80));

      await event(tester, {'type': 'focusLossTransient'});
      expect(find.byTooltip('Play'), findsOneWidget);
      _calls.clear();
      await event(tester, {'type': 'focusGain'});
      await io(tester, () => _calls.contains('playerEnqueue'));
      // Queued again from the start, not resumed mid-word.
      expect(_calls, containsAllInOrder(['playerStop', 'playerEnqueue']));
      expect(_calls, isNot(contains('playerResume')));
      expect(find.byTooltip('Pause'), findsOneWidget);

      await event(tester, {'type': 'focusLossTransient'});
      await tester.pump(const Duration(minutes: 2));
      await event(tester, {'type': 'focusGain'});
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byTooltip('Play'), findsOneWidget, reason: 'a long call does not resume on its own');
      await finish(tester);
    });

    testWidgets('after a pause of a few seconds, Play goes back to the start of the sentence', (tester) async {
      withPlayer();
      await openReader(tester, specimenBook());
      await playing(tester);
      head = 100;
      await tester.pump(const Duration(milliseconds: 80));

      // A moment: it carries on where it was.
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump(const Duration(seconds: 1));
      _calls.clear();
      await tester.tap(find.byTooltip('Play'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(_calls, contains('playerResume'));
      expect(_calls, isNot(contains('playerStop')));

      // Longer: from the sentence's start, queued again (nothing made again).
      await tester.tap(find.byTooltip('Pause'));
      await tester.pump(const Duration(seconds: 4));
      _calls.clear();
      await tester.tap(find.byTooltip('Play'));
      await io(tester, () => _calls.contains('playerEnqueue'));
      expect(_calls, containsAllInOrder(['playerStop', 'playerEnqueue']));
      await finish(tester);
    });

    testWidgets('a player that stops moving is started again once, then reading stops and says why', (tester) async {
      withPlayer();
      await openReader(tester, specimenBook());
      await playing(tester);
      head = 10;
      _calls.clear();
      for (var i = 0; i < 140; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(_calls, containsAllInOrder(['playerStop', 'playerEnqueue']), reason: 'started again from the sentence');
      expect(find.byTooltip('Pause'), findsOneWidget);

      head = 10;
      for (var i = 0; i < 140; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(find.byTooltip('Play'), findsOneWidget);
      expect(find.textContaining('The audio stopped'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('headphones skip a sentence; set to Chapter, a chapter', (tester) async {
      withPlayer();
      await openReader(tester, chaptered);
      final first = washed(tester);
      await event(tester, {'type': 'action', 'action': 'next', 'value': 0});
      await tester.pumpAndSettle();
      final second = washed(tester);
      expect(second, isNot(first));
      expect(second, isNot(startsWith('Chapter 2')), reason: 'one double press lost a whole chapter');

      ListeningPrefs.memory.skipBy = SkipBy.chapter;
      await event(tester, {'type': 'action', 'action': 'next', 'value': 0});
      await tester.pumpAndSettle();
      expect(washed(tester), startsWith('Chapter 2'));
      await finish(tester);
    });

    testWidgets('speed can be a book\'s own, leaving every other book\'s alone', (tester) async {
      withPlayer();
      final book = specimenBook();
      await openReader(tester, book);
      await tester.tap(find.byTooltip('Speed'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('For this book only'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1.5×'));
      await tester.pumpAndSettle();
      final prefs = ListeningPrefs.memory;
      expect(prefs.speedFor(book.id), 1.5);
      expect(prefs.settings.speedScale, 1.0, reason: 'other books keep theirs');
      expect(prefs.speedFor('another book'), 1.0);
      expect(prefs.settingsFor(null, book: book.id).speedScale, 1.5, reason: 'and it is what the voice is given');
      await finish(tester);
    });

    testWidgets('a natural voice that fails hands the sentence to the phone\'s voice, and says so', (tester) async {
      withPlayer();
      final service = _NaturalFails(_tmp);
      final layout = ReadingLayout.build(specimenBook());
      final player = PlaybackScheduler(
        service: service,
        units: layout.units,
        settingsFor: (text) => const PipelineSettings().copyWith(text: text),
        engineIdOf: () => null,
        voiceNameOf: () => 'neural:en_US-kristin-medium',
        pauseAfter: (_) => 100,
        fallbackVoiceOf: () => 'en-gb-x-gba-local',
      );
      await tester.pumpWidget(const SizedBox());
      unawaited(player.play(0));
      await io(tester, () => _calls.contains('playerEnqueue'));
      expect(service.asked.take(2), ['neural:en_US-kristin-medium', 'en-gb-x-gba-local']);
      expect(player.notice.value, contains('Kristin'));
      expect(player.unit.value, 0, reason: 'the sentence was read, not skipped');
      await tester.pump(const Duration(milliseconds: 200));
      expect(service.asked.skip(2), everyElement('en-gb-x-gba-local'), reason: 'not asked again');
      await player.stop();
      player.dispose();
      await finish(tester);
    });

    testWidgets('the sleep timer that fired in the background does not fire again; Save works there', (tester) async {
      withPlayer();
      final store = LibraryStore(_tmp);
      final layout = ReadingLayout.build(specimenBook());
      phone(tester);
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(navigatorKey: nav, home: const Scaffold(body: Text('Shelf'))));
      unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(layout: layout, store: store))));
      await tester.pumpAndSettle();
      await playing(tester);
      await tester.tap(find.byTooltip('Voice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15 min'));
      await tester.pump(const Duration(milliseconds: 300));
      Navigator.of(tester.element(find.text('Sleep timer'))).pop();
      await tester.pump(const Duration(milliseconds: 500));
      await nav.currentState!.maybePop();
      await tester.pumpAndSettle();
      final bg = BackgroundReading.current.value!;
      await bg.pause();

      // The card's Save this line, with no page open.
      final before = MarkStore.instance.forBook(layout.book.id).length;
      await event(tester, {'type': 'action', 'action': 'save', 'value': 0});
      await tester.pump(const Duration(milliseconds: 100));
      expect(MarkStore.instance.forBook(layout.book.id).length, before + 1);

      // The timer runs out while it reads in the background.
      await tester.pump(const Duration(minutes: 16));
      unawaited(nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => ReaderScreen(layout: layout, store: store))));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Sleep timer: paused.'), findsNothing, reason: 'it fired again on opening the book');
      expect(find.textContaining('SLEEP'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await BackgroundReading.current.value?.stop();
      await finish(tester);
    });

    testWidgets('a web novel read aloud goes on into its next chapters with no page built for them', (tester) async {
      withPlayer();
      final store = LibraryStore(_tmp);
      const plugin = PluginInfo(id: 'fake', name: 'Fake', site: 'https://fake.site/', lang: 'English', version: '1', url: 'u');
      late String id;
      late ReadingLayout first;
      await tester.runAsync(() async {
        SourceEngine.instance.attach(SourceStore(_tmp, defaults: const []));
        id = (await store.addWebNovel(
          plugin,
          SourceNovel(path: 'n', name: 'Novel', chapters: [
            for (var i = 0; i < 3; i++) ChapterItem(name: 'Chapter ${i + 1}', path: 'c$i'),
          ]),
        ))
            .id;
        await store.saveChapter(id, 0, 'Chapter 1', '<p>The first chapter is short. It ends here.</p>');
        first = await store.loadLayout(id);
        // Fetched ahead while it read: not in this page's chapters.
        await store.saveChapter(id, 1, 'Chapter 2', '<p>The second chapter begins now. It goes on.</p>');
        await store.saveChapter(id, 2, 'Chapter 3', '<p>The third chapter waits. It is there.</p>');
      });
      final reached = <bool>[];
      phone(tester);
      await tester.pumpWidget(MaterialApp(
        home: ReaderScreen(
          layout: first,
          store: store,
          onReachedEnd: ({required bool playing, bool browse = false}) async => reached.add(playing),
        ),
      ));
      await tester.pumpAndSettle();
      await playing(tester);
      // Everything here heard: the end.
      await io(tester, () => queued > 0 && _calls.where((c) => c == 'playerEnqueue').length >= first.units.length);
      sessions.clear();
      head = 1 << 30;
      await io(tester, () => (BackgroundReading.current.value?.layout.units.length ?? 0) > first.units.length);
      final bg = BackgroundReading.current.value;
      expect(bg, isNotNull, reason: 'the voice waited for a page to be built');
      expect(bg!.bookId, id);
      head = 0;
      await io(tester, () => bg.player.isPlaying);
      expect(bg.layout.units[bg.player.unit.value].sectionIndex, 1, reason: 'reading on at the next chapter');
      expect(sessions.where((s) => s['active'] == false), isEmpty, reason: 'the card was ended between chapters');
      expect(reached, [true]);
      await bg.stop();
      await finish(tester);
    });
  });

  group('pictures and pages', () {
    Book illustrated() {
      const text = 'The map below shows the whole of the kingdom and its seven '
          'great houses, from the Wall in the north to Dorne in the south.';
      final book = Book(
        id: 'pics',
        metadata: const BookMetadata(title: 'Pictures', language: 'en'),
        source: SourceKind.epub,
        toc: const [],
        sections: [
          Section(id: 's0', index: 0, title: 'Chapter 1', blocks: [
            makeBlock(role: BlockRole.heading, text: 'Chapter 1'),
            makeBlock(role: BlockRole.paragraph, text: text),
            makeBlock(role: BlockRole.figure, text: 'The Seven Kingdoms', image: 'OEBPS/map.png')
                .withImageSize(1200, 800),
            makeBlock(role: BlockRole.paragraph, text: text),
          ]),
        ],
      );
      return book;
    }

    testWidgets('a picture sits in the text and opens full screen', (tester) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(
        home: ReaderScreen(layout: ReadingLayout.build(illustrated()), bookDir: _tmp.path),
      ));
      await tester.pumpAndSettle();

      final picture = find.bySemanticsLabel('The Seven Kingdoms');
      expect(picture, findsOneWidget);
      await tester.ensureVisible(picture);
      await tester.tap(picture);
      await tester.pumpAndSettle();
      expect(find.byType(PictureViewer), findsOneWidget);
      // The picture gets the whole screen, not the close button's corner.
      final viewer = tester.getSize(find.byType(InteractiveViewer));
      expect(viewer.width, tester.view.physicalSize.width / tester.view.devicePixelRatio);
      expect(find.byTooltip('Close'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(PictureViewer), findsNothing);
      await finish(tester);
    });

    testWidgets('pictures are not read aloud', (tester) async {
      final layout = ReadingLayout.build(illustrated());
      expect(layout.units.map((u) => u.text), isNot(contains('The Seven Kingdoms')));
      expect(layout.items.where((i) => i.isImage), hasLength(1));
    });

    testWidgets('a PDF can switch to its real pages', (tester) async {
      phone(tester);
      final book = ingestPdfText(id: 'p', pages: [
        'First page text is long enough to be a real page of a book, honestly.',
        'Second page text is also long enough to count as a page of a book.',
      ]);
      await tester.pumpWidget(MaterialApp(
        home: ReaderScreen(layout: ReadingLayout.build(book), sourcePath: '${_tmp.path}/b.pdf'),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Show the real pages'));
      await tester.pumpAndSettle();
      expect(find.byType(PdfPagesView), findsOneWidget);
      expect(find.byTooltip('Show as text'), findsOneWidget);

      await tester.tap(find.byTooltip('Show as text'));
      await tester.pumpAndSettle();
      expect(find.byType(PdfPagesView), findsNothing);
      await finish(tester);
    });

    testWidgets("a PDF's real pages turn like a book's", (tester) async {
      phone(tester);
      ListeningPrefs.memory
        ..pages = true
        ..pdfPages = true;
      final book = ingestPdfText(id: 'p', pages: [
        'First page text is long enough to be a real page of a book, honestly.',
        'Second page text is also long enough to count as a page of a book.',
      ]);
      await tester.pumpWidget(MaterialApp(
        home: ReaderScreen(layout: ReadingLayout.build(book), sourcePath: '${_tmp.path}/b.pdf'),
      ));
      await tester.pumpAndSettle();
      expect(find.byType(PdfPagesView), findsOneWidget);
      expect(find.byType(PageCurl), findsOneWidget);
      final box = tester.getRect(find.byType(PageCurl));
      await tester.tapAt(Offset(box.right - 10, box.center.dy));
      await tester.pumpAndSettle();
      // Turned by hand while nothing is read aloud: the place is page two.
      // Back to text, scrolled: Play reads from the page turned to.
      ListeningPrefs.memory
        ..pages = false
        ..pdfPages = false
        ..save();
      await tester.pumpAndSettle();
      expect(washed(tester), isEmpty);
      await tester.tap(find.byTooltip('Play'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(washed(tester), startsWith('Second page'));
      await finish(tester);
    });

    testWidgets('only PDFs offer the page view', (tester) async {
      await pumpReader(tester, specimenBook());
      expect(find.byTooltip('Show the real pages'), findsNothing);
      await finish(tester);
    });
  });

  group('voices', () {
    testWidgets('language beats quality, offline beats network', (tester) async {
      await pumpReader(tester, specimenBook());
      // The British offline voice, not the higher-scoring Arabic or the
      // network-only American one.
      expect(find.text('EN · UK'), findsOneWidget);
      await finish(tester);
    });
  });

  group('listening sheet', () {
    testWidgets('has speed, voice, style and fine-tune', (tester) async {
      await pumpReader(tester, specimenBook());
      await tester.tap(find.byTooltip('Voice'));
      await tester.pumpAndSettle();

      expect(find.text('Speed'), findsOneWidget);
      expect(find.text('Sleep timer'), findsOneWidget);
      expect(find.text('Voice'), findsWidgets);
      // A voice is named, not shown as an engine code.
      expect(find.text('English (UK) · Voice 1'), findsOneWidget);
      final sheet = find.descendant(
        of: find.byKey(const Key('reader-settings')),
        matching: find.byType(Scrollable),
      ).first;
      for (final title in ['Style', 'Fine-tune']) {
        await tester.scrollUntilVisible(find.text(title), 200, scrollable: sheet);
        expect(find.text(title), findsOneWidget, reason: title);
      }

      // How the page looks is the other tab.
      expect(find.text('Text size'), findsNothing);
      await tester.tap(find.text('Read'));
      await tester.pumpAndSettle();
      for (final title in ['Text size', 'Font', 'Line spacing', 'Margins']) {
        expect(find.text(title), findsOneWidget, reason: title);
      }
      expect(find.text('Theme'), findsNothing, reason: 'theme lives in Settings');
      await finish(tester);
    });

    testWidgets('picking a voice keeps the list in place and says something', (tester) async {
      await pumpReader(tester, specimenBook());
      await tester.tap(find.byTooltip('Voice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change').first); // The voice; the second is for dialogue.
      await tester.pumpAndSettle();

      expect(find.text('IN USE'), findsOneWidget);
      List<String> regions() => [
            for (final t in tester.widgetList<Text>(find.byType(Text)))
              if (t.data == 'UK' || t.data == 'US') t.data!,
          ];
      expect(regions(), ['UK', 'US']);

      _calls.clear();
      await tester.tap(find.text('Voice 1').last); // the American one
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(_calls, contains('synthesise'), reason: 'the chosen voice says a line');
      expect(regions(), ['UK', 'US'], reason: 'choosing does not move it to the top');
      expect(find.text('English (US) · Voice 1'), findsOneWidget, reason: 'shown as in use');
      await finish(tester);
    });

    testWidgets('a language or voice is found by typing', (tester) async {
      await pumpReader(tester, specimenBook());
      await tester.tap(find.byTooltip('Voice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Change').first);
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Find a language or voice'), 'arab');
      await tester.pumpAndSettle();
      // The Arabic voice, from another language than the book's.
      expect(find.text('ARABIC'), findsWidgets);
      expect(find.text('IN USE'), findsNothing);

      await tester.enterText(find.widgetWithText(TextField, 'arab'), 'english online');
      await tester.pumpAndSettle();
      expect(find.textContaining('English'), findsWidgets);

      await tester.enterText(find.widgetWithText(TextField, 'english online'), 'klingon');
      await tester.pumpAndSettle();
      expect(find.textContaining('No voice or language goes by'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('IN USE'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a sleep timer shows on the player', (tester) async {
      await pumpReader(tester, specimenBook());
      await tester.tap(find.byTooltip('Voice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 min'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('Sleep timer'))).pop();
      await tester.pumpAndSettle();
      expect(find.textContaining('SLEEP 30M'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('a style changes the settings that are spoken', (tester) async {
      await pumpReader(tester, specimenBook());
      await tester.tap(find.byTooltip('Voice'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Dyslexia'));
      await tester.tap(find.text('Dyslexia'));
      await tester.pumpAndSettle();
      expect(ListeningPrefs.memory.settings.wordGapMs, 150);
      expect(ListeningPrefs.memory.presetId, 'dyslexia');
      await finish(tester);
    });

    testWidgets('speed chip opens just the speed control', (tester) async {
      await pumpReader(tester, specimenBook());
      await tester.tap(find.byTooltip('Speed'));
      await tester.pumpAndSettle();

      expect(find.text('Speed'), findsOneWidget);
      expect(find.text('Style'), findsNothing);
      await tester.tap(find.text('1.5×'));
      await tester.pumpAndSettle();
      expect(ListeningPrefs.memory.settings.speedScale, 1.5);
      await finish(tester);
    });
  });

  group('library store', () {
    test('imports a text file off the UI isolate and loads its layout', () async {
      final store = LibraryStore(_tmp);
      final src = File('${_tmp.path}/incoming/story.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('Chapter 1\n\nOnce upon a time. The end came.\n\n'
            'Chapter 2\n\nAnother part begins here. It goes on.');
      final entry = await store.importFile(
        PickedFile(path: src.path, name: 'story.txt'),
      );
      expect(entry.title, 'story');
      expect(src.existsSync(), isFalse, reason: 'picker copy is cleaned up');

      final layout = await store.loadLayout(entry.id);
      expect(layout.chapters, hasLength(2));
      expect(layout.units.first.text, 'Chapter 1');

      await store.saveCursor(entry.id, cursorOf(layout.units[3]), 0.5,
          where: 'Chapter 2');
      final listed = (await store.list()).single;
      expect(listed.where, 'Chapter 2');
      expect(listed.progress, 0.5);

      // Re-importing keeps the place.
      src.writeAsStringSync('Chapter 1\n\nOnce upon a time. The end came.\n\n'
          'Chapter 2\n\nAnother part begins here. It goes on.');
      final again = await store.importFile(PickedFile(path: src.path, name: 'story.txt'));
      expect(again.progress, 0.5);
    });

    test('a cover can be your own picture, plain, or automatic', () async {
      final store = LibraryStore(_tmp);
      final src = File('${_tmp.path}/incoming/c.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('A short story about covers. It ends here.');
      final entry = await store.importFile(PickedFile(path: src.path, name: 'c.txt'));
      expect(entry.coverMode, CoverMode.auto);
      expect(entry.shownCover, isNull, reason: 'a text file has no cover of its own');

      final pic = File('${_tmp.path}/incoming/me.jpg')..writeAsBytesSync([1, 2, 3]);
      var e = await store.setCover(entry.id, CoverMode.custom,
          picture: PickedFile(path: pic.path, name: 'me.jpg'));
      expect(e!.coverMode, CoverMode.custom);
      expect(File(e.shownCover!).existsSync(), isTrue);
      final first = e.shownCover;

      e = await store.setCover(entry.id, CoverMode.plain);
      expect(e!.shownCover, isNull);
      expect(e.customCover, first, reason: 'the picture is kept for later');

      final pic2 = File('${_tmp.path}/incoming/me2.png')..writeAsBytesSync([4, 5]);
      e = await store.setCover(entry.id, CoverMode.custom,
          picture: PickedFile(path: pic2.path, name: 'me2.png'));
      expect(e!.shownCover, isNot(first), reason: 'a new name so the image cache refreshes');
      expect(File(first!).existsSync(), isFalse, reason: 'the old picture is removed');

      final listed = (await store.list()).single;
      expect(listed.coverMode, CoverMode.custom);
      expect(listed.shownCover, e.shownCover);
    });

    test('re-parsing a book keeps the place the reader was at', () async {
      final store = LibraryStore(_tmp);
      final src = File('${_tmp.path}/incoming/pages.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('placeholder');
      final entry = await store.importFile(PickedFile(path: src.path, name: 'pages.txt'));
      // Store it the old way: a PDF with one section per page.
      final old = Book(
        id: entry.id,
        metadata: const BookMetadata(title: 'Old', language: 'en'),
        source: SourceKind.pdf,
        toc: const [],
        sections: [
          for (var p = 0; p < 30; p++)
            Section(id: 's$p', index: p, title: 'Page ${p + 1}', blocks: [
              makeBlock(
                role: BlockRole.paragraph,
                text: 'This is the only sentence on page number ${p + 1} of the book.',
                anchor: PageAnchor(p),
              ),
            ]),
        ],
      );
      File('${_tmp.path}/books/${entry.id}/parsed.json')
          .writeAsStringSync(encodeReport({'v': 3, 'book': old.toJson()}));
      await store.saveCursor(entry.id, const ReadingCursor(sectionIndex: 21), 0.7);

      final layout = await store.loadLayout(entry.id);
      expect(layout.chapters.length, lessThan(30), reason: 'regrouped');
      final cursor = await store.cursorFor(entry.id);
      expect(layout.units[layout.unitForCursor(cursor)].text, contains('page number 22 '));
    });

    test('a book saved by an older build is parsed again', () async {
      final store = LibraryStore(_tmp);
      final src = File('${_tmp.path}/incoming/old.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('আমি বাড়ি যাই। তুমি কোথায় যাও?');
      final entry = await store.importFile(PickedFile(path: src.path, name: 'old.txt'));
      // Overwrite with the v1 shape: a bare Book, English, one sentence.
      final legacy = ingestString('placeholder text.');
      File('${_tmp.path}/books/${entry.id}/parsed.json')
          .writeAsStringSync(encodeReport(legacy.toJson()));

      final layout = await store.loadLayout(entry.id);
      expect(layout.book.metadata.language, 'bn');
      expect(layout.units, hasLength(2));
    });
  });

  group('categories', () {
    test('a library starts with Reading and Later; books can move between them', () async {
      final store = LibraryStore(_tmp);
      final f = File('${_tmp.path}/incoming/a.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('A book that will move shelves. It ends.');
      final e = await store.importFile(PickedFile(path: f.path, name: 'a.txt'));
      var idx = await store.index();
      expect(idx.categories.map((c) => c.name), ['Reading', 'Later']);
      expect(idx.inCategory('reading').map((x) => x.id), [e.id], reason: 'new books go to the default');

      await store.moveBooks({e.id}, 'later');
      idx = await store.index();
      expect(idx.inCategory('later').map((x) => x.id), [e.id]);
      expect(idx.inCategory('reading'), isEmpty);
    });

    test('categories can be renamed, added and deleted without losing books', () async {
      final store = LibraryStore(_tmp);
      final f = File('${_tmp.path}/incoming/b.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('Another book, for the shelf tests. The end.');
      final e = await store.importFile(PickedFile(path: f.path, name: 'b.txt'));
      final fav = await store.addCategory('Favourites');
      await store.moveBooks({e.id}, fav.id);

      var idx = await store.index();
      await store.saveCategories([
        for (final c in idx.categories) c.id == 'reading' ? c.renamed('Now reading') : c,
      ]);
      idx = await store.index();
      expect(idx.categories.map((c) => c.name), ['Now reading', 'Later', 'Favourites']);

      // Deleting Favourites puts its book back on the first shelf.
      await store.saveCategories([for (final c in idx.categories) if (c.id != fav.id) c]);
      idx = await store.index();
      expect(idx.categories, hasLength(2));
      expect(idx.inCategory('reading').map((x) => x.id), [e.id]);
      expect((await store.list()).single.id, e.id, reason: 'no book is deleted with a category');
    });

    testWidgets('swiping the shelf moves to the next category', (tester) async {
      await pumpShelf(tester, secondToLater: true);
      expect(find.byType(BookCover), findsOneWidget, reason: 'one book left on Reading');
      expect(find.text('alpha'), findsOneWidget);
      await tester.fling(find.byType(PageView).first, const Offset(-500, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.text('beta'), findsOneWidget, reason: 'Later holds the moved book');
      await finish(tester);
    });

    testWidgets('long-press selects books, and Move offers the categories', (tester) async {
      await pumpShelf(tester);
      await tester.longPress(find.byType(BookTile).first);
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await tester.tap(find.byType(BookTile).last);
      await tester.pumpAndSettle();
      expect(find.text('2 selected'), findsOneWidget);

      await tester.tap(find.byTooltip('Move to…'));
      await settleIo(tester, until: () => find.text('New category…').evaluate().isNotEmpty);
      expect(find.text('Later'), findsWidgets);
      expect(find.text('New category…'), findsOneWidget);
      await finish(tester);
    });

    testWidgets('selecting a book on another category stays on that category', (tester) async {
      // A book being read shows the Continue dock, which selecting hides.
      await pumpShelf(tester, openFirst: true, secondToLater: true);
      expect(find.byType(ContinueDock), findsOneWidget);
      await tester.fling(find.byType(PageView).first, const Offset(-500, 0), 1500);
      await tester.pumpAndSettle();
      expect(find.text('beta'), findsOneWidget);

      await tester.longPress(find.text('beta'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.text('beta'), findsOneWidget, reason: 'still on Later, not back on Reading');
      expect(find.text('alpha'), findsNothing);
      await finish(tester);
    });
  });

  group('book page', () {
    testWidgets('tapping a book shows its chapters, voice and Play', (tester) async {
      await pumpShelf(tester);
      await tester.tap(find.text('alpha'));
      // The book read in: Read can be pressed (the chapters come lower down).
      bool loaded() {
        final read = find.ancestor(of: find.text('Read'), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton));
        return read.evaluate().isNotEmpty && (tester.widget(read.first) as ButtonStyleButton).onPressed != null;
      }

      await settleIo(tester, until: loaded);

      expect(find.byType(BookScreen), findsOneWidget);
      expect(find.text('Listen'), findsOneWidget);
      expect(find.text('Read'), findsOneWidget);
      expect(find.text('VOICE FOR THIS BOOK'), findsOneWidget);
      // The chapters are lower down the page, built as they are scrolled to
      // (and once the book has been read in).
      for (var i = 0; i < 20 && find.text('Chapter 2').evaluate().isEmpty; i++) {
        await tester.drag(find.byType(BookScreen), const Offset(0, -150));
        await settleIo(tester, until: () => find.text('Chapter 2').evaluate().isNotEmpty);
      }
      expect(find.text('Chapters'), findsOneWidget);
      expect(find.text('Chapter 1'), findsOneWidget);

      // A chapter opens the reader right there (the place read first).
      await tester.ensureVisible(find.text('Chapter 2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chapter 2'));
      await settleIo(tester, until: () => find.byType(ReaderScreen).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.byType(ReaderScreen), findsOneWidget);
      expect(washed(tester), 'Chapter 2');
      await finish(tester);
    });

    testWidgets('the cover flies from the shelf to the book page and back', (tester) async {
      final made = await pumpShelf(tester);
      final tag = CoverHero.tag(made.first.id);
      Finder heroes() => find.byWidgetPredicate((w) => w is Hero && w.tag == tag);

      expect(heroes(), findsOneWidget, reason: 'one cover per book on the shelf');
      await tester.tap(find.text('alpha'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      // Mid-flight the cover is drawn above both screens, outside either hero.
      final flying = find.byType(BookCover).evaluate().where((e) => e.findAncestorWidgetOfExactType<Hero>() == null);
      expect(flying, isNotEmpty, reason: 'the cover is in flight');

      await settleIo(tester, until: () => find.text('Chapter 2').evaluate().isNotEmpty);
      expect(find.byType(BookScreen), findsOneWidget);
      expect(heroes(), findsOneWidget, reason: 'the book page has the one cover under that tag');

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(BookScreen), findsNothing);
      expect(find.byType(BookTile), findsNWidgets(2), reason: 'the shelf is back, cover in place');
      await finish(tester);
    });

    testWidgets('a book being read waits at the bottom, one tap from playing', (tester) async {
      await pumpShelf(tester, openFirst: true);
      expect(find.byType(ContinueDock), findsOneWidget);
      expect(find.byTooltip('Continue reading aloud'), findsOneWidget);
      expect(find.textContaining('30%'), findsWidgets);
      await finish(tester);
    });
  });

  group('app updates', () {
    const update = AppUpdate(
      version: '1.0.5',
      url: 'https://github.com/Sayandeep1013/TomeVoice/releases/tag/v1.0.5',
      title: 'TomeVoice 1.0.5',
      apk64: 'https://github.com/Sayandeep1013/TomeVoice/releases/download/v1.0.5/TomeVoice-1.0.5.apk',
      bytes64: 12 * 1024 * 1024,
    );

    Future<void> pumpOffer(WidgetTester tester) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(
        theme: Skin.themeFor(Palette.forest, Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => offerUpdate(context, update, root: _tmp),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await settleIo(tester, until: () => find.text('New version available').evaluate().isNotEmpty);
    }

    testWidgets('opening the app offers a new version, which can be skipped', (tester) async {
      await pumpOffer(tester);
      expect(find.text('New version available'), findsOneWidget);
      expect(find.textContaining('TomeVoice 1.0.5 is ready. A 12 MB download'), findsOneWidget);
      for (final label in ["What's new", 'Skip this version', 'Later', 'Install']) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      await tester.tap(find.text('Skip this version'));
      await settleIo(tester);
      expect(find.text('New version available'), findsNothing);
      expect(await tester.runAsync(() => AppUpdates.shouldOffer(_tmp, update)), isFalse);
      await finish(tester);
    });

    testWidgets('Later puts the offer off', (tester) async {
      await pumpOffer(tester);
      await tester.tap(find.text('Later'));
      await settleIo(tester);
      expect(find.text('New version available'), findsNothing);
      expect(await tester.runAsync(() => AppUpdates.shouldOffer(_tmp, update)), isFalse);
      final inFourDays = DateTime.now().add(const Duration(days: 4));
      expect(await tester.runAsync(() => AppUpdates.shouldOffer(_tmp, update, now: inFourDays)), isTrue);
      await finish(tester);
    });
  });

  group('motion', () {
    Future<void> pumpChoice(WidgetTester tester, {required bool still}) async {
      var value = 'One';
      await tester.pumpWidget(MaterialApp(
        theme: Skin.themeFor(Palette.forest, Brightness.light),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: still),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 360,
                  child: StatefulBuilder(
                    builder: (context, setState) => ChoiceRow<String>(
                      options: const [('One', 'One'), ('Two', 'Two'), ('Three', 'Three')],
                      value: value,
                      onChanged: (v) => setState(() => value = v),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
    }

    double highlight(WidgetTester tester) => tester
        .getCenter(find.descendant(of: find.byType(AnimatedPositioned), matching: find.byType(DecoratedBox)))
        .dx;

    testWidgets('a choice slides its highlight to the tapped segment', (tester) async {
      await pumpChoice(tester, still: false);
      final from = highlight(tester);
      expect(from, closeTo(tester.getCenter(find.text('One')).dx, 1));

      await tester.tap(find.text('Three'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final to = tester.getCenter(find.text('Three')).dx;
      expect(highlight(tester), allOf(greaterThan(from + 1), lessThan(to - 1)), reason: 'on its way');
      await tester.pumpAndSettle();
      expect(highlight(tester), closeTo(to, 1));
    });

    testWidgets('with animations off the highlight moves at once', (tester) async {
      await pumpChoice(tester, still: true);
      await tester.tap(find.text('Two'));
      await tester.pump();
      expect(highlight(tester), closeTo(tester.getCenter(find.text('Two')).dx, 1));
    });

    testWidgets('the ring round Play comes and goes however fast loading and playing take turns', (tester) async {
      final player = PlaybackScheduler(
        service: const SpeechService(),
        units: const [],
        settingsFor: (t) => const PipelineSettings().copyWith(text: t),
        engineIdOf: () => null,
        voiceNameOf: () => null,
        pauseAfter: (_) => 0,
      );
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: PlayButton(player: player, onTap: () {})))));
      // Each turn well inside the ring's fade: two rings, and two of the
      // nothing in its place, were once on their way out at once, keyed
      // alike, which Flutter refuses.
      for (final s in [PlayState.loading, PlayState.playing, PlayState.loading, PlayState.playing, PlayState.loading]) {
        player.state.value = s;
        await tester.pump(const Duration(milliseconds: 30));
        expect(tester.takeException(), isNull, reason: '$s');
      }
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      expect(find.byTooltip('Pause'), findsOneWidget);
      player.state.value = PlayState.paused;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing, reason: 'gone once faded, not spinning unseen');
      expect(find.byTooltip('Play'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      player.dispose();
    });
  });

  group('settings', () {
    testWidgets('has theme, reading, listening and library groups', (tester) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: LibraryStore(_tmp))));
      await settleIo(tester);
      final list = find.byType(Scrollable).first;
      for (final title in ['Theme', 'Text size', 'Speed', 'Categories', 'About TomeVoice']) {
        await tester.scrollUntilVisible(find.text(title), 300, scrollable: list);
        expect(find.text(title), findsOneWidget, reason: title);
      }
      await finish(tester);
    });

    test('a search finds words by their start, not inside other words', () {
      expect(wordsMatch('Back up library', 'back up'), isTrue);
      expect(wordsMatch('AI settings', 'ai'), isTrue);
      expect(wordsMatch('Daily', 'ai'), isFalse);
      expect(wordsMatch('About TomeVoice', 'About tome'), isTrue);
      expect(wordsMatch('Anthropic (Claude)', 'claude'), isTrue);
      expect(wordsMatch('Space · solar', '·'), isTrue, reason: 'a mark alone, looked for as it is');
      expect(wordsMatch('Anything', '   '), isFalse);
    });

    testWidgets('a setting is found by its words; a tap goes to it', (tester) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: LibraryStore(_tmp))));
      await settleIo(tester);
      expect(find.text('Find a setting'), findsOneWidget);
      final field = find.byType(TextField).first;
      Future<void> type(String q) async {
        await tester.enterText(field, q);
        // The list built whole, then read for the words.
        for (var i = 0; i < 3; i++) {
          await tester.pump();
        }
      }

      await type('zzqq');
      expect(find.text('No setting says "zzqq".'), findsOneWidget);

      // A setting far down the list, found by part of its name.
      await type('about tome');
      expect(find.text('About TomeVoice'), findsOneWidget, reason: 'the match, the row itself out of view');
      final list = find.byType(Scrollable).first;
      final before = tester.state<ScrollableState>(list).position.pixels;
      await tester.tap(find.text('About TomeVoice'));
      for (var i = 0; i < 3; i++) {
        await tester.pump();
      }
      await tester.pump(const Duration(seconds: 1));
      expect(tester.state<ScrollableState>(list).position.pixels, greaterThan(before + 300), reason: 'scrolled down to it');
      expect(find.text('About TomeVoice'), findsOneWidget, reason: 'the row, now in view; the matches folded away');
      await finish(tester);
    });

    testWidgets('animations can be turned off, and the choice is kept', (tester) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: LibraryStore(_tmp))));
      await settleIo(tester);
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Animations'), 200, scrollable: list);
      await tester.pumpAndSettle();
      expect(ListeningPrefs.memory.animations, isTrue);
      await tester.tap(find.text('Animations'));
      await tester.pumpAndSettle();
      expect(ListeningPrefs.memory.animations, isFalse);
      expect(ListeningPrefs.fromJson(ListeningPrefs.memory.toJson()).animations, isFalse);
      expect(ListeningPrefs.fromJson(ListeningPrefs().toJson()).animations, isTrue);
      ListeningPrefs.memory.animations = true;
      await finish(tester);
    });

    test('Steady 60 Hz is off by default, and kept once on', () {
      expect(ListeningPrefs().steady60, isFalse);
      expect(ListeningPrefs().toJson().containsKey('steady60'), isFalse, reason: 'off is not written');
      expect(ListeningPrefs.fromJson(ListeningPrefs().toJson()).steady60, isFalse);
      expect(ListeningPrefs.fromJson(ListeningPrefs(steady60: true).toJson()).steady60, isTrue);
      expect(ListeningPrefs.fromJson(const {}).steady60, isFalse, reason: 'settings from before it existed');
    });

    testWidgets('Steady 60 Hz is not offered on a screen that is 60 Hz already', (tester) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: LibraryStore(_tmp))));
      await settleIo(tester);
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Animations'), 200, scrollable: list);
      await tester.pumpAndSettle();
      expect(_calls, contains('fastScreen'));
      expect(find.text('Steady 60 Hz'), findsNothing);
      await finish(tester);
    });

    testWidgets('on a fast screen Steady 60 Hz is offered; turned on, Android is told and it is kept', (tester) async {
      final sent = <Object?>[];
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'steadyRate') sent.add((call.arguments as Map)['on']);
        return call.method == 'fastScreen' ? true : null;
      });
      phone(tester);
      await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: LibraryStore(_tmp))));
      await settleIo(tester);
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(find.text('Steady 60 Hz'), 200, scrollable: list);
      await tester.pumpAndSettle();
      expect(ListeningPrefs.memory.steady60, isFalse);
      await tester.tap(find.text('Steady 60 Hz'));
      await tester.pumpAndSettle();
      expect(ListeningPrefs.memory.steady60, isTrue);
      expect(sent, [true]);
      await tester.tap(find.text('Steady 60 Hz'));
      await tester.pumpAndSettle();
      expect(ListeningPrefs.memory.steady60, isFalse);
      expect(sent, [true, false]);
      await finish(tester);
    });

    testWidgets('a colour theme can be picked; Black fixes the brightness, Paper follows light and dark', (tester) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: LibraryStore(_tmp))));
      await settleIo(tester);
      for (final name in ['Forest', 'Lavender', 'Ocean', 'Black', 'Paper']) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
      await tester.tap(find.text('Lavender'));
      await tester.pumpAndSettle();
      expect(ListeningPrefs.memory.paletteId, 'lavender');
      expect(Palette.lavender.modeFor(ThemeMode.light), ThemeMode.light);
      expect(Palette.black.modeFor(ThemeMode.light), ThemeMode.dark);
      // Paper, the theme a reader starts in, has a night of its own.
      expect(Palette.paper.modeFor(ThemeMode.dark), ThemeMode.dark);
      expect(Palette.paper.modeFor(ThemeMode.light), ThemeMode.light);

      await tester.tap(find.text('Black'));
      await tester.pumpAndSettle();
      expect(find.text('Black is always dark.'), findsOneWidget);
      await finish(tester);
    });

    test('voices get names people can read', () {
      final catalog = VoiceCatalog.instance;
      catalog.voices = [
        for (final (name, locale) in const [
          ('en-us-x-iog-local', 'en-US'),
          ('en-us-x-iol-local', 'en-US'),
          ('en-us-x-iol-network', 'en-US'),
          ('en-gb-x-gba-local', 'en-GB'),
          ('en-us-language', 'en-US'),
        ])
          VoiceInfo(name: name, locale: locale, quality: 400, networkRequired: name.endsWith('network'), installed: true),
      ];
      String named(String n) => catalog.friendlyName(catalog.byName(n)!);
      expect(named('en-us-x-iog-local'), 'Voice 1');
      expect(named('en-us-x-iol-local'), 'Voice 2');
      expect(named('en-us-x-iol-network'), 'Voice 2', reason: 'the same speaker, online');
      expect(named('en-gb-x-gba-local'), 'Voice 1', reason: 'counted per region');
      expect(named('en-us-language'), 'Default voice');
      catalog.voices = const [];
    });
  });

  testWidgets('the contents of a web novel list every chapter and find one by number or title', (tester) async {
    final chapters = [for (var i = 1; i <= 400; i++) ChapterItem(name: 'Chapter $i Title $i', path: 'c$i')];
    int? picked;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await showModalBottomSheet<int>(
              context: context,
              isScrollControlled: true,
              builder: (_) => ChapterFinder(titles: [for (final c in chapters) c.name], onPhone: const {3}, current: 1),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('400 CHAPTERS'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '322');
    await tester.pumpAndSettle();
    expect(find.text('Chapter 322 Title 322'), findsOneWidget);
    await tester.tap(find.text('Chapter 322 Title 322'));
    await tester.pumpAndSettle();
    expect(picked, 321);
  });
}

/// A speech service whose natural voices all fail (a model that will not
/// load), and whose phone voices say a moment of silence.
class _NaturalFails extends SpeechService {
  _NaturalFails(this.dir);

  final Directory dir;
  final asked = <String?>[];

  @override
  Future<Map<String, Object?>> synthesise({
    required String text,
    String? engineId,
    String? voiceName,
    double rate = 1.0,
    double pitch = 1.0,
    bool urgent = true,
    String? previousText,
    String? nextText,
  }) async {
    asked.add(voiceName);
    if (isNeural(voiceName)) throw Exception('the model would not load');
    final f = File('${dir.path}/n${asked.length}.wav')..writeAsBytesSync(wavBytes(Float32List(2400), 24000));
    return {'wavPath': f.path, 'engineId': 'test', 'rangeEvents': const []};
  }
}
