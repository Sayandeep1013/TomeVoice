// A restore under way holds the library (LibraryStore.hold, RestoreGate):
// what the reader asks for is refused with a plain reason, never let go as
// if it were done, and what the app does by itself lets go without a word.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ReadingCursor, TextChapters;
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/safe_file.dart';
import 'package:tomevoice_spike/sources/models.dart';
import 'package:tomevoice_spike/speech_service.dart' show PickedFile;

void main() {
  late Directory tmp;
  late LibraryStore store;
  late LibraryEntry book;
  late LibraryEntry novel;

  const plugin = PluginInfo(id: 'site', name: 'Site', site: 'https://site.test/', lang: 'English', version: '1', url: '');
  final chapters = [for (var i = 1; i <= 3; i++) ChapterItem(name: 'Chapter $i', path: 'ch/$i')];

  PickedFile picked(String name, String text) {
    final f = File('${tmp.path}/incoming/$name/$name')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    return PickedFile(path: f.path, name: name);
  }

  String story(String words) => 'Chapter 1\n\n${'$words. ' * 40}\n\nChapter 2\n\n${'And $words again. ' * 40}';

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('tv_restore_hold');
    store = LibraryStore(tmp);
    book = await store.importFile(picked('book.txt', story('A book read before the restore')));
    novel = await store.addWebNovel(plugin, SourceNovel(path: 'n', name: 'A novel', chapters: chapters));
  });

  tearDown(() {
    store.hold();
    RestoreGate.open();
    tmp.deleteSync(recursive: true);
  });

  File index() => File('${tmp.path}/library.json');

  const said = 'A restore is running. Try again when it finishes.';
  final refused = throwsA(isA<RestoreInProgress>().having((e) => '$e', 'what it says', said));

  test('what the reader asks for is refused, saying why, and nothing changes', () async {
    final before = index().readAsBytesSync();
    final shelf = (await store.index()).categories.last.id;
    store.hold();

    await expectLater(store.moveBooks({book.id}, shelf), refused);
    await expectLater(store.setTags(book.id, ['Fantasy']), refused);
    await expectLater(store.tagBooks({book.id}, 'Fantasy'), refused);
    await expectLater(store.renameTag('Fantasy', 'Magic'), refused);
    await expectLater(store.setSeries(book.id, 'A series', 1), refused);
    await expectLater(store.saveCategories((await store.index()).categories.reversed.toList()), refused);
    await expectLater(store.addCategory('New shelf'), refused);
    await expectLater(store.forgetOpened(book.id), refused);
    await expectLater(store.setCover(book.id, CoverMode.plain), refused);
    await expectLater(store.setTextChapters(book.id, const TextChapters.words(50)), refused);
    await expectLater(store.importFile(picked('other.txt', story('Another book entirely'))), refused);
    expect(Directory('${tmp.path}/incoming/other.txt').existsSync(), isFalse, reason: "the picker's copy goes");
    await expectLater(
        store.importMade(id: '0123456789abcdef', name: 'Shared.txt', bytes: Uint8List.fromList('Words shared.'.codeUnits)),
        refused);
    await expectLater(store.addWebNovel(plugin, SourceNovel(path: 'm', name: 'Another', chapters: chapters)), refused);
    final novelFile = File('${store.bookDir(novel.id)}/novel.json').readAsBytesSync();
    await expectLater(store.saveWebChapters(novel.id, chapters.take(2).toList()), refused);
    await expectLater(store.offerWebChapters(novel.id, [...chapters, const ChapterItem(name: 'Chapter 4', path: 'ch/4')]), refused);
    expect(File('${store.bookDir(novel.id)}/novel.json').readAsBytesSync(), novelFile, reason: 'its list is as it was');
    await expectLater(store.swapWebNovel(novel.id, novel), refused);
    await expectLater(store.replaceBook(book, book, ReadingCursor.zero), refused);
    await expectLater(store.addOcrBook('${tmp.path}/ocr/${book.id}'), refused);
    await expectLater(store.remove(book.id), refused);

    expect(index().readAsBytesSync(), before, reason: 'library.json is as it was');
    expect(Directory(store.bookDir(book.id)).existsSync(), isTrue, reason: 'a refused remove deletes nothing');
    expect(Directory(store.bookDir(novel.id)).existsSync(), isTrue);
  });

  test('the restore gate alone refuses them too', () async {
    await RestoreGate.close();
    await expectLater(store.moveBooks({book.id}, (await store.index()).categories.last.id), refused);
    await expectLater(store.remove(book.id), refused);
    expect(Directory(store.bookDir(book.id)).existsSync(), isTrue);
  });

  test('what the app does by itself lets go quietly, writing nothing', () async {
    final before = index().readAsBytesSync();
    store.hold();

    // Opening a book (the background reading, the AI) still opens it; what
    // it learned on the way is not written.
    final layout = await store.loadLayout(book.id);
    expect(layout.isEmpty, isFalse);
    await store.saveCursor(book.id, const ReadingCursor(sectionIndex: 1), 0.5);
    await store.settlePlaces();
    await store.noteChapterCounts({novel.id: 9});

    expect(index().readAsBytesSync(), before, reason: 'library.json is as it was');
  });

  test('a place waiting to be written lets go quietly once the gate shuts', () async {
    store.placeWindow = const Duration(minutes: 1);
    // The first is written at once; the next waits for the window's end.
    await store.saveCursor(book.id, const ReadingCursor(sectionIndex: 1), 0.25);
    await store.saveCursor(book.id, const ReadingCursor(sectionIndex: 2), 0.5);
    final before = index().readAsBytesSync();
    await RestoreGate.close();
    await store.settlePlaces();
    expect(index().readAsBytesSync(), before, reason: 'not written into the library being restored');
  });
}
