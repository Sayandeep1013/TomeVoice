import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'theme.dart' show Motion;

/// The give of something pressed: it settles a little under the finger (a
/// touch wider, a touch shorter) and, let go, eases back to its shape, with
/// no bounce. It only ticks while it moves; at rest it costs nothing. With
/// animations off it stays still.
///
/// Either told whether it is down ([pressed], from the InkWell inside it),
/// or listening to the finger itself ([Jelly.listen]): a press that turns
/// into a scroll lets go at once, so a list does not wobble as it moves.
class Jelly extends StatefulWidget {
  const Jelly({super.key, required this.pressed, required this.child, this.strength = 1})
      : _listens = false;

  /// Listens to the finger on [child] itself (no InkWell to ask).
  const Jelly.listen({super.key, required this.child, this.strength = 1})
      : pressed = false,
        _listens = true;

  final bool pressed;
  final Widget child;

  /// How much it gives: 1 for a button, less for a wide row (a whole row
  /// squashing as much as a button looks like it broke).
  final double strength;

  final bool _listens;

  @override
  State<Jelly> createState() => _JellyState();
}

class _JellyState extends State<Jelly> with SingleTickerProviderStateMixin {
  /// How far down it is: 1 pressed, 0 at rest.
  late final _p = AnimationController(vsync: this);
  Offset? _from;
  bool _down = false;

  @override
  void initState() {
    super.initState();
    // Buttons are built from the first screen on: from then, where each
    // finger lands is known (see TapOrigin).
    TapOrigin.watch();
  }

  @override
  void didUpdateWidget(Jelly old) {
    super.didUpdateWidget(old);
    if (!widget._listens && old.pressed != widget.pressed) _set(widget.pressed);
  }

  void _set(bool down) {
    if (down == _down) return;
    _down = down;
    if (Motion.reduced(context)) {
      _p.value = 0;
      return;
    }
    if (down) {
      _p.animateTo(1, duration: const Duration(milliseconds: 90), curve: Curves.easeOutCubic);
    } else {
      _p.animateTo(0, duration: const Duration(milliseconds: 240), curve: Curves.easeOutCubic);
    }
  }

  @override
  void dispose() {
    _p.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = 0.05 * widget.strength;
    Widget body = AnimatedBuilder(
      animation: _p,
      builder: (context, child) {
        final p = _p.value;
        // Down: a touch wider and shorter. Always a Transform, even at rest
        // (where it is the identity and paints straight through): returning
        // the bare child at rest and a Transform once it moved swapped the
        // widget above the InkWell mid-press, which built the InkWell anew
        // and dropped the tap it was following. Any press held past a frame
        // or two (most real fingers) was lost, so buttons needed tapping
        // again and again (2.6.3).
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.diagonal3Values(1 + k * 0.35 * p, 1 - k * p, 1),
          child: child,
        );
      },
      child: widget.child,
    );
    if (!widget._listens) return body;
    return Listener(
      // Only where the child takes the finger: a round button in a square
      // gave under a press on its corner, which nothing answered.
      behavior: HitTestBehavior.deferToChild,
      onPointerDown: (e) {
        _from = e.position;
        _set(true);
      },
      onPointerMove: (e) {
        // Turned into a scroll or a drag: let go now.
        final from = _from;
        if (from != null && (e.position - from).distance > 12) {
          _from = null;
          _set(false);
        }
      },
      onPointerUp: (_) => _set(false),
      onPointerCancel: (_) => _set(false),
      child: body,
    );
  }
}

/// Where the finger last came down on the screen, and when: what a sheet or
/// a card opened by that tap comes from (see [OriginReveal]). Watched by
/// the app as a whole, once, from the first button built.
class TapOrigin {
  const TapOrigin._();

  static bool _watching = false;
  static Offset? _at;
  static DateTime? _when;

  static void watch() {
    if (_watching) return;
    _watching = true;
    GestureBinding.instance.pointerRouter.addGlobalRoute((e) {
      if (e is PointerDownEvent) {
        _at = e.position;
        _when = DateTime.now();
      }
    });
  }

  /// Where the finger came down within the last two seconds (a press and
  /// hold, then what it opened), or null.
  static Offset? get recent {
    final when = _when;
    if (when == null || DateTime.now().difference(when) > const Duration(seconds: 2)) return null;
    return _at;
  }
}

/// What a sheet or a card shows, opening out from where the finger came
/// down ([origin], or [TapOrigin.recent]): a circle growing from that point
/// (from the side of it nearest, when the point is outside) until all of it
/// shows, as the sheet itself rises. A clip only, eased out, its words never
/// drawn at a new size; nothing on the way out, and nothing at all with
/// animations off or no tap to come from.
class OriginReveal extends StatelessWidget {
  const OriginReveal({super.key, this.origin, required this.child});

  final Offset? origin;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final animation = ModalRoute.of(context)?.animation;
    final at = origin ?? TapOrigin.recent;
    if (animation == null || at == null || Motion.reduced(context)) return child;
    return AnimatedBuilder(
      animation: animation,
      child: child,
      // The same widgets opening and open, so what is in it keeps its state.
      builder: (context, child) {
        final opening = animation.status == AnimationStatus.forward && animation.value < 1;
        return ClipPath(
          clipBehavior: opening ? Clip.antiAlias : Clip.none,
          clipper: _FromPoint(at, Motion.out.transform(animation.value.clamp(0.0, 1.0)), context),
          child: child,
        );
      },
    );
  }
}

class _FromPoint extends CustomClipper<Path> {
  _FromPoint(this.at, this.t, this.context);

  /// The point, on the screen.
  final Offset at;
  final double t;
  final BuildContext context;

  @override
  Path getClip(Size size) {
    final box = context.findRenderObject();
    final rect = Offset.zero & size;
    if (box is! RenderBox || !box.attached) return Path()..addRect(rect);
    final p = box.globalToLocal(at);
    double dist(Offset c) => (c - p).distance;
    final far = [rect.topLeft, rect.topRight, rect.bottomLeft, rect.bottomRight].map(dist).reduce(math.max);
    // From the edge nearest the point when it lies outside.
    final near = rect.contains(p)
        ? 0.0
        : (Offset(p.dx.clamp(rect.left, rect.right), p.dy.clamp(rect.top, rect.bottom)) - p).distance;
    final r = near + (far - near) * t;
    return Path()..addOval(Rect.fromCircle(center: p, radius: r));
  }

  @override
  bool shouldReclip(_FromPoint old) => old.t != t || old.at != at;
}

/// [child] arriving once, the first time it is built: from a little below,
/// rising into place as it fades in. It rises rather than grows: a title
/// drawn at a new size on every frame had each of its letters drawn anew.
class PopIn extends StatefulWidget {
  const PopIn({super.key, required this.child, this.delay = Duration.zero});

  final Widget child;
  final Duration delay;

  @override
  State<PopIn> createState() => _PopInState();
}

class _PopInState extends State<PopIn> with SingleTickerProviderStateMixin {
  late final _t = AnimationController(vsync: this, duration: const Duration(milliseconds: 460) + widget.delay);
  late final _fade = CurvedAnimation(
      parent: _t, curve: Interval(_lead, math.min(1, _lead + 0.45), curve: Curves.easeOutCubic));
  late final _pop = CurvedAnimation(parent: _t, curve: Interval(_lead, 1, curve: Motion.pop));
  double get _lead => widget.delay.inMilliseconds / (460 + widget.delay.inMilliseconds);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_t.isAnimating || _t.isCompleted) return;
    if (Motion.reduced(context)) {
      _t.value = 1;
    } else {
      _t.forward();
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    _pop.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: _fade,
        child: AnimatedBuilder(
          animation: _pop,
          child: widget.child,
          builder: (context, child) {
            final v = _pop.value;
            return Transform.translate(offset: Offset(0, 10 * (1 - v)), child: child);
          },
        ),
      );
}

/// [child] lit for a moment in the accent when [value] changes, the light
/// fading as it settles: a change made somewhere else (the speed set in a
/// sheet, a bookmark kept, a book landing on a shelf) is seen where it
/// shows. Painted over [child] (a soft fill and a ring, its own shape), no
/// layer; nothing at rest, and nothing with animations off.
///
/// With [onlyTo], it lights only when [value] becomes that (a bookmark
/// kept, not taken away); with [first], also when it is first built (a book
/// just arrived). A [value] of null is a placeholder: from it, nothing
/// lights.
class ChangeGlow extends StatefulWidget {
  const ChangeGlow({
    super.key,
    required this.value,
    required this.child,
    this.radius = 999,
    this.circle = false,
    this.onlyTo,
    this.first = false,
  });

  final Object? value;
  final Widget child;
  final double radius;
  final bool circle;
  final Object? onlyTo;
  final bool first;

  /// How long the light takes to fade away.
  static const fade = Duration(milliseconds: 900);

  @override
  State<ChangeGlow> createState() => _ChangeGlowState();
}

class _ChangeGlowState extends State<ChangeGlow> with SingleTickerProviderStateMixin {
  late final _t = AnimationController(vsync: this, duration: ChangeGlow.fade, value: 1);
  bool _started = false;

  /// Whether it is lit now (for tests).
  bool get lit => _t.isAnimating;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (widget.first && !Motion.reduced(context)) _t.forward(from: 0);
  }

  @override
  void didUpdateWidget(ChangeGlow old) {
    super.didUpdateWidget(old);
    // From nothing (a placeholder while it loads) is not a change to show.
    if (old.value == widget.value || old.value == null || Motion.reduced(context)) return;
    if (widget.onlyTo != null && widget.value != widget.onlyTo) return;
    _t.forward(from: 0);
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
        foregroundPainter: _GlowPainter(_t, Theme.of(context).colorScheme.primary, widget.radius, widget.circle),
        child: widget.child,
      );
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.t, this.colour, this.radius, this.circle) : super(repaint: t);

  final Animation<double> t;
  final Color colour;
  final double radius;
  final bool circle;

  @override
  void paint(Canvas canvas, Size size) {
    final v = t.value;
    if (v >= 1) return;
    // Lit at once, then fading: quick at first, slow to go.
    final a = 1 - Curves.easeOutCubic.transform(v);
    final rect = Offset.zero & size;
    final r = circle ? size.shortestSide / 2 : math.min(radius, size.shortestSide / 2);
    final shape = circle
        ? RRect.fromRectAndRadius(Rect.fromCircle(center: rect.center, radius: r), Radius.circular(r))
        : RRect.fromRectAndRadius(rect, Radius.circular(r));
    canvas
      ..drawRRect(shape, Paint()..color = colour.withValues(alpha: 0.22 * a))
      ..drawRRect(
        shape.deflate(0.75),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = colour.withValues(alpha: 0.7 * a),
      );
  }

  @override
  bool shouldRepaint(_GlowPainter old) =>
      old.colour != colour || old.radius != radius || old.circle != circle || old.t != t;
}

/// [child] floating: rising and sinking a few pixels and leaning a hair, on
/// a slow breath (an empty screen's picture). About 30 pictures a second,
/// only while it can be seen; still with animations removed.
class Bob extends StatefulWidget {
  const Bob({super.key, required this.child, this.height = 5});

  final Widget child;
  final double height;

  @override
  State<Bob> createState() => _BobState();
}

class _BobState extends State<Bob> with WidgetsBindingObserver {
  final _time = ValueNotifier<double>(0);
  final _clock = Stopwatch();
  Timer? _timer;
  int? _frame;
  bool _on = true;

  bool get _visible {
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
    _on = !Motion.reduced(context) && TickerMode.valuesOf(context).enabled && (ModalRoute.isCurrentOf(context) ?? true);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  void _sync() {
    if (!mounted) return;
    if (!_visible) {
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

  void _next() {
    _timer = Timer(const Duration(milliseconds: 26), () {
      _timer = null;
      if (!mounted || !_visible) return;
      _frame = SchedulerBinding.instance.scheduleFrameCallback((_) {
        _frame = null;
        if (!mounted || !_visible) return;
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

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: ValueListenableBuilder<double>(
          valueListenable: _time,
          child: widget.child,
          builder: (context, t, child) => Transform(
            alignment: Alignment.center,
            transform: Matrix4.translationValues(0, -widget.height * math.sin(t * 1.6), 0)
              ..rotateZ(0.025 * math.sin(t * 0.8)),
            child: child,
          ),
        ),
      );
}
