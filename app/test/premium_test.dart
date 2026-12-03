// Premium, as a preview: a small open lock beside what it would hold, and a
// screen listing it. Nothing is locked and nothing is sold.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/page_tone.dart';
import 'package:tomevoice_spike/premium.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/settings_screen.dart';
import 'package:tomevoice_spike/speech_service.dart';
import 'package:tomevoice_spike/theme.dart';
import 'package:tomevoice_spike/ui.dart';

const _channel = MethodChannel('tomevoice/tts');

late Directory _tmp;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    MarkStore.instance.reset();
    _tmp = Directory.systemTemp.createTempSync('tv_premium');
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      return switch (call.method) {
        'launchArgs' => <String, Object?>{},
        'outputDir' => _tmp.path,
        _ => null,
      };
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

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  test('owned for now: nothing is locked yet', () {
    expect(premiumOwned, isTrue);
    expect(premiumIcon, Icons.lock_open_rounded);
  });

  test('the five themes and the wallpaper stay free; designer colours, scenes and your own are Premium', () {
    for (final id in ['paper', 'forest', 'lavender', 'ocean', 'black', 'wallpaper']) {
      expect(premiumTheme(id), isFalse, reason: id);
    }
    for (final p in [...Palette.designer, ...Palette.scenes]) {
      expect(premiumTheme(p.id), isTrue, reason: p.id);
    }
    expect(premiumTheme('own'), isTrue);
    expect([for (final t in PageTone.all) if (premiumTone(t)) t.id], ['vellum', 'lamplight']);
  });

  testWidgets('a mark is an open lock, said as unlocked', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Center(child: PremiumMark()))));
    expect(find.byIcon(Icons.lock_open_rounded), findsOneWidget);
    expect(find.byIcon(Icons.lock_rounded), findsNothing);
    expect(find.bySemanticsLabel('Premium, unlocked'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('a switch, a choice and a swatch carry the mark only where asked', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            SwitchRow(title: 'Free', value: false, onChanged: (_) {}),
            SwitchRow(title: 'Held', value: false, premium: true, onChanged: (_) {}),
            ChoiceRow<int>(options: const [(0, 'One'), (1, 'Two')], value: 0, premium: const {1}, onChanged: (_) {}),
            const PremiumCorner(premium: false, child: SizedBox(width: 60, height: 60)),
            const PremiumCorner(child: SizedBox(width: 60, height: 60)),
          ],
        ),
      ),
    ));
    expect(find.byType(PremiumMark), findsNWidgets(2), reason: 'Held, and Two');
    expect(find.ancestor(of: find.text('Held'), matching: find.byType(WithPremiumMark)), findsOneWidget);
    expect(find.ancestor(of: find.text('Free'), matching: find.byType(WithPremiumMark)), findsOneWidget,
        reason: 'there, but drawing the title alone');
    expect(find.byType(PremiumBadge), findsOneWidget);
    expect(find.byIcon(Icons.lock_open_rounded), findsNWidgets(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Premium screen says it is owned and lists every feature, with no price', (tester) async {
    phone(tester);
    await tester.pumpWidget(const MaterialApp(home: PremiumScreen()));
    await tester.pumpAndSettle();
    expect(find.text('TomeVoice Premium'), findsOneWidget);
    expect(find.text('You have Premium (preview: nothing is locked yet)'), findsOneWidget);
    final list = find.byType(Scrollable).first;
    for (final f in PremiumFeature.values) {
      await tester.scrollUntilVisible(find.text(f.title), 200, scrollable: list);
      expect(find.text(f.title), findsOneWidget, reason: f.name);
      expect(find.text(f.detail), findsOneWidget, reason: f.name);
    }
    expect(find.byIcon(Icons.lock_rounded), findsNothing, reason: 'every lock open');
    expect(find.textContaining('₹'), findsNothing);
    expect(find.textContaining('Buy'), findsNothing);
    await finish(tester);
  });

  testWidgets('Settings marks what Premium holds, and its Premium row opens the screen', (tester) async {
    phone(tester);
    late LibraryStore store;
    await tester.runAsync(() async {
      store = LibraryStore(_tmp);
      await ListeningPrefs.load(_tmp.path);
    });
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(store: store)));
    await tester.pumpAndSettle();
    final list = find.byType(Scrollable).first;
    // In the order they come down the list: each looked at while in view
    // (a row scrolled far off is no longer built).
    for (final (title, held) in [
      ('Designer themes', true),
      ('Animations', false),
      ('Liquid glass buttons', true),
      ('Icon follows the theme', true),
      ('Back up automatically', true),
      ('Sync', true),
    ]) {
      await tester.scrollUntilVisible(find.text(title), 300, scrollable: list);
      final label = find.ancestor(of: find.text(title), matching: find.byType(WithPremiumMark));
      expect(label, findsOneWidget, reason: title);
      expect(find.descendant(of: label, matching: find.byType(PremiumMark)), held ? findsOneWidget : findsNothing,
          reason: title);
    }
    final premium = find.text('Premium');
    await tester.scrollUntilVisible(premium, 300, scrollable: list);
    await tester.pumpAndSettle();
    await tester.tap(premium);
    await tester.pumpAndSettle();
    expect(find.byType(PremiumScreen), findsOneWidget);
    expect(find.text('You have Premium (preview: nothing is locked yet)'), findsOneWidget);
    await finish(tester);
  });
}
