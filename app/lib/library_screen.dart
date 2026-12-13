import 'dart:async';
import 'dart:io' show File, Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'ads/ad_views.dart';
import 'ads/ads.dart' show AdBreak, AdPolicy, adsBuild;
import 'article.dart' show ArticleProblem;
import 'audiobook.dart'
    show AudiobookFiles, audioFilesAwayText, importAudiobookFolder, importAudiobooksAmong, isAudiobookFile;
import 'audiobook_player.dart' show AudiobookSession;
import 'book_actions.dart';
import 'book_card.dart';
import 'book_folders.dart';
import 'book_screen.dart';
import 'book_tint.dart';
import 'categories_screen.dart';
import 'duplicates.dart';
import 'folders.dart' show Folders, PickedFolder;
import 'import_screen.dart';
import 'library_store.dart';
import 'listening_session.dart';
import 'novel_link.dart';
import 'novel_screen.dart';
import 'ocr.dart';
import 'ocr_jobs.dart';
import 'ocr_sheet.dart';
import 'paste_sheet.dart';
import 'pictures.dart';
import 'pictures_sheet.dart';
import 'organise.dart';
import 'organise_sheets.dart';
import 'prefs.dart';
import 'reader_screen.dart';
import 'secret_shelf.dart';
import 'settings_screen.dart';
import 'shared_text.dart';
import 'speech_service.dart';
import 'scene.dart' show Scene, SceneFillPainter, SketchDiscPainter, SketchFillPainter;
import 'motion.dart' show ChangeGlow, OriginReveal, TapOrigin;
import 'theme.dart';
import 'ui.dart';
import 'voices.dart';

const _svc = SpeechService();

/// The View menu's items past its views and orders.
const _filterItem = 'filter';
const _duplicatesItem = 'duplicates';

/// The shelf.
///
/// Top: the menu, and search, Add books, view and Settings on the right.
/// Middle: one page per category, swiped sideways, with tabs that follow.
/// Bottom: the books you are in the middle of, one swipe apart, with a play
/// button: picking up where you left off is what this screen is for most
/// of the time, so it sits where the thumb is.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key, required this.store});

  final LibraryStore store;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _Importing {
  _Importing(this.name, {this.note});
  final String name;

  /// What is happening, when it is not a file being opened.
  final String? note;

  /// Pages read of how many: only the card listens, so a big PDF's pages
  /// counting up do not build the whole library again four times a second.
  final progress = ValueNotifier<(int, int)>((0, 0));
}

class _LibraryScreenState extends State<LibraryScreen> with WhenShown<LibraryScreen> {
  LibraryStore get _store => widget.store;
  LibraryIndex? _index;

  /// The shelf shown, which only the category pills follow: set as the
  /// pager passes half way, it was a setState of the whole library, every
  /// shelf in view built again in the middle of the swipe (frames dropped
  /// as categories were switched).
  final _shownShelf = ValueNotifier<int>(0);
  int get _page => _shownShelf.value;
  set _page(int page) => _shownShelf.value = page;

  /// The shelves' pager, made when the shelves first show. By then the
  /// index has been read, so it starts on the default shelf: made at once,
  /// it showed the first shelf for a frame and then cut to the default.
  PageController? _pager;
  PageController get _pages => _pager ??= PageController(initialPage: _page);

  /// Bumped when the shelf jumps to a far category, which then fades in.
  int _leap = 0;

  /// What the body showed last: nothing yet, the empty shelf, a search or
  /// the shelves.
  String _shownMode = 'none';

  /// Books that came onto the shelf after it first showed (imported, added
  /// from Browse), with when: each eases into its place once.
  final _arrived = <String, DateTime>{};
  _Importing? _importing;
  String _query = '';
  bool _searching = false;
  final _selected = <String>{};

  /// What the shelves are narrowed to (the View menu's Filter). Not kept
  /// past the app's closing; what no book shown has any more (a secret
  /// shelf shut) is dropped where it is used (ShelfFilter.within).
  ShelfFilter _filter = const ShelfFilter();
  final _searchController = TextEditingController();

  /// When each shelf (category, in list or covers) first showed: its books
  /// ease in that once, never again on a rebuild or a swipe back.
  final _introduced = <String, DateTime>{};

  /// Off while a book page opens from the Continue dock, so the cover does
  /// not fly in from a tile somewhere on the shelf behind it.
  bool _shelfHeroes = true;

  final _shelfKey = GlobalKey();

  /// The ground, which the fade at the shelf's foot draws again over it.
  final _groundLink = LayerLink();

  /// Files handed over by "Open with" arrive both as an event and as the
  /// pending-open value; whichever reaches us second is ignored.
  final _handled = <String>{};
  StreamSubscription<Map<String, Object?>>? _events;

  ListeningPrefs get _prefs => ListeningPrefs.loaded ?? ListeningPrefs.memory;
  bool get _selecting => _selected.isNotEmpty;

  @override
  void initState() {
    super.initState();
    unawaited(VoiceCatalog.instance.ensureLoaded());
    _events = SpeechService.events.listen(_onPlatformEvent);
    _store.changes.addListener(_refresh);
    _store.placeChanges.addListener(_placeSaved);
    ListeningPrefs.revision.addListener(_onPrefs);
    BackgroundReading.current.addListener(_onBackground);
    AudiobookSession.current.addListener(_onBackground);
    unawaited(_open());
    // Scans read with OCR while the app was away become books now.
    unawaited(OcrJobs.instance.attach(_store));
    _watchFolders();
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    _store.changes.removeListener(_refresh);
    _store.placeChanges.removeListener(_placeSaved);
    ListeningPrefs.revision.removeListener(_onPrefs);
    BackgroundReading.current.removeListener(_onBackground);
    AudiobookSession.current.removeListener(_onBackground);
    _folderLife?.dispose();
    _searchController.dispose();
    _pager?.dispose();
    _shownShelf.dispose();
    super.dispose();
  }

  void _onPrefs() {
    if (mounted) setState(() {});
  }

  /// A reader saved its place. The reader covers the shelf while it reads,
  /// so the shelf catches up once, when it shows again.
  void _placeSaved() => whenShown(_refresh);

  /// The index changed (a place saved, a cover changed): re-read it so the
  /// shelf order and progress are never a step behind.
  Future<void> _refresh() async {
    final idx = await _store.index();
    if (!mounted) return;
    setState(() {
      _noteArrivals(idx);
      _index = idx;
      _page = _page.clamp(0, idx.categories.length - 1);
    });
  }

  /// Book folders (book_folders.dart): looked through a moment after the
  /// shelf first shows, and on coming back to the app (at most every ten
  /// minutes), each time once the shelf is in view: not while a book reads
  /// on screen. Not in widget tests, which have no folders.
  AppLifecycleListener? _folderLife;

  void _watchFolders() {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    Future<void>.delayed(const Duration(seconds: 5), () {
      if (mounted) whenShown(_lookInFolders);
    });
    _folderLife = AppLifecycleListener(onResume: () {
      if (mounted && folderCheckDue(BookFolders.lastCheck, DateTime.now())) whenShown(_lookInFolders);
    });
  }

  void _lookInFolders() => unawaited(_checkFolders());

  /// New books in the watched folders brought in quietly, said once, with
  /// Undo; more than a few at once are offered instead.
  Future<void> _checkFolders() async {
    // An import under way: the next look.
    if (_importing != null) return;
    // The stores attached behind the shelf (a slow phone may take longer).
    if (!await _attached() || !mounted) return;
    final got = await BookFolders.checkQuietly(_store);
    if (!mounted || got == null || !got.anything) return;
    var queue = false;
    void say(String text, {String? action, VoidCallback? onAction}) {
      showSnack(context, text, long: true, actionLabel: action, onAction: onAction, queue: queue);
      queue = true;
    }

    if (got.added.isNotEmpty) {
      final added = [...got.added];
      say('${arrivalsText(added.length, got.from)}.', action: 'Undo', onAction: () => unawaited(_undoArrivals(added)));
    }
    if (got.scans > 0) {
      say('${got.scans == 1 ? 'A scanned PDF' : '${got.scans} scanned PDFs'} came into a book folder: add '
          '${got.scans == 1 ? 'it' : 'them'} with Add books to read with OCR.');
    }
    for (final (folder, files) in got.many) {
      say('${files.length} new books in ${folder.name}.', action: 'Look', onAction: () {
        if (mounted) unawaited(BookFolders.offer(context, _store, folder, files));
      });
    }
    for (final w in got.lost) {
      say('TomeVoice can no longer read ${w.name}, so its new books cannot appear.', action: 'Pick again', onAction: () {
        if (mounted) unawaited(BookFolders.pickAndOffer(context, _store, replacing: w));
      });
    }
  }

  /// Books a folder brought in quietly, taken out again (their files stay
  /// in the folder, and are not brought in again).
  Future<void> _undoArrivals(List<LibraryEntry> added) async {
    for (final e in added) {
      try {
        await _store.remove(e.id);
      } on Object catch (err) {
        if (mounted) _snack('Could not take out ${e.title}: $err');
      }
    }
  }

  /// Marks the books in [idx] that the shelf did not have, so they ease in.
  void _noteArrivals(LibraryIndex idx) {
    final before = _index;
    if (before == null) return;
    final had = {for (final e in before.entries) e.id};
    final now = DateTime.now();
    for (final e in idx.entries) {
      if (!had.contains(e.id)) _arrived[e.id] = now;
    }
  }

  Future<void> _open() async {
    try {
      final idx = await _store.index();
      if (!mounted) return;
      final start = idx.categories.indexWhere((c) => c.id == idx.defaultCategory);
      setState(() {
        _index = idx;
        _page = start < 0 ? 0 : start;
      });
      // Only if a change showed the shelves before this: then the pager
      // was made on the first shelf.
      if (_pager?.positions.length == 1) _pager!.jumpToPage(_page);
      final pending = await _svc.pendingOpen();
      if (pending.isNotEmpty && _handled.add(pending.first.path)) {
        await _importAll(pending, openAfter: true);
      }
      final share = await takePendingShare();
      if (share != null && _handled.add('share:${share.id}')) {
        await _readShared(share.text, subject: share.subject);
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(
        () => _index = const LibraryIndex(
          entries: [],
          categories: Category.defaults,
          defaultCategory: 'reading',
        ),
      );
      _snack('Could not open the library: $e');
    }
  }

  /// A scan just added, from its snack's Read with OCR (or at once, for
  /// pictures made a book, with [note] at the top of the sheet). True when
  /// something was said.
  Future<bool> _offerOcrFor(OcrOffer offer, {String? note}) async {
    final e = (await _store.index()).entries.where((e) => e.id == offer.bookId).firstOrNull;
    if (!mounted) return false;
    if (e == null) {
      if (note != null) _snack(note, long: true);
      return note != null;
    }
    return askForOcr(context, _store, e, note: note);
  }

  /// The dock's Play: the book reads aloud from where it was left, and the
  /// shelf stays. A scan not read yet has nothing to say: OCR is offered.
  Future<void> _playHere(LibraryEntry e) async {
    if (e.scan) {
      await askForOcr(context, _store, e);
      return;
    }
    // A backup restored here never brings an audiobook's files.
    if (e.audioAway) {
      _snack(audioFilesAwayText);
      return;
    }
    // A comic is read aloud in its reader, its pages following the voice.
    if (e.source == SourceKind.comic) return openBook(context, _store, e, autoplay: true);
    try {
      await BackgroundReading.startFrom(_store, e);
    } on Object catch (err) {
      _snack('Could not start reading: $err');
    }
  }

  /// A book began or stopped reading on in the background: the dock follows.
  void _onBackground() {
    if (mounted) setState(() {});
  }

  void _onPlatformEvent(Map<String, Object?> e) {
    if (e['type'] == 'openFiles') {
      // "Open with TomeVoice" or a share while the app is running: come back
      // to the shelf, import, open. Pictures (several shared from a gallery)
      // go to the pages sheet, to be made one book.
      final files = [
        for (final m in e['files'] as List? ?? const [])
          if (m is Map) PickedFile.fromMap(m),
      ];
      // Before the shelf has loaded, _open picks them up from pendingOpen.
      if (_index == null || files.isEmpty || !_handled.add(files.first.path)) return;
      unawaited(_svc.pendingOpen());
      Navigator.of(context).popUntil((r) => r.isFirst);
      unawaited(_importAll(files, openAfter: true));
    } else if (e['type'] == 'sharedText') {
      // A link or words shared to TomeVoice while it is running: back to
      // the shelf, then read. Before the shelf has loaded, _open picks it
      // up from the pending share instead.
      final share = shareOf(e);
      if (_index == null || share == null || !_handled.add('share:${share.id}')) return;
      unawaited(takePendingShare());
      Navigator.of(context).popUntil((r) => r.isFirst);
      unawaited(_readShared(share.text, subject: share.subject));
    } else if (e['type'] == 'openFailed') {
      _snack('Could not open that file: ${e['message']}');
    } else if (e['type'] == 'copyProgress') {
      _onCopying(e);
    }
  }

  /// Files picked or shared being copied in (MainActivity), told when the
  /// copy takes a while (an audiobook's gigabytes): shown as an import is,
  /// until the import itself takes over.
  _Importing? _copying;

  void _onCopying(Map<String, Object?> e) {
    if (!mounted) return;
    if (e['finished'] == true) {
      if (_importing != null && identical(_importing, _copying)) setState(() => _importing = null);
      _copying = null;
      return;
    }
    if (_importing == null) {
      final job = _Importing('${e['name'] ?? 'Files'}', note: 'Copying in…');
      _copying = job;
      setState(() => _importing = job);
    }
    final job = _copying;
    if (job != null && identical(_importing, job)) {
      job.progress.value = ((e['done'] as num? ?? 0).toInt(), (e['total'] as num? ?? 0).toInt());
    }
  }

  /// A link or words, shared or pasted: a page read as an article, a link
  /// to a book file imported as that book, anything else made a book; then
  /// shown as an opened file is, on its shelf and with its page open.
  Future<void> _readShared(String text, {String? subject, String? html}) async {
    final link = sharedLink(tidyShared(text));
    final job = _Importing(shareName(text), note: link == null ? null : 'Fetching the page…');
    setState(() => _importing = job);
    // A web novel's link, on the site of a source the reader has: its page
    // there, to add or read, not the one page as an article.
    if (link != null) {
      NovelLink? novel;
      try {
        novel = await novelOfLink(link);
      } on Object {
        novel = null;
      }
      if (!mounted) return;
      if (novel != null) {
        if (identical(_importing, job)) setState(() => _importing = null);
        final n = novel;
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => NovelScreen(store: _store, plugin: n.plugin, path: n.path, name: n.name),
        ));
        return;
      }
    }
    SharedOutcome? got;
    String? problem;
    var browse = false;
    try {
      got = await readShared(_store, text, subject: subject, html: html);
    } on ArticleProblem catch (e) {
      problem = e.message;
      browse = e.browse;
    } on ParseException catch (e) {
      problem = e.message;
    } on UnsupportedDocumentException catch (e) {
      problem = e.message;
    } on Object catch (e) {
      problem = 'Could not read that: $e';
    }
    if (!mounted) return;
    if (identical(_importing, job)) setState(() => _importing = null);
    if (problem != null) {
      showSnack(
        context,
        problem,
        long: true,
        actionLabel: browse && link != null ? 'Open' : null,
        onAction: browse && link != null ? () => unawaited(_svc.openUrl(link.toString())) : null,
      );
      return;
    }
    switch (got) {
      case SharedFile(:final file):
        await _importAll([file], openAfter: true);
      case SharedBook(:final entry):
        await _arrive(entry);
      case null:
    }
  }

  /// [entry], come from a share: the shelf it is on, then its page.
  Future<void> _arrive(LibraryEntry entry) async {
    final idx = await _store.index();
    if (!mounted) return;
    setState(() {
      _noteArrivals(idx);
      _index = idx;
    });
    final shown = idx.entries.where((e) => e.id == entry.id).firstOrNull;
    if (shown != null) {
      final page = idx.categories.indexWhere((c) => c.id == shown.categoryIn(idx.categories, idx.defaultCategory));
      if (page >= 0) _goToPage(page);
    }
    // A natural break in the Play build (ads/ad_views.dart).
    await adBreak(AdBreak.imported);
    if (!mounted) return;
    // One on a shut secret shelf asks for the phone's lock first.
    await _showBook(shown ?? entry);
  }

  /// The + button: books on this phone, or a link or words to paste.
  Future<void> _addMenu() async {
    if (_importing != null || !await _attached() || !mounted) return;
    final pick = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHeader('Add books'),
            SheetAction(
              icon: Icons.folder_open_rounded,
              label: 'Books on this phone',
              detail: 'EPUB, PDF, Word, Kindle, text, comics and audiobooks',
              onTap: () => Navigator.pop(ctx, 'files'),
            ),
            SheetAction(
              icon: Icons.folder_special_outlined,
              label: 'Books in a folder',
              detail: 'Pick a folder once; new books put there appear by themselves',
              onTap: () => Navigator.pop(ctx, 'folder'),
            ),
            SheetAction(
              icon: Icons.headphones_rounded,
              label: 'An audiobook folder',
              detail: 'Its MP3, M4B, M4A or OPUS files, as one book',
              onTap: () => Navigator.pop(ctx, 'audiobook'),
            ),
            SheetAction(
              icon: Icons.move_to_inbox_outlined,
              label: 'From Kindle, Play Books, Kobo…',
              detail: 'What other apps and shops let out, and how; highlights too',
              onTap: () => Navigator.pop(ctx, 'import'),
            ),
            SheetAction(
              icon: Icons.content_paste_rounded,
              label: 'Paste a link or text',
              detail: 'A web article, or any words you copied',
              onTap: () => Navigator.pop(ctx, 'paste'),
            ),
            SheetAction(
              icon: Icons.photo_library_outlined,
              label: 'Pictures of pages',
              detail: 'Photos or screenshots of a book, or take them now; read with OCR',
              onTap: () => Navigator.pop(ctx, 'pictures'),
            ),
            const SizedBox(height: Gap.s),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (pick) {
      case 'files':
        await _pick();
      case 'paste':
        await _paste();
      case 'pictures':
        await _picturesMenu();
      case 'audiobook':
        await _audiobookFolder();
      case 'folder':
        await showBookFolders(context, _store);
      case 'import':
        await Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) => ImportScreen(store: _store, onBooks: _pick),
        ));
    }
  }

  /// Paste a link or text: what was copied, in a field to change before
  /// it goes in (from Android 12 the phone says the clipboard was read,
  /// once the reader has asked for it here).
  Future<void> _paste() async {
    final got = await askPaste(context);
    if (got == null || !mounted) return;
    await _readShared(got.text, html: got.html);
  }

  /// Pictures of pages: ones on the phone, or photos taken now.
  Future<void> _picturesMenu() async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHeader('Pictures of pages'),
            SheetAction(
              icon: Icons.photo_library_outlined,
              label: 'Choose pictures',
              detail: 'Photos, screenshots or scans already on the phone',
              onTap: () => Navigator.pop(ctx, 'choose'),
            ),
            SheetAction(
              icon: Icons.photo_camera_outlined,
              label: 'Take photos',
              detail: 'With the camera, one page after another',
              onTap: () => Navigator.pop(ctx, 'take'),
            ),
            const SizedBox(height: Gap.s),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (pick) {
      case 'choose':
        await _pickPictures();
      case 'take':
        await _takePhotos();
    }
  }

  /// Pictures of pages, picked on the phone, made one book.
  Future<void> _pickPictures() async {
    if (_importing != null) return;
    try {
      final files = await _svc.pickPictures();
      if (files.isEmpty) return;
      await _importAll(files, openAfter: true);
    } on PlatformException catch (e) {
      _snack(e.message ?? e.code);
    }
  }

  /// Photos of pages taken now, one after another, made one book: the
  /// first here, the rest from the pages sheet's Take another.
  Future<void> _takePhotos() async {
    if (_importing != null) return;
    final PickedFile? first;
    try {
      first = await _svc.takePhoto(fresh: true);
    } on PlatformException catch (e) {
      _snack(e.code == 'NO_CAMERA' ? 'This phone has no camera app to take photos with.' : (e.message ?? e.code));
      return;
    }
    if (first == null || !mounted) {
      await _svc.dropPhotos();
      return;
    }
    await _importAll([first], openAfter: true, taken: true);
  }

  /// One more photo for the book being made (the pages sheet's Take
  /// another); null when the reader came back without one.
  Future<PickedFile?> _takeAnother() async {
    try {
      return await _svc.takePhoto();
    } on PlatformException catch (e) {
      if (e.code == 'NO_CAMERA') {
        throw PlatformException(code: e.code, message: 'This phone has no camera app to take photos with.');
      }
      rethrow;
    }
  }

  /// [pictures], picked or shared together, bound into one PDF of their
  /// pages, once the reader has named the book and put its pages in order
  /// (the pages sheet); null if they would rather not. [taken]: photos
  /// taken in the app, in the order taken, with more to take from the
  /// sheet. Their copies go once bound (or not). What went wrong is added
  /// to [failures].
  Future<PickedFile?> _bindPictures(List<PickedFile> pictures, List<String> failures, {bool taken = false}) async {
    try {
      final book = await askPicturesBook(
        context,
        taken ? pictures : inPageOrder(pictures),
        takeAnother: taken ? _takeAnother : null,
      );
      if (book == null || !mounted) return null;
      final title = book.title;
      final job = _Importing(title, note: 'Putting the pages together…');
      setState(() => _importing = job);
      final sub = SpeechService.events.listen((e) {
        if (e['type'] == 'importProgress' && mounted) {
          job.progress.value = (e['done'] as int? ?? 0, e['total'] as int? ?? 0);
        }
      });
      try {
        final made = await _svc.bindPictures(
          [for (final p in book.pages) p.path],
          name: picturesFileName(title),
          title: title,
        );
        final path = made.path;
        final none = made.pages == 0 || path == null;
        failures.addAll(picturesLeftOut(skipped: made.skipped, heic: made.heic, none: none));
        if (none) return null;
        return PickedFile(path: path, name: picturesFileName(title), mime: 'application/pdf');
      } finally {
        await sub.cancel();
      }
    } on PlatformException catch (e) {
      failures.add(e.message ?? e.code);
      return null;
    } finally {
      for (final p in pictures) {
        await LibraryStore.dropIncoming(File(p.path));
      }
      if (taken) await _svc.dropPhotos();
    }
  }

  /// An audiobook's folder, picked: its files copied in as one audiobook
  /// (audiobook.dart), opened once it is in.
  Future<void> _audiobookFolder() async {
    if (_importing != null) return;
    final held = await AudiobookFiles.heldFolders();
    final PickedFolder? folder;
    try {
      folder = await const Folders().pick();
    } on PlatformException catch (e) {
      _snack(e.message ?? e.code);
      return;
    }
    if (folder == null || !mounted) return;
    final job = _Importing(folder.name, note: 'Copying the audiobook in…');
    // Once copied: its files' tags read, and moved into the library.
    final bringing = _Importing(folder.name, note: 'Bringing in the audiobook…');
    setState(() => _importing = job);
    final sub = SpeechService.events.listen((e) {
      if (e['type'] == 'importProgress' && mounted) {
        job.progress.value = (e['done'] as int? ?? 0, e['total'] as int? ?? 0);
      }
    });
    LibraryEntry? added;
    String? failed;
    try {
      added = await importAudiobookFolder(
        _store,
        folder.uri,
        folder.name,
        release: !held.contains(folder.uri),
        onProgress: (done, total) {
          if (!mounted) return;
          if (identical(_importing, job)) setState(() => _importing = bringing);
          bringing.progress.value = (done, total);
        },
      );
    } on PlatformException catch (e) {
      failed = e.message ?? e.code;
    } on FormatException catch (e) {
      failed = e.message;
    } on Object catch (e) {
      failed = '$e';
    } finally {
      await sub.cancel();
    }
    final idx = await _store.index();
    if (!mounted) return;
    setState(() {
      _importing = null;
      _noteArrivals(idx);
      _index = idx;
    });
    if (failed != null) {
      _snack(failed, long: true);
    } else if (added != null) {
      await _showBook(added);
    }
  }

  Future<void> _pick() async {
    if (_importing != null) return;
    try {
      final files = await _svc.pickDocuments();
      if (files.isEmpty) return;
      await _importAll(files, openAfter: files.length == 1);
    } on PlatformException catch (e) {
      _snack(e.message ?? e.code);
    }
  }

  /// [picked] into the library. [taken]: photos taken in the app (see
  /// [_takePhotos]).
  Future<void> _importAll(List<PickedFile> picked, {required bool openAfter, bool taken = false}) async {
    // The books here before, to tell a new one from a file opened again.
    final before = {for (final e in (await _store.index(all: true)).entries) e.id};
    final imported = <LibraryEntry>[];
    final failures = <String>[];
    // Audiobooks' files first (audiobook.dart): made into audiobooks, the
    // pictures brought with them their covers.
    var chosen = picked;
    // A file with no real type (a lone HEIC photo shared from the Files app
    // as application/octet-stream, perhaps with no .heic on its name) is
    // looked at by its first bytes: a picture joins the pictures of pages,
    // and one that is neither a picture nor a book is said so, not tried.
    if (!taken) {
      final sorted = await sortUntyped(chosen, known: isAudiobookFile);
      if (!mounted) return;
      chosen = sorted.files;
      for (final f in sorted.neither) {
        failures.add('${f.name}: $neitherBookNorPicture');
        await LibraryStore.dropIncoming(File(f.path));
      }
    }
    var oneAudiobook = false;
    if (!taken && chosen.any(isAudiobookFile)) {
      final job = _Importing(chosen.firstWhere(isAudiobookFile).name, note: 'Bringing in the audiobook…');
      setState(() => _importing = job);
      final audio = await importAudiobooksAmong(
        _store,
        chosen,
        failures,
        onProgress: (done, total) {
          if (mounted) job.progress.value = (done, total);
        },
      );
      if (!mounted) return;
      imported.addAll(audio.added);
      oneAudiobook = audio.added.length == 1 && audio.rest.isEmpty;
      chosen = audio.rest;
    }
    // Pictures picked together are one book of their pages: bound first,
    // then in as the scan it is, and offered OCR at once.
    var files = chosen;
    String? boundName;
    final pictures = [for (final f in chosen) if (taken || isPicture(f)) f];
    if (pictures.isNotEmpty) {
      final bound = await _bindPictures(pictures, failures, taken: taken);
      if (!mounted) return;
      files = [for (final f in chosen) if (!isPicture(f)) f, if (bound != null) bound];
      boundName = bound?.name;
      if (files.isEmpty) {
        setState(() => _importing = null);
        if (failures.isNotEmpty) _snack(failures.join('\n'), long: true);
        return;
      }
    }
    // Said once the books are in: a PDF that is mostly pictures, say.
    final notes = <String>[];
    // Scanned PDFs, offered OCR once the rest are in.
    final scans = <OcrOffer>[];
    for (final f in files) {
      final job = _Importing(f.name);
      setState(() => _importing = job);
      try {
        imported.add(
          await _store.importFile(
            f,
            onProgress: (done, total) {
              if (mounted) job.progress.value = (done, total);
            },
            onNote: (note) => notes.add(files.length > 1 ? '${f.name}: $note' : note),
            onScan: scans.add,
          ),
        );
      } on ScannedPdf catch (e) {
        scans.add(e.offer);
      } on EncryptedDocumentException catch (e) {
        failures.add('${f.name}: ${e.message}');
      } on UnsupportedDocumentException catch (e) {
        failures.add('${f.name}: ${e.message}');
      } on ParseException catch (e) {
        failures.add('${f.name}: ${e.message}');
      } on PlatformException catch (e) {
        failures.add('${f.name}: ${e.message ?? e.code}');
      } on Object catch (e) {
        failures.add('${f.name}: $e');
      }
    }
    final idx = await _store.index();
    if (!mounted) return;
    setState(() {
      _importing = null;
      _noteArrivals(idx);
      _index = idx;
    });
    // Show the shelf the new books went to.
    if (imported.isNotEmpty) {
      final cat = imported.last.categoryIn(idx.categories, idx.defaultCategory);
      final page = idx.categories.indexWhere((c) => c.id == cat);
      if (page >= 0) _goToPage(page);
    }
    // A new book that looks like one already here (another file or format
    // of it) is offered, never merged: see duplicates.dart.
    final copies = _copiesAmong([for (final e in imported) if (!before.contains(e.id)) e], idx.entries);
    // What went wrong (or is worth knowing) comes first; else a possible
    // copy, or how many came in.
    String? note = failures.isEmpty && notes.isEmpty ? null : [...failures, ...notes].join('\n');
    // [queue]: after what the OCR sheets had to say, not in its place.
    void Function({bool queue})? tell;
    if (note == null && copies.isNotEmpty) {
      final first = copies.first.$1;
      tell = ({bool queue = false}) => showSnack(
            context,
            copies.length == 1
                ? '"${first.first.title}" may already be in your library, as ${first.last.formatLabel}.'
                : '${copies.length} of these may already be in your library.',
            long: true,
            actionLabel: 'Look',
            onAction: () => unawaited(_lookAtCopies(copies)),
            queue: queue,
          );
    } else if (note == null && imported.length > 1) {
      tell = ({bool queue = false}) => _snack('Added ${imported.length} books.', queue: queue);
    }
    // The pictures' book: OCR is what it was made for, so it is asked now.
    final ofPictures = [for (final s in scans) if (s.imported && s.name == boundName) s];
    // OCR offered at once opens a sheet over the shelf, which hid a message
    // said now (pictures left out of the book, under "Listen to a scan?"):
    // what went wrong is said at the top of the first sheet instead, and
    // the rest once the sheets are closed, after what they said.
    if (ofPictures.isEmpty && !scans.any((s) => !s.imported)) {
      if (note != null) _snack(note, long: true);
      tell?.call();
      note = null;
      tell = null;
    }
    // A scan refused outright (no book of it on the shelf) is offered OCR
    // now. One on the shelf opens as its pages: OCR waits until it is
    // wanted (Listen, or its page), and is only said here.
    for (final scan in scans) {
      if (scan.imported) continue;
      final said = note;
      note = null;
      if (mounted && await offerOcr(context, _store, scan, note: said)) {
        _snack('Reading “${scan.title}” with OCR. It goes on with the screen off; the shelf shows how far.', long: true);
      } else if (!mounted) {
        await declineOcr(scan);
      }
    }
    if (ofPictures.isNotEmpty && mounted) {
      scans.remove(ofPictures.first);
      final said = note;
      note = null;
      await _offerOcrFor(ofPictures.first, note: said);
    }
    if (mounted) tell?.call(queue: true);
    final onShelf = [for (final s in scans) if (s.imported) s];
    if (onShelf.isNotEmpty && failures.isEmpty && mounted) {
      final one = onShelf.length == 1 ? onShelf.single : null;
      showSnack(
        context,
        one == null
            ? '${onShelf.length} of these are scanned pages: they open as they are. To listen, read them with OCR.'
            : one.scan
                ? '“${one.title}” is scanned pages: it opens as they are. To listen to it, read it with OCR.'
                : 'Most pages of “${one.title}” are pictures: only its pages with text read aloud. OCR can read the rest.',
        long: true,
        actionLabel: one != null ? 'Read with OCR' : null,
        onAction: one == null ? null : () => unawaited(_offerOcrFor(one)),
        // After a possible copy or how many came in, not over it.
        queue: true,
      );
    }
    // A natural break in the Play build, once they are in (ads/ad_views.dart).
    if (imported.isNotEmpty && mounted) await adBreak(AdBreak.imported);
    if ((openAfter || oneAudiobook) && imported.length == 1 && mounted) await _showBook(imported.single);
  }

  /// The quiet way into the secret shelves (holding the word Library):
  /// opened, the shelf shows its first secret shelf.
  Future<void> _secretDoor() async {
    final wasOpen = SecretShelf.open.value;
    await SecretShelf.toggleFromShelf(context, _store);
    if (wasOpen || !SecretShelf.open.value) return;
    await _refresh();
    // The pager has the secret shelves only once it is built again with
    // them: a jump before that landed short, on another shelf than the
    // pill and the books showed.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final i = _index?.categories.indexWhere((c) => c.secret) ?? -1;
    if (i >= 0) _goToPage(i);
  }

  /// The shelf on screen: where the pager is, which a jump can leave apart
  /// from [_page] for a moment.
  int get _shownPage {
    final p = _pager;
    if (p == null || p.positions.length != 1 || !p.position.hasContentDimensions) return _page;
    return p.page?.round() ?? _page;
  }

  /// The next shelf slides across; a far one is gone to at once and fades
  /// in, rather than paging past every shelf between (building each one's
  /// books and covers on the way).
  void _goToPage(int page) {
    final from = _page;
    _page = page;
    // Not while two pagers share it (the shelves fading back in over the
    // search, for a moment).
    if (_pages.positions.length != 1) return;
    final at = _pages.page?.round() ?? from;
    final far = (page - at).abs() > 1;
    if (far || Motion.reduced(context)) {
      _pages.jumpToPage(page);
      if (far) setState(() => _leap++);
      // The shelf is the one the pager came to rest on.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final shown = _shownPage;
        if (mounted && shown != _page) _page = shown;
      });
    } else {
      // Off at once and easing to a stop: a tapped shelf moves the moment
      // the pill is touched (the emphasized curve's slow start felt like a
      // lag).
      unawaited(_pages.animateToPage(page, duration: const Duration(milliseconds: 360), curve: Curves.easeOutCubic));
    }
  }

  /// A book's page: details, voice, chapters, Play. Its cover flies from
  /// the shelf unless [fromShelf] is false.
  Future<void> _showBook(LibraryEntry entry, {bool fromShelf = true}) async {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!await SecretShelf.mayShow(context, _store, entry.id) || !mounted) return;
    if (!await _attached() || !mounted) return;
    // An audiobook's page is its player.
    if (entry.isAudiobook) {
      await openBook(context, _store, entry);
      await _refresh();
      return;
    }
    // A web novel's page lists every chapter on the site, not only the ones
    // fetched so far.
    if (entry.isWeb) {
      await NovelScreen.openEntry(context, _store, entry);
      return;
    }
    if (!fromShelf) setState(() => _shelfHeroes = false);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BookTint(
          bookId: entry.id,
          cover: entry.shownCover,
          child: BookScreen(store: _store, entry: entry),
        ),
      ),
    );
    if (!fromShelf && mounted) setState(() => _shelfHeroes = true);
    await _refresh();
  }

  /// What a book's page, a sheet or another screen reads beside the shelf
  /// (marks, rules, journal, the sources) is attached a moment after the
  /// shelf shows (LibraryStore.attached): waited for first, only just after
  /// the app opens. False if this page went meanwhile.
  Future<bool> _attached() async {
    if (_store.isAttached) return true;
    await _store.attached;
    return mounted;
  }

  /// Straight into the reader, at the saved place.
  Future<void> _resume(LibraryEntry entry, {bool autoplay = false}) async {
    if (!await SecretShelf.mayShow(context, _store, entry.id) || !mounted) return;
    await openBook(context, _store, entry, autoplay: autoplay);
    await _refresh();
  }

  // ------------------------------------------------------------ selection

  void _toggle(LibraryEntry e) {
    HapticFeedback.selectionClick();
    setState(() => _selected.contains(e.id) ? _selected.remove(e.id) : _selected.add(e.id));
  }

  void _clearSelection() => setState(_selected.clear);

  Future<void> _moveSelected() async {
    final n = _selected.length;
    final target = await pickCategory(context, _store, title: 'Move $n ${n == 1 ? 'book' : 'books'} to');
    if (target == null) return;
    await _store.moveBooks({..._selected}, target);
    if (!mounted) return;
    final name = _index?.categories.where((c) => c.id == target).firstOrNull?.name ?? 'the category';
    _clearSelection();
    _snack('Moved to $name.');
  }

  Future<void> _tagSelected() async {
    await tagSelected(context, _store, {..._selected});
    if (mounted) _clearSelection();
  }

  Future<void> _removeSelected() async {
    final n = _selected.length;
    final ok = await confirm(
      context,
      title: 'Remove $n ${n == 1 ? 'book' : 'books'}?',
      body:
          'They are deleted from TomeVoice, with their reading places, any downloaded chapters and any '
          'book memory. Your journal and the quotes you saved stay (not for books on a secret shelf). '
          'The original files on your phone are not touched.',
      action: 'Remove',
    );
    if (!ok) return;
    for (final id in {..._selected}) {
      await _store.remove(id);
    }
    if (!mounted) return;
    _clearSelection();
    _snack('Removed $n ${n == 1 ? 'book' : 'books'}.');
  }

  Future<void> _manageCategories() async {
    if (!await _attached() || !mounted) return;
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => CategoriesScreen(store: _store)));
    await _refresh();
  }

  // ------------------------------------------------------------- book menu

  Future<void> _bookMenu(LibraryEntry e) async {
    // Where the finger tapped the row's menu: the sheet opens out from it
    // (read before the wait for the stores, which a later tap could change).
    final from = TapOrigin.recent;
    if (!await _attached() || !mounted) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => OriginReveal(
        origin: from,
        child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(
                e.title,
                subtitle: [
                  e.formatLabel,
                  if (e.wordCount > 0) '${_thousands(e.wordCount)} words',
                  if (e.language != null) languageName(e.language!),
                ].join('  ·  '),
              ),
              SheetAction(
                icon: Icons.play_arrow_rounded,
                label: e.isAudiobook ? 'Play' : 'Read aloud',
                detail: e.progress > 0 ? 'From where you left off' : 'From the beginning',
                onTap: () => Navigator.pop(ctx, 'play'),
              ),
              SheetAction(
                icon: Icons.info_outline_rounded,
                label: 'Book details and chapters',
                onTap: () => Navigator.pop(ctx, 'details'),
              ),
              SheetAction(
                icon: Icons.drive_file_move_outline,
                label: 'Move to…',
                onTap: () => Navigator.pop(ctx, 'move'),
              ),
              SheetAction(
                icon: Icons.sell_outlined,
                label: 'Tags and series…',
                detail: e.seriesName == null && e.tags.isEmpty
                    ? null
                    : [if (e.seriesName != null) seriesLine(e), ...e.tags].join('  ·  '),
                onTap: () => Navigator.pop(ctx, 'organise'),
              ),
              SheetAction(
                icon: Icons.checklist_rounded,
                label: 'Select',
                detail: 'Pick several books to move or remove',
                onTap: () => Navigator.pop(ctx, 'select'),
              ),
              SheetAction(
                icon: Icons.image_outlined,
                label: 'Change cover',
                onTap: () => Navigator.pop(ctx, 'cover'),
              ),
              SheetAction(
                icon: Icons.edit_outlined,
                label: 'Rename…',
                detail: e.ownTitle == null ? null : 'Its own title: ${e.ownTitle}',
                onTap: () => Navigator.pop(ctx, 'rename'),
              ),
              SheetAction(
                icon: Icons.delete_outline_rounded,
                label: 'Remove from library',
                danger: true,
                onTap: () => Navigator.pop(ctx, 'remove'),
              ),
              const SizedBox(height: Gap.s),
            ],
          ),
        ),
      ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'play':
        await _resume(e, autoplay: true);
      case 'details':
        await _showBook(e);
      case 'cover':
        await changeCover(context, _store, e);
      case 'rename':
        await renameBook(context, _store, e);
      case 'move':
        await moveBook(context, _store, e);
      case 'organise':
        await editTagsAndSeries(context, _store, e);
      case 'select':
        _toggle(e);
      case 'remove':
        if (await removeBook(context, _store, e)) _snack('Removed "${e.title}".');
    }
  }

  void _snack(String text, {bool long = false, bool queue = false}) {
    if (!mounted) return;
    showSnack(context, text, long: long, queue: queue);
  }

  // ---------------------------------------------------------------- build

  List<LibraryEntry> _sorted(Iterable<LibraryEntry> books) => sortBooks(books, _prefs.sort);

  /// For each of [fresh] (books just imported) that looks like a copy of
  /// one among [shown], the new one with the copies (it first) and why.
  /// Only [shown] are asked: a copy on a shut secret shelf is never named.
  static List<(List<LibraryEntry>, String)> _copiesAmong(List<LibraryEntry> fresh, List<LibraryEntry> shown) {
    final freshIds = {for (final e in fresh) e.id};
    final others = [for (final e in shown) if (!freshIds.contains(e.id)) e];
    return [
      for (final e in fresh)
        if (shown.any((s) => s.id == e.id))
          if (copiesOf(e, others) case final found when found.isNotEmpty) ([e, for (final (o, _) in found) o], found.first.$2),
    ];
  }

  /// The copies an import found, as they stand when they are looked at: a
  /// secret shelf shut since (the app left and come back to) takes its
  /// books out of them, as does a book removed meanwhile.
  Future<void> _lookAtCopies(List<(List<LibraryEntry>, String)> copies) async {
    final shown = {for (final e in (await _store.index()).entries) e.id};
    final still = [
      for (final (books, why) in copies)
        if ([for (final b in books) if (shown.contains(b.id)) b] case final left when left.length > 1) (left, why),
    ];
    if (still.isEmpty || !mounted) return;
    await showDuplicates(context, _store, still);
  }

  Future<void> _openFilter() async {
    final idx = _index;
    if (idx == null) return;
    await showShelfFilter(
      context,
      books: idx.entries,
      filter: _filter.within(idx.entries),
      onChanged: (f) {
        if (mounted) setState(() => _filter = f);
      },
      onEditTags: () => unawaited(_editTags()),
    );
  }

  Future<void> _editTags() async {
    await editTags(context, _store);
    await _refresh();
  }

  /// The View menu's Find duplicates: every group of books on the shelves
  /// shown that look like one book.
  Future<void> _findDuplicates() async {
    final idx = await _store.index();
    if (!mounted) return;
    final groups = duplicateGroups(idx.entries);
    if (groups.isEmpty) {
      _snack('No two books look alike.');
      return;
    }
    await showDuplicates(context, _store, [for (final g in groups) (g, whyAlike(g))]);
  }

  @override
  Widget build(BuildContext context) {
    final idx = _index;
    final q = _query.trim().toLowerCase();
    final searching = _searching && q.isNotEmpty;
    final entries = idx?.entries ?? const <LibraryEntry>[];
    final categories = idx?.categories ?? Category.defaults;
    // The book reading on in the background comes first, finished or not
    // (a web novel near its newest chapter counts as finished): it is the
    // one the dock's button pauses.
    final live = BackgroundReading.current.value?.bookId ?? AudiobookSession.current.value?.id;
    final reading = [
      for (final e in entries)
        if (e.id == live) e,
      for (final e in entries)
        if (e.openedAt != null && !e.finished && e.id != live) e,
    ].take(6).toList();
    final showDock = reading.isNotEmpty && !_selecting && !searching;
    // Only what the books shown still have: a tag or series of a shut
    // secret shelf's books is neither applied nor named.
    final filter = _filter.within(entries);

    // A new sort, view or filter fades the books round, rather than
    // swapping them under the finger.
    final arrangement = (_prefs.sort, _prefs.gridView, filter);
    final String mode;
    Widget body;
    if (idx == null) {
      mode = 'none';
      body = const SizedBox.shrink();
    } else if (entries.isEmpty && _importing == null) {
      mode = 'empty';
      body = Center(child: SingleChildScrollView(child: _emptyLibrary(context)));
    } else if (searching) {
      mode = 'search';
      // By title (a renamed book's own too) and author, and by a tag or
      // series too.
      final found = _sorted([
        for (final e in entries)
          if (filter.matches(e) &&
              (e.title.toLowerCase().contains(q) ||
                  (e.ownTitle?.toLowerCase().contains(q) ?? false) ||
                  e.authorLine.toLowerCase().contains(q) ||
                  (e.seriesName?.toLowerCase().contains(q) ?? false) ||
                  e.tags.any((t) => t.toLowerCase().contains(q))))
            e,
      ]);
      body = FadeIn(
        trigger: arrangement,
        arrive: false,
        overGround: true,
        child: _books(
          context,
          found,
          shelf: 'search',
          header: Padding(
            padding: const EdgeInsets.only(bottom: Gap.s),
            child: Eyebrow(found.isEmpty ? 'Nothing matches "${_query.trim()}"' : '${found.length} found'),
          ),
          bottomPad: Gap.xl,
        ),
      );
    } else {
      mode = 'shelf';
      body = Column(
        children: [
          Padding(
            // The row itself is taller than its pills (see _CategoryTabs).
            padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.s, 2),
            child: ValueListenableBuilder<int>(
              valueListenable: _shownShelf,
              builder: (context, shown, _) => _CategoryTabs(
                index: idx,
                filter: filter,
                current: shown,
                pages: _pages,
                onPick: _goToPage,
                onManage: _manageCategories,
              ),
            ),
          ),
          _unfold(
            context,
            filter.isEmpty
                ? null
                : Padding(
                    key: const ValueKey('filter'),
                    padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.s, Gap.s),
                    child: ActiveFilter(
                      filter: filter,
                      books: entries,
                      onChanged: (f) => setState(() => _filter = f),
                    ),
                  ),
          ),
          Expanded(
            child: FadeIn(
              trigger: (arrangement, _leap),
              arrive: false,
              overGround: true,
              child: PageView.builder(
                // Keeps the shelf it was on when it is built again (after a
                // search), which an unkeyed pager forgets.
                key: const PageStorageKey('shelves'),
                controller: _pages,
                itemCount: categories.length,
                onPageChanged: (p) => _page = p,
                itemBuilder: (context, p) {
                  final c = categories[p];
                  final books = _sorted(idx.inCategory(c.id).where(filter.matches));
                  final since = _introduced.putIfAbsent('${c.id}/${_prefs.gridView}', DateTime.now);
                  return books.isEmpty
                      ? _emptyCategory(context, c.name, filtered: !filter.isEmpty)
                      : _books(context, books, shelf: c.id, bottomPad: showDock ? 120 : Gap.xl, since: since);
                },
              ),
            ),
          ),
        ],
      );
    }
    // The empty shelf, the search and the shelves fade into each other's
    // place instead of cutting. The first, once the index is read, comes
    // with the whole screen fading in from the opening lockup.
    body = fadeSwitch(context, KeyedSubtree(key: ValueKey(mode), child: body), instant: _shownMode == 'none');
    _shownMode = mode;

    // With the secret shelves open, Back on one of them goes to the shelf
    // new books go to first, and only then leaves the app. Which shelf is
    // on screen is asked when Back comes, not when this was built.
    final secretOpen = SecretShelf.open.value && categories.any((c) => c.secret);
    // Messages float above the Continue dock, not on top of it; at the foot
    // while it is away (choosing books, searching).
    return SnackFloor(
      lift: showDock ? 84 : null,
      child: shownGate(PopScope(
      canPop: !_selecting && !_searching && !secretOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_selecting) {
          _clearSelection();
        } else if (_searching) {
          _closeSearch();
        } else if (secretOpen) {
          final shown = _shownPage;
          if (shown < categories.length && categories[shown].secret) {
            final home = categories.indexWhere((c) => c.id == idx!.defaultCategory);
            _goToPage(home < 0 ? 0 : home);
          } else {
            unawaited(SystemNavigator.pop());
          }
        }
      },
      child: CompositedTransformTarget(
        link: _groundLink,
        child: Ground(
        child: SafeArea(
          // The banner at its foot in the Play build is the home shell's
          // (ads/ad_views.dart), shared with Browse, Updates and History.
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.m, Gap.s),
                    child: AnimatedSwitcher(
                      duration: Motion.of(context, Motion.standard),
                      switchInCurve: Motion.out,
                      switchOutCurve: const Interval(0.5, 1),
                      transitionBuilder: fadeRise,
                      child: _selecting
                          ? KeyedSubtree(key: const ValueKey('selecting'), child: _selectionBar(context))
                          : KeyedSubtree(key: const ValueKey('header'), child: _header(context)),
                    ),
                  ),
                  _unfold(
                    context,
                    _searching
                        ? Padding(
                            key: const ValueKey('search'),
                            padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.s),
                            child: SearchField(
                              hint: 'Search your books',
                              controller: _searchController,
                              autofocus: true,
                              onChanged: (v) => setState(() => _query = v),
                              onClear: _closeSearch,
                            ),
                          )
                        : null,
                  ),
                  _unfold(
                    context,
                    _importing == null
                        ? null
                        : Padding(
                            key: const ValueKey('importing'),
                            padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.m),
                            child: _importCard(context, _importing!),
                          ),
                  ),
                  // A scan being read with OCR, and one that stopped.
                  const OcrProgressCard(),
                  // Books fade out as they scroll under the dock. The ground
                  // is drawn again over the shelf's foot, in its place, so it
                  // meets the real one: a painted band of one colour never
                  // matched the diagonal ground and read as a bar. (A mask
                  // over the whole shelf did it at the cost of drawing every
                  // cover again offscreen on each frame it scrolled.) The
                  // fade grows and shrinks as the dock rises and sinks (it
                  // snapped on and off under the moving dock). The key keeps
                  // the shelf as the fade comes and goes (selecting a book
                  // hides the dock): rebuilt fresh, the pages would snap back
                  // to the first category.
                  Expanded(
                    child: HeroMode(
                      enabled: _shelfHeroes,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: showDock ? 130 : 0),
                        duration: Motion.of(context, showDock ? Motion.page : Motion.standard),
                        curve: Motion.out,
                        child: KeyedSubtree(key: _shelfKey, child: body),
                        builder: (context, fade, shelf) => Stack(
                          children: [
                            shelf!,
                            if (fade > 0)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                height: fade,
                                child: GroundFade(
                                  link: _groundLink,
                                  size: MediaQuery.sizeOf(context),
                                  ground: Skin.groundDecoration(context),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              Positioned(
                left: Gap.m,
                right: Gap.m,
                bottom: Gap.m,
                // The dock rises from the foot of the screen and sinks back
                // into it.
                child: AnimatedSwitcher(
                  duration: Motion.of(context, Motion.page),
                  reverseDuration: Motion.of(context, Motion.standard),
                  switchInCurve: Motion.out,
                  switchOutCurve: Motion.out,
                  transitionBuilder: (child, animation) => SlideTransition(
                    position: animation.drive(Tween(begin: const Offset(0, 1.5), end: Offset.zero)),
                    child: child,
                  ),
                  child: !showDock
                      ? const SizedBox.shrink()
                      // On a wide screen the dock keeps a phone's width,
                      // centred, instead of a bar a third of the screen tall.
                      : Align(
                          key: const ValueKey('dock'),
                          alignment: Alignment.bottomCenter,
                          heightFactor: 1,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: ContinueDock(
                              books: reading,
                              onOpen: (e) => _resume(e),
                              // Play reads aloud right here; the rest of the
                              // dock opens the book where it is being read.
                              onPlay: (e) => unawaited(_playHere(e)),
                              onDetails: (e) => _showBook(e, fromShelf: false),
                            ),
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    )));
  }

  /// Something that unfolds below the header ([child]) or folds away (null).
  Widget _unfold(BuildContext context, Widget? child) => AnimatedSwitcher(
        duration: Motion.of(context, Motion.standard),
        switchInCurve: Motion.out,
        switchOutCurve: Motion.out,
        transitionBuilder: revealDown,
        child: child ?? const SizedBox(width: double.infinity),
      );

  /// The books as covers or rows. With [since], the first rows ease in (see
  /// [Entrance]). [shelf] keeps each shelf's place apart (a category, or the
  /// search), and kept when a book comes or goes.
  Widget _books(
    BuildContext context,
    List<LibraryEntry> books, {
    required String shelf,
    Widget? header,
    required double bottomPad,
    DateTime? since,
  }) {
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    // Each tile is keyed by its book and found again by it, so when books
    // come, go or move, a tile's state (its entrance, its cover) goes with
    // its book instead of staying at its place in the list.
    final at = {for (var i = 0; i < books.length; i++) books[i].id: i};
    int? find(Key key) => key is ValueKey<String> ? at[key.value] : null;
    // A book new on the shelf eases in, first and at once.
    Widget enter(int i, LibraryEntry e, Widget tile) {
      final arrived = _arrived[e.id];
      // Just landed (from an import, or shared to TomeVoice): lit in the
      // accent for a moment too, so it is seen where it lands.
      final landed = arrived != null && DateTime.now().difference(arrived) < Entrance.window;
      return Entrance(
        key: ValueKey(e.id),
        index: arrived == null ? i : 0,
        since: arrived ?? since,
        child: landed ? ChangeGlow(value: e.id, first: true, radius: Radii.card, child: tile) : tile,
      );
    }

    return CustomScrollView(
      key: PageStorageKey('shelf-$shelf-${_prefs.gridView}'),
      slivers: [
        if (header != null)
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.page),
            sliver: SliverToBoxAdapter(child: header),
          ),
        // In the Play build a native card across the covers after every
        // twelve books (ads/ad_views.dart); one grid in the GitHub build.
        if (_prefs.gridView)
          ...adGridSlivers(
            count: books.length,
            padding: EdgeInsets.fromLTRB(Gap.page, Gap.xs, Gap.page, bottomPad),
            gap: 14,
            grid: (start, end) => SliverGrid(
              // Two covers across a phone, more in landscape or on a tablet.
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: landscape ? 170 : 190,
                mainAxisSpacing: 14,
                crossAxisSpacing: 14,
                childAspectRatio: 2 / 3,
              ),
              delegate: SliverChildBuilderDelegate(
                childCount: end - start,
                findChildIndexCallback: (key) {
                  final i = find(key);
                  return i == null || i < start || i >= end ? null : i - start;
                },
                (context, j) {
                  final i = start + j;
                  final e = books[i];
                  return enter(
                    i,
                    e,
                    BookTile(
                      entry: e,
                      selected: _selected.contains(e.id),
                      onOpen: () => _selecting ? _toggle(e) : _showBook(e),
                      onLongPress: () => _toggle(e),
                    ),
                  );
                },
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, bottomPad),
            sliver: SliverList.separated(
              itemCount: books.length,
              findItemIndexCallback: find,
              // In the Play build a native card, as tall as a book's row,
              // after every twelve books (ads/ad_views.dart).
              separatorBuilder: (_, i) => adsBuild && (i + 1) % AdPolicy.amongBooksEvery == 0
                  ? const AdInList(style: NativeAdStyle.row, padding: EdgeInsets.symmetric(vertical: 10), hidden: SizedBox(height: 10))
                  : const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final e = books[i];
                return enter(
                  i,
                  e,
                  BookRow(
                    entry: e,
                    selecting: _selecting,
                    selected: _selected.contains(e.id),
                    onOpen: () => _selecting ? _toggle(e) : _showBook(e),
                    onMenu: () => _bookMenu(e),
                    onLongPress: () => _toggle(e),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  void _closeSearch() {
    _searchController.clear();
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _searching = false;
      _query = '';
    });
  }

  Widget _header(BuildContext context) {
    const size = 42.0;
    return Row(
      children: [
        RoundButton(
          icon: Icons.menu_rounded,
          tooltip: 'Menu',
          size: size,
          onTap: () => Scaffold.maybeOf(context)?.openDrawer(),
        ),
        const SizedBox(width: Gap.m),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: GestureDetector(
              onLongPress: _secretDoor,
              child: Text('Library', style: Skin.heading(context, size: 28, weight: FontWeight.w500)),
            ),
          ),
        ),
        // No gaps between the round buttons: each sits in a 48 dp target
        // around its 42 dp circle, which already leaves 6 dp between them.
        RoundButton(
          icon: _searching ? Icons.search_off_rounded : Icons.search_rounded,
          tooltip: 'Search',
          size: size,
          onTap: () => _searching ? _closeSearch() : setState(() => _searching = true),
        ),
        RoundButton(
          icon: _importing != null ? Icons.hourglass_top_rounded : Icons.add_rounded,
          tooltip: 'Add books',
          size: size,
          color: Skin.amber,
          iconColor: Skin.onAccentOf(context),
          onTap: _importing != null ? null : _addMenu,
        ),
        _viewMenu(context, size),
        RoundButton(
          icon: Icons.settings_outlined,
          tooltip: 'Settings',
          size: size,
          onTap: () async {
            if (!await _attached() || !context.mounted) return;
            await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SettingsScreen(store: _store)));
          },
        ),
      ],
    );
  }

  Widget _viewMenu(BuildContext context, double size) => PopupMenuButton<Object>(
    popUpAnimationStyle: sheetMotion(context),
    tooltip: 'View and sort',
    position: PopupMenuPosition.under,
    padding: EdgeInsets.zero,
    onSelected: (v) {
      if (v == _filterItem) {
        unawaited(_openFilter());
        return;
      }
      if (v == _duplicatesItem) {
        unawaited(_findDuplicates());
        return;
      }
      if (v is bool) _prefs.gridView = v;
      if (v is LibrarySort) _prefs.sort = v;
      _prefs.save();
    },
    itemBuilder: (ctx) => [
      for (final (grid, label, icon) in const [
        (false, 'List', Icons.view_agenda_outlined),
        (true, 'Covers', Icons.grid_view_rounded),
      ])
        CheckedPopupMenuItem<Object>(
          value: grid,
          checked: _prefs.gridView == grid,
          child: Row(
            children: [
              Icon(icon, size: 20),
              const SizedBox(width: Gap.m),
              Text(label),
            ],
          ),
        ),
      const PopupMenuDivider(),
      for (final s in LibrarySort.values)
        CheckedPopupMenuItem<Object>(value: s, checked: _prefs.sort == s, child: Text('Sort: ${s.label}')),
      const PopupMenuDivider(),
      // Ticked while the shelves are narrowed, lined up with the views'.
      CheckedPopupMenuItem<Object>(
        value: _filterItem,
        checked: !_filter.within(_index?.entries ?? const []).isEmpty,
        child: Row(
          children: [
            const Icon(Icons.filter_list_rounded, size: 20),
            const SizedBox(width: Gap.m),
            Flexible(
              child: Text(
                switch (_filter.within(_index?.entries ?? const []).count) {
                  0 => 'Filter…',
                  final n => 'Filter… ($n)',
                },
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      const PopupMenuItem<Object>(
        value: _duplicatesItem,
        child: Row(
          children: [
            // Where a ticked item has its tick (24, and the gap after it),
            // so its icon stands under theirs.
            SizedBox(width: 40),
            Icon(Icons.content_copy_rounded, size: 20),
            SizedBox(width: Gap.m),
            Flexible(child: Text('Find duplicates', overflow: TextOverflow.ellipsis)),
          ],
        ),
      ),
    ],
    child: IgnorePointer(
      child: RoundButton(
        icon: _prefs.gridView ? Icons.grid_view_rounded : Icons.view_agenda_outlined,
        size: size,
        onTap: () {},
      ),
    ),
  );

  Widget _selectionBar(BuildContext context) => Row(
    children: [
      RoundButton(icon: Icons.close_rounded, tooltip: 'Cancel', onTap: _clearSelection),
      const SizedBox(width: Gap.m),
      Expanded(child: Text('${_selected.length} selected', style: Skin.title(context, size: 22))),
      RoundButton(icon: Icons.sell_outlined, tooltip: 'Tag', onTap: _tagSelected),
      const SizedBox(width: Gap.s),
      RoundButton(icon: Icons.drive_file_move_outline, tooltip: 'Move to…', onTap: _moveSelected),
      const SizedBox(width: Gap.s),
      RoundButton(icon: Icons.delete_outline_rounded, tooltip: 'Remove', onTap: _removeSelected),
    ],
  );

  Widget _emptyLibrary(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      EmptyState(
        icon: Icons.auto_stories_outlined,
        title: 'Your shelf is empty',
        body:
            'Add any book you own. TomeVoice opens it, finds the chapters '
            'and reads it to you, screen on or off.',
        action: FilledButton.icon(
          onPressed: _addMenu,
          icon: const Icon(Icons.add_rounded),
          label: const Text('Add books'),
        ),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.xxl),
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final f in const [
              'EPUB',
              'PDF',
              'DJVU',
              'DOCX',
              'DOC',
              'MOBI',
              'AZW3',
              'TXT',
              'RTF',
              'ODT',
              'FB2',
              'HTML',
              'MD',
            ])
              TagChip(f),
          ],
        ),
      ),
      const SizedBox(height: Gap.l),
      Text(
        'Tip: open a book with TomeVoice from any file manager.',
        textAlign: TextAlign.center,
        style: Skin.label(context, size: 13, color: Skin.inkFaintOn(context)),
      ),
      const SizedBox(height: Gap.xl),
    ],
  );

  Widget _emptyCategory(BuildContext context, String name, {bool filtered = false}) => ListView(
    padding: const EdgeInsets.fromLTRB(Gap.page, Gap.xxl, Gap.page, 0),
    children: [
      Text(filtered ? 'Nothing on $name to show' : 'Nothing in $name yet',
          textAlign: TextAlign.center, style: Skin.title(context, size: 20)),
      const SizedBox(height: Gap.s),
      if (filtered)
        Center(
          child: TextButton(onPressed: () => setState(() => _filter = const ShelfFilter()), child: const Text('Show all')),
        )
      else
        Text(
          'Long-press a book on another shelf, then tap Move.',
          textAlign: TextAlign.center,
          style: Skin.label(context, size: 14, color: Skin.inkFaintOn(context)),
        ),
    ],
  );

  Widget _importCard(BuildContext context, _Importing job) => ValueListenableBuilder<(int, int)>(
        valueListenable: job.progress,
        builder: (context, progress, _) => _importCardAt(context, job, progress.$1, progress.$2),
      );

  Widget _importCardAt(BuildContext context, _Importing job, int done, int total) {
    final frac = total > 0 ? done / total : null;
    return Container(
      padding: const EdgeInsets.fromLTRB(Gap.l, 14, Gap.l, 14),
      decoration: BoxDecoration(
        color: Skin.capsuleOn(context),
        borderRadius: BorderRadius.circular(Radii.row + 4),
        border: Border.all(color: Skin.outlineOn(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(job.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Skin.title(context, size: 17)),
          const SizedBox(height: Gap.xs),
          Eyebrow(
            job.note ?? (frac == null ? 'Opening and finding chapters…' : 'Reading page $done of $total…'),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(value: frac, minHeight: 4),
          ),
        ],
      ),
    );
  }
}

/// The library's shelves, as a row of pills with their book counts. The
/// amber passes from pill to pill with the shelf as it is swiped, and the
/// row scrolls to keep the chosen pill in view.
class _CategoryTabs extends StatefulWidget {
  const _CategoryTabs({
    required this.index,
    required this.filter,
    required this.current,
    required this.pages,
    required this.onPick,
    required this.onManage,
  });

  final LibraryIndex index;

  /// What the shelves are narrowed to: each pill counts what it shows.
  final ShelfFilter filter;
  final int current;

  /// The shelves' pager: where it stands between two pages is how far the
  /// amber has passed from one pill to the next.
  final PageController pages;
  final ValueChanged<int> onPick;
  final VoidCallback onManage;

  @override
  State<_CategoryTabs> createState() => _CategoryTabsState();
}

class _CategoryTabsState extends State<_CategoryTabs> {
  final _scroll = ScrollController();

  /// Each pill, by category, to find it when it is to be brought into view.
  final _pills = <String, GlobalKey>{};

  @override
  void initState() {
    super.initState();
    _reveal(first: true);
  }

  @override
  void didUpdateWidget(_CategoryTabs old) {
    super.didUpdateWidget(old);
    if (old.current != widget.current) _reveal();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Brings the chosen pill to the middle of the row, as far as the row
  /// goes: a shelf picked by swiping, or from a pill at the edge, was
  /// otherwise left out of sight. At once the first time.
  void _reveal({bool first = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final cats = widget.index.categories;
      if (!mounted || widget.current >= cats.length) return;
      final pill = _pills[cats[widget.current].id]?.currentContext;
      if (pill == null) return;
      unawaited(Scrollable.ensureVisible(
        pill,
        alignment: 0.5,
        duration: first ? Duration.zero : Motion.of(context, Motion.standard),
        curve: Motion.emphasized,
      ));
    });
  }

  double get _position {
    final pages = widget.pages;
    final current = widget.current;
    if (!pages.hasClients || pages.positions.length != 1) return current.toDouble();
    final p = pages.position;
    if (!p.hasPixels || !p.hasContentDimensions) return current.toDouble();
    return pages.page ?? current.toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final index = widget.index;
    // Room above and below the 40 dp pills, for their shadows and rims (in
    // a 40 dp row, glass pills looked squeezed into a box).
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          Expanded(
            // Only these pills rebuild as the shelf moves, never the books.
            child: ListenableBuilder(
              listenable: widget.pages,
              builder: (context, _) {
                final at = _position;
                // Every pill built (they are few), so any can be scrolled to.
                // Cut off at its sides only: cut above and below too, the
                // pills' soft shadows ended in a straight line, a box round
                // the row.
                return ClipRect(
                  clipper: const _SidesOnly(),
                  child: SingleChildScrollView(
                  controller: _scroll,
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  child: Row(
                    children: [
                      for (var i = 0; i < index.categories.length; i++) ...[
                        _tab(
                          context,
                          i,
                          index.categories[i],
                          index.inCategory(index.categories[i].id).where(widget.filter.matches).length,
                          (1 - (at - i).abs()).clamp(0.0, 1.0),
                        ),
                        const SizedBox(width: Gap.s),
                      ],
                    ],
                  ),
                ),
                );
              },
            ),
          ),
          if (index.categories.any((c) => c.secret))
            IconButton(
              tooltip: 'Lock the secret shelf',
              onPressed: SecretShelf.lock,
              icon: Icon(Icons.lock_rounded, size: 20, color: Skin.inkSoftOn(context)),
            ),
          IconButton(
            tooltip: 'Edit categories',
            onPressed: widget.onManage,
            icon: Icon(Icons.edit_note_rounded, size: 24, color: Skin.inkSoftOn(context)),
          ),
        ],
      ),
    );
  }

  /// Pill [i]; [t] is how much it is the current one, from 0 to 1.
  Widget _tab(BuildContext context, int i, Category c, int count, double t) {
    final selected = i == widget.current;
    // Liquid glass: the pill is glass, clear for a shelf and the accent's
    // for the chosen one (scene_glass.dart).
    final glass = Skin.glassOn(context);
    final fill = Color.lerp(Skin.capsuleOn(context), Skin.amber, t)!;
    Widget onGlass(Widget pill) =>
        glass ? Skin.glass(context, fill: fill, radius: BorderRadius.circular(Radii.pill), child: pill) : pill;
    return Semantics(
      key: _pills.putIfAbsent(c.id, GlobalKey.new),
      selected: selected,
      button: true,
      child: onGlass(Material(
        color: glass ? Colors.transparent : fill,
        borderRadius: BorderRadius.circular(Radii.pill),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.pill),
          onTap: () => widget.onPick(i),
          onLongPress: widget.onManage,
          // On the board, the chosen shelf scribbled in with chalk once it
          // has slid into place: not drawn anew at every frame of the slide.
          child: CustomPaint(
            // In another scene, its own button: glass, leather, silver.
            painter: t < 0.99 || glass
                ? null
                : switch (Skin.sceneOf(context)) {
                    null => null,
                    Scene.sketch => SketchFillPainter(Skin.amber),
                    final Scene scene => SceneFillPainter(scene, Skin.amber),
                  },
            child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: Gap.s),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (c.secret) ...[
                  Icon(Icons.lock_open_rounded,
                      size: 14, color: Color.lerp(Skin.inkSoftOn(context), Skin.onAccentOf(context), t)),
                  const SizedBox(width: 4),
                ],
                Text(
                  c.name,
                  // The weight follows too, so the label never jumps.
                  style: Skin.ui(
                    size: 14,
                    weight: t >= 0.5 ? FontWeight.w700 : FontWeight.w600,
                    color: Color.lerp(Skin.inkOn(context), Skin.onAccentOf(context), t),
                  // In steps of 25, not a new weight every frame: each new
                  // one had its glyphs drawn afresh, frame after frame, as
                  // the shelf slid; five are drawn once and kept.
                  ).copyWith(fontVariations: [FontVariation('wght', 600 + (4 * t).round() * 25)]),
                ),
                const SizedBox(width: 6),
                Text(
                  '$count',
                  style: Skin.ui(
                    size: 12.5,
                    weight: FontWeight.w600,
                    tabular: true,
                    // At full strength on the accent: at 70% it was 3.1
                    // to 3.8:1.
                    color: Color.lerp(Skin.inkFaintOn(context), Skin.onAccentOf(context), t),
                  ),
                ),
              ],
            ),
          ),
          ),
        ),
      )),
    );
  }
}

/// A clip at a box's left and right edges only, leaving room above and
/// below for what spills there (a shadow).
class _SidesOnly extends CustomClipper<Rect> {
  const _SidesOnly();

  // Out into the page's margin on the left (the row sits inside it): cut
  // at the row's own edge, the first pill's rim and shadow ended in a
  // straight line. Scrolled, the pills go on to the screen's edge.
  @override
  Rect getClip(Size size) => Rect.fromLTRB(-Gap.page, -24, size.width + Gap.xs, size.height + 24);

  @override
  bool shouldReclip(_SidesOnly oldClipper) => false;
}

/// The books you are in the middle of, at the bottom of the shelf: swipe
/// between them, tap to read, play to listen from where you stopped.
final _notPlaying = ValueNotifier<bool>(false);

class ContinueDock extends StatefulWidget {
  const ContinueDock({
    super.key,
    required this.books,
    required this.onOpen,
    required this.onPlay,
    required this.onDetails,
  });

  final List<LibraryEntry> books;
  final ValueChanged<LibraryEntry> onOpen;
  final ValueChanged<LibraryEntry> onPlay;
  final ValueChanged<LibraryEntry> onDetails;

  @override
  State<ContinueDock> createState() => _ContinueDockState();
}

class _ContinueDockState extends State<ContinueDock> {
  final _controller = PageController();
  int _page = 0;

  @override
  void didUpdateWidget(ContinueDock old) {
    super.didUpdateWidget(old);
    // The book just read moves to the front: show it.
    if (old.books.isNotEmpty &&
        widget.books.isNotEmpty &&
        old.books.first.id != widget.books.first.id &&
        _controller.hasClients) {
      _controller.jumpToPage(0);
      _page = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onDark = Skin.onDark(context);
    final books = widget.books;
    // No blur behind it but in glass (below): the shelf has faded to the
    // bare ground by the time it reaches the dock, so a blur showed nothing,
    // and it cost a layer and a blur on every frame of every scroll. A shade
    // more opaque instead.
    final scene = Skin.sceneOf(context);
    final corners = scene?.corners(BorderRadius.circular(Radii.card)) ?? BorderRadius.circular(Radii.card);
    // Where controls are glass, the whole player is a pane of it: frosted,
    // never words through its own (the faintest of them, its line of where
    // and how far, reads on the tint at 4.5:1 whatever is under it;
    // Skin.frostTint). Frosted over the still ground, not the shelf
    // scrolling under it: its frost is solid by night and lets a sixth
    // through by day, so a live blur showed little and cost about 4 ms of
    // every frame of a scroll (GlassSurface.still, ADR-034).
    if (Skin.glassOn(context)) {
      return AnimatedContainer(
        duration: Motion.of(context, Motion.standard),
        curve: Motion.out,
        height: books.length > 1 ? 96 : 88,
        child: Skin.glass(
          context,
          fill: Skin.darkOn(context),
          radius: corners,
          frostFor: onDark.withValues(alpha: 0.6),
          still: true,
          child: Material(type: MaterialType.transparency, child: _pages(context, books, onDark)),
        ),
      );
    }
    return ClipRRect(
      borderRadius: corners,
      child: AnimatedContainer(
        duration: Motion.of(context, Motion.standard),
        curve: Motion.out,
        height: books.length > 1 ? 96 : 88,
        decoration: Skin.panel(
          context,
          BoxDecoration(
            color: Skin.darkOn(context).withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(Radii.card),
            border: Border.all(color: Skin.isDark(context) ? Colors.white.withValues(alpha: 0.08) : Skin.capsuleEdge),
          ),
          lit: true,
        ),
        child: _pages(context, books, onDark),
      ),
    );
  }

  /// The books on the player, one a page, and the dots under them.
  Widget _pages(BuildContext context, List<LibraryEntry> books, Color onDark) => Column(
          children: [
            Expanded(
              // Another book come to the front fades in, rather than
              // the dock changing under the finger.
              child: FadeIn(
                trigger: books.isEmpty ? null : books.first.id,
                child: PageView.builder(
                  controller: _controller,
                  itemCount: books.length,
                  onPageChanged: (p) => setState(() => _page = p),
                  itemBuilder: (context, i) => BookTint(
                    bookId: books[i].id,
                    cover: books[i].shownCover,
                    child: Builder(builder: (context) => _item(context, books[i], onDark)),
                  ),
                ),
              ),
            ),
            if (books.length > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < books.length; i++)
                      AnimatedContainer(
                        duration: Motion.of(context, const Duration(milliseconds: 200)),
                        margin: const EdgeInsets.symmetric(horizontal: 2.5),
                        width: i == _page ? 14 : 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: i == _page ? Skin.amber : onDark.withValues(alpha: 0.25),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );

  Widget _item(BuildContext context, LibraryEntry e, Color onDark) {
    final left = e.wordCount > 0 ? listenLength((e.wordCount * (1 - e.progress)).round(), speed: speedOf(e.id)) : '';
    return InkWell(
      onTap: () => widget.onOpen(e),
      onLongPress: () => widget.onDetails(e),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.m, 10, Gap.s, 4),
        child: Row(
          children: [
            BookCover(entry: e, width: 44, shadow: false),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    e.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Skin.title(context, size: 16.5, color: onDark),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    (e.audioAway
                            ? audioFilesAwayText
                            : [
                                if (e.where != null && e.where!.toLowerCase() != e.title.toLowerCase()) e.where!,
                                percentLabel(e.progress),
                                if (left.isNotEmpty) '$left left',
                              ].join(' · '))
                        .toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Skin.meta(context, size: 10, color: onDark.withValues(alpha: 0.6)),
                  ),
                  const SizedBox(height: 6),
                  Progress(e.progress,
                      height: 2.5, track: onDark.withValues(alpha: 0.14), color: Skin.accentInkOf(context)),
                ],
              ),
            ),
            const SizedBox(width: Gap.s),
            // The book reading on in the background is played and paused
            // here; another opens and reads aloud.
            // An audiobook playing (or paused with its card up) likewise.
            ListenableBuilder(
              listenable: Listenable.merge([BackgroundReading.current, AudiobookSession.current]),
              builder: (context, _) {
                final bg = BackgroundReading.current.value;
                final book = AudiobookSession.current.value;
                final reading = bg != null && bg.bookId == e.id ? bg : null;
                final heard = book != null && book.id == e.id ? book : null;
                final Future<void> Function()? live = reading?.toggle ?? heard?.toggle;
                return ValueListenableBuilder<bool>(
                  valueListenable: reading?.playingNow ?? heard?.playingNow ?? _notPlaying,
                  builder: (context, playing, _) => Tooltip(
                    message: live == null
                        ? (e.isAudiobook ? 'Play' : 'Continue reading aloud')
                        : (playing ? 'Pause' : 'Play'),
                    child: Skin.glassDisc(context, fill: Skin.accentOf(context), child: Material(
                      color: Skin.discFill(context, Skin.accentOf(context)),
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => live == null ? widget.onPlay(e) : unawaited(live()),
                        // On the board, a painted disc, as the reader's.
                        child: CustomPaint(
                          foregroundPainter: Skin.sceneOf(context) == Scene.sketch
                              ? SketchDiscPainter(Skin.accentOf(context))
                              : null,
                          child: SizedBox(
                          width: 52,
                          height: 52,
                          child: AnimatedSwitcher(
                            duration: Motion.of(context, Motion.quick),
                            transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                            child: Skin.icon(
                              context,
                              live != null && playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              key: ValueKey(live != null && playing),
                              size: 32,
                              color: Skin.onAccentOf(context),
                            ),
                          ),
                        ),
                        ),
                      ),
                    )),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

String _thousands(int n) {
  final s = n.toString();
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
    out.write(s[i]);
  }
  return out.toString();
}
