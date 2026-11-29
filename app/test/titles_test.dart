// "Mr. Bennet" said as "Mister Bennet" by an English natural voice: espeak-ng
// took the full stop of "Mr." before a capital as a sentence's end, and the
// voice said "Mister." and "Bennet" apart, the name garbled or lost. The
// highlight still lands on the page's own words.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_audio/tomevoice_audio.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/neural_voices.dart';
import 'package:tomevoice_spike/reading_rules.dart';
import 'package:tomevoice_spike/speech_service.dart';

void main() {
  test('a title before a name is said in full, and the name maps back', () {
    const text = 'Mr. Bennet was among the earliest.';
    final said = sayTitles(text);
    expect(said.text, 'Mister Bennet was among the earliest.');
    expect(said.toOriginal(said.text.indexOf('Bennet')), text.indexOf('Bennet'));
    expect(said.toOriginal(said.text.indexOf('earliest')), text.indexOf('earliest'));
    // "Mister" lights the page's "Mr.".
    expect(said.toOriginal(0), 0);
    expect(said.toOriginal('Mister'.length, end: true), 'Mr.'.length);

    expect(sayTitles('Mrs. Bennet said only, “Nonsense.”').text, 'Missus Bennet said only, “Nonsense.”');
  });

  test('at the end of a sentence the name keeps its own full stop', () {
    expect(sayTitles('“I hope so,” said Mr. Darcy.').text, '“I hope so,” said Mister Darcy.');
    // Nothing after it: not a title before a name, so left as written.
    expect(sayTitles('It was Mr.').text, 'It was Mr.');
  });

  test('"St." is a saint before a name, never a street', () {
    expect(sayTitles('St. John came in.').text, 'Saint John came in.');
    expect(sayTitles('They walked to St. Paul’s.').text, 'They walked to Saint Paul’s.');
    expect(sayTitles('Main St. is closed.').text, 'Main St. is closed.');
    expect(sayTitles('He lived on Main St. Then he moved.').text, 'He lived on Main St. Then he moved.');
  });

  test('each title, and only as a word of its own before a capitalised one', () {
    const full = {
      'Mr': 'Mister',
      'Mrs': 'Missus',
      'Ms': 'Miz',
      'Dr': 'Doctor',
      'Prof': 'Professor',
      'Capt': 'Captain',
      'Col': 'Colonel',
      'Gen': 'General',
      'Lt': 'Lieutenant',
      'Sgt': 'Sergeant',
      'Rev': 'Reverend',
      'Mme': 'Madame',
      'Mlle': 'Mademoiselle',
      'Messrs': 'Messieurs',
    };
    for (final e in full.entries) {
      expect(sayTitles('Then ${e.key}. Smith spoke.').text, 'Then ${e.value} Smith spoke.');
    }
    // Case matters; a lower-case word after it (espeak-ng reads on there);
    // no space; part of a longer word.
    for (final same in ['MR. BENNET came.', 'Mr. de Winter came.', 'Dr.Who came.', 'AMr. Bennet', 'Gen. ']) {
      expect(sayTitles(same).text, same);
    }
    expect(sayTitles('Mr Bennet came.').text, 'Mr Bennet came.', reason: 'no full stop to cut at');
  });

  test("the reader's own rule for a title wins", () {
    const rules = [SayRule(from: 'Mr.', to: 'Mista')];
    const unit = Speakable(
      sectionIndex: 0,
      blockIndex: 0,
      sentenceIndex: 0,
      text: 'Mr. Bennet came.',
      role: BlockRole.paragraph,
      blockId: 'b0',
    );
    final mine = respellUnit(unit, rules);
    expect(sayTitles(mine.text).text, 'Mista Bennet came.');
  });

  test('only an English natural voice says titles in full', () {
    const english = NeuralVoice('en_GB-alba-medium', 'Alba', 'en-GB', 0);
    const french = NeuralVoice('fr_FR-siwis-medium', 'Siwis', 'fr-FR', 0);
    expect(spokenBy(english, 'Mr. Bennet came.').text, 'Mister Bennet came.');
    expect(spokenBy(french, 'Mme. Curie et Dr. Roux.').text, 'Mme. Curie et Dr. Roux.');
    expect(spokenBy(french, 'Mme. Curie et Dr. Roux.').changed, isFalse);
  });

  test("words are matched on what the voice said and put back on the page's", () {
    final audio = AudioBuffer(Float32List.fromList([...List.filled(2400, 0.5), ...List.filled(2400, 0.0)]), 24000);
    const text = 'Mr. Bennet';
    final said = sayTitles(text);
    final timings = SpeechService.wordTimingsFor({
      'rangeEvents': const [],
      'said': said.text,
      'saidSpans': said.spanList,
    }, audio, text);
    expect([for (final t in timings) text.substring(t.charStart, t.charEnd)], ['Mr.', 'Bennet']);

    // Said of some other sentence: not used.
    const other = 'Hello there';
    final plain = SpeechService.wordTimingsFor({
      'rangeEvents': const [],
      'said': said.text,
      'saidSpans': said.spanList,
    }, audio, other);
    expect([for (final t in plain) other.substring(t.charStart, t.charEnd)], ['Hello', 'there']);
  });

  test('the stretches said otherwise cross to another isolate as plain lists', () {
    final said = sayTitles('Dr. Watson and Mrs. Hudson.');
    final back = Respelled.fromSpanList(said.text, said.spanList);
    expect(back.changes, said.changes);
    expect(back.toOriginal(said.text.indexOf('Hudson')), 'Dr. Watson and Mrs. Hudson.'.indexOf('Hudson'));
  });
}
