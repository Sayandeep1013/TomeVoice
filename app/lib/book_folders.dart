import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tomevoice_document/tomevoice_document.dart'
    show EncryptedDocumentException, ParseException, UnsupportedDocumentException;

import 'audiobook.dart' show importAudiobooksAmong;
import 'folders.dart' show Folders, PickedFolder;
import 'library_store.dart';
import 'ocr.dart' show ScannedPdf;
import 'prefs.dart';
import 'safe_file.dart';
import 'speech_service.dart' show PickedFile;
import 'theme.dart';
import 'ui.dart';

// Books appear by themselves.
//
// The reader picks a folder once (Download/Books, Documents...) with
// Android's folder picker, which leaves TomeVoice a lasting right to read
// it: no storage permission, the same in the GitHub and the Play builds.
// What is in it is offered once ("Add 12 books", each with a tick). From
// then on, a moment after the app opens and when it comes back (at most
// every ten minutes), the folders are looked through again and a book that
// is new there comes in quietly, through the same import a picked file
// goes through, with one message that can be undone.
//
// Each file is known by its document id, with its size and when it changed.
// One added, or left unticked, is never offered again, so a book removed
// from the library stays removed; one that could not be added is tried
// again only once it has changed (a download that had not finished).
//
// Kept in book_folders.json in the library folder, so a backup carries it.
// Android's right to read a folder does not travel with a backup: on
// another phone the folder shows as one to pick again.

const _channel = MethodChannel('tomevoice/tts');

/// The files a watched folder offers, by extension: the books TomeVoice
/// opens, and M4B audiobooks. Left out on purpose: loose MP3s and other
/// audio (music and voice notes, mostly; a folder of them is one book, for
/// Add books' audiobook folder), web pages, Markdown and ZIPs (rarely books
/// in a Download folder).
const folderBookExtensions = {
  'epub', 'pdf', 'djvu', 'djv', 'docx', 'doc', 'odt', 'rtf', 'mobi', 'azw', 'azw3', 'prc', 'fb2', //
  'cbz', 'cbr', 'cbt', 'cb7', 'txt', 'm4b',
};

/// A text file smaller than this is a note or a log, not a book.
const folderTextAtLeast = 32 * 1024;

/// How often coming back to the app looks at the folders again.
const folderCheckEvery = Duration(minutes: 10);

/// A file that changed this recently may still be arriving (a download): it
/// waits for a later look.
const folderSettleTime = Duration(minutes: 1);

/// More new books than this in one look are offered, not added unasked.
const folderQuietMost = 12;

String _extOf(String name) {
  final dot = name.lastIndexOf('.');
  return dot <= 0 ? '' : name.substring(dot + 1).toLowerCase();
}

/// Whether a file called [name], of [size] bytes (-1 when not told), is a
/// book a watched folder offers.
bool isFolderBook(String name, {int size = -1}) {
  if (name.startsWith('.')) return false;
  final ext = _extOf(name);
  if (!folderBookExtensions.contains(ext)) return false;
  if (ext == 'txt' && size >= 0 && size < folderTextAtLeast) return false;
  return true;
}

/// A file found in a watched folder.
@immutable
class FolderBook {
  const FolderBook({
    required this.id,
    required this.name,
    this.path,
    this.mime = '',
    this.size = -1,
    this.modified = 0,
  });

  /// Android's document id: the same file while it stays where it is.
  final String id;
  final String name;

  /// Where it is in the folder ("Fantasy/Book.epub").
  final String? path;
  final String mime;

  /// Bytes; -1 when the folder does not tell.
  final int size;

  /// When it last changed, ms since 1970; 0 when the folder does not tell.
  final int modified;

  static FolderBook? fromMap(Object? m) {
    if (m is! Map || m['id'] is! String || m['name'] is! String) return null;
    return FolderBook(
      id: m['id'] as String,
      name: m['name'] as String,
      path: m['path'] as String?,
      mime: m['mime'] as String? ?? '',
      size: (m['size'] as num?)?.toInt() ?? -1,
      modified: (m['modified'] as num?)?.toInt() ?? 0,
    );
  }
}

/// What became of a file a watched folder offered.
enum SeenAs {
  /// Added (or tried and kept out as a scan): never offered again.
  added,

  /// Left unticked when offered, or the offer declined: never offered again.
  skipped,

  /// Could not be added: tried again once the file changes.
  failed,
}

/// A file seen in a watched folder: its size and time then, and what
/// became of it.
@immutable
class Seen {
  const Seen(this.kind, {this.size = -1, this.modified = 0});

  factory Seen.of(FolderBook f, SeenAs kind) => Seen(kind, size: f.size, modified: f.modified);

  final SeenAs kind;
  final int size;
  final int modified;

  Map<String, Object?> toJson() => {'as': kind.name, 's': size, 'm': modified};

  static Seen? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = SeenAs.values.where((s) => s.name == j['as']).firstOrNull;
    if (kind == null) return null;
    return Seen(kind, size: (j['s'] as num?)?.toInt() ?? -1, modified: (j['m'] as num?)?.toInt() ?? 0);
  }
}

/// Whether [f] may still be arriving at [now]: empty, or changed a moment
/// ago. It is neither offered nor noted, so the next look sees it.
bool stillArriving(FolderBook f, DateTime now) =>
    f.size == 0 ||
    (f.modified > 0 && now.millisecondsSinceEpoch - f.modified < folderSettleTime.inMilliseconds);

/// The books among [found] to offer or add at [now]: never seen here (nor
/// in another watched folder: [elsewhere], ids seen there), or seen failing
/// and changed since. One added or skipped stays out, changed or not, so a
/// book removed from the library is not brought back.
List<FolderBook> newFiles(
  Iterable<FolderBook> found,
  Map<String, Seen> seen, {
  required DateTime now,
  Set<String> elsewhere = const {},
}) {
  final out = <FolderBook>[];
  for (final f in found) {
    if (!isFolderBook(f.name, size: f.size) || stillArriving(f, now)) continue;
    final s = seen[f.id];
    if (s == null) {
      if (!elsewhere.contains(f.id)) out.add(f);
    } else if (s.kind == SeenAs.failed && (s.size != f.size || s.modified != f.modified)) {
      out.add(f);
    }
  }
  return out;
}

/// [seen] without the files no longer in the folder ([found]).
Map<String, Seen> seenStillThere(Map<String, Seen> seen, Iterable<FolderBook> found) {
  final ids = {for (final f in found) f.id};
  return {for (final e in seen.entries) if (ids.contains(e.key)) e.key: e.value};
}

/// Whether coming back to the app at [now] looks at the folders again,
/// the last look having been at [last].
bool folderCheckDue(DateTime? last, DateTime now) =>
    last == null || now.isBefore(last) || now.difference(last) >= folderCheckEvery;

/// "2 new books from Download", or "from Download and Books".
String arrivalsText(int books, List<String> folders) {
  final names = folders.toSet().toList();
  final from = names.isEmpty
      ? ''
      : names.length == 1
          ? ' from ${names.single}'
          : ' from ${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
  return '${books == 1 ? 'A new book' : '$books new books'}$from';
}

/// A watched folder: [lostTold] once the reader has been told TomeVoice can
/// no longer read it (said once, not at every start).
@immutable
class WatchedFolder {
  const WatchedFolder(this.folder, {this.lostTold = false});

  final PickedFolder folder;
  final bool lostTold;

  String get uri => folder.uri;
  String get name => folder.name;

  Map<String, Object?> toJson() => {...folder.toJson(), if (lostTold) 'lostTold': true};

  static WatchedFolder? fromJson(Object? j) {
    final folder = PickedFolder.fromJson(j);
    if (folder == null) return null;
    return WatchedFolder(folder, lostTold: (j as Map)['lostTold'] == true);
  }
}

/// book_folders.json: the folders watched, and what was seen in each.
class BookFolderState {
  BookFolderState({List<WatchedFolder>? folders, Map<String, Map<String, Seen>>? seen})
      : folders = folders ?? [],
        seen = seen ?? {};

  final List<WatchedFolder> folders;

  /// By folder (its uri), by document id.
  final Map<String, Map<String, Seen>> seen;

  /// Ids seen in the watched folders but [uri].
  Set<String> seenElsewhere(String uri) => {
        for (final e in seen.entries)
          if (e.key != uri) ...e.value.keys,
      };

  Map<String, Object?> toJson() => {
        'folders': [for (final f in folders) f.toJson()],
        'seen': {
          for (final e in seen.entries)
            if (folders.any((f) => f.uri == e.key))
              e.key: {for (final s in e.value.entries) s.key: s.value.toJson()},
        },
      };

  static BookFolderState fromJson(Object? j) {
    if (j is! Map) return BookFolderState();
    final folders = <WatchedFolder>[
      for (final f in j['folders'] is List ? j['folders'] as List : const [])
        if (WatchedFolder.fromJson(f) case final w?) w,
    ];
    final seen = <String, Map<String, Seen>>{};
    final raw = j['seen'];
    if (raw is Map) {
      for (final e in raw.entries) {
        if (e.value is! Map) continue;
        seen['${e.key}'] = {
          for (final s in (e.value as Map).entries)
            if (Seen.fromJson(s.value) case final v?) '${s.key}': v,
        };
      }
    }
    return BookFolderState(folders: folders, seen: seen);
  }
}

/// What one look through the folders found.
class FolderCheck {
  FolderCheck();

  /// Books new to the library, added quietly, and the folders they came from.
  final added = <LibraryEntry>[];
  final from = <String>[];

  /// Scanned PDFs that came: left for the reader to add, for OCR.
  int scans = 0;

  /// Folders with more new books than are added unasked: offered instead.
  final many = <(WatchedFolder, List<FolderBook>)>[];

  /// Folders TomeVoice can no longer read (a backup restored on another
  /// phone), to tell of once.
  final lost = <WatchedFolder>[];

  bool get anything => added.isNotEmpty || scans > 0 || many.isNotEmpty || lost.isNotEmpty;
}

/// The watched folders: kept, looked through, and their books brought in.
class BookFolders {
  BookFolders._();

  static const fileName = 'book_folders.json';

  /// Bumped when the folders change, so Settings can follow.
  static final revision = ValueNotifier<int>(0);

  /// When the folders were last looked through, this run.
  static DateTime? lastCheck;

  static bool _busy = false;

  /// Files offered this run in a message (too many to add unasked), so a
  /// message left unanswered is not said again at every look.
  static final _told = <String>{};

  static File _file(LibraryStore store) => File('${store.root.path}/$fileName');

  static Future<BookFolderState> load(LibraryStore store) async {
    try {
      final f = _file(store);
      if (!await f.exists()) return BookFolderState();
      return BookFolderState.fromJson(jsonDecode(await f.readAsString()));
    } on Object {
      return BookFolderState();
    }
  }

  static Future<void> save(LibraryStore store, BookFolderState state) async {
    // Never over a library being restored (see RestoreGate).
    if (RestoreGate.shut) return;
    await writeSafely(_file(store), jsonEncode(state.toJson()));
    revision.value++;
  }

  /// The folders watched (none in a widget test's library).
  static Future<List<WatchedFolder>> watched(LibraryStore store) async => (await load(store)).folders;

  /// Whether TomeVoice may still read [folder].
  static Future<bool> readable(PickedFolder folder) async {
    try {
      return await _channel.invokeMethod<bool>('bookFolderReadable', {'tree': folder.uri}) ?? false;
    } on Object {
      return false;
    }
  }

  /// Where TomeVoice writes in a picked folder (EPUBs, backups): passed over,
  /// so its own files never come back in as books.
  static List<String> get _ownFolders {
    final p = ListeningPrefs.loaded;
    return [
      if (p?.exportFolder case final f?) f.uri,
      if (p?.backupFolder case final f?) f.uri,
    ];
  }

  /// The books in [folder]. A PlatformException coded FOLDER when it can no
  /// longer be read.
  static Future<({List<FolderBook> files, bool capped})> scan(PickedFolder folder) async {
    final raw = await _channel.invokeMapMethod<String, Object?>('bookFolderScan', {
      'tree': folder.uri,
      'extensions': [...folderBookExtensions],
      'skipTrees': [for (final u in _ownFolders) if (u != folder.uri) u],
    });
    return (
      files: [
        for (final m in raw?['files'] as List? ?? const [])
          if (FolderBook.fromMap(m) case final f? when isFolderBook(f.name, size: f.size)) f,
      ],
      capped: raw?['capped'] == true,
    );
  }

  /// [files] of [folder] copied in, to import; with which file each copy is,
  /// and what went wrong last.
  static Future<({List<(FolderBook, PickedFile)> copied, String? error})> copyIn(
      PickedFolder folder, List<FolderBook> files) async {
    final byId = {for (final f in files) f.id: f};
    final raw = await _channel.invokeMapMethod<String, Object?>('bookFolderCopy', {
      'tree': folder.uri,
      'docs': [
        for (final f in files) {'id': f.id, 'name': f.name, 'size': f.size},
      ],
    });
    final copied = <(FolderBook, PickedFile)>[];
    for (final m in raw?['files'] as List? ?? const []) {
      if (m is! Map) continue;
      final f = byId[m['id']];
      if (f == null) continue;
      copied.add((f, PickedFile(path: '${m['path']}', name: '${m['name']}', mime: m['mime'] as String?)));
    }
    return (copied: copied, error: raw?['error'] as String?);
  }

  /// TomeVoice lets go of its right to [folder], unless it writes there too.
  static Future<void> _release(PickedFolder folder) async {
    if (_ownFolders.contains(folder.uri)) return;
    try {
      await _channel.invokeMethod<void>('bookFolderRelease', {'tree': folder.uri});
    } on Object {
      // Android takes it back itself when the app goes.
    }
  }

  /// Stop watching [folder]. Its books stay in the library.
  static Future<void> remove(LibraryStore store, WatchedFolder folder) async {
    final state = await load(store);
    state.folders.removeWhere((f) => f.uri == folder.uri);
    state.seen.remove(folder.uri);
    await save(store, state);
    await _release(folder.folder);
  }

  /// [copied] files (from [copyIn]) brought into the library as a picked
  /// file is (LibraryStore.importFile; audiobooks first). What became of
  /// each is noted in [seen]. [onFile] is told each one's name.
  static Future<({List<LibraryEntry> fresh, int scans, List<String> failures})> _bringIn(
    LibraryStore store,
    List<(FolderBook, PickedFile)> copied,
    Map<String, Seen> seen, {
    void Function(String name)? onFile,
  }) async {
    final before = {for (final e in (await store.index(all: true)).entries) e.id};
    final failures = <String>[];
    final entries = <LibraryEntry>[];
    var scans = 0;
    final picked = [for (final (_, p) in copied) p];
    final byPath = {for (final (f, p) in copied) p.path: f};
    // Audiobooks (M4B) first, as Add books does; each is noted as added,
    // made or not (one that failed is said).
    final audio = await importAudiobooksAmong(store, picked, failures, onBook: onFile);
    entries.addAll(audio.added);
    final rest = {for (final p in audio.rest) p.path};
    for (final (f, p) in copied) {
      if (!rest.contains(p.path)) seen[f.id] = Seen.of(f, SeenAs.added);
    }
    for (final (i, p) in audio.rest.indexed) {
      final f = byPath[p.path]!;
      onFile?.call(audio.rest.length == 1 ? p.name : '${p.name} (${i + 1} of ${audio.rest.length})');
      try {
        entries.add(await store.importFile(p));
        seen[f.id] = Seen.of(f, SeenAs.added);
      } on ScannedPdf {
        // Kept out: a scan is for the reader to add and read with OCR.
        scans++;
        seen[f.id] = Seen.of(f, SeenAs.added);
        await LibraryStore.dropIncoming(File(p.path));
      } on RestoreInProgress {
        for (final (_, q) in copied) {
          await LibraryStore.dropIncoming(File(q.path));
        }
        rethrow;
      } on Object catch (e) {
        seen[f.id] = Seen.of(f, SeenAs.failed);
        failures.add('${p.name}: ${_said(e)}');
      }
    }
    final fresh = <String, LibraryEntry>{
      for (final e in entries)
        if (!before.contains(e.id)) e.id: e,
    };
    return (fresh: fresh.values.toList(), scans: scans, failures: failures);
  }

  /// A quiet look through every folder: new books come in. Null when one
  /// is already under way, a restore is, or no folder is watched.
  static Future<FolderCheck?> checkQuietly(LibraryStore store, {DateTime? now}) async {
    if (_busy || RestoreGate.shut) return null;
    _busy = true;
    try {
      final at = now ?? DateTime.now();
      lastCheck = at;
      final state = await load(store);
      if (state.folders.isEmpty) return null;
      final check = FolderCheck();
      var changed = false;
      for (final (i, w) in state.folders.indexed) {
        if (!await readable(w.folder)) {
          if (!w.lostTold) {
            check.lost.add(w);
            state.folders[i] = WatchedFolder(w.folder, lostTold: true);
            changed = true;
          }
          continue;
        }
        // Readable again (picked again elsewhere): told again if it is lost again.
        if (w.lostTold) {
          state.folders[i] = WatchedFolder(w.folder);
          changed = true;
        }
        final ({List<FolderBook> files, bool capped}) found;
        try {
          found = await scan(w.folder);
        } on PlatformException catch (e) {
          if (e.code == 'FOLDER' && !w.lostTold) {
            check.lost.add(w);
            state.folders[i] = WatchedFolder(w.folder, lostTold: true);
            changed = true;
          }
          continue;
        }
        var seen = state.seen[w.uri] ?? {};
        // A look cut short says nothing of what is no longer there.
        if (!found.capped) seen = seenStillThere(seen, found.files);
        state.seen[w.uri] = seen;
        changed = true;
        final fresh = newFiles(found.files, seen, now: at, elsewhere: state.seenElsewhere(w.uri));
        if (fresh.isEmpty) continue;
        if (fresh.length > folderQuietMost) {
          if (fresh.every((f) => _told.contains(f.id))) continue;
          _told.addAll(fresh.map((f) => f.id));
          check.many.add((w, fresh));
          continue;
        }
        final copy = await copyIn(w.folder, fresh);
        final got = await _bringIn(store, copy.copied, seen);
        check.added.addAll(got.fresh);
        if (got.fresh.isNotEmpty) check.from.add(w.name);
        check.scans += got.scans;
      }
      if (changed) await save(store, state);
      return check;
    } on RestoreInProgress {
      return null;
    } on Object catch (e) {
      debugPrint('Book folders: $e');
      return null;
    } finally {
      _busy = false;
    }
  }

  /// [files] of [folder], new there, offered with a tick each and the
  /// ticked ones added (a dialog shows how far along). The rest are not
  /// offered again. False when nothing was added.
  static Future<bool> offer(BuildContext context, LibraryStore store, WatchedFolder folder, List<FolderBook> files) async {
    final chosen = await _askBooks(context, folder.name, files);
    final state = await load(store);
    final seen = state.seen[folder.uri] ??= {};
    final ticked = {for (final f in chosen ?? const <FolderBook>[]) f.id};
    for (final f in files) {
      if (!ticked.contains(f.id)) seen[f.id] = Seen.of(f, SeenAs.skipped);
    }
    await save(store, state);
    if (ticked.isEmpty || !context.mounted) return false;
    final picked = [for (final f in files) if (ticked.contains(f.id)) f];
    // A quiet look under way finishes first.
    while (_busy) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (!context.mounted) return false;
    _busy = true;
    try {
      final got = await _withProgress(
        context,
        picked.length == 1 ? 'Adding ${picked.single.name}…' : 'Adding ${picked.length} books…',
        (progress) async {
          final copy = await copyIn(folder.folder, picked);
          final added = await _bringIn(store, copy.copied, seen, onFile: (name) => progress.value = name);
          return (added: added, error: copy.error);
        },
      );
      await save(store, state);
      if (got == null || !context.mounted) return false;
      final n = got.added.fresh.length;
      final scans = got.added.scans;
      showSnack(
        context,
        [
          if (n > 0) 'Added ${n == 1 ? 'a book' : '$n books'} from ${folder.name}.',
          if (n == 0 && scans == 0 && got.added.failures.isEmpty && got.error == null)
            'Those books are in your library already.',
          if (scans > 0)
            '${scans == 1 ? 'A scanned PDF was' : '$scans scanned PDFs were'} left out: add '
                '${scans == 1 ? 'it' : 'them'} with Add books to read with OCR.',
          ...got.added.failures.take(2),
          if (got.error case final e?) e,
        ].join(' '),
        long: true,
      );
      return n > 0;
    } finally {
      _busy = false;
    }
  }

  /// A folder picked to watch ([replacing] one TomeVoice can no longer
  /// read: what was seen there carries over), looked through, and its books
  /// offered.
  static Future<void> pickAndOffer(BuildContext context, LibraryStore store, {WatchedFolder? replacing}) async {
    final PickedFolder? chosen;
    try {
      chosen = await const Folders().pick();
    } on PlatformException catch (e) {
      if (context.mounted) showSnack(context, e.message ?? e.code, long: true);
      return;
    }
    if (chosen == null || !context.mounted) return;
    final picked = chosen;
    final state = await load(store);
    final had = state.folders.where((f) => f.uri == picked.uri).firstOrNull;
    if (had != null && replacing == null && !had.lostTold) {
      if (context.mounted) showSnack(context, 'TomeVoice already watches ${picked.name}.');
      return;
    }
    final watched = WatchedFolder(picked);
    final old = replacing ?? had;
    if (old != null) {
      // In the old one's place, with what was seen there.
      final at = state.folders.indexWhere((f) => f.uri == old.uri);
      final seen = state.seen.remove(old.uri);
      state.folders.removeWhere((f) => f.uri == old.uri || f.uri == picked.uri);
      state.folders.insert(at.clamp(0, state.folders.length), watched);
      if (seen != null) state.seen[picked.uri] = {...?state.seen[picked.uri], ...seen};
    } else {
      state.folders.add(watched);
    }
    await save(store, state);
    if (!context.mounted) return;
    final found = await _withProgress(context, 'Looking for books in ${picked.name}…', (_) => scan(picked));
    if (found == null || !context.mounted) return;
    final fresh = newFiles(
      found.files,
      state.seen[picked.uri] ?? const {},
      now: DateTime.now(),
      elsewhere: state.seenElsewhere(picked.uri),
    );
    lastCheck = DateTime.now();
    if (fresh.isEmpty) {
      showSnack(
        context,
        found.files.isEmpty
            ? 'No books in ${picked.name} yet. New ones put there will appear by themselves.'
            : 'Nothing new in ${picked.name}. New books put there will appear by themselves.',
        long: true,
      );
      return;
    }
    await offer(context, store, watched, fresh);
  }
}

String _said(Object e) => switch (e) {
      UnsupportedDocumentException(:final message) => message,
      EncryptedDocumentException(:final message) => message,
      ParseException(:final message) => message,
      PlatformException(:final message, :final code) => message ?? code,
      _ => '$e',
    };

/// [work] with a dialog saying what it is doing ([first], then what
/// [work] sets); what went wrong is said. Null then.
Future<T?> _withProgress<T>(BuildContext context, String first, Future<T> Function(ValueNotifier<String>) work) async {
  final progress = ValueNotifier<String>(first);
  final nav = Navigator.of(context, rootNavigator: true);
  unawaited(showDialog<void>(
    context: context,
    barrierDismissible: false,
    animationStyle: sheetMotion(context),
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(width: Gap.l),
            Expanded(child: ValueListenableBuilder<String>(valueListenable: progress, builder: (_, v, __) => Text(v))),
          ],
        ),
      ),
    ),
  ));
  try {
    return await work(progress);
  } on Object catch (e) {
    if (context.mounted) showSnack(context, e is PlatformException ? (e.message ?? e.code) : '$e', long: true);
    return null;
  } finally {
    nav.pop();
    progress.dispose();
  }
}

String _size(int bytes) {
  if (bytes < 0) return '';
  if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
  return '${(bytes / 1024).ceil()} KB';
}

/// The books found in [folder], each ticked; the ones still ticked when
/// the reader adds them, or null if they closed the sheet.
Future<List<FolderBook>?> _askBooks(BuildContext context, String folder, List<FolderBook> files) =>
    showModalBottomSheet<List<FolderBook>>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => _BookPicker(folder: folder, files: files),
    );

class _BookPicker extends StatefulWidget {
  const _BookPicker({required this.folder, required this.files});

  final String folder;
  final List<FolderBook> files;

  @override
  State<_BookPicker> createState() => _BookPickerState();
}

class _BookPickerState extends State<_BookPicker> {
  late final _ticked = {for (final f in widget.files) f.id};

  @override
  Widget build(BuildContext context) {
    final files = widget.files;
    final n = _ticked.length;
    final all = n == files.length;
    final accent = Skin.accentMarkOf(context);
    final faint = Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context));
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(
              files.length == 1 ? 'A book in ${widget.folder}' : '${files.length} books in ${widget.folder}',
              trailing: files.length > 1
                  ? TextButton(
                      onPressed: () => setState(() {
                        if (all) {
                          _ticked.clear();
                        } else {
                          _ticked.addAll(files.map((f) => f.id));
                        }
                      }),
                      child: Text(all ? 'Untick all' : 'Tick all'),
                    )
                  : null,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.s),
              child: Text(
                'Untick any to leave out; they are not offered again. Books put in this folder later appear by '
                'themselves. Each is copied into TomeVoice; the file here stays as it is.',
                style: faint,
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: files.length,
                itemBuilder: (_, i) {
                  final f = files[i];
                  final where = f.path != null && f.path!.contains('/')
                      ? f.path!.substring(0, f.path!.lastIndexOf('/'))
                      : null;
                  final detail = [if (where != null) where, if (_size(f.size).isNotEmpty) _size(f.size)].join(' · ');
                  return CheckboxListTile(
                    value: _ticked.contains(f.id),
                    activeColor: accent,
                    contentPadding: const EdgeInsets.symmetric(horizontal: Gap.xl),
                    title: Text(f.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Skin.ui(size: 15, weight: FontWeight.w500, color: Skin.inkOn(context))),
                    subtitle: detail.isEmpty ? null : Text(detail, style: faint),
                    onChanged: (on) => setState(() => on == true ? _ticked.add(f.id) : _ticked.remove(f.id)),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, Gap.m),
              child: FilledButton(
                onPressed: n == 0
                    ? null
                    : () => Navigator.pop(context, [for (final f in files) if (_ticked.contains(f.id)) f]),
                child: Text(n == 1 ? 'Add 1 book' : 'Add $n books'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The watched folders, each with Remove (or Pick again, when TomeVoice can
/// no longer read it), and Add a folder: from Add books, and Settings >
/// Library.
Future<void> showBookFolders(BuildContext context, LibraryStore store) async {
  final folders = await BookFolders.watched(store);
  if (!context.mounted) return;
  if (folders.isEmpty) return BookFolders.pickAndOffer(context, store);
  final readable = {for (final f in folders) f.uri: await BookFolders.readable(f.folder)};
  if (!context.mounted) return;
  final pick = await showModalBottomSheet<(String, WatchedFolder?)>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) {
      final faint = Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(ctx));
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHeader('Book folders', subtitle: 'New books in them appear by themselves'),
            for (final f in folders)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.xs, Gap.m, Gap.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(f.name, style: Skin.ui(size: 16, weight: FontWeight.w500, color: Skin.inkOn(ctx))),
                          Text(
                            readable[f.uri] == true ? 'Watched for new books' : 'TomeVoice can no longer read it',
                            style: readable[f.uri] == true
                                ? faint
                                : Skin.ui(size: 13, weight: FontWeight.w500, color: Skin.dangerOn(ctx)),
                          ),
                        ],
                      ),
                    ),
                    if (readable[f.uri] != true)
                      TextButton(onPressed: () => Navigator.pop(ctx, ('again', f)), child: const Text('Pick again')),
                    TextButton(onPressed: () => Navigator.pop(ctx, ('remove', f)), child: const Text('Remove')),
                  ],
                ),
              ),
            SheetAction(
              icon: Icons.create_new_folder_outlined,
              label: 'Add a folder',
              detail: 'Android lets you pick a folder inside Download, not Download itself',
              onTap: () => Navigator.pop(ctx, ('add', null)),
            ),
            const SizedBox(height: Gap.s),
          ],
        ),
      );
    },
  );
  if (pick == null || !context.mounted) return;
  switch (pick) {
    case ('add', _):
      await BookFolders.pickAndOffer(context, store);
    case ('again', final f?):
      await BookFolders.pickAndOffer(context, store, replacing: f);
    case ('remove', final f?):
      await BookFolders.remove(store, f);
      if (context.mounted) {
        showSnack(context, '${f.name} is no longer watched. Its books stay in your library.', long: true);
      }
    default:
  }
}
