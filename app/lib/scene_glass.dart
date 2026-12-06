part of 'scene.dart';

// Liquid glass: clear glass laid over a light grid (by day) or a dark one (by
// night), the one scene made of nothing but light. It follows the phone's
// light and dark, as Topography does (Palette.sceneFor).
//
// What makes glass read as glass, and not as a dim see-through panel, is
// what it does to the light at its edges: the grid behind bends in a band
// along the rim (GlassSurface, below, and shaders/glass.frag, for buttons), a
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
        // By night glass is a step lighter than what is under it, never a
        // hole in it (ADR-034): a fifth of white on a clear face, a frost
        // lighter and thicker than it was (the faint ink and the soft
        // accent still read on it over the ground's blooms), a brighter
        // hairline round it.
        face: Color(0x33FFFFFF),
        frost: Color(0xE6283472),
        rim: Color(0xFFFFFFFF),
        contour: Color(0x38FFFFFF),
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
      ..shader = light(night ? 0.36 : 0.45, night ? 0.18 : 0.22),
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
          [Colors.white.withValues(alpha: night ? 0.24 : 0.32), Colors.white.withValues(alpha: 0)]),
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
/// [fill] is the accent (a chosen pill, a main button). By night the tint
/// is laid on thicker (0.9, against 0.78 by day): [fill] is then the deeper
/// tone a white label reads on (Skin.nightGlassTint), and over the dark
/// ground a thinner one only went murky (ADR-034).
Color _glassTint(Scene scene, Color fill) {
  final g = _glassOf(scene);
  final night = scene == Scene.glassNight;
  final strong = fill.a > 0.5 && (night ? fill.computeLuminance() > 0.08 : fill.computeLuminance() < 0.55);
  return strong ? fill.withValues(alpha: night ? 0.9 : 0.78) : g.face;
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
    _glassFace(c, rr, scene, lit ? (night ? const Color(0xE626326E) : const Color(0xF0FAFAFC)) : g.frost);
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
/// With [frost] it is the frosted kind (the phone's own "regular" glass):
/// what is behind it is blurred to soft colour under that tint, so letters
/// behind it never fight the label on it, and only the rim stays clear and
/// bright. That costs a blur each frame it is drawn, so it is for the few
/// controls that float over moving text (a top bar's round buttons, Back
/// to reading), never for many in a list.
///
/// With [still] as well, it is frosted over the ground behind it instead
/// (the backdrop or wash it bends, softened in the shader), not over the
/// live screen: no BackdropFilter, so no blur and no break in the frame's
/// drawing to read back what is under it, at every frame something moves
/// under it. For a large pane whose frost is all but solid anyway (the
/// library's player: solid by night, a sixth see-through by day), where
/// the live blur cost about 4 ms a frame of a scroll and showed little.

class GlassSurface extends StatefulWidget {
  const GlassSurface({
    super.key,
    required this.scene,
    required this.night,
    this.wash,
    required this.fill,
    required this.radius,
    this.frost,
    this.still = false,
    this.child,
  });

  final Scene? scene;
  final bool night;
  final Gradient? wash;
  final Color fill;
  final BorderRadius radius;

  /// The frost's tint, its alpha how much of it (Skin.frostTint makes one
  /// thick enough for the label on it); null for clear glass.
  final Color? frost;

  /// Frosted over the still ground, not the live screen (above).
  final bool still;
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
  Widget build(BuildContext context) {
    final frost = widget.frost;
    Widget glass = _GlassBox(
      scene: widget.scene,
      night: widget.night,
      wash: widget.wash,
      fill: frost ?? widget.fill,
      frosted: frost != null,
      solid: frost != null && widget.still,
      radius: widget.radius,
      dpr: MediaQuery.devicePixelRatioOf(context),
      moves: _moves,
      press: _press,
      touch: () => _touch,
      child: widget.child,
    );
    if (frost != null && widget.still) {
      // Frosted over the ground, in the shader: what is on it cut to its
      // shape as before, its shadow outside, and no blur.
      glass = CustomPaint(
        painter: _GlassShadowPainter(widget.night ? Scene.glassNight : Scene.glassDay, widget.radius),
        child: ClipRRect(borderRadius: widget.radius, child: glass),
      );
    } else if (frost != null) {
      // The blur cut to the glass's shape, its shadow outside the cut.
      glass = CustomPaint(
        painter: _GlassShadowPainter(widget.night ? Scene.glassNight : Scene.glassDay, widget.radius),
        child: ClipRRect(
          borderRadius: widget.radius,
          // Glass in a group (a top bar's buttons) shares one look at what
          // is behind it, rather than each taking its own.
          child: BackdropGroup.of(context) == null
              ? BackdropFilter(filter: _frostBlur, child: glass)
              : BackdropFilter.grouped(filter: _frostBlur, child: glass),
        ),
      );
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerUp: (_) => _up(),
      onPointerCancel: (_) => _up(),
      child: glass,
    );
  }
}

/// How far frosted glass spreads what is behind it: enough that a line of
/// text under it is a soft band of colour, not letters.
final _frostBlur = ui.ImageFilter.blur(sigmaX: 11, sigmaY: 11, tileMode: TileMode.clamp);

/// The shadow glass casts, painted outside it (frosted glass is cut to its
/// shape, which would cut its shadow off).
class _GlassShadowPainter extends CustomPainter {
  const _GlassShadowPainter(this.scene, this.radius);

  final Scene scene;
  final BorderRadius radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    _glassShadow(canvas, radius.toRRect(Offset.zero & size), scene, lift: 0.7);
  }

  @override
  bool shouldRepaint(_GlassShadowPainter old) => old.scene != scene || old.radius != radius;
}

class _GlassBox extends SingleChildRenderObjectWidget {
  const _GlassBox({
    required this.scene,
    required this.night,
    required this.wash,
    required this.fill,
    required this.frosted,
    required this.solid,
    required this.radius,
    required this.dpr,
    required this.moves,
    required this.press,
    required this.touch,
    super.child,
  });

  final Scene? scene;
  final bool night;
  final Gradient? wash;
  final Color fill;
  final bool frosted;
  final bool solid;
  final BorderRadius radius;
  final double dpr;
  final Listenable moves;
  final Animation<double> press;
  final Offset Function() touch;

  @override
  _RenderGlass createRenderObject(BuildContext context) =>
      _RenderGlass(scene, night, wash, fill, frosted, solid, radius, dpr, moves, press, touch);

  @override
  void updateRenderObject(BuildContext context, _RenderGlass r) => r
    ..scene = scene
    ..night = night
    ..wash = wash
    ..fill = fill
    ..frosted = frosted
    ..solid = solid
    ..radius = radius
    ..dpr = dpr
    ..moves = moves
    ..press = press
    ..touch = touch;
}

class _RenderGlass extends RenderProxyBox {
  _RenderGlass(this._scene, this._night, this._wash, this._fill, this._frosted, this._solid, this._radius, this._dpr,
      this._moves, this.press, this.touch);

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

  /// Frosted: [_fill] is the frost's own tint, laid on as it is, and the
  /// shadow is drawn outside (GlassSurface).
  bool _frosted;
  set frosted(bool v) {
    if (v == _frosted) return;
    _frosted = v;
    markNeedsPaint();
  }

  /// Frosted over the still ground (GlassSurface.still): the face is the
  /// backdrop it bends, softened, under the frost; nothing live shows.
  bool _solid;
  set solid(bool v) {
    if (v == _solid) return;
    _solid = v;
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
  }

  @override
  void detach() {
    _moves.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!size.isEmpty) _paintGlass(context.canvas, offset);
    super.paint(context, offset);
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
    if (!_frosted) _glassShadow(canvas, rr, scene, lift: 0.7);
    final face = _frosted ? _fill : _glassTint(scene, _fill);
    if (program == null || image == null) {
      // Frosted over the still ground: with nothing to soften it, solid.
      _glassFace(canvas, rr, scene, _solid ? face.withValues(alpha: 1) : face);
      _glassRim(canvas, rr, scene);
      _glassContour(canvas, rr, scene);
      return;
    }
    final night = _night;
    // Clear glass is barely tinted by day: the face colour painted glass
    // uses is for a face with nothing bent behind it. By night it is lifted
    // a seventh toward white, a step lighter than the dark under it, as
    // Apple's glass in dark mode is (ADR-034): at the 6% it was, a pill
    // over the night's ground was all but its rim.
    final tint = !_frosted && face == _glassOf(scene).face
        ? (night ? const Color(0x24FFFFFF) : const Color(0x0DFFFFFF))
        : face;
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
      ..setFloat(16, _solid ? 1 : 0)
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

// ---------------------------------------------------------------------------
// The rest of the app in glass: the drawer, toggles, sliders, check boxes,
// the edges of sheets, dialogs and menus. Painted glass (the light on it),
// no bending and no blur: a list scrolls under none of these.

/// A soft sheen along the top of [rr] (a sheet's, a dialog's, a menu's),
/// where the light falls on it: narrow and faint, as it lies over what is
/// written there.
void _glassSheen(Canvas c, RRect rr, Scene scene) {
  final night = scene == Scene.glassNight;
  final rect = rr.outerRect;
  final band = Rect.fromLTRB(rect.left, rect.top, rect.right, rect.top + math.min(16, rect.height * 0.3));
  c.save();
  c.clipRRect(rr);
  c.drawRect(
    band,
    Paint()
      ..shader = ui.Gradient.linear(band.topCenter, band.bottomCenter,
          [Colors.white.withValues(alpha: night ? 0.1 : 0.16), Colors.white.withValues(alpha: 0)]),
  );
  c.restore();
}

/// A sheet of frosted glass, [child] on it: the drawer. It is docked, as
/// the drawer without glass is: flush with the screen's top, bottom and
/// left, so it runs on into the status bar and the gesture bar rather than
/// floating over the screen. [ground] (the theme's own, what is behind it at
/// rest) under an even frost of [frost]; its rim lit and its shadow cast
/// only along its free edge, the right one, where it meets the screen.
/// Painted, not blurred: the drawer's list scrolls, and a blur would be
/// drawn again on every frame of it.
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.scene,
    required this.ground,
    required this.frost,
    required this.radius,
    required this.child,
  });

  /// The glass's light: the glass scene by day or by night.
  final Scene scene;
  final Decoration ground;
  final Color frost;
  final BorderRadius radius;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _GlassEdgePainter(scene, radius, rim: false),
        foregroundPainter: _GlassEdgePainter(scene, radius, rim: true),
        child: ClipRRect(
          borderRadius: radius,
          child: DecoratedBox(
            decoration: ground,
            child: ColoredBox(color: frost, child: child),
          ),
        ),
      );
}

/// A docked sheet's free edge: its shadow ([rim] false, under it) or its rim
/// light and hairline ([rim] true, over it), drawn only from the start of
/// its right corners on, so its top, bottom and left, at the screen's
/// edges, have none.
class _GlassEdgePainter extends CustomPainter {
  const _GlassEdgePainter(this.scene, this.radius, {required this.rim});

  final Scene scene;
  final BorderRadius radius;
  final bool rim;

  @override
  void paint(Canvas c, Size size) {
    if (size.width < 8 || size.height < 8) return;
    final rr = radius.toRRect(Offset.zero & size);
    final corner = math.max(radius.topRight.x, radius.bottomRight.x);
    c.save();
    if (rim) {
      c.clipRect(Rect.fromLTRB(size.width - corner - 1, 0, size.width + 2, size.height));
      _glassRim(c, rr, scene, strength: 0.9);
      _glassContour(c, rr, scene);
    } else {
      c.clipRect(Rect.fromLTRB(size.width - corner, 0, size.width + 48, size.height));
      _glassShadow(c, rr, scene, lift: 2.2);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_GlassEdgePainter old) => old.scene != scene || old.radius != radius || old.rim != rim;
}

/// The row you are on in a glass drawer: a capsule of glass tinted with
/// [accent], lightly, so the row's words read on it as on the panel.
class GlassChosenPainter extends CustomPainter {
  const GlassChosenPainter(this.scene, this.accent);

  final Scene scene;
  final Color accent;

  @override
  void paint(Canvas c, Size size) {
    if (size.isEmpty) return;
    final night = scene == Scene.glassNight;
    final rr = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(size.height / 2));
    _glassShadow(c, rr, scene, lift: 0.5);
    _glassFace(c, rr, scene, accent.withValues(alpha: night ? 0.3 : 0.2));
    _glassRim(c, rr, scene);
    _glassContour(c, rr, scene);
  }

  @override
  bool shouldRepaint(GlassChosenPainter old) => old.scene != scene || old.accent != accent;
}

/// [child], lit from where a finger presses it, as glass buttons are: a soft
/// pool of light spreading from the touch, gone again when it lifts (eased
/// out, never past). For rows on glass, which are not glass themselves.
class GlassPress extends StatefulWidget {
  const GlassPress({super.key, required this.night, required this.radius, required this.child});

  final bool night;
  final BorderRadius radius;
  final Widget child;

  @override
  State<GlassPress> createState() => _GlassPressState();
}

class _GlassPressState extends State<GlassPress> with SingleTickerProviderStateMixin {
  late final AnimationController _press = AnimationController(vsync: this, duration: const Duration(milliseconds: 140));
  Offset _touch = Offset.zero;

  @override
  void dispose() {
    _press.dispose();
    super.dispose();
  }

  void _to(double v, Duration d) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _press.value = v;
    } else {
      unawaited(_press.animateTo(v, duration: d, curve: Curves.easeOut));
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) {
          _touch = e.localPosition;
          _to(1, const Duration(milliseconds: 140));
        },
        onPointerUp: (_) => _to(0, const Duration(milliseconds: 280)),
        onPointerCancel: (_) => _to(0, const Duration(milliseconds: 280)),
        child: CustomPaint(
          foregroundPainter: _PressGlowPainter(_press, () => _touch, widget.radius, widget.night),
          child: widget.child,
        ),
      );
}

class _PressGlowPainter extends CustomPainter {
  _PressGlowPainter(this.press, this.touch, this.radius, this.night) : super(repaint: press);

  final Animation<double> press;
  final Offset Function() touch;
  final BorderRadius radius;
  final bool night;

  @override
  void paint(Canvas c, Size size) {
    final p = press.value;
    if (p <= 0 || size.isEmpty) return;
    final rr = radius.toRRect(Offset.zero & size);
    c.save();
    c.clipRRect(rr);
    c.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.radial(touch(), size.longestSide * 0.7, [
          Colors.white.withValues(alpha: p * (night ? 0.12 : 0.3)),
          Colors.white.withValues(alpha: 0),
        ]),
    );
    c.restore();
  }

  @override
  bool shouldRepaint(_PressGlowPainter old) => old.night != night || old.radius != radius;
}

/// A toggle of glass, as the phone's own are now: a track of glass (clear
/// when off, filled with [on] when on) and a capsule of white glass on it
/// that, while a finger holds or drags it, grows into a clear lens: the
/// track seen through it larger, its rim bright. Every move eases out and
/// stops where it is going, never past it.
class GlassSwitch extends StatefulWidget {
  const GlassSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    required this.night,
    required this.on,
    required this.off,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// Whose light: the glass scene's by night, or by day.
  final bool night;

  /// The track's colour when on (the accent as a mark), and its tint when off.
  final Color on;
  final Color off;

  /// As much room as a phone's own switch takes, a finger's 48 dp tall.
  static const size = Size(60, 48);

  @override
  State<GlassSwitch> createState() => _GlassSwitchState();
}

class _GlassSwitchState extends State<GlassSwitch> with TickerProviderStateMixin {
  late final AnimationController _at =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 220), value: widget.value ? 1 : 0);
  late final AnimationController _press = AnimationController(vsync: this, duration: const Duration(milliseconds: 140));
  bool _dragging = false;

  bool get _enabled => widget.onChanged != null;

  @override
  void didUpdateWidget(GlassSwitch old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !_dragging) _slide(widget.value ? 1 : 0);
  }

  @override
  void dispose() {
    _at.dispose();
    _press.dispose();
    super.dispose();
  }

  bool get _still => MediaQuery.disableAnimationsOf(context);

  void _slide(double to) {
    if (_still) {
      _at.value = to;
    } else {
      unawaited(_at.animateTo(to, curve: Curves.easeOutCubic));
    }
  }

  void _lift(bool up) {
    if (_still) {
      _press.value = up ? 1 : 0;
    } else {
      unawaited(_press.animateTo(up ? 1 : 0, duration: Duration(milliseconds: up ? 140 : 280), curve: Curves.easeOut));
    }
  }

  void _set(bool v) {
    _slide(v ? 1 : 0);
    if (v != widget.value) widget.onChanged?.call(v);
  }

  bool get _rtl => Directionality.of(context) == TextDirection.rtl;

  @override
  Widget build(BuildContext context) => Semantics(
        toggled: widget.value,
        enabled: _enabled,
        onTap: _enabled ? () => _set(!widget.value) : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapDown: _enabled ? (_) => _lift(true) : null,
          onTapUp: _enabled
              ? (_) {
                  _lift(false);
                  _set(!widget.value);
                }
              : null,
          onTapCancel: _enabled ? () => _lift(false) : null,
          onHorizontalDragStart: _enabled
              ? (_) {
                  _dragging = true;
                  _at.stop();
                  _lift(true);
                }
              : null,
          onHorizontalDragUpdate: _enabled
              ? (d) {
                  final dx = _rtl ? -d.delta.dx : d.delta.dx;
                  _at.value = (_at.value + dx / _GlassSwitchPainter.travel).clamp(0.0, 1.0);
                }
              : null,
          onHorizontalDragEnd: _enabled
              ? (_) {
                  _dragging = false;
                  _lift(false);
                  _set(_at.value >= 0.5);
                }
              : null,
          onHorizontalDragCancel: _enabled
              ? () {
                  _dragging = false;
                  _lift(false);
                  _slide(widget.value ? 1 : 0);
                }
              : null,
          child: Opacity(
            opacity: _enabled ? 1 : 0.4,
            child: CustomPaint(
              size: GlassSwitch.size,
              painter: _GlassSwitchPainter(
                at: _at,
                press: _press,
                night: widget.night,
                on: widget.on,
                off: widget.off,
                rtl: _rtl,
              ),
            ),
          ),
        ),
      );
}

class _GlassSwitchPainter extends CustomPainter {
  _GlassSwitchPainter({
    required this.at,
    required this.press,
    required this.night,
    required this.on,
    required this.off,
    required this.rtl,
  }) : super(repaint: Listenable.merge([at, press]));

  final Animation<double> at;
  final Animation<double> press;
  final bool night;
  final Color on;
  final Color off;
  final bool rtl;

  static const track = Size(52, 30);
  static const thumb = Size(30, 22);
  static const inset = 4.0;

  /// How far the thumb travels, in logical pixels.
  static const travel = 52.0 - 30.0 - 2 * 4.0;

  @override
  void paint(Canvas c, Size size) {
    final scene = night ? Scene.glassNight : Scene.glassDay;
    final t = at.value;
    final p = press.value;
    final centre = size.center(Offset.zero);
    final trackRect = Rect.fromCenter(center: centre, width: track.width, height: track.height);
    final rr = RRect.fromRectAndRadius(trackRect, Radius.circular(track.height / 2));

    // The track: glass, filling with the accent as it turns on.
    _glassFace(c, rr, scene, Color.lerp(off, on.withValues(alpha: 0.92), t)!);
    _glassRim(c, rr, scene, strength: 0.7);
    _glassContour(c, rr, scene);

    // The thumb: a capsule of white glass that grows, held, into a lens.
    final along = rtl ? 1 - t : t;
    final mid = Offset(trackRect.left + inset + thumb.width / 2 + along * travel, centre.dy);
    final w = thumb.width + 14 * p, h = thumb.height + 12 * p;
    final lens = Rect.fromCenter(center: mid, width: w, height: h);
    final lr = RRect.fromRectAndRadius(lens, Radius.circular(h / 2));
    c.drawRRect(lr.shift(Offset(0, 1.5 + 2 * p)), _glow(Colors.black.withValues(alpha: night ? 0.35 : 0.18), 3 + 3 * p));
    if (p > 0) {
      // Through the lens, the track larger.
      c.save();
      c.clipRRect(lr);
      c.translate(mid.dx, mid.dy);
      c.scale(1.25);
      c.translate(-mid.dx, -mid.dy);
      c.drawRRect(rr, _fill(Color.lerp(off, on, t)!.withValues(alpha: (0.3 + 0.7 * t) * p)));
      c.restore();
    }
    // White glass at rest, clear when held.
    final white = (night ? 0.9 : 0.97) * (1 - 0.85 * p);
    c.drawRRect(
      lr,
      Paint()
        ..shader = ui.Gradient.linear(lens.topCenter, lens.bottomCenter, [
          Colors.white.withValues(alpha: math.min(1, white + 0.05)),
          Colors.white.withValues(alpha: white * (night ? 0.82 : 0.9)),
        ]),
    );
    _glassRim(c, lr, scene, strength: 0.8 + 0.4 * p);
    _glassContour(c, lr, scene);
    // A glint at its upper left.
    c.drawOval(
      Rect.fromCenter(center: mid - Offset(w * 0.18, h * 0.22), width: w * 0.42, height: h * 0.22),
      _fill(Colors.white.withValues(alpha: 0.35 + 0.3 * p)),
    );
  }

  @override
  bool shouldRepaint(_GlassSwitchPainter old) =>
      old.at != at || old.press != press || old.night != night || old.on != on || old.off != off || old.rtl != rtl;
}

/// A slider's track of glass: a groove of clear glass, shaded along its top
/// as if pressed in and lit along its lower lip, filled with the accent up
/// to the thumb.
class GlassTrackShape extends SliderTrackShape with BaseSliderTrackShape {
  const GlassTrackShape({required this.night});

  final bool night;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    final rect = getPreferredRect(parentBox: parentBox, offset: offset, sliderTheme: sliderTheme);
    if (rect.isEmpty) return;
    final c = context.canvas;
    final radius = Radius.circular(rect.height / 2);
    final whole = RRect.fromRectAndRadius(rect, radius);
    final inactive = sliderTheme.inactiveTrackColor ?? Colors.grey;
    final active = sliderTheme.activeTrackColor ?? Colors.blue;

    c.drawRRect(whole, _fill(inactive));
    final ltr = textDirection == TextDirection.ltr;
    final filled = ltr
        ? Rect.fromLTRB(rect.left, rect.top, thumbCenter.dx.clamp(rect.left, rect.right), rect.bottom)
        : Rect.fromLTRB(thumbCenter.dx.clamp(rect.left, rect.right), rect.top, rect.right, rect.bottom);
    if (filled.width > 0) {
      final colour = isEnabled ? active : (sliderTheme.disabledActiveTrackColor ?? active.withValues(alpha: 0.4));
      c.drawRRect(RRect.fromRectAndRadius(filled, radius), _fill(colour));
    }
    c.save();
    c.clipRRect(whole);
    // Pressed in: shade along the top; the light caught on the lower lip.
    c.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, [
          Colors.black.withValues(alpha: night ? 0.3 : 0.14),
          Colors.black.withValues(alpha: 0),
          Colors.white.withValues(alpha: 0),
          Colors.white.withValues(alpha: night ? 0.22 : 0.5),
        ], const [
          0,
          0.5,
          0.7,
          1,
        ]),
    );
    c.restore();
    _glassContour(c, whole, night ? Scene.glassNight : Scene.glassDay);
  }
}

/// A slider's thumb of glass: a capsule of white glass that, while it is
/// held, grows into a clear lens with the track seen through it larger.
/// [width] and [height] are the room it takes, as the plain thumb's.
class GlassThumbShape extends SliderComponentShape {
  const GlassThumbShape({required this.night, this.width = 40, this.height = 18});

  final bool night;
  final double width;
  final double height;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => Size(width + 8, height + 6);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final c = context.canvas;
    final scene = night ? Scene.glassNight : Scene.glassDay;
    // Eased out on top of the slider's own curve, so it grows without a lurch.
    final p = Curves.easeOut.transform(activationAnimation.value.clamp(0.0, 1.0));
    final w = width - 6 + 12 * p, h = height + 4 + 10 * p;
    final lens = Rect.fromCenter(center: center, width: w, height: h);
    final lr = RRect.fromRectAndRadius(lens, Radius.circular(h / 2));
    c.drawRRect(lr.shift(Offset(0, 1.5 + 2 * p)), _glow(Colors.black.withValues(alpha: night ? 0.4 : 0.2), 3 + 3 * p));
    if (p > 0) {
      // The track through the lens: filled up to the middle, larger.
      final band = (sliderTheme.trackHeight ?? 6) * 1.5;
      final active = sliderTheme.activeTrackColor ?? Colors.blue;
      final inactive = sliderTheme.inactiveTrackColor ?? Colors.grey;
      final ltr = textDirection == TextDirection.ltr;
      final before = ltr ? active : inactive;
      final after = ltr ? inactive : active;
      c.save();
      c.clipRRect(lr);
      c.drawRect(Rect.fromLTRB(lens.left, center.dy - band / 2, center.dx, center.dy + band / 2),
          _fill(before.withValues(alpha: before.a * p)));
      c.drawRect(Rect.fromLTRB(center.dx, center.dy - band / 2, lens.right, center.dy + band / 2),
          _fill(after.withValues(alpha: after.a * p)));
      c.restore();
    }
    final white = (night ? 0.9 : 0.97) * (1 - 0.85 * p) * (0.5 + 0.5 * enableAnimation.value);
    c.drawRRect(
      lr,
      Paint()
        ..shader = ui.Gradient.linear(lens.topCenter, lens.bottomCenter, [
          Colors.white.withValues(alpha: math.min(1, white + 0.05)),
          Colors.white.withValues(alpha: white * (night ? 0.82 : 0.9)),
        ]),
    );
    _glassRim(c, lr, scene, strength: 0.8 + 0.4 * p);
    _glassContour(c, lr, scene);
    c.drawOval(
      Rect.fromCenter(center: center - Offset(w * 0.18, h * 0.22), width: w * 0.42, height: h * 0.22),
      _fill(Colors.white.withValues(alpha: 0.35 + 0.3 * p)),
    );
  }
}

/// A check box's shape in glass: its corners [radius] round, its edge
/// [side] where it has one, and over it the light glass catches: a bright
/// line along its upper left and a gloss at its top.
class GlassCheckShape extends OutlinedBorder {
  const GlassCheckShape({required this.night, this.radius = 5, super.side});

  final bool night;
  final double radius;

  RoundedRectangleBorder get _base => RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius), side: side);

  @override
  EdgeInsetsGeometry get dimensions => _base.dimensions;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => _base.getInnerPath(rect, textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => _base.getOuterPath(rect, textDirection: textDirection);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    _base.paint(canvas, rect, textDirection: textDirection);
    if (rect.width < 4 || rect.height < 4) return;
    final rr = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    final top = Rect.fromLTRB(rect.left, rect.top, rect.right, rect.top + rect.height * 0.5);
    canvas.save();
    canvas.clipRRect(rr);
    canvas.drawRect(
      top,
      Paint()
        ..shader = ui.Gradient.linear(top.topCenter, top.bottomCenter,
            [Colors.white.withValues(alpha: night ? 0.22 : 0.32), Colors.white.withValues(alpha: 0)]),
    );
    canvas.restore();
    canvas.drawRRect(
      rr.deflate(0.6),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight, [
          Colors.white.withValues(alpha: night ? 0.7 : 0.85),
          Colors.white.withValues(alpha: 0.08),
          Colors.white.withValues(alpha: night ? 0.3 : 0.35),
        ], const [
          0,
          0.55,
          1,
        ]),
    );
  }

  @override
  GlassCheckShape copyWith({BorderSide? side}) => GlassCheckShape(night: night, radius: radius, side: side ?? this.side);

  @override
  ShapeBorder scale(double t) => GlassCheckShape(night: night, radius: radius * t, side: side.scale(t));

  @override
  bool operator ==(Object other) =>
      other is GlassCheckShape && other.night == night && other.radius == radius && other.side == side;

  @override
  int get hashCode => Object.hash(night, radius, side);
}
