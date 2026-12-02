// A PDF's own columns: a page in two columns that TomeVoice reads left then
// right can be read straight across instead (One), and back (Automatic).
// Changing it reads the book's text again from its file: the place and a
// bookmark stay with their words, and the choice is kept with the book. A
// file that cannot be read again leaves the book as it was.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/marks.dart';
import 'package:tomevoice_spike/pdf_look_sheet.dart';
import 'package:tomevoice_spike/prefs.dart';
import 'package:tomevoice_spike/speech_service.dart';

const _channel = MethodChannel('tomevoice/tts');

final _ff = String.fromCharCode(0x0C);
const _m = pdfParagraphMark;

const _words = ['amber', 'birch', 'cedar', 'dune', 'ember', 'fern', 'gorse', 'heath'];

/// A page in two columns, as PdfText.kt reads it: each left line drawn,
/// then the right one beside it, each line a sentence of its own, under a
/// title across both. Its text and line layout (x, y, width, size in tenths,
/// length, for each line).
({String text, List<int> layout}) _twoColumns() {
  final lines = <(String, int, int, int, int)>[
    ('THE HARBOUR GAZETTE', 72, 60, 468, 14),
    for (var i = 0; i < 8; i++) ...[
      ('Left line $i tells of the ${_words[i]} boats in the bay.', 72, 100 + i * 14, 220, 10),
      ('Right line $i tells of the ${_words[i]} carts on the road.', 320, 100 + i * 14, 220, 10),
    ],
  ];
  final text = StringBuffer();
  final layout = <int>[];
  for (final (i, (t, x, y, w, size)) in lines.indexed) {
    if (i > 0) text.write('\n');
    text.write('$_m$t');
    layout.addAll([x, y, w, size * 10, t.length]);
  }
  return (text: text.toString(), layout: layout);
}

/// What the platform reads from the PDF.
Map<String, Object?> _pdfText() {
  final page = _twoColumns();
  return {
    'text': '${page.text}$_ff',
    'pages': 1,
    'layout': [page.layout],
    'raised': [<int>[]],
    'outline': const [],
    'title': 'The Harbour Gazette',
    'author': null,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  final calls = <MethodCall>[];

  /// The platform can no longer read the PDF (it went bad on the card).
  var unreadable = false;

  setUp(() {
    MarkStore.instance.reset();
    ListeningPrefs.reset();
    SpeechService.resetQueue();
    calls.clear();
    unreadable = false;
    tmp = Directory.systemTemp.createTempSync('tv_pdf_columns');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'extractPdf' when unreadable => throw PlatformException(code: 'PDF', message: 'It could not be read'),
        'extractPdf' => _pdfText(),
        'listEngines' => [
            {'name': 'com.google.android.tts', 'label': 'Google TTS'},
          ],
        'listVoices' => const [],
        'outputDir' => tmp.path,
        _ => null,
      };
    });
  });

  tearDown(() {
    MarkStore.instance.reset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Best effort.
    }
  });

  Future<(LibraryStore, LibraryEntry)> imported() async {
    final store = LibraryStore(tmp);
    final f = File('${tmp.path}/incoming/gazette/gazette.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('%PDF-1.4 a gazette in two columns');
    return (store, await store.importFile(PickedFile(path: f.path, name: 'gazette.pdf')));
  }

  /// The sentence of [layout] that starts with [words].
  int unitOf(ReadingLayout layout, String words) => layout.units.indexWhere((u) => u.text.startsWith(words));

  /// Where each line is read, by its first words.
  List<int> order(ReadingLayout l, List<String> lines) => [for (final s in lines) unitOf(l, s)];

  final down = [for (var i = 0; i < 8; i++) 'Left line $i', for (var i = 0; i < 8; i++) 'Right line $i'];
  final across = [
    for (var i = 0; i < 8; i++) ...['Left line $i', 'Right line $i'],
  ];

  int extractions() => calls.where((c) => c.method == 'extractPdf').length;

  test('One: read again straight across, the place and a bookmark kept with their words, and kept', () async {
    await MarkStore.instance.attach(tmp);
    final (store, entry) = await imported();
    expect(entry.pdfColumns, PdfColumns.auto);
    final before = await store.loadLayout(entry.id);
    final found = order(before, down);
    expect(found, everyElement(greaterThanOrEqualTo(0)));
    expect([...found]..sort(), found, reason: 'TomeVoice reads it down the left, then the right');

    final at = unitOf(before, 'Right line 3');
    await store.saveCursor(entry.id, cursorOf(before.units[at]), 0.6);
    final mark = unitOf(before, 'Left line 5');
    await MarkStore.instance.add(
      bookId: entry.id,
      bookTitle: entry.title,
      kind: MarkKind.bookmark,
      at: cursorOf(before.units[mark]),
      text: before.units[mark].text,
    );
    final read = extractions();

    final after = await store.setPdfColumns(entry.id, PdfColumns.one);
    expect(extractions(), read + 1, reason: 'its text read again from the file');
    final straight = order(after, across);
    expect(straight, everyElement(greaterThanOrEqualTo(0)));
    expect([...straight]..sort(), straight, reason: 'each left line, then the right one beside it');

    final place = after.unitForCursor(await store.cursorFor(entry.id), saved: true);
    expect(after.units[place].text, startsWith('Right line 3'));
    final bookmark = MarkStore.instance.forBook(entry.id).single;
    expect(after.units[unitAtCursor(after.units, bookmark.at)].text, startsWith('Left line 5'));

    // Kept with the book: the index says so, and it opens read that way,
    // not read from its file again.
    final shown = (await store.list()).firstWhere((e) => e.id == entry.id);
    expect(shown.pdfColumns, PdfColumns.one);
    expect(shown.pdfParser, pdfParserVersion);
    final raw = jsonDecode(File('${tmp.path}/library.json').readAsStringSync()) as Map;
    final kept = (raw['books'] as List).cast<Map>().firstWhere((b) => b['id'] == entry.id);
    expect(kept['columns'], 'one');
    final again = LibraryStore(tmp);
    final reopened = await again.loadLayout(entry.id);
    expect(order(reopened, across), straight);
    expect(extractions(), read + 1);

    // Back to TomeVoice's own: down the columns again, the place still there.
    final auto = await again.setPdfColumns(entry.id, PdfColumns.auto);
    expect(order(auto, down), [...order(auto, down)]..sort());
    expect(auto.units[auto.unitForCursor(await again.cursorFor(entry.id), saved: true)].text,
        startsWith('Right line 3'));
    expect((await again.list()).firstWhere((e) => e.id == entry.id).pdfColumns, PdfColumns.auto);
  });

  test('columns can be changed for a PDF whose text is its own, not for a scan nor one OCR read', () async {
    final (_, entry) = await imported();
    expect(entry.columnsCanChange, isTrue);
    LibraryEntry changed(Map<String, Object?> change) =>
        LibraryEntry.fromJson(jsonDecode(jsonEncode({...entry.toJson(), ...change})) as Map<String, Object?>);
    expect(changed({'scan': true}).columnsCanChange, isFalse);
    expect(changed({'ocr': 'ocr.txt'}).columnsCanChange, isFalse);
    expect(changed({'source': 'epub'}).columnsCanChange, isFalse);
  });

  test('the same columns again changes nothing, and reads nothing', () async {
    final (store, entry) = await imported();
    final before = await store.loadLayout(entry.id);
    final read = extractions();
    final same = await store.setPdfColumns(entry.id, PdfColumns.auto);
    expect([for (final u in same.units) u.text], [for (final u in before.units) u.text]);
    expect(extractions(), read);
  });

  test('a PDF that cannot be read again keeps its columns and its text, and says so', () async {
    final (store, entry) = await imported();
    final before = await store.loadLayout(entry.id);
    unreadable = true;
    await expectLater(store.setPdfColumns(entry.id, PdfColumns.one), throwsA(isA<ParseException>()));
    final shown = (await store.list()).firstWhere((e) => e.id == entry.id);
    expect(shown.pdfColumns, PdfColumns.auto);
    expect(shown.pdfParser, pdfParserVersion, reason: 'not read again at its next opening either');
    final now = await store.loadLayout(entry.id);
    expect(order(now, down), order(before, down));
  });

  test('imported again, it keeps its columns and is read in them', () async {
    final (store, entry) = await imported();
    await store.setPdfColumns(entry.id, PdfColumns.one);
    final f = File('${tmp.path}/incoming/again/gazette.pdf')
      ..createSync(recursive: true)
      ..writeAsStringSync('%PDF-1.4 a gazette in two columns');
    final again = await store.importFile(PickedFile(path: f.path, name: 'gazette.pdf'));
    expect(again.id, entry.id);
    expect(again.pdfColumns, PdfColumns.one);
    final layout = await store.loadLayout(entry.id);
    final straight = order(layout, across);
    expect([...straight]..sort(), straight);
  });

  testWidgets('the Columns sheet says first that the text is read again, and gives the choice made', (tester) async {
    PdfColumns? picked;
    var closed = false;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                picked = await showPdfColumns(context, title: 'The Harbour Gazette', current: PdfColumns.auto);
                closed = true;
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('read again from its file'), findsOneWidget);
    final again = find.widgetWithText(FilledButton, 'Read it again');
    expect(tester.widget<FilledButton>(again).onPressed, isNull, reason: 'nothing to read again yet');
    await tester.tap(find.text('One'));
    await tester.pumpAndSettle();
    expect(find.textContaining('straight across'), findsOneWidget);
    await tester.tap(again);
    await tester.pumpAndSettle();
    expect(closed, isTrue);
    expect(picked, PdfColumns.one);
    expect(pdfColumnsLabel(PdfColumns.two), 'Two columns, left then right');
  });
}
