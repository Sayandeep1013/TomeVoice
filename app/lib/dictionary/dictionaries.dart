import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/widgets.dart';

import '../safe_file.dart';
import 'dictionary_import.dart';
import 'dictionary_worker.dart';
import 'stardict.dart';

export 'lookup.dart';

/// What a look-up has to look in.
enum DictionaryState {
  /// None added.
  none,

  /// Listed (by a restored backup) but none of their files on this phone.
  notHere,

  /// Here, and all turned off.
  allOff,

  /// One or more to look in.
  ready,
}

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

/// A word in one of the reader's dictionaries, as a list of them shows it
/// (its entry not read yet): the dictionary's id and name, the entry's
/// number in it, its word, and whether it is the word asked (or a form it
/// comes from) rather than one that only starts as it does.
@immutable
class DictionaryWord {
  const DictionaryWord({
    required this.dictionaryId,
    required this.dictionary,
    required this.entry,
    required this.headword,
    this.exact = false,
  });

  final String dictionaryId;
  final String dictionary;
  final int entry;
  final String headword;
  final bool exact;
}

/// A page of one dictionary's words, in its order: how many words it has in
/// all, where the next page starts, and the words.
typedef DictionaryPage = ({int total, int next, List<DictionaryWord> words});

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

  /// Holds the dictionaries open, and looks words up in them.
  final _worker = DictionaryWorker();
  late final _pressure = _Pressure(release);
  var _watching = false;

  @visibleForTesting
  void reset() {
    _root = null;
    _list = const [];
    release();
    changes.value++;
  }

  String? get _dir => _root == null ? null : '${_root!.path}/$folder';

  /// Every dictionary in the reader's order.
  List<DictionaryEntry> get all => _list;

  /// The ones look-ups use, in order.
  List<DictionaryEntry> get enabled => [for (final d in _list) if (d.enabled && d.present) d];

  bool get hasAny => _list.any((d) => d.present);

  /// What a look-up has to look in.
  DictionaryState get state {
    if (enabled.isNotEmpty) return DictionaryState.ready;
    if (hasAny) return DictionaryState.allOff;
    if (_list.isNotEmpty) return DictionaryState.notHere;
    return DictionaryState.none;
  }

  /// Read the list in library folder [root]. A dictionary in the folder but
  /// not on the list (the list restored from an older backup) is added to
  /// its end; one on the list whose folder is gone stays, as not present.
  Future<void> attach(Directory root) async {
    _root = root;
    release();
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
    // Its files are let go before they are deleted.
    release();
    await _deleteFolder(id);
    await _save();
  }

  Future<void> _deleteFolder(String id) async {
    final dir = _dir;
    if (dir == null || id.isEmpty || id.contains('/') || id.contains(r'\') || id.startsWith('.')) return;
    final d = Directory('$dir/$id');
    if (await d.exists()) await d.delete(recursive: true);
  }

  /// Let the dictionaries held open go (their word lists are a few MB
  /// each): when the reader closes, and when Android says memory is low.
  /// The next look-up opens them again.
  void release() {
    _worker.stop();
    if (_watching) {
      WidgetsBinding.instance.removeObserver(_pressure);
      _watching = false;
    }
  }

  void _watchMemory() {
    if (_watching) return;
    try {
      WidgetsBinding.instance.addObserver(_pressure);
      _watching = true;
    } on Object {
      // No binding (a plain test): nothing tells of memory.
    }
  }

  List<DictionaryEntry> _forLookUp() => _dir == null ? const [] : enabled;

  /// Open the dictionaries look-ups use, ahead of the first (a word held
  /// on the page: Look up may be next), in the worker.
  Future<void> warm() async {
    final ds = _forLookUp();
    if (ds.isEmpty) return;
    _watchMemory();
    await _worker.open([for (final d in ds) '$_dir/${d.id}']);
  }

  /// Every enabled dictionary's entries for [word], in the reader's order of
  /// dictionaries, found, read and parsed in the worker isolate. An entry
  /// that cannot be read is passed over.
  Future<List<DictionaryHit>> lookUp(String word) async {
    final ds = _forLookUp();
    if (ds.isEmpty) return const [];
    _watchMemory();
    final names = {for (final d in ds) '$_dir/${d.id}': d.name};
    final hits = await _worker.lookUp(names.keys.toList(), word);
    return [
      for (final h in hits)
        DictionaryHit(dictionary: names[h.dir] ?? '', headword: h.headword, fields: h.fields, close: h.close),
    ];
  }

  /// The words of dictionary [d] from place [from] in its order, [count]
  /// of them, for going through it from A to Z. On or off, it is read.
  Future<DictionaryPage> browse(DictionaryEntry d, {int from = 0, int count = 100}) async {
    final dir = _dir;
    if (dir == null || !d.present) return (total: 0, next: from, words: const <DictionaryWord>[]);
    _watchMemory();
    final page = await _worker.list('$dir/${d.id}', from, count);
    return (
      total: page.total,
      next: page.next,
      words: [
        for (final w in page.words) DictionaryWord(dictionaryId: d.id, dictionary: d.name, entry: w.entry, headword: w.word),
      ],
    );
  }

  /// Up to [max] words of dictionary [d] that start with [text], whatever
  /// their capitals (A to Z), in its order.
  Future<List<DictionaryWord>> startingWith(DictionaryEntry d, String text, {int max = 100}) async {
    final dir = _dir;
    if (dir == null || !d.present || text.trim().isEmpty) return const [];
    _watchMemory();
    final found = await _worker.startingWith(['$dir/${d.id}'], text, max: max);
    return [for (final w in found) DictionaryWord(dictionaryId: d.id, dictionary: d.name, entry: w.entry, headword: w.word)];
  }

  /// [text] in every enabled dictionary, in the reader's order: in each,
  /// first its entries for the word itself, found as [lookUp] finds them
  /// (a form it comes from too: "running" finds "run"), then up to [max]
  /// words that start with it.
  Future<List<DictionaryWord>> search(String text, {int max = 20}) async {
    final ds = _forLookUp();
    if (ds.isEmpty || text.trim().isEmpty) return const [];
    _watchMemory();
    final byDir = {for (final d in ds) '$_dir/${d.id}': d};
    final found = await _worker.startingWith(byDir.keys.toList(), text, max: max, exact: true);
    return [
      for (final w in found)
        if (byDir[w.dir] case final d?)
          DictionaryWord(dictionaryId: d.id, dictionary: d.name, entry: w.entry, headword: w.word, exact: w.exact),
    ];
  }

  /// [word]'s entry read whole, with every other entry its dictionary has
  /// for exactly the same word.
  Future<List<DictionaryHit>> entries(DictionaryWord word) async {
    final dir = _dir;
    final d = _list.where((x) => x.id == word.dictionaryId && x.present).firstOrNull;
    if (dir == null || d == null) return const [];
    _watchMemory();
    final hits = await _worker.entries('$dir/${d.id}', word.entry);
    return [for (final h in hits) DictionaryHit(dictionary: d.name, headword: h.headword, fields: h.fields)];
  }
}

class _Pressure with WidgetsBindingObserver {
  _Pressure(this.onLow);

  final VoidCallback onLow;

  @override
  void didHaveMemoryPressure() => onLow();
}

// Top-level, so the isolates are handed only what they name (a closure in a
// method would carry the object, and all it holds, with it).
Future<DictionaryImport> _importApart(List<({String path, String name})> files, String dir) =>
    Isolate.run(() => importDictionaries(files, dir, move: true));
