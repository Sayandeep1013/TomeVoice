import 'dart:async';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:sqlite3/sqlite3.dart' show Database, SqliteException, sqlite3;

import '../../speech_service.dart';
import '../../theme.dart';
import '../../ui.dart';
import '../memory/graph.dart';
import '../memory/memory_db.dart';
import 'answer_pack.dart';
import 'phrase.dart';
import 'who_sheet.dart';

/// A held word as a name: "Oren's" is Oren.
String bareName(String word) => word.trim().replaceFirst(RegExp("['’]s\$"), '');

/// A card as the sheet shows it: the entity's name, and its lines.
typedef FoundCard = ({String name, List<PackItem> items});

/// The card of whoever or whatever [word] names in [sentence] (the name it
/// is part of there, the longest first), as it stands at chapter [at] (null:
/// all it remembers). Null when the memory knows no such name.
FoundCard? findCard(String path, String word, String sentence, int? at) {
  if (!MemoryDb.existsAt(path)) return null;
  final m = MemoryDb.open(path);
  try {
    final g = BookGraph(m);
    final bare = bareName(word);
    final w = normName(bare);
    int? id;
    // A name in the sentence that has the word in it: "Changing Star" for a
    // hold on "Star".
    var best = 0;
    for (final e in g.namedIn(sentence)) {
      for (final r in m.db.select('SELECT norm FROM aliases WHERE entity = ?', [e])) {
        final norm = r['norm'] as String;
        // The word, or words ("six finger"), whole within the name.
        if (w.isNotEmpty && ' $norm '.contains(' $w ') && norm.length > best) {
          best = norm.length;
          id = g.live(e);
        }
      }
    }
    id ??= g.byName(bare);
    if (id == null) return null;
    final items = cardItems(m, id, at ?? 1 << 30);
    if (items.isEmpty) return null;
    final name = m.db.select('SELECT name FROM entities WHERE id = ?', [id]).first['name'] as String;
    return (name: name, items: items);
  } finally {
    m.close();
  }
}

/// Entity [id]'s card as it stands at chapter [at] (null: all of it).
FoundCard? cardOf(String path, int id, int? at) {
  final m = MemoryDb.open(path);
  try {
    final items = cardItems(m, id, at ?? 1 << 30);
    if (items.isEmpty) return null;
    final name = m.db.select('SELECT name FROM entities WHERE id = ?', [id]).first['name'] as String;
    return (name: name, items: items);
  } finally {
    m.close();
  }
}

/// [findCard] off the UI thread's isolate, its closure made here from plain
/// values. Made inside [showNameCard], it shared that function's captured
/// values with the sheet's closures (the reader's callbacks, holding its
/// screen), which cannot be sent to another isolate: the look-up failed and
/// "Who or what" showed nothing for a book with a memory.
Future<FoundCard?> _findOff(String path, String word, String sentence, int? line) =>
    Isolate.run(() => findCard(path, word, sentence, line));

/// Whether the memory at [path] knows a name that is [word], or has it
/// whole in it as [sentence] has it ("six" in "the man with six finger
/// came", for "Six Finger"), so the hold menu can offer a name written small
/// ("the guild"). Only its index of names is read, on a plain connection
/// that waits at most a tenth of a second for a Builder writing to it (then
/// answers no), so a hold never leaves one waiting for seconds.
bool memoryNames(String path, String word, String sentence) {
  if (!MemoryDb.existsAt(path)) return false;
  List<String> words(String s) => normName(s).split(' ').where((w) => w.isNotEmpty).toList();
  final w = words(bareName(word));
  if (w.isEmpty) return false;
  final s = words(sentence);
  final asked = <String>{w.join(' ')};
  // Every run of up to eight words round each place the word is.
  // (Not more than SQLite takes in one question.)
  for (var i = 0; i + w.length <= s.length && asked.length < 500; i++) {
    var same = true;
    for (var k = 0; k < w.length && same; k++) {
      same = s[i + k] == w[k];
    }
    if (!same) continue;
    for (var a = i; a >= 0 && i - a < 8; a--) {
      for (var b = i + w.length; b <= s.length && b - a <= 8; b++) {
        asked.add(s.sublist(a, b).join(' '));
      }
    }
  }
  Database? db;
  try {
    // Not MemoryDb.open: that sets the file up and tries again for seconds.
    db = sqlite3.open(path);
    db.execute('PRAGMA busy_timeout = 100');
    final marks = List.filled(asked.length, '?').join(', ');
    return db.select(
      'SELECT 1 FROM aliases a JOIN entities e ON e.id = a.entity '
      'WHERE e.merged_into IS NULL AND a.norm IN ($marks) LIMIT 1',
      asked.toList(),
    ).isNotEmpty;
  } on SqliteException {
    return false;
  } finally {
    db?.close();
  }
}

/// [memoryNames] off the UI thread's isolate.
Future<bool> memoryNamesOff(String path, String word, String sentence) =>
    Isolate.run(() => memoryNames(path, word, sentence));

/// For one hold menu, whether the memory knows the held word as a name:
/// [ask] (null: not asked), its yes put in [known] for the menu to add the
/// row. The menu does not wait on it. One ask at a time (a hold while one
/// is still out is not asked), and a yes after [close] is dropped.
class NameAsk {
  NameAsk(Future<bool> Function()? ask) {
    if (ask == null || _out) return;
    _out = true;
    unawaited(ask().then((yes) {
      if (yes && _open) known.value = true;
    }, onError: (Object _) {}).whenComplete(() => _out = false));
  }

  static bool _out = false;

  /// Not disposed: a closing sheet may still listen to it a moment.
  final known = ValueNotifier(false);
  bool _open = true;

  /// The menu has gone.
  void close() => _open = false;
}

/// [cardOf] off the UI thread's isolate.
Future<FoundCard?> cardOff(String path, int id, int? at) => Isolate.run(() => cardOf(path, id, at));

/// Who or what a held word is. First its card from the book's memory
/// ([memoryPath], when the book has one), at once and with no AI: the word,
/// or the name round it in [sentence]. Each line's chapter a tap looks at;
/// Tell me more asks Talk ([onAsk], null when the AI may not be asked).
///
/// When the memory has nothing, a sheet with the name it is probably part
/// of ("the Nine", "Six Finger"), to widen or change, then asked of the AI
/// or searched on the web ([openUrl]; the book's [searchTitle] with it, null
/// for a book that must not be named). [lookUp] stands in for the memory in
/// tests.
Future<void> showNameCard(
  BuildContext context, {
  required String? memoryPath,
  required String word,
  required String sentence,
  required int? line,
  required String? searchTitle,
  void Function(MemoryPlace place)? onLook,
  void Function(String question)? onAsk,
  Future<bool> Function(String url)? openUrl,
  Future<FoundCard?> Function(String phrase)? lookUp,
}) async {
  final path = memoryPath != null && MemoryDb.existsAt(memoryPath) ? memoryPath : null;
  final look = lookUp ?? (path == null ? null : (String p) => _findOff(path, p, sentence, line));
  final guess = guessPhrase(sentence, word);
  var card = look == null ? null : await look(word);
  if (card == null && look != null && guess.text.isNotEmpty && guess.text != bareName(word)) {
    card = await look(guess.text);
  }
  if (!context.mounted) return;
  if (card == null) {
    final pick = await showWhoSheet(context, guess: guess, ai: onAsk != null, memory: look != null, lookUp: look);
    if (pick == null || !context.mounted) return;
    switch (pick.choice) {
      case WhoChoice.card:
        card = pick.card;
      case WhoChoice.ai:
        onAsk?.call(whoQuestion(pick.phrase, sentence));
        return;
      case WhoChoice.web:
        final opened = await (openUrl ?? const SpeechService().openUrl)(webSearchUrl(pick.phrase, searchTitle));
        if (!opened && context.mounted) showSnack(context, 'No browser on this phone could open the search.');
        return;
    }
    if (card == null || !context.mounted) return;
  }
  final shown = card;
  await showModalBottomSheet<void>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) => NameCardSheet(card: shown, line: line, onLook: onLook, onAsk: onAsk),
  );
}

class NameCardSheet extends StatelessWidget {
  const NameCardSheet({super.key, required this.card, required this.line, this.onLook, this.onAsk, this.onGraph});

  final FoundCard card;
  final int? line;

  /// Looking at a line's chapter, and asking Talk: only in the reader.
  final void Function(MemoryPlace place)? onLook;
  final void Function(String question)? onAsk;

  /// The graph opened round this one, their links lit (from Who's who).
  final VoidCallback? onGraph;

  @override
  Widget build(BuildContext context) {
    final head = card.items.first;
    final rest = card.items.skip(1).toList();
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(card.name, subtitle: line == null ? 'All it remembers' : 'As of chapter ${line! + 1}'),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(horizontal: Gap.l),
              children: [
                Text(head.text,
                    style: Skin.ui(size: 15, weight: FontWeight.w400, color: Skin.inkOn(context)).copyWith(height: 1.4)),
                const SizedBox(height: Gap.s),
                for (final i in rest)
                  InkWell(
                    onTap: i.place == null || onLook == null
                        ? null
                        : () {
                            Navigator.of(context).pop();
                            onLook!(i.place!);
                          },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(i.text,
                          style: Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context))
                              .copyWith(height: 1.35)),
                    ),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: onAsk == null && onGraph == null
                ? const SizedBox(height: Gap.m)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.m),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (onAsk != null)
                          FilledButton.tonalIcon(
                            onPressed: () {
                              Navigator.of(context).pop();
                              onAsk!(
                                  'Tell me about ${card.name}: who or what they are, and what they have done so far.');
                            },
                            icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                            label: const Text('Tell me more'),
                          ),
                        if (onAsk != null && onGraph != null) const SizedBox(height: Gap.s),
                        if (onGraph != null)
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.of(context).pop();
                              onGraph!();
                            },
                            icon: const Icon(Icons.hub_outlined, size: 18),
                            label: const Text('See their links'),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
