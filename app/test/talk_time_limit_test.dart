// Talk never left "Remembering…" for ever: a reply that does not begin, one
// that stops half way, one that only thinks, each given up on once its time
// is up (small times here: no real waiting) and said as too slow, the key
// not rested for it; and the "Previously…" recap, offered after days away,
// answered from the notes of the chapters just before the reader's place,
// in one call, without tools.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ReadingCursor;
import 'package:tomevoice_spike/ai/ai_client.dart';
import 'package:tomevoice_spike/ai/ai_keys.dart';
import 'package:tomevoice_spike/ai/ai_router.dart';
import 'package:tomevoice_spike/ai/chat/chat_engine.dart';
import 'package:tomevoice_spike/ai/chat/chat_runner.dart';
import 'package:tomevoice_spike/ai/chat/chat_store.dart';
import 'package:tomevoice_spike/ai/memory/chapter_notes.dart';
import 'package:tomevoice_spike/ai/memory/graph.dart';
import 'package:tomevoice_spike/ai/memory/memory_db.dart';
import 'package:tomevoice_spike/ai/talk/talk_engine.dart';
import 'package:tomevoice_spike/ai/talk/talk_sheet.dart';
import 'package:tomevoice_spike/journal.dart';
import 'package:tomevoice_spike/prefs.dart';

/// A memory of five chapters, each with its notes.
String _memory(Directory tmp) {
  final path = '${tmp.path}/memory.db';
  final m = MemoryDb.open(path);
  final g = BookGraph(m);
  const texts = [
    'Sunny wakes in the cold. The Spell speaks of the Weaver.',
    'Sunny walks to the academy with Cassie.',
    'Sunny fights in the dark city and survives.',
    'Sunny awakens. He is a Sleeper no more.',
    'The Weaver is revealed to be a Daemon of Fate.',
  ];
  for (var ch = 0; ch < texts.length; ch++) {
    m.indexChapter(
      ch: ch,
      section: ch,
      title: 'Chapter ${ch + 1}',
      hash: 'h$ch',
      chunks: [TextChunk(start: MemoryPlace(chapter: ch, section: ch), text: texts[ch])],
    );
  }
  final made = <String, int>{};
  void note(int ch, ChapterNotes n) => g.apply(n, [MemoryPlace(chapter: ch, section: ch)], made);
  note(0, const ChapterNotes(chapter: 0, summary: 'Sunny is chosen by the Spell.', entities: [
    NoteEntity(ref: 'new:Sunless', kind: 'person', name: 'Sunless', aliases: ['Sunny']),
  ]));
  note(1, const ChapterNotes(chapter: 1, summary: 'Sunny meets Cassie.', entities: [
    NoteEntity(ref: 'new:Cassie', kind: 'person', name: 'Cassie'),
  ]));
  note(2, const ChapterNotes(chapter: 2, summary: 'Sunny survives the dark city.'));
  note(3, const ChapterNotes(chapter: 3, summary: 'Sunny awakens.'));
  note(4, const ChapterNotes(chapter: 4, summary: 'The Weaver is revealed.'));
  m.close();
  return path;
}

/// Small limits, for a reply that never begins: a quarter of a second.
const _quick = AiPatience(
  first: Duration(milliseconds: 250),
  stall: Duration(milliseconds: 250),
  answer: Duration(milliseconds: 250),
);

/// [AiPatience.first] long, so only the limit a test is about is reached;
/// [stall] and [answer] as given.
AiPatience _wait({int stall = 10000, int answer = 10000}) => AiPatience(
      first: const Duration(seconds: 10),
      stall: Duration(milliseconds: stall),
      answer: Duration(milliseconds: answer),
    );

/// A streamed chunk of the OpenAI format.
String _chunk(Map<String, Object?> delta, {String? finish}) => 'data: ${jsonEncode({
      'choices': [
        {'delta': delta, if (finish != null) 'finish_reason': finish},
      ],
    })}\n\n';

void main() {
  late Directory tmp;
  late HttpServer server;
  late List<Map<String, Object?>> sent;
  late Future<void> Function(HttpRequest req) answer;
  late bool gone;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('tv_talk_limit');
    AiRing.instance.reset();
    JournalStore.instance.reset();
    ChatStore.instance.reset();
    ListeningPrefs.reset();
    sent = [];
    gone = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      sent.add((jsonDecode(await utf8.decoder.bind(req).join()) as Map).cast<String, Object?>());
      await answer(req);
    });
    await AiRing.instance.put(AiKey(
      id: 't',
      provider: AiProvider.custom,
      label: 'Talker',
      baseUrl: 'http://127.0.0.1:${server.port}/v1',
      secret: 's',
      models: const {AiJob.talker: 'slow-model'},
    ));
  });

  tearDown(() async {
    gone = true;
    await server.close(force: true);
    AiRing.instance.reset();
    JournalStore.instance.reset();
    ChatStore.instance.reset();
    ListeningPrefs.reset();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows may still hold a file.
    }
  });

  /// A streamed reply: [lines] written [gap] apart, then, with [hold], the
  /// line kept open with keep-alives until the app lets go.
  Future<void> Function(HttpRequest) streams(List<String> lines,
          {bool hold = false, Duration gap = const Duration(milliseconds: 50)}) =>
      (req) async {
        // Each line sent when flushed, as a provider streams: Dart's server
        // otherwise keeps all but the headers until the reply is closed.
        req.response.bufferOutput = false;
        req.response.headers.contentType = ContentType('text', 'event-stream');
        try {
          for (final l in lines) {
            req.response.write(l);
            await req.response.flush();
            await Future<void>.delayed(gap);
          }
          // "Still working", as OpenRouter writes while the model is slow:
          // not the model, so it keeps nothing waiting.
          for (var i = 0; hold && !gone && i < 200; i++) {
            req.response.write(': OPENROUTER PROCESSING\n\n');
            await req.response.flush();
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
          if (!hold) req.response.write('data: [DONE]\n\n');
          await req.response.close();
        } on Object {
          // Let go by the app.
        }
      };

  // The widget tests' binding answers every HttpClient with 400: these talk
  // to the provider on this machine, so they get a real one.
  AiClient client(AiPatience patience) =>
      HttpOverrides.runWithHttpOverrides(() => AiClient(http: HttpClient(), patience: patience), _Real());

  TalkEngine engine(String path, {AiPatience patience = _quick}) => TalkEngine(
        memoryPath: path,
        bookTitle: 'Shadow Slave',
        router: AiRouter(client: client(patience), pause: Duration.zero),
      );

  Matcher tooSlow(String message) => isA<AiResting>()
      .having((e) => e.unreachable, 'unreachable', isTrue)
      .having((e) => e.until, 'until', isNotNull)
      .having((e) => e.last?.slow, 'slow', isTrue)
      .having((e) => e.last?.message, 'message', message);

  group('given up on in time', () {
    test('a provider that never answers: too slow, after the first limit, not three minutes', () async {
      // The request read, and nothing ever sent back.
      answer = (req) => Completer<void>().future;
      final clock = Stopwatch()..start();
      await expectLater(
        engine(_memory(tmp)).ask('Who is Sunny?', here: 2, onText: (_) {}),
        throwsA(tooSlow('The provider took too long to answer')),
      );
      expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
      // The reader may ask again at once: the key is not rested for it.
      expect(AiRing.instance.stateOf('t').restingAt(DateTime.now()), isFalse);
      expect(sent.length, 1, reason: 'a slow reply is not sent again by itself');
    });

    test('a line kept open with "still working" and nothing else: too slow all the same', () async {
      answer = streams(const [], hold: true);
      await expectLater(
        engine(_memory(tmp)).ask('Who is Sunny?', here: 2, onText: (_) {}),
        throwsA(tooSlow('The provider took too long to answer')),
      );
    });

    test('an answer that stops half way: what came was shown, then too slow', () async {
      answer = streams([_chunk({'content': 'Sunny is '})], hold: true);
      final pieces = <String>[];
      await expectLater(
        engine(_memory(tmp), patience: _wait(stall: 400)).ask('Who is Sunny?', here: 2, onText: pieces.add),
        throwsA(tooSlow('The answer stopped coming')),
      );
      expect(pieces, ['Sunny is ']);
    });

    test('a model that only thinks: given up on once the answer is long in beginning', () async {
      answer = streams([
        for (var i = 0; i < 60; i++) _chunk({'reasoning_content': 'Hmm $i. '}),
      ], gap: const Duration(milliseconds: 100));
      final pieces = <String>[];
      // Its thinking (a part every tenth of a second, six seconds of it)
      // kept it going; the answer's limit stopped it before the parts were
      // through (through, it would have ended with no answer, not an error).
      await expectLater(
        engine(_memory(tmp), patience: _wait(stall: 2000, answer: 3000)).ask('Who is Sunny?', here: 2, onText: pieces.add),
        throwsA(tooSlow('The model thought too long without answering')),
      );
      expect(pieces, isEmpty);
    });

    test("Claude's pings are not words either", () async {
      await AiRing.instance.put(AiKey(
        id: 't',
        provider: AiProvider.anthropic,
        label: 'Claude',
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        secret: 's',
        models: const {AiJob.talker: 'claude-x'},
      ));
      answer = streams([
        'event: message_start\ndata: ${jsonEncode({'type': 'message_start', 'message': {'usage': {'input_tokens': 9}}})}\n\n',
        for (var i = 0; i < 100; i++) 'event: ping\ndata: {"type": "ping"}\n\n',
      ]);
      await expectLater(
        engine(_memory(tmp)).ask('Who is Sunny?', here: 2, onText: (_) {}),
        throwsA(tooSlow('The provider took too long to answer')),
      );
    });

    test('an answer that keeps coming is never cut, however long it takes in all', () async {
      answer = streams([
        for (var i = 0; i < 12; i++) _chunk({'content': 'w$i '}),
        _chunk(const {}, finish: 'stop'),
      ], gap: const Duration(milliseconds: 350));
      final pieces = <String>[];
      // Four seconds in all, past the answer's limit, which only waits for
      // it to begin.
      final a = await engine(_memory(tmp), patience: _wait(stall: 3000, answer: 3000))
          .ask('Who is Sunny?', here: 2, onText: pieces.add);
      expect(pieces.length, 12);
      expect(a.text, startsWith('w0 w1'));
    });
  });

  group('Previously…', () {
    test('answered from the notes of the chapters just before, in one call, without tools', () async {
      final path = _memory(tmp);
      answer = streams([
        _chunk({'content': 'Previously: Sunny met Cassie [S2] '}),
        _chunk({'content': 'and survived the dark city [S3].'}, finish: 'stop'),
      ]);
      final pieces = <String>[];
      // In chapter 4 (index 3), partway: it has notes of its own, which go
      // past where the reader is and are not sent.
      final a = await engine(path, patience: AiPatience.talk).ask(
        previouslyQuestion,
        line: 3,
        here: 3,
        passage: 'Sunny awakens.',
        onText: pieces.add,
      );
      expect(a.text, 'Previously: Sunny met Cassie [S2] and survived the dark city [S3].');
      expect(pieces.join(), a.text);
      expect(a.cited.map((s) => s.label), ['ch 2', 'ch 3']);

      expect(sent.length, 1, reason: 'one call');
      final body = sent.single;
      expect(body.containsKey('tools'), isFalse);
      final user = ((body['messages']! as List).last as Map)['content'] as String;
      expect(user, contains('## The chapters just before'));
      expect(user, contains('ch 1: Sunny is chosen by the Spell.'));
      expect(user, contains('ch 2: Sunny meets Cassie.'));
      expect(user, contains('ch 3: Sunny survives the dark city.'));
      expect(user, isNot(contains('ch 4: Sunny awakens.')), reason: "the reader's own chapter is not all read");
      expect(user, isNot(contains('Weaver is revealed')));
      expect(user, contains('Card: Sunless'));
      expect(user, contains('What the reader is reading now (ch 4)'));
      expect(user, contains('They are in ch 4'));
      // No search of the whole text for the question's words.
      expect(user, isNot(contains('## Passages')));
      // The notes in the story's order, the latest last.
      expect(user.indexOf('ch 1: Sunny is chosen'), lessThan(user.indexOf('ch 3: Sunny survives')));

      // Not kept as a question asked ("you asked about this before").
      final m = MemoryDb.open(path);
      expect(m.db.select('SELECT * FROM asked'), isEmpty);
      m.close();
    });

    testWidgets('opened from the offer: the recap asked at once, and its answer shown', (tester) async {
      final path = _memory(tmp);
      answer = streams([
        _chunk({'content': 'Previously: Sunny met Cassie [S2].'}, finish: 'stop'),
      ]);
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      final http = client(AiPatience.talk);
      final talk = _Watched(path, AiRouter(client: http, pause: Duration.zero));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TalkSheet(
            bookId: 'b',
            bookTitle: 'Shadow Slave',
            memoryPath: path,
            stampNow: () => const JournalStamp(at: ReadingCursor(sectionIndex: 3), chapter: 3, number: 4),
            line: () => 3,
            here: () => 3,
            passage: () => 'Sunny awakens.',
            onLook: (_) {},
            firstQuestion: previouslyQuestion,
            engine: talk,
          ),
        ),
      ));
      // Until the answer is all in (nothing of it left waiting when the
      // test ends).
      for (var i = 0; i < 400 && !talk.done; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }
      await tester.pump();
      expect(talk.done, isTrue);
      expect(find.textContaining('The AI'), findsNothing);
      expect(find.textContaining('Sunny met Cassie', findRichText: true), findsOneWidget);
      expect(find.text('Remembering…'), findsNothing);
      expect(talk.asked, [previouslyQuestion]);
      expect(((sent.single['messages']! as List).last as Map)['content'], contains('## The chapters just before'));
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      // The connection, and the ring's counts kept a moment later, let go.
      http.close();
      await tester.pump(const Duration(seconds: 20));
    });
  });

  group('AI chat, kept to the same limits', () {
    /// Replies given in turn, whole (not streamed).
    late List<Object> replies;
    Future<void> inTurn(HttpRequest req) async {
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(replies.removeAt(0)));
      await req.response.close();
    }

    Map<String, Object?> said(String text) => {
          'choices': [
            {'message': {'role': 'assistant', 'content': text}, 'finish_reason': 'stop'},
          ],
        };
    final looks = {
      'choices': [
        {
          'message': {
            'role': 'assistant',
            'content': null,
            'tool_calls': [
              {'id': 'c1', 'type': 'function', 'function': {'name': 'list_books', 'arguments': '{}'}},
            ],
          },
          'finish_reason': 'tool_calls',
        },
      ],
    };

    /// A chat with [question] asked and its answer to come.
    (Chat, ChatMessage) asked(String question) {
      final chat = ChatStore.instance.start(const [])..messages.add(ChatMessage(mine: true, text: question));
      final reply = ChatMessage(mine: false, text: '');
      chat.messages.add(reply);
      return (chat, reply);
    }

    test('a reply that never begins: "took too long", the key not rested', () async {
      answer = (req) => Completer<void>().future;
      final chat = ChatStore.instance.start(const []);
      final engine = ChatEngine(chat: chat, books: const {}, router: AiRouter(client: client(_quick), pause: Duration.zero));
      final clock = Stopwatch()..start();
      await ChatRunner.instance.ask(chat, 'Who is Sunny?', engine);
      expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
      final reply = chat.messages.last;
      expect(reply.mine, isFalse);
      expect(reply.error, contains('took too long to answer'));
      expect(AiRing.instance.stateOf('t').restingAt(DateTime.now()), isFalse);
      expect(sent.length, 1, reason: 'a slow reply is not sent again by itself');
      expect(ChatRunner.instance.busy(chat.id), isFalse);
    });

    test('an answer that stops half way: "took too long" too', () async {
      answer = streams([_chunk({'content': 'Sunny is '})], hold: true);
      final (chat, reply) = asked('Who is Sunny?');
      final engine =
          ChatEngine(chat: chat, books: const {}, router: AiRouter(client: client(_wait(stall: 400)), pause: Duration.zero));
      await expectLater(engine.answer(ChatProgress(reply), onChange: () {}), throwsA(tooSlow('The answer stopped coming')));
      expect(reply.text, 'Sunny is ');
    });

    test('looked long enough: asked to answer from what it found, and it does', () async {
      replies = [looks, said('From what I found: no book has a memory yet.')];
      answer = inTurn;
      final (chat, reply) = asked('Tell me everything');
      final engine = ChatEngine(
        chat: chat,
        books: const {},
        router: AiRouter(client: client(AiPatience.talk), pause: Duration.zero),
        stream: false,
        lookFor: Duration.zero,
      );
      await engine.answer(ChatProgress(reply), onChange: () {});
      expect(sent.length, 2);
      // The first round looked; the second was told to answer.
      final second = sent[1]['messages']! as List;
      expect((second.last as Map)['content'], 'Answer now, from what you have found. Look nothing more up.');
      expect(sent[1]['tools'], isNotNull, reason: 'still offered: Claude turns down tool calls with no tools');
      expect(reply.text, 'From what I found: no book has a memory yet.');
      expect(reply.error, isNull);
    });

    test('looked long enough and still looking: its look-ups answered "no more", one call more is the answer', () async {
      replies = [looks, looks, said('From what I had: nothing yet.')];
      answer = inTurn;
      final (chat, reply) = asked('Tell me everything');
      final engine = ChatEngine(
        chat: chat,
        books: const {},
        router: AiRouter(client: client(AiPatience.talk), pause: Duration.zero),
        stream: false,
        lookFor: Duration.zero,
      );
      await engine.answer(ChatProgress(reply), onChange: () {});
      expect(sent.length, 3);
      final told = (sent[2]['messages']! as List).last as Map;
      expect(told['role'], 'tool');
      expect(told['content'], noMoreLookUps);
      expect(sent[2]['tools'], isNotNull);
      expect(reply.text, 'From what I had: nothing yet.');
    });

    test('a model that looks every round: the answer after the last round and one call more, never a loop', () async {
      // Looks again whatever it is told, until its look-ups are answered
      // "no more".
      answer = (req) async {
        final last = (sent.last['messages']! as List).last as Map;
        await inTurnOf(req, last['content'] == noMoreLookUps ? said('All I found.') : looks);
      };
      final (chat, reply) = asked('Tell me everything');
      final engine = ChatEngine(
        chat: chat,
        books: const {},
        router: AiRouter(client: client(AiPatience.talk), pause: Duration.zero),
        stream: false,
      );
      await engine.answer(ChatProgress(reply), onChange: () {});
      // Rounds 0 to maxRounds, and one call more.
      expect(sent.length, ChatEngine.maxRounds + 2);
      expect(reply.text, 'All I found.');
      expect(reply.error, isNull);
    });

    test('Stop before the provider answers at all: let go within a second, nothing more asked', () async {
      answer = (req) => Completer<void>().future;
      final (chat, reply) = asked('Who is Sunny?');
      final engine = ChatEngine(
        chat: chat,
        books: const {},
        router: AiRouter(client: client(AiPatience.talk), pause: Duration.zero),
        stream: false,
      );
      final p = ChatProgress(reply);
      final clock = Stopwatch()..start();
      Timer(const Duration(milliseconds: 300), () => p.stopped = true);
      await engine.answer(p, onChange: () {});
      expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
      expect(sent.length, 1);
      expect(reply.error, isNull);
    });

    test('with two keys, a slow reply is given up on with the first: the second is not asked', () async {
      final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var asked2 = 0;
      other.listen((req) async {
        asked2++;
        await utf8.decoder.bind(req).join();
        await inTurnOf(req, said('From the second key.'));
      });
      addTearDown(() => other.close(force: true));
      await AiRing.instance.put(AiKey(
        id: 'u',
        provider: AiProvider.custom,
        label: 'Spare',
        baseUrl: 'http://127.0.0.1:${other.port}/v1',
        secret: 's',
        models: const {AiJob.talker: 'other-model'},
      ));
      expect(AiRing.instance.forJob(AiJob.talker).map((k) => k.id), ['t', 'u']);
      answer = (req) => Completer<void>().future;
      final chat = ChatStore.instance.start(const []);
      final engine = ChatEngine(chat: chat, books: const {}, router: AiRouter(client: client(_quick), pause: Duration.zero));
      await ChatRunner.instance.ask(chat, 'Who is Sunny?', engine);
      expect(chat.messages.last.error, contains('took too long to answer'));
      expect(sent.length, 1);
      expect(asked2, 0, reason: 'too slow is said, not passed on to the next key');
      expect(AiRing.instance.stateOf('t').restingAt(DateTime.now()), isFalse);
    });
  });

  group('Talk, told to answer', () {
    test('a model that looks every round: the answer after the last round and one call more, never a loop', () async {
      final looks = {
        'choices': [
          {
            'message': {
              'role': 'assistant',
              'content': null,
              'tool_calls': [
                {
                  'id': 'c1',
                  'type': 'function',
                  'function': {'name': 'search_text', 'arguments': jsonEncode({'query': 'Sunny'})},
                },
              ],
            },
            'finish_reason': 'tool_calls',
          },
        ],
      };
      final done = {
        'choices': [
          {'message': {'role': 'assistant', 'content': 'Sunny survived the dark city.'}, 'finish_reason': 'stop'},
        ],
      };
      answer = (req) async {
        final last = (sent.last['messages']! as List).last as Map;
        await inTurnOf(req, last['content'] == noMoreLookUps ? done : looks);
      };
      final a = await engine(_memory(tmp), patience: AiPatience.talk).ask('Who is Sunny?', line: 2, here: 2);
      expect(sent.length, TalkEngine.maxRounds + 1);
      // The last round was told to answer, with the tools still offered.
      final lastRound = sent[TalkEngine.maxRounds - 1]['messages']! as List;
      expect((lastRound.last as Map)['content'], 'Answer now, from what you have found. Look nothing more up.');
      expect(sent.last['tools'], isNotNull);
      expect(a.text, 'Sunny survived the dark city.');
    });
  });
}

/// [reply], whole, as a provider that does not stream sends it.
Future<void> inTurnOf(HttpRequest req, Object reply) async {
  req.response.headers.contentType = ContentType.json;
  req.response.write(jsonEncode(reply));
  await req.response.close();
}

/// No overrides: HttpClient as it is outside tests.
class _Real extends HttpOverrides {}

/// A talk that says what it was asked, and when its answer is all in.
class _Watched extends TalkEngine {
  _Watched(String path, AiRouter router) : super(memoryPath: path, bookTitle: 'Shadow Slave', router: router);

  final asked = <String>[];
  bool done = false;

  @override
  Future<TalkAnswer> ask(
    String question, {
    int? line,
    int? here,
    String passage = '',
    List<String> journal = const [],
    void Function(String piece)? onText,
    bool theory = false,
    bool Function()? stopped,
  }) {
    asked.add(question);
    return super
        .ask(question,
            line: line,
            here: here,
            passage: passage,
            journal: journal,
            onText: onText,
            theory: theory,
            stopped: stopped)
        .whenComplete(() => done = true);
  }
}
