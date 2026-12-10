// Justified text is hyphenated as a printed book is: words broken at lines'
// ends with a hyphen. Only the lines see it: the word being read, a word held
// for the dictionary, the place and what is read aloud stay in the book's own
// text, with no soft hyphen in them.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/hyphenation.dart';
import 'package:tomevoice_spike/paged_view.dart';
import 'package:tomevoice_spike/reader_text.dart';
import 'package:tomevoice_spike/scheduler.dart';

Hyphenator patterns(String key) => Hyphenator.parse(File('assets/hyphenation/$key.txt').readAsStringSync());

void main() {
  group('Liang patterns', () {
    test('American English', () {
      final h = patterns('en-us');
      expect(h.show('hyphenation'), 'hy-phen-ation');
      expect(h.show('concatenation'), 'con-cate-na-tion');
      expect(h.show('typography'), 'ty-pog-ra-phy');
      expect(h.show('associate'), 'as-so-ciate', reason: 'an exception of the patterns');
      expect(h.show('present'), 'present', reason: 'an exception never broken');
      expect(h.show('Hyphenation'), 'Hy-phen-ation', reason: 'case is ignored');
    });

    test('British English', () {
      final h = patterns('en-gb');
      expect(h.show('hyphenation'), 'hy-phen-a-tion');
      expect(h.show('manuscript'), 'ma-nu-script');
    });

    test('French, Spanish, Italian, Portuguese, Dutch', () {
      expect(patterns('fr').show('anticonstitutionnellement'), 'an-ti-cons-ti-tu-tion-nel-le-ment');
      expect(patterns('fr').show('bibliothèque'), 'bi-blio-thèque');
      expect(patterns('es').show('murciélago'), 'mur-cié-la-go');
      expect(patterns('it').show('macchina'), 'mac-chi-na');
      expect(patterns('it').show('informazione'), 'in-for-ma-zio-ne');
      expect(patterns('pt').show('informação'), 'in-for-ma-ção');
      expect(patterns('nl').show('ziekenhuis'), 'zie-ken-huis');
    });

    test('letters the patterns do not know leave a word whole', () {
      expect(patterns('en-us').points('বাংলাভাষা'), isEmpty);
    });

    test('every shipped set loads from the app, and its licence is shipped too', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      for (final key in HyphenationPatterns.languages) {
        expect(await HyphenationPatterns.load(key), isNotNull, reason: key);
        expect(File('assets/hyphenation/$key.txt').readAsStringSync(), contains('# Licence: '), reason: key);
      }
      expect(File('assets/hyphenation/LICENCES.txt').existsSync(), isTrue);
    });

    test('a book finds its patterns by its language', () {
      expect(HyphenationPatterns.keyFor('en'), 'en-us');
      expect(HyphenationPatterns.keyFor(null), 'en-us', reason: 'read as English, as its voice reads it');
      expect(HyphenationPatterns.keyFor('en-GB'), 'en-gb');
      expect(HyphenationPatterns.keyFor('en_IN'), 'en-gb');
      expect(HyphenationPatterns.keyFor('pt-BR'), 'pt');
      expect(HyphenationPatterns.keyFor('fre'), 'fr');
      expect(HyphenationPatterns.keyFor('bn'), isNull, reason: 'Bengali is not hyphenated this way');
      expect(HyphenationPatterns.keyFor('hi'), isNull);
      expect(HyphenationPatterns.keyFor('ru'), isNull, reason: 'its patterns are LPPL only');
    });
  });

  group('which words', () {
    final h = patterns('en-us');
    List<String> broken(String text) {
      final set = h.hyphenate(text);
      return [
        for (final w in set.text.split(' '))
          if (w.contains(softHyphen)) withoutSoftHyphens(w),
      ];
    }

    test('long words, not the paragraph\'s last', () {
      expect(broken('remarkable typography everywhere'), ['remarkable', 'typography']);
    });

    test('never short words, names, numbers, addresses or words with a hyphen of their own', () {
      expect(
        broken('Elizabeth read 1234567 www.gutenberg.org mailto:someone@example.com '
            'well-established manuscripts end'),
        ['manuscripts'],
      );
      expect(broken('cat dog horse begin'), isEmpty, reason: 'short words');
    });
  });

  group('offsets', () {
    final h = patterns('en-us');
    const text = 'The typographer considered hyphenation carefully before printing began.';

    test('the book\'s offsets and the set text\'s go back and forth', () {
      final set = h.hyphenate(text);
      expect(set.breaks, isNotEmpty);
      expect(withoutSoftHyphens(set.text), text, reason: 'only soft hyphens are added');
      for (var o = 0; o <= text.length; o++) {
        final s = set.shown(o);
        expect(set.unshown(s), o);
        // A soft hyphen at a break goes with the letter after it.
        if (o < text.length) expect(set.text[set.text[s] == softHyphen ? s + 1 : s], text[o]);
      }
      // A word's stretch, as set, is the word with its soft hyphens.
      final start = text.indexOf('hyphenation');
      final end = start + 'hyphenation'.length;
      expect(set.text.substring(set.shown(start), set.shown(end)), 'hy${softHyphen}phen${softHyphen}ation');
      // On a soft hyphen: the letter after it.
      final shy = set.text.indexOf(softHyphen);
      expect(text[set.unshown(shy)], set.text[shy + 1]);
    });

    test('taking a soft hyphen out keeps the rest', () {
      final set = h.hyphenate(text);
      final first = set.text.indexOf(softHyphen);
      final fewer = set.without(first);
      expect(fewer.breaks.length, set.breaks.length - 1);
      expect(withoutSoftHyphens(fewer.text), text);
      expect(identical(set.without(0), set), isTrue, reason: 'no soft hyphen there');
    });

    test('no more than two hyphenated lines in a row', () {
      HyphenSpot spot(int at, double top) => (at: at, lineTop: top, paintAt: Offset.zero);
      int lineOf(double y) => y ~/ 10;
      expect(thirdHyphenInARow([spot(1, 0), spot(5, 10), spot(9, 30)], lineOf), isNull);
      expect(thirdHyphenInARow([spot(1, 0), spot(5, 10), spot(9, 20), spot(12, 30)], lineOf), 9);
    });
  });

  group('the engine', () {
    test('breaks a line at a soft hyphen and draws no hyphen there: the reader draws it', () {
      final tp = TextPainter(
        text: TextSpan(text: 'xxxxxx${softHyphen}yyyyyy zz', style: const TextStyle(fontSize: 10)),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: 85);
      final lines = tp.computeLineMetrics();
      expect(lines.length, greaterThanOrEqualTo(2), reason: 'the word breaks at its soft hyphen');
      expect(lines.first.width, closeTo(60, 0.5),
          reason: 'Flutter draws no hyphen at a soft hyphen (it does from 3.50, Hyphens.manual): '
              'when this fails, the reader would draw a second one (see hyphenation.dart)');
      final hyphen = hyphenPainter(const TextStyle(fontSize: 10), TextScaler.noScaling);
      final spots = hyphenSpots(text: 'xxxxxx${softHyphen}yyyyyy zz', boxesOf: tp.getBoxesForSelection, hyphen: hyphen);
      expect(spots.length, 1);
      expect(spots.single.at, 6);
      expect(spots.single.paintAt.dx, closeTo(60, 0.5), reason: 'the hyphen goes at the line\'s end');
      tp.dispose();
    });
  });

  group('the scrolling page', () {
    final h = patterns('en-us');
    const para = 'Considerable typographical information concerning hyphenation encourages '
        'extraordinarily comfortable reading everywhere tonight.';
    late ReadingLayout layout;
    late LayoutItem item;
    final cursor = ValueNotifier<int>(-1);
    final word = ValueNotifier<WordMark>(WordMark.none);
    String? held;

    setUp(() {
      layout = ReadingLayout.build(ingestString('# One\n\n$para', filename: 'book.md'));
      item = layout.items.firstWhere((i) => i.block?.text == para);
      cursor.value = -1;
      word.value = WordMark.none;
      held = null;
    });

    Future<void> pump(WidgetTester tester) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 260,
                child: BlockText(
                  item: item,
                  layout: layout,
                  cursor: cursor,
                  word: word,
                  style: const TextStyle(fontSize: 10, color: Colors.black),
                  wash: Colors.yellow,
                  wordWash: Colors.orange,
                  onTapUnit: (_) {},
                  onLongPressUnit: (unit, w) => held = w,
                  justify: true,
                  hyphenator: h,
                ),
              ),
            ),
          ),
        ));

    RenderParagraph paragraph(WidgetTester tester) => tester.renderObject<RenderParagraph>(find.byType(RichText));
    String setText(WidgetTester tester) => tester.widget<RichText>(find.byType(RichText)).text.toPlainText();

    testWidgets('lines break inside words; what is read out has no soft hyphen', (tester) async {
      await pump(tester);
      final text = setText(tester);
      expect(text, contains(softHyphen));
      expect(withoutSoftHyphens(text), para);
      expect(tester.widget<Text>(find.byType(Text)).semanticsLabel, para);
      final spots = hyphenSpots(
        text: text,
        boxesOf: paragraph(tester).getBoxesForSelection,
        hyphen: hyphenPainter(const TextStyle(fontSize: 10), TextScaler.noScaling),
      );
      expect(spots, isNotEmpty, reason: 'at 260 wide, some line ends inside a word');
    });

    testWidgets('a word held after its break is the whole word, as the book has it', (tester) async {
      await pump(tester);
      final text = setText(tester);
      final render = paragraph(tester);
      final spots = hyphenSpots(
        text: text,
        boxesOf: render.getBoxesForSelection,
        hyphen: hyphenPainter(const TextStyle(fontSize: 10), TextScaler.noScaling),
      );
      final at = spots.first.at;
      final box = render.getBoxesForSelection(TextSelection(baseOffset: at + 1, extentOffset: at + 2)).first;
      await tester.longPressAt(render.localToGlobal(box.toRect().center));
      await tester.pumpAndSettle();
      expect(held, isNotNull);
      expect(held, isNot(contains(softHyphen)));
      final words = para.replaceAll('.', '').split(' ');
      expect(words, contains(held));
      expect(held!.length, greaterThanOrEqualTo(hyphenMinWord));
    });

    testWidgets('the word being read is washed whole, across its break', (tester) async {
      final unit = item.firstUnit;
      final sentence = layout.units[unit].text;
      final start = sentence.indexOf('hyphenation');
      cursor.value = unit;
      word.value = WordMark(unit, start, start + 'hyphenation'.length);
      await pump(tester);
      await tester.pump();
      final spans = <TextSpan>[];
      tester.widget<RichText>(find.byType(RichText)).text.visitChildren((s) {
        if (s is TextSpan && s.style?.backgroundColor == Colors.orange) spans.add(s);
        return true;
      });
      expect(spans.length, 1);
      expect(withoutSoftHyphens(spans.single.text!), 'hyphenation');
      expect(spans.single.text, contains(softHyphen), reason: 'the word as set, with its breaks');
    });

    testWidgets('ragged text is not hyphenated', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 260,
            child: BlockText(
              item: item,
              layout: layout,
              cursor: cursor,
              word: word,
              style: const TextStyle(fontSize: 10, color: Colors.black),
              wash: Colors.yellow,
              wordWash: Colors.orange,
              onTapUnit: (_) {},
              onLongPressUnit: (unit, w) {},
              hyphenator: h,
            ),
          ),
        ),
      ));
      expect(setText(tester), para);
    });
  });

  group('pages', () {
    final h = patterns('en-us');
    const sentence = 'Considerable typographical information concerning hyphenation encourages '
        'extraordinarily comfortable reading everywhere.';
    late ReadingLayout layout;
    final marked = ValueNotifier<int>(-1);
    final word = ValueNotifier<WordMark>(WordMark.none);
    final holds = <(int, int)>[];

    PageLook look() => const PageLook(
          text: TextStyle(fontSize: 19, height: 1.5, color: Colors.black),
          heading: TextStyle(fontSize: 22, color: Colors.black),
          chapterHeading: TextStyle(fontSize: 28, color: Colors.brown),
          title: TextStyle(fontSize: 28, color: Colors.brown),
          label: TextStyle(fontSize: 11, color: Colors.brown),
          status: TextStyle(fontSize: 10, color: Colors.grey),
          accent: Colors.brown,
          sentenceWash: Colors.yellow,
          wordWash: Colors.orange,
          textScaler: TextScaler.noScaling,
          justify: true,
          indent: true,
          margin: 24,
        );

    setUp(() {
      final para = List.filled(12, sentence).join(' ');
      layout = ReadingLayout.build(ingestString('# One\n\n${List.filled(12, para).join('\n\n')}', filename: 'book.md'));
      holds.clear();
    });

    testWidgets('a hyphenated page keeps the sentence, holds and reads out the book\'s own text', (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      final semantics = tester.ensureSemantics();
      final controller = PagedController();
      Future<void> pump(PageLook look) async {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: PagedBook(
              layout: layout,
              look: look,
              controller: controller,
              startUnit: 0,
              marked: marked,
              word: word,
              chapterName: (c) => 'One',
              onPage: (unit, {required byHand}) {},
              onTapMiddle: () {},
              onHold: (item, offset) => holds.add((item, offset)),
              pictureOf: (block, size) => SizedBox.fromSize(size: size),
              turn: PageTurn.none,
            ),
          ),
        ));
        await tester.pumpAndSettle();
        await tester.pump(lookQuiet);
        await tester.pumpAndSettle();
      }

      await pump(look().withHyphenator(h));
      // Deep in the book: the page shown holds the sentence asked for.
      final deep = layout.units.length * 2 ~/ 3;
      controller.showUnit(deep, animate: false);
      await tester.pumpAndSettle();
      var (first, end) = controller.range!;
      expect(first <= deep && deep < end, isTrue);
      // What TalkBack reads of the page: the book's words, no soft hyphens.
      final labels = [
        for (final s in tester.widgetList<Semantics>(find.byType(Semantics)))
          if (s.properties.label case final l?) l,
      ];
      expect(labels.where((l) => l.contains('typographical')), isNotEmpty);
      expect(labels.where((l) => l.contains(softHyphen)), isEmpty);
      // A word held on the page is found in the book's own text.
      await tester.longPressAt(tester.getCenter(find.byType(PagedBook)));
      await tester.pumpAndSettle();
      expect(holds, isNotEmpty);
      final (item, offset) = holds.last;
      final blockText = layout.items[item].block!.text;
      expect(offset, inInclusiveRange(0, blockText.length));
      expect(wordAt(blockText, offset), isNot(contains(softHyphen)));
      // Hyphenation off again (ragged text): the same sentence still shown.
      await pump(look());
      (first, end) = controller.range!;
      expect(first <= deep && deep < end, isTrue);
      semantics.dispose();
    });
  });
}
