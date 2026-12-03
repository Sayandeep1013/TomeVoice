import 'dart:convert';
import 'dart:typed_data';

import 'pdf.dart' show PdfBookmark;

/// A black-and-white picture of a page: [width] by [height] pixels packed
/// eight a byte (the first the highest bit), its rows from the top down,
/// each starting on a byte; a set bit is black. [dpi] is how many of its
/// pixels go to an inch, and [rotate] how far it is to be turned to stand
/// upright, clockwise: 0, 90, 180 or 270.
typedef BitonalPage = ({int width, int height, double dpi, int rotate, Uint8List bits});

/// Pages written as a PDF of pictures, one a page, as a scan's PDF is: the
/// shape TomeVoice reads with OCR (a scanned PDF, or pictures of pages
/// bound into one: ImagesPdf.kt). Each page is sized so its picture is at
/// its own resolution, and kept whole, as 1 bit a pixel, deflated.
///
/// Written as it goes, to [write]: a book of three hundred pages is never
/// all in memory. [deflate] packs a picture as zlib does (the PDF's
/// FlateDecode): dart:io's ZLibCodec on the phone.
///
/// Nothing in it changes from one run to the next (no dates), so the same
/// pages make the same file, and the same book.
class BitonalPdfWriter {
  BitonalPdfWriter(this._write, {required Uint8List Function(Uint8List data) deflate}) : _deflate = deflate {
    // A binary comment after the header, as PDF asks of files with binary
    // data in them.
    _emit([...latin1.encode('%PDF-1.4\n%'), 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]);
  }

  final void Function(List<int> bytes) _write;
  final Uint8List Function(Uint8List data) _deflate;
  int _at = 0;

  /// Where each object starts, by its number (1 up).
  final _offsets = <int, int>{};
  final _pageObjects = <int>[];

  // The catalogue, the page tree and the document's information are 1, 2
  // and 3; pages come after, three objects each.
  int _next = 4;

  int get pages => _pageObjects.length;

  void _emit(List<int> bytes) {
    _write(bytes);
    _at += bytes.length;
  }

  void _object(int n, String dictionary, [List<int>? stream]) {
    _offsets[n] = _at;
    if (stream == null) {
      _emit(latin1.encode('$n 0 obj\n$dictionary\nendobj\n'));
      return;
    }
    _emit(latin1.encode('$n 0 obj\n$dictionary\nstream\n'));
    _emit(stream);
    _emit(latin1.encode('\nendstream\nendobj\n'));
  }

  /// One more page.
  void addPage(BitonalPage page) {
    final w = page.width, h = page.height;
    if (w <= 0 || h <= 0) throw ArgumentError('A page of no size');
    final stride = (w + 7) >> 3;
    if (page.bits.length < stride * h) throw ArgumentError('A page with too few pixels');
    // PDF's grey: a 0 bit is black.
    final inverted = Uint8List(stride * h);
    for (var i = 0; i < inverted.length; i++) {
      inverted[i] = ~page.bits[i] & 0xFF;
    }
    final packed = _deflate(inverted);
    final pw = _points(w * 72 / page.dpi), ph = _points(h * 72 / page.dpi);
    final pageNo = _next, contentsNo = _next + 1, imageNo = _next + 2;
    _next += 3;
    final rotate = page.rotate % 360 == 0 ? '' : ' /Rotate ${page.rotate % 360}';
    _object(
      pageNo,
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $pw $ph]$rotate '
      '/Resources << /XObject << /Im0 $imageNo 0 R >> >> /Contents $contentsNo 0 R >>',
    );
    final draw = latin1.encode('q $pw 0 0 $ph 0 0 cm /Im0 Do Q');
    _object(contentsNo, '<< /Length ${draw.length} >>', draw);
    _object(
      imageNo,
      '<< /Type /XObject /Subtype /Image /Width $w /Height $h /ColorSpace /DeviceGray '
      '/BitsPerComponent 1 /Filter /FlateDecode /Length ${packed.length} >>',
      packed,
    );
    _pageObjects.add(pageNo);
  }

  /// The end of the file: the page tree, the bookmarks ([outline], each to
  /// a page counted from 0, nested by level), the title and author, and the
  /// table of where everything is.
  void finish({String? title, String? author, List<PdfBookmark> outline = const []}) {
    if (_pageObjects.isEmpty) throw StateError('A PDF of no pages');
    _object(2, '<< /Type /Pages /Kids [${_pageObjects.map((n) => '$n 0 R').join(' ')}] /Count ${_pageObjects.length} >>');
    final outlineRoot = _outline(outline);
    _object(1, '<< /Type /Catalog /Pages 2 0 R${outlineRoot == null ? '' : ' /Outlines $outlineRoot 0 R'} >>');
    final info = [
      if (title != null && title.trim().isNotEmpty) '/Title ${_text(title.trim())}',
      if (author != null && author.trim().isNotEmpty) '/Author ${_text(author.trim())}',
      '/Producer (TomeVoice)',
    ].join(' ');
    _object(3, '<< $info >>');
    final xref = _at;
    final count = _next;
    final table = StringBuffer('xref\n0 $count\n0000000000 65535 f \n');
    for (var n = 1; n < count; n++) {
      final at = _offsets[n];
      // Numbers given out and not used (none, as written) are free.
      table.write(at == null ? '0000000000 65535 f \n' : '${at.toString().padLeft(10, '0')} 00000 n \n');
    }
    table.write('trailer\n<< /Size $count /Root 1 0 R /Info 3 0 R >>\nstartxref\n$xref\n%%EOF\n');
    _emit(latin1.encode(table.toString()));
  }

  /// The outline's objects; its root's number, or null for none.
  int? _outline(List<PdfBookmark> marks) {
    final items = [
      for (final m in marks)
        if (m.title.trim().isNotEmpty) m,
    ];
    if (items.isEmpty) return null;
    final root = _next++;
    final numbers = [for (var i = 0; i < items.length; i++) _next++];
    // Each item's parent (-1: the root) and children, by its level: the
    // nearest item before it of a lower level is its parent.
    final parent = List<int>.filled(items.length, -1);
    final children = <int, List<int>>{-1: []};
    final open = <int>[];
    for (var i = 0; i < items.length; i++) {
      while (open.isNotEmpty && items[open.last].level >= items[i].level) {
        open.removeLast();
      }
      parent[i] = open.isEmpty ? -1 : open.last;
      (children[parent[i]] ??= []).add(i);
      open.add(i);
    }
    int countOf(int i) {
      final kids = children[i] ?? const [];
      return kids.length + kids.fold<int>(0, (n, k) => n + countOf(k));
    }

    String ref(int i) => '${i < 0 ? root : numbers[i]} 0 R';
    for (var i = 0; i < items.length; i++) {
      final siblings = children[parent[i]]!;
      final at = siblings.indexOf(i);
      final kids = children[i] ?? const [];
      final page = items[i].page;
      _object(
        numbers[i],
        [
          '<< /Title ${_text(items[i].title.trim())} /Parent ${ref(parent[i])}',
          if (at > 0) '/Prev ${ref(siblings[at - 1])}',
          if (at < siblings.length - 1) '/Next ${ref(siblings[at + 1])}',
          if (kids.isNotEmpty) '/First ${ref(kids.first)} /Last ${ref(kids.last)} /Count ${-countOf(i)}',
          if (page >= 0 && page < _pageObjects.length) '/Dest [${_pageObjects[page]} 0 R /Fit]',
          '>>',
        ].join(' '),
      );
    }
    final top = children[-1]!;
    _object(root, '<< /Type /Outlines /First ${ref(top.first)} /Last ${ref(top.last)} /Count ${countOf(-1)} >>');
    return root;
  }

  /// [s] as a PDF text string: UTF-16 with its byte order mark, in hex.
  static String _text(String s) {
    final out = StringBuffer('<FEFF');
    for (final unit in s.codeUnits) {
      out.write(unit.toRadixString(16).padLeft(4, '0').toUpperCase());
    }
    out.write('>');
    return out.toString();
  }

  /// A size in points, to a hundredth.
  static String _points(double v) {
    final s = v.toStringAsFixed(2);
    return s.endsWith('.00') ? s.substring(0, s.length - 3) : s;
  }
}
