import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:tomevoice_document/tomevoice_document.dart';

// A DjVu of scanned pages with no text under them, made a PDF of its pages'
// pictures: the shape a scan is read with OCR in (ocr.dart, Ocr.kt), as
// pictures of pages are bound into one (ImagesPdf.kt). The pages are drawn
// here, in Dart, from their black-and-white layer or their photograph
// (DjvuPictures); nothing native is needed to read a DjVu.

/// [drawDjvuPdf] on an isolate of its own. Top-level, so that the
/// isolate is sent only the paths and the port, not what the caller holds.
Future<String> drawDjvuPdfInBackground(String djvu, String out, SendPort? progress) =>
    Isolate.run(() => drawDjvuPdf(djvu, out, progress));

/// [djvu]'s pages drawn into a PDF of pictures at [out], page after page,
/// [progress] sent [done, total] after each. Run off the UI isolate: a page
/// takes a tenth of a second or so. A page whose picture is damaged is left
/// white, so the pages keep their numbers (and the bookmarks their pages).
/// Returns the book's id, the DjVu's (bookIdOf its bytes), not the PDF's: the
/// same DjVu is the same book however its pages come to be drawn.
///
/// Throws as DjvuPictures does for a DjVu it cannot open, and a
/// [FileSystemException] when [out] cannot be written.
String drawDjvuPdf(String djvu, String out, [SendPort? progress]) {
  final bytes = File(djvu).readAsBytesSync();
  final pictures = DjvuPictures(bytes);
  final total = pictures.pageCount;
  if (total == 0) throw const UnsupportedDocumentException('This DjVu has no pages.');
  final file = File(out).openSync(mode: FileMode.write);
  try {
    final pdf = BitonalPdfWriter(file.writeFromSync, deflate: _deflate);
    for (var i = 0; i < total; i++) {
      pdf.addPage(pictures.drawOrBlank(i));
      progress?.send([i + 1, total]);
    }
    pdf.finish(title: pictures.title, author: pictures.author, outline: pictures.bookmarks);
    file.flushSync();
  } finally {
    file.closeSync();
  }
  return bookIdOf(bytes);
}

Uint8List _deflate(Uint8List data) {
  final packed = zlib.encode(data);
  return packed is Uint8List ? packed : Uint8List.fromList(packed);
}
