part of 'scene.dart';

// Thermal: a heat map's contours under flat, sharp controls. Two layers
// that never mix: the soft signal behind (a smooth field pushed through a
// thermal camera's colour ramp, so its bands are contour lines, with film
// grain), and the sharp instrument in front (flat near-black panels with
// hairlines, white pills, white type).
//
// The field is a fragment shader (shaders/thermal_field.frag, the Thermal
// Chrome shader core): contour ribbons swirl in from two opposite corners
// and leave the middle near-black, where the titles and lists sit. Like
// every backdrop it is drawn once at the screen's size and kept, so a list
// scrolls over it as over a plain colour; its life is the same field,
// drifting, drawn on its own layer about 30 times a second while it may
// move (not with animations off or the battery saver on). One ramp
// (measured from the reference key art, in its band order: the dark stops
// between the bright ones draw the contours) and one accent from it, coral.
//
// Before the shader has loaded, and under `flutter test`, the field is
// drawn by hand: the same ramp in rings from the same two corners.

/// The thermal scenes.
const thermalScenes = {Scene.thermal};

/// The ramp, cold to hot ("beat"), at even stops.
const _heat = [
  Color(0xFF1C1C19), Color(0xFF4F5A2A), Color(0xFFA87849), Color(0xFFF1746C), Color(0xFFCA89B1),
  Color(0xFF9F99F3), Color(0xFF67CFD6), Color(0xFFB0CDF4), Color(0xFFD8F5FD),
];
const _heatStops = [0.0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875, 1.0];

/// Warm near-black: the field's coldest stop, the panels' face.
const _thermalGround = Color(0xFF1C1C19);
const _thermalFace = Color(0xF2151513);

/// The accent the ramp gives, and its lightest stop (the halo's tint).
const _thermalCoral = Color(0xFFF1746C);
const _thermalIce = Color(0xFFD8F5FD);

// ---------------------------------------------------------------------------
// The field.

ui.FragmentProgram? _thermalProgram;

/// One shader, its uniforms set before each draw (a draw keeps its own copy
/// of them), rather than a new one 30 times a second.
ui.FragmentShader? _thermalShader;
bool _thermalLoading = false;
bool _thermalFailed = false;

/// Whether the field's shader is still to load (never under `flutter test`,
/// which keeps to the field drawn by hand).
bool get _thermalPending => sceneArt && _thermalProgram == null && !_thermalFailed;

void _loadThermal() {
  if (!_thermalPending || _thermalLoading) return;
  _thermalLoading = true;
  unawaited(() async {
    try {
      _thermalProgram = await ui.FragmentProgram.fromAsset('shaders/thermal_field.frag');
    } on Object {
      // Drawn by hand, as before.
      _thermalFailed = true;
    } finally {
      _thermalLoading = false;
      // Backdrops drawn before it came are drawn again with it.
      for (final k in [..._drawn.keys.where((k) => k.startsWith('${Scene.thermal.name}:'))]) {
        _drawn.remove(k)!.dispose();
      }
      sceneArtReady.value++;
    }
  }());
}

/// The moment the kept backdrop shows: its life drifts on from here, so
/// the field does not jump when it starts moving.
const _thermalStill = 12.0;

/// The field over [size] (logical) at time [t], [px] pixels to a point: the
/// shader runs once a pixel, so its grain is the screen's own.
void _paintThermalField(Canvas canvas, Size size, ui.FragmentProgram program, double t, double px) {
  final shader = _thermalShader ??= program.fragmentShader();
  final w = size.width * px, h = size.height * px;
  var i = 0;
  // The float layout of shaders/thermal_field.frag (its header lists it).
  shader
    ..setFloat(i++, w)
    ..setFloat(i++, h)
    ..setFloat(i++, t)
    ..setFloat(i++, 1) // grain
    ..setFloat(i++, 0.75); // soft band edges
  for (final c in _heat) {
    shader
      ..setFloat(i++, c.r)
      ..setFloat(i++, c.g)
      ..setFloat(i++, c.b);
  }
  for (final s in _heatStops) {
    shader.setFloat(i++, s);
  }
  shader
    ..setFloat(i++, 0) // pulse
    ..setFloat(i++, 0) // level
    ..setFloat(i++, 6) // ribbons
    ..setFloat(i++, 3.3) // seed
    ..setFloat(i++, 1) // speed
    ..setFloat(i++, 1) // mask
    ..setFloat(i++, 3) // calm middle
    ..setFloat(i++, 0) // no colour fringe: the field is drawn whole
    ..setFloat(i++, 0.5)
    ..setFloat(i++, 0.5);
  assert(i == 51, 'the uniforms drifted from shaders/thermal_field.frag');
  canvas.save();
  canvas.scale(1 / px);
  canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..shader = shader);
  canvas.restore();
}

/// How many pixels a point is on [canvas] (the backdrop is drawn scaled to
/// the screen's pixels; a preview, smaller).
double _pxOf(Canvas canvas) {
  final m = canvas.getTransform();
  final k = math.sqrt(m[0] * m[0] + m[1] * m[1]);
  return k > 0 ? k : 1;
}

void _paintThermalBackdrop(Canvas canvas, Size size) {
  final program = _thermalProgram;
  if (program != null) {
    _paintThermalField(canvas, size, program, _thermalStill, _pxOf(canvas));
    return;
  }
  _loadThermal();
  _paintThermalByHand(canvas, size);
}

/// The field without its shader: the ground, and the ramp in rings from the
/// top right and the bottom left, fading before the middle.
void _paintThermalByHand(Canvas canvas, Size size) {
  final rect = Offset.zero & size;
  canvas.drawRect(rect, _fill(_thermalGround));
  for (final (corner, reach) in [(rect.topRight, size.height * 0.42), (rect.bottomLeft, size.height * 0.5)]) {
    canvas.drawCircle(corner, reach, Paint()..shader = _heatRings(corner, reach));
  }
}

/// The ramp in rings about [m] out to [r], hottest in the middle, its
/// coldest (the ground) at the rim: nested contours, as round a heat source.
Shader _heatRings(Offset m, double r) => ui.Gradient.radial(
      m,
      r,
      [for (final c in _heat.reversed) c],
      [for (final s in _heatStops) s],
    );

/// What moves: the field itself, drifting slowly on from the kept backdrop.
void _thermalLife(Canvas c, Size s, double t) {
  final program = _thermalProgram;
  if (program == null) return;
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  _paintThermalField(c, s, program, _thermalStill + t, view?.devicePixelRatio ?? 1);
}

// ---------------------------------------------------------------------------
// The instrument: panels, edges, buttons, knobs, frames, rules.

void _thermalEdge(Canvas c, Rect rect, BorderRadius corners, {bool lit = false}) {
  if (rect.width < 8 || rect.height < 8) return;
  c.drawRRect(corners.toRRect(rect).deflate(0.5), _stroke(Colors.white.withValues(alpha: lit ? 0.2 : 0.12), 1));
}

/// Flat warm near-black with a hairline: the field is the only soft thing.
void _thermalPanel(Canvas c, Rect rect, BorderRadius corners, {required bool lit}) {
  if (rect.isEmpty) return;
  c.drawRRect(corners.toRRect(rect), _fill(_thermalFace));
  _thermalEdge(c, rect, corners, lit: lit);
}

/// Whether [fill] is the accent (a filled button, the play disc, a chosen
/// pill): those are white pills with dark words, as the reference's are.
bool _isCoral(Color fill) =>
    (fill.r - _thermalCoral.r).abs() < 0.12 && (fill.g - _thermalCoral.g).abs() < 0.12 && (fill.b - _thermalCoral.b).abs() < 0.12;

void _thermalButton(Canvas c, Rect rect, Color fill, BorderRadius radius) {
  if (rect.isEmpty) return;
  final rr = radius.toRRect(rect);
  if (_isCoral(fill)) {
    c.drawRRect(rr, _fill(const Color(0xFFF4F4F1)));
    return;
  }
  if (fill.computeLuminance() > 0.18) {
    // Another strong colour (a warning): flat, itself.
    c.drawRRect(rr, _fill(fill));
    return;
  }
  // Quiet: a translucent dark disc or pill with a hairline, over whatever
  // band lies behind it.
  c.drawRRect(rr, _fill(Color.lerp(const Color(0xB8121211), fill.withValues(alpha: 1), 0.3)!.withValues(alpha: 0.78)));
  c.drawRRect(rr.deflate(0.5), _stroke(Colors.white.withValues(alpha: 0.16), 1));
}

/// A slider's knob: a white disc.
void _thermalKnob(Canvas c, Offset center, double r) {
  c.drawCircle(center + const Offset(0, 1), r, _glow(Colors.black.withValues(alpha: 0.45), 2.5));
  c.drawCircle(center, r, _fill(const Color(0xFFF4F4F1)));
}

/// A cover in a hairline, with a viewfinder's brackets at its corners.
void _thermalCoverFrame(Canvas c, Rect rect, double radius) {
  c.drawRRect(RRect.fromRectAndRadius(rect, Radius.circular(radius)).deflate(0.5), _stroke(Colors.white.withValues(alpha: 0.2), 1));
  final len = math.min(10.0, rect.shortestSide * 0.16);
  if (len < 4) return;
  final ink = Colors.white.withValues(alpha: 0.75);
  final r = rect.deflate(3);
  bracket(c, r.topLeft, len, 1, 1, ink, width: 1.2);
  bracket(c, r.topRight, len, -1, 1, ink, width: 1.2);
  bracket(c, r.bottomLeft, len, 1, -1, ink, width: 1.2);
  bracket(c, r.bottomRight, len, -1, -1, ink, width: 1.2);
}

/// A hairline in the accent, as between the rows of a ranked list.
void _thermalDivider(Canvas c, Size s) {
  final y = s.height / 2;
  c.drawLine(Offset(0, y), Offset(s.width, y), _stroke(_thermalCoral.withValues(alpha: 0.4), 1));
}

/// A thermal camera's scale: the ramp in a bar, cold to hot, with a tick at
/// each end.
void _heatScale(Canvas c, Size s) {
  final w = math.min(s.width * 0.6, 160.0);
  final bar = Rect.fromCenter(center: Offset(s.width / 2, s.height / 2), width: w, height: 5);
  c.drawRRect(RRect.fromRectAndRadius(bar, const Radius.circular(2.5)),
      Paint()..shader = ui.Gradient.linear(bar.centerLeft, bar.centerRight, _heat, _heatStops));
  final tick = _stroke(Colors.white.withValues(alpha: 0.5), 1);
  for (final x in [bar.left, bar.right]) {
    c.drawLine(Offset(x, bar.bottom + 3), Offset(x, bar.bottom + 8), tick);
  }
}

/// Nested heat rings in a disc, soft at its rim, with a viewfinder round
/// it: an empty screen's picture, and the head of the drawer.
void _thermalRings(Canvas c, Size s) {
  final m = Offset(s.width / 2, s.height / 2);
  final r = s.shortestSide * 0.42;
  c.drawCircle(m, r, Paint()..shader = _heatRings(m, r));
  final box = Rect.fromCircle(center: m, radius: r * 1.12);
  final len = r * 0.22;
  final ink = Colors.white.withValues(alpha: 0.6);
  bracket(c, box.topLeft, len, 1, 1, ink, width: 1.2);
  bracket(c, box.topRight, len, -1, 1, ink, width: 1.2);
  bracket(c, box.bottomLeft, len, 1, -1, ink, width: 1.2);
  bracket(c, box.bottomRight, len, -1, -1, ink, width: 1.2);
}

void _thermalOrnament(Canvas c, Size s, {required bool foot}) => foot ? _heatScale(c, s) : _thermalRings(c, s);

/// Liquid chrome round the app's logo tile: streaky reflections of the
/// ramp itself (ice, periwinkle, coral, a dark band, aqua), a hard white
/// highlight and a dark line inside.
void _thermalBrandRim(Canvas c, Rect box, Path shape) {
  c.drawPath(
    shape,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 26
      ..shader = ui.Gradient.linear(box.topLeft, box.bottomRight, const [
        _thermalIce, Color(0xFF9F99F3), _thermalCoral, Color(0xFF2A2A26), Color(0xFF67CFD6), Color(0xFFFFFFFF), Color(0xFFCA89B1),
      ], const [0, 0.2, 0.38, 0.5, 0.64, 0.8, 1]),
  );
  c.drawPath(shape, Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3
    ..color = Colors.black.withValues(alpha: 0.5));
}
