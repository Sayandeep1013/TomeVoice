import 'dart:math' as math;
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import 'page_crop.dart';

// How one book's real pages look: their margins (cut away by TomeVoice, as
// the reader set them, or left whole) and how much their faint print is
// darkened and their paper whitened (Contrast). Kept for each book in the
// reader's settings (ListeningPrefs.pdfLookByBook), so a backup carries it
// and a replaced file keeps it. Set in the reader's settings, under Show
// the real pages (pdf_look_sheet.dart).

/// How a book's real pages lose their white margins.
enum PageMargins {
  /// Shown as printed, margins and all.
  off,

  /// Cut by TomeVoice, from where the print lies on a few pages (CropPlan).
  auto,

  /// Cut where the reader said (OwnMargins).
  own;

  static PageMargins? byName(Object? name) => values.where((m) => m.name == name).firstOrNull;
}

/// The reader's own margins for a book's pages: how much of the page is
/// cut away at each side, a fraction of its width (left, right) or height
/// (top, bottom). With [mirror], left and right swap on every other page,
/// as a printed book's inner and outer margins do.
@immutable
class OwnMargins {
  const OwnMargins({this.left = 0.08, this.top = 0.06, this.right = 0.08, this.bottom = 0.06, this.mirror = false});

  final double left;
  final double top;
  final double right;
  final double bottom;
  final bool mirror;

  /// The most cut from one side.
  static const most = 0.4;

  /// The most cut from two sides facing each other: a quarter of the page
  /// is always left either way.
  static const mostAcross = 0.75;

  /// The part of page [page] (from 0) shown, in fractions of the page.
  Rect partOf(int page) {
    final flip = mirror && page.isOdd;
    return Rect.fromLTRB(flip ? right : left, top, 1 - (flip ? left : right), 1 - bottom);
  }

  /// These margins with page [page]'s sides changed as seen on that page
  /// (on a mirrored odd page, its left is the book's right), within bounds.
  OwnMargins setOn(int page, {double? left, double? top, double? right, double? bottom, bool? mirror}) {
    final flip = this.mirror && page.isOdd;
    return OwnMargins(
      left: (flip ? right : left) ?? this.left,
      top: top ?? this.top,
      right: (flip ? left : right) ?? this.right,
      bottom: bottom ?? this.bottom,
      mirror: mirror ?? this.mirror,
    )._bounded(_changed(left: left, top: top, right: right, bottom: bottom, flip: flip));
  }

  /// Within bounds: no side past [most], and two facing sides together not
  /// past [mostAcross], both giving way alike where they are.
  OwnMargins bounded() => _bounded(null);

  /// [bounded], but where two facing sides are too much, the one not just
  /// changed ([keep]) gives way.
  OwnMargins _bounded(_Side? keep) {
    double side(double v) => v.isFinite ? v.clamp(0.0, most) : 0.0;
    var l = side(left), r = side(right), t = side(top), b = side(bottom);
    if (l + r > mostAcross) {
      if (keep == _Side.left) {
        r = mostAcross - l;
      } else if (keep == _Side.right) {
        l = mostAcross - r;
      } else {
        final k = mostAcross / (l + r);
        l *= k;
        r *= k;
      }
    }
    if (t + b > mostAcross) {
      if (keep == _Side.top) {
        b = mostAcross - t;
      } else if (keep == _Side.bottom) {
        t = mostAcross - b;
      } else {
        final k = mostAcross / (t + b);
        t *= k;
        b *= k;
      }
    }
    return OwnMargins(left: l, top: t, right: r, bottom: b, mirror: mirror);
  }

  /// The margins that leave [print] (fractions of page [page], where its
  /// print lies) with a little room round it.
  static OwnMargins around(Rect print, int page, {bool mirror = false}) {
    const room = 0.015;
    final m = OwnMargins(
      left: math.max(0, print.left - room),
      top: math.max(0, print.top - room),
      right: math.max(0, 1 - print.right - room),
      bottom: math.max(0, 1 - print.bottom - room),
    );
    // Found on an odd page of a mirrored book: its left is the book's right.
    final flip = mirror && page.isOdd;
    return OwnMargins(
      left: flip ? m.right : m.left,
      top: m.top,
      right: flip ? m.left : m.right,
      bottom: m.bottom,
      mirror: mirror,
    ).bounded();
  }

  /// The cut these make of a book whose pages are [aspect] (width over
  /// height): every page cut where the reader said, its print found or not.
  CropPlan planFor(double aspect) => CropPlan(even: partOf(0), odd: partOf(1), aspect: aspect, fixed: true);

  Map<String, Object?> toJson() => {
        'l': left,
        't': top,
        'r': right,
        'b': bottom,
        if (mirror) 'mirror': true,
      };

  static OwnMargins fromJson(Object? json) {
    if (json is! Map) return const OwnMargins();
    double at(String k, double or) => json[k] is num ? (json[k] as num).toDouble() : or;
    const d = OwnMargins();
    return OwnMargins(
      left: at('l', d.left),
      top: at('t', d.top),
      right: at('r', d.right),
      bottom: at('b', d.bottom),
      mirror: json['mirror'] == true,
    ).bounded();
  }

  @override
  bool operator ==(Object other) =>
      other is OwnMargins &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom &&
      other.mirror == mirror;

  @override
  int get hashCode => Object.hash(left, top, right, bottom, mirror);
}

enum _Side { left, top, right, bottom }

/// The side a change on a page was to, as the book has it ([flip]: a
/// mirrored odd page, whose left is the book's right).
_Side? _changed({double? left, double? top, double? right, double? bottom, required bool flip}) {
  if (left != null) return flip ? _Side.right : _Side.left;
  if (right != null) return flip ? _Side.left : _Side.right;
  if (top != null) return _Side.top;
  if (bottom != null) return _Side.bottom;
  return null;
}

/// One book's real pages as its reader set them.
@immutable
class PdfLook {
  const PdfLook({this.margins, this.own = const OwnMargins(), this.contrast = 0});

  /// How its margins go; null as the books not set go (Crop margins, the
  /// choice last made for any book: ListeningPrefs.pdfCrop).
  final PageMargins? margins;

  /// The reader's own margins, kept while another choice is made, so
  /// choosing them again finds them as they were.
  final OwnMargins own;

  /// How much faint print is darkened and the paper whitened: 0 (as
  /// printed) to 1 (strongest). See [contrastMatrix].
  final double contrast;

  /// Nothing of its own: not kept.
  bool get plain => margins == null && contrast <= 0 && own == const OwnMargins();

  /// Its margins, a book not set going by [cropDefault].
  PageMargins marginsWith({required bool cropDefault}) =>
      margins ?? (cropDefault ? PageMargins.auto : PageMargins.off);

  PdfLook copyWith({PageMargins? margins, OwnMargins? own, double? contrast}) => PdfLook(
        margins: margins ?? this.margins,
        own: own ?? this.own,
        contrast: contrast ?? this.contrast,
      );

  Map<String, Object?> toJson() => {
        if (margins != null) 'margins': margins!.name,
        if (own != const OwnMargins()) 'own': own.toJson(),
        if (contrast > 0) 'contrast': contrast,
      };

  static PdfLook fromJson(Object? json) {
    if (json is! Map) return const PdfLook();
    return PdfLook(
      margins: PageMargins.byName(json['margins']),
      own: json['own'] == null ? const OwnMargins() : OwnMargins.fromJson(json['own']),
      contrast: json['contrast'] is num ? (json['contrast'] as num).toDouble().clamp(0.0, 1.0).toDouble() : 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PdfLook && other.margins == margins && other.own == own && other.contrast == contrast;

  @override
  int get hashCode => Object.hash(margins, own, contrast);
}

/// Bumped while a book's look is being changed (a slider dragged), before
/// it is kept: the pages follow it at once.
final pdfLookMoved = ValueNotifier<int>(0);

/// The colour matrix of a page made clearer by [strength] (0 to 1): faint
/// print darker and the paper whiter, its colours greyer so a yellowed
/// scan's paper goes white with them. Rows red, green, blue and alpha, each
/// four weights and an offset out of 255; the matrix that changes nothing
/// at 0.
///
/// Each colour is first moved toward its grey by up to seven tenths, then
/// spread from a point seven tenths of the way to white: what is lighter
/// than that (the paper) goes lighter, to white, and what is darker (the
/// print) darker. At the strongest, paper a fifth of the way down from
/// white is white, and a middle grey is close to black.
List<double> contrastMatrix(double strength) {
  final s = strength.isFinite ? strength.clamp(0.0, 1.0) : 0.0;
  if (s <= 0) return identityMatrix;
  final grey = 1 - 0.7 * s;
  final spread = 1 + 2 * s;
  const pivot = 0.7 * 255;
  const weights = [0.2126, 0.7152, 0.0722];
  return [
    for (var r = 0; r < 3; r++) ...[
      for (var c = 0; c < 3; c++) spread * ((1 - grey) * weights[c] + (r == c ? grey : 0)),
      0,
      (1 - spread) * pivot,
    ],
    0, 0, 0, 1, 0,
  ];
}

/// The colour matrix that changes nothing.
const identityMatrix = <double>[
  1, 0, 0, 0, 0, //
  0, 1, 0, 0, 0,
  0, 0, 1, 0, 0,
  0, 0, 0, 1, 0,
];

/// The colour matrix of [inner] then [outer], as one: a page made clearer,
/// then drawn dark, in one pass instead of two.
List<double> combinedMatrix(List<double> outer, List<double> inner) {
  double at(List<double> m, int row, int col) => m[row * 5 + col];
  return [
    for (var r = 0; r < 4; r++) ...[
      for (var c = 0; c < 4; c++) [for (var k = 0; k < 4; k++) at(outer, r, k) * at(inner, k, c)].reduce((a, b) => a + b),
      [for (var k = 0; k < 4; k++) at(outer, r, k) * at(inner, k, 4)].reduce((a, b) => a + b) + at(outer, r, 4),
    ],
  ];
}
