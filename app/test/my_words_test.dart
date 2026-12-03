// My words: the reader's own dictionary. Words added, changed and taken
// out; kept in the library's folder; looked up as the StarDict ones are
// ("running" finds "run", "rungs" offers "run" as the nearest); never the
// same word twice; a word may wait for its meaning; carried by a backup
// (Add keeps both meanings, Replace replaces); and the screens: Settings >
// Dictionaries > My words > Add a word, then Look up finds it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/backup.dart';
import 'package:tomevoice_spike/dictionary/dictionaries.dart';
import 'package:tomevoice_spike/dictionary/dictionaries_screen.dart';
import 'package:tomevoice_spike/dictionary/entry_text.dart';
import 'package:tomevoice_spike/dictionary/lookup_sheet.dart';
import 'package:tomevoice_spike/dictionary/stardict.dart' show DictField;

import 'stardict_fixture.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('tv_my_words'));
  tearDown(() {
    Dictionaries.instance.reset();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold a file.
    }
  });

  Map<String, Object?> read(String rel) =>
      Map<String, Object?>.from(jsonDecode(File('${tmp.path}/$rel').readAsStringSync()) as Map);

  group('the store', () {
    test('added, changed, taken out and put back; kept in my_words.json', () async {
      final mine = MyWords.instance;
      await mine.attach(tmp);
      expect(mine.count, 0);
      expect(await mine.put(word: '  ', meaning: 'Nothing.'), isNull, reason: 'no word');
      // A word with no meaning yet is kept, to write one later.
      expect((await mine.put(word: 'later', meaning: '  '))?.meaning, '');
      await mine.attach(tmp);
      expect(mine.byWord('later')?.meaning, '', reason: 'read back with no meaning');
      await mine.remove('later');

      await mine.put(word: '  Ephemeral ', meaning: 'Lasting a very short time.\nLike a mayfly.');
      await mine.put(word: 'run', meaning: 'To move fast on foot.');
      await mine.put(word: 'apple', meaning: 'A round fruit.');
      expect(mine.all.map((w) => w.word), ['apple', 'Ephemeral', 'run'], reason: 'A to Z, whatever the capitals');
      expect(mine.byWord('EPHEMERAL')?.meaning, 'Lasting a very short time.\nLike a mayfly.');

      // Read again as at the next start.
      await mine.attach(tmp);
      expect(mine.all.map((w) => w.word), ['apple', 'Ephemeral', 'run']);
      expect((read(MyWords.fileName)['words'] as List).length, 3);

      // Changed: its meaning, then its word.
      final run = mine.byWord('run')!;
      await mine.put(word: 'run', meaning: 'To go quickly.', was: 'run');
      expect(mine.byWord('run')?.meaning, 'To go quickly.');
      expect(mine.byWord('run')?.added, run.added, reason: 'when it was added stays');
      expect(mine.byWord('run')?.edited, isNotNull);
      await mine.put(word: 'Run', meaning: 'To go quickly.', was: 'run');
      expect(mine.byWord('run')?.word, 'Run', reason: 'the same word, written anew');
      await mine.put(word: 'sprint', meaning: 'To run very fast.', was: 'Run');
      expect(mine.byWord('run'), isNull);
      expect(mine.byWord('sprint')?.meaning, 'To run very fast.');

      // Added again as a word already there: refused, that one left as it is.
      expect(mine.taken('APPLE'), isTrue);
      expect(mine.taken('apple', was: 'Apple'), isFalse, reason: 'the word being changed is not another');
      expect(await mine.put(word: 'APPLE', meaning: 'A tree.'), isNull);
      expect(mine.byWord('apple')?.word, 'apple');
      expect(mine.byWord('apple')?.meaning, 'A round fruit.');
      // Nor can another word be renamed to it.
      expect(await mine.put(word: 'apple', meaning: 'x', was: 'sprint'), isNull);
      expect(mine.byWord('sprint')?.meaning, 'To run very fast.');
      expect(mine.count, 3);

      // Taken out, and put back (Undo).
      final gone = await mine.remove('Sprint');
      expect(gone?.word, 'sprint');
      expect(mine.byWord('sprint'), isNull);
      expect(await mine.remove('sprint'), isNull);
      await mine.restore(gone!);
      await mine.attach(tmp);
      expect(mine.byWord('sprint')?.meaning, 'To run very fast.');
    });

    test('found as Look up finds a word: its punctuation gone, any capitals, a form it comes from', () async {
      final mine = MyWords.instance;
      await mine.attach(tmp);
      await mine.put(word: 'run', meaning: 'To move fast on foot.');
      await mine.put(word: 'study', meaning: 'To learn.');
      await mine.put(word: 'জল', meaning: 'Water.');
      expect(mine.find('“Running,”')?.word, 'run');
      expect(mine.find('RUNS')?.word, 'run');
      expect(mine.find('studies')?.word, 'study');
      expect(mine.find('জল।')?.word, 'জল');
      expect(mine.find('runner')?.word, 'run');
      expect(mine.find('rung'), isNull, reason: 'found: only the word, or a form it comes from');
      expect(mine.find('zyzzyva'), isNull);
      // Not found: the words near it, as a StarDict dictionary offers them.
      expect(mine.near('rung').map((w) => w.word), ['run']);
      expect(mine.near('studied').map((w) => w.word), isEmpty, reason: 'found as study: nothing "near"');
      expect(mine.near('stuck').map((w) => w.word), ['study']);
      expect(mine.near('zyzzyva'), isEmpty);
      expect(mine.startingWith('ST ').map((w) => w.word), ['study']);
      expect(mine.startingWith('r').map((w) => w.word), ['run']);
      expect(mine.startingWith(''), isEmpty);
    });

    test('a file that cannot be read is set aside, never written over', () async {
      File('${tmp.path}/${MyWords.fileName}').writeAsStringSync('{not json');
      await MyWords.instance.attach(tmp);
      expect(MyWords.instance.count, 0);
      expect(File('${tmp.path}/${MyWords.fileName}.broken').existsSync(), isTrue);
    });

    test('meanings joined once, whatever their spaces and capitals', () {
      expect(joinMeanings('A fruit.', 'A tree.'), 'A fruit.\n\nA tree.');
      expect(joinMeanings('A fruit.\n\nA tree.', 'a  TREE.'), 'A fruit.\n\nA tree.');
      expect(joinMeanings('', 'A tree.'), 'A tree.');
      expect(joinMeanings('A fruit.', ' '), 'A fruit.');
    });
  });

  group('among the dictionaries', () {
    final english = [
      plain('cat', 'A small furry animal.'),
      plain('run', 'To move fast on foot.'),
      plain('rung', 'A step of a ladder.'),
    ];

    /// One StarDict dictionary in the library's folder, and My words.
    Future<Dictionaries> attach() async {
      writeStarDict(Directory('${tmp.path}/dictionaries/english'), 'dict', english, name: 'English');
      final ds = Dictionaries.instance;
      await ds.attach(tmp);
      return ds;
    }

    test('first, always there, never removed; with no words, nothing to look in', () async {
      final ds = await attach();
      expect(ds.all.map((d) => '${d.name} ${d.words}'), ['My words 0', 'English 3']);
      expect(ds.all.first.mine, isTrue);
      expect(ds.enabled.map((d) => d.name), ['English']);
      await ds.remove(MyWords.id);
      expect(ds.all.first.mine, isTrue);

      // With only My words, and no words: nothing to look in.
      await ds.remove('english');
      expect(ds.state, DictionaryState.none);
      expect(ds.hasAny, isFalse);
      await MyWords.instance.put(word: 'run', meaning: 'Mine.');
      expect(ds.state, DictionaryState.ready);
      expect(ds.all.single.words, 1);
      await ds.setEnabled(MyWords.id, false);
      expect(ds.state, DictionaryState.allOff);
    });

    test('looked up in its place, offline, as the others are; moved, turned off, kept so', () async {
      final ds = await attach();
      await MyWords.instance.put(word: 'run', meaning: 'What I say it means.');
      await MyWords.instance.put(word: 'runway', meaning: 'Where planes land.');

      var hits = await ds.lookUp('“Running.”');
      expect([for (final h in hits) '${h.dictionary}: ${h.headword}'], ['My words: run', 'English: run']);
      expect(hits.first.mine, isTrue);
      expect(entryPlainText(hits.first.fields), 'What I say it means.');

      // Moved under English, and read again as at the next start.
      await ds.move(0, 1);
      await ds.attach(tmp);
      expect(ds.all.map((d) => d.name), ['English', 'My words']);
      expect(read(Dictionaries.listFile)['myWords'], {'at': 1, 'on': true});
      expect((read(Dictionaries.listFile)['dictionaries'] as List).map((d) => (d as Map)['id']), ['english'],
          reason: 'the list of StarDict ones stays as an older TomeVoice reads it');
      hits = await ds.lookUp('run');
      expect(hits.map((h) => h.dictionary), ['English', 'My words']);

      // A word neither has: My words offers the words near it, as English does.
      hits = await ds.lookUp('rungs');
      expect([for (final h in hits) '${h.dictionary}: ${h.headword}${h.close ? ' (near)' : ''}'],
          ['English: rung', 'My words: run (near)', 'My words: runway (near)']);
      expect(hits.where((h) => h.mine).every((h) => h.close), isTrue);

      // A word only My words has; and the search over every one.
      expect((await ds.lookUp('runways')).map((h) => h.headword), ['runway']);
      var found = await ds.search('run');
      expect([for (final w in found) '${w.dictionary}: ${w.headword}${w.exact ? '!' : ''}'],
          ['English: run!', 'English: rung', 'My words: run!', 'My words: runway']);
      final entry = await ds.entries(found[2]);
      expect(entryPlainText(entry.single.fields), 'What I say it means.');

      // Gone through from A to Z, and words that start so.
      final mine = ds.all.last;
      expect((await ds.browse(mine)).words.map((w) => w.headword), ['run', 'runway']);
      expect((await ds.browse(mine, from: 1, count: 5)).words.map((w) => w.headword), ['runway']);
      expect((await ds.startingWith(mine, 'RUNW')).map((w) => w.headword), ['runway']);

      // Turned off: not looked in, kept so at the next start.
      await ds.setEnabled(MyWords.id, false);
      await ds.attach(tmp);
      expect(ds.all.last.enabled, isFalse);
      expect((await ds.lookUp('run')).map((h) => h.dictionary), ['English']);
      found = await ds.search('runway');
      expect(found.where((w) => w.mine), isEmpty);
    });

    test('a word with no meaning yet says so', () async {
      final ds = await attach();
      await MyWords.instance.put(word: 'quixotic', meaning: '');
      final hits = await ds.lookUp('quixotic');
      expect(hits.single.mine, isTrue);
      expect(entryPlainText(hits.single.fields), Dictionaries.noMeaningYet);
    });

    test('a list from before My words puts it first', () async {
      writeStarDict(Directory('${tmp.path}/dictionaries/english'), 'dict', english, name: 'English');
      File('${tmp.path}/${Dictionaries.listFile}').writeAsStringSync(jsonEncode({
        'dictionaries': [
          {'id': 'english', 'name': 'English', 'words': 3, 'on': true},
        ],
      }));
      await Dictionaries.instance.attach(tmp);
      expect(Dictionaries.instance.all.map((d) => d.name), ['My words', 'English']);
    });
  });

  group('in a backup', () {
    late Directory root;
    late Directory staging;

    setUp(() {
      root = Directory('${tmp.path}/files')..createSync();
      staging = stagingDir(root)..createSync();
    });

    void put(Directory dir, String rel, Object json) {
      final f = File('${dir.path}/$rel')..createSync(recursive: true);
      f.writeAsStringSync(jsonEncode(json));
    }

    Map<String, Object?> word(String w, String meaning, String added) => {'word': w, 'meaning': meaning, 'added': added};

    StagedBackup staged() => StagedBackup(
          staging,
          BackupInfo(format: backupFormat, created: DateTime(2026, 12, 1), root: '/old/files', books: 0, chapters: true),
        );

    void stage() {
      staging.createSync(recursive: true);
      put(staging, 'library.json', {'books': []});
      put(staging, MyWords.fileName, {
        'version': 1,
        'words': [
          word('Run', 'To move fast on foot.', '2026-11-01T10:00:00.000Z'),
          word('cat', 'A pet.', '2026-10-01T10:00:00.000Z'),
          word('laconic', 'Using few words.', '2026-11-02T10:00:00.000Z'),
          word('empty', '', '2026-11-02T10:00:00.000Z'),
        ],
      });
    }

    setUp(() {
      put(root, MyWords.fileName, {
        'version': 1,
        'words': [
          word('run', 'to move  fast on foot.', '2026-11-10T10:00:00.000Z'),
          word('cat', 'A small furry animal.', '2026-11-10T10:00:00.000Z'),
        ],
      });
      stage();
    });

    test('is in it: not a file kept on the phone', () {
      expect(keptOnPhone.contains(MyWords.fileName), isFalse);
    });

    test('Add keeps both: a word not here comes, a meaning that differs goes under this one', () async {
      final report = await addToLibrary(root, staged());
      expect(report.myWords, 3, reason: 'laconic and empty came, cat gained a meaning; run says the same');
      expect(addSummary(report), contains('3 words to My words'));
      final mine = MyWords.instance;
      await mine.attach(root);
      expect(mine.all.map((w) => w.word), ['cat', 'empty', 'laconic', 'run']);
      expect(mine.byWord('run')?.meaning, 'to move  fast on foot.', reason: 'the same meaning, not added twice');
      expect(mine.byWord('run')?.word, 'run', reason: 'spelled as here');
      expect(mine.byWord('cat')?.meaning, 'A small furry animal.\n\nA pet.');
      expect(mine.byWord('cat')?.added, DateTime.utc(2026, 10, 1, 10), reason: 'kept since the earlier of the two');
      expect(mine.byWord('empty')?.meaning, '', reason: 'a word kept with no meaning yet comes too');

      // The same backup added again adds nothing.
      stage();
      final again = await addToLibrary(root, staged());
      expect(again.myWords, 0);
      expect(addSummary(again), 'Nothing new to add from the backup.');
    });

    test('a phone with none takes the whole of it', () async {
      File('${root.path}/${MyWords.fileName}').deleteSync();
      final report = await addToLibrary(root, staged());
      expect(report.myWords, 4);
      await MyWords.instance.attach(root);
      expect(MyWords.instance.all.map((w) => w.word), ['cat', 'empty', 'laconic', 'Run']);
    });

    test('Replace replaces', () async {
      await replaceLibrary(root, staged());
      await MyWords.instance.attach(root);
      expect(MyWords.instance.all.map((w) => '${w.word}: ${w.meaning}'),
          ['cat: A pet.', 'empty: ', 'laconic: Using few words.', 'Run: To move fast on foot.']);
    });
  });

  group('the screens', () {
    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
    }

    /// Waits on the files being written (real time) and the screen (test
    /// time) until [f] shows.
    Future<void> until(WidgetTester tester, Finder f) async {
      for (var i = 0; i < 300; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
        if (f.evaluate().isNotEmpty) break;
      }
      expect(f, findsWidgets);
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> write(WidgetTester tester, String label, String text) =>
        tester.enterText(find.widgetWithText(TextField, label), text);

    testWidgets('Settings > Dictionaries > My words: add a word, read it, take it out and back; Look up finds it',
        (tester) async {
      await tester.runAsync(() => Dictionaries.instance.attach(tmp));
      phone(tester);
      await tester.pumpWidget(const MaterialApp(home: DictionariesScreen()));
      await tester.pump();
      expect(find.text('My words'), findsOneWidget);
      expect(find.text('No words yet'), findsOneWidget);
      expect(find.byTooltip('Remove'), findsNothing, reason: 'My words is never removed');
      expect(find.byTooltip('Look up a word'), findsNothing, reason: 'nothing to look in yet');

      // Opened: none yet, and how to add one.
      await tester.tap(find.text('My words'));
      await settle(tester);
      expect(find.textContaining('No words yet. Add a word and what it means'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Add a word'));
      await settle(tester);
      expect(find.widgetWithText(FilledButton, 'Save'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save')).onPressed, isNull,
          reason: 'nothing to save yet');
      await write(tester, 'Word', 'run');
      await write(tester, 'What it means', 'To move fast on foot.\nAs a deer does.');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await until(tester, find.text('Saved “run” in My words.'));
      await settle(tester);
      expect(find.text('run'), findsOneWidget);
      expect(find.text('1 WORD'), findsOneWidget);

      // Tapped: what it means, to edit or take out.
      await tester.tap(find.text('run'));
      await settle(tester);
      expect(find.text('To move fast on foot.\nAs a deer does.'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Delete'));
      await until(tester, find.text('“run” taken out of My words.'));
      await settle(tester);
      expect(find.text('run'), findsNothing);
      await tester.tap(find.text('Undo'));
      await until(tester, find.text('run'));
      expect(MyWords.instance.byWord('run'), isNotNull);

      // Added again: refused, with that word offered to edit instead.
      await tester.tap(find.byTooltip('Add a word'));
      await settle(tester);
      await write(tester, 'Word', 'RUN');
      await tester.pump();
      expect(find.text('“run” is in My words already.'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save')).onPressed, isNull,
          reason: 'never the same word twice');
      await tester.tap(find.text('Edit “run”'));
      await tester.pump();
      expect(find.text('Edit “run”'), findsOneWidget, reason: 'now the sheet edits that word');
      expect(find.text('To move fast on foot.\nAs a deer does.'), findsOneWidget, reason: 'its own meaning');
      await tester.tap(find.text('Cancel'));
      await settle(tester);

      // Edited from its sheet.
      await tester.tap(find.text('run'));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Edit'));
      await settle(tester);
      expect(find.text('Edit “run”'), findsOneWidget);
      await write(tester, 'What it means', 'To move fast on foot.');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await until(tester, find.text('Saved “run” in My words.'));
      expect(MyWords.instance.byWord('run')?.meaning, 'To move fast on foot.');

      // Back on the list, and every dictionary searched: "running" finds it.
      await tester.tap(find.byTooltip('Back'));
      await settle(tester);
      expect(find.text('1 word of your own'), findsOneWidget);
      await tester.tap(find.byTooltip('Look up a word'));
      await settle(tester);
      expect(find.text('IN MY WORDS'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'running');
      await until(tester, find.text('run'));
      await tester.tap(find.text('run'));
      await until(tester, find.text('To move fast on foot.'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    });

    /// A button that opens Look up for [word], as a book does.
    Future<void> openLookUp(WidgetTester tester, String word) async {
      phone(tester);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => unawaited(showLookUpSheet(context, word: word)),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await settle(tester);
    }

    testWidgets('Look up: a word of My words answers, and its meaning can be edited', (tester) async {
      await tester.runAsync(() async {
        await Dictionaries.instance.attach(tmp);
        await MyWords.instance.put(word: 'run', meaning: 'To move fast on foot.');
      });
      await openLookUp(tester, '“Running,”');
      expect(find.text('Running'), findsOneWidget);
      expect(find.text('MY WORDS'), findsOneWidget);
      expect(find.text('To move fast on foot.'), findsOneWidget);
      expect(find.text('Edit your meaning'), findsOneWidget);
      expect(find.textContaining('to My words'), findsNothing);
    });

    testWidgets('Look up: a word none has is added to My words from the sheet, and then shows', (tester) async {
      await tester.runAsync(() => Dictionaries.instance.attach(tmp));
      await openLookUp(tester, 'Zyzzyva.');
      // Nothing to look in yet: how to add a dictionary, or this word.
      expect(find.textContaining('Or add this word'), findsOneWidget);
      await tester.tap(find.text('Add “Zyzzyva” to My words'));
      await settle(tester);
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Word')).controller!.text, 'Zyzzyva');
      await write(tester, 'What it means', 'A tropical weevil.');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      // Kept (its file written), the editor goes and the sheet looks again:
      // My words answers. (Until then the editor's own field and its
      // "MY WORDS" heading would be found too.)
      await until(tester, find.text('Edit your meaning'));
      await settle(tester);
      expect(find.widgetWithText(FilledButton, 'Save'), findsNothing);
      expect(find.text('A tropical weevil.'), findsOneWidget);
      expect(find.text('MY WORDS'), findsOneWidget);
      expect(find.textContaining('to My words'), findsNothing);
      expect(MyWords.instance.byWord('zyzzyva')?.word, 'Zyzzyva');
    });

    testWidgets("Look up: a word a dictionary has offers the reader's own meaning", (tester) async {
      phone(tester);
      DictionaryHit hit(String d, String w, String m) => DictionaryHit(dictionary: d, headword: w, fields: [DictField('m', m)]);
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => unawaited(showLookUpSheet(
                  context,
                  word: 'running',
                  lookUp: (_) async => [hit('English', 'run', 'To move fast.')],
                  state: DictionaryState.ready,
                )),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await settle(tester);
      expect(find.text('Add your own meaning'), findsOneWidget);
      await tester.tap(find.text('Add your own meaning'));
      await settle(tester);
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Word')).controller!.text, 'run',
          reason: 'the word the dictionary has, not the form met');
    });
  });
}
