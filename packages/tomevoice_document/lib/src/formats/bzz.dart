// SPDX-License-Identifier: GPL-2.0-or-later
// Ported from DjVuLibre:
// Copyright (c) 2002 Leon Bottou and Yann Le Cun.
// Copyright (c) 2001 AT&T.

import 'dart:typed_data';

import 'zp.dart';

export 'zp.dart' show zpTable;

// BZZ, the compression DjVu keeps its text layers, outlines, annotations and
// directories in: blocks sorted by the Burrows-Wheeler transform, each byte
// then coded as its place in a move-to-front list (kept in order of how
// often bytes come up), and those places coded bit by bit by the ZP-coder,
// an adaptive binary arithmetic coder (zp.dart). Decoding only, ported from
// DjVuLibre's BSByteStream.cpp (Leon Bottou, GPL-2.0 or later), whose
// layout the DjVu 3 specification describes.

/// The most a block may hold: DjVuLibre's limit (4096 KB).
const _maxBlock = 4096 * 1024;

/// [data] (from [start] to [end]) unpacked.
///
/// Throws a [FormatException] when the data is cut short or does not decode,
/// and when it would unpack to more than [maxLength] bytes: a damaged stream
/// can claim blocks of any size, and a page's text is never that long.
Uint8List bzzDecode(Uint8List data, {int start = 0, int? end, int maxLength = 64 << 20}) {
  final zp = ZpDecoder(data, start, end ?? data.length);
  // The contexts carry over from one block to the next.
  final ctx = Uint8List(300);
  final out = BytesBuilder(copy: false);
  for (;;) {
    final size = _decodeRaw(zp, 24);
    if (size == 0) break;
    if (size > _maxBlock) throw const FormatException('BZZ block too large');
    if (out.length + size > maxLength) throw const FormatException('BZZ data too long');
    out.add(_decodeBlock(zp, ctx, size));
  }
  return out.takeBytes();
}

/// A number of [bits] bits, each coded at even odds.
int _decodeRaw(ZpDecoder zp, int bits) {
  final m = 1 << bits;
  var n = 1;
  while (n < m) {
    n = (n << 1) | zp.decodeEven();
  }
  return n - m;
}

/// A number of [bits] bits, coded in the binary tree of contexts that
/// starts at [ctx][base].
int _decodeBinary(ZpDecoder zp, Uint8List ctx, int base, int bits) {
  final m = 1 << bits;
  var n = 1;
  while (n < m) {
    n = (n << 1) | zp.decode(ctx, base + n - 1);
  }
  return n - m;
}

/// How many entries of the move-to-front list keep a count of their use.
const _freqMax = 4;

/// Contexts for the first two places of the list, by the place before.
const _ctxIds = 3;

/// One block: [size] bytes, the last of them the block's end marker, which
/// is not returned.
Uint8List _decodeBlock(ZpDecoder zp, Uint8List ctx, int size) {
  // How fast the counts of use forget.
  var fshift = 0;
  if (zp.decodeEven() != 0) {
    fshift++;
    if (zp.decodeEven() != 0) fshift++;
  }
  final mtf = Uint8List.fromList([for (var i = 0; i < 256; i++) i]);
  final freq = List<int>.filled(_freqMax, 0);
  var fadd = 4;
  final data = Uint8List(size);
  var mtfno = 3;
  var markerpos = -1;
  for (var i = 0; i < size; i++) {
    final ctxid = mtfno < _ctxIds - 1 ? mtfno : _ctxIds - 1;
    var cx = 0;
    if (zp.decode(ctx, cx + ctxid) != 0) {
      mtfno = 0;
    } else {
      cx += _ctxIds;
      if (zp.decode(ctx, cx + ctxid) != 0) {
        mtfno = 1;
      } else {
        cx += _ctxIds;
        mtfno = 256;
        // Places 2-3, 4-7, 8-15 ... 128-255: a bit says which range, then
        // the place within it.
        for (var bits = 1; bits <= 7; bits++) {
          if (zp.decode(ctx, cx) != 0) {
            mtfno = (1 << bits) + _decodeBinary(zp, ctx, cx + 1, bits);
            break;
          }
          cx += 1 << bits;
        }
      }
    }
    if (mtfno == 256) {
      // The end marker: where the sorted block's first row was.
      data[i] = 0;
      markerpos = i;
      continue;
    }
    final c = mtf[mtfno];
    data[i] = c;
    // Move the byte up the list as far as its count of use says.
    fadd += fadd >> fshift;
    if (fadd > 0x10000000) {
      fadd >>= 24;
      for (var k = 0; k < _freqMax; k++) {
        freq[k] >>= 24;
      }
    }
    var fc = fadd;
    if (mtfno < _freqMax) fc = (fc + freq[mtfno]) & 0xFFFFFFFF;
    var k = mtfno;
    for (; k >= _freqMax; k--) {
      mtf[k] = mtf[k - 1];
    }
    for (; k > 0 && fc >= freq[k - 1]; k--) {
      mtf[k] = mtf[k - 1];
      freq[k] = freq[k - 1];
    }
    mtf[k] = c;
    freq[k] = fc;
  }

  if (markerpos < 1 || markerpos >= size) throw const FormatException('BZZ block has no end marker');
  // Undo the sort: each row's byte, and its rank among the rows ending in
  // that byte.
  final posn = Uint32List(size);
  final count = List<int>.filled(256, 0);
  for (var i = 0; i < size; i++) {
    if (i == markerpos) continue;
    final c = data[i];
    posn[i] = (c << 24) | (count[c] & 0xFFFFFF);
    count[c]++;
  }
  var last = 1;
  for (var i = 0; i < 256; i++) {
    final n = count[i];
    count[i] = last;
    last += n;
  }
  var i = 0;
  last = size - 1;
  while (last > 0) {
    final n = posn[i];
    final c = n >> 24;
    data[--last] = c;
    i = count[c] + (n & 0xFFFFFF);
  }
  if (i != markerpos) throw const FormatException('BZZ block does not unsort');
  return Uint8List.sublistView(data, 0, size - 1);
}
