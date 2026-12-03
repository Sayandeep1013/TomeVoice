import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../safe_file.dart';
import 'lookup.dart';

/// A word in My words: as the reader wrote it, what they wrote it means,
/// when it was added, and when it was last changed.
@immutable
class MyWord {
  const MyWord({required this.word, required this.meaning, required this.added, this.edited});

  final String word;
  final String meaning;
  final DateTime added;
  final DateTime? edited;

  String get key => keyOf(word);

  /// One word whatever its capitals: "Run" and "run" are the same.
  static String keyOf(String w) => tidyWord(w).toLowerCase();

  /// When it was last written: changed, else added.
  DateTime get written => edited ?? added;

  Map<String, Object?> toJson() => {
        'word': word,
        'meaning': meaning,
        'added': added.toUtc().toIso8601String(),
        if (edited != null) 'edited': edited!.toUtc().toIso8601String(),
      };

  /// Null for one with no word (never kept so). A word may have no meaning
  /// yet: the reader keeps it to write one later.
  static MyWord? fromJson(Object? j) {
    if (j is! Map || j['word'] is! String) return null;
    final word = tidyWord(j['word'] as String);
    final meaning = (j['meaning'] is String ? j['meaning'] as String : '').trim();
    if (word.isEmpty) return null;
    return MyWord(
      word: word,
      meaning: meaning,
      added: DateTime.tryParse('${j['added']}')?.toUtc() ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      edited: DateTime.tryParse('${j['edited'] ?? ''}')?.toUtc(),
    );
  }
}

/// [raw] as a word for My words: no spaces round it, and one space where
/// there were several.
String tidyWord(String raw) => raw.trim().replaceAll(RegExp(r'\s+'), ' ');

/// [mine] with [theirs] added under it, a blank line between, when it says
/// something [mine] does not already (whatever its spaces and capitals).
String joinMeanings(String mine, String theirs) {
  final a = mine.trim();
  final b = theirs.trim();
  String flat(String s) => s.replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  if (b.isEmpty || flat(a).contains(flat(b))) return a;
  if (a.isEmpty) return b;
  return '$a\n\n$b';
}

/// My words: the reader's own dictionary, the words they add and what they
/// say each means. Always there (it cannot be removed, only turned off in
/// Settings > Dictionaries), and in `my_words.json` in the library's folder,
/// so a backup carries it (unlike the StarDict dictionaries' files).
///
/// It is small and read whole, so look-ups in it are done here, not in the
/// dictionaries' worker isolate.
class MyWords {
  MyWords._();

  static final instance = MyWords._();

  /// Its file, in the library's folder: in a backup.
  static const fileName = 'my_words.json';

  /// Its id in the list of dictionaries: no StarDict folder is named so
  /// (dictionary_import.dart makes them of letters, numbers and dashes).
  static const id = '~my-words';

  static const name = 'My words';

  /// Bumped on every change.
  final changes = ValueNotifier<int>(0);

  File? _file;
  final Map<String, MyWord> _words = {};

  /// Forgotten, as with no library open: for tests, through
  /// Dictionaries.reset.
  void reset() {
    _file = null;
    _words.clear();
    changes.value++;
  }

  Future<void> attach(Directory root) async {
    _file = File('${root.path}/$fileName');
    _words.clear();
    try {
      if (await _file!.exists()) {
        final raw = jsonDecode(await _file!.readAsString());
        if (raw is Map && raw['words'] is List) {
          for (final j in raw['words'] as List) {
            final w = MyWord.fromJson(j);
            if (w != null) _words[w.key] = w;
          }
        }
      }
    } on Object {
      // A list that cannot be read is started afresh, the old one set
      // aside, never written over.
      await setAside(_file);
    }
    changes.value++;
  }

  int get count => _words.length;

  /// Every word, A to Z whatever the capitals.
  List<MyWord> get all => _words.values.toList()..sort((a, b) => a.key.compareTo(b.key));

  MyWord? byWord(String w) => _words[MyWord.keyOf(w)];

  /// The word [word] as Look up finds it: as written (its punctuation
  /// gone, in any capitals), else a form it may come from ("running":
  /// "run"). None, or one.
  MyWord? find(String word) {
    final forms = lookupForms(word);
    for (final f in [...forms.asWritten, ...forms.stems]) {
      final w = _words[MyWord.keyOf(f)];
      if (w != null) return w;
    }
    return null;
  }

  /// When [word] is not here, up to [max] words near it, as a StarDict
  /// dictionary offers them (lookup.dart's findEntries): words that start as
  /// it does, its end cut back a letter at a time, never to less than most
  /// of it. None when it is here, or nothing is near.
  List<MyWord> near(String word, {int max = 3}) {
    if (find(word) != null) return const [];
    final forms = lookupForms(word);
    if (forms.asWritten.isEmpty) return const [];
    final lower = forms.asWritten.last.toLowerCase();
    final shortest = lower.length <= 3 ? lower.length : (lower.length * 0.6).ceil().clamp(3, lower.length);
    for (var n = lower.length; n >= shortest; n--) {
      final found = startingWith(lower.substring(0, n), max: max);
      if (found.isNotEmpty) return found;
    }
    return const [];
  }

  /// Up to [max] words that start with [text], whatever their capitals, A to Z.
  List<MyWord> startingWith(String text, {int max = 100}) {
    final t = tidyWord(text).toLowerCase();
    if (t.isEmpty) return const [];
    return [for (final w in all) if (w.key.startsWith(t)) w].take(max).toList();
  }

  /// Whether [word] would be a second one of a word already here (in any
  /// capitals), [was] being the word being changed, if one is.
  bool taken(String word, {String? was}) {
    final other = _words[MyWord.keyOf(word)];
    return other != null && (was == null || other.key != MyWord.keyOf(was));
  }

  /// Keep [word] meaning [meaning] (which may be empty, to write later):
  /// added, or, for [was] (the word as it was before an edit), changed.
  /// Null, and nothing changed, when there is no word, or it is another
  /// word already here: that one is edited, not added twice.
  Future<MyWord?> put({required String word, required String meaning, String? was, DateTime? now}) async {
    final w = tidyWord(word);
    final m = meaning.trim();
    if (w.isEmpty || taken(w, was: was)) return null;
    final t = (now ?? DateTime.now()).toUtc();
    final old = was == null ? null : _words[MyWord.keyOf(was)];
    final MyWord next;
    if (old != null) {
      next = MyWord(word: w, meaning: m, added: old.added, edited: t);
    } else {
      next = MyWord(word: w, meaning: m, added: t);
    }
    if (old != null) _words.remove(old.key);
    _words[next.key] = next;
    await _save();
    return next;
  }

  /// Take [word] out. What it was, for Undo; null when it was not here.
  Future<MyWord?> remove(String word) async {
    final gone = _words.remove(MyWord.keyOf(word));
    if (gone != null) await _save();
    return gone;
  }

  /// Put [w] back as it was (Undo after a removal).
  Future<void> restore(MyWord w) async {
    _words[w.key] = w;
    await _save();
  }

  Future<void> _save() async {
    changes.value++;
    final f = _file;
    if (f == null) return;
    await writeSafely(
      f,
      jsonEncode({
        'version': 1,
        'words': [for (final w in all) w.toJson()],
      }),
    );
  }
}
