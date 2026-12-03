// Messages (showSnack) sit at the bottom of the screen they show on: just
// above what is at its foot (SnackFloor), following it as it comes and goes,
// easing there, and never left where another screen, or a bar gone since,
// had them. Long ones and ones with a button still go by themselves.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/ui.dart';

void main() {
  /// A phone 400 x 800 with no bars of its own: a message with nothing at
  /// the foot sits 16 above the bottom, one over a floor lifted 100 at 684.
  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  const atFoot = 800.0 - 16;
  const overBar = 800.0 - 16 - 100;

  Finder message() => find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first;
  double bottom(WidgetTester tester) => tester.getRect(message()).bottom;

  /// A button that shows a message, on a screen whose floor is [lift].
  Widget screen(ValueNotifier<double?> lift, {bool long = false}) => MaterialApp(
        home: ValueListenableBuilder<double?>(
          valueListenable: lift,
          builder: (context, l, _) => SnackFloor(
            lift: l,
            child: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showSnack(context, 'Saved.', long: long, actionLabel: 'Undo', onAction: () {}),
                    child: const Text('Save'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  /// A message just shown, in: its time starts on the frame after.
  Future<void> up(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  Future<void> say(WidgetTester tester) async {
    await tester.tap(find.text('Save'));
    await up(tester);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('a message up as the bar under it goes glides down to the foot, easing out, and back up', (tester) async {
    phone(tester);
    final lift = ValueNotifier<double?>(100);
    await tester.pumpWidget(screen(lift));
    await say(tester);
    expect(bottom(tester), overBar);

    // The bar goes while the message is up (it stays 4 s, with its Undo).
    lift.value = null;
    final seen = <double>[];
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      seen.add(bottom(tester));
    }
    expect(seen.last, atFoot, reason: 'at the foot, not left where the bar was');
    expect(find.text('Undo'), findsOneWidget, reason: 'the same message, still up');
    final moving = [for (final b in seen) if (b > overBar && b < atFoot) b];
    expect(moving, isNotEmpty, reason: 'it glides there instead of jumping');
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i], greaterThanOrEqualTo(seen[i - 1]), reason: 'one way only');
      expect(seen[i], lessThanOrEqualTo(atFoot), reason: 'never past where it is going');
    }
    // Easing out: the first steps are the longest.
    final steps = [for (var i = 1; i < seen.length; i++) seen[i] - seen[i - 1]].where((d) => d > 0).toList();
    expect(steps.first, greaterThanOrEqualTo(steps.last));

    lift.value = 100;
    await tester.pumpAndSettle();
    expect(bottom(tester), overBar, reason: 'back over the bar with it');
    await finish(tester);
  });

  testWidgets("on another screen pushed over it, a message sits at that screen's foot, and back over the bar after",
      (tester) async {
    phone(tester);
    await tester.pumpWidget(screen(ValueNotifier<double?>(100), long: true));
    await say(tester);
    expect(bottom(tester), overBar);
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Center(child: Text('Other'))))));
    await tester.pumpAndSettle();
    expect(find.text('Other'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget, reason: 'the message, on the screen now shown');
    expect(bottom(tester), atFoot, reason: 'nothing at this foot: not lifted over a bar not here');
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text('Other'), findsNothing);
    expect(bottom(tester), overBar);
    await finish(tester);
  });

  testWidgets("a place not shown in an IndexedStack keeps its floor to itself", (tester) async {
    phone(tester);
    final place = ValueNotifier<int>(1);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Column(
            children: [
              TextButton(onPressed: () => showSnack(context, 'Hello.', long: true), child: const Text('Say')),
              Expanded(
                child: ValueListenableBuilder<int>(
                  valueListenable: place,
                  builder: (context, i, _) => IndexedStack(
                    index: i,
                    children: const [SnackFloor(lift: 100, child: Text('Shelf')), Text('History')],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Say'));
    await up(tester);
    expect(bottom(tester), atFoot, reason: "History has nothing at its foot; the shelf's floor is not shown");
    place.value = 0;
    await tester.pumpAndSettle();
    expect(bottom(tester), overBar, reason: 'the shelf shown, over its bar');
    await finish(tester);
  });

  testWidgets('a long message with a button stays 8 s, a short one with a button 4, then each goes by itself',
      (tester) async {
    phone(tester);
    var tapped = 0;
    late BuildContext at;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (context) {
        at = context;
        return const SizedBox.expand();
      })),
    ));
    showSnack(at, 'Most pages are pictures. OCR can read the rest.', long: true, actionLabel: 'See', onAction: () => tapped++);
    await up(tester);
    await tester.pump(const Duration(seconds: 7));
    expect(find.text('See'), findsOneWidget, reason: 'still up at 7 s');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing, reason: 'gone after 8 s');

    showSnack(at, 'Bookmarked.', actionLabel: 'Undo', onAction: () => tapped++);
    await up(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Undo'), findsOneWidget, reason: 'still up at 3 s');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(tapped, 1);
    expect(find.byType(SnackBar), findsNothing, reason: 'its button closes it');

    showSnack(at, 'Bookmarked.', actionLabel: 'Undo', onAction: () => tapped++);
    await up(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Undo'), findsOneWidget, reason: 'still up at 3 s');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing, reason: 'gone after 4 s, untouched');
    expect(tapped, 1);
    await finish(tester);
  });

  testWidgets('a message queued waits for the one up, instead of taking its place', (tester) async {
    phone(tester);
    late BuildContext at;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (context) {
        at = context;
        return const SizedBox.expand();
      })),
    ));
    showSnack(at, 'Chapter 3 is queued.');
    showSnack(at, 'Battery saving can stop this with the screen off.', queue: true);
    await up(tester);
    expect(find.text('Chapter 3 is queued.'), findsOneWidget);
    expect(find.text('Battery saving can stop this with the screen off.'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Chapter 3 is queued.'), findsNothing);
    expect(find.text('Battery saving can stop this with the screen off.'), findsOneWidget);
    await finish(tester);
  });
}
