import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'listen_sheet.dart' show trimSpeed;
import 'page_style.dart';
import 'player_controls.dart';
import 'prefs.dart';
import 'reader_text.dart' show wordAt;
import 'scene.dart';
import 'scheduler.dart';
import 'theme.dart';
import 'ui.dart';
import 'voice_glow.dart';
import 'rolling_text.dart';

/// Whether Now Playing is drawn light: in a light theme it is (the cover,
/// or a light scene, washed pale behind dark type). Dark, it stays dark over
/// the cover or the scene.
bool _light(BuildContext c) => !Skin.isDark(c);

/// The type and controls on Now Playing: the theme's ink when it is light,
/// white over the dark cover otherwise.
Color _fg(BuildContext c) => _light(c) ? Skin.inkOn(c) : Colors.white;

/// The book filling the screen while it is read: the cover over a blur of
/// itself in the book's colour, and the page around the voice, the sentence
/// being read lit and the word under the voice in the accent.
///
/// Opened by swiping up on the reader's player bar; swipe down to close: it
/// follows the finger down, and let go it closes or eases back up as the
/// finger's speed and distance say. A quick small flick down is enough.
/// Everything it shows and does belongs to the reader, which hands it the
/// same listenables and actions as its player bar.
class NowPlayingScreen extends StatelessWidget {
  const NowPlayingScreen({
    super.key,
    required this.title,
    required this.cover,
    required this.layout,
    required this.cursor,
    required this.player,
    required this.speed,
    required this.voiceLabel,
    required this.sleepNote,
    required this.sleepChanges,
    required this.onPlay,
    required this.onGoTo,
    required this.onPrevChapter,
    required this.onNextChapter,
    required this.moreAfter,
    required this.onSpeed,
    required this.onVoice,
    required this.onSleep,
    required this.onSave,
    required this.onHold,
  });

  final String title;

  /// The shown cover picture, or null for a book without one.
  final String? cover;
  final ReadingLayout layout;
  final ValueListenable<int> cursor;
  final PlaybackScheduler player;

  /// Read when shown, so a change made from a sheet shows at once.
  final double Function() speed;
  final String Function() voiceLabel;
  final String? Function() sleepNote;

  /// Ticks as the sleep timer changes, runs down or pauses the book.
  final Listenable sleepChanges;
  final VoidCallback onPlay;
  final ValueChanged<int> onGoTo;
  final VoidCallback onPrevChapter;
  final VoidCallback onNextChapter;

  /// Chapters follow the last one here (a web novel's, still on the site).
  final bool moreAfter;
  final VoidCallback onSpeed;
  final VoidCallback onVoice;
  final VoidCallback onSleep;

  /// Keep the sentence being read as a quote.
  final VoidCallback onSave;

  /// Press and hold on sentence [unit] (on [word] in it, or '' for none):
  /// the reader's menu for it (save, bookmark, share, copy, say it right).
  final void Function(int unit, String word) onHold;

  @override
  Widget build(BuildContext context) {
    final accent = Skin.accentOf(context);
    return Scaffold(
      backgroundColor: _light(context) ? Skin.groundFoot(context) : Colors.black,
      body: GestureDetector(
        onVerticalDragStart: (_) => NowPlayingRoute.of(context)?.dragStart(),
        onVerticalDragUpdate: (d) => NowPlayingRoute.of(context)?.dragBy(d.primaryDelta ?? 0, MediaQuery.sizeOf(context).height),
        onVerticalDragEnd: (d) {
          final route = NowPlayingRoute.of(context);
          if (route != null) {
            route.dragEnd(d.primaryVelocity ?? 0);
          } else if ((d.primaryVelocity ?? 0) > 300) {
            Navigator.of(context).maybePop();
          }
        },
        onVerticalDragCancel: () => NowPlayingRoute.of(context)?.dragEnd(0),
        child: Stack(
          fit: StackFit.expand,
          children: [
            _Backdrop(cover: cover, accent: accent),
            // The voice, rising from the foot of the screen as it reads.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              // About a third of the screen: on its side a fixed height
              // flooded most of it.
              height: (MediaQuery.sizeOf(context).height * 0.34).clamp(120, 300).toDouble(),
              child: VoiceGlow(level: player.level, state: player.state, dark: !_light(context)),
            ),
            SafeArea(
              child: OrientationBuilder(
                builder: (context, orientation) => orientation == Orientation.landscape
                    ? Stack(
                        children: [
                          Row(
                            children: [
                              Expanded(flex: 2, child: Center(child: _art(context))),
                              Expanded(flex: 3, child: _panel(context, compact: true)),
                            ],
                          ),
                          Positioned(
                            left: Gap.xs,
                            top: Gap.xs,
                            child: IconButton(
                              tooltip: 'Close',
                              onPressed: () => Navigator.of(context).maybePop(),
                              icon: Icon(Icons.keyboard_arrow_down_rounded, size: 32, color: _fg(context)),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        children: [
                          _closeBar(context),
                          Expanded(flex: 4, child: Center(child: _art(context))),
                          Expanded(flex: 7, child: _panel(context, compact: false)),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _closeBar(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.s, Gap.xs, Gap.s, 0),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).maybePop(),
              icon: Icon(Icons.keyboard_arrow_down_rounded, size: 32, color: _fg(context)),
            ),
            Expanded(
              child: Text(
                'NOW READING',
                textAlign: TextAlign.center,
                style: Skin.meta(context, color: _light(context) ? Skin.inkSoftOn(context) : Colors.white.withValues(alpha: 0.7)),
              ),
            ),
            const SizedBox(width: 48),
          ],
        ),
      );

  Widget _art(BuildContext context) => Padding(
        padding: const EdgeInsets.all(Gap.l),
        // Reading, the cover stands full size; paused, it sinks back a
        // little; each change eased slowly to a stop, never past it.
        child: ValueListenableBuilder<PlayState>(
          valueListenable: player.state,
          builder: (context, state, child) => AnimatedScale(
            scale: state == PlayState.paused || state == PlayState.idle ? 0.92 : 1,
            duration: Motion.of(context, const Duration(milliseconds: 620)),
            curve: Motion.arrive,
            child: child,
          ),
          // The cover flies here from the player's small one (and back).
          child: PlayerCoverHero(cover: cover, radius: Radii.card, child: RepaintBoundary(child: AspectRatio(
          aspectRatio: 2 / 3,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.card),
              boxShadow: [BoxShadow(color: Color(_light(context) ? 0x40000000 : 0x99000000), blurRadius: 32, offset: const Offset(0, 16))],
            ),
            // In a scene theme, hung in its frame.
            child: CustomPaint(
              foregroundPainter: switch (Skin.sceneOf(context)) {
                final scene? => CoverFramePainter(scene, Radii.card),
                null => null,
              },
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Radii.card),
                child: cover == null
                    ? _DrawnCover(title: title)
                    : Image.file(File(cover!), fit: BoxFit.cover, cacheWidth: 600, gaplessPlayback: true),
              ),
            ),
          ),
        ),
        )),
      ),
      );

  /// In a scene theme, the words and controls on a piece of its stone,
  /// wood or hull, the scene showing round it; otherwise as they are.
  Widget _onScenePanel(BuildContext context, Widget child) {
    final scene = Skin.sceneOf(context);
    if (scene == null) return child;
    return DecoratedBox(
      decoration: ScenePanel(scene, radius: BorderRadius.circular(Radii.card), lit: true, thermal: Skin.thermalOf(context)),
      child: Padding(padding: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, Gap.s), child: child),
    );
  }

  Widget _panel(BuildContext context, {required bool compact}) => Padding(
        padding: EdgeInsets.fromLTRB(
            Skin.sceneOf(context) == null ? Gap.xl : Gap.m, compact ? Gap.l : 0, Skin.sceneOf(context) == null ? Gap.xl : Gap.m, Gap.l),
        child: _onScenePanel(context, ListenableBuilder(
          listenable: Listenable.merge([cursor, ListeningPrefs.revision, sleepChanges]),
          builder: (context, _) {
            final u = cursor.value.clamp(0, layout.units.isEmpty ? 0 : layout.units.length - 1);
            final empty = layout.isEmpty;
            final chapter = empty ? 0 : layout.chapterOfUnit(u);
            final (first, count) = empty ? (0, 1) : layout.chapterRange(chapter);
            final inChapter = (u - first).clamp(0, count - 1);
            final end = first + count;
            final wordsLeft = empty ? 0 : (end < layout.units.length ? layout.wordsBefore[end] : layout.totalWords) -
                layout.wordsBefore[u];
            final minutes = (wordsLeft / (165 * speed())).round();
            final sleep = sleepNote();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Skin.title(context, size: 24, color: _fg(context)),
                ),
                const SizedBox(height: 2),
                // A new chapter's name rises into place.
                AnimatedSwitcher(
                  duration: Motion.of(context, Motion.standard),
                  transitionBuilder: fadeRise,
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.centerLeft,
                    children: [...previous, if (current != null) current],
                  ),
                  child: Text(
                    empty ? '' : layout.chapterTitle(chapter).toUpperCase(),
                    key: ValueKey(chapter),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Skin.meta(context, color: _light(context) ? Skin.inkSoftOn(context) : Colors.white.withValues(alpha: 0.62)),
                  ),
                ),
                const SizedBox(height: Gap.m),
                Expanded(child: _Passage(layout: layout, unit: u, player: player, onTap: onGoTo, onHold: onHold)),
                const SizedBox(height: Gap.s),
                // Its taps reach over the gap above it and the line under it,
                // which are no target: a finger's 48 dp.
                // A message floats just above it, over the fade at the foot
                // of the text and across this panel only, clear of the
                // controls under it (the reader's place, above its player,
                // put it over them).
                SnackAbove(
                  across: true,
                  child: ChapterScrubber(
                    value: count <= 1 ? 0 : inChapter / (count - 1),
                    onSeek: count <= 1 ? null : (f) => onGoTo(first + (f * (count - 1)).round()),
                    above: 8,
                    below: 14,
                  ),
                ),
                // A tap on it is the scrubber's.
                IgnorePointer(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    // Its figures roll as they change.
                    child: RollingText(
                      [
                        minutes < 1 ? 'UNDER A MINUTE LEFT' : '${durationLabel(minutes)} LEFT IN CHAPTER',
                        if (sleep != null) sleep,
                      ].join('  ·  '),
                      textAlign: TextAlign.end,
                      style: Skin.meta(context, size: 10.5, color: _light(context) ? Skin.inkFaintOn(context) : Colors.white.withValues(alpha: 0.55)),
                    ),
                  ),
                ),
                const SizedBox(height: Gap.s),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    _icon(Icons.skip_previous_rounded, 'Previous chapter', chapter > 0 ? onPrevChapter : null),
                    _icon(Icons.fast_rewind_rounded, 'Previous sentence', u > 0 ? () => onGoTo(u - 1) : null),
                    PlayButton(player: player, onTap: empty ? null : onPlay),
                    _icon(Icons.fast_forward_rounded, 'Next sentence',
                        u < layout.units.length - 1 ? () => onGoTo(u + 1) : null),
                    _icon(Icons.skip_next_rounded, 'Next chapter',
                        chapter < layout.chapters.length - 1 || moreAfter ? onNextChapter : null),
                  ],
                ),
                const SizedBox(height: Gap.m),
                // The chips are drawn 37 dp tall: a tap in the gap over them
                // is theirs too, a finger's 48.
                TapBand(
                  above: 11,
                  child: LayoutBuilder(builder: (context, c) {
                    final labels = ['${trimSpeed(speed())}×', sleep == null ? 'Sleep' : 'Sleep on', 'Save'];
                    final voice = voiceLabel();
                    // The three short chips keep their own width and the
                    // voice's name takes what they leave, when all four fit
                    // at least a few letters of it; on a narrow screen (or
                    // large text) each gets a quarter, as before.
                    final scale = MediaQuery.textScalerOf(context);
                    final short = labels.fold<double>(0, (a, l) => a + _chipWidth(l, scale));
                    final roomy = short + _chipWidth('EN · Ab', scale) <= c.maxWidth;
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _chip(context, labels[0], Icons.speed_rounded, onSpeed, fixed: roomy),
                        _chip(context, labels[1], Icons.bedtime_outlined, onSleep, fixed: roomy),
                        _chip(context, labels[2], Icons.bookmark_add_outlined, onSave, fixed: roomy),
                        _chip(context, voice, Icons.record_voice_over_rounded, onVoice),
                      ],
                    );
                  }),
                ),
              ],
            );
          },
        )),
      );

  Widget _icon(IconData icon, String tip, VoidCallback? onTap) => Builder(
        builder: (context) => IconButton(
          tooltip: tip,
          onPressed: onTap,
          iconSize: 30,
          color: _fg(context),
          disabledColor: _fg(context).withValues(alpha: 0.25),
          icon: Skin.icon(context, icon),
        ),
      );

  Widget _chipText(BuildContext context, String label) => Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Skin.ui(size: 13, weight: FontWeight.w600, color: _fg(context)),
      );

  /// A chip's whole width for [label]: its padding, icon and words.
  static double _chipWidth(String label, TextScaler scale) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: Skin.ui(size: 13, weight: FontWeight.w600)),
      textDirection: TextDirection.ltr,
      textScaler: scale,
      maxLines: 1,
    )..layout();
    return painter.width + 3 * 2 + Gap.m * 2 + 15 + 6 + 2;
  }

  /// [fixed]: as wide as its label, never cut (only when the row has room).
  Widget _chip(BuildContext context, String label, IconData icon, VoidCallback onTap, {bool fixed = false}) =>
      Flexible(
        flex: fixed ? 0 : 1,
        fit: FlexFit.loose,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Material(
            color: _light(context) ? Skin.capsuleOn(context) : Colors.white.withValues(alpha: 0.10),
            shape: _light(context) ? const StadiumBorder(side: BorderSide(color: Skin.capsuleEdge)) : const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: 9),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 15, color: Skin.accentInkOf(context)),
                    const SizedBox(width: 6),
                    if (fixed) _chipText(context, label) else Flexible(child: _chipText(context, label)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

/// The cover, blurred once into a small picture that is then only stretched.
/// A blur over the screen (an ImageFiltered layer, even in a RepaintBoundary)
/// was done again on every frame the glow or the words moved: the renderer
/// keeps no copy of a layer.
class _BlurredCover extends StatefulWidget {
  const _BlurredCover({required this.path});

  final String path;

  @override
  State<_BlurredCover> createState() => _BlurredCoverState();
}

class _BlurredCoverState extends State<_BlurredCover> {
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    unawaited(_make());
  }

  @override
  void didUpdateWidget(_BlurredCover old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) unawaited(_make());
  }

  Future<void> _make() async {
    final path = widget.path;
    try {
      final bytes = await File(path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 72);
      final small = (await codec.getNextFrame()).image;
      codec.dispose();
      // Drawn blurred into a picture a little larger than itself, so the
      // blur has room at the edges, then kept as an image.
      final w = small.width, h = small.height;
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawImage(
        small,
        Offset.zero,
        Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3, tileMode: TileMode.clamp),
      );
      final blurred = await recorder.endRecording().toImage(w, h);
      small.dispose();
      if (!mounted || path != widget.path) {
        blurred.dispose();
        return;
      }
      setState(() {
        _image?.dispose();
        _image = blurred;
      });
    } on Object {
      // No cover to show: the accent alone, as without one.
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) return const SizedBox.shrink();
    return FadeIn(child: RawImage(image: image, fit: BoxFit.cover, filterQuality: FilterQuality.medium));
  }
}

/// The cover blurred to colour, under a scrim that keeps white text legible,
/// washed with the book's accent. Without a cover, the accent alone.
class _Backdrop extends StatelessWidget {
  const _Backdrop({required this.cover, required this.accent});

  final String? cover;
  final Color accent;

  @override
  Widget build(BuildContext context) => Skin.sceneOf(context)?.light ?? false
      // A light scene: its own place behind, a little paler.
      ? Ground(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Skin.paletteOf(context).daySheet.withValues(alpha: 0.3),
                  Skin.paletteOf(context).daySheet.withValues(alpha: 0.6),
                ],
              ),
            ),
          ),
        )
      : Skin.sceneOf(context) != null
      // A scene theme: its own place behind, a little darker.
      ? const Ground(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x33000000), Color(0x66000000)],
              ),
            ),
          ),
        )
      : _light(context)
      // A light colour theme: the cover blurred to colour under a pale wash of the
      // theme's own sheet, so dark type reads on it, as on its pages.
      ? Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(decoration: Skin.groundDecoration(context)),
            if (cover != null) _BlurredCover(path: cover!),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Skin.paletteOf(context).daySheet.withValues(alpha: 0.55),
                    Color.lerp(Skin.paletteOf(context).daySheet, accent, 0.10)!.withValues(alpha: 0.82),
                    Skin.paletteOf(context).daySheet.withValues(alpha: 0.94),
                  ],
                  stops: const [0, 0.55, 1],
                ),
              ),
            ),
          ],
        )
      : Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: Color.lerp(accent, Colors.black, 0.72)!),
          if (cover != null) _BlurredCover(path: cover!),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.30),
                  Color.lerp(accent, Colors.black, 0.80)!.withValues(alpha: 0.78),
                  Colors.black.withValues(alpha: 0.92),
                ],
                stops: const [0, 0.55, 1],
              ),
            ),
          ),
        ],
      );
}

/// The book around the voice, set as a page: whole paragraphs, the sentence
/// being read in full white with its word lit, the rest dimmed. It glides to
/// keep the voice on one line a little above the middle of the window, and
/// fades away above and below it. Tap a sentence to read from it; press and
/// hold for a word.
class _Passage extends StatefulWidget {
  const _Passage({required this.layout, required this.unit, required this.player, required this.onTap, required this.onHold});

  final ReadingLayout layout;
  final int unit;
  final PlaybackScheduler player;
  final ValueChanged<int> onTap;
  final void Function(int unit, String word) onHold;

  @override
  State<_Passage> createState() => _PassageState();
}

class _PassageState extends State<_Passage> {
  /// Where the voice is kept, as a share of the window from its top.
  static const _focus = 0.4;

  /// Characters of whole paragraphs kept above and below the voice; the
  /// window is laid out afresh once it comes within [_margin] of an end.
  static const _reach = 2400;
  static const _margin = 900;

  final _scroll = ScrollController();
  final _content = GlobalKey();

  /// Each paragraph's text, by its first unit.
  final _keys = <int, GlobalKey>{};

  /// The units set out: whole paragraphs, [_from] up to [_to].
  int _from = 0;
  int _to = 0;

  /// Jump to the voice instead of gliding: the page was just laid out.
  bool _jump = true;
  double _height = 0;

  /// The sentence just read, and how far down the window it was, when the
  /// window is set out afresh as the voice reads on: it is put back there
  /// before the glide to the next, which was a cut every page or so.
  int? _anchor;
  double _anchorY = 0;

  ReadingLayout get _l => widget.layout;

  @override
  void initState() {
    super.initState();
    _place(widget.unit);
  }

  @override
  void didUpdateWidget(_Passage old) {
    super.didUpdateWidget(old);
    final u = widget.unit;
    final far = old.layout != _l || u < _from || u >= _to;
    if (far ||
        (_from > 0 && _chars(_from, u) < _margin) ||
        (_to < _l.units.length && _chars(u + 1, _to) < _margin)) {
      final y = far || !_scroll.hasClients ? null : _topOf(old.unit);
      _place(u);
      if (y != null) {
        _anchor = old.unit;
        _anchorY = y - _scroll.offset;
      }
    }
  }

  /// Where sentence [u] starts in the window's text, if it is laid out.
  double? _topOf(int u) {
    if (u < _from || u >= _to) return null;
    final (a, _) = _paragraph(u);
    final text = _keys[a]?.currentContext?.findRenderObject();
    final content = _content.currentContext?.findRenderObject();
    if (text is! RenderParagraph || content is! RenderBox) return null;
    final start = _startIn(a, u);
    final boxes = text.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: start + _l.units[u].text.length),
    );
    if (boxes.isEmpty) return null;
    return text.localToGlobal(Offset(0, boxes.first.top), ancestor: content).dy;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  int _chars(int a, int b) {
    var n = 0;
    for (var i = a; i < b; i++) {
      n += _l.units[i].text.length;
    }
    return n;
  }

  /// The paragraph holding unit [u]: its first unit, and the one after its last.
  (int, int) _paragraph(int u) {
    final item = _l.unitItem[u];
    var a = u;
    while (a > 0 && _l.unitItem[a - 1] == item) {
      a--;
    }
    var b = u + 1;
    while (b < _l.units.length && _l.unitItem[b] == item) {
      b++;
    }
    return (a, b);
  }

  /// Set out the paragraphs around unit [u], out to [_reach] characters each way.
  void _place(int u) {
    _keys.clear();
    _jump = true;
    if (_l.isEmpty) {
      _from = _to = 0;
      return;
    }
    var (a, b) = _paragraph(u.clamp(0, _l.units.length - 1));
    var before = 0;
    while (a > 0 && before < _reach) {
      final (pa, _) = _paragraph(a - 1);
      before += _chars(pa, a);
      a = pa;
    }
    var after = 0;
    while (b < _l.units.length && after < _reach) {
      final (_, pb) = _paragraph(b);
      after += _chars(b, pb);
      b = pb;
    }
    _from = a;
    _to = b;
  }

  /// Where unit [u] starts in the text of the paragraph beginning at [a].
  int _startIn(int a, int u) {
    var n = 0;
    for (var i = a; i < u; i++) {
      n += _l.units[i].text.length + 1;
    }
    return n;
  }

  /// The unit at [local] in the paragraph [a] to [b], and the offset in its text.
  (int, int)? _unitAt(int a, int b, GlobalKey key, Offset local) {
    final text = key.currentContext?.findRenderObject();
    if (text is! RenderParagraph) return null;
    final at = text.getPositionForOffset(local).offset;
    var start = 0;
    for (var i = a; i < b; i++) {
      final len = _l.units[i].text.length;
      if (at <= start + len || i == b - 1) return (i, (at - start).clamp(0, len));
      start += len + 1;
    }
    return null;
  }

  /// Bring the voice to the focus line: a glide, or a jump after a new layout.
  void _follow() {
    if (!mounted || !_scroll.hasClients) return;
    final u = widget.unit;
    if (u < _from || u >= _to) return;
    final (a, _) = _paragraph(u);
    final text = _keys[a]?.currentContext?.findRenderObject();
    final content = _content.currentContext?.findRenderObject();
    if (text is! RenderParagraph || content is! RenderBox) return;
    final start = _startIn(a, u);
    final boxes = text.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: start + _l.units[u].text.length),
    );
    if (boxes.isEmpty) return;
    final top = text.localToGlobal(Offset(0, boxes.first.top), ancestor: content).dy;
    final bottom = text.localToGlobal(Offset(0, boxes.last.bottom), ancestor: content).dy;
    // The sentence's middle on the focus line; a long one starts just below
    // the fade at the top instead, so its end stays in the window.
    final at = bottom - top > _height * 0.5 ? top - _height * 0.22 : (top + bottom) / 2 - _height * _focus;
    final target = at.clamp(0.0, _scroll.position.maxScrollExtent);
    var jump = _jump || Motion.reduced(context);
    _jump = false;
    final anchor = _anchor;
    _anchor = null;
    final was = anchor == null ? null : _topOf(anchor);
    if (jump && was != null && !Motion.reduced(context)) {
      // Set out afresh as it read on: the last sentence back where it was,
      // then the usual glide.
      _scroll.jumpTo((was - _anchorY).clamp(0.0, _scroll.position.maxScrollExtent));
      jump = false;
    }
    if ((target - _scroll.offset).abs() < 1) return;
    if (jump) {
      _scroll.jumpTo(target);
    } else {
      unawaited(_scroll.animateTo(target, duration: Motion.travel, curve: Motion.out));
    }
  }

  List<InlineSpan> _sentence(BuildContext context, int i, bool current, WordMark word) {
    final text = _l.units[i].text;
    if (!current) return [TextSpan(text: text)];
    final on = word.unit == i && word.start >= 0 && word.end > word.start;
    final ws = on ? word.start.clamp(0, text.length) : 0;
    final we = on ? word.end.clamp(ws, text.length) : 0;
    return [
      TextSpan(
        style: TextStyle(color: _fg(context)),
        children: [
          TextSpan(text: text.substring(0, ws)),
          if (on) TextSpan(text: text.substring(ws, we), style: TextStyle(color: Skin.accentInkOf(context))),
          TextSpan(text: text.substring(we)),
        ],
      ),
    ];
  }

  Widget _para(BuildContext context, int a, int b) {
    final key = _keys.putIfAbsent(a, GlobalKey.new);
    final heading = _l.units[a].role == BlockRole.heading;
    final dim = _fg(context).withValues(alpha: _light(context) ? 0.45 : 0.4);
    // The reader's text size (19 unless it was changed), as on the page.
    final prefs = ListeningPrefs.loaded ?? ListeningPrefs.memory;
    final style = PageStyle.passage(context, prefs, heading: heading, color: dim);
    final u = widget.unit;
    final current = u >= a && u < b;
    Widget text(WordMark word) => Text.rich(
          TextSpan(children: [
            for (var i = a; i < b; i++) ...[
              if (i > a) const TextSpan(text: ' '),
              ..._sentence(context, i, current && i == u, word),
            ],
          ]),
          key: key,
          style: style,
        );
    return Padding(
      // Keyed by the paragraph: as the window slides on, unkeyed, each slot
      // took the next paragraph's place, and a press held across that read
      // from a sentence further on.
      key: ValueKey('para $a'),
      padding: EdgeInsets.only(bottom: heading ? Gap.m : Gap.l),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final at = _unitAt(a, b, key, d.localPosition);
          if (at != null) widget.onTap(at.$1);
        },
        onLongPressStart: (d) {
          final at = _unitAt(a, b, key, d.localPosition);
          if (at != null) widget.onHold(at.$1, wordAt(_l.units[at.$1].text, at.$2));
        },
        // Only the paragraph being read follows the word.
        child: current
            ? ValueListenableBuilder<WordMark>(
                valueListenable: widget.player.word,
                builder: (context, word, _) => text(word),
              )
            : text(WordMark.none),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_l.isEmpty) return const SizedBox.shrink();
    final paragraphs = <Widget>[];
    for (var a = _from; a < _to;) {
      final (_, b) = _paragraph(a);
      paragraphs.add(_para(context, a, b));
      a = b;
    }
    return LayoutBuilder(
      builder: (context, box) {
        if (box.maxHeight != _height) {
          _height = box.maxHeight;
          _jump = true;
        }
        WidgetsBinding.instance.addPostFrameCallback((_) => _follow());
        return ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (r) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x00FFFFFF), Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
            stops: [0, 0.2, 0.78, 1],
          ).createShader(r),
          child: SingleChildScrollView(
            controller: _scroll,
            // It follows the voice; a drag is left to the screen (down closes it).
            physics: const NeverScrollableScrollPhysics(),
            child: Column(
              key: _content,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: box.maxHeight * _focus),
                ...paragraphs,
                SizedBox(height: box.maxHeight * (1 - _focus)),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A plain cover for a book without a picture: its title on the accent.
class _DrawnCover extends StatelessWidget {
  const _DrawnCover({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Color.lerp(Skin.accentOf(context), Colors.black, 0.35)!,
        child: Padding(
          padding: const EdgeInsets.all(Gap.l),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Text(title, style: Skin.title(context, size: 22, color: Colors.white)),
          ),
        ),
      );
}

// Now Playing's look, for an audiobook's player (audiobook_screen.dart).

/// Whether Now Playing is drawn light.
bool nowPlayingLight(BuildContext c) => _light(c);

/// The type and controls' colour on Now Playing.
Color nowPlayingInk(BuildContext c) => _fg(c);

/// Now Playing's backdrop: the cover blurred, or the scene.
class NowPlayingBackdrop extends StatelessWidget {
  const NowPlayingBackdrop({super.key, required this.cover, required this.accent});

  final String? cover;
  final Color accent;

  @override
  Widget build(BuildContext context) => _Backdrop(cover: cover, accent: accent);
}

/// Now Playing's plain cover for a book without a picture.
class NowPlayingDrawnCover extends StatelessWidget {
  const NowPlayingDrawnCover({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => _DrawnCover(title: title);
}

/// The route Now Playing comes in on: it rises from the foot of the screen,
/// and goes back down the same way, easing to a stop each time. Dragged
/// down, it follows the finger (the reader showing behind it), and let go it
/// either closes from where it is or eases back up, as Android's back
/// gesture does: a flick down closes it however little it moved.
class NowPlayingRoute extends PageRouteBuilder<void> {
  NowPlayingRoute({required super.pageBuilder, super.transitionDuration, super.reverseTransitionDuration});

  /// The Now Playing route [context] is in, if it came on one.
  static NowPlayingRoute? of(BuildContext context) {
    final route = ModalRoute.of(context);
    return route is NowPlayingRoute ? route : null;
  }

  /// Whether the finger has it (or it is settling from the finger): then it
  /// moves with the finger, not on its usual curve.
  bool _held = false;

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
      SlideTransition(
        position: _Followed(this, animation).drive(Tween(begin: const Offset(0, 1), end: Offset.zero)),
        child: child,
      );

  void dragStart() {
    final c = controller;
    if (c == null || !isCurrent || _held) return;
    _held = true;
    c.stop();
    navigator?.didStartUserGesture();
  }

  /// Moved [dy] down, on a screen [height] tall.
  void dragBy(double dy, double height) {
    final c = controller;
    if (c == null || !_held || height <= 0) return;
    c.value = (c.value - dy / height).clamp(0.0, 1.0);
  }

  /// Let go at [velocity] (down positive): a flick down closes it, a flick
  /// up keeps it; otherwise a quarter of the way down or more closes it.
  void dragEnd(double velocity) {
    final c = controller;
    if (c == null || !_held) return;
    final nav = navigator;
    final close = velocity > 300 || (velocity > -300 && c.value < 0.75);
    final still = nav == null || (MediaQuery.maybeDisableAnimationsOf(nav.context) ?? false);
    final full = Motion.standard.inMilliseconds;
    if (close) {
      if (isCurrent) nav?.pop();
      if (still) {
        c.value = 0;
      } else {
        // From where the finger left it, quickly, easing to a stop.
        c.animateBack(0, duration: Duration(milliseconds: (full * c.value).round().clamp(80, full)), curve: Motion.out);
      }
    } else if (still) {
      c.value = 1;
    } else {
      c.animateTo(1, duration: Duration(milliseconds: (full * (1 - c.value)).round().clamp(80, full)), curve: Motion.out);
    }
    void done() {
      _held = false;
      nav?.didStopUserGesture();
    }

    if (!c.isAnimating) {
      done();
      return;
    }
    late final AnimationStatusListener listen;
    listen = (status) {
      if (status == AnimationStatus.completed || status == AnimationStatus.dismissed) {
        c.removeStatusListener(listen);
        done();
      }
    };
    c.addStatusListener(listen);
  }
}

/// The route's progress as Now Playing shows it: on its curve (easing out
/// whichever way it goes), but straight under the finger while held.
class _Followed extends Animation<double> with AnimationWithParentMixin<double> {
  _Followed(this.route, this.parent);

  final NowPlayingRoute route;

  @override
  final Animation<double> parent;

  @override
  double get value {
    final t = parent.value;
    if (route._held) return t;
    return parent.status == AnimationStatus.reverse ? Motion.out.flipped.transform(t) : Motion.out.transform(t);
  }
}

/// The cover the reader's player shows, flying between its small place in
/// the player and its large one in Now Playing as the screen comes and
/// goes. In flight it is drawn at the size the flight has reached (never
/// scaled), its corners easing from the small cover's to the large one's.
class PlayerCoverHero extends StatelessWidget {
  const PlayerCoverHero({super.key, required this.cover, required this.radius, required this.child});

  /// The cover picture; null for a book without one (nothing flies).
  final String? cover;
  final double radius;
  final Widget child;

  static const tag = 'now-playing-cover';

  @override
  Widget build(BuildContext context) {
    final cover = this.cover;
    if (cover == null || Motion.reduced(context)) return child;
    return Hero(
      tag: tag,
      createRectTween: easeOutRectTween,
      flightShuttleBuilder: (flight, animation, direction, fromContext, toContext) {
        final from = fromContext.findAncestorWidgetOfExactType<PlayerCoverHero>()?.radius ?? radius;
        final to = toContext.findAncestorWidgetOfExactType<PlayerCoverHero>()?.radius ?? radius;
        // The animation is the upper screen's: 1 is Now Playing's look.
        final small = direction == HeroFlightDirection.push ? from : to;
        final large = direction == HeroFlightDirection.push ? to : from;
        return AnimatedBuilder(
          animation: animation,
          builder: (context, _) => ClipRRect(
            borderRadius: BorderRadius.circular(small + (large - small) * animation.value),
            child: Image.file(File(cover), fit: BoxFit.cover, cacheWidth: 600, gaplessPlayback: true),
          ),
        );
      },
      child: child,
    );
  }
}
