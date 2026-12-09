import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../journal.dart';
import '../../prefs.dart';
import '../../theme.dart';
import '../../ui.dart';
import '../ai_router.dart';
import '../ai_consent.dart';
import '../ai_report.dart';
import '../ai_screen.dart' show wakeTime;
import '../composer.dart';
import '../memory/memory_db.dart';
import '../memory/theories.dart';
import 'answer_pack.dart' show journalFor;
import 'talk_engine.dart';

/// One turn shown in the sheet.
class _Turn {
  _Turn.mine(this.text)
      : mine = true,
        question = '',
        theory = false,
        sources = const {};
  _Turn.ai([this.question = '', this.theory = false])
      : mine = false,
        text = '',
        sources = const {};

  final bool mine;
  String text;
  Map<int, TalkSource> sources;
  bool done = false;
  String? error;

  /// The question an answer is to, and whether it was a theory.
  final String question;
  final bool theory;

  /// An answer held back by the check ([aiAnswerHeld]), or one the reader
  /// reported: not shown, said or kept.
  bool held = false;
  bool reported = false;
  bool get hidden => held || reported;
}

/// Opens Talk over the reader: half the screen, the book still showing
/// (and still read aloud) above it.
Future<void> showTalk(
  BuildContext context, {
  required String bookId,
  required String bookTitle,
  required String memoryPath,
  required JournalStamp Function() stampNow,
  required int? Function() line,
  required int? Function() here,
  required String Function() passage,
  required void Function(MemoryPlace place) onLook,
  String? firstQuestion,
  TalkEngine? engine,
  Future<void> Function(String text)? onSay,
  VoidCallback? onHush,
}) async {
  if (!await ensureAiConsent(context) || !context.mounted) return;
  await showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      isScrollControlled: true,
      useSafeArea: true,
      // The page shows through above: it is still the book being talked of.
      barrierColor: Colors.black26,
      builder: (_) => TalkSheet(
        bookId: bookId,
        bookTitle: bookTitle,
        memoryPath: memoryPath,
        stampNow: stampNow,
        line: line,
        here: here,
        passage: passage,
        onLook: onLook,
        firstQuestion: firstQuestion,
        engine: engine,
        onSay: onSay,
        onHush: onHush,
      ),
    );
}

/// Talk: questions about the book answered from its memory, each answer
/// citing chapters a tap looks at; kept in the book's journal when closed.
class TalkSheet extends StatefulWidget {
  const TalkSheet({
    super.key,
    required this.bookId,
    required this.bookTitle,
    required this.memoryPath,
    required this.stampNow,
    required this.line,
    required this.here,
    required this.passage,
    required this.onLook,
    this.firstQuestion,
    this.engine,
    this.journal,
    this.onSay,
    this.onHush,
    this.sendReport,
  });

  final String bookId;
  final String bookTitle;
  final String memoryPath;
  final JournalStamp Function() stampNow;

  /// The spoiler line, when the guard is on (null: off).
  final int? Function() line;
  final int? Function() here;
  final String Function() passage;
  final void Function(MemoryPlace place) onLook;
  final String? firstQuestion;
  final TalkEngine? engine;
  final JournalStore? journal;

  /// An answer said aloud in the reading voice, and the saying stopped.
  final Future<void> Function(String text)? onSay;
  final VoidCallback? onHush;

  /// Where a report goes (the developer's form by default); for tests.
  final Future<bool> Function(Map<String, String> report)? sendReport;

  @override
  State<TalkSheet> createState() => _TalkSheetState();
}

class _TalkSheetState extends State<TalkSheet> {
  late final TalkEngine _engine = widget.engine ??
      TalkEngine(
        memoryPath: widget.memoryPath,
        bookTitle: widget.bookTitle,
        ownKnowledge: _prefs.aiOwnKnowledge,
        length: AnswerLength.values.firstWhere((l) => l.name == _prefs.aiLength, orElse: () => AnswerLength.normal),
      );
  final _turns = <_Turn>[];
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _sheet = DraggableScrollableController();
  bool _busy = false;
  JournalStamp? _stamp;

  /// The next thing sent is a theory: kept, weighed, and checked as the
  /// story goes on.
  bool _theory = false;

  JournalStore get _journal => widget.journal ?? JournalStore.instance;

  @override
  void initState() {
    super.initState();
    final q = widget.firstQuestion;
    if (q != null) WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_ask(q)));
  }

  ListeningPrefs get _prefs => ListeningPrefs.loaded ?? ListeningPrefs.memory;

  void _say(String text) {
    final say = widget.onSay;
    if (say != null) unawaited(say(text));
  }

  @override
  void dispose() {
    widget.onHush?.call();
    unawaited(_keep());
    _input.dispose();
    _focus.dispose();
    _scroll.dispose();
    _sheet.dispose();
    super.dispose();
  }

  /// A question of the reader's own, kept as a button for every book.
  Future<void> _addPrompt() async {
    final prefs = ListeningPrefs.loaded;
    if (prefs == null) return;
    final typed = await askText(
      context,
      title: 'A question of your own',
      message: 'Kept as a button here, for every book. Hold it to take it away.',
      hint: 'What would the main character do next?',
    );
    final q = typed?.trim() ?? '';
    if (q.isEmpty || prefs.aiPrompts.contains(q) || !mounted) return;
    setState(() => prefs.aiPrompts.add(q));
    prefs.save();
  }

  Future<void> _forgetPrompt(String q) async {
    final prefs = ListeningPrefs.loaded;
    if (prefs == null) return;
    final sure = await confirm(context, title: 'Take this question away?', body: q, action: 'Take it away');
    if (!sure || !mounted) return;
    setState(() => prefs.aiPrompts.remove(q));
    prefs.save();
  }

  /// The talk kept in the book's journal, stamped where the story was when
  /// it began.
  Future<void> _keep() async {
    if (!(ListeningPrefs.loaded?.aiKeepTalks ?? true)) return;
    // Its [S3] marks kept as the chapters they named: the sources go.
    String kept(_Turn t) => t.text
        .replaceAllMapped(citeMarks, (m) {
          final labels = {
            for (final n in citeNumbers(m.group(0)!))
              // A place in this book, or one in an earlier book ("Book One · ch 4").
              if (t.sources[n]?.place != null || (t.sources[n]?.label.contains(' · ch ') ?? false))
                t.sources[n]!.label,
          };
          return labels.isEmpty ? '' : ' (${labels.join(', ')})';
        })
        .replaceAll('**', '')
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .replaceAllMapped(RegExp(r'\s+([.,;:!?])'), (m) => m.group(1)!)
        .trim();
    // An answer cut short (Talk closed while it came) is not kept as if it
    // were whole; nor is the question it was to.
    bool unfinished(int i) => i < _turns.length && !_turns[i].mine && !_turns[i].done;
    final lines = [
      for (final (i, t) in _turns.indexed)
        if (t.text.trim().isNotEmpty && t.error == null && !t.hidden && !unfinished(t.mine ? i + 1 : i))
          TalkLine(mine: t.mine, text: t.mine ? t.text.trim() : kept(t)),
    ];
    if (!lines.any((l) => !l.mine)) return;
    await _journal.put(JournalEntry(
      id: JournalStore.newId(),
      bookId: widget.bookId,
      bookTitle: widget.bookTitle,
      created: DateTime.now().toUtc(),
      stamp: _stamp ?? widget.stampNow(),
      talk: lines,
    ));
  }

  /// The earlier books of the series this one carries on from, by id: their
  /// titles, and how far the reader went in each (null: all of it).
  Map<String, ({String title, int? upTo})> _earlier = const {};

  /// The reader's journal for the book, within the line, for the AI to read;
  /// then what they wrote of the earlier books of its series.
  List<String> _journalLines(int? line) => [
        for (final e in _journal.all)
          if (e.bookId == widget.bookId && !e.isTalk && (line == null || e.stamp.chapter <= line))
            '${e.stamp.label}, ${e.created.toLocal().toString().substring(0, 10)}: ${e.words}',
        for (final e in _journal.all)
          if (_earlier[e.bookId] case final b?
              when !e.isTalk && (b.upTo == null || e.stamp.chapter <= b.upTo!))
            'In ${b.title}, ${e.stamp.label}, ${e.created.toLocal().toString().substring(0, 10)}: ${e.words}',
      ];

  void _toEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) {
        final end = _scroll.position.maxScrollExtent;
        if (Motion.reduced(context)) {
          _scroll.jumpTo(end);
        } else {
          unawaited(_scroll.animateTo(end, duration: Motion.standard, curve: Motion.out));
        }
      }
    });
  }

  /// [question] asked: [typed] in the box (cleared, and a theory when that
  /// is the mode), or a starting question (the box left as it is). [again]:
  /// the failed answer this one takes the place of, its question kept.
  Future<void> _ask(String question, {bool typed = false, _Turn? again}) async {
    final q = question.trim();
    if (q.isEmpty || _busy) return;
    // Busy at once, before anything is waited for: two quick taps asked
    // twice (two calls paid for, a theory kept twice).
    setState(() => _busy = true);
    if (MemoryDb.existsAt(widget.memoryPath)) {
      try {
        _earlier = {
          for (final b in await earlierBooksOff(widget.memoryPath)) b.id: (title: b.title, upTo: b.upTo),
        };
      } on Object {
        _earlier = const {};
      }
      if (!mounted) return;
    }
    _stamp ??= widget.stampNow();
    // A theory asked again is weighed as one again, but not kept twice.
    final theory = again?.theory ?? (typed && _theory);
    final answer = _Turn.ai(q, theory);
    setState(() {
      if (typed) _theory = false;
      final at = again == null ? -1 : _turns.indexOf(again);
      if (at >= 0) {
        _turns[at] = answer;
      } else {
        _turns
          ..add(_Turn.mine(theory ? 'My theory: $q' : q))
          ..add(answer);
      }
      if (typed) _input.clear();
    });
    if (theory && again == null) unawaited(addTheoryOff(widget.memoryPath, q, widget.here() ?? 0));
    _toEnd();
    final line = widget.line();
    try {
      final a = await _engine.ask(
        q,
        line: line,
        here: widget.here(),
        passage: widget.passage(),
        journal: (ListeningPrefs.loaded?.aiUseJournal ?? true) ? journalFor(q, _journalLines(line)) : const [],
        theory: theory,
        // Closed while it answers: the reply is let go, not paid to the end.
        stopped: () => !mounted,
        onText: (piece) {
          if (!mounted) return;
          setState(() {
            answer.text += piece;
            if (aiAnswerHeld(answer.text)) answer.held = true;
          });
          _toEnd();
        },
      );
      if (!mounted) return;
      setState(() {
        answer
          ..text = a.text
          ..sources = a.sources
          ..done = true
          ..held = answer.held || aiAnswerHeld(a.text);
        // Nothing came back: said, not left "Remembering…" for ever.
        if (a.text.trim().isEmpty) answer.error = 'The AI sent back no answer. Ask again, or try another model.';
      });
      if (_prefs.aiSpeak && !answer.held) _say(a.text);
    } on AiResting catch (e) {
      if (!mounted) return;
      setState(() => answer.error = e.until != null && e.unreachable
          ? 'The AI ${e.last!.slow ? 'took too long to answer' : 'could not be reached'}. Is the phone online? '
              'Ask again in a moment.'
          : e.until != null
          ? 'Every key has used its quota for now. Ask again at ${wakeTime(e.until!)}.'
          : e.last == null
              ? 'No key can talk yet: give one a model for Talking, in AI settings.'
              : 'The AI could not answer: ${e.last!.message}');
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => answer.error = 'The AI could not answer: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
      _toEnd();
    }
  }

  @override
  Widget build(BuildContext context) {
    final line = widget.line();
    // The box sits a real gap above the gesture bar, or above the keyboard
    // when it is up: the sheet rises with it.
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final foot = math.max(keyboard, MediaQuery.viewPaddingOf(context).bottom);
    _roomOver(keyboard);
    return DraggableScrollableSheet(
      controller: _sheet,
      expand: false,
      initialChildSize: 0.62,
      minChildSize: 0.35,
      maxChildSize: 0.95,
      builder: (context, sheetScroll) => Listener(
        onPointerDown: (_) => _fingers++,
        onPointerUp: (_) => _fingers = (_fingers - 1).clamp(0, 10),
        onPointerCancel: (_) => _fingers = (_fingers - 1).clamp(0, 10),
        child: Padding(
          padding: EdgeInsets.only(bottom: foot),
          child: Column(
            children: [
              SheetHeader(
                'Talk about ${widget.bookTitle}',
                subtitle: line == null
                    ? 'Answers by AI, which can be wrong'
                    : 'Answers by AI, keeping to chapter ${line + 1}',
                trailing: widget.onSay == null ? null : _aloud(context),
              ),
              Expanded(
                child: _turns.isEmpty
                    ? _starters(context, sheetScroll)
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.m),
                        itemCount: _turns.length,
                        itemBuilder: (context, i) => _turn(context, _turns[i]),
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.l),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // What a theory is, said while one is being written.
                    AnimatedSize(
                      duration: Motion.of(context, Motion.standard),
                      curve: Motion.out,
                      alignment: Alignment.bottomCenter,
                      child: _theory
                          ? Padding(
                              padding: const EdgeInsets.fromLTRB(Gap.s, 0, Gap.s, Gap.s),
                              child: Text(
                                'Your guess is kept. As you read on, Talk tells you when the book proves it right '
                                'or wrong.',
                                style: Skin.ui(size: 13, weight: FontWeight.w500, color: Skin.inkSoftOn(context))
                                    .copyWith(height: 1.35),
                              ),
                            )
                          : const SizedBox(width: double.infinity),
                    ),
                    AiComposer(
                      controller: _input,
                      focusNode: _focus,
                      hint: _theory ? 'Your theory: what you think is going on' : 'Ask about the book',
                      sendTooltip: _theory ? 'Keep my theory' : 'Ask',
                      busy: _busy,
                      onSend: (v) => unawaited(_ask(v, typed: true)),
                      leading: SizedBox(
                        width: _modeWidth(context),
                        child: ChoiceRow<bool>(
                          options: const [(false, 'Ask'), (true, 'Theory')],
                          value: _theory,
                          minSegment: 64,
                          onChanged: (v) => setState(() => _theory = v),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// With the keyboard up, the sheet drawn tall enough for its heading, a
  /// little of the talk and the box above the keyboard: half the screen
  /// less a keyboard left them no room.
  ///
  /// Once for each time the keyboard comes up (following it as it rises),
  /// and never under a finger: built again for every piece of a streamed
  /// answer, it pulled back a sheet the reader was dragging down.
  void _roomOver(double keyboard) {
    if (keyboard <= 0) {
      _grownFor = 0;
      return;
    }
    if (keyboard == _grownFor || _fingers > 0) return;
    _grownFor = keyboard;
    final height = MediaQuery.sizeOf(context).height - MediaQuery.paddingOf(context).top;
    if (height <= 0) return;
    final want = ((keyboard + 380) / height).clamp(0.35, 0.95);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _fingers > 0 || !_sheet.isAttached || _sheet.size >= want - 0.001) return;
      _sheet.jumpTo(want);
    });
  }

  /// The keyboard's height the sheet last grew for (0: it is down).
  double _grownFor = 0;

  /// Fingers on the sheet: while any is, it is not moved under them.
  int _fingers = 0;

  /// As wide as Ask and Theory need side by side (as ChoiceRow measures
  /// them), so neither is cut short.
  double _modeWidth(BuildContext context) {
    double segment(String label) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: Skin.ui(size: 13.5, weight: FontWeight.w700)),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final w = painter.width;
      painter.dispose();
      return math.max(64, w + Gap.m * 2 + 2);
    }

    return segment('Ask') + segment('Theory') + 8;
  }

  /// Answers said aloud, or not: a labelled switch beside the title.
  Widget _aloud(BuildContext context) {
    final on = _prefs.aiSpeak;
    final color = on ? Skin.accentInkOf(context) : Skin.inkSoftOn(context);
    return Semantics(
      toggled: on,
      child: Tooltip(
        message: on ? 'Answers aloud: on' : 'Answers aloud: off',
        child: Capsule(
          logName: 'Answers aloud',
          color: on ? Skin.accentOf(context).withValues(alpha: 0.18) : null,
          padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
          onTap: () {
            setState(() => _prefs.aiSpeak = !_prefs.aiSpeak);
            _prefs.save();
            if (!_prefs.aiSpeak) widget.onHush?.call();
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(on ? Icons.volume_up_rounded : Icons.volume_off_rounded, size: 18, color: color),
              const SizedBox(width: 6),
              Text('Read aloud', style: Skin.ui(size: 13, weight: FontWeight.w700, color: color)),
            ],
          ),
        ),
      ),
    );
  }

  /// Before the first question: a line on what Talk is, then the questions
  /// it starts from, grouped: catching up, asking, and a theory.
  Widget _starters(BuildContext context, ScrollController sheetScroll) {
    final own = ListeningPrefs.loaded?.aiPrompts ?? const <String>[];
    final catchUp = Skin.accentMarkOf(context);
    final ask = Skin.inkSoftOn(context);
    return ListView(
      controller: sheetScroll,
      padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.s),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Gap.s),
          child: Text(
            'Answers come from what TomeVoice remembers of the book, and name the chapters they come from.',
            style: Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.4),
          ),
        ),
        const SizedBox(height: Gap.l),
        _group(context, 'Catch up', [
          for (final s in const [
            'What just happened?',
            'Catch me up in two minutes',
            'Catch me up in ten minutes, in detail',
          ])
            _starter(context, s, dot: catchUp, onTap: () => unawaited(_ask(s))),
        ]),
        const SizedBox(height: Gap.l),
        _group(context, 'Ask', [
          for (final s in const ['Who is in this chapter?', 'What mysteries are still open?'])
            _starter(context, s, dot: ask, onTap: () => unawaited(_ask(s))),
          // The reader's own, kept for every book: held, one goes.
          for (final s in own)
            _starter(
              context,
              s,
              dot: ask,
              hollow: true,
              onTap: () => unawaited(_ask(s)),
              onLongPress: () => unawaited(_forgetPrompt(s)),
            ),
          _starter(
            context,
            'Your own',
            detail: own.isEmpty ? 'A question kept here, for every book' : 'Hold one of yours to take it away',
            lead: Icon(Icons.add_rounded, size: 18, color: Skin.accentInkOf(context)),
            onTap: () => unawaited(_addPrompt()),
          ),
        ]),
        const SizedBox(height: Gap.l),
        _group(context, 'Theory', [
          _starter(
            context,
            'I have a theory…',
            detail: 'Kept, and checked as the story goes on',
            dot: Skin.cautionOn(context),
            onTap: () {
              setState(() => _theory = true);
              _focus.requestFocus();
            },
          ),
        ]),
      ],
    );
  }

  /// A few starting questions under a small heading, on one card.
  Widget _group(BuildContext context, String title, List<Widget> rows) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.s, 0, Gap.s, Gap.s),
            child: Eyebrow(title),
          ),
          Material(
            color: Skin.capsuleOn(context),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Radii.row),
              side: BorderSide(color: Skin.outlineOn(context)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, row) in rows.indexed) ...[
                  if (i > 0) Divider(height: 1, thickness: 1, indent: Gap.l + 18 + Gap.s, color: Skin.outlineOn(context)),
                  row,
                ],
              ],
            ),
          ),
        ],
      );

  /// One starting question: its kind a plain dot ([hollow] for the
  /// reader's own), or [lead] for an action.
  Widget _starter(
    BuildContext context,
    String text, {
    Color? dot,
    bool hollow = false,
    Widget? lead,
    String? detail,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) =>
      InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Gap.l, 13, Gap.m, 13),
          child: Row(
            children: [
              SizedBox(
                width: 18,
                child: Center(
                  child: lead ??
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: hollow ? null : dot,
                          border: hollow ? Border.all(color: dot ?? Skin.inkSoftOn(context), width: 1.5) : null,
                        ),
                      ),
                ),
              ),
              const SizedBox(width: Gap.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(text, style: Skin.ui(size: 15, weight: FontWeight.w500, color: Skin.inkOn(context))),
                    if (detail != null) ...[
                      const SizedBox(height: 2),
                      Text(detail, style: Skin.ui(size: 12.5, weight: FontWeight.w400, color: Skin.inkSoftOn(context))),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 20, color: Skin.inkFaintOn(context)),
            ],
          ),
        ),
      );
  /// A question whose answer failed (the AI too slow, or out of reach)
  /// asked again: the question stays where it was, and the new answer
  /// takes the error's place. A theory is weighed again, not kept twice.
  void _askAgain(_Turn t) {
    if (_busy) return;
    unawaited(_ask(t.question, again: t));
  }

  Future<void> _report(_Turn t) async {
    widget.onHush?.call();
    final done = await reportAiAnswer(
      context,
      answer: t.text,
      question: t.question,
      where: 'Talk',
      send: widget.sendReport,
    );
    if (done && mounted) setState(() => t.reported = true);
  }

  Widget _turn(BuildContext context, _Turn t) {
    if (t.mine) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(top: Gap.m, left: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: Skin.capsuleOn(context),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Text(t.text, style: Skin.ui(size: 15, weight: FontWeight.w500, color: Skin.inkOn(context))),
        ),
      );
    }
    if (t.error != null) {
      return Padding(
        padding: const EdgeInsets.only(top: Gap.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(t.error!, style: Skin.ui(size: 14, weight: FontWeight.w500, color: Theme.of(context).colorScheme.error)),
            if (t.question.isNotEmpty)
              TextButton.icon(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero),
                onPressed: _busy ? null : () => _askAgain(t),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Ask again'),
              ),
          ],
        ),
      );
    }
    if (t.text.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: Gap.m),
        child: Row(
          children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: Gap.s),
            Text('Remembering…', style: Skin.meta(context)),
          ],
        ),
      );
    }
    if (t.hidden) {
      return Padding(
        padding: const EdgeInsets.only(top: Gap.m, right: 24),
        child: Text(
          t.reported
              ? 'You reported this answer, and it is hidden.'
              : 'This answer was held back: it may have broken the rules on harmful content.',
          style: Skin.label(context, size: 14),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: Gap.m, right: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CitedText(
            text: t.text,
            sources: t.sources,
            onLook: (p) {
              Navigator.of(context).maybePop();
              widget.onLook(p);
            },
          ),
          if (t.done)
            Wrap(
              spacing: Gap.m,
              children: [
                if (widget.onSay != null)
                  TextButton.icon(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero),
                    onPressed: () => _say(t.text),
                    icon: const Icon(Icons.replay_rounded, size: 16),
                    label: const Text('Say it again'),
                  ),
                TextButton.icon(
                  style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: EdgeInsets.zero),
                  onPressed: () => unawaited(_report(t)),
                  icon: const Icon(Icons.flag_outlined, size: 16),
                  label: const Text('Report'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// An answer's text, its [S3] marks drawn as small chapter chips that look
/// at the place a tap.
class CitedText extends StatelessWidget {
  const CitedText({super.key, required this.text, required this.sources, this.onLook});

  final String text;
  final Map<int, TalkSource> sources;
  final void Function(MemoryPlace place)? onLook;

  @override
  Widget build(BuildContext context) {
    final style = Skin.ui(size: 15.5, weight: FontWeight.w400, color: Skin.inkOn(context)).copyWith(height: 1.45);
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in citeMarks.allMatches(text)) {
      if (m.start > at) spans.addAll(_marked(text.substring(at, m.start)));
      final seen = <String>{};
      for (final n in citeNumbers(m.group(0)!)) {
        final s = sources[n];
        // An unknown number (the model made it up) is left out.
        if (s == null || !seen.add(s.label)) continue;
        spans.add(WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Material(
              color: Skin.capsuleOn(context),
              shape: const StadiumBorder(),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: s.place == null || onLook == null ? null : () => onLook!(s.place!),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                  child: Text(s.label, style: Skin.meta(context, size: 10.5, color: Skin.accentInkOf(context))),
                ),
              ),
            ),
          ),
        ));
      }
      at = m.end;
    }
    if (at < text.length) spans.addAll(_marked(text.substring(at)));
    return Text.rich(TextSpan(style: style, children: spans));
  }

  /// [text] with its **bold** (and *slanted*) words drawn so, the marks gone.
  static List<InlineSpan> _marked(String text) {
    final out = <InlineSpan>[];
    var at = 0;
    for (final m in RegExp(r'\*\*(.+?)\*\*|(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])').allMatches(text)) {
      if (m.start > at) out.add(TextSpan(text: text.substring(at, m.start)));
      out.add(m.group(1) != null
          ? TextSpan(text: m.group(1), style: const TextStyle(fontWeight: FontWeight.w700))
          : TextSpan(text: m.group(2), style: const TextStyle(fontStyle: FontStyle.italic)));
      at = m.end;
    }
    if (at < text.length) out.add(TextSpan(text: text.substring(at)));
    return out;
  }
}
