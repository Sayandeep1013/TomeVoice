import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:flutter/services.dart' show BackgroundIsolateBinaryMessenger, MethodChannel, RootIsolateToken;
import 'package:tomevoice_document/tomevoice_document.dart';

import 'audiobook.dart' show audiobookLayout;
import 'book_search.dart' show FoundPassage, PassageFind, foldForSearch, searchTexts;
import 'djvu_scan.dart';
import 'comic_archive.dart';
import 'index_file.dart';
import 'journal.dart';
import 'marks.dart';
import 'narration.dart' show BookNarrationReader, epubHasNarration;
import 'ocr.dart';
import 'organise.dart' show distinctTags, seriesNamed, tagKey, tagNamed;
import 'prefs.dart';
import 'safe_file.dart';
import 'series.dart';
import 'sources/models.dart';
import 'sources/net.dart';
import 'reading_rules.dart';
import 'speech_service.dart';
import 'text_print.dart';

/// Bumped when ingestion improves enough that stored books should be parsed
/// again from their source file (v2: multilingual sentences, compact JSON;
/// v3: pictures and covers from EPUBs, page numbers in PDFs; v4: toc nav
/// only, chapters named from first lines, drop caps, Gutenberg apparatus;
/// v5: the book's description, shown on its page; v6: footnote markers
/// silent and notes out of the flow, chapters by the contents, text in its
/// own encoding, AZW3 by its chapters, chapters and languages beyond
/// English; v7: front and back matter, licences and a page's navigation
/// left unread, Gutenberg text in paragraphs, Markdown, ODT and FB2 fixes,
/// found by the test corpus; v8: Russian and Ukrainian dialogue not cut
/// after "!" or "?" before who spoke, an AZW3 book's notes shown and not
/// read, transcribers' notes not read, a Gutenberg text named by its
/// header, an RTF file's notes shown and its \info title, a Word or ODT
/// table of data read a row at a time; v9: transcribers' notes passed over
/// only to the next heading of any level, and no further than notes run;
/// v10: a stammer or a short trailing-off before "..." is not a sentence of
/// its own, and ". . ." is one mark).
/// PDFs keep their own version, on the entry (pdfParser).
const _parsedVersion = 10;

/// Bumped when EPUBs are to be read again for their own narration (media
/// overlays), which books stored before it were never looked at for: an
/// EPUB whose package names one is parsed again, once; the rest are marked
/// as looked at. Other books are not touched.
const _narrationVersion = 1;

/// A change to the library asked for while a restore holds it (see
/// [LibraryStore.hold] and RestoreGate): nothing was changed. Said as it is
/// in a snack or a job's error.
class RestoreInProgress implements Exception {
  const RestoreInProgress();

  @override
  String toString() => 'A restore is running. Try again when it finishes.';
}

/// On-device library: copied files, parsed books, reading positions.
///
/// JSON on disk rather than Drift. Everything heavy (parsing, JSON, building
/// the reading layout) runs on a background isolate: on the UI isolate it was
/// a 2.5 second freeze when opening a long EPUB.
class LibraryStore {
  LibraryStore(this.root, {this.readOnly = false}) {
    // Opening or locking the secret shelves changes what every page shows,
    // and the titles a series is found among.
    secretOpen.addListener(() {
      _seriesSought = false;
      changes.value++;
    });
  }

  final Directory root;

  /// Never writes the library's index (library.json): the check made with
  /// the app closed (background_check.dart), whose engine must leave it to
  /// the app's, which may hold it. Reading it looks for no places to take
  /// in nor series to find (each written as found), and any change stays in
  /// this copy. The novels' own files (their lists, their chapters) it
  /// writes as ever.
  final bool readOnly;

  /// Whether the secret shelves are open (unlocked with the phone's own
  /// lock; see secret_shelf.dart). While they are shut, [index] and [list]
  /// leave them and their books out, so no page shows them.
  static final secretOpen = ValueNotifier<bool>(false);

  /// Bumped after every write to the index but a saved reading place, so
  /// the shelf can refresh when a book comes, goes or changes.
  final changes = ValueNotifier<int>(0);

  /// Bumped when a reading place is saved, which the reader does every
  /// second or so. Kept apart from [changes]: each saved place re-read the
  /// shelf, History, Updates and a novel's downloads behind the reader, a
  /// hitch every time. What shows places listens here and catches up when
  /// it shows again (see WhenShown); what does not show them ignores it.
  final placeChanges = ValueNotifier<int>(0);

  /// Done once what the app attaches beside this store has been: the
  /// sources, the long jobs, and the stores a book's page and the reader
  /// read (marks, reading rules, journal, stats, words, dictionaries, AI
  /// keys, series). The shelf shows before them (home_shell.dart); a page
  /// that reads them waits for this first, a moment only just after the
  /// app opens. Done already for a store made on its own (a test, the check
  /// made with the app closed).
  Future<void> get attached => _attached;
  Future<void> _attached = Future<void>.value();

  /// What [attached] says, without waiting.
  bool get isAttached => _isAttached;
  bool _isAttached = true;

  /// The attaching begun: [attached] is [f], and [isAttached] false until it
  /// is done (or failed: what failed says so where it is used).
  void attaching(Future<void> f) {
    _isAttached = false;
    _attached = f.whenComplete(() => _isAttached = true).catchError((Object _) {});
  }

  static const _svc = SpeechService();

  Directory get _booksDir => Directory('${root.path}/books');
  File get _indexFile => File('${root.path}/library.json');

  Future<void> ensure() async {
    await _booksDir.create(recursive: true);
  }

  /// The index, read from disk once and then kept here: every change is
  /// made to this copy in one step, with nothing awaited between reading it
  /// and changing it, then written out. Two changes at once (a place being
  /// saved while a book is imported) can no longer each write over the
  /// other, which could make a book vanish from the shelf.
  LibraryIndex? _known;

  /// Set while a backup is being restored: library.json is being replaced
  /// on disk, and this copy must not be written back over it.
  bool _holding = false;

  /// Whether nothing is to be written: held here, or a restore under way
  /// (RestoreGate).
  bool get _held => _holding || RestoreGate.shut;

  /// Stop writing the index (a restore is replacing it). Places not yet
  /// written into it are in their books' cursor.json (see [saveCursor]).
  void hold() {
    _holding = true;
    _downloads.clear();
    _dropUnwritten();
  }

  /// Throws [RestoreInProgress] while a restore holds the store: first in
  /// what the reader asks for that touches a book's files before the index.
  void _refuseWhileHeld() {
    if (_held) throw const RestoreInProgress();
  }

  /// Write again, reading the index afresh (the restore did not happen).
  void release() {
    _holding = false;
    _known = null;
    _downloads.clear();
    _dropUnwritten();
  }

  /// Change the books in one step: [change] gets the current list and
  /// returns the new one. [place]: only a reading place changed.
  ///
  /// While a restore holds the store nothing is changed. A change the
  /// reader asked for throws [RestoreInProgress], so its caller stops and
  /// says so: returning as if done, it went on into what the restore was
  /// swapping (and a `late` result was never set). A place, or a [quiet]
  /// change the app makes by itself (a cover come late, what opening a book
  /// learned, counts from a check), is let go without a word: the restored
  /// library has its own, and the app starts again once it is in.
  Future<void> _change(
    List<LibraryEntry> Function(List<LibraryEntry> entries) change, {
    bool place = false,
    bool quiet = false,
  }) async {
    bool stop() {
      if (!_held) return false;
      if (place || quiet) return true;
      throw const RestoreInProgress();
    }

    if (stop()) return;
    await index();
    if (stop()) return;
    final before = place ? null : {for (final e in _known!.entries) e.id};
    var next = change([..._known!.entries]);
    // A book come or gone, moved or put in a series: the series titles
    // share are found again (a place saved changes none).
    if (!place) next = _withSeries(next) ?? next;
    next.sort((a, b) => b.lastTouched.compareTo(a.lastTouched));
    _known = LibraryIndex(entries: next, categories: _categories, defaultCategory: _defaultCategory);
    await _write(next, place: place);
    // A book added again whose memory was kept when it was removed: it
    // has it back.
    if (before != null) await _bringBackMemories([for (final e in next) if (!before.contains(e.id)) e.id]);
  }

  // ---- memories kept from removed books

  /// Where the memories of removed books are kept, when the reader chose to
  /// keep them: a folder each, named by the book's id, holding its memory
  /// (memory.db, as in the book's own folder) and what the book was
  /// (kept.json). A book's id is its file's content (a web novel's, its
  /// site and address), so the same book added again has the same id, and
  /// its memory is moved back into its folder.
  Directory get _keptDir => Directory('${root.path}/kept-memories');

  Directory _keptFor(String id) {
    if (!isBookId(id)) throw ArgumentError.value(id, 'id', 'not a book id');
    return Directory('${_keptDir.path}/$id');
  }

  /// A kept memory that came back to its book (its id), for the memory's
  /// state to be read again.
  final memoryBack = ValueNotifier<String?>(null);

  /// The memories kept from removed books, the most recently kept first.
  Future<List<KeptMemory>> keptMemories() async {
    final dir = _keptDir;
    if (!await dir.exists()) return const [];
    final out = <KeptMemory>[];
    await for (final d in dir.list()) {
      if (d is! Directory) continue;
      final id = d.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (!isBookId(id) || !File('${d.path}/memory.db').existsSync()) continue;
      Map<String, Object?> about = const {};
      try {
        about = (jsonDecode(await File('${d.path}/kept.json').readAsString()) as Map).cast<String, Object?>();
      } on Object {
        // Its note lost: still listed, under no name.
      }
      out.add(KeptMemory(
        id: id,
        title: about['title'] as String? ?? 'A removed book',
        author: about['author'] as String? ?? '',
        chapters: (about['chapters'] as num?)?.toInt() ?? 0,
        keptAt: DateTime.tryParse(about['keptAt'] as String? ?? '') ?? DateTime.fromMillisecondsSinceEpoch(0),
      ));
    }
    out.sort((a, b) => b.keptAt.compareTo(a.keptAt));
    return out;
  }

  /// A kept memory deleted, for good.
  Future<void> deleteKeptMemory(String id) async {
    final d = _keptFor(id);
    if (await d.exists()) await d.delete(recursive: true);
  }

  /// Book [e]'s memory moved out of its folder before the folder goes, with
  /// what it was ([chapters], how far it was built), so Book memories can
  /// name it. A memory kept before for the same book gives way to this one.
  Future<void> _keepMemory(LibraryEntry e, {required int chapters}) async {
    final src = File('${bookDir(e.id)}/memory.db');
    if (!await src.exists()) return;
    final to = _keptFor(e.id);
    if (await to.exists()) await to.delete(recursive: true);
    await to.create(recursive: true);
    try {
      await src.rename('${to.path}/memory.db');
    } on FileSystemException {
      await src.copy('${to.path}/memory.db');
      await src.delete();
    }
    await writeSafely(
      File('${to.path}/kept.json'),
      jsonEncode({
        'title': e.title.replaceAll('\n', ' '),
        'author': e.authors.join(', '),
        'chapters': chapters,
        'keptAt': DateTime.now().toIso8601String(),
      }),
    );
  }

  /// The kept memories of books [ids], just added, moved back into their
  /// folders (unless a book has a memory of its own by now).
  Future<void> _bringBackMemories(List<String> ids) async {
    if (ids.isEmpty || !_keptDir.existsSync()) return;
    for (final id in ids) {
      if (!isBookId(id)) continue;
      final kept = File('${_keptFor(id).path}/memory.db');
      if (!kept.existsSync()) continue;
      final dst = File('${bookDir(id)}/memory.db');
      if (dst.existsSync()) continue;
      try {
        await dst.parent.create(recursive: true);
        try {
          await kept.rename(dst.path);
        } on FileSystemException {
          await kept.copy(dst.path);
          await kept.delete();
        }
        await _keptFor(id).delete(recursive: true);
        memoryBack.value = null;
        memoryBack.value = id;
      } on FileSystemException {
        // Left where it is: Book memories still lists it.
      }
    }
  }

  // Categories as last read or written; every public method reads the index
  // first, so these are current whenever _write runs.
  List<Category> _categories = Category.defaults;
  String _defaultCategory = Category.defaults.first.id;

  /// Books, most recently opened first; with [all], those on shut secret
  /// shelves too.
  Future<List<LibraryEntry>> list({bool all = false}) async => [...(await index(all: all)).entries];

  /// Books plus the shelf's categories. Secret shelves and their books only
  /// while they are open, or with [all] (for what is not shown: imports,
  /// the starter book, checks for new chapters).
  Future<LibraryIndex> index({bool all = false}) async {
    if (_known != null) _rereadIfChanged();
    var full = _known;
    if (full == null) {
      final read = await _readIndex();
      if (_known == null) {
        _known = read;
        _seriesSought = false;
        // Places a run stopped before writing them here (see saveCursor).
        if (!readOnly) _recoverPlaces();
        _warmParts(read.entries);
      }
      full = _known!;
    }
    if (!_seriesSought) {
      await _seekSeries();
      full = _known ?? full;
    }
    return all || secretOpen.value ? full : full.withoutSecret();
  }

  /// Whether the series titles share have been looked for in the index as
  /// it was last read, and among the books shown now (see [_seekSeries]).
  bool _seriesSought = false;

  /// The series titles share (see [_withSeries]), looked for in the index
  /// just read (entries from before series were kept, or that an earlier
  /// build gave the series each title names alone), and among the books
  /// shown once a secret shelf opens or shuts. Written as any change is,
  /// when one is found.
  Future<void> _seekSeries() async {
    _seriesSought = true;
    final known = _known;
    if (known == null || _held || readOnly) return;
    final found = _withSeries(known.entries);
    if (found == null) return;
    _known = LibraryIndex(entries: found, categories: _categories, defaultCategory: _defaultCategory);
    try {
      await _write(found);
    } on Object {
      // Kept here, and written with the next change.
    }
  }

  /// [entries] with the series their titles share found again, or null when
  /// none changes (see seriesAcross). Asked for each book whose series comes
  /// from its title ([_fromTitle]), among the books shown; the rest lend the
  /// series they are in. An ordinary book's is found among the ordinary
  /// books alone, a secret book's (its shelf open) among them all: found
  /// with a secret title, an ordinary book kept that series, on show, once
  /// the shelf shut. While a secret shelf is shut its books are left out
  /// altogether, theirs kept as they are, so no series shown can tell of
  /// them.
  List<LibraryEntry>? _withSeries(List<LibraryEntry> entries) {
    final secret = {for (final c in _categories) if (c.secret) c.id};
    final ordinary = <int>[], hidden = <int>[];
    final named = <String>[], namedHidden = <String>[];
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      final isSecret = secret.isNotEmpty && secret.contains(e.categoryIn(_categories, _defaultCategory));
      if (isSecret && !secretOpen.value) continue;
      if (_fromTitle(e)) {
        (isSecret ? hidden : ordinary).add(i);
      } else if (e.seriesName case final name?) {
        (isSecret ? namedHidden : named).add(name);
      }
    }
    final asked = [...ordinary, ...hidden];
    if (asked.isEmpty) return null;
    final found = [
      ...seriesAcross([for (final i in ordinary) entries[i].title], named: named),
      // Of every title asked together, only the secret books' answers.
      if (hidden.isNotEmpty)
        ...seriesAcross([for (final i in asked) entries[i].title], named: [...named, ...namedHidden])
            .skip(ordinary.length),
    ];
    List<LibraryEntry>? out;
    for (var j = 0; j < asked.length; j++) {
      final e = entries[asked[j]];
      final f = found[j];
      // Spelled otherwise only where the shelf would show two series
      // ("Star Wars: Thrawn" and "Star Wars Thrawn").
      if (f == null || foldForSearch(f.name) == foldForSearch(e.series ?? '')) continue;
      (out ??= [...entries])[asked[j]] = e.copyWith(series: f.name, seriesIndex: f.index);
    }
    return out;
  }

  /// library.json's time and size when it was last read or written here
  /// (a size of -1: there was none).
  (DateTime, int)? _seen;

  /// Writes of the index under way (see [_rereadIfChanged]).
  int _writing = 0;

  (DateTime, int) _stamp() {
    final s = _indexFile.statSync();
    return s.type == FileSystemEntityType.notFound ? (DateTime(0), -1) : (s.modified, s.size);
  }

  /// A library.json that is not as this copy last left it was written by
  /// another copy of the app (an engine of its own, with the index in memory
  /// too): it is read again, in the same step, before anything here changes
  /// it, so that change cannot write over a book the other copy just added.
  void _rereadIfChanged() {
    final seen = _seen;
    if (seen == null) return;
    // A write of our own is landing: the file on disk is already new while
    // [_seen] is set only once the write's answer comes back. Read now, it
    // would look like another copy's and drop a change still waiting to be
    // written after it.
    if (_writing > 0) return;
    try {
      final now = _stamp();
      if (now == seen || now.$2 < 0) return;
      final raw = jsonDecode(_indexFile.readAsStringSync());
      if (raw is! Map) return;
      final entries = <LibraryEntry>[];
      _take(raw, entries);
      // Places saved here and not written yet stay, unless the other copy
      // has a later one.
      _keepUnwritten(entries);
      entries.sort((a, b) => b.lastTouched.compareTo(a.lastTouched));
      _known = LibraryIndex(entries: entries, categories: _categories, defaultCategory: _defaultCategory);
      _seriesSought = false;
      _seen = now;
      _warmParts(entries);
      // After this step: a listener may well call index() again.
      scheduleMicrotask(() => changes.value++);
    } on Object {
      // Unreadable just now: the copy here stands.
    }
  }

  /// [raw]'s books into [into], and its categories into this store. An
  /// entry of the wrong shape (a newer or older app's, a damaged restore) is
  /// passed over, not the whole shelf: one threw before, and nothing in the
  /// library opened. Returns how many were passed over.
  int _take(Map<Object?, Object?> raw, List<LibraryEntry> into) {
    var skipped = 0;
    T? one<T>(T Function() read) {
      try {
        return read();
      } on Object {
        skipped++;
        return null;
      }
    }

    final books = raw['books'];
    into.addAll([
      for (final b in books is List ? books : const [])
        if (one(() => LibraryEntry.fromJson(Map<String, Object?>.from(b as Map))) case final e?) e,
    ]);
    final listed = raw['categories'];
    final cats = [
      for (final c in listed is List ? listed : const [])
        if (one(() => Category.fromJson(Map<String, Object?>.from(c as Map))) case final c?) c,
    ];
    _categories = cats.isEmpty ? Category.defaults : cats;
    final d = raw['defaultCategory'];
    _defaultCategory = d is String && _categories.any((c) => c.id == d) ? d : _categories.first.id;
    return skipped;
  }

  /// The ids of the books on secret shelves, open or not.
  Future<Set<String>> secretIds() async {
    final full = await index(all: true);
    final secret = {for (final c in full.categories) if (c.secret) c.id};
    return {
      for (final e in full.entries)
        if (secret.contains(e.categoryIn(full.categories, full.defaultCategory))) e.id,
    };
  }

  /// Whether book [id] is on a secret shelf, from the index already read
  /// (a book is opened from it, so it has been).
  bool isSecret(String id) {
    final full = _known;
    final e = full?.entries.where((e) => e.id == id).firstOrNull;
    if (full == null || e == null) return false;
    final cat = e.categoryIn(full.categories, full.defaultCategory);
    return full.categories.any((c) => c.id == cat && c.secret);
  }

  /// The ids of the books not to be shown: those on secret shelves while
  /// they are shut.
  Future<Set<String>> hiddenIds() async => secretOpen.value ? const {} : await secretIds();

  /// Which saved quotes and bookmarks may be shown (Saved, exports): none
  /// of a book on a shut secret shelf, and, while a secret shelf is shut,
  /// none of a book no longer in the library unless it is known to have
  /// left from an open shelf (Mark.left). A secret book removed takes its
  /// marks with it, but before 1.4 they stayed behind, and those cannot be
  /// told from any other removed book's: they show once the shelf is open.
  Future<bool Function(Mark)> marksShown() async {
    final all = await index(all: true);
    final hidden = await hiddenIds();
    final here = {for (final e in all.entries) e.id};
    final shut = !secretOpen.value && all.categories.any((c) => c.secret);
    return (m) => here.contains(m.bookId) ? !hidden.contains(m.bookId) : !shut || m.left != null;
  }

  Future<LibraryIndex> _readIndex() async {
    await ensure();
    var entries = <LibraryEntry>[];
    _seen = _stamp();
    if (await _indexFile.exists()) {
      try {
        final text = await _indexFile.readAsString();
        // A big library's index is read on another isolate, not in the
        // frames of the app's opening.
        final raw = text.length > _indexOffThread ? await _runDecodeJson(text) : jsonDecode(text);
        if (raw is Map) {
          // A copy of the file is kept when an entry was passed over.
          final skipped = _take(raw, entries);
          if (skipped > 0) {
            try {
              await _indexFile.copy('${_indexFile.path}.broken');
            } on Object {
              // Nothing more to keep.
            }
          }
        }
      } on FormatException {
        // Unreadable: keep it as library.json.broken rather than let the next
        // save write an empty shelf over it. The books' folders stay.
        await setAside(_indexFile);
        entries = [];
      }
    }
    entries.sort((a, b) => b.lastTouched.compareTo(a.lastTouched));
    return LibraryIndex(
      entries: entries,
      categories: _categories,
      defaultCategory: _defaultCategory,
    );
  }

  Future<void> _write(List<LibraryEntry> entries, {bool place = false}) async {
    if (readOnly) return;
    // What is written now holds every place kept here so far.
    final written = Map.of(_unwritten);
    _unwritten.clear();
    _writing++;
    try {
      // One write at a time, each to its own temp file (two writes sharing
      // one temp name could interleave into invalid JSON, read back as no
      // books). Only the books that changed since the last are encoded.
      await writeBytesSafely(
        _indexFile,
        encodeIndex(
          categories: [for (final c in _categories) c.toJson()],
          defaultCategory: _defaultCategory,
          books: entries,
          toJson: (e) => e.toJson(),
          parts: _encoded,
        ),
      );
    } on Object {
      // Not written: those places wait for the next write.
      written.forEach((id, p) => _unwritten.putIfAbsent(id, () => p));
      if (_unwritten.isNotEmpty && _window == null) _openWindow();
      rethrow;
    } finally {
      _writing--;
    }
    _seen = _stamp();
    if (place) {
      placeChanges.value++;
    } else {
      changes.value++;
    }
  }

  /// Each book's part of library.json as last encoded (see encodeIndex).
  final _encoded = Expando<Uint8List>('library.json');

  /// Every book's part made on a background isolate once a large index is
  /// read, so that the first write after it does not make them all on the
  /// UI thread.
  void _warmParts(List<LibraryEntry> entries) {
    if (entries.length < 64) return;
    warming = _runParts(entries).then((parts) {
      for (var i = 0; i < parts.length && i < entries.length; i++) {
        _encoded[entries[i]] ??= parts[i];
      }
    }, onError: (Object _) {});
  }

  /// The parts being made, while they are.
  @visibleForTesting
  Future<void>? warming;

  // ------------------------------------------------------------ categories

  /// Replace the category list (rename, reorder, add, delete). Books in a
  /// category that no longer exists move to the first one.
  ///
  /// Secret shelves left out (shut, a page never had them) are kept. One
  /// shelf at least is never secret, and new books never go to a secret one.
  Future<void> saveCategories(List<Category> categories, {String? defaultCategory}) async {
    if (categories.isEmpty) return;
    await index(all: true);
    final given = {for (final c in categories) c.id};
    categories = [...categories, for (final c in _categories) if (c.secret && !given.contains(c.id)) c];
    if (categories.every((c) => c.secret)) categories = [categories.first.withSecret(false), ...categories.skip(1)];
    await _change((entries) {
      final was = _defaultCategory;
      _categories = List.unmodifiable(categories);
      final d = defaultCategory ?? _defaultCategory;
      final open = [for (final c in categories) if (!c.secret) c.id];
      _defaultCategory = open.contains(d) ? d : open.first;
      final ids = {for (final c in categories) c.id};
      // A book on no shelf of its own is on the default one. Another shelf
      // the default now (the old one made secret, or new books sent
      // elsewhere), it stays on the shelf it was on, named: following the
      // default out of a shelf made secret left it on show.
      final stay = _defaultCategory != was && ids.contains(was) ? was : null;
      return [
        for (final e in entries)
          if (e.category == null)
            stay == null ? e : e.copyWith(category: stay)
          else if (ids.contains(e.category))
            e
          else
            e.copyWith(category: categories.first.id),
      ];
    });
  }

  /// A new category at the end of the list.
  Future<Category> addCategory(String name, {bool secret = false}) async {
    final idx = await index(all: true);
    final cat = Category(Category.newId(name), name, secret: secret);
    await saveCategories([...idx.categories, cat]);
    return cat;
  }

  /// Put [ids] in [categoryId].
  Future<void> moveBooks(Set<String> ids, String categoryId) => _change((entries) => [
        for (final e in entries) ids.contains(e.id) ? e.copyWith(category: categoryId) : e,
      ]);

  // ------------------------------------------------------- tags and series

  // A tag or series typed is spelled as the books shown already spell it,
  // and only those are asked (organise.dart): with a secret shelf shut, a
  // name never takes its spelling from one of its books. Renaming or taking
  // off a tag likewise touches only the books shown.

  /// Book [id]'s tags are [tags] now, each once.
  Future<void> setTags(String id, List<String> tags) async {
    final shown = (await index()).entries;
    final named = distinctTags([for (final t in tags) tagNamed(t, shown)]);
    await _change((entries) => [for (final e in entries) e.id == id ? e.copyWith(tags: named) : e]);
  }

  /// [tag] put on the books [ids], or taken off them with [on] false.
  Future<void> tagBooks(Set<String> ids, String tag, {bool on = true}) async {
    final name = tagNamed(tag, (await index()).entries);
    final key = tagKey(name);
    if (key.isEmpty) return;
    bool has(LibraryEntry e) => e.tags.any((t) => tagKey(t) == key);
    await _change((entries) => [
          for (final e in entries)
            if (!ids.contains(e.id) || has(e) == on)
              e
            else
              e.copyWith(tags: on ? [...e.tags, name] : [for (final t in e.tags) if (tagKey(t) != key) t]),
        ]);
  }

  /// Tag [from] called [to] on every book shown; with [to] empty, taken off
  /// them. A shut secret shelf's books keep theirs.
  Future<void> renameTag(String from, String to) async {
    final hidden = await hiddenIds();
    final key = tagKey(from);
    bool has(LibraryEntry e) => e.tags.any((t) => tagKey(t) == key);
    // Spelled as another tag it is joined to; a new spelling of the same
    // tag ("fantasy" to "Fantasy") as typed.
    final name = to.trim().isEmpty ? '' : tagNamed(to, (await index()).entries.where((e) => !has(e)));
    await _change((entries) => [
          for (final e in entries)
            if (hidden.contains(e.id) || !has(e))
              e
            else
              e.copyWith(tags: distinctTags([for (final t in e.tags) tagKey(t) == key ? name : t])),
        ]);
  }

  /// Book [id] in series [name] (empty: in none, and none found in its
  /// title again), at [number] in it.
  Future<void> setSeries(String id, String name, double? number) async {
    final named = name.trim().isEmpty ? '' : seriesNamed(name, (await index()).entries);
    await _change((entries) => [
          for (final e in entries)
            e.id == id
                ? e.copyWith(series: named, seriesIndex: named.isEmpty ? null : number, clearSeriesIndex: named.isEmpty || number == null)
                : e,
        ]);
  }

  /// Book [id] called [name] from now on, wherever it is shown: kept in its
  /// entry, its file untouched (see [LibraryEntry.renamed]). Null [name],
  /// or its own title, goes back to that. The entry as it is now; null when
  /// there is no such book.
  Future<LibraryEntry?> renameBook(String id, String? name) async {
    LibraryEntry? out;
    await _change((entries) {
      final next = <LibraryEntry>[];
      for (final e in entries) {
        if (e.id == id) {
          out = e.renamed(name ?? '');
          next.add(out!);
        } else {
          next.add(e);
        }
      }
      return next;
    });
    return out;
  }

  // ------------------------------------------------------------ web novels

  /// A web novel's id: stable for the same novel on the same source.
  static String webId(String pluginId, String path) =>
      'web-${bookIdOf(Uint8List.fromList(utf8.encode('$pluginId|$path')))}';

  /// Add a web novel from [plugin] (details and chapter list in [novel]).
  /// Its cover is fetched once; chapters are fetched as they are read.
  Future<LibraryEntry> addWebNovel(PluginInfo plugin, SourceNovel novel, {String? category}) async {
    _refuseWhileHeld();
    await ensure();
    final id = webId(plugin.id, novel.path);
    final dir = Directory(bookDir(id))..createSync(recursive: true);
    await withNovelLock(id, () async {
      // Added again (from Browse): its downloads follow the list as it is now.
      final before = await _settle(id);
      final info = WebNovelInfo(
          plugin: plugin, novel: novel, chapters: novel.chapters, checkedAt: DateTime.now(), filed: true);
      if (before == null) {
        await _writeNovel(id, info);
      } else {
        await _replaceChapters(id, before, info);
        await _discardOffered(id);
      }
    });
    // Waited for a moment, not for as long as a slow site takes (the add
    // hung up to a minute on one): still coming, it is put on the book when
    // it comes.
    final fetching = _fetchCover(plugin, novel.cover, dir);
    var came = true;
    final cover = await fetching.timeout(coverWait, onTimeout: () {
      came = false;
      return null;
    });
    if (!came) {
      unawaited(() async {
        final c = await fetching;
        if (c == null) return;
        try {
          // Quiet: it came by itself, after the add.
          await _change((entries) => [for (final e in entries) e.id == id ? e.copyWith(cover: c) : e], quiet: true);
        } on Object {
          // A drawn cover will do.
        }
      }());
    }
    late LibraryEntry entry;
    await _change((existing) {
      final previous = existing.where((e) => e.id == id).firstOrNull;
      entry = LibraryEntry(
        id: id,
        title: novel.name.isEmpty ? 'Untitled' : novel.name,
        authors: [if (novel.author != null) novel.author!],
        source: SourceKind.web,
        wordCount: 0,
        sourcePath: '',
        addedAt: previous?.addedAt ?? DateTime.now(),
        openedAt: previous?.openedAt,
        movedAt: previous?.movedAt,
        cursor: previous?.cursor ?? ReadingCursor.zero,
        progress: previous?.progress ?? 0,
        where: previous?.where,
        // Until its chapters are read (see loadLayout): the title's script,
        // else what the source says.
        language: previous?.language ??
            detectScriptLanguage('${novel.name} ${novel.summary ?? ''}') ??
            languageCodeOf(plugin.lang),
        cover: cover ?? previous?.cover,
        coverMode: previous?.coverMode ?? CoverMode.auto,
        customCover: previous?.customCover,
        category: previous?.category ?? category ?? _defaultCategory,
        plugin: plugin.id,
        novelPath: novel.path,
        chapterCount: novel.chapters.length,
        tags: previous?.tags ?? const [],
        series: previous?.series,
        seriesIndex: previous?.seriesIndex,
        // The name the reader gave it stays; the source's is its own.
      ).namedAs(previous);
      return [entry, for (final e in existing) if (e.id != id) e];
    });
    return entry;
  }

  /// How long adding a web novel waits for its cover (see [addWebNovel]).
  @visibleForTesting
  static Duration coverWait = const Duration(seconds: 4);

  /// The cover at [url] saved into book folder [dir]; null for none.
  Future<String?> _fetchCover(PluginInfo plugin, String? url, Directory dir) async {
    if (url == null || !url.startsWith('http')) return null;
    try {
      // With the source's own cookies, as its covers in Browse are
      // (NetImage), not the app's.
      final r = await Net.instance.request(url, headers: {'Referer': plugin.site}, partition: plugin.id);
      if (!r.ok || r.bytes.length <= 200) return null;
      final img = Directory('${dir.path}/img')..createSync(recursive: true);
      final f = File('${img.path}/cover${_imageExt(r.headers['content-type'], url)}');
      await f.writeAsBytes(r.bytes);
      return f.path;
    } on Object {
      // A drawn cover will do.
      return null;
    }
  }

  /// Each web novel's novel.json as last read, with the file's time and
  /// size then: a downloaded chapter, the update check and the novel's page
  /// each ask for it, and a 3,000-chapter list is hundreds of KB to decode.
  /// Dropped on every write of the store's own ([_novelWritten]); a write
  /// from elsewhere (the engine that checks away from the app, a restore)
  /// changes the file's time or size.
  final _novels = <String, ({DateTime at, int size, WebNovelInfo info})>{};

  /// novel.json files bigger than this are decoded away from the UI.
  static const _novelOffThread = 64 * 1024;

  /// Past this many characters library.json is decoded off the main
  /// isolate (a few hundred books).
  static const _indexOffThread = 256 * 1024;

  /// [query] in web novel [id]'s chapters on the phone, searched on a
  /// background isolate a few dozen chapters at a time (see
  /// [_findInWebSync]): Find a passage on its page, which loaded every
  /// chapter into one layout first.
  Future<PassageFind> findInWebNovel(String id, String query, {bool wholeWords = false, int limit = 2000}) {
    final dir = bookDir(id);
    final chapters = downloadedChapters(id).toList()..sort();
    return _runFindInWeb(dir, id, chapters, query, wholeWords, limit);
  }

  /// The stored details and chapter list of web novel [id].
  Future<WebNovelInfo?> webNovel(String id) async {
    final f = File('${bookDir(id)}/novel.json');
    final FileStat stat;
    try {
      stat = await f.stat();
    } on Object {
      _novels.remove(id);
      return null;
    }
    if (stat.type == FileSystemEntityType.notFound) {
      _novels.remove(id);
      return null;
    }
    final known = _novels[id];
    if (known != null && known.at == stat.modified && known.size == stat.size) return known.info;
    try {
      final text = await f.readAsString();
      final info = text.length > _novelOffThread ? await _runDecodeNovel(text) : decodeWebNovel(text);
      _novels[id] = (at: stat.modified, size: stat.size, info: info);
      return info;
    } on Object {
      _novels.remove(id);
      return null;
    }
  }

  /// Web novel [id]'s novel.json was just written by this store: read again
  /// next time.
  void _novelWritten(String id) => _novels.remove(id);

  /// Write [info] as web novel [id]'s novel.json.
  Future<void> _writeNovel(String id, WebNovelInfo info) async {
    try {
      await writeSafely(File('${bookDir(id)}/novel.json'), jsonEncode(info.toJson()));
    } finally {
      _novelWritten(id);
    }
  }

  /// Replace a web novel's chapter list with [chapters], whatever it is (the
  /// reader chose it). Downloads follow their chapters and are never deleted
  /// (see [_replaceChapters]); a list just fetched goes through
  /// [offerWebChapters] instead, which refuses one that looks wrong.
  Future<void> saveWebChapters(String id, List<ChapterItem> chapters) => withNovelLock(id, () async {
        // Refused before novel.json is written, not after.
        _refuseWhileHeld();
        final info = await _settle(id);
        if (info == null) return;
        await _replaceChapters(
            id, info, info.copyWith(chapters: chapters, checkedAt: DateTime.now(), clearRefusal: true));
        await _discardOffered(id);
        await _change(
            (entries) => [for (final e in entries) e.id == id ? e.copyWith(chapterCount: chapters.length) : e]);
      });

  /// A chapter list just fetched for web novel [id]: stored in place of the
  /// one on the phone when that is safe (see [judgeChapterList]). Otherwise
  /// the stored list and its downloads stay as they are and the reason is
  /// kept with the novel, for its page and Updates to say; a list whose
  /// chapters all moved to new addresses is also kept aside, for the reader
  /// to take with [useOfferedChapters]. [complete]: false for a paged list
  /// that was not read to its end. [force]: the reader chose this list.
  Future<ListVerdict> offerWebChapters(
    String id,
    List<ChapterItem> fresh, {
    bool complete = true,
    bool force = false,
  }) =>
      withNovelLock(id, () => _offer(id, fresh, complete: complete, force: force));

  Future<ListVerdict> _offer(String id, List<ChapterItem> fresh, {required bool complete, required bool force}) async {
    // Refused before novel.json is written. Each caller catches it: the
    // novel's page and the reader say it, a check notes it as a problem.
    _refuseWhileHeld();
    final info = await _settle(id);
    if (info == null) return const ListVerdict(ListChange.refused, why: 'This novel is not in the library.');
    var verdict = judgeChapterList(info.chapters, fresh, complete: complete);
    if (force && fresh.isNotEmpty && verdict.refused) verdict = const ListVerdict(ListChange.taken);
    final now = DateTime.now();
    switch (verdict.change) {
      case ListChange.same:
        // Checked (so the novel's page need not ask again for a while), and
        // nothing came of it; a refusal recorded earlier no longer holds.
        await _writeNovel(id, info.copyWith(checkedAt: now, clearRefusal: true));
        if (info.refusal != null) await _discardOffered(id);
      case ListChange.taken:
        await _replaceChapters(id, info, info.copyWith(chapters: fresh, checkedAt: now, clearRefusal: true));
        await _discardOffered(id);
        if (fresh.length != info.chapters.length) {
          await _change((entries) => [for (final e in entries) e.id == id ? e.copyWith(chapterCount: fresh.length) : e]);
        }
      case ListChange.refused:
        final refusal = ListRefusal(why: verdict.why ?? '', at: now, count: fresh.length, offered: verdict.offered);
        await _writeNovel(id, info.copyWith(refusal: refusal));
        if (verdict.offered) {
          await writeSafely(_offeredFile(id), jsonEncode([for (final c in fresh) c.toJson()]));
        } else {
          await _discardOffered(id);
        }
    }
    return verdict;
  }

  /// Take the list [offerWebChapters] kept aside for web novel [id] (the
  /// reader chose it). Downloads find their chapters by title.
  Future<ListVerdict> useOfferedChapters(String id) async {
    final f = _offeredFile(id);
    List<ChapterItem> list;
    try {
      list = [
        for (final c in jsonDecode(await f.readAsString()) as List) ChapterItem.fromJson(Map<String, Object?>.from(c as Map)),
      ];
    } on Object {
      return const ListVerdict(ListChange.refused, why: 'Check the site again first.');
    }
    return offerWebChapters(id, list, force: true);
  }

  File _offeredFile(String id) => File('${bookDir(id)}/offered.json');

  Future<void> _discardOffered(String id) async {
    try {
      await _offeredFile(id).delete();
    } on FileSystemException {
      // None kept.
    }
  }

  /// Web novel [from] is [to] now, moved to another source (novel_move.dart,
  /// which makes [to]'s folder first): its entry swapped in one step.
  Future<void> swapWebNovel(String from, LibraryEntry to) async {
    _downloads.remove(from);
    _downloads.remove(to.id);
    await _change((entries) => [to, for (final e in entries) if (e.id != from && e.id != to.id) e]);
  }

  /// The chapter counts a check made away from the app found (see
  /// Updates), on the shelf's cards.
  Future<void> noteChapterCounts(Map<String, int> counts) async {
    if (counts.isEmpty) return;
    // Quiet: taken in by itself as the app opens. Lost to a restore, the
    // next check finds them again.
    await _change(
      (entries) => [
        for (final e in entries)
          if (counts[e.id] case final n? when n != e.chapterCount) e.copyWith(chapterCount: n) else e,
      ],
      quiet: true,
    );
  }

  /// Write [next] over [before]. Downloads, the saved place and saved quotes
  /// are filed by a chapter's place in the list, so when the site put an
  /// entry in or took one out earlier on, they move with their chapter:
  /// found by its address, else by its title. Nothing is deleted: a
  /// download whose chapter is no longer listed is set aside (ch/orphaned)
  /// and comes back if its chapter does. The list is marked unsettled until
  /// they have moved, so a stop half way is put right the next time the
  /// novel opens. Under the novel's lock ([withNovelLock]): no chapter is
  /// saved between the list and its downloads.
  Future<void> _replaceChapters(String id, WebNovelInfo before, WebNovelInfo next) async {
    final moves = _refileMoves(before.chapters, next.chapters);
    final orphans = Directory('${bookDir(id)}/ch/orphaned').existsSync();
    await _writeNovel(id, next.copyWith(filed: moves.isEmpty));
    if (moves.isEmpty && !orphans) return;
    await _refile(id, moves, [for (final c in next.chapters) c.name]);
    await _writeNovel(id, next.copyWith(filed: true));
  }

  /// Append [fresh] to web novel [id]'s stored list without touching the
  /// library index, its downloads, place or quotes: for a check made away
  /// from the app (another engine may hold the index). Only when [fresh]
  /// keeps every stored chapter where it was; false otherwise (left for the
  /// app to take when it next checks).
  Future<bool> appendWebChapters(String id, WebNovelInfo info, List<ChapterItem> fresh) => withNovelLock(id, () async {
        if (!info.filed || _refileMoves(info.chapters, fresh).isNotEmpty) return false;
        await _writeNovel(id, info.copyWith(chapters: fresh, checkedAt: DateTime.now(), clearRefusal: true));
        return true;
      });

  /// What holds each web novel's chapter files now (see [withNovelLock]).
  final _novelLocks = <String, Future<void>>{};

  /// Run [body] once nothing else has web novel [id]'s chapter files, and
  /// keep them its own until it is done: a chapter saved, its list replaced
  /// and its downloads moved after it, the novel moved to another source.
  /// Each of those is one step to the others, so a chapter that came down
  /// while the list was re-filed is never written by a place it no longer
  /// has. Not to be asked again inside [body]: it would wait for itself.
  Future<T> withNovelLock<T>(String id, Future<T> Function() body) {
    final run = (_novelLocks[id] ?? Future<void>.value()).then((_) => body());
    final done = run.then<void>((_) {}, onError: (Object _) {});
    _novelLocks[id] = done;
    unawaited(done.whenComplete(() {
      if (identical(_novelLocks[id], done)) _novelLocks.remove(id);
    }));
    return run;
  }

  final _settling = <String, Future<WebNovelInfo?>>{};

  /// Web novel [id]'s details, with every download filed under its own
  /// chapter. Builds up to 1.0.2 left downloads where they were when a
  /// site's list shifted (an entry taken out earlier on), so tapping
  /// chapter 3222 opened 3221: once per novel, each download is matched to
  /// its place again by the title it was saved with.
  Future<WebNovelInfo?> settleWebChapters(String id) =>
      _settling[id] ??= withNovelLock(id, () => _settle(id)).whenComplete(() {
        _settling.remove(id);
      });

  /// [settleWebChapters] with the novel's lock held.
  Future<WebNovelInfo?> _settle(String id) async {
    // A move to another source that stopped part way gives its downloads back.
    await putBackMove(id);
    final info = await webNovel(id);
    if (info == null || info.filed) return info;
    final moves = await _runSettle(bookDir(id), [for (final c in info.chapters) c.name]);
    _downloads.remove(id);
    await _followMoves(id, moves);
    final next = info.copyWith(filed: true);
    await _writeNovel(id, next);
    return next;
  }

  /// The note of a move to another source under way (novel_move.dart),
  /// kept in the old novel's folder.
  File _moveNote(String id) => File('${bookDir(id)}/moving.json');

  /// Note, in web novel [from]'s folder, that its files are moving to
  /// [to]'s by [moves] (each a path within the one folder, and where it goes
  /// in the other): written before the first of them moves, and taken away
  /// ([endMove]) once the library has [to]. One left behind is a move that
  /// stopped part way, put back by [putBackMove]. [made]: [to]'s folder was
  /// made for the move (one there before is never taken away).
  Future<void> noteMove(String from, String to, List<(String, String)> moves, {bool made = true}) => writeSafely(
        _moveNote(from),
        jsonEncode({
          'to': to,
          'made': made,
          'moves': [for (final (a, b) in moves) [a, b]],
        }),
      );

  /// The move noted for [from] is done: nothing of it is to be put back.
  Future<void> endMove(String from) async {
    try {
      await _moveNote(from).delete();
    } on FileSystemException {
      // None noted, or the old folder gone already.
    }
  }

  /// A move of web novel [id] to another source that stopped part way (an
  /// error, or the app closed, between its files moving and the library
  /// taking the new novel): every file it moved put back, so the downloads
  /// are [id]'s again, then the new novel's half-made folder taken away (if
  /// the move made it). A file whose place holds one again (downloaded
  /// since) is kept aside, never deleted; the note stays for another try
  /// while anything of [id]'s could not be put back. Only while the library
  /// has [id] and not the new novel: once it has the new one the move is
  /// done, and the note goes. With [id]'s lock held ([withNovelLock]).
  /// Whether nothing of [id]'s is left elsewhere now.
  Future<bool> putBackMove(String id) async {
    final note = _moveNote(id);
    if (!await note.exists()) return true;
    // Not while a restore swaps the books beneath: put back the next time.
    if (_held) return false;
    final String to;
    final bool made;
    final List<(String, String)> moves;
    try {
      final raw = jsonDecode(await note.readAsString()) as Map;
      to = raw['to'] as String;
      made = raw['made'] != false;
      moves = [for (final m in (raw['moves'] as List).cast<List>()) (m[0] as String, m[1] as String)];
    } on Object {
      // Unreadable: nothing to go by. A move tried again keeps the new
      // folder's downloads (see moveNovel).
      return false;
    }
    final known = {for (final e in (await index(all: true)).entries) e.id};
    if (!isBookId(to) || to == id || known.contains(to) || !known.contains(id)) {
      await endMove(id);
      return true;
    }
    final whole = await _runPutBack(bookDir(id), bookDir(to), moves);
    _downloads.remove(id);
    _downloads.remove(to);
    if (!whole) return false;
    await endMove(id);
    if (made) {
      try {
        await Directory(bookDir(to)).delete(recursive: true);
      } on FileSystemException {
        // Nothing of the old novel's is in it now: left as it is.
      }
    }
    return true;
  }

  /// Move [id]'s downloads by [moves] (old chapter to new; -1, no longer
  /// listed: set aside), and the saved place and saved quotes with them;
  /// then put back any set aside earlier whose chapter is in [names] again.
  Future<void> _refile(String id, Map<int, int> moves, List<String> names) async {
    await _runRefile(bookDir(id), moves, names);
    _downloads.remove(id);
    await _followMoves(id, moves);
  }

  /// The saved place and saved quotes of [id], after its downloads moved.
  Future<void> _followMoves(String id, Map<int, int> moves) async {
    if (moves.isEmpty) return;
    final cursor = await cursorFor(id);
    final to = _follow(moves, cursor.sectionIndex);
    if (to != cursor.sectionIndex) {
      final moved = cursor.copyWith(sectionIndex: to);
      final entry = (await index(all: true)).entries.where((e) => e.id == id).firstOrNull;
      await writeSafely(
        File('${bookDir(id)}/cursor.json'),
        jsonEncode({'cursor': moved.toJson(), 'progress': entry?.progress ?? 0}),
      );
      await _change((entries) => [for (final e in entries) e.id == id ? e.copyWith(cursor: moved) : e]);
    }
    // The marks are attached a moment after the shelf shows (see [attached]).
    await attached;
    await MarkStore.instance.moveChapters(id, (c) => _follow(moves, c));
  }

  /// Whether chapter [index] of web novel [id] is on the phone.
  bool hasChapter(String id, int index) => File(_chapterFile(id, index)).existsSync();

  /// Chapter numbers of [id] already on the phone.
  ///
  /// The folder is listed once and then kept up to date as chapters are
  /// saved, moved and taken off: a novel's page asks on every change, and
  /// listing a folder of thousands of chapters on the UI thread each time
  /// was a hitch.
  Set<int> downloadedChapters(String id) => _downloads[id] ??= _listDownloads(id);

  final _downloads = <String, Set<int>>{};

  Set<int> _listDownloads(String id) {
    final dir = Directory('${bookDir(id)}/ch');
    if (!dir.existsSync()) return const {};
    try {
      return Set.unmodifiable({
        for (final f in dir.listSync().whereType<File>())
          if (f.path.endsWith('.json'))
            if (int.tryParse(f.uri.pathSegments.last.split('.').first) case final n?) n,
      });
    } on FileSystemException {
      // Gone between the look and the listing: a novel moved to another
      // source, or taken off, as its page asked.
      return const {};
    }
  }

  /// Keep a fetched chapter, parsed, so it opens offline from now on, as
  /// chapter [index] (a novel just made, as an import makes one; a chapter
  /// fetched from its site is saved by its address, [saveChapterAt]).
  Future<void> saveChapter(String id, int index, String title, String html, {String? language}) =>
      withNovelLock(id, () => _saveChapter(id, index, title, html, language));

  /// Keep a chapter fetched from its site, parsed, so it opens offline from
  /// now on: found by its address ([path]) in web novel [id]'s list as it is
  /// when it is written, under the novel's lock, not by the place it had
  /// when it was asked for (the site may have put a chapter in before it
  /// meanwhile, and the downloads moved). False, with nothing written, when
  /// the list has it no longer, or the novel is gone (moved to another
  /// source, or taken off).
  Future<bool> saveChapterAt(String id, String path, String html, {String? language}) => withNovelLock(id, () async {
        final info = await webNovel(id);
        final at = info?.chapters.indexWhere((c) => c.path == path) ?? -1;
        if (at < 0) return false;
        await _saveChapter(id, at, info!.chapters[at].name, html, language);
        return true;
      });

  Future<void> _saveChapter(String id, int index, String title, String html, String? language) async {
    final path = _chapterFile(id, index);
    await _runSaveChapter(path, index, title, html, language);
    final known = _downloads[id];
    if (known != null) _downloads[id] = Set.unmodifiable({...known, index});
    chapterSaved.value = (id, index);
  }

  /// The last web-novel chapter saved, by whatever saved it (the download
  /// queue, a reader fetching ahead, the reading in the background): a
  /// novel's page ticks it, and the queue lets go of it, at once.
  final chapterSaved = ValueNotifier<(String, int)?>(null);

  String _chapterFile(String id, int index) => '${bookDir(id)}/ch/$index.json';

  /// Take the downloaded text of chapters [indexes] of [id] off the phone.
  /// They stay in the chapter list and are fetched again when read.
  Future<void> deleteChapters(String id, Iterable<int> indexes) => withNovelLock(id, () async {
        for (final i in indexes) {
          try {
            await File(_chapterFile(id, i)).delete();
          } on FileSystemException {
            // Not downloaded.
          }
        }
        _downloads.remove(id);
      });

  /// Take [id] off the history (and the Continue card) without touching the
  /// place it is saved at.
  Future<void> forgetOpened(String id) =>
      _change((entries) => [for (final e in entries) e.id == id ? e.copyWith(clearOpened: true) : e]);

  /// Import [file]: parse it off the UI thread, store the source and the
  /// parsed book, and add it to the index. Re-importing a book keeps its
  /// reading position.
  ///
  /// A PDF whose pages are pictures throws [ScannedPdf], its file kept so it
  /// can be read with OCR (ocr_sheet.dart). One with only a few pages of text
  /// is imported, and [onScan], when given, is told so in place of [onNote]:
  /// OCR can read the rest.
  Future<LibraryEntry> importFile(
    PickedFile file, {
    void Function(int done, int total)? onProgress,
    void Function(String note)? onNote,
    void Function(OcrOffer offer)? onScan,
  }) =>
      _importFile(file, onProgress: onProgress, onNote: onNote, onScan: onScan);

  /// [importFile]; [drawnFrom] for a PDF drawn from a book in another
  /// format (a DjVu with no text): the book's id and its format's name, so
  /// that it is the same book however it is drawn, and says what it came as.
  Future<LibraryEntry> _importFile(
    PickedFile file, {
    void Function(int done, int total)? onProgress,
    void Function(String note)? onNote,
    void Function(OcrOffer offer)? onScan,
    ({String id, String format})? drawnFrom,
  }) async {
    if (_held) {
      // Refused before anything is made; the picker's copy under incoming/
      // goes, as a failed import's does, not left for the hourly sweep.
      await _dropIncoming(File(file.path));
      throw const RestoreInProgress();
    }
    await ensure();
    final source = File(file.path);
    // A scan's file stays, for OCR.
    var keep = false;
    try {
      final head = await _head(source);
      final isPdf = head.startsWith('%PDF-') ||
          (file.name.toLowerCase().endsWith('.pdf') && !head.startsWith('PK'));
      // A comic (CBZ, CBT; a CBR or CB7 made a CBZ first): listed from its
      // archive, never read whole (one can be hundreds of megabytes).
      // Looked at off the screen's isolate: a zip's or tar's list of files
      // is read to know.
      final path = file.path, name = file.name, mime = file.mime;
      final comic = isPdf ? null : await _comicContainerOff(path, name, mime);
      if (comic != null) {
        final packed = comic == ComicContainer.rar || comic == ComicContainer.sevenZip ? '${file.path}.cbz' : null;
        try {
          if (packed != null) {
            final sub = SpeechService.events.listen((e) {
              if (e['type'] == 'importProgress') onProgress?.call(e['done'] as int? ?? 0, e['total'] as int? ?? 0);
            });
            try {
              await repackComic(file.path, packed);
            } finally {
              await sub.cancel();
            }
          }
          final made = await _runComicImport((
            booksDir: _booksDir.path,
            sourcePath: file.path,
            pagesPath: packed ?? file.path,
            name: file.name,
            // The CBZ made here, or the picker's copy (dropped after the
            // import anyway): moved into the book's folder, not copied.
            owned: packed != null || file.path.contains('/incoming/'),
          ));
          return await _added(made.entry);
        } finally {
          if (packed != null) {
            try {
              await File(packed).delete();
            } on FileSystemException {
              // Gone with the picker's copy's folder.
            }
          }
        }
      }

      Map<String, Object?>? pdf;
      if (isPdf) {
        final sub = SpeechService.events.listen((e) {
          if (e['type'] == 'importProgress') {
            onProgress?.call(e['done'] as int? ?? 0, e['total'] as int? ?? 0);
          }
        });
        try {
          pdf = await _svc.extractPdf(file.path);
        } finally {
          await sub.cancel();
        }
      }

      final job = (
        booksDir: _booksDir.path,
        sourcePath: file.path,
        name: file.name,
        mime: file.mime,
        pdf: pdf,
        token: RootIsolateToken.instance,
        drawnFrom: drawnFrom,
      );
      final _Imported made;
      try {
        made = await _runImport(job);
      } on DjvuScanException {
        // A DjVu of scanned pages with no text under them: its pages drawn
        // into a PDF of pictures, which comes in as a scanned PDF does (it
        // opens as its pages, and OCR reads them to listen to).
        final (drawn, id) = await _djvuAsPdf(file, onProgress);
        return await _importFile(
          drawn,
          onProgress: onProgress,
          onNote: onNote,
          onScan: onScan,
          drawnFrom: (id: id, format: SourceKind.djvu.name),
        );
      } on UnsupportedDocumentException catch (e) {
        if (pdf == null) rethrow;
        keep = true;
        // Its language, when its title or name is in a script that says
        // (a Bengali file name): the sheet offers it first.
        final language = detectScriptLanguage('${pdf['title'] ?? ''} ${file.name}');
        throw ScannedPdf(e.message, OcrOffer(path: file.path, name: file.name, pdf: pdf, language: language));
      }
      final entry = made.entry;
      if (made.note != null) {
        if (onScan != null) {
          onScan(OcrOffer(
            path: entry.sourcePath,
            name: file.name,
            pdf: pdf!,
            bookId: entry.id,
            // A scan's, when its title or name is in a script that says (a
            // Bengali file name): the sheet offers it first.
            language: entry.language ?? (entry.scan ? detectScriptLanguage('${pdf['title'] ?? ''} ${file.name}') : null),
            scan: entry.scan,
          ));
        } else {
          onNote?.call(made.note!);
        }
      }

      return await _added(entry);
    } finally {
      // The picker's copy: a duplicate of books/<id>/source.* once imported,
      // and of no use when the import failed (it used to stay behind). A
      // scan's is kept for OCR, and goes when OCR is declined (or is swept
      // with the rest of incoming/ an hour on).
      if (!keep) await _dropIncoming(source);
    }
  }

  /// A DjVu with no text: its pages drawn into a PDF of pictures (see
  /// DjvuPictures), off the UI thread, in a folder of its own under
  /// incoming/ (the DjVu's goes once it is read; the PDF's once it is
  /// imported, or with the scan's when OCR is declined). Named as the
  /// DjVu was, so the scan has its name. [onProgress] has the pages drawn.
  /// With the PDF, the book's id: the DjVu's.
  Future<(PickedFile, String)> _djvuAsPdf(PickedFile file, void Function(int done, int total)? onProgress) async {
    final dot = file.name.lastIndexOf('.');
    final stem = dot > 0 ? file.name.substring(0, dot) : file.name;
    final name = '${stem.isEmpty ? 'Scan' : stem}.pdf';
    final dir = Directory('${root.path}/incoming/djvu-${DateTime.now().microsecondsSinceEpoch}');
    await dir.create(recursive: true);
    final out = '${dir.path}/$name';
    final progress = ReceivePort()
      ..listen((m) {
        if (m is List && m.length == 2) onProgress?.call(m[0] as int, m[1] as int);
      });
    final String id;
    try {
      id = await drawDjvuPdfInBackground(file.path, out, progress.sendPort);
    } on Object {
      try {
        await dir.delete(recursive: true);
      } on FileSystemException {
        // Swept with the rest of incoming/ later.
      }
      rethrow;
    } finally {
      progress.close();
    }
    return (PickedFile(path: out, name: name, mime: 'application/pdf'), id);
  }

  /// [entry], just imported, in the index: one imported before keeps its
  /// place, shelf, cover and the rest.
  Future<LibraryEntry> _added(LibraryEntry entry) async {
    _forgetLayout(entry.id);
    late LibraryEntry merged;
    await _change((existing) {
      final previous = existing.where((e) => e.id == entry.id).firstOrNull;
      merged = previous == null
          ? entry.copyWith(category: _defaultCategory)
          : entry
              .copyWith(
                cursor: previous.cursor,
                progress: previous.progress,
                openedAt: previous.openedAt,
                movedAt: previous.movedAt,
                where: previous.where,
                category: previous.category,
              )
              .withCover(previous.coverMode, previous.customCover)
              .organisedAs(previous);
      return [
        merged,
        for (final e in existing)
          if (e.id != entry.id) e,
      ];
    });
    return _inIndex(merged);
  }

  /// What OCR needs to read book [e]'s pages: a scan's PDF text kept at its
  /// import (pdf.json), or the PDF read again for one imported with a few
  /// pages of text. Null for a book that is not a PDF on the phone. [again]:
  /// every page of it, whatever words it has (the book's menu).
  Future<OcrOffer?> ocrOfferFor(LibraryEntry e, {bool again = false}) async {
    if (e.source != SourceKind.pdf) return null;
    final source = e.sourcePath;
    if (!await File(source).exists()) return null;
    if (again) {
      // The PDF's own words, never OCR's from before: those are what is read
      // over.
      final own = await _svc.extractPdf(source);
      final bare = await _pagesWithoutText(own);
      return OcrOffer(
        path: source,
        name: '${e.title}.pdf',
        pdf: {...own, if (bare < (own['pages'] as int? ?? 0)) 'over': true},
        bookId: e.id,
        language: e.language ?? detectScriptLanguage(e.title),
        again: true,
      );
    }
    Map<String, Object?>? pdf;
    // Its first pages read already: the rest, added to the text it has.
    final read = e.ocrLeft > 0 ? readOcrText(bookDir(e.id)) : null;
    final left = ocrPagesLeft(read);
    if (left.isNotEmpty) pdf = read;
    try {
      final raw = pdf != null ? null : jsonDecode(await File('${bookDir(e.id)}/pdf.json').readAsString());
      if (raw is Map) pdf = Map<String, Object?>.from(raw);
    } on Object {
      // Not kept: read from the PDF.
    }
    pdf ??= await _svc.extractPdf(source);
    return OcrOffer(
      path: source,
      name: '${e.title}.pdf',
      pdf: pdf,
      bookId: e.id,
      language: e.language ?? detectScriptLanguage(e.title),
      scan: e.scan,
      left: left.isEmpty ? null : left,
    );
  }

  /// A scan read by OCR made into a book (the import that OCR finishes):
  /// [jobDir] holds what was read (ocr_jobs.dart). Its pages are its own
  /// text where they had any and OCR's elsewhere, made into a book as any
  /// PDF's are. The text is kept beside the book (ocr.json), so opening it,
  /// or a newer PDF reader, never reads the pages again. A book on the shelf
  /// already (a PDF with a few pages of text) keeps its place, shelf and
  /// cover. The job's folder goes once the book is made.
  Future<LibraryEntry> addOcrBook(String jobDir) async {
    _refuseWhileHeld();
    await ensure();
    // A book on the shelf already is made again, its place carried into the
    // new making: a reader still open on the old one is held from saving
    // over it from the moment that begins (see [saveCursor]). The job's
    // folder is named for its book.
    final id = Directory(jobDir).uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    // A book with words already may have bookmarks and quotes on them: they
    // go to where those words are in the new making.
    ReadingLayout? before;
    final old = (await list()).where((e) => e.id == id).firstOrNull;
    if (old != null && !old.scan) {
      if (!isAttached) await attached;
      try {
        if (MarkStore.instance.forBook(id).isNotEmpty) before = await loadLayout(id);
      } on Object {
        // It does not open: nothing to carry from.
      }
    }
    _forgetLayout(id);
    final was = _remade[id];
    _remade[id] = (was ?? 0) + 1;
    final LibraryEntry made;
    try {
      made = await _runOcrImport((booksDir: _booksDir.path, jobDir: jobDir));
    } on Object {
      // Not made after all: the layouts open on it are its own still.
      if (was == null) {
        _remade.remove(id);
      } else {
        _remade[id] = was;
      }
      rethrow;
    }
    // The place as it was carried: the index's is in the old making's numbers.
    final place = await cursorFor(made.id);
    late LibraryEntry merged;
    await _change((existing) {
      final previous = existing.where((e) => e.id == made.id).firstOrNull;
      merged = previous == null
          ? made.copyWith(category: _defaultCategory)
          : made
              .copyWith(
                cursor: place,
                progress: previous.progress,
                openedAt: previous.openedAt,
                movedAt: previous.movedAt,
                where: previous.where == null ? null : (made.where ?? previous.where),
                category: previous.category,
              )
              .withCover(previous.coverMode, previous.customCover)
              .organisedAs(previous);
      return [
        merged,
        for (final e in existing)
          if (e.id != made.id) e,
      ];
    });
    try {
      await Directory(jobDir).delete(recursive: true);
    } on FileSystemException {
      // Its book is made; a folder left over is only space.
    }
    if (before != null) {
      try {
        final after = await loadLayout(made.id);
        await MarkStore.instance.refile(made.id, before, after);
      } on Object {
        // The book is made; its bookmarks stay where they were.
      }
    }
    return _inIndex(merged);
  }

  /// [entry] as the index has it now: the change that put it there may
  /// have found the series its title shares with the library's.
  LibraryEntry _inIndex(LibraryEntry entry) => _known?.entries.where((e) => e.id == entry.id).firstOrNull ?? entry;

  /// Delete [source] if it is the picker's copy under incoming/, with the
  /// folder of its own it came in (see MainActivity's copy into incoming).
  /// The picker's copy of [source] gone, with its folder under incoming/
  /// (a picture bound into a book: see pictures.dart).
  static Future<void> dropIncoming(File source) => _dropIncoming(source);

  static Future<void> _dropIncoming(File source) async {
    if (!source.path.contains('/incoming/')) return;
    try {
      final slot = source.parent;
      if (slot.parent.path.endsWith('/incoming')) {
        await slot.delete(recursive: true);
      } else if (await source.exists()) {
        await source.delete();
      }
    } on FileSystemException {
      // Harmless: our own folder, swept at a later start.
    }
  }

  /// Copies the picker left under incoming/ over an hour ago, by an import a
  /// crash stopped. (A newer one may be a file just handed to the app.)
  Future<void> sweepIncoming() async {
    final dir = Directory('${root.path}/incoming');
    try {
      if (!await dir.exists()) return;
      final before = DateTime.now().subtract(const Duration(hours: 1));
      await for (final e in dir.list()) {
        if ((await e.stat()).modified.isBefore(before)) await e.delete(recursive: true);
      }
    } on FileSystemException {
      // Tried again next start.
    }
  }

  /// A book made in the app rather than picked: an article read from the
  /// web, or words shared to TomeVoice, as [bytes] named [name] (".html",
  /// ".txt"), kept as its source like a picked file. [id] makes it the same
  /// book whenever it comes again (an article's is its address); a new one
  /// goes on [category], never on a secret shelf. [details] are what the
  /// file cannot say: a page's byline, site and address.
  Future<LibraryEntry> importMade({
    required String id,
    required String name,
    required Uint8List bytes,
    String? category,
    BookMetadata? details,
  }) async {
    _refuseWhileHeld();
    await ensure();
    _forgetLayout(id);
    final made = await _runMade((
      dir: bookDir(id),
      id: id,
      name: name,
      bytes: bytes,
      details: details,
      token: RootIsolateToken.instance,
    ));
    late LibraryEntry merged;
    await _change((existing) {
      final previous = existing.where((e) => e.id == id).firstOrNull;
      final shelf = _categories.any((c) => c.id == category && !c.secret) ? category : _defaultCategory;
      merged = previous == null
          ? made.copyWith(category: shelf)
          : made
              .copyWith(
                cursor: previous.cursor,
                progress: previous.progress,
                openedAt: previous.openedAt,
                movedAt: previous.movedAt,
                where: previous.where,
                category: previous.category,
              )
              .withCover(previous.coverMode, previous.customCover)
              .organisedAs(previous);
      return [
        merged,
        for (final e in existing)
          if (e.id != id) e,
      ];
    });
    return _inIndex(merged);
  }

  /// [entry], an audiobook whose files audiobook.dart has put in its
  /// folder, into the library; the same one brought in again keeps its
  /// place, its shelf and what the reader gave it, as a book's file
  /// imported again does.
  Future<LibraryEntry> addAudiobook(LibraryEntry entry) async {
    _refuseWhileHeld();
    await ensure();
    late LibraryEntry merged;
    await _change((existing) {
      final previous = existing.where((e) => e.id == entry.id).firstOrNull;
      merged = previous == null
          ? entry.copyWith(category: _defaultCategory)
          : entry
              .copyWith(
                cursor: previous.cursor,
                progress: previous.progress,
                openedAt: previous.openedAt,
                movedAt: previous.movedAt,
                where: previous.where,
                category: previous.category,
              )
              .withCover(previous.coverMode, previous.customCover)
              .organisedAs(previous);
      return [
        merged,
        for (final e in existing)
          if (e.id != entry.id) e,
      ];
    });
    return _inIndex(merged);
  }

  /// The reading layout for [id], built on a background isolate, with notes
  /// read aloud when the reader asked for that (Settings > Listening); a
  /// change there is taken up by the next layout loaded.
  ///
  /// For a web novel, every chapter has its section (so positions are
  /// chapter numbers), and the downloaded ones have their text; with
  /// [around], only those in a window round that chapter do (see
  /// [webWindow]): opening chapter 2,000 of a long novel reads a few dozen
  /// files, not every one on the phone. With [chapters], only those do (a
  /// window with the chapters after it joined on, read aloud).
  ///
  /// A book the reader renamed has that name in its layout's book too, so
  /// the reader, the card and an audio file made of it go by it.
  Future<ReadingLayout> loadLayout(String id, {int? around, Set<int>? chapters}) async {
    // Being laid out ahead (see [layOutAhead]): that, not a second making.
    final ahead = _ahead;
    if (ahead != null && ahead.id == id && around == null && chapters == null) await ahead.done.future;
    final layout = await _layoutOf(id, around: around, chapters: chapters);
    final entry = (await list()).where((e) => e.id == id).firstOrNull;
    return entry == null ? layout : namedLayout(layout, entry);
  }

  /// [layout], one [loadLayout] gave for [entry]'s book (perhaps before the
  /// book was renamed, or its name undone), going by the name [entry] has
  /// now: its book's own title when it is not renamed. A page that keeps a
  /// layout while the book is renamed (its page, under the dialog) passes
  /// it on with this, so the reader, the card and an audio file made of it
  /// go by the name, not the one it had when the page opened.
  ReadingLayout namedLayout(ReadingLayout layout, LibraryEntry entry) {
    // Always from the book's own layout: a named one named again (or its
    // name undone) would carry the old name's layout along.
    final own = _ownLayout[layout] ?? layout;
    if (!entry.isRenamed) return own;
    // The same named layout for the same layout, as a book opened again
    // gets the same layout (the background reading knows it by that).
    final kept = _named[own];
    final named = kept != null && kept.book.metadata.title == entry.title ? kept : own.retitled(entry.title);
    if (identical(named, own)) return own;
    _named[own] = named;
    _ownLayout[named] = own;
    final made = _madeAt[own];
    if (made != null) _madeAt[named] = made;
    return named;
  }

  /// Each layout as its book's renamed title has it (see [namedLayout]).
  final _named = Expando<ReadingLayout>('named');

  /// Each named layout's own: the layout it was named from.
  final _ownLayout = Expando<ReadingLayout>('own layout');

  Future<ReadingLayout> _layoutOf(String id, {int? around, Set<int>? chapters}) async {
    final notes = ListeningPrefs.loaded?.notesAloud ?? false;
    final entries = await list();
    final entry = entries.where((e) => e.id == id).firstOrNull;
    // An audiobook has no text to set out (audiobook.dart).
    if (entry != null && entry.isAudiobook) return audiobookLayout(entry);
    if (entry != null && entry.isWeb) {
      final dir = bookDir(id);
      final layout = await _runLoadWeb(dir, id, around, chapters, notes);
      // The chapters' script settles the language the source only named;
      // the library's card says the same.
      final language = layout.book.metadata.language;
      // Quiet, as the rest a book's opening learns: the book opens all the
      // same, a restore under way or not (the background reading, the AI).
      if (language != null && entry.language != language) {
        await _change(
          (now) => [
            for (final e in now)
              if (e.id == id) e.copyWith(language: language) else e,
          ],
          quiet: true,
        );
      }
      _madeAt[layout] = _remade[id] ?? 0;
      return layout;
    }
    final rule = entry == null ? null : (entry.source == SourceKind.text ? entry.textChapters : const TextChapters.auto());
    // A PDF read by an older PDF reader is read again from its file, once:
    // its text from the platform, the book built anew, the place carried.
    Map<String, Object?>? pdf;
    final source = entry?.sourcePath;
    final pdfAgain = entry != null &&
        entry.source == SourceKind.pdf &&
        !entry.scan &&
        entry.pdfParser < pdfParserVersion &&
        source != null &&
        File(source).existsSync();
    // Opened again (or asked for by the AI helpers): the layout made last
    // time, if nothing it was made from has changed.
    if (entry != null && rule != null && !pdfAgain) {
      final kept = await _keptLayout(id, notes, rule);
      if (kept != null) {
        _madeAt[kept] = _remade[id] ?? 0;
        if (kept.book.narration != null) BookNarrationReader.files[id] = entry.sourcePath;
        return kept;
      }
    }
    final epoch = _layoutEpoch;
    if (pdfAgain) {
      try {
        // A scan read by OCR is made again from the text OCR gave it, kept
        // with the book: its pages are never read again.
        pdf = entry.ocr != null ? readOcrText(bookDir(id)) : await _svc.extractPdf(source);
      } on Object {
        // Kept as it was; tried again next time.
      }
    }
    final job = (
      booksDir: _booksDir.path,
      id: id,
      sourcePath: entry?.sourcePath,
      pdf: pdf,
      token: RootIsolateToken.instance,
      notes: notes,
      chapters: rule,
      columns: entry?.pdfColumns ?? PdfColumns.auto,
    );
    final (:layout, :remade) = await _runLoad(job);
    // Made again as it opened: a layout loaded before is the old making's.
    if (remade) _remade[id] = (_remade[id] ?? 0) + 1;
    _madeAt[layout] = _remade[id] ?? 0;
    if (entry != null && rule != null) await _keepLayout(id, notes, rule, layout, epoch);
    // A book with its own narration plays its audio from its EPUB.
    if (layout.book.narration != null && entry != null) BookNarrationReader.files[id] = entry.sourcePath;
    // A book read again carried its place across in cursor.json (see
    // _carryCursor); the index's copy of the place follows it, for what reads
    // the place from there (Undo after Start over, the shelf).
    final place = await cursorFor(id);
    final carried = entry != null && !_samePlace(place, entry.cursor);
    if (pdf != null || carried) {
      await _change(
        (now) => [
          for (final e in now)
            if (e.id == id)
              e.copyWith(
                pdfParser: pdf != null ? pdfParserVersion : null,
                // Its words may be others now, and its chapters.
                wordCount: pdf != null ? layout.book.wordCount : null,
                cursor: carried ? place : null,
                where: carried && e.where != null && !layout.isEmpty
                    ? layout.chapterTitle(layout.chapterOfUnit(layout.unitForCursor(place, saved: true)))
                    : null,
              )
            else
              e,
        ],
        quiet: true,
      );
    }
    // Books imported before covers were stored get theirs on first open.
    final cover = coverFileOf(bookDir(id), layout.book);
    if (entry != null && entry.cover != cover && cover != null) {
      await _change(
        (now) => [
          for (final e in now)
            if (e.id == id) e.copyWith(cover: cover) else e,
        ],
        quiet: true,
      );
    }
    if (entry != null) await _noteDetails(entry, layout);
    return layout;
  }

  /// TXT book [id] cut into chapters by [rule] from now on (its page's
  /// Chapters). Its text is cut again at once, as a book is parsed anew when
  /// it opens (see _loadLayout): its place is carried across by its words,
  /// and its bookmarks and quotes are moved to where their words are now.
  /// The book's layout after.
  Future<ReadingLayout> setTextChapters(String id, TextChapters rule) async {
    final before = await loadLayout(id);
    final entry = (await list()).where((e) => e.id == id).firstOrNull;
    if (entry == null || entry.source != SourceKind.text || entry.textChapters == rule) return before;
    Future<void> keep(TextChapters r) => _change((now) => [
          for (final e in now)
            if (e.id == id) e.copyWith(textChapters: r) else e,
        ]);
    await keep(rule);
    final ReadingLayout after;
    try {
      after = await loadLayout(id);
    } on Object {
      // Not split: the book keeps the chapters it has.
      await keep(entry.textChapters);
      rethrow;
    }
    await attached;
    await MarkStore.instance.refile(id, before, after);
    // The place, carried across, is named by its chapter now.
    if (!after.isEmpty) {
      final u = after.unitForCursor(await cursorFor(id), saved: true);
      final where = after.chapterTitle(after.chapterOfUnit(u));
      await _change((now) => [
            for (final e in now)
              if (e.id == id && e.where != null) e.copyWith(where: where) else e,
          ]);
    }
    return after;
  }

  /// PDF book [id]'s pages read in [columns] from now on (its page's
  /// Columns). Its text is read again from its file at once, as a PDF read
  /// by an older PDF reader is when it opens (see loadLayout): its place is
  /// carried across by its words, and its bookmarks and quotes are moved to
  /// where their words are now. The book's layout after. Throws when the
  /// file could not be read again; the book is then as it was.
  Future<ReadingLayout> setPdfColumns(String id, PdfColumns columns) async {
    final before = await loadLayout(id);
    final entry = (await list()).where((e) => e.id == id).firstOrNull;
    if (entry == null || entry.source != SourceKind.pdf || entry.scan || entry.pdfColumns == columns) return before;
    if (!await File(entry.sourcePath).exists()) {
      throw const ParseException('The PDF of this book is no longer on the phone.');
    }
    // The parser's version set back: the next opening reads the file again
    // (see loadLayout), in the columns kept here.
    Future<void> keep(PdfColumns c, int parser) => _change((now) => [
          for (final e in now)
            if (e.id == id) e.copyWith(pdfColumns: c, pdfParser: parser) else e,
        ]);
    await keep(columns, 0);
    ReadingLayout after;
    try {
      after = await loadLayout(id);
      // Not read again after all (the platform could not open the file):
      // the book has its old text, so it keeps its old columns.
      final now = (await list()).where((e) => e.id == id).firstOrNull;
      if (now == null || now.pdfParser < pdfParserVersion) {
        throw const ParseException('The PDF could not be read again.');
      }
    } on Object {
      await keep(entry.pdfColumns, entry.pdfParser);
      rethrow;
    }
    await attached;
    await MarkStore.instance.refile(id, before, after);
    // The place, carried across, is named by its chapter now.
    if (!after.isEmpty) {
      final u = after.unitForCursor(await cursorFor(id), saved: true);
      final where = after.chapterTitle(after.chapterOfUnit(u));
      await _change((now) => [
            for (final e in now)
              if (e.id == id && e.where != null) e.copyWith(where: where) else e,
          ]);
    }
    return after;
  }

  /// PDF book [id] read by its own words again, where OCR had read over them
  /// (LibraryEntry.ocrOver): what OCR read goes, and the PDF is read from its
  /// file as it was at its import, its place, bookmarks and quotes carried
  /// across. The book's layout after. Throws when the file could not be read;
  /// the book is then as OCR left it.
  Future<ReadingLayout> useOwnWords(String id) async {
    final before = await loadLayout(id);
    final entry = (await list()).where((e) => e.id == id).firstOrNull;
    if (entry == null || !entry.ocrOver) return before;
    if (!await File(entry.sourcePath).exists()) {
      throw const ParseException('The PDF of this book is no longer on the phone.');
    }
    Future<void> keep(LibraryEntry Function(LibraryEntry e) change) => _change((now) => [
          for (final e in now)
            if (e.id == id) change(e) else e,
        ]);
    final ReadingLayout after;
    try {
      await keep((e) => e.copyWith(pdfParser: 0, clearOcr: true));
      after = await loadLayout(id);
      final now = (await list()).where((e) => e.id == id).firstOrNull;
      if (now == null || now.pdfParser < pdfParserVersion) {
        throw const ParseException('The PDF could not be read again.');
      }
    } on Object {
      // Made again from what OCR read, at its next opening.
      await keep((e) => e.copyWith(pdfParser: 0, ocr: entry.ocr, ocrLeft: entry.ocrLeft, ocrOver: true));
      rethrow;
    }
    // What OCR read goes last: an import of the same file takes it for the
    // book's text.
    try {
      await File('${bookDir(id)}/ocr.json').delete();
    } on FileSystemException {
      // Gone already.
    }
    if (!isAttached) await attached;
    await MarkStore.instance.refile(id, before, after);
    if (!after.isEmpty) {
      final u = after.unitForCursor(await cursorFor(id), saved: true);
      final where = after.chapterTitle(after.chapterOfUnit(u));
      await keep((e) => e.where == null ? e : e.copyWith(where: where));
    }
    return after;
  }

  /// TXT book [id]'s text as its chapters are cut from it, to show what a
  /// chapter rule would make of it before it is set (see
  /// previewTextChapters).
  Future<String> textOf(String id) async {
    final entry = (await list()).where((e) => e.id == id).firstOrNull;
    final source = entry?.sourcePath;
    if (source == null || !File(source).existsSync()) {
      throw const ParseException('This book\'s file is missing. Import it again.');
    }
    final token = RootIsolateToken.instance;
    return Isolate.run(() => _textOf(source, token));
  }

  /// What a book imported before they were kept gets on its first opening:
  /// the series its own metadata names, and a print of its text, made off
  /// the UI thread, to know it again in another file (duplicates.dart).
  Future<void> _noteDetails(LibraryEntry entry, ReadingLayout layout) async {
    final meta = layout.book.metadata;
    final series = entry.series == null && (meta.series?.trim().isNotEmpty ?? false) ? meta.series!.trim() : null;
    String? print;
    if (entry.textPrint == null && !layout.isEmpty) {
      try {
        // Empty for a text too short to have one: not made again each time.
        print = await _runPrint([for (final u in layout.units) u.text]) ?? '';
      } on Object {
        // Without one, a copy is known by its title and author.
      }
    }
    if (series == null && print == null) return;
    await _change(
      (now) => [
        for (final e in now)
          if (e.id == entry.id && (series != null || print != null))
            e.copyWith(
              series: e.series == null ? series : null,
              seriesIndex: e.series == null && series != null ? meta.seriesIndex : null,
              textPrint: e.textPrint ?? print,
            )
          else
            e,
      ],
      // Nothing shown changes at once: the shelf catches up when it shows.
      // As a place, it is let go quietly while a restore holds the store.
      place: true,
    );
  }

  /// How a book's cover is chosen: [CoverMode.auto] (the book's own, or one
  /// made from the title), a picture of the user's, or a plain title cover.
  Future<LibraryEntry?> setCover(String id, CoverMode mode, {PickedFile? picture}) async {
    String? custom;
    if (picture != null) {
      final dir = Directory('${bookDir(id)}/img')..createSync(recursive: true);
      // A new name every time: the image cache keys on the path, so reusing
      // one would keep showing the previous picture.
      for (final old in dir.listSync().whereType<File>()) {
        if (old.uri.pathSegments.last.startsWith('custom_cover_')) old.deleteSync();
      }
      final dest = '${dir.path}/custom_cover_${DateTime.now().millisecondsSinceEpoch}${_ext(picture.name)}';
      await File(picture.path).copy(dest);
      try {
        await File(picture.path).delete();
      } on FileSystemException {
        // The picker's copy; harmless if it stays.
      }
      custom = dest;
    }
    LibraryEntry? updated;
    await _change((entries) => [
          for (final e in entries)
            if (e.id == id)
              updated = e.withCover(mode, custom ?? e.customCover)
            else
              e,
        ]);
    return updated;
  }

  /// Folder holding a book's source, parsed text and pictures.
  /// A book's folder. An id is 16 hex digits, or web- and 16 more; anything
  /// else (a "..", a slash) could reach outside the books, so it is refused.
  String bookDir(String id) {
    if (!isBookId(id)) throw ArgumentError.value(id, 'id', 'not a book id');
    return '${_booksDir.path}/$id';
  }

  static final _bookId = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  /// Whether [id] has the shape of a book id (and so is safe as a folder name).
  static bool isBookId(String id) => _bookId.hasMatch(id);

  /// Whether book [id] has been read aloud: then its place is the voice's,
  /// and a scroll or a page turned by hand only looks around (only "Read
  /// from here" moves it). A book only ever read by eye keeps its place
  /// where the eyes are.
  bool listenedTo(String id) => _listened.contains(id) || File('${bookDir(id)}/listened').existsSync();
  final _listened = <String>{};

  /// Book [id] was read aloud (see [listenedTo]).
  Future<void> markListened(String id) async {
    if (_held || !_listened.add(id)) return;
    try {
      final dir = Directory(bookDir(id));
      if (_madeDirs.add(id)) await dir.create(recursive: true);
      await File('${dir.path}/listened').writeAsString('');
    } on Object {
      // Known for this run all the same.
    }
  }

  Future<ReadingCursor> cursorFor(String id) async {
    final file = File('${bookDir(id)}/cursor.json');
    try {
      if (await file.exists()) {
        final raw = jsonDecode(await file.readAsString());
        if (raw is Map) {
          return ReadingCursor.fromJson(
            Map<String, Object?>.from(raw['cursor'] as Map? ?? const {}),
          );
        }
      }
    } on FormatException {
      // Fall through to the index copy.
    }
    final entries = await list();
    for (final e in entries) {
      if (e.id == id) return e.cursor;
    }
    return ReadingCursor.zero;
  }

  /// Save where the reader is in book [id]: at once in the book's own
  /// cursor.json, which is what a book opens at ([cursorFor]), and in the
  /// copy of the index here, which every page reads.
  ///
  /// library.json, every book's entry, is written at once only for the
  /// first place saved in a while; those saved within [placeWindow] of it
  /// wait, and are written together at its end (and at once when the book
  /// is left, its reading paused or the app put away: [settlePlaces]). The
  /// place is saved about once a sentence while a book is read aloud, and
  /// each save wrote the whole index again on the UI thread. A run stopped
  /// before the index took a place loses nothing: the next one finds it in
  /// cursor.json (see [_recoverPlaces]).
  ///
  /// A place taken in from another phone (sync) comes with the time it was
  /// saved there, [at], and keeps it: stamped with the time it came, it beat
  /// a later place on that phone, which then went back to it. It moves the
  /// book up History only as far as that time, and only if it is later than
  /// the book was last opened here.
  ///
  /// [layout] is the one the place was found in: one of the book as it was
  /// before it was made again (by OCR, or parsed anew) counts sentences the
  /// old way, and its place is not saved over the one carried into the new
  /// making. The reader open on it saves again once it has the new one.
  Future<void> saveCursor(
    String id,
    ReadingCursor cursor,
    double progress, {
    String? where,
    DateTime? at,
    ReadingLayout? layout,
    ReadingCursor? from,
  }) async {
    // Not even its cursor.json, nor its folder, while a restore is under way:
    // the books are being swapped beneath.
    if (_held) return;
    final made = layout == null ? null : _madeAt[layout];
    if (made != null && made != (_remade[id] ?? 0)) return;
    await index();
    final was = _known?.entries.where((e) => e.id == id).firstOrNull;
    // [from]: the place the caller last knew saved, not moved from since. The
    // place here is no longer that: another phone's further place came in
    // (sync) while the book was open. Saved, the place it was opened at went
    // back over it.
    if (from != null && was != null && !_samePlace(was.cursor, from)) return;
    final dir = Directory(bookDir(id));
    // Made once a run, not once a sentence.
    if (_madeDirs.add(id)) await dir.create(recursive: true);
    if (_held) return;
    final now = at ?? DateTime.now();
    // Opened and left where it was: when it last moved stays (sync compares
    // by it). Stamped with every opening, a phone that only opened a book
    // sent its old place on as the newest, over a further one made elsewhere.
    final kept = was != null && _samePlace(was.cursor, cursor) ? (was.movedAt ?? was.openedAt) : null;
    final place = _Place(cursor, progress, where, now,
        taken: at != null, moved: kept != null && kept.isBefore(now) ? kept : null);
    await writeSafely(File('${dir.path}/cursor.json'), jsonEncode(place.toJson()));
    if (_held || !_keepPlace(id, place)) return;
    placeChanges.value++;
    if (_window == null) {
      _openWindow();
      await _writePlaces();
    }
  }

  // ---------------------------------------------------------------- places

  /// How long after a place is written into library.json the places saved
  /// next wait, at most, to be written together (see [saveCursor]). Read
  /// aloud, a place is saved about once a sentence: at 5 s the whole index
  /// (hundreds of KB) was written 720 times an hour, for nothing a crash
  /// needs (each place is in its cursor.json at once). What reads the index
  /// away from the app (the widgets, the resume card) is at most this late,
  /// and up to date as soon as the reading pauses or the app is put away.
  @visibleForTesting
  Duration placeWindow = const Duration(seconds: 30);

  /// Places saved and not yet written into library.json, by book. They are
  /// in [_known] already, and in each book's cursor.json.
  final _unwritten = <String, _Place>{};

  /// Open for [placeWindow] after a place is written.
  Timer? _window;

  /// The zone the store was made in: the window's end runs there (its timer
  /// is the root zone's, so a widget test's fake clock does not hold it).
  final _zone = Zone.current;

  void _openWindow() {
    _window?.cancel();
    _window = Zone.root.createTimer(placeWindow, () => _zone.run(_windowEnded));
  }

  void _windowEnded() {
    _window = null;
    if (_unwritten.isEmpty) return;
    // The library's folder gone (storage taken away): nothing to write into.
    if (!root.existsSync()) return _unwritten.clear();
    _openWindow();
    unawaited(_writePlaces().catchError((Object _) {
      // Kept for the next write; each is in its cursor.json meanwhile.
    }));
  }

  Future<void> _writePlaces() async {
    if (_unwritten.isEmpty) return;
    // Quiet while a restore holds the store (a place, see [_change]): the
    // timer and the app put away write them, and each is in its cursor.json.
    await _change((entries) => entries, place: true);
  }

  /// Write the places waiting here now, and let the next one saved be
  /// written at once: the book was left, its reading paused, or the app put
  /// away. (A reader saves its place as it closes, a moment after.)
  Future<void> settlePlaces() async {
    _window?.cancel();
    _window = null;
    await _writePlaces();
  }

  void _dropUnwritten() {
    _window?.cancel();
    _window = null;
    _unwritten.clear();
    _madeDirs.clear();
    _layoutEpoch++;
    _layouts.clear();
    _novels.clear();
  }

  /// Books whose folder a place has been saved into in this run.
  final _madeDirs = <String>{};

  /// How many times each book has been made again in this run (by OCR, or
  /// parsed anew as it opened), and the count each layout [loadLayout] gave
  /// was made at (see [saveCursor]).
  final _remade = <String, int>{};
  final _madeAt = Expando<int>('made');

  /// The last books laid out (not web novels, whose layouts follow their
  /// downloads and window), newest first: opening a book again, and the AI
  /// helpers asking where the reader is, need not parse the whole book
  /// again. Each is kept with what it was made from: parsed.json's time and
  /// size, the notes-aloud choice, the chapter rule and the times the book
  /// was made again ([_remade]); any of them changed, it is made afresh.
  final _layouts = <_KeptLayout>[];
  static const _layoutsKept = 2;

  /// Book [id]'s kept layout is no longer its own.
  void _dropLayout(String id) => _layouts.removeWhere((kept) => kept.id == id);

  /// The book being laid out ahead, by [layOutAhead].
  ({String id, Completer<void> done})? _ahead;

  /// Book [id] laid out now and kept, as opening it keeps it ([_layouts]),
  /// so that opening it soon after (Continue, the dock's Play, a widget, a
  /// headset) has its layout at once. One book at a time; opened meanwhile,
  /// the opening waits for this rather than making it a second time. A web
  /// novel's layout is not kept (it follows its downloads): asked for one,
  /// nothing is done.
  Future<void> layOutAhead(String id) async {
    if (_ahead != null) return;
    final entry = (await list()).where((e) => e.id == id).firstOrNull;
    if (entry == null || entry.isWeb || entry.isAudiobook || _ahead != null) return;
    final run = (id: id, done: Completer<void>());
    _ahead = run;
    try {
      await _layoutOf(id);
    } on Object {
      // Made when the book is opened, and said then.
    } finally {
      if (identical(_ahead, run)) _ahead = null;
      run.done.complete();
    }
  }

  /// Whether book [id]'s layout is kept from an earlier making (by its
  /// opening or [layOutAhead]), whatever has changed since: for tests.
  @visibleForTesting
  bool keepsLayoutOf(String id) => _layouts.any((kept) => kept.id == id);

  /// Counts [_forgetLayout]s: a layout that was being made while one came
  /// is not kept.
  var _layoutEpoch = 0;

  /// Book [id] was imported, made again, replaced or removed: its kept
  /// layout goes, and one being made meanwhile is not kept.
  void _forgetLayout(String id) {
    _layoutEpoch++;
    _dropLayout(id);
  }

  Future<ReadingLayout?> _keptLayout(String id, bool notes, TextChapters chapters) async {
    final k = _layouts.where((kept) => kept.id == id).firstOrNull;
    if (k == null) return null;
    final FileStat stat;
    try {
      stat = await File('${bookDir(id)}/parsed.json').stat();
    } on Object {
      _dropLayout(id);
      return null;
    }
    if (k.notes != notes ||
        k.chapters != chapters ||
        k.remade != (_remade[id] ?? 0) ||
        k.at != stat.modified ||
        k.size != stat.size ||
        stat.type == FileSystemEntityType.notFound) {
      _dropLayout(id);
      return null;
    }
    // Newest first.
    _layouts
      ..remove(k)
      ..insert(0, k);
    return k.layout;
  }

  Future<void> _keepLayout(String id, bool notes, TextChapters chapters, ReadingLayout layout, int epoch) async {
    _dropLayout(id);
    try {
      final stat = await File('${bookDir(id)}/parsed.json').stat();
      if (stat.type == FileSystemEntityType.notFound || epoch != _layoutEpoch) return;
      _dropLayout(id);
      _layouts.insert(
        0,
        _KeptLayout(
          id: id,
          notes: notes,
          chapters: chapters,
          remade: _remade[id] ?? 0,
          at: stat.modified,
          size: stat.size,
          layout: layout,
        ),
      );
      while (_layouts.length > _layoutsKept) {
        _layouts.removeLast();
      }
    } on Object {
      // Not kept: made again next time.
    }
  }

  /// [place] for book [id] in the copy here, to be written; false if the
  /// book is not in the library (removed meanwhile).
  bool _keepPlace(String id, _Place place) {
    final known = _known;
    final i = known?.entries.indexWhere((e) => e.id == id) ?? -1;
    if (known == null || i < 0) return false;
    _unwritten[id] = place;
    final moved = place.onto(known.entries[i]);
    final entries = [...known.entries]..removeAt(i);
    // Newest first, as the index is kept: before the first book touched
    // before it (nearly always the front).
    var at = 0;
    while (at < entries.length && !entries[at].lastTouched.isBefore(moved.lastTouched)) {
      at++;
    }
    entries.insert(at, moved);
    _known = LibraryIndex(entries: entries, categories: _categories, defaultCategory: _defaultCategory);
    return true;
  }

  /// The places waiting here, laid over [entries] (just read from the file
  /// another copy of the app wrote) where the file's is not later.
  void _keepUnwritten(List<LibraryEntry> entries) {
    if (_unwritten.isEmpty) return;
    final kept = <String>{};
    for (var i = 0; i < entries.length; i++) {
      final p = _unwritten[entries[i].id];
      if (p == null) continue;
      // Saved at the same moment (a clock that counts in milliseconds or
      // coarser), the one here is the later: it was saved after what this
      // copy last wrote.
      final theirs = entries[i].openedAt;
      if (theirs != null && p.at.isBefore(theirs)) continue;
      entries[i] = p.onto(entries[i]);
      kept.add(entries[i].id);
    }
    // A book the other copy removed, or read on further, needs nothing.
    _unwritten.removeWhere((id, _) => !kept.contains(id));
  }

  /// Places saved into cursor.json after library.json was last written,
  /// which a run stopped in between never wrote there: taken into the index
  /// read just now, to be written with the next. A small library's are
  /// looked for at once, a large one's on a background isolate.
  void _recoverPlaces() {
    final (since, size) = _seen ?? (DateTime(0), -1);
    final known = _known;
    if (size < 0 || known == null || known.entries.isEmpty) return;
    final ids = [for (final e in known.entries) e.id];
    if (ids.length <= 64) {
      _takeRecovered(_newerPlaces(_booksDir.path, since, ids));
    } else {
      recovering = _runNewerPlaces(_booksDir.path, since, ids).then(_takeRecovered, onError: (Object _) {});
    }
  }

  /// The large library's look for places to recover, while it runs.
  @visibleForTesting
  Future<void>? recovering;

  void _takeRecovered(Map<String, Map<String, Object?>> found) {
    final known = _known;
    if (found.isEmpty || known == null || _held) return;
    final entries = [...known.entries];
    var taken = 0;
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      final place = _Place.fromFile(found[e.id], e);
      if (place == null) continue;
      _unwritten[e.id] = place;
      entries[i] = place.onto(e);
      taken++;
    }
    if (taken == 0) return;
    entries.sort((a, b) => b.lastTouched.compareTo(a.lastTouched));
    _known = LibraryIndex(entries: entries, categories: _categories, defaultCategory: _defaultCategory);
    // Written a moment on, or with the next place saved if that is sooner.
    Zone.root.createTimer(placeWindow, () => _zone.run(() => unawaited(_writePlaces().catchError((Object _) {}))));
    scheduleMicrotask(() => changes.value++);
  }

  /// Take book [id] out of the library, with its folder. Its quotes and
  /// bookmarks stay (they keep a copy of their words), except a secret
  /// shelf's: those go first, with the book. Kept, they showed in Saved and
  /// in exports with the shelf shut, as the book was no longer on it to hide
  /// them, and travelled in every backup.
  ///
  /// With [keepMemory] (never for a secret book, which takes everything with
  /// it), its book memory is kept aside first, and comes back if the same
  /// book is added again (see [keptMemories]); [memoryChapters] is how far
  /// it was built, to say so. Its building must have stopped
  /// (MemoryService.letGo).
  Future<void> remove(String id, {bool keepMemory = false, int memoryChapters = 0}) async {
    // Refused before its folder and marks go, not after.
    _refuseWhileHeld();
    // The marks, the journal and the memories are attached a moment after
    // the shelf shows (see [attached]).
    await attached;
    await index(all: true);
    if (keepMemory && !isSecret(id)) {
      final e = _known!.entries.where((e) => e.id == id).firstOrNull;
      if (e != null) await _keepMemory(e, chapters: memoryChapters);
    }
    if (isSecret(id)) {
      await MarkStore.instance.removeBook(id);
      await JournalStore.instance.removeBook(id);
    } else {
      // Known to have left from an open shelf: what was saved from it shows
      // on with a secret shelf shut (see marksShown).
      await MarkStore.instance.leaveBook(id);
    }
    // A chapter still coming down for it finds no novel, and writes nothing.
    await withNovelLock(id, () async {
      final dir = Directory(bookDir(id));
      if (await dir.exists()) await dir.delete(recursive: true);
      _downloads.remove(id);
    });
    _madeDirs.remove(id);
    _forgetLayout(id);
    _novelWritten(id);
    await _change((entries) => [for (final e in entries) if (e.id != id) e]);
  }

  /// Book [old]'s file replaced by another ([fresh], imported already):
  /// [fresh] takes [old]'s place on the shelf at [cursor], with what the
  /// reader gave it (its shelf, tags and series, cover, when it was added
  /// and opened), and [old] goes. Its marks, settings and rules are moved
  /// by the caller first (book_replace.dart).
  Future<LibraryEntry> replaceBook(LibraryEntry old, LibraryEntry fresh, ReadingCursor cursor) async {
    _refuseWhileHeld();
    // A cover the reader chose lives in the old book's folder.
    var custom = old.customCover;
    if (custom != null && custom.startsWith('${bookDir(old.id)}/')) {
      final to = '${bookDir(fresh.id)}/${custom.substring(bookDir(old.id).length + 1)}';
      try {
        await File(custom).copy(to);
        custom = to;
      } on FileSystemException {
        custom = null;
      }
    }
    late LibraryEntry merged;
    await _change((entries) {
      merged = fresh
          .copyWith(
            cursor: cursor,
            progress: old.progress,
            openedAt: old.openedAt,
            movedAt: old.movedAt,
            where: old.where,
            category: old.category,
          )
          .withCover(custom == null ? CoverMode.auto : old.coverMode, custom)
          .organisedAs(old);
      return [
        for (final e in entries)
          if (e.id == old.id)
            merged
          else if (e.id != fresh.id)
            e,
      ];
    });
    await saveCursor(fresh.id, cursor, old.progress, where: old.where);
    final dir = Directory(bookDir(old.id));
    _forgetLayout(old.id);
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } on FileSystemException {
      // Left behind; nothing reads it.
    }
    return _inIndex(merged);
  }

  static Future<String> _head(File f) async {
    try {
      final raf = await f.open();
      try {
        final bytes = await raf.read(5);
        return String.fromCharCodes(bytes);
      } finally {
        await raf.close();
      }
    } on FileSystemException {
      return '';
    }
  }
}

// ------------------------------------------------------------------ isolate

// Top-level so the closure handed to Isolate.run captures only the job record.
// A closure created inside a method can share a context with other captured
// variables (callbacks holding widget state), which cannot be sent.
Future<_Imported> _runImport(_ImportJob job) => Isolate.run(() => _import(job));

Future<_Imported> _runComicImport(_ComicJob job) => Isolate.run(() => _comicImport(job));

/// Top-level for the same reason: a closure made inside importFile carried
/// its whole scope (the screen's callbacks among it), which no isolate takes.
Future<ComicContainer?> _comicContainerOff(String path, String? name, String? mime) =>
    Isolate.run(() => comicContainerOfFile(path, name: name, mime: mime));

Future<({ReadingLayout layout, bool remade})> _runLoad(_LoadJob job) => Isolate.run(() => _loadLayout(job));

Future<ReadingLayout> _runLoadWeb(String dir, String id, int? around, Set<int>? chapters, bool notes) =>
    Isolate.run(() => _loadWebSync(dir, id, around: around, chapters: chapters, notes: notes));

/// The roles read aloud beyond the usual: footnotes (endnotes are marked the
/// same) when the reader asked for notes; captions stay on the page only.
Set<BlockRole> _spoken(bool notes) => notes ? const {BlockRole.footnote} : const {};

Future<void> _runSaveChapter(String path, int index, String title, String html, String? language) =>
    Isolate.run(() {
      final section = webChapterSection(index: index, title: title, html: html, language: language);
      File(path).parent.createSync(recursive: true);
      _writeWholeSync(File(path), jsonEncode(section.toJson()));
    });

Future<void> _runRefile(String dir, Map<int, int> moves, List<String> names) => Isolate.run(() {
      _moveChaptersSync(dir, moves);
      _adoptOrphansSync(dir, names);
    });

Future<Map<int, int>> _runSettle(String dir, List<String> names) => Isolate.run(() => _settleSync(dir, names));

Future<WebNovelInfo> _runDecodeNovel(String text) => Isolate.run(() => decodeWebNovel(text));

Future<Object?> _runDecodeJson(String text) => Isolate.run(() => jsonDecode(text));

// Top-level, as the others: the closure captures only what it is given.
Future<PassageFind> _runFindInWeb(String dir, String id, List<int> chapters, String query, bool wholeWords, int limit) =>
    Isolate.run(() => _findInWebSync(dir, id, chapters, query, wholeWords, limit));

/// How many chapter files [_findInWebSync] lays out at a time.
const _findBatch = 40;

/// [query] in web novel [id]'s downloaded [chapters], laid out
/// [_findBatch] at a time, so only the matches are ever kept, not every
/// chapter at once (3,000 of them is millions of words).
PassageFind _findInWebSync(String dir, String id, List<int> chapters, String query, bool wholeWords, int limit) {
  final info = decodeWebNovel(File('$dir/novel.json').readAsStringSync());
  final found = <FoundPassage>[];
  for (var b = 0; b < chapters.length && found.length < limit; b += _findBatch) {
    final batch = chapters.sublist(b, math.min(b + _findBatch, chapters.length)).toSet();
    final layout = _loadWebSync(dir, id, chapters: batch, known: info);
    final texts = [for (final u in layout.units) u.text];
    for (final h in searchTexts(texts, query, wholeWords: wholeWords, limit: limit - found.length)) {
      final unit = layout.units[h.unit];
      final chapter = unit.sectionIndex;
      found.add(FoundPassage(
        chapter: chapter,
        title: chapter < info.chapters.length ? info.chapters[chapter].name : 'Chapter ${chapter + 1}',
        at: cursorOf(unit),
        text: unit.text,
        start: h.start,
        end: h.end,
      ));
    }
  }
  return (found: found, searched: chapters.length, all: info.chapters.length);
}

/// A novel.json's text, decoded.
WebNovelInfo decodeWebNovel(String text) =>
    WebNovelInfo.fromJson(Map<String, Object?>.from(jsonDecode(text) as Map));

Future<bool> _runPutBack(String from, String to, List<(String, String)> moves) =>
    Isolate.run(() => _putBackSync(from, to, moves));

/// Put back what [moves] moved from folder [from] to [to] (each a path
/// within the one, and where it went in the other), the last first. One
/// that never moved is passed over. A chapter whose place in [from] holds
/// one again (downloaded since) is kept aside there (ch/orphaned), never
/// deleted; a picture whose place is taken is there already. True when
/// nothing of [from]'s is left in [to].
bool _putBackSync(String from, String to, List<(String, String)> moves) {
  var whole = true;
  for (final (src, dst) in moves.reversed) {
    try {
      final at = '$to/$dst', back = '$from/$src';
      final kind = FileSystemEntity.typeSync(at, followLinks: false);
      if (kind == FileSystemEntityType.notFound) continue;
      if (FileSystemEntity.typeSync(back, followLinks: false) == FileSystemEntityType.notFound) {
        Directory(back).parent.createSync(recursive: true);
        if (kind == FileSystemEntityType.directory) {
          Directory(at).renameSync(back);
        } else {
          File(at).renameSync(back);
        }
      } else if (kind == FileSystemEntityType.directory) {
        for (final f in Directory(at).listSync().whereType<File>()) {
          final there = File('$back/${f.uri.pathSegments.last}');
          if (!there.existsSync()) f.renameSync(there.path);
        }
      } else if (src.startsWith('ch/')) {
        final name = src.split('/').last;
        _setAsideSync(File(at), '$from/ch', int.tryParse(name.split(RegExp(r'[-.]')).first) ?? 0);
      }
    } on FileSystemException {
      whole = false;
    }
  }
  return whole;
}

/// Where each chapter of [before] is in [after], for those that moved (-1:
/// found nowhere). A chapter is found by its address; failing that (a site
/// that moved to another domain, a plugin that writes its addresses another
/// way), by its title: the same one, nearest where its neighbours went, or
/// a like one close by (a typo the site fixed). No place is given twice.
Map<int, int> _refileMoves(List<ChapterItem> before, List<ChapterItem> after) {
  final placeOf = <int, int>{};
  final taken = <int>{};
  int? nearest(List<int>? places, int to) {
    int? best;
    for (final j in places ?? const <int>[]) {
      if (taken.contains(j)) continue;
      if (best == null || (j - to).abs() < (best - to).abs()) best = j;
    }
    return best;
  }

  void place(int i, int j) {
    placeOf[i] = j;
    taken.add(j);
  }

  final byPath = <String, List<int>>{};
  final byName = <String, List<int>>{};
  for (var j = 0; j < after.length; j++) {
    (byPath[after[j].path] ??= []).add(j);
    (byName[after[j].name] ??= []).add(j);
  }
  for (var i = 0; i < before.length; i++) {
    if (nearest(byPath[before[i].path], i) case final j?) place(i, j);
  }
  if (placeOf.length == before.length) return _changed(placeOf, before.length);
  // Where chapter i would be now, going by the nearest one before it that
  // was found: a list that gained a prologue moves everything on by one.
  int expected(int i) {
    for (var k = i - 1; k >= 0; k--) {
      if (placeOf[k] case final j?) return j + (i - k);
    }
    return i;
  }

  for (var i = 0; i < before.length; i++) {
    if (placeOf.containsKey(i)) continue;
    if (nearest(byName[before[i].name], expected(i)) case final j?) place(i, j);
  }
  final names = [for (final c in after) c.name];
  for (var i = 0; i < before.length; i++) {
    if (placeOf.containsKey(i)) continue;
    if (_likeTitle(before[i].name, names, expected(i), skip: taken) case final j?) place(i, j);
  }
  return _changed(placeOf, before.length);
}

/// [placeOf] as moves: each chapter of [count] whose place changed, to its
/// new one (-1, found nowhere).
Map<int, int> _changed(Map<int, int> placeOf, int count) => {
      for (var i = 0; i < count; i++)
        if (placeOf[i] != i) i: placeOf[i] ?? -1,
    };

/// Where old chapter [c] is now; one no longer listed hands on to the next
/// one that is.
int _follow(Map<int, int> moves, int c) {
  for (var k = c; k < c + 50; k++) {
    final to = moves[k] ?? k;
    if (to >= 0) return to;
  }
  return c;
}

/// Put each download under [dir]/ch back under its own chapter of [names]
/// (the list as it is now), by the title it was saved with: the same title
/// (the nearest, should one be listed twice), else the nearby title most
/// like it (a site that fixed a typo, "Siniste" for "Sinister", or gave a
/// title its missing number). Where two downloads want one place the surer
/// match keeps it, and the other is set aside (ch/orphaned), never deleted;
/// a download that matches nothing stays where it is. Returns the moves
/// made, old place to new (-1: set aside).
Map<int, int> _settleSync(String dir, List<String> names) {
  final ch = Directory('$dir/ch');
  if (!ch.existsSync()) return const {};
  final placesOf = <String, List<int>>{};
  for (var j = 0; j < names.length; j++) {
    (placesOf[names[j]] ??= []).add(j);
  }
  // Every download by place; one left half moved by an earlier run counts
  // as at its place, unless that place has its file.
  final files = <int, File>{};
  for (final f in ch.listSync().whereType<File>()) {
    final name = f.uri.pathSegments.last;
    final n = int.tryParse(name.split('.').first);
    if (n == null) continue;
    if (name.endsWith('.json')) {
      files[n] = f;
    } else if (name.endsWith('.json.moving')) {
      files.putIfAbsent(n, () => f);
    }
  }
  // Where each wants to be, and how sure that is: 2 the same title, 1 a
  // like one, 0 nothing better than where it is.
  final want = <int, (int, int)>{};
  for (final MapEntry(key: n, value: f) in files.entries) {
    final title = _savedTitle(f);
    final places = title == null ? null : placesOf[title];
    final like = title == null || places != null ? null : _likeTitle(title, names, n);
    if (places != null) {
      want[n] = (places.reduce((a, b) => (a - n).abs() <= (b - n).abs() ? a : b), 2);
    } else if (like != null) {
      want[n] = (like, 1);
    } else {
      want[n] = (n, 0);
    }
  }
  final holder = <int, int>{};
  for (final MapEntry(key: n, value: (to, sure)) in want.entries) {
    final other = holder[to];
    if (other == null) {
      holder[to] = n;
      continue;
    }
    final (_, otherSure) = want[other]!;
    if (sure > otherSure || (sure == otherSure && (n - to).abs() < (other - to).abs())) holder[to] = n;
  }
  final placeOf = {for (final MapEntry(key: to, value: n) in holder.entries) n: to};
  final moves = <int, int>{
    for (final n in files.keys)
      if (placeOf[n] != n || files[n]!.path.endsWith('.moving')) n: placeOf[n] ?? -1,
  };
  final parked = <int, File>{};
  for (final MapEntry(key: n, value: to) in moves.entries) {
    final f = files[n]!;
    if (to < 0) {
      _setAsideSync(f, ch.path, n);
    } else {
      parked[n] = f.path.endsWith('.moving') ? f : f.renameSync('${ch.path}/$n.json.moving');
    }
  }
  for (final MapEntry(key: n, value: f) in parked.entries) {
    f.renameSync('${ch.path}/${moves[n]}.json');
  }
  moves.removeWhere((n, to) => n == to);
  _adoptOrphansSync(dir, names);
  return moves;
}

/// Keep [f], a download of old chapter [n] that has no place in the list
/// now, under ch/orphaned: out of the reader's way, never deleted, and put
/// back if its chapter is listed again (see [_adoptOrphansSync]).
void _setAsideSync(File f, String ch, int n) {
  final dir = Directory('$ch/orphaned')..createSync(recursive: true);
  var name = '$n.json';
  for (var k = 1; File('${dir.path}/$name').existsSync(); k++) {
    name = '$n-$k.json';
  }
  f.renameSync('${dir.path}/$name');
}

/// Downloads set aside earlier (ch/orphaned) whose chapter is listed in
/// [names] again, by the very title they were saved with, and has no
/// download of its own: put back there (the place nearest where they were,
/// should the title be listed twice).
void _adoptOrphansSync(String dir, List<String> names) {
  final orphans = Directory('$dir/ch/orphaned');
  if (!orphans.existsSync()) return;
  final placesOf = <String, List<int>>{};
  for (var j = 0; j < names.length; j++) {
    (placesOf[names[j]] ??= []).add(j);
  }
  for (final f in orphans.listSync().whereType<File>()) {
    final name = f.uri.pathSegments.last;
    if (!name.endsWith('.json')) continue;
    final title = _savedTitle(f);
    final places = title == null ? null : placesOf[title];
    if (places == null) continue;
    final was = int.tryParse(name.split(RegExp(r'[-.]')).first) ?? 0;
    final free = [for (final j in places) if (!File('$dir/ch/$j.json').existsSync()) j];
    if (free.isEmpty) continue;
    final to = free.reduce((a, b) => (a - was).abs() <= (b - was).abs() ? a : b);
    f.renameSync('$dir/ch/$to.json');
  }
  if (orphans.listSync().isEmpty) orphans.deleteSync();
}

/// The place near [n] whose title in [names] is most like [title]: most of
/// their words (and numbers) the same, "Chapter" aside. Places in [skip]
/// are not offered.
int? _likeTitle(String title, List<String> names, int n, {Set<int> skip = const {}}) {
  Set<String> words(String t) =>
      t.toLowerCase().split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty && w != 'chapter').toSet();
  final mine = words(title);
  if (mine.isEmpty) return null;
  int? best;
  var bestScore = 0.5;
  for (var j = math.max(0, n - 8); j < math.min(names.length, n + 9); j++) {
    if (skip.contains(j)) continue;
    final theirs = words(names[j]);
    final score = mine.intersection(theirs).length / mine.union(theirs).length;
    if (score > bestScore || (score == bestScore && best != null && (j - n).abs() < (best - n).abs())) {
      best = j;
      bestScore = score;
    }
  }
  return best;
}

/// The title a downloaded chapter was saved with (near the start of its
/// file, so only that much is read).
String? _savedTitle(File f) {
  try {
    final raf = f.openSync();
    final String head;
    try {
      head = utf8.decode(raf.readSync(2048), allowMalformed: true);
    } finally {
      raf.closeSync();
    }
    final m = RegExp(r'"title":("(?:[^"\\]|\\.)*")').firstMatch(head);
    if (m != null) return jsonDecode(m.group(1)!) as String;
    return (jsonDecode(f.readAsStringSync()) as Map)['title'] as String?;
  } on Object {
    return null;
  }
}

/// Move downloads by [moves]: all out of the way first, then each to its
/// place, so a chain of moves never lands on a file still to go. One with
/// no place now (-1), or whose place already holds a download, is set
/// aside (ch/orphaned), never deleted.
void _moveChaptersSync(String dir, Map<int, int> moves) {
  final ch = '$dir/ch';
  if (moves.isEmpty || !Directory(ch).existsSync()) return;
  for (final from in moves.keys) {
    final f = File('$ch/$from.json');
    if (f.existsSync()) f.renameSync('$ch/$from.json.moving');
  }
  for (final MapEntry(key: from, value: to) in moves.entries) {
    final f = File('$ch/$from.json.moving');
    if (!f.existsSync()) continue;
    if (to < 0 || File('$ch/$to.json').existsSync()) {
      _setAsideSync(f, ch, from);
    } else {
      f.renameSync('$ch/$to.json');
    }
  }
}

/// What a chapter list just fetched does to the one stored.
enum ListChange {
  /// Nothing new.
  same,

  /// Stored in its place: new chapters, or entries renamed or moved.
  taken,

  /// Kept out: the stored list and its downloads stay as they are.
  refused,
}

/// [judgeChapterList]'s answer.
class ListVerdict {
  const ListVerdict(this.change, {this.why, this.offered = false});

  final ListChange change;

  /// Why a list was refused, said to the reader.
  final String? why;

  /// A refused list was kept aside for the reader to choose instead (its
  /// chapters all moved to new addresses).
  final bool offered;

  bool get taken => change == ListChange.taken;
  bool get refused => change == ListChange.refused;
}

/// Whether [fresh], a chapter list just fetched, may replace [stored].
///
/// Refused: an empty list; one whose pages were not all read ([complete]
/// false); one cut short (a site that failed part way would take the later
/// chapters' places with it); and one in which most chapters on the phone
/// are no longer listed. That is a site that moved to another domain or a
/// plugin that now writes its addresses another way, more often than a
/// novel rewritten: the reader is asked (it is offered, see
/// LibraryStore.useOfferedChapters) rather than the downloads re-filed by
/// guesswork.
ListVerdict judgeChapterList(List<ChapterItem> stored, List<ChapterItem> fresh, {bool complete = true}) {
  if (fresh.isEmpty) return const ListVerdict(ListChange.refused, why: 'The site listed no chapters.');
  if (!complete) {
    return ListVerdict(ListChange.refused,
        why: "The site's chapter list came back incomplete (${fresh.length} chapters), so the list on the phone was kept.");
  }
  if (stored.isEmpty) return const ListVerdict(ListChange.taken);
  if (fresh.length < stored.length - math.max(3, stored.length ~/ 50)) {
    return ListVerdict(ListChange.refused,
        why: 'The site listed ${fresh.length} chapters, fewer than the ${stored.length} on the phone, so those were kept.');
  }
  final listed = {for (final c in fresh) c.path};
  final missing = stored.where((c) => !listed.contains(c.path)).length;
  if (missing * 2 > stored.length) {
    return ListVerdict(ListChange.refused,
        offered: true,
        why: 'The site now lists its chapters under new addresses '
            '($missing of the ${stored.length} on the phone no longer match), so the list on the phone was kept.');
  }
  if (fresh.length == stored.length) {
    var same = true;
    for (var i = 0; i < fresh.length && same; i++) {
      same = fresh[i].path == stored[i].path && fresh[i].name == stored[i].name;
    }
    if (same) return const ListVerdict(ListChange.same);
  }
  return const ListVerdict(ListChange.taken);
}

/// Whether [fresh], a chapter list just fetched, should replace [stored]
/// (see [judgeChapterList]).
bool replacesChapterList(List<ChapterItem> stored, List<ChapterItem> fresh, {bool complete = true}) =>
    judgeChapterList(stored, fresh, complete: complete).taken;

typedef _ImportJob = ({
  String booksDir,
  String sourcePath,
  String name,
  String? mime,
  Map<String, Object?>? pdf,
  RootIsolateToken? token,

  /// For a PDF drawn from a book in another format: the book's id and that
  /// format (see LibraryStore._importFile).
  ({String id, String format})? drawnFrom,
});

/// [pdf]: a PDF's text as the platform has just read it again, when the
/// book was read by an older PDF reader (see [LibraryStore.loadLayout]).
/// [chapters]: how a TXT book is to be cut into chapters; null for as it
/// was kept (a book not in the index as it is shown).
typedef _LoadJob = ({
  String booksDir,
  String id,
  String? sourcePath,
  Map<String, Object?>? pdf,
  RootIsolateToken? token,
  bool notes,
  TextChapters? chapters,
  PdfColumns columns,
});

/// [bytes] as a book, on a background isolate. Text in an East Asian legacy
/// encoding (GBK, Big5, Shift_JIS, EUC-KR...) is decoded by Android's own
/// charsets through [token]; without one (tests) such a book is refused, as
/// it was misread before.
///
/// [chapters]: how a TXT book is cut into chapters (see [TextChapters]).
Future<Book> _ingest(Uint8List bytes,
    {String? filename,
    String? mime,
    String? id,
    RootIsolateToken? token,
    TextChapters chapters = const TextChapters.auto()}) async {
  if (token == null) return ingestBytes(bytes, filename: filename, mime: mime, id: id, textChapters: chapters);
  BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  return ingestBytesAsync(bytes,
      filename: filename, mime: mime, id: id, textChapters: chapters, decodeLegacy: _decodeLegacy);
}

/// Text in an East Asian legacy encoding, decoded by Android's charsets
/// (see [_ingest]).
Future<String> _decodeLegacy(Uint8List b, String charset) async {
  final text = await const MethodChannel('tomevoice/tts').invokeMethod<String>(
    'decodeCharset',
    {'bytes': b, 'charset': charset},
  );
  if (text == null) throw LegacyEncodingException(charset);
  return text;
}

/// A TXT book's text as its chapters are cut from it (see [plainTextOf]),
/// read from its file [path] on a background isolate.
Future<String> _textOf(String path, RootIsolateToken? token) async {
  final bytes = File(path).readAsBytesSync();
  if (token == null) return plainTextOf(bytes);
  BackgroundIsolateBinaryMessenger.ensureInitialized(token);
  return plainTextOfAsync(bytes, decodeLegacy: _decodeLegacy);
}

/// A book made from a file, and anything the reader should hear about it.
typedef _Imported = ({LibraryEntry entry, String? note});

/// A PDF from the text, bookmarks and line layout the platform read from it,
/// its lines side by side read in [columns].
Book _pdfBook(String id, Map<String, Object?> pdf, String? filename, {PdfColumns columns = PdfColumns.auto}) {
  final text = pdf['text'] as String? ?? '';
  return ingestPdfText(
    id: id,
    pages: text.split(String.fromCharCode(0x0C)),
    // Every bookmark level, where lines sit (for footnotes and columns),
    // their raised runs (notes' marks, not said) and their wide gaps (a
    // narrow gutter between columns).
    outline: pdfOutlineFromPlatform(pdf['outline']),
    layout: pdfLayoutFromPlatform(pdf['layout']),
    raised: pdfRaisedFromPlatform(pdf['raised']),
    gaps: pdfGapsFromPlatform(pdf['gaps']),
    title: pdf['title'] as String?,
    author: pdf['author'] as String?,
    filename: filename,
    columns: columns,
  );
}

/// A comic to import: [sourcePath] is the file picked (its id is its
/// bytes'), [pagesPath] the CBZ or CBT its pages are read from (the same
/// file, or the CBZ a CBR was made into).
typedef _ComicJob = ({String booksDir, String sourcePath, String pagesPath, String name, bool owned});

/// A comic made into a book: its pages listed from its archive (kept as the
/// book's file), its first page its cover, each page's size and its
/// ComicInfo kept beside it (comic.json). Nothing is read whole.
/// [_comicImport] of the comic at [path] into [booksDir], as an import of
/// the picker's copy would: for tests.
@visibleForTesting
LibraryEntry importComicForTest(String booksDir, String path, {bool owned = false}) =>
    _comicImport((booksDir: booksDir, sourcePath: path, pagesPath: path, name: path.split('/').last, owned: owned))
        .entry;

_Imported _comicImport(_ComicJob job) {
  final id = bookIdOfFile(job.sourcePath);
  final dir = Directory('${job.booksDir}/$id');
  // A comic imported again keeps its folder whatever happens; a new one
  // that fails leaves none (a hidden half-made book, holding a file the
  // size of the comic, forever).
  final existed = dir.existsSync();
  dir.createSync(recursive: true);
  File? partial;
  try {
    return _comicImportInto(job, id, dir, (f) => partial = f);
  } catch (_) {
    try {
      if (!existed) {
        dir.deleteSync(recursive: true);
      } else if (partial?.existsSync() ?? false) {
        partial!.deleteSync();
      }
    } on FileSystemException {
      // Swept with the rest at a later start.
    }
    rethrow;
  }
}

_Imported _comicImportInto(_ComicJob job, String id, Directory dir, void Function(File? partial) making) {
  final src = ComicFile(job.pagesPath);
  final ComicIndex index;
  final ComicPages pages;
  try {
    index = indexComic(src);
    pages = describeComic(src, index, job.pagesPath);
  } finally {
    src.close();
  }
  final ext = index.container == ComicContainer.tar ? '.cbt' : '.cbz';
  final dest = File('${dir.path}/source$ext');
  // Into the folder under another name first, then over the old one: a
  // move fails whole or not at all, and a copy cut short is never the book.
  final part = File('${dest.path}.part');
  making(part);
  if (job.owned) {
    try {
      File(job.pagesPath).renameSync(part.path);
    } on FileSystemException {
      // Another volume: copied, and the copy here let go.
      File(job.pagesPath).copySync(part.path);
      try {
        File(job.pagesPath).deleteSync();
      } on FileSystemException {
        // Dropped with the import's own folder.
      }
    }
  } else {
    File(job.pagesPath).copySync(part.path);
  }
  part.renameSync(dest.path);
  making(null);
  for (final old in dir.listSync().whereType<File>()) {
    if (old.path != dest.path && old.uri.pathSegments.last.startsWith('source.')) old.deleteSync();
  }
  final coverName = comicCoverName(index.pages.first);
  final book = withResolvedLanguage(comicPagesBook(
    id: id,
    pages: index.pages.length,
    info: pages.info,
    filename: job.name,
    cover: coverName,
  ));
  _writeParsed(dir.path, book);
  writeComicFile(dir.path, ComicPages(path: dest.path, pages: pages.pages, sizes: pages.sizes, info: pages.info));
  // The first page, as the cover the shelf shows.
  final kept = ComicFile(dest.path);
  try {
    final img = Directory('${dir.path}/img')..createSync(recursive: true);
    File('${img.path}/${imageFileName(coverName)}').writeAsBytesSync(readComicEntry(kept, index.pages.first));
  } on Object {
    // A first page that does not read: no cover, the plain one stands in.
  } finally {
    kept.close();
  }
  final cover = File(coverFileOf(dir.path, book) ?? '').existsSync() ? coverFileOf(dir.path, book) : null;
  return (
    entry: LibraryEntry(
      id: id,
      title: book.metadata.title,
      authors: book.metadata.authors,
      source: SourceKind.comic,
      wordCount: 0,
      sourcePath: dest.path,
      addedAt: DateTime.now(),
      language: book.metadata.language,
      cover: cover,
      series: _seriesOf(book)?.name,
      seriesIndex: _seriesOf(book)?.index,
    ),
    note: null,
  );
}

/// What to say about a PDF whose pages are mostly pictures (a scan with a
/// few typed pages): it imports, but only those pages read aloud.
String? _scanNote(Map<String, Object?> pdf) {
  final text = pdf['text'] as String? ?? '';
  final c = pdfTextCoverage(text.split(String.fromCharCode(0x0C)), layout: pdfLayoutFromPlatform(pdf['layout']));
  if (!c.mostlyPictures) return null;
  return 'Most pages of this PDF are pictures: only ${c.pagesWithText} of ${c.pages} have text to read aloud.';
}

Future<_Imported> _import(_ImportJob job) async {
  final bytes = File(job.sourcePath).readAsBytesSync();
  final id = job.drawnFrom?.id ?? bookIdOf(bytes);
  Book book;
  final pdf = job.pdf;
  // A scan read by OCR before: the text OCR gave it stands, and its pages
  // are not read again (they have no text of their own).
  final ocr = pdf == null ? null : readOcrText('${job.booksDir}/$id');
  // The same TXT file imported again: cut into chapters as its reader had
  // it, so that the place it keeps (LibraryEntry.organisedAs) is in them.
  final chapters = pdf == null ? _chaptersOf('${job.booksDir}/$id') : const TextChapters.auto();
  // A scan nobody has read with OCR: its pages, to look at now; OCR when
  // it is to be listened to (see scanPagesBook).
  var scan = false;
  if (ocr != null) {
    book = _pdfBook(id, ocr, job.name);
  } else if (pdf != null) {
    try {
      book = _pdfBook(id, pdf, job.name);
    } on UnsupportedDocumentException {
      scan = true;
      book = scanPagesBook(
        id: id,
        pages: math.max(pdf['pages'] as int? ?? 0, 1),
        outline: pdfOutlineFromPlatform(pdf['outline']),
        title: pdf['title'] as String?,
        author: pdf['author'] as String?,
        filename: job.name,
      );
    }
  } else {
    book = await _ingest(bytes, filename: job.name, mime: job.mime, id: id, token: job.token, chapters: chapters);
  }

  final dir = Directory('${job.booksDir}/$id')..createSync(recursive: true);
  final dest = File('${dir.path}/source${_ext(job.name)}');
  dest.writeAsBytesSync(bytes, flush: true);
  _writeParsed(dir.path, book, chapters: chapters);
  _writeImages(dir.path, bytes, book);
  // What OCR starts from when it is asked for (see LibraryStore.ocrOfferFor).
  if (scan) _writeWholeSync(File('${dir.path}/pdf.json'), jsonEncode(pdf));

  final entry = LibraryEntry(
    id: id,
    title: book.metadata.title,
    authors: book.metadata.authors,
    source: book.source,
    wordCount: book.wordCount,
    sourcePath: dest.path,
    addedAt: DateTime.now(),
    language: book.metadata.language,
    cover: coverFileOf(dir.path, book),
    pdfParser: pdf != null ? pdfParserVersion : 0,
    ocr: ocr?['ocr'] as String?,
    ocrLeft: ocrPagesLeft(ocr).length,
    ocrOver: ocr?['over'] == true,
    scan: scan,
    series: _seriesOf(book)?.name,
    seriesIndex: _seriesOf(book)?.index,
    textPrint: _printOf(book),
    drawnFrom: job.drawnFrom?.format,
  );
  return (
    entry: entry,
    note: scan
        ? 'Its pages are pictures (a scan): it opens as its pages. To listen to it, read it with OCR first.'
        : pdf != null && ocr == null
            ? _scanNote(pdf)
            : null,
  );
}

/// The series [book] says it is in, else the one its title names (the
/// library's other titles are asked once it is in: see _withSeries).
({String name, double? index})? _seriesOf(Book book) {
  final m = book.metadata;
  final named = m.series?.trim() ?? '';
  if (named.isNotEmpty) return (name: named, index: m.seriesIndex);
  return seriesFromTitle(m.title);
}

/// Whether [e]'s series is its title's to say, and so may be found again as
/// the library changes: it has none, or the very one its title names alone
/// (seriesFromTitle), as an import gives it, and a build that asked each
/// title alone kept it. A series the book or the reader named otherwise,
/// or one the reader took away, stays; a web novel's or an article's title
/// says nothing of the kind.
bool _fromTitle(LibraryEntry e) {
  if (e.isWeb || e.source == SourceKind.html) return false;
  final s = e.series;
  if (s == null) return true;
  final alone = s.isEmpty ? null : seriesFromTitle(e.title);
  return alone != null && alone.name == s && alone.index == e.seriesIndex;
}

/// A print of [book]'s words, to know it again in another file (see
/// text_print.dart).
String? _printOf(Book book) => textPrint([
      for (final s in book.sections)
        for (final b in s.blocks)
          if (!b.isImage) b.text,
    ]);

Future<String?> _runPrint(List<String> texts) => Isolate.run(() => textPrint(texts));

/// What OCR read of a book's pages, as it is kept in the book's folder
/// [dir] (ocr.json, in the platform's PDF form: see ocrPdfText); null for a
/// book not read by OCR.
Map<String, Object?>? readOcrText(String dir) {
  final f = File('$dir/ocr.json');
  try {
    if (!f.existsSync()) return null;
    final raw = jsonDecode(f.readAsStringSync());
    return raw is Map ? Map<String, Object?>.from(raw) : null;
  } on Object {
    return null;
  }
}

typedef _OcrImportJob = ({String booksDir, String jobDir});

/// How many pages of [pdf] have no words of their own.
Future<int> _pagesWithoutText(Map<String, Object?> pdf) => Isolate.run(() => ocrPagesToRead(pdf).length);

Future<LibraryEntry> _runOcrImport(_OcrImportJob job) => Isolate.run(() => _ocrImport(job));

/// The book made from an OCR job's folder (see [LibraryStore.addOcrBook]):
/// job.json says what was read and in which languages, pdf.json is the
/// platform's text of the PDF, pages/<n>.txt what OCR read of page n.
LibraryEntry _ocrImport(_OcrImportJob job) {
  final info = Map<String, Object?>.from(jsonDecode(File('${job.jobDir}/job.json').readAsStringSync()) as Map);
  final pdf = Map<String, Object?>.from(jsonDecode(File('${job.jobDir}/pdf.json').readAsStringSync()) as Map);
  final name = info['name'] as String? ?? 'scan.pdf';
  final languages = info['languages'] as String? ?? '';
  final source = File(info['source'] as String? ?? '');
  if (!source.existsSync()) throw ParseException('“$name” is no longer on the phone.');
  final read = <int, String>{};
  for (final p in info['pages'] as List? ?? const []) {
    final page = File('${job.jobDir}/pages/$p.txt');
    if (p is int && page.existsSync()) read[p] = page.readAsStringSync();
  }
  final text = ocrPdfText(
    pdf,
    read,
    languages: languages,
    left: [for (final p in info['left'] as List? ?? const []) if (p is int) p],
  );
  final id = info['id'] as String? ?? bookIdOf(source.readAsBytesSync());
  final Book book;
  try {
    book = _pdfBook(id, text, name);
  } on Exception catch (e) {
    // Refused as a scan again: what OCR read was too little to be a book.
    if (e is! UnsupportedDocumentException && e is! ParseException) rethrow;
    // With no page read, OCR was never the reason: the refusal says why.
    if (read.isEmpty) throw ParseException(e is ParseException ? e.message : (e as UnsupportedDocumentException).message);
    final said = ocrLanguagesOf(languages).map((l) => l.name).join(' and ');
    throw ParseException('OCR found nothing to read in “$name”${said.isEmpty ? '' : ' in $said'}. '
        'If its pages are in another language, import it again and pick that one.');
  }

  final dir = Directory('${job.booksDir}/$id')..createSync(recursive: true);
  final dest = File('${dir.path}/source.pdf');
  if (source.absolute.path != dest.absolute.path) {
    try {
      source.renameSync(dest.path);
    } on FileSystemException {
      source.copySync(dest.path);
    }
  }
  // The book as it was, when a few of its pages had text: the place the
  // reader had reached there is found again in the whole book.
  Book? before;
  try {
    final raw = jsonDecode(File('${dir.path}/parsed.json').readAsStringSync());
    if (raw is Map && raw['book'] is Map) before = Book.fromJson(Map<String, Object?>.from(raw['book'] as Map));
  } on Object {
    // A new book.
  }
  _writeWholeSync(File('${dir.path}/ocr.json'), jsonEncode(text));
  _writeParsed(dir.path, book);
  // A scan's PDF text from its import (ocrOfferFor): OCR has read it now.
  try {
    File('${dir.path}/pdf.json').deleteSync();
  } on FileSystemException {
    // Never kept.
  }
  final where = before == null ? null : _carryCursor(dir.path, before, ReadingLayout.build(book, displayOnly: true));
  return LibraryEntry(
    id: id,
    title: book.metadata.title,
    authors: book.metadata.authors,
    source: book.source,
    wordCount: book.wordCount,
    sourcePath: dest.path,
    addedAt: DateTime.now(),
    language: book.metadata.language,
    cover: coverFileOf(dir.path, book),
    pdfParser: pdfParserVersion,
    ocr: text['ocr'] as String?,
    ocrLeft: ocrPagesLeft(text).length,
    ocrOver: text['over'] == true,
    where: where,
    series: _seriesOf(book)?.name,
    seriesIndex: _seriesOf(book)?.index,
    textPrint: _printOf(book),
  );
}

typedef _MadeJob = ({
  String dir,
  String id,
  String name,
  Uint8List bytes,
  BookMetadata? details,
  RootIsolateToken? token,
});

Future<LibraryEntry> _runMade(_MadeJob job) => Isolate.run(() => _made(job));

/// A book made in the app (see [LibraryStore.importMade]), parsed and kept.
Future<LibraryEntry> _made(_MadeJob job) async {
  var book = await _ingest(job.bytes, filename: job.name, id: job.id, token: job.token);
  if (job.details case final d?) book = _withDetails(book, d);
  final dir = Directory(job.dir)..createSync(recursive: true);
  final dest = File('${dir.path}/source${_ext(job.name)}');
  dest.writeAsBytesSync(job.bytes, flush: true);
  _writeParsed(dir.path, book);
  _writeImages(dir.path, job.bytes, book);
  return LibraryEntry(
    id: job.id,
    title: book.metadata.title,
    authors: book.metadata.authors,
    source: book.source,
    wordCount: book.wordCount,
    sourcePath: dest.path,
    addedAt: DateTime.now(),
    language: book.metadata.language,
  );
}

/// [book] with [d] laid over what its parser found: an article's title,
/// byline, site and address, which its file does not hold where the
/// parser looks (a page's head is not read).
Book _withDetails(Book book, BookMetadata d) {
  final m = book.metadata;
  return book.copyWith(
    metadata: BookMetadata(
      title: d.title.isEmpty ? m.title : d.title,
      authors: d.authors.isEmpty ? m.authors : d.authors,
      language: d.language ?? m.language,
      publicationDate: d.publicationDate ?? m.publicationDate,
      publisher: d.publisher ?? m.publisher,
      identifier: d.identifier ?? m.identifier,
      cover: m.cover,
      description: d.description ?? m.description,
    ),
  );
}

/// [book] kept in [dir], with the chapter rule it was cut by, when its
/// reader set one ([chapters]): a book kept by another rule is cut again
/// as it opens (see _loadLayout).
void _writeParsed(String dir, Book book, {TextChapters chapters = const TextChapters.auto()}) {
  _writeWholeSync(
    File('$dir/parsed.json'),
    jsonEncode({
      'v': _parsedVersion,
      'n': _narrationVersion,
      if (!chapters.isAuto) 'chapters': chapters.toJson(),
      'book': book.toJson(),
    }),
  );
}

/// The chapter rule the book kept in [dir] was cut by: TomeVoice's own when
/// none was set, or nothing can be read there.
TextChapters _chaptersOf(String dir) {
  try {
    final raw = jsonDecode(File('$dir/parsed.json').readAsStringSync());
    if (raw is Map) return TextChapters.fromJson(raw['chapters']);
  } on Object {
    // A new book, or one to be read again from its file.
  }
  return const TextChapters.auto();
}

/// Whether [raw], an EPUB stored before its narration was looked for, has
/// one in its file [source] (its package says so), and so is to be parsed
/// again. One without is marked as looked at in [dir], and not looked at
/// again.
bool _narrationUnread(Map<Object?, Object?> raw, String? source, String dir) {
  final looked = raw['n'];
  if (looked is num && looked >= _narrationVersion) return false;
  final book = raw['book'];
  if (book is! Map || book['source'] != SourceKind.epub.name) return false;
  if (source != null && epubHasNarration(source)) return true;
  _lookedForNarration(raw, dir);
  return false;
}

/// [raw], the book stored in [dir], marked as looked at for its narration.
void _lookedForNarration(Map<Object?, Object?> raw, String dir) {
  try {
    _writeWholeSync(File('$dir/parsed.json'), jsonEncode({...raw, 'n': _narrationVersion}));
  } on Object {
    // Looked at again next time.
  }
}

/// Write [text] beside [file] and rename it over: a crash leaves the old
/// file or the new one, never half of one. (For background isolates, where
/// writeSafely's queue does not reach.)
void _writeWholeSync(File file, String text) {
  final tmp = File('${file.path}.${Isolate.current.hashCode}.tmp');
  tmp.writeAsStringSync(text, flush: true);
  tmp.renameSync(file.path);
}

/// Store the pictures an EPUB uses under `<book>/img/`, so the reader shows
/// them without opening the archive again.
void _writeImages(String dir, Uint8List source, Book book) {
  if (book.source != SourceKind.epub) return;
  final wanted = imagesOf(book);
  if (wanted.isEmpty) return;
  final out = Directory('$dir/img')..createSync(recursive: true);
  for (final e in epubResources(source, wanted).entries) {
    File('${out.path}/${imageFileName(e.key)}').writeAsBytesSync(e.value);
  }
}

/// Where a picture from the source file is stored, by its path in the source.
String imageFileName(String path) =>
    path.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

String? coverFileOf(String dir, Book book) {
  final cover = book.metadata.cover;
  return cover == null ? null : '$dir/img/${imageFileName(cover)}';
}

/// The chapters of a web novel read into a layout opened at chapter [at]:
/// the downloaded ones among the [before] before it, and from it on those
/// downloaded one after another, at most [after] (the reader carries on
/// past the window's end through its onReachedEnd, which fetches what is
/// missing and opens a new window there). [have] says which are on the
/// phone; [count] is how many the novel lists.
Set<int> webWindow(int at, int count, bool Function(int chapter) have, {int before = 10, int after = 30}) {
  final window = <int>{};
  for (var i = at - 1, found = 0; i >= 0 && found < before && i >= at - 60; i--) {
    if (have(i)) {
      window.add(i);
      found++;
    }
  }
  for (var i = at; i < count && i < at + after; i++) {
    if (!have(i)) break;
    window.add(i);
  }
  return window;
}

/// A web novel as one book: every chapter in order, the fetched ones with
/// their text, the rest empty (and so skipped by the reader). With [around],
/// only the chapters of [webWindow] round it have their text; with
/// [chapters], only those. [notes]: the reader asked for notes read aloud.
/// A web novel's layout with only [chapters] read from the phone (the
/// rest stand as titles), off the UI thread's isolate: for the word index
/// and the memory's Builder, a batch at a time.
ReadingLayout loadWebChaptersSync(String dir, String id, Set<int> chapters) =>
    _loadWebSync(dir, id, chapters: chapters);

ReadingLayout _loadWebSync(
  String dir,
  String id, {
  int? around,
  Set<int>? chapters,
  bool notes = false,
  WebNovelInfo? known,
}) {
  final info = known ?? decodeWebNovel(File('$dir/novel.json').readAsStringSync());
  final sections = <Section>[];
  // Lines the reader chose not to hear, from rules.json at the library root.
  final skip = ReadingRules.skipTextsSync(Directory(dir).parent.parent.path, info.plugin.id);
  final window = chapters ??
      (around == null
          ? null
          : webWindow(around.clamp(0, math.max(0, info.chapters.length - 1)), info.chapters.length,
              (i) => File('$dir/ch/$i.json').existsSync()));
  for (var i = 0; i < info.chapters.length; i++) {
    final title = info.chapters[i].name;
    final f = File('$dir/ch/$i.json');
    Section? s;
    if ((window == null || window.contains(i)) && f.existsSync()) {
      try {
        s = cleanWebChapter(
          Section.fromJson(Map<String, Object?>.from(jsonDecode(f.readAsStringSync()) as Map)),
          skip: skip,
        );
      } on Object {
        s = null;
      }
      // Moved here from another place (the list shifted): its place now.
      if (s != null && s.index != i) s = Section(id: 'ch$i', index: i, title: s.title, blocks: s.blocks);
    }
    sections.add(s ?? pendingWebChapter(index: i, title: title));
  }
  final cover = File('$dir/img').existsSync()
      ? Directory('$dir/img').listSync().whereType<File>().where((f) => f.path.contains('cover')).firstOrNull?.path
      : null;
  // Notes shown on the page, not read aloud (see ReadingLayout.build),
  // unless the reader asked for them.
  return ReadingLayout.build(displayOnly: true, spoken: _spoken(notes), webNovelBook(
    id: id,
    title: info.novel.name,
    authors: [if (info.novel.author != null) info.novel.author!],
    language: languageCodeOf(info.plugin.lang),
    cover: cover,
    description: info.novel.summary,
    sections: sections,
  ));
}

/// The book's layout, and whether the book was made again for it (parsed
/// anew, its place carried across).
Future<({ReadingLayout layout, bool remade})> _loadLayout(_LoadJob job) async {
  final dir = '${job.booksDir}/${job.id}';
  final parsed = File('$dir/parsed.json');
  Book? book;
  // The book as it was stored, when it is about to be re-parsed: the saved
  // place has to be carried across (see _carryCursor).
  Book? before;
  Object? raw;
  if (parsed.existsSync()) {
    try {
      raw = jsonDecode(parsed.readAsStringSync());
    } on FormatException {
      // Cut short (an older build wrote it in place): parsed again below
      // from the book's own file.
    }
  }
  // The chapter rule the book was kept with, and the one it is to have.
  final kept = raw is Map ? TextChapters.fromJson(raw['chapters']) : const TextChapters.auto();
  final chapters = job.chapters ?? kept;
  if (raw != null) {
    if (raw is Map &&
        raw['v'] == _parsedVersion &&
        raw['book'] is Map &&
        !_narrationUnread(raw, job.sourcePath, dir) &&
        kept == chapters) {
      book = Book.fromJson(Map<String, Object?>.from(raw['book'] as Map));
    } else if (raw is Map) {
      // Written by an older build. Parse the source again so the book gets
      // today's sentence splitting, language detection and pictures; PDFs
      // need the platform for that, so they keep what they have. A TXT book
      // whose reader set another chapter rule is cut again the same way.
      final inner = raw['book'];
      final legacy = Book.fromJson(
        Map<String, Object?>.from(inner is Map ? inner : raw),
      );
      before = legacy;
      final source = job.sourcePath == null ? null : File(job.sourcePath!);
      if (legacy.source != SourceKind.pdf && legacy.source != SourceKind.comic && source != null && source.existsSync()) {
        try {
          final bytes = source.readAsBytesSync();
          book = await _ingest(
            bytes,
            filename: legacy.sourceName ?? source.path,
            id: job.id,
            token: job.token,
            chapters: chapters,
          );
          // An article's byline, site and address came with it, not in its
          // file (see importMade): they stay.
          if (legacy.metadata.identifier != null && (book.metadata.identifier == null ||
              legacy.metadata.identifier!.startsWith('http'))) {
            book = _withDetails(book, legacy.metadata);
          }
          _writeParsed(dir, book, chapters: chapters);
          _writeImages(dir, bytes, book);
        } on Object {
          book = withResolvedLanguage(legacy);
          // Parsed again for its narration alone: one that fails is not
          // tried at every opening (it was, a whole parse each time).
          if (raw['v'] == _parsedVersion) _lookedForNarration(raw, dir);
        }
      } else {
        book = withResolvedLanguage(legacy);
      }
    }
  }
  // A PDF read again by today's PDF reader (nested bookmarks, running
  // heads, footnotes and columns): the place is carried across.
  final pdf = job.pdf;
  if (pdf != null) {
    try {
      final again = _pdfBook(job.id, pdf, book?.sourceName ?? job.sourcePath, columns: job.columns);
      before ??= book;
      book = again;
      _writeParsed(dir, again);
    } on Object {
      // Kept as it was stored.
    }
  }
  if (book == null) {
    final source = job.sourcePath == null ? null : File(job.sourcePath!);
    if (source == null || !source.existsSync()) {
      throw const ParseException('This book\'s files are missing. Import it again.');
    }
    final bytes = source.readAsBytesSync();
    book = await _ingest(bytes, filename: source.path, id: job.id, token: job.token, chapters: chapters);
    _writeParsed(dir, book, chapters: chapters);
    _writeImages(dir, bytes, book);
  }
  // PDFs stored one section per page get real chapters from their own text.
  final resectioned = resectionPdf(book);
  if (!identical(resectioned, book)) {
    before ??= book;
    book = resectioned;
    _writeParsed(dir, book);
  }
  // Footnotes and captions shown on the page, not read aloud; footnotes
  // read too when the reader asked for them.
  final layout = ReadingLayout.build(book, displayOnly: true, spoken: _spoken(job.notes));
  var remade = false;
  if (before != null && !identical(before, book)) {
    remade = true;
    _carryCursor(dir, before, layout);
  }
  return (layout: layout, remade: remade);
}

/// A layout [LibraryStore.loadLayout] made, and what it was made from.
class _KeptLayout {
  const _KeptLayout({
    required this.id,
    required this.notes,
    required this.chapters,
    required this.remade,
    required this.at,
    required this.size,
    required this.layout,
  });

  final String id;
  final bool notes;
  final TextChapters chapters;
  final int remade;
  final DateTime at;
  final int size;
  final ReadingLayout layout;
}

bool _samePlace(ReadingCursor a, ReadingCursor b) =>
    a.sectionIndex == b.sectionIndex && a.blockIndex == b.blockIndex && a.sentenceIndex == b.sentenceIndex;

/// A reading place as it is saved: where, how far, the chapter it is in,
/// and when (cursor.json holds all four).
class _Place {
  const _Place(this.cursor, this.progress, this.where, this.at, {this.opened = true, this.taken = false, this.moved});

  final ReadingCursor cursor;
  final double progress;
  final String? where;
  final DateTime at;

  /// When this place was moved to, if before [at]: the book was opened and
  /// left where it was (see LibraryEntry.movedAt). Null: at [at].
  final DateTime? moved;

  DateTime get movedAt => moved ?? at;

  /// Whether saving it was opening the book (a place saved by an older
  /// build, recovered, says nothing of when).
  final bool opened;

  /// Whether it was taken in from another phone, at the time saved there.
  final bool taken;

  Map<String, Object?> toJson() => {
        'cursor': cursor.toJson(),
        'progress': progress,
        if (where != null) 'where': where,
        'at': at.toIso8601String(),
        if (moved != null) 'moved': moved!.toIso8601String(),
      };

  /// [e] at this place. A place taken in moves when the book was opened
  /// only on, never back (see LibraryStore.saveCursor).
  LibraryEntry onto(LibraryEntry e) {
    final was = e.openedAt;
    final opens = opened && !(taken && was != null && !at.isAfter(was));
    return e.copyWith(
      cursor: cursor,
      progress: progress,
      where: where,
      openedAt: opens ? at : null,
      movedAt: opened ? movedAt : null,
    );
  }

  /// A cursor.json's place, [raw], when it is later than [e]'s own: saved
  /// after the place [e] has, or (with no time, as older builds wrote it)
  /// another place.
  static _Place? fromFile(Map<String, Object?>? raw, LibraryEntry e) {
    if (raw == null || raw['cursor'] is! Map) return null;
    final cursor = ReadingCursor.fromJson(Map<String, Object?>.from(raw['cursor'] as Map));
    final progress = (raw['progress'] as num?)?.toDouble() ?? e.progress;
    final where = raw['where'] as String? ?? e.where;
    final at = DateTime.tryParse(raw['at'] as String? ?? '');
    if (at == null) {
      if (_samePlace(cursor, e.cursor)) return null;
      return _Place(cursor, progress, where, e.openedAt ?? DateTime(0), opened: false);
    }
    // At the same moment (a coarse clock) only another place is later.
    final opened = e.openedAt;
    if (opened != null && (at.isBefore(opened) || (at == opened && _samePlace(cursor, e.cursor)))) return null;
    final moved = DateTime.tryParse(raw['moved'] as String? ?? '');
    return _Place(cursor, progress, where, at, moved: moved != null && moved.isBefore(at) ? moved : null);
  }
}

Future<List<Uint8List>> _runParts(List<LibraryEntry> entries) =>
    Isolate.run(() => [for (final e in entries) encodePart(e.toJson())]);

Future<Map<String, Map<String, Object?>>> _runNewerPlaces(String booksDir, DateTime since, List<String> ids) =>
    Isolate.run(() => _newerPlaces(booksDir, since, ids));

/// The cursor.json of each of [ids] (under [booksDir]) written after
/// [since] (library.json's time), by book: a place saved after the index
/// was last written. A few seconds before it count too, for a disk that
/// keeps times in whole seconds; the time each place was saved, inside the
/// file, is what decides (see _Place.fromFile).
Map<String, Map<String, Object?>> _newerPlaces(String booksDir, DateTime since, List<String> ids) {
  final out = <String, Map<String, Object?>>{};
  final from = since.subtract(const Duration(seconds: 2));
  for (final id in ids) {
    final f = File('$booksDir/$id/cursor.json');
    try {
      final s = f.statSync();
      if (s.type == FileSystemEntityType.notFound || s.modified.isBefore(from)) continue;
      final raw = jsonDecode(f.readAsStringSync());
      if (raw is Map) out[id] = Map<String, Object?>.from(raw);
    } on Object {
      // Unreadable: the index's copy of the place stands.
    }
  }
  return out;
}

/// A saved place is section/paragraph/sentence numbers. Re-parsing a book
/// can regroup those (a PDF going from pages to chapters), and the old
/// numbers then point somewhere else entirely: a book reopened at its last
/// chapter. Find the sentence the reader was on by its text and save that.
String? _carryCursor(String dir, Book before, ReadingLayout after) {
  final file = File('$dir/cursor.json');
  if (!file.existsSync() || after.units.isEmpty) return null;
  try {
    final raw = jsonDecode(file.readAsStringSync()) as Map;
    final cursor = ReadingCursor.fromJson(Map<String, Object?>.from(raw['cursor'] as Map? ?? const {}));
    // A scan's pages, before OCR read them: the place is a page, found
    // again as the first sentence on it.
    final page = scanPageOf(before, cursor);
    final was = page == null ? ReadingLayout.build(before, displayOnly: true) : null;
    final old = was == null || was.isEmpty ? flattenSpeakable(before) : was.units;
    if (page == null && old.isEmpty) return null;
    // Found again by its words, a sentence split or joined in the new parse
    // as well (see relocateCursor).
    final target = (page != null && after.hasPages ? after.unitForPage(page) : page != null ? 0 : relocateCursor(old, cursor, after, pages: was!.unitPage))
        .clamp(0, after.units.length - 1);
    // The same place, so when it was saved stays; its chapter is named as
    // it is now.
    final where = after.chapterTitle(after.chapterOfUnit(target));
    file.writeAsStringSync(jsonEncode({
      ...raw,
      'cursor': cursorOf(after.units[target]).toJson(),
      'progress': raw['progress'],
      if (raw['where'] != null) 'where': where,
    }));
    return where;
  } on Object {
    // Losing the place is better than failing to open the book.
    return null;
  }
}

// -------------------------------------------------------------------- entry

class LibraryEntry {
  const LibraryEntry({
    required this.id,
    required this.title,
    required this.authors,
    required this.source,
    required this.wordCount,
    required this.sourcePath,
    required this.addedAt,
    this.openedAt,
    this.movedAt,
    this.cursor = ReadingCursor.zero,
    this.progress = 0,
    this.where,
    this.language,
    this.cover,
    this.coverMode = CoverMode.auto,
    this.customCover,
    this.category,
    this.plugin,
    this.novelPath,
    this.chapterCount = 0,
    this.pdfParser = 0,
    this.ocr,
    this.ocrLeft = 0,
    this.ocrOver = false,
    this.scan = false,
    this.tags = const [],
    this.series,
    this.seriesIndex,
    this.textPrint,
    this.textChapters = const TextChapters.auto(),
    this.pdfColumns = PdfColumns.auto,
    this.ownTitle,
    this.drawnFrom,
  });

  final String id;

  /// The title shown everywhere (the shelf, its page, the reader, the card
  /// and widgets, search and sort): the book's own, or the name the reader
  /// gave it (Rename), when [ownTitle] holds the book's own.
  final String title;

  /// The book's own title, from its file or its source, once the reader has
  /// renamed it; null when [title] is that. Kept apart so the name given
  /// stays when the book is made again from its file, and the book's own
  /// can be gone back to.
  final String? ownTitle;
  final List<String> authors;
  final SourceKind source;
  final int wordCount;
  final String sourcePath;
  final DateTime addedAt;
  final DateTime? openedAt;

  /// When the place last moved: opening a book and leaving it where it was
  /// moves [openedAt] (History) but not this. What sync compares places by;
  /// null in an entry from an older build, where [openedAt] stands in.
  final DateTime? movedAt;
  final ReadingCursor cursor;
  final double progress;

  /// Where the reader left off, in words: "Chapter 12: The Fool".
  final String? where;
  final String? language;

  /// The book's own cover picture on disk, when it has one.
  final String? cover;

  /// Which cover the shelf shows; see [shownCover].
  final CoverMode coverMode;

  /// A picture the user chose, on disk.
  final String? customCover;

  /// The category id it sits in; null means the shelf's default.
  final String? category;

  /// For a web novel: the source plugin it comes from and its path there.
  final String? plugin;
  final String? novelPath;

  /// For a web novel: how many chapters the source lists.
  final int chapterCount;

  /// For a PDF: the PDF reader it was last read with (pdfParserVersion); 0
  /// from before that was kept. An older one is read again from the file.
  final int pdfParser;

  /// For a scan read by OCR: the languages it was read in ("ben+eng"). Its
  /// page says the text may have mistakes; its text is kept with it.
  final String? ocr;

  /// The pages OCR has not read yet, where only the first few were asked
  /// for: the book's page offers the rest.
  final int ocrLeft;

  /// OCR read its pages over words the PDF has of its own: its menu offers
  /// to go back to those.
  final bool ocrOver;

  /// A PDF whose pages are pictures, not read with OCR yet: it opens as its
  /// real pages, and Listen offers OCR (scanPagesBook in ocr.dart). Made
  /// again from what OCR reads, it is a book like any other.
  final bool scan;

  /// The format the book came as (SourceKind's name) when its source is a
  /// copy in another: a DjVu with no text, its pages drawn into a PDF of
  /// pictures (djvu_scan.dart). Null for most.
  final String? drawnFrom;

  /// The reader's own words for the book ("Fantasy", "To lend"): as many
  /// as they like, each once (see organise.dart).
  final List<String> tags;

  /// The series it is in, as the book says (an EPUB's own metadata), its
  /// title does, alone or with the library's other titles ("A Song of Ice
  /// and Fire 3", "A Storm of Swords A Song of Ice and Fire 3"; see
  /// series.dart), or the reader put it; empty when the reader said it is
  /// in none, so that it is not found again in its title. Read it through
  /// [seriesName].
  final String? series;

  /// Its number in [series], when known.
  final double? seriesIndex;

  /// A print of its text, to find another copy of it in another file or
  /// format (text_print.dart): made on import, or on its first opening for
  /// a book imported before; empty for a text too short to have one.
  final String? textPrint;

  /// For a TXT book: how it is cut into chapters, when its reader chose
  /// (its page's Chapters); TomeVoice's own finding otherwise.
  final TextChapters textChapters;

  /// For a PDF: how its lines side by side are read, when its reader chose
  /// (its page's Columns); TomeVoice's own finding otherwise.
  final PdfColumns pdfColumns;

  /// A PDF whose text is its own, not a scan's that OCR read: its columns
  /// can be changed, on its page and in the reader's Read settings.
  bool get columnsCanChange => source == SourceKind.pdf && !scan && ocr == null;

  bool get isWeb => source == SourceKind.web;

  /// An audiobook the reader brought in: played in its own player, never
  /// read (audiobook.dart).
  bool get isAudiobook => source == SourceKind.audiobook;

  /// An audiobook whose audio files are not on this phone: a backup never
  /// carries them (backup.dart, keptInBooks), so one restored on another
  /// phone has its place, name and shelf but no files until they are added
  /// again (audiobook.dart, audioFilesAwayText). A look at one file, as the
  /// shelf is drawn.
  bool get audioAway => isAudiobook && !File(sourcePath).existsSync();

  /// The series it is in, if any.
  String? get seriesName => series == null || series!.isEmpty ? null : series;

  /// The picture to show, or null for a cover drawn from the title.
  String? get shownCover => switch (coverMode) {
        CoverMode.plain => null,
        CoverMode.custom => customCover ?? cover,
        CoverMode.auto => cover,
      };

  LibraryEntry withCover(CoverMode mode, String? custom) =>
      copyWith(coverMode: mode, customCover: custom, clearCustomCover: custom == null);

  /// This book, made again (imported again, read by OCR, or its file
  /// replaced), with what the reader gave [previous]: its name, its tags, its
  /// series or that it has none, the chapters it is cut into, and the columns
  /// its pages are read in. A PDF just read in TomeVoice's own columns, where
  /// [previous] had the reader's, is read again in theirs when it opens.
  LibraryEntry organisedAs(LibraryEntry previous) => namedAs(previous).copyWith(
        tags: previous.tags,
        series: previous.series,
        seriesIndex: previous.series == null ? null : previous.seriesIndex,
        clearSeriesIndex: previous.series != null && previous.seriesIndex == null,
        textPrint: textPrint ?? previous.textPrint,
        textChapters: previous.textChapters,
        pdfColumns: previous.pdfColumns,
        pdfParser: source == SourceKind.pdf && pdfColumns != previous.pdfColumns ? 0 : null,
        // Made again from what OCR read: it came as what it came as.
        drawnFrom: drawnFrom ?? previous.drawnFrom,
      );

  /// This book, made again, keeping the name the reader gave [previous]
  /// (if any); this making's title becomes the book's own.
  LibraryEntry namedAs(LibraryEntry? previous) =>
      previous?.ownTitle == null ? this : copyWith(ownTitle: title).renamed(previous!.title);

  /// This book called [name] (Rename): its own title kept aside to go back
  /// to. Its own title again when [name] is that, or empty.
  LibraryEntry renamed(String name) {
    final to = name.trim().replaceAll(RegExp(r'\s+'), ' ');
    final own = ownTitle ?? title;
    if (to.isEmpty || to == own) return copyWith(title: own, clearOwnTitle: true);
    return copyWith(title: to, ownTitle: own);
  }

  /// Whether the reader named this book (see [ownTitle]).
  bool get isRenamed => ownTitle != null;

  DateTime get lastTouched => openedAt ?? addedAt;

  String get authorLine => authors.join(', ');

  bool get finished => progress >= 0.995;

  /// "EPUB", "PDF", "DOCX"…; a DjVu drawn into a PDF says DJVU.
  String get formatLabel => drawnFrom?.toUpperCase() ?? switch (source) {
        SourceKind.text => 'TXT',
        SourceKind.markdown => 'MD',
        SourceKind.unknown => 'TEXT',
        SourceKind.web => 'WEB',
        _ => source.name.toUpperCase(),
      };

  /// The category this book shows under, given the shelf's [categories].
  String categoryIn(List<Category> categories, String fallback) =>
      category != null && categories.any((c) => c.id == category) ? category! : fallback;

  LibraryEntry copyWith({
    int? wordCount,
    ReadingCursor? cursor,
    double? progress,
    DateTime? openedAt,
    bool clearOpened = false,
    DateTime? movedAt,
    String? where,
    String? cover,
    CoverMode? coverMode,
    String? customCover,
    bool clearCustomCover = false,
    String? category,
    int? chapterCount,
    String? language,
    int? pdfParser,
    List<String>? tags,
    String? series,
    double? seriesIndex,
    bool clearSeriesIndex = false,
    String? textPrint,
    TextChapters? textChapters,
    PdfColumns? pdfColumns,
    String? ocr,
    int? ocrLeft,
    bool? ocrOver,
    bool clearOcr = false,
    String? title,
    String? ownTitle,
    bool clearOwnTitle = false,
    String? drawnFrom,
  }) =>
      LibraryEntry(
        id: id,
        title: title ?? this.title,
        ownTitle: clearOwnTitle ? null : (ownTitle ?? this.ownTitle),
        authors: authors,
        source: source,
        wordCount: wordCount ?? this.wordCount,
        sourcePath: sourcePath,
        addedAt: addedAt,
        openedAt: clearOpened ? null : (openedAt ?? this.openedAt),
        movedAt: clearOpened ? null : (movedAt ?? this.movedAt),
        cursor: cursor ?? this.cursor,
        progress: progress ?? this.progress,
        where: where ?? this.where,
        language: language ?? this.language,
        cover: cover ?? this.cover,
        coverMode: coverMode ?? this.coverMode,
        customCover: clearCustomCover ? null : (customCover ?? this.customCover),
        category: category ?? this.category,
        plugin: plugin,
        novelPath: novelPath,
        chapterCount: chapterCount ?? this.chapterCount,
        pdfParser: pdfParser ?? this.pdfParser,
        ocr: clearOcr ? null : (ocr ?? this.ocr),
        ocrLeft: clearOcr ? 0 : (ocrLeft ?? this.ocrLeft),
        ocrOver: !clearOcr && (ocrOver ?? this.ocrOver),
        scan: scan,
        tags: tags ?? this.tags,
        series: series ?? this.series,
        seriesIndex: clearSeriesIndex ? null : (seriesIndex ?? this.seriesIndex),
        textPrint: textPrint ?? this.textPrint,
        textChapters: textChapters ?? this.textChapters,
        pdfColumns: pdfColumns ?? this.pdfColumns,
        drawnFrom: drawnFrom ?? this.drawnFrom,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        if (ownTitle != null) 'ownTitle': ownTitle,
        'authors': authors,
        'source': source.name,
        'wordCount': wordCount,
        'sourcePath': sourcePath,
        'addedAt': addedAt.toIso8601String(),
        if (openedAt != null) 'openedAt': openedAt!.toIso8601String(),
        if (movedAt != null) 'movedAt': movedAt!.toIso8601String(),
        'cursor': cursor.toJson(),
        'progress': progress,
        if (where != null) 'where': where,
        if (language != null) 'language': language,
        if (cover != null) 'cover': cover,
        if (coverMode != CoverMode.auto) 'coverMode': coverMode.name,
        if (customCover != null) 'customCover': customCover,
        if (category != null) 'category': category,
        if (plugin != null) 'plugin': plugin,
        if (novelPath != null) 'novelPath': novelPath,
        if (chapterCount > 0) 'chapterCount': chapterCount,
        if (pdfParser > 0) 'pdfParser': pdfParser,
        if (ocr != null) 'ocr': ocr,
        if (ocrLeft > 0) 'ocrLeft': ocrLeft,
        if (ocrOver) 'ocrOver': true,
        if (scan) 'scan': true,
        if (drawnFrom != null) 'drawnFrom': drawnFrom,
        if (tags.isNotEmpty) 'tags': tags,
        if (series != null) 'series': series,
        if (seriesIndex != null) 'seriesIndex': seriesIndex,
        if (textPrint != null) 'print': textPrint,
        if (!textChapters.isAuto) 'chapters': textChapters.toJson(),
        if (pdfColumns != PdfColumns.auto) 'columns': pdfColumns.name,
      };

  static LibraryEntry fromJson(Map<String, Object?> json) => LibraryEntry(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? 'Untitled',
        ownTitle: json['ownTitle'] is String ? json['ownTitle'] as String : null,
        authors: [
          for (final a in (json['authors'] as List? ?? const [])) a.toString(),
        ],
        source: SourceKind.values.firstWhere(
          (k) => k.name == json['source'],
          orElse: () => SourceKind.unknown,
        ),
        wordCount: json['wordCount'] as int? ?? 0,
        sourcePath: json['sourcePath'] as String? ?? '',
        addedAt: DateTime.tryParse(json['addedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        openedAt: DateTime.tryParse(json['openedAt'] as String? ?? ''),
        movedAt: DateTime.tryParse(json['movedAt'] as String? ?? ''),
        cursor: ReadingCursor.fromJson(
          Map<String, Object?>.from(json['cursor'] as Map? ?? const {}),
        ),
        progress: (json['progress'] as num?)?.toDouble() ?? 0,
        where: json['where'] as String?,
        language: json['language'] as String?,
        cover: json['cover'] as String?,
        coverMode: CoverMode.values.firstWhere(
          (m) => m.name == json['coverMode'],
          orElse: () => CoverMode.auto,
        ),
        customCover: json['customCover'] as String?,
        category: json['category'] as String?,
        plugin: json['plugin'] as String?,
        novelPath: json['novelPath'] as String?,
        chapterCount: json['chapterCount'] as int? ?? 0,
        pdfParser: json['pdfParser'] as int? ?? 0,
        ocr: json['ocr'] as String?,
        ocrLeft: json['ocrLeft'] as int? ?? 0,
        ocrOver: json['ocrOver'] == true,
        scan: json['scan'] == true,
        drawnFrom: json['drawnFrom'] as String?,
        tags: [
          for (final t in json['tags'] is List ? json['tags'] as List : const [])
            if (t is String && t.trim().isNotEmpty) t,
        ],
        // An entry from before series were kept has its title asked (see
        // series.dart), and the store asks the library's other titles too
        // (_withSeries); one with a series, or an empty one, says itself.
        series: json.containsKey('series') ? json['series'] as String? ?? '' : _titleSeries(json)?.name,
        seriesIndex: json.containsKey('series')
            ? (json['seriesIndex'] as num?)?.toDouble()
            : _titleSeries(json)?.index,
        textPrint: json['print'] as String?,
        textChapters: TextChapters.fromJson(json['chapters']),
        pdfColumns: PdfColumns.byName(json['columns'] as String?),
      );

  /// The series an entry's title names, for a book that is a book: a web
  /// novel's or an article's title says nothing of the kind.
  static ({String name, double index})? _titleSeries(Map<String, Object?> json) =>
      json['source'] == SourceKind.web.name || json['source'] == SourceKind.html.name
          ? null
          : seriesFromTitle(json['title'] as String? ?? '');
}

/// A shelf in the library: "Reading", "Later", or one the user made.
class Category {
  const Category(this.id, this.name, {this.secret = false});

  final String id;
  final String name;

  /// Shown, with its books, only once opened with the phone's own lock.
  final bool secret;

  /// The two the library starts with. Both can be renamed or deleted.
  static const defaults = [Category('reading', 'Reading'), Category('later', 'Later')];

  static String newId(String name) {
    final slug = name.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-');
    final stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    return '${slug.isEmpty ? 'shelf' : slug}-$stamp';
  }

  Category renamed(String to) => Category(id, to, secret: secret);

  Category withSecret(bool to) => Category(id, name, secret: to);

  Map<String, Object?> toJson() => {'id': id, 'name': name, if (secret) 'secret': true};

  static Category fromJson(Map<String, Object?> json) => Category(
        json['id'] as String? ?? newId('shelf'),
        json['name'] as String? ?? 'Shelf',
        secret: json['secret'] == true,
      );

  @override
  bool operator ==(Object other) =>
      other is Category && other.id == id && other.name == name && other.secret == secret;

  @override
  int get hashCode => Object.hash(id, name, secret);
}

/// What the library index holds.
class LibraryIndex {
  const LibraryIndex({
    required this.entries,
    required this.categories,
    required this.defaultCategory,
  });

  final List<LibraryEntry> entries;
  final List<Category> categories;
  final String defaultCategory;

  /// The index with the secret shelves and their books left out.
  LibraryIndex withoutSecret() {
    if (!categories.any((c) => c.secret)) return this;
    final shown = [for (final c in categories) if (!c.secret) c];
    return LibraryIndex(
      entries: [
        for (final e in entries)
          if (shown.any((c) => c.id == e.categoryIn(categories, defaultCategory))) e,
      ],
      categories: shown,
      defaultCategory: defaultCategory,
    );
  }

  /// Books in [categoryId].
  List<LibraryEntry> inCategory(String categoryId) => [
        for (final e in entries)
          if (e.categoryIn(categories, defaultCategory) == categoryId) e,
      ];
}

enum CoverMode { auto, custom, plain }

String _ext(String path) {
  final slash = path.replaceAll(r'\', '/').split('/').last;
  final dot = slash.lastIndexOf('.');
  if (dot <= 0) return '';
  return slash.substring(dot).toLowerCase();
}

/// A small built-in book, used as a fixture by the widget tests.
Book specimenBook() => ingestString(
      'The quick brown fox jumps over the lazy dog. '
      'Pack my box with five dozen liquor jugs.\n\n'
      'TomeVoice reads a document you already own, on the device, with '
      'control over the voice that a normal reader does not give you. '
      'Word gap, comma pauses, sentence pauses, and speed all land on '
      'the audio you hear.\n\n'
      'Open the library and import an EPUB, a PDF, a Word file or plain '
      'text. Playback walks sentence by sentence so a chapter is not one '
      'giant utterance. Press and hold any sentence, then Read from here.',
      filename: 'specimen.txt',
      title: 'Specimen',
    );

/// What TomeVoice keeps about a web novel: where it comes from, its details,
/// and the chapter list as the source last gave it.
class WebNovelInfo {
  const WebNovelInfo({
    required this.plugin,
    required this.novel,
    required this.chapters,
    this.checkedAt,
    this.filed = false,
    this.refusal,
  });

  final PluginInfo plugin;

  /// Details only (name, cover, author, summary, status, genres); the
  /// chapters are in [chapters].
  final SourceNovel novel;
  final List<ChapterItem> chapters;

  /// When the chapter list was last fetched.
  final DateTime? checkedAt;

  /// Every download is known to be filed under its own chapter (see
  /// LibraryStore.settleWebChapters).
  final bool filed;

  /// Why the site's latest list was not taken, if it was not (see
  /// LibraryStore.offerWebChapters).
  final ListRefusal? refusal;

  WebNovelInfo copyWith({
    List<ChapterItem>? chapters,
    DateTime? checkedAt,
    bool? filed,
    ListRefusal? refusal,
    bool clearRefusal = false,
  }) =>
      WebNovelInfo(
        plugin: plugin,
        novel: novel,
        chapters: chapters ?? this.chapters,
        checkedAt: checkedAt ?? this.checkedAt,
        filed: filed ?? this.filed,
        refusal: clearRefusal ? null : (refusal ?? this.refusal),
      );

  Map<String, Object?> toJson() => {
        'plugin': plugin.toJson(),
        'novel': {
          'path': novel.path,
          'name': novel.name,
          if (novel.cover != null) 'cover': novel.cover,
          if (novel.author != null) 'author': novel.author,
          if (novel.summary != null) 'summary': novel.summary,
          if (novel.status != null) 'status': novel.status,
          'genres': novel.genres.join(', '),
        },
        'chapters': [for (final c in chapters) c.toJson()],
        if (checkedAt != null) 'checkedAt': checkedAt!.toIso8601String(),
        if (filed) 'filed': true,
        if (refusal != null) 'refused': refusal!.toJson(),
      };

  static WebNovelInfo fromJson(Map<String, Object?> j) {
    final n = Map<String, Object?>.from(j['novel'] as Map? ?? const {});
    return WebNovelInfo(
      plugin: PluginInfo.fromJson(Map<String, Object?>.from(j['plugin'] as Map? ?? const {})) ??
          const PluginInfo(id: '', name: '', site: '', lang: 'English', version: '0', url: ''),
      novel: SourceNovel.fromJs(n, path: n['path'] as String? ?? ''),
      chapters: [
        for (final c in (j['chapters'] as List? ?? const []))
          ChapterItem.fromJson(Map<String, Object?>.from(c as Map)),
      ],
      checkedAt: DateTime.tryParse(j['checkedAt'] as String? ?? ''),
      filed: j['filed'] == true,
      refusal: ListRefusal.fromJson(j['refused']),
    );
  }
}

/// A chapter list the site gave that was not taken, and why.
class ListRefusal {
  const ListRefusal({required this.why, required this.at, required this.count, this.offered = false});

  final String why;
  final DateTime at;

  /// How many chapters the site listed.
  final int count;

  /// The list was kept aside for the reader to take instead.
  final bool offered;

  Map<String, Object?> toJson() => {
        'why': why,
        'at': at.toIso8601String(),
        'count': count,
        if (offered) 'offered': true,
      };

  static ListRefusal? fromJson(Object? o) {
    if (o is! Map) return null;
    final at = DateTime.tryParse(o['at'] as String? ?? '');
    if (at == null) return null;
    return ListRefusal(
      why: o['why'] as String? ?? '',
      at: at,
      count: o['count'] as int? ?? 0,
      offered: o['offered'] == true,
    );
  }
}

/// A source's language name ("English", "Русский") as a language code, or
/// null for one not known ("Multi", a site's own spelling): the chapters'
/// script then decides, rather than a guess of English.
String? languageCodeOf(String name) {
  final n = name.replaceAll(String.fromCharCode(0x200E), '').trim().toLowerCase();
  const names = {
    'english': 'en', 'русский': 'ru', 'russian': 'ru', 'español': 'es', 'spanish': 'es',
    'français': 'fr', 'french': 'fr', 'português': 'pt', 'portuguese': 'pt', 'türkçe': 'tr',
    'turkish': 'tr', 'indonesia': 'id', 'indonesian': 'id', 'bahasa indonesia': 'id',
    '中文': 'zh', 'chinese': 'zh', '日本語': 'ja', 'japanese': 'ja', '한국어': 'ko', 'korean': 'ko',
    'tiếng việt': 'vi', 'vietnamese': 'vi', 'ไทย': 'th', 'thai': 'th', 'українська': 'uk',
    'ukrainian': 'uk', 'polski': 'pl', 'polish': 'pl', 'العربية': 'ar', 'arabic': 'ar',
    'deutsch': 'de', 'german': 'de', 'italiano': 'it', 'italian': 'it',
    'বাংলা': 'bn', 'bangla': 'bn', 'bengali': 'bn', 'हिन्दी': 'hi', 'हिंदी': 'hi', 'hindi': 'hi',
  };
  return names[n];
}

String _imageExt(String? contentType, String url) {
  final t = (contentType ?? '').toLowerCase();
  if (t.contains('png')) return '.png';
  if (t.contains('webp')) return '.webp';
  if (t.contains('gif')) return '.gif';
  final u = url.toLowerCase().split('?').first;
  for (final e in const ['.png', '.webp', '.gif', '.jpeg']) {
    if (u.endsWith(e)) return e;
  }
  return '.jpg';
}

/// A removed book's memory, kept for when the book is added again.
class KeptMemory {
  const KeptMemory({
    required this.id,
    required this.title,
    required this.author,
    required this.chapters,
    required this.keptAt,
  });

  /// The book's id: the same book added again has it.
  final String id;
  final String title;
  final String author;

  /// How many chapters it was built from (0: not known).
  final int chapters;
  final DateTime keptAt;
}
