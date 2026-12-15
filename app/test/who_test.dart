// Who or what is "…": the book's memory first; when it has nothing, the
// name the held word is probably part of ("Six Finger", "the Nine"), to
// widen, narrow or type, then asked of the AI (no spoilers) or searched on
// the web (may spoil). Offered with or without a key.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/ai/memory/chapter_notes.dart';
import 'package:tomevoice_spike/ai/memory/graph.dart';
import 'package:tomevoice_spike/ai/memory/memory_db.dart';
import 'package:tomevoice_spike/ai/talk/answer_pack.dart';
import 'package:tomevoice_spike/ai/talk/name_card.dart';
import 'package:tomevoice_spike/ai/talk/phrase.dart';
import 'package:tomevoice_spike/ai/talk/phrase_highlight.dart';
import 'package:tomevoice_spike/ai/talk/who_sheet.dart';
import 'package:tomevoice_spike/library_store.dart' show specimenBook;
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/reader_screen.dart';
import 'package:tomevoice_spike/reader_sheets.dart';
import 'package:tomevoice_spike/speech_service.dart';

const _channel = MethodChannel('tomevoice/tts');

String _guess(String sentence, String word) => guessPhrase(sentence, word).text;

/// Whether the hold menu offers "Who or what is …?" for [word] held in
/// [sentence].
bool _offered(String sentence, String word, {List<String> around = const [], bool known = false}) =>
    namesSomething(guessPhrase(sentence, word), around: around, known: known);

/// A memory that knows "Six Finger" (also "Six") and "the Nine".
String _memory(Directory tmp) {
  final path = '${tmp.path}/memory.db';
  final m = MemoryDb.open(path);
  final g = BookGraph(m);
  m.indexChapter(
    ch: 0,
    section: 0,
    title: 'Chapter 1',
    hash: 'h0',
    chunks: const [TextChunk(start: MemoryPlace(chapter: 0, section: 0), text: 'Six Finger met the Nine.')],
  );
  g.apply(
    const ChapterNotes(chapter: 0, summary: 'Six Finger meets the Nine.', entities: [
      NoteEntity(ref: 'new:Six Finger', kind: 'person', name: 'Six Finger'),
      NoteEntity(ref: 'new:the Nine', kind: 'group', name: 'the Nine'),
    ], facts: [
      NoteFact(of: 'new:Six Finger', attr: 'trade', value: 'thief', at: 1),
      NoteFact(of: 'new:the Nine', attr: 'number', value: 'nine of them', at: 1),
    ]),
    const [MemoryPlace(chapter: 0, section: 0)],
    <String, int>{},
  );
  m.close();
  return path;
}

FoundCard _card(String name) => (name: name, items: [PackItem('Card: $name', '$name, as known so far.')]);

void main() {
  group('the name a held word is part of', () {
    test('a lone small word held by chance is not asked about, even one the memory knows', () {
      for (final w in ['of', 'the', 'The', 'and', 'was', 'him', 'into', 'very']) {
        expect(namesSomething(PhraseSpan.alone(w)), isFalse, reason: w);
        expect(namesSomething(PhraseSpan.alone(w), known: true), isFalse, reason: w);
      }
      expect(_offered('He spoke of the Nine.', 'of'), isFalse);
      expect(namesSomething(PhraseSpan.alone('')), isFalse);
    });

    test('a word written small is no name', () {
      expect(_offered('The door was fixed at last.', 'fixed'), isFalse);
      expect(_offered('the man with six finger came.', 'six'), isFalse);
      expect(_offered('They crossed the castles.', 'castles'), isFalse);
      expect(_offered('Nothing here.', 'weaver'), isFalse, reason: 'not in the sentence, and small');
    });

    test('a capital inside the sentence is a name, and so is the guess round it', () {
      expect(_offered('Then Sunny left the room.', 'Sunny'), isTrue);
      expect(_offered('When I saw Six Finger, I ran.', 'Finger'), isTrue);
      expect(_offered('Then the Nine came down.', 'Nine'), isTrue);
      expect(_offered('“Come,” Sunny said.', 'Sunny'), isTrue);
      expect(_offered('They work for NASA now.', 'NASA'), isTrue);
      expect(_offered('Nothing here.', 'Weaver'), isTrue, reason: 'not in the sentence, with a capital');
      // Opening the sentence, but with a second capital after it.
      expect(_offered('Six Finger walked into the hall.', 'Six'), isTrue);
      expect(_offered('The Nine stood still.', 'Nine'), isTrue);
      expect(_offered('Lord of Mysteries is long.', 'Lord'), isTrue);
    });

    test('a capital that only opens the sentence is a name when the sentences near write it so', () {
      expect(_offered('Pack my box with five dozen liquor jugs.', 'Pack'), isFalse);
      expect(_offered('“Fixed,” she said.', 'Fixed'), isFalse);
      expect(_offered('Pack my box.', 'Pack', around: ['He shouldered his pack.']), isFalse);
      expect(_offered('Sunny walked on.', 'Sunny'), isFalse, reason: 'nothing near tells');
      expect(_offered('Sunny walked on.', 'Sunny', around: ['Nephis looked at Sunny.', "It was Sunny's turn."]),
          isTrue);
      expect(_offered('He went home. Sunny stayed.', 'Sunny', around: ['Nephis looked at Sunny.']), isTrue);
      // A name that is a word too: written small more often, not asked.
      expect(_offered('Rose looked up.', 'Rose', around: ['The sun rose.', 'It rose again.', 'He saw Rose.']), isFalse);
      expect(_offered('Rose looked up.', 'Rose', around: ['The sun rose.', 'He saw Rose.', 'They met Rose.']), isTrue);
      // Capitals that only open other sentences tell nothing.
      expect(_offered('Pack my box.', 'Pack', around: ['Pack it up.', 'Pack the rest.']), isFalse);
    });

    test('a name the memory knows is asked about, though written small', () {
      expect(_offered('They feared the guild.', 'guild'), isFalse);
      expect(_offered('They feared the guild.', 'guild', known: true), isTrue);
    });

    test('a script with no capitals, or a number, is asked about as before', () {
      // Bengali: "he went home".
      expect(_offered('সে বাড়ি গেল।', 'বাড়ি'), isTrue);
      expect(_offered('他去了北京。', '北京'), isTrue);
      expect(_offered('Room 101 was empty.', '101'), isTrue);
    });

    test('capitalised words next to it join it', () {
      expect(_guess('Six Finger walked into the hall.', 'Finger'), 'Six Finger');
      expect(_guess('Six Finger walked into the hall.', 'Six'), 'Six Finger');
      expect(_guess('When I saw Six Finger, I ran.', 'Finger'), 'Six Finger');
      expect(_guess('Changing Star of the Immortal Flame clan rose.', 'Star'), 'Changing Star of the Immortal Flame');
    });

    test('"of" between two capitals, and a title with its full stop', () {
      expect(_guess('He read Lord of Mysteries today.', 'Mysteries'), 'Lord of Mysteries');
      expect(_guess('He read Lord of Mysteries today.', 'Lord'), 'Lord of Mysteries');
      expect(_guess('Mr. Darcy smiled at her.', 'Darcy'), 'Mr. Darcy');
      expect(_guess('He spoke of Sunny.', 'Sunny'), 'Sunny', reason: 'a lone "of" before is no part of it');
    });

    test('"the" just before goes with the name', () {
      expect(_guess('Then the Nine came down from the hill.', 'Nine'), 'the Nine');
      expect(_guess('The Nine stood still.', 'Nine'), 'The Nine');
    });

    test('a capital that only opens the sentence is not glued on', () {
      expect(_guess('Then Sunny left the room.', 'Sunny'), 'Sunny');
      expect(_guess('Yesterday Sunny left.', 'Sunny'), 'Sunny');
      expect(_guess('He went home. Sunny stayed.', 'Sunny'), 'Sunny');
      expect(_guess('Sunny walked on.', 'Sunny'), 'Sunny', reason: 'a name may open the sentence');
    });

    test("possessives, quotes and stops are left out; a word ending 's ends the name", () {
      expect(_guess("Sunny's sword shone.", "Sunny's"), 'Sunny');
      expect(_guess("Sunny’s sword shone.", "Sunny’s"), 'Sunny');
      expect(_guess("She feared Sunny's Shadow most.", 'Shadow'), 'Shadow');
      expect(_guess('“Six Finger,” she said.', 'Finger'), 'Six Finger');
      expect(_guess('It was Nephis.', 'Nephis'), 'Nephis');
    });

    test('a word with no capital is looked up alone, and widened by hand', () {
      final g = guessPhrase('the man with six finger came.', 'six');
      expect(g.text, 'six');
      expect(g.canDropFirst, isFalse);
      expect(g.canDropLast, isFalse);
      final wider = g.addAfter();
      expect(wider.text, 'six finger');
      expect(wider.addBefore().text, 'with six finger');
      expect(wider.dropFirst().text, 'finger');
      expect(wider.dropLast().text, 'six');
    });

    test('a word tapped in the sentence takes the words up to it in; one inside changes nothing', () {
      final g = guessPhrase('the man with six finger came.', 'six');
      expect(g.extendTo(4).text, 'six finger');
      expect(g.extendTo(1).text, 'man with six');
      expect(g.extendTo(3).text, 'six');
      expect(g.extendTo(99).text, 'six');
    });

    testWidgets('the sentence is shown with what will be looked up lit, and grows as a word is tapped', (tester) async {
      late PhraseSpan span;
      span = guessPhrase('Then Six Finger smiled at Mira.', 'Finger');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SizedBox(
              width: 800,
              child: PhraseInSentence(span: span, onTapWord: (i) => setState(() => span = span.extendTo(i))),
            ),
          ),
        ),
      ));
      expect(span.text, 'Six Finger');
      expect(find.text('Then Six Finger smiled at Mira.'), findsOneWidget);
      // The last word, "Mira", tapped (the test font's letters are as wide
      // as the font is tall: "Mira" starts 26 letters in): the mark runs out
      // to it.
      final box = tester.getRect(find.byType(PhraseInSentence));
      await tester.tapAt(Offset(box.left + 28 * 16, box.top + 8));
      await tester.pumpAndSettle();
      expect(span.text, 'Six Finger smiled at Mira');
    });

    test('at the edges of the sentence nothing more is added', () {
      final first = guessPhrase('Sunny left.', 'Sunny');
      expect(first.canAddBefore, isFalse);
      expect(first.addBefore().text, 'Sunny');
      final last = guessPhrase('Sunny left', 'left');
      expect(last.canAddAfter, isFalse);
      expect(last.addAfter().text, 'left');
      expect(last.addBefore().text, 'Sunny left');
    });

    test('a word the sentence does not have is looked up as it is', () {
      final g = guessPhrase('Nothing here.', 'Weaver');
      expect(g.text, 'Weaver');
      expect(g.canAddBefore || g.canAddAfter || g.canDropFirst || g.canDropLast, isFalse);
    });

    test('the web search and the question', () {
      expect(webSearchUrl('the Nine', 'Shadow Slave'),
          'https://www.google.com/search?q=%22the+Nine%22+Shadow+Slave');
      expect(webSearchUrl('the Nine', null), 'https://www.google.com/search?q=%22the+Nine%22');
      final q = whoQuestion('Six Finger', 'Six Finger walked in.');
      expect(q, contains('"Six Finger"'));
      expect(q, contains('Six Finger walked in.'));
      expect(q, contains('nothing from later'));
    });
  });

  group('the memory', () {
    late Directory tmp;
    setUp(() => tmp = Directory.systemTemp.createTempSync('tv_who'));
    tearDown(() {
      try {
        tmp.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may still hold a file.
      }
    });

    test('a name of more than one word is found whole, from any of its words or all of them', () {
      final path = _memory(tmp);
      expect(findCard(path, 'Finger', 'Six Finger walked in.', null)!.name, 'Six Finger');
      expect(findCard(path, 'six finger', 'the man with six finger came.', null)!.name, 'Six Finger');
      expect(findCard(path, 'the Nine', 'They feared the Nine.', null)!.name, 'the Nine');
      expect(findCard(path, 'Nine', 'They feared the Nine.', null)!.name, 'the Nine');
      expect(findCard(path, 'finger', 'A finger pointed.', null), isNull);
    });

    test('whether it knows a name, written small, for the hold menu to ask about it', () {
      final path = _memory(tmp);
      expect(memoryNames(path, 'six', 'the man with six finger came.'), isTrue);
      expect(memoryNames(path, 'finger', 'the man with six finger came.'), isTrue);
      expect(memoryNames(path, 'nine', 'they feared the nine.'), isTrue);
      expect(memoryNames(path, 'finger', 'A finger pointed.'), isFalse, reason: 'no name it knows round it');
      expect(memoryNames(path, 'fixed', 'The door was fixed.'), isFalse);
      expect(memoryNames('${tmp.path}/none.db', 'six', 'six finger came.'), isFalse, reason: 'no memory');
    });

    test('asked while the menu is open: a yes comes in, a yes after it closed is dropped, one ask at a time',
        () async {
      final first = Completer<bool>();
      final open = NameAsk(() => first.future);
      expect(open.known.value, isFalse, reason: 'nothing waits on it');
      var asked = false;
      final meanwhile = NameAsk(() async => asked = true);
      expect(asked, isFalse, reason: 'not asked while another ask is out');
      first.complete(true);
      await pumpEventQueue();
      expect(open.known.value, isTrue);
      expect(meanwhile.known.value, isFalse);

      final after = Completer<bool>();
      final closed = NameAsk(() => after.future);
      closed.close();
      after.complete(true);
      await pumpEventQueue();
      expect(closed.known.value, isFalse, reason: 'the menu had gone');

      expect(NameAsk(null).known.value, isFalse);
      final failed = Completer<bool>();
      final broke = NameAsk(() => failed.future);
      failed.completeError(StateError('busy'));
      await pumpEventQueue();
      expect(broke.known.value, isFalse);
      // And the next one is asked again.
      var again = false;
      NameAsk(() async => again = true);
      expect(again, isTrue);
    });
  });

  group('the sheet', () {
    Future<WhoPick?> Function() open(WidgetTester tester, PhraseSpan guess,
        {bool ai = false, bool memory = false, Future<FoundCard?> Function(String)? lookUp}) {
      WhoPick? picked;
      var done = false;
      return () async {
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(useMaterial3: true, brightness: Brightness.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  picked = await showWhoSheet(context, guess: guess, ai: ai, memory: memory, lookUp: lookUp);
                  done = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ));
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        return done ? picked : null;
      };
    }

    testWidgets('without the AI: a web search only, and a line on what a key would add', (tester) async {
      await open(tester, guessPhrase('Six Finger walked in.', 'Six'))();
      expect(find.text('Who or what is it?'), findsOneWidget);
      expect(find.text('This book has no memory to look in'.toUpperCase()), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Six Finger'), findsOneWidget);
      expect(find.text('Search the web (may spoil)'), findsOneWidget);
      expect(find.text('Ask the AI (no spoilers)'), findsNothing);
      expect(find.textContaining('With an AI key'), findsOneWidget);
    });

    testWidgets('with the AI: both, and the pick carries the words as they stand', (tester) async {
      WhoPick? picked;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => picked = await showWhoSheet(context,
                  guess: guessPhrase('the man with six finger came.', 'six'), ai: true, memory: false),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Ask the AI (no spoilers)'), findsOneWidget);
      expect(find.text('Search the web (may spoil)'), findsOneWidget);
      expect(find.textContaining('With an AI key'), findsNothing);

      // Widen: the word after, then the word before; narrow the start again.
      await tester.tap(find.byTooltip('Add the word after'));
      await tester.pump();
      expect(find.widgetWithText(TextField, 'six finger'), findsOneWidget);
      await tester.tap(find.byTooltip('Add the word before'));
      await tester.pump();
      expect(find.widgetWithText(TextField, 'with six finger'), findsOneWidget);
      await tester.tap(find.byTooltip('Drop the first word'));
      await tester.pump();
      expect(find.widgetWithText(TextField, 'six finger'), findsOneWidget);

      await tester.tap(find.text('Ask the AI (no spoilers)'));
      await tester.pumpAndSettle();
      expect(picked?.choice, WhoChoice.ai);
      expect(picked?.phrase, 'six finger');
    });

    testWidgets('typed words are what is searched', (tester) async {
      WhoPick? picked;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async =>
                  picked = await showWhoSheet(context, guess: guessPhrase('Nine came.', 'Nine'), ai: false, memory: false),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'the Nine of Ravenheart');
      await tester.pump();
      expect(find.textContaining('"the Nine of Ravenheart"'), findsOneWidget, reason: 'the search line names them');
      await tester.tap(find.text('Search the web (may spoil)'));
      await tester.pumpAndSettle();
      expect(picked?.choice, WhoChoice.web);
      expect(picked?.phrase, 'the Nine of Ravenheart');
    });

    testWidgets('with a memory, the words as changed are looked for again, and its card offered', (tester) async {
      WhoPick? picked;
      final asked = <String>[];
      Future<FoundCard?> lookUp(String p) async {
        asked.add(p);
        return p == 'six finger' ? _card('Six Finger') : null;
      }

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => picked = await showWhoSheet(context,
                  guess: guessPhrase('the man with six finger came.', 'six'), ai: false, memory: true, lookUp: lookUp),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text("The book's memory has nothing on it yet".toUpperCase()), findsOneWidget);
      expect(find.textContaining('Open its card'), findsNothing);

      await tester.tap(find.byTooltip('Add the word after'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(asked, isEmpty, reason: 'it waits for the words to settle');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(asked, ['six finger']);
      expect(find.text('Open its card: Six Finger'), findsOneWidget);

      await tester.tap(find.text('Open its card: Six Finger'));
      await tester.pumpAndSettle();
      expect(picked?.choice, WhoChoice.card);
      expect(picked?.card?.name, 'Six Finger');
    });
  });

  group('asking from the reader', () {
    Future<void> openFrom(WidgetTester tester,
        {required Future<FoundCard?> Function(String)? lookUp,
        void Function(String)? onAsk,
        Future<bool> Function(String)? openUrl,
        String sentence = 'Six Finger walked into the hall.',
        String word = 'Six'}) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showNameCard(
                context,
                memoryPath: null,
                word: word,
                sentence: sentence,
                line: 0,
                searchTitle: 'Shadow Slave',
                onAsk: onAsk,
                openUrl: openUrl,
                lookUp: lookUp,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('a name the memory knows opens its card at once', (tester) async {
      await openFrom(tester, lookUp: (p) async => p == 'Six' ? _card('Six Finger') : null);
      expect(find.text('Six Finger'), findsOneWidget);
      expect(find.text('Six Finger, as known so far.'), findsOneWidget);
      expect(find.text('Who or what is it?'), findsNothing);
    });

    testWidgets('the memory knows the whole name only: found by the guess', (tester) async {
      final asked = <String>[];
      await openFrom(tester, lookUp: (p) async {
        asked.add(p);
        return p == 'Six Finger' ? _card('Six Finger') : null;
      });
      expect(asked, ['Six', 'Six Finger']);
      expect(find.text('Six Finger, as known so far.'), findsOneWidget);
    });

    testWidgets('nothing in the memory: the sheet; Ask the AI asks Talk with the words and the sentence',
        (tester) async {
      String? question;
      await openFrom(tester, lookUp: (_) async => null, onAsk: (q) => question = q);
      expect(find.text('Who or what is it?'), findsOneWidget);
      await tester.tap(find.text('Ask the AI (no spoilers)'));
      await tester.pumpAndSettle();
      expect(question, whoQuestion('Six Finger', 'Six Finger walked into the hall.'));
    });

    testWidgets('no memory and no key: the web search, with the book named', (tester) async {
      final opened = <String>[];
      await openFrom(tester, lookUp: null, openUrl: (u) async {
        opened.add(u);
        return true;
      });
      expect(find.text('This book has no memory to look in'.toUpperCase()), findsOneWidget);
      expect(find.text('Ask the AI (no spoilers)'), findsNothing);
      await tester.tap(find.text('Search the web (may spoil)'));
      await tester.pumpAndSettle();
      expect(opened, [webSearchUrl('Six Finger', 'Shadow Slave')]);
    });

    testWidgets('with a memory that has nothing on the word, the sheet opens: the look-up carries no callback',
        (tester) async {
      final dir = Directory.systemTemp.createTempSync('tv_who_mem');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = MemoryDb.pathIn(dir.path);
      MemoryDb.open(path).close();
      // A callback holding what no isolate may be sent (the reader's own
      // callbacks hold its screen): the look-up used to carry it, and failed.
      final port = ReceivePort();
      addTearDown(port.close);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showNameCard(
                context,
                memoryPath: path,
                word: 'answer',
                sentence: 'Mr. Bennet made no answer.',
                line: null,
                searchTitle: null,
                onAsk: (q) => port.sendPort.send(q),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      for (var i = 0; i < 400 && find.text('Who or what is it?').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('Who or what is it?'), findsOneWidget);
    });

    testWidgets('the sentence menu offers it with no key, named by the guessed name', (tester) async {
      String? picked;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => picked = await showSentenceActions(
                context,
                sentence: 'Then the Nine came down.',
                word: 'Nine',
                web: false,
                onSaveAsAudio: () {},
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Who or what is'), findsNothing, reason: 'under More');
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Explain this'), findsNothing, reason: 'that one needs the AI');
      expect(find.text('Who or what is "the Nine"?'), findsOneWidget);
      expect(find.text('Search the web for it'), findsOneWidget);
      await tester.tap(find.text('Who or what is "the Nine"?'));
      await tester.pumpAndSettle();
      expect(picked, 'who');
    });

    // The menu for "guild", held: the memory's yes given once the sheet is
    // up, on a screen [height] tall. More is shut: not one row moves, the
    // name is lit in the sentence, and the row waits under More.
    Future<void> lateYes(WidgetTester tester, {required double height, required bool scrolls}) async {
      tester.view.physicalSize = Size(800, height);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final known = ValueNotifier(false);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSentenceActions(
                context,
                sentence: 'They feared the guild.',
                word: 'guild',
                web: false,
                memory: true,
                known: known,
                onSaveAsAudio: () {},
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Read from here'), findsOneWidget, reason: 'it opens at once');
      expect(find.textContaining('Who or what is'), findsNothing);
      expect(tester.widget<PhraseInSentence>(find.byType(PhraseInSentence)).lit, isFalse);
      final scroll = tester
          .state<ScrollableState>(find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first)
          .position;
      expect(scroll.maxScrollExtent > 0, scrolls, reason: 'the sheet as tall as the screen, or not');
      final rows = ['Read from here', 'Save as a quote', 'Bookmark here', 'Copy', 'More'];
      final before = {for (final r in rows) r: tester.getRect(find.text(r))};

      known.value = true;
      await tester.pump();
      await tester.pump();
      expect(tester.widget<PhraseInSentence>(find.byType(PhraseInSentence)).lit, isTrue);
      expect(find.textContaining('Who or what is'), findsNothing, reason: 'it waits under More');
      for (final r in rows) {
        expect(tester.getRect(find.text(r)), before[r], reason: r);
      }

      await tester.ensureVisible(find.text('More'));
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
      expect(find.text('Who or what is "guild"?'), findsOneWidget);
      expect(find.text('Look up "guild"'), findsOneWidget, reason: 'the word can still be looked up');
    }

    testWidgets('the sentence menu opens at once without it for a word written small; the late yes moves no row',
        (tester) => lateYes(tester, height: 3000, scrolls: false));

    // The short menu fills a screen this low, and scrolls.
    testWidgets('on a screen the menu fills, the late yes moves no row either',
        (tester) => lateYes(tester, height: 260, scrolls: true));
  });

  group('in the reader', () {
    late Directory tmp;
    final opened = <String>[];

    setUp(() {
      MarkStore.instance.reset();
      ListeningPrefs.reset();
      SpeechService.resetQueue();
      opened.clear();
      tmp = Directory.systemTemp.createTempSync('tv_who_reader');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
        if (call.method == 'openUrl') {
          opened.add((call.arguments as Map)['url'] as String);
          return true;
        }
        return switch (call.method) {
          'launchArgs' => <String, Object?>{},
          'listEngines' => [
              {'name': 'com.google.android.tts', 'label': 'Google TTS'},
            ],
          'listVoices' => [
              {'name': 'en-gb-x-gba-local', 'locale': 'en-GB', 'quality': 300, 'networkRequired': false, 'installed': true},
            ],
          'outputDir' => tmp.path,
          'playerPosition' => 0,
          'playerEnqueue' => 0,
          _ => null,
        };
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
      try {
        tmp.deleteSync(recursive: true);
      } on FileSystemException {
        // Best effort.
      }
    });

    // The book in the reader, on a phone-sized screen, held on the first
    // letters of [word] (in its first paragraph, so on screen above the
    // player: the test font's letters are as wide as they are tall, and a
    // third paragraph already lies under the player). The menu is open.
    Future<void> holdIn(WidgetTester tester, Book book, String word) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: ReaderScreen(layout: ReadingLayout.build(book))));
      await tester.pumpAndSettle();
      final para = tester.renderObject<RenderParagraph>(find.textContaining(word).first);
      final start = para.text.toPlainText().indexOf(word);
      final box = para.getBoxesForSelection(TextSelection(baseOffset: start, extentOffset: start + 2)).first;
      await tester.longPressAt(para.localToGlobal(box.toRect().center));
      await tester.pumpAndSettle();
      expect(find.text('Read from here'), findsOneWidget, reason: 'the hold opened the menu');
      // Who or what waits under More.
      await tester.tap(find.text('More'));
      await tester.pumpAndSettle();
    }

    Future<void> finish(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 10));
    }

    testWidgets('holding a word that only opens its sentence with a capital does not offer it', (tester) async {
      await holdIn(tester, specimenBook(), 'Pack my box');
      expect(find.textContaining('Who or what is'), findsNothing);
      await finish(tester);
    });

    testWidgets('with no key and no memory, holding a name offers it and searches the web', (tester) async {
      final book = ingestString('Then Sunny left the room. Pack my box with five dozen liquor jugs.', title: 'Names');
      await holdIn(tester, book, 'Sunny');
      expect(find.text('Who or what is "Sunny"?'), findsOneWidget);
      expect(find.text('Explain this'), findsNothing);
      await tester.tap(find.text('Who or what is "Sunny"?'));
      await tester.pumpAndSettle();
      expect(find.text('Ask the AI (no spoilers)'), findsNothing);
      await tester.tap(find.text('Search the web (may spoil)'));
      await tester.pumpAndSettle();
      expect(opened, hasLength(1));
      expect(opened.single, startsWith('https://www.google.com/search?q=%22Sunny%22'));
      await finish(tester);
    });
  });
}
