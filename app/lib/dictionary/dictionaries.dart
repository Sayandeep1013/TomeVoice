import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../safe_file.dart';
import 'dictionary_import.dart';
import 'lookup.dart';
import 'stardict.dart';

export 'lookup.dart';

/// A dictionary the reader added: its folder under `dictionaries/`, its
/// name, how many words it has, and whether look-ups use it.
@immutable
class DictionaryEntry {
  const DictionaryEntry({required this.id, required this.name, required this.words, this.enabled = true, this.present = true});

  final String id;
  final String name;
  final int words;
  final bool enabled;

  /// Whether its files are on this phone. A restored backup lists the
  /// dictionaries it was made with, but does not carry them.
  final bool present;

  DictionaryEntry copyWith({bool? enabled, bool? present}) =>
      DictionaryEntry(id: id, name: name, words: words, enabled: enabled ?? this.enabled, present: present ?? this.present);

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'words': words, 'on': enabled};

  static DictionaryEntry? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String) return null;
    return DictionaryEntry(
      id: j['id'] as String,
      name: j['name'] as String? ?? j['id'] as String,
      words: (j['words'] as num?)?.toInt() ?? 0,
      enabled: j['on'] != false,
    );
  }
}

/// One dictionary's answer for a word: the entry's own word, its fields,
/// and whether it is only near the word asked ([close]: one that starts
/// the same, the word itself not being in it).
@immutable
class DictionaryHit {
  const DictionaryHit({required this.dictionary, required this.headword, required this.fields, this.close = false});

  final String dictionary;
  final String headword;
  final List<DictField> fields;
  final bool close;
}

/// The reader's StarDict dictionaries, kept in `dictionaries/` in the
/// library's folder, a folder each, and the list of them (their order,
/// and which are on) in `dictionaries.json` beside it.
///
/// The folder stays on this phone: a backup does not carry it (backup.dart,
/// keptOnPhone), as it leaves out the voices; dictionaries run to hundreds
/// of megabytes, and are the reader's own files to add again. The list
/// is in the backup, so a restore on a new phone names what to add again.
class Dictionaries {
  Dictionaries._();

  static final instance = Dictionaries._();

  /// The folder in the library's: never in a backup.
  static const folder = 'dictionaries';

  /// The list, in the library's folder: in a backup.
  static const listFile = 'dictionaries.json';

  /// Bumped on every change to the list.
  final changes = ValueNotifier<int>(0);

  Directory? _root;
  List<DictionaryEntry> _list = const [];

  /// Each dictionary opened, or being opened, by id.
  final _open = <String, Future<StarDict?>>{};

  @visibleForTesting
  void reset() {
    _root = null;
    _list = const [];
    _open.clear();
    changes.value++;
  }

  String? get _dir => _root == null ? null : '${_root!.path}/$folder';

  /// Every dictionary in the reader's order.
  List<DictionaryEntry> get all => _list;

  /// The ones look-ups use, in order.
  List<DictionaryEntry> get enabled => [for (final d in _list) if (d.enabled && d.present) d];

  bool get hasAny => _list.any((d) => d.present);

  /// Read the list in library folder [root]. A dictionary in the folder but
  /// not on the list (the list restored from an older backup) is added to
  /// its end; one on the list whose folder is gone stays, as not present.
  Future<void> attach(Directory root) async {
    _root = root;
    _open.clear();
    final listed = <DictionaryEntry>[];
    final file = File('${root.path}/$listFile');
    try {
      if (await file.exists()) {
        final raw = jsonDecode(await file.readAsString());
        if (raw is Map && raw['dictionaries'] is List) {
          for (final j in raw['dictionaries'] as List) {
            final d = DictionaryEntry.fromJson(j);
            if (d != null && !listed.any((x) => x.id == d.id)) listed.add(d);
          }
        }
      }
    } on Object {
      await setAside(file);
    }
    final dir = Directory(_dir!);
    final here = <String>{};
    if (await dir.exists()) {
      await for (final e in dir.list()) {
        final name = e.uri.pathSegments.where((s) => s.isNotEmpty).last;
        if (e is! Directory) continue;
        if (name.startsWith('.')) {
          // An import the app was stopped in: begun again from the files.
          try {
            await e.delete(recursive: true);
          } on FileSystemException {
            // Tried again next start.
          }
        } else if (await File('${e.path}/dict.ifo').exists()) {
          here.add(name);
        }
      }
    }
    final next = [for (final d in listed) d.copyWith(present: here.contains(d.id))];
    for (final id in here) {
      if (next.any((d) => d.id == id)) continue;
      try {
        final info = StarDictInfo.parse(await File('$_dir/$id/dict.ifo').readAsString(encoding: const Utf8Codec(allowMalformed: true)));
        next.add(DictionaryEntry(id: id, name: info.name, words: info.wordCount));
      } on Object {
        // Not a dictionary after all.
      }
    }
    _list = next;
    changes.value++;
  }

  Future<void> _save() async {
    final root = _root;
    changes.value++;
    if (root == null) return;
    await writeSafely(
      File('${root.path}/$listFile'),
      jsonEncode({'dictionaries': [for (final d in _list) d.toJson()]}),
    );
  }

  /// Take in the dictionaries in [files] (picked from the phone: moved into
  /// place, not copied), in a background isolate. Added at the end, on.
  Future<DictionaryImport> add(List<({String path, String name})> files) async {
    final dir = _dir;
    if (dir == null) return const DictionaryImport([], ['The library is not open yet.']);
    final result = await _importApart(files, dir);
    final added = <ImportedDictionary>[];
    final problems = [...result.problems];
    for (final d in result.added) {
      // The same dictionary again: the new copy is let go.
      final same = _list.where((x) => x.present && x.name == d.name && x.words == d.words).firstOrNull;
      if (same != null) {
        await _deleteFolder(d.id);
        problems.add('"${d.name}" is already here.');
        continue;
      }
      // Added again after a restore that listed it: it takes its old place.
      final missing = _list.indexWhere((x) => !x.present && x.name == d.name);
      final entry = DictionaryEntry(id: d.id, name: d.name, words: d.words);
      if (missing >= 0) {
        _list = [..._list]..[missing] = entry.copyWith(enabled: _list[missing].enabled);
      } else {
        _list = [..._list, entry];
      }
      added.add(d);
    }
    await _save();
    return DictionaryImport(added, problems);
  }

  Future<void> setEnabled(String id, bool on) async {
    _list = [for (final d in _list) d.id == id ? d.copyWith(enabled: on) : d];
    await _save();
  }

  /// Move the dictionary at [from] to [to] (indices of [all], [to] taken
  /// after it is lifted out).
  Future<void> move(int from, int to) async {
    if (from < 0 || from >= _list.length) return;
    final next = [..._list];
    final d = next.removeAt(from);
    next.insert(to.clamp(0, next.length), d);
    _list = next;
    await _save();
  }

  /// Forget the dictionary [id], and delete its files.
  Future<void> remove(String id) async {
    _list = [for (final d in _list) if (d.id != id) d];
    _open.remove(id);
    await _deleteFolder(id);
    await _save();
  }

  Future<void> _deleteFolder(String id) async {
    final dir = _dir;
    if (dir == null || id.isEmpty || id.contains('/') || id.contains(r'\') || id.startsWith('.')) return;
    final d = Directory('$dir/$id');
    if (await d.exists()) await d.delete(recursive: true);
  }

  /// [id] opened: its word lists read in a background isolate (a 100,000
  /// word dictionary, a few megabytes, in a fraction of a second), then
  /// kept. Null when it cannot be read.
  Future<StarDict?> _opened(String id) => _open[id] ??= () async {
        final path = '$_dir/$id';
        try {
          final files = await _readApart(path);
          return await files.open();
        } on Object {
          return null;
        }
      }();

  /// Open the dictionaries look-ups use, ahead of the first (a word held
  /// on the page: Look up may be next).
  Future<void> warm() async {
    if (_dir == null) return;
    await Future.wait([for (final d in enabled) _opened(d.id)]);
  }

  /// Every enabled dictionary's entries for [word], in the reader's order of
  /// dictionaries. An entry that cannot be read is passed over.
  Future<List<DictionaryHit>> lookUp(String word) async {
    if (_dir == null) return const [];
    final out = <DictionaryHit>[];
    final ds = enabled;
    final opened = await Future.wait([for (final d in ds) _opened(d.id)]);
    for (var k = 0; k < ds.length; k++) {
      final dict = opened[k];
      if (dict == null) continue;
      for (final f in findEntries(dict, word)) {
        try {
          final e = await dict.entry(f.entry);
          out.add(DictionaryHit(dictionary: ds[k].name, headword: e.word, fields: e.fields, close: f.close));
        } on Object {
          // A damaged entry: the others still show.
        }
      }
    }
    return out;
  }
}

// Top-level, so the isolates are handed only what they name (a closure in a
// method would carry the object, and all it holds, with it).
Future<DictionaryImport> _importApart(List<({String path, String name})> files, String dir) =>
    Isolate.run(() => importDictionaries(files, dir, move: true));

Future<StarDictFiles> _readApart(String path) => Isolate.run(() => StarDictFiles.read(path));
