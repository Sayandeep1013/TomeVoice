// The reader's own rules for the voice, past single words: find-and-replace
// rules written as regular expressions (with ready-made ones to pick, a
// preview before saving, and patterns that could stall the voice refused),
// and "don't read lines like this" in every book, for one book or every
// one. Only what is said changes: the page, the highlight and every place
// stay as they were.

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/listening_session.dart';
import 'package:tomevoice_spike/neural_voices.dart' show wavBytes;
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/pronunciation_list.dart';
import 'package:tomevoice_spike/reading_rules.dart';
import 'package:tomevoice_spike/rules_screen.dart';
import 'package:tomevoice_spike/scheduler.dart';
import 'package:tomevoice_spike/speech_service.dart';

const _chapter = r'\bCh\.?\s*(\d+)\b';

/// A long paragraph of story with one sentence about Patreon in it.
const _longParagraph = 'Rhea walked the length of the wall twice before the sun was up, counting the guards '
    'and the gaps between their torches, and only when she was sure of every one did she climb. '
    'Thanks to everyone on Patreon for the early chapters. '
    'The stones were cold and wet under her hands, and twice her boot slipped on the moss, but she '
    'reached the top without a sound and lay flat in the shadow of the parapet to wait for the bell.';

/// An ebook's chapter: a short line asking for support, story, the long
/// paragraph, and a scanner's page header.
const _html = '''
<h2>Chapter 1</h2>
<p>Support the author on Patreon for early chapters!</p>
<p>The gate opened at dawn. Rhea walked through it.</p>
<p>$_longParagraph</p>
<p>Scanned by Archive Team, page 12</p>
<p>Ch. 2 begins at the river.</p>
''';

Book _book() => assembleBook(
      id: 'keep',
      metadata: const BookMetadata(title: 'The Iron Keep'),
      sections: [(title: 'Chapter 1', blocks: blocksFromHtml(_html))],
      source: SourceKind.epub,
    );

Speakable _unit(String text, {List<TextStretch> silent = const []}) => Speakable(
      sectionIndex: 0,
      blockIndex: 0,
      sentenceIndex: 0,
      text: text,
      role: BlockRole.paragraph,
      blockId: 'b0',
      silent: silent,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(ReadingRules.instance.reset);

  group('regular expressions', () {
    test('a pattern of plain words gives them back; a real pattern gives nothing', () {
      expect(plainOfPattern(r'Mr\.'), 'Mr.');
      expect(plainOfPattern(r'\bDr\.\b'), 'Dr.');
      expect(plainOfPattern(r'St\. John\-Smith'), 'St. John-Smith');
      expect(plainOfPattern('Zorian'), 'Zorian');
      expect(plainOfPattern(r'a\+b'), 'a+b');
      for (final real in [r'colou?r', r'Mr.', r'\bCh\.?\s*(\d+)\b', r'[Tt]he', r'a|b', r'\w+', r'(\p{L})\1', r'end\', r'\b']) {
        expect(plainOfPattern(real), isNull, reason: real);
      }
    });

    test('a pattern is used as written, in any case, its groups put back', () {
      const text = 'Ch. 12 picks up where ch.11 left off.';
      final said = respell(text, const [SayRule(from: _chapter, to: r'Chapter $1', regex: true)]);
      expect(said.text, 'Chapter 12 picks up where Chapter 11 left off.');
      // The highlight finds its way back to the page's words.
      expect(said.toOriginal(said.text.indexOf('picks')), text.indexOf('picks'));
      expect(said.toOriginal(said.text.indexOf('left')), text.indexOf('left'));
      expect(said.toOriginal(said.text.length, end: true), text.length);
    });

    test('an empty saying says nothing, and a word rule is not tried inside what a pattern took', () {
      const rules = [
        SayRule(from: 'shixiong', to: 'shee-shyong'),
        SayRule(from: r'\s*\[TL:[^\]]*\]', to: '', regex: true),
      ];
      expect(respell('“Senior Brother [TL: shixiong] is back!”', rules).text, '“Senior Brother is back!”');
      expect(respell('Shixiong bowed.', rules).text, 'shee-shyong bowed.', reason: 'the word rule still applies elsewhere');
    });

    test('patterns before words, whatever the order; of two patterns the first; a book’s own before every book’s', () {
      expect(
        respell('Ch. 12', const [SayRule(from: 'Ch', to: 'Chess'), SayRule(from: _chapter, to: r'Chapter $1', regex: true)]).text,
        'Chapter 12',
      );
      expect(
        respell('wait~~', const [
          SayRule(from: '~+', to: ' (tilde)', regex: true),
          SayRule(from: '~', to: ' (one)', regex: true),
        ]).text,
        'wait (tilde)',
      );
      final rules = ReadingRules.instance
        ..say = const [
          SayRule(from: '~+', to: ' tilde', regex: true),
          SayRule(from: '~+', to: '', regex: true, book: 'keep'),
        ];
      expect(respell('wait~', rules.sayFor('keep')).text, 'wait');
      expect(respell('wait~', rules.sayFor('other')).text, 'wait tilde');
    });

    test('what the page leaves unsaid comes first: a pattern never says a silent mark', () {
      const text = 'Senpai~ waved.1';
      final said = respellUnit(
        _unit(text, silent: [(start: text.length - 1, end: text.length)]),
        const [SayRule(from: '~+', to: '', regex: true), SayRule(from: r'\d', to: 'digit', regex: true)],
      );
      expect(said.text, 'Senpai waved.');
    });

    test('a broken rule never stops the voice: it is passed over and the rest still apply', () {
      const rules = [
        SayRule(from: '(', to: 'x', regex: true),
        SayRule(from: '(a+)+', to: 'x', regex: true),
        SayRule(from: 'a*', to: 'x', regex: true),
        SayRule(from: 'Klein', to: 'Kline'),
      ];
      expect(respell('Klein looked up.', rules).text, 'Kline looked up.');
    });

    test('a sentence longer than a page is said without the patterns, the words still fixed', () {
      final long = '${'word ' * (longestForPatterns ~/ 5)}Klein ~ end.';
      final said = respell(long, const [SayRule(from: '~', to: 'TILDE', regex: true), SayRule(from: 'Klein', to: 'Kline')]);
      expect(said.text, contains('Kline'));
      expect(said.text, isNot(contains('TILDE')));
    });

    test('a pattern that is not one, matches nothing, is too long, or repeats a repeat is refused', () {
      expect(patternProblem(''), isNotNull);
      expect(patternProblem('('), startsWith('Not a pattern'));
      expect(patternProblem('[abc'), startsWith('Not a pattern'));
      expect(patternProblem('a*'), contains('nothing'));
      expect(patternProblem(r'\b'), contains('nothing'));
      expect(patternProblem('(?=Ch)'), contains('nothing'));
      expect(patternProblem('x?'), contains('nothing'));
      expect(patternProblem('q*', sample: 'quiet'), contains('nothing'));
      expect(patternProblem('x' * (longestPattern + 1)), startsWith('Too long'));
      expect(patternProblem('(a+)+'), contains('repeat inside a repeat'));
      expect(patternProblem(r'(?:\w*\s)*'), contains('repeat inside a repeat'));
      expect(patternProblem('(x{2,})*'), contains('repeat inside a repeat'));
      // "[]" is an empty class, as in JavaScript: what follows is no class.
      expect(patternProblem('[](a+)+'), contains('repeat inside a repeat'));
      // A repeated choice can take exponentially long ("(a|a)+").
      expect(patternProblem('(a|a)+'), contains('repeated choice'));
      expect(patternProblem(r'\[(.|\s)*?\]'), contains('repeated choice'));
      // Each ".*" more multiplies the time a sentence takes.
      expect(patternProblem('.*.*.*x'), contains('repeats of anything'));
      expect(patternProblem(r'[^a]+ [\s\S]* \S+ x'), contains('repeats of anything'));
      // These are fine.
      expect(patternProblem(r'(\w+) said, (.*)\.'), isNull);
      expect(patternProblem(r'\b(?:TL|TN)\b.{0,40}:'), isNull);
      expect(patternProblem('(?:ha)+'), isNull);
      expect(patternProblem('(ab)+'), isNull);
      expect(patternProblem(r'[(]+'), isNull);
      expect(patternProblem(r'\(a+\)+'), isNull);
      expect(patternProblem(r'(\d+(?:\.\d+)?)\s?k'), isNull);
      expect(patternProblem(_chapter), isNull);
    });

    test('a pattern that held the voice up is used no more, and says why', () {
      addTearDown(() => markPatternSlow('~+', slow: false));
      const rules = [SayRule(from: '~+', to: '', regex: true), SayRule(from: 'Klein', to: 'Kline')];
      expect(respell('Klein~', rules).text, 'Kline');
      markPatternSlow('~+');
      expect(patternTooSlow('~+'), isTrue);
      expect(respell('Klein~', rules).text, 'Kline~', reason: 'the word rule still applies');
      expect(patternProblem('~+'), startsWith('Too slow'));
    });

    test(r'$1, ${name}, $$ and a group past the last put in as they should', () {
      final m = RegExp(r'(\w+) (\w+)').firstMatch('hello world')!;
      expect(expandGroups(r'$2 $1', m), 'world hello');
      expect(expandGroups(r'$$5', m), r'$5');
      expect(expandGroups(r'$12', m), 'hello2', reason: 'no group 12: group 1, then a 2');
      expect(expandGroups(r'${1}0', m), 'hello0');
      expect(expandGroups(r'[$3]', m), '[]');
      final n = RegExp(r'(?<who>\w+)!').firstMatch('Rhea!')!;
      expect(expandGroups(r'${who} called', n), 'Rhea called');
      expect(expandGroups('no groups', m), 'no groups');
    });

    test('every ready-made rule can be a rule, and changes its own example', () {
      expect(readyMadeRules, isNotEmpty);
      for (final r in readyMadeRules) {
        expect(patternProblem(r.pattern, sample: r.example), isNull, reason: r.title);
        final said = respell(r.example, [SayRule(from: r.pattern, to: r.say, regex: true)]);
        expect(said.changed, isTrue, reason: r.title);
      }
      String said(String title, String text) {
        final r = readyMadeRules.firstWhere((r) => r.title == title);
        return respell(text, [SayRule(from: r.pattern, to: r.say, regex: true)]).text;
      }

      expect(said('5k as 5 thousand', 'From 5k to 7.5K gold.'), 'From 5 thousand to 7.5 thousand gold.');
      expect(said('Lv. 5 as Level 5', 'A Lv.5 Goblin.'), 'A Level 5 Goblin.');
      expect(said('Nooooo as Noo', '“Nooooo!” Aaaaargh.'), '“Noo!” Aargh.');
      expect(said('Nooooo as Noo', 'Henry VIII of Mississippi'), 'Henry VIII of Mississippi');
    });

    test('kept in rules.json with their flag, and a rules.json from before them loads as it was', () async {
      final dir = Directory.systemTemp.createTempSync('tomevoice_regex_rules');
      addTearDown(() => dir.deleteSync(recursive: true));
      final rules = ReadingRules.instance;
      await rules.attach(dir);
      await rules.addSay(const SayRule(from: _chapter, to: r'Chapter $1 ', regex: true));
      await rules.addSay(const SayRule(from: 'Zorian', to: 'Zor-ee-an', book: 'keep'));
      // The same pattern as a word is another rule.
      await rules.addSay(const SayRule(from: _chapter, to: 'x'));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      rules.reset();
      await rules.attach(dir);
      expect(rules.say.length, 3);
      final re = rules.say.first;
      expect((re.from, re.to, re.regex, re.book), (_chapter, r'Chapter $1 ', true, null));
      expect(rules.say[1].regex, isFalse);
      final stored = jsonDecode(File('${dir.path}/rules.json').readAsStringSync()) as Map;
      expect((stored['say'] as List).first, {'from': _chapter, 'to': r'Chapter $1 ', 'regex': true});
      expect((stored['say'] as List)[1], {'from': 'Zorian', 'to': 'Zor-ee-an', 'book': 'keep'}, reason: 'no flag on a word');

      // Changed in its place.
      await rules.replaceSay(re, const SayRule(from: _chapter, to: r'Chapter number $1', regex: true));
      expect(rules.say.first.to, r'Chapter number $1');
      expect(rules.say.length, 3);
      // The rules read again since the sheet opened: the same rule still
      // changes in its place, not added again at the end.
      await rules.replaceSay(rules.say.first.forBook(null), const SayRule(from: _chapter, to: r'Ch $1', regex: true));
      expect((rules.say.first.to, rules.say.length), (r'Ch $1', 3));

      File('${dir.path}/rules.json').writeAsStringSync('{"say":[{"from":" Kael ","to":" Kale "}],"skip":[]}');
      rules.reset();
      await rules.attach(dir);
      expect((rules.say.single.from, rules.say.single.to, rules.say.single.regex), ('Kael', 'Kale', false));
    });

    test('a book’s own patterns move with it to another source', () async {
      final rules = ReadingRules.instance
        ..say = const [SayRule(from: '~+', to: '', regex: true, book: 'old')]
        ..skip = const [SkipRule(text: 'Patreon', book: 'old')];
      expect(await rules.moveBook('old', 'new'), isTrue);
      expect((rules.say.single.book, rules.say.single.regex), ('new', true));
      expect(rules.skip.single.book, 'new');
    });
  });

  group('pronunciation lists carry the patterns', () {
    const rules = [
      SayRule(from: 'Zorian', to: 'Zor-ee-an', book: 'mol1'),
      SayRule(from: _chapter, to: r'Chapter $1', regex: true, book: 'mol1'),
      SayRule(from: '~+', to: '', regex: true, book: 'mol1'),
      SayRule(from: '~+', to: 'other', regex: true, book: 'mol2'),
    ];

    test('out and back, in their order, and never as words', () {
      final out = PronunciationList.of(rules, name: 'Mother of Learning', books: ['mol1']);
      expect(out.words, [said('Zorian', 'Zor-ee-an')]);
      expect(out.patterns, [said(_chapter, r'Chapter $1'), said('~+', '')]);
      expect(out.size, 3);
      final file = out.encode();
      expect((jsonDecode(file) as Map)['words'], hasLength(1), reason: 'a TomeVoice from before them reads only the word');
      final back = PronunciationList.decode(file)!;
      expect(back.words, out.words);
      expect(back.patterns, out.patterns);
    });

    test('a rules.json’s patterns come in as patterns; broken ones are left out; a list of patterns alone is a list', () {
      final fromRules = PronunciationList.decode(jsonEncode({
        'say': [
          {'from': '~+', 'to': '', 'regex': true},
          {'from': 'Kael', 'to': 'Kale'},
        ],
      }))!;
      expect(fromRules.words, [said('Kael', 'Kale')]);
      expect(fromRules.patterns, [said('~+', '')]);

      final only = PronunciationList.decode(jsonEncode({
        'name': 'Cleanup',
        'patterns': [
          {'pattern': '(', 'say': 'x'},
          {'pattern': 'a*', 'say': ''},
          {'pattern': '(a+)+', 'say': ''},
          {'pattern': '~+', 'say': ''},
          {'pattern': '~+', 'say': 'again'},
        ],
      }))!;
      expect(only.name, 'Cleanup');
      expect(only.words, isEmpty);
      expect(only.patterns, [said('~+', '')]);
      // A list from before patterns loads as it always did.
      final old = PronunciationList.decode('{"kind":"tomevoice-pronunciations","version":1,"name":"Old","words":[{"word":"Zach","say":"Zack"}]}')!;
      expect(old.patterns, isEmpty);
      expect(old.words, [said('Zach', 'Zack')]);
    });

    test('taken in beside this phone’s own: a pattern here already is not added again', () async {
      final have = [const SayRule(from: '~+', to: '', regex: true)];
      final plan = planImport(have, [said('~', 'tilde')], [null],
          patterns: [said('~+', ''), said(_chapter, r'Chapter $1')]);
      expect([for (final r in plan.add) '${r.from}|${r.regex}'], ['~|false', '$_chapter|true']);
      expect(plan.same, [said('~+', '')]);
      final store = ReadingRules.instance..say = have;
      await store.addAll(plan.add);
      expect(store.say.length, 3);
    });
  });

  group("don't read lines like this, in books", () {
    test('kept with what it is for; a rule from before books is a site’s, and stays one', () async {
      final dir = Directory.systemTemp.createTempSync('tomevoice_skip_books');
      addTearDown(() => dir.deleteSync(recursive: true));
      final rules = ReadingRules.instance;
      await rules.attach(dir);
      await rules.addSkip(const SkipRule(text: 'Patreon', book: 'keep'));
      await rules.addSkip(const SkipRule(text: 'Scanned by', everyBook: true));
      await rules.addSkip(const SkipRule(text: 'Read at site X', plugin: 'rr'));
      await rules.addSkip(const SkipRule(text: 'Patreon', book: 'keep'));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      rules.reset();
      await rules.attach(dir);
      expect(rules.skip.length, 3);
      expect(rules.skipFor('keep'), ['patreon', 'scanned by']);
      expect(rules.skipFor('other'), ['scanned by']);
      expect(ReadingRules.skipTextsSync(dir.path, 'rr'), ['Read at site X'], reason: 'a book’s rule leaves web pages alone');
      final stored = (jsonDecode(File('${dir.path}/rules.json').readAsStringSync()) as Map)['skip'] as List;
      // The same rule again takes the old one's place, at the end.
      expect(stored, [
        {'text': 'Scanned by', 'books': true},
        {'text': 'Read at site X', 'plugin': 'rr'},
        {'text': 'Patreon', 'book': 'keep'},
      ]);

      File('${dir.path}/rules.json').writeAsStringSync('{"say":[],"skip":[{"text":"Read at site X"},{"text":"Patreon","plugin":"rr"}]}');
      rules.reset();
      await rules.attach(dir);
      expect(rules.skip.every((r) => !r.forBooks), isTrue);
      expect(rules.skipFor('keep'), isEmpty);
      expect(ReadingRules.skipTextsSync(dir.path, 'rr'), ['Read at site X', 'Patreon']);
      expect(ReadingRules.skipTextsSync(dir.path, 'other'), ['Read at site X']);
    });

    test('a short line with the words is passed over whole; in a long paragraph only their sentence', () {
      final layout = ReadingLayout.build(_book(), displayOnly: true);
      List<String> heard(List<String> texts) => [
            for (final u in layout.units)
              if (respellUnit(u, const [], quiet: skippedLine(layout.book, u, texts)).text case final t
                  when PlaybackScheduler.sayable(t))
                t,
          ];
      final all = heard(const []);
      final some = heard(const ['patreon', 'scanned by']);
      expect(all.where((t) => t.contains('Patreon')), hasLength(2));
      expect(some.where((t) => t.contains('Patreon') || t.contains('Support the author')), isEmpty);
      expect(some.where((t) => t.contains('Scanned by')), isEmpty);
      expect(some, contains('The gate opened at dawn.'));
      expect(some.where((t) => t.startsWith('Rhea walked the length')), hasLength(1),
          reason: 'the rest of the long paragraph is still read');
      expect(some.where((t) => t.startsWith('The stones were cold')), hasLength(1));
      expect(all.length - some.length, 3);

      // Nothing taken off the page: every sentence is still there to be lit.
      final page = [for (final i in layout.items) i.block?.text ?? ''].join('\n');
      expect(page, contains('Support the author on Patreon'));
      expect(page, contains('Thanks to everyone on Patreon'));
      expect(page, contains('Scanned by Archive Team'));
    });

    testWidgets('the book read aloud passes over its lines and says its patterns; another book reads them',
        (tester) async {
      final layout = ReadingLayout.build(_book(), displayOnly: true);
      final dir = Directory.systemTemp.createTempSync('tomevoice_voice_rules');
      addTearDown(() => dir.deleteSync(recursive: true));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('tomevoice/tts'), (call) async {
        return switch (call.method) {
          'launchArgs' => <String, Object?>{},
          'outputDir' => dir.path,
          'playerPosition' => 0,
          'playerEnqueue' => 0,
          'listEngines' || 'listVoices' => const [],
          _ => null,
        };
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('tomevoice/tts'), null));
      ListeningPrefs.reset();
      ReadingRules.instance
        ..skip = const [SkipRule(text: 'Patreon', book: 'keep'), SkipRule(text: 'Scanned by', everyBook: true)]
        ..say = const [SayRule(from: _chapter, to: r'Chapter $1', regex: true, book: 'keep')];

      Future<String> read(String bookId) async {
        final voice = _Voice(dir);
        await tester.runAsync(() async {
          final player = readingScheduler(
              layout: layout, prefs: () => ListeningPrefs.memory, language: 'en', bookId: bookId, service: voice);
          await player.play(0);
          for (var i = 0; i < 800 && player.state.value != PlayState.idle; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
          player.dispose();
        });
        return voice.asked.join(' ');
      }

      final keep = await read('keep');
      expect(keep, isNot(contains('Patreon')));
      expect(keep, isNot(contains('Scanned by')));
      expect(keep, contains('The gate opened at dawn.'));
      expect(keep, contains('The stones were cold'));
      expect(keep, contains('Chapter 2 begins at the river.'));

      final other = await read('other');
      expect(other, contains('Support the author on Patreon'));
      expect(other, isNot(contains('Scanned by')), reason: 'every book’s rule');
      expect(other, contains('Ch. 2 begins'), reason: 'the pattern is the other book’s');
    });
  });

  group('on screen', () {
    Future<void> pump(WidgetTester tester, Widget home) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: home));
      await tester.pumpAndSettle();
    }

    Widget opener(Future<void> Function(BuildContext) open) => Scaffold(
          body: Builder(builder: (context) => TextButton(onPressed: () => open(context), child: const Text('open'))),
        );

    TextButton save(WidgetTester tester) => tester.widget<TextButton>(find.widgetWithText(TextButton, 'Save'));

    testWidgets('a regular expression: refused while it is broken, a ready-made picked, tried on the line held, saved',
        (tester) async {
      await pump(
        tester,
        opener((context) => showSayDialog(context, word: '', sentence: 'Ch. 12 begins at the river.')),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Fix the pronunciation'), findsOneWidget);
      await tester.tap(find.text('Regular expression'));
      await tester.pumpAndSettle();
      expect(find.text('Find and replace'), findsOneWidget);

      await tester.enterText(find.widgetWithText(TextField, 'Pattern'), '(');
      await tester.pump();
      expect(find.textContaining('Not a pattern'), findsOneWidget);
      expect(save(tester).onPressed, isNull);

      await tester.enterText(find.widgetWithText(TextField, 'Pattern'), 'a*');
      await tester.pump();
      expect(find.textContaining('match nothing'), findsOneWidget);
      expect(save(tester).onPressed, isNull);

      final chip = find.widgetWithText(ActionChip, 'Ch. 12 as Chapter 12');
      await tester.ensureVisible(chip);
      await tester.pumpAndSettle();
      await tester.tap(chip);
      await tester.pumpAndSettle();
      // Tried on the sentence held, not the ready-made's own example.
      final heard = find.text('Heard: Chapter 12 begins at the river.');
      await tester.ensureVisible(heard);
      expect(heard, findsOneWidget);
      expect(save(tester).onPressed, isNotNull);

      await tester.tap(find.widgetWithText(TextButton, 'Save'));
      await tester.pumpAndSettle();
      final rule = ReadingRules.instance.say.single;
      expect((rule.from, rule.to, rule.regex, rule.book), (_chapter, r'Chapter $1', true, null));
    });

    testWidgets('match case and whole words: switched, saved with the rule; a pattern has no whole words', (tester) async {
      await pump(tester, opener((context) => showSayDialog(context, word: 'US', sentence: 'The US and us.')));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Say it as'), 'you ess');
      await tester.tap(find.text('Match case'));
      await tester.tap(find.text('Whole words only'));
      await tester.pumpAndSettle();
      expect(find.text('Inside longer words too: “colour” in “colourful”'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Save'));
      await tester.pumpAndSettle();
      final rule = ReadingRules.instance.say.single;
      expect((rule.from, rule.to, rule.matchCase, rule.wholeWords), ('US', 'you ess', true, false));

      // A pattern says its own edges: the switch is not offered.
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Regular expression'));
      await tester.pumpAndSettle();
      expect(find.text('Whole words only'), findsNothing);
      expect(find.text('Match case'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets('a line typed to try it on, when nothing was held; one it does not match says so', (tester) async {
      await pump(tester, opener((context) => showSayDialog(context, word: '', bookId: 'keep', bookTitle: 'The Iron Keep')));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Regular expression'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Pattern'), '~+');
      final line = find.widgetWithText(TextField, 'A line to try it on');
      await tester.ensureVisible(line);
      await tester.enterText(line, 'No marks here.');
      await tester.pump();
      expect(find.text('Nothing in this line matches.'), findsOneWidget);
      await tester.enterText(line, 'Senpai~ wait~~');
      await tester.pump();
      expect(find.text('Heard: Senpai wait'), findsOneWidget);
      await tester.ensureVisible(find.widgetWithText(TextButton, 'Save'));
      await tester.tap(find.widgetWithText(TextButton, 'Save'));
      await tester.pumpAndSettle();
      final rule = ReadingRules.instance.say.single;
      expect((rule.from, rule.to, rule.regex, rule.book), ('~+', '', true, 'keep'));
    });

    testWidgets('a pattern tapped in Reading rules opens to be changed, and stays a pattern in its place', (tester) async {
      ReadingRules.instance.say = const [
        SayRule(from: '~+', to: '', regex: true),
        SayRule(from: 'Zorian', to: 'Zor-ee-an'),
      ];
      await pump(tester, const RulesScreen(bookTitles: {}));
      expect(find.text('~+  →  nothing'), findsOneWidget);
      expect(find.text('REGULAR EXPRESSION'), findsOneWidget);
      await tester.tap(find.text('~+  →  nothing'));
      await tester.pumpAndSettle();
      expect(find.text('Find and replace'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Say it as'), ' ');
      await tester.ensureVisible(find.widgetWithText(TextButton, 'Save'));
      await tester.tap(find.widgetWithText(TextButton, 'Save'));
      await tester.pumpAndSettle();
      final say = ReadingRules.instance.say;
      expect([for (final r in say) '${r.from}=${r.to}@${r.regex}'], ['~+= @true', 'Zorian=Zor-ee-an@false']);
    });

    testWidgets('regular expression turned off: a pattern of plain words becomes them, a real one is said to stay as written',
        (tester) async {
      Future<void> open(SayRule rule) async {
        await pump(tester, opener((context) => showSayDialog(context, word: '', editing: rule)));
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('Find and replace'), findsOneWidget);
        await tester.tap(find.text('Regular expression'));
        await tester.pumpAndSettle();
        expect(find.text('Fix the pronunciation'), findsOneWidget);
      }

      const hint = 'No longer a pattern: found just as it is written here, marks and all.';
      String word() => tester.widget<TextField>(find.widgetWithText(TextField, 'Word on the page')).controller!.text;

      await open(const SayRule(from: r'\bMr\.', to: 'Mister', regex: true));
      expect(word(), 'Mr.', reason: 'the word the pattern found, its mark no longer written with a backslash');
      expect(find.text(hint), findsNothing);
      await tester.tap(find.widgetWithText(TextButton, 'Save'));
      await tester.pumpAndSettle();
      final rule = ReadingRules.instance.say.single;
      expect((rule.from, rule.to, rule.regex), ('Mr.', 'Mister', false));
      expect(respell('Mr. Bennet came.', [rule]).text, 'Mister Bennet came.');

      ReadingRules.instance.reset();
      await open(const SayRule(from: 'colou?r', to: 'shade', regex: true));
      expect(word(), 'colou?r', reason: 'a real pattern stays as written');
      expect(find.text(hint), findsOneWidget);
      // Changed, the words are the reader's own: the hint goes.
      await tester.enterText(find.widgetWithText(TextField, 'Word on the page'), 'colour');
      await tester.pump();
      expect(find.text(hint), findsNothing);
      // On again and off again, it says so again.
      await tester.enterText(find.widgetWithText(TextField, 'Word on the page'), 'colou?r');
      await tester.tap(find.text('Regular expression'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Regular expression'));
      await tester.pumpAndSettle();
      expect(find.text(hint), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    });

    testWidgets("in a book, don't read lines like this: for this book, or every book", (tester) async {
      await pump(
        tester,
        opener((context) async {
          await showSkipDialog(context, line: 'Support the author on Patreon!', bookId: 'keep', bookTitle: 'The Iron Keep');
        }),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('Only in this book'), findsOneWidget);
      expect(find.textContaining('The page still shows them'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Patreon');
      await tester.tap(find.text('Skip them'));
      await tester.pumpAndSettle();
      expect(ReadingRules.instance.skip.single.key, const SkipRule(text: 'Patreon', book: 'keep').key);

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Scanned by');
      await tester.tap(find.text('Only in this book'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip them'));
      await tester.pumpAndSettle();
      final every = ReadingRules.instance.skip.last;
      expect((every.text, every.book, every.everyBook), ('Scanned by', null, true));
    });

    testWidgets('Reading rules lists every skipped line with what it is for, to remove', (tester) async {
      ReadingRules.instance.skip = const [
        SkipRule(text: 'Read at site X'),
        SkipRule(text: 'Patreon', book: 'keep'),
        SkipRule(text: 'Scanned by', everyBook: true),
        SkipRule(text: 'Discord', plugin: 'royalroad'),
      ];
      await pump(tester, const RulesScreen(bookTitles: {'keep': 'The Iron Keep'}));
      await tester.scrollUntilVisible(find.text('“Discord”'), 200);
      await tester.pumpAndSettle();
      expect(find.text('EVERY SITE'), findsOneWidget);
      expect(find.text('ONLY IN THE IRON KEEP'), findsOneWidget);
      expect(find.text('EVERY BOOK'), findsOneWidget);
      expect(find.text('ONLY ON ROYALROAD'), findsOneWidget);

      final row = find.ancestor(of: find.text('“Scanned by”'), matching: find.byType(Row)).first;
      await tester.tap(find.descendant(of: row, matching: find.byTooltip('Remove')));
      await tester.pumpAndSettle();
      expect([for (final r in ReadingRules.instance.skip) r.text], ['Read at site X', 'Patreon', 'Discord']);

      // A book's own rules: its own lines and every book's, not the sites'.
      ReadingRules.instance.skip = const [
        SkipRule(text: 'Read at site X'),
        SkipRule(text: 'Patreon', book: 'keep'),
        SkipRule(text: 'Scanned by', everyBook: true),
        SkipRule(text: 'Ads', book: 'other'),
      ];
      await tester.pumpWidget(const SizedBox());
      await pump(tester, const RulesScreen(bookTitles: {}, bookId: 'keep', bookTitle: 'The Iron Keep'));
      await tester.scrollUntilVisible(find.text('Skipped lines'), 200);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('“Scanned by”'), 200);
      await tester.pumpAndSettle();
      expect(find.text('“Patreon”'), findsOneWidget);
      expect(find.text('THIS BOOK'), findsOneWidget);
      expect(find.text('EVERY BOOK'), findsOneWidget);
      expect(find.text('“Read at site X”'), findsNothing);
      expect(find.text('“Ads”'), findsNothing);
    });
  });
}

/// A phone voice that says each sentence as a short tone, and a player that
/// has heard whatever it was given; what it was asked to say is kept.
class _Voice extends SpeechService {
  _Voice(this.dir);

  final Directory dir;
  final asked = <String>[];
  var _n = 0;
  var _frames = 0;

  @override
  Future<Map<String, Object?>> synthesise({
    required String text,
    String? engineId,
    String? voiceName,
    double rate = 1.0,
    double pitch = 1.0,
    bool urgent = true,
    String? previousText,
    String? nextText,
  }) async {
    asked.add(text);
    const rate = 24000;
    final samples = Float32List(rate ~/ 10);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = 0.3 * math.sin(2 * math.pi * 220 * i / rate);
    }
    final f = File('${dir.path}/v${_n++}.wav')..writeAsBytesSync(wavBytes(samples, rate));
    return {'wavPath': f.path, 'engineId': 'test', 'rangeEvents': const []};
  }

  @override
  Future<int> enqueue(Uint8List pcm, int sampleRate) async {
    final start = _frames;
    _frames += pcm.length ~/ 2;
    return start;
  }

  @override
  Future<int> position({bool raw = false}) async => _frames;

  @override
  Future<String> requestFocus() async => SpeechService.focusGranted;

  @override
  Future<void> stopPlayback() async {}

  @override
  Future<void> pausePlayback() async {}

  @override
  Future<void> resumePlayback() async {}

  @override
  Future<void> cancelSynthesis() async {}

  @override
  Future<void> setVolume(double volume) async {}
}
