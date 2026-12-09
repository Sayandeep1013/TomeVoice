import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import 'theme.dart' show Motion;

/// A line of text whose figures roll when they change, as on a meter: only
/// the characters that changed move, each set sliding out of a slot the
/// height of the line while the new ones slide in (up for a number growing,
/// down for one falling, as a time left counts down). The rest of the line
/// stands still.
///
/// It is one line, laid out and read by a screen reader as a plain [Text]
/// would be; while it rolls, that [Text] is drawn clear and a painter draws
/// the two lines over it. They are only moved and clipped, never drawn at a
/// new size, so no letter is drawn anew on any frame. A change that is not
/// a few figures (a whole new sentence) is shown at once, as is any change
/// with animations off.
class RollingText extends StatefulWidget {
  const RollingText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.overflow = TextOverflow.ellipsis,
    this.duration = const Duration(milliseconds: 280),
    this.tabular = true,
  });

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final TextOverflow overflow;
  final Duration duration;

  /// Figures all as wide as each other, so a number does not shift sideways
  /// as its digits change.
  final bool tabular;

  /// Where [from] and [to] differ: the first character that is not the
  /// same, and the end of the part that changed in each (the same tail
  /// after it is left alone). Null when they are the same.
  static ({int start, int fromEnd, int toEnd})? changeOf(String from, String to) {
    if (from == to) return null;
    var p = 0;
    while (p < from.length && p < to.length && from.codeUnitAt(p) == to.codeUnitAt(p)) {
      p++;
    }
    var s = 0;
    while (s < from.length - p &&
        s < to.length - p &&
        from.codeUnitAt(from.length - 1 - s) == to.codeUnitAt(to.length - 1 - s)) {
      s++;
    }
    return (start: p, fromEnd: from.length - s, toEnd: to.length - s);
  }

  /// Whether the change from [from] to [to] rolls: a few characters, figures
  /// among them. Anything bigger is a new line, shown at once.
  static bool rolls(String from, String to) {
    final c = changeOf(from, to);
    if (c == null) return false;
    final a = from.substring(c.start, c.fromEnd);
    final b = to.substring(c.start, c.toEnd);
    if (a.length > 6 || b.length > 6) return false;
    final digit = RegExp(r'\d');
    return digit.hasMatch(a) || digit.hasMatch(b);
  }

  /// Whether [to] rolls in from below (the number grew) rather than from
  /// above (it fell).
  static bool upwards(String from, String to) {
    final c = changeOf(from, to);
    if (c == null) return true;
    final a = num.tryParse(from.substring(c.start, c.fromEnd).trim());
    final b = num.tryParse(to.substring(c.start, c.toEnd).trim());
    if (a == null || b == null) return true;
    return b >= a;
  }

  @override
  State<RollingText> createState() => _RollingTextState();
}

class _RollingTextState extends State<RollingText> with SingleTickerProviderStateMixin {
  late final _t = AnimationController(vsync: this, duration: widget.duration, value: 1)
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed && _from != null && mounted) setState(() => _from = null);
    });

  /// The line rolling away; null at rest.
  String? _from;

  /// Whether it is rolling now (for tests).
  bool get rolling => _from != null;

  @override
  void didUpdateWidget(RollingText old) {
    super.didUpdateWidget(old);
    _t.duration = widget.duration;
    if (old.text == widget.text) return;
    if (Motion.reduced(context) || !RollingText.rolls(old.text, widget.text)) {
      _t.value = 1;
      _from = null;
      return;
    }
    _from = old.text;
    _t.forward(from: 0);
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var style = DefaultTextStyle.of(context).style.merge(widget.style);
    if (widget.tabular) {
      style = style.copyWith(fontFeatures: [...?style.fontFeatures, const FontFeature.tabularFigures()]);
    }
    final from = _from;
    final align = widget.textAlign ?? DefaultTextStyle.of(context).textAlign ?? TextAlign.start;
    final text = Text(
      widget.text,
      // Drawn clear while the painter draws it rolling; laid out and read
      // out all the same.
      style: from == null || style.foreground != null ? style : style.copyWith(color: const Color(0x00000000)),
      textAlign: align,
      maxLines: 1,
      overflow: widget.overflow,
    );
    if (from == null || style.foreground != null) return text;
    return CustomPaint(
      foregroundPainter: _RollPainter(
        animation: _t,
        from: from,
        to: widget.text,
        style: style,
        align: align,
        direction: Directionality.of(context),
        scaler: MediaQuery.textScalerOf(context),
        ellipsis: widget.overflow == TextOverflow.ellipsis,
      ),
      child: text,
    );
  }
}

class _RollPainter extends CustomPainter {
  _RollPainter({
    required this.animation,
    required this.from,
    required this.to,
    required this.style,
    required this.align,
    required this.direction,
    required this.scaler,
    required this.ellipsis,
  }) : super(repaint: animation);

  final Animation<double> animation;
  final String from, to;
  final TextStyle style;
  final TextAlign align;
  final TextDirection direction;
  final TextScaler scaler;
  final bool ellipsis;

  TextPainter _lay(String s, double width) => TextPainter(
        text: TextSpan(text: s, style: style),
        textAlign: align,
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
        ellipsis: ellipsis ? '…' : null,
      )..layout(minWidth: width, maxWidth: width);

  @override
  void paint(Canvas canvas, Size size) {
    // Two short lines laid out for each frame of a quarter of a second:
    // cheaper than keeping them, and nothing to let go of after.
    final a = _lay(to, size.width), b = _lay(from, size.width);
    try {
      _roll(canvas, size, a, b);
    } finally {
      a.dispose();
      b.dispose();
    }
  }

  void _roll(Canvas canvas, Size size, TextPainter a, TextPainter b) {
    final change = RollingText.changeOf(from, to);
    if (change == null || a.didExceedMaxLines || b.didExceedMaxLines) {
      a.paint(canvas, Offset.zero);
      return;
    }
    double x(TextPainter p, int i) => p.getOffsetForCaret(TextPosition(offset: i), Rect.zero).dx;
    final h = size.height;
    final t = Motion.out.transform(animation.value.clamp(0.0, 1.0));
    final up = RollingText.upwards(from, to) ? 1.0 : -1.0;
    final aL = x(a, change.start), aR = x(a, change.toEnd);
    final bL = x(b, change.start), bR = x(b, change.fromEnd);
    final left = aL < aR ? aL : aR, right = aL < aR ? aR : aL;
    // What did not change, where it now stands.
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(-2, 0, left, h));
    a.paint(canvas, Offset.zero);
    canvas
      ..restore()
      ..save()
      ..clipRect(Rect.fromLTRB(right, 0, size.width + 2, h));
    a.paint(canvas, Offset.zero);
    canvas.restore();
    // The new figures rolling in to their slot, the old rolling out of
    // theirs, each slot the line's height.
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(left, 0, right, h));
    a.paint(canvas, Offset(0, up * h * (1 - t)));
    canvas.restore();
    final oL = bL < bR ? bL : bR, oR = bL < bR ? bR : bL;
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(oL, 0, oR, h));
    b.paint(canvas, Offset(0, -up * h * t));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RollPainter old) =>
      old.from != from || old.to != to || old.style != style || old.align != align || old.scaler != scaler;
}
