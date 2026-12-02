import 'dart:convert';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'comic_fixture.dart';

ComicLine _line(String t, int l, int top, int r, int b, {double c = 90}) =>
    ComicLine(t, left: l, top: top, right: r, bottom: b, confidence: c);

void main() {
  group('the archive, by its first bytes', () {
    test('zip, tar, RAR 4 and 5, 7-Zip', () {
      expect(comicContainerOf(cbz(comicFiles())), ComicContainer.zip);
      expect(comicContainerOf(cbt(comicFiles())), ComicContainer.tar);
      final rar4 = Uint8List.fromList([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00, ...List.filled(600, 0)]);
      final rar5 = Uint8List.fromList([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x01, 0x00, ...List.filled(600, 0)]);
      final sevenZip = Uint8List.fromList([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C, ...List.filled(600, 0)]);
      expect(comicContainerOf(rar4), ComicContainer.rar);
      expect(comicContainerOf(rar5), ComicContainer.rar);
      expect(comicContainerOf(sevenZip), ComicContainer.sevenZip);
      expect(comicContainerOf(Uint8List.fromList(utf8.encode('Hello there' * 100))), isNull);
      expect(comicContainerOf(tinyPng()), isNull);
    });

    test('a comic is a comic whatever it is called, and an EPUB stays an EPUB', () {
      final zip = cbz(comicFiles());
      for (final name in ['x.cbz', 'x.cbr', 'x.zip', 'x', 'x.txt']) {
        expect(detectFormat(zip, filename: name), SourceKind.comic, reason: name);
      }
      expect(detectFormat(cbt(comicFiles()), filename: 'x.cbt'), SourceKind.comic);
      expect(detectFormat(cbt(comicFiles()), filename: 'x.tar'), SourceKind.comic);
      final rar = Uint8List.fromList([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00, ...List.filled(600, 0)]);
      expect(detectFormat(rar, filename: 'x.cbz'), SourceKind.comic);
      // A zip of mostly other files is not a comic, unless it is called one.
      final docs = cbz({'a.txt': [1], 'b.txt': [2], 'c.txt': [3], 'p.png': tinyPng()});
      expect(detectFormat(docs, filename: 'notes.zip'), isNot(SourceKind.comic));
      expect(detectFormat(docs, filename: 'notes.cbz'), SourceKind.comic);
    });
  });

  group('pages', () {
    for (final kind in ['CBZ', 'stored CBZ', 'CBT']) {
      test('$kind: pictures in natural order, litter left out, each read whole', () {
        final files = comicFiles(pages: 12);
        final bytes = switch (kind) {
          'CBZ' => cbz(files),
          'stored CBZ' => cbz(files, stored: true),
          _ => cbt(files),
        };
        final src = ComicMemory(bytes);
        final index = indexComic(src);
        expect(index.pages.map((p) => p.name), [for (var i = 1; i <= 12; i++) 'Chapter 1/page $i.png']);
        for (final p in index.pages) {
          expect(readComicEntry(src, p), files[p.name], reason: p.name);
        }
        final third = index.pages[2];
        expect(comicPageSize(src, third), (width: 5, height: 6));
      });
    }

    test('natural order', () {
      final names = ['p10.jpg', 'p2.jpg', 'P1.jpg', 'p02b.jpg', 'a/p1.jpg', 'b/p1.jpg', 'a/p10.jpg', 'a/p9.jpg'];
      names.sort(naturalCompare);
      expect(names, ['a/p1.jpg', 'a/p9.jpg', 'a/p10.jpg', 'b/p1.jpg', 'P1.jpg', 'p2.jpg', 'p02b.jpg', 'p10.jpg']);
    });

    test('which names are pages', () {
      expect(isComicPageName('001.jpg'), isTrue);
      expect(isComicPageName('ch/001.WEBP'), isTrue);
      expect(isComicPageName('x.avif'), isTrue);
      expect(isComicPageName('__MACOSX/001.jpg'), isFalse);
      expect(isComicPageName('._001.jpg'), isFalse);
      expect(isComicPageName('.thumbs/001.jpg'), isFalse);
      expect(isComicPageName('ComicInfo.xml'), isFalse);
      expect(isComicPageName('folder/'), isFalse);
    });

    test('an archive with no pictures says so', () {
      expect(() => indexComic(ComicMemory(cbz({'a.txt': [1, 2]}))), throwsA(isA<ParseException>()));
    });

    test('RAR is left to the phone to unpack', () {
      final rar = Uint8List.fromList([0x52, 0x61, 0x72, 0x21, 0x1A, 0x07, 0x00, ...List.filled(600, 0)]);
      expect(() => indexComic(ComicMemory(rar)), throwsA(isA<UnsupportedDocumentException>()));
      expect(() => ingestBytes(rar, filename: 'x.cbr'), throwsA(isA<UnsupportedDocumentException>()));
    });

    test('long strips are told from pages', () {
      expect(looksLikeStrip([(width: 800, height: 1200), (width: 800, height: 1250)]), isFalse);
      expect(looksLikeStrip([(width: 800, height: 6000), (width: 800, height: 9000), (width: 800, height: 1000)]), isTrue);
      expect(looksLikeStrip([null]), isFalse);
    });
  });

  group('ComicInfo.xml', () {
    test('names the book, its series and number, and its direction', () {
      final info = parseComicInfo(comicInfoXml(manga: 'YesAndRightToLeft'))!;
      expect(info.displayTitle, 'Saga #12: The Will');
      expect(info.series, 'Saga');
      expect(info.seriesIndex, 12);
      expect(info.writers, ['Brian K. Vaughan']);
      expect(info.artists, ['Fiona Staples']);
      expect(info.language, 'en');
      expect(info.rightToLeft, isTrue);
      expect(ComicInfo.fromJson(info.toJson()).rightToLeft, isTrue);
      expect(parseComicInfo(comicInfoXml(manga: 'Yes'))!.rightToLeft, isFalse);
      expect(parseComicInfo(comicInfoXml(title: null))!.displayTitle, 'Saga #12');
      expect(parseComicInfo(comicInfoXml(series: null, number: null))!.displayTitle, 'The Will');
      expect(parseComicInfo('<html/>'), isNull);
      expect(parseComicInfo('not xml <'), isNull);
    });

    test('a comic imports as its pages, named by its ComicInfo', () {
      final bytes = cbz(comicFiles(info: comicInfoXml(), pages: 4));
      final book = ingestBytes(bytes, filename: 'saga-012.cbz');
      expect(book.source, SourceKind.comic);
      expect(book.metadata.title, 'Saga #12: The Will');
      expect(book.metadata.authors, ['Brian K. Vaughan']);
      expect(book.metadata.series, 'Saga');
      expect(book.metadata.seriesIndex, 12);
      expect(book.metadata.cover, 'comic-cover.png');
      expect(book.wordCount, 0);
      expect(isComicPagesBook(book), isTrue);
      expect(book.sections.single.blocks.map((b) => b.text), ['Page 1', 'Page 2', 'Page 3', 'Page 4']);
      expect(comicPageOf(book, comicCursorAt(2)), 2);
      // A book's JSON keeps its kind.
      expect(Book.fromJson(book.toJson()).source, SourceKind.comic);
    });

    test('without ComicInfo, the file names it', () {
      final book = ingestBytes(cbt(comicFiles()), filename: 'Little_Nemo.cbt');
      expect(book.metadata.title, 'Little Nemo');
      expect(book.sections.single.blocks, hasLength(3));
    });
  });

  group('reading aloud', () {
    test('lines close together are one balloon, read in rows, left to right', () {
      final lines = [
        // Right balloon, top row.
        _line('SO WE MEET', 600, 100, 800, 130),
        _line('AGAIN.', 640, 140, 760, 170),
        // Left balloon, top row, a little lower.
        _line('WHO ARE', 100, 120, 260, 150),
        _line('YOU?', 130, 160, 230, 190),
        // A caption at the bottom.
        _line('Meanwhile, at the docks...', 100, 900, 700, 930),
        // Noise in the drawing.
        _line('~:;', 300, 500, 340, 520),
        _line('KRAKA', 400, 600, 500, 640, c: 20),
      ];
      final ltr = comicBalloons(lines);
      expect(ltr.map((b) => b.text), ['Who are you?', 'So we meet again.', 'Meanwhile, at the docks...']);
      expect(ltr.first.left, 100);
      expect(ltr.first.bottom, 190);
      final rtl = comicBalloons(lines, rightToLeft: true);
      expect(rtl.map((b) => b.text), ['So we meet again.', 'Who are you?', 'Meanwhile, at the docks...']);
    });

    test('capitals made into sentences, broken words mended', () {
      expect(comicSpeech(['I THINK I\'M', 'LOST. WHERE IS', 'THE WON-', 'DERFUL CITY?']),
          "I think I'm lost. Where is the wonderful city?");
      expect(comicSpeech(['Already in', 'mixed Case.']), 'Already in mixed Case.');
      expect(comicSpeech(['|||']), '');
    });

    test('balloons survive their JSON', () {
      const b = ComicBalloon('Hi.', left: 1, top: 2, right: 3, bottom: 4);
      final back = ComicBalloon.fromJson(jsonDecode(jsonEncode(b.toJson())))!;
      expect((back.text, back.left, back.top, back.right, back.bottom), ('Hi.', 1, 2, 3, 4));
      final line = ComicLine.fromJson({'t': 'HEY', 'l': 1, 'tp': 2, 'r': 30, 'b': 12, 'c': 88.5})!;
      expect((line.text, line.width, line.height, line.confidence), ('HEY', 29, 10, 88.5));
    });
  });
}
