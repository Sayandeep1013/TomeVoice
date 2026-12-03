// The look-up sheet: what the reader's own dictionaries say of a held word,
// how to add one when there is none, and the phone's apps a tap away; and
// Settings > Dictionaries, where they are listed, turned off and removed.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/dictionary/dictionaries.dart';
import 'package:tomevoice_spike/dictionary/dictionaries_screen.dart';
import 'package:tomevoice_spike/dictionary/lookup_sheet.dart';
import 'package:tomevoice_spike/dictionary/stardict.dart';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('tv_lookup'));
  tearDown(() {
    Dictionaries.instance.reset();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold a file.
    }
  });

  /// A button that opens the sheet for [word]; what it gave back, in [chosen].
  Future<List<LookUpChoice?>> open(
    WidgetTester tester,
    String word, {
    List<DictionaryHit> hits = const [],
    DictionaryState state = DictionaryState.ready,
  }) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final chosen = <LookUpChoice?>[];
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async => chosen.add(await showLookUpSheet(
                context,
                word: word,
                lookUp: (_) async => hits,
                state: state,
              )),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return chosen;
  }

  testWidgets("every dictionary's entries, in order, laid out", (tester) async {
    final chosen = await open(tester, '“Running,”', hits: const [
      DictionaryHit(dictionary: 'English', headword: 'run', fields: [
        DictField('t', 'rʌn'),
        DictField('h', '<b>verb</b> to move fast<br><i>she runs every day</i>'),
      ]),
      DictionaryHit(dictionary: 'English–Bengali', headword: 'run', fields: [DictField('m', 'দৌড়ানো')]),
      DictionaryHit(dictionary: 'Near', headword: 'runner', fields: [DictField('m', 'One who runs.')], close: true),
    ]);
    // The word as met, its punctuation gone.
    expect(find.text('Running'), findsOneWidget);
    expect(find.text('ENGLISH'), findsOneWidget);
    expect(find.text('ENGLISH–BENGALI'), findsOneWidget);
    String all() => tester.widgetList<RichText>(find.byType(RichText)).map((t) => t.text.toPlainText()).join('|');
    expect(all(), contains('/rʌn/\n\nverb to move fast\nshe runs every day'));
    expect(all(), contains('দৌড়ানো'));
    expect(all(), contains('runner   NEAREST'));
    // The phone's dictionary app is still a tap away.
    await tester.tap(find.text('Dictionary app'));
    await tester.pumpAndSettle();
    expect(chosen, [LookUpChoice.phoneApp]);
  });

  testWidgets('a word none of them has says so, and offers the translate app', (tester) async {
    final chosen = await open(tester, 'zyzzyva');
    expect(find.textContaining('is not in your dictionaries'), findsOneWidget);
    expect(find.text('Add a dictionary'), findsNothing);
    await tester.tap(find.text('Translate app'));
    await tester.pumpAndSettle();
    expect(chosen, [LookUpChoice.translateApp]);
  });

  testWidgets('with no dictionary, it says how to add one, and translation too', (tester) async {
    final chosen = await open(tester, 'ephemeral', state: DictionaryState.none);
    expect(find.textContaining('Settings > Dictionaries > Add'), findsOneWidget);
    expect(find.textContaining('English–Bengali'), findsOneWidget);
    expect(find.text('Dictionary app'), findsOneWidget);
    await tester.tap(find.text('Add a dictionary'));
    await tester.pumpAndSettle();
    expect(chosen, [LookUpChoice.dictionaries]);
  });

  testWidgets('all turned off, it says so and points to Settings > Dictionaries', (tester) async {
    final chosen = await open(tester, 'ephemeral', state: DictionaryState.allOff);
    expect(find.textContaining('all turned off'), findsOneWidget);
    expect(find.textContaining('not in your dictionaries'), findsNothing);
    expect(find.textContaining('no dictionary yet'), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Dictionaries'));
    await tester.pumpAndSettle();
    expect(chosen, [LookUpChoice.dictionaries]);
  });

  testWidgets('listed by a restored backup but not on this phone, it says so', (tester) async {
    final chosen = await open(tester, 'ephemeral', state: DictionaryState.notHere);
    expect(find.textContaining('not on this phone'), findsOneWidget);
    expect(find.textContaining('not in your dictionaries'), findsNothing);
    expect(find.textContaining('no dictionary yet'), findsNothing);
    await tester.tap(find.text('Add them again'));
    await tester.pumpAndSettle();
    expect(chosen, [LookUpChoice.dictionaries]);
  });

  testWidgets('Settings > Dictionaries lists them; one not on this phone says so', (tester) async {
    final kept = Directory('${tmp.path}/dictionaries/english')..createSync(recursive: true);
    File('${kept.path}/dict.ifo').writeAsStringSync("StarDict's dict ifo file\nversion=2.4.2\nbookname=English\nwordcount=1200\n");
    File('${tmp.path}/dictionaries.json').writeAsStringSync(jsonEncode({
      'dictionaries': [
        {'id': 'english', 'name': 'English', 'words': 1200, 'on': true},
        {'id': 'hindi', 'name': 'English–Hindi', 'words': 50, 'on': true},
      ],
    }));
    await tester.runAsync(() => Dictionaries.instance.attach(tmp));
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: DictionariesScreen()));
    await tester.pumpAndSettle();
    expect(find.text('English'), findsOneWidget);
    expect(find.text('1,200 words'), findsOneWidget);
    expect(find.text('English–Hindi'), findsOneWidget);
    expect(find.text('Not on this phone: add its files again'), findsOneWidget);
    // Only the one here can be turned off, and My words (always there).
    expect(find.byType(Switch), findsNWidgets(2));
    expect(find.text('My words'), findsOneWidget);
    expect(find.text('No words yet'), findsOneWidget);
    expect(Dictionaries.instance.state, DictionaryState.ready);
    final englishSwitch = find.descendant(of: find.widgetWithText(ListTile, 'English'), matching: find.byType(Switch));
    await tester.tap(englishSwitch);
    await tester.pump();
    expect(Dictionaries.instance.all.singleWhere((d) => d.id == 'english').enabled, isFalse);
    // My words, on but with no words, is nothing to look in.
    expect(Dictionaries.instance.state, DictionaryState.allOff);
    expect(tester.widget<Switch>(englishSwitch).value, isFalse);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  });
}
