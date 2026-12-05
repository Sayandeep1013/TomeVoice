// Liquid glass buttons in any theme (Settings > Appearance): off by
// default, always on in the glass scene, kept with the settings, and when on
// the whole app's controls are glass: pills, segmented toggles, filled and
// outlined buttons, switches, sliders, check boxes, sheets, dialogs and
// menus; the controls floating over the page are frosted, their words kept
// readable whatever is under them. Off, every one is as it was.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/contrast.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_chrome.dart';
import 'package:tomevoice_spike/scene.dart';
import 'package:tomevoice_spike/slider_shapes.dart';
import 'package:tomevoice_spike/theme.dart';
import 'package:tomevoice_spike/ui.dart';

void main() {
  tearDown(() => Skin.glassControls = false);

  test('off by default, and kept with the settings when on', () {
    expect(ListeningPrefs().glassControls, isFalse);
    final prefs = ListeningPrefs()..glassControls = true;
    final back = ListeningPrefs.fromJson(Map<String, Object?>.from(jsonDecode(jsonEncode(prefs.toJson())) as Map));
    expect(back.glassControls, isTrue);
    expect(ListeningPrefs().toJson().containsKey('glassControls'), isFalse, reason: 'off is not written');
  });

  Future<BuildContext> pumpIn(WidgetTester tester, Palette palette, Brightness b, Widget child) async {
    Skin.palette = palette;
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(
      theme: Skin.themeFor(palette, b),
      darkTheme: Skin.themeFor(palette, b),
      themeMode: b == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      // A new theme at once, not eased in from the last one.
      themeAnimationDuration: Duration.zero,
      home: Scaffold(
        body: Builder(builder: (c) {
          context = c;
          return Center(child: child);
        }),
      ),
    ));
    await tester.pump();
    return context;
  }

  Widget controls() => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Capsule(onTap: () {}, child: const Text('A pill')),
          SizedBox(
            width: 320,
            child: ChoiceRow<int>(options: const [(0, 'One'), (1, 'Two')], value: 0, onChanged: (_) {}),
          ),
          FilledButton(onPressed: () {}, child: const Text('Go')),
          OutlinedButton(onPressed: () {}, child: const Text('Maybe')),
          const OutlinedButton(onPressed: null, child: Text('Not now')),
        ],
      );

  /// The glass in the outlined button labelled [label].
  Finder glassIn(String label) =>
      find.descendant(of: find.widgetWithText(OutlinedButton, label), matching: find.byType(GlassSurface));

  testWidgets('a plain theme has no glass until the switch is on; then its pill, toggle and buttons are glass',
      (tester) async {
    var c = await pumpIn(tester, Palette.paper, Brightness.light, controls());
    expect(Skin.glassOn(c), isFalse);
    expect(find.byType(GlassSurface), findsNothing);

    Skin.glassControls = true;
    c = await pumpIn(tester, Palette.paper, Brightness.light, controls());
    expect(Skin.glassOn(c), isTrue);
    // The pill, the toggle's track and its chosen drop, the filled button,
    // the outlined one that can be pressed.
    expect(find.byType(GlassSurface), findsNWidgets(5));
    expect(glassIn('Maybe'), findsOneWidget);
    expect(glassIn('Not now'), findsNothing, reason: 'one that cannot be pressed stays a plain outline');
    expect(tester.takeException(), isNull);
    // Its rim is its edge: no outline drawn over the glass.
    final style = Theme.of(c).outlinedButtonTheme.style!;
    expect(style.side?.resolve({}), BorderSide.none);
    expect(style.side?.resolve({WidgetState.disabled}), isNot(BorderSide.none));

    // By night too.
    c = await pumpIn(tester, Palette.paper, Brightness.dark, controls());
    expect(Skin.glassLookOf(c), Scene.glassNight);
    expect(find.byType(GlassSurface), findsNWidgets(5));
  });

  testWidgets('a painted scene with the switch on has glass; the glass scene always has', (tester) async {
    Skin.glassControls = true;
    await pumpIn(tester, Palette.oldTome, Brightness.dark, controls());
    expect(find.byType(GlassSurface), findsNWidgets(5));
    expect(tester.takeException(), isNull);

    Skin.glassControls = false;
    final c = await pumpIn(tester, Palette.glass, Brightness.light, controls());
    expect(Skin.glassOn(c), isTrue, reason: 'the glass scene is made of it');
    expect(find.byType(GlassSurface), findsNWidgets(5));
    expect(glassIn('Maybe'), findsOneWidget);
    await pumpIn(tester, Palette.oldTome, Brightness.dark, controls());
    expect(find.byType(GlassSurface), findsNothing, reason: 'off: the scene keeps its own leather');
  });

  /// A switch row, a toggle tile, a slider and a check box, each one's value
  /// kept, so a tap changes it.
  Widget settings() {
    var on = false, tile = true, level = 0.3, ticked = false;
    return StatefulBuilder(
      builder: (context, set) => SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SwitchRow(title: 'A setting', value: on, onChanged: (v) => set(() => on = v)),
            ToggleTile(value: tile, onChanged: (v) => set(() => tile = v), title: const Text('Another')),
            Slider(value: level, onChanged: (v) => set(() => level = v)),
            Checkbox(value: ticked, onChanged: (v) => set(() => ticked = v ?? false)),
          ],
        ),
      ),
    );
  }

  testWidgets('off, switches, sliders, check boxes, sheets, dialogs and menus are as they were', (tester) async {
    final c = await pumpIn(tester, Palette.paper, Brightness.light, settings());
    expect(find.byType(Switch), findsNWidgets(2));
    expect(find.byType(GlassSwitch), findsNothing);
    final t = Theme.of(c);
    expect(t.sliderTheme.thumbShape, isA<PillThumbShape>());
    expect(t.sliderTheme.trackShape, isA<InsetTrackShape>());
    expect(t.checkboxTheme.shape, isA<RoundedRectangleBorder>());
    for (final shape in [t.bottomSheetTheme.shape, t.dialogTheme.shape, t.popupMenuTheme.shape]) {
      expect(shape, isA<RoundedRectangleBorder>());
    }
    // A scene keeps its own edges.
    final scene = await pumpIn(tester, Palette.oldTome, Brightness.dark, settings());
    final edge = Theme.of(scene).dialogTheme.shape! as SceneEdge;
    expect(edge.scene, Scene.oldTome);
    expect(edge.sheen, isFalse);
  });

  testWidgets('on, switches, sliders and check boxes are glass, and sheets, dialogs and menus are panes of it',
      (tester) async {
    Skin.glassControls = true;
    for (final b in Brightness.values) {
      final c = await pumpIn(tester, Palette.paper, b, settings());
      final look = b == Brightness.dark ? Scene.glassNight : Scene.glassDay;
      expect(find.byType(Switch), findsNothing, reason: '$b');
      expect(find.byType(GlassSwitch), findsNWidgets(2));
      final t = Theme.of(c);
      expect(t.sliderTheme.thumbShape, isA<GlassThumbShape>());
      expect(t.sliderTheme.trackShape, isA<GlassTrackShape>());
      expect(t.sliderTheme.overlayColor, Colors.transparent, reason: 'the lens is the sign it is held, not a halo');
      expect(t.checkboxTheme.shape, isA<GlassCheckShape>());
      for (final shape in [t.bottomSheetTheme.shape, t.dialogTheme.shape, t.popupMenuTheme.shape]) {
        expect(shape, isA<SceneEdge>());
        expect((shape! as SceneEdge).scene, look);
        expect((shape as SceneEdge).sheen, isTrue);
      }
      expect(tester.takeException(), isNull);
    }
    // In a painted scene too, its leather gives way to glass.
    final scene = await pumpIn(tester, Palette.oldTome, Brightness.dark, settings());
    expect((Theme.of(scene).dialogTheme.shape! as SceneEdge).scene, Scene.glassNight);
    // And always in the glass scene.
    Skin.glassControls = false;
    final glass = await pumpIn(tester, Palette.glass, Brightness.light, settings());
    expect(find.byType(GlassSwitch), findsNWidgets(2));
    expect(Theme.of(glass).sliderTheme.thumbShape, isA<GlassThumbShape>());
  });

  testWidgets('a glass switch turns with a tap, a drag, and on its row; held, its thumb grows and settles back',
      (tester) async {
    Skin.glassControls = true;
    await pumpIn(tester, Palette.paper, Brightness.light, settings());
    bool value(int i) => tester.widgetList<GlassSwitch>(find.byType(GlassSwitch)).elementAt(i).value;
    final first = find.byType(GlassSwitch).first;
    expect(value(0), isFalse);
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(value(0), isTrue);
    // The row itself turns it too.
    await tester.tap(find.text('A setting'));
    await tester.pumpAndSettle();
    expect(value(0), isFalse);
    // Dragged across, it goes on; held without letting go, it stays as it was.
    final g = await tester.startGesture(tester.getCenter(first) - const Offset(8, 0));
    await tester.pump(const Duration(milliseconds: 80));
    await g.moveBy(const Offset(10, 0));
    await g.moveBy(const Offset(20, 0));
    await g.moveBy(const Offset(20, 0));
    await tester.pump(const Duration(milliseconds: 80));
    expect(value(0), isFalse, reason: 'not until it is let go');
    await g.up();
    await tester.pumpAndSettle();
    expect(value(0), isTrue);
    // The tile's.
    expect(value(1), isTrue);
    await tester.tap(find.text('Another'));
    await tester.pumpAndSettle();
    expect(value(1), isFalse);
    expect(tester.takeException(), isNull);
    // A glass slider dragged: its lens drawn, nothing thrown.
    await tester.drag(find.byType(Slider), const Offset(60, 0));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pill floating over the page is frosted, its words readable on the frost; off, it is as it was',
      (tester) async {
    final detached = ValueNotifier(true);
    addTearDown(detached.dispose);
    Widget pills() => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BackToReadingPill(detached: detached, onTap: () {}),
            const RoundButton(icon: Icons.search_rounded, tooltip: 'Search', frosted: true),
            Capsule(onTap: () {}, child: const Text('A pill')),
          ],
        );
    await pumpIn(tester, Palette.paper, Brightness.light, pills());
    expect(find.byType(BackdropFilter), findsNothing);

    Skin.glassControls = true;
    for (final b in Brightness.values) {
      await pumpIn(tester, Palette.paper, b, pills());
      // Back to reading and the floating round button, not a pill in a row.
      expect(find.byType(BackdropFilter), findsNWidgets(2), reason: '$b');
      expect(
        find.descendant(of: find.byType(BackToReadingPill), matching: find.byType(BackdropFilter)),
        findsOneWidget,
      );
      final frosted = tester
          .widgetList<GlassSurface>(find.byType(GlassSurface))
          .where((g) => g.frost != null)
          .toList();
      expect(frosted, hasLength(2));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('a still pane of frost (the library player) is frosted over the ground, with no live blur', (tester) async {
    Skin.glassControls = true;
    for (final b in Brightness.values) {
      await pumpIn(
        tester,
        Palette.paper,
        b,
        SizedBox(
          width: 300,
          height: 90,
          child: Builder(
            builder: (c) => Skin.glass(
              c,
              fill: Skin.darkOn(c),
              radius: BorderRadius.circular(Radii.card),
              frostFor: Skin.onDark(c).withValues(alpha: 0.6),
              still: true,
              child: const Text('A book'),
            ),
          ),
        ),
      );
      final pane = tester.widget<GlassSurface>(find.byType(GlassSurface));
      expect(pane.frost, isNotNull, reason: '$b');
      expect(pane.still, isTrue);
      expect(find.byType(BackdropFilter), findsNothing, reason: 'no blur of what scrolls under it');
      expect(find.text('A book'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  test('frosted glass by night is a step lighter than its sheet, by day the sheet itself', () {
    for (final palette in Palette.all) {
      final night = Skin.darkFor(palette, Brightness.dark);
      expect(luminance(Skin.frostBaseFor(night, dark: true)), greaterThan(luminance(night)), reason: palette.id);
      final day = Skin.darkFor(palette, Brightness.light);
      expect(Skin.frostBaseFor(day, dark: false), day);
    }
  });

  test('the frost is thick enough that its words read at 4.5:1 over the page blurred under it, in every theme', () {
    for (final palette in Palette.all) {
      for (final b in Brightness.values) {
        if (palette.only != null && palette.only != b) continue;
        // As frostTint lays it on: by night lifted toward white.
        final base = Skin.frostBaseFor(Skin.darkFor(palette, b), dark: b == Brightness.dark);
        final label = Skin.onDarkFor(palette, b);
        final a = Skin.frostAlpha(base, label);
        // Blurred, words melt into their page: from the page itself to half ink.
        final unders = luminance(label) < 0.5 ? const [Colors.white, Color(0xFF808080)] : const [Colors.black, Color(0xFF808080)];
        for (final under in unders) {
          final face = Color.alphaBlend(base.withValues(alpha: a), under);
          expect(contrast(label, face), greaterThanOrEqualTo(smallText), reason: '${palette.id} $b over $under');
        }
        expect(a, lessThanOrEqualTo(1));
      }
    }
  });
}
