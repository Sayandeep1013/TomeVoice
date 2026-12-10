// The motion pass's pieces: figures that roll, the Finished card, buttons
// that become their progress, a glow where a change lands, skeletons, card
// snapping, and every one of them still (or at once) with the Animations
// switch off.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/finished_sheet.dart';
import 'package:tomevoice_spike/morph_button.dart';
import 'package:tomevoice_spike/motion.dart';
import 'package:tomevoice_spike/player_controls.dart';
import 'package:tomevoice_spike/rolling_text.dart';
import 'package:tomevoice_spike/skeleton.dart';
import 'package:tomevoice_spike/stats.dart';
import 'package:tomevoice_spike/ui.dart';

/// [child] on a page, with animations off when [still].
Widget _page(Widget child, {bool still = false}) => MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: still),
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    );

void main() {
  group('RollingText', () {
    test('finds only the figures that changed', () {
      expect(RollingText.changeOf('45M LEFT', '44M LEFT'), (start: 1, fromEnd: 2, toEnd: 2));
      expect(RollingText.changeOf('19%', '20%'), (start: 0, fromEnd: 2, toEnd: 2));
      expect(RollingText.changeOf('9%', '10%'), (start: 0, fromEnd: 1, toEnd: 2));
      expect(RollingText.changeOf('same', 'same'), isNull);
    });

    test('rolls a few figures, and shows a new line at once', () {
      expect(RollingText.rolls('12%  ·  45M LEFT', '13%  ·  45M LEFT'), isTrue);
      expect(RollingText.rolls('1H 5M LEFT', '1H 4M LEFT'), isTrue);
      expect(RollingText.rolls('12%  ·  45M LEFT', 'READING CHAPTER TWO  ·  45M LEFT'), isFalse,
          reason: 'a whole new line');
      expect(RollingText.rolls('Voice…', 'English'), isFalse, reason: 'no figures');
    });

    test('a number growing rolls up, one falling rolls down', () {
      expect(RollingText.upwards('12%', '13%'), isTrue);
      expect(RollingText.upwards('45M LEFT', '44M LEFT'), isFalse);
      expect(RollingText.upwards('A', 'B'), isTrue);
    });

    testWidgets('only a change rolls, for a moment, and reads as the plain text', (tester) async {
      Widget at(String s, {bool still = false}) => _page(RollingText(s, style: const TextStyle(fontSize: 14)), still: still);
      await tester.pumpWidget(at('12%'));
      final state = tester.state(find.byType(RollingText)) as dynamic;
      expect(state.rolling, isFalse, reason: 'nothing rolls as it first shows');
      await tester.pumpWidget(at('13%'));
      expect(state.rolling, isTrue);
      expect(find.text('13%'), findsOneWidget, reason: 'laid out and read as the new text');
      await tester.pump(const Duration(milliseconds: 150));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle();
      expect(state.rolling, isFalse);
      expect(find.text('13%'), findsOneWidget);
    });

    testWidgets('with animations off the new figures are there at once', (tester) async {
      Widget at(String s) => _page(RollingText(s), still: true);
      await tester.pumpWidget(at('12%'));
      await tester.pumpWidget(at('13%'));
      final state = tester.state(find.byType(RollingText)) as dynamic;
      expect(state.rolling, isFalse);
      expect(tester.hasRunningAnimations, isFalse);
      expect(find.text('13%'), findsOneWidget);
    });
  });

  group('Finished card', () {
    test('says how long the book took', () {
      expect(finishedLine(const Duration(minutes: 365), 12), '6 H 5 M listened and read, over 12 days');
      expect(finishedLine(const Duration(minutes: 40), 1), '40 M listened and read, in a day');
      expect(finishedLine(const Duration(hours: 2), 3), '2 H listened and read, over 3 days');
      expect(finishedLine(Duration.zero, 0), '');
    });

    testWidgets('shows the book, the time it took, and what next', (tester) async {
      FinishedChoice? chose;
      await tester.pumpWidget(_page(SingleChildScrollView(
        child: FinishedCard(
          title: 'Short',
          time: const Duration(minutes: 95),
          days: 4,
          onChoice: (c) => chose = c,
        ),
      )));
      await tester.pumpAndSettle();
      expect(find.text('FINISHED'), findsOneWidget);
      expect(find.text('You finished Short'), findsOneWidget);
      expect(find.text('1 H 35 M LISTENED AND READ, OVER 4 DAYS'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Write what stayed with you'), findsOneWidget,
          reason: 'the one accent on the card');
      expect(find.text('Listen again'), findsOneWidget);
      expect(find.text('Back to library'), findsOneWidget);
      await tester.tap(find.text('Listen again'));
      expect(chose, FinishedChoice.again);
      await tester.tap(find.text('Back to library'));
      expect(chose, FinishedChoice.library);
      await tester.tap(find.text('Write what stayed with you'));
      expect(chose, FinishedChoice.journal);
    });

    test("a book's time and days come from the reading numbers", () {
      final stats = StatsStore.instance..reset();
      final now = DateTime(2026, 12, 10, 12);
      stats.addTime('b', const Duration(minutes: 30), listening: true, now: DateTime(2026, 12, 7, 12));
      stats.addTime('b', const Duration(minutes: 20), listening: false, now: now);
      stats.addTime('other', const Duration(minutes: 50), listening: true, now: now);
      final t = stats.bookTotals('b', now);
      expect(t.time, const Duration(minutes: 50));
      expect(t.days, 4, reason: 'the 7th to the 10th, both counted');
      expect(stats.bookTotals('none', now).days, 0);
      stats.reset();
    });
  });

  group('sheets and dialogs obey the Animations switch', () {
    testWidgets('sheetMotion is no animation at all with animations off', (tester) async {
      AnimationStyle? on, off;
      await tester.pumpWidget(_page(Builder(builder: (c) {
        on = sheetMotion(c);
        return const SizedBox();
      })));
      await tester.pumpWidget(_page(Builder(builder: (c) {
        off = sheetMotion(c);
        return const SizedBox();
      }), still: true));
      expect(on?.duration, isNot(Duration.zero));
      expect(off, AnimationStyle.noAnimation);
    });

    testWidgets('a sheet opened with it is up in one frame with animations off', (tester) async {
      await tester.pumpWidget(_page(Builder(
        builder: (c) => TextButton(
          onPressed: () => showModalBottomSheet<void>(
            context: c,
            sheetAnimationStyle: sheetMotion(c),
            builder: (_) => const SizedBox(height: 200, child: Text('In the sheet')),
          ),
          child: const Text('Open'),
        ),
      ), still: true));
      await tester.tap(find.text('Open'));
      await tester.pump();
      expect(find.text('In the sheet'), findsOneWidget);
      // The sheet's own coming in (the button's ink may still be spreading).
      final route = ModalRoute.of(tester.element(find.text('In the sheet')))!;
      expect(route.animation!.status, AnimationStatus.completed);
    });
  });

  group('play and pause', () {
    testWidgets('turn into each other as one shape, at once with animations off', (tester) async {
      Widget glyph(bool playing, {bool still = false}) =>
          _page(PlayPauseGlyph(playing: playing, color: Colors.black), still: still);
      await tester.pumpWidget(glyph(false));
      await tester.pumpWidget(glyph(true));
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pumpAndSettle();
      await tester.pumpWidget(glyph(false, still: true));
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  group('MorphButton', () {
    testWidgets('its label, then its progress and what is happening, then done', (tester) async {
      var taps = 0, stops = 0;
      Widget button(WorkState s, {double? progress}) => _page(MorphButton(
            label: 'Read it with OCR',
            onPressed: () => taps++,
            onBusyTap: () => stops++,
            state: s,
            progress: progress,
            busyLabel: 'Downloading 42%',
            doneLabel: 'Ready',
          ));
      await tester.pumpWidget(button(WorkState.idle));
      await tester.tap(find.text('Read it with OCR'));
      expect(taps, 1);
      await tester.pumpWidget(button(WorkState.busy, progress: 0.42));
      await tester.pumpAndSettle();
      expect(find.text('Downloading 42%'), findsOneWidget);
      final ring = tester.widget<CircularProgressIndicator>(find.byType(CircularProgressIndicator));
      expect(ring.value, closeTo(0.42, 1e-9), reason: 'the real progress, not a spinner');
      await tester.tap(find.text('Downloading 42%'));
      expect((taps, stops), (1, 1), reason: 'a tap while busy is the stop, not the start again');
      await tester.pumpWidget(button(WorkState.done));
      await tester.pumpAndSettle();
      expect(find.text('Ready'), findsOneWidget);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    });
  });

  group('ChangeGlow', () {
    testWidgets('lights when the value changes, not as it first shows, and not with animations off', (tester) async {
      Widget glow(Object? v, {bool still = false, Object? onlyTo}) =>
          _page(ChangeGlow(value: v, onlyTo: onlyTo, child: const SizedBox(width: 60, height: 30)), still: still);
      await tester.pumpWidget(glow('1.0×'));
      final state = tester.state(find.byType(ChangeGlow)) as dynamic;
      expect(state.lit, isFalse);
      await tester.pumpWidget(glow('1.2×'));
      expect(state.lit, isTrue);
      await tester.pumpAndSettle();
      expect(state.lit, isFalse, reason: 'it fades away, no loop');
      await tester.pumpWidget(glow('1.4×', still: true));
      expect(state.lit, isFalse);
    });

    testWidgets('from a placeholder, or to a value it does not light for, nothing', (tester) async {
      Widget glow(Object? v, {Object? onlyTo}) => _page(ChangeGlow(value: v, onlyTo: onlyTo, child: const SizedBox.square(dimension: 40)));
      await tester.pumpWidget(glow(null));
      final state = tester.state(find.byType(ChangeGlow)) as dynamic;
      await tester.pumpWidget(glow('English'));
      expect(state.lit, isFalse, reason: 'loaded, not changed');
      await tester.pumpWidget(glow(false, onlyTo: true));
      await tester.pumpAndSettle();
      await tester.pumpWidget(glow(true, onlyTo: true));
      expect(state.lit, isTrue, reason: 'a bookmark kept');
      await tester.pumpAndSettle();
      await tester.pumpWidget(glow(false, onlyTo: true));
      expect(state.lit, isFalse, reason: 'taken away: no light');
    });
  });

  group('Skeleton', () {
    testWidgets('takes the shape of what is coming, and is still with animations off', (tester) async {
      await tester.pumpWidget(_page(const SizedBox(width: 360, height: 500, child: Skeleton.rows()), still: true));
      expect(find.byType(Skeleton), findsOneWidget);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isFalse, reason: 'no breath with animations off');
    });

    testWidgets('in a list it is as tall as its rows', (tester) async {
      await tester.pumpWidget(_page(ListView(children: const [Skeleton.rows(count: 3, padding: EdgeInsets.zero)]), still: true));
      expect(tester.getSize(find.byType(Skeleton)).height, 3 * 68);
    });
  });

  test('a row of cards comes to rest on a whole card', () {
    const physics = CardSnapPhysics(extent: 124, parent: ClampingScrollPhysics());
    final at = FixedScrollMetrics(
      minScrollExtent: 0,
      maxScrollExtent: 2000,
      pixels: 300,
      viewportDimension: 400,
      axisDirection: AxisDirection.right,
      devicePixelRatio: 2.75,
    );
    for (final v in [-1500.0, -200.0, 200.0, 1500.0, 4000.0]) {
      final sim = physics.createBallisticSimulation(at, v)!;
      var t = 0.0;
      var last = sim.x(0);
      var past = false;
      final end = sim.x(10);
      while (t < 10 && !sim.isDone(t)) {
        t += 1 / 120;
        final x = sim.x(t);
        // Never past where it lands (no bounce back).
        if (v > 0 ? x > end + 0.5 : x < end - 0.5) past = true;
        last = x;
      }
      // On a whole card, or at the row's very end (a hard fling).
      final onCard = last % 124 < 1 || last % 124 > 123 || (last - 2000).abs() < 1;
      expect(onCard, isTrue, reason: 'v $v ended at $last');
      expect(past, isFalse, reason: 'v $v went past $end');
    }
  });

  test('a list cascades in quickly: the last row lands within about 450 ms', () {
    expect(Entrance.beat * Entrance.beats + Entrance.move, lessThanOrEqualTo(470));
    expect(Entrance.beat, greaterThanOrEqualTo(40), reason: 'a beat that can be seen');
  });
}
