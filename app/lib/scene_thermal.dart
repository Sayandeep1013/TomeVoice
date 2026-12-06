part of 'scene.dart';

// Thermal: the look of Spotify's Wrapped 2026 screens, measured on the phone.
// Two layers that never mix: the soft signal behind, and flat things in
// front.
//
// The signal is a fragment shader (shaders/thermal_field.frag, the Thermal
// Chrome shader core with a shape of our own, "swell"): wide contour bands
// that arc in across the top edge and up from the bottom edge, a smooth
// field pushed through a thermal camera's colour ramp (measured from the
// key art, in its band order: the dark stops between the bright ones draw
// the contours), with fine film grain. The middle, where the lists are,
// stays near-black, as two thirds of every Wrapped screen does.
//
// In front: borderless cards a shade lighter than the ground; the ones that
// matter (the player, Now Playing) glow from a corner and along their foot
// in the ramp's colours, as Wrapped's story cards do; filled buttons and
// chosen pills in the accent with dark words; white type.
//
// The colours follow the book (as a music player's follow the song): the
// cover's colour picks the nearest of the measured ramps, and the accent is
// that ramp's (Palette.withTint). The backdrop is drawn once per ramp and
// size and kept, so a list scrolls over it as over a plain colour; the top
// band flows and two dim heat lobes drift through the middle on a 48-second
// loop, on their own layer (scene.dart SceneLife), about 30 times a second
// while they may move. The bottom fifth holds still: the library lays a
// still copy of the ground over the shelf's foot, and a still band there
// meets it without a seam.
//
// Before the shader has loaded, and under `flutter test`, the field is drawn
// by hand: the same ramp in arcs from the same places.

/// The thermal scenes.
const thermalScenes = {Scene.thermal};

/// Wrapped's ramp ("Beat"), cold to hot at even stops, measured from its
/// key art: olive, tan, coral, mauve, periwinkle, aqua, pale blue, ice.
const _beat = [
  Color(0xFF1E1F1E), Color(0xFF4F5A2A), Color(0xFFA87849), Color(0xFFF1746C), Color(0xFFCA89B1),
  Color(0xFF9F99F3), Color(0xFF67CFD6), Color(0xFFB0CDF4), Color(0xFFD8F5FD),
];
const _beatStops = [0.0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875, 1.0];

/// The ramp's accent stop (coral), whose hue a book's colour takes.
const _beatAccent = 3;

/// One set of Thermal colours: the field's ramp, its accent and the
/// grounds, all of one hue, as a music player's colours all come from one
/// album's (the ground and cards a near-black of the hue, the accent and
/// the words on it its light and its dark).
@immutable
class ThermalRamp {
  const ThermalRamp._(this.key, this.colours, this.accent, this.onAccent, this.ground, this.face, this.quiet);

  /// What tells this set from another (the backdrop is kept by it).
  final String key;
  final List<Color> colours;
  final Color accent;
  final Color onAccent;

  /// The screen's near-black, a card's (a shade above), a quiet button's.
  final Color ground;
  final Color face;
  final Color quiet;

  List<double> get stops => _beatStops;

  /// The colour [k] stops up the ramp.
  Color operator [](int k) => colours[k];
}

/// Wrapped's own colours: when no book is followed, or its cover is grey.
final thermalBeat = ThermalRamp._(
  'beat', _beat, _beat[_beatAccent], const Color(0xFF1A1210), _beat[0], const Color(0xFF262726), const Color(0xFF2E2F2E));

final _ramps = <int, ThermalRamp>{};

/// The Thermal colours for a book whose cover's colour is [seed]: Wrapped's
/// ramp turned round the colour wheel until its coral is the cover's hue.
/// Each stop keeps its lightness and its strength, so the dark stops still
/// draw the contours and the order of light and dark is the one measured;
/// only the hues move, all together. The grounds take a trace of the hue.
ThermalRamp thermalRampFor(int? seed) {
  if (seed == null || seed == 0) return thermalBeat;
  final hue = Hct.fromInt(seed).hue;
  // Two degrees apart at most: a backdrop is kept per set.
  final step = (hue / 2).round() * 2 % 360;
  return _ramps[step] ??= () {
    final turn = step - Hct.fromInt(_beat[_beatAccent].toARGB32()).hue;
    Color at(double h, double chroma, double tone) => Color(Hct.from((h % 360 + 360) % 360, chroma, tone).toInt());
    Color turned(Color c) {
      final h = Hct.fromInt(c.toARGB32());
      return at(h.hue + turn, h.chroma, h.tone);
    }

    final d = step.toDouble();
    final ground = at(d, 5, 11.5);
    return ThermalRamp._(
      'h$step',
      [ground, for (final c in _beat.skip(1)) turned(c)],
      turned(_beat[_beatAccent]),
      at(d, 14, 10),
      ground,
      at(d, 8, 15.5),
      at(d, 10, 19),
    );
  }();
}

/// The set the screen shows now: the followed book's (see [thermalFollow]).
/// The backdrop, the cards, the buttons and the life read it.
ThermalRamp _thermalRampNow = thermalBeat;

/// Follow the book whose cover's colour is [seed] (null: none). The app
/// calls it as it builds its theme, before anything is painted in it.
void thermalFollow(int? seed) => _thermalRampNow = thermalRampFor(seed);

/// The set now shown (the panels' variant, so they repaint when it turns).
String get thermalVariant => _thermalRampNow.key;

/// The set of a palette whose id is [id]: a tinted one's ends `~` and its
/// cover's colour (Palette.withTint); Wrapped's own when it has none.
ThermalRamp thermalRampForId(String id) {
  final at = id.lastIndexOf('~');
  return at < 0 ? thermalBeat : thermalRampFor(int.tryParse(id.substring(at + 1), radix: 16));
}

/// [draw] with [ramp] the set painted in (a screen's own: a book's page in
/// its book's colours), then the app's again.
void _inThermal(ThermalRamp? ramp, void Function() draw) {
  if (ramp == null) return draw();
  final was = _thermalRampNow;
  _thermalRampNow = ramp;
  try {
    draw();
  } finally {
    _thermalRampNow = was;
  }
}

// ---------------------------------------------------------------------------
// The field.

ui.FragmentProgram? _thermalProgram;

/// One shader, its uniforms set before each draw (a draw keeps its own copy
/// of them).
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
      for (final k in [..._drawn.keys.where((k) => k.startsWith(Scene.thermal.name))]) {
        _drawn.remove(k)!.dispose();
      }
      sceneArtReady.value++;
    }
  }());
}

/// The moment of the field the backdrop shows; its life flows on from here.
const _thermalStill = 12.0;

/// The field over [size] (logical) at time [t] in [ramp], [px] pixels to a
/// point (the shader runs once a pixel, so its grain is the screen's own).
/// With [only], just that part of it, in the same place.
void _paintThermalField(Canvas canvas, Size size, ui.FragmentProgram program, double t, double px, ThermalRamp ramp,
    {Rect? only}) {
  final shader = _thermalShader ??= program.fragmentShader();
  final w = size.width * px, h = size.height * px;
  var i = 0;
  // The float layout of shaders/thermal_field.frag (its header lists it).
  shader
    ..setFloat(i++, w)
    ..setFloat(i++, h)
    ..setFloat(i++, t)
    ..setFloat(i++, 0.6) // grain: fine, as on the phone
    ..setFloat(i++, 0.8); // soft band edges
  for (final c in ramp.colours) {
    shader
      ..setFloat(i++, c.r)
      ..setFloat(i++, c.g)
      ..setFloat(i++, c.b);
  }
  for (final s in ramp.stops) {
    shader.setFloat(i++, s);
  }
  shader
    ..setFloat(i++, 0) // pulse
    ..setFloat(i++, 0) // level
    ..setFloat(i++, 7) // swell
    ..setFloat(i++, 3.3) // seed
    ..setFloat(i++, 1) // speed
    ..setFloat(i++, 0) // no mask: the swell keeps to the edges itself
    ..setFloat(i++, 0)
    ..setFloat(i++, 0) // no colour fringe: the field is drawn whole
    ..setFloat(i++, 0.5)
    ..setFloat(i++, 0.5);
  assert(i == 51, 'the uniforms drifted from shaders/thermal_field.frag');
  final area = only ?? Offset.zero & size;
  canvas.save();
  canvas.scale(1 / px);
  canvas.drawRect(Rect.fromLTRB(area.left * px, area.top * px, area.right * px, area.bottom * px), Paint()..shader = shader);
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
    _paintThermalField(canvas, size, program, _thermalStill, _pxOf(canvas), _thermalRampNow);
    return;
  }
  _loadThermal();
  _paintThermalByHand(canvas, size, _thermalRampNow);
}

/// The field without its shader: the ground, and the ramp in arcs from
/// beyond the top left and the bottom right.
void _paintThermalByHand(Canvas canvas, Size size, ThermalRamp ramp) {
  final rect = Offset.zero & size;
  canvas.drawRect(rect, _fill(ramp.ground));
  for (final (m, r) in [
    (Offset(-0.6 * size.width, -0.55 * size.height), size.height * 0.95),
    (Offset(1.6 * size.width, 1.55 * size.height), size.height * 0.85),
  ]) {
    canvas.drawCircle(m, r, Paint()..shader = _heatArcs(m, r, ramp));
  }
}

/// The ramp in arcs about [m] out to [r]: dark inside, the bright stops in a
/// band near the rim, the ground again at it.
Shader _heatArcs(Offset m, double r, ThermalRamp ramp) => ui.Gradient.radial(m, r, [
      for (final c in [ramp[0], ramp[0], ramp[3], ramp[5], ramp[7], ramp[5], ramp[3], ramp[1], ramp[0]]) c,
    ], const [0, 0.6, 0.66, 0.72, 0.78, 0.84, 0.9, 0.95, 1]);

/// The life: the top band flowing on from the kept backdrop, and the middle's
/// heat lobes drifting round their loop. Not the bottom fifth (see the head
/// of this file): the lobes fade out above it and the bottom band lies below
/// it, so the field is black where the life stops and the cut cannot be
/// seen.
void _thermalLife(Canvas c, Size s, double t) {
  final program = _thermalProgram;
  if (program == null) return;
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  _paintThermalField(c, s, program, _thermalStill + t, view?.devicePixelRatio ?? 1, _thermalRampNow,
      only: Rect.fromLTWH(0, 0, s.width, s.height * 0.8));
}

// ---------------------------------------------------------------------------
// The things in front: cards, buttons, knobs, covers, rules.

/// No outlines: Wrapped's cards and buttons have none.
void _thermalEdge(Canvas c, Rect rect, BorderRadius corners, {bool lit = false}) {}

/// A card a shade above the ground; a lit one (the player, Now Playing)
/// glows in the ramp from its top-left corner and along its foot.
void _thermalPanel(Canvas c, Rect rect, BorderRadius corners, {required bool lit}) {
  if (rect.isEmpty) return;
  final rr = corners.toRRect(rect);
  c.drawRRect(rr, _fill(_thermalRampNow.face));
  if (!lit || rect.width < 48 || rect.height < 32) return;
  final ramp = _thermalRampNow;
  c.save();
  c.clipRRect(rr);
  // Concentric bands from just beyond the corner: the hot stop, then the
  // first, then nothing.
  final o = rect.topLeft + const Offset(-16, -20);
  final reach = math.min(150.0, math.max(rect.shortestSide * 1.5, 90.0));
  c.drawCircle(
    o,
    reach,
    Paint()
      ..shader = ui.Gradient.radial(o, reach, [ramp[3], ramp[3], ramp[1].withValues(alpha: 0.85), ramp[1].withValues(alpha: 0)],
          const [0, 0.28, 0.55, 1]),
  );
  // A thin band along the foot, brightest at the edge.
  final foot = Rect.fromLTRB(rect.left, rect.bottom - 12, rect.right, rect.bottom);
  c.drawRect(
    foot,
    Paint()
      ..shader = ui.Gradient.linear(foot.bottomCenter, foot.topCenter,
          [ramp[3], ramp[1].withValues(alpha: 0.8), ramp[1].withValues(alpha: 0)], const [0, 0.4, 1]),
  );
  c.restore();
}

void _thermalButton(Canvas c, Rect rect, Color fill, BorderRadius radius) {
  if (rect.isEmpty) return;
  final rr = radius.toRRect(rect);
  if (fill.computeLuminance() > 0.18) {
    // The accent (a filled button, the play disc, a chosen pill) and any
    // other strong colour: flat, itself, its words dark.
    c.drawRRect(rr, _fill(fill));
    return;
  }
  // Quiet: a dark disc or pill, solid enough to read over a band.
  c.drawRRect(rr, _fill(Color.lerp(_thermalRampNow.quiet, fill.withValues(alpha: 1), 0.25)!.withValues(alpha: 0.92)));
}

/// A slider's knob: a white disc.
void _thermalKnob(Canvas c, Offset center, double r) {
  c.drawCircle(center + const Offset(0, 1), r, _glow(Colors.black.withValues(alpha: 0.45), 2.5));
  c.drawCircle(center, r, _fill(const Color(0xFFF4F4F1)));
}

/// Covers stand as they are, rounded, with no frame.
void _thermalCoverFrame(Canvas c, Rect rect, double radius) {}

/// A hairline in the accent, as between the rows of a ranked list.
void _thermalDivider(Canvas c, Size s) {
  final y = s.height / 2;
  c.drawLine(Offset(0, y), Offset(s.width, y), _stroke(_thermalRampNow.accent.withValues(alpha: 0.4), 1));
}

/// The ramp in a bar, cold to hot: a thermal camera's scale.
void _heatScale(Canvas c, Size s) {
  final ramp = _thermalRampNow;
  final w = math.min(s.width * 0.6, 160.0);
  final bar = Rect.fromCenter(center: Offset(s.width / 2, s.height / 2), width: w, height: 5);
  c.drawRRect(RRect.fromRectAndRadius(bar, const Radius.circular(2.5)),
      Paint()..shader = ui.Gradient.linear(bar.centerLeft, bar.centerRight, ramp.colours, ramp.stops));
}

/// Concentric bands of the ramp in a disc, hottest in the middle: an empty
/// screen's picture, and the head of the drawer.
void _thermalRings(Canvas c, Size s) {
  final ramp = _thermalRampNow;
  final m = Offset(s.width / 2, s.height / 2);
  final r = s.shortestSide * 0.42;
  c.drawCircle(
    m,
    r,
    Paint()..shader = ui.Gradient.radial(m, r, [for (final k in [8, 7, 6, 5, 4, 3, 2, 1, 0]) ramp[k]], ramp.stops),
  );
}

void _thermalOrnament(Canvas c, Size s, {required bool foot}) => foot ? _heatScale(c, s) : _thermalRings(c, s);

/// Liquid chrome round the app's logo tile: streaky reflections of the ramp
/// itself, a hard white highlight and a dark line inside.
void _thermalBrandRim(Canvas c, Rect box, Path shape) {
  final ramp = _thermalRampNow;
  c.drawPath(
    shape,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 26
      ..shader = ui.Gradient.linear(box.topLeft, box.bottomRight, [
        ramp[8], ramp[5], ramp[3], ramp.quiet, ramp[6], const Color(0xFFFFFFFF), ramp[4],
      ], const [0, 0.2, 0.38, 0.5, 0.64, 0.8, 1]),
  );
  c.drawPath(shape, Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 3
    ..color = Colors.black.withValues(alpha: 0.5));
}
