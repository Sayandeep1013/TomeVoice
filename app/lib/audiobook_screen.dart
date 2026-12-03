import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'audiobook.dart'
    show AudioFilesAway, AudiobookFiles, audioFilesAwayText, importAudiobookFolder, importAudiobooksAmong;
import 'audiobook_player.dart';
import 'book_actions.dart' show changeCover, moveBook, removeBook, renameBook;
import 'folders.dart' show Folders;
import 'library_store.dart';
import 'listen_sheet.dart' show SleepChoice, speedPresets, trimSpeed;
import 'now_playing.dart' show NowPlayingBackdrop, NowPlayingDrawnCover, nowPlayingInk, nowPlayingLight;
import 'organise_sheets.dart' show editTagsAndSeries;
import 'player_controls.dart' show ChapterScrubber, PlayButton;
import 'prefs.dart';
import 'scene.dart';
import 'scheduler.dart' show PlayState;
import 'speech_service.dart' show SpeechService;
import 'theme.dart';
import 'ui.dart';

/// "1:02:03", or "2:03" under an hour.
String audioClock(int ms) {
  final s = (ms < 0 ? 0 : ms) ~/ 1000;
  final h = s ~/ 3600, m = (s ~/ 60) % 60, sec = s % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

/// An audiobook's own page: its player, in Now Playing's look (the cover
/// over a blur of itself, the chapter's bar, the controls), with no text
/// to read. Its menu has the book's own actions: its chapters, cover,
/// name, shelf, tags, and Remove.
class AudiobookScreen extends StatefulWidget {
  const AudiobookScreen({super.key, required this.store, required this.entry, this.autoplay = false});

  final LibraryStore store;
  final LibraryEntry entry;
  final bool autoplay;

  @override
  State<AudiobookScreen> createState() => _AudiobookScreenState();
}

class _AudiobookScreenState extends State<AudiobookScreen> {
  AudiobookSession? _session;
  Object? _failed;

  /// Its files being brought back in (see [_bringBack]).
  bool _bringing = false;

  @override
  void initState() {
    super.initState();
    AudiobookSession.current.addListener(_follow);
    unawaited(_open());
  }

  /// This book began to play from elsewhere (a headset's Play, the
  /// widget, the resume card) in a session of its own: the page shows that
  /// one, not the one it opened, which no longer plays.
  void _follow() {
    final now = AudiobookSession.current.value;
    final shown = _session;
    if (!mounted || now == null || shown == null || identical(now, shown) || now.id != widget.entry.id) return;
    now.attach();
    shown.release();
    setState(() => _session = now);
  }

  Future<void> _open() async {
    try {
      final s = await AudiobookSession.forBook(widget.store, widget.entry);
      if (!mounted) {
        s
          ..attach()
          ..release();
        return;
      }
      s.attach();
      setState(() => _session = s);
      if (widget.autoplay && !s.playing) await s.play();
    } on Object catch (e) {
      if (mounted) setState(() => _failed = e);
    }
  }

  @override
  void dispose() {
    AudiobookSession.current.removeListener(_follow);
    _session?.release();
    super.dispose();
  }

  Color _fg(BuildContext c) => nowPlayingInk(c);
  Color _soft(BuildContext c) => nowPlayingLight(c) ? Skin.inkSoftOn(c) : Colors.white.withValues(alpha: 0.62);
  Color _faint(BuildContext c) => nowPlayingLight(c) ? Skin.inkFaintOn(c) : Colors.white.withValues(alpha: 0.55);

  @override
  Widget build(BuildContext context) {
    final s = _session;
    final entry = s?.entry ?? widget.entry;
    return Scaffold(
      backgroundColor: nowPlayingLight(context) ? Skin.groundFoot(context) : Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          ListenableBuilder(
            listenable: widget.store.changes,
            builder: (context, _) =>
                NowPlayingBackdrop(cover: s?.entry.shownCover ?? entry.shownCover, accent: Skin.accentOf(context)),
          ),
          SafeArea(
            child: OrientationBuilder(
              builder: (context, orientation) {
                final body = s == null
                    ? _waiting(context)
                    : orientation == Orientation.landscape
                        ? Row(
                            children: [
                              Expanded(flex: 2, child: Center(child: _art(context, s))),
                              Expanded(flex: 3, child: _panel(context, s)),
                            ],
                          )
                        : Column(
                            children: [
                              Expanded(flex: 4, child: Center(child: _art(context, s))),
                              Expanded(flex: 6, child: _panel(context, s)),
                            ],
                          );
                return Column(children: [_topBar(context, s), Expanded(child: body)]);
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _topBar(BuildContext context, AudiobookSession? s) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.s, Gap.xs, Gap.s, 0),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).maybePop(),
              icon: Icon(Icons.keyboard_arrow_down_rounded, size: 32, color: _fg(context)),
            ),
            Expanded(
              child: Text('AUDIOBOOK', textAlign: TextAlign.center, style: Skin.meta(context, color: _soft(context))),
            ),
            IconButton(
              tooltip: 'More',
              onPressed: () => unawaited(_menu(s)),
              icon: Icon(Icons.more_vert_rounded, color: _fg(context)),
            ),
          ],
        ),
      );

  Widget _waiting(BuildContext context) {
    final failed = _failed;
    if (failed == null) return const SizedBox.shrink();
    // A backup restored here never brings the audio files: the same ones
    // added again are this audiobook, its place kept.
    final away = failed is AudioFilesAway;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              away ? audioFilesAwayText : "This audiobook's files are missing. Bring them in again, or remove it.",
              textAlign: TextAlign.center,
              style: Skin.ui(size: 15, weight: FontWeight.w500, color: _fg(context)),
            ),
            if (away) ...[
              const SizedBox(height: Gap.l),
              if (_bringing)
                Text('Bringing them in…', style: Skin.ui(size: 13.5, color: _soft(context)))
              else
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: Gap.s,
                  runSpacing: Gap.s,
                  children: [
                    FilledButton(
                      onPressed: () => unawaited(_bringBack(folder: false)),
                      child: const Text('Choose the files'),
                    ),
                    OutlinedButton(
                      onPressed: () => unawaited(_bringBack(folder: true)),
                      style: OutlinedButton.styleFrom(foregroundColor: _fg(context)),
                      child: const Text('Choose their folder'),
                    ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }

  /// Its audio files, not on this phone, added again: the files picked
  /// ([folder]: a folder of them), as Add does. The same files are this
  /// audiobook, which then plays on from its place; others are an
  /// audiobook of their own, said so.
  Future<void> _bringBack({required bool folder}) async {
    if (_bringing) return;
    setState(() => _bringing = true);
    final store = widget.store;
    String? said;
    var got = <String>[];
    try {
      if (folder) {
        final held = await AudiobookFiles.heldFolders();
        final picked = await const Folders().pick();
        if (picked != null) {
          final e = await importAudiobookFolder(store, picked.uri, picked.name, release: !held.contains(picked.uri));
          got = [e.id];
        }
      } else {
        final files = await const SpeechService().pickDocuments();
        final failures = <String>[];
        final r = await importAudiobooksAmong(store, files, failures);
        // Only audio is taken here; any other file picked goes.
        for (final f in r.rest) {
          await LibraryStore.dropIncoming(File(f.path));
        }
        got = [for (final e in r.added) e.id];
        if (failures.isNotEmpty) said = failures.join('\n');
      }
    } on PlatformException catch (e) {
      said = e.message ?? e.code;
    } on FormatException catch (e) {
      said = e.message;
    } on Object catch (e) {
      said = '$e';
    }
    if (!mounted) return;
    setState(() => _bringing = false);
    if (got.contains(widget.entry.id)) {
      setState(() => _failed = null);
      await _open();
      return;
    }
    if (got.isNotEmpty) {
      said ??= "Those are not this audiobook's files: they were added to your library as an audiobook of their own.";
    }
    if (said != null) showSnack(context, said, long: true);
  }

  Widget _art(BuildContext context, AudiobookSession s) => Padding(
        padding: const EdgeInsets.all(Gap.l),
        child: ValueListenableBuilder<PlayState>(
          valueListenable: s.state,
          builder: (context, state, child) => AnimatedScale(
            scale: state == PlayState.paused || state == PlayState.idle ? 0.94 : 1,
            duration: Motion.of(context, const Duration(milliseconds: 620)),
            curve: Motion.arrive,
            child: child,
          ),
          child: RepaintBoundary(
            child: AspectRatio(
              aspectRatio: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(Radii.card),
                  boxShadow: [
                    BoxShadow(
                      color: Color(nowPlayingLight(context) ? 0x40000000 : 0x99000000),
                      blurRadius: 32,
                      offset: const Offset(0, 16),
                    ),
                  ],
                ),
                child: CustomPaint(
                  foregroundPainter: switch (Skin.sceneOf(context)) {
                    final scene? => CoverFramePainter(scene, Radii.card),
                    null => null,
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(Radii.card),
                    child: ListenableBuilder(
                      listenable: widget.store.changes,
                      builder: (context, _) {
                        final cover = s.entry.shownCover;
                        return cover == null
                            ? NowPlayingDrawnCover(title: s.title)
                            : Image.file(File(cover), fit: BoxFit.cover, cacheWidth: 700, gaplessPlayback: true);
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _panel(BuildContext context, AudiobookSession s) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.l),
        child: ListenableBuilder(
          listenable:
              Listenable.merge([s.place, s.problem, s.sleepChanges, ListeningPrefs.revision, widget.store.changes]),
          builder: (context, _) {
            final p = s.place.value;
            final c = s.chapter;
            final chapter = s.book.chapters[c];
            final (start, end) = s.chapterSpan();
            final here = chapter.track == p.track;
            final into = here ? (p.ms - start).clamp(0, end > start ? end - start : 1 << 30) : 0;
            final length = end > start ? end - start : 0;
            final speed = s.speed;
            final left = length > 0 ? ((length - into) / speed).round() : 0;
            final problem = s.problem.value;
            final sleepAt = s.sleepAt;
            final sleep = s.sleep == SleepChoice.chapterEnd
                ? 'SLEEP AT CHAPTER END'
                : sleepAt != null
                    ? 'SLEEP IN ${(sleepAt.difference(DateTime.now()).inSeconds / 60).ceil()} MIN'
                    : null;
            final total = s.book.totalMs;
            // At the foot of its room; scrolled when there is too little
            // (on its side, or with large text).
            return Align(
              alignment: Alignment.bottomCenter,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(s.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Skin.title(context, size: 24, color: _fg(context))),
                    if (s.entry.authorLine.isNotEmpty)
                      Text(
                        s.entry.authorLine,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Skin.ui(size: 14, weight: FontWeight.w500, color: _soft(context)),
                      ),
                    const SizedBox(height: Gap.s),
                    AnimatedSwitcher(
                      duration: Motion.of(context, Motion.standard),
                      transitionBuilder: fadeRise,
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.centerLeft,
                        children: [...previous, if (current != null) current],
                      ),
                      child: Text(
                        [
                          chapter.title.toUpperCase(),
                          if (s.book.chapters.length > 1) '${c + 1} OF ${s.book.chapters.length}',
                        ].join('  ·  '),
                        key: ValueKey(c),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Skin.meta(context, color: _soft(context)),
                      ),
                    ),
                    const SizedBox(height: Gap.l),
                    if (problem != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: Gap.s),
                        child: Text(problem, style: Skin.ui(size: 13, weight: FontWeight.w500, color: _fg(context))),
                      ),
                    ChapterScrubber(
                      value: length <= 0 ? 0 : (into / length).clamp(0.0, 1.0),
                      onSeek:
                          length <= 0 ? null : (f) => unawaited(s.seekTo(chapter.track, start + (f * length).round())),
                      above: 8,
                      below: 14,
                    ),
                    IgnorePointer(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Row(
                          children: [
                            Text(audioClock(into), style: Skin.meta(context, size: 10.5, color: _faint(context))),
                            const Spacer(),
                            Flexible(
                              child: Text(
                                [
                                  if (length > 0) '-${audioClock(left)}',
                                  if (total > 0) '${(s.progress * 100).floor()}% OF ${audioClock(total)}',
                                  if (sleep != null) sleep,
                                ].join('  ·  '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.end,
                                style: Skin.meta(context, size: 10.5, color: _faint(context)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: Gap.s),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _icon(context, Icons.skip_previous_rounded, 'Previous chapter',
                            () => unawaited(s.previousChapter())),
                        _icon(context, Icons.replay_10_rounded, 'Back 10 seconds',
                            () => unawaited(s.skip(const Duration(seconds: -10)))),
                        PlayButton(voice: s.playingNow, onTap: () => unawaited(s.toggle())),
                        _icon(context, Icons.forward_30_rounded, 'On 30 seconds',
                            () => unawaited(s.skip(const Duration(seconds: 30)))),
                        _icon(context, Icons.skip_next_rounded, 'Next chapter',
                            c + 1 < s.book.chapters.length ? () => unawaited(s.nextChapter()) : null),
                      ],
                    ),
                    const SizedBox(height: Gap.m),
                    TapBand(
                      above: 11,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _chip(context, '${trimSpeed(speed)}×', Icons.speed_rounded, () => unawaited(_speedSheet(s))),
                          _chip(context, s.sleep == SleepChoice.off ? 'Sleep' : 'Sleep on', Icons.bedtime_outlined,
                              () => unawaited(_sleepSheet(s))),
                          _chip(context, 'Chapters', Icons.list_rounded, () => unawaited(_chapters(s))),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      );

  Widget _icon(BuildContext context, IconData icon, String tip, VoidCallback? onTap) => IconButton(
        tooltip: tip,
        onPressed: onTap,
        iconSize: 30,
        color: _fg(context),
        disabledColor: _fg(context).withValues(alpha: 0.25),
        icon: Skin.icon(context, icon),
      );

  Widget _chip(BuildContext context, String label, IconData icon, VoidCallback onTap) => Flexible(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Material(
            color: nowPlayingLight(context) ? Skin.capsuleOn(context) : Colors.white.withValues(alpha: 0.10),
            shape: nowPlayingLight(context)
                ? const StadiumBorder(side: BorderSide(color: Skin.capsuleEdge))
                : const StadiumBorder(),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: 9),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 15, color: Skin.accentInkOf(context)),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Skin.ui(size: 13, weight: FontWeight.w600, color: _fg(context)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  // ------------------------------------------------------------- sheets

  Future<T?> _sheet<T>(Widget Function(BuildContext ctx) build) => showModalBottomSheet<T>(
        context: context,
        sheetAnimationStyle: sheetMotion(context),
        useSafeArea: true,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(child: build(ctx)),
      );

  Future<void> _speedSheet(AudiobookSession s) async {
    final now = s.speed;
    final picked = await _sheet<double>((ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHeader('Speed', subtitle: 'The voice keeps its pitch'),
            for (final v in speedPresets)
              SheetAction(
                icon: (v - now).abs() < 0.001 ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                label: '${trimSpeed(v)}×',
                onTap: () => Navigator.pop(ctx, v),
              ),
            const SizedBox(height: Gap.s),
          ],
        ));
    if (picked != null) await s.setSpeed(picked);
  }

  Future<void> _sleepSheet(AudiobookSession s) async {
    final now = s.sleep;
    final picked = await _sheet<SleepChoice>((ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHeader('Sleep timer'),
            for (final (choice, label) in const [
              (SleepChoice.off, 'Off'),
              (SleepChoice.min15, 'In 15 minutes'),
              (SleepChoice.min30, 'In 30 minutes'),
              (SleepChoice.min60, 'In an hour'),
              (SleepChoice.chapterEnd, 'At the end of the chapter'),
            ])
              SheetAction(
                icon: choice == now ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                label: label,
                onTap: () => Navigator.pop(ctx, choice),
              ),
            const SizedBox(height: Gap.s),
          ],
        ));
    if (picked != null) s.setSleep(picked);
  }

  Future<void> _chapters(AudiobookSession s) async {
    final book = s.book;
    final current = s.chapter;
    final known = book.totalMs > 0;
    final picked = await _sheet<int>((ctx) => ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader('Chapters',
                  subtitle:
                      '${book.chapters.length} in ${book.tracks.length} ${book.tracks.length == 1 ? 'file' : 'files'}'),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: book.chapters.length,
                  // Open at the chapter playing.
                  controller:
                      ScrollController(initialScrollOffset: (current - 2).clamp(0, book.chapters.length) * 52.0),
                  itemExtent: 52,
                  itemBuilder: (ctx, i) {
                    final c = book.chapters[i];
                    final at = known ? book.startOf(c.track) + c.startMs : null;
                    final here = i == current;
                    return InkWell(
                      onTap: () => Navigator.pop(ctx, i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 34,
                              child:
                                  Text('${i + 1}', style: Skin.meta(ctx, color: here ? Skin.accentInkOf(ctx) : null)),
                            ),
                            Expanded(
                              child: Text(
                                c.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Skin.ui(
                                  size: 15,
                                  weight: here ? FontWeight.w700 : FontWeight.w500,
                                  color: here ? Skin.accentInkOf(ctx) : Skin.inkOn(ctx),
                                ),
                              ),
                            ),
                            if (at != null) Text(audioClock(at), style: Skin.meta(ctx)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: Gap.s),
            ],
          ),
        ));
    if (picked != null) await s.goToChapter(picked);
  }

  Future<void> _menu(AudiobookSession? s) async {
    final store = widget.store;
    final entry = (await store.list(all: true)).where((e) => e.id == widget.entry.id).firstOrNull ?? widget.entry;
    if (!mounted) return;
    final pick = await _sheet<String>((ctx) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(entry.title, subtitle: 'Audiobook'),
            if (s != null)
              SheetAction(icon: Icons.list_rounded, label: 'Chapters', onTap: () => Navigator.pop(ctx, 'chapters')),
            SheetAction(icon: Icons.image_outlined, label: 'Change cover', onTap: () => Navigator.pop(ctx, 'cover')),
            SheetAction(icon: Icons.edit_outlined, label: 'Rename', onTap: () => Navigator.pop(ctx, 'rename')),
            SheetAction(
                icon: Icons.drive_file_move_outline, label: 'Move to shelf', onTap: () => Navigator.pop(ctx, 'move')),
            SheetAction(icon: Icons.sell_outlined, label: 'Tags and series', onTap: () => Navigator.pop(ctx, 'tags')),
            SheetAction(
              icon: Icons.delete_outline_rounded,
              label: 'Remove from library',
              danger: true,
              onTap: () => Navigator.pop(ctx, 'remove'),
            ),
            const SizedBox(height: Gap.s),
          ],
        ));
    if (!mounted || pick == null) return;
    switch (pick) {
      case 'chapters':
        if (s != null) await _chapters(s);
      case 'cover':
        await changeCover(context, store, entry);
      case 'rename':
        await renameBook(context, store, entry);
      case 'move':
        await moveBook(context, store, entry);
      case 'tags':
        await editTagsAndSeries(context, store, entry);
      case 'remove':
        // Stopped once it is gone (not when the reader thinks better of
        // it), its place not saved into a folder no longer there.
        if (!await removeBook(context, store, entry)) return;
        await s?.stopRemoved();
        if (mounted) Navigator.of(context).maybePop();
    }
  }
}
