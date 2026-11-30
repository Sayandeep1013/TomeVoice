part of 'scene.dart';

// Liquid glass: clear glass laid over a light grid (by day) or a dark one (by
// night), the one scene made of nothing but light. It follows the phone's
// light and dark, as Topography does (Palette.sceneFor).
//
// What makes glass read as glass, and not as a dim see-through panel, is
// what it does to the light at its edges: the grid behind bends in a band
// along the rim (glass_surface.dart and shaders/glass.frag, for buttons), a
// thin bright rim catches the light at the upper left and again, fainter, at
// the lower right, the top of the face glows, the bottom sinks into a faint
// inner shadow, a hairline of dark rings it, and it casts a soft shadow. The
// face itself stays nearly clear. Panels (cards, settings groups, the player)
// are the frosted kind, milkier so text reads on them; buttons and pills are
// the clear kind. The grid has a soft wash of colour or two in it, so the
// bending shows colour as well as lines.

/// The glass scenes.
const glassScenes = {Scene.glassDay, Scene.glassNight};

class _Glass {
  const _Glass({
    required this.ground,
    required this.groundDeep,
    required this.grid,
    required this.blooms,
    required this.face,
    required this.frost,
    required this.rim,
    required this.contour,
    required this.shadow,
    required this.ink,
  });

  final Color ground;
  final Color groundDeep;

  /// The grid's lines.
  final Color grid;

  /// Soft washes of colour in the grid: where, how far, which colour.
  final List<(Offset, double, Color)> blooms;

  /// A button's face (clear) and a panel's (frosted).
  final Color face;
  final Color frost;

  /// The light caught along the rim.
  final Color rim;

  /// The hairline round the outside.
  final Color contour;

  /// The cast shadow.
  final Color shadow;

  /// Marks drawn on it (a divider, an ornament).
  final Color ink;
}

_Glass _glassOf(Scene scene) => scene == Scene.glassNight
    ? const _Glass(
        // A deep blue night, not a grey one: glass over it is blue glass.
        ground: Color(0xFF121733),
        groundDeep: Color(0xFF0A0D20),
        grid: Color(0xFF2E3870),
        blooms: [
          (Offset(0.92, 0.04), 0.8, Color(0x664C6BFF)),
          (Offset(0.08, 0.98), 0.85, Color(0x5C2F6DFF)),
          (Offset(0.9, 0.7), 0.5, Color(0x3324B0D0)),
          (Offset(0.2, 0.32), 0.45, Color(0x29A05CFF)),
        ],
        face: Color(0x26FFFFFF),
        frost: Color(0xA6233070),
        rim: Color(0xFFFFFFFF),
        contour: Color(0x1FFFFFFF),
        shadow: Color(0x73000000),
        ink: Color(0xFFD6D8DE),
      )
    : const _Glass(
        ground: Color(0xFFEEEFF2),
        groundDeep: Color(0xFFE2E4EA),
        grid: Color(0xFFC3C6CE),
        blooms: [
          (Offset(0.92, 0.04), 0.75, Color(0x598FB4FF)),
          (Offset(0.06, 0.96), 0.7, Color(0x4DFFB3C4)),
          (Offset(0.2, 0.32), 0.45, Color(0x2E9CF0D8)),
        ],
        face: Color(0x33FFFFFF),
        frost: Color(0xB8FAFAFC),
        rim: Color(0xFFFFFFFF),
        contour: Color(0x24000000),
        shadow: Color(0x24000000),
        ink: Color(0xFF3A3D45),
      );

/// The grid's pitch, in logical pixels.
const glassGridPitch = 28.0;

// ---------------------------------------------------------------------------
// The backdrop.

void _paintGlassBackdrop(Canvas canvas, Size size, Scene scene) {
  final g = _glassOf(scene);
  final rect = Offset.zero & size;
  canvas.drawRect(rect, Paint()..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, [g.ground, g.groundDeep]));
  // Washes of colour, soft and wide, where the bars and the player sit, so
  // the glass over them has colour to bend.
  for (final (at, reach, colour) in g.blooms) {
    final c = Offset(size.width * at.dx, size.height * at.dy);
    final r = size.longestSide * reach;
    canvas.drawCircle(c, r, Paint()..shader = ui.Gradient.radial(c, r, [colour, colour.withValues(alpha: 0)], const [0, 1]));
  }
  // The grid: hairlines, a little stronger every fourth.
  final thin = Paint()
    ..color = g.grid.withValues(alpha: 0.55)
    ..strokeWidth = 0.8;
  final strong = Paint()
    ..color = g.grid.withValues(alpha: 0.9)
    ..strokeWidth = 1;
  var i = 0;
  for (var x = glassGridPitch / 2; x < size.width; x += glassGridPitch, i++) {
    canvas.drawLine(Offset(x, 0), Offset(x, size.height), i % 4 == 0 ? strong : thin);
  }
  i = 0;
  for (var y = glassGridPitch / 2; y < size.height; y += glassGridPitch, i++) {
    canvas.drawLine(Offset(0, y), Offset(size.width, y), i % 4 == 0 ? strong : thin);
  }
}

// ---------------------------------------------------------------------------
// Glass, painted: the light on it, without the bending (which needs where it
// is on the screen: GlassSurface draws that for buttons that know).

/// The rim light round [rr]: bright where it faces the light at the upper
/// left, fainter where the light leaves at the lower right, dim along the
/// sides; a wider soft band inside it for the gloss.
void _glassRim(Canvas c, RRect rr, Scene scene, {double strength = 1}) {
  final g = _glassOf(scene);
  final night = scene == Scene.glassNight;
  final rect = rr.outerRect;
  const a = 1.0;
  Shader light(double peak, double back) => ui.Gradient.linear(
        rect.topLeft,
        rect.bottomRight,
        [
          g.rim.withValues(alpha: peak * a * strength),
          g.rim.withValues(alpha: 0.18 * a * strength),
          g.rim.withValues(alpha: 0.1 * a * strength),
          g.rim.withValues(alpha: back * a * strength),
        ],
        const [0, 0.38, 0.62, 1],
      );
  // The soft gloss band, a few pixels in.
  c.drawRRect(
    rr.deflate(2),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..shader = light(night ? 0.22 : 0.45, night ? 0.1 : 0.22),
  );
  // The crisp line on the edge.
  c.drawRRect(
    rr.deflate(0.6),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..shader = light(0.95, 0.55),
  );
}

/// The hairline of dark just outside [rr], that sets glass off a light ground.
void _glassContour(Canvas c, RRect rr, Scene scene) =>
    c.drawRRect(rr.inflate(0.4), _stroke(_glassOf(scene).contour, 0.8));

/// The face of [rr]: [face] with its top glowing and its foot in a faint
/// inner shadow.
void _glassFace(Canvas c, RRect rr, Scene scene, Color face) {
  final night = scene == Scene.glassNight;
  final rect = rr.outerRect;
  c.drawRRect(rr, _fill(face));
  c.save();
  c.clipRRect(rr);
  final top = Rect.fromLTRB(rect.left, rect.top, rect.right, rect.top + rect.height * 0.5);
  c.drawRect(
    top,
    Paint()
      ..shader = ui.Gradient.linear(top.topCenter, top.bottomCenter,
          [Colors.white.withValues(alpha: night ? 0.2 : 0.32), Colors.white.withValues(alpha: 0)]),
  );
  final foot = Rect.fromLTRB(rect.left, rect.bottom - math.min(rect.height * 0.35, 14), rect.right, rect.bottom);
  c.drawRect(
    foot,
    Paint()
      ..shader = ui.Gradient.linear(foot.topCenter, foot.bottomCenter,
          [Colors.black.withValues(alpha: 0), Colors.black.withValues(alpha: night ? 0.07 : 0.05)]),
  );
  c.restore();
}

/// The shadow [rr] casts on what is under it: only outside it, since the
/// glass is see-through and a shadow under it would darken it; none by
/// night, where it only smudged the glass's edge (it is lit instead).
void _glassShadow(Canvas c, RRect rr, Scene scene, {double lift = 1}) {
  final g = _glassOf(scene);
  final night = scene == Scene.glassNight;
  if (night) return;
  c.save();
  c.clipPath(Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(rr.outerRect.inflate(24 * lift))
    ..addRRect(rr));
  c.drawRRect(rr.shift(Offset(0, 3 * lift)), _glow(night ? g.shadow.withValues(alpha: 0.28) : g.shadow, 7 * lift));
  c.restore();
}

/// What a button's face is: clear glass, or glass tinted with [fill] where
/// [fill] is the accent (a chosen pill, a main button).
Color _glassTint(Scene scene, Color fill) {
  final g = _glassOf(scene);
  final night = scene == Scene.glassNight;
  final strong = fill.a > 0.5 && (night ? fill.computeLuminance() > 0.08 : fill.computeLuminance() < 0.55);
  return strong ? fill.withValues(alpha: 0.78) : g.face;
}

void _glassButton(Canvas c, Rect rect, Scene scene, Color fill, BorderRadius radius) {
  if (rect.isEmpty) return;
  final rr = radius.toRRect(rect);
  _glassShadow(c, rr, scene, lift: 0.7);
  _glassFace(c, rr, scene, _glassTint(scene, fill));
  _glassRim(c, rr, scene);
  _glassContour(c, rr, scene);
}

void _glassPanel(Canvas c, Rect rect, Scene scene, BorderRadius corners, {required bool lit}) {
  if (rect.isEmpty) return;
  final key = 'gp:${scene.name}:${_sizeKey(rect)}:${corners.topLeft.x.round()}:${corners.bottomLeft.x.round()}:$lit';
  _keptPicture(c, key, rect.topLeft, rect.size, (c, r) {
    final g = _glassOf(scene);
    final rr = corners.toRRect(r);
    // The player and the dock float over the books: frosted more, so the
    // covers under them do not show through.
    final night = scene == Scene.glassNight;
    _glassFace(c, rr, scene, lit ? (night ? const Color(0xE6202C66) : const Color(0xF0FAFAFC)) : g.frost);
    _glassRim(c, rr, scene, strength: 0.85);
    _glassContour(c, rr, scene);
  });
}

/// The edge of a sheet, a dialog, a menu, a card: its rim light and contour.
void _glassEdge(Canvas c, Rect rect, Scene scene, BorderRadius corners, {bool lit = false}) {
  if (rect.width < 8 || rect.height < 8) return;
  final rr = corners.toRRect(rect);
  _glassRim(c, rr, scene, strength: lit ? 1 : 0.8);
  _glassContour(c, rr, scene);
}

void _glassCoverFrame(Canvas c, Rect rect, Scene scene, double radius) =>
    _glassEdge(c, rect, scene, BorderRadius.circular(radius));

/// A bead of glass: the slider's knob, a divider's middle, the chosen row's
/// mark. [tint] colours it a little.
void _glassBead(Canvas c, Offset center, double r, Scene scene, {Color? tint}) {
  final night = scene == Scene.glassNight;
  final disc = Rect.fromCircle(center: center, radius: r);
  c.drawCircle(center + Offset(0, r * 0.18), r, _glow(_glassOf(scene).shadow, math.max(2, r * 0.35)));
  c.drawCircle(
    center,
    r,
    Paint()
      ..shader = ui.Gradient.radial(center - Offset(r * 0.3, r * 0.4), r * 1.3, [
        Colors.white.withValues(alpha: night ? 0.55 : 0.98),
        Color.lerp(Colors.white, tint ?? Colors.white, 0.25)!.withValues(alpha: night ? 0.3 : 0.8),
        (tint ?? const Color(0xFFB8C0CC)).withValues(alpha: night ? 0.35 : 0.5),
      ], const [
        0,
        0.6,
        1,
      ]),
  );
  _glassRim(c, RRect.fromRectAndRadius(disc, Radius.circular(r)), scene);
  c.drawOval(
    Rect.fromCenter(center: center - Offset(r * 0.32, r * 0.42), width: r * 0.8, height: r * 0.42),
    _fill(Colors.white.withValues(alpha: night ? 0.45 : 0.85)),
  );
}

void _glassKnob(Canvas c, Offset center, double r, Scene scene, Color colour) => _glassBead(c, center, r + 1, scene);

/// A sphere of clear glass over the grid, as an empty screen's picture: the
/// grid seen through it bent outward toward its rim, the rim lit, a soft
/// highlight, its shadow under it.
void _glassSphere(Canvas c, Size s, Scene scene) {
  final g = _glassOf(scene);
  final night = scene == Scene.glassNight;
  final m = Offset(s.width / 2, s.height / 2 - s.shortestSide * 0.04);
  final r = s.shortestSide * 0.4;
  // Its shadow on the ground.
  c.drawOval(Rect.fromCenter(center: m + Offset(0, r * 1.02), width: r * 1.5, height: r * 0.24), _glow(g.shadow, r * 0.12));
  final disc = Rect.fromCircle(center: m, radius: r);
  c.save();
  c.clipPath(Path()..addOval(disc));
  // The grid through it: lines bowed out, more toward the rim, as a lens
  // bends them.
  final line = _stroke(g.grid.withValues(alpha: 0.9), 0.9);
  final step = r / 3;
  for (var k = -3; k <= 3; k++) {
    final v = Path(), h = Path();
    for (var j = 0; j <= 24; j++) {
      final t = -1 + j / 12;
      final u = k / 3.0;
      final bend = 1 + 0.18 * (u * u + t * t);
      final px = m + Offset(u * step * 3 / bend, t * r);
      final py = m + Offset(t * r, u * step * 3 / bend);
      j == 0 ? v.moveTo(px.dx, px.dy) : v.lineTo(px.dx, px.dy);
      j == 0 ? h.moveTo(py.dx, py.dy) : h.lineTo(py.dx, py.dy);
    }
    c.drawPath(v, line);
    c.drawPath(h, line);
  }
  // The face, nearly clear: a glow at its top, a little shade at its foot.
  c.drawCircle(
    m,
    r,
    Paint()
      ..shader = ui.Gradient.radial(m - Offset(0, r * 0.35), r * 1.25, [
        Colors.white.withValues(alpha: night ? 0.08 : 0.28),
        Colors.white.withValues(alpha: 0.02),
        Colors.black.withValues(alpha: night ? 0.25 : 0.07),
      ], const [
        0,
        0.6,
        1,
      ]),
  );
  c.restore();
  _glassRim(c, RRect.fromRectAndRadius(disc, Radius.circular(r)), scene);
  // A broad soft highlight at the upper left.
  final spot = Rect.fromCenter(center: m - Offset(r * 0.42, r * 0.5), width: r * 0.62, height: r * 0.3);
  c.save();
  c.translate(spot.center.dx, spot.center.dy);
  c.rotate(-0.6);
  c.drawOval(
    Rect.fromCenter(center: Offset.zero, width: spot.width, height: spot.height),
    Paint()
      ..shader = ui.Gradient.radial(Offset.zero, spot.width / 2,
          [Colors.white.withValues(alpha: night ? 0.35 : 0.7), Colors.white.withValues(alpha: 0)]),
  );
  c.restore();
  _glassContour(c, RRect.fromRectAndRadius(disc, Radius.circular(r)), scene);
}

/// A hairline fading at its ends, a bead of glass at its middle.
void _glassDivider(Canvas c, Size s, Scene scene) {
  final g = _glassOf(scene);
  final y = s.height / 2;
  c.drawLine(
    Offset(0, y),
    Offset(s.width, y),
    Paint()
      ..strokeWidth = 0.8
      ..shader = ui.Gradient.linear(Offset(0, y), Offset(s.width, y),
          [g.ink.withValues(alpha: 0), g.ink.withValues(alpha: 0.22), g.ink.withValues(alpha: 0.22), g.ink.withValues(alpha: 0)], const [0, 0.3, 0.7, 1]),
  );
  _glassBead(c, Offset(s.width / 2, y), 4.5, scene);
}

void _glassOrnament(Canvas c, Size s, Scene scene, {required bool foot}) =>
    foot ? _glassDivider(c, s, scene) : _glassSphere(c, s, scene);

/// What moves: a soft pool of light drifting slowly over the grid, as light
/// through glass does.
void _glassLife(Canvas c, Size s, double t, Scene scene) {
  final night = scene == Scene.glassNight;
  final p = Offset(
    s.width * (0.5 + 0.38 * math.sin(t * 0.05)),
    s.height * (0.5 + 0.34 * math.sin(t * 0.037 + 0.8)),
  );
  final r = s.shortestSide * 0.55;
  c.drawCircle(
    p,
    r,
    Paint()
      ..shader = ui.Gradient.radial(p, r, [
        Colors.white.withValues(alpha: night ? 0.05 : 0.22),
        Colors.white.withValues(alpha: 0),
      ]),
  );
}

// ---------------------------------------------------------------------------
// Glass that bends what is behind it (buttons and pills).

/// The glass program (shaders/glass.frag), loaded once; null until it has
/// loaded, under `flutter test`, or where it could not be (then glass is
/// painted without the bending).
ui.FragmentProgram? _glassProgram;

/// The live glass program (shaders/glass_live.frag), for glass over what
/// really moves behind it; null until loaded, or where backdrop shaders are
/// not drawn (Skia), and then live glass is the usual kind.
ui.FragmentProgram? _glassLiveProgram;
bool _glassAsked = false;

/// Bumped when the glass program is ready: glass drawn before draws again.
final _glassReady = ValueNotifier<int>(0);

void _loadGlass() {
  if (_glassAsked || !sceneArt) return;
  _glassAsked = true;
  unawaited(() async {
    try {
      _glassProgram = await ui.FragmentProgram.fromAsset('shaders/glass.frag');
      _glassReady.value++;
      if (ui.ImageFilter.isShaderFilterSupported) {
        _glassLiveProgram = await ui.FragmentProgram.fromAsset('shaders/glass_live.frag');
        _glassReady.value++;
      }
    } on Object {
      // Painted glass, without the bending.
    }
  }());
}

/// A button's or a pill's glass, [child] on it: clear glass (tinted with
/// [fill] where that is the accent) whose rim bends what is behind it: the
/// backdrop of [scene], or in a theme without one its [wash]. Its light is
/// the glass scene's, by [night] or by day.
/// It is drawn again whenever something moves it on the screen (a list
/// scrolling, a screen sliding in), as what it bends depends on where it
/// is; a finger on it lights it from that point.
///
/// [live] glass (the shelf's pills, with books scrolling under them) bends
/// what is really on the screen behind it at each frame, as a backdrop
/// filter, where the phone draws those (Impeller); several in one
/// [BackdropGroup] share one read of the screen. Elsewhere it is the usual
/// kind.
class GlassSurface extends StatefulWidget {
  const GlassSurface({
    super.key,
    required this.scene,
    required this.night,
    this.wash,
    required this.fill,
    required this.radius,
    this.live = false,
    this.child,
  });

  final bool live;

  final Scene? scene;
  final bool night;
  final Gradient? wash;
  final Color fill;
  final BorderRadius radius;
  final Widget? child;

  @override
  State<GlassSurface> createState() => _GlassSurfaceState();
}

class _GlassSurfaceState extends State<GlassSurface> with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController(vsync: this, duration: const Duration(milliseconds: 140));
  Offset _touch = Offset.zero;
  Listenable _moves = _glassReady;

  @override
  void initState() {
    super.initState();
    _loadGlass();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Every list it is in, and its screen coming and going.
    // A scene's painting arriving after the glass was drawn changes what it bends.
    final moving = <Listenable>[_glassReady, sceneArtReady, _press];
    var scrollable = Scrollable.maybeOf(context);
    while (scrollable != null) {
      moving.add(scrollable.position);
      scrollable = Scrollable.maybeOf(scrollable.context);
    }
    final route = ModalRoute.of(context);
    if (route?.animation case final a?) moving.add(a);
    if (route?.secondaryAnimation case final a?) moving.add(a);
    _moves = Listenable.merge(moving);
  }

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _down(PointerDownEvent e) {
    _touch = e.localPosition;
    if (MediaQuery.disableAnimationsOf(context)) {
      _press.value = 1;
    } else {
      unawaited(_press.animateTo(1, curve: Curves.easeOut));
    }
  }

  void _up() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _press.value = 0;
    } else {
      unawaited(_press.animateTo(0, duration: const Duration(milliseconds: 280), curve: Curves.easeOut));
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _down,
        onPointerUp: (_) => _up(),
        onPointerCancel: (_) => _up(),
        child: _GlassBox(
          scene: widget.scene,
          night: widget.night,
          wash: widget.wash,
          fill: widget.fill,
          radius: widget.radius,
          dpr: MediaQuery.devicePixelRatioOf(context),
          moves: _moves,
          press: _press,
          touch: () => _touch,
          live: widget.live,
          group: widget.live ? BackdropGroup.of(context)?.backdropKey : null,
          child: widget.child,
        ),
      );
}

class _GlassBox extends SingleChildRenderObjectWidget {
  const _GlassBox({
    required this.scene,
    required this.night,
    required this.wash,
    required this.fill,
    required this.radius,
    required this.dpr,
    required this.moves,
    required this.press,
    required this.touch,
    required this.live,
    required this.group,
    super.child,
  });

  final Scene? scene;
  final bool night;
  final Gradient? wash;
  final Color fill;
  final BorderRadius radius;
  final double dpr;
  final Listenable moves;
  final Animation<double> press;
  final Offset Function() touch;
  final bool live;
  final BackdropKey? group;

  @override
  _RenderGlass createRenderObject(BuildContext context) =>
      _RenderGlass(scene, night, wash, fill, radius, dpr, moves, press, touch, live, group);

  @override
  void updateRenderObject(BuildContext context, _RenderGlass r) => r
    ..scene = scene
    ..night = night
    ..wash = wash
    ..fill = fill
    ..radius = radius
    ..dpr = dpr
    ..moves = moves
    ..press = press
    ..touch = touch
    ..live = live
    ..group = group;
}

class _RenderGlass extends RenderProxyBox {
  _RenderGlass(this._scene, this._night, this._wash, this._fill, this._radius, this._dpr, this._moves, this.press, this.touch,
      this._live, this.group);

  bool _live;
  set live(bool v) {
    if (v == _live) return;
    _live = v;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  /// The backdrop group live glass reads the screen with.
  BackdropKey? group;

  /// Whether it is drawn live now: asked for, and the phone draws it.
  bool get _liveNow => _live && _glassLiveProgram != null;

  @override
  bool get alwaysNeedsCompositing => _liveNow;

  /// The live program coming in changes how it is composited.
  void _ready() => markNeedsCompositingBitsUpdate();

  Scene? _scene;
  set scene(Scene? v) {
    if (v == _scene) return;
    _scene = v;
    markNeedsPaint();
  }

  bool _night;
  set night(bool v) {
    if (v == _night) return;
    _night = v;
    markNeedsPaint();
  }

  Gradient? _wash;
  set wash(Gradient? v) {
    if (v == _wash) return;
    _wash = v;
    markNeedsPaint();
  }

  Color _fill;
  set fill(Color v) {
    if (v == _fill) return;
    _fill = v;
    markNeedsPaint();
  }

  BorderRadius _radius;
  set radius(BorderRadius v) {
    if (v == _radius) return;
    _radius = v;
    markNeedsPaint();
  }

  double _dpr;
  set dpr(double v) {
    if (v == _dpr) return;
    _dpr = v;
    markNeedsPaint();
  }

  Listenable _moves;
  set moves(Listenable v) {
    if (identical(v, _moves)) return;
    if (attached) _moves.removeListener(markNeedsPaint);
    _moves = v;
    if (attached) _moves.addListener(markNeedsPaint);
    markNeedsPaint();
  }

  Animation<double> press;
  Offset Function() touch;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _moves.addListener(markNeedsPaint);
    _glassReady.addListener(_ready);
  }

  @override
  void detach() {
    _moves.removeListener(markNeedsPaint);
    _glassReady.removeListener(_ready);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return super.paint(context, offset);
    if (_liveNow) return _paintLive(context, offset);
    _paintGlass(context.canvas, offset);
    super.paint(context, offset);
  }

  /// Live: the screen behind, bent and lit by glass_live.frag as a backdrop
  /// filter clipped to the glass, then what is on the glass.
  void _paintLive(PaintingContext context, Offset offset) {
    final scene = _night ? Scene.glassNight : Scene.glassDay;
    final rect = offset & size;
    final rr = _radius.toRRect(rect);
    _glassShadow(context.canvas, rr, scene, lift: 0.7);
    final face = _glassTint(scene, _fill);
    // Over moving covers a clear pill needs more of a tint, so its label
    // reads: a light one by night too (a dark one made it dim, not glass).
    final tint = face == _glassOf(scene).face ? (_night ? const Color(0x29FFFFFF) : const Color(0x66FFFFFF)) : face;
    final global = localToGlobal(Offset.zero);
    final t = touch();
    final shader = _glassLiveProgram!.fragmentShader()
      ..setFloat(0, 0)
      ..setFloat(1, 0)
      ..setFloat(2, global.dx)
      ..setFloat(3, global.dy)
      ..setFloat(4, size.width)
      ..setFloat(5, size.height)
      ..setFloat(6, _radius.topLeft.x)
      ..setFloat(7, _dpr)
      ..setFloat(8, tint.r)
      ..setFloat(9, tint.g)
      ..setFloat(10, tint.b)
      ..setFloat(11, tint.a)
      ..setFloat(12, _night ? 1 : 0)
      ..setFloat(13, press.value)
      ..setFloat(14, t.dx)
      ..setFloat(15, t.dy);
    context.pushClipRRect(needsCompositing, offset, Offset.zero & size, _radius.toRRect(Offset.zero & size), (context, offset) {
      final layer = BackdropFilterLayer(filter: ui.ImageFilter.shader(shader))..backdropKey = group;
      context.pushLayer(layer, (context, offset) => super.paint(context, offset), offset);
    });
    _glassContour(context.canvas, rr, scene);
  }

  void _paintGlass(Canvas canvas, Offset offset) {
    // Its light is the glass scene's, whatever is behind it.
    final scene = _night ? Scene.glassNight : Scene.glassDay;
    final rect = offset & size;
    final rr = _radius.toRRect(rect);
    final program = _glassProgram;
    final behind = _scene;
    final wash = _wash;
    final screen = _canvasFor(Size.zero);
    final image = program == null || !sceneImages
        ? null
        : behind != null
            ? sceneBackdrop(behind, screen, _dpr)
            : wash != null
                ? _washBackdrop(wash, screen, _dpr)
                : null;
    _glassShadow(canvas, rr, scene, lift: 0.7);
    if (program == null || image == null) {
      _glassFace(canvas, rr, scene, _glassTint(scene, _fill));
      _glassRim(canvas, rr, scene);
      _glassContour(canvas, rr, scene);
      return;
    }
    final night = _night;
    final face = _glassTint(scene, _fill);
    // Clear glass is barely tinted: the face colour painted glass uses is
    // for a face with nothing bent behind it.
    final tint = face == _glassOf(scene).face ? (night ? const Color(0x10FFFFFF) : const Color(0x0DFFFFFF)) : face;
    final global = localToGlobal(Offset.zero);
    final t = touch();
    final shader = program.fragmentShader()
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, _radius.topLeft.x)
      ..setFloat(3, global.dx)
      ..setFloat(4, global.dy)
      ..setFloat(5, _dpr)
      ..setFloat(6, image.width.toDouble())
      ..setFloat(7, image.height.toDouble())
      ..setFloat(8, tint.r)
      ..setFloat(9, tint.g)
      ..setFloat(10, tint.b)
      ..setFloat(11, tint.a)
      ..setFloat(12, night ? 1 : 0)
      ..setFloat(13, press.value)
      ..setFloat(14, t.dx)
      ..setFloat(15, t.dy)
      ..setImageSampler(0, image);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    // A plain rectangle: the shape is the shader's own (a rounded one would
    // be drawn another way, its pixels half a pixel out).
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
    canvas.restore();
    _glassContour(canvas, rr, scene);
  }
}

/// Washes drawn as a screen-sized picture, for glass in a theme without a
/// scene to bend: the few last asked for are kept.
final _washes = <String, ui.Image>{};

/// [wash] over a screen of [size] (logical) at [dpr], drawn once.
ui.Image? _washBackdrop(Gradient wash, Size size, double dpr) {
  final w = (size.width * dpr).round();
  final h = (size.height * dpr).round();
  if (w <= 0 || h <= 0 || w > 8192 || h > 8192) return null;
  final key = '${wash.hashCode}:$w:$h';
  final hit = _washes.remove(key);
  if (hit != null) return _washes[key] = hit;
  final recorder = ui.PictureRecorder();
  final rect = Offset.zero & size;
  Canvas(recorder)
    ..scale(dpr)
    ..drawRect(rect, Paint()..shader = wash.createShader(rect));
  final picture = recorder.endRecording();
  try {
    final image = picture.toImageSync(w, h);
    _washes[key] = image;
    while (_washes.length > 4) {
      _washes.remove(_washes.keys.first)!.dispose();
    }
    return image;
  } on Object {
    return null;
  } finally {
    picture.dispose();
  }
}
