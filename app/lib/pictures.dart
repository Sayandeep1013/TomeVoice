import 'dart:io';
import 'dart:typed_data';

import 'package:tomevoice_document/tomevoice_document.dart' show MediaKind, looksBinary, mediaKindOf;

import 'speech_service.dart' show PickedFile;

// Pictures of pages (photos of a book, screenshots, pages saved as JPG or
// PNG) made one book: the platform binds them into a PDF, a page each
// (ImagesPdf.kt), which comes in as any scan does: it opens as its pages,
// and OCR reads their words to listen to.

const _pictureExtensions = {'.jpg', '.jpeg', '.png', '.webp', '.heic', '.heif', '.bmp', '.gif'};

/// Whether [f] is a picture to bind into a book of pages: a photo or a
/// saved page, by its type or its name. DjVu (an image/ type) is a book
/// of its own, and a drawing (SVG) has no pixels to read.
bool isPicture(PickedFile f) {
  final mime = f.mime?.toLowerCase() ?? '';
  if (mime.contains('djvu') || mime.contains('svg')) return false;
  if (mime.startsWith('image/')) return true;
  final name = f.name.toLowerCase();
  final dot = name.lastIndexOf('.');
  return dot >= 0 && _pictureExtensions.contains(name.substring(dot));
}

/// Whether [mime] says nothing of what a file is: no type at all, or the
/// one the Files app shares a HEIC photo with when it has none for it
/// (application/octet-stream).
bool hasNoRealType(String? mime) => const {
      '',
      'application/octet-stream',
      'binary/octet-stream',
      'application/unknown',
      '*/*',
    }.contains((mime ?? '').trim().toLowerCase());

/// What a file with no real type ([hasNoRealType]) turns out to be.
enum Untyped {
  /// A photo or a saved page (a HEIC, whatever it is called): one of the
  /// pictures of pages.
  picture,

  /// A book, or something the importer knows what to say of (a song):
  /// left to it.
  forImport,

  /// Neither a picture nor anything a book could be: not tried as one.
  neither,
}

/// What is said of a file that is neither a book nor a picture.
const neitherBookNorPicture = 'TomeVoice opens books and pictures of pages, and this is neither.';

const _bookExtensions = {
  '.epub', '.pdf', '.djvu', '.djv', '.docx', '.doc', '.odt', '.rtf', '.mobi', '.azw', '.azw3', '.prc', '.pdb',
  '.fb2', '.zip', '.cbz', '.cbr', '.cbt', '.cb7', '.txt', '.text', '.md', '.markdown', '.html', '.htm', '.xhtml',
};

/// Whether [b] has [sig] at [offset].
bool _has(List<int> b, int offset, List<int> sig) {
  if (b.length < offset + sig.length) return false;
  for (var i = 0; i < sig.length; i++) {
    if (b[offset + i] != sig[i]) return false;
  }
  return true;
}

/// What the file called [name], with no real type, is: by [head] (its first
/// few kilobytes), then by its name.
Untyped untypedKind(String name, List<int> head) {
  final b = head is Uint8List ? head : Uint8List.fromList(head);
  switch (mediaKindOf(b)) {
    case MediaKind.picture:
      return Untyped.picture;
    case MediaKind.audio:
      // The importer says what it is (an audiobook's file is known by its
      // name before this is asked).
      return Untyped.forImport;
    case null:
  }
  // A book's own first bytes: PDF, a zip (EPUB, DOCX, ODT, CBZ), DjVu, RTF,
  // a Word 97-2003 file, RAR and 7-Zip (comics), MOBI, a tar (CBT).
  if (_has(b, 0, '%PDF'.codeUnits) ||
      _has(b, 0, const [0x50, 0x4B, 0x03, 0x04]) ||
      _has(b, 0, 'AT&TFORM'.codeUnits) ||
      _has(b, 0, r'{\rtf'.codeUnits) ||
      _has(b, 0, const [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) ||
      _has(b, 0, 'Rar!'.codeUnits) ||
      _has(b, 0, const [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C]) ||
      _has(b, 60, 'BOOKMOBI'.codeUnits) ||
      _has(b, 60, 'TEXtREAd'.codeUnits) ||
      _has(b, 257, 'ustar'.codeUnits)) {
    return Untyped.forImport;
  }
  final lower = name.toLowerCase();
  final dot = lower.lastIndexOf('.');
  if (dot >= 0 && _bookExtensions.contains(lower.substring(dot))) return Untyped.forImport;
  // Words: a text, an HTML page, an FB2.
  if (!looksBinary(b)) return Untyped.forImport;
  return Untyped.neither;
}

/// [f], found by its first bytes ([head]) to be a picture, typed as the
/// picture it is, so that it joins the pictures of pages ([isPicture]).
PickedFile typedAsPicture(PickedFile f, List<int> head) {
  final String mime;
  if (_has(head, 4, 'ftypavi'.codeUnits)) {
    mime = 'image/avif';
  } else if (_has(head, 4, 'ftyp'.codeUnits)) {
    mime = 'image/heic';
  } else if (_has(head, 0, const [0xFF, 0xD8, 0xFF])) {
    mime = 'image/jpeg';
  } else if (_has(head, 0, const [0x89, 0x50, 0x4E, 0x47])) {
    mime = 'image/png';
  } else if (_has(head, 0, 'GIF8'.codeUnits)) {
    mime = 'image/gif';
  } else if (_has(head, 8, 'WEBP'.codeUnits)) {
    mime = 'image/webp';
  } else if (_has(head, 0, 'BM'.codeUnits)) {
    mime = 'image/bmp';
  } else {
    mime = 'image/tiff';
  }
  return PickedFile(path: f.path, name: f.name, mime: mime);
}

/// [files] brought in, each with no real type ([hasNoRealType]) looked at
/// by its first bytes: a picture (a lone HEIC photo shared from the Files
/// app as application/octet-stream) is typed as one, to join the pictures
/// of pages; one that is neither a picture nor a book is set apart in
/// `neither`, not tried as a book. Files typed already, or that [known]
/// knows (an audiobook's), are left as they are, in their order.
Future<({List<PickedFile> files, List<PickedFile> neither})> sortUntyped(
  List<PickedFile> files, {
  bool Function(PickedFile f)? known,
}) async {
  final out = <PickedFile>[];
  final neither = <PickedFile>[];
  for (final f in files) {
    if (!hasNoRealType(f.mime) || isPicture(f) || (known?.call(f) ?? false)) {
      out.add(f);
      continue;
    }
    final head = await _headOf(f.path);
    if (head == null) {
      // Not read here: the importer says what is wrong with it.
      out.add(f);
      continue;
    }
    switch (untypedKind(f.name, head)) {
      case Untyped.picture:
        out.add(typedAsPicture(f, head));
      case Untyped.forImport:
        out.add(f);
      case Untyped.neither:
        neither.add(f);
    }
  }
  return (files: out, neither: neither);
}

/// The first few kilobytes of the file at [path]; null when it cannot be read.
Future<Uint8List?> _headOf(String path) async {
  try {
    final raf = await File(path).open();
    try {
      return await raf.read(4096);
    } finally {
      await raf.close();
    }
  } on FileSystemException {
    return null;
  }
}

/// [pictures] in the order their pages go: by name, numbers as numbers
/// (page 2 before page 10), which is the order a camera took them in.
List<PickedFile> inPageOrder(List<PickedFile> pictures) =>
    [...pictures]..sort((a, b) => compareNatural(a.name, b.name));

final _digits = RegExp(r'\d+|\D+');

/// [a] before [b] as people sort names: runs of digits by their number.
int compareNatural(String a, String b) {
  final x = _digits.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
  final y = _digits.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final p = x[i], q = y[i];
    final m = int.tryParse(p), n = int.tryParse(q);
    final c = m != null && n != null ? (m != n ? m.compareTo(n) : p.length.compareTo(q.length)) : p.compareTo(q);
    if (c != 0) return c;
  }
  return x.length.compareTo(y.length);
}

/// A camera's or the phone's own name for a picture (IMG_20261130_…,
/// PXL_…, Screenshot_…): it says nothing of the book.
final _madeName = RegExp(r'^(img|pxl|dsc|dcim|mvimg|photo|image|screenshot|scan|wp|signal|whatsapp)[\W_]*\d',
    caseSensitive: false);

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// What a book of [pictures] is called until the reader names it: a lone
/// picture's own name, when it has one of its own; else "Pages, 30 Nov
/// 2026".
String picturesTitle(List<PickedFile> pictures, DateTime now) {
  if (pictures.length == 1) {
    final name = pictures.single.name;
    final dot = name.lastIndexOf('.');
    final stem = (dot > 0 ? name.substring(0, dot) : name).replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (stem.isNotEmpty && !_madeName.hasMatch(name)) return stem;
  }
  return 'Pages, ${now.day} ${_months[now.month - 1]} ${now.year}';
}

/// The file name of a book of pictures called [title].
String picturesFileName(String title) {
  final t = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return '${t.isEmpty ? 'Pages' : t}.pdf';
}

/// [pages] with the one at [from] moved to [to], counted as the list stands
/// once it is out of its place (as a drag in the pages sheet reports it).
List<T> movedPage<T>(List<T> pages, int from, int to) {
  if (from < 0 || from >= pages.length) return pages;
  final out = [...pages];
  final page = out.removeAt(from);
  out.insert(to.clamp(0, out.length), page);
  return out;
}

/// [pages] without the one at [at]. Never the last one: a book has a page.
List<T> withoutPage<T>(List<T> pages, int at) =>
    pages.length <= 1 || at < 0 || at >= pages.length ? pages : ([...pages]..removeAt(at));

/// What to say of the pictures a book of pages was made without: [heic],
/// HEIC photos, which Android 8 cannot read (ImagesPdf.kt); [skipped], the
/// rest that could not be read. With [none], the book was not made at all.
List<String> picturesLeftOut({required List<String> skipped, required List<String> heic, bool none = false}) => [
      if (none) 'None of those pictures could be read.',
      if (heic.isNotEmpty) 'HEIC photos need Android 9 or later: ${heic.length} left out.',
      if (skipped.isNotEmpty && !none) 'Left out, as they could not be read: ${skipped.join(', ')}',
    ];
