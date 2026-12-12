import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'comic_archive.dart';
import 'library_store.dart';
import 'listening_session.dart';
import 'pages_view.dart' show ZoomablePage;
import 'ocr.dart';
import 'prefs.dart';
import 'safe_file.dart';
import 'scheduler.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';

const _channel = MethodChannel('tomevoice/tts');
const _svc = SpeechService();

/// The ground behind a comic's pages, whatever the app's theme: pages are
/// drawn to be seen on dark, and a light ground glares round them.
const comicGround = Color(0xFF111113);

/// How a comic is shown.
enum ComicMode {
  /// A page at a time, turned by a swipe or a tap at a side.
  pages,

  /// Every page one under the other, scrolled: a webtoon, a manhwa.
  strip,
}

/// How a page fits the screen in [ComicMode.pages].
enum ComicFit { page, width }

/// The way a comic is shown, as its reader left it (comic_view.json in the
/// book's folder). Unset, it is what the comic says of itself: manga turn
/// right to left, long strips scroll.
class ComicView {
  const ComicView({this.mode, this.rightToLeft, this.fit = ComicFit.page});

  final ComicMode? mode;
  final bool? rightToLeft;
  final ComicFit fit;

  ComicView copyWith({ComicMode? mode, bool? rightToLeft, ComicFit? fit}) =>
      ComicView(mode: mode ?? this.mode, rightToLeft: rightToLeft ?? this.rightToLeft, fit: fit ?? this.fit);

  Map<String, Object?> toJson() => {
        if (mode != null) 'mode': mode!.name,
        if (rightToLeft != null) 'rtl': rightToLeft,
        'fit': fit.name,
      };

  static ComicView fromJson(Object? j) {
    if (j is! Map) return const ComicView();
    return ComicView(
      mode: ComicMode.values.where((m) => m.name == j['mode']).firstOrNull,
      rightToLeft: j['rtl'] is bool ? j['rtl'] as bool : null,
      fit: ComicFit.values.where((m) => m.name == j['fit']).firstOrNull ?? ComicFit.page,
    );
  }

  static File fileIn(String dir) => File('$dir/comic_view.json');

  static Future<ComicView> read(String dir) async {
    try {
      return fromJson(jsonDecode(await fileIn(dir).readAsString()));
    } on Object {
      return const ComicView();
    }
  }

  Future<void> save(String dir) async {
    try {
      await writeSafely(fileIn(dir), jsonEncode(toJson()));
    } on Object {
      // Only how it was shown: the comic's own way stands in.
    }
  }
}

/// Open the comic [entry] at its page. Played ([autoplay]) while a reader
/// is open on it already, it reads aloud there instead: a second reader is
/// never opened over the first (see [playInOpenComic]).
Future<void> openComic(BuildContext context, LibraryStore store, LibraryEntry entry, {bool autoplay = false}) async {
  if (autoplay && playInOpenComic(entry.id)) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => ComicReaderScreen(store: store, entry: entry, autoplay: autoplay),
  ));
}

/// Comic [entry] asked for from outside the app (a headset's Play, the
/// resume card): read aloud in the reader open on it, or in a new one
/// opened, reading, on [nav]. False with no screen to open it on.
bool playComicFromOutside(NavigatorState? nav, LibraryStore store, LibraryEntry entry) {
  if (playInOpenComic(entry.id)) return true;
  if (nav == null || !nav.mounted) return false;
  unawaited(nav.push(MaterialPageRoute<void>(
    builder: (_) => ComicReaderScreen(store: store, entry: entry, autoplay: true),
  )));
  return true;
}

/// The comic readers open now, the one opened last at the end.
final _openReaders = <_ComicReaderScreenState>[];

/// Read comic [bookId] aloud in the reader already open on it, if there is
/// one: brought to the front (whatever was opened over it, such as the
/// book's page, is closed), a pause carried on, a reading left as it is.
/// True when there was one; false, and nothing done, when there was not.
bool playInOpenComic(String bookId) {
  for (final s in _openReaders.reversed) {
    if (!s.mounted || s.widget.entry.id != bookId) continue;
    final route = ModalRoute.of(s.context);
    // A reader on its way out (popped, still sliding away) does not count.
    if (route == null || !route.isActive) continue;
    if (!route.isCurrent) Navigator.of(s.context).popUntil((r) => identical(r, route));
    s._playHere();
    return true;
  }
  return false;
}

/// A comic book, as its pages: one at a time (fit to the screen or to its
/// width, pinched or tapped twice to look closer, turned left to right or,
/// for manga, right to left) or as one long strip (a webtoon). Its place is
/// a page, kept as any book's, with its progress on the shelf.
///
/// Read aloud reads the page's words with OCR on the phone (Tesseract, as a
/// scan's), the page shown and the next ahead, and says them balloon by
/// balloon in reading order, rows from the top, each row left to right (right
/// to left for manga), in the book's voice. The pages follow the voice; the
/// balloon being read is outlined. No balloon detector is run: the order is
/// the simple one, and lettering Tesseract cannot read is passed over.
class ComicReaderScreen extends StatefulWidget {
  const ComicReaderScreen({super.key, required this.store, required this.entry, this.autoplay = false, this.pages});

  final LibraryStore store;
  final LibraryEntry entry;
  final bool autoplay;

  /// The comic's pages, when the page opening it has them (tests).
  final ComicPages? pages;

  @override
  State<ComicReaderScreen> createState() => _ComicReaderScreenState();
}

class _ComicReaderScreenState extends State<ComicReaderScreen> {
  ComicPages? _comic;
  Object? _error;
  ComicView _view = const ComicView();
  int _page = 0;
  bool _chrome = true;


  PageController? _pager;
  final _strip = ScrollController();

  /// Moved by the voice, not the reader's hand: the voice's page is still followed.
  bool _moving = false;

  late final _voice = _ComicVoice(this);

  String get _dir => widget.store.bookDir(widget.entry.id);

  bool get _rtl => _view.rightToLeft ?? _comic?.rightToLeft ?? false;
  ComicMode get _mode => _view.mode ?? ((_comic?.strip ?? false) ? ComicMode.strip : ComicMode.pages);

  @override
  void initState() {
    super.initState();
    _openReaders.add(this);
    unawaited(_open());
  }

  /// Play asked for (see [playInOpenComic]) before the pages were in: the
  /// voice starts once they are.
  bool _playOnOpen = false;

  /// Read aloud from the page shown, asked for from outside this reader.
  void _playHere() {
    if (_comic == null) {
      _playOnOpen = true;
      return;
    }
    unawaited(_voice.play(_page));
  }

  Future<void> _open() async {
    try {
      final view = await ComicView.read(_dir);
      final comic = widget.pages ?? await loadComicPages(_dir, widget.entry.sourcePath);
      final cursor = await widget.store.cursorFor(widget.entry.id);
      if (!mounted) return;
      final page = cursor.blockIndex.clamp(0, comic.count - 1);
      setState(() {
        _view = view;
        _comic = comic;
        _page = page;
        _pager = PageController(initialPage: page);
      });
      if (_mode == ComicMode.strip) WidgetsBinding.instance.addPostFrameCallback((_) => _jumpStrip(page));
      unawaited(_savePlace());
      if (widget.autoplay || _playOnOpen) unawaited(_voice.start(_page));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _openReaders.remove(this);
    _saveTimer?.cancel();
    unawaited(_savePlace());
    _voice.dispose();
    _pager?.dispose();
    _strip.dispose();
    _unzoom.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  // ------------------------------------------------------------- the place

  Timer? _saveTimer;

  void _pageChanged(int page) {
    if (page == _page) return;
    setState(() => _page = page);
    if (!_moving && _voice.active) _voice.follow = false;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 800), () => unawaited(_savePlace()));
  }

  Future<void> _savePlace() async {
    final c = _comic;
    if (c == null) return;
    final p = _page.clamp(0, c.count - 1);
    await widget.store.saveCursor(
      widget.entry.id,
      comicCursorAt(p),
      c.count <= 1 ? 1 : p / (c.count - 1),
      where: 'Page ${p + 1} of ${c.count}',
    );
  }

  // --------------------------------------------------------------- moving

  /// Show page [page]: turned to, or scrolled to in a strip, [fraction] of
  /// the way down it in a strip (a balloon read there).
  Future<void> _show(int page, {double fraction = 0, bool animate = true}) async {
    final c = _comic;
    if (c == null) return;
    page = page.clamp(0, c.count - 1);
    _moving = true;
    try {
      if (_mode == ComicMode.strip) {
        await _scrollStrip(page, fraction, animate: animate);
      } else {
        final pager = _pager;
        if (pager == null || !pager.hasClients) return;
        final time = Motion.of(context, const Duration(milliseconds: 320));
        if (animate && time > Duration.zero && (pager.page ?? _page.toDouble()).round() != page) {
          await pager.animateToPage(page, duration: time, curve: Curves.easeOutCubic);
        } else {
          pager.jumpToPage(page);
        }
      }
      if (mounted) _pageChanged(page);
    } finally {
      _moving = false;
    }
  }

  void _turn(int delta) {
    final c = _comic;
    if (c == null || _zoomed) return;
    final to = (_page + delta).clamp(0, c.count - 1);
    if (to != _page) unawaited(_show(to));
  }

  double _stripWidth = 0;

  double _heightOf(int i) => _stripWidth / _aspectOf(i);

  double _aspectOf(int i) {
    final c = _comic!;
    final known = c.sizes[i];
    if (known != null) return known.width / known.height;
    final read = _voice.sizes[i];
    if (read != null) return read.width / read.height;
    return c.aspectOf(i);
  }

  double _topOf(int page) {
    var y = 0.0;
    for (var i = 0; i < page; i++) {
      y += _heightOf(i);
    }
    return y;
  }

  void _jumpStrip(int page) {
    if (!_strip.hasClients) return;
    _strip.jumpTo(_topOf(page).clamp(0, _strip.position.maxScrollExtent));
  }

  Future<void> _scrollStrip(int page, double fraction, {bool animate = true}) async {
    if (!_strip.hasClients) return;
    final view = _strip.position.viewportDimension;
    // The balloon a third of the way down the screen.
    final target = (_topOf(page) + _heightOf(page) * fraction - view * 0.3).clamp(0.0, _strip.position.maxScrollExtent);
    final time = Motion.of(context, const Duration(milliseconds: 450));
    if (!animate || time == Duration.zero || (target - _strip.offset).abs() > view * 3) {
      _strip.jumpTo(target);
    } else {
      await _strip.animateTo(target, duration: time, curve: Curves.easeOutCubic);
    }
  }

  bool _onStripScroll(ScrollNotification n) {
    if (n is ScrollStartNotification && n.dragDetails != null && _voice.active) _voice.follow = false;
    if (n is ScrollUpdateNotification || n is ScrollEndNotification) {
      final c = _comic;
      if (c == null || _stripWidth <= 0) return false;
      // The page across the screen's middle.
      final mid = _strip.offset + n.metrics.viewportDimension / 2;
      var y = 0.0;
      var page = c.count - 1;
      for (var i = 0; i < c.count; i++) {
        y += _heightOf(i);
        if (y > mid) {
          page = i;
          break;
        }
      }
      if (page != _page) {
        setState(() => _page = page);
        _saveTimer?.cancel();
        _saveTimer = Timer(const Duration(milliseconds: 800), () => unawaited(_savePlace()));
      }
    }
    return false;
  }

  // ------------------------------------------------------------- settings

  Future<void> _setView(ComicView view) async {
    final wasStrip = _mode == ComicMode.strip;
    final page = _page;
    final old = _pager;
    if (_zoomed) _unzoom.value++;
    setState(() {
      _view = view;
      if (wasStrip != (_mode == ComicMode.strip)) _pager = PageController(initialPage: page);
    });
    if (!identical(old, _pager)) {
      // The old pager let go once no page view holds it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        old?.dispose();
        if (_mode == ComicMode.strip) _jumpStrip(page);
      });
    }
    await view.save(_dir);
  }

  Future<void> _settings() async {
    await showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      showDragHandle: true,
      builder: (context) => StatefulBuilder(builder: (context, setSheet) {
        Future<void> set(ComicView v) async {
          await _setView(v);
          // The sheet may have gone while the choice was saved.
          if (context.mounted) setSheet(() {});
        }

        Widget row(String label, Widget control) => Padding(
              padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.l),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Skin.label(context, size: 13)),
                  const SizedBox(height: Gap.s),
                  SizedBox(width: double.infinity, child: control),
                ],
              ),
            );

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              row(
                'Show',
                SegmentedButton<ComicMode>(
                  segments: const [
                    ButtonSegment(value: ComicMode.pages, label: Text('Pages'), icon: Icon(Icons.auto_stories_outlined)),
                    ButtonSegment(value: ComicMode.strip, label: Text('Long strip'), icon: Icon(Icons.view_day_outlined)),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (s) => unawaited(set(_view.copyWith(mode: s.first))),
                ),
              ),
              row(
                'Pages turn',
                SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('Left to right')),
                    ButtonSegment(value: true, label: Text('Right to left')),
                  ],
                  selected: {_rtl},
                  onSelectionChanged: (s) => unawaited(set(_view.copyWith(rightToLeft: s.first))),
                ),
              ),
              if (_mode == ComicMode.pages)
                row(
                  'Fit',
                  SegmentedButton<ComicFit>(
                    segments: const [
                      ButtonSegment(value: ComicFit.page, label: Text('Whole page')),
                      ButtonSegment(value: ComicFit.width, label: Text('Width')),
                    ],
                    selected: {_view.fit},
                    onSelectionChanged: (s) => unawaited(set(_view.copyWith(fit: s.first))),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.l),
                child: Text(
                  'Read aloud reads each page\'s words on the phone (OCR, English first), balloon by balloon, '
                  'in rows from the top. Lettering it cannot read is passed over.',
                  style: Skin.meta(context, size: 11.5),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final c = _comic;
    return Scaffold(
      backgroundColor: comicGround,
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Stack(
          // The whole screen, whatever is in it: sized by its children, it
          // was nothing while the one unplaced among them was.
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: c == null
                  ? Center(
                      child: _error != null
                          ? Padding(
                              padding: const EdgeInsets.all(Gap.xl),
                              child: Text('This comic could not be opened: $_error',
                                  textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
                            )
                          : const CircularProgressIndicator(),
                    )
                  : _mode == ComicMode.strip
                      ? _stripView(c)
                      : _pagesView(c),
            ),
            if (_chrome || c == null) _top(context, c),
            if (c != null && _chrome) _bottom(context, c),
            if (c != null) _backToVoice(context),
          ],
        ),
      ),
    );
  }

  Widget _pagesView(ComicPages c) => LayoutBuilder(
        builder: (context, box) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          // One tap at once (two taps that zoom are told apart by the page
          // itself, from the raw pointer): a side turns, the middle shows
          // or hides the controls. Zoomed in, a tap does neither.
          onTapUp: (d) {
            if (!_zoomed) _tapAt(d.localPosition.dx, box.maxWidth);
          },
          child: PageView.builder(
            key: const ValueKey('comic-pages'),
            controller: _pager,
            reverse: _rtl,
            // Zoomed in, a drag moves the page instead of turning it.
            physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
            itemCount: c.count,
            onPageChanged: (p) {
              if (_zoomed) _unzoom.value++;
              _pageChanged(p);
            },
            itemBuilder: (context, i) {
              final aspect = _aspectOf(i);
              final page = _zoomable(
                i,
                _PageImage(image: _imageOf(c, i, box), balloon: _voice.shownOn(i), pageSize: _voice.pageSize(i, c)),
                quiet: (at, size) {
                  if (_zoomed) return true;
                  // Where a tap turns, two taps do not zoom.
                  final x = at.dx / size.width;
                  return x >= 1 / 3 && x <= 2 / 3;
                },
              );
              return KeyedSubtree(
                key: ValueKey('comic-page-$i'),
                child: _view.fit == ComicFit.width
                    ? SingleChildScrollView(
                        physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
                        child: SizedBox(width: box.maxWidth, height: box.maxWidth / aspect, child: page),
                      )
                    : Center(child: AspectRatio(aspectRatio: aspect, child: page)),
              );
            },
          ),
        ),
      );

  /// The pages zoomed in now: while any is, a drag moves it, not the book.
  final _zoomedPages = <int>{};
  bool get _zoomed => _zoomedPages.isNotEmpty;

  /// Ticked to bring a zoomed page back to its whole size (the book moved).
  final _unzoom = ValueNotifier<int>(0);

  Widget _zoomable(int i, Widget child, {required bool Function(Offset at, Size size) quiet}) => ZoomablePage(
        page: i,
        unzoom: _unzoom,
        quiet: quiet,
        onZoom: (page, zoomed) {
          if (!mounted) return;
          setState(() => zoomed ? _zoomedPages.add(page) : _zoomedPages.remove(page));
        },
        child: child,
      );

  ImageProvider _imageOf(ComicPages c, int i, BoxConstraints box) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // Sharp enough zoomed to twice, no wider than its own pixels.
    final want = (math.min(box.maxWidth, 1200.0) * dpr * 1.6).round().clamp(600, 2400);
    return ComicPageImage(c, i, bookId: widget.entry.id, maxWidth: want);
  }

  void _tapAt(double dx, double width) {
    final third = width / 3;
    if (dx < third) {
      _turn(_rtl ? 1 : -1);
    } else if (dx > width - third) {
      _turn(_rtl ? -1 : 1);
    } else {
      setState(() => _chrome = !_chrome);
    }
  }

  Widget _stripView(ComicPages c) => LayoutBuilder(builder: (context, box) {
        final widthChanged = _stripWidth != box.maxWidth;
        _stripWidth = box.maxWidth;
        if (widthChanged && _strip.hasClients) {
          WidgetsBinding.instance.addPostFrameCallback((_) => _jumpStrip(_page));
        }
        return NotificationListener<ScrollNotification>(
          onNotification: _onStripScroll,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (_) {
              if (!_zoomed) setState(() => _chrome = !_chrome);
            },
            child: ListView.builder(
              key: const ValueKey('comic-strip'),
              controller: _strip,
              physics: _zoomed ? const NeverScrollableScrollPhysics() : null,
              itemCount: c.count,
              // A screen above and below drawn ahead: the strip does not
              // stop to draw as it scrolls.
              scrollCacheExtent: ScrollCacheExtent.pixels(box.maxHeight),
              itemBuilder: (context, i) => SizedBox(
                key: ValueKey('comic-strip-$i'),
                height: _heightOf(i),
                child: _zoomable(
                  i,
                  _PageImage(image: _imageOf(c, i, box), balloon: _voice.shownOn(i), pageSize: _voice.pageSize(i, c)),
                  quiet: (_, __) => true,
                ),
              ),
            ),
          ),
        );
      });

  Widget _top(BuildContext context, ComicPages? c) => Positioned(
        left: 0,
        right: 0,
        top: 0,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xCC000000), Color(0x00000000)],
            ),
          ),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 16),
              child: Row(
                children: [
                  RoundButton(
                    icon: Icons.arrow_back_rounded,
                    tooltip: 'Back',
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: Gap.m),
                  Expanded(
                    child: Text(
                      widget.entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Skin.title(context, size: 17).copyWith(color: Colors.white),
                    ),
                  ),
                  if (c != null) ...[
                    const SizedBox(width: Gap.s),
                    RoundButton(icon: Icons.tune_rounded, tooltip: 'How it shows', onTap: _settings),
                  ],
                ],
              ),
            ),
          ),
        ),
      );

  Widget _bottom(BuildContext context, ComicPages c) => Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(0xDD000000), Color(0x00000000)],
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xl, Gap.l, Gap.m),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ValueListenableBuilder<String?>(
                    valueListenable: _voice.status,
                    builder: (context, status, _) => status == null
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(bottom: Gap.s),
                            child: Text(status, style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
                          ),
                  ),
                  Row(
                    children: [
                      Text('${_page + 1} / ${c.count}', style: const TextStyle(color: Colors.white)),
                      Expanded(
                        child: c.count < 2
                            ? const SizedBox.shrink()
                            : Directionality(
                                // Manga's pages run right to left: so does its slider.
                                textDirection: _rtl && _mode == ComicMode.pages ? TextDirection.rtl : TextDirection.ltr,
                                child: Slider(
                                  value: _page.toDouble().clamp(0, c.count - 1),
                                  min: 0,
                                  max: (c.count - 1).toDouble(),
                                  divisions: c.count - 1,
                                  label: 'Page ${_page + 1}',
                                  onChanged: (v) {
                                    final p = v.round();
                                    if (_mode == ComicMode.strip) {
                                      _jumpStrip(p);
                                    } else {
                                      _pager?.jumpToPage(p);
                                    }
                                    _pageChanged(p);
                                  },
                                ),
                              ),
                      ),
                      ValueListenableBuilder<PlayState>(
                        valueListenable: _voice.state,
                        builder: (context, s, _) => FilledButton.icon(
                          onPressed: () => unawaited(_voice.toggle(_page)),
                          icon: Icon(s == PlayState.playing || s == PlayState.loading
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded),
                          label: Text(s == PlayState.playing || s == PlayState.loading ? 'Pause' : 'Read aloud'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );

  /// "Back to reading": the reader moved away from the page the voice reads.
  /// Placed in the corner always (shown or not): an unplaced child of the
  /// stack would size it.
  Widget _backToVoice(BuildContext context) => Positioned(
        right: Gap.l,
        bottom: _chrome ? 120 : Gap.xl,
        child: ValueListenableBuilder<int>(
          valueListenable: _voice.changes,
          builder: (context, _, __) => !_voice.active || _voice.follow
              ? const SizedBox.shrink()
              : SafeArea(
                  child: FilledButton.tonalIcon(
                    onPressed: () {
                      _voice.follow = true;
                      _voice.showCurrent();
                    },
                    icon: const Icon(Icons.my_location_rounded, size: 18),
                    label: const Text('Back to reading'),
                  ),
                ),
        ),
      );
}

/// A page's picture, with the balloon being read outlined on it.
class _PageImage extends StatelessWidget {
  const _PageImage({required this.image, this.balloon, this.pageSize});

  final ImageProvider image;
  final ComicBalloon? balloon;

  /// The page's size in its own pixels, which the balloon's box is in.
  final Size? pageSize;

  @override
  Widget build(BuildContext context) {
    final b = balloon;
    final size = pageSize;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image(
          image: image,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (context, error, _) => const Center(
            child: Icon(Icons.broken_image_outlined, color: Colors.white38, size: 40),
          ),
          frameBuilder: (context, child, frame, sync) => frame == null && !sync
              ? const ColoredBox(color: Color(0xFF1B1B1F))
              : child,
        ),
        if (b != null && size != null && size.width > 0 && size.height > 0)
          IgnorePointer(child: CustomPaint(painter: _BalloonMark(b, size, Skin.accentOf(context)))),
      ],
    );
  }
}

class _BalloonMark extends CustomPainter {
  _BalloonMark(this.balloon, this.page, this.colour);

  final ComicBalloon balloon;
  final Size page;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / page.width;
    final sy = size.height / page.height;
    const pad = 6.0;
    final r = Rect.fromLTRB(
      balloon.left * sx - pad,
      balloon.top * sy - pad,
      balloon.right * sx + pad,
      balloon.bottom * sy + pad,
    );
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(10));
    canvas.drawRRect(rr, Paint()..color = colour.withValues(alpha: 0.16));
    canvas.drawRRect(
      rr,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..color = colour.withValues(alpha: 0.9),
    );
  }

  @override
  bool shouldRepaint(_BalloonMark old) => old.balloon != balloon || old.page != page || old.colour != colour;
}

// ------------------------------------------------------------ reading aloud

/// A comic read aloud: its pages' words read by OCR as the voice comes to
/// them, said by the book's voice through the reading pipeline every book
/// is read by (readingScheduler: its voice, speed, pronunciations), the
/// pages following.
class _ComicVoice {
  _ComicVoice(this.screen);

  final _ComicReaderScreenState screen;

  final state = ValueNotifier<PlayState>(PlayState.idle);
  final status = ValueNotifier<String?>(null);

  /// Ticks when the balloon read, or whether the voice is followed, changes.
  final changes = ValueNotifier<int>(0);

  PlaybackScheduler? _player;
  StreamSubscription<Map<String, Object?>>? _events;
  bool _disposed = false;

  /// Each page's lines, as OCR read them (kept on disk too), and its size.
  final _lines = <int, List<ComicLine>>{};
  final sizes = <int, ({int width, int height})>{};
  final _reading = <int, Future<List<ComicLine>>>{};

  /// What the voice reads, in order: a page and a balloon on it each.
  var _said = <(int, ComicBalloon)>[];

  /// The pages read into [_said] so far: those from the first up to here.
  int _readTo = -1;

  /// The balloon being read, as an index into [_said].
  int _at = -1;

  bool _follow = true;
  bool get follow => _follow;
  set follow(bool v) {
    if (v == _follow || _disposed) return;
    _follow = v;
    changes.value++;
  }

  bool get active => _player != null && state.value != PlayState.idle;

  void _setStatus(String? s) {
    if (!_disposed) status.value = s;
  }

  void _setState(PlayState s) {
    if (!_disposed) state.value = s;
  }

  LibraryEntry get _entry => screen.widget.entry;
  ComicPages get _comic => screen._comic!;

  String get _languages {
    final own = ocrLanguageForIso(_entry.language);
    return own?.code ?? 'eng';
  }

  /// How long a page's words may take to read before it is given up.
  static const _ocrLimit = Duration(seconds: 60);

  Directory get _cache => Directory('${screen._dir}/comic_ocr/$_languages');

  ComicBalloon? shownOn(int page) {
    if (_at < 0 || _at >= _said.length || !active) return null;
    final (p, b) = _said[_at];
    return p == page ? b : null;
  }

  Size? pageSize(int page, ComicPages c) {
    final s = c.sizes[page] ?? sizes[page];
    return s == null ? null : Size(s.width.toDouble(), s.height.toDouble());
  }

  Future<void> toggle(int page) async {
    final p = _player;
    if (p != null && p.state.value != PlayState.idle) {
      if (p.state.value == PlayState.paused) {
        follow = true;
        showCurrent();
        await p.resume();
      } else {
        await p.pause();
      }
      return;
    }
    // Still reading the page's words, or downloading what OCR needs.
    if (state.value == PlayState.loading || status.value != null) return;
    await start(page);
  }

  /// Read aloud, asked for from outside the reader: a pause carries on, a
  /// reading (or one getting ready) goes on as it is, and with none it
  /// starts from page [page].
  Future<void> play(int page) async {
    final s = _player?.state.value;
    if (s == PlayState.playing || s == PlayState.loading) return;
    await toggle(page);
  }

  /// Read aloud from page [page].
  Future<void> start(int page) async {
    if (!await _ready() || _disposed) return;
    await _stopPlayer();
    _said = [];
    _readTo = page - 1;
    _at = -1;
    follow = true;
    _setState(PlayState.loading);
    try {
      final added = await _readOn();
      if (_disposed) return;
      if (!added) {
        _setState(PlayState.idle);
        _setStatus(null);
        _snack('No words could be read on these pages.');
        return;
      }
      final layout = _layout();
      final player = readingScheduler(
        layout: layout,
        prefs: () => ListeningPrefs.loaded ?? ListeningPrefs.memory,
        language: primaryLanguage(_entry.language ?? 'en'),
        bookId: _entry.id,
      );
      _player = player;
      BackgroundReading.claim(player);
      player.state.addListener(_onState);
      player.unit.addListener(_onUnit);
      player.error.addListener(_onError);
      player.onFinished = () => unawaited(_finished());
      _events ??= SpeechService.events.listen(_onEvent);
      await player.play(0);
    } on Object catch (e) {
      _setState(PlayState.idle);
      _setStatus(null);
      _snack('Could not read this page aloud: ${_plain(e)}');
    }
  }

  String _plain(Object e) => e is PlatformException ? (e.message ?? e.code) : '$e';

  /// The language data OCR needs, downloaded (once, asked first) when the
  /// phone has none.
  Future<bool> _ready() async {
    OcrData.instance.attach(screen.widget.store.root);
    final lang = ocrLanguageByCode(_languages) ?? ocrLanguageByCode('eng')!;
    if (OcrData.instance.installed(lang)) return true;
    final context = screen.context;
    if (!context.mounted) return false;
    final mb = (lang.bytes / 1e6).toStringAsFixed(1);
    final ok = await showDialog<bool>(
      context: context,
      animationStyle: sheetMotion(context),
      builder: (context) => AlertDialog(
        title: const Text('Read this comic aloud?'),
        content: Text(
          'TomeVoice reads the words on each page here on the phone (OCR), as the voice comes to it. '
          'It needs the ${lang.name} text data first: $mb MB, downloaded once.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: const Text('Download')),
        ],
      ),
    );
    if (ok != true) return false;
    try {
      _setStatus('Downloading the ${lang.name} text data…');
      await OcrData.instance.ensure([lang], onProgress: (d) {
        _setStatus('Downloading the ${lang.name} text data… ${(d * 100).round()}%');
      });
      _setStatus(null);
      return true;
    } on Object catch (e) {
      _setStatus(null);
      _snack('The text data could not be downloaded: ${_plain(e)}');
      return false;
    }
  }

  /// The lines on page [page]: kept, or read now.
  Future<List<ComicLine>> _linesOf(int page) {
    final have = _lines[page];
    if (have != null) return Future.value(have);
    // A block, not an arrow: Map.remove gives back the future itself, and
    // whenComplete waits for a future its callback returns, so the page's
    // read waited on itself and the voice never began (seen on the phone).
    return _reading[page] ??= _read(page).whenComplete(() {
      _reading.remove(page);
    });
  }

  Future<List<ComicLine>> _read(int page) async {
    final kept = File('${_cache.path}/$page.json');
    try {
      final raw = jsonDecode(await kept.readAsString());
      if (raw is Map && raw['lines'] is List) return _keep(page, raw);
    } on Object {
      // Read below.
    }
    final bytes = await readComicPage(_comic, page);
    final found = await _channel.invokeMapMethod<String, Object?>('comicOcr', {
      'bytes': bytes,
      'languages': _languages,
      'data': OcrData.instance.dataDir.path,
    }).timeout(_ocrLimit, onTimeout: () {
      // Never left waiting: the page given up, Tesseract stopped.
      unawaited(_channel.invokeMethod<void>('comicOcrStop').catchError((Object _) {}));
      throw ParseException('Reading the words on page ${page + 1} took too long, so it was skipped.');
    });
    final raw = found ?? const {};
    try {
      await _cache.create(recursive: true);
      await writeSafely(kept, jsonEncode(raw));
    } on Object {
      // Read again next time.
    }
    return _keep(page, raw);
  }

  List<ComicLine> _keep(int page, Map<Object?, Object?> raw) {
    final lines = [
      for (final l in raw['lines'] as List? ?? const [])
        if (ComicLine.fromJson(l) case final line?) line,
    ];
    final w = (raw['width'] as num?)?.round() ?? 0;
    final h = (raw['height'] as num?)?.round() ?? 0;
    if (w > 0 && h > 0) sizes[page] = (width: w, height: h);
    _lines[page] = lines;
    return lines;
  }

  /// The next pages' words read into [_said], until one has any or the
  /// comic ends; whether any were. The page after is read ahead meanwhile.
  Future<bool> _readOn() async {
    final c = _comic;
    final before = _said.length;
    while (_readTo + 1 < c.count && _said.length == before && !_disposed) {
      final p = _readTo + 1;
      _setStatus('Reading the words on page ${p + 1}…');
      final lines = await _linesOf(p);
      if (_disposed) return false;
      final rtl = screen._rtl;
      _said = [..._said, for (final b in comicBalloons(lines, rightToLeft: rtl)) (p, b)];
      _readTo = p;
    }
    _setStatus(null);
    // The page after, ahead of the voice.
    if (_readTo + 1 < c.count) unawaited(_linesOf(_readTo + 1).catchError((Object _) => const <ComicLine>[]));
    return _said.length > before;
  }

  /// What is said, as a book: one passage a balloon, in one chapter.
  ReadingLayout _layout() {
    final book = assembleBook(
      id: _entry.id,
      metadata: BookMetadata(title: _entry.title, authors: _entry.authors, language: _entry.language ?? 'en'),
      sections: [
        (
          title: _entry.title,
          blocks: [
            for (var i = 0; i < _said.length; i++)
              makeBlock(
                role: BlockRole.paragraph,
                text: _said[i].$2.text,
                anchor: PageAnchor(_said[i].$1),
                id: 'comic-said-$i',
              ),
          ],
        ),
      ],
      source: SourceKind.comic,
    );
    return ReadingLayout.build(book);
  }

  Future<void>? _extending;

  /// More pages read on, and the voice told: it goes on into them.
  Future<bool> _extend() async {
    final going = _extending;
    if (going != null) {
      await going;
      return true;
    }
    var added = false;
    final done = Completer<void>();
    _extending = done.future;
    try {
      added = await _readOn();
      final player = _player;
      if (added && player != null && !_disposed) readOnInto(player, _layout());
    } on Object catch (e) {
      _snack('Could not read the next page: ${_plain(e)}');
    } finally {
      _extending = null;
      done.complete();
    }
    return added;
  }

  void _onUnit() {
    final player = _player;
    if (player == null || player.units.isEmpty) return;
    final u = player.unit.value.clamp(0, player.units.length - 1);
    final i = player.units[u].blockIndex;
    if (i == _at || i >= _said.length) return;
    _at = i;
    changes.value++;
    showCurrent(onlyIfFollowing: true);
    // The voice on the last page read: the next is read now, so the voice
    // goes on into it with no wait.
    if (_said[i].$1 >= _readTo && _readTo + 1 < _comic.count) unawaited(_extend());
    screen._refresh();
  }

  /// The page (and in a strip, the place on it) the voice is reading.
  void showCurrent({bool onlyIfFollowing = false}) {
    if (onlyIfFollowing && !_follow) return;
    if (_at < 0 || _at >= _said.length) return;
    final (page, b) = _said[_at];
    final s = pageSize(page, _comic);
    final fraction = s == null ? 0.0 : ((b.top + b.bottom) / 2 / s.height).clamp(0.0, 1.0);
    unawaited(screen._show(page, fraction: fraction));
  }

  Future<void> _finished() async {
    if (_disposed) return;
    final player = _player;
    if (player == null) return;
    if (_readTo + 1 >= _comic.count) {
      _session(false);
      return;
    }
    _setState(PlayState.loading);
    final from = player.units.length;
    final more = await _extend();
    if (_disposed || !identical(player, _player)) return;
    if (more && player.units.length > from) {
      await player.play(from);
    } else {
      _setState(PlayState.idle);
      _session(false);
    }
  }

  void _onState() {
    final s = _player?.state.value ?? PlayState.idle;
    // At the end of the pages read so far, with more to read: still going
    // (see _finished), not stopped.
    if (s == PlayState.idle && (_player?.reachedEnd ?? false) && _readTo + 1 < _comic.count) return;
    _setState(s);
    changes.value++;
    _session(s != PlayState.idle);
    screen._refresh();
  }

  void _onError() {
    final e = _player?.error.value;
    if (e != null) _snack(e);
  }

  void _onEvent(Map<String, Object?> e) {
    final player = _player;
    if (player == null) return;
    switch (e['type']) {
      case 'pageKey':
        screen._turn((e['delta'] as num?)?.toInt() ?? 1);
      case 'action':
        switch (e['action']) {
          case 'play':
            if (!player.isPlaying) unawaited(player.resume());
          case 'pause':
            unawaited(player.pause());
          case 'stop':
            unawaited(player.stop());
        }
    }
  }

  void _session(bool on) {
    if (!on) {
      unawaited(_svc.session(active: false, owner: this));
      return;
    }
    final p = _at >= 0 && _at < _said.length ? _said[_at].$1 : screen._page;
    final secret = screen.widget.store.isSecret(_entry.id);
    unawaited(_svc.session(
      active: true,
      owner: this,
      title: secret ? 'TomeVoice' : _entry.title,
      subtitle: secret ? '' : 'Page ${p + 1}',
      playing: _player?.state.value != PlayState.paused,
      cover: secret ? null : _entry.shownCover,
    ));
  }

  void _snack(String text) {
    final context = screen.context;
    if (context.mounted) showSnack(context, text, long: true);
  }

  Future<void> _stopPlayer() async {
    final p = _player;
    _player = null;
    if (p == null) return;
    p.state.removeListener(_onState);
    p.unit.removeListener(_onUnit);
    p.error.removeListener(_onError);
    p.onFinished = null;
    await p.stop();
    p.dispose();
  }

  void dispose() {
    _disposed = true;
    unawaited(_events?.cancel());
    unawaited(_stopPlayer().whenComplete(() {
      unawaited(_svc.session(active: false, owner: this));
    }));
    try {
      unawaited(_channel.invokeMethod<void>('comicOcrRelease').catchError((Object _) {}));
    } on Object {
      // No platform (tests).
    }
    state.dispose();
    status.dispose();
    changes.dispose();
  }
}

