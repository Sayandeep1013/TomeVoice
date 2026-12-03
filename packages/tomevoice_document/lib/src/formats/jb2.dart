// SPDX-License-Identifier: GPL-2.0-or-later
// Ported from DjVuLibre:
// Copyright (c) 2002 Leon Bottou and Yann Le Cun.
// Copyright (c) 2001 AT&T.

import 'dart:typed_data';

import 'zp.dart';

// JB2, the black-and-white layer of a DjVu page (its Sjbz chunk) and the
// shapes pages share (Djbz): the page's marks, most of them letters, each
// coded once as a shape and then placed wherever it is printed. Decoding
// only, ported from DjVuLibre's JB2Image.cpp (Leon Bottou, GPL-2.0 or
// later), whose layout the DjVu 3 specification describes. Each shape's
// pixels are coded by the ZP-coder (zp.dart) in the context of the pixels
// above and to the left of them, or of a shape it is a copy of.

/// A shape: [width] by [height] pixels, a byte each (1 black), its rows
/// from the bottom up, as JB2 counts them.
class Jb2Shape {
  Jb2Shape(this.width, this.height) : bits = Uint8List(width * height);

  final int width;
  final int height;
  final Uint8List bits;

  /// Where its black pixels lie: the columns and rows of the first and
  /// last. An empty shape has its [right] and [top] at -1.
  late final ({int left, int right, int bottom, int top}) box = _box();

  ({int left, int right, int bottom, int top}) _box() {
    var left = width, right = -1, bottom = height, top = -1;
    for (var y = 0; y < height; y++) {
      final row = y * width;
      for (var x = 0; x < width; x++) {
        if (bits[row + x] == 0) continue;
        if (x < left) left = x;
        if (x > right) right = x;
        if (y < bottom) bottom = y;
        top = y;
      }
    }
    // As DjVuLibre has it for a shape with nothing in it.
    if (right < 0) return (left: 0, right: -1, bottom: 0, top: -1);
    return (left: left, right: right, bottom: bottom, top: top);
  }
}

/// A page's black-and-white layer: its size in pixels, its shapes and where
/// each mark is placed (shape, left, bottom; from the page's bottom left).
class Jb2Image {
  Jb2Image(this.width, this.height, this.shapes, this.blits);

  final int width;
  final int height;
  final List<Jb2Shape> shapes;

  /// Three numbers a mark: its shape, its left column and its bottom row.
  final List<int> blits;

  int get marks => blits.length ~/ 3;

  /// The page drawn: [width] by [height], packed eight pixels a byte (the
  /// first the highest bit), its rows from the top down, each starting on a
  /// byte; a set bit is black.
  Uint8List render() {
    final stride = (width + 7) >> 3;
    final out = Uint8List(stride * height);
    for (var i = 0; i < blits.length; i += 3) {
      final s = shapes[blits[i]];
      final left = blits[i + 1], bottom = blits[i + 2];
      for (var y = 0; y < s.height; y++) {
        final py = height - 1 - (bottom + y);
        if (py < 0) break;
        if (py >= height) continue;
        final row = py * stride;
        final from = y * s.width;
        for (var x = 0; x < s.width; x++) {
          if (s.bits[from + x] == 0) continue;
          final px = left + x;
          if (px < 0 || px >= width) continue;
          out[row + (px >> 3)] |= 0x80 >> (px & 7);
        }
      }
    }
    return out;
  }
}

/// The shapes of a JB2 dictionary (a Djbz chunk), which pages that include
/// it start their own shapes from.
List<Jb2Shape> decodeJb2Dictionary(Uint8List data, {int start = 0, int? end}) {
  final d = _Jb2Decoder(ZpDecoder(data, start, end ?? data.length), const [], dictionary: true);
  d.run();
  return d.shapes;
}

/// A page's black-and-white layer, from its Sjbz chunk. [dictionary] is
/// the shapes it inherits, when it says it needs some (see
/// [decodeJb2Dictionary]); null when the page has none to give it.
/// [oldBug]: as DjVuLibre places copies of shapes in files made before
/// version 19 of the format (see the page's INFO).
///
/// Throws a [FormatException] for data that does not decode.
Jb2Image decodeJb2Image(
  Uint8List data, {
  int start = 0,
  int? end,
  List<Jb2Shape>? dictionary,
  bool oldBug = false,
}) {
  final d = _Jb2Decoder(ZpDecoder(data, start, end ?? data.length), dictionary, dictionary: false, oldBug: oldBug);
  d.run();
  return Jb2Image(d.columns, d.rows, d.shapes, d.blits);
}

// Record types.
const _startOfData = 0,
    _newMark = 1,
    _newMarkLibraryOnly = 2,
    _newMarkImageOnly = 3,
    _matchedRefine = 4,
    _matchedRefineLibraryOnly = 5,
    _matchedRefineImageOnly = 6,
    _matchedCopy = 7,
    _nonMarkData = 8,
    _requiredDictOrReset = 9,
    _preservedComment = 10,
    _endOfData = 11;

const _bigPositive = 262142;
const _bigNegative = -262143;

// The numbers' contexts, each the root of a tree of bit contexts.
const _recordType = 0,
    _matchIndex = 1,
    _commentLength = 2,
    _commentByte = 3,
    _absLocX = 4,
    _absLocY = 5,
    _absSizeX = 6,
    _absSizeY = 7,
    _imageSize = 8,
    _inheritedCount = 9,
    _relLocXCurrent = 10,
    _relLocXLast = 11,
    _relLocYCurrent = 12,
    _relLocYLast = 13,
    _relSizeX = 14,
    _relSizeY = 15;

/// The most bit contexts numbers may use before the data counts as damaged
/// (an encoder starts them over at 20000).
const _maxCells = 1 << 22;

/// The most pixels a page may have (16000 pixels square; a 600 dpi scan of
/// an A3 page is 70 million): more is a damaged size.
const _maxPagePixels = 1 << 28;

/// The most pixels a dictionary's shape may have (4000 square); a page's
/// may be as big as its page. More is a damaged size.
const _maxShapePixels = 1 << 24;

class _Jb2Decoder {
  _Jb2Decoder(this.zp, List<Jb2Shape>? inherited, {required this.dictionary, this.oldBug = false})
      : _inherited = inherited;

  final ZpDecoder zp;
  final bool dictionary;
  final bool oldBug;
  final List<Jb2Shape>? _inherited;

  final shapes = <Jb2Shape>[];
  final blits = <int>[];
  int columns = 0, rows = 0;

  // The library: the shapes later marks may match, by their number there.
  final _lib = <int>[];

  // Coding numbers: a binary tree of contexts per number, grown as needed.
  final _roots = List<int>.filled(16, 0);
  var _cellBits = Uint8List(1024);
  var _left = Int32List(1024);
  var _right = Int32List(1024);
  var _cells = 1;

  final _direct = Uint8List(1024);
  final _cross = Uint8List(2048);
  final _refinementFlag = Uint8List(1);
  final _offsetType = Uint8List(1);

  bool _started = false;
  int _lastRight = 0, _lastBottom = 0, _lastRowLeft = 0, _lastRowBottom = 0;
  final _short = List<int>.filled(3, 0);
  int _shortPos = 0;

  void run() {
    for (;;) {
      final type = _num(_startOfData, _endOfData, _recordType);
      if (type == _endOfData) break;
      _record(type);
    }
    if (!_started) throw const FormatException('JB2 data has no start');
  }

  void _record(int type) {
    switch (type) {
      case _startOfData:
        if (_started) throw const FormatException('JB2 data starts twice');
        final w = _num(0, _bigPositive, _imageSize);
        final h = _num(0, _bigPositive, _imageSize);
        if (dictionary) {
          if (w != 0 || h != 0) throw const FormatException('A JB2 dictionary with a size');
          _lastRowBottom = 0;
        } else {
          if (w == 0 || h == 0) throw const FormatException('A JB2 page with no size');
          if (w * h > _maxPagePixels) throw const FormatException('A JB2 page of a damaged size');
          columns = w;
          rows = h;
          _lastRowBottom = h;
        }
        _lastRowLeft = 0;
        _lastRight = 0;
        _fillShort(_lastRowBottom);
        _started = true;
        // Whether refinements are lossless: nothing to do with it here.
        zp.decode(_refinementFlag, 0);
        // The library starts with the shapes inherited, if any.
        for (var i = 0; i < shapes.length; i++) {
          _lib.add(i);
        }
      case _requiredDictOrReset:
        if (!_started) {
          final count = _num(0, _bigPositive, _inheritedCount);
          final inherited = _inherited;
          if (count > 0 && (inherited == null || inherited.length != count)) {
            throw const FormatException('JB2 page needs shapes it was not given');
          }
          if (shapes.isNotEmpty) throw const FormatException('JB2 shapes inherited twice');
          if (count > 0) shapes.addAll(inherited!);
        } else {
          _resetNumbers();
        }
      case _preservedComment:
        final n = _num(0, _bigPositive, _commentLength);
        for (var i = 0; i < n; i++) {
          _num(0, 255, _commentByte);
        }
      case _newMark || _newMarkImageOnly || _newMarkLibraryOnly || _nonMarkData:
        _need(type);
        final s = _absoluteSize();
        _directly(s);
        shapes.add(s);
        final no = shapes.length - 1;
        if (type != _newMarkImageOnly && type != _nonMarkData) _lib.add(no);
        if (type == _nonMarkData) {
          final left = _num(1, columns, _absLocX);
          final top = _num(1, rows, _absLocY);
          blits.addAll([no, left - 1, top - s.height]);
        } else if (type != _newMarkLibraryOnly) {
          final at = _relativeLocation(s.height, s.width);
          blits.addAll([no, at.left, at.bottom]);
        }
      case _matchedRefine || _matchedRefineImageOnly || _matchedRefineLibraryOnly:
        _need(type);
        final match = _match();
        final parent = shapes[_lib[match]];
        final b = parent.box;
        final s = _relativeSize(b.right - b.left + 1, b.top - b.bottom + 1);
        // DjVuLibre codes no pixels for a page's library-only refinement
        // (and encodes none): read as it does.
        if (dictionary || type != _matchedRefineLibraryOnly) _byCrossCoding(s, parent);
        shapes.add(s);
        final no = shapes.length - 1;
        if (type != _matchedRefineImageOnly) _lib.add(no);
        if (type != _matchedRefineLibraryOnly) {
          final at = _relativeLocation(s.height, s.width);
          blits.addAll([no, at.left, at.bottom]);
        }
      case _matchedCopy:
        _need(type);
        final match = _match();
        final no = _lib[match];
        final s = shapes[no];
        final b = s.box;
        final at = oldBug
            ? _relativeLocation(s.height, s.width)
            : _relativeLocation(b.top - b.bottom + 1, b.right - b.left + 1);
        blits.addAll([no, at.left - b.left, at.bottom - b.bottom]);
      default:
        throw const FormatException('Unknown JB2 record');
    }
  }

  /// Records that a dictionary cannot hold, and none before the start.
  void _need(int type) {
    if (!_started) throw const FormatException('JB2 record before its start');
    if (dictionary && type != _newMarkLibraryOnly && type != _matchedRefineLibraryOnly) {
      throw const FormatException('A JB2 dictionary places a mark');
    }
  }

  int _match() {
    if (_lib.isEmpty) throw const FormatException('JB2 matches a shape in an empty library');
    return _num(0, _lib.length - 1, _matchIndex);
  }

  Jb2Shape _shape(int w, int h) {
    final most = dictionary || columns * rows < _maxShapePixels ? _maxShapePixels : columns * rows;
    if (w < 0 || h < 0 || w > 0xFFFF || h > 0xFFFF || w * h > most) {
      throw const FormatException('A JB2 shape of a damaged size');
    }
    return Jb2Shape(w, h);
  }

  Jb2Shape _absoluteSize() {
    final w = _num(0, _bigPositive, _absSizeX);
    final h = _num(0, _bigPositive, _absSizeY);
    return _shape(w, h);
  }

  Jb2Shape _relativeSize(int cw, int ch) {
    final dx = _num(_bigNegative, _bigPositive, _relSizeX);
    final dy = _num(_bigNegative, _bigPositive, _relSizeY);
    return _shape(cw + dx, ch + dy);
  }

  void _fillShort(int v) {
    _short[0] = _short[1] = _short[2] = v;
    _shortPos = 0;
  }

  /// The median of the last three bottoms, the newest [v] among them.
  int _updateShort(int v) {
    if (++_shortPos == 3) _shortPos = 0;
    final s = _short;
    s[_shortPos] = v;
    return (s[0] >= s[1])
        ? ((s[0] > s[2]) ? ((s[1] >= s[2]) ? s[1] : s[2]) : s[0])
        : ((s[0] < s[2]) ? ((s[1] >= s[2]) ? s[2] : s[1]) : s[0]);
  }

  /// Where a mark of [h] rows and [w] columns goes: on a new line of marks,
  /// from the start of the last line, or on the same line, from the mark
  /// before. Its left column and bottom row, from 0.
  ({int left, int bottom}) _relativeLocation(int h, int w) {
    if (!_started) throw const FormatException('JB2 mark before its start');
    final newRow = zp.decode(_offsetType, 0) != 0;
    int left, bottom;
    if (newRow) {
      final dx = _num(_bigNegative, _bigPositive, _relLocXLast);
      final dy = _num(_bigNegative, _bigPositive, _relLocYLast);
      left = _lastRowLeft + dx;
      final top = _lastRowBottom + dy;
      bottom = top - h + 1;
      _lastRowLeft = left;
      _lastRight = left + w - 1;
      _lastBottom = _lastRowBottom = bottom;
      _fillShort(bottom);
    } else {
      final dx = _num(_bigNegative, _bigPositive, _relLocXCurrent);
      final dy = _num(_bigNegative, _bigPositive, _relLocYCurrent);
      left = _lastRight + dx;
      bottom = _lastBottom + dy;
      _lastRight = left + w - 1;
      _lastBottom = _updateShort(bottom);
    }
    return (left: left - 1, bottom: bottom - 1);
  }

  /// A shape's pixels coded on their own: each in the context of the ten
  /// pixels nearest it above and to its left.
  void _directly(Jb2Shape s) {
    final w = s.width;
    // Rows with two pixels of white before and three after (the context of
    // the column after the last is made, and not used): the two above, and
    // this one.
    var up2 = Uint8List(w + 5), up1 = Uint8List(w + 5), up0 = Uint8List(w + 5);
    final bits = s.bits;
    final ctx = _direct;
    for (var y = s.height - 1; y >= 0; y--) {
      var context = (up2[1] << 9) |
          (up2[2] << 8) |
          (up2[3] << 7) |
          (up1[0] << 6) |
          (up1[1] << 5) |
          (up1[2] << 4) |
          (up1[3] << 3) |
          (up1[4] << 2) |
          (up0[0] << 1) |
          up0[1];
      for (var x = 0; x < w;) {
        final n = zp.decode(ctx, context);
        up0[2 + x++] = n;
        // Column x now: up2 x+1, up1 x+2, up0 x-1 (the pixel just read).
        context = ((context << 1) & 0x37a) | (up1[x + 4] << 2) | (up2[x + 3] << 7) | n;
      }
      bits.setRange(y * w, y * w + w, up0, 2);
      final t = up2;
      up2 = up1;
      up1 = up0;
      up0 = t..fillRange(0, t.length, 0);
    }
  }

  /// A shape's pixels coded as changes to [parent]'s: each in the context
  /// of four pixels above and to its left and the nine of the parent around
  /// it, the two lined up by the middles of their marks.
  void _byCrossCoding(Jb2Shape s, Jb2Shape parent) {
    final dw = s.width, dh = s.height;
    final b = parent.box;
    final xd2c = (dw ~/ 2 - dw + 1) - ((b.right - b.left + 1) ~/ 2 - b.right);
    final yd2c = (dh ~/ 2 - dh + 1) - ((b.top - b.bottom + 1) ~/ 2 - b.top);
    if (xd2c < -15 || xd2c > 15 || yd2c < -15 || yd2c > 15) {
      throw const FormatException('A JB2 refinement out of place');
    }
    // The parent's rows lined up with this shape's, with a pixel of white
    // before and two after (as below): column x of this shape is index x + 1.
    Uint8List parentRow(int y) {
      final row = Uint8List(dw + 3);
      if (y < 0 || y >= parent.height) return row;
      final from = y * parent.width;
      for (var i = 0; i < dw + 3; i++) {
        final px = i - 1 + xd2c;
        if (px >= 0 && px < parent.width) row[i] = parent.bits[from + px];
      }
      return row;
    }

    // This shape's row above and its row now, as the parent's.
    var up1 = Uint8List(dw + 3), up0 = Uint8List(dw + 3);
    final ctx = _cross;
    final bits = s.bits;
    for (var dy = dh - 1; dy >= 0; dy--) {
      final cy = dy + yd2c;
      final xup1 = parentRow(cy + 1), xup0 = parentRow(cy), xdn1 = parentRow(cy - 1);
      var context = (up1[0] << 10) |
          (up1[1] << 9) |
          (up1[2] << 8) |
          (up0[0] << 7) |
          (xup1[1] << 6) |
          (xup0[0] << 5) |
          (xup0[1] << 4) |
          (xup0[2] << 3) |
          (xdn1[0] << 2) |
          (xdn1[1] << 1) |
          xdn1[2];
      for (var x = 0; x < dw;) {
        final n = zp.decode(ctx, context);
        up0[1 + x++] = n;
        context = ((context << 1) & 0x636) |
            (up1[x + 2] << 8) |
            (xup1[x + 1] << 6) |
            (xup0[x + 2] << 3) |
            xdn1[x + 2] |
            (n << 7);
      }
      bits.setRange(dy * dw, dy * dw + dw, up0, 1);
      final t = up1;
      up1 = up0;
      up0 = t..fillRange(0, t.length, 0);
    }
  }

  void _resetNumbers() {
    _roots.fillRange(0, _roots.length, 0);
    _cells = 1;
    _cellBits.fillRange(0, _cellBits.length, 0);
    _left.fillRange(0, _left.length, 0);
    _right.fillRange(0, _right.length, 0);
  }

  int _newCell() {
    if (_cells >= _cellBits.length) {
      if (_cells >= _maxCells) throw const FormatException('JB2 numbers use too many contexts');
      final n = _cellBits.length * 2;
      _cellBits = Uint8List(n)..setRange(0, _cells, _cellBits);
      _left = Int32List(n)..setRange(0, _cells, _left);
      _right = Int32List(n)..setRange(0, _cells, _right);
    }
    final c = _cells++;
    _cellBits[c] = 0;
    _left[c] = _right[c] = 0;
    return c;
  }

  /// A number from [low] to [high], coded bit by bit down the tree of
  /// contexts rooted at [root]: its sign, then how many bits it has, then
  /// those bits.
  int _num(int low, int high, int root) {
    var negative = false;
    var cutoff = 0;
    var phase = 1;
    var range = -1;
    // Where the context for the next bit is kept: a root (0), or a left (1)
    // or right (2) child of a cell.
    var where = 0, at = root;
    while (range != 1) {
      var cell = where == 0 ? _roots[at] : (where == 1 ? _left[at] : _right[at]);
      if (cell == 0) {
        cell = _newCell();
        if (where == 0) {
          _roots[at] = cell;
        } else if (where == 1) {
          _left[at] = cell;
        } else {
          _right[at] = cell;
        }
      }
      final decision = low >= cutoff || (high >= cutoff && zp.decode(_cellBits, cell) != 0);
      where = decision ? 2 : 1;
      at = cell;
      switch (phase) {
        case 1:
          negative = !decision;
          if (negative) {
            final temp = -low - 1;
            low = -high - 1;
            high = temp;
          }
          phase = 2;
          cutoff = 1;
        case 2:
          if (!decision) {
            phase = 3;
            range = (cutoff + 1) ~/ 2;
            if (range == 1) {
              cutoff = 0;
            } else {
              cutoff -= range ~/ 2;
            }
          } else {
            cutoff += cutoff + 1;
          }
        case 3:
          range ~/= 2;
          if (range != 1) {
            if (!decision) {
              cutoff -= range ~/ 2;
            } else {
              cutoff += range ~/ 2;
            }
          } else if (!decision) {
            cutoff--;
          }
      }
    }
    return negative ? -cutoff - 1 : cutoff;
  }
}
