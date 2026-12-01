import 'dart:async';

import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'browser_check.dart';
import 'chapter_finder.dart';
import 'library_store.dart';
import 'listening_session.dart';
import 'read_marks.dart';
import 'reader_screen.dart';
import 'reading_rules.dart';
import 'sources/plugin_host.dart';
import 'sources/source_engine.dart';
import 'theme.dart';
import 'ui.dart';

/// How many chapters are fetched ahead of the one being read.
const _ahead = 3;

/// Fetch chapters [from] .. [from + count - 1] of web novel [id] that are not
/// on the phone yet. [onProgress] hears each one as it starts; [stop], asked
/// before each, ends the run early.
Future<void> fetchChapters(
  LibraryStore store,
  String id,
  int from, {
  int count = _ahead,
  void Function(int chapter)? onProgress,
  bool Function()? stop,
}) async {
  final info = await store.webNovel(id);
  if (info == null) return;
  final plugin = await SourceEngine.instance.store.installedById(info.plugin.id);
  for (var i = from; i < from + count && i < info.chapters.length; i++) {
    if (i < 0 || store.hasChapter(id, i)) continue;
    if (stop?.call() ?? false) return;
    if (plugin == null) {
      throw MissingSourceException(info.plugin.id, info.plugin.name);
    }
    onProgress?.call(i);
    final c = info.chapters[i];
    final html = await SourceEngine.instance.chapter(plugin, c.path);
    // By its address: the list may have been re-filed while it came.
    await store.saveChapterAt(id, c.path, html, language: languageCodeOf(info.plugin.lang));
  }
}

/// [now], a window of web novel [id]'s chapters (see webWindow), with the
/// chapters after it joined on: those on the phone one after another from
/// its end, fetched first if they are not, a window's worth at most. It
/// begins with [now]'s sentences, the same and in the same places, so a
/// reading of [now] goes on into it with every place kept. Null when there
/// are none to join, [stop] says so, or [now]'s chapters no longer read the
/// same (a skip rule since).
Future<ReadingLayout?> joinNextChapters(LibraryStore store, String id, ReadingLayout now, {bool Function()? stop}) async {
  if (now.isEmpty) return null;
  final last = now.units.last.sectionIndex;
  try {
    await fetchChapters(store, id, last + 1, stop: stop);
  } on Object {
    // Offline: what is on the phone.
  }
  final info = await store.webNovel(id);
  if (info == null || (stop?.call() ?? false)) return null;
  final more = webWindow(last + 1, info.chapters.length, store.downloadedChapters(id).contains, before: 0);
  if (more.isEmpty) return null;
  final longer = await store.loadLayout(id, chapters: {...now.chapters, ...more});
  return longer.units.length > now.units.length && continuesLayout(longer, now) ? longer : null;
}

/// Ask the source for web novel [id]'s chapter list again. If it grew, the
/// chapter after [current] (which may have moved in the new list); else null.
/// A list that looks wrong is not stored (see LibraryStore.offerWebChapters):
/// [onRefused] hears why.
Future<int?> refreshWebChapters(
  LibraryStore store,
  String id,
  int current, {
  void Function(String why)? onRefused,
}) async {
  try {
    final info = await store.webNovel(id);
    if (info == null) return null;
    final plugin = await SourceEngine.instance.store.installedById(info.plugin.id);
    if (plugin == null) return null;
    final fresh = await SourceEngine.instance.novel(plugin, info.novel.path);
    final verdict = await store.offerWebChapters(id, fresh.chapters, complete: fresh.complete);
    if (!verdict.taken) {
      if (verdict.refused && verdict.why != null) onRefused?.call(verdict.why!);
      return null;
    }
    final path = info.chapters.elementAtOrNull(current)?.path;
    final now = fresh.chapters.indexWhere((c) => c.path == path);
    final after = (now < 0 ? current : now) + 1;
    return after < fresh.chapters.length ? after : null;
  } on Object {
    return null;
  }
}

/// Reads a web novel: fetches the chapters it needs before showing them,
/// keeps a few ahead while you read or listen, and carries on into the next
/// chapters when it reaches the end of what has been fetched.
///
/// Read aloud, that carrying on is the background reading's (see
/// BackgroundReading.readOn): it needs no frame, so it goes on with the
/// screen off, and this page follows it to the chapter it reads.
class WebNovelReader extends StatefulWidget {
  const WebNovelReader({
    super.key,
    required this.store,
    required this.entry,
    this.startChapter,
    this.at,
    this.autoplay = false,
  });

  final LibraryStore store;
  final LibraryEntry entry;

  /// Open at this chapter instead of the saved place.
  final int? startChapter;

  /// Open at this sentence (a passage found in the text) instead.
  final ReadingCursor? at;
  final bool autoplay;

  @override
  State<WebNovelReader> createState() => _WebNovelReaderState();
}

class _WebNovelReaderState extends State<WebNovelReader> {
  LibraryStore get _store => widget.store;
  String get _id => widget.entry.id;

  /// The chapters the page shows: its own window of them, which grows as
  /// the reading (or the eyes) nears its end (see [_extend]). A new one for
  /// each page; the one before goes once its page has.
  ValueNotifier<ReadingLayout>? _window;
  ReadingLayout? get _layout => _window?.value;

  ReadingCursor _cursor = ReadingCursor.zero;
  bool _autoplay = false;
  int _generation = 0;
  int _total = 0;
  String? _status;
  Object? _error;
  bool _prefetching = false;

  /// The chapter (section) to show on opening when the reader looked ahead
  /// past the fetched chapters; null opens at the place being read.
  int? _view;

  /// Something picked to look at (a chapter, a passage): the page opens
  /// showing it, and the place and the voice stay where they are (see
  /// ReaderScreen.lookAt).
  ReadingCursor? _look;

  /// The sites' line rules the chapters were made with (a book's own rule
  /// leaves the page as it is: see SkipRule).
  late String _skip = _siteRules();

  static String _siteRules() => [for (final r in ReadingRules.instance.siteSkip) r.key].join('|');

  @override
  void initState() {
    super.initState();
    ReadingRules.instance.changes.addListener(_onRules);
    // Read aloud in the background: the page opens on the chapters the voice
    // reads, and so takes the voice back with no break (on a window of its
    // own, the voice was started again from its place).
    // A chapter picked while it reads (or waits paused), one of those
    // chapters: the page shows it and the voice reads on where it is (Back
    // to reading returns to it). Picked further away, the page is made for
    // it, the voice left as it is (see ReaderController.placeAway).
    final bg = BackgroundReading.current.value;
    final pick = widget.at?.sectionIndex ?? widget.startChapter;
    if (bg != null &&
        bg.bookId == _id &&
        bg.rolling == null &&
        !bg.layout.isEmpty &&
        (pick == null || bg.layout.chapters.contains(pick))) {
      final layout = bg.layout;
      _show(layout);
      _cursor = cursorOf(layout.units[bg.unit.clamp(0, layout.units.length - 1)]);
      if (pick != null) {
        final first = layout.units.indexWhere((u) => u.sectionIndex == pick);
        _look = widget.at ?? cursorOf(layout.units[first]);
        _autoplay = widget.autoplay;
      }
      // Every chapter the novel lists has its section.
      _total = layout.book.sections.length;
      _extendNear(_cursor.sectionIndex);
      return;
    }
    unawaited(_open(widget.at?.sectionIndex ?? widget.startChapter, autoplay: widget.autoplay, at: widget.at, pick: true));
  }

  @override
  void dispose() {
    ReadingRules.instance.changes.removeListener(_onRules);
    _following?.layouts.removeListener(_onFollowed);
    _window?.dispose();
    super.dispose();
  }

  /// [layout] shown as a new page, in a window of its own.
  void _show(ReadingLayout layout) {
    final old = _window;
    _window = ValueNotifier(layout);
    // Kept until the page shown with it has gone: it saves its place,
    // measured by its own chapters, as it goes.
    if (old != null) WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  /// The chapters after the page's window being joined to it (see
  /// [_extend]), and where they were last looked for: the window's last
  /// chapter, and the chapter being read then.
  Future<void>? _extending;
  (int, int)? _extendTried;

  /// The reading (or the eyes, looking ahead) is in the last two chapters
  /// of the page's window: the chapters after it are joined on, with a
  /// chapter to spare, as the reading in the background joins them.
  void _extendNear(int section) {
    final window = _window;
    if (window == null || _extending != null || _following != null) return;
    final now = window.value;
    final at = now.chapters.indexOf(section);
    if (at < 0 || at < now.chapters.length - 2) return;
    // Once a chapter, not at every sentence (offline, each would try the site).
    final tried = (now.chapters.last, section);
    if (tried == _extendTried) return;
    _extendTried = tried;
    _extending = _extend(window).whenComplete(() => _extending = null);
  }

  /// Join the chapters after the page's window to it, fetched first if
  /// they are not on the phone. The page reads and shows on into them as it
  /// is: the voice the same and unbroken, the page not built again. Its end
  /// (the voice handed on, a new window opened) comes only where they could
  /// not be had: offline, or past what the site lists.
  Future<void> _extend(ValueNotifier<ReadingLayout> window) async {
    final now = window.value;
    try {
      final longer = await joinNextChapters(_store, _id, now, stop: () => !mounted);
      if (longer == null || !mounted || !identical(window, _window) || !identical(window.value, now)) return;
      window.value = longer;
      setState(() {});
    } on Object catch (e) {
      debugPrint('TomeVoice: the next chapters could not be joined on: $e');
    }
  }

  /// The reading this page's voice was handed to at the end of its
  /// chapters, while it carries on into more of them.
  BackgroundReading? _following;

  /// Show the chapters [bg] reads aloud, and keep up as it reads on into
  /// more: the page built for them takes its voice back (with the screen off
  /// that page waits for the screen; the voice does not).
  void _follow(BackgroundReading bg) {
    _following?.layouts.removeListener(_onFollowed);
    _following = bg;
    bg.layouts.addListener(_onFollowed);
    _onFollowed();
  }

  void _onFollowed() {
    final bg = _following;
    if (bg == null || !mounted) return;
    if (!identical(BackgroundReading.current.value, bg)) {
      // Taken back by the page, or stopped: nothing more to follow.
      bg.layouts.removeListener(_onFollowed);
      _following = null;
      return;
    }
    // Still moving into those chapters: the page for them is built once it
    // reads there, so the page can take the voice back.
    final rolling = bg.rolling;
    if (rolling != null) {
      unawaited(rolling.whenComplete(_onFollowed));
      return;
    }
    final layout = bg.layout;
    if (identical(layout, _layout) || layout.isEmpty) return;
    setState(() {
      _show(layout);
      _cursor = cursorOf(layout.units[bg.unit.clamp(0, layout.units.length - 1)]);
      _look = null;
      _autoplay = false;
      _view = null;
      _generation++;
      _status = null;
      _error = null;
    });
    _extendNear(_cursor.sectionIndex);
    unawaited(_store.webNovel(_id).then((info) {
      if (info != null && mounted) setState(() => _total = info.chapters.length);
    }));
  }

  /// A site's line rule was added or removed: rebuild the chapters at the
  /// place, so the change shows at once. The reader saves its place first
  /// (while reading aloud it saves only every half minute, so the page
  /// opened a little way back), and a voice that was reading reads on.
  void _onRules() {
    final skip = _siteRules();
    if (skip == _skip) return;
    _skip = skip;
    Future<void>.delayed(const Duration(milliseconds: 1700), () async {
      if (!mounted) return;
      final playing = await _link.keepPlace();
      if (mounted) unawaited(_open(null, autoplay: playing));
    });
  }

  /// The reader open on this page, for [_onRules].
  final _link = ReaderLink();

  /// Make sure chapter [start] (or the saved place) and a few after it are
  /// here, then (re)build the book and show it there.
  /// With [keepPlace], [start] is only shown: the place being read stays.
  /// [at], a sentence in [start], opens there rather than at its start.
  /// With [pick], [start] (or [at]) was picked to look at: the place stays
  /// (see [_look]); without, the reading goes there (Next chapter at the
  /// end of what is here).
  Future<void> _open(int? start, {required bool autoplay, bool keepPlace = false, ReadingCursor? at, bool pick = false}) async {
    setState(() => _error = null);
    // The page being read stays until the next is ready: chapters already
    // on the phone open in a moment, and a wait screen flashed between.
    // Only a slow open (one fetched from the site) says what it is doing.
    final slow = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() => _status ??= 'Opening…');
    });
    try {
      final info = await _store.settleWebChapters(_id);
      _total = info?.chapters.length ?? 0;
      var cursor = await _store.cursorFor(_id);
      final from = start ?? cursor.sectionIndex;
      // Only the chapter to show is waited for; those after it are fetched
      // once it shows (see [_fetchAhead]), and one of them failing never
      // keeps it from showing.
      if (!_store.hasChapter(_id, from)) {
        if (mounted) setState(() => _status = 'Fetching chapter ${from + 1}…');
        await fetchChapters(_store, _id, from, count: 1);
      }
      // A window of chapters round the place, not every one on the phone
      // (see LibraryStore.webWindow): its end opens the next.
      final layout = await _store.loadLayout(_id, around: at?.sectionIndex ?? from);
      ReadingCursor? look;
      if (at != null) {
        look = at;
      } else if (start != null && !keepPlace && !layout.isEmpty) {
        final unit = layout.units.indexWhere((u) => u.sectionIndex == start);
        if (unit >= 0) look = cursorOf(layout.units[unit]);
      }
      if (!pick && look != null) {
        cursor = look;
        look = null;
      }
      if (!mounted) return;
      setState(() {
        _show(layout);
        _cursor = cursor;
        _look = look;
        _autoplay = autoplay;
        _view = keepPlace ? start : null;
        _generation++;
        _status = null;
      });
      _extendNear(_view ?? look?.sectionIndex ?? cursor.sectionIndex);
      _fetchAhead(_view ?? look?.sectionIndex ?? cursor.sectionIndex);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _status = null;
        });
      }
    } finally {
      slow.cancel();
    }
  }

  /// The highest chapter number with text, in a row from [from], looking at
  /// most two ahead: all the fetching ahead needs to know. From the store's
  /// set of chapters on the phone, not a file check each: with thousands
  /// downloaded, walking to the end on every page turn was a hitch.
  int _lastLoaded(int from) {
    final here = _store.downloadedChapters(_id);
    var c = from;
    while (c + 1 < _total && c - from < 2 && here.contains(c + 1)) {
      c++;
    }
    return c;
  }

  /// Reading moved to [chapter]: fetch ahead quietly, so the next chapters
  /// are ready before they are needed. A chapter marked unread is being
  /// read again, so its mark goes (see ReadMarks).
  void _onChapter(int chapter) {
    unawaited(ReadMarkStore.instance.reached(_store, _id, chapter).catchError((Object _) {}));
    _extendNear(chapter);
    _fetchAhead(chapter);
  }

  /// The chapters after [chapter] fetched quietly, a couple ahead, unless
  /// they are here or being joined on (which fetches them too).
  void _fetchAhead(int chapter) {
    if (_prefetching || _extending != null) return;
    final last = _lastLoaded(chapter);
    if (last - chapter >= 1 || last + 1 >= _total) return;
    _prefetching = true;
    unawaited(fetchChapters(_store, _id, last + 1).catchError((Object _) {}).whenComplete(() => _prefetching = false));
  }

  /// The end of the fetched chapters: get the next ones and carry on.
  Future<void> _onEnd({required bool playing, bool browse = false}) async {
    final layout = _layout;
    if (layout == null || layout.isEmpty) return;
    // Read aloud past them: the page handed its voice on (ReaderScreen's
    // _readOn), which fetches and reads on without waiting for a frame.
    // This page shows where it reads once it does.
    final bg = BackgroundReading.current.value;
    if (playing && bg != null && bg.bookId == _id) {
      final carried = await (bg.rolling ?? Future<bool?>.value(true));
      if (!mounted) return;
      if (carried == true) {
        _follow(bg);
      } else if (carried == false) {
        final failed = bg.failedWith;
        showSnack(
          context,
          failed == null
              ? 'That is the latest chapter so far. New ones appear when the site adds them.'
              : 'The next chapter could not be fetched, so reading stopped here. Play tries again.',
          long: failed != null,
        );
      }
      return;
    }
    final current = layout.units.last.sectionIndex;
    var next = current + 1;
    if (next >= _total) {
      final (after, refused) = await _refreshChapters(current);
      if (after == null) {
        if (mounted) {
          showSnack(context, refused ?? 'That is the latest chapter so far. New ones appear when the site adds them.',
              long: refused != null);
        }
        return;
      }
      next = after;
    }
    // Not on the phone, and the site cannot give it now (offline): on to
    // the next chapter that is on the phone, as reading did before it was
    // opened a window at a time, rather than stopping there.
    if (!_store.hasChapter(_id, next)) {
      try {
        await fetchChapters(_store, _id, next, count: 1);
      } on Object catch (e) {
        final later = [for (final c in _store.downloadedChapters(_id)) if (c > next) c];
        if (later.isEmpty) {
          if (mounted) setState(() => _error = e);
          return;
        }
        final to = later.reduce((a, b) => a < b ? a : b);
        if (mounted) {
          showSnack(context, 'Chapter ${next + 1} could not be fetched, so on to chapter ${to + 1}, which is on the phone.');
        }
        next = to;
      }
    }
    await _open(next, autoplay: playing, keepPlace: browse);
  }

  /// Ask the source for the chapter list again. If it grew, the chapter
  /// after [current] (which may have moved in the new list); else null, and
  /// why the site's list was not taken, if it was not.
  Future<(int?, String?)> _refreshChapters(int current) async {
    if (mounted) showSnack(context, 'Checking for new chapters…');
    String? refused;
    final after = await refreshWebChapters(_store, _id, current, onRefused: (why) => refused = why);
    _total = (await _store.webNovel(_id))?.chapters.length ?? _total;
    return (after, refused);
  }

  /// Every chapter the site lists, not only those on the phone: the one
  /// picked is fetched if need be and read from its start (aloud, if
  /// [playing]).
  Future<void> _contents(BuildContext readerContext, {required int section, required bool playing}) async {
    final info = await _store.webNovel(_id);
    if (info == null || !readerContext.mounted) return;
    final picked = await showChapterFinder(
      readerContext,
      titles: [for (final c in info.chapters) c.name],
      onPhone: _store.downloadedChapters(_id),
      current: section,
    );
    // Looked at, as a chapter picked from the novel's list: the voice reads
    // on where it is.
    if (picked != null && mounted) await _open(picked, autoplay: false, pick: true);
  }

  /// Back to the place from a chapter looked at: the page made again where
  /// the voice is (reading on, with [play]), taking it back; with no voice
  /// in the background, the novel opened at its saved place.
  Future<void> _toThePlace({required bool play}) async {
    final bg = BackgroundReading.current.value;
    if (bg != null && bg.bookId == _id) {
      if (play && !bg.playing) await bg.resume();
      final rolling = bg.rolling;
      if (rolling != null) await rolling;
      if (!mounted || !identical(BackgroundReading.current.value, bg) || bg.layout.isEmpty) return;
      final layout = bg.layout;
      setState(() {
        _show(layout);
        _cursor = cursorOf(layout.units[bg.unit.clamp(0, layout.units.length - 1)]);
        _look = null;
        _view = null;
        _autoplay = false;
        _generation++;
        _status = null;
        _error = null;
      });
      _extendNear(_cursor.sectionIndex);
      return;
    }
    await _open(null, autoplay: play);
  }

  /// How far through the whole novel sentence [u] of [l] is.
  double _progress(ReadingLayout l, int u) {
    if (l.isEmpty || _total == 0) return 0;
    final chapter = l.units[u].sectionIndex;
    final (first, count) = l.chapterRange(l.chapterOfUnit(u));
    final within = count <= 1 ? 0.0 : (u - first) / count;
    return ((chapter + within) / _total).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final layout = _layout;
    final reading = layout != null && _status == null && _error == null;
    // Each reader (or the wait for one) fades in over the same ground. The
    // old one goes at once: kept for a cross-fade, its player stopping would
    // silence the new one, already reading.
    // Plain under the reader, a scene theme's too: no art behind the words.
    return DecoratedBox(
      decoration: BoxDecoration(gradient: Skin.ground(context)),
      child: FadeIn(key: ValueKey(reading ? _generation : -1), child: reading ? _reader(layout) : _wait(context)),
    );
  }

  Widget _reader(ReadingLayout layout) {
    // The page's own chapters, as they grow: what it numbers and measures
    // by. Measured by the reader's current window, a page going (its place
    // saved as it goes) was measured by the next page's chapters.
    final window = _window!;
    return ReaderScreen(
      key: ValueKey(_generation),
      layout: layout,
      layouts: window,
      store: _store,
      initialCursor: _cursor,
      lookAt: _look,
      toThePlace: _toThePlace,
      autoplay: _autoplay,
      bookDir: _store.bookDir(_id),
      onReachedEnd: _onEnd,
      onChapterChanged: _onChapter,
      progressOf: (u) => _progress(window.value, u),
      positionOf: (u) => '${window.value.units[u].sectionIndex + 1}/$_total',
      chapterNumberOf: (c) => window.value.chapters[c] + 1,
      viewSection: _view,
      openContents: _contents,
      link: _link,
      endLabel: layout.isEmpty || layout.units.last.sectionIndex + 1 >= _total ? 'Check for new chapters' : 'Next chapter',
    );
  }

  Widget _wait(BuildContext context) => Scaffold(
        body: DecoratedBox(
          decoration: Skin.groundDecoration(context),
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenTopBar(title: widget.entry.title, onBack: () => Navigator.of(context).maybePop()),
                Expanded(
                  child: Center(
                    child: _error != null
                        ? SourceProblem(
                            error: _error!,
                            title: 'Could not open this chapter',
                            pluginId: widget.entry.plugin,
                            onRetry: () => _open(widget.at?.sectionIndex ?? widget.startChapter, autoplay: widget.autoplay, at: widget.at, pick: true),
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const CircularProgressIndicator(),
                              const SizedBox(height: Gap.l),
                              Text(_status ?? '', style: Skin.label(context, size: 15)),
                            ],
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
