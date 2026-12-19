import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show DisplayFeatureType;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, HapticFeedback, SystemChrome, SystemUiMode, SystemUiOverlayStyle;
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'ai/ai_keys.dart';
import 'ai/memory/memory_db.dart';
import 'ai/memory/memory_service.dart';
import 'ai/memory/theories.dart';
import 'ai/memory/theories_screen.dart';
import 'ai/talk/name_card.dart';
import 'ai/talk/phrase.dart' show guessPhrase, namesSomething;
import 'ai/talk/talk_engine.dart' show previouslyQuestion, spokenAnswer, spokenPieces;
import 'ai/talk/talk_sheet.dart';
import 'audiobook_screen.dart';
import 'auto_scroll.dart';
import 'book_tint.dart';
import 'cast.dart';
import 'cast_sheet.dart';
import 'dictionary/dictionaries.dart';
import 'dictionary/lookup_sheet.dart';
import 'chapter_finder.dart';
import 'export_audio_sheet.dart';
import 'fast_scroller.dart';
import 'highlights.dart';
import 'hyphenation.dart';
import 'interview.dart';
import 'journal.dart' show JournalEntry, JournalStamp, JournalStore, journalQuestionsOf;
import 'finished_sheet.dart';
import 'journal_page.dart';
import 'library_store.dart';
import 'listening_session.dart' show BackgroundReading, primaryLanguage;
import 'book_search.dart';
import 'listen_sheet.dart';
import 'marks.dart';
import 'novel_move.dart' show chapterNumberOf;
import 'neural_voices.dart';
import 'ocr_sheet.dart' show askForOcr;
import 'now_playing.dart';
import 'own_fonts.dart';
import 'page_light.dart';
import 'page_style.dart';
import 'page_tone.dart';
import 'paged_view.dart';
import 'pages_view.dart';
import 'prefs.dart';
import 'quote_sheet.dart';
import 'reader_chrome.dart';
import 'reader_controller.dart';
import 'reader_player_bar.dart';
import 'reader_sheets.dart';
import 'reader_text.dart';
import 'reading_rules.dart';
import 'relayout.dart' show pdfNotReadAgainSaid, pdfReadAgainSaid, readPdfAgain;
import 'rules_screen.dart';
import 'scroll_swipe.dart';
import 'comic_reader.dart' show openComic;
import 'share_card.dart';
import 'sources/source_engine.dart';
import 'scheduler.dart';
import 'speakers.dart' show Character;
import 'speech_service.dart';
import 'stats.dart';
import 'theme.dart';
import 'ui.dart';
import 'voice_glow.dart';
import 'vocabulary.dart';
import 'voices.dart';
import 'web_reader.dart';
import 'motion.dart' show TapOrigin;

export 'reader_text.dart' show directionOfLanguage, wordAt;

const _svc = SpeechService();

/// Open [entry] in the reader, straight to where it was left.
Future<void> openBook(
  BuildContext context,
  LibraryStore store,
  LibraryEntry entry, {
  bool autoplay = false,
  Mark? at,
}) async {
  FocusManager.instance.primaryFocus?.unfocus();
  // A comic: its pages, in its own reader.
  if (entry.source == SourceKind.comic) return openComic(context, store, entry, autoplay: autoplay);
  // An audiobook's player and a web novel's reader read what is attached a
  // moment after the shelf shows (see LibraryStore.attached) as they are
  // built: waited for, only just after the app opens. A book's reader waits
  // as it loads, its page shown meanwhile (BookLoader).
  if (!store.isAttached && (entry.isAudiobook || entry.isWeb)) {
    await store.attached;
    if (!context.mounted) return;
  }
  // Its natural voice, loaded as the book is tapped rather than once its
  // page has settled: the time the page takes to come in is the voice's.
  unawaited(warmVoiceFor(store, entry));
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => BookTint(
        bookId: entry.id,
        cover: entry.shownCover,
        // An audiobook opens to its player: it has no text to read.
        child: entry.isAudiobook
            ? AudiobookScreen(store: store, entry: entry, autoplay: autoplay)
            : entry.isWeb
                ? WebNovelReader(store: store, entry: entry, autoplay: autoplay, startChapter: at?.at.sectionIndex)
                : BookLoader(store: store, entry: entry, autoplay: autoplay, at: at),
      ),
    ),
  );
}

/// The natural voice [entry] is read in, loaded (at background priority) so
/// that Play does not wait for it: from the moment a book is tapped. Nothing
/// for a book read in the phone's own voice or another, one with no text to
/// read aloud (an audiobook, a comic, scanned pages not read by OCR), or a
/// voice already loaded. The reader warms the rest it reads in (a dialogue
/// voice, a character's) once its page has settled.
Future<void> warmVoiceFor(LibraryStore store, LibraryEntry entry) async {
  if (entry.isAudiobook || entry.source == SourceKind.comic || (entry.scan && entry.ocr == null)) return;
  try {
    await store.attached;
    final prefs = ListeningPrefs.loaded;
    if (prefs == null) return;
    await VoiceCatalog.instance.ensureLoaded();
    final voice = neuralVoiceFor(ListenController(
      prefs: prefs,
      language: primaryLanguage(entry.language),
      bookId: entry.id,
      onChanged: ({required bool restart}) {},
    ).voiceName);
    if (voice == null || NeuralEngine.instance.holds(voice)) return;
    await NeuralEngine.instance.warm(voice);
  } on Object {
    // Loaded when the reader first reads, as before.
  }
}

/// Opens a book: shows the reading surface's frame at once and fills it when
/// the background isolate has the layout, so a tap on a book responds
/// immediately even for a 200-chapter EPUB.
class BookLoader extends StatefulWidget {
  const BookLoader({
    super.key,
    required this.store,
    required this.entry,
    this.autoplay = false,
    this.at,
    this.layout,
    this.lookAt,
  });

  final LibraryStore store;
  final LibraryEntry entry;
  final bool autoplay;

  /// Open at this saved quote or bookmark instead of the reading place.
  final Mark? at;

  /// The book's layout when the page opening it has it already (the book's
  /// page), so it is not loaded again; with [lookAt], a place there to look
  /// at, the reading place kept (see ReaderScreen.lookAt).
  final ReadingLayout? layout;
  final ReadingCursor? lookAt;

  @override
  State<BookLoader> createState() => _BookLoaderState();
}

class _BookLoaderState extends State<BookLoader> {
  /// The book as the reader was last built for it, and whether that reader
  /// starts reading aloud.
  late LibraryEntry _entry = widget.entry;
  late bool _autoplay = widget.autoplay;

  /// Each reader built here: a PDF read again in other columns (its Read
  /// settings) gets a new one, on its new text.
  int _round = 0;

  late Future<(ReadingLayout, ReadingCursor, ReadingCursor?)> _load =
      widget.layout == null ? _loadAt(widget.at) : _given(widget.layout!, widget.lookAt);

  Future<(ReadingLayout, ReadingCursor, ReadingCursor?)> _given(ReadingLayout layout, ReadingCursor? look) async {
    final cursor = await widget.store.cursorFor(_entry.id);
    // What the reader reads beside the book (its marks, rules, journal):
    // attached a moment after the shelf shows (see LibraryStore.attached).
    await widget.store.attached;
    return (layout, cursor, look);
  }

  // The place is read after the layout: loading may re-parse the book and
  // carry the saved place over to the new structure first.
  Future<(ReadingLayout, ReadingCursor, ReadingCursor?)> _loadAt(Mark? at) async {
    final layout = await widget.store.loadLayout(_entry.id);
    final cursor = await widget.store.cursorFor(_entry.id);
    await widget.store.attached;
    // A mark opened: looked at, the place kept (see ReaderScreen.lookAt).
    if (at != null && !layout.isEmpty) return (layout, cursor, cursorOf(layout.units[unitOfMark(layout, at)]));
    return (layout, cursor, null);
  }

  /// The book read again (see ReaderScreen.reopen): the reader built anew
  /// on its new layout, at the place carried across, reading on if [play].
  Future<void> _reopen({required bool play}) async {
    final fresh = (await widget.store.list(all: true)).where((e) => e.id == _entry.id).firstOrNull;
    if (!mounted || fresh == null) return;
    setState(() {
      _entry = fresh;
      _autoplay = play;
      _round++;
      _load = _loadAt(null);
      _data = null;
      _error = null;
    });
    _watch();
  }

  /// What [_load] gave, once it has; why it failed, if it did.
  (ReadingLayout, ReadingCursor, ReadingCursor?)? _data;
  Object? _error;

  /// The reader was ready while its page was still coming in unseen: built
  /// at once, the page's own slide its arrival (see [unseenYet]).
  bool _atOnce = false;

  @override
  void initState() {
    super.initState();
    _watch();
  }

  void _watch() {
    final round = _round;
    _load.then((data) {
      if (!mounted || round != _round) return;
      setState(() {
        _data = data;
        _atOnce = !_arrived && unseenYet(_arriving);
      });
    }, onError: (Object e) {
      if (mounted && round == _round) setState(() => _error = e);
    });
  }

  /// The reader's first frame is heavy (every paragraph on screen laid
  /// out). Ready while the page is still coming in unseen (the first part
  /// of its slide shows nothing, the screen below going first), it is built
  /// then: that frame falls where nothing shows yet, and the slide is the
  /// book's one arrival. Ready later, it waits for the page to finish
  /// sliding in, so the two do not share frames and the slide does not
  /// stutter, and comes in quickly over the ground. (It always waited,
  /// then faded in for as long again: 650 ms from the tap to the book.)
  bool _arrived = false;
  Animation<double>? _arriving;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_arrived || _arriving != null) return;
    final a = ModalRoute.of(context)?.animation;
    if (a == null || a.isCompleted) {
      _arrived = true;
      return;
    }
    _arriving = a..addStatusListener(_onArrival);
  }

  void _onArrival(AnimationStatus status) {
    if (status != AnimationStatus.completed) return;
    _arriving?.removeStatusListener(_onArrival);
    if (mounted) setState(() => _arrived = true);
  }

  @override
  void dispose() {
    _arriving?.removeStatusListener(_onArrival);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final e = _entry;
    final shown = data != null && (_arrived || _atOnce);
    // The book over the frame it opened with: at once when it was ready
    // before anything showed, else quickly, the ground going from over it.
    return FadeIn(
      // A new reader's loading starts with nothing: the last one's layout
      // is not built again meanwhile.
      key: ValueKey((_round, shown)),
      arrive: shown ? !_atOnce : _arrived,
      overGround: true,
      duration: Motion.quick,
      child: shown
          ? ReaderScreen(
              layout: data.$1,
              store: widget.store,
              initialCursor: data.$2,
              lookAt: data.$3,
              autoplay: _autoplay,
              bookDir: widget.store.bookDir(e.id),
              sourcePath: e.sourcePath,
              scanned: e.scan || e.ocr != null,
              format: e.formatLabel,
              pdfColumns: e.columnsCanChange ? e.pdfColumns : null,
              reopen: _reopen,
            )
          : _ReaderSkeleton(
              title: e.title,
              error: _error == null ? null : '$_error',
            ),
    );
  }
}

class _ReaderSkeleton extends StatelessWidget {
  const _ReaderSkeleton({required this.title, this.error});

  final String title;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final faint = Skin.inkFaintOn(context).withValues(alpha: 0.18);
    return Scaffold(
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: SafeArea(
          // Two less each way round the back button: its target is 48 dp,
          // its circle 44, and the circle stays where it was.
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    RoundButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: 'Back to library',
                      onTap: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Skin.title(context, size: 18)),
                    ),
                  ],
                ),
                const SizedBox(height: 26),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text(error!, style: Skin.label(context, size: 13)),
                  )
                else
                  for (final w in const [0.5, 0.95, 0.9, 0.97, 0.6, 0.0, 0.93, 0.88, 0.96, 0.4])
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
                      child: FractionallySizedBox(
                        widthFactor: w == 0 ? 0.01 : w,
                        child: Container(
                          height: w == 0 ? 6 : 14,
                          decoration: BoxDecoration(
                            color: w == 0 ? Colors.transparent : faint,
                            borderRadius: BorderRadius.circular(7),
                          ),
                        ),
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

/// The reading surface.
///
/// What the page holding a reader may ask of the reader open in it (a web
/// novel's page, which builds a new reader over its chapters now and then).
class ReaderLink {
  Future<bool> Function()? _keep;

  /// Save the place being read now (while the voice reads on it is saved
  /// only every half minute); true if the voice was reading.
  Future<bool> keepPlace() => _keep?.call() ?? Future<bool>.value(false);
}

/// Laid out from the reference design (docs/10 ADR-017): a soft gradient
/// ground, chrome as floating capsules, monospace instrumentation, and the
/// text itself as the loudest thing on screen. The whole book scrolls as one
/// page; the sentence being spoken is washed amber and the word under the
/// voice a little stronger.
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.layout,
    this.store,
    this.initialCursor = ReadingCursor.zero,
    this.lookAt,
    this.toThePlace,
    this.autoplay = false,
    this.bookDir,
    this.sourcePath,
    this.onReachedEnd,
    this.onChapterChanged,
    this.progressOf,
    this.endLabel,
    this.positionOf,
    this.chapterNumberOf,
    this.viewSection,
    this.openContents,
    this.layouts,
    this.link,
    this.scanned = false,
    this.format,
    this.pdfColumns,
    this.reopen,
  });

  /// Lets the page holding this reader ask it to save its place.
  final ReaderLink? link;

  /// A scanned PDF (its pages photographs of paper, read by OCR or not):
  /// shown dark as printed, only dimmed, not inverted into a negative.
  final bool scanned;

  /// The book's format as its library card says it (see ReaderTopBar.format).
  final String? format;

  /// How a PDF whose text is its own reads its lines side by side, offered
  /// under the Read settings as on its page; null for any other book.
  final PdfColumns? pdfColumns;

  /// Build the reader again on the book's layout as it is now (a PDF read
  /// again in other columns), reading on if [play] (see BookLoader).
  final Future<void> Function({required bool play})? reopen;

  final ReadingLayout layout;

  /// The chapters shown as they grow while the page is open: a web novel's
  /// window of them, the chapters after it joined on as the reading (or the
  /// eyes) nears its end (see WebNovelReader). Each is [layout] with more
  /// chapters after its own; the voice and the page carry on into them as
  /// they are, with no break.
  final ValueListenable<ReadingLayout>? layouts;

  final LibraryStore? store;
  final ReadingCursor initialCursor;

  /// Something picked to look at (a chapter, a mark, a passage found): the
  /// book opens showing it, and the place ([initialCursor]) and the voice
  /// stay where they are (see ReaderController.lookUnit).
  final ReadingCursor? lookAt;

  /// Open the page again at the place, when it is not among this page's
  /// chapters (a web novel's window round what was picked); see
  /// ReaderView.toThePlace.
  final Future<void> Function({required bool play})? toThePlace;
  final bool autoplay;

  /// The end of what is here was reached (a web novel whose next chapters
  /// are still on the site). [playing] says whether to carry on aloud;
  /// [browse], that the reader is only looking ahead (the button at the end
  /// of the page), so the place being read stays where it is. When null,
  /// the end is the end of the book.
  final Future<void> Function({required bool playing, bool browse})? onReachedEnd;

  /// The section (chapter number) being read changed.
  final ValueChanged<int>? onChapterChanged;

  /// Contents of the whole work, for one longer than [layout] (a web
  /// novel's chapters, downloaded or not), in place of [layout]'s own.
  /// [section] is the chapter being read; [playing], whether aloud.
  final void Function(BuildContext context, {required int section, required bool playing})? openContents;

  /// How far through the whole work unit [u] is; defaults to the share of
  /// this layout read so far.
  final double Function(int u)? progressOf;

  /// The button at the end of the page when [onReachedEnd] is set.
  final String? endLabel;

  /// "12/340" for unit [u] in the whole work, when this layout holds only
  /// part of it (a web novel's downloaded chapters).
  final String Function(int u)? positionOf;

  /// The number a chapter goes by (a web novel's 3222, not its place among
  /// the chapters on the phone); defaults to its place in this layout.
  final int Function(int chapter)? chapterNumberOf;

  /// Open showing this section (a chapter looked ahead to) instead of the
  /// place being read, which stays where it is until Play.
  final int? viewSection;

  /// Where the book's pictures were stored at import.
  final String? bookDir;

  /// The original file; a PDF's pages are drawn from it.
  final String? sourcePath;

  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

class _ReaderScreenState extends State<ReaderScreen> with WidgetsBindingObserver implements ReaderView {
  /// The chapters shown: the reading's, which grow with a web novel's
  /// window of them (see [ReaderScreen.layouts]).
  ReadingLayout get _l => _reader.layout;
  Book get _book => _l.book;

  /// The reading this page shows: the place, the voice, the card, the
  /// sleep timer (see ReaderController).
  late final ReaderController _reader;

  ValueNotifier<int> get _cursor => _reader.cursor;
  ValueNotifier<bool> get _detached => _reader.detached;
  ValueNotifier<int> get _marked => _reader.marked;
  PlaybackScheduler get _player => _reader.player;
  ListeningPrefs get _prefs => _reader.prefs;
  double get _speed => _reader.speed;
  String? get _cover => _reader.cover;

  /// The text faded out for a moment, while it travels a long way to the voice.
  final _veiled = ValueNotifier<bool>(false);

  /// A drag began while nothing was being read aloud: once the page
  /// settles, the place moves to what is being read.
  bool _eyes = false;
  Timer? _eyesTimer;

  /// "End of chapter 4", on the player for a moment as the voice reads on
  /// into the next one; null the rest of the time.
  final _chapterNote = ValueNotifier<String?>(null);
  Timer? _chapterNoteTimer;

  /// Sentences with a bookmark in this book, and whether the page (or the
  /// paragraph read) shown has one: the ribbon, and the bar's button.
  final _markedUnits = ValueNotifier<Set<int>>(const {});
  final _bookmarkedHere = ValueNotifier<bool>(false);

  /// Saved quotes, washed on the page in their colours.
  late final _highlights = Highlights(_l);

  /// Pages: turned from outside, and the reader's bars shown over them.
  final _paged = PagedController();
  final _chrome = ValueNotifier<bool>(false);

  /// A PDF's real pages, turned from outside (the page keys).
  final _pdf = PdfPagesController();

  /// The scroll's top bar and player: there until a tap on the text puts
  /// them away for reading alone, and back with another.
  final _scrollBars = ValueNotifier<bool>(true);
  final _playerExpanded = ValueNotifier<bool>(true);
  PlayState _lastPlayerState = PlayState.idle;

  /// When the scroll last moved: a tap that stops a fling is not a tap
  /// for the bars.
  DateTime? _lastMove;
  bool _tapStopsScroll = false;

  /// How far a sideways drag on the scrolling text has gone (see
  /// [_onSwipeEnd]).
  double _swipeDx = 0;

  /// The first sentence of the page shown, in pages.
  int? _pageUnit;

  /// Where pages open (the place on screen when they were turned on), and
  /// where the scrolling page opens when it comes back from them.
  int? _pageStart;
  int? _scrollFrom;
  bool _wasPaged = false;
  Object? _layoutKey;
  bool _fullScreen = false;
  bool _volumeKeys = false;

  /// The safe area the page is laid out in and the size it was for (see
  /// [_steadyInsets]); whether the app is away, or only just back; and the
  /// waits before a change of insets is followed.
  EdgeInsets? _insets;
  Size? _insetsFor;
  bool _away = false;
  Timer? _backTimer;
  Timer? _insetsTimer;

  /// The chapter at the top of the screen. While the reader looks around
  /// (detached), the top bar names it instead of the one being read.
  late final _viewChapter = ValueNotifier<int>(_l.chapterOfUnit(_cursor.value));
  late final _topLine = Listenable.merge([_cursor, _detached, _viewChapter]);

  /// The item the list opens at: the place being read, or the chapter asked
  /// to be shown.
  late final int _startItem = () {
    if (_l.isEmpty) return 0;
    final cursorItem = _l.unitItem[_cursor.value.clamp(0, _l.units.length - 1)];
    // Something picked to look at: shown, the place kept.
    final look = _reader.lookUnit;
    if (look >= 0) return _l.unitItem[look.clamp(0, _l.units.length - 1)];
    final view = widget.viewSection;
    final c = view == null ? -1 : _l.chapters.indexOf(view);
    return c < 0 ? cursorItem : _l.chapterFirstItem[c];
  }();
  final _scroll = ItemScrollController();

  /// A PDF's real pages open where [_startItem] has the text open: at
  /// something picked to look at, or the chapter opened from the book's
  /// page; null, at the voice's place.
  late final int? _pdfStartUnit = () {
    if (_l.isEmpty) return null;
    if (_reader.lookUnit >= 0) return _reader.lookUnit;
    final view = widget.viewSection;
    final c = view == null ? -1 : _l.chapters.indexOf(view);
    return c < 0 ? null : _l.chapterFirstUnit[c];
  }();

  /// Scrolls the page by a distance, for travelling far.
  final _offsets = ScrollOffsetController();

  /// The page's height on screen, for travelling far: measured when it is
  /// needed. (A LayoutBuilder kept it up to date, and built the whole list
  /// again on every frame the bars folded away or came back.)
  final _listBox = GlobalKey();
  double get _viewport => (_listBox.currentContext?.findRenderObject() as RenderBox?)?.size.height ?? 600;
  final _positions = ItemPositionsListener.create();

  final _catalog = VoiceCatalog.instance;

  /// Arabic, Hebrew and the other right-to-left scripts are set and turned
  /// that way (they were laid out left to right).
  late final TextDirection _direction = directionOfLanguage(_reader.language);

  /// The book's hyphenation patterns (null for a language without them).
  late final String? _hyphenKey =
      _direction == TextDirection.ltr ? HyphenationPatterns.keyFor(_book.metadata.language) : null;

  /// Words broken at lines' ends, as in a printed book: with justified text,
  /// once the book's language's patterns are loaded. No setting of its own.
  Hyphenator? get _hyphenator {
    final key = _hyphenKey;
    if (!_prefs.justify || key == null) return null;
    return HyphenationPatterns.ready(key);
  }

  /// Loads the patterns when text is justified; the page is set again, in
  /// its place, once they are in (most often before the first frame of text
  /// is drawn, as the book opens).
  void _loadHyphenation() {
    final key = _hyphenKey;
    if (!_prefs.justify || key == null || HyphenationPatterns.ready(key) != null) return;
    unawaited(HyphenationPatterns.load(key).then((h) {
      if (h == null || !mounted || !_prefs.justify) return;
      if (!_inPages) _keepAnchor();
      setState(() {});
    }));
  }

  /// Search matches being stepped through, and which one is shown.
  List<SearchHit> _hits = const [];
  int _hit = 0;
  String _hitQuery = '';
  bool _programmaticScroll = false;

  bool get _isPdf => _book.source == SourceKind.pdf && widget.sourcePath != null;

  /// A scan not read with OCR: only its real pages to show, nothing to say.
  late final bool _scan = isScanPagesBook(widget.layout.book);
  bool get _showPages => _isPdf && (_prefs.pdfPages || _scan);

  /// Play on a scan not read yet: OCR offered, or how far it is.
  Future<void> _askOcr() async {
    final store = widget.store;
    if (store == null) return;
    final e = (await store.list(all: true)).where((e) => e.id == _book.id).firstOrNull;
    if (e == null || !mounted) return;
    // Read while this page was open: the words are in the book now.
    if (!e.scan) {
      showSnack(context, 'OCR has read its pages. Open the book again to listen to it.', long: true);
      return;
    }
    await askForOcr(context, store, e);
  }

  /// The page's brightness and warmth (see PageLight): moved by the sheet's
  /// sliders as they move, and taken from the prefs when they change.
  late final _light = ValueNotifier<PageLight>(PageLight.of(_prefs));

  /// The brightness the window was last given (null: the phone's own), and
  /// the wait before a moving slider's newest is sent.
  double? _window;
  Timer? _windowTimer;

  /// Reading on without the voice, the page moving by itself (see the
  /// auto-scroll part below).
  late final _auto = AutoScroll(() => _prefs);

  /// Today's reading reached the goal while this page was open: said once,
  /// with the streak it makes.
  void _goalMet() {
    if (!mounted) return;
    final stats = StatsStore.instance;
    final streak = stats.streak();
    _snack(
        "Today's ${stats.goal.inMinutes} minutes are done${streak > 1 ? ': $streak days in a row' : ''}.");
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    StatsStore.instance.goalMet.addListener(_goalMet);
    // The place and the voice: this book's reading in the background taken
    // back if it reads on there, else a voice of its own.
    _reader = ReaderController(
      layout: widget.layout,
      view: this,
      initialCursor: widget.initialCursor,
      store: widget.store,
      lookAt: widget.lookAt,
      playInstead: isScanPagesBook(widget.layout.book) ? _askOcr : null,
    );
    widget.layouts?.addListener(_onLayouts);
    widget.link?._keep = _keepPlace;
    _watched = _voiceElsewhere;
    _watched?.layouts.addListener(_voiceMoved);
    BackgroundReading.current.addListener(_voiceMoved);
    _player.word.addListener(_onWord);
    _cursor.addListener(_chapterEnd);
    MarkStore.instance.changes.addListener(_onMarks);
    _onMarks();
    _positions.itemPositions.addListener(_onPositions);
    if (!_l.isEmpty && (_reader.placeAway || _startItem != _l.unitItem[_cursor.value.clamp(0, _l.units.length - 1)])) {
      _detached.value = true;
      _viewChapter.value = _l.items[_startItem].chapter;
    }
    _catalog.addListener(_onCatalog);
    unawaited(_catalog.ensureLoaded());
    _loadHyphenation();
    ListeningPrefs.revision.addListener(_onPrefs);
    ReadingRules.instance.changes.addListener(_onRules);
    _light.addListener(_applyLight);
    _sendWindow();
    _auto.addListener(_onAuto);
    _chrome.addListener(_onChrome);
    _chrome.addListener(_placeSnacksSoon);
    _scrollBars.addListener(_placeSnacksSoon);
    _chrome.addListener(_syncPlayerWithBars);
    _scrollBars.addListener(_syncPlayerWithBars);
    _syncPlayerWithBars();
    unawaited(_loadPrefs());
    unawaited(_reader.loadCover());
    // A theory of the reader's the story has settled, at a chapter they
    // have now reached: said once, a moment after the book opens.
    // When the book was last read, before this opening moves it.
    final lastRead = widget.store?.list(all: true).then((all) => all.where((e) => e.id == _book.id).firstOrNull?.openedAt);
    _aiLater = Timer(const Duration(seconds: 2), () async {
      if (!mounted) return;
      unawaited(_offerPreviously(await lastRead));
      unawaited(_tellTheories());
      // A book whose memory is begun: what was added since, noted.
      if (_talkable) unawaited(MemoryService.instance.keepUp(_book.id));
    });
    if (_reader.resumeAt >= 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_player.play(_cursor.value));
      });
    } else if (widget.autoplay && _reader.lookUnit >= 0) {
      // Asked to read what was picked (Play on a chapter): as Read from here.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_reader.goTo(_reader.lookUnit, play: true));
      });
    } else if (widget.autoplay && !_reader.tookBack) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Looking ahead while it reads: carry on aloud where it was, and
        // leave the page where the reader is looking.
        if (_detached.value && !_l.isEmpty) {
          unawaited(_player.play(_cursor.value));
        } else {
          unawaited(_reader.togglePlay());
        }
      });
    }
  }

  // ------------------------------------------- what the reading asks of it

  @override
  Future<void> Function({required bool playing, bool browse})? get onReachedEnd => widget.onReachedEnd;

  @override
  ValueChanged<int>? get onChapterChanged => widget.onChapterChanged;

  @override
  Future<void> Function({required bool play})? get toThePlace => widget.toThePlace;

  /// This book's voice in the background while the page looks at another
  /// chapter (ReaderController.placeAway), or null.
  BackgroundReading? get _voiceElsewhere {
    if (!_reader.placeAway) return null;
    final bg = BackgroundReading.current.value;
    return bg != null && bg.bookId == _book.id && !bg.layout.isEmpty ? bg : null;
  }

  /// The voice elsewhere moved on into new chapters (a new player and
  /// layout) or ended: the player is built again for it.
  BackgroundReading? _watched;
  void _voiceMoved() {
    if (mounted) setState(() {});
  }

  @override
  double Function(int u)? get progressOf => widget.progressOf;

  @override
  void changed() {
    if (mounted) setState(() {});
  }

  /// The chapters after the page's joined on (see [ReaderScreen.layouts]):
  /// the voice reads on into them with no break, and the page shows them
  /// after its own, where it is, as it is.
  void _onLayouts() {
    final longer = widget.layouts!.value;
    if (!mounted || !_reader.widen(longer)) return;
    _highlights.layout = longer;
    _onMarks();
    setState(() {});
  }

  @override
  void didUpdateWidget(ReaderScreen old) {
    super.didUpdateWidget(old);
    if (old.layouts != widget.layouts) {
      old.layouts?.removeListener(_onLayouts);
      widget.layouts?.addListener(_onLayouts);
    }
  }

  @override
  void reveal(int unit, {bool force = false}) => _reveal(unit, force: force);

  @override
  void placeMoved() => _syncBookmarkHere();

  @override
  void say(String text) => _snack(text);

  /// The book read to its end: a calm card says so (the cover, how long it
  /// took) and asks what next. A book on a shut secret shelf, or the app
  /// out of sight, gets only the plain message.
  @override
  void finishedBook() {
    if (!mounted) return;
    final hidden = (widget.store?.isSecret(_book.id) ?? false) && !LibraryStore.secretOpen.value;
    final life = WidgetsBinding.instance.lifecycleState;
    if (hidden || (life != null && life != AppLifecycleState.resumed)) {
      _snack('Finished. That is the end of the book.');
      return;
    }
    unawaited(_finished());
  }

  Future<void> _finished() async {
    final totals = StatsStore.instance.bookTotals(_book.id);
    final route = ModalRoute.of(context);
    final choice = await showFinishedSheet(
      context,
      title: _book.metadata.title,
      cover: _cover,
      time: totals.time,
      days: totals.days,
    );
    if (!mounted) return;
    switch (choice) {
      case FinishedChoice.journal:
        _write();
      case FinishedChoice.again:
        unawaited(_reader.goTo(0, play: true));
      case FinishedChoice.library:
        // Past Now Playing, if it is up, and off the book's page.
        final nav = Navigator.of(context);
        nav.popUntil((r) => r == route || r.isFirst);
        unawaited(nav.maybePop());
      case null:
        break;
    }
  }

  @override
  void saveLine() => unawaited(_save(MarkKind.quote));

  @override
  void turnPage(int delta) {
    if (_inPages) {
      _paged.turn(delta);
    } else if (_pdfBook) {
      _pdf.turn(delta);
    }
  }

  @override
  void playStateChanged() {
    _applyReadingMode();
    final state = _player.state.value;
    if (state != _lastPlayerState) {
      if (state == PlayState.paused) {
        _playerExpanded.value = false;
      } else if ((state == PlayState.loading || state == PlayState.playing) &&
          (_lastPlayerState == PlayState.idle || _lastPlayerState == PlayState.paused)) {
        _playerExpanded.value = true;
      }
      _lastPlayerState = state;
    }
    // One of them moves the page at a time: the voice reading stops
    // auto-scroll, and the voice stopped as auto-scroll began lets it go.
    if (_player.isPlaying) {
      _auto.stop();
    } else if (!_listening) {
      _autoGoOnLater(soon: true);
    }
  }

  Future<void> _loadPrefs() async {
    final dir = widget.store?.root.path;
    if (dir == null) return;
    final p = await ListeningPrefs.load(dir);
    if (p.bookFont == BookFont.own && OwnFonts.family == null) await OwnFonts.use(dir, p.ownFont);
    if (!mounted) return;
    setState(() => _reader.prefs = p);
    _light.value = PageLight.of(p);
    _wasPaged = _inPages;
    _syncPlayerWithBars();
    _layoutKey = _layoutOf(p);
    _applyScreenOn();
    _applyReadingMode();
    _warmVoice();
    _findPeople();
    if (p.engineId != null && p.engineId != _catalog.engineId) {
      await _catalog.ensureLoaded();
      await _catalog.switchEngine(p.engineId!);
    }
  }

  /// A natural voice is loaded while the page settles, so Play does not
  /// wait for it (a second or two, longer for HD, the first time); a natural
  /// dialogue voice too, where the phone keeps two loaded (with room for
  /// one, loading it would only push the narrator out); and where it keeps
  /// two and has room left, the first character's (see castVoiceToWarm).
  void _warmVoice() {
    if (_scan) return;
    final listen = _listen;
    final narrator = neuralVoiceFor(listen.voiceName);
    final dialogue = neuralVoiceFor(listen.dialogueVoice);
    final voices = [
      if (narrator != null) narrator,
      if (dialogue != null && (narrator == null || NeuralEngine.instance.holdsTwo)) dialogue,
    ];
    final character = castVoiceToWarm(
      _prefs.castByBook[_book.id],
      narrator: listen.voiceName,
      dialogue: listen.dialogueVoice,
      slots: NeuralEngine.instance.slots,
      held: {for (final v in voices) v.modelId},
      here: (v) => _catalog.byName(v) != null,
    );
    if (character != null) voices.add(character);
    if (voices.isEmpty) return;
    _warmTimer?.cancel();
    _warmTimer = Timer(const Duration(milliseconds: 1200), () async {
      for (final v in voices) {
        if (!mounted || _player.state.value != PlayState.idle) return;
        // The narrator's was asked for as the book was tapped (warmVoiceFor).
        if (NeuralEngine.instance.holds(v)) continue;
        await NeuralEngine.instance.warm(v);
      }
      _makeOpeningAhead();
    });
  }

  Timer? _warmTimer;

  /// The voice warm and the page settled: the first words at the place made
  /// now, quietly, and held, so Play is heard at once (see
  /// PlaybackScheduler.makeAhead). Only with a natural voice, only for this
  /// page's own player (not a reading taken back from the background), and
  /// let go if the page closes first.
  void _makeOpeningAhead() {
    if (!mounted || _scan || _l.isEmpty || _reader.tookBack || _player.state.value != PlayState.idle) return;
    if (!isNeural(_listen.voiceName)) return;
    unawaited(_player.makeAhead(_cursor.value));
  }

  /// Who the book's speech tags name, once found (a book's, not a web
  /// novel's, and in English): the listening sheet offers them, as the
  /// book's page does.
  List<Character> _people = const [];
  Timer? _peopleTimer;

  /// The book's characters are looked for once the page has settled, on
  /// another isolate: a long book takes a second or more, and its page has
  /// often found them already this run.
  void _findPeople() {
    if (widget.onReachedEnd != null || _l.isEmpty) return;
    _peopleTimer = Timer(const Duration(milliseconds: 1500), () async {
      if (!mounted) return;
      final people = await bookCharacters(_book.id, _l);
      if (mounted && people.isNotEmpty) setState(() => _people = people);
    });
  }

  /// How the book's characters are read now, for the listening sheet.
  String _peopleNote() =>
      castSummary(_prefs.castByBook[_book.id]) ??
      '${_people.length} ${_people.length == 1 ? 'speaks' : 'speak'}, all in the dialogue voice';

  /// The book's characters, and the voice each one's lines are read in.
  Future<void> _openPeople() async {
    final people = await bookCharacters(_book.id, _l);
    if (!mounted || people.isEmpty) return;
    final before = _prefs.castByBook[_book.id];
    await showCastSheet(
      context,
      bookId: _book.id,
      title: _book.metadata.title,
      people: people,
      listen: _listen,
      // A line said for a character shares the reading's stream: the
      // reading stops for it, as for a voice's sample.
      beforeHear: () async {
        if (_player.state.value != PlayState.idle) await _player.stop();
      },
    );
    // A voice given or taken away is heard from the sentence being read.
    if (mounted && !identical(before, _prefs.castByBook[_book.id])) _reader.settingsChanged(restart: true);
  }

  bool _screenOn = false;

  /// A pronunciation was fixed: say the current sentence again with it.
  void _onRules() => _reader.settingsChanged(restart: true);

  void _applyScreenOn() {
    if (_prefs.keepScreenOn == _screenOn) return;
    _screenOn = _prefs.keepScreenOn;
    unawaited(_svc.keepScreenOn(_screenOn));
  }

  /// The window's brightness as the page's light asks: sent as a slider
  /// moves (every 50 ms at most, its newest last), and the phone's own again
  /// as the book closes (see dispose). Nothing is sent while the light is
  /// the phone's.
  void _applyLight() {
    if (_windowTimer?.isActive ?? false) return;
    _sendWindow();
    _windowTimer = Timer(const Duration(milliseconds: 50), _windowLater);
  }

  /// The slider's newest, once the wait is up, and the wait again after it.
  void _windowLater() {
    final before = _window;
    _sendWindow();
    if (_window != before) _windowTimer = Timer(const Duration(milliseconds: 50), _windowLater);
  }

  /// The page whose light the window has. A page opened over another (a
  /// web novel's next chapter) takes it, and the one that goes gives it
  /// back only if it is still its own.
  static _ReaderScreenState? _windowHolder;

  void _sendWindow() {
    if (!mounted) return;
    final level = _light.value.window;
    if (level == null) {
      if (_window == null) return;
      _window = null;
      if (!identical(_windowHolder, this)) return;
      _windowHolder = null;
    } else {
      if (level == _window && identical(_windowHolder, this)) return;
      _window = level;
      _windowHolder = this;
    }
    unawaited(_svc.screenBrightness(level));
  }

  /// Font, size, spacing or theme changed somewhere (this book's sheet, or
  /// Settings): redraw the page.
  void _onPrefs() {
    if (!mounted) return;
    _applyScreenOn();
    _light.value = PageLight.of(_prefs);
    final paged = _inPages;
    if (paged != _wasPaged) {
      // Auto-scroll was moving the other layout.
      _auto.stop();
      // Pages open at what is on screen; the scroll comes back at the page.
      if (paged) {
        _pageStart = _detached.value ? (_unitAtEyes() ?? _cursor.value) : _cursor.value;
        _pageUnit = null;
      } else {
        _scrollFrom = _l.unitItem[(_pageUnit ?? _cursor.value).clamp(0, _l.units.length - 1)];
      }
      _wasPaged = paged;
      _chrome.value = false;
      _scrollBars.value = true;
      _syncPlayerWithBars();
    } else if (!paged && _layoutOf(_prefs) != _layoutKey) {
      _keepAnchor();
    }
    _layoutKey = _layoutOf(_prefs);
    _loadHyphenation();
    _applyReadingMode();
    setState(() {});
  }

  /// What moves the scrolling page's lines when it changes.
  static Object _layoutOf(ListeningPrefs p) =>
      Object.hash(p.textSize, p.bookFont, p.lineHeight, p.margin, p.justify, p.indent, p.letterSpacing, p.textWeight,
          p.ownFont, p.lineWidth);

  /// Text reflowing for a new size, font or spacing: the paragraph at the
  /// top of the screen stays where it is. (The list keeps an item of its
  /// own choosing in place, and the text slid away under the reader.)
  void _keepAnchor() {
    if (_l.isEmpty || !_scroll.isAttached || _programmaticScroll) return;
    ItemPosition? top;
    for (final p in _positions.itemPositions.value) {
      if (p.index >= _l.items.length || p.itemTrailingEdge <= 0) continue;
      if (top == null || p.index < top.index) top = p;
    }
    final at = top;
    if (at == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.isAttached) return;
      if (_listening && !_detached.value) {
        _reveal(_cursor.value);
      } else {
        _scroll.jumpTo(index: at.index, alignment: at.itemLeadingEdge);
      }
    });
  }

  /// The book in pages (not a PDF's real pages).
  bool get _inPages => (_prefs.pages || _prefs.pageLayout == PageLayout.two) && !_showPages && !_l.isEmpty;

  /// A PDF's real pages, turned as a book's: the page keys turn them too.
  bool get _pdfBook => _prefs.pages && _showPages && !_l.isEmpty;

  /// The voice is reading, or paused in the middle of it.
  bool get _listening => _player.state.value != PlayState.idle;

  /// A move by hand (a scroll, a page turned, the fast scroller) is a look
  /// around, the place kept: while the voice reads or waits paused, and in
  /// any book read aloud before. Only "Read from here" moves the place then.
  bool get _looking => _listening || _reader.listened;

  /// Full screen and the volume keys, as the prefs and the moment ask. The
  /// keys turn pages only while nothing is read aloud: then they are for
  /// the volume.
  void _applyReadingMode() {
    final full = _prefs.fullScreen;
    if (full != _fullScreen) {
      _fullScreen = full;
      unawaited(SystemChrome.setEnabledSystemUIMode(full ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge));
    }
    final keys = _prefs.volumeKeys && (_inPages || _pdfBook) && !_player.isPlaying;
    if (keys != _volumeKeys) {
      _volumeKeys = keys;
      unawaited(_svc.volumeKeysTurnPages(keys));
    }
  }

  /// Now Playing, while it is open over this reader, and the navigator it is on.
  Route<void>? _nowPlaying;
  NavigatorState? _nowPlayingNav;

  /// See [ReaderLink.keepPlace].
  Future<bool> _keepPlace() async {
    final playing = _player.isPlaying || _player.state.value == PlayState.loading;
    await _reader.persist();
    return playing;
  }

  @override
  void dispose() {
    // The next reader on the same page may have taken the link already.
    final link = widget.link;
    if (link != null && link._keep == _keepPlace) link._keep = null;
    // First: closing the page hands its voice to the background, which
    // would ask this page to be built again.
    _watched?.layouts.removeListener(_voiceMoved);
    BackgroundReading.current.removeListener(_voiceMoved);
    StatsStore.instance.goalMet.removeListener(_goalMet);
    _pdfTap?.cancel();
    _aiLater?.cancel();
    // The dictionaries held open for Look up are let go with the page.
    Dictionaries.instance.release();
    final open = _nowPlaying;
    final nav = _nowPlayingNav;
    if (open != null && nav != null && open.isActive) {
      // It holds this reader's player and place, which are going: close it
      // after this frame (a route cannot be removed while the tree is torn down).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (open.isActive) nav.removeRoute(open);
      });
    }
    _eyesTimer?.cancel();
    _chapterNoteTimer?.cancel();
    _chapterNote.dispose();
    _backTimer?.cancel();
    _insetsTimer?.cancel();
    _peopleTimer?.cancel();
    // The first words made ahead are for this page's Play: let go with it.
    _warmTimer?.cancel();
    _player.dropAhead();
    _autoWait?.cancel();
    _autoPage?.cancel();
    // Off before it goes: the voice ending as the page closes asks it to stop.
    _auto.removeListener(_onAuto);
    _auto.stop();
    _auto.dispose();
    _chrome.removeListener(_onChrome);
    _chrome.removeListener(_placeSnacksSoon);
    _scrollBars.removeListener(_placeSnacksSoon);
    _chrome.removeListener(_syncPlayerWithBars);
    _scrollBars.removeListener(_syncPlayerWithBars);
    // The phone's own brightness again, as the book closes.
    _windowTimer?.cancel();
    if (identical(_windowHolder, this)) {
      _windowHolder = null;
      unawaited(_svc.screenBrightness(null));
    }
    _light.removeListener(_applyLight);
    _light.dispose();
    if (_fullScreen) unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    if (_volumeKeys) unawaited(_svc.volumeKeysTurnPages(false));
    WidgetsBinding.instance.removeObserver(this);
    ListeningPrefs.revision.removeListener(_onPrefs);
    ReadingRules.instance.changes.removeListener(_onRules);
    if (_screenOn) unawaited(_svc.keepScreenOn(false));
    _catalog.removeListener(_onCatalog);
    _player.word.removeListener(_onWord);
    _cursor.removeListener(_chapterEnd);
    widget.layouts?.removeListener(_onLayouts);
    // The place saved and the time counted; the voice ended, or reading on
    // without the page.
    _reader.dispose();
    _positions.itemPositions.removeListener(_onPositions);
    _veiled.dispose();
    MarkStore.instance.changes.removeListener(_onMarks);
    _markedUnits.dispose();
    _bookmarkedHere.dispose();
    _highlights.dispose();
    _chrome.dispose();
    _scrollBars.dispose();
    _playerExpanded.dispose();
    _snackFloor.dispose();
    _viewChapter.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      unawaited(_reader.persist());
      _reader.countTime();
      unawaited(StatsStore.instance.flush());
    }
    _insetsTimer?.cancel();
    _backTimer?.cancel();
    if (state != AppLifecycleState.resumed) {
      _away = true;
      _autoHalt();
      return;
    }
    // Back in front, perhaps in a window of its own (TomeVoice closed and
    // opened again while the book read on): the page's brightness again.
    if (identical(_windowHolder, this)) unawaited(_svc.screenBrightness(_window));
    // Back in front: the phone's bars a system sheet brought go again in a
    // moment. Insets still changed after that are followed.
    _backTimer = Timer(const Duration(milliseconds: 600), () {
      if (!mounted) return;
      _away = false;
      setState(() {});
      _autoGoOnLater();
    });
  }

  /// The safe area the page is laid out in. In full screen, a system sheet
  /// over the app (Look up's choice of apps) brings the phone's bars back,
  /// and they go again as it closes: followed, the pages were cut afresh
  /// behind the sheet and again after it, and the page jumped. So in full
  /// screen new insets at the same size are held while the app is away and
  /// a moment after it is back, and bars that appear are held a moment with
  /// it in front too (the sheet can come before the app is told it is away);
  /// a change still there then is followed. A new size (the phone turned) is
  /// followed at once, and so is room given back (bars gone).
  EdgeInsets _steadyInsets(BuildContext context) {
    final now = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final held = _insets;
    if (!_prefs.fullScreen || held == null || size != _insetsFor) {
      _insetsTimer?.cancel();
      _insets = now;
      _insetsFor = size;
      return now;
    }
    if (now == held) {
      _insetsTimer?.cancel();
      return held;
    }
    if (_away) return held;
    final grew = now.left > held.left || now.top > held.top || now.right > held.right || now.bottom > held.bottom;
    if (!grew) {
      _insetsTimer?.cancel();
      _insets = now;
      return now;
    }
    if (!(_insetsTimer?.isActive ?? false)) {
      _insetsTimer = Timer(const Duration(milliseconds: 300), () {
        if (mounted && !_away) setState(() => _insets = null);
      });
    }
    return held;
  }

  /// The width the scroll was last laid out at.
  double? _laidWidth;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Turned on its side (or into a split screen), the text reflows: the
    // paragraph at the top stays there, as for a new text size.
    final width = MediaQuery.sizeOf(context).width;
    if (_laidWidth != null && width != _laidWidth && !_inPages) _keepAnchor();
    _laidWidth = width;
  }

  void _onCatalog() {
    if (mounted) setState(() {});
  }

  ListenController get _listen => _listenFor();

  /// The sheet's controller. Over Now Playing [autoScroll] is not offered:
  /// the page it moves is behind it, so Start stopped the voice and moved
  /// nothing.
  ListenController _listenFor({bool autoScroll = true}) => ListenController(
        prefs: _prefs,
        language: _reader.language,
        bookId: _book.id,
        // The book's reading rules, opened from the sheet, go by its title.
        bookTitle: _book.metadata.title,
        onChanged: _reader.settingsChanged,
        sleep: _reader.sleep,
        onSleep: _reader.setSleep,
        onPreview: _previewVoice,
        isPlaying: () =>
            _player.state.value == PlayState.playing || _player.state.value == PlayState.loading,
        isPdf: _isPdf,
        pdfPath: _isPdf ? widget.sourcePath : null,
        pdfPage: () => _pdfShown ?? (_l.hasPages && !_l.isEmpty ? _l.unitPage[_cursor.value.clamp(0, _l.units.length - 1)] : 0),
        scanned: widget.scanned,
        pdfColumns: _columnsHere ? widget.pdfColumns : null,
        onColumns: _columnsHere ? _readAgainIn : null,
        pagesAlways: _scan,
        narration: _l.book.narration != null,
        light: _light,
        autoScroll: _l.isEmpty || !autoScroll ? null : _auto,
        characters: _people.isEmpty ? null : _peopleNote,
        onCharacters: _people.isEmpty ? null : _openPeople,
      );

  /// Columns can be changed here: a PDF whose text is its own, opened
  /// through BookLoader (from the library or from its page).
  bool get _columnsHere =>
      _isPdf && !widget.scanned && widget.pdfColumns != null && widget.reopen != null && widget.store != null;

  /// Set while the book is read again.
  bool _readingAgain = false;

  /// Columns changed under the Read settings: the PDF's text read again from
  /// its file, as its page's Columns does, and the reader built anew on it
  /// at the place carried across. The voice stops first and its place is
  /// saved, so that place is the one carried; it reads on after if it was
  /// reading. A file that cannot be read again leaves the book as it was.
  Future<void> _readAgainIn(PdfColumns columns) async {
    final store = widget.store;
    final reopen = widget.reopen;
    if (store == null || reopen == null || _readingAgain || columns == widget.pdfColumns) return;
    _readingAgain = true;
    final playing = _player.state.value == PlayState.playing || _player.state.value == PlayState.loading;
    _auto.stop();
    _snack('Reading the book again…');
    try {
      if (_player.state.value != PlayState.idle) await _player.stop();
      await _reader.persist();
      await readPdfAgain(store, _book.id, columns);
      if (!mounted) return;
      _snack(pdfReadAgainSaid(columns));
      await reopen(play: playing);
    } on Object catch (e) {
      debugPrint('Reading the PDF again failed: $e');
      _snack(pdfNotReadAgainSaid(e));
    } finally {
      _readingAgain = false;
    }
  }

  /// Say the sentence under the cursor in [voiceName], so a voice is judged
  /// on this book's own text.
  Future<void> _previewVoice(String voiceName) async {
    if (_player.state.value != PlayState.idle) await _player.stop();
    final u = _cursor.value.clamp(0, math.max(0, _l.units.length - 1)).toInt();
    var text = _l.isEmpty ? '' : _l.units[u].text;
    if (text.length < 40 && !_l.isEmpty && u + 1 < _l.units.length) {
      text = '$text ${_l.units[u + 1].text}';
    }
    if (text.trim().isEmpty) text = 'This is how I will sound reading your book.';
    if (text.length > 220) text = '${text.substring(0, text.lastIndexOf(' ', 220).clamp(80, 220))}.';
    try {
      await speakSample(
        voiceName: voiceName,
        text: text,
        settings: _prefs.settingsFor(voiceName, book: _book.id),
        engineId: _prefs.engineId ?? _catalog.engineId,
      );
    } on Object catch (e) {
      debugPrint('Voice sample failed: $e');
      _snack('That voice could not play a sample. Try another.');
    }
  }

  // --------------------------------------------------------------- cursor

  /// On pages, the page turns as the voice reads onto the next, not when
  /// the sentence the last line begins is reached (half a page early in a
  /// long sentence).
  void _onWord() {
    final w = _player.word.value;
    if (!_inPages || _detached.value || _reader.quiet || w.start < 0 || w.unit != _cursor.value) return;
    _paged.showUnit(w.unit, at: w.start);
  }

  /// Scroll so the sentence being read is in view, unless it already is.
  void _reveal(int unit, {bool force = false}) {
    if (_inPages) {
      // Listening, the page is the one the voice is reading on (a sentence
      // runs over a page's foot); otherwise the sentence's own.
      final w = _player.word.value;
      _paged.showUnit(unit, at: _listening ? (w.unit == unit && w.start >= 0 ? w.start : 0) : null);
      return;
    }
    if (_l.isEmpty || !_scroll.isAttached) return;
    final u = unit.clamp(0, _l.units.length - 1);
    final item = _l.unitItem[u];
    ItemPosition? shown;
    for (final p in _positions.itemPositions.value) {
      if (p.index == item) shown = p;
    }
    // The sentence is kept in the upper part of the screen, followed a
    // little at a time: waited for until it reached the foot, a follow moved
    // three quarters of the screen in a third of a second, which reads as
    // dropped frames even when none are.
    var alignment = 0.18;
    if (shown != null) {
      final height = shown.itemTrailingEdge - shown.itemLeadingEdge;
      if (height > 0.75) {
        // A paragraph taller than most of the screen is followed sentence by
        // sentence: where the sentence sits is estimated from its place in
        // the paragraph's text. (Following the paragraph left the voice
        // below the fold until the next one.)
        final text = _l.items[item].block?.text ?? '';
        final frac = text.isEmpty ? 0.0 : (_l.unitOffset[u] / text.length).clamp(0.0, 1.0);
        final at = shown.itemLeadingEdge + frac * height;
        if (!force && at >= 0.05 && at <= 0.75) return;
        alignment = 0.18 - frac * height;
      } else if (!force && shown.itemLeadingEdge >= 0.0 && shown.itemTrailingEdge <= 0.62) {
        return;
      }
    }
    _programmaticScroll = true;
    final duration = Motion.of(context, Motion.follow);
    // Motion turned down: go straight there.
    if (duration == Duration.zero) {
      _scroll.jumpTo(index: item, alignment: alignment);
      _programmaticScroll = false;
      return;
    }
    // Far away (not laid out): the list's own long scroll cross-fades two
    // copies of the text, and a plain jump is a cut. Travel instead.
    if (shown == null) {
      unawaited(_travel(item, alignment).whenComplete(() => _programmaticScroll = false));
      return;
    }
    // Timed by how far it goes: a short move is not rushed, a long one not
    // slow. Begun on the next frame, not the one the new sentence is drawn
    // on, so the two do not share a frame.
    final px = (shown.itemLeadingEdge - alignment).abs() * _viewport;
    final ms = (duration.inMilliseconds * 0.8 + px * 0.4).clamp(280.0, 700.0).round();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.isAttached) {
        _programmaticScroll = false;
        return;
      }
      unawaited(_scroll
          .scrollTo(index: item, alignment: alignment, duration: Duration(milliseconds: ms), curve: Curves.easeInOutSine)
          .whenComplete(() => _programmaticScroll = false));
    });
  }

  /// A long way to [item]: it scrolls there the way a short way does, up
  /// to a voice above what is on screen and down to one below. The text fades
  /// out for a moment while the page jumps to a screen short of the sentence,
  /// on the side it is coming from, then it scrolls the rest of the way by
  /// distance as the text comes back. (The list cannot scroll through the
  /// hundreds of paragraphs between, and asked to scroll to one it has not
  /// laid out, it cross-faded two copies of the text.)
  Future<void> _travel(int item, double alignment) async {
    final shown = _positions.itemPositions.value;
    final up = shown.isNotEmpty && shown.map((p) => p.index).reduce(math.min) > item;
    final way = up ? -1.0 : 1.0;
    _veiled.value = true;
    await Future<void>.delayed(_veil);
    if (!mounted || !_scroll.isAttached) return;
    _scroll.jumpTo(index: item, alignment: alignment + way);
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !_scroll.isAttached) return;
    _veiled.value = false;
    await _offsets.animateScroll(
      offset: way * _viewport,
      duration: Motion.of(context, Motion.travel),
      curve: Motion.out,
    );
  }

  static const _veil = Duration(milliseconds: 120);

  /// Track the chapter at the top of the screen as the page moves.
  void _onPositions() {
    if (_l.isEmpty) return;
    // Auto-scroll stops as the next chapter reaches the middle of the
    // screen: the end of this one is still there to finish.
    if (_autoMoving && !_inPages && !_pdfBook) {
      final at = _chapterAt(0.5);
      if (at != null && at > _autoChapter) _autoEnd(book: false);
    }
    ItemPosition? top;
    for (final p in _positions.itemPositions.value) {
      // What crosses a line a fifth of the way down (below the top bar).
      if (p.index >= _l.items.length || p.itemTrailingEdge <= 0.2) continue;
      if (top == null || p.index < top.index) top = p;
    }
    if (top == null) return;
    final c = _l.items[top.index].chapter;
    if (c == _viewChapter.value) return;
    _viewChapter.value = c;
    // Fetch ahead of where the reader is looking, too.
    if (_detached.value) widget.onChapterChanged?.call(_l.chapters[c]);
  }

  void _syncPlayerWithBars() {
    _playerExpanded.value = (_inPages ? _chrome : _scrollBars).value;
  }

  void _playerOnScroll(ScrollNotification n) {
    if (n is! ScrollUpdateNotification || n.dragDetails == null ||
        n.metrics.axis != Axis.vertical || (n.scrollDelta ?? 0).abs() < 2) {
      return;
    }
    final shown = n.scrollDelta! < 0;
    if (_playerExpanded.value != shown) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _playerExpanded.value = shown;
      });
    }
  }

  bool _onScrollNotification(ScrollNotification n) {
    _playerOnScroll(n);
    // The page following the voice is no fling: a tap then is a tap for
    // the bars, not one taken up by stopping it.
    if (n is ScrollUpdateNotification && !_programmaticScroll) _lastMove = DateTime.now();
    if (n is ScrollUpdateNotification && n.dragDetails != null) _reader.lastScroll = DateTime.now();
    // For auto-scroll: whether the book's end is reached, and the page
    // scrolled by hand (it holds it, and goes on after).
    if (n is ScrollUpdateNotification || n is ScrollEndNotification) _atListEnd = n.metrics.extentAfter < 1;
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _scrollingByHand = true;
      _autoHalt();
    }
    if (n is ScrollEndNotification) {
      _scrollingByHand = false;
      if (!_autoMoving) _autoGoOnLater();
    }
    if (n is ScrollStartNotification) _eyesTimer?.cancel();
    if (n is ScrollStartNotification && n.dragDetails != null && !_programmaticScroll) {
      // Listening, a scroll is a look around: the voice keeps its place.
      // Reading by eye, the place goes where the reader does.
      if (_looking) {
        _detached.value = true;
      } else {
        _eyes = true;
      }
    }
    if (n is ScrollEndNotification && _eyes) {
      _eyesTimer?.cancel();
      _eyesTimer = Timer(const Duration(milliseconds: 250), _placeFromEyes);
    }
    if (n is ScrollEndNotification) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncBookmarkHere();
      });
    }
    return false;
  }

  /// Reading without the voice: the sentence at the top of what is being
  /// read becomes the place, saved as it would be by the voice. Before,
  /// only the voice moved it, and a book read by scrolling reopened where
  /// it was last heard.
  void _placeFromEyes() {
    _eyes = false;
    if (!mounted || _looking || _l.isEmpty) return;
    final u = _unitAtEyes();
    if (u != null) _reader.moveQuietly(u);
  }

  /// The sentence crossing a line just under the top bar, where the eye
  /// starts reading; in a long paragraph, estimated from its share of it.
  int? _unitAtEyes() {
    if (_l.isEmpty) return null;
    const line = 0.12;
    ItemPosition? at, below;
    for (final p in _positions.itemPositions.value) {
      if (p.index >= _l.items.length) continue;
      if (p.itemLeadingEdge <= line && p.itemTrailingEdge > line) at = p;
      if (p.itemLeadingEdge > line && (below == null || p.index < below.index)) below = p;
    }
    final p = at ?? below;
    if (p == null) return null;
    final item = _l.items[p.index];
    if (p != at || item.unitCount == 0) return item.firstUnit.clamp(0, _l.units.length - 1);
    final text = item.block?.text ?? '';
    final frac = ((line - p.itemLeadingEdge) / (p.itemTrailingEdge - p.itemLeadingEdge)).clamp(0.0, 1.0);
    final offset = (frac * text.length).round();
    var unit = item.firstUnit;
    for (var u = item.firstUnit; u < item.firstUnit + item.unitCount; u++) {
      if (_l.unitOffset[u] <= offset) unit = u;
    }
    return unit;
  }

  /// A page came to rest. Turned by hand while listening, it is a look
  /// around; while reading, the place goes with it.
  void _onPage(int unit, {required bool byHand}) {
    _pageUnit = unit;
    _viewChapter.value = _l.chapterOfUnit(unit);
    _syncBookmarkHere();
    if (!byHand) return;
    if (_prefs.pages && _chrome.value) _chrome.value = false;
    _reader.lastScroll = DateTime.now();
    if (_looking) {
      _detached.value = true;
      // Fetch ahead of where the reader is looking, as on the scroll.
      widget.onChapterChanged?.call(_l.units[unit].sectionIndex);
    } else {
      _reader.moveQuietly(unit);
    }
    _autoNewPage();
  }

  /// A PDF's page turned to: as a text page is (see [_onPage]).
  void _onPdfPage(int page, {required bool byHand}) {
    _pdfShown = page;
    _pdfTurned = true;
    if (!byHand || _l.isEmpty) return;
    _reader.lastScroll = DateTime.now();
    if (_looking) {
      _detached.value = true;
    } else {
      _reader.moveQuietly(_l.unitForPage(page));
    }
    _autoNewPage();
  }

  /// Press and hold on a PDF's real page: what to do there, not a reading
  /// from its top at once. The page's picture does not say which sentence
  /// lies where, so one is picked on the text, at that page, where holding
  /// a sentence offers all it does.
  Future<void> _onHoldPage(int page) async {
    if (!mounted || _l.isEmpty) return;
    final unit = _l.unitForPage(page);
    final picked = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      useSafeArea: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader('Page ${page + 1}'),
            SheetAction(
              icon: Icons.play_arrow_rounded,
              label: 'Read from the top of this page',
              onTap: () => Navigator.pop(ctx, 'read'),
            ),
            SheetAction(
              icon: Icons.notes_rounded,
              label: 'Pick a sentence on this page',
              detail: 'Shown as text: hold a sentence to read from it or keep it; hold a name to ask who or what it is',
              onTap: () => Navigator.pop(ctx, 'text'),
            ),
            const SizedBox(height: Gap.s),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    switch (picked) {
      case 'read':
        await _reader.goTo(unit, play: true);
      case 'text' when _scan:
        await _askOcr();
      case 'text':
        _auto.stop();
        setState(() => _prefs.pdfPages = false);
        _prefs.save();
        // Listening, the voice reads on where it is; the text shows this page.
        if (_looking) {
          _detached.value = true;
        } else {
          _reader.moveQuietly(unit);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _reveal(unit, force: true);
        });
    }
  }

  /// Press and hold on a page: the sentence and the word under the finger.
  void _onHoldAt(int item, int offset) {
    final it = _l.items[item];
    var unit = it.firstUnit;
    for (var u = it.firstUnit; u < it.firstUnit + it.unitCount; u++) {
      if (_l.unitOffset[u] <= offset) unit = u;
    }
    unawaited(_onLongPress(unit, wordAt(it.block?.text ?? '', offset)));
  }

  /// The player's height, so a pill or a message shows above it instead of
  /// over it.
  final _barKey = GlobalKey();

  /// Where messages float over this page (see [SnackFloor]): above the
  /// player while it is shown, at the foot while the bars are away (pages
  /// put them away too). Kept up to date as they come and go, so a message
  /// already up goes with them; Now Playing has its own (over its
  /// scrubber), and a message moves to it and back as it opens and closes.
  final _snackFloor = ValueNotifier<EdgeInsets?>(null);
  bool _floorDue = false;

  void _placeSnacks() {
    if (!mounted) return;
    final box = _barKey.currentContext?.findRenderObject() as RenderBox?;
    final height = box != null && box.hasSize ? box.size.height : 0.0;
    _snackFloor.value = height <= 0 ? null : EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.l + height);
  }

  /// Now, and again once the bars have been laid out (one put away may not
  /// have been, the first time it comes back).
  void _placeSnacksSoon() {
    _placeSnacks();
    _placeSnacksLater();
  }

  /// Once this frame is laid out.
  void _placeSnacksLater() {
    if (_floorDue) return;
    _floorDue = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _floorDue = false;
      _placeSnacks();
    });
  }

  void _snack(String text) {
    if (mounted) showSnack(context, text);
  }

  // -------------------------------------------------------------- journal

  /// The pen on the player: this book's journal, stamped with where the
  /// voice reads (or the place, when it does not).
  void _write({JournalStamp Function()? stamp}) {
    _auto.stop();
    unawaited(openJournal(
      context,
      bookId: _book.id,
      bookTitle: _book.metadata.title,
      stampNow: stamp ?? _stampNow,
      language: _reader.language,
      // Speaking into it: the book waits, and reads on from where it was.
      hold: () async {
        if (!_player.isPlaying) return null;
        await _player.pause(now: true);
        return () {
          if (mounted) unawaited(_player.play(_cursor.value));
        };
      },
    ));
  }

  bool _interviewing = false;

  /// Interview me about the chapter just read ([done]): the reading waits,
  /// the journal's questions are asked in the reading voice and answered
  /// aloud, the answers kept in the journal; then the reading goes on.
  Future<void> _interview(JournalStamp done) async {
    if (_interviewing) return;
    _interviewing = true;
    try {
      if (!await tellOfDictation(context) || !mounted) return;
      final reading = _player.isPlaying;
      if (reading) await _player.pause(now: true);
      if (!mounted) return;
      final answers = await runInterview(
        context,
        questions: journalQuestionsOf(_prefs),
        chapter: done.number ?? done.chapter + 1,
        say: _sayOnly,
        hush: () => unawaited(_svc.stopPlayback()),
        language: _reader.language,
      );
      if (answers != null && answers.isNotEmpty) {
        await JournalStore.instance.put(JournalEntry(
          id: JournalStore.newId(),
          bookId: _book.id,
          bookTitle: _book.metadata.title,
          created: DateTime.now().toUtc(),
          stamp: done,
          answers: answers,
        ));
        if (mounted) showSnack(context, 'Kept in your journal');
      }
      if (reading && mounted) await _player.play(_cursor.value);
    } finally {
      _interviewing = false;
    }
  }

  /// [text] said in the reading voice, the book's own reading left alone.
  Future<void> _sayOnly(String text) async {
    for (final piece in spokenPieces(text)) {
      if (!mounted) return;
      await speakSample(
        voiceName: _listen.voiceName ?? '',
        text: piece,
        settings: _prefs.settingsFor(_listen.voiceName, book: _book.id),
        engineId: _prefs.engineId ?? _catalog.engineId,
      );
    }
  }

  /// Where the story is now: the voice's sentence (in the chapters it reads
  /// in the background, when the page shows others), else the place.
  JournalStamp _stampNow() {
    final v = _voiceElsewhere;
    if (v != null) {
      return stampAt(v.layout, v.unit,
          numberOf: (c) => chapterNumberOf(v.layout.chapterTitle(c))?.floor() ?? c + 1);
    }
    return stampAt(_l, _cursor.value, numberOf: _chapterNumber);
  }

  /// The chapter the voice was last in, for [_chapterEnd].
  int? _voiceChapter;

  /// The voice read into the next chapter: with "Ask at a chapter's end"
  /// on, a quiet offer to write about the one just finished. The voice
  /// reads on; the offer goes by itself.
  void _chapterEnd() {
    if (_l.isEmpty) return;
    final c = _l.chapterOfUnit(_cursor.value);
    final was = _voiceChapter;
    _voiceChapter = c;
    if (was != null && c != was && _talkable) unawaited(MemoryService.instance.keepUp(_book.id));
    if (was == null || c != was + 1 || !_player.isPlaying || !mounted) return;
    final last = _l.chapterFirstUnit[c] - 1;
    final done = stampAt(_l, last, numberOf: _chapterNumber);
    // The chapter just heard, closed quietly on the player for a moment.
    _chapterNote.value = 'END OF CHAPTER ${done.number ?? done.chapter + 1}';
    _chapterNoteTimer?.cancel();
    _chapterNoteTimer = Timer(const Duration(milliseconds: 2600), () => _chapterNote.value = null);
    if (!_prefs.journalAsk && !_prefs.journalInterview) return;
    // Interview me: asked aloud, answered aloud. Only with the book on the
    // screen: the microphone is not heard from the background.
    if (_prefs.journalInterview && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
      unawaited(_interview(done));
      return;
    }
    if (!_prefs.journalAsk) return;
    showSnack(
      context,
      'Write about chapter ${done.number}?',
      actionLabel: 'Write',
      onAction: () => _write(stamp: () => done),
    );
  }

  // ----------------------------------------------------- keep and share

  /// Keep sentence [unit] (the one being read by default) as a quote or a
  /// bookmark. The message offers Undo, for a save made by mistake.
  Future<Mark?> _save(MarkKind kind, {int? unit, int span = 1, String? note, bool hint = false}) async {
    if (_l.isEmpty) return null;
    final u = (unit ?? _cursor.value).clamp(0, _l.units.length - 1);
    final end = (u + span).clamp(u + 1, _l.units.length);
    final text = [for (var i = u; i < end; i++) _l.units[i].text].join(' ');
    final mark = await MarkStore.instance.add(
      bookId: _book.id,
      bookTitle: _book.metadata.title,
      kind: kind,
      at: cursorOf(_l.units[u]),
      span: end - u,
      text: text,
      chapter: _l.chapterTitle(_l.chapterOfUnit(u)),
      note: note,
    );
    if (!mounted) return mark;
    final said = kind == MarkKind.quote
        ? 'Saved to your quotes.'
        : hint
            ? 'Bookmarked. Hold the bookmark button to see them all.'
            : 'Bookmarked.';
    showSnack(
      context,
      said,
      actionLabel: 'Undo',
      onAction: () => unawaited(MarkStore.instance.remove(mark.id)),
    );
    return mark;
  }

  void _share(Mark mark) =>
      unawaited(showQuoteShare(context, mark, cover: _cover, author: _book.metadata.authorLine));

  /// [word], met in [sentence] at [unit], kept in Vocabulary to learn. Not
  /// a secret book's: Vocabulary is open to anyone with the phone.
  Future<VocabWord?> _keepWord(int unit, String word, String sentence) async {
    if (widget.store?.isSecret(_book.id) ?? false) return null;
    return VocabularyStore.instance.add(
      rawWord: word,
      sentence: sentence,
      bookId: _book.id,
      bookTitle: _book.metadata.title,
      at: cursorOf(_l.units[unit]),
    );
  }

  /// Press and hold on the text: what can be done with that sentence.
  Future<void> _onLongPress(int unit, String word) async {
    if (!mounted || _l.isEmpty) return;
    unawaited(HapticFeedback.selectionClick());
    // Where the finger holds the word: what it opens comes from there.
    final from = TapOrigin.recent;
    // Look up may be next: the reader's dictionaries opened meanwhile.
    if (word.isNotEmpty) unawaited(Dictionaries.instance.warm());
    final sentence = _l.units[unit].text;
    final web = _reader.entry?.plugin != null;
    final store = widget.store;
    final memoryPath = store == null ? null : MemoryDb.pathIn(store.bookDir(_book.id));
    final memory = memoryPath != null && MemoryDb.existsAt(memoryPath);
    // The sentences near it, to tell a name from a word that only opens its
    // sentence with a capital.
    final around = [
      for (var i = math.max(0, unit - 300); i < math.min(_l.units.length, unit + 301); i++)
        if (i != unit) _l.units[i].text,
    ];
    // A word that looks like no name may still be one the memory knows
    // ("the guild"): the menu opens at once, its index is asked meanwhile,
    // and the row comes in if so.
    final ask = NameAsk(memoryPath != null &&
            memory &&
            word.isNotEmpty &&
            !namesSomething(guessPhrase(sentence, word), around: around)
        ? () => memoryNamesOff(memoryPath, word, sentence)
        : null);
    final picked = await showSentenceActions(
      context,
      sentence: sentence,
      word: word,
      web: web,
      ai: _talkable,
      memory: memory,
      around: around,
      known: ask.known,
      onSaveAsAudio: () => unawaited(showSaveAsAudio(
        context,
        layout: _l,
        bookId: _book.id,
        title: _book.metadata.title,
        author: _book.metadata.authorLine,
        cover: _cover,
        chapter: _l.chapterOfUnit(unit),
        reading: _player,
        wholeBook: !web,
        secret: widget.store?.isSecret(_book.id) ?? false,
      )),
    );
    ask.close();
    if (picked == null || !mounted) return;
    switch (picked) {
      case 'read':
        await _reader.goTo(unit, play: true);
      case 'explain':
        await _talk(first: 'Explain this, as it stands in the story here: "$sentence"');
      case 'who':
        final secret = store?.isSecret(_book.id) ?? false;
        await showNameCard(
          context,
          memoryPath: memoryPath,
          word: word,
          sentence: sentence,
          line: _talkLine(),
          // A secret book's title is not put in a web search.
          searchTitle: secret ? null : _book.metadata.title,
          onLook: _lookAtPlace,
          onAsk: _talkable ? (q) => unawaited(_talk(first: q)) : null,
          openUrl: _svc.openUrl,
        );
      case 'quote':
        // Widen it to the sentences around, add a note, then keep it.
        final choice = await showQuoteSheet(context, layout: _l, unit: unit);
        if (choice != null && mounted) {
          await _save(MarkKind.quote, unit: choice.first, span: choice.count, note: choice.note);
        }
      case 'share':
        final mark = await _save(MarkKind.quote, unit: unit);
        if (mark != null && mounted) _share(mark);
      case 'bookmark':
        await _save(MarkKind.bookmark, unit: unit);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: sentence));
        _snack('Copied.');
      case 'lookup':
        // Kept to learn, with where it was met (vocabulary.dart), as the
        // dictionary opens: it does not wait on the file. TomeVoice's own
        // dictionaries answer first; the phone's apps are a tap from there.
        unawaited(_keepWord(unit, word, sentence));
        await lookUpWord(context, word, say: _snack, from: from);
      case 'vocab':
        final kept = await _keepWord(unit, word, sentence);
        if (kept != null && mounted) {
          showSnack(
            context,
            '"${kept.word}" is in your Vocabulary.',
            actionLabel: 'Undo',
            onAction: () => unawaited(VocabularyStore.instance.remove(kept.word)),
          );
        } else if (mounted && (widget.store?.isSecret(_book.id) ?? false)) {
          _snack("A secret book's words are not kept, so Vocabulary never shows them.");
        }
      case 'translate':
        if (!await _svc.translate(sentence) && mounted) _snack('No app on this phone translates. Google Translate can.');
      case 'say':
        await showSayDialog(
          context,
          word: word,
          bookId: _book.id,
          bookTitle: _book.metadata.title,
          sentence: sentence,
          preview: (text) async {
            await _player.stop();
            return speakSample(
              voiceName: _listen.voiceName ?? '',
              text: text,
              settings: _prefs.settingsFor(_listen.voiceName),
              engineId: _prefs.engineId ?? _catalog.engineId,
            );
          },
        );
      case 'skip':
        final plugin = _reader.entry?.plugin;
        if (plugin == null) {
          // A book's: the voice passes over such lines, the page keeps them.
          if (await showSkipDialog(context, line: sentence, bookId: _book.id, bookTitle: _book.metadata.title) && mounted) {
            _snack('Lines like that are not read aloud now.');
          }
          return;
        }
        final name = (await SourceEngine.instance.store.installedById(plugin))?.name ?? plugin;
        if (!mounted) return;
        if (await showSkipDialog(context, line: sentence, plugin: plugin, siteName: name)) {
          _snack('Lines like that are left out now.');
        }
    }
  }

  // ---------------------------------------------------------------- search

  void _openSearch() {
    if (_l.isEmpty) return;
    unawaited(showBookSearch(
      context,
      layout: _l,
      chapter: _l.chapterOfUnit(_cursor.value),
      onPick: (hits, i, query) {
        // A jump elsewhere in the book ends auto-scroll there.
        _auto.stop();
        setState(() {
          _hits = hits;
          _hit = i;
          _hitQuery = query;
        });
        if (_inPages) _chrome.value = true;
        _goOrLook(hits[i].unit);
      },
    ));
  }

  void _stepHit(int delta) {
    if (_hits.isEmpty) return;
    _auto.stop();
    setState(() => _hit = (_hit + delta) % _hits.length);
    if (_looking) {
      _lookAt(_hits[_hit].unit);
    } else {
      unawaited(_reader.goTo(_hits[_hit].unit));
    }
  }

  /// Somewhere picked in the book (a chapter in Contents, a bookmark, a
  /// passage found): in a book being listened to, only looked at, as the
  /// same picked from the book's page is; the voice reads on (or waits
  /// paused) at its place, and Back to reading returns to it. Only Read
  /// from here moves it. A book read only by eye goes there.
  void _goOrLook(int unit) {
    if (_looking) {
      _lookAt(unit);
    } else {
      _detached.value = false;
      _reader.jump(unit);
    }
  }

  /// Show [unit] without moving the place: a look around.
  void _lookAt(int unit) {
    if (_l.isEmpty) return;
    final u = unit.clamp(0, _l.units.length - 1);
    _detached.value = true;
    _viewChapter.value = _l.chapterOfUnit(u);
    // A PDF's real pages: the page it is on.
    if (_showPages) {
      _pdf.show(u);
      return;
    }
    if (_inPages) {
      _paged.showUnit(u, animate: false);
      return;
    }
    if (!_scroll.isAttached) return;
    _programmaticScroll = true;
    _scroll.jumpTo(index: _l.unitItem[u], alignment: 0.12);
    _programmaticScroll = false;
  }

  // ---------------------------------------------------------- auto-scroll

  /// Moving now: a stretch of the scroll under way, or a page's wait
  /// counting down. [_autoRun] counts the stretches, so one a halt ended is
  /// not followed by the next.
  bool _autoMoving = false;
  int _autoRun = 0;

  /// Auto-scroll on, as last heard (see [_onAuto]), and only just started:
  /// then it sets off even with TalkBack on, which otherwise never starts it
  /// by itself.
  bool _autoOn = false;
  bool _autoFresh = false;

  /// What holds it a moment: fingers on the page, the page scrolled by
  /// hand, another screen or a sheet in front of it; and TalkBack.
  int _touches = 0;
  bool _scrollingByHand = false;
  bool _front = true;
  bool _talkBack = false;

  /// The wait before it goes on, and a page's wait in pages.
  Timer? _autoWait;
  Timer? _autoPage;

  /// The chapter in the middle of the screen as it set off (it stops as the
  /// next one gets there), and whether the scroll is at the book's end.
  int _autoChapter = 0;
  bool _atListEnd = false;

  /// The pages it last turned from: shown still, the turn went nowhere.
  (int, int)? _autoTurnedFrom;

  /// A PDF's real page shown, whether its last turn arrived, and whether
  /// they lie two to a spread.
  int? _pdfShown;
  bool _pdfTurned = true;
  bool _pdfSpread = false;

  /// How far one stretch goes before the next begins.
  static const _stretch = Duration(seconds: 2);

  /// There is a page for it to move: a PDF's real pages, scrolled, are
  /// pictures it cannot scroll (in pages, it turns them).
  bool get _autoCan => !_l.isEmpty && (!_showPages || _prefs.pages);

  /// Free to move: on and not held, the page in front with nothing else
  /// moving it, the voice silent, and in pages their bars put away.
  bool get _autoFree =>
      mounted &&
      _auto.on &&
      !_auto.held &&
      _autoCan &&
      _front &&
      !_away &&
      !_listening &&
      _touches == 0 &&
      !_scrollingByHand &&
      !_programmaticScroll &&
      !(_inPages && _chrome.value);

  /// Auto-scroll started or stopped, held or gone on, or given a new speed.
  void _onAuto() {
    if (_auto.on != _autoOn) {
      _autoOn = _auto.on;
      _reader.autoReading = _autoOn;
      if (_autoOn) {
        _autoBegin();
      } else {
        _autoHalt();
        _autoPlace();
        // Saved every half minute while it moved: now, where it stopped.
        unawaited(_reader.persist());
      }
      if (mounted) setState(() {});
      return;
    }
    if (!_autoOn) return;
    // Held, gone on, or a new speed: from here, at once.
    _autoHalt();
    if (!_auto.held) _autoMove();
  }

  /// Started: the voice stops if it was reading (one of them moves the page
  /// at a time), the bars go for reading alone, and the page moves a moment
  /// later, once the sheet it was started from has gone. A search's
  /// matches and the way back after a jump go: it reads on from here.
  void _autoBegin() {
    _autoFresh = true;
    _reader.returnTo = null;
    _hits = const [];
    if (_listening) unawaited(_player.stop());
    if (_inPages) {
      _chrome.value = false;
    } else {
      _scrollBars.value = false;
    }
    _autoGoOnLater(soon: true);
  }

  /// Another screen or a sheet over the page holds it; gone, it goes on.
  void _onFront(bool front) {
    _front = front;
    if (!_auto.on) return;
    if (front) {
      _autoGoOnLater(soon: _autoFresh);
    } else {
      _autoHalt();
    }
  }

  /// In pages, their bars brought up hold it; put away, it goes on.
  void _onChrome() {
    if (!_auto.on || !_inPages) return;
    if (_chrome.value) {
      _autoHalt();
    } else {
      _autoGoOnLater();
    }
  }

  /// A finger on the page holds it; it goes on a moment after the last is
  /// lifted.
  void _autoTouch(bool down) {
    _touches = math.max(0, _touches + (down ? 1 : -1));
    if (!_auto.on) return;
    if (_touches > 0) {
      _autoHalt();
    } else {
      _autoGoOnLater();
    }
  }

  /// [child], a page whose touches hold auto-scroll.
  Widget _heldByTouch(Widget child) => Listener(
        onPointerDown: (_) => _autoTouch(true),
        onPointerUp: (_) => _autoTouch(false),
        onPointerCancel: (_) => _autoTouch(false),
        child: child,
      );

  /// Go on a moment after what held it: the last finger lifted, a scroll by
  /// hand come to rest, a sheet closed, the app back. With TalkBack on it
  /// never goes on by itself (the page would move from under the reader's
  /// finger): it waits for the pill's Go on, unless just started.
  void _autoGoOnLater({bool soon = false}) {
    if (!mounted || !_auto.on || _auto.held || _autoMoving) return;
    if (_talkBack && !_autoFresh) {
      _autoHalt();
      _auto.hold();
      return;
    }
    _autoWait?.cancel();
    _autoWait = Timer(Duration(milliseconds: soon ? 600 : 1500), _autoMove);
  }

  /// Move on, if nothing holds it: the next stretch of the scroll, or the
  /// next page's wait. [onward]: straight on from the stretch before.
  void _autoMove({bool onward = false}) {
    _autoWait?.cancel();
    if (_auto.on && !_autoCan) {
      // Nothing here it can move now (a PDF's real pages, scrolled).
      _auto.stop();
      return;
    }
    if (!_autoFree || _autoMoving) return;
    _autoFresh = false;
    if (_inPages || _pdfBook) {
      _autoMoving = true;
      _autoPage = Timer(Duration(seconds: _auto.seconds), _autoTurn);
      return;
    }
    if (!onward) _autoChapter = _chapterAt(0.5) ?? _l.chapterOfUnit(_cursor.value);
    _autoStretch();
  }

  /// One stretch of the steady scroll, the next begun as it ends: the
  /// reader's lines a minute in the page's own line height, so a bigger
  /// text or more spacing keeps the same pace through the words. The place
  /// follows the eyes after each, as it does a scroll by hand.
  void _autoStretch() {
    if (!_scroll.isAttached) return;
    final run = ++_autoRun;
    _autoMoving = true;
    final line = _style.look.textScaler.scale(_prefs.textSize) * _prefs.lineHeight;
    final distance = _auto.lines * line * _stretch.inMilliseconds / 60000;
    unawaited(_offsets.animateScroll(offset: distance, duration: _stretch).whenComplete(() {
      if (!mounted || run != _autoRun) return;
      _autoMoving = false;
      _autoPlace();
      if (_atListEnd) {
        _autoEnd(book: true);
      } else {
        _autoMove(onward: true);
      }
    }));
  }

  /// Stop moving for now: a touch, a sheet over the page, the app away.
  void _autoHalt() {
    _autoWait?.cancel();
    _autoPage?.cancel();
    if (!_autoMoving) return;
    _autoMoving = false;
    _autoRun++;
    // A scroll of nothing ends the stretch where it is (unless another
    // scroll, the voice's or a jump's, has the page already).
    if (!_inPages && !_pdfBook && _scroll.isAttached && !_programmaticScroll) {
      unawaited(_offsets.animateScroll(offset: 0, duration: const Duration(milliseconds: 1)));
    }
  }

  /// A page come to rest, turned by a hand or by auto-scroll: the wait for
  /// the next begins again from here.
  void _autoNewPage() {
    _autoTurnedFrom = null;
    if (!_auto.on) return;
    _autoHalt();
    _autoMove();
  }

  /// A page's wait is up: on to the next, unless this is the chapter's last
  /// page (or the book's), where it stops.
  void _autoTurn() {
    _autoMoving = false;
    if (!_autoFree) return;
    if (_pdfBook) {
      // The turn before went nowhere: the last page.
      if (!_pdfTurned) {
        _autoEnd(book: true);
        return;
      }
      final page = _pdfShown ?? (_l.hasPages ? _l.unitPage[_cursor.value.clamp(0, _l.units.length - 1)] : 0);
      final next = _l.unitForPage(page + (_pdfSpread ? 2 : 1));
      if (_l.hasPages &&
          _l.unitPage[next] > page &&
          _l.chapterOfUnit(next) > _l.chapterOfUnit(_l.unitForPage(page))) {
        _autoEnd(book: false);
        return;
      }
      _pdfTurned = false;
      _pdf.turn(1);
    } else {
      final shown = _paged.range;
      if (shown != null) {
        final c = _l.chapterOfUnit(shown.$1);
        final last = c >= _l.chapters.length - 1;
        if (shown.$2 >= (last ? _l.units.length : _l.chapterFirstUnit[c + 1]) || shown == _autoTurnedFrom) {
          _autoEnd(book: last);
          return;
        }
        _autoTurnedFrom = shown;
        _paged.turn(1);
      }
    }
    // Waited for again from the page come to rest (see _autoNewPage); one
    // that never comes to rest is found where it was next time.
    _autoMove();
  }

  /// The place where the eyes are, as the scroll moves on (in pages, a page
  /// turned moves it, see _onPage): saved as a scroll by hand saves it, and
  /// the time counted as reading.
  void _autoPlace() {
    if (_inPages || _pdfBook || _listening || _l.isEmpty) return;
    _reader.lastScroll = DateTime.now();
    final u = _unitAtEyes();
    if (u != null && u != _cursor.value) _reader.moveQuietly(u);
  }

  /// The chapter's end, or the book's, reached: auto-scroll stops there and
  /// says so, with the way on into the next chapter.
  void _autoEnd({required bool book}) {
    _auto.stop();
    if (!mounted) return;
    if (book) {
      _snack(widget.onReachedEnd == null
          ? 'End of the book: auto-scroll stopped.'
          : 'End of the chapters here: auto-scroll stopped.');
      return;
    }
    showSnack(
      context,
      'End of chapter: auto-scroll stopped.',
      actionLabel: 'Go on',
      onAction: () {
        if (!mounted) return;
        _auto.start();
        // In pages, on to the next chapter's first page now.
        if (_inPages) {
          _paged.turn(1);
        } else if (_pdfBook) {
          _pdfTurned = false;
          _pdf.turn(1);
        }
      },
    );
  }

  /// The chapter of the paragraph crossing [line] (a share of the page's
  /// height, from its top).
  int? _chapterAt(double line) {
    for (final p in _positions.itemPositions.value) {
      if (p.index < _l.items.length && p.itemLeadingEdge <= line && p.itemTrailingEdge > line) {
        return _l.items[p.index].chapter;
      }
    }
    return null;
  }

  // ---------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    _style = PageStyle.of(context, _prefs);
    _talkBack = MediaQuery.accessibleNavigationOf(context);
    final size = MediaQuery.sizeOf(context);
    // A phone on its side: the player floats over the foot of the text as
    // one row, so the text keeps the height.
    final rail = size.width > size.height && size.height < 600;
    // Looking at another chapter while this book's voice reads (or waits)
    // in the background: the player is the voice's, its chapter and its
    // place, and its buttons move it there.
    final voice = _voiceElsewhere;
    final bar = ReaderPlayerBar(
      key: _barKey,
      layout: voice?.layout ?? _l,
      cursor: voice?.player.unit ?? _cursor,
      player: voice?.player ?? _player,
      speed: _speed,
      // A scan not read has no voice yet: OCR is what it needs.
      voiceLabel: _scan ? 'OCR to listen' : _voiceLabel(),
      sleepNote: voice == null ? _reader.sleepNote : null,
      onPlay: _reader.togglePlay,
      onPrevSentence: voice != null ? () => voice.moveTo(voice.unit - 1) : () => _reader.goTo(_cursor.value - 1),
      onNextSentence: voice != null ? () => voice.moveTo(voice.unit + 1) : () => _reader.goTo(_cursor.value + 1),
      onPrevChapter: voice != null
          ? () => voice.moveTo(voice.chapterStart(voice.layout.chapterOfUnit(voice.unit) - 1))
          : () => _reader.goChapter(-1),
      onNextChapter: voice != null
          ? () => voice.moveTo(voice.chapterStart(voice.layout.chapterOfUnit(voice.unit) + 1))
          : () => _reader.goChapter(1),
      moreAfter: voice == null && widget.onReachedEnd != null,
      progressOf: voice != null ? (u) => progressFraction(voice.layout.units, u) : widget.progressOf,
      onSeekInChapter: voice != null ? voice.moveTo : (u) => _reader.goTo(u),
      elsewhere: voice != null,
      // Looking at another chapter of this one: the bar still names the
      // voice's.
      looking: voice == null ? _detached : null,
      viewChapter: voice == null ? _viewChapter : null,
      onSpeed: () => showListenSheet(context, _listen, focus: ListenFocus.speed),
      onVoice: _scan ? () => unawaited(_askOcr()) : () => showListenSheet(context, _listen),
      onExpand: voice != null ? () => _reader.follow() : _openNowPlaying,
      dock: rail,
      expanded: _playerExpanded,
      onToggle: () {
        (_inPages ? _chrome : _scrollBars).value = true;
        _playerExpanded.value = true;
      },
      title: _book.metadata.title,
      cover: _cover,
      onSleep: () => showListenSheet(context, _listen),
      onSave: () => unawaited(_save(MarkKind.quote)),
      voice: _reader.voicePlaying,
      note: voice == null ? _chapterNote : null,
    );
    // Out to the screen's own edges, past the safe area (the camera's side,
    // the gesture bar): ending inside the screen, the haze showed a hard edge.
    final insets = _steadyInsets(context);
    // It glows from behind the player: with the player put away (a tap
    // on the page), it goes with it rather than lighting a bare edge.
    final light = ValueListenableBuilder<bool>(
      valueListenable: _inPages ? _chrome : _scrollBars,
      builder: (context, shown, glow) => AnimatedOpacity(
        opacity: shown ? 1 : 0,
        duration: Motion.of(context, Motion.standard),
        curve: Motion.out,
        child: TickerMode(enabled: shown, child: glow!),
      ),
      child: VoiceGlow(level: _player.level, state: _player.state),
    );
    // Tall enough to rise clear of the player card at a speaking voice.
    final rise = (rail ? 240 : 600) + insets.bottom;
    final glow = Positioned(
      // Made afresh with the text's fade (the phone turned, a PDF's pages
      // and back), so it keeps time with its copy there.
      key: ValueKey(('glow', rail, _showPages)),
      left: -insets.left,
      right: -insets.right,
      bottom: -insets.bottom,
      height: rise,
      child: light,
    );
    final paged = _inPages;
    final reading = paged
        ? _pagedReading(context, bar, rail, glow, insets)
        // Upright, the glow lies under the text and shows through the fade
        // at its foot.
        : _scrollReading(context, bar, rail);
    // The player may have come, gone or changed its height (pages, a phone
    // turned): messages follow it once it is laid out.
    _placeSnacksLater();
    return FrontWatch(
      onFront: _onFront,
      child: SnackFloor(
      margin: _snackFloor,
      child: PopScope(
      canPop: _hits.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _reader.leaving = true;
        if (!didPop) setState(() => _hits = const []);
      },
      child: Scaffold(
      body: _ground(
        context,
        HeldSafeArea(
          insets: insets,
          child: Stack(
                  // The glow reaches past the safe area.
                  clipBehavior: Clip.none,
                  // One shape upright and on its side, the parts not wanted
                  // left empty: with the text second here and first there,
                  // turning the phone built the text afresh, and the book
                  // went back to where it was opened.
                  children: [
                    // The voice, glowing out from behind the player as it
                    // reads; the text and the player sit over it. (Pages
                    // have it over their paper, which hid all but the strip
                    // under the screen's edge: see _pagedReading.)
                    if (!rail && !paged) glow else const SizedBox.shrink(),
                    // The page's light past the safe area, where there is
                    // only the ground; inside it, each part of the page
                    // takes its own (see _overLight), and the bars none.
                    Positioned(
                      left: -insets.left,
                      top: -insets.top,
                      right: -insets.right,
                      bottom: -insets.bottom,
                      child: LightVeil(light: _light, around: insets),
                    ),
                    KeyedSubtree(key: ValueKey(paged), child: reading),
                    // The text fades out before the dock, instead of showing
                    // in the gap beneath it, into the page's own paper (the
                    // app's ground was a band on Papyrus, Ink and Dusk). Out
                    // to the screen's edges like the glow: stopping at the
                    // safe area, its edge showed. In the page's light, as
                    // the text under it is.
                    if (rail && !paged)
                    Positioned(
                      left: -insets.left,
                      right: -insets.right,
                      bottom: -insets.bottom,
                      height: 96 + insets.bottom,
                      child: IgnorePointer(
                        child: ValueListenableBuilder<PageLight>(
                          valueListenable: _light,
                          builder: (context, light, _) => DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  light.lit(_style.paperFoot).withValues(alpha: 0),
                                  light.lit(_style.paperFoot),
                                ],
                                stops: const [0, 0.55],
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                    else
                      const SizedBox.shrink(),
                    if (rail && !paged) glow else const SizedBox.shrink(),
                    if (rail && !paged)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: SizeReport(onSize: (s) => _barMeasured(_footBarHeight, s), child: Center(child: bar)),
                      )
                    else
                      const SizedBox.shrink(),
                  ],
                ),
        ),
      ),
      ),
      ),
      ),
    );
  }

  /// The page's type and colours for every view of it (the scroll, pages, a
  /// PDF's real pages, the bars over them), made as the page is built; the
  /// scroll's rows, built as it scrolls, take them from here.
  late PageStyle _style;

  /// The ground under everything: the app's, or the page tone's paper, with
  /// the phone's bars drawn to suit it. One shape for every tone: another
  /// shape for the app's own rebuilt the whole page under it, and the book
  /// went back to where it was opened.
  Widget _ground(BuildContext context, Widget child) {
    final icons = _style.barIcons;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Every field, as in main.dart: one left out falls back to Android's
      // default, a separator line above the home bar.
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: icons,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemNavigationBarIconBrightness: icons,
        systemNavigationBarContrastEnforced: false,
        systemStatusBarContrastEnforced: false,
      ),
      child: PageGround(tone: _style.tone, vignette: !_inPages, child: child),
    );
  }

  /// The book as one long page, the top bar above it and the player below;
  /// a tap on the text folds them away, and another brings them back.
  Widget _scrollReading(BuildContext context, Widget bar, bool rail) {
    _pdfSpread = MediaQuery.sizeOf(context).width > MediaQuery.sizeOf(context).height &&
        MediaQuery.sizeOf(context).width >= 600;
    // Upright, the bars are laid over the text or a PDF's real pages, which
    // keep their size; a tap puts them away and brings them back.
    if (!rail) return _scrollUnderBars(context, bar);
    return Column(
      children: [
        _overLight(FoldingBar(shown: _scrollBars, top: true, child: _topBar(context))),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                // Pages and text fade into each other's place.
                child: FadeIn(
                  key: ValueKey(_showPages),
                  child: _showPages
                      ? _pdfPages()
                      : ValueListenableBuilder<bool>(
                          valueListenable: _veiled,
                          builder: (context, veiled, text) => AnimatedOpacity(
                            opacity: veiled ? 0 : 1,
                            // Out quickly, back as it glides in.
                            duration: veiled ? _veil : Motion.standard,
                            curve: veiled ? Curves.easeIn : Motion.out,
                            child: text,
                          ),
                          child: _tapForBars(toned(context, _style.tone, _text(context))),
                        ),
                ),
              ),
              // The page's light over the text (or the real pages), under
              // the pills.
              Positioned.fill(child: LightVeil(light: _light)),
              ValueListenableBuilder<bool>(
                valueListenable: _scrollBars,
                builder: (context, shown, pill) => AnimatedPositioned(
                  duration: Motion.of(context, Motion.standard),
                  curve: Motion.out,
                  left: 0,
                  right: 0,
                  // Above the dock when it floats over the text.
                  bottom: rail ? _footBarHeight.value + 10 : 10,
                  // Back to reading and the other pills come and go with the
                  // bars, as on pages: left behind, it sat half faded at the
                  // page's foot with the bars gone.
                  child: _withBars(shown, pill!),
                ),
                child: _pillAndPen(
                  context,
                  AnimatedSwitcher(
                    duration: Motion.of(context, Motion.standard),
                    transitionBuilder: fadeRise,
                    child: _pill(context),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (!rail) _overLight(FoldingBar(shown: _scrollBars, top: false, child: bar)),
      ],
    );
  }

  /// A PDF's real pages, scrolled or turned. A tap that turns nothing puts
  /// the bars away or brings them back, as on the text (once it is plain it
  /// was not the first of two taps, which zoom); [inset] is the room the
  /// bars laid over them take.
  Widget _pdfPages({EdgeInsets inset = EdgeInsets.zero}) => NotificationListener<ScrollUpdateNotification>(
        onNotification: (n) {
          _lastMove = DateTime.now();
          return false;
        },
        child: Listener(
          onPointerDown: (_) {
            final moved = _lastMove;
            _tapStopsScroll = moved != null && DateTime.now().difference(moved) < const Duration(milliseconds: 150);
          },
          child: _heldByTouch(PdfPagesView(
            path: widget.sourcePath!,
            layout: _l,
            cursor: _cursor,
            detached: _detached,
            onTapPage: (page) => _reader.goTo(_l.unitForPage(page), play: true),
            onHoldPage: (page) => unawaited(_onHoldPage(page)),
            controller: _pdf,
            turn: _prefs.pages ? PageTurn.byName(_prefs.pageTurn) : null,
            spread: _pdfSpread,
            tapToTurn: _prefs.pages && _prefs.tapToTurn,
            dark: _style.pdfInk,
            printed: widget.scanned,
            onTurned: _onPdfPage,
            inset: inset,
            onTap: _tapPdf,
            startUnit: _pdfStartUnit,
            bookId: _book.id,
          )),
        ),
      );

  /// A tap on a PDF's page, held a double tap's time: a second tap in that
  /// time was a double tap, which zooms, and the bars stay as they are.
  Timer? _pdfTap;
  void _tapPdf() {
    if (_tapStopsScroll) return;
    if (_pdfTap?.isActive ?? false) {
      _pdfTap!.cancel();
      return;
    }
    _pdfTap = Timer(kDoubleTapTimeout, () {
      if (mounted) _scrollBars.value = !_scrollBars.value;
    });
  }

  /// The bars' heights over the scrolling text (see [_scrollUnderBars]),
  /// and how far they are shown: 1 shown, 0 put away, between as they go.
  final _topBarHeight = ValueNotifier<double>(0);
  final _footBarHeight = ValueNotifier<double>(0);

  /// A bar measured anew (the first time, the phone turned, the player's
  /// size changed): the text makes its room again. Once, not every frame.
  void _barMeasured(ValueNotifier<double> height, Size size) {
    if (!mounted || (height.value - size.height).abs() < 0.5) return;
    setState(() => height.value = size.height);
  }

  /// The book as one long page, upright: the top bar and the player slide
  /// over it, and the text's fade at each edge follows them, drawn again
  /// but never laid out again. (Folded away into the page's edges, the bars
  /// changed the text's size on every frame they moved, the whole list laid
  /// out anew each time, and the bars came and went at half the screen's
  /// frame rate while the voice read.)
  Widget _scrollUnderBars(BuildContext context, Widget bar) {
    return Stack(
      children: [
        Positioned.fill(
          child: _showPages
              ? FadeIn(
                  key: const ValueKey('pdf'),
                  child: ValueListenableBuilder<double>(
                    valueListenable: _topBarHeight,
                    builder: (context, top, _) => ValueListenableBuilder<double>(
                      valueListenable: _footBarHeight,
                      builder: (context, foot, _) => _pdfPages(inset: EdgeInsets.only(top: top, bottom: foot)),
                    ),
                  ),
                )
              : ValueListenableBuilder<bool>(
            valueListenable: _veiled,
            builder: (context, veiled, text) => AnimatedOpacity(
              opacity: veiled ? 0 : 1,
              // Out quickly, back as it glides in.
              duration: veiled ? _veil : Motion.standard,
              curve: veiled ? Curves.easeIn : Motion.out,
              child: text,
            ),
            child: _tapForBars(toned(context, _style.tone, _text(context, underBars: true))),
          ),
        ),
        // The page's light over the text, under the bars and the pills.
        Positioned.fill(child: LightVeil(light: _light)),
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          // Clipped while it slides away: over the status bar it showed.
          child: ClipRect(
            child: SlidingBar(
              shown: _scrollBars,
              top: true,
              child: SizeReport(onSize: (s) => _barMeasured(_topBarHeight, s), child: _topBar(context)),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: SizeReport(onSize: (s) {
            _barMeasured(_footBarHeight, s);
            _placeSnacksLater();
          }, child: bar),
        ),
        ValueListenableBuilder<double>(
          valueListenable: _footBarHeight,
          builder: (context, foot, pill) => ValueListenableBuilder<bool>(
            valueListenable: _scrollBars,
            builder: (context, shown, pill) => AnimatedPositioned(
              duration: Motion.of(context, Motion.standard),
              curve: Motion.out,
              left: 0,
              right: 0,
              bottom: foot + 10,
              child: _withBars(shown, pill!),
            ),
            child: pill,
          ),
          child: _pillAndPen(
            context,
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.standard),
              transitionBuilder: fadeRise,
              child: _pill(context),
            ),
          ),
        ),
      ],
    );
  }

  /// [bar] over the page's light: the ground under it takes the light as
  /// the text beside it does, the bar itself none, so the bars and the
  /// player read as they always do. Folding away, its light goes with it,
  /// and the text's takes the room.
  Widget _overLight(Widget bar) => Stack(
        // The player's shadow reaches out past its room.
        clipBehavior: Clip.none,
        children: [Positioned.fill(child: LightVeil(light: _light)), bar],
      );

  /// What a sideways swipe does, to the left and to the right, as picked
  /// (Aa, Layout, under Scroll).
  ScrollSwipe get _swipeLeft => ScrollSwipe.byName(_prefs.swipeLeft);
  ScrollSwipe get _swipeRight => ScrollSwipe.byName(_prefs.swipeRight);

  /// Whether a sideways swipe does anything: if not, the text takes no
  /// sideways drag at all, and scrolls as it always did.
  bool get _swipes => _swipeLeft != ScrollSwipe.nothing || _swipeRight != ScrollSwipe.nothing;

  /// A sideways drag on the scrolling text ended: a swipe does what was
  /// picked for its side (see [swipeSide]).
  void _onSwipeEnd(DragEndDetails d) {
    final side = swipeSide(dx: _swipeDx, vx: d.primaryVelocity ?? 0);
    _swipeDx = 0;
    if (side == 0 || !mounted) return;
    final action = side < 0 ? _swipeLeft : _swipeRight;
    if (action == ScrollSwipe.nothing) return;
    unawaited(HapticFeedback.selectionClick());
    switch (action) {
      case ScrollSwipe.nothing:
        break;
      case ScrollSwipe.contents:
        _openContents();
      case ScrollSwipe.bookmarks:
        _openBookmarks();
      case ScrollSwipe.nextChapter:
        _reader.goChapter(1);
      case ScrollSwipe.previousChapter:
        _reader.goChapter(-1);
      case ScrollSwipe.playPause:
        unawaited(_reader.togglePlay());
      case ScrollSwipe.bars:
        _scrollBars.value = !_scrollBars.value;
      case ScrollSwipe.look:
        unawaited(showListenSheet(context, _listen, focus: ListenFocus.read));
      case ScrollSwipe.search:
        _openSearch();
    }
  }

  /// A tap on the scrolling text puts the bars away or brings them back.
  /// The paragraphs take no tap of their own (pictures do, and keep it);
  /// a tap that stops a fling only stops it (auto-scroll's moving is no
  /// fling: a tap there brings the bars too). A touch holds auto-scroll. A
  /// sideways swipe does what was picked for it (see [_onSwipeEnd]).
  Widget _tapForBars(Widget child) => Listener(
        onPointerDown: (_) {
          final moved = _lastMove;
          _tapStopsScroll = !_autoMoving &&
              moved != null &&
              DateTime.now().difference(moved) < const Duration(milliseconds: 150);
          _autoTouch(true);
        },
        onPointerUp: (_) => _autoTouch(false),
        onPointerCancel: (_) => _autoTouch(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: () {
            if (_tapStopsScroll) return;
            _scrollBars.value = !_scrollBars.value;
          },
          // Only when a swipe does something: a sideways drag otherwise
          // stays the list's and the paragraphs' as it always was.
          onHorizontalDragStart: _swipes ? (_) => _swipeDx = 0 : null,
          onHorizontalDragUpdate: _swipes ? (d) => _swipeDx += d.primaryDelta ?? d.delta.dx : null,
          onHorizontalDragEnd: _swipes ? _onSwipeEnd : null,
          onHorizontalDragCancel: _swipes ? () => _swipeDx = 0 : null,
          child: child,
        ),
      );

  /// A tap on a paragraph holding a saved quote. On the quote, while the
  /// voice is not reading, its note and actions; anywhere else, the bars.
  void _onTapText(int unit) {
    if (_tapStopsScroll) return;
    final m = _player.isPlaying ? null : _highlights.at(unit);
    if (m == null) {
      _scrollBars.value = !_scrollBars.value;
      return;
    }
    unawaited(showQuoteActions(context, m, cover: _cover, author: _book.metadata.authorLine).then((read) {
      if (read && mounted) unawaited(_reader.goTo(_highlights.startOf(m) ?? unitOfMark(_l, m), play: true));
    }));
  }

  // ------------------------------------------------------------ bookmarks

  List<Mark> get _bookmarks => [
        for (final m in MarkStore.instance.forBook(_book.id))
          // A web novel's bookmark in a chapter not on the phone is left out.
          if (m.kind == MarkKind.bookmark && _l.chapters.contains(m.at.sectionIndex)) m,
      ];

  /// Bookmarks were added or removed: the ribbons and the bar's button follow.
  void _onMarks() {
    if (_l.isEmpty) return;
    _markedUnits.value = {for (final m in _bookmarks) unitOfMark(_l, m)};
    _syncBookmarkHere();
    if (mounted) setState(() {});
  }

  /// The sentences shown: the page (both, in a spread), a PDF's page, or
  /// the paragraph being read on the scroll (the voice's while it reads and
  /// is followed, else the one at the top of what is being read).
  (int, int) _viewRange() {
    if (_l.isEmpty) return (0, 0);
    final cursor = _cursor.value.clamp(0, _l.units.length - 1);
    if (_showPages && _l.hasPages) {
      final page = _l.unitPage[cursor];
      var end = cursor;
      while (end < _l.units.length && _l.unitPage[end] == page) {
        end++;
      }
      return (_l.unitForPage(page), end);
    }
    if (_inPages) {
      final r = _paged.range;
      if (r != null) return r;
    }
    final u = (_detached.value ? _unitAtEyes() : null) ?? cursor;
    final item = _l.items[_l.unitItem[u]];
    return (item.firstUnit, item.firstUnit + math.max(1, item.unitCount));
  }

  void _syncBookmarkHere() {
    if (_l.isEmpty) return;
    final (from, to) = _viewRange();
    _bookmarkedHere.value = _markedUnits.value.any((u) => u >= from && u < to);
  }

  /// The ribbon at the top: this page bookmarked, or its bookmarks taken
  /// off (with Undo).
  Future<void> _toggleBookmark() async {
    if (_l.isEmpty) return;
    final (from, to) = _viewRange();
    final here = [
      for (final m in _bookmarks)
        if (unitOfMark(_l, m) >= from && unitOfMark(_l, m) < to) m,
    ];
    HapticFeedback.selectionClick();
    if (here.isEmpty) {
      // Listening and followed: the sentence being read; else the page's
      // first (or the paragraph's).
      final listeningHere = _listening && !_detached.value && !_inPages && !_showPages;
      await _save(MarkKind.bookmark, unit: listeningHere ? _cursor.value : from, hint: true);
      return;
    }
    for (final m in here) {
      await MarkStore.instance.remove(m.id);
    }
    if (!mounted) return;
    showSnack(
      context,
      here.length == 1 ? 'Bookmark removed.' : '${here.length} bookmarks removed.',
      actionLabel: 'Undo',
      onAction: () async {
        for (final m in here) {
          await MarkStore.instance.restore(m);
        }
      },
    );
  }

  /// Every bookmark in this book, in the order of the book: a tap goes
  /// there (with the way back), the bin takes one off.
  void _openBookmarks() {
    if (_l.isEmpty) return;
    HapticFeedback.selectionClick();
    unawaited(showBookmarks(
      context,
      layout: _l,
      marks: () => _bookmarks,
      onOpen: (u) {
        _auto.stop();
        if (_inPages) _chrome.value = true;
        _goOrLook(u);
      },
      onRemove: (m) async {
        await MarkStore.instance.remove(m.id);
        if (!mounted) return;
        showSnack(context, 'Bookmark removed.',
            actionLabel: 'Undo', onAction: () => unawaited(MarkStore.instance.restore(m)));
      },
    ));
  }

  /// [pill] over the scroll, shown while the bars are ([shown]). Reading
  /// alone, nothing covers the text or the pages.
  Widget _withBars(bool shown, Widget pill) {
    return IgnorePointer(
      ignoring: !shown,
      child: AnimatedOpacity(
        opacity: shown ? 1 : 0,
        duration: Motion.of(context, Motion.quick),
        child: pill,
      ),
    );
  }

  /// Talk is offered: the AI has a key, the book is in the library, and
  /// not on a secret shelf (never sent), nor a scan OCR has not read (its
  /// pages are pictures: there are no words to talk about).
  bool get _talkable {
    final store = widget.store;
    return store != null &&
        AiRing.instance.hasKeys &&
        !_l.isEmpty &&
        !_scan &&
        MemoryService.instance.maySend(_book.id);
  }

  /// A web novel's chapters are kept in its memory by their number in the
  /// novel (its sections); a file's by its reading chapter.
  int _memoryChapter(int unit) {
    if (_l.isEmpty) return 0;
    final u = unit.clamp(0, _l.units.length - 1);
    return _book.source == SourceKind.web ? _l.units[u].sectionIndex : _l.unitChapter[u];
  }

  /// The chapter being read, from its start to the sentence the reader is
  /// at: what "this" and "just now" mean in a question.
  String _passageSoFar() {
    if (_l.isEmpty) return '';
    final u = _cursor.value.clamp(0, _l.units.length - 1);
    final first = _l.chapterFirstUnit[_l.unitChapter[u]];
    return [for (var i = first; i <= u; i++) _l.units[i].text].join(' ');
  }

  /// Talk about the book, over the page. With the spoiler guard on, the AI
  /// keeps to the furthest of the chapter here and "I've read up to".
  Future<void> _talk({String? first}) async {
    final store = widget.store;
    if (store == null) return;
    await showTalk(
      context,
      bookId: _book.id,
      bookTitle: _book.metadata.title,
      memoryPath: MemoryDb.pathIn(store.bookDir(_book.id)),
      stampNow: _stampNow,
      here: () => _memoryChapter(_cursor.value),
      line: _talkLine,
      passage: _passageSoFar,
      firstQuestion: first,
      onLook: _lookAtPlace,
      onSay: _sayAnswer,
      onHush: _hush,
    );
  }

  /// Which Talk answer is being said: a new one, or a hush, moves it on,
  /// and the one before stops.
  int _saying = 0;
  bool _answerAloud = false;

  /// The book was reading when an answer began: it reads on once the last
  /// answer is done, or Talk is closed.
  bool _bookWaits = false;

  /// [text] said in the reading voice, a sentence or so at a time; the book
  /// paused for it, and read on from where it was once the answer is done.
  Future<void> _sayAnswer(String text) async {
    final me = ++_saying;
    if (_answerAloud) await _svc.stopPlayback();
    if (_player.isPlaying) {
      _bookWaits = true;
      await _player.pause(now: true);
    }
    _answerAloud = true;
    for (final piece in spokenPieces(spokenAnswer(text))) {
      if (me != _saying || !mounted) break;
      try {
        await speakSample(
          voiceName: _listen.voiceName ?? '',
          text: piece,
          settings: _prefs.settingsFor(_listen.voiceName, book: _book.id),
          engineId: _prefs.engineId ?? _catalog.engineId,
        );
      } on Object catch (e) {
        debugPrint('Talk answer could not be said: $e');
        break;
      }
    }
    if (me != _saying) return;
    _answerAloud = false;
    if (_bookWaits && mounted) {
      _bookWaits = false;
      await _player.play(_cursor.value);
    }
  }

  /// An answer being said stops; the book's own reading is left alone.
  void _hush() {
    if (!_answerAloud) return;
    _saying++;
    _answerAloud = false;
    unawaited(() async {
      await _svc.stopPlayback();
      if (_bookWaits && mounted) {
        _bookWaits = false;
        await _player.play(_cursor.value);
      }
    }());
  }

  /// The AI's offers a moment after the book opens; cancelled with the
  /// page, so a closed page is not held until it fires.
  Timer? _aiLater;

  /// Back after some days ([ListeningPrefs.aiRecapDays]) to a book whose
  /// memory has notes: an offer to hear what happened just before.
  Future<void> _offerPreviously(DateTime? lastRead) async {
    final days = _prefs.aiRecapDays;
    if (days <= 0 || lastRead == null || !_talkable || !mounted) return;
    final away = DateTime.now().difference(lastRead).inDays;
    if (away < days) return;
    final memory = MemoryService.instance.stateOf(_book.id);
    await MemoryService.instance.refresh(_book.id);
    if (memory.value.noted == 0 || !mounted) return;
    showSnack(
      context,
      'Back after $away days. Hear what happened just before?',
      long: true,
      actionLabel: 'Previously…',
      // Answered from the notes of the chapters just before (see recapPack).
      onAction: () => unawaited(_talk(first: previouslyQuestion)),
    );
  }

  Future<void> _tellTheories() async {
    final store = widget.store;
    if (store == null || !_talkable) return;
    final path = MemoryDb.pathIn(store.bookDir(_book.id));
    final news = await untoldOff(path, _memoryChapter(_cursor.value));
    if (news.isEmpty || !mounted) return;
    final t = news.first;
    final what = switch (t.status) {
      'confirmed' => 'was right',
      'busted' => 'was wrong',
      _ => 'was partly right',
    };
    showSnack(
      context,
      news.length == 1
          ? 'Your theory from chapter ${t.ch + 1} $what: chapter ${t.decidedCh! + 1} settled it.'
          : '${news.length} of your theories have been settled by what you have read.',
      long: true,
      actionLabel: 'See',
      onAction: () => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => TheoriesScreen(bookTitle: _book.metadata.title, memoryPath: path, here: _memoryChapter(_cursor.value)),
      ))),
    );
    await markToldOff(path, [for (final x in news) x.id]);
    // And in the journal, where the reader looks back.
    final stamp = _stampNow();
    for (final x in news) {
      await JournalStore.instance.put(JournalEntry(
        id: JournalStore.newId(),
        bookId: _book.id,
        bookTitle: _book.metadata.title,
        created: DateTime.now().toUtc(),
        stamp: stamp,
        talk: settledLines(x),
      ));
    }
  }

  /// The spoiler line, with the guard on: the furthest of the chapter here
  /// and "I've read up to". Null with it off.
  int? _talkLine() {
    final s = MemoryService.instance.stateOf(_book.id).value;
    if (!s.guard) return null;
    final here = _memoryChapter(_cursor.value);
    return s.readUpTo == null || s.readUpTo! < here ? here : s.readUpTo;
  }

  /// A place an answer or a card cites, looked at (the voice reads on).
  void _lookAtPlace(MemoryPlace place) {
    final at = ReadingCursor(sectionIndex: place.section, blockIndex: place.block, sentenceIndex: place.sentence);
    final has = _l.chapters.contains(place.section) || _book.source != SourceKind.web;
    if (!has) {
      showSnack(context, 'Chapter ${place.chapter + 1} is not open here. Open it from Contents to read it.');
      return;
    }
    _goOrLook(_l.unitForCursor(at, saved: true));
  }

  /// The pills, in the middle over the player, and at the right Talk (once
  /// the AI has a key) and the journal's pen: buttons of their own, so the
  /// player's controls keep their places, coming and going with the bars as
  /// the pills do. Upright they stand one above the other; on its side, one
  /// beside the other. Their edge is the player's (its side margin).
  Widget _pillAndPen(BuildContext context, Widget pill) {
    const size = 48.0;
    const edge = Gap.m;
    final upright = MediaQuery.orientationOf(context) == Orientation.portrait;
    // Glass where controls are glass: frosted, as the pills are.
    Widget button(String tip, IconData icon, VoidCallback onTap) => Skin.floating(
          context,
          shape: const CircleBorder(),
          radius: BorderRadius.circular(size / 2),
          child: IconButton(
            tooltip: tip,
            icon: Icon(icon, size: 20, color: Skin.onDark(context)),
            onPressed: onTap,
          ),
        );
    return ListenableBuilder(
      listenable: Listenable.merge([AiRing.instance, MemoryService.instance.stateOf(_book.id)]),
      builder: (context, _) {
        final buttons = [
          if (_talkable) button('Talk about the book', Icons.auto_awesome_outlined, () => unawaited(_talk())),
          button('Write in your journal', Icons.edit_outlined, _write),
        ];
        final group = upright
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, b) in buttons.indexed) ...[if (i > 0) const SizedBox(height: Gap.s), b],
                ],
              )
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final (i, b) in buttons.indexed) ...[if (i > 0) const SizedBox(width: Gap.s), b],
                ],
              );
        // As wide on the left as the buttons take on the right, so the pills
        // stay in the middle.
        final room = edge + (upright ? size : buttons.length * size + (buttons.length - 1) * Gap.s);
        // The pill and the buttons, frosted where controls are glass, share
        // one look at the page behind them (scene_glass.dart).
        return BackdropGroup(
          child: Row(
          // On one foot line: the pills stay where they were before the
          // buttons stood beside them.
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            SizedBox(width: room),
            Expanded(child: Center(child: pill)),
            Padding(padding: const EdgeInsets.only(right: edge), child: group),
          ],
          ),
        );
      },
    );
  }

  /// Back to reading, the search matches, or the way back after a jump:
  /// whichever is wanted, rising into place.
  Widget _pill(BuildContext context) {
    if (_hits.isNotEmpty) {
      return KeyedSubtree(
        key: const ValueKey('matches'),
        child: MatchesPill(
          query: _hitQuery,
          index: _hit,
          count: _hits.length,
          onStep: _stepHit,
          onDone: () => setState(() => _hits = const []),
        ),
      );
    }
    if (_auto.on) {
      final pill = AutoScrollPill(auto: _auto, pages: _inPages || _pdfBook);
      return KeyedSubtree(
        key: const ValueKey('auto'),
        // Over the scroll it comes and goes with the bars, as pages show
        // it with theirs: reading alone, nothing covers the text.
        child: _inPages
            ? pill
            : ValueListenableBuilder<bool>(
                valueListenable: _scrollBars,
                builder: (context, shown, pill) => IgnorePointer(
                  ignoring: !shown,
                  child: AnimatedOpacity(
                    opacity: shown ? 1 : 0,
                    duration: Motion.of(context, Motion.quick),
                    child: pill,
                  ),
                ),
                child: pill,
              ),
      );
    }
    if (_reader.returnTo != null) {
      return KeyedSubtree(
        key: const ValueKey('return'),
        child: ReturnPill(
          onBack: () {
            final back = _reader.returnTo;
            setState(() => _reader.returnTo = null);
            if (back != null) unawaited(_reader.goTo(back));
          },
          onStay: () => setState(() => _reader.returnTo = null),
        ),
      );
    }
    return KeyedSubtree(
      key: const ValueKey('back'),
      child: BackToReadingPill(detached: _detached, onTap: () => _reader.follow(force: true)),
    );
  }

  /// The book in pages, with the top bar and the player over them, shown
  /// by a tap in the middle of the page and gone as the page turns.
  Widget _pagedReading(BuildContext context, Widget bar, bool rail, Widget glow, EdgeInsets insets) {
    final style = _style;
    final ground = style.paperTop;
    final foot = style.paperFoot;
    final size = MediaQuery.sizeOf(context);
    // Each leaf needs room of its own. Auto keeps a continuous scroll
    // and lets pages lie open on a wide window in either orientation.
    final width = size.width - insets.horizontal;
    final spread = _prefs.pageLayout != PageLayout.one && width >= 600;
    var gutter = 0.0;
    for (final feature in MediaQuery.displayFeaturesOf(context)) {
      final bounds = feature.bounds;
      if ((feature.type == DisplayFeatureType.fold || feature.type == DisplayFeatureType.hinge) &&
          bounds.height > bounds.width && bounds.height > size.height / 2 && spread) {
        final centre = insets.left + width / 2;
        gutter = math.max(gutter, (bounds.center.dx - centre).abs() + bounds.width / 2);
      }
    }
    return Stack(
      // The glow reaches past the safe area, as on the scrolling page.
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: toned(context, style.tone, _heldByTouch(NotificationListener<ScrollNotification>(
            onNotification: (n) {
              _playerOnScroll(n);
              return false;
            },
            child: PagedBook(
            layout: _l,
            look: style.look.withHyphenator(_hyphenator),
            controller: _paged,
            // The page on screen, once one has settled: built afresh, the
            // book must not go back to where it was opened.
            startUnit: _pageUnit ?? _pageStart ?? (_detached.value ? _l.items[_startItem].firstUnit : _cursor.value),
            marked: _marked,
            word: _player.word,
            chapterName: _l.chapterTitle,
            chapterLabel: (c) => _digit.hasMatch(_l.chapterTitle(c)) ? '' : 'CHAPTER ${_chapterNumber(c)}',
            onPage: _onPage,
            onTapMiddle: () => _chrome.value = !_chrome.value,
            onHold: _onHoldAt,
            pictureOf: (b, size) => _pictureImage(context, b, size.width, size.height),
            turn: _prefs.pages ? PageTurn.byName(_prefs.pageTurn) : PageTurn.slide,
            vertical: !_prefs.pages,
            bottomInset: 92,
            gutter: gutter,
            spread: spread,
            paper: style.paper,
            scene: style.scene,
            sceneWash: style.sceneWash,
            crease: style.crease,
            spiral: style.spiral,
            tapToTurn: _prefs.tapToTurn,
            endButton: widget.onReachedEnd == null ? null : _more(context),
            marks: _markedUnits,
            highlights: _highlights,
            textDirection: _direction,
          )))),
        ),
        // The page's light over the pages, under the bars; the fades the
        // bars stand on are drawn in it, so they meet the page with no seam.
        Positioned.fill(child: LightVeil(light: _light)),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SlidingBar(
            shown: _chrome,
            top: true,
            child: ValueListenableBuilder<PageLight>(
              valueListenable: _light,
              builder: (context, light, bar) => DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [light.lit(ground), light.lit(ground), light.lit(ground).withValues(alpha: 0)],
                    stops: const [0, 0.7, 1],
                  ),
                ),
                child: bar,
              ),
              child: Padding(padding: const EdgeInsets.only(bottom: 14), child: _topBar(context)),
            ),
          ),
        ),
        // Back to reading and the other pills come and go with the bars:
        // left on the page they covered its words.
        ValueListenableBuilder<bool>(
          valueListenable: _chrome,
          builder: (context, shown, pill) => AnimatedPositioned(
            duration: Motion.of(context, Motion.standard),
            curve: Motion.out,
            left: 0,
            right: 0,
            bottom: _footBarHeight.value + 24,
            child: IgnorePointer(
              ignoring: !shown,
              child: AnimatedOpacity(
                opacity: shown ? 1 : 0,
                duration: Motion.of(context, Motion.quick),
                child: pill,
              ),
            ),
          ),
          child: _pillAndPen(
            context,
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.standard),
              transitionBuilder: fadeRise,
              child: _pill(context),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          // Over a fade to the ground, so the page's foot line does not
          // show under the player's edge; the voice's glow rises over the
          // fade, from behind the player. The fade runs out to the screen's
          // edge: ending at the safe area, it hid the glow above that line
          // and left it showing below, cut straight across.
          child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: -insets.left,
                  right: -insets.right,
                  top: 0,
                  bottom: -insets.bottom,
                  child: IgnorePointer(
                    child: ValueListenableBuilder<PageLight>(
                      valueListenable: _light,
                      builder: (context, light, _) => DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [light.lit(foot).withValues(alpha: 0), light.lit(foot), light.lit(foot)],
                            stops: const [0, 0.3, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                glow,
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: SizeReport(onSize: (s) => _barMeasured(_footBarHeight, s), child: rail ? Center(child: bar) : bar),
                ),
              ],
            ),
        ),
      ],
    );
  }

  /// The book filling the screen, its words like lyrics.
  void _openNowPlaying() {
    // A swipe and a tap on the handle together must not open it twice.
    if (_nowPlaying?.isActive ?? false) return;
    final from = context;
    final nav = Navigator.of(context);
    final route = NowPlayingRoute(
      transitionDuration: Motion.of(context, Motion.page),
      reverseTransitionDuration: Motion.of(context, Motion.standard),
      pageBuilder: (ctx, _, __) => carryTint(
        from,
        // Built again on a web novel's chapters joined on, as the page is.
        ListenableBuilder(
          listenable: Listenable.merge([widget.layouts]),
          // Its context is inside the tint, so the sheets opened from here
          // take the book's colour, as they do from the reader.
          builder: (tinted, __) => NowPlayingScreen(
            title: _book.metadata.title,
            cover: _cover,
            layout: _l,
            cursor: _cursor,
            player: _player,
            speed: () => _speed,
            voiceLabel: _voiceLabel,
            sleepNote: () => _reader.sleepNote,
            sleepChanges: _reader.sleepChanges,
            onPlay: _reader.togglePlay,
            onGoTo: (u) => _reader.goTo(u),
            onPrevChapter: () => _reader.goChapter(-1),
            onNextChapter: () => _reader.goChapter(1),
            moreAfter: widget.onReachedEnd != null,
            onSpeed: () => showListenSheet(tinted, _listenFor(autoScroll: false), focus: ListenFocus.speed),
            onVoice: () => showListenSheet(tinted, _listenFor(autoScroll: false)),
            onSleep: () => showListenSheet(tinted, _listenFor(autoScroll: false)),
            onSave: () => _save(MarkKind.quote),
            onHold: (unit, word) => unawaited(_onLongPress(unit, word)),
          ),
        ),
      ),
    );
    _nowPlaying = route;
    _nowPlayingNav = nav;
    unawaited(nav.push(route).whenComplete(() {
      if (identical(_nowPlaying, route)) _nowPlaying = null;
    }));
  }

  String _voiceLabel() {
    // Read in the recording it came with: no voice of the phone's says it.
    if (_l.book.narration != null && _prefs.narratedBooks.contains(_book.id)) return 'Narration';
    final v = _catalog.byName(_listen.voiceName);
    if (v != null) return v.region.isEmpty ? languageName(v.language) : '${v.language.toUpperCase()} · ${regionLabel(v.region)}';
    if (!_catalog.loaded) return 'Voice…';
    return 'No voice';
  }

  /// The top bar, for the scroll and over the pages.
  Widget _topBar(BuildContext context) => ReaderTopBar(
        layout: _l,
        style: _style,
        line: _topLine,
        cursor: _cursor,
        detached: _detached,
        viewChapter: _viewChapter,
        chapterNumber: _chapterNumber,
        positionOf: widget.positionOf,
        format: widget.format,
        bookmarked: _bookmarkedHere,
        // A scan has only its pages: no text to turn them into yet.
        realPages: _isPdf && !_scan ? _showPages : null,
        onRealPages: () {
          _auto.stop();
          setState(() => _prefs.pdfPages = !_prefs.pdfPages);
          _prefs.save();
          _detached.value = false;
        },
        pages: _isPdf ? null : _prefs.pages,
        onPages: () {
          // Saved, the page follows (see _onPrefs).
          _prefs.pages = !_prefs.pages;
          _prefs.save();
        },
        onContents: _openContents,
        onSearch: _openSearch,
        onBookmark: () => unawaited(_toggleBookmark()),
        onBookmarks: _openBookmarks,
        onSettings: () => showListenSheet(context, _listen, focus: ListenFocus.read),
      );

  Widget _text(BuildContext context, {bool underBars = false}) {
    if (_l.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            'This file has no text that can be read aloud.',
            textAlign: TextAlign.center,
            style: _style.emptyText,
          ),
        ),
      );
    }
    // Built afresh after the first time (back from a PDF's real pages), the
    // list opens at the place, not where the book was opened.
    final initial = _scrollFrom ??
        (_textShown ? _l.unitItem[_cursor.value.clamp(0, _l.units.length - 1)] : _startItem);
    _textShown = true;
    // A wide screen keeps a comfortable line (about 70 characters), centred.
    final look = _style.look;
    // Text fades out under the top bar and the player instead of being cut
    // off against them: a mask over the text, so the ground and the voice's
    // glow under it show through as it fades. (The ground drawn again over
    // the two edges instead, through a layer following the page's, cost
    // less, but opening a book with it took Android's emulators down, the
    // whole emulator, on API 34 and 36 alike.)
    // A long book has a thumb at the edge: dragged, it goes straight through
    // the book, the bubble naming the chapter.
    // Under the bars (see _scrollUnderBars): room above the first line and
    // below the last for the bars, and the fade at each edge as far in as
    // each bar reaches while shown, following it as it goes.
    final top = underBars ? _topBarHeight.value : 0.0;
    final foot = underBars ? _footBarHeight.value : 0.0;
    _roomTop = top;
    _roomFoot = foot;
    Widget faded(double t, Widget child) => ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) {
            final h = rect.height <= 0 ? 1.0 : rect.height;
            final a = (t * top / h).clamp(0.0, 0.5);
            final b = (1 - foot / h).clamp(0.5, 1.0);
            return LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: const [Colors.transparent, Colors.transparent, Colors.black, Colors.black, Colors.transparent, Colors.transparent],
              stops: [0, a, (a + 18 / h).clamp(a, b), (b - 28 / h).clamp(a, b), b, 1],
            ).createShader(rect);
          },
          child: child,
        );
    final list = LayoutBuilder(builder: (context, box) {
      final side = look.sideInset(box.maxWidth);
      return NotificationListener<ScrollNotification>(
        key: _listBox,
        onNotification: _onScrollNotification,
        child: Directionality(
          textDirection: _direction,
          child: ScrollablePositionedList.builder(
            // One more item at the end when there is more to fetch: the way on.
            itemCount: _l.items.length + (widget.onReachedEnd == null ? 0 : 1),
            itemScrollController: _scroll,
            scrollOffsetController: _offsets,
            itemPositionsListener: _positions,
            initialScrollIndex: initial,
            initialAlignment: initial == 0 ? 0 : 0.12,
            // The room under the bars is the first and last items' own
            // (see _itemAt): given to the list as padding, it moved the
            // text by as much when a scroll was stopped.
            padding: EdgeInsets.fromLTRB(side, 16, side, 120),
            itemBuilder: _itemAt,
          ),
        ),
      );
    });
    return FastScroller(
      target: _fastText,
      top: 8 + top,
      bottom: 16 + foot,
      labelAt: (f) => _l.chapterTitle(_l.items[(f * (_l.items.length - 1)).round()].chapter),
      onDrag: _onFastScroll,
      child: underBars
          ? ValueListenableBuilder<bool>(
              valueListenable: _scrollBars,
              builder: (context, shown, list) => TweenAnimationBuilder<double>(
                tween: Tween(end: shown ? 1 : 0),
                duration: Motion.of(context, Motion.standard),
                curve: Motion.out,
                builder: (context, t, list) => faded(t, list!),
                child: list,
              ),
              child: list,
            )
          : faded(0, list),
    );
  }

  /// One item of the list: a method, not a new closure each build, so the
  /// list's own layout does not count it as changed.
  Widget _itemAt(BuildContext context, int i) {
    final item = i == _l.items.length ? _more(context) : _item(context, i);
    final last = i == _l.items.length - (widget.onReachedEnd == null ? 1 : 0);
    if ((i != 0 || _roomTop == 0) && (!last || _roomFoot == 0)) return item;
    return Padding(
      padding: EdgeInsets.only(top: i == 0 ? _roomTop : 0, bottom: last ? _roomFoot : 0),
      child: item,
    );
  }

  /// Room above the book's first line and below its last for the bars laid
  /// over the text (see _scrollUnderBars); none when they are not.
  double _roomTop = 0;
  double _roomFoot = 0;

  late final _fastText = _TextScrollTarget(this);

  /// The scroll has been shown once (see [_text]).
  bool _textShown = false;

  /// The fast scroller's thumb taken or let go: as a scroll by hand, a look
  /// around while listening, and the place moved there while reading.
  void _onFastScroll(bool dragging) {
    _reader.lastScroll = DateTime.now();
    _eyesTimer?.cancel();
    if (dragging) {
      if (_looking) {
        _detached.value = true;
      } else {
        _eyes = true;
      }
      return;
    }
    if (_eyes) _eyesTimer = Timer(const Duration(milliseconds: 250), _placeFromEyes);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncBookmarkHere();
    });
  }

  Widget _item(BuildContext context, int i) {
    final item = _l.items[i];
    final chapterStart = i == _l.chapterFirstItem[item.chapter];
    // Every chapter opens the same way, in the book's colour, so a chapter
    // start is never scrolled past unnoticed. The same look as pages, so the
    // scroll is in the page tone's ink too.
    final look = _style.look;
    final accent = look.accent;
    final label = chapterStart && _l.chapters.length > 1
        ? Padding(
            padding: EdgeInsets.only(top: i == 0 ? 8 : 56, bottom: 12),
            child: Row(
              children: [
                // A title that carries its own number ("Chapter 3222
                // Liberation") is not given a second one: a site's list
                // can be one off from its titles.
                if (!_digit.hasMatch(_l.chapterTitle(item.chapter))) ...[
                  Text('CHAPTER ${_chapterNumber(item.chapter)}', style: look.label),
                  const SizedBox(width: Gap.m),
                ],
                Expanded(child: Container(height: 1, color: accent.withValues(alpha: 0.35))),
              ],
            ),
          )
        : null;

    if (item.isImage) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label != null) label,
          _picture(context, item.block!),
        ],
      );
    }

    if (item.isTitle) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label != null) label,
          Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Text(item.title ?? '', style: look.title),
          ),
        ],
      );
    }

    if (item.displayOnly) {
      // A note (or a caption): on the page in smaller type, never read
      // aloud. Its marker in the text is silent too.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label != null) label,
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(item.block!.text, style: noteStyle(look)),
          ),
        ],
      );
    }

    final heading = item.block!.role == BlockRole.heading;
    final style = heading ? (chapterStart ? look.chapterHeading : look.heading) : look.text;
    final indent = _prefs.indent && indentedAt(_l, i)
        ? MediaQuery.textScalerOf(context).scale(_prefs.textSize) * indentEm
        : 0.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) label,
        Padding(
          padding: EdgeInsets.only(
            bottom: heading ? 18 : paragraphGap(look),
            top: heading && !chapterStart ? 12 : 0,
          ),
          child: _ribboned(
            context,
            item,
            BlockText(
            item: item,
            layout: _l,
            cursor: _marked,
            indent: indent,
            word: _player.word,
            style: style,
            wash: look.sentenceWash,
            wordWash: look.wordWash,
            wordInk: look.wordInk,
            // A heading being read turns to the chapter's colour, which reads
            // on the washes (see PageStyle).
            headingInk: look.chapterHeading.color,
            heading: heading && !chapterStart,
            justify: _prefs.justify && !heading,
            hyphenator: heading ? null : _hyphenator,
            onTapUnit: (u) => _reader.goTo(u, play: true),
            onLongPressUnit: _onLongPress,
            highlights: _highlights,
            onTapAt: _onTapText,
          ),
          ),
        ),
      ],
    );
  }

  /// [child] with a ribbon in the margin beside it when one of [item]'s
  /// sentences is bookmarked.
  ///
  /// The ribbon listens for bookmarks itself: the list keeps rows it does
  /// not build again, and a ribbon taken off stayed on one of them.
  Widget _ribboned(BuildContext context, LayoutItem item, Widget child) => Stack(
        clipBehavior: Clip.none,
        children: [
          child,
          Positioned(
            top: 2,
            right: -math.min(_prefs.margin - 2, 20.0),
            child: ValueListenableBuilder<Set<int>>(
              valueListenable: _markedUnits,
              builder: (context, marks, _) => marks.any(item.containsUnit)
                  ? Icon(Icons.bookmark_rounded, size: 16, semanticLabel: 'Bookmarked', color: Skin.accentInkOf(context))
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      );

  /// The end of what has been fetched: carry on to the next chapter.
  Widget _more(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: Gap.xxl),
        child: Center(
          child: FilledButton.icon(
            onPressed: () async {
              final s = _player.state.value;
              final playing = s == PlayState.playing || s == PlayState.loading;
              // Looking ahead: the place being read is saved and kept.
              await _reader.persist();
              unawaited(widget.onReachedEnd!(playing: playing, browse: true));
            },
            icon: const Icon(Icons.arrow_forward_rounded),
            label: Text(widget.endLabel ?? 'Next chapter'),
          ),
        ),
      );

  /// A picture from the book, at its natural size up to the column width.
  /// Its space is reserved from the stored pixel size, so the text the voice
  /// is following never jumps when a picture finishes loading.
  Widget _picture(BuildContext context, Block block) {
    final dir = widget.bookDir;
    final iw = block.imageWidth, ih = block.imageHeight;
    if (dir == null || iw == null || ih == null || iw == 0) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, c) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        // Small ornaments stay small; plates and maps fill the column.
        final width = math.min(c.maxWidth, iw / dpr * 2.2);
        final height = width * ih / iw;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Center(child: _pictureImage(context, block, width, height)),
        );
      },
    );
  }

  /// A picture drawn at [width] x [height], opening full screen on a tap.
  Widget _pictureImage(BuildContext context, Block block, double width, double height) {
    final dir = widget.bookDir;
    final iw = block.imageWidth ?? 1, ih = block.imageHeight ?? 1;
    if (dir == null) return SizedBox(width: width, height: height);
    final file = File('$dir/img/${imageFileName(block.image!)}');
    final dpr = MediaQuery.devicePixelRatioOf(context);
    // A thin, wide picture is a printer's ornament: usually black on
    // white, which on this page is a glaring strip. Draw it in the
    // page's ink with the white taken out.
    final ornament = iw >= ih * 2.5 && height <= 120;
    Widget image = Image.file(
      file,
      width: width,
      height: height,
      fit: BoxFit.contain,
      cacheWidth: (width * dpr).round(),
      errorBuilder: (_, __, ___) => SizedBox(width: width, height: height),
    );
    if (ornament) {
      final ink = _style.ornamentInk;
      image = ColorFiltered(
        colorFilter: ColorFilter.matrix([
          0, 0, 0, 0, ink.r * 255, //
          0, 0, 0, 0, ink.g * 255, //
          0, 0, 0, 0, ink.b * 255, //
          -0.2126, -0.7152, -0.0722, 1, 0,
        ]),
        child: image,
      );
    }
    return GestureDetector(
      onTap: () => PictureViewer.open(context, file, caption: block.text),
      child: Semantics(
        image: true,
        label: block.text.isEmpty ? 'Picture. Double tap to enlarge' : block.text,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: image,
        ),
      ),
    );
  }

  int _chapterNumber(int c) => widget.chapterNumberOf?.call(c) ?? c + 1;

  static final _digit = RegExp(r'[0-9]');

  void _openContents() {
    final whole = widget.openContents;
    if (whole != null && !_l.isEmpty) {
      final s = _player.state.value;
      unawaited(_reader.persist());
      whole(
        context,
        section: _l.units[_cursor.value.clamp(0, _l.units.length - 1)].sectionIndex,
        playing: s == PlayState.playing || s == PlayState.loading,
      );
      return;
    }
    if (_l.chapters.isEmpty) return;
    // The finder a web novel's whole Contents use, set as a book's own:
    // its parts as dividers, its numbers short, the keyboard left up by a
    // drag.
    unawaited(showChapterFinder(
      context,
      titles: [for (var c = 0; c < _l.chapters.length; c++) _l.chapterTitle(c)],
      current: _l.chapterOfUnit(_cursor.value),
      numberOf: _chapterNumber,
      hint: 'Find a chapter',
      parts: true,
      numberWidth: 40,
      dismissOnDrag: false,
    ).then((chapter) {
      if (chapter == null || !mounted) return;
      _auto.stop();
      _goOrLook(_l.chapterFirstUnit[chapter]);
    }));
  }
}

/// The book's text as the fast scroller sees it: how far through its
/// paragraphs the one at the top of the screen is.
class _TextScrollTarget extends FastScrollTarget {
  _TextScrollTarget(this._s);
  final _ReaderScreenState _s;

  int get _count => _s._l.items.length;

  @override
  bool get long => _count > 80;

  /// Not while the text follows the voice, nor while it scrolls by itself.
  @override
  bool get byHand =>
      !_s._programmaticScroll &&
      !_s._autoMoving &&
      _s._reader.lastScroll != null &&
      DateTime.now().difference(_s._reader.lastScroll!) < const Duration(seconds: 2);

  @override
  double get fraction {
    ItemPosition? top;
    for (final p in _s._positions.itemPositions.value) {
      if (p.index >= _count || p.itemTrailingEdge <= 0) continue;
      if (top == null || p.index < top.index) top = p;
    }
    if (top == null || _count <= 1) return 0;
    final h = top.itemTrailingEdge - top.itemLeadingEdge;
    final within = h <= 0 ? 0.0 : (-top.itemLeadingEdge / h).clamp(0.0, 1.0);
    return ((top.index + within) / (_count - 1)).clamp(0.0, 1.0);
  }

  @override
  void jumpTo(double fraction) {
    if (_s._scroll.isAttached) _s._scroll.jumpTo(index: (fraction * (_count - 1)).round());
  }

  @override
  void addListener(VoidCallback listener) => _s._positions.itemPositions.addListener(listener);

  @override
  void removeListener(VoidCallback listener) => _s._positions.itemPositions.removeListener(listener);
}

/// Kept so the batch measurement path still has a JSON shape to write.
String encodeReport(Map<String, Object?> m) =>
    const JsonEncoder.withIndent('  ').convert(m);

