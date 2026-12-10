import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'theme.dart';

/// The shape a page will have, drawn while it loads: plain faint blocks
/// where the rows, covers or lines will be, instead of a spinner on an empty
/// page. They breathe slowly (their paint a little fainter, then back),
/// drawn in one painter with no layer over them; still with animations off.
///
/// The kinds:
/// * [Skeleton.rows]: list rows, a small square and two lines each (a
///   catalogue, a source, a list of chapters).
/// * [Skeleton.covers]: book covers in a grid, a line under each.
/// * [Skeleton.carousel]: one row of covers across (a source's shelf).
/// * [Skeleton.lines]: lines of text (a page, a summary).
class Skeleton extends StatefulWidget {
  const Skeleton.rows({super.key, this.count = 8, this.leading = 44, this.padding = _page})
      : _kind = _Kind.rows,
        coverWidth = 0;

  const Skeleton.covers({super.key, this.count = 9, this.coverWidth = 104, this.padding = _page})
      : _kind = _Kind.covers,
        leading = 0;

  const Skeleton.carousel({super.key, this.count = 4, this.coverWidth = 112, this.padding = _page})
      : _kind = _Kind.carousel,
        leading = 0;

  const Skeleton.lines({super.key, this.count = 10, this.padding = _page})
      : _kind = _Kind.lines,
        leading = 0,
        coverWidth = 0;

  static const _page = EdgeInsets.symmetric(horizontal: Gap.page, vertical: Gap.m);

  final _Kind _kind;

  /// How many rows, covers or lines (as many as fit are drawn).
  final int count;

  /// A row's square, or none (0).
  final double leading;
  final double coverWidth;
  final EdgeInsets padding;

  /// How long one breath takes.
  static const breath = Duration(milliseconds: 1600);

  @override
  State<Skeleton> createState() => _SkeletonState();
}

enum _Kind { rows, covers, carousel, lines }

class _SkeletonState extends State<Skeleton> with WidgetsBindingObserver {
  final _time = ValueNotifier<double>(0);
  final _clock = Stopwatch();
  Timer? _timer;
  int? _frame;
  bool _on = true;

  bool get _breathes {
    final app = WidgetsBinding.instance.lifecycleState;
    return _on && (app == null || app == AppLifecycleState.resumed);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _on = !Motion.reduced(context) && TickerMode.valuesOf(context).enabled;
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  void _sync() {
    if (!mounted) return;
    if (!_breathes) {
      _timer?.cancel();
      _timer = null;
      if (_frame != null) SchedulerBinding.instance.cancelFrameCallbackWithId(_frame!);
      _frame = null;
      _clock.stop();
    } else if (_timer == null && _frame == null) {
      _clock.start();
      _next();
    }
  }

  // A slow breath needs few pictures: about 20 a second, so the first ones
  // (the phone's graphics still waking) stay light.
  void _next() {
    _timer = Timer(const Duration(milliseconds: 50), () {
      _timer = null;
      if (!mounted || !_breathes) return;
      _frame = SchedulerBinding.instance.scheduleFrameCallback((_) {
        _frame = null;
        if (!mounted || !_breathes) return;
        _time.value = _clock.elapsedMicroseconds / 1e6;
        _next();
      });
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    if (_frame != null) SchedulerBinding.instance.cancelFrameCallbackWithId(_frame!);
    _time.dispose();
    super.dispose();
  }

  /// Its height where it may be as tall as it likes (in a list): what its
  /// [Skeleton.count] blocks take at [width].
  double _natural(double width) {
    final w = widget;
    final inner = width - w.padding.horizontal;
    final body = switch (w._kind) {
      _Kind.rows => w.count * _SkeletonPainter.rowHeight,
      _Kind.lines => w.count * _SkeletonPainter.lineHeight,
      _Kind.carousel => w.coverWidth * 1.5 + 30,
      _Kind.covers => () {
          final across = math.max(1, ((inner + Gap.m) / (w.coverWidth + Gap.m)).floor());
          final cw = (inner - Gap.m * (across - 1)) / across;
          return (w.count / across).ceil() * (cw * 1.5 + 44);
        }(),
    };
    return body + w.padding.vertical;
  }

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Loading',
        child: LayoutBuilder(
          builder: (context, c) => SizedBox(
            width: c.hasBoundedWidth ? c.maxWidth : 320,
            height: c.hasBoundedHeight ? c.maxHeight : _natural(c.hasBoundedWidth ? c.maxWidth : 320),
            child: RepaintBoundary(
              child: CustomPaint(
                painter: _SkeletonPainter(
                  time: _time,
                  kind: widget._kind,
                  count: widget.count,
                  leading: widget.leading,
                  coverWidth: widget.coverWidth,
                  padding: widget.padding,
                  colour: Skin.inkFaintOn(context),
                ),
              ),
            ),
          ),
        ),
      );
}

class _SkeletonPainter extends CustomPainter {
  _SkeletonPainter({
    required this.time,
    required this.kind,
    required this.count,
    required this.leading,
    required this.coverWidth,
    required this.padding,
    required this.colour,
  }) : super(repaint: time);

  final ValueListenable<double> time;
  final _Kind kind;
  final int count;
  final double leading, coverWidth;
  final EdgeInsets padding;
  final Color colour;

  static const rowHeight = 68.0;
  static const lineHeight = 28.0;

  // Each line's width, as a share of what it could fill: uneven, as text is.
  static const _widths = [0.62, 0.9, 0.48, 0.78, 0.7, 0.55, 0.86, 0.66, 0.74, 0.5];

  @override
  void paint(Canvas canvas, Size size) {
    final breath = Skeleton.breath.inMicroseconds / 1e6;
    // 0.13 to 0.2 of the ink's own strength, and back.
    final a = 0.165 + 0.035 * math.sin(2 * math.pi * time.value / breath);
    final paint = Paint()..color = colour.withValues(alpha: a);
    final soft = Paint()..color = colour.withValues(alpha: a * 0.7);
    final area = padding.deflateRect(Offset.zero & size);
    if (area.isEmpty) return;
    void block(Rect r, Paint p, [double radius = 7]) =>
        canvas.drawRRect(RRect.fromRectAndRadius(r, Radius.circular(radius)), p);
    switch (kind) {
      case _Kind.rows:
        for (var i = 0; i < count; i++) {
          final top = area.top + i * rowHeight;
          if (top > area.bottom) break;
          var left = area.left;
          if (leading > 0) {
            block(Rect.fromLTWH(left, top + (rowHeight - leading) / 2 - 6, leading, leading), paint, 10);
            left += leading + Gap.m;
          }
          final w = area.right - left;
          block(Rect.fromLTWH(left, top + 12, w * _widths[i % _widths.length], 14), paint);
          block(Rect.fromLTWH(left, top + 34, w * _widths[(i + 4) % _widths.length] * 0.7, 10), soft);
        }
      case _Kind.covers:
        const gap = Gap.m;
        final across = math.max(1, ((area.width + gap) / (coverWidth + gap)).floor());
        final w = (area.width - gap * (across - 1)) / across;
        final h = w * 1.5;
        for (var i = 0; i < count; i++) {
          final row = i ~/ across, col = i % across;
          final top = area.top + row * (h + 44);
          if (top > area.bottom) break;
          final left = area.left + col * (w + gap);
          block(Rect.fromLTWH(left, top, w, h), paint, Radii.card);
          block(Rect.fromLTWH(left, top + h + 10, w * _widths[i % _widths.length], 11), soft);
        }
      case _Kind.carousel:
        final h = coverWidth * 1.5;
        for (var i = 0; i < count; i++) {
          final left = area.left + i * (coverWidth + Gap.m);
          if (left > area.right) break;
          block(Rect.fromLTWH(left, area.top, coverWidth, h), paint, Radii.card);
          block(Rect.fromLTWH(left, area.top + h + 10, coverWidth * _widths[i % _widths.length], 11), soft);
        }
      case _Kind.lines:
        for (var i = 0; i < count; i++) {
          final top = area.top + i * lineHeight;
          if (top > area.bottom) break;
          block(Rect.fromLTWH(area.left, top, area.width * _widths[i % _widths.length], 14), paint);
        }
    }
  }

  @override
  bool shouldRepaint(_SkeletonPainter old) =>
      old.kind != kind ||
      old.count != count ||
      old.leading != leading ||
      old.coverWidth != coverWidth ||
      old.padding != padding ||
      old.colour != colour;
}
