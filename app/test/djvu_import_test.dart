// A DjVu brought in as any other book: read by its hidden text, on the
// import isolate, and listed by its own format. One with no text, of
// scanned pages, comes in as a scanned PDF of its pages, for OCR.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/ocr.dart';
import 'package:tomevoice_spike/speech_service.dart';

const _channel = MethodChannel('tomevoice/tts');

/// [djvu], a one-page DjVu, without its text layer (its TXTz chunk).
Uint8List _withoutText(Uint8List djvu) {
  final out = BytesBuilder()..add(djvu.sublist(0, 16));
  var pos = 16;
  while (pos + 8 <= djvu.length) {
    final size = ByteData.sublistView(djvu, pos + 4, pos + 8).getUint32(0);
    final end = pos + 8 + size + (size & 1);
    if (String.fromCharCodes(djvu, pos, pos + 4) != 'TXTz') out.add(djvu.sublist(pos, end > djvu.length ? djvu.length : end));
    pos = end;
  }
  final bytes = out.takeBytes();
  ByteData.sublistView(bytes, 8, 12).setUint32(0, bytes.length - 12);
  return bytes;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  late LibraryStore store;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tv_djvu');
    store = LibraryStore(tmp);
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  PickedFile copyIn(String name, List<int> bytes) {
    final f = File('${tmp.path}/incoming/s/$name')..createSync(recursive: true);
    f.writeAsBytesSync(bytes);
    return PickedFile(path: f.path, name: name, mime: 'image/vnd.djvu');
  }

  test('a scanned play in DjVu is imported, its text read and its pages kept', () async {
    final bytes = File('../packages/tomevoice_document/test/fixtures/game-of-comedy.djvu').readAsBytesSync();
    final entry = await store.importFile(copyIn('A Game of Comedy.djvu', bytes));
    expect(entry.source, SourceKind.djvu);
    expect(entry.formatLabel, 'DJVU');
    expect(entry.title, 'A Game of Comedy');
    final book = (await store.loadLayout(entry.id)).book;
    final texts = [
      for (final s in book.sections)
        for (final b in s.blocks) b.text,
    ];
    expect(texts, contains('Pierre. Goodness ! A woman !'));
    expect(book.sections.last.blocks.last.anchor, isA<PageAnchor>());
  });

  test('a DjVu of pictures only is refused with its own message', () async {
    // One page, its INFO chunk and nothing else.
    final page = [
      ...'AT&TFORM'.codeUnits, 0, 0, 0, 22, ...'DJVU'.codeUnits, //
      ...'INFO'.codeUnits, 0, 0, 0, 10, 9, 0xF6, 12, 0xE4, 24, 0, 0x2C, 1, 22, 1,
    ];
    await expectLater(
      store.importFile(copyIn('scan.djvu', page)),
      throwsA(isA<UnsupportedDocumentException>().having((e) => e.message, 'message', contains('pictures only'))),
    );
  });

  test('a DjVu of scanned pages with no text comes in as a scan, its pages drawn into a PDF', () async {
    final scan = _withoutText(
        File('../packages/tomevoice_document/test/fixtures/game-of-comedy-p8-scan.djvu').readAsBytesSync());
    final asked = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method != 'extractPdf') return null;
      final path = (call.arguments as Map)['path'] as String;
      asked.add(path);
      // What PdfBox finds in a PDF of pictures: a page, and no text on it.
      return <String, Object?>{
        'text': String.fromCharCode(0x0C),
        'pages': 1,
        'title': null,
        'author': null,
        'outline': const [],
        'layout': const [<int>[]],
      };
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null));

    final picked = copyIn('Comedy page.djvu', scan);
    final offers = <OcrOffer>[];
    final entry = await store.importFile(picked, onScan: offers.add);

    // Drawn, then read by the platform as a PDF, named as the DjVu was.
    expect(asked.single, endsWith('/Comedy page.pdf'));
    expect(entry.scan, isTrue);
    expect(entry.title, 'Comedy page');
    expect(entry.sourcePath, endsWith('/books/${entry.id}/source.pdf'));
    final pdf = File(entry.sourcePath).readAsBytesSync();
    expect(String.fromCharCodes(pdf, 0, 8), '%PDF-1.4');
    expect(String.fromCharCodes(pdf), contains('/Width 2105 /Height 3547'));
    // Offered to OCR as a scanned PDF is.
    expect(offers.single.scan, isTrue);
    expect(offers.single.bookId, entry.id);
    // Neither the DjVu's copy nor the drawn PDF's is left in incoming/.
    expect(File(picked.path).existsSync(), isFalse);
    expect(
      Directory('${tmp.path}/incoming').listSync().where((e) => e.path.contains('djvu-')),
      isEmpty,
    );

    // The DjVu's book, by its id, and it says so: a PDF to the reader and
    // OCR, a DjVu on the shelf.
    expect(entry.id, bookIdOf(scan));
    expect(entry.source, SourceKind.pdf);
    expect(entry.formatLabel, 'DJVU');
    final again = LibraryStore(tmp);
    expect((await again.list()).single.formatLabel, 'DJVU');
    // Brought in again, the same book, however its pages come to be drawn.
    final twice = await again.importFile(copyIn('Comedy page.djvu', scan), onScan: offers.add);
    expect(twice.id, entry.id);
    expect(await again.list(), hasLength(1));
  });
}
