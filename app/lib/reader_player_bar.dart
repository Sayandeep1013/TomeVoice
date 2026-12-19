import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'listen_sheet.dart' show trimSpeed;
import 'now_playing.dart' show PlayerCoverHero;
import 'player_controls.dart';
import 'rolling_text.dart';
import 'scheduler.dart';
import 'theme.dart';
import 'ui.dart';
import 'motion.dart' show ChangeGlow;

/// The reader's player: what is playing, how fast, in whose voice, and the
/// controls; upright a bar under the text, on its side a dock over it.
class ReaderPlayerBar extends StatelessWidget {
  const ReaderPlayerBar({
    super.key,
    required this.layout,
    required this.cursor,
    required this.player,
    required this.speed,
    required this.voiceLabel,
    this.sleepNote,
    required this.onPlay,
    required this.onPrevSentence,
    required this.onNextSentence,
    required this.onPrevChapter,
    required this.onNextChapter,
    this.moreAfter = false,
    this.progressOf,
    required this.onSeekInChapter,
    required this.onSpeed,
    required this.onVoice,
    required this.onExpand,
    this.dock = false,
    this.expanded,
    this.onToggle,
    this.title = '',
    this.cover,
    this.onSleep,
    this.onSave,
    this.voice,
    this.elsewhere = false,
    this.looking,
    this.viewChapter,
    this.note,
  });

  /// A word for a moment in place of the time left ("End of chapter 4"),
  /// null the rest of the time.
  final ValueListenable<String?>? note;

  /// Looking around ([looking]) at chapter [viewChapter] of this book while
  /// the voice is in another: the bar names the voice's chapter, as with
  /// [elsewhere].
  final ValueListenable<bool>? looking;
  final ValueListenable<int>? viewChapter;

  /// The voice reads another chapter than the page shows: the bar names
  /// it, and is the voice's (see ReaderController.placeAway).
  final bool elsewhere;

  /// Whether this book's voice reads in the background, while the page
  /// shows another chapter (see PlayButton.voice).
  final ValueListenable<bool>? voice;

  final ReadingLayout layout;
  final ValueListenable<int> cursor;
  final PlaybackScheduler player;
  final double speed;
  final String voiceLabel;
  final String? sleepNote;
  final VoidCallback onPlay;
  final VoidCallback onPrevSentence;
  final VoidCallback onNextSentence;
  final VoidCallback onPrevChapter;
  final VoidCallback onNextChapter;

  /// Chapters follow the last one here (a web novel's, still on the site).
  final bool moreAfter;

  /// As [ReaderScreen.progressOf]. When set, this layout is only part of
  /// the work, so the time shown is what is left of the chapter.
  final double Function(int u)? progressOf;
  final ValueChanged<int> onSeekInChapter;
  final VoidCallback onSpeed;
  final VoidCallback onVoice;

  /// Open Now Playing: swipe the bar up, or tap its handle.
  final VoidCallback onExpand;

  /// A phone on its side: one floating row over the text (see [_dock]).
  final bool dock;
  final ValueListenable<bool>? expanded;
  final VoidCallback? onToggle;

  /// The book and its shown cover, for the dock.
  final String title;
  final String? cover;
  final VoidCallback? onSleep;
  final VoidCallback? onSave;

  @override
  Widget build(BuildContext context) {
    final show = expanded;
    if (show == null) return _expanded(context);
    return ValueListenableBuilder<bool>(
      valueListenable: show,
      builder: (context, open, _) => AnimatedSize(
        duration: Motion.of(context, Motion.standard),
        curve: Motion.out,
        alignment: Alignment.bottomCenter,
        child: open ? _expanded(context) : _compact(context),
      ),
    );
  }

  Widget _expanded(BuildContext context) => GestureDetector(
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) < -250) onExpand();
        },
        child: dock ? _dock(context) : _bar(context),
      );

  Widget _compact(BuildContext context) {
    final onDark = Skin.onDark(context);
    return Center(
      heightFactor: 1,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        margin: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.s),
        padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.xs),
        decoration: Skin.panel(context, BoxDecoration(
          color: Skin.darkOn(context),
          borderRadius: BorderRadius.circular(Radii.card + 4),
          boxShadow: Skin.lift(context),
        ), lit: true),
        child: Row(
          children: [
            PlayButton(player: player, voice: voice, onTap: layout.isEmpty ? null : onPlay),
            Expanded(
              child: InkWell(
                onTap: onToggle,
                child: SizedBox(
                  height: 48,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: ValueListenableBuilder<int>(
                      valueListenable: cursor,
                      builder: (context, u, _) => Text(
                        '${_at(u).pct}%  ·  ${durationLabel(_at(u).minutes)} LEFT',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Skin.meta(context, color: onDark, size: 12),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Expand player',
              onPressed: onToggle,
              icon: Icon(Icons.keyboard_arrow_up_rounded, color: onDark),
            ),
          ],
        ),
      ),
    );
  }

  /// Where [u] stands: its chapter, the chapter's span, the minutes left and
  /// how far through (of the chapter when this layout is part of the work).
  ({int chapter, int first, int count, int minutes, int pct}) _at(int u) {
    if (layout.isEmpty) return (chapter: 0, first: 0, count: 1, minutes: 0, pct: 0);
    final chapter = layout.chapterOfUnit(u);
    final (first, count) = layout.chapterRange(chapter);
    final end = first + count;
    final upTo = progressOf != null && end < layout.units.length ? layout.wordsBefore[end] : layout.totalWords;
    final wordsLeft = upTo - layout.wordsBefore[u];
    return (
      chapter: chapter,
      first: first,
      count: count,
      minutes: (wordsLeft / (165 * speed)).round(),
      pct: ((progressOf?.call(u) ?? progressFraction(layout.units, u)) * 100).round(),
    );
  }

  /// The handle's drawing: says the bar swipes up to Now Playing. What a tap
  /// on it reaches is [_opener]'s (the bar's) or the dock's own strip.
  Widget _handle(BuildContext context, {double above = 0, double below = 6}) => IgnorePointer(
        child: Padding(
          padding: EdgeInsets.only(top: above, bottom: below),
          child: Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Skin.onDark(context).withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      );

  /// [child] (the handle and the row under it) over what opens Now Playing
  /// on a tap: the whole of it, more than a finger's 48 dp tall, though the
  /// handle is drawn 4 dp thin. What can be tapped in it (the chips) is
  /// still its own; the rest of it is passed through to here.
  Widget _opener(Widget child) => Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              container: true,
              button: true,
              label: 'Open Now Playing',
              child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: onExpand),
            ),
          ),
          child,
        ],
      );

  /// Landscape: everything the portrait bar has, and sleep and save, as one
  /// floating row in the book's colour, so the text keeps the screen's height
  /// (the bar as a column beside it left half the column empty).
  Widget _dock(BuildContext context) {
    final onDark = Skin.onDark(context);
    return Container(
      constraints: const BoxConstraints(maxWidth: 980),
      margin: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.s),
      // The top's room is the handle's (see below).
      padding: const EdgeInsets.fromLTRB(Gap.s, 0, Gap.s, Gap.xs),
      decoration: Skin.panel(
        context,
        BoxDecoration(
          // In the book's colour by night; by day the light bar as it is.
          color: Skin.isDark(context) ? Color.lerp(Skin.darkOn(context), Skin.accentOf(context), 0.16) : Skin.darkOn(context),
          borderRadius: BorderRadius.circular(Radii.card + 4),
          boxShadow: Skin.lift(context),
        ),
        lit: true,
      ),
      child: ValueListenableBuilder<int>(
        valueListenable: cursor,
        builder: (context, u, _) {
          final empty = layout.isEmpty;
          final at = _at(u);
          final inChapter = (u - at.first).clamp(0, at.count - 1);
          final partial = progressOf != null;
          final left = partial ? '${durationLabel(at.minutes)} left in chapter' : '${durationLabel(at.minutes)} left';
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // The whole strip above the row opens Now Playing, not only
              // the thin handle drawn in it. A screen reader is offered the
              // cover instead, the dock's own 48 dp way in.
              ExcludeSemantics(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onExpand,
                  child: _handle(context, above: Gap.s, below: 2),
                ),
              ),
              // Three parts: the book at the left and the options at the
              // right share what is left equally, so the controls sit in the
              // very middle of the bar.
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        // The cover and the gap beside it: 52 dp across for
                        // a finger, though the cover is drawn 40 wide.
                        Semantics(
                          container: true,
                          button: true,
                          label: 'Open Now Playing',
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: onExpand,
                            child: Padding(
                              padding: const EdgeInsets.only(right: Gap.m),
                              // It flies up into Now Playing's large cover.
                              child: PlayerCoverHero(
                                cover: cover,
                                radius: 6,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: SizedBox(
                                    width: 40,
                                    height: 58,
                                    child: cover == null
                                        ? ColoredBox(
                                            color: Skin.accentOf(context).withValues(alpha: 0.35),
                                            child: Icon(Icons.menu_book_rounded, size: 18, color: onDark),
                                          )
                                        : Image.file(File(cover!), fit: BoxFit.cover, cacheWidth: 120, gaplessPlayback: true),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // A new chapter's name rises into place, as in the top bar.
                              AnimatedSwitcher(
                                duration: Motion.of(context, Motion.standard),
                                transitionBuilder: fadeRise,
                                layoutBuilder: (current, previous) => Stack(
                                  alignment: Alignment.centerLeft,
                                  children: [...previous, if (current != null) current],
                                ),
                                child: Text(
                                  empty ? title : layout.chapterTitle(at.chapter),
                                  key: ValueKey(empty ? -1 : at.chapter),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Skin.ui(size: 13.5, weight: FontWeight.w600, color: onDark),
                                ),
                              ),
                              // Its figures roll as they change.
                              RollingText(
                                [if (sleepNote == null) '${at.pct}%', left.toUpperCase(), if (sleepNote != null) sleepNote!]
                                    .join('  ·  '),
                                style: Skin.meta(context, color: onDark.withValues(alpha: 0.62), size: 10),
                              ),
                              // Its taps reach up over the lines above it,
                              // which are no target: a finger's 48 dp.
                              ChapterScrubber(
                                value: at.count <= 1 ? 0 : inChapter / (at.count - 1),
                                onSeek: at.count <= 1 ? null : (f) => onSeekInChapter(at.first + (f * (at.count - 1)).round()),
                                above: 22,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: Gap.l),
                      ],
                    ),
                  ),
                  _icon(context, Icons.skip_previous_rounded, 'Previous chapter', at.chapter > 0 ? onPrevChapter : null),
                  _icon(context, Icons.fast_rewind_rounded, 'Previous sentence', u > 0 ? onPrevSentence : null),
                  PlayButton(player: player, voice: voice, onTap: empty ? null : onPlay),
                  _icon(context, Icons.fast_forward_rounded, 'Next sentence',
                      u < layout.units.length - 1 ? onNextSentence : null),
                  _icon(context, Icons.skip_next_rounded, 'Next chapter',
                      at.chapter < layout.chapters.length - 1 || moreAfter ? onNextChapter : null),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: Gap.l),
                      // On a narrower phone, sleep and save (both in Now
                      // Playing too) step aside before the row overflows
                      // (each takes 48 dp, as the voice keeps its room).
                      // The chips are drawn 33 dp tall in a row 48 tall, a
                      // tap anywhere up it theirs.
                      child: LayoutBuilder(
                        builder: (context, box) => ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
                          child: TapBand(
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [
                                _chip(context, '${trimSpeed(speed)}×', Icons.speed_rounded, onSpeed, tooltip: 'Speed'),
                                if (onSleep != null && box.maxWidth >= 208)
                                  _small(context, sleepNote == null ? Icons.bedtime_outlined : Icons.bedtime_rounded,
                                      'Sleep timer', onSleep!, lit: sleepNote != null),
                                if (onSave != null && box.maxWidth >= 266)
                                  _small(context, Icons.bookmark_add_outlined, 'Save this line', onSave!),
                                Flexible(
                                  child: _chip(context, voiceLabel, Icons.record_voice_over_rounded, onVoice, tooltip: 'Voice'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  /// Sleep and save on the dock: the icon drawn small, the target a
  /// finger's 48 dp (a compact button was 40).
  Widget _small(BuildContext context, IconData icon, String tip, VoidCallback onTap, {bool lit = false}) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        iconSize: 21,
        color: lit ? Skin.accentInkOf(context) : Skin.onDark(context),
        icon: Icon(icon),
      );

  Widget _bar(BuildContext context) {
    final onDark = Skin.onDark(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.m),
      // The top's room is the handle's: part of what a tap opens Now
      // Playing from (see _opener).
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      // In a scene theme, a piece of its stone, wood or hull of its own.
      decoration: Skin.panel(
        context,
        BoxDecoration(
          color: Skin.darkOn(context),
          borderRadius: BorderRadius.circular(Radii.card + 4),
          boxShadow: Skin.lift(context),
        ),
        lit: true,
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge([cursor, looking, viewChapter, note]),
        builder: (context, _) {
          final u = cursor.value;
          final empty = layout.isEmpty;
          final (:chapter, :first, :count, :minutes, :pct) = _at(u);
          final away = elsewhere ||
              (looking?.value == true && viewChapter != null && viewChapter!.value != chapter && !empty);
          final inChapter = (u - first).clamp(0, count - 1);
          final partial = progressOf != null;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _opener(
                Column(
                  children: [
                    _handle(context, above: Gap.m),
                    // The chips are drawn 33 dp tall: a tap in the strip over
                    // them is theirs too, a finger's 48, and the rest of the
                    // strip (the handle between them, and its top) still
                    // opens Now Playing.
                    TapBand(
                      above: 15,
                      child: Row(
                        children: [
                          _chip(context, '${trimSpeed(speed)}×', Icons.speed_rounded, onSpeed,
                              tooltip: 'Speed'),
                          Expanded(
                            // A tap here is the handle's.
                            child: IgnorePointer(
                              // A chapter heard to its end is closed here for a
                              // moment; otherwise the time left, its figures
                              // rolling as they change.
                              child: AnimatedSwitcher(
                                duration: Motion.of(context, Motion.standard),
                                transitionBuilder: fadeRise,
                                child: note?.value != null
                                    ? Text(
                                        note!.value!,
                                        key: const ValueKey('note'),
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Skin.meta(context, color: Skin.accentInkOf(context), size: 10.5),
                                      )
                                    : RollingText(
                                key: const ValueKey('left'),
                                // With a sleep timer there is no room for all three.
                                [
                                  if (away) 'READING ${layout.chapterTitle(chapter).toUpperCase()}'
                                  else if (sleepNote == null) '$pct%',
                                  partial ? '${durationLabel(minutes)} LEFT IN CHAPTER' : '${durationLabel(minutes)} LEFT',
                                  if (sleepNote != null) sleepNote!,
                                ].join('  ·  '),
                                textAlign: TextAlign.center,
                                style: Skin.meta(context, color: onDark.withValues(alpha: 0.62), size: 10.5),
                              ),
                              ),
                            ),
                          ),
                          _chip(context, voiceLabel, Icons.record_voice_over_rounded, onVoice,
                              tooltip: 'Voice'),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              // Between the chips and the buttons' own 48 dp there is room
              // for 39: the gap over it and the strip over the buttons.
              ChapterScrubber(
                value: count <= 1 ? 0 : inChapter / (count - 1),
                onSeek: count <= 1 ? null : (f) => onSeekInChapter(first + (f * (count - 1)).round()),
                above: 6,
                below: 7,
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _icon(context, Icons.skip_previous_rounded, 'Previous chapter',
                      chapter > 0 ? onPrevChapter : null),
                  _icon(context, Icons.fast_rewind_rounded, 'Previous sentence',
                      u > 0 ? onPrevSentence : null),
                  PlayButton(player: player, voice: voice, onTap: empty ? null : onPlay),
                  _icon(context, Icons.fast_forward_rounded, 'Next sentence',
                      u < layout.units.length - 1 ? onNextSentence : null),
                  _icon(context, Icons.skip_next_rounded, 'Next chapter',
                      chapter < layout.chapters.length - 1 || moreAfter ? onNextChapter : null),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _icon(BuildContext context, IconData icon, String tip, VoidCallback? onTap) {
    final onDark = Skin.onDark(context);
    return IconButton(
      tooltip: tip,
      onPressed: onTap,
      iconSize: 26,
      color: onDark,
      disabledColor: onDark.withValues(alpha: 0.25),
      icon: Skin.icon(context, icon),
    );
  }

  Widget _chip(BuildContext context, String label, IconData icon, VoidCallback onTap,
      {required String tooltip}) {
    final onDark = Skin.onDark(context);
    // Changed from a sheet (the speed, the voice), it glows in the accent
    // for a moment, where the eye is not.
    return ChangeGlow(
      // "Voice…" while the voices load: its coming is no change to show.
      value: label.endsWith('…') ? null : label,
      child: Tooltip(
      message: tooltip,
      child: Capsule(
        onTap: onTap,
        border: false,
        color: Skin.veilOnDark(context),
        padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: 7),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 130),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: Skin.accentInkOf(context)),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Skin.ui(size: 13, weight: FontWeight.w600, color: onDark),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    );
  }
}
