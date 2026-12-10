import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import 'motion.dart';
import 'scene.dart' show GlassThumbShape, Scene, SketchDiscPainter;
import 'scheduler.dart';
import 'slider_shapes.dart';
import 'tap_log.dart';
import 'theme.dart';
import 'ui.dart';

// The play button and chapter scrubber, shared by the reader's player bar
// and the Now Playing screen.

/// [minutes] as the player bar and Now Playing write a time left: "45M",
/// "2H", "1H 5M".
String durationLabel(int minutes) {
  if (minutes < 60) return '${minutes}M';
  final h = minutes ~/ 60;
  final m = minutes % 60;
  return m == 0 ? '${h}H' : '${h}H ${m}M';
}

/// Play or pause, with a ring while the first sentence is being made.
class PlayButton extends StatelessWidget {
  const PlayButton({super.key, PlaybackScheduler? player, required this.onTap, this.voice})
      : assert(player != null || voice != null, 'A play button follows a player or a voice'),
        _player = player;

  /// The player it follows; none for an audiobook's, which follows [voice].
  final PlaybackScheduler? _player;
  PlaybackScheduler get player => _player!;
  final VoidCallback? onTap;

  /// Whether the voice reads, when it is not [player]'s: this book reading
  /// on in the background while the page shows another chapter.
  final ValueListenable<bool>? voice;

  @override
  Widget build(BuildContext context) {
    final voice = this.voice;
    // One shape whichever voice it follows: a builder of the page's play
    // state for one and of a bool for the other, the whole button was
    // built anew (a press on it lost) when the voice moved between them.
    return ListenableBuilder(
      listenable: voice ?? player.state,
      builder: (context, _) =>
          _button(context, voice == null ? player.state.value : (voice.value ? PlayState.playing : PlayState.paused)),
    );
  }

  Widget _button(BuildContext context, PlayState state) {
          final speaking = state == PlayState.playing || state == PlayState.loading;
          return Tooltip(
            message: speaking ? 'Pause' : 'Play',
            child: SizedBox(
              width: 62,
              height: 62,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  // The ring fades in and out rather than popping, and is
                  // gone (not spinning unseen) once it has. Each turn of it
                  // is faded on its own, keyed by when it came, not by what
                  // it is: loading and playing taking turns faster than the
                  // fade left two rings on their way out, keyed alike.
                  AnimatedSwitcher(
                    duration: Motion.of(context, Motion.quick),
                    transitionBuilder: (child, a) => FadeTransition(opacity: a, child: child),
                    child: state == PlayState.loading
                        ? SizedBox(
                            key: const ValueKey('ring'),
                            width: 60,
                            height: 60,
                            child: CircularProgressIndicator(strokeWidth: 2.5, color: Skin.accentInkOf(context)),
                          )
                        : const SizedBox(width: 60, height: 60),
                  ),
                  Jelly.listen(
                    strength: 1.3,
                    child: tapTagged(
                    'Play',
                    speaking ? 'Pause' : 'Play',
                    Skin.glassDisc(context, fill: onTap == null ? Skin.accentOf(context).withValues(alpha: 0.4) : Skin.accentOf(context), child: Material(
                    color: Skin.discFill(context, onTap == null ? Skin.accentOf(context).withValues(alpha: 0.4) : Skin.accentOf(context)),
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: tapAnswered(speaking ? 'Pause' : 'Play', onTap),
                      // On the board, a painted disc: grain and a chalk rim.
                      child: CustomPaint(
                        foregroundPainter: Skin.sceneOf(context) == Scene.sketch
                            ? SketchDiscPainter(Skin.accentOf(context))
                            : null,
                        child: SizedBox(
                        width: 54,
                        height: 54,
                        // Play and pause turn into each other: the triangle's
                        // two halves straighten into the two bars and back,
                        // easing to a stop; the press answered at once. On
                        // the board the chalk drawings fade into each other.
                        child: Skin.sceneOf(context) == Scene.sketch
                            ? AnimatedSwitcher(
                                duration: Motion.of(context, Motion.standard),
                                transitionBuilder: (child, a) => FadeTransition(opacity: a, child: child),
                                child: Skin.icon(
                                  context,
                                  speaking ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                  key: ValueKey(speaking),
                                  size: 32,
                                  color: Skin.onAccentOf(context),
                                ),
                              )
                            : Center(
                                child: PlayPauseGlyph(playing: speaking, size: 32, color: Skin.onAccentOf(context)),
                              ),
                      ),
                      ),
                    ),
                  )),
                  ),
                  ),
                ],
              ),
            ),
          );
  }
}

/// Play turning into pause and back as one shape: the triangle splits down
/// its middle and each half straightens into a bar, easing to a stop, never
/// past it. Painted, so nothing is drawn at a new size. At once with
/// animations off.
class PlayPauseGlyph extends StatefulWidget {
  const PlayPauseGlyph({super.key, required this.playing, this.size = 32, required this.color});

  /// True: the pause bars (it is playing); false: the play triangle.
  final bool playing;
  final double size;
  final Color color;

  @override
  State<PlayPauseGlyph> createState() => _PlayPauseGlyphState();
}

class _PlayPauseGlyphState extends State<PlayPauseGlyph> with SingleTickerProviderStateMixin {
  late final _t = AnimationController(vsync: this, duration: Motion.standard, value: widget.playing ? 1 : 0);
  late final _curve = CurvedAnimation(parent: _t, curve: Motion.out, reverseCurve: Motion.out.flipped);

  @override
  void didUpdateWidget(PlayPauseGlyph old) {
    super.didUpdateWidget(old);
    if (old.playing == widget.playing) return;
    if (Motion.reduced(context)) {
      _t.value = widget.playing ? 1 : 0;
    } else if (widget.playing) {
      _t.forward();
    } else {
      _t.reverse();
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(widget.size),
        painter: _PlayPausePainter(_curve, widget.color),
      );
}

class _PlayPausePainter extends CustomPainter {
  _PlayPausePainter(this.t, this.color) : super(repaint: t);

  final Animation<double> t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final v = t.value;
    // In a box of 24, as Material draws its icons: the play triangle from
    // (8, 5) to (19, 12) to (8, 19); the pause bars 6 to 10 and 14 to 18.
    Offset p(double x, double y) => Offset(x * s / 24, y * s / 24);
    Offset mix(Offset a, Offset b) => Offset.lerp(a, b, v)!;
    // The triangle's left half (to its middle line, x 13.5) and right half
    // (a quad whose right end is the point), each becoming one bar.
    final left = [
      mix(p(8, 5), p(6, 5)),
      mix(p(13.5, 8.5), p(10, 5)),
      mix(p(13.5, 15.5), p(10, 19)),
      mix(p(8, 19), p(6, 19)),
    ];
    final right = [
      mix(p(13.5, 8.5), p(14, 5)),
      mix(p(19, 12), p(18, 5)),
      mix(p(19, 12), p(18, 19)),
      mix(p(13.5, 15.5), p(14, 19)),
    ];
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    // Rounded at the corners as the rounded icons are: the shape filled and
    // its edge stroked with round joins.
    final edge = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = s / 24 * 1.6
      ..strokeJoin = StrokeJoin.round;
    for (final q in [left, right]) {
      final path = Path()..addPolygon(q, true);
      canvas
        ..drawPath(path, paint)
        ..drawPath(path, edge);
    }
  }

  @override
  bool shouldRepaint(_PlayPausePainter old) => old.color != color || old.t != t;
}

/// Position within the chapter. Drag or tap to jump.
class ChapterScrubber extends StatefulWidget {
  const ChapterScrubber({super.key, required this.value, required this.onSeek, this.above = 0, this.below = 0});

  final double value;
  final ValueChanged<double>? onSeek;

  /// It is drawn 26 dp tall: a tap this far over it and under it still
  /// reaches it, as much of a finger's 48 dp as its place has room for (see
  /// TapBand).
  final double above;
  final double below;

  @override
  State<ChapterScrubber> createState() => _ChapterScrubberState();
}

class _ChapterScrubberState extends State<ChapterScrubber> {
  double? _drag;

  /// A new chapter began: the thumb starts it again at once. Gliding back
  /// across the whole bar read as the chapter rewinding.
  bool _restart = false;

  @override
  void didUpdateWidget(ChapterScrubber old) {
    super.didUpdateWidget(old);
    _restart = widget.value < old.value - 0.5;
  }

  @override
  Widget build(BuildContext context) => SliderTheme(
        data: SliderTheme.of(context).copyWith(
          inactiveTrackColor: Skin.onDark(context).withValues(alpha: 0.14),
          trackHeight: 4,
          // Glass where controls are glass: its capsule, grown into a lens
          // while held, as every slider's.
          thumbShape: Skin.glassOn(context)
              ? GlassThumbShape(night: Skin.isDark(context), width: 32, height: 14)
              : const PillThumbShape(width: 32, height: 14),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        ),
        child: TapBand(
          above: widget.above,
          below: widget.below,
          child: SizedBox(
            height: 26,
            // The thumb glides from sentence to sentence instead of stepping;
            // under a finger it follows at once.
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: (_drag ?? widget.value).clamp(0.0, 1.0)),
              duration: _drag != null || _restart ? Duration.zero : Motion.of(context, Motion.standard),
              curve: Motion.out,
              builder: (context, value, _) => Slider(
                value: value.clamp(0.0, 1.0),
                semanticFormatterCallback: (v) => 'Chapter position ${(v * 100).round()} percent',
                onChanged: widget.onSeek == null ? null : (v) => setState(() => _drag = v),
                onChangeEnd: widget.onSeek == null
                    ? null
                    : (v) {
                        setState(() => _drag = null);
                        widget.onSeek!(v);
                      },
              ),
            ),
          ),
        ),
      );
}
