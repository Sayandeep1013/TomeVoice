// Pictures of pages made one book (which files are pictures, the order of
// their pages, the name it starts with), and what the paste sheet makes of
// words copied with their look.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/paste_sheet.dart';
import 'package:tomevoice_spike/pictures.dart';
import 'package:tomevoice_spike/shared_text.dart';
import 'package:tomevoice_spike/speech_service.dart';

PickedFile _f(String name, [String? mime]) => PickedFile(path: '/x/incoming/1/$name', name: name, mime: mime);

void main() {
  group('pictures', () {
    test('photos and saved pages are pictures; DjVu, SVG and books are not', () {
      expect(isPicture(_f('IMG_1.jpg', 'image/jpeg')), isTrue);
      expect(isPicture(_f('page.PNG')), isTrue, reason: 'by its name, when the picker gave no type');
      expect(isPicture(_f('shot.heic', 'application/octet-stream')), isTrue);
      expect(isPicture(_f('a.webp')), isTrue);
      expect(isPicture(_f('book.djvu', 'image/vnd.djvu')), isFalse);
      expect(isPicture(_f('logo.svg', 'image/svg+xml')), isFalse);
      expect(isPicture(_f('novel.epub', 'application/epub+zip')), isFalse);
      expect(isPicture(_f('scan.pdf', 'application/pdf')), isFalse);
    });

    test('pages go in the order of their names, numbers as numbers', () {
      final order = inPageOrder([_f('page10.jpg'), _f('Page2.jpg'), _f('page1.jpg'), _f('page1b.jpg')]);
      expect([for (final f in order) f.name], ['page1.jpg', 'page1b.jpg', 'Page2.jpg', 'page10.jpg']);
      final camera = inPageOrder([_f('IMG_20261130_101502.jpg'), _f('IMG_20261130_101455.jpg')]);
      expect(camera.first.name, 'IMG_20261130_101455.jpg', reason: 'the order they were taken in');
      expect(compareNatural('a01', 'a1'), greaterThan(0), reason: 'the same number: the shorter first, so it is stable');
    });

    test("a book of pictures is first called by a lone picture's own name, else the day", () {
      final day = DateTime(2026, 11, 30, 14, 5);
      expect(picturesTitle([_f('Grandma_letter.jpg')], day), 'Grandma letter');
      expect(picturesTitle([_f('IMG_20261130_101455.jpg')], day), 'Pages, 30 Nov 2026');
      expect(picturesTitle([_f('Screenshot_20261130-1405.png')], day), 'Pages, 30 Nov 2026');
      expect(picturesTitle([_f('a.jpg'), _f('b.jpg')], day), 'Pages, 30 Nov 2026');
      expect(picturesFileName('Notes: week 1/2'), 'Notes week 1 2.pdf');
      expect(picturesFileName('  '), 'Pages.pdf');
    });
  });

  group('paste', () {
    test('a piece of a page keeps its look in a page of its own', () {
      final page = pastedPage('<h2>Rules</h2><ul><li>One</li></ul>', 'Rules & more')!;
      expect(page, startsWith('<!DOCTYPE html>'));
      expect(page, contains('<title>Rules &amp; more</title>'));
      expect(page, contains('<h2>Rules</h2><ul><li>One</li></ul>'));
    });

    test('a whole page copied stays as it is', () {
      const whole = '<html><head><title>T</title></head><body><p>Hi</p></body></html>';
      expect(pastedPage(whole, 'Other'), whole);
    });

    test('HTML with no look of its own (one span) is read as plain words', () {
      expect(pastedPage('<span style="font-family:Arial">Just words</span>', 'Just words'), isNull);
      expect(pastedPage('  ', 'x'), isNull);
      expect(pastedPage('<body><span>Not a b tag: body, button</span><button>x</button></body>', 'x'), isNull);
    });

    test('the sheet says what the words will become', () {
      expect(pasteNote('', keepsLook: false), contains('Paste a link'));
      expect(pasteNote('https://www.example.org/story?utm_source=x', keepsLook: false),
          contains('the page on example.org as an article'));
      expect(pasteNote('Three short words', keepsLook: false), 'Words (3 words): added as a book you can read and listen to.');
      expect(pasteNote('One', keepsLook: true), contains('with the headings, bold and lists'));
      expect(sharedLink(tidyShared('Have a look: https://example.org/a')), isNotNull);
    });
  });
}
