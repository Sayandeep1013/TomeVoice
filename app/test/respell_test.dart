// What the voice is given to say: a footnote's marker left out, a long link
// said as its site, a citation left out, and the reader's own fixes, with
// every position mapping back to the page for the highlight.

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/reading_rules.dart';

void main() {
  Speakable unit(String text, {List<TextStretch> silent = const []}) => Speakable(
        sectionIndex: 0,
        blockIndex: 0,
        sentenceIndex: 0,
        text: text,
        role: BlockRole.paragraph,
        blockId: 'b0',
        silent: silent,
      );

  test("a footnote's marker is shown but not said, and the words after it map back", () {
    const text = 'It was a dark night.1 Then it rained.';
    final at = text.indexOf('1 Then');
    final said = respellUnit(unit(text, silent: [(start: at, end: at + 1)]), const []);
    expect(said.text, 'It was a dark night. Then it rained.');
    final then = said.text.indexOf('Then');
    expect(said.toOriginal(then), text.indexOf('Then'));
  });

  test('a long link is said as its site; a name like Amazon.com as written', () {
    const text = 'Watch it at https://youtu.be/Vg_HBVOvVWk?t=44 tonight, or buy it on Amazon.com today.';
    final said = respellUnit(unit(text), const []);
    expect(said.text, 'Watch it at youtu.be tonight, or buy it on Amazon.com today.');
    expect(said.toOriginal(said.text.indexOf('tonight')), text.indexOf('tonight'));
  });

  test('a citation is not said; a sentence that is only one is left as it is', () {
    expect(respellUnit(unit('As shown before [12], it holds.'), const []).text, 'As shown before, it holds.');
    // Nothing left to say: kept, for the reader's rule that passes such
    // lines over.
    expect(respellUnit(unit('[12]'), const []).text, '[12]');
  });

  test("the reader's own fixes still apply, and never over a silent stretch", () {
    const text = 'Klein looked up.2';
    final said = respellUnit(
      unit(text, silent: [(start: text.length - 1, end: text.length)]),
      const [SayRule(from: 'Klein', to: 'Kline')],
    );
    expect(said.text, 'Kline looked up.');
    expect(said.toOriginal(said.text.indexOf('looked')), text.indexOf('looked'));
  });

  _caseAndParts();
}

void _caseAndParts() {
  group('match case and inside words', () {
    test('match case: only the capitals written; without it, any', () {
      const rules = [SayRule(from: 'US', to: 'you ess', matchCase: true)];
      expect(respell('The US and us.', rules).text, 'The you ess and us.');
      expect(respell('The US and us.', const [SayRule(from: 'US', to: 'you ess')]).text, 'The you ess and you ess.');
    });

    test('whole words by default; off, found inside longer words too', () {
      expect(respell('A colourful colour.', const [SayRule(from: 'colour', to: 'color')]).text, 'A colourful color.');
      expect(respell('A colourful colour.', const [SayRule(from: 'colour', to: 'color', wholeWords: false)]).text,
          'A colorful color.');
    });

    test('a pattern in its own case with match case', () {
      const rules = [SayRule(from: r'\bLv\.(\d+)', to: r'Level $1', regex: true, matchCase: true)];
      expect(respell('Lv.5 and lv.6', rules).text, 'Level 5 and lv.6');
      expect(respell('Lv.5 and lv.6', const [SayRule(from: r'\bLv\.(\d+)', to: r'Level $1', regex: true)]).text,
          'Level 5 and Level 6');
    });

    test('kept in rules.json only when set, and read back; two settings make two rules', () {
      const plain = SayRule(from: 'US', to: 'you ess');
      expect(plain.toJson(), {'from': 'US', 'to': 'you ess'}, reason: 'a rules.json reads as before');
      const both = SayRule(from: 'US', to: 'you ess', matchCase: true, wholeWords: false, book: 'b');
      final back = SayRule.fromJson(both.toJson())!;
      expect((back.matchCase, back.wholeWords, back.inWords, back.book), (true, false, true, 'b'));
      expect(back.key, both.key);
      expect(both.forBook(null).matchCase, isTrue);
      expect({plain.key, const SayRule(from: 'us', to: 'x').key}, hasLength(1), reason: 'any case is one word');
      expect({plain.key, const SayRule(from: 'US', to: 'x', matchCase: true).key}, hasLength(2));
      expect({plain.key, const SayRule(from: 'US', to: 'x', wholeWords: false).key}, hasLength(2));
      // A pattern has no whole words to turn off.
      const pattern = SayRule(from: '~+', to: '', regex: true, wholeWords: false);
      expect(pattern.inWords, isFalse);
      expect(pattern.toJson().containsKey('inWords'), isFalse);
    });
  });
}
