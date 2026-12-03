// A dictionary opened on its own, to look up any word without a book that
// has it: its words a page at a time from the start, the words that start
// as typed, a word's whole entry; and every dictionary that is on searched
// at once.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/dictionary/dictionaries.dart';
import 'package:tomevoice_spike/dictionary/dictionaries_screen.dart';
import 'package:tomevoice_spike/dictionary/dictionary_worker.dart';
import 'package:tomevoice_spike/dictionary/entry_text.dart';
import 'package:tomevoice_spike/dictionary/stardict.dart';

import 'stardict_fixture.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('tv_dict_browser'));
  tearDown(() {
    Dictionaries.instance.reset();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold a file.
    }
  });

  final english = [
    plain('apple', 'A round fruit.'),
    plain('bake', 'To cook in an oven.'),
    plain('cat', 'A small furry animal.'),
    plain('Polish', 'Of Poland.'),
    plain('polish', 'To make shiny.'),
    plain('run', 'To move fast on foot.'),
    plain('stop', 'To cease moving.'),
    plain('study', 'To learn.'),
    plain('happy', 'Glad.'),
    plain('electricity', 'A form of energy.'),
    plain('électrique', 'Electric, in French.'),
    plain('জল', 'Water.'),
  ];

  /// StarDict's order of [english]: A to Z whatever the capitals (the one
  /// with a capital first among two the same), then other scripts by their bytes.
  const inOrder = [
    'apple', 'bake', 'cat', 'electricity', 'happy', 'Polish', 'polish', //
    'run', 'stop', 'study', 'électrique', 'জল',
  ];

  /// A dictionary written as an import keeps it, in [dir].
  String keep(String dir, List<FixtureEntry> entries, {String name = 'English', bool sorted = true}) {
    writeStarDict(Directory(dir), 'dict', entries, name: name, sorted: sorted);
    return dir;
  }

  group('the word list', () {
    test("a range of places, in StarDict's order, for going through it a page at a time", () async {
      for (final sorted in [true, false]) {
        final dir = keep('${tmp.path}/en-$sorted', sorted ? english : english.reversed.toList(), sorted: sorted);
        final d = await StarDict.open(dir);
        List<String> words(int from, int count) => [for (final i in d.index.range(from, count)) d.index.word(i)];
        // An .idx not sorted as it should be is sorted on reading, whatever
        // the capitals: "Polish" and "polish" may come either way round.
        List<String> blind(List<String> ws) => sorted ? ws : [for (final w in ws) w.toLowerCase()];
        expect(blind(words(0, 100)), blind(inOrder));
        expect(words(0, 3), ['apple', 'bake', 'cat']);
        expect(words(5, 2).toSet(), {'Polish', 'polish'});
        // Past the end, fewer or none; before the start, from the start.
        expect(words(10, 5), ['électrique', 'জল']);
        expect(words(12, 5), isEmpty);
        expect(words(99, 5), isEmpty);
        expect(words(-3, 2), ['apple', 'bake']);
        expect(words(0, 0), isEmpty);
        // Each place names its own entry.
        final i = d.index.range(7, 1).single;
        expect((await d.entry(i)).fields.single.text, 'To move fast on foot.');
      }
    });

    test('words that start as typed, whatever their capitals (A to Z)', () async {
      final d = await StarDict.open(keep('${tmp.path}/en', english));
      List<String> starting(String p, {int max = 100}) =>
          [for (final i in d.index.startingWith(p, max: max)) d.index.word(i)];
      expect(starting('PO'), ['Polish', 'polish']);
      expect(starting('st'), ['stop', 'study']);
      expect(starting('s', max: 1), ['stop']);
      expect(starting('élec'), ['électrique']);
      expect(starting('জ'), ['জল']);
      expect(starting('xyz'), isEmpty);
    });
  });

  group('the worker', () {
    test('lists a page at a time, a word written twice once; reads every entry of it', () async {
      final dir = keep('${tmp.path}/en', [
        plain('apple', 'A round fruit.'),
        plain('bake', 'To cook in an oven.'),
        plain('run', 'To move fast on foot.'),
        plain('run', 'A spell of running.'),
        plain('stop', 'To cease moving.'),
      ]);
      final w = DictionaryWorker();
      addTearDown(w.stop);
      var page = await w.list(dir, 0, 3);
      expect(page.total, 5);
      expect(page.next, 3);
      expect(page.words.map((x) => x.word), ['apple', 'bake', 'run']);
      // The second "run" starts the next page, and is not listed again.
      page = await w.list(dir, page.next, 3);
      expect(page.words.map((x) => x.word), ['stop']);
      expect(page.next, 5);
      expect((await w.list(dir, 5, 3)).words, isEmpty);

      final run = (await w.list(dir, 0, 5)).words.singleWhere((x) => x.word == 'run');
      final hits = await w.entries(dir, run.entry);
      expect(hits.map((h) => entryPlainText(h.fields)).toSet(), {'To move fast on foot.', 'A spell of running.'});
      expect(hits.every((h) => h.headword == 'run'), isTrue);
    });

    test('words that start as typed; with exact, the word itself first, as Look up finds it', () async {
      final dir = keep('${tmp.path}/en', english);
      final w = DictionaryWorker();
      addTearDown(w.stop);
      List<String> named(List<WorkerWord> ws) => [for (final x in ws) '${x.word}${x.exact ? '!' : ''}'];
      expect(named(await w.startingWith([dir], 'po')), ['Polish', 'polish']);
      // A keyboard's space after the word, and a capital it put first.
      expect(named(await w.startingWith([dir], 'stu ')), ['study']);
      expect(named(await w.startingWith([dir], 'Électr')), ['électrique']);
      expect(await w.startingWith([dir], 'xyz'), isEmpty);
      // "running" is not a word here, but "run" is what it comes from.
      expect(named(await w.startingWith([dir], 'running', exact: true)), ['run!']);
      expect(named(await w.startingWith([dir], 'stop', exact: true)), ['stop!']);
      expect(named(await w.startingWith([dir], 'st', exact: true)), ['stop', 'study']);
      expect(named(await w.startingWith([dir], 'st', max: 1)), ['stop']);
    });

    test('searched with exact, one word more than asked for comes, so the screen knows there are more', () async {
      // "run" twice (a word written twice) and 25 words after it: the
      // exact one and the twice-written one must not use up the 20.
      final dir = keep('${tmp.path}/runs', [
        plain('run', 'To move fast on foot.'),
        plain('run', 'A spell of running.'),
        for (var i = 0; i < 25; i++) plain('run${String.fromCharCode(97 + i)}', 'A word.'),
      ]);
      final w = DictionaryWorker();
      addTearDown(w.stop);
      final found = await w.startingWith([dir], 'run', max: 20, exact: true);
      expect(found.where((x) => x.exact).map((x) => x.word), ['run']);
      expect(found.where((x) => !x.exact).length, 21);
      // Twenty and no more: no word more comes.
      final few = keep('${tmp.path}/few', [for (var i = 0; i < 20; i++) plain('run${String.fromCharCode(97 + i)}', 'A word.')]);
      expect((await w.startingWith([few], 'run', max: 20, exact: true)).length, 20);
    });
  });

  /// Two dictionaries in a library folder, listed in this order.
  Future<void> attachTwo() async {
    keep('${tmp.path}/dictionaries/english', english, name: 'English');
    keep('${tmp.path}/dictionaries/bengali', [plain('run', 'দৌড়ানো'), plain('cat', 'বিড়াল'), plain('rung', 'ধাপ')],
        name: 'English–Bengali');
    File('${tmp.path}/dictionaries.json').writeAsStringSync(jsonEncode({
      'dictionaries': [
        {'id': 'english', 'name': 'English', 'words': english.length, 'on': true},
        {'id': 'bengali', 'name': 'English–Bengali', 'words': 3, 'on': true},
      ],
    }));
    await Dictionaries.instance.attach(tmp);
  }

  test("the reader's dictionaries: one gone through, all searched in order, an entry read", () async {
    await attachTwo();
    final ds = Dictionaries.instance;
    // My words first (no words yet), then the two in their order.
    expect(ds.all.map((d) => d.id), [MyWords.id, 'english', 'bengali']);
    final en = ds.all[1];
    final page = await ds.browse(en, count: 4);
    expect(page.total, english.length);
    expect(page.words.map((w) => w.headword), ['apple', 'bake', 'cat', 'electricity']);
    expect(page.words.every((w) => w.dictionary == 'English'), isTrue);
    expect((await ds.startingWith(en, 'PO')).map((w) => w.headword), ['Polish', 'polish']);
    expect(await ds.startingWith(en, '   '), isEmpty);

    var found = await ds.search('run');
    expect([for (final w in found) '${w.dictionary}: ${w.headword}${w.exact ? '!' : ''}'],
        ['English: run!', 'English–Bengali: run!', 'English–Bengali: rung']);
    final hits = await ds.entries(found[1]);
    expect(hits.single.dictionary, 'English–Bengali');
    expect(entryPlainText(hits.single.fields), 'দৌড়ানো');

    // One turned off is not searched with the rest, but can still be gone through.
    await ds.setEnabled('bengali', false);
    found = await ds.search('run');
    expect(found.map((w) => w.dictionary), ['English']);
    expect((await ds.browse(ds.all.last)).words.map((w) => w.headword), ['cat', 'run', 'rung']);
  });

  testWidgets('Settings > Dictionaries: tap one, go through it, find a word, read it; or search them all',
      (tester) async {
    await tester.runAsync(attachTwo);
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);

    /// Waits on the worker isolate (real time) and the screen (test time)
    /// until [f] shows. A frame first, always: typing does not rebuild, and
    /// the frame before it may show [f] where it is about to go.
    Future<void> until(Finder f) async {
      for (var i = 0; i < 300; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
        if (f.evaluate().isNotEmpty) break;
      }
      expect(f, findsWidgets);
    }

    await tester.pumpWidget(const MaterialApp(home: DictionariesScreen()));
    await tester.pump();
    expect(find.textContaining('Tap one to open it and look up any word.'), findsOneWidget);
    expect(find.byTooltip('Look up a word'), findsOneWidget);

    // One dictionary: its words from the start, and how many it has.
    await tester.tap(find.text('English'));
    await until(find.text('apple'));
    expect(find.text('bake'), findsOneWidget);
    expect(find.text('12 WORDS'), findsOneWidget);
    expect(find.text('Find a word'), findsOneWidget);

    // Typed in: the words that start so.
    await tester.enterText(find.byType(TextField), 'po');
    await until(find.text('Polish'));
    expect(find.text('polish'), findsOneWidget);
    expect(find.text('apple'), findsNothing);

    // A word tapped: its whole entry.
    await tester.tap(find.text('polish'));
    await until(find.text('To make shiny.'));
    expect(find.text('ENGLISH'), findsOneWidget);
    expect(find.text('Of Poland.'), findsNothing);

    // Back: the list as it was, what was typed still there.
    await tester.tapAt(const Offset(20, 60));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('To make shiny.'), findsNothing);
    expect(find.text('Polish'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'po');

    // A start no word has: said plainly.
    await tester.enterText(find.byType(TextField), 'xyz');
    await until(find.text('No word here starts with “xyz”.'));

    // Cleared: the words from the start again.
    await tester.tap(find.byTooltip('Clear'));
    await tester.pump();
    expect(find.text('apple'), findsOneWidget);

    // Back to the list of dictionaries, and all of them searched at once.
    await tester.tap(find.byTooltip('Back'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.byTooltip('Look up a word'));
    await until(find.text('Type a word to look it up in each dictionary that is on.'));
    expect(find.text('IN 2 DICTIONARIES, IN THIS ORDER'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'running');
    await until(find.text('run'));
    // Each dictionary's name over what it has, in order.
    expect(find.text('ENGLISH'), findsOneWidget);
    expect(find.text('ENGLISH–BENGALI'), findsOneWidget);
    expect(find.text('run'), findsNWidgets(2));
    expect(tester.getTopLeft(find.text('ENGLISH')).dy, lessThan(tester.getTopLeft(find.text('ENGLISH–BENGALI')).dy));
    await tester.tap(find.text('run').last);
    await until(find.text('দৌড়ানো'));
    expect(find.text('To move fast on foot.'), findsNothing);
  });
}
