// Saved: a book's heading goes with its last row, folding as it folds,
// never before it; and comes back with it on Undo.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ReadingCursor;
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/saved_screen.dart';
import 'package:tomevoice_spike/speech_service.dart';

void main() {
  late Directory tmp;
  late LibraryStore store;

  setUp(() {
    MarkStore.instance.reset();
    tmp = Directory.systemTemp.createTempSync('tv_saved');
    store = LibraryStore(tmp);
  });

  tearDown(() {
    MarkStore.instance.reset();
    tmp.deleteSync(recursive: true);
  });

  Future<void> pumpSaved(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.runAsync(() => store.index());
    await tester.pumpWidget(MaterialApp(home: SavedScreen(store: store)));
    await tester.pumpAndSettle();
  }

  /// How open the fold round [text] is: 1 open, 0 shut.
  double fold(WidgetTester tester, String text) =>
      tester.widget<Align>(find.ancestor(of: find.text(text), matching: find.byType(Align)).first).heightFactor ?? 1;

  Future<void> quote(String book, String title, String text) => MarkStore.instance
      .add(bookId: book, bookTitle: title, kind: MarkKind.quote, at: ReadingCursor.zero, text: text);

  testWidgets("a book's heading folds away with its last quote, not before it", (tester) async {
    await quote('a', 'Persuasion', 'There could have been no two hearts so open.');
    await quote('b', 'Emma', 'One half of the world cannot understand the pleasures of the other.');
    await pumpSaved(tester);
    expect(find.text('Persuasion'), findsOneWidget);

    // Emma's only quote, removed with its button.
    final row = find.ancestor(of: find.textContaining('One half of the world'), matching: find.byType(Dismissible));
    await tester.tap(find.descendant(of: row, matching: find.byTooltip('Remove')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    // Half way: the row and its heading are folding together.
    final heading = fold(tester, 'Emma');
    final last = fold(tester, 'One half of the world cannot understand the pleasures of the other.');
    expect(heading, inExclusiveRange(0, 1));
    expect(heading, closeTo(last, 0.01));
    expect(fold(tester, 'Persuasion'), 1, reason: 'another book keeps its heading');

    await tester.pumpAndSettle();
    expect(find.text('Emma'), findsNothing);
    expect(MarkStore.instance.forBook('b'), isEmpty);

    // Undo: back it comes, heading and all.
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Emma'), findsOneWidget);
    expect(fold(tester, 'Emma'), 1);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a heading stays while its book has another quote', (tester) async {
    await quote('a', 'Persuasion', 'There could have been no two hearts so open.');
    await quote('a', 'Persuasion', 'She had been forced into prudence in her youth.');
    await pumpSaved(tester);
    final row = find.ancestor(of: find.textContaining('forced into prudence'), matching: find.byType(Dismissible));
    await tester.tap(find.descendant(of: row, matching: find.byTooltip('Remove')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(fold(tester, 'Persuasion'), 1);
    await tester.pumpAndSettle();
    expect(find.text('Persuasion'), findsOneWidget);
    expect(find.textContaining('forced into prudence'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('quotes of books no longer in the library are cleared together; Undo brings them back',
      (tester) async {
    late String kept;
    await tester.runAsync(() async {
      final f = File('${tmp.path}/incoming/here/here.txt')
        ..createSync(recursive: true)
        ..writeAsStringSync('A book still here. ${'It goes on and on, as books do. ' * 20}');
      kept = (await store.importFile(PickedFile(path: f.path, name: 'here.txt'))).id;
    });
    await quote(kept, 'here', 'A book still here.');
    await quote('a', 'Persuasion', 'There could have been no two hearts so open.');
    await quote('b', 'Emma', 'One half of the world cannot understand the pleasures of the other.');
    await pumpSaved(tester);
    expect(find.text('2 quotes are from books no longer in your library'), findsOneWidget);
    expect(find.text('NO LONGER IN YOUR LIBRARY'), findsNWidgets(2), reason: 'under each of their headings');

    await tester.tap(find.widgetWithText(TextButton, 'Clear'));
    await tester.pumpAndSettle();
    expect(find.text('Clear 2 quotes?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Clear').last);
    await tester.pumpAndSettle();
    expect([for (final m in MarkStore.instance.all) m.bookId], [kept], reason: 'the book still here keeps its own');
    expect(find.textContaining('no longer in your library'), findsNothing);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(MarkStore.instance.all, hasLength(3));
    expect(find.text('2 quotes are from books no longer in your library'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('swiped away, the last quote takes its heading as it shrinks', (tester) async {
    await quote('b', 'Emma', 'One half of the world cannot understand the pleasures of the other.');
    await pumpSaved(tester);
    await tester.drag(find.textContaining('One half of the world'), const Offset(-600, 0));
    // Frame by frame through the swipe and the shrink after it: the heading
    // folds while the row shrinks, and is never gone while the row is there.
    var folding = false;
    for (var i = 0; i < 60; i++) {
      final heading = find.text('Emma').evaluate().isNotEmpty;
      final row = find.textContaining('One half of the world').evaluate().isNotEmpty;
      expect(row && !heading, isFalse, reason: 'the heading went before its row');
      if (!heading) break;
      final t = fold(tester, 'Emma');
      if (t > 0 && t < 1) folding = true;
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(folding, isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Emma'), findsNothing);
    expect(MarkStore.instance.forBook('b'), isEmpty);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('Export takes quotes, bookmarks or both, as Markdown or plain text, and remembers the format',
      (tester) async {
    ListeningPrefs.reset();
    addTearDown(ListeningPrefs.reset);
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await quote('a', 'Persuasion', 'There could have been no two hearts so open.');
    await MarkStore.instance.add(
      bookId: 'a',
      bookTitle: 'Persuasion',
      kind: MarkKind.bookmark,
      at: const ReadingCursor(sectionIndex: 2),
      text: 'She had been forced into prudence.',
      chapter: 'Chapter 4',
    );
    await pumpSaved(tester);

    // The marks to export are read from the library first.
    Future<void> openExport() async {
      await tester.tap(find.byTooltip('Export'));
      for (var i = 0; i < 100 && find.text('Plain text').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    // From the Quotes tab, the quotes first; both a tap away.
    await openExport();
    expect(find.text('1 QUOTE'), findsOneWidget);
    expect(find.text('Markdown'), findsOneWidget);
    await tester.tap(find.text('Both'));
    await tester.pumpAndSettle();
    expect(find.text('1 QUOTE AND 1 BOOKMARK'), findsOneWidget);
    await tester.tap(find.text('Plain text'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied, contains('“There could have been no two hearts so open.”'));
    expect(copied, contains('Bookmarks\n\nChapter 4\n\n“She had been forced into prudence.”'));
    expect(copied, isNot(contains('> ')));
    expect(ListeningPrefs.memory.exportPlain, isTrue);
    await tester.pump(const Duration(seconds: 5));

    // From the Bookmarks tab, the bookmarks; plain text, as last time.
    await tester.tap(find.textContaining('Bookmarks  '));
    await tester.pumpAndSettle();
    await openExport();
    expect(find.text('1 BOOKMARK'), findsOneWidget);
    await tester.tap(find.text('Markdown'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied, '# Persuasion\n\n## Bookmarks\n\n### Chapter 4\n\n- She had been forced into prudence.\n');
    expect(ListeningPrefs.memory.exportPlain, isFalse);
    await tester.pump(const Duration(seconds: 5));
  });
}
