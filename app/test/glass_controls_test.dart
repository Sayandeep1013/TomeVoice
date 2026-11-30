// Liquid glass buttons in any theme (Settings > Appearance): off by
// default, always on in the glass scene, kept with the settings, and when on
// a theme's pills, toggles and filled buttons are glass.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/scene.dart';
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
        ],
      );

  testWidgets('a plain theme has no glass until the switch is on; then its pill, toggle and button are glass',
      (tester) async {
    var c = await pumpIn(tester, Palette.paper, Brightness.light, controls());
    expect(Skin.glassOn(c), isFalse);
    expect(find.byType(GlassSurface), findsNothing);

    Skin.glassControls = true;
    c = await pumpIn(tester, Palette.paper, Brightness.light, controls());
    expect(Skin.glassOn(c), isTrue);
    // The pill, the toggle's track and its chosen drop, the filled button.
    expect(find.byType(GlassSurface), findsNWidgets(4));
    expect(tester.takeException(), isNull);

    // By night too.
    c = await pumpIn(tester, Palette.paper, Brightness.dark, controls());
    expect(Skin.glassLookOf(c), Scene.glassNight);
    expect(find.byType(GlassSurface), findsNWidgets(4));
  });

  testWidgets('a painted scene with the switch on has glass; the glass scene always has', (tester) async {
    Skin.glassControls = true;
    await pumpIn(tester, Palette.oldTome, Brightness.dark, controls());
    expect(find.byType(GlassSurface), findsNWidgets(4));
    expect(tester.takeException(), isNull);

    Skin.glassControls = false;
    final c = await pumpIn(tester, Palette.glass, Brightness.light, controls());
    expect(Skin.glassOn(c), isTrue, reason: 'the glass scene is made of it');
    expect(find.byType(GlassSurface), findsNWidgets(4));
    await pumpIn(tester, Palette.oldTome, Brightness.dark, controls());
    expect(find.byType(GlassSurface), findsNothing, reason: 'off: the scene keeps its own leather');
  });
}
