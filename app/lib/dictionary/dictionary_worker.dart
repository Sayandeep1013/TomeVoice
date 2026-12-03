import 'dart:async';
import 'dart:isolate';

import 'lookup.dart';
import 'stardict.dart';

/// One dictionary's entry for a word, as the worker sends it back: the
/// folder of the dictionary it is from, its word, and its fields.
typedef WorkerHit = ({String dir, String headword, bool close, List<DictField> fields});

/// A word of a dictionary, as the worker lists it (no entry read): the
/// folder of the dictionary, the entry's number, its word, and whether it
/// is the word asked (or a form it comes from) rather than one that only
/// starts as it does.
typedef WorkerWord = ({String dir, int entry, String word, bool exact});

/// A page of a dictionary's words, in its order: how many it has in all,
/// where the next page starts, and the words (each written once).
typedef WorkerPage = ({int total, int next, List<WorkerWord> words});

/// What the worker is asked: what to do, in which dictionaries' folders,
/// for which word, and two numbers (a place and a count, or an entry).
typedef _Request = (String op, List<String> dirs, String word, int a, int b);

/// A long-lived isolate that holds the dictionaries open and does every
/// look-up whole: the word lists read, searched, the entries read from the
/// .dict, a dictzip's chunks inflated and the fields parsed, all off the UI
/// isolate. [stop] lets the isolate go, and every dictionary it held with
/// it; the next look-up starts another.
class DictionaryWorker {
  Isolate? _isolate;
  ReceivePort? _inbox;
  Completer<SendPort>? _ready;
  final _waiting = <int, Completer<Object?>>{};
  var _next = 0;

  /// Counted up by every [stop]: a request begun before one is not sent
  /// to the isolate it stopped.
  var _generation = 0;

  /// Whether an isolate is running, or starting.
  bool get running => _ready != null;

  Future<SendPort> _start() {
    final was = _ready;
    if (was != null) return was.future;
    final ready = _ready = Completer<SendPort>();
    final inbox = _inbox = ReceivePort();
    inbox.listen((m) {
      if (m is SendPort) {
        if (!ready.isCompleted) ready.complete(m);
      } else if (m is List && m.length == 2 && m[0] is int) {
        _waiting.remove(m[0])?.complete(m[1]);
      }
    });
    unawaited(Isolate.spawn(_serve, inbox.sendPort, debugName: 'dictionaries').then((isolate) {
      // Stopped while it started: it goes at once.
      if (_inbox != inbox) {
        isolate.kill(priority: Isolate.immediate);
      } else {
        _isolate = isolate;
      }
    }, onError: (Object e) {
      if (!ready.isCompleted) ready.completeError(e);
    }));
    return ready.future;
  }

  /// What the worker answers to [request]; null when it was stopped first,
  /// or could not start.
  Future<Object?> _ask(_Request request) async {
    final generation = _generation;
    final SendPort port;
    try {
      port = await _start();
    } on Object {
      if (generation == _generation) stop();
      return null;
    }
    // Stopped while it waited for the isolate.
    if (generation != _generation) return null;
    final id = _next++;
    final answer = Completer<Object?>();
    _waiting[id] = answer;
    port.send([id, request]);
    return answer.future;
  }

  /// [_ask], asked again once when the isolate was let go before it
  /// answered (memory ran low while a list was open): a list never shows
  /// "nothing" only because of that.
  Future<Object?> _askSure(_Request request) async => await _ask(request) ?? await _ask(request);

  /// Open the dictionaries in [dirs] ahead of a look-up.
  Future<void> open(List<String> dirs) => _ask(('open', dirs, '', 0, 0));

  /// Each of [dirs]' entries for [word], in the order of [dirs].
  Future<List<WorkerHit>> lookUp(List<String> dirs, String word) async {
    final answer = await _ask(('look', dirs, word, 0, 0));
    return answer is List ? answer.cast<WorkerHit>() : const [];
  }

  /// The words of the dictionary in [dir] from place [from] in its order,
  /// [count] of them (fewer where one is written twice in a row).
  Future<WorkerPage> list(String dir, int from, int count) async {
    final answer = await _askSure(('list', [dir], '', from, count));
    return answer is WorkerPage ? answer : (total: 0, next: from, words: const <WorkerWord>[]);
  }

  /// Up to [max] words of each of [dirs] that start with [text], in the
  /// order of [dirs]. With [exact], each dictionary's entries for [text]
  /// itself come first, found as a look-up finds them (whatever the
  /// capitals, or a form it comes from: "running" finds "run").
  Future<List<WorkerWord>> startingWith(List<String> dirs, String text, {int max = 100, bool exact = false}) async {
    final answer = await _askSure((exact ? 'search' : 'prefix', dirs, text, max, 0));
    return answer is List ? answer.cast<WorkerWord>() : const [];
  }

  /// The entry [entry] of the dictionary in [dir], read whole, with every
  /// other entry it has for exactly the same word.
  Future<List<WorkerHit>> entries(String dir, int entry) async {
    final answer = await _askSure(('entry', [dir], '', entry, 0));
    return answer is List ? answer.cast<WorkerHit>() : const [];
  }

  /// Let the isolate go, with every dictionary it holds open. A look-up
  /// waiting on it is answered with nothing.
  void stop() {
    _generation++;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _inbox?.close();
    _inbox = null;
    final ready = _ready;
    _ready = null;
    if (ready != null && !ready.isCompleted) ready.completeError(StateError('stopped'));
    // The future is let go unheard.
    ready?.future.ignore();
    for (final w in _waiting.values) {
      w.complete(null);
    }
    _waiting.clear();
  }
}

/// The worker isolate: dictionaries opened once, kept by folder, and each
/// request answered in turn (one at a time, so a file is never read by two).
void _serve(SendPort reply) {
  final inbox = ReceivePort();
  reply.send(inbox.sendPort);
  final opened = <String, Future<StarDict?>>{};
  Future<StarDict?> dictionary(String dir) =>
      opened[dir] ??= StarDict.open(dir).then<StarDict?>((d) => d, onError: (Object _) => null);
  var queue = Future<void>.value();
  inbox.listen((m) {
    queue = queue.then((_) async {
      final id = (m as List)[0] as int;
      final (op, dirs, word, a, b) = m[1] as _Request;
      Object? answer;
      try {
        final dicts = await Future.wait([for (final d in dirs) dictionary(d)]);
        answer = await _answer(op, dirs, dicts, word, a, b);
      } on Object {
        answer = op == 'list' ? (total: 0, next: a, words: const <WorkerWord>[]) : const <Object>[];
      }
      reply.send([id, answer]);
    });
  });
}

/// The worker's answer to one request, the dictionaries it names opened
/// ([dicts], null where one could not be).
Future<Object?> _answer(String op, List<String> dirs, List<StarDict?> dicts, String word, int a, int b) async {
  switch (op) {
    case 'look':
      final out = <WorkerHit>[];
      for (var k = 0; k < dirs.length; k++) {
        final dict = dicts[k];
        if (dict == null) continue;
        for (final f in findEntries(dict, word)) {
          try {
            final e = await dict.entry(f.entry);
            out.add((dir: dirs[k], headword: e.word, close: f.close, fields: e.fields));
          } on Object {
            // A damaged entry: the others still show.
          }
        }
      }
      return out;
    case 'list':
      final dict = dicts.single;
      if (dict == null) return (total: 0, next: a, words: const <WorkerWord>[]);
      final index = dict.index;
      final found = index.range(a, b);
      // A word written twice in a row (an entry each) is listed once: its
      // page shows both. The word just before the page counts too.
      final before = a > 0 ? index.range(a - 1, 1) : const <int>[];
      var last = before.isEmpty ? null : index.word(before.single);
      final words = <WorkerWord>[];
      for (final i in found) {
        final w = index.word(i);
        if (w == last) continue;
        words.add((dir: dirs.single, entry: i, word: w, exact: false));
        last = w;
      }
      return (total: index.length, next: a.clamp(0, index.length) + found.length, words: words);
    case 'prefix':
    case 'search':
      final out = <WorkerWord>[];
      for (var k = 0; k < dirs.length; k++) {
        final dict = dicts[k];
        if (dict == null) continue;
        final seen = <String>{};
        if (op == 'search') {
          for (final f in findEntries(dict, word)) {
            if (f.close) continue;
            final w = dict.index.word(f.entry);
            if (seen.add(w)) out.add((dir: dirs[k], entry: f.entry, word: w, exact: true));
          }
        }
        // One word more than asked for, when there is one, so the screen
        // can tell there are more ("More in…"): asked for more than that,
        // as a word written twice, or the exact one, is passed over.
        final want = op == 'search' ? a + 1 : a;
        var starting = 0;
        for (final i in _startingWith(dict.index, word, op == 'search' ? a * 3 + seen.length + 1 : a)) {
          if (starting >= want) break;
          final w = dict.index.word(i);
          if (seen.add(w)) {
            out.add((dir: dirs[k], entry: i, word: w, exact: false));
            starting++;
          }
        }
      }
      return out;
    case 'entry':
      final dict = dicts.single;
      if (dict == null || a < 0 || a >= dict.index.length) return const <WorkerHit>[];
      final w = dict.index.word(a);
      final out = <WorkerHit>[];
      for (final i in {a, ...dict.index.find(w).where((i) => dict.index.word(i) == w)}) {
        try {
          final e = await dict.entry(i);
          out.add((dir: dirs.single, headword: e.word, close: false, fields: e.fields));
        } on Object {
          // A damaged entry: the others still show.
        }
      }
      return out;
    default:
      // 'open': the dictionaries are open now.
      return null;
  }
}

/// Up to [max] of [index]'s entries whose words start with [text] as
/// typed; else without the spaces round it (a keyboard ends a word with
/// one); else in small letters (a keyboard's capital, in a script whose
/// capitals StarDict's order does not fold together).
List<int> _startingWith(StarIndex index, String text, int max) {
  final trimmed = text.trim();
  for (final t in {text.trimLeft(), trimmed, trimmed.toLowerCase()}) {
    if (t.isEmpty) continue;
    final found = index.startingWith(t, max: max);
    if (found.isNotEmpty) return found;
  }
  return const [];
}
