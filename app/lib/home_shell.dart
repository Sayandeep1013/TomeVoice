import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show SourceKind;

import 'ads/ad_views.dart';
import 'ads/ads.dart';
import 'ai/ai_chat_screen.dart';
import 'ai/chat/chat_store.dart';
import 'ai/ai_keys.dart';
import 'ai/memory/memory_background.dart';
import 'ai/memory/memory_service.dart';
import 'ai/memory/series_store.dart';
import 'app_update.dart';
import 'audiobook_player.dart' show AudiobookSession;
import 'cloud_voices.dart';
import 'eleven_labs.dart';
import 'vocabulary.dart';
import 'dictionary/dictionaries.dart';
import 'vocabulary_screen.dart';
import 'play_update.dart';
import 'auto_backup.dart';
import 'auto_download.dart';
import 'background_check.dart';
import 'backup.dart';
import 'backup_flow.dart';
import 'book_tint.dart';
import 'brand.dart';
import 'browse_screen.dart';
import 'categories_screen.dart';
import 'comic_reader.dart' show playInOpenComic;
import 'download_queue.dart';
import 'error_log.dart';
import 'export_audio_sheet.dart';
import 'guide.dart';
import 'history_screen.dart';
import 'journal.dart';
import 'journal_screen.dart';
import 'keep_alive.dart';
import 'library_screen.dart';
import 'library_store.dart';
import 'listening_session.dart' show BackgroundReading;
import 'marks.dart';
import 'neural_voices.dart';
import 'own_fonts.dart';
import 'prefs.dart';
import 'premium_store.dart';
import 'reader_screen.dart';
import 'reading_rules.dart';
import 'saved_screen.dart';
import 'scheduler.dart' show PlaybackScheduler;
import 'secrets.dart';
import 'stats.dart';
import 'stats_screen.dart';
import 'settings_screen.dart';
import 'sources/bridge.dart';
import 'sync.dart';
import 'sources/net.dart';
import 'sources/source_engine.dart';
import 'sources/source_store.dart';
import 'speech_service.dart';
import 'starter.dart';
import 'updates.dart';
import 'updates_screen.dart';
import 'scene.dart';
import 'theme.dart';
import 'ui.dart';
import 'update_flow.dart';
import 'store_build.dart';

/// The library as the app keeps it open: its folder, the books, the
/// sources (web novels) and the check for their new chapters, with the
/// settings, rules, marks, stats and natural voices attached beside them.
typedef OpenLibrary = ({String dir, LibraryStore store, SourceStore sources, Updates updates});

/// The shelf's part of the library: its folder and its books, with the
/// settings. What else is attached beside them comes a moment after (see
/// LibraryStore.attached).
typedef OpenShelf = ({String dir, LibraryStore store});

({String dir, Future<OpenShelf> shelf, Future<OpenLibrary> opened})? _library;

/// Open the library, once for each folder: the shelves, and a book started
/// from outside the app with no screen at all (backgroundMain, then the
/// shelves when TomeVoice is opened onto the same engine), share it. Two
/// stores would each write their own copy of library.json over the other's.
Future<OpenLibrary> openLibrary() async => (await _opening()).opened;

/// The library as far as the shelf needs it: done before the rest of
/// [openLibrary], which goes on behind it.
Future<OpenShelf> openShelf() async => (await _opening()).shelf;

Future<({Future<OpenShelf> shelf, Future<OpenLibrary> opened})> _opening() async {
  final dir = await const SpeechService().outputDir();
  if (dir == null) throw const FileSystemException('No storage');
  final known = _library;
  if (known != null && known.dir == dir) return (shelf: known.shelf, opened: known.opened);
  final shelf = Completer<OpenShelf>();
  _libraryAttached = false;
  final opened = _open(dir, shelf);
  _library = (dir: dir, shelf: shelf.future, opened: opened);
  unawaited(opened.then((_) {
    if (identical(_library?.opened, opened)) _libraryAttached = true;
  }, onError: (Object _) {}));
  // Failed, it is tried again when next asked. (Told first, before anyone
  // waiting for it hears.)
  unawaited(opened.then((_) {}, onError: (Object _) {
    if (identical(_library?.opened, opened)) _library = null;
  }));
  // A failure is the whole opening's, told there: not unheard here too.
  unawaited(shelf.future.then((_) {}, onError: (Object _) {}));
  return (shelf: shelf.future, opened: opened);
}

/// Whether all [openLibrary] attaches is attached, not only the shelf's
/// part: tests wait for it as they wait for the shelf (the app's pages
/// wait for LibraryStore.attached).
@visibleForTesting
bool get libraryAttached => _libraryAttached;
bool _libraryAttached = false;

Future<OpenLibrary> _open(String dir, Completer<OpenShelf> shelf) async {
  try {
    return await _openAll(dir, shelf);
  } on Object catch (e, s) {
    if (!shelf.isCompleted) shelf.completeError(e, s);
    rethrow;
  }
}

Future<OpenLibrary> _openAll(String dir, Completer<OpenShelf> shelf) async {
  // How long each step took, for the log (see _StartTimes).
  final took = _StartTimes();
  // A restore the app stopped in the middle of is finished or undone first,
  // before any store reads the library half swapped.
  await took('restore check', clearStaleRestore(Directory(dir)));
  final prefs = await took('settings', ListeningPrefs.load(dir));
  // Steady 60 Hz is put on before the first frame from Android's own copy;
  // sent again so a restored setting holds.
  unawaited(const SpeechService().steadyRate(prefs.steady60));
  // The Play build lists more natural voices only when asked to.
  NeuralCatalog.wide = prefs.moreVoices;
  // The reader's own font, if it is the page's, before a book opens.
  if (prefs.bookFont == BookFont.own) await took('own font', OwnFonts.use(dir, prefs.ownFont));
  // Whether Premium is this reader's (the Play build), before anything it
  // holds is drawn.
  if (playBuild) await took('premium', Premium.instance.load(dir));
  final store = LibraryStore(Directory(dir));
  _settleWhenLeft(store);
  // What the error log must never write, whatever an error says: every
  // book's title, author, series and tags, and the secret shelves' names.
  void keepOutOfLog() => unawaited(store.index(all: true).then((idx) {
        ErrorLog.instance.privateWords = [
          for (final e in idx.entries) ...[e.title, ...e.authors, ...e.tags, if (e.seriesName != null) e.seriesName!],
          for (final c in idx.categories)
            if (c.secret) c.name,
        ];
      }, onError: (Object _) {}));
  store.changes.addListener(keepOutOfLog);
  keepOutOfLog();
  // The covers' colours, which the shelf's tiles and the app's accent take.
  await took('tints', TintCache.instance.attach(Directory(dir)));
  // The shelf shows now. The sources, the long jobs and the stores the
  // reader and a book's page read are attached behind it: they held the
  // shelf up (nine files, the web view's agent, the cookies), and a page
  // that reads them waits for them (LibraryStore.attached).
  final attached = Completer<void>();
  store.attaching(attached.future);
  took.shelf();
  shelf.complete((dir: dir, store: store));
  try {
    final open = await _attach(dir, store, prefs, took);
    attached.complete();
    return open;
  } on Object catch (e, s) {
    attached.completeError(e, s);
    rethrow;
  }
}

/// What [openLibrary] attaches beside the shelf's [store].
Future<OpenLibrary> _attach(String dir, LibraryStore store, ListeningPrefs prefs, _StartTimes took) async {
  // Sources live in internal storage, moved there once from the library's
  // folder (which other apps can read on Android 8 to 10).
  final internal = await took('sources folder', SourcesBridge.sourcesRoot());
  // So do the passwords (Secrets), moved the first time they are read.
  if (internal != null) Secrets.home = Directory(internal);
  // ElevenLabs voices on the reader's own key: the key and its voices, read
  // before a book asks for its voice (in both builds).
  unawaited(ElevenLabs.instance.open(Directory(dir)));
  // Cloud voices (OpenAI, Google, Azure) on the reader's own keys too.
  unawaited(CloudVoices.instance.open(Directory(dir)));
  final sources = await took('sources', SourceStore.open(Directory(internal ?? dir), legacyRoot: Directory(dir)));
  // Sources ask as the phone's own browser does (see Net.userAgent): with
  // the agent kept last run, the web view asked again once the shelf is up.
  // Asked first, it held the start up (the web view loads on the main
  // thread, a few hundred ms on a cold start).
  final saved = await sources.savedUserAgent();
  if (saved != null) {
    Net.userAgent = saved;
    unawaited(Future<void>.delayed(const Duration(seconds: 3), () => _askUserAgent(sources)));
  } else {
    // The first run: none kept yet, so asked now.
    await took('web view agent', _askUserAgent(sources));
  }
  await took('cookies', Net.instance.attach(sources.dir));
  SourceEngine.instance.attach(sources);
  // Long jobs (downloads, memories) kept going in the background, and what
  // the last run left going, to pick up (keep_alive.dart).
  await took('long jobs', LongJobs.instance.attach(Directory(dir)));
  // Chapters left downloading when the app last closed carry on.
  unawaited(DownloadQueue.instance.attach(store));
  // Each reads its own file, and none needs another: read together, not one
  // after another.
  await took(
    'stores',
    Future.wait([
      ReadingRules.instance.attach(Directory(dir)),
      MarkStore.instance.attach(Directory(dir)),
      JournalStore.instance.attach(Directory(dir)),
      // Books whose memories are read together, as a series.
      SeriesStore.instance.attach(Directory(dir)),
      // The reader's AI keys (kept with the catalogue passwords) and their use.
      AiRing.instance.attach(Directory(dir)),
      StatsStore.instance.attach(Directory(dir)),
      // Words looked up, to learn.
      VocabularyStore.instance.attach(Directory(dir)),
      // The reader's own dictionaries, to look words up in (the list only:
      // each is opened at its first look-up).
      Dictionaries.instance.attach(Directory(dir)),
    ]),
  );
  // AI chat's conversations, and what it keeps about the reader: read in
  // after, not waited for (every chat is read whole; the shelf needs none).
  unawaited(ChatStore.instance.attach(Directory(dir)));
  MemoryService.instance.attach(store);
  // A memory that was being built when the app last closed goes on, once
  // TomeVoice is in front (not for a book read from outside it).
  LongJobs.instance.whenInFront(() => unawaited(MemoryService.instance.resumeInterrupted()));
  // Memories built with the app closed, while the AI has a key.
  unawaited(MemoryBackground.apply(prefs));
  AiRing.instance.addListener(() => unawaited(MemoryBackground.apply(ListeningPrefs.loaded ?? prefs)));
  NeuralVoices.instance.attach(Directory(dir));
  // One check for the whole engine (the shelves', the Updates page's, and
  // the closed-app check's worker's, see checkInApp), which queues the new
  // chapters of novels that download them by themselves.
  final updates = Updates(store, auto: AutoDownloads());
  took.done();
  return (dir: dir, store: store, sources: sources, updates: updates);
}

/// The phone's web view agent, for the sources to ask with, kept for the
/// next run and for the check made with the app closed.
Future<void> _askUserAgent(SourceStore sources) async {
  try {
    final agent = await const SpeechService().webUserAgent();
    if (agent == null || agent.isEmpty) return;
    Net.userAgent = agent;
    await sources.saveUserAgent(agent);
  } on Object {
    // The one kept, or the built-in one, will do.
  }
}

/// How long each step of opening the library took: written to the phone's
/// log (logcat) at every start, and to the error log when the whole took
/// longer than [slow], so that a slow start can be told apart.
class _StartTimes {
  static const slow = Duration(seconds: 2);

  final _watch = Stopwatch()..start();
  final _steps = <String>[];

  Future<T> call<T>(String step, Future<T> work) async {
    final from = _watch.elapsedMilliseconds;
    try {
      return await work;
    } finally {
      _steps.add('$step ${_watch.elapsedMilliseconds - from} ms');
    }
  }

  /// The shelf could show from here.
  void shelf() => _steps.add('shelf at ${_watch.elapsedMilliseconds} ms');

  void done() {
    final total = _watch.elapsed;
    final line = 'Opening the library took ${total.inMilliseconds} ms: ${_steps.join(', ')}';
    debugPrint(line);
    if (total > slow) ErrorLog.instance.record('Slow start. $line', null);
  }
}

/// What the closed-app check's worker asks of this engine when it finds it
/// up (TomeVoice open, left in the background with Back, or reading a book
/// with no screen) instead of starting an engine of its own: two engines
/// must never write the library at once. The check runs here, on the
/// engine's one [Updates] (a check already running is joined), and what to
/// tell the reader is worded as from away from the app (see
/// describeNewChapters). Nothing when checks are turned off, or one ended
/// in the last [recent] (the app checks on opening, and on coming back).
Future<Map<String, Object?>> checkInApp({Duration recent = const Duration(minutes: 30)}) async {
  final started = DateTime.now();
  final library = await openLibrary();
  if (UpdateEvery.byName(ListeningPrefs.loaded?.updateEvery).interval == null) return const {'found': 0};
  final updates = library.updates;
  if (!updates.running.value) {
    final last = await updates.lastChecked();
    if (last != null && DateTime.now().difference(last) < recent) return const {'found': 0};
  }
  final r = await updates.checkAll();
  // Behind the screen, chapters it queued to download by themselves come
  // down while the worker waits for this answer: its run is what keeps the
  // phone from freezing TomeVoice meanwhile (the downloads' own service may
  // not start from the background). The worker gives it nine minutes.
  if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
    await DownloadQueue.instance.settledBy(started.add(const Duration(minutes: 7)));
  }
  return describeNewChapters(library.store, r.added);
}

/// The reading places the library keeps in memory a few seconds (see
/// LibraryStore.saveCursor) are written at once when the app is put away,
/// a screen is left (a book's, most often) or reading pauses.
void _settleWhenLeft(LibraryStore store) {
  placeSettler.store = store;
  void settle() => unawaited(placeSettler.store?.settlePlaces().catchError((Object _) {}));
  PlaybackScheduler.onPaused = settle;
  _appLeft ??= AppLifecycleListener(onHide: settle, onPause: settle, onDetach: settle);
}

AppLifecycleListener? _appLeft;

/// Leaving a screen writes the places the library was keeping in memory,
/// and the reader's own save as it closes, a moment after, is written at
/// once (LibraryStore.settlePlaces). For the app's navigator (main.dart).
class PlaceSettler extends NavigatorObserver {
  LibraryStore? store;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) unawaited(store?.settlePlaces().catchError((Object _) {}));
  }
}

final placeSettler = PlaceSettler();

/// The app around the screens: storage and settings are opened once here,
/// and the menu (top left of the library) moves between them.
class HomeShell extends StatefulWidget {
  const HomeShell({super.key});

  @override
  State<HomeShell> createState() => _HomeShellState();
}

enum _Place { library, browse, updates, history }

/// How often a moving place (reading) redraws the home-screen widgets.
const widgetsPlaceEvery = Duration(seconds: 45);

class _HomeShellState extends State<HomeShell> with WhenShown<HomeShell> {
  Timer? _followTimer;
  Timer? _widgetTimer;
  StreamSubscription<Map<String, Object?>>? _widgetEvents;
  StreamSubscription<Map<String, Object?>>? _shownEvents;
  AppLifecycleListener? _lifecycle;
  bool _offering = false;

  /// The version offered since the app started: once a run is enough, even
  /// if Android's installer was backed out of.
  String? _offered;

  /// When the widgets were last redrawn from here.
  DateTime? _widgetsDrawn;

  /// The widgets show the library and the streak: redraw them a moment after
  /// a change.
  void _scheduleWidgets() {
    _widgetTimer?.cancel();
    _widgetTimer = Timer(const Duration(seconds: 3), _drawWidgets);
  }

  /// A place moved: while reading that is about once a sentence, and the
  /// widget's progress moves by a hair, so at most every
  /// [widgetsPlaceEvery]. Play, pause and a new book redraw them at once
  /// from the reading service.
  void _schedulePlaceWidgets() {
    if (_widgetTimer?.isActive ?? false) return;
    final drawn = _widgetsDrawn;
    final since = drawn == null ? widgetsPlaceEvery : DateTime.now().difference(drawn);
    final wait = since >= widgetsPlaceEvery ? const Duration(seconds: 3) : widgetsPlaceEvery - since;
    _widgetTimer = Timer(wait, _drawWidgets);
  }

  void _drawWidgets() {
    _widgetsDrawn = DateTime.now();
    unawaited(const SpeechService().refreshWidgets());
  }

  /// A widget was tapped: open its book (and play it), or Stats.
  Future<void> _fromWidget() async {
    final store = _store;
    if (store == null) return;
    final launch = await const SpeechService().widgetLaunch();
    if (launch == null || !mounted) return;
    // A save as audio's notification: how far it is, over whatever shows.
    if (launch['page'] == 'export') {
      await showRunningExport(context);
      return;
    }
    if (launch['page'] == 'stats') {
      unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AdFoot(child: StatsScreen(store: store)))));
      return;
    }
    // The reading card: the book where the voice reads. Read from a book's
    // page that is still up (the app put away), that page is already it.
    if (launch['page'] == 'reading') {
      // Or the audiobook playing.
      final id = BackgroundReading.current.value?.bookId ?? AudiobookSession.current.value?.id;
      if (id == null) return;
      final entry = (await store.list()).where((e) => e.id == id).firstOrNull;
      if (entry == null || !mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
      await openBook(context, store, entry, adBefore: false);
      return;
    }
    // The new-chapters notification: the Updates page.
    if (launch['page'] == 'updates') {
      Navigator.of(context).popUntil((r) => r.isFirst);
      setState(() {
        _place = _Place.updates;
        _visited.add(_Place.updates);
      });
      return;
    }
    final id = launch['book'] as String?;
    final entry = (await store.list()).where((e) => e.id == id).firstOrNull;
    if (entry == null || !mounted) return;
    // A comic played while its reader is open: read there, not closed and
    // opened again.
    if (launch['play'] == true && playInOpenComic(entry.id)) return;
    // Back to the shelf first, so the book opens on top of it once.
    Navigator.of(context).popUntil((r) => r.isFirst);
    await openBook(context, store, entry, autoplay: launch['play'] == true, adBefore: false);
  }

  @override
  void dispose() {
    PlayUpdates.ready.removeListener(_playReady);
    _followTimer?.cancel();
    _widgetTimer?.cancel();
    _aheadTimer?.cancel();
    unawaited(_widgetEvents?.cancel());
    unawaited(_shownEvents?.cancel());
    _lifecycle?.dispose();
    ListeningPrefs.revision.removeListener(_scheduleChecks);
    _store?.changes.removeListener(_scheduleFollow);
    _store?.placeChanges.removeListener(_scheduleFollow);
    _store?.changes.removeListener(_scheduleWidgets);
    _store?.placeChanges.removeListener(_schedulePlaceWidgets);
    _store?.placeChanges.removeListener(_scheduleSync);
    super.dispose();
  }

  /// A place was saved: sync once the library shows again (the book was
  /// left), or soon if it already shows (a book reading on behind it).
  void _scheduleSync() => whenShown(BookSync.instance.soon);

  /// The app's accent follows the book being read: the one opened last.
  /// Debounced, since every saved place is a change to the library; and
  /// kept for when the shell shows again. A new accent rebuilds the whole
  /// app and eases its theme across for 300 ms: done behind the reader
  /// (which has the book's colours of its own anyway) it was a stutter in
  /// the reading a moment after each book opened.
  void _scheduleFollow() {
    _followTimer?.cancel();
    _followTimer = Timer(const Duration(milliseconds: 600), () => whenShown(_follow));
  }

  Future<void> _follow() async {
    final store = _store;
    if (store == null) return;
    final entries = await store.list();
    final current = entries.where((e) => e.openedAt != null).firstOrNull;
    final tint = current == null ? 0 : await TintCache.instance.resolve(current.id, current.shownCover);
    final next = tint == 0 ? null : tint;
    if (next == Skin.followTint) return;
    Skin.followTint = next;
    // At once, not eased across: the eased change rebuilt every screen
    // reading the theme each frame for its 300 ms, just as the shelf came
    // back from a book (a palette picked in Settings still eases).
    Skin.snapThemeOnce = true;
    // The app's theme is rebuilt on this; nothing is saved.
    ListeningPrefs.revision.value++;
  }

  /// How long after the shelf is up the book being read is laid out ahead.
  static const _layoutAhead = Duration(milliseconds: 800);
  Timer? _aheadTimer;

  /// The book being read (opened last) laid out ahead and kept, as opening
  /// it keeps it (LibraryStore.layOutAhead): opening it then reads nothing
  /// but its place. Not a web novel's (its chapters are fetched as it
  /// opens), an audiobook's or a comic's (they have no text), nor while
  /// the app is not in front.
  Future<void> _layOutCurrent(LibraryStore store) async {
    if (!mounted) return;
    try {
      final current = (await store.list()).where((e) => e.openedAt != null).firstOrNull;
      if (current == null || current.isWeb || current.isAudiobook || current.source == SourceKind.comic) return;
      await store.layOutAhead(current.id);
    } on Object {
      // Laid out when it is opened, as before.
    }
  }

  LibraryStore? _store;
  SourceStore? _sources;
  Updates? _updates;
  String? _error;
  _Place _place = _Place.library;

  /// The places opened so far: each is built on its first visit and kept
  /// from then on. Built all at once, Browse, Updates and History were made
  /// in the same frames as the library fading in from the opening lockup.
  final _visited = <_Place>{_Place.library};

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    try {
      // Already open if a book began reading with no screen (openLibrary).
      // The shelf first; what is attached beside it follows (see
      // LibraryStore.attached).
      final (:dir, :store) = await openShelf();
      if (mounted) setState(() => _store = store);
      final (dir: _, store: _, :sources, :updates) = await openLibrary();
      StatsStore.instance.onSaved = _scheduleWidgets;
      if (mounted) {
        setState(() {
          _sources = sources;
          _updates = updates;
        });
      }
      // The book being read, laid out ahead once the shelf has settled, so
      // Continue, the dock's Play, a widget or a headset opens it at once.
      _aheadTimer = Timer(_layoutAhead, () => unawaited(_layOutCurrent(store)));
      // An import a crash stopped leaves the picker's copy (and a restore
      // that was, its unpacked one: cleared as the library opened).
      unawaited(store.sweepIncoming());
      unawaited(sweepUpdateDownloads());
      // A restore just made starts the app again: say what it did.
      unawaited(takeRestoreReport(Directory(dir)).then((report) {
        if (report != null && mounted) showSnack(context, report, long: true);
      }));
      // A saved place can make another book the one being read, and moves
      // the widgets' progress on.
      store.changes.addListener(_scheduleFollow);
      store.placeChanges.addListener(_scheduleFollow);
      store.changes.addListener(_scheduleWidgets);
      store.placeChanges.addListener(_schedulePlaceWidgets);
      // A widget may have opened the app.
      unawaited(_fromWidget());
      _widgetEvents = SpeechService.events.where((e) => e['type'] == 'widgetLaunch').listen((_) => _fromWidget());
      // TomeVoice opened again onto a save as audio that went on with no
      // window (swiped away from Recents): how far it is shows again.
      _shownEvents = SpeechService.events.where((e) => e['type'] == 'shown').listen((_) {
        if (mounted) unawaited(showRunningExport(context));
      });
      unawaited(_follow());
      // A fresh install may be someone moving over: from the older
      // TomeVoice (another app id), or from another phone.
      final fresh = !File('$dir/starter.json').existsSync() && (await store.list(all: true)).isEmpty;
      // Its first launch has no settings kept either: then the guide, once.
      // An update has its shelf (and the starter's mark) and settings.
      if (fresh) unawaited(_welcome(store, guide: !File('$dir/prefs.json').existsSync()));
      // A new install's first shelf: a classic and two web novels.
      unawaited(Starter.seed(Directory(dir), store, sources));
      // A newer TomeVoice: on opening, and on coming back to the app.
      if (playBuild) PlayUpdates.ready.addListener(_playReady);
      // Ads (the Play build only): Google's consent, then the ads SDK,
      // unless Premium means no ad will show (ads/ads.dart): Play is asked
      // about the purchase first.
      if (playBuild) {
        unawaited(Premium.instance.refresh().then((_) => adsBuild ? Ads.instance.start() : null));
      }
      Future<void>.delayed(const Duration(seconds: 8), () => _offerUpdate(Directory(dir)));
      // Fixed sources: the lists are read again at most daily while the app
      // is used, so Browse and Sources can say an update is waiting.
      Future<void>.delayed(const Duration(seconds: 6), () => _refreshSources(sources));
      // An automatic backup, when one is due (Settings > Library).
      AutoBackup.start(store);
      // Places, quotes and reading time to the reader's sync server, when
      // one is set up: on opening, and on coming back from a book.
      BookSync.instance.start(store);
      store.placeChanges.addListener(_scheduleSync);
      _lifecycle = AppLifecycleListener(onResume: () {
        // A payment that went through while the app was away.
        if (playBuild) unawaited(Premium.instance.refresh());
        unawaited(_offerUpdate(Directory(dir)));
        unawaited(_refreshSources(sources));
        unawaited(_checkChapters(updates));
      });
      // New chapters, at most as often as the reader asked, a moment after
      // the shelf is up so opening the app stays quick; on coming back to
      // the app too; and with the app closed (background_check.dart).
      Future<void>.delayed(const Duration(seconds: 4), () => _checkChapters(updates));
      unawaited(_scheduleChecks());
      ListeningPrefs.revision.addListener(_scheduleChecks);
    } on Object catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  /// The interval the background check was last given, so it is only asked
  /// for again when the reader changes it.
  (UpdateEvery, bool)? _scheduled;

  Future<void> _scheduleChecks() async {
    final every = UpdateEvery.byName(ListeningPrefs.loaded?.updateEvery);
    final charging = ListeningPrefs.loaded?.checkCharging ?? false;
    if ((every, charging) == _scheduled) return;
    _scheduled = (every, charging);
    try {
      await BackgroundChecks.schedule(every, charging: charging);
    } on Object {
      _scheduled = null;
    }
  }

  /// Check for new chapters if one is due. A check made with the app closed
  /// that is still running stops before its next write once the app is open
  /// (background_check.dart): it is waited for, as two engines must not
  /// write the library at once, and what it left is asked then. Chapter
  /// counts such a check found reach the shelf first.
  Future<void> _checkChapters(Updates updates) async {
    try {
      for (var waited = 0; await SourcesBridge.backgroundBusy(); waited++) {
        // A site that does not answer: given up on for now (two minutes),
        // and asked again on coming back to the app.
        if (waited >= 60 || !mounted) return;
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      await updates.takeCounts();
      // New chapters left to download by themselves (found with the app
      // closed, or off Wi-Fi): queued, if they may go now.
      await updates.takeWaiting();
      await updates.checkIfDue(UpdateEvery.byName(ListeningPrefs.loaded?.updateEvery));
    } on Object {
      // A failed check simply runs again next time.
    }
  }

  Future<void> _refreshSources(SourceStore sources) async {
    try {
      await sources.refreshIfDue();
    } on Object {
      // Offline: the next opening tries again.
    }
  }

  /// The guide is up over the shelf (a new install's first launch).
  bool _guiding = false;

  /// A new install: on its first launch the guide, once, then the offer to
  /// restore a backup, for someone moving over (after the guide, not
  /// hidden under it).
  Future<void> _welcome(LibraryStore store, {required bool guide}) async {
    final prefs = ListeningPrefs.loaded;
    if (guide && GuideScreen.onFirstLaunch && prefs != null && !prefs.guideShown) {
      prefs.guideShown = true;
      prefs.save();
      // The shelf in first, then the guide over it.
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (!mounted) return;
      _guiding = true;
      await showGuide(context);
      _guiding = false;
      await Future<void>.delayed(const Duration(seconds: 1));
    } else {
      await Future<void>.delayed(const Duration(seconds: 3));
    }
    _offerRestore(store);
  }

  void _offerRestore(LibraryStore store) {
    if (!mounted) return;
    showSnack(
      context,
      'Moving from another phone or an older TomeVoice? Restore your backup.',
      long: true,
      actionLabel: 'Restore',
      onAction: () => runRestore(context, store),
    );
  }

  /// A newer TomeVoice, offered in a dialog unless the reader skipped it or
  /// put it off. Asked on opening and on coming back to the app; GitHub is
  /// asked at most every few hours (see AppUpdates.check).
  Future<void> _offerUpdate(Directory root) async {
    // Not over the guide: asked again on coming back to the app.
    if (_offering || _guiding) return;
    _offering = true;
    try {
      // The Play build asks Play (play_update.dart), never GitHub.
      if (playBuild) {
        await _offerPlayUpdate(root);
        return;
      }
      final update = await AppUpdates.check(root);
      if (update == null || update.version == _offered || !mounted) return;
      if (!await AppUpdates.shouldOffer(root, update) || !mounted) return;
      _offered = update.version;
      await offerUpdate(context, update, root: root);
    } on Object {
      // The next opening asks again.
    } finally {
      _offering = false;
    }
  }

  /// The Play build's new version, from Play: offered unless skipped or put
  /// off (kept as AppUpdates keeps GitHub's, by Play's version number); once
  /// downloaded, a restart offered.
  Future<void> _offerPlayUpdate(Directory root) async {
    if (!await AppUpdates.enabled(root)) return;
    final info = await PlayUpdates.check();
    if (info == null || !mounted) return;
    if (info.downloaded) {
      offerPlayRestart(context);
      return;
    }
    if (!info.available) return;
    final key = 'play-${info.versionCode}';
    if (key == _offered) return;
    if (!await AppUpdates.shouldOffer(root, AppUpdate(version: key, url: '', title: '')) || !mounted) return;
    _offered = key;
    await offerPlayUpdate(context, info, root: root);
  }

  /// Play finished downloading while the app was open: a restart installs it.
  void _playReady() {
    if (PlayUpdates.ready.value && mounted) offerPlayRestart(context);
  }

  Future<void> _go(_Place place) async {
    final nav = Navigator.of(context);
    nav.pop(); // The drawer.
    // From a screen the drawer opened: back to the shell, at that place.
    nav.popUntil((r) => r.isFirst);
    // Browse and Updates read the sources, attached a moment after the
    // shelf shows.
    if (place != _Place.library && (_sources == null || _updates == null)) {
      try {
        final open = await openLibrary();
        _sources ??= open.sources;
        _updates ??= open.updates;
      } on Object {
        return;
      }
      if (!mounted) return;
    }
    setState(() {
      _place = place;
      _visited.add(place);
    });
  }

  /// A screen the drawer opens ([label] is its row): it has the drawer too,
  /// and its top bar shows Menu, as the library's does (ScreenTopBar). One
  /// picked from there takes its place, so Back always comes to the shell.
  Future<void> _push(String label, Widget Function(LibraryStore store) page) async {
    final store = _store;
    if (store == null) return;
    final nav = Navigator.of(context);
    nav.pop(); // The drawer.
    nav.popUntil((r) => r.isFirst);
    // Each reads what is attached a moment after the shelf shows.
    await store.attached;
    if (!mounted) return;
    nav.push(MaterialPageRoute<void>(
      builder: (_) => DrawerBackScaffold(
        canPop: true,
        onBack: () {},
        drawer: Builder(builder: (ctx) => _drawer(ctx, current: label)),
        body: Builder(
          builder: (ctx) => DrawerPage(
            openDrawer: () => Scaffold.of(ctx).openDrawer(),
            // A banner at the foot in the Play build (ads/ad_views.dart), but
            // not under AI chat's box to write in, nor on About.
            child: label == 'AI chat' || label == 'About' ? page(store) : AdFoot(child: page(store)),
          ),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final store = _store;
    final Widget body;
    // The library could not be opened (or not all of it): said, not a shelf
    // with half of it missing.
    if (store == null || _error != null) {
      body = DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: Center(
          child: _error == null
              ? const BrandLockup()
              : Padding(
                  padding: const EdgeInsets.all(Gap.xl),
                  child: Text('Could not open the library: $_error', textAlign: TextAlign.center),
                ),
        ),
      );
    } else {
      Widget place(_Place p, Widget Function() build) => _visited.contains(p) ? build() : const SizedBox.shrink();
      body = IndexedStack(
        index: _place.index,
        children: [
          LibraryScreen(store: store),
          place(_Place.browse, () => BrowseScreen(store: store, sources: _sources!)),
          place(_Place.updates, () => UpdatesScreen(store: store, updates: _updates!)),
          place(_Place.history, () => HistoryScreen(store: store)),
        ],
      );
    }
    return shownGate(DrawerBackScaffold(
      // Back closes the drawer, then goes from History to the library before
      // it leaves the app.
      canPop: _place == _Place.library,
      onBack: () => setState(() => _place = _Place.library),
      drawer: _drawer(context),
      // The library arrives from the opening lockup, and each place picked
      // in the drawer, the way a new screen does: over the same ground.
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        // One banner at the foot of the library, Browse, Updates and History
        // in the Play build (ads/ad_views.dart), kept still as they change.
        child: AdFoot(
          child: FadeIn(key: ValueKey(store == null), trigger: _place, overGround: true, child: body),
        ),
      ),
    ));
  }

  /// The drawer: on the shell, its place is lit; on a screen it opened
  /// ([current], that screen's row), that screen's row is.
  /// When the drawer was last built (it is built as it opens): its rows
  /// come in one after another from then.
  DateTime _drawerAt = DateTime.now();
  int _drawerRow = 0;

  Widget _drawer(BuildContext context, {String? current}) {
    _drawerAt = DateTime.now();
    _drawerRow = 0;
    bool on(_Place p) => current == null && _place == p;
    final scene = Skin.sceneOf(context);
    final list = SafeArea(
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: Gap.l),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.s, Gap.xl, Gap.xl),
                child: Row(
                  children: [
                    const BrandMark(size: 44),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('TomeVoice', style: Skin.heading(context, size: 26, weight: FontWeight.w500)),
                          Text('Any book, read aloud.',
                              style: Skin.title(context, size: 14, italic: true, weight: FontWeight.w400,
                                  color: Skin.inkSoftOn(context))),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              // Grouped by what each is for, a quiet heading over each group.
              _heading(context, 'Your books', first: true),
              _item(context, Icons.auto_stories_outlined, Icons.auto_stories_rounded, 'Library',
                  selected: on(_Place.library), onTap: () => _go(_Place.library)),
              _item(context, Icons.folder_copy_outlined, Icons.folder_copy_rounded, 'Categories',
                  selected: current == 'Categories', onTap: () => _push('Categories', (s) => CategoriesScreen(store: s))),
              _item(context, Icons.history_rounded, Icons.history_rounded, 'History',
                  selected: on(_Place.history), onTap: () => _go(_Place.history)),
              _item(context, Icons.bookmarks_outlined, Icons.bookmarks_rounded, 'Saved',
                  selected: current == 'Saved', onTap: () => _push('Saved', (s) => SavedScreen(store: s))),
              // Words looked up while reading, to learn.
              _item(context, Icons.spellcheck_rounded, Icons.spellcheck_rounded, 'Vocabulary',
                  selected: current == 'Vocabulary', onTap: () => _push('Vocabulary', (s) => VocabularyScreen(store: s))),
              _heading(context, 'Find books'),
              _item(context, Icons.travel_explore_rounded, Icons.travel_explore_rounded, 'Browse',
                  selected: on(_Place.browse), onTap: () => _go(_Place.browse)),
              _item(context, Icons.new_releases_outlined, Icons.new_releases_rounded, 'Updates',
                  selected: on(_Place.updates), onTap: () => _go(_Place.updates)),
              _heading(context, 'Thoughts and AI'),
              // The reading journal: what was thought, a page a book.
              _item(context, Icons.edit_note_outlined, Icons.edit_note_rounded, 'Journal',
                  selected: current == 'Journal', onTap: () => _push('Journal', (s) => JournalScreen(store: s))),
              // Talking with the AI. The books' memories and AI settings are
              // behind its buttons.
              _item(context, Icons.forum_outlined, Icons.forum_rounded, 'AI chat',
                  selected: current == 'AI chat', onTap: () => _push('AI chat', (s) => AiChatScreen(store: s))),
              _heading(context, 'App'),
              _item(context, Icons.settings_outlined, Icons.settings_rounded, 'Settings',
                  selected: current == 'Settings', onTap: () => _push('Settings', (s) => SettingsScreen(store: s))),
              _item(context, Icons.info_outline_rounded, Icons.info_rounded, 'About',
                  selected: current == 'About', onTap: () => _push('About', (store) => AboutScreen(root: store.root))),
              // Room for a scene's ornament at the foot.
              if (scene != null) const SizedBox(height: 120),
            ],
          ),
        );
    if (Skin.glassOn(context)) return _glassDrawer(context, list);
    if (scene == null) return Drawer(child: list);
    // A scene theme: the drawer is a piece of its place. A painted scene's
    // painting comes up undimmed at its foot (its roses, a brass corner, the
    // undergrowth), fading into the dark under the rows; the chalk scene has
    // its drawings, a crest at the top and one at the foot.
    final chalk = scene == Scene.sketch;
    return Drawer(
      backgroundColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(child: DecoratedBox(decoration: Skin.groundDecoration(context))),
          // Dark enough under the rows for every word on them; by day, in a
          // light scene, pale enough.
          Positioned.fill(
            child: ColoredBox(
              color: scene.light ? Skin.paletteOf(context).daySheet.withValues(alpha: 0.72) : const Color(0x8C000000),
            ),
          ),
          if (!chalk)
            Positioned.fill(
              child: IgnorePointer(
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (r) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x00000000), Color(0x00000000), Color(0xF2000000)],
                    stops: [0, 0.6, 1],
                  ).createShader(r),
                  child: DecoratedBox(decoration: Skin.groundDecoration(context)),
                ),
              ),
            ),
          if (chalk) ...[
            Positioned(top: MediaQuery.paddingOf(context).top + 4, right: 6, child: SceneOrnament(scene, foot: false, width: 64, height: 64)),
            Positioned(left: 0, right: 0, bottom: 0, child: Center(child: SceneOrnament(scene, foot: true, width: 200, height: 110))),
          ],
          list,
        ],
      ),
    );
  }

  /// The drawer where controls are glass: the same drawer, as tall and as
  /// wide as without glass and with the same corners, made of frosted
  /// glass. The theme's ground under a frost of its sheet (every word here
  /// reads on both, so on the frost between them), painted, not blurred:
  /// its list scrolls.
  Widget _glassDrawer(BuildContext context, Widget list) {
    final scene = Skin.sceneOf(context);
    final sheet = Theme.of(context).colorScheme.surface;
    const radius = BorderRadius.horizontal(right: Radius.circular(Radii.card));
    return Drawer(
      backgroundColor: Colors.transparent,
      elevation: 0,
      shadowColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: radius),
      child: GlassPanel(
        scene: Skin.glassLookOf(context),
        ground: Skin.groundDecoration(context),
        // Thinner over the glass scene's quiet grid; thicker over a
        // painting or a bright wash.
        frost: sheet.withValues(alpha: scene?.glass == true ? 0.7 : 0.82),
        radius: radius,
        child: list,
      ),
    );
  }

  /// A group's heading, with a rule above it (but the first's).
  Widget _heading(BuildContext context, String label, {bool first = false}) => Padding(
        padding: EdgeInsets.fromLTRB(Gap.xl + Gap.s, first ? 0 : Gap.s, Gap.xl, Gap.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!first) ...[
              // Glass where controls are glass: its hairline and bead.
              if (Skin.sceneOf(context) case final scene?)
                SceneDivider(scene)
              // Glass buttons on a plain theme: the glass hairline and bead
              // in the plain rule's one line of room, so every row stays
              // where it is without glass.
              else if (Skin.glassOn(context))
                SizedBox(
                  height: 1,
                  child: OverflowBox(maxHeight: 12, child: SceneDivider(Skin.glassLookOf(context))),
                )
              else
                Divider(height: 1, color: Skin.inkOn(context).withValues(alpha: 0.12)),
              const SizedBox(height: Gap.m),
            ],
            Eyebrow(label),
          ],
        ),
      );

  Widget _item(BuildContext context, IconData icon, IconData selectedIcon, String label,
      {bool selected = false, required VoidCallback onTap}) {
    // Glass: the chosen row a capsule of glass in the accent's tint, a row
    // lit from where it is pressed, as glass buttons are.
    if (!Skin.glassOn(context)) return _plainItem(context, icon, selectedIcon, label, selected: selected, onTap: onTap);
    final pill = BorderRadius.circular(Radii.pill);
    final row = InkWell(
      borderRadius: pill,
      onTap: onTap,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 14),
        child: Row(
          children: [
            Icon(selected ? selectedIcon : icon, color: selected ? Skin.accentInkOf(context) : Skin.inkSoftOn(context)),
            const SizedBox(width: Gap.l),
            Text(label,
                style: Skin.ui(
                    size: 16, weight: selected ? FontWeight.w700 : FontWeight.w500, color: Skin.inkOn(context))),
          ],
        ),
      ),
    );
    return Entrance(
      index: _drawerRow++,
      since: _drawerAt,
      always: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: 2),
        child: CustomPaint(
          painter: selected ? GlassChosenPainter(Skin.glassLookOf(context), Skin.accentOf(context)) : null,
          child: Material(
            type: MaterialType.transparency,
            child: GlassPress(night: Skin.isDark(context), radius: pill, child: row),
          ),
        ),
      ),
    );
  }

  Widget _plainItem(BuildContext context, IconData icon, IconData selectedIcon, String label,
          {bool selected = false, required VoidCallback onTap}) =>
      Entrance(
        index: _drawerRow++,
        since: _drawerAt,
        always: true,
        child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: 2),
        child: Material(
          // In a scene, the row you are on is made of its material (glass,
          // leather, silver...) with its emblem at the end; else a tint.
          color: selected && Skin.sceneOf(context) == null ? Skin.amber.withValues(alpha: 0.16) : Colors.transparent,
          borderRadius: BorderRadius.circular(Radii.pill),
          child: CustomPaint(
            painter: switch (Skin.sceneOf(context)) {
              final scene? when selected => SceneSelectionPainter(scene, Skin.amber),
              _ => null,
            },
            child: InkWell(
            borderRadius: BorderRadius.circular(Radii.pill),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 14),
              child: Row(
                children: [
                  Icon(selected ? selectedIcon : icon,
                      color: selected ? Skin.accentInkOf(context) : Skin.inkSoftOn(context)),
                  const SizedBox(width: Gap.l),
                  Text(label,
                      style: Skin.ui(
                          size: 16,
                          weight: selected ? FontWeight.w700 : FontWeight.w500,
                          color: Skin.inkOn(context))),
                ],
              ),
            ),
          ),
          ),
        ),
      ),
      );
}
