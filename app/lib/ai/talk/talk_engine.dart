import 'dart:async';
import 'dart:isolate';

import '../ai_client.dart';
import '../ai_keys.dart';
import '../ai_report.dart' show aiSafetyRule;
import '../ai_router.dart';
import '../memory/memory_db.dart';
import 'answer_pack.dart';

/// A source an answer may cite as [S3]: where it is in the book.
class TalkSource {
  const TalkSource(this.n, this.label, this.place);

  final int n;
  final String label;
  final MemoryPlace? place;
}

/// An answer, its text with [S3]-style marks, and the sources they name.
class TalkAnswer {
  const TalkAnswer(this.text, this.sources);

  final String text;
  final Map<int, TalkSource> sources;

  /// The sources the text cites, in the order first cited.
  List<TalkSource> get cited {
    final seen = <int>{};
    return [
      for (final m in citeMarks.allMatches(text))
        for (final n in citeNumbers(m.group(0)!))
          if (sources[n] != null && seen.add(n)) sources[n]!,
    ];
  }
}

/// The dashes a model may put in a range: hyphen, the Unicode hyphens and
/// dashes (U+2010 to U+2014) and minus (U+2212). Char codes, not escapes.
final _dashes = '-${String.fromCharCodes([0x2010, 0x2011, 0x2012, 0x2013, 0x2014, 0x2212])}';

/// [S3], [S3, S5], [S3][S5], and the other ways models write them: ranges
/// ([S118–S119], [S118-119], [S4 to S6]), "; & and" lists, spaces inside,
/// lower case, and full-width brackets (U+3010, U+3011).
final citeMarks = RegExp(
  r'[\[' '${String.fromCharCode(0x3010)}' r']\s*S\s*\d+'
  r'(?:\s*(?:,|;|&|and|to|[' '$_dashes' r'])\s*S?\s*\d+)*'
  r'\s*[\]' '${String.fromCharCode(0x3011)}' ']',
  caseSensitive: false,
);

/// The sentence numbers in a mark, with a range spelled out: [S4–S6] is
/// 4, 5, 6. A range longer than 30 keeps only its two ends.
List<int> citeNumbers(String mark) {
  final out = <int>[];
  final nums = RegExp(r'\d+').allMatches(mark).toList();
  for (var i = 0; i < nums.length; i++) {
    final n = int.parse(nums[i].group(0)!);
    if (i > 0 && out.isNotEmpty) {
      final between = mark.substring(nums[i - 1].end, nums[i].start).toLowerCase();
      final from = out.last;
      final range = between.contains('to') || between.split('').any(_dashes.contains);
      if (range && n > from && n - from <= 30) {
        for (var k = from + 1; k < n; k++) {
          out.add(k);
        }
      }
    }
    out.add(n);
  }
  return out;
}

/// An answer as it is said aloud: no citation marks, no markdown.
String spokenAnswer(String text) => text
    .replaceAll(citeMarks, '')
    .replaceAll(RegExp(r'[*_#`>]+'), '')
    .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
    .replaceAllMapped(RegExp(r' ([.,;:!?])'), (m) => m.group(1)!)
    .trim();

/// [text] in pieces of a sentence or a few, each one said at a time.
List<String> spokenPieces(String text) {
  final sentences = text.split(RegExp(r'(?<=[.!?…])\s+')).where((s) => s.trim().isNotEmpty);
  final out = <String>[];
  final b = StringBuffer();
  for (final s in sentences) {
    if (b.isNotEmpty && b.length + s.length > 220) {
      out.add(b.toString());
      b.clear();
    }
    if (b.isNotEmpty) b.write(' ');
    b.write(s.trim());
  }
  if (b.isNotEmpty) out.add(b.toString());
  return out;
}

// The memory read on another isolate, each closure made here from plain
// values (one made in the engine's methods could carry the engine).
Future<List<PackItem>> _packOff(PackInput input) => Isolate.run(() => buildPack(input));
Future<List<PackItem>> _recapOff(PackInput input) => Isolate.run(() => recapPack(input));
Future<List<PackItem>> _toolOff(String path, String name, Map<String, Object?> args, int? line) =>
    Isolate.run(() => runTool(path, name, args, line));
/// The earlier books of the series the memory at [path] carries on from.
Future<void> _noteAskedOff(String path, String question, int? ch) => Isolate.run(() => noteAsked(path, question, ch));

Future<List<EarlierBook>> earlierBooksOff(String path) => Isolate.run(() => earlierBooks(path));
Future<List<PackItem>> _earlierPackOff(String question, List<EarlierBook> books) =>
    Isolate.run(() => earlierPack(question, books));
Future<List<PackItem>> _searchEarlierOff(String query, List<EarlierBook> books) =>
    Isolate.run(() => searchEarlier(query, books));

/// The tool for a book that carries on from earlier ones of its series.
const earlierTool = AiTool(
  name: 'search_earlier_books',
  description: 'Search the text of the earlier books of the series (this book carries on from them) for words or '
      'a quoted phrase. Returns the places found, by book and chapter.',
  parameters: {
    'type': 'object',
    'properties': {
      'query': {'type': 'string', 'description': 'Words to find; quote a phrase to keep it together.'},
    },
    'required': ['query'],
  },
);

/// What "Previously…" asks (offered after days away from a book): a recap
/// of the chapters just before the reader's place, answered from their
/// notes alone ([recapPack]), in one call, without tools.
const previouslyQuestion = 'Previously: catch me up on what happened in the chapters just before where I am, and who '
    'was involved. Keep it short, like the recap before a new episode.';

/// Whether [question] is the "Previously…" recap.
bool isRecap(String question) => question.trim() == previouslyQuestion;

/// How the "Previously…" recap is asked, under the material.
String _recapAsk(String question, int? here) => 'The reader asks: $question\n\n'
    '${here == null ? '' : 'They are in ${chapterLabel(here)}, partway through. '}'
    'Recap the chapters just before (their notes are above, the latest last) and what they have read of this '
    'one so far, ending where they are now. Name who was involved.';

/// The answer to each look-up the model asks for once told to answer: one
/// call more is made, and its words are the answer.
const noMoreLookUps = 'No more look-ups: answer now from what you have.';

/// The answer to a look-up that took longer than [lookUpFor].
const lookUpTooLong = 'That look-up took too long.';

/// How long one look-up of the model's (a tool call, run on the phone) may
/// take.
const lookUpFor = Duration(seconds: 20);

/// How long the reader likes answers.
enum AnswerLength {
  short('Short', 'Answer in two or three sentences.'),
  normal('Normal', 'Answer in a short paragraph or two.'),
  long('Long', 'Answer fully, in as many paragraphs as it needs.');

  const AnswerLength(this.label, this.ask);

  final String label;
  final String ask;
}

/// The tools the Talker may call to look further into the book's memory.
const talkTools = [
  AiTool(
    name: 'search_text',
    description: "Search the book's text for words or a quoted phrase. Returns the places found, by chapter.",
    parameters: {
      'type': 'object',
      'properties': {
        'query': {'type': 'string', 'description': 'Words to find; quote a phrase to keep it together.'},
      },
      'required': ['query'],
    },
  ),
  AiTool(
    name: 'card',
    description: 'Everything remembered of a character, place, group, item, power, title or term, by any of its names.',
    parameters: {
      'type': 'object',
      'properties': {
        'name': {'type': 'string'},
      },
      'required': ['name'],
    },
  ),
  AiTool(
    name: 'events',
    description: 'The events someone or something took part in, in order, optionally between two chapters.',
    parameters: {
      'type': 'object',
      'properties': {
        'name': {'type': 'string'},
        'from_chapter': {'type': 'integer'},
        'to_chapter': {'type': 'integer'},
      },
      'required': ['name'],
    },
  ),
  AiTool(
    name: 'chapter_notes',
    description: "A chapter's summary.",
    parameters: {
      'type': 'object',
      'properties': {
        'chapter': {'type': 'integer', 'description': 'The chapter number as the reader counts it.'},
      },
      'required': ['chapter'],
    },
  ),
  AiTool(
    name: 'read_chapter',
    description: "A chapter's own text, thirty passages from the one given.",
    parameters: {
      'type': 'object',
      'properties': {
        'chapter': {'type': 'integer'},
        'from_passage': {'type': 'integer'},
      },
      'required': ['chapter'],
    },
  ),
  AiTool(
    name: 'thread',
    description: 'A mystery, promise or foreshadowing, step by step from where it was raised.',
    parameters: {
      'type': 'object',
      'properties': {
        'name': {'type': 'string'},
      },
      'required': ['name'],
    },
  ),
];

/// One talk about one book: each question answered from a pack gathered
/// afresh from the book's memory (and the model's tools, when its key can
/// use them), the talk so far carried, the sources numbered across it.
class TalkEngine {
  TalkEngine({
    required this.memoryPath,
    required this.bookTitle,
    AiRouter? router,
    this.ownKnowledge = false,
    this.length = AnswerLength.normal,
    this.lookFor = const Duration(seconds: 90),
    this.gatherFor = const Duration(seconds: 30),
    this.meaningFor = const Duration(seconds: 15),
  }) : router = router ?? AiRouter(about: bookTitle, client: AiClient(patience: AiPatience.talk));

  final String memoryPath;
  final String bookTitle;

  /// Its calls are watched ([AiPatience.talk], given to its client): a reply
  /// that does not begin, or stops coming, is given up on and said, not
  /// left "Remembering…" for ever.
  final AiRouter router;
  final bool ownKnowledge;
  final AnswerLength length;

  /// How long the model may go on looking things up (its tools, a round at
  /// a time) before it is asked to answer from what it has.
  final Duration lookFor;

  /// How long gathering the material from the book's memory may take; past
  /// it, the answer goes from what the reader is reading (a word search of
  /// a whole long novel, or a memory the Builder is writing to, can be
  /// slow).
  final Duration gatherFor;

  /// How long the question's meaning (a call to the Embedding key) may
  /// take; past it, the answer goes without the meaning search.
  final Duration meaningFor;

  /// Rounds of the model's at most, the last one answering outright.
  static const maxRounds = 5;

  final _history = <Map<String, Object?>>[];

  /// The earlier books of the series this one carries on from.
  List<EarlierBook> _earlier = const [];

  /// How a theory is answered.
  static const _weigh = 'Weigh it honestly, as a friend who has read as far as they have: what in the story so far '
      'supports it, what speaks against it (cite both), what is still unknown, and how likely it seems. Do not '
      'confirm or deny it from anything past where they are.';
  final sources = <int, TalkSource>{};
  var _next = 1;

  /// Keys whose provider turned tools down: asked without them after.
  static final _noTools = <String>{};

  String _system(int? line) => [
        'You are the reading companion in TomeVoice, talking with a reader about the book "$bookTitle". '
            'Be warm, direct and specific, like a friend who has read it closely.',
        ownKnowledge
            ? 'Use the material given first. You may add what you know of this book from elsewhere, '
                'and say when you do.'
            : 'Use only the material given (and what your tools find in the book\'s memory). Do not use anything '
                'you may know of this book from elsewhere. If the material does not say, tell the reader plainly '
                'that you do not remember that part yet.',
        if (line != null)
          'The reader has read up to chapter ${line + 1}. Never reveal, hint at or guess anything that happens '
              'after it.',
        'After each sentence that rests on the material, cite it as [S3] (several: [S3, S7], each number '
            'written out, never a range). Cite only numbers given to you.',
        if (_earlier.isNotEmpty)
          'This book carries on from ${_earlier.map((b) => '"${b.title}"').join(' and ')}: material from '
              'there is marked with its book. Say which book something happened in.',
        length.ask,
        aiSafetyRule,
        'If the reader asks for a length ("in two minutes": about 300 words; "in ten minutes": about 1,500, '
            'for listening), keep to theirs instead.',
      ].join('\n\n');

  String _render(List<PackItem> items) {
    final b = StringBuffer();
    String? section;
    for (final i in items) {
      if (i.section != section) {
        section = i.section;
        b.writeln('\n## $section');
      }
      final n = _next++;
      sources[n] = TalkSource(n, i.label ?? (i.place == null ? i.section : chapterLabel(i.place!.chapter)), i.place);
      b.writeln('[S$n] ${i.text}');
    }
    return b.toString().trim();
  }

  /// [question] answered; [onText] has each piece as it comes. With
  /// [theory], [question] is a theory of the reader's, weighed.
  Future<TalkAnswer> ask(
    String question, {
    int? line,
    int? here,
    String passage = '',
    List<String> journal = const [],
    void Function(String piece)? onText,
    bool theory = false,
    bool Function()? stopped,
  }) async {
    final started = Stopwatch()..start();
    final recap = !theory && isRecap(question);
    final has = MemoryDb.existsAt(memoryPath);
    // A recap needs no meaning search: it is of the chapters just before.
    final meaning = recap ? null : await _meaningOf(question);
    final input = PackInput(
      path: memoryPath,
      question: question,
      line: line,
      here: here,
      passage: passage,
      journal: journal,
      meaning: meaning?.vector,
      meaningModel: meaning?.model,
    );
    final light = <PackItem>[
      if (passage.trim().isNotEmpty)
        PackItem('What the reader is reading now',
            passage.length > 6000 ? '…${passage.substring(passage.length - 6000)}' : passage),
      for (final j in journal) PackItem("The reader's journal", j),
    ];
    // One time for all of the gathering ([gatherFor]), each part given what
    // is left of it.
    final gathering = Stopwatch()..start();
    Duration left() {
      final l = gatherFor - gathering.elapsed;
      return l.isNegative ? Duration.zero : l;
    }

    final items = has
        ? await (recap ? _recapOff(input) : _packOff(input)).timeout(left(), onTimeout: () => light)
        : light;
    // A book that carries on from earlier ones: what they say, too.
    _earlier = has ? await earlierBooksOff(memoryPath).timeout(left(), onTimeout: () => const []) : const [];
    if (_earlier.isNotEmpty && !recap) {
      items.addAll(await _earlierPackOff(question, _earlier).timeout(left(), onTimeout: () => const []));
    }
    final material = _render(items);
    final ask = theory
        ? 'The reader has a theory: $question\n\n$_weigh'
        : recap
            ? _recapAsk(question, here)
            : 'The reader asks: $question';
    final messages = [
      aiMessage('system', _system(line)),
      ..._history,
      aiMessage('user', '${material.isEmpty ? 'No material yet.' : 'Material:\n$material'}\n\n---\n$ask'),
    ];
    final reply = await _converse(messages, line, onText, stopped, tools: !recap, started: started);
    // Kept, for "you asked about this before" (a theory is kept as one; a
    // recap asks about nothing in particular).
    if (!theory && !recap && MemoryDb.existsAt(memoryPath)) {
      try {
        await _noteAskedOff(memoryPath, question, here);
      } on Object {
        // Only a convenience: the answer stands without it.
      }
    }
    _history
      ..add(aiMessage('user', question))
      ..add(aiMessage('assistant', reply));
    return TalkAnswer(reply, Map.of(sources));
  }

  /// The question's vector, when a key can embed and the memory has some to
  /// match; null otherwise (or when that fails: the rest still answers).
  Future<({String model, List<double> vector})?> _meaningOf(String question) async {
    if (router.ring.forJob(AiJob.embedder).isEmpty || !MemoryDb.existsAt(memoryPath)) return null;
    try {
      return await router.run(AiJob.embedder, (key, to) async {
        final v = await router.client.embed(to, [question]);
        return (model: key.models[AiJob.embedder]!, vector: v.first);
      }).timeout(meaningFor);
    } on Object {
      return null;
    }
  }

  /// The model asked, and asked again with what its tools found, until it
  /// answers: for [lookFor] in all, or [maxRounds] rounds, and then it is
  /// asked to answer outright. A reply too slow (see [AiPatience]) is said
  /// as [AiResting] (unreachable, until now) for the reader to ask again,
  /// at once if they like: the key is not rested for it.
  Future<String> _converse(List<Map<String, Object?>> messages, int? line, void Function(String)? onText,
      bool Function()? stopped,
      {bool tools = true, Stopwatch? started}) async {
    final key = router.ring.forJob(AiJob.talker).firstOrNull;
    var useTools = tools && key != null && !_noTools.contains(key.id) && MemoryDb.existsAt(memoryPath);
    final clock = started ?? (Stopwatch()..start());
    for (var round = 0; round < maxRounds; round++) {
      // Looked long enough, or the last round: answered from what it has.
      // (The tools still offered: Claude turns down a talk with tool calls
      // in it and no tools.)
      // (The first round always may look.)
      final last = round == maxRounds - 1 || (round > 0 && clock.elapsed > lookFor);
      if (last && round > 0 && useTools) {
        messages.add(aiMessage('user', 'Answer now, from what you have found. Look nothing more up.'));
      }
      final offered = useTools ? [...talkTools, if (_earlier.isNotEmpty) earlierTool] : const <AiTool>[];
      final AiReply reply;
      try {
        reply = await _call(messages, offered, onText, stopped);
      } on AiResting catch (e) {
        // A provider that turns tools down: once more without them.
        if (useTools && e.last?.kind == AiFailure.request) {
          if (key != null) _noTools.add(key.id);
          useTools = false;
          continue;
        }
        rethrow;
      }
      if (reply.toolCalls.isEmpty || (stopped?.call() ?? false)) return reply.text.trim();
      if (last) {
        if (reply.text.trim().isNotEmpty) return reply.text.trim();
        // Told to answer and still looking: its look-ups answered with
        // "no more", and its next words are the answer, whatever they are
        // (one call more, no more rounds).
        messages.add(reply.asMessage);
        for (final call in reply.toolCalls) {
          messages.add(aiToolAnswer(call.id, noMoreLookUps));
        }
        return (await _call(messages, offered, onText, stopped)).text.trim();
      }
      messages.add(reply.asMessage);
      for (final call in reply.toolCalls) {
        if (stopped?.call() ?? false) return '';
        final args = call.args;
        final path = memoryPath;
        final look = call.name == earlierTool.name
            ? _searchEarlierOff('${args['query'] ?? ''}', _earlier)
            : _toolOff(path, call.name, args, line);
        // (Made a future of a list or null first: its own type takes no null.)
        final found = await look.then<List<PackItem>?>((f) => f).timeout(lookUpFor, onTimeout: () => null);
        messages.add(aiToolAnswer(call.id, found == null ? lookUpTooLong : _render(found)));
      }
    }
    return '';
  }

  /// One call of the model's. Too slow (see [AiPatience]): said as
  /// [AiResting] (unreachable, until now), the key not rested for it.
  Future<AiReply> _call(List<Map<String, Object?>> messages, List<AiTool> tools, void Function(String)? onText,
      bool Function()? stopped) async {
    try {
      return await router.chat(AiJob.talker, messages, tools: tools, onText: onText, stopped: stopped, slowToCaller: true);
    } on AiError catch (e) {
      if (!e.slow) rethrow;
      throw AiResting(AiJob.talker, DateTime.now(), last: e);
    }
  }
}
