import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'ai_anthropic.dart';

/// How TomeVoice talks to a model: the OpenAI chat format, which nearly
/// every provider it offers speaks (Gemini through its OpenAI-compatible
/// endpoint, Inception, OpenRouter, Groq, OpenAI, DeepSeek, Mistral and the
/// rest, and any other the reader names), each one's differences in its
/// [AiStyle]; Claude in Anthropic's own Messages API (ai_anthropic.dart). Straight from the phone to the provider, with the reader's own
/// key: there is no TomeVoice server between.
///
/// dart:io only (no platform channel), so it works the same in a
/// background isolate and in the background worker's engine.

/// Where a call goes: a provider's base URL, a key and a model.
class AiEndpoint {
  const AiEndpoint({required this.baseUrl, required this.key, required this.model, this.style = AiStyle.plain});

  /// How the provider differs from the plain OpenAI format.
  final AiStyle style;

  /// The base the OpenAI paths hang from, without a trailing slash:
  /// `https://api.inceptionlabs.ai/v1`.
  final String baseUrl;
  final String key;
  final String model;

  Uri path(String p) {
    final base = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    return Uri.parse('$base/$p');
  }
}

/// How a provider differs from the plain OpenAI format (each one's, in
/// [AiProvider]): what it refuses, what it lacks, what it needs back.
class AiStyle {
  const AiStyle({
    this.temperature = true,
    this.jsonObject = true,
    this.models = const [],
    this.embedBatch = 64,
    this.reasoning = false,
    this.noThinkingForJson = false,
    this.anthropic = false,
  });

  static const plain = AiStyle();

  /// It takes a temperature (Claude's newest and Kimi's 400 on one).
  final bool temperature;

  /// It takes `response_format: json_object` (Claude's does not: the
  /// prompt asks for JSON, which the notes' prompt does anyway).
  final bool jsonObject;

  /// Its models, where it has no `/models` to list them.
  final List<String> models;

  /// The most texts one embeddings call may carry.
  final int embedBatch;

  /// Its thinking (`reasoning_content`) must be sent back with a reply's
  /// tool calls (DeepSeek's and Kimi's 400 on a tool loop otherwise).
  final bool reasoning;

  /// Thinking turned off for JSON calls (DeepSeek's: the notes come faster
  /// and cost less without it).
  final bool noThinkingForJson;

  /// Spoken to in its own format (Anthropic's Messages API), not OpenAI's.
  final bool anthropic;
}

/// Why a call failed, as the key ring needs to know it.
enum AiFailure {
  /// The key's quota is spent (HTTP 429, or the provider's quota error):
  /// it rests until [AiError.retryAfter], and the next key takes over.
  quota,

  /// The key was refused (401, 403): wrong, revoked or without access.
  refused,

  /// The provider failed (5xx, a timeout): tried again a little later.
  server,

  /// The request itself was wrong (400, 404, an unknown model): trying again
  /// will not mend it.
  request,

  /// No network, or the address does not answer.
  network,
}

class AiError implements Exception {
  const AiError(this.kind, this.message, {this.retryAfter, this.status, this.slow = false});

  final AiFailure kind;
  final String message;

  /// Given up on as too slow (no answer, or the answer stopped coming, for
  /// [AiClient.timeout]): the provider may well have done the work, and
  /// sending the same long prompt again, or to another key, pays for it
  /// twice. A smaller request is the cure.
  final bool slow;

  /// How long the key should rest, when the provider said or it can be told
  /// (a quota reset at the day's end).
  final Duration? retryAfter;
  final int? status;

  @override
  String toString() => 'AiError(${kind.name}${status == null ? '' : ' $status'}): $message';
}

/// A tool the model may call, in the OpenAI shape.
class AiTool {
  const AiTool({required this.name, required this.description, required this.parameters});

  final String name;
  final String description;

  /// A JSON schema for the arguments.
  final Map<String, Object?> parameters;

  Map<String, Object?> toJson() => {
        'type': 'function',
        'function': {'name': name, 'description': description, 'parameters': parameters},
      };
}

/// A call the model asked for: [arguments] as the JSON it sent.
class AiToolCall {
  const AiToolCall({required this.id, required this.name, required this.arguments});

  final String id;
  final String name;
  final String arguments;

  Map<String, Object?> get args {
    try {
      final v = jsonDecode(arguments);
      return v is Map ? v.cast<String, Object?>() : const {};
    } on FormatException {
      return const {};
    }
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'type': 'function',
        'function': {'name': name, 'arguments': arguments},
      };
}

/// Tokens a call used: as the provider counted them, or, when it did not
/// say, guessed at four characters a token.
class AiUsage {
  const AiUsage({this.input = 0, this.output = 0, this.guessed = false});

  final int input;
  final int output;
  final bool guessed;

  int get total => input + output;
}

class AiReply {
  const AiReply({
    required this.text,
    this.toolCalls = const [],
    this.usage = const AiUsage(),
    this.finish,
    this.reasoning = '',
    this.keepReasoning = false,
    this.raw,
  });

  final String text;

  /// The model's thinking, when it said it (`reasoning_content`), and
  /// whether its provider needs it back ([AiStyle.reasoning]).
  final String reasoning;
  final bool keepReasoning;

  /// The reply as its provider sent it, to send back as it was where the
  /// provider needs that (Claude's content blocks).
  final Object? raw;
  final List<AiToolCall> toolCalls;
  final AiUsage usage;

  /// Why it stopped: `stop`, `length`, `tool_calls`.
  final String? finish;

  /// The reply as a message to send back with the tools' answers.
  Map<String, Object?> get asMessage => {
        'role': 'assistant',
        'content': text.isEmpty ? null : text,
        if (toolCalls.isNotEmpty) 'tool_calls': [for (final c in toolCalls) c.toJson()],
        if (keepReasoning && reasoning.isNotEmpty) 'reasoning_content': reasoning,
        if (raw != null) 'raw': raw,
      };
}

/// A message, as the OpenAI format has them.
Map<String, Object?> aiMessage(String role, String content) => {'role': role, 'content': content};

/// The answer to a tool call, sent back to the model.
Map<String, Object?> aiToolAnswer(String id, String content) =>
    {'role': 'tool', 'tool_call_id': id, 'content': content};

/// How long a reply may keep a reader waiting who sits and watches it come
/// (Talk): the model's first word, the pause between words, and the answer
/// itself beginning. A provider's "still working" keep-alive (an SSE
/// comment, Claude's ping) is not a word: a line kept open with those and
/// nothing else is given up on all the same.
class AiPatience {
  const AiPatience({required this.first, required this.stall, this.answer});

  /// From sending to the model's first part (its thinking counts). Never
  /// shorter than [answer] when that is set ([firstPart]): a model that
  /// keeps its thinking to itself sends nothing until it answers.
  final Duration first;

  /// The wait for the first part as it is kept: [first], or [answer] when
  /// that is longer.
  Duration get firstPart {
    final a = answer;
    return a != null && a > first ? a : first;
  }

  /// From one part of a streamed reply to the next (its thinking counts).
  final Duration stall;

  /// From sending to the answer itself beginning (its words, or a call for
  /// a tool): a model may think only so long before it says anything. Null:
  /// as long as its thinking keeps coming.
  final Duration? answer;

  /// Talk's and the AI chat's: two minutes for the answer to begin (its
  /// first part, then, too), a minute between parts once they come.
  static const talk = AiPatience(
    first: Duration(seconds: 60),
    stall: Duration(seconds: 60),
    answer: Duration(seconds: 120),
  );
}

/// One reply's clock, for [AiPatience]: when it was sent, when the model
/// last said anything, and whether the answer itself has begun.
class AiWatch {
  AiWatch(this.patience) : _clock = Stopwatch()..start();

  final AiPatience patience;
  final Stopwatch _clock;
  Duration? _heard;
  bool _begun = false;

  /// The model said something: [answer], the answer itself (not thinking).
  void heard({bool answer = false}) {
    _heard = _clock.elapsed;
    if (answer) _begun = true;
  }

  /// How much longer the next part may take; zero or less: too long.
  Duration get left {
    final now = _clock.elapsed;
    final heard = _heard;
    var left = heard == null ? patience.firstPart - now : patience.stall - (now - heard);
    final a = patience.answer;
    if (a != null && !_begun && a - now < left) left = a - now;
    return left;
  }

  /// Why it was given up on.
  AiError get tooSlow {
    if (_heard == null) return const AiError(AiFailure.server, 'The provider took too long to answer', slow: true);
    final a = patience.answer;
    if (a != null && !_begun && _clock.elapsed >= a) {
      return const AiError(AiFailure.server, 'The model thought too long without answering', slow: true);
    }
    return const AiError(AiFailure.server, 'The answer stopped coming', slow: true);
  }
}

/// The lines of a streamed reply, one at a time, under an [AiWatch]: given
/// up on (an [AiError], too slow) when the watch runs out; at an end when
/// the reply is, or when [stopped] (looked at every second, so a reader
/// who closes Talk while nothing comes lets it go then, not when the next
/// line does).
class AiLines {
  AiLines(HttpClientResponse res, this.watch, this.stopped)
      : _lines = StreamIterator(res.transform(utf8.decoder).transform(const LineSplitter()));

  final AiWatch watch;
  final bool Function()? stopped;
  final StreamIterator<String> _lines;
  Future<bool>? _next;

  /// The next line; null at the end, or when stopped.
  Future<String?> next() async {
    while (true) {
      if (stopped?.call() ?? false) return null;
      final left = watch.left;
      if (left <= Duration.zero) throw watch.tooSlow;
      final next = _next ??= _lines.moveNext();
      final bool more;
      try {
        more = await next.timeout(left < _look ? left : _look);
      } on TimeoutException {
        continue;
      }
      _next = null;
      return more ? _lines.current : null;
    }
  }

  /// The connection let go (the provider stops writing, and billing).
  Future<void> cancel() => _lines.cancel();
}

/// How often a wait looks whether the reader has stopped it.
const _look = Duration(seconds: 1);

/// [req] sent, and its response: within [limit] (a [TimeoutException]
/// past it); null when [stopped] first (looked at every second), [req] let
/// go then, so a reader who closes Talk or stops a chat before the provider
/// answers at all is not kept waiting, nor billed for the rest.
Future<HttpClientResponse?> aiResponse(HttpClientRequest req, Duration limit, bool Function()? stopped) async {
  final coming = req.close();
  if (stopped == null) return coming.timeout(limit);
  final clock = Stopwatch()..start();
  while (true) {
    if (stopped()) {
      coming.ignore();
      req.abort();
      return null;
    }
    final left = limit - clock.elapsed;
    if (left <= Duration.zero) throw TimeoutException('No answer', limit);
    try {
      return await coming.timeout(left < _look ? left : _look);
    } on TimeoutException {
      continue;
    }
  }
}

class AiClient {
  AiClient({HttpClient? http, this.timeout = const Duration(minutes: 3), this.patience})
      : _http = http ?? HttpClient();

  final HttpClient _http;

  /// How long a reply may take to begin, and between parts of a streamed one.
  final Duration timeout;

  /// Tighter limits for chat calls a reader sits and watches (Talk's); null:
  /// [timeout] for the first part and between parts.
  final AiPatience? patience;

  AiWatch _watch() => AiWatch(patience ?? AiPatience(first: timeout, stall: timeout));

  void close() => _http.close(force: true);

  /// One chat call. [json] asks for a JSON object back (the notes); [tools]
  /// lets the model ask for more (search the book, a card). With [onText]
  /// the reply streams, each piece given as it comes, and the whole is
  /// still returned at the end.
  Future<AiReply> chat(
    AiEndpoint to,
    List<Map<String, Object?>> messages, {
    List<AiTool> tools = const [],
    bool json = false,
    int? maxTokens,
    double? temperature,
    void Function(String piece)? onText,
    bool Function()? stopped,
  }) async {
    final style = to.style;
    final watch = _watch();
    if (style.anthropic) {
      return anthropicChat(_http, timeout, to, messages,
          tools: tools, maxTokens: maxTokens, onText: onText, stopped: stopped, watch: watch);
    }
    final body = <String, Object?>{
      'model': to.model,
      // The Messages API's own copy of a reply goes no further.
      'messages': [
        for (final m in messages) m.containsKey('raw') ? (Map.of(m)..remove('raw')) : m,
      ],
      if (tools.isNotEmpty) 'tools': [for (final t in tools) t.toJson()],
      if (json && style.jsonObject) 'response_format': {'type': 'json_object'},
      if (json && style.noThinkingForJson) 'thinking': {'type': 'disabled'},
      if (maxTokens != null) 'max_tokens': maxTokens,
      if (temperature != null && style.temperature) 'temperature': temperature,
      if (onText != null) 'stream': true,
    };
    // Not streamed, the reply begins only once the answer is done.
    final p = watch.patience;
    final res = await _send(to, 'chat/completions', body,
        wait: onText == null ? p.answer ?? p.first : watch.left, stopped: stopped);
    // Stopped before the provider answered: nothing came.
    if (res == null) return const AiReply(text: '');
    if (onText == null) {
      final raw = await _read(res, wait: patience == null ? null : p.stall);
      final Object? v;
      try {
        v = jsonDecode(raw);
      } on FormatException {
        throw AiError(AiFailure.server, 'The provider sent back something that is not JSON', status: res.statusCode);
      }
      return parseChatReply(v, sent: messages, keepReasoning: style.reasoning);
    }
    return _stream(res, messages, onText, stopped, watch, keepReasoning: style.reasoning);
  }

  /// The models a key may use, by id, as the provider lists them.
  Future<List<String>> models(AiEndpoint to) async {
    if (to.style.anthropic) return anthropicModels(_http, timeout, to);
    // A provider with no list: its known models, once a call shows the key
    // works.
    if (to.style.models.isNotEmpty) {
      await chat(AiEndpoint(baseUrl: to.baseUrl, key: to.key, model: to.style.models.first, style: to.style),
          [aiMessage('user', 'Say OK.')], maxTokens: 300);
      return [...to.style.models];
    }
    final res = (await _send(to, 'models', null))!;
    final v = jsonDecode(await _read(res));
    final data = v is Map ? v['data'] : null;
    if (data is! List) return const [];
    final ids = [
      for (final m in data)
        if (m is Map && m['id'] is String) (m['id'] as String).replaceFirst(RegExp('^models/'), ''),
    ]..sort();
    return ids;
  }

  /// Vectors for [texts], for meaning search; only some providers have it.
  Future<List<List<double>>> embed(AiEndpoint to, List<String> texts) async {
    // A provider that takes fewer texts a call than were asked: in turns.
    final most = to.style.embedBatch;
    if (texts.length > most) {
      return [
        for (var i = 0; i < texts.length; i += most) ...await embed(to, texts.sublist(i, math.min(texts.length, i + most))),
      ];
    }
    final res = (await _send(to, 'embeddings', {'model': to.model, 'input': texts}))!;
    final v = jsonDecode(await _read(res));
    final data = v is Map ? v['data'] : null;
    if (data is! List) throw const AiError(AiFailure.server, 'No vectors came back');
    return [
      for (final d in data)
        [for (final x in (d as Map)['embedding'] as List) (x as num).toDouble()],
    ];
  }

  /// [path] asked of the provider; null only when [stopped] before it answered.
  Future<HttpClientResponse?> _send(AiEndpoint to, String path, Map<String, Object?>? body,
      {Duration? wait, bool Function()? stopped}) async {
    HttpClientRequest? req;
    try {
      req = body == null ? await _http.getUrl(to.path(path)) : await _http.postUrl(to.path(path));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${to.key}');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json, text/event-stream');
      // OpenRouter shows the app's name on its own usage page; nothing of the
      // reader's goes with it.
      req.headers.set('X-Title', 'TomeVoice');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await aiResponse(req, wait ?? timeout, stopped);
      if (res == null) return null;
      if (res.statusCode >= 200 && res.statusCode < 300) return res;
      final text = await _read(res).catchError((_) => '');
      throw errorFromResponse(res.statusCode, text, retryAfter: res.headers.value(HttpHeaders.retryAfterHeader));
    } on AiError {
      rethrow;
    } on TimeoutException {
      // Given up on: the connection is closed, not left to run on.
      req?.abort();
      throw const AiError(AiFailure.server, 'The provider took too long to answer', slow: true);
    } on SocketException catch (e) {
      throw AiError(AiFailure.network, e.message);
    } on HandshakeException catch (e) {
      throw AiError(AiFailure.network, e.message);
    } on HttpException catch (e) {
      throw AiError(AiFailure.network, e.message);
    }
  }

  /// The whole body as text. Whatever goes wrong while it comes (the
  /// network dropped half way, Wi-Fi to mobile data, a stall) is an
  /// [AiError], as for the request itself: anything else got past the
  /// router and the builder, and a build stopped there with no word.
  Future<String> _read(HttpClientResponse res, {Duration? wait}) async {
    try {
      return await res.transform(utf8.decoder).join().timeout(wait ?? timeout);
    } on TimeoutException {
      throw const AiError(AiFailure.server, 'The answer stopped coming', slow: true);
    } on SocketException catch (e) {
      throw AiError(AiFailure.network, e.message);
    } on HandshakeException catch (e) {
      throw AiError(AiFailure.network, e.message);
    } on HttpException catch (e) {
      throw AiError(AiFailure.network, e.message);
    } on FormatException {
      throw const AiError(AiFailure.server, 'The provider sent back text that could not be read');
    }
  }

  /// A streamed reply read as it comes, under [watch] (see [AiLines]).
  /// [stopped] true (the reader pressed Stop, or closed Talk): the
  /// connection is let go at once, so the provider stops writing, and stops
  /// billing, the rest.
  Future<AiReply> _stream(HttpClientResponse res, List<Map<String, Object?>> sent, void Function(String) onText,
      bool Function()? stopped, AiWatch watch, {bool keepReasoning = false}) async {
    final text = StringBuffer();
    final thinking = StringBuffer();
    final calls = <int, ({String id, String name, StringBuffer args})>{};
    String? finish;
    AiUsage? usage;
    final lines = AiLines(res, watch, stopped);
    try {
      for (String? line; (line = await lines.next()) != null;) {
        // A comment (": PROCESSING") only keeps the line open: not the model.
        if (!line!.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data == '[DONE]') break;
        final Object? v;
        try {
          v = jsonDecode(data);
        } on FormatException {
          continue;
        }
        if (v is! Map) continue;
        if (v['error'] != null) throw errorFromResponse(500, data);
        final u = v['usage'];
        if (u is Map) usage = _usage(u);
        final choices = v['choices'];
        if (choices is! List || choices.isEmpty) continue;
        final c = choices.first as Map;
        finish = c['finish_reason'] as String? ?? finish;
        final delta = c['delta'];
        final piece = delta is Map ? delta['content'] : null;
        final tc = delta is Map ? delta['tool_calls'] : null;
        // Thinking, a role, an empty piece: the model at work. Words, a tool
        // call, the end: the answer itself.
        watch.heard(answer: piece is String && piece.isNotEmpty || tc is List && tc.isNotEmpty || finish != null);
        if (delta is! Map) continue;
        final thought = delta['reasoning_content'];
        if (thought is String) thinking.write(thought);
        if (piece is String && piece.isNotEmpty) {
          text.write(piece);
          onText(piece);
        }
        if (tc is List) {
          for (final t in tc) {
            if (t is! Map) continue;
            final i = t['index'] as int? ?? 0;
            final f = t['function'] as Map?;
            final was = calls[i];
            final call = was ??
                (id: t['id'] as String? ?? 'call_$i', name: f?['name'] as String? ?? '', args: StringBuffer());
            if (was == null) calls[i] = call;
            final a = f?['arguments'];
            if (a is String) call.args.write(a);
          }
        }
      }
    } on SocketException catch (e) {
      throw AiError(AiFailure.network, e.message);
    } on HandshakeException catch (e) {
      throw AiError(AiFailure.network, e.message);
    } on HttpException catch (e) {
      throw AiError(AiFailure.network, e.message);
    } finally {
      await lines.cancel();
    }
    final whole = text.toString();
    return AiReply(
      text: whole,
      toolCalls: [
        for (final c in calls.values) AiToolCall(id: c.id, name: c.name, arguments: c.args.toString()),
      ],
      usage: usage ?? guessUsage(sent, whole),
      finish: finish,
      reasoning: thinking.toString(),
      keepReasoning: keepReasoning,
    );
  }
}

/// A non-streamed chat reply, read.
AiReply parseChatReply(Object? v, {required List<Map<String, Object?>> sent, bool keepReasoning = false}) {
  if (v is! Map) throw const AiError(AiFailure.server, 'The provider sent back no reply');
  if (v['error'] != null) throw errorFromResponse(500, jsonEncode(v));
  final choices = v['choices'];
  if (choices is! List || choices.isEmpty) throw const AiError(AiFailure.server, 'The reply was empty');
  final c = choices.first as Map;
  final m = c['message'] as Map? ?? const {};
  final content = m['content'];
  final text = content is String
      ? content
      : content is List
          ? [
              for (final p in content)
                if (p is Map && p['text'] is String) p['text'] as String,
            ].join()
          : '';
  final calls = [
    for (final t in (m['tool_calls'] as List? ?? const []))
      if (t is Map)
        AiToolCall(
          id: t['id'] as String? ?? '',
          name: (t['function'] as Map?)?['name'] as String? ?? '',
          arguments: (t['function'] as Map?)?['arguments'] as String? ?? '{}',
        ),
  ];
  final u = v['usage'];
  final thought = m['reasoning_content'];
  return AiReply(
    text: text,
    toolCalls: calls,
    usage: u is Map ? _usage(u) : guessUsage(sent, text),
    finish: c['finish_reason'] as String?,
    reasoning: thought is String ? thought : '',
    keepReasoning: keepReasoning,
  );
}

AiUsage _usage(Map u) => AiUsage(
      input: (u['prompt_tokens'] as num?)?.toInt() ?? 0,
      output: (u['completion_tokens'] as num?)?.toInt() ?? 0,
    );

/// Tokens guessed at four characters each, for a provider that did not count.
AiUsage guessUsage(List<Map<String, Object?>> sent, String reply) {
  var chars = 0;
  for (final m in sent) {
    final c = m['content'];
    if (c is String) chars += c.length;
  }
  return AiUsage(input: (chars / 4).ceil(), output: (reply.length / 4).ceil(), guessed: true);
}

/// What an error response means for the key: spent, refused, a fault of
/// the provider's or of the request. A spent quota says how long to rest
/// when it can be told: the provider's Retry-After, Gemini's retryDelay,
/// or, for a day's quota, until it resets (midnight in California, where
/// Google resets them).
AiError errorFromResponse(int status, String body, {String? retryAfter, DateTime? now}) {
  String message = body.trim();
  Object? v;
  try {
    v = jsonDecode(body);
  } on FormatException {
    v = null;
  }
  Object? err = v is Map ? v['error'] : null;
  if (v is List && v.isNotEmpty && v.first is Map) err = (v.first as Map)['error'];
  if (err is Map && err['message'] is String) message = err['message'] as String;
  if (err is String) message = err;
  if (message.length > 300) message = '${message.substring(0, 300)}…';
  final lower = body.toLowerCase();

  Duration? rest;
  final header = int.tryParse(retryAfter ?? '');
  if (header != null) rest = Duration(seconds: header);
  final delay = RegExp(r'"retryDelay"\s*:\s*"(\d+(?:\.\d+)?)s"').firstMatch(body);
  if (rest == null && delay != null) rest = Duration(milliseconds: (double.parse(delay.group(1)!) * 1000).round());

  final spent = status == 429 ||
      lower.contains('resource_exhausted') ||
      lower.contains('quota') && (status == 403 || status == 400) ||
      lower.contains('insufficient_quota');
  if (spent) {
    final daily = lower.contains('perday') || lower.contains('per day') || lower.contains('daily');
    if (daily && (rest == null || rest < const Duration(minutes: 10))) rest = untilQuotaDay(now ?? DateTime.now());
    return AiError(AiFailure.quota, message.isEmpty ? 'The key has used up its quota for now' : message,
        retryAfter: rest ?? const Duration(minutes: 1), status: status);
  }
  if (status == 401 || status == 403) {
    return AiError(AiFailure.refused, message.isEmpty ? 'The key was refused' : message, status: status);
  }
  if (status == 408 || status >= 500) {
    return AiError(AiFailure.server, message.isEmpty ? 'The provider failed ($status)' : message,
        retryAfter: rest, status: status);
  }
  return AiError(AiFailure.request, message.isEmpty ? 'The provider turned the request down ($status)' : message,
      status: status);
}

/// Until the next midnight Pacific time, when Google's daily quotas reset:
/// eight hours after midnight UTC (seven in summer time, an hour early then,
/// which only means one early try).
Duration untilQuotaDay(DateTime now) {
  final utc = now.toUtc();
  var reset = DateTime.utc(utc.year, utc.month, utc.day, 8);
  if (!reset.isAfter(utc)) reset = reset.add(const Duration(days: 1));
  return reset.difference(utc) + const Duration(minutes: 2);
}
