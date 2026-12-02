import 'dart:typed_data';

import 'zp.dart';

// IW44, the wavelet coding of a DjVu page's greyscale and colour layers
// (BG44, a page's background, or the whole page of a scan kept as a
// photograph). Decoding only, and of the brightness alone (the colour is
// decoded, as it is interleaved with it, and not drawn): a page's picture
// for OCR to read. Ported from DjVuLibre's IW44Image.cpp (Leon Bottou,
// GPL-2.0 or later), whose layout the DjVu 3 specification describes.
//
// A picture is cut into blocks of 32 by 32 wavelet coefficients, sent a
// "slice" at a time (one band of one bit-plane, coarse to fine), over one
// or several chunks; each chunk adds detail to what came before.

/// An IW44 picture, decoded chunk by chunk (its BG44, BM44 or PM44 chunks,
/// in order): [add] each, then [grey].
class Iw44Picture {
  _Map? _y, _cb, _cr;
  _Codec? _yCodec, _cbCodec, _crCodec;
  int _slice = 0;
  int _serial = 0;
  int _crcbDelay = 0;

  /// Whether it is coded in grey (or, being colour, its brightness is to be
  /// read the other way up: see [grey]).
  bool _greyCoded = false;

  int get width => _y?.width ?? 0;
  int get height => _y?.height ?? 0;

  /// One more chunk's data, from [start] to [end] of [data]. Throws a
  /// [FormatException] for data that does not decode or does not follow on.
  void add(Uint8List data, {int start = 0, int? end}) {
    final stop = end ?? data.length;
    if (stop - start < 2) throw const FormatException('IW44 chunk too short');
    var at = start;
    final serial = data[at++];
    final slices = data[at++];
    if (serial != _serial) throw const FormatException('IW44 chunks out of order');
    if (serial == 0) {
      if (stop - at < 6) throw const FormatException('IW44 chunk too short');
      final major = data[at++];
      final minor = data[at++];
      if ((major & 0x7F) != 1 || minor > 2) throw const FormatException('IW44 of a version not known');
      final w = (data[at] << 8) | data[at + 1];
      final h = (data[at + 2] << 8) | data[at + 3];
      at += 4;
      var delay = 0;
      if (minor >= 2) {
        if (at >= stop) throw const FormatException('IW44 chunk too short');
        delay = data[at++] & 0x7F;
      }
      if (w == 0 || h == 0) throw const FormatException('IW44 picture of no size');
      _greyCoded = major & 0x80 != 0;
      _crcbDelay = _greyCoded ? -1 : delay;
      _y = _Map(w, h);
      _yCodec = _Codec(_y!);
      if (_crcbDelay >= 0) {
        _cb = _Map(w, h);
        _cr = _Map(w, h);
        _cbCodec = _Codec(_cb!);
        _crCodec = _Codec(_cr!);
      }
    } else if (_y == null) {
      throw const FormatException('IW44 chunk before its first');
    }
    final zp = ZpDecoder(data, at, stop);
    final last = _slice + slices;
    var more = true;
    while (more && _slice < last) {
      more = _yCodec!.slice(zp);
      if (_cbCodec != null && _crcbDelay <= _slice) {
        // Not `||`: each must read its slice.
        final cb = _cbCodec!.slice(zp);
        final cr = _crCodec!.slice(zp);
        more = more || cb || cr;
      }
      _slice++;
    }
    _serial++;
  }

  /// The picture's brightness, a byte a pixel (0 black, 255 white), its
  /// rows from the top down.
  Uint8List grey() {
    final y = _y;
    if (y == null) throw const FormatException('IW44 picture with no data');
    final signed = y.reconstruct();
    final w = y.width, h = y.height;
    final out = Uint8List(w * h);
    // DjVuLibre draws a colour picture's brightness as y + 128, and a grey
    // one's as 127 - y.
    final flip = _greyCoded;
    for (var row = 0; row < h; row++) {
      // The coefficients' rows count from the bottom.
      final from = (h - 1 - row) * w;
      final to = row * w;
      for (var x = 0; x < w; x++) {
        final v = signed[from + x];
        out[to + x] = flip ? 127 - v : v + 128;
      }
    }
    return out;
  }
}

/// The wavelet coefficients of one of a picture's layers (brightness, or a
/// colour's), kept as DjVuLibre keeps them: blocks of 64 buckets of 16,
/// a bucket made only when a coefficient in it is first sent.
class _Map {
  _Map(this.width, this.height)
      : bw = (width + 31) & ~31,
        bh = (height + 31) & ~31,
        blocks = ((width + 31) >> 5) * ((height + 31) >> 5) {
    _buckets = List<Int16List?>.filled(blocks * 64, null);
  }

  final int width, height;
  final int bw, bh;
  final int blocks;
  late final List<Int16List?> _buckets;

  Int16List? bucket(int block, int n) => _buckets[block * 64 + n];

  Int16List make(int block, int n) => _buckets[block * 64 + n] ??= Int16List(16);

  /// The layer drawn: a signed byte a pixel (-128 to 127), [width] by
  /// [height], its rows from the bottom up.
  Int8List reconstruct() {
    final data = Int16List(bw * bh);
    final perRow = bw >> 5;
    for (var b = 0; b < blocks; b++) {
      final top = (b ~/ perRow) * 32, left = (b % perRow) * 32;
      for (var n1 = 0; n1 < 64; n1++) {
        final d = _buckets[b * 64 + n1];
        if (d == null) continue;
        for (var n2 = 0; n2 < 16; n2++) {
          final v = d[n2];
          if (v == 0) continue;
          final loc = _zigzag[(n1 << 4) | n2];
          data[(top + (loc >> 5)) * bw + left + (loc & 31)] = v;
        }
      }
    }
    for (var scale = 16; scale >= 1; scale >>= 1) {
      _filterV(data, width, height, bw, scale);
      _filterH(data, width, height, bw, scale);
    }
    final out = Int8List(width * height);
    for (var i = 0; i < height; i++) {
      final row = i * bw;
      for (var j = 0; j < width; j++) {
        var x = (data[row + j] + 32) >> 6;
        if (x < -128) {
          x = -128;
        } else if (x > 127) {
          x = 127;
        }
        out[i * width + j] = x;
      }
    }
    return out;
  }
}

/// Where coefficient n of a block lies in its 32 by 32 square: n's bits
/// taken in turn for the column and the row, lowest first, each read from
/// its top bit down.
final _zigzag = Int32List.fromList([
  for (var n = 0; n < 1024; n++) _zigzagOf(n),
]);

int _zigzagOf(int n) {
  var x = 0, y = 0;
  for (var i = 0; i < 5; i++) {
    x = (x << 1) | (n & 1);
    n >>= 1;
    y = (y << 1) | (n & 1);
    n >>= 1;
  }
  return y * 32 + x;
}

const _quant = [
  0x004000, 0x008000, 0x008000, 0x010000, 0x010000, 0x010000, 0x020000, 0x020000, //
  0x020000, 0x040000, 0x040000, 0x040000, 0x080000, 0x040000, 0x040000, 0x080000,
];

/// Each band's first bucket and how many it has; band 0 holds the coarsest
/// sixteen coefficients.
const _bandStart = [0, 1, 2, 3, 4, 8, 12, 16, 32, 48];
const _bandSize = [1, 1, 1, 1, 4, 4, 4, 16, 16, 16];

// A coefficient's state in a slice.
const _zero = 1, _active = 2, _new = 4, _unknown = 8;

/// Decoding one layer, slice after slice.
class _Codec {
  _Codec(this.map) {
    for (var i = 0; i < 4; i++) {
      _quantLo[i] = _quant[i];
    }
    for (var i = 4; i < 8; i++) {
      _quantLo[i] = _quant[4];
    }
    for (var i = 8; i < 12; i++) {
      _quantLo[i] = _quant[5];
    }
    for (var i = 12; i < 16; i++) {
      _quantLo[i] = _quant[6];
    }
    _quantHi[0] = 0;
    for (var j = 1; j < 10; j++) {
      _quantHi[j] = _quant[6 + j];
    }
  }

  final _Map map;
  final _quantLo = Int32List(16);
  final _quantHi = Int32List(10);
  int _band = 0;
  int _bit = 1;

  final _coeffState = Uint8List(256);
  final _bucketState = Uint8List(16);
  final _ctxStart = Uint8List(32);
  final _ctxBucket = Uint8List(80);
  final _ctxMant = Uint8List(1);
  final _ctxRoot = Uint8List(1);

  /// One slice; false once there is nothing more to code.
  bool slice(ZpDecoder zp) {
    if (_bit < 0) return false;
    if (!_isNullSlice(_band)) {
      for (var b = 0; b < map.blocks; b++) {
        _buckets(zp, _band, b, _bandStart[_band], _bandSize[_band]);
      }
    }
    // Finer next time.
    _quantHi[_band] >>= 1;
    if (_band == 0) {
      for (var i = 0; i < 16; i++) {
        _quantLo[i] >>= 1;
      }
    }
    if (++_band >= 10) {
      _band = 0;
      _bit++;
      if (_quantHi[9] == 0) {
        _bit = -1;
        return false;
      }
    }
    return true;
  }

  bool _isNullSlice(int band) {
    if (band == 0) {
      var isNull = true;
      for (var i = 0; i < 16; i++) {
        final t = _quantLo[i];
        _coeffState[i] = _zero;
        if (t > 0 && t < 0x8000) {
          _coeffState[i] = _unknown;
          isNull = false;
        }
      }
      return isNull;
    }
    final t = _quantHi[band];
    return !(t > 0 && t < 0x8000);
  }

  int _prepare(int fbucket, int nbucket, int block) {
    var bbstate = 0;
    final cstate = _coeffState;
    if (fbucket != 0) {
      for (var buckno = 0; buckno < nbucket; buckno++) {
        final off = buckno << 4;
        var bstate = 0;
        final p = map.bucket(block, fbucket + buckno);
        if (p == null) {
          bstate = _unknown;
        } else {
          for (var i = 0; i < 16; i++) {
            final c = p[i] != 0 ? _active : _unknown;
            cstate[off + i] = c;
            bstate |= c;
          }
        }
        _bucketState[buckno] = bstate;
        bbstate |= bstate;
      }
    } else {
      final p = map.bucket(block, 0);
      if (p == null) {
        bbstate = _unknown;
      } else {
        for (var i = 0; i < 16; i++) {
          var c = cstate[i];
          if (c != _zero) c = p[i] != 0 ? _active : _unknown;
          cstate[i] = c;
          bbstate |= c;
        }
      }
      _bucketState[0] = bbstate;
    }
    return bbstate;
  }

  void _buckets(ZpDecoder zp, int band, int block, int fbucket, int nbucket) {
    var bbstate = _prepare(fbucket, nbucket, block);
    final cstate = _coeffState;
    // Whether anything in the band becomes active.
    if (nbucket < 16 || bbstate & _active != 0) {
      bbstate |= _new;
    } else if (bbstate & _unknown != 0) {
      if (zp.decode(_ctxRoot, 0) != 0) bbstate |= _new;
    }
    // Which buckets.
    if (bbstate & _new != 0) {
      for (var buckno = 0; buckno < nbucket; buckno++) {
        if (_bucketState[buckno] & _unknown == 0) continue;
        var ctx = 0;
        if (band > 0) {
          var k = (fbucket + buckno) << 2;
          final b = map.bucket(block, k >> 4);
          if (b != null) {
            k &= 0xF;
            if (b[k] != 0) ctx++;
            if (b[k + 1] != 0) ctx++;
            if (b[k + 2] != 0) ctx++;
            if (ctx < 3 && b[k + 3] != 0) ctx++;
          }
        }
        if (bbstate & _active != 0) ctx |= 4;
        if (zp.decode(_ctxBucket, band * 8 + ctx) != 0) _bucketState[buckno] |= _new;
      }
    }
    // Which coefficients, and their signs.
    if (bbstate & _new != 0) {
      var thres = _quantHi[band];
      for (var buckno = 0; buckno < nbucket; buckno++) {
        if (_bucketState[buckno] & _new == 0) continue;
        final off = buckno << 4;
        var p = map.bucket(block, fbucket + buckno);
        if (p == null) {
          p = map.make(block, fbucket + buckno);
          if (fbucket == 0) {
            for (var i = 0; i < 16; i++) {
              if (cstate[off + i] != _zero) cstate[off + i] = _unknown;
            }
          } else {
            for (var i = 0; i < 16; i++) {
              cstate[off + i] = _unknown;
            }
          }
        }
        var gotcha = 0;
        for (var i = 0; i < 16; i++) {
          if (cstate[off + i] & _unknown != 0) gotcha++;
        }
        for (var i = 0; i < 16; i++) {
          if (cstate[off + i] & _unknown == 0) continue;
          if (band == 0) thres = _quantLo[i];
          var ctx = gotcha >= 7 ? 7 : gotcha;
          if (_bucketState[buckno] & _active != 0) ctx |= 8;
          if (zp.decode(_ctxStart, ctx) != 0) {
            cstate[off + i] |= _new;
            final half = thres >> 1;
            final coeff = thres + half - (half >> 2);
            p[i] = zp.decodeIw() != 0 ? -coeff : coeff;
          }
          if (cstate[off + i] & _new != 0) {
            gotcha = 0;
          } else if (gotcha > 0) {
            gotcha--;
          }
        }
      }
    }
    // The next bit of those already active.
    if (bbstate & _active != 0) {
      var thres = _quantHi[band];
      for (var buckno = 0; buckno < nbucket; buckno++) {
        if (_bucketState[buckno] & _active == 0) continue;
        final off = buckno << 4;
        final p = map.bucket(block, fbucket + buckno);
        if (p == null) continue;
        for (var i = 0; i < 16; i++) {
          if (cstate[off + i] & _active == 0) continue;
          final was = p[i];
          var coeff = was < 0 ? -was : was;
          if (band == 0) thres = _quantLo[i];
          if (coeff <= 3 * thres) {
            coeff += thres >> 2;
            if (zp.decode(_ctxMant, 0) != 0) {
              coeff += thres >> 1;
            } else {
              coeff = coeff - thres + (thres >> 1);
            }
          } else {
            if (zp.decodeIw() != 0) {
              coeff += thres >> 1;
            } else {
              coeff = coeff - thres + (thres >> 1);
            }
          }
          p[i] = was > 0 ? coeff : -coeff;
        }
      }
    }
  }
}

/// The inverse wavelet transform's vertical pass at [scale], on [d]: the
/// picture [w] by [h] with rows [rowsize] apart (DjVuLibre's filter_bv).
void _filterV(Int16List d, int w, int h, int rowsize, int scale) {
  var y = 0;
  final s = scale * rowsize;
  final s3 = s + s + s;
  h = ((h - 1) ~/ scale) + 1;
  var p = 0;
  while (y - 3 < h) {
    // Lifting.
    {
      var q = p;
      final e = q + w;
      if (y >= 3 && y + 3 < h) {
        while (q < e) {
          final a = d[q - s] + d[q + s];
          final b = d[q - s3] + d[q + s3];
          d[q] -= ((a << 3) + a - b + 16) >> 5;
          q += scale;
        }
      } else if (y < h) {
        var q1 = y + 1 < h ? q + s : -1;
        var q3 = y + 3 < h ? q + s3 : -1;
        while (q < e) {
          final int a, b;
          if (y >= 3) {
            a = d[q - s] + (q1 >= 0 ? d[q1] : 0);
            b = d[q - s3] + (q3 >= 0 ? d[q3] : 0);
          } else if (y >= 1) {
            a = d[q - s] + (q1 >= 0 ? d[q1] : 0);
            b = q3 >= 0 ? d[q3] : 0;
          } else {
            a = q1 >= 0 ? d[q1] : 0;
            b = q3 >= 0 ? d[q3] : 0;
          }
          d[q] -= ((a << 3) + a - b + 16) >> 5;
          q += scale;
          if (q1 >= 0) q1 += scale;
          if (q3 >= 0) q3 += scale;
        }
      }
    }
    // Interpolation.
    {
      var q = p - s3;
      final e = q + w;
      if (y >= 6 && y < h) {
        while (q < e) {
          final a = d[q - s] + d[q + s];
          final b = d[q - s3] + d[q + s3];
          d[q] += ((a << 3) + a - b + 8) >> 4;
          q += scale;
        }
      } else if (y >= 3) {
        var q1 = y - 2 < h ? q + s : q - s;
        while (q < e) {
          final a = d[q - s] + d[q1];
          d[q] += (a + 1) >> 1;
          q += scale;
          q1 += scale;
        }
      }
    }
    y += 2;
    p += s + s;
  }
}

/// The horizontal pass (DjVuLibre's filter_bh).
void _filterH(Int16List d, int w, int h, int rowsize, int scale) {
  var y = 0;
  final s = scale;
  final s3 = s + s + s;
  rowsize *= scale;
  var p = 0;
  while (y < h) {
    var q = p;
    final e = p + w;
    var a0 = 0, a1 = 0, a2 = 0, a3 = 0;
    var b0 = 0, b1 = 0, b2 = 0, b3 = 0;
    if (q < e) {
      // x = 0
      if (q + s < e) a2 = d[q + s];
      if (q + s3 < e) a3 = d[q + s3];
      b2 = b3 = d[q] - ((((a1 + a2) << 3) + (a1 + a2) - a0 - a3 + 16) >> 5);
      d[q] = b3;
      q += s + s;
    }
    if (q < e) {
      // x = 2
      a0 = a1;
      a1 = a2;
      a2 = a3;
      if (q + s3 < e) a3 = d[q + s3];
      b3 = d[q] - ((((a1 + a2) << 3) + (a1 + a2) - a0 - a3 + 16) >> 5);
      d[q] = b3;
      q += s + s;
    }
    if (q < e) {
      // x = 4
      b1 = b2;
      b2 = b3;
      a0 = a1;
      a1 = a2;
      a2 = a3;
      if (q + s3 < e) a3 = d[q + s3];
      b3 = d[q] - ((((a1 + a2) << 3) + (a1 + a2) - a0 - a3 + 16) >> 5);
      d[q] = b3;
      d[q - s3] = d[q - s3] + ((b1 + b2 + 1) >> 1);
      q += s + s;
    }
    while (q + s3 < e) {
      a0 = a1;
      a1 = a2;
      a2 = a3;
      a3 = d[q + s3];
      b0 = b1;
      b1 = b2;
      b2 = b3;
      b3 = d[q] - ((((a1 + a2) << 3) + (a1 + a2) - a0 - a3 + 16) >> 5);
      d[q] = b3;
      d[q - s3] = d[q - s3] + ((((b1 + b2) << 3) + (b1 + b2) - b0 - b3 + 8) >> 4);
      q += s + s;
    }
    while (q < e) {
      // w - 3 <= x < w
      a0 = a1;
      a1 = a2;
      a2 = a3;
      a3 = 0;
      b0 = b1;
      b1 = b2;
      b2 = b3;
      b3 = d[q] - ((((a1 + a2) << 3) + (a1 + a2) - a0 - a3 + 16) >> 5);
      d[q] = b3;
      d[q - s3] = d[q - s3] + ((((b1 + b2) << 3) + (b1 + b2) - b0 - b3 + 8) >> 4);
      q += s + s;
    }
    while (q - s3 < e) {
      // w <= x < w + 3
      b0 = b1;
      b1 = b2;
      b2 = b3;
      if (q - s3 >= p) d[q - s3] = d[q - s3] + ((b1 + b2 + 1) >> 1);
      q += s + s;
    }
    y += scale;
    p += rowsize;
  }
}
