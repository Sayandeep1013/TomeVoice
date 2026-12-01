// A PDF's real pages on a phone: each page zooms (a pinch, or two taps),
// and a pinch never turns a page; at night a dark page tone draws the page
// dark; the page keys and the taps at the sides turn its pages as they turn
// the text's; with its margins cut each page shows only its print, every
// page one shape, or is cut where the reader set their own; and with its
// Contrast up the page is drawn clearer.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/listen_sheet.dart' show LabeledSlider;
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/page_crop.dart';
import 'package:tomevoice_spike/page_curl.dart';
import 'package:tomevoice_spike/page_tone.dart';
import 'package:tomevoice_spike/paged_view.dart' show PageTurn;
import 'package:tomevoice_spike/pages_view.dart';
import 'package:tomevoice_spike/pdf_look.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/speech_service.dart';
import 'package:tomevoice_spike/theme.dart';

const _channel = MethodChannel('tomevoice/tts');

late Directory _tmp;
final _calls = <MethodCall>[];

/// Where the phone finds each page's print (fractions of the page); a page
/// not named has margins all round.
final _printsAt = <int, List<double>?>{};
const _usual = [0.12, 0.08, 0.88, 0.92];
const _letter = 612 / 792;

Rect? _printOf(int page) {
  final b = _printsAt.containsKey(page) ? _printsAt[page] : _usual;
  return b == null ? null : Rect.fromLTRB(b[0], b[1], b[2], b[3]);
}

/// What the phone answers.
Object? _answer(MethodCall call) => switch (call.method) {
      'launchArgs' => <String, Object?>{},
      'listEngines' => [
          {'name': 'com.google.android.tts', 'label': 'Google TTS'},
        ],
      'listVoices' => [
          {'name': 'en-gb-x-gba-local', 'locale': 'en-GB', 'quality': 300, 'networkRequired': false, 'installed': true},
        ],
      'outputDir' => _tmp.path,
      'playerPosition' => 0,
      'pdfInfo' => {
          'pages': 3,
          'sizes': [612, 792, 612, 792, 612, 792],
        },
      // Never drawn in a test: the page shows its number, which says which
      // page is on screen.
      'pdfRender' => '${_tmp.path}/page.jpg',
      'pdfPrint' => [
          for (final p in (call.arguments as Map)['pages'] as List) _printsAt.containsKey(p) ? _printsAt[p] : _usual,
        ],
      'playerEnqueue' => 0,
      _ => null,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    MarkStore.instance.reset();
    _tmp = Directory.systemTemp.createTempSync('tv_pdf_pages');
    _calls.clear();
    _printsAt.clear();
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      _calls.add(call);
      return _answer(call);
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    try {
      _tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  /// The test book: three pages, a sentence on each.
  ReadingLayout pdfLayout() => ReadingLayout.build(ingestPdfText(id: 'p', pages: [
        for (var i = 1; i <= 3; i++) 'Page $i of the book has text enough to be a real page of it, honestly.',
      ]));

  /// The first sentence on [page] (from 0).
  int unitOnPage(ReadingLayout l, int page) => l.unitPage.indexWhere((p) => p == page);

  Future<void> openPdf(WidgetTester tester, {ThemeData? theme, int lookAtPage = -1}) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    ListeningPrefs.memory.pdfPages = true;
    final layout = pdfLayout();
    await tester.pumpWidget(MaterialApp(
      theme: theme,
      home: ReaderScreen(
        layout: layout,
        sourcePath: '${_tmp.path}/b.pdf',
        lookAt: lookAtPage < 0 ? null : cursorOf(layout.units[unitOnPage(layout, lookAtPage)]),
      ),
    ));
    await tester.pumpAndSettle();
  }

  /// Dispose the tree and let any timer run out.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  /// The volume key, as the phone sends it while the keys turn pages.
  Future<void> pageKey(WidgetTester tester, int delta) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'tomevoice/tts',
      const StandardMethodCodec().encodeMethodCall(MethodCall('platformEvent', {'type': 'pageKey', 'delta': delta})),
      (_) {},
    );
    await tester.pump();
  }

  /// The pages, each one that can zoom. Its zoom viewer is there only
  /// while it is zoomed in.
  Finder zoomPages() => find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ZoomPage');

  /// The zoomed page's zoom; none zoomed is the whole page.
  Matrix4 zoomOf(WidgetTester tester) {
    final viewer = find.byType(InteractiveViewer);
    if (viewer.evaluate().isEmpty) return Matrix4.identity();
    return tester.widget<InteractiveViewer>(viewer.first).transformationController!.value;
  }

  /// A finger drawn across the page in small steps, as a hand moves (a pan
  /// starts only once the finger has gone some way).
  Future<void> slide(WidgetTester tester, Offset from, Offset by) async {
    final finger = await tester.startGesture(from);
    for (var i = 0; i < 12; i++) {
      await finger.moveBy(by / 12);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
  }

  /// The page on screen, by the number it shows.
  String shown() => find
      .descendant(of: find.byType(PdfPagesView), matching: find.byType(Text))
      .evaluate()
      .map((e) => (e.widget as Text).data)
      .whereType<String>()
      .where((t) => RegExp(r'^\d+$').hasMatch(t))
      .join(',');

  /// What each page was last drawn as: its pdfRender call's arguments.
  Map<int, Map<Object?, Object?>> drawn() => {
        for (final c in _calls.where((c) => c.method == 'pdfRender'))
          (c.arguments as Map)['page'] as int: c.arguments as Map,
      };

  for (final turn in ['curl', 'slide', 'none']) {
    testWidgets('a pinch zooms a page and turns none; zoomed, a drag moves it; two taps bring it back ($turn)',
        (tester) async {
      ListeningPrefs.memory
        ..pages = true
        ..pageTurn = turn;
      await openPdf(tester);
      expect(shown(), '1');
      final page = zoomPages();
      expect(page, findsOneWidget);
      final c = tester.getCenter(page);

      // Two fingers apart, the second moving across the page as a turn on
      // does: the page comes closer and stays.
      final a = await tester.startGesture(c + const Offset(40, 0));
      await tester.pump(const Duration(milliseconds: 20));
      final b = await tester.startGesture(c - const Offset(40, 0));
      for (var i = 0; i < 6; i++) {
        await b.moveBy(const Offset(-20, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await a.up();
      await b.up();
      await tester.pumpAndSettle();
      expect(zoomOf(tester).getMaxScaleOnAxis(), greaterThan(1.5));
      expect(shown(), '1', reason: 'the pinch turned no page');

      // Zoomed in, a drag moves the page under the finger and turns nothing.
      final x = zoomOf(tester).storage[12];
      await slide(tester, c, const Offset(-150, 0));
      expect(zoomOf(tester).storage[12], lessThan(x - 50));
      expect(shown(), '1');
      // Nor does a tap at a side.
      final box = tester.getRect(page);
      await tester.tapAt(Offset(box.right - 10, box.center.dy));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(shown(), '1');

      // Two taps: the whole page again, and it turns again.
      await tester.tapAt(c);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(c);
      await tester.pumpAndSettle();
      expect(zoomOf(tester).getMaxScaleOnAxis(), closeTo(1, 0.001));
      await tester.dragFrom(c + const Offset(100, 0), const Offset(-260, 0));
      await tester.pumpAndSettle();
      expect(shown(), '2');

      // Two taps in the middle come closer, there.
      final mid = tester.getCenter(zoomPages());
      await tester.tapAt(mid);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(mid);
      await tester.pumpAndSettle();
      expect(zoomOf(tester).getMaxScaleOnAxis(), greaterThan(2));
      await finish(tester);
    });
  }

  testWidgets('scrolled, a page zooms too, and holds the list still while zoomed in', (tester) async {
    await openPdf(tester);
    final first = zoomPages().first;
    final c = tester.getCenter(first);
    await tester.tapAt(c);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(c);
    await tester.pumpAndSettle();
    expect(zoomOf(tester).getMaxScaleOnAxis(), greaterThan(2));
    final top = tester.getTopLeft(first).dy;
    final y = zoomOf(tester).storage[13];
    // A drag up moves the page under the finger, not the list.
    await slide(tester, c, const Offset(0, -200));
    expect(tester.getTopLeft(first).dy, top);
    expect(zoomOf(tester).storage[13], lessThan(y - 50));
    await finish(tester);
  });

  testWidgets('scrolled, a fast flick moves the list: a page at its whole size does not take it', (tester) async {
    await openPdf(tester);
    final list = find.descendant(of: find.byType(PdfPagesView), matching: find.byType(Scrollable)).first;
    final before = tester.state<ScrollableState>(list).position.pixels;
    // A flick as a quick hand makes it: the first move already far past
    // both the list's and a zoom's slop.
    final finger = await tester.startGesture(tester.getCenter(zoomPages().first));
    for (var i = 0; i < 4; i++) {
      await finger.moveBy(const Offset(0, -120));
      await tester.pump(const Duration(milliseconds: 8));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(list).position.pixels, greaterThan(before + 300));
    expect(find.byType(InteractiveViewer), findsNothing, reason: 'nothing was zoomed');
    await finish(tester);
  });

  testWidgets(
      'scrolled, pages are drawn two at a time, those on screen first: after a long scroll the pages landed on '
      'come next, those passed are not drawn, and one that failed is drawn again', (tester) async {
    // A long scan whose pages take as long as the test says.
    final waiting = <({int page, Completer<String> done})>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      _calls.add(call);
      if (call.method == 'pdfInfo') {
        return {
          'pages': 40,
          'sizes': [for (var i = 0; i < 40; i++) ...[612, 792]],
        };
      }
      if (call.method == 'pdfRender') {
        final done = Completer<String>();
        waiting.add((page: (call.arguments as Map)['page'] as int, done: done));
        return done.future;
      }
      return _answer(call);
    });
    List<int> asked() => [
          for (final c in _calls.where((c) => c.method == 'pdfRender')) (c.arguments as Map)['page'] as int,
        ];
    Set<int> onScreen() => shown().split(',').where((s) => s.isNotEmpty).map((s) => int.parse(s) - 1).toSet();

    await openPdf(tester);
    expect(asked(), hasLength(2), reason: 'two at a time');
    final first = asked().toSet();

    // A long way down, by hand, while those two are still being drawn.
    for (var i = 0; i < 6; i++) {
      await tester.drag(find.byType(PdfPagesView), const Offset(0, -2500));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    final here = onScreen();
    expect(here.intersection(first), isEmpty, reason: 'scrolled well past the first pages');
    expect(asked(), hasLength(2), reason: 'nothing more begun while two are drawn');

    // The first two done: the next are pages on screen now, not those passed.
    for (final w in waiting.toList()) {
      w.done.complete('${_tmp.path}/page.jpg');
    }
    await tester.pump();
    await tester.pump();
    final next = asked().skip(2).toList();
    expect(next, hasLength(2));
    expect(here, containsAll(next), reason: 'the pages landed on come first');

    // One fails (out of memory, say): a little later it is asked for again.
    final failed = waiting[2];
    failed.done.completeError(PlatformException(code: 'PDF_PAGES', message: 'Cannot draw page'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // Its turn comes as the pages before it are drawn.
    for (var k = 0; k < 20 && !asked().skip(4).contains(failed.page); k++) {
      for (final w in waiting.toList()) {
        if (!w.done.isCompleted) w.done.complete('${_tmp.path}/page.jpg');
      }
      await tester.pump();
    }
    expect(asked().skip(4), contains(failed.page), reason: 'not left as its number');

    for (final w in waiting) {
      if (!w.done.isCompleted) w.done.complete('${_tmp.path}/page.jpg');
    }
    await finish(tester);
  });

  test('the dark page: white is its paper, black its ink, and a colour keeps its hue', () {
    final paper = PageTone.dusk.paper!.first;
    final ink = PageTone.dusk.ink!;
    final m = invertedPageMatrix(paper: paper, ink: ink);
    expect(m, hasLength(20));
    List<double> through(List<double> rgb) => [
          for (var r = 0; r < 3; r++)
            (m[r * 5] * rgb[0] + m[r * 5 + 1] * rgb[1] + m[r * 5 + 2] * rgb[2] + m[r * 5 + 4] / 255).clamp(0, 1),
        ];
    final white = through([1, 1, 1]);
    final black = through([0, 0, 0]);
    for (final (i, want) in [paper.r, paper.g, paper.b].indexed) {
      expect(white[i], closeTo(want, 0.002), reason: 'white turns to the paper');
    }
    for (final (i, want) in [ink.r, ink.g, ink.b].indexed) {
      expect(black[i], closeTo(want, 0.002), reason: 'black turns to the ink');
    }
    // A red figure stays red (lighter, as everything dark goes light).
    final red = through([0.7, 0.1, 0.1]);
    expect(red[0], greaterThan(red[1]));
    expect(red[0], greaterThan(red[2]));
    // Alpha is left as it is.
    expect(m.sublist(15), [0, 0, 0, 1, 0]);
  });

  testWidgets("on a dark page tone a PDF's pages are drawn in its paper and ink; on a light one, as printed",
      (tester) async {
    ListeningPrefs.memory.pageTone = 'dusk';
    await openPdf(tester);
    final inked = find.descendant(of: find.byType(PdfPagesView), matching: find.byType(ColorFiltered));
    expect(inked, findsWidgets);
    final filter = invertedPage(paper: PageTone.dusk.paper!.first, ink: PageTone.dusk.ink!);
    expect(tester.widget<ColorFiltered>(inked.first).colorFilter, filter);
    // Turned as a book, too.
    ListeningPrefs.memory
      ..pages = true
      ..save();
    await tester.pumpAndSettle();
    expect(tester.widget<ColorFiltered>(inked.first).colorFilter, filter);
    ListeningPrefs.memory
      ..pageTone = 'papyrus'
      ..save();
    await tester.pumpAndSettle();
    expect(inked, findsNothing);
    await finish(tester);
  });

  testWidgets("the app's own tone in the dark draws a PDF's pages dark too", (tester) async {
    await openPdf(tester, theme: ThemeData(brightness: Brightness.dark));
    final inked = find.descendant(of: find.byType(PdfPagesView), matching: find.byType(ColorFiltered));
    expect(inked, findsWidgets);
    final context = tester.element(find.byType(PdfPagesView));
    expect(tester.widget<ColorFiltered>(inked.first).colorFilter,
        invertedPage(paper: Skin.darkOn(context), ink: Skin.inkOn(context)));
    await finish(tester);
  });

  group('Contrast', () {
    Finder filtered() => find.descendant(of: find.byType(PdfPagesView), matching: find.byType(ColorFiltered));

    testWidgets("with the book's Contrast up its pages are drawn clearer; at night, in the same one filter",
        (tester) async {
      ListeningPrefs.memory.setPdfLook('p', const PdfLook(contrast: 0.6));
      await openPdf(tester);
      expect(filtered(), findsWidgets);
      expect(tester.widget<ColorFiltered>(filtered().first).colorFilter, ColorFilter.matrix(contrastMatrix(0.6)));
      ListeningPrefs.memory
        ..pageTone = 'dusk'
        ..save();
      await tester.pumpAndSettle();
      final night = invertedPageMatrix(paper: PageTone.dusk.paper!.first, ink: PageTone.dusk.ink!);
      expect(tester.widget<ColorFiltered>(filtered().first).colorFilter,
          ColorFilter.matrix(combinedMatrix(night, contrastMatrix(0.6))));
      // One filter a page, not two.
      final page = find.descendant(of: find.byType(PdfPagesView), matching: find.byType(Image)).first;
      final inView = filtered().evaluate().toSet();
      expect(find.ancestor(of: page, matching: find.byType(ColorFiltered)).evaluate().where(inView.contains), hasLength(1));
      // Off again: as printed by day.
      ListeningPrefs.memory
        ..pageTone = 'papyrus'
        ..setPdfLook('p', const PdfLook())
        ..save();
      await tester.pumpAndSettle();
      expect(filtered(), findsNothing);
      await finish(tester);
    });

    testWidgets('its slider in the reading settings moves the pages as it moves, and is kept when let go',
        (tester) async {
      await openPdf(tester);
      await tester.tap(find.byTooltip('Reading settings'));
      await tester.pumpAndSettle();
      final slider = find.descendant(
        of: find.ancestor(of: find.text('Contrast'), matching: find.byType(LabeledSlider)),
        matching: find.byType(Slider),
      );
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      await tester.tap(slider);
      await tester.pumpAndSettle();
      final contrast = ListeningPrefs.memory.pdfLookOf('p').contrast;
      expect(contrast, closeTo(0.5, 0.05), reason: 'the middle of the slider');
      expect(ListeningPrefs.fromJson(ListeningPrefs.memory.toJson()).pdfLookOf('p').contrast, contrast);
      expect(tester.widget<ColorFiltered>(filtered().first).colorFilter, ColorFilter.matrix(contrastMatrix(contrast)));
      await finish(tester);
    });
  });

  testWidgets("opened to look at a place (a chapter, a mark), a PDF's real pages open at its page, not the voice's",
      (tester) async {
    ListeningPrefs.memory
      ..pages = true
      ..pageTurn = 'none';
    await openPdf(tester, lookAtPage: 2);
    expect(shown(), '3');
    await finish(tester);

    // Scrolled, the same: the page looked at is on screen, the first is not.
    ListeningPrefs.reset();
    ListeningPrefs.memory.pages = false;
    await openPdf(tester, lookAtPage: 2);
    expect(shown(), contains('3'));
    expect(shown(), isNot(contains('1')));
    await finish(tester);
  });

  for (final pages in [false, true]) {
    testWidgets("asked to show a place while open, a PDF's real pages go to its page (${pages ? 'turned' : 'scrolled'})",
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      final layout = pdfLayout();
      final control = PdfPagesController();
      final detached = ValueNotifier(false);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PdfPagesView(
            path: '${_tmp.path}/b.pdf',
            layout: layout,
            cursor: ValueNotifier(0),
            detached: detached,
            onTapPage: (_) {},
            controller: control,
            turn: pages ? PageTurn.none : null,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(shown(), startsWith('1'));
      detached.value = true;
      control.show(unitOnPage(layout, 2));
      await tester.pumpAndSettle();
      expect(shown(), contains('3'));
      expect(shown(), isNot(contains('1')));
      await finish(tester);
    });
  }

  testWidgets("the page keys, a tap at a side and TalkBack turn a PDF's pages as they turn the text's",
      (tester) async {
    final semantics = tester.ensureSemantics();
    ListeningPrefs.memory
      ..pages = true
      ..pageTurn = 'slide'
      ..volumeKeys = true;
    await openPdf(tester);
    // With nothing read aloud, the volume keys are taken for turning.
    ListeningPrefs.memory.save();
    await tester.pumpAndSettle();
    expect(_calls.where((c) => c.method == 'volumeKeysTurnPages').last.arguments, {'on': true});
    expect(shown(), '1');
    await pageKey(tester, 1);
    await tester.pumpAndSettle();
    expect(shown(), '2');

    // A tap at the left side turns back; tapping the sides turned off, it
    // does not.
    final box = tester.getRect(find.byType(PageView));
    await tester.tapAt(Offset(box.left + 10, box.center.dy));
    await tester.pumpAndSettle();
    expect(shown(), '1');
    ListeningPrefs.memory
      ..tapToTurn = false
      ..save();
    await tester.pumpAndSettle();
    await tester.tapAt(Offset(box.right - 10, box.center.dy));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(shown(), '1');

    // TalkBack's own action.
    final book = tester.getSemantics(find.byWidgetPredicate((w) =>
        w is Semantics &&
        (w.properties.customSemanticsActions?.keys.any((a) => a.label == 'Next page') ?? false)));
    final next = CustomSemanticsAction.getIdentifier(const CustomSemanticsAction(label: 'Next page'));
    book.owner!.performAction(book.id, SemanticsAction.customAction, next);
    await tester.pumpAndSettle();
    expect(shown(), '2');

    // Set to turn at once, a key turns the page within the frame.
    ListeningPrefs.memory
      ..pageTurn = 'none'
      ..save();
    await tester.pumpAndSettle();
    await pageKey(tester, 1);
    expect(shown(), '3');
    semantics.dispose();
    await finish(tester);
  });

  for (final crop in [false, true]) {
    testWidgets(
        "turned as a book, a PDF's next page is drawn while one is read, so a turn finds it ready"
        '${crop ? ' (cut)' : ''}', (tester) async {
      ListeningPrefs.memory
        ..pages = true
        ..pageTurn = 'slide'
        ..pdfCrop = crop;
      await openPdf(tester);
      expect(shown(), '1');
      expect(drawn().keys, containsAll([0, 1]), reason: 'page 2, before it is turned to');
      expect(drawn().containsKey(2), isFalse);
      if (crop) expect(drawn()[1]!['crop'], isNotNull, reason: 'looked at, and drawn cut');
      final box = tester.getRect(find.byType(PageView));
      await tester.tapAt(Offset(box.right - 10, box.center.dy));
      await tester.pumpAndSettle();
      expect(shown(), '2');
      expect(drawn().containsKey(2), isTrue, reason: 'and page 3 once page 2 is turned to');
      await finish(tester);
    });
  }

  group('Crop margins', () {
    /// The book's cut, as the view should find it from the three pages.
    CropPlan plan() => CropPlan.from(const [0, 1, 2], [for (var p = 0; p < 3; p++) _printOf(p)], List.filled(3, _letter))!;

    List<double> sides(Rect r) => [r.left, r.top, r.right, r.bottom];

    Iterable<AspectRatio> frames(WidgetTester tester) => tester.widgetList<AspectRatio>(
        find.descendant(of: find.byType(PdfPagesView), matching: find.byType(AspectRatio)));

    testWidgets("the book's Page margins open under Show the real pages in the reading settings, and are remembered",
        (tester) async {
      await openPdf(tester);
      await tester.tap(find.byTooltip('Reading settings'));
      await tester.pumpAndSettle();
      expect(find.text('PAGE MARGINS'), findsOneWidget);
      final cut = find.text('Cut');
      await tester.ensureVisible(cut);
      await tester.pumpAndSettle();
      await tester.tap(cut);
      await tester.pumpAndSettle();
      // For this book (its id is the layout's), and what books not set yet
      // start with, as Crop margins was.
      expect(ListeningPrefs.memory.pdfLookOf('p').margins, PageMargins.auto);
      expect(ListeningPrefs.memory.pdfCrop, isTrue);
      final back = ListeningPrefs.fromJson(ListeningPrefs.memory.toJson());
      expect(back.pdfLookOf('p').margins, PageMargins.auto);
      expect(back.pdfCrop, isTrue);
      expect(ListeningPrefs.fromJson(const {}).pdfCrop, isFalse, reason: 'off unless chosen');
      // The pages behind the sheet were cut at once.
      expect(_calls.where((c) => c.method == 'pdfPrint'), isNotEmpty);
      for (final f in frames(tester)) {
        expect(f.aspectRatio, closeTo(plan().shownAspect, 1e-9));
      }
      // Whole again: the pages as printed.
      await tester.tap(find.text('Whole'));
      await tester.pumpAndSettle();
      expect(ListeningPrefs.memory.marginsFor('p'), PageMargins.off);
      for (final f in frames(tester)) {
        expect(f.aspectRatio, _letter);
      }
      // Text instead of the real pages: nothing to cut, so it is not offered.
      await tester.ensureVisible(find.text('Show the real pages'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Show the real pages'));
      await tester.pumpAndSettle();
      expect(find.text('PAGE MARGINS'), findsNothing);
      expect(find.text('Contrast'), findsNothing);
      await finish(tester);
    });

    testWidgets('your own margins: every page cut where they are set, mirrored on facing pages, no print looked for',
        (tester) async {
      const own = OwnMargins(left: 0.1, top: 0.05, right: 0.2, bottom: 0.08, mirror: true);
      ListeningPrefs.memory
        ..pdfCrop = true
        ..setPdfLook('p', const PdfLook(margins: PageMargins.own, own: own));
      // A page whose print TomeVoice's own cut could not hold: cut all the same.
      _printsAt[0] = [0, 0, 1, 1];
      await openPdf(tester);
      final shape = own.planFor(_letter).shownAspect;
      expect(frames(tester), isNotEmpty);
      for (final f in frames(tester)) {
        expect(f.aspectRatio, closeTo(shape, 1e-9));
      }
      final pages = drawn();
      expect(pages[0]!['crop'], sides(own.partOf(0)));
      expect(pages[1]!['crop'], sides(own.partOf(1)));
      expect((pages[1]!['crop'] as List).first, closeTo(0.2, 1e-9), reason: "an odd page's left is the book's right");
      expect(_calls.where((c) => c.method == 'pdfPrint'), isEmpty, reason: 'where the print lies does not matter');
      // Changed, the pages follow; another book is as Crop margins has it.
      const narrower = OwnMargins(left: 0.15, top: 0.05, right: 0.15, bottom: 0.05);
      ListeningPrefs.memory
        ..setPdfLook('p', const PdfLook(margins: PageMargins.own, own: narrower))
        ..save();
      await tester.pumpAndSettle();
      for (final f in frames(tester)) {
        expect(f.aspectRatio, closeTo(narrower.planFor(_letter).shownAspect, 1e-9));
      }
      expect(drawn()[0]!['crop'], sides(narrower.partOf(0)));
      expect(ListeningPrefs.memory.marginsFor('another'), PageMargins.auto);
      await finish(tester);
    });

    testWidgets('Your own opens the page to set them on; fitted to its print and done, the pages are cut so',
        (tester) async {
      await openPdf(tester);
      await tester.tap(find.byTooltip('Reading settings'));
      await tester.pumpAndSettle();
      final yours = find.text('Your own');
      await tester.ensureVisible(yours);
      await tester.pumpAndSettle();
      await tester.tap(yours);
      await tester.pumpAndSettle();
      expect(find.text('Your own margins'), findsOneWidget);
      expect(_calls.where((c) => c.method == 'pdfPrint'), isNotEmpty, reason: 'the print is outlined');
      final fit = find.text('Fit to the print');
      await tester.ensureVisible(fit);
      await tester.pumpAndSettle();
      await tester.tap(fit);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      final want = OwnMargins.around(_printOf(0)!, 0);
      final look = ListeningPrefs.memory.pdfLookOf('p');
      expect(look.margins, PageMargins.own);
      expect(look.own, want);
      expect(ListeningPrefs.memory.pdfCrop, isFalse, reason: 'your own are for this book only');
      for (final f in frames(tester)) {
        expect(f.aspectRatio, closeTo(want.planFor(_letter).shownAspect, 1e-9));
      }
      await finish(tester);
    });

    testWidgets("closed without Done, Your own leaves the book's margins as they were", (tester) async {
      await openPdf(tester);
      await tester.tap(find.byTooltip('Reading settings'));
      await tester.pumpAndSettle();
      final yours = find.text('Your own');
      await tester.ensureVisible(yours);
      await tester.pumpAndSettle();
      await tester.tap(yours);
      await tester.pumpAndSettle();
      expect(find.text('Your own margins'), findsOneWidget);
      // Closed as Back closes it.
      Navigator.of(tester.element(find.text('Your own margins'))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Your own margins'), findsNothing);
      expect(ListeningPrefs.memory.marginsFor('p'), PageMargins.off);
      expect(ListeningPrefs.memory.pdfLookByBook, isEmpty);
      await finish(tester);
    });

    testWidgets('an edge dragged down the page moves, not the sheet it is in', (tester) async {
      await openPdf(tester);
      await tester.tap(find.byTooltip('Reading settings'));
      await tester.pumpAndSettle();
      final yours = find.text('Your own');
      await tester.ensureVisible(yours);
      await tester.pumpAndSettle();
      await tester.tap(yours);
      await tester.pumpAndSettle();
      final page = tester.getRect(find.byKey(const ValueKey('own-margins-page')));
      const start = OwnMargins();
      // The top edge, taken at its middle and drawn a tenth of the page down:
      // the sheet would take an up or down drag for its own.
      await tester.dragFrom(
        Offset(page.center.dx, page.top + start.top * page.height),
        Offset(0, page.height * 0.1),
      );
      await tester.pumpAndSettle();
      expect(find.text('Your own margins'), findsOneWidget, reason: 'the sheet is where it was');
      final done = find.text('Done');
      await tester.ensureVisible(done);
      await tester.pumpAndSettle();
      await tester.tap(done);
      await tester.pumpAndSettle();
      final own = ListeningPrefs.memory.pdfLookOf('p').own;
      expect(own.top, closeTo(start.top + 0.1, 0.005));
      expect(own.bottom, start.bottom, reason: 'only the edge dragged moves');
      await finish(tester);
    });

    testWidgets("scrolled, each page shows only its print, every page one shape; one the cut cannot hold shows whole",
        (tester) async {
      // Page 2 is a picture to its edges.
      _printsAt[1] = [0, 0, 1, 1];
      ListeningPrefs.memory.pdfCrop = true;
      await openPdf(tester);
      final p = plan();
      expect(p.shownAspect, lessThan(_letter), reason: 'cut narrower than tall: the print fills the width');
      expect(frames(tester), isNotEmpty);
      for (final f in frames(tester)) {
        expect(f.aspectRatio, closeTo(p.shownAspect, 1e-9));
      }
      // Each page drawn as its own part of the page, at the width it shows.
      final pages = drawn();
      expect(pages[0]!['crop'], sides(p.cropFor(0, _printOf(0), _letter)!));
      expect(pages[1]!.containsKey('crop'), isFalse, reason: 'the picture is drawn whole');
      // The whole one sits in a cut page's place, kept whole.
      await tester.pumpAndSettle();
      final images = tester.widgetList<Image>(find.descendant(of: find.byType(PdfPagesView), matching: find.byType(Image)));
      expect(images.map((i) => i.fit), containsAll([BoxFit.fill, BoxFit.contain]));
      // Only the pages the cut was found from were looked at.
      expect(_calls.where((c) => c.method == 'pdfPrint'), hasLength(1));
      await finish(tester);
    });

    testWidgets('turned off and on again, the pages are whole and cut again, the top one kept in place',
        (tester) async {
      ListeningPrefs.memory.pdfCrop = true;
      await openPdf(tester);
      final first = find.descendant(of: find.byType(PdfPagesView), matching: find.byType(AspectRatio)).first;
      final top = tester.getTopLeft(first).dy;
      ListeningPrefs.memory
        ..pdfCrop = false
        ..save();
      await tester.pumpAndSettle();
      for (final f in frames(tester)) {
        expect(f.aspectRatio, _letter);
      }
      expect(tester.getTopLeft(first).dy, closeTo(top, 1));
      expect(drawn()[0]!.containsKey('crop'), isFalse);
      ListeningPrefs.memory
        ..pdfCrop = true
        ..save();
      await tester.pumpAndSettle();
      for (final f in frames(tester)) {
        expect(f.aspectRatio, closeTo(plan().shownAspect, 1e-9));
      }
      expect(_calls.where((c) => c.method == 'pdfPrint'), hasLength(1), reason: 'the cut is found once');
      await finish(tester);
    });

    testWidgets('a page zoomed in comes back to its whole size as it is cut, and the list scrolls again',
        (tester) async {
      await openPdf(tester);
      final first = zoomPages().first;
      final c = tester.getCenter(first);
      await tester.tapAt(c);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(c);
      await tester.pumpAndSettle();
      Matrix4 zoom() => zoomOf(tester);
      expect(zoom().getMaxScaleOnAxis(), greaterThan(2));
      ListeningPrefs.memory
        ..pdfCrop = true
        ..save();
      await tester.pumpAndSettle();
      expect(frames(tester).first.aspectRatio, closeTo(plan().shownAspect, 1e-9));
      expect(zoom().getMaxScaleOnAxis(), closeTo(1, 0.001));
      // Whole again, a drag scrolls the list.
      final top = tester.getTopLeft(first).dy;
      await slide(tester, tester.getCenter(first), const Offset(0, -200));
      expect(tester.getTopLeft(first).dy, lessThan(top - 100));
      await finish(tester);
    });

    testWidgets('turned as a book, each leaf is a cut page; the sides still turn it, and two taps zoom where tapped',
        (tester) async {
      ListeningPrefs.memory
        ..pdfCrop = true
        ..pages = true
        ..pageTurn = 'curl'
        ..pageTone = 'dusk';
      await openPdf(tester);
      final p = plan();
      final leaf = tester.getSize(find.byType(PageCurl));
      expect(leaf.width / leaf.height, closeTo(p.shownAspect, 0.01));
      // The dark tone still draws the cut page dark.
      expect(find.descendant(of: find.byType(PdfPagesView), matching: find.byType(ColorFiltered)), findsWidgets);
      expect(drawn()[0]?['crop'], sides(p.cropFor(0, _printOf(0), _letter)!));
      expect(shown(), '1');

      final box = tester.getRect(find.byType(PageCurl));
      await tester.tapAt(Offset(box.right - 10, box.center.dy));
      await tester.pumpAndSettle();
      expect(shown(), '2');
      expect(drawn()[1]?['crop'], sides(p.cropFor(1, _printOf(1), _letter)!));
      expect(p.cropFor(1, _printOf(1), _letter)!.left, closeTo(p.odd.left, 1e-9), reason: 'an odd page by its own box');

      // Two taps zoom in on the point tapped: it stays under the finger.
      final at = box.center + const Offset(20, -40);
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 60));
      await tester.tapAt(at);
      await tester.pumpAndSettle();
      final view = find.byType(InteractiveViewer);
      final zoom = zoomOf(tester);
      expect(zoom.getMaxScaleOnAxis(), greaterThan(2));
      final local = at - tester.getTopLeft(view);
      final moved = MatrixUtils.transformPoint(zoom, local);
      expect((moved - local).distance, lessThan(1));
      await finish(tester);
    });
  });
}
