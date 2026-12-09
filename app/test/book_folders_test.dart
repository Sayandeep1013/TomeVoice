// Books appear by themselves (book_folders.dart): which files a watched
// folder offers, what counts as new there (never a book added or left out
// before, so one removed from the library stays removed), and how often
// coming back to the app looks again.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/book_folders.dart';
import 'package:tomevoice_spike/folders.dart' show PickedFolder;

void main() {
  final now = DateTime(2026, 12, 10, 12);
  final long = now.subtract(const Duration(hours: 2)).millisecondsSinceEpoch;

  FolderBook file(String id, {String? name, int size = 400000, int? modified}) =>
      FolderBook(id: id, name: name ?? '$id.epub', path: name ?? '$id.epub', size: size, modified: modified ?? long);

  group('the files a folder offers', () {
    test('books and comics in every format the app opens, and M4B audiobooks', () {
      for (final name in [
        'A.epub', 'B.PDF', 'C.djvu', 'D.docx', 'E.doc', 'F.mobi', 'G.azw3', 'H.fb2', 'I.cbz', 'J.cbr', //
        'K.cbt', 'L.cb7', 'M.odt', 'N.rtf', 'O.m4b', 'P.azw', 'Q.prc', 'R.djv',
      ]) {
        expect(isFolderBook(name), isTrue, reason: name);
      }
    });

    test('not music, pictures, archives, pages or what is half downloaded', () {
      for (final name in [
        'song.mp3', 'note.m4a', 'photo.jpg', 'stuff.zip', 'page.html', 'readme.md', 'app.apk', //
        'book.epub.part', 'book.crdownload', 'noext', '.hidden.epub',
      ]) {
        expect(isFolderBook(name), isFalse, reason: name);
      }
    });

    test('a text file only when it is long enough to be a book', () {
      expect(isFolderBook('log.txt', size: 2000), isFalse);
      expect(isFolderBook('novel.txt', size: 300000), isTrue);
      // Size not told: offered, the reader can untick it.
      expect(isFolderBook('novel.txt'), isTrue);
    });
  });

  group('what is new in a folder', () {
    test('a file never seen is new', () {
      expect(newFiles([file('a'), file('b')], const {}, now: now).map((f) => f.id), ['a', 'b']);
    });

    test('one added before is not, even when its book has been removed from the library', () {
      final seen = {'a': Seen.of(file('a'), SeenAs.added)};
      expect(newFiles([file('a')], seen, now: now), isEmpty);
    });

    test('one added and changed since is not brought in again', () {
      final seen = {'a': Seen.of(file('a'), SeenAs.added)};
      expect(newFiles([file('a', size: 500000)], seen, now: now), isEmpty);
    });

    test('one left unticked is never offered again', () {
      final seen = {'a': Seen.of(file('a'), SeenAs.skipped)};
      expect(newFiles([file('a', size: 1)], seen, now: now), isEmpty);
    });

    test('one that failed is tried again only once it has changed', () {
      final seen = {'a': Seen.of(file('a'), SeenAs.failed)};
      expect(newFiles([file('a')], seen, now: now), isEmpty);
      expect(newFiles([file('a', size: 999999)], seen, now: now).single.id, 'a');
      final later = now.subtract(const Duration(minutes: 30)).millisecondsSinceEpoch;
      expect(newFiles([file('a', modified: later)], seen, now: now).single.id, 'a');
    });

    test('a file still arriving waits, and is not noted, so a later look sees it', () {
      final justNow = now.subtract(const Duration(seconds: 10)).millisecondsSinceEpoch;
      expect(newFiles([file('a', modified: justNow)], const {}, now: now), isEmpty);
      expect(newFiles([file('a', size: 0)], const {}, now: now), isEmpty);
      expect(newFiles([file('a', modified: justNow)], const {}, now: now.add(const Duration(minutes: 2))), hasLength(1));
      // When the folder does not say when it changed, it is not held back.
      expect(newFiles([file('a', modified: 0)], const {}, now: now), hasLength(1));
    });

    test('one seen in another watched folder (a folder inside it) is not new here', () {
      expect(newFiles([file('a'), file('b')], const {}, now: now, elsewhere: {'a'}).map((f) => f.id), ['b']);
    });

    test('files of kinds a folder does not offer are never new', () {
      expect(newFiles([file('a', name: 'song.mp3'), file('b', name: 'b.cbz')], const {}, now: now).map((f) => f.id),
          ['b']);
    });

    test('what was seen of files no longer in the folder is let go', () {
      final seen = {
        'a': Seen.of(file('a'), SeenAs.added),
        'gone': Seen.of(file('gone'), SeenAs.skipped),
      };
      expect(seenStillThere(seen, [file('a'), file('new')]).keys, ['a']);
    });
  });

  group('looking again', () {
    test('at once the first time, then at most every ten minutes', () {
      expect(folderCheckDue(null, now), isTrue);
      expect(folderCheckDue(now.subtract(const Duration(minutes: 3)), now), isFalse);
      expect(folderCheckDue(now.subtract(const Duration(minutes: 9, seconds: 59)), now), isFalse);
      expect(folderCheckDue(now.subtract(folderCheckEvery), now), isTrue);
      expect(folderCheckDue(now.subtract(const Duration(hours: 5)), now), isTrue);
    });

    test('a clock put back does not stop the looking', () {
      expect(folderCheckDue(now.add(const Duration(hours: 1)), now), isTrue);
    });
  });

  test('the message says how many, and from where', () {
    expect(arrivalsText(1, ['Download']), 'A new book from Download');
    expect(arrivalsText(2, ['Download']), '2 new books from Download');
    expect(arrivalsText(3, ['Books', 'Download', 'Books']), '3 new books from Books and Download');
    expect(arrivalsText(4, ['A', 'B', 'C']), '4 new books from A, B and C');
  });

  test('the folders and what was seen in them are kept, and come back as they were', () {
    final state = BookFolderState(
      folders: [
        const WatchedFolder(PickedFolder('content://tree/primary%3ABooks', 'Books')),
        const WatchedFolder(PickedFolder('content://tree/primary%3ADocuments', 'Documents'), lostTold: true),
      ],
      seen: {
        'content://tree/primary%3ABooks': {
          'primary:Books/a.epub': const Seen(SeenAs.added, size: 10, modified: 20),
          'primary:Books/b.pdf': const Seen(SeenAs.failed, size: 30, modified: 40),
        },
        // A folder no longer watched: not kept.
        'content://tree/primary%3AOld': {'x': const Seen(SeenAs.skipped)},
      },
    );
    final back = BookFolderState.fromJson(jsonDecode(jsonEncode(state.toJson())));
    expect(back.folders.map((f) => f.name), ['Books', 'Documents']);
    expect(back.folders.map((f) => f.lostTold), [false, true]);
    expect(back.seen.keys, ['content://tree/primary%3ABooks']);
    final a = back.seen['content://tree/primary%3ABooks']!['primary:Books/a.epub']!;
    expect((a.kind, a.size, a.modified), (SeenAs.added, 10, 20));
    expect(back.seen['content://tree/primary%3ABooks']!['primary:Books/b.pdf']!.kind, SeenAs.failed);
    expect(back.seenElsewhere('content://tree/primary%3ADocuments'), {'primary:Books/a.epub', 'primary:Books/b.pdf'});
  });

  test('a damaged file reads as no folders, not as a failure', () {
    expect(BookFolderState.fromJson('nonsense').folders, isEmpty);
    expect(BookFolderState.fromJson({'folders': [42, {'uri': ''}], 'seen': 7}).folders, isEmpty);
    expect(
      BookFolderState.fromJson({
        'folders': [
          {'uri': 'content://x', 'name': 'X'},
        ],
        'seen': {
          'content://x': {'a': {'as': 'nonsense'}, 'b': {'as': 'added'}},
        },
      }).seen['content://x']!.keys,
      ['b'],
    );
  });
}
