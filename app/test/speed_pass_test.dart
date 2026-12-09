// Quicker to answer: the shelf shows before what is attached beside it,
// and what reads that waits for it; the book being read laid out ahead; a
// screen coming in under the ground laid over it rather than faded itself;
// the reader's text edges drawn as strips over plain paper; and a scene's
// life resting on an untouched screen, carrying on from where it stopped.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ShaderMaskLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/scene.dart';
import 'package:tomevoice_spike/speech_service.dart';
import 'package:tomevoice_spike/ui.dart';

void main() {
  group('what is attached beside the shelf', () {
    late Directory dir;
    late LibraryStore store;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('tv_speed');
      store = LibraryStore(dir);
      MarkStore.instance.reset();
      ListeningPrefs.reset();
    });

    tearDown(() {
      MarkStore.instance.reset();
      ListeningPrefs.reset();
      dir.deleteSync(recursive: true);
    });

    PickedFile file(String name, String text) {
      final f = File('${dir.path}/incoming/${DateTime.now().microsecondsSinceEpoch}/$name')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
      return PickedFile(path: f.path, name: name);
    }

    const book = '# Chapter 1\n\nThe sea was calm that morning.\n\n# Chapter 2\n\nIt came closer with every hour.';

    test('a store made on its own has nothing to wait for', () async {
      expect(store.isAttached, isTrue);
      await store.attached;
    });

    test('is waited for while it is attached, and not after', () async {
      final done = Completer<void>();
      store.attaching(done.future);
      expect(store.isAttached, isFalse);
      var through = false;
      unawaited(store.attached.then((_) => through = true));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(through, isFalse, reason: 'a page waits for what it reads');
      done.complete();
      await store.attached;
      expect(through, isTrue);
      expect(store.isAttached, isTrue);
    });

    test('that failed to attach does not hold a page up for ever', () async {
      final done = Completer<void>();
      store.attaching(done.future);
      done.completeError(StateError('no cookies'));
      await store.attached;
      expect(store.isAttached, isTrue);
    });

    test('a book is not removed before the marks are attached', () async {
      final e = await store.importFile(file('sea.md', book));
      final done = Completer<void>();
      store.attaching(done.future);
      var removed = false;
      final removing = store.remove(e.id).then((_) => removed = true);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(removed, isFalse, reason: 'its marks would be left behind');
      expect(Directory(store.bookDir(e.id)).existsSync(), isTrue);
      done.complete();
      await removing;
      expect(removed, isTrue);
      expect((await store.list(all: true)).map((e) => e.id), isNot(contains(e.id)));
    });

    test('the book being read is laid out ahead and kept for its opening', () async {
      final e = await store.importFile(file('sea.md', book));
      await store.layOutAhead(e.id);
      expect(store.keepsLayoutOf(e.id), isTrue, reason: 'kept as an opening keeps it');
      final layout = await store.loadLayout(e.id);
      expect(layout.units.map((u) => u.text), contains('The sea was calm that morning.'));
    });

    test('opened while it is laid out ahead, the opening waits for it', () async {
      final e = await store.importFile(file('sea.md', book));
      final ahead = store.layOutAhead(e.id);
      final opened = await store.loadLayout(e.id);
      await ahead;
      expect(opened.units, isNotEmpty);
      expect(store.keepsLayoutOf(e.id), isTrue);
    });
  });

  group('a screen coming in', () {
    testWidgets('over the ground has the ground laid over it, not itself faded', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: FadeIn(overGround: true, child: Text('The shelf'))));
      // Its clock starts on the frame after.
      await tester.pump();
      expect(find.descendant(of: find.byType(FadeIn), matching: find.byType(FadeTransition)), findsNothing);
      final cover = tester.renderObject<RenderGroundCover>(find.byType(GroundCover));
      expect(cover.coverDrawn, closeTo(1, 0.001), reason: 'the ground all over it at first');
      await tester.pump(const Duration(milliseconds: 100));
      expect(cover.coverDrawn, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(cover.coverDrawn, 0, reason: 'nothing laid over it once it has come in');
      expect(find.text('The shelf'), findsOneWidget);
    });

    testWidgets('quickly, when told how long to take', (tester) async {
      await tester.pumpWidget(
          const MaterialApp(home: FadeIn(overGround: true, duration: Duration(milliseconds: 150), child: Text('A book'))));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      expect(tester.renderObject<RenderGroundCover>(find.byType(GroundCover)).coverDrawn, 0);
    });

    testWidgets('not to arrive is shown as it is', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: FadeIn(overGround: true, arrive: false, child: Text('A book'))));
      expect(tester.renderObject<RenderGroundCover>(find.byType(GroundCover)).coverDrawn, 0);
    });
  });

  group("a book's text fading at its edges", () {
    const paper = BoxDecoration(color: Color(0xFFF4EEE2));

    Widget page(EdgeGround? ground) => MaterialApp(
          home: DecoratedBox(
            decoration: paper,
            child: EdgeFade(
              top: 60,
              foot: 90,
              t: 1,
              ground: ground,
              child: ListView(children: [for (var i = 0; i < 60; i++) Text('Line $i')]),
            ),
          ),
        );

    testWidgets('over plain paper is two strips over the text, with no mask', (tester) async {
      await tester.pumpWidget(page(const EdgeGround(paper: paper, vignette: Color(0x38734A1A))));
      final box = tester.renderObject<RenderEdgeFade>(find.byType(EdgeFade));
      expect(box.masked, isFalse);
      expect(tester.layers.whereType<ShaderMaskLayer>(), isEmpty, reason: 'the text drawn offscreen');
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pump();
      expect(tester.layers.whereType<ShaderMaskLayer>(), isEmpty);
    });

    testWidgets('over what cannot be drawn again (a glow, a scene) is masked, the text kept as it was',
        (tester) async {
      await tester.pumpWidget(page(const EdgeGround(paper: paper)));
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pump();
      // The first line on screen after the scroll, and where it is.
      final line = tester.widget<Text>(find.textContaining('Line ').first).data!;
      expect(line, isNot('Line 0'), reason: 'scrolled');
      final shown = tester.getTopLeft(find.text(line));
      await tester.pumpWidget(page(null));
      final box = tester.renderObject<RenderEdgeFade>(find.byType(EdgeFade));
      expect(box.masked, isTrue);
      expect(tester.layers.whereType<ShaderMaskLayer>(), hasLength(1));
      expect(tester.getTopLeft(find.text(line)), shown, reason: 'the list was built afresh');
    });
  });

  group("a scene's life", () {
    testWidgets('rests once nothing has touched the screen for 30 s, and wakes at a touch', (tester) async {
      var now = DateTime(2026, 12, 10);
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox.expand())));
      final rest = SceneRest(now: () => now)..start();
      addTearDown(() => sceneResting.value = false);
      // A second at a time, the clock it reads kept with the test's.
      Future<void> wait(int seconds) async {
        for (var i = 0; i < seconds; i++) {
          now = now.add(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
        }
      }

      await wait(20);
      // A touch at 20 s: it rests 30 s after that, not after the start.
      await tester.tapAt(const Offset(100, 100));
      await wait(15);
      expect(sceneResting.value, isFalse);
      await wait(14);
      expect(sceneResting.value, isFalse, reason: '29 s since the touch');
      await wait(2);
      expect(sceneResting.value, isTrue);

      await tester.tapAt(const Offset(100, 100));
      expect(sceneResting.value, isFalse, reason: 'a touch wakes it');
      await wait(31);
      expect(sceneResting.value, isTrue, reason: 'and it rests again after the next quiet 30 s');
      rest.stop();
    });

    testWidgets('carries on from where its clock stopped when it wakes', (tester) async {
      final moved = sceneLifeMoves;
      sceneLifeMoves = true;
      addTearDown(() => sceneLifeMoves = moved);
      await tester.pumpWidget(const MaterialApp(home: SceneLife(Scene.forest)));
      double time() => (tester
              .widget<CustomPaint>(find.descendant(of: find.byType(SceneLife), matching: find.byType(CustomPaint)))
              .painter! as LifePainter)
          .time
          .value;
      Future<void> run(Duration real) async {
        await tester.runAsync(() => Future<void>.delayed(real));
        await tester.pump(const Duration(milliseconds: 30));
        await tester.pump();
      }

      await run(const Duration(milliseconds: 200));
      expect(time(), greaterThan(0), reason: 'it moves');
      sceneResting.value = true;
      await tester.pump();
      final stopped = time();
      await run(const Duration(seconds: 1));
      await run(const Duration(milliseconds: 100));
      expect(time(), stopped, reason: 'still while it rests');

      sceneResting.value = false;
      await run(const Duration(milliseconds: 100));
      await run(const Duration(milliseconds: 100));
      expect(time(), greaterThan(stopped), reason: 'it moves again');
      expect(time() - stopped, lessThan(0.9), reason: 'from where it stopped: the second it rested is not skipped');

      await tester.pumpWidget(const SizedBox());
      SceneRest.stopForTests();
    });
  });
}
