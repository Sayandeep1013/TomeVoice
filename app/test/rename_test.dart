// A book renamed by the reader: the name is kept in its library entry (its
// file untouched), shown wherever the book is (the shelf, its page, the
// reader and the card, search and sort), kept when the book is made again
// from a file, and one tap from its own title again.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show SourceKind;
import 'package:tomevoice_spike/book_replace.dart';
import 'package:tomevoice_spike/book_screen.dart';
import 'package:tomevoice_spike/highlight_import.dart' show matchBook;
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/organise.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/speech_service.dart';

LibraryEntry _entry(String title, {String? ownTitle}) => LibraryEntry(
      id: '0123456789abcdef',
      title: title,
      ownTitle: ownTitle,
      authors: const ['Jane Austen'],
      source: SourceKind.epub,
      wordCount: 1000,
      sourcePath: '/x/book.epub',
      addedAt: DateTime(2026, 12, 1),
    );

void main() {
  group('a name the reader gives', () {
    test('is shown, its own title kept aside; its own title again undoes it', () {
      final book = _entry('Pride and Prejudice');
      expect(book.isRenamed, isFalse);
      final named = book.renamed('  For   book club ');
      expect(named.title, 'For book club', reason: 'spaces tidied');
      expect(named.ownTitle, 'Pride and Prejudice');
      expect(named.isRenamed, isTrue);
      // Renamed again: its own title is still the book's.
      expect(named.renamed('Austen, again').ownTitle, 'Pride and Prejudice');
      // Back: by its own title, or by nothing at all.
      for (final back in [named.renamed('Pride and Prejudice'), named.renamed(''), named.renamed('   ')]) {
        expect(back.title, 'Pride and Prejudice');
        expect(back.ownTitle, isNull);
      }
      // Nothing given to a book never renamed changes nothing.
      expect(book.renamed('').title, 'Pride and Prejudice');
    });

    test('is written with the entry and read back; an entry from before has none', () {
      final named = _entry('Pride and Prejudice').renamed('For book club');
      final json = Map<String, Object?>.from(jsonDecode(jsonEncode(named.toJson())) as Map);
      expect(json['title'], 'For book club', reason: 'what the widgets and the card read from library.json');
      expect(json['ownTitle'], 'Pride and Prejudice');
      final back = LibraryEntry.fromJson(json);
      expect((back.title, back.ownTitle), ('For book club', 'Pride and Prejudice'));
      final old = LibraryEntry.fromJson({'id': '0123456789abcdef', 'title': 'Emma', 'source': 'epub'});
      expect((old.title, old.ownTitle, old.isRenamed), ('Emma', null, false));
      expect(_entry('Emma').toJson().containsKey('ownTitle'), isFalse, reason: 'nothing written that was not there');
    });

    test('stays when the book is made again; the new making names its own title', () {
      final named = _entry('Pride and Prejudice').renamed('For book club');
      final remade = _entry('Pride and Prejudice: Annotated').organisedAs(named);
      expect((remade.title, remade.ownTitle), ('For book club', 'Pride and Prejudice: Annotated'));
      // Made again under the very name it was given: simply its own title.
      final same = _entry('For book club').namedAs(named);
      expect((same.title, same.ownTitle), ('For book club', null));
      // A book never renamed takes the new making's title, as ever.
      expect(_entry('Second edition').organisedAs(_entry('First edition')).title, 'Second edition');
    });

    test('sorts and is found by the name shown; highlights still find it by its own', () {
      final a = _entry('Zebra').renamed('Aardvark');
      final b = LibraryEntry.fromJson({..._entry('Middle').toJson(), 'id': 'fedcba9876543210'});
      expect(sortBooks([b, a], LibrarySort.title).map((e) => e.title), ['Aardvark', 'Middle']);
      expect(matchBook([a, b], 'Zebra', 'Jane Austen')?.id, a.id);
      expect(matchBook([a, b], 'Aardvark', 'Jane Austen')?.id, a.id);
    });
  });

  group('the store', () {
    late Directory dir;
    late LibraryStore store;

    setUp(() {
      LibraryStore.secretOpen.value = false;
      dir = Directory.systemTemp.createTempSync('tv_rename');
      store = LibraryStore(dir);
      MarkStore.instance.reset();
      ListeningPrefs.reset();
    });

    tearDown(() {
      store.hold();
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

    String book(String title) => [
          '# $title',
          '',
          '# Chapter 1',
          'The sea was calm that morning, and nobody on the shore had seen the ship before.',
          '',
          '# Chapter 2',
          'It came closer with every hour, and by noon the harbour master was worried.',
        ].join('\n');

    test('keeps the name, its file untouched; the reader goes by it; its own title is one step back', () async {
      final picked = file('sea.md', book('The Sea'));
      final before = File(picked.path).readAsStringSync();
      final a = await store.importFile(picked);
      final own = a.title;
      final named = await store.renameBook(a.id, 'Holiday reading');
      expect(named!.title, 'Holiday reading');
      expect(await store.renameBook('no-such-book', 'x'), isNull);

      // Kept: a store opened afresh (the next start) reads it back.
      final again = LibraryStore(dir);
      final kept = (await again.list(all: true)).single;
      expect((kept.title, kept.ownTitle), ('Holiday reading', own));
      again.hold();
      expect(File(a.sourcePath).existsSync(), isTrue);
      expect(File(a.sourcePath).readAsStringSync(), before, reason: 'the file is not changed');

      // The reader, the card and a saved audio file take the title from the layout.
      final layout = await store.loadLayout(a.id);
      expect(layout.book.metadata.title, 'Holiday reading');
      expect(identical(await store.loadLayout(a.id), layout), isTrue,
          reason: 'opened again, the same layout, as the background reading knows it by that');

      // Back to its own title.
      final back = await store.renameBook(a.id, null);
      expect((back!.title, back.ownTitle), (own, null));
      expect((await store.loadLayout(a.id)).book.metadata.title, own);
    });

    test('a layout loaded under a name follows the name: undone, its own title; renamed again, the new name',
        () async {
      final a = await store.importFile(file('sea.md', book('The Sea')));
      final own = a.title;
      final first = await store.loadLayout(a.id);
      expect(first.book.metadata.title, own);

      // Renamed, loaded, undone, loaded: its own title, and its own layout.
      final named = await store.renameBook(a.id, 'X');
      final x = await store.loadLayout(a.id);
      expect(x.book.metadata.title, 'X');
      final back = await store.renameBook(a.id, null);
      expect((await store.loadLayout(a.id)).book.metadata.title, own);
      expect(identical(await store.loadLayout(a.id), first), isTrue, reason: "the book's own layout again");

      // What a page kept, loaded while it was X (its book's page under the
      // Rename dialog), goes by the name the book has now.
      expect(store.namedLayout(x, back!).book.metadata.title, own);
      expect(identical(store.namedLayout(x, back), first), isTrue);
      expect(store.namedLayout(first, named!).book.metadata.title, 'X');

      // Renamed A, loaded, then B: B, both loaded afresh and from what was kept.
      await store.renameBook(a.id, 'A');
      final la = await store.loadLayout(a.id);
      expect(la.book.metadata.title, 'A');
      final b = await store.renameBook(a.id, 'B');
      final lb = await store.loadLayout(a.id);
      expect(lb.book.metadata.title, 'B');
      expect(store.namedLayout(la, b!).book.metadata.title, 'B');
      expect(identical(store.namedLayout(la, b), lb), isTrue, reason: 'one named layout per name');
      expect(lb.units.length, first.units.length, reason: "all else is the book's own");
    });

    test('a renamed book imported again, or its file replaced, keeps its name', () async {
      final a = await store.importFile(file('sea.md', book('The Sea')));
      await store.renameBook(a.id, 'Holiday reading');
      final again = await store.importFile(file('sea.md', book('The Sea')));
      expect(again.id, a.id);
      expect(again.title, 'Holiday reading');

      final fresh = await replaceBookFile(store, again, file('sea.md', '${book('The Sea')}\n\nThe end.'));
      expect(fresh, isNotNull);
      final shown = (await store.list(all: true)).single;
      expect(shown.id, fresh!.id);
      expect(shown.title, 'Holiday reading');
      expect(shown.ownTitle, isNotNull);
    });
  });

  testWidgets("Rename on a book's page: an empty name is refused; the book's own title is one tap back",
      (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('tv_rename_page');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may still hold a file open; the temp folder is swept.
      }
    });
    MarkStore.instance.reset();
    ListeningPrefs.reset();
    final store = LibraryStore(dir);
    late LibraryEntry book;
    await tester.runAsync(() async {
      final f = File('${dir.path}/incoming/1/tide.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('# One\n\nThe tide came in, and went out again, as it does twice a day.');
      book = await store.importFile(PickedFile(path: f.path, name: 'tide.md'));
    });
    const channel = MethodChannel('tomevoice/tts');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'outputDir' => dir.path,
        'playerPosition' || 'playerEnqueue' => 0,
        _ => null,
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(MaterialApp(home: BookScreen(store: store, entry: book)));
    Future<void> settle() async {
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    final own = book.title;
    expect(find.text(own), findsWidgets);

    await tester.tap(find.byTooltip('Book options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename…'));
    await tester.pumpAndSettle();
    final field = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    expect(tester.widget<TextField>(field).controller!.text, own, reason: 'the name it has now, to change');
    expect(find.text("Back to the book's own title"), findsNothing, reason: 'never renamed: nothing to go back to');

    TextButton rename() =>
        tester.widget<TextButton>(find.ancestor(of: find.text('Rename'), matching: find.byType(TextButton)));
    await tester.enterText(field, '   ');
    await tester.pump();
    expect(rename().onPressed, isNull, reason: 'an empty name is refused');

    await tester.enterText(field, 'Tide tables');
    await tester.pump();
    await tester.tap(find.text('Rename'));
    await settle();
    expect(find.text('Tide tables'), findsWidgets, reason: 'its page goes by the new name');
    final kept = (await tester.runAsync(() => store.list(all: true)))!.single;
    expect((kept.title, kept.ownTitle), ('Tide tables', own));

    /// Read on the page: the title the reader goes by (its top bar, the
    /// card, an audio file saved there all take it from the layout), and
    /// back to the page.
    Future<String> readerTitle() async {
      await tester.ensureVisible(find.text('Read'));
      await tester.tap(find.text('Read'));
      await settle();
      final reader = find.byType(ReaderScreen);
      expect(reader, findsOneWidget);
      final title = tester.widget<ReaderScreen>(reader).layout.book.metadata.title;
      Navigator.of(tester.element(reader)).pop();
      await settle();
      return title;
    }

    // The page opened before the rename, with the book's own title.
    expect(await readerTitle(), 'Tide tables', reason: 'the reader goes by the name, not the one the page opened with');

    await tester.tap(find.byTooltip('Book options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename…'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Its own title is “$own”'), findsOneWidget);
    await tester.tap(find.text("Back to the book's own title"));
    await settle();
    final back = (await tester.runAsync(() => store.list(all: true)))!.single;
    expect((back.title, back.ownTitle), (own, null));
    // The page's layout was the named one: undone, the reader is back to the
    // book's own title (it kept the name until the app was started again).
    expect(await readerTitle(), own);

    store.hold();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
  });
}
