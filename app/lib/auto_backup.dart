import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import 'backup.dart';
import 'folders.dart';
import 'library_store.dart';
import 'prefs.dart';
import 'premium_store.dart';
import 'safe_file.dart' show RestoreGate;
import 'speech_service.dart';

/// How often the library backs itself up into the folder the reader picked.
enum BackupEvery {
  off('Off', Duration.zero),
  daily('Daily', Duration(hours: 20)),
  weekly('Weekly', Duration(days: 6, hours: 20));

  const BackupEvery(this.label, this.gap);
  final String label;

  /// The least time between two backups: a little under the day or week,
  /// so a phone opened at about the same time each day backs up each day.
  final Duration gap;

  static BackupEvery byName(String? name) => values.where((e) => e.name == name).firstOrNull ?? off;
}

/// Automatic backups are named apart from the ones saved by hand, which
/// are never deleted to make room.
const autoBackupPrefix = 'TomeVoice-auto-backup-';

/// How many automatic backups are kept in the folder.
const autoBackupsKept = 5;

/// "TomeVoice-auto-backup-2026-10-30-0915.zip": in date order by name.
String autoBackupName(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '$autoBackupPrefix${t.year}-${two(t.month)}-${two(t.day)}-${two(t.hour)}${two(t.minute)}.zip';
}

/// Whether a backup is due at [now], the last having been made at [last].
bool backupDue(BackupEvery every, DateTime? last, DateTime now) {
  if (every == BackupEvery.off) return false;
  if (last == null || last.isAfter(now)) return true;
  return now.difference(last) >= every.gap;
}

/// The automatic backups in [files] beyond the newest [keep]; anything
/// else in the folder is left alone.
List<FolderFile> backupsToPrune(List<FolderFile> files, {int keep = autoBackupsKept}) {
  final ours = [
    for (final f in files)
      if (f.name.startsWith(autoBackupPrefix) && f.name.toLowerCase().endsWith('.zip')) f,
  ]..sort((a, b) {
      final byName = b.name.compareTo(a.name);
      return byName != 0 ? byName : b.modified.compareTo(a.modified);
    });
  return ours.length <= keep ? const [] : ours.sublist(keep);
}

/// What an automatic backup leaves out of a library with a secret shelf the
/// reader has not let in (ListeningPrefs.backupSecret): the shelf, its
/// books' folders, and all of its books in each file at the library's top,
/// which goes in written again without them ([swapped]: the library's list,
/// the quotes as a shut shelf shows them, the stats, settings and the
/// rest). The copies kept of files that could not be read stay out whole:
/// anything may be in them. Null when there is no secret shelf.
Future<({List<String> leaveOut, Map<String, String> swapped, int books})?> secretLeftOut(LibraryStore store) async {
  final all = await store.index(all: true);
  if (!all.categories.any((c) => c.secret)) return null;
  final shown = all.withoutSecret();
  final kept = {for (final e in shown.entries) e.id};
  final ids = {for (final e in all.entries) if (!kept.contains(e.id)) e.id};
  final leaveOut = [for (final id in ids) 'books/$id/'];
  final swapped = <String, String>{
    'library.json': jsonEncode({
      'categories': [for (final c in shown.categories) c.toJson()],
      'defaultCategory': shown.defaultCategory,
      'books': [for (final e in shown.entries) e.toJson()],
    }),
  };
  await for (final f in store.root.list()) {
    final name = f.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    if (f is! File || name.startsWith('.') || swapped.containsKey(name)) continue;
    if (name.endsWith('.broken')) {
      leaveOut.add(name);
      continue;
    }
    if (!name.endsWith('.json')) continue;
    final Object? json;
    try {
      json = jsonDecode(await f.readAsString());
    } on Object {
      // Not JSON: nothing here writes one that names a book.
      continue;
    }
    final without = name == 'marks.json' && json is List
        // None of a secret book, nor of a book gone that may have been one
        // (as Saved shows them while a shelf is shut).
        ? [
            for (final m in json)
              if (m is! Map || kept.contains(m['book']) || (!ids.contains(m['book']) && m['left'] != null)) m,
          ]
        : _without(json, ids);
    if (!identical(without, json)) swapped[name] = jsonEncode(without);
  }
  return (leaveOut: leaveOut, swapped: swapped, books: shown.entries.length);
}

/// [json] with each of [ids] taken out, or [json] itself when it names none:
/// what is keyed by one, or by a path into its folder (a cover's), and what
/// is one, or an object naming one in a field of its own (a quote's book,
/// a download's).
Object? _without(Object? json, Set<String> ids) {
  bool names(Object? v) => v is String && (ids.contains(v) || ids.any((id) => v.contains('/books/$id/')));
  bool tells(Object? v) => names(v) || (v is Map && v.values.any(names));
  var changed = false;
  if (json is Map) {
    final out = <String, Object?>{};
    json.forEach((k, v) {
      if (names(k) || tells(v)) {
        changed = true;
        return;
      }
      final w = _without(v, ids);
      changed |= !identical(w, v);
      out['$k'] = w;
    });
    return changed ? out : json;
  }
  if (json is List) {
    final out = <Object?>[];
    for (final v in json) {
      if (tells(v)) {
        changed = true;
        continue;
      }
      final w = _without(v, ids);
      changed |= !identical(w, v);
      out.add(w);
    }
    return changed ? out : json;
  }
  return json;
}

/// Backs the library up when one is due: on opening the app, and on coming
/// back to it. Uses the backup writer Settings > Back up library uses,
/// without downloaded chapters unless the reader asked for them.
class AutoBackup {
  AutoBackup._();

  /// What went wrong last time, for Settings; null when it went well.
  static final problem = ValueNotifier<String?>(null);

  /// Set while a backup is being written.
  static final running = ValueNotifier<bool>(false);

  static AppLifecycleListener? _lifecycle;

  static ListeningPrefs get _prefs => ListeningPrefs.loaded ?? ListeningPrefs.memory;

  /// Once the backup being written, if there is one, is done.
  static Future<void> idle() {
    if (!running.value) return Future.value();
    final done = Completer<void>();
    void heard() {
      if (running.value) return;
      running.removeListener(heard);
      done.complete();
    }

    running.addListener(heard);
    return done.future;
  }

  /// Check a moment after the app opens (once the shelf is up and quiet),
  /// and whenever it comes back. Not in widget tests, which have no folder.
  static void start(LibraryStore store, {Duration after = const Duration(seconds: 10)}) {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    Future<void>.delayed(after, () => runIfDue(store));
    _lifecycle ??= AppLifecycleListener(onResume: () => unawaited(runIfDue(store)));
  }

  /// A backup, if one is due and a folder has been picked.
  static Future<bool> runIfDue(LibraryStore store, {DateTime? now, Folders folders = const Folders()}) async {
    // Never of a library being restored (see RestoreGate).
    if (RestoreGate.shut || !Premium.instance.owned) return false;
    final p = _prefs;
    final at = now ?? DateTime.now();
    if (!backupDue(BackupEvery.byName(p.backupEvery), p.lastBackup, at)) return false;
    return backUpNow(store, now: at, folders: folders);
  }

  /// Back up into the picked folder now, keeping the newest few. False,
  /// with [problem] saying why, when it could not.
  static Future<bool> backUpNow(LibraryStore store, {DateTime? now, Folders folders = const Folders()}) async {
    if (running.value || RestoreGate.shut) return false;
    final p = _prefs;
    final folder = p.backupFolder;
    if (folder == null) {
      problem.value = 'Choose a folder for the backups.';
      return false;
    }
    final at = now ?? DateTime.now();
    running.value = true;
    try {
      // The places kept in memory go into library.json first (see saveCursor).
      await store.settlePlaces();
      // A secret shelf stays out unless the reader let it in: these are made
      // unasked, and whoever has one can open every book in it.
      final out = p.backupSecret ? null : await secretLeftOut(store);
      final info = BackupInfo(
        format: backupFormat,
        created: at,
        root: store.root.path,
        // Counted as a backup saved by hand counts them.
        books: out?.books ?? (await store.list()).length,
        chapters: p.backupChapters,
        appVersion: await const SpeechService().appVersion(),
      );
      await folders.backUp(
        folder,
        name: autoBackupName(at),
        manifest: jsonEncode(info.toJson()),
        includeChapters: p.backupChapters,
        leaveOut: out?.leaveOut ?? const [],
        swapped: out?.swapped ?? const {},
      );
      // Room for the next: the oldest automatic ones go.
      try {
        for (final old in backupsToPrune(await folders.list(folder))) {
          await folders.delete(folder, old.id);
        }
      } on PlatformException {
        // Kept until the next backup tries again.
      }
      p.lastBackup = at;
      p.save();
      problem.value = null;
      return true;
    } on PlatformException catch (e) {
      problem.value = e.code == 'FOLDER'
          ? 'TomeVoice can no longer write to ${folder.name}. Choose the folder again.'
          : 'The last backup failed: ${e.message ?? e.code}';
      return false;
    } on Object catch (e) {
      problem.value = 'The last backup failed: $e';
      return false;
    } finally {
      running.value = false;
    }
  }
}
