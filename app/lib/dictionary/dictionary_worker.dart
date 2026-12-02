import 'dart:async';
import 'dart:isolate';

import 'lookup.dart';
import 'stardict.dart';

/// One dictionary's entry for a word, as the worker sends it back: the
/// folder of the dictionary it is from, its word, and its fields.
typedef WorkerHit = ({String dir, String headword, bool close, List<DictField> fields});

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
  Future<Object?> _ask(Object request) async {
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

  /// Open the dictionaries in [dirs] ahead of a look-up.
  Future<void> open(List<String> dirs) => _ask(('open', dirs, ''));

  /// Each of [dirs]' entries for [word], in the order of [dirs].
  Future<List<WorkerHit>> lookUp(List<String> dirs, String word) async {
    final answer = await _ask(('look', dirs, word));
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
      final (op, dirs, word) = m[1] as (String, List<String>, String);
      try {
        final dicts = await Future.wait([for (final d in dirs) dictionary(d)]);
        if (op != 'look') {
          reply.send([id, null]);
          return;
        }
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
        reply.send([id, out]);
      } on Object {
        reply.send([id, const <WorkerHit>[]]);
      }
    });
  });
}
