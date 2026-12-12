// Premium (premium_store.dart, premium.dart) with a fake Google Play: who has
// it, what is remembered with no signal, when it is let go, and that each
// lock asks first and opens once it is bought. Runs in the ordinary test run
// and, in CI's Play variants, with TV_STORE=play (and TV_TEST=1) too.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/ads/ads.dart';
import 'package:tomevoice_spike/ocr.dart';
import 'package:tomevoice_spike/ocr_jobs.dart';
import 'package:tomevoice_spike/ocr_sheet.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/own_colours.dart';
import 'package:tomevoice_spike/page_tone.dart';
import 'package:tomevoice_spike/premium.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/store_build.dart';
import 'package:tomevoice_spike/sync.dart';
import 'package:tomevoice_spike/theme.dart';

class FakePlay implements BillingBackend {
  FakePlay({this.said, this.installed});

  /// Null: Play cannot say.
  PurchaseState? said;
  DateTime? installed;

  /// How the next visit to Play's sheet ends; null: it cannot be opened.
  PurchaseEnd? next = PurchaseEnd.owned;
  int asked = 0;
  final _ends = StreamController<PurchaseEnd>.broadcast();

  @override
  Future<PurchaseState?> state() async {
    asked++;
    return said;
  }

  @override
  Future<String?> price() async => '₹499.00';

  @override
  Future<bool> buy() async {
    final end = next;
    if (end == null) return false;
    scheduleMicrotask(() => _ends.add(end));
    return true;
  }

  @override
  Stream<PurchaseEnd> get ends => _ends.stream;

  @override
  Future<DateTime?> firstInstalled() async => installed;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  final day = DateTime(2027, 1, 10);
  var now = DateTime(2027, 2, 1, 9);

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tv_premium_store');
    now = DateTime(2027, 2, 1, 9);
    ListeningPrefs.reset();
  });
  tearDown(() {
    Premium.instanceForTests = null;
    Ads.instanceForTests = null;
    ListeningPrefs.reset();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold a file.
    }
  });

  Premium make(FakePlay play, {bool sold = true}) =>
      Premium(backend: play, from: day, sold: sold, clock: () => now);

  /// A start of the app: what is kept is read, then Play is asked.
  Future<Premium> opened(FakePlay play) async {
    final p = make(play);
    await p.load(tmp.path);
    await p.refresh();
    return p;
  }

  Map<String, Object?> kept() =>
      Map<String, Object?>.from(jsonDecode(File('${tmp.path}/${Premium.fileName}').readAsStringSync()) as Map);

  final newer = DateTime(2027, 1, 20);

  group('who has it', () {
    test('the GitHub build sells nothing and locks nothing', () {
      if (playBuild) return;
      final p = Premium(backend: FakePlay(said: PurchaseState.none));
      expect(p.sold, isFalse);
      expect(p.owned, isTrue);
      expect(p.bought, isFalse);
    });

    test('the released Play build sells it only once its day is set', () {
      if (!playBuild || testBuild) return;
      expect(Premium(backend: FakePlay()).sold, premiumFrom.isNotEmpty);
    });

    test('nothing is locked until what is kept has been read', () async {
      final p = make(FakePlay(said: PurchaseState.none, installed: newer));
      expect(p.owned, isTrue);
      await p.load(tmp.path);
      expect(p.owned, isFalse);
    });

    test('a reader here before it was sold keeps every feature, but has not bought it (ads show)', () async {
      final p = await opened(FakePlay(said: PurchaseState.none, installed: DateTime(2026, 11)));
      expect(p.early, isTrue);
      expect(p.owned, isTrue);
      expect(p.bought, isFalse);
    });

    test('here before: kept for a start in the background, when Android cannot be asked', () async {
      await opened(FakePlay(said: PurchaseState.none, installed: DateTime(2026, 11)));
      final p = await opened(FakePlay());
      expect(p.early, isTrue);
    });

    test('here before: found out later when the first start could not ask', () async {
      final play = FakePlay();
      final p = make(play);
      await p.load(tmp.path);
      expect(p.owned, isFalse);
      play.installed = DateTime(2026, 11);
      await p.refresh();
      expect(p.owned, isTrue);
      expect(kept()['early'], isTrue);
    });
  });

  group('bought', () {
    test('remembered with no signal', () async {
      await opened(FakePlay(said: PurchaseState.owned, installed: newer));
      final p = await opened(FakePlay(installed: newer));
      expect(p.bought, isTrue);
      expect(p.owned, isTrue);
    });

    test('let go only when Play says no at two starts, and not by asking twice in one', () async {
      await opened(FakePlay(said: PurchaseState.owned, installed: newer));
      final first = await opened(FakePlay(said: PurchaseState.none, installed: newer));
      await first.refresh();
      await first.refresh();
      expect(first.bought, isTrue, reason: 'one start');
      final second = await opened(FakePlay(said: PurchaseState.none, installed: newer));
      expect(second.bought, isFalse, reason: 'two starts running');
    });

    test('a "yes" between two "no"s starts the count again', () async {
      for (final said in [PurchaseState.owned, PurchaseState.none, PurchaseState.owned, PurchaseState.none]) {
        expect((await opened(FakePlay(said: said, installed: newer))).bought, isTrue, reason: '$said');
      }
    });

    test('a payment still on its way opens nothing until it is through', () async {
      final play = FakePlay(said: PurchaseState.pending, installed: newer);
      final p = await opened(play);
      expect(p.pending, isTrue);
      expect(p.owned, isFalse);
      play.said = PurchaseState.owned;
      await p.refresh();
      expect(p.pending, isFalse);
      expect(p.bought, isTrue);
    });

    test('buying: yes, not after all, and Play not there', () async {
      final play = FakePlay(said: PurchaseState.none, installed: newer)..next = PurchaseEnd.cancelled;
      final p = await opened(play);
      expect(await p.buy(), PurchaseEnd.cancelled);
      expect(p.owned, isFalse);
      play.next = null;
      expect(await p.buy(), PurchaseEnd.failed);
      expect(p.owned, isFalse);
      play.next = PurchaseEnd.owned;
      expect(await p.buy(), PurchaseEnd.owned);
      expect(p.bought, isTrue);
      expect(kept()['bought'], isTrue);
    });

    test('a file that cannot be read is a first start', () async {
      File('${tmp.path}/${Premium.fileName}').writeAsStringSync('{"bought": tr');
      final p = await opened(FakePlay(installed: newer));
      expect(p.loaded, isTrue);
      expect(p.bought, isFalse);
    });
  });

  test('the days since the first start are counted from it, across starts', () async {
    final play = FakePlay(said: PurchaseState.none, installed: newer);
    expect((await opened(play)).daysIn, 0);
    now = now.add(const Duration(days: 6, hours: 23));
    expect((await opened(play)).daysIn, 6);
    now = now.add(const Duration(hours: 1));
    expect((await opened(play)).daysIn, AdPolicy.gentleDays);
  });

  group('locked', () {
    late FakePlay play;

    Future<void> lock() async {
      play = FakePlay(said: PurchaseState.none, installed: newer);
      Premium.instanceForTests = await opened(play);
      expect(premiumOwned, isFalse);
    }

    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
    }

    /// Play's answers and what is kept come outside the test's own clock.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    test('a theme or tone Premium holds shows as the free one, and what was chosen is kept', () async {
      final prefs = ListeningPrefs.memory;
      final scene = Palette.scenes.first.id;
      prefs.paletteId = scene;
      expect(chosenPalette(prefs).id, scene);
      await lock();
      expect(chosenPalette(prefs).id, Palette.start.id);
      expect(chosenPaletteId(prefs), Palette.start.id);
      expect(prefs.paletteId, scene);
      expect(openTone('vellum'), PageTone.byId('app'));
      for (final id in ['paper', 'forest', 'lavender', 'ocean', 'black']) {
        expect(openTheme(id), id);
      }
      await Premium.instance.buy();
      expect(chosenPalette(prefs).id, scene);
      expect(openTone('vellum'), PageTone.vellum);
    });

    test('sync rests', () async {
      ListeningPrefs.memory.webdavOn = true;
      expect(BookSync.on, isTrue);
      await lock();
      expect(BookSync.on, isFalse);
    });

    Future<List<bool>> gate(WidgetTester tester, {String? once}) async {
      final answers = <bool>[];
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => answers.add(await premiumGate(context, PremiumFeature.wholeBookAudio, once: once)),
              child: const Text('Go'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      return answers;
    }

    testWidgets('an open one asks nothing', (tester) async {
      Premium.instanceForTests = make(FakePlay(), sold: false);
      expect(await gate(tester), [true]);
      expect(find.text('IN TOMEVOICE PREMIUM'), findsNothing);
    });

    testWidgets("asks first, with Play's price; bought there, the reader goes on", (tester) async {
      phone(tester);
      await tester.runAsync(lock);
      final answers = await gate(tester);
      expect(answers, isEmpty);
      expect(find.text('IN TOMEVOICE PREMIUM'), findsOneWidget);
      expect(find.text('Get Premium · ₹499.00'), findsOneWidget);
      await tester.tap(find.text('Get Premium · ₹499.00'));
      await settle(tester);
      expect(answers, [true]);
      expect(find.text('IN TOMEVOICE PREMIUM'), findsNothing);
    });

    testWidgets('bought on the Premium screen opened from it: the reader goes on all the same', (tester) async {
      phone(tester);
      await tester.runAsync(lock);
      final answers = await gate(tester);
      await tester.tap(find.text('See everything in it'));
      await tester.pumpAndSettle();
      expect(find.text('TomeVoice Premium'), findsOneWidget);
      await tester.tap(find.text('Get Premium · ₹499.00'));
      await settle(tester);
      // The Premium screen stays, to say so; nothing closes under it.
      expect(find.text('You have Premium. Thank you.'), findsOneWidget);
      expect(answers, isEmpty);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(answers, [true]);
      expect(find.text('IN TOMEVOICE PREMIUM'), findsNothing);
      expect(find.text('Go'), findsOneWidget, reason: 'only the sheet closed');
    });

    testWidgets('a payment that goes through while it is up lets the reader go on', (tester) async {
      phone(tester);
      await tester.runAsync(lock);
      final answers = await gate(tester);
      play.said = PurchaseState.owned;
      await tester.runAsync(Premium.instance.refresh);
      await settle(tester);
      expect(answers, [true]);
      expect(find.text('Go'), findsOneWidget, reason: 'only the sheet closed');
    });

    testWidgets('Not now goes back; nothing is said to be bought', (tester) async {
      phone(tester);
      await tester.runAsync(lock);
      final answers = await gate(tester, once: 'Save this book');
      // No ad can be had here, so none is offered.
      expect(find.textContaining('watch a short ad'), findsNothing);
      await tester.tap(find.text('Not now'));
      await tester.pumpAndSettle();
      expect(answers, [false]);
      expect(premiumOwned, isFalse);
    });

    testWidgets('Restore says so when the account has none', (tester) async {
      phone(tester);
      await tester.runAsync(lock);
      await gate(tester);
      await tester.tap(find.text('Restore a purchase'));
      await settle(tester);
      expect(find.textContaining('has no Premium for the account'), findsOneWidget);
    });

    testWidgets('the Premium screen says where the reader stands and sells it', (tester) async {
      phone(tester);
      await tester.runAsync(lock);
      await tester.pumpWidget(const MaterialApp(home: PremiumScreen()));
      await tester.pumpAndSettle();
      expect(find.textContaining('Bought once, yours for good'), findsOneWidget);
      expect(find.text('Get Premium · ₹499.00'), findsOneWidget);
      expect(find.textContaining('nothing is locked yet'), findsNothing);
      await tester.runAsync(Premium.instance.buy);
      await settle(tester);
      expect(find.text('You have Premium. Thank you.'), findsOneWidget);
      expect(find.textContaining('Get Premium'), findsNothing);
    });

    testWidgets('a long scan: the first pages free, the rest asks', (tester) async {
      phone(tester);
      final store = LibraryStore(tmp);
      final ff = String.fromCharCode(0x0C);
      await tester.runAsync(() async {
        await lock();
        await OcrJobs.instance.attach(store);
      });
      Map<String, Object?> scan(int pages) => {
            'text': List.filled(pages, ff).join(),
            'pages': pages,
            'outline': const <Object?>[],
            'layout': [for (var p = 0; p < pages; p++) <int>[]],
          };
      Future<void> offer(int pages, {List<int>? left}) async {
        await tester.pumpWidget(MaterialApp(
          key: UniqueKey(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => offerOcr(
                  context,
                  store,
                  // Its own file, so that nothing is deleted when declined.
                  OcrOffer(path: '${tmp.path}/a.pdf', name: 'A.pdf', pdf: scan(pages), bookId: 'a', language: 'en', left: left),
                ),
                child: const Text('Import'),
              ),
            ),
          ),
        ));
        await tester.tap(find.text('Import'));
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      await offer(ocrFreePages);
      expect(find.byType(PremiumMark), findsNothing);
      expect(find.textContaining('pages, free'), findsNothing);

      await offer(ocrFreePages + 1);
      expect(find.text('Read the first $ocrFreePages pages, free'), findsOneWidget);
      await tester.ensureVisible(find.text('Read it with OCR'));
      await tester.tap(find.text('Read it with OCR'));
      await tester.pumpAndSettle();
      expect(find.text('IN TOMEVOICE PREMIUM'), findsOneWidget);

      await offer(100, left: [for (var p = ocrFreePages; p < 100; p++) p]);
      expect(find.text('Read the rest?'), findsOneWidget);
      expect(find.textContaining('pages, free'), findsNothing, reason: 'those were read');
    });
  });
}
