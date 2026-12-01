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
