// Highlights from files whose layout is not published: Libby's Spreadsheet
// export and other highlights CSVs (Readwise's), and kobo.com's Export
// annotations as text or Markdown, read forgivingly.
//
// Every fixture here is hand-made, not a real export: no sample of Libby's
// CSV or Kobo's text export could be found, so these cover the layouts such
// files plausibly have (and Readwise's documented columns).

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/highlight_import.dart';
import 'package:tomevoice_spike/library_store.dart';

final _bom = String.fromCharCode(0xFEFF);

List<int> _utf16le(String s) => [0xFF, 0xFE, for (final u in s.codeUnits) ...[u & 0xFF, u >> 8]];

Speakable _s(int i, String text) =>
    Speakable(sectionIndex: 0, blockIndex: i, sentenceIndex: 0, text: text, role: BlockRole.paragraph, blockId: 'b$i');

void main() {
  group('CSV', () {
    test('quoted fields keep their commas, line breaks and doubled quotes; empty rows left out', () {
      expect(parseCsv('a,"b, c","d ""e"""\r\n"multi\nline",x,\n\n'), [
        ['a', 'b, c', 'd "e"'],
        ['multi\nline', 'x', ''],
      ]);
      expect(parseCsv('${_bom}x,y'), [
        ['x', 'y'],
      ]);
    });

    test('the separator: semicolons, tabs, or what an Excel "sep=" line says', () {
      expect(parseCsv('a;b;"c;d"\n1;2;3'), [
        ['a', 'b', 'c;d'],
        ['1', '2', '3'],
      ]);
      expect(parseCsv('a\tb\tc\n1\t2\t3'), [
        ['a', 'b', 'c'],
        ['1', '2', '3'],
      ]);
      expect(parseCsv('sep=;\na;b,c\n'), [
        ['a', 'b,c'],
      ]);
      // A title line above the header has none: the header's is used.
      expect(parseCsv('Dune\nHighlight;Note\nWords, here;Mine'), [
        ['Dune'],
        ['Highlight', 'Note'],
        ['Words, here', 'Mine'],
      ]);
    });
  });

  group("Libby's spreadsheet and other highlights CSVs", () {
    test('columns found by their names in any order; the book from the file name; a note alone kept', () {
      // Hand-made: a guess at Libby's Highlights spreadsheet.
      const csv = 'Chapter,Percent,Highlight,Note,Color,Timestamp\r\n'
          '"Chapter 1, The Slip Box",0.05,"For every document I write, ""I"" say.",,#FFB,1729898852000\r\n'
          '2,0.10,"Writing is thinking.\nIt really is.",Yes.,#FFB,1729898900000\r\n'
          '3,0.2,,A thought of my own.,,1729899000000\r\n'
          ',,,,,\r\n';
      final h = parseHighlightsCsv(csv, fileName: 'libby-How to Take Smart Notes-highlights.csv');
      expect(h.map((e) => (e.title, e.text, e.note, e.chapter, e.location)), [
        ('How to Take Smart Notes', 'For every document I write, "I" say.', null, 'Chapter 1, The Slip Box', '0.05'),
        ('How to Take Smart Notes', 'Writing is thinking.\nIt really is.', 'Yes.', '2', '0.10'),
        ('How to Take Smart Notes', '', 'A thought of my own.', '3', '0.2'),
      ]);
      expect(h.first.added, DateTime.fromMillisecondsSinceEpoch(1729898852000));
    });

    test('semicolons, other names (Quote, Date), and the title and author in lines above the header', () {
      // Hand-made.
      const csv = 'Title;How to Take Smart Notes\n'
          'Author;Sönke Ahrens\n'
          '\n'
          'QUOTE;Notes;Section;Date Created\n'
          '"Writing; is thinking.";;Two;2024-10-26 01:27:32\n';
      final h = parseHighlightsCsv(csv, fileName: 'export.csv');
      expect(h.map((e) => (e.title, e.author, e.text, e.note, e.chapter)), [
        ('How to Take Smart Notes', 'Sönke Ahrens', 'Writing; is thinking.', null, 'Two'),
      ]);
      expect(h.single.added, DateTime(2024, 10, 26, 1, 27, 32));
    });

    test("Readwise's export: each row's own book and author; Location, not Location Type", () {
      // Hand-made, with the columns Readwise's CSV export has.
      const csv = 'Highlight,Book Title,Book Author,Amazon Book ID,Note,Color,Tags,Location Type,Location,Highlighted at,Document tags\n'
          '"Fear is the mind-killer.",Dune,Frank Herbert,B00B7NPRY8,,yellow,,location,1020,2020-07-03 13:42:00+00:00,\n'
          '"In a hole in the ground there lived a hobbit.",The Hobbit,J. R. R. Tolkien,,"First line",,,page,1,,\n';
      final h = parseHighlightsCsv(csv, fileName: 'readwise-data.csv');
      expect(h.map((e) => (e.title, e.author, e.text, e.note, e.location)), [
        ('Dune', 'Frank Herbert', 'Fear is the mind-killer.', null, '1020'),
        ('The Hobbit', 'J. R. R. Tolkien', 'In a hole in the ground there lived a hobbit.', 'First line', '1'),
      ]);
      expect(h.first.added, DateTime.utc(2020, 7, 3, 13, 42));
    });

    test("Readwise's import template: Highlight, Title, Author, URL, Note, Location, Date", () {
      // Hand-made.
      const csv = 'Highlight,Title,Author,URL,Note,Location,Date\n'
          'Fear is the mind-killer.,Dune,Frank Herbert,,The litany,1020,2020-07-03\n';
      final h = parseHighlightsCsv(csv);
      expect(h.map((e) => (e.title, e.author, e.text, e.note, e.location)), [
        ('Dune', 'Frank Herbert', 'Fear is the mind-killer.', 'The litany', '1020'),
      ]);
      expect(h.single.added, DateTime(2020, 7, 3));
    });

    test("tabs, in Excel's UTF-16 \"Unicode text\"", () {
      final text = decodeHighlightFile(_utf16le('Text\tComment\nEmma Woodhouse, handsome, clever, and rich.\tMine\n'));
      final h = parseHighlightsCsv(text, fileName: 'Emma.tsv');
      expect(h.map((e) => (e.title, e.text, e.note)), [
        ('Emma', 'Emma Woodhouse, handsome, clever, and rich.', 'Mine'),
      ]);
    });

    test('no column of highlighted words: said, naming the columns there are', () {
      expect(
        () => parseHighlightsCsv('Name,Page,Comment\nfoo,1,bar\n'),
        throwsA(isA<HighlightFileException>().having((e) => e.message, 'message', contains('Name, Page, Comment'))),
      );
      expect(parseHighlightsCsv(''), isEmpty);
    });

    test('the book a file is named after, and the title to try when that finds none', () {
      expect(bookFromFileName('Dune - highlights.csv'), (title: 'Dune', author: '', other: 'Dune - highlights'));
      expect(bookFromFileName('/storage/emulated/0/Download/libby-highlights-dune.csv'),
          (title: 'dune', author: '', other: 'libby-highlights-dune'));
      expect(bookFromFileName('Dune - Frank Herbert.txt'), (title: 'Dune', author: 'Frank Herbert', other: 'Dune - Frank Herbert'));
      expect(bookFromFileName('Star Wars - A New Hope.md'), (title: 'Star Wars - A New Hope', author: '', other: ''));
      expect(bookFromFileName('highlights.csv'), (title: '', author: '', other: ''));
      expect(bookFromFileName('kobo-annotations-2026-11-30.txt'), (title: '', author: '', other: ''));
      // "Notes from" starts real titles: kept, and tried without after.
      expect(bookFromFileName('Notes from Underground.txt'), (title: 'Notes from Underground', author: '', other: 'Underground'));
      expect(bookFromFileName('Notes from Dune.txt'), (title: 'Notes from Dune', author: '', other: 'Dune'));
    });

    test('"Notes from Underground" named by the file is kept whole', () {
      final h = parseHighlightsCsv('Highlight\nI am a sick man.\n', fileName: 'Notes from Underground.csv');
      expect(h.map((e) => (e.title, e.otherTitle)), [('Notes from Underground', 'Underground')]);
    });
  });

  group("kobo.com's text and Markdown export, and lists like it", () {
    test('a head of title and author; paragraphs; a note after "Note:" or on its own; chapters; a date line', () {
      // Hand-made: a guess at Kobo's plain text export.
      const txt = 'Dune\r\n'
          'Frank Herbert\r\n'
          '\r\n'
          'Chapter 1\r\n'
          '\r\n'
          'I must not fear. Fear is the mind-killer.\r\n'
          'Note: The litany.\r\n'
          'Highlighted on March 4, 2025\r\n'
          '\r\n'
          'A beginning is the time for taking the most delicate care\r\n'
          '\r\n'
          "Note: Irulan's words.\r\n"
          '\r\n'
          'Chapter 2\r\n'
          'The spice must flow.\r\n'
          '12%\r\n';
      final h = parseHighlightsText('$_bom$txt', fileName: 'annotations.txt');
      expect(h.map((e) => (e.title, e.author, e.text, e.note, e.chapter)), [
        ('Dune', 'Frank Herbert', 'I must not fear. Fear is the mind-killer.', 'The litany.', 'Chapter 1'),
        ('Dune', 'Frank Herbert', 'A beginning is the time for taking the most delicate care', "Irulan's words.", 'Chapter 1'),
        ('Dune', 'Frank Herbert', 'The spice must flow.', null, 'Chapter 2'),
      ]);
      expect(h.first.added, DateTime(2025, 3, 4));
      expect(h.last.location, '12%');
    });

    test('"Title:" and "Author:" lines, lines of === between, a page and date line, a note running to the next rule', () {
      // Hand-made.
      const txt = 'Title: The Hobbit\n'
          'Author: J. R. R. Tolkien\n'
          '==========\n'
          'In a hole in the ground there lived a hobbit.\n'
          'Page 1 | March 3, 2025\n'
          'Note: The first line.\n'
          '\n'
          'It is still the best opening.\n'
          '==========\n'
          'Not a nasty, dirty, wet hole.\n'
          '==========\n';
      final h = parseHighlightsText(txt);
      expect(h.map((e) => (e.title, e.author, e.text, e.note)), [
        ('The Hobbit', 'J. R. R. Tolkien', 'In a hole in the ground there lived a hobbit.', 'The first line.\nIt is still the best opening.'),
        ('The Hobbit', 'J. R. R. Tolkien', 'Not a nasty, dirty, wet hole.', null),
      ]);
      expect(h.first.location, 'Page 1');
      expect(h.first.added, DateTime(2025, 3, 3));
    });

    test('Markdown: "# Title", "by" its author, "##" chapters, quotes, bold labels, an italic date', () {
      // Hand-made: a guess at Kobo's Markdown export.
      const md = '# Dune\n'
          '\n'
          'by Frank Herbert\n'
          '\n'
          '## Chapter 1\n'
          '\n'
          '> I must not fear.\n'
          '\n'
          '**Note:** The litany against fear.\n'
          '\n'
          '*Highlighted on 2025-03-04*\n'
          '\n'
          '## The Spice\n'
          '\n'
          '- The spice must flow.\n';
      final h = parseHighlightsText(md, fileName: 'Dune.md');
      expect(h.map((e) => (e.title, e.author, e.text, e.note, e.chapter)), [
        ('Dune', 'Frank Herbert', 'I must not fear.', 'The litany against fear.', 'Chapter 1'),
        ('Dune', 'Frank Herbert', 'The spice must flow.', null, 'The Spice'),
      ]);
      expect(h.first.added, DateTime(2025, 3, 4));
    });

    test('"Annotations for …" heads it, "Annotation:" is a note, "***" parts them', () {
      // Hand-made.
      const txt = 'Annotations for Dune\n'
          '\n'
          '“I must not fear.”\n'
          'Annotation: The litany.\n'
          '\n'
          '***\n'
          '\n'
          '“The spice must flow.”\n';
      final h = parseHighlightsText(txt);
      expect(h.map((e) => (e.title, e.text, e.note)), [
        ('Dune', '“I must not fear.”', 'The litany.'),
        ('Dune', '“The spice must flow.”', null),
      ]);
      expect(h.first.otherTitle, 'Annotations for Dune', reason: 'the words as they were, tried if "Dune" finds no book');
    });

    test('"Notes from Underground" at the head, or as the file\'s name, is kept whole', () {
      // Hand-made.
      const txt = 'Notes from Underground\n'
          'Fyodor Dostoevsky\n'
          '\n'
          'I am a sick man... I am a spiteful man.\n';
      final h = parseHighlightsText(txt);
      expect(h.map((e) => (e.title, e.author, e.otherTitle, e.text)), [
        ('Notes from Underground', 'Fyodor Dostoevsky', 'Underground', 'I am a sick man... I am a spiteful man.'),
      ]);
      final named = parseHighlightsText('I am a sick man.\n', fileName: 'Notes from Underground.txt');
      expect(named.map((e) => (e.title, e.otherTitle)), [('Notes from Underground', 'Underground')]);
    });

    test('no structure: each paragraph a highlight, a short one not taken for a title; the book from the file name', () {
      // Hand-made.
      const txt = 'The sleeper must awaken\n\nFear is the mind-killer.\n';
      final h = parseHighlightsText(txt, fileName: 'Dune - Frank Herbert.txt');
      expect(h.map((e) => (e.title, e.author, e.text)), [
        ('Dune', 'Frank Herbert', 'The sleeper must awaken'),
        ('Dune', 'Frank Herbert', 'Fear is the mind-killer.'),
      ]);
    });

    test('a later "Title:" starts another book', () {
      // Hand-made.
      const txt = 'Title: Dune\n'
          'Fear is the mind-killer.\n'
          '\n'
          'Title: Emma\n'
          'Author: Jane Austen\n'
          'Emma Woodhouse, handsome, clever, and rich.\n';
      final h = parseHighlightsText(txt);
      expect(h.map((e) => (e.title, e.author, e.text)), [
        ('Dune', '', 'Fear is the mind-killer.'),
        ('Emma', 'Jane Austen', 'Emma Woodhouse, handsome, clever, and rich.'),
      ]);
    });

    test('nothing of the kind gives nothing', () {
      expect(parseHighlightsText(''), isEmpty);
      expect(parseHighlightsText('%PDF-1.7 binary'), isEmpty);
      expect(parseHighlightsText('Highlights\n\n12 annotations\n'), isEmpty);
    });

    test('placed as the other apps\' highlights are, quotes and Markdown marks aside', () {
      final units = [
        _s(0, 'Chapter One'),
        _s(1, 'In a hole in the ground there lived a hobbit.'),
        _s(2, 'Not a nasty, dirty, wet hole.'),
      ];
      final h = parseHighlightsText('# The Hobbit\n\n> “In a hole in the ground there lived a hobbit.”\n\n- **Not a nasty, dirty**\n');
      expect(h.map((e) => placeIn(units, e.text)), [(unit: 1, span: 1), (unit: 2, span: 1)]);
    });
  });

  group('their book in the library', () {
    LibraryEntry book(String id, String title, String author) => LibraryEntry(
          id: id,
          title: title,
          authors: [author],
          source: SourceKind.epub,
          wordCount: 1000,
          sourcePath: '',
          addedAt: DateTime(2026, 1, 1),
        );
    final dostoevsky = book('a', 'Notes from Underground', 'Fyodor Dostoevsky');
    final murakami = book('b', 'Underground', 'Haruki Murakami');
    final dune = book('c', 'Dune', 'Frank Herbert');

    test('by its title first: "Notes from Underground" is not taken for "Underground"', () {
      final h = parseHighlightsText('I am a sick man.\n', fileName: 'Notes from Underground.txt').single;
      expect(bookOf([murakami, dostoevsky, dune], h), dostoevsky);
    });

    test('by its other title when the first finds none: "Notes from Dune.txt" is Dune', () {
      final h = parseHighlightsText('Fear is the mind-killer.\n', fileName: 'Notes from Dune.txt').single;
      expect(bookOf([murakami, dune], h), dune);
      expect(bookOf([murakami], h), isNull);
    });
  });
}
