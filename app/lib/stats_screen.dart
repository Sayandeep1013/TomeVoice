import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'book_card.dart';
import 'library_store.dart';
import 'speech_service.dart';
import 'stats.dart';
import 'premium.dart';
import 'theme.dart';
import 'ui.dart';
import 'rolling_text.dart';

/// Reading habits: the streak, this week, twenty weeks of days as dots, and
/// what was read most. Everything stays on the phone.
class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key, required this.store, this.embedded = false});

  final LibraryStore store;

  /// Shown as a tab of History: only the figures, under History's top bar.
  final bool embedded;

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  final _stats = StatsStore.instance;
  Map<String, LibraryEntry> _books = const {};

  /// Books on a locked secret shelf: left out of the most read.
  Set<String> _hidden = const {};

  @override
  void initState() {
    super.initState();
    _stats.changes.addListener(_changed);
    unawaited(() async {
      final l = await widget.store.list();
      final hidden = await widget.store.hiddenIds();
      if (!mounted) return;
      setState(() {
        _books = {for (final e in l) e.id: e};
        _hidden = hidden;
      });
    }());
  }

  @override
  void dispose() {
    _stats.changes.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  /// Books with a day to finish by (set on each book's page): what today
  /// asks of each, and what has been done of it.
  List<Widget> _finishing(BuildContext context) {
    final wpm = _stats.wordsPerMinute();
    final rows = <Widget>[];
    for (final e in _stats.finishBy.entries) {
      final b = _books[e.key];
      if (b == null || b.finished || b.wordCount <= 0 || _hidden.contains(b.id)) continue;
      final plan = finishPlan(
        wordsLeft: (b.wordCount * (1 - b.progress)).round(),
        by: dayOf(e.value),
        wpm: wpm ?? 165 * speedOf(b.id),
      );
      final today = _stats.minutesToday(b.id);
      final done = plan != null && today >= plan.minutesPerDay;
      rows.add(Padding(
        padding: const EdgeInsets.only(bottom: Gap.s),
        child: Row(
          children: [
            Icon(done ? Icons.flag_rounded : Icons.flag_outlined, size: 18, color: Skin.accentInkOf(context)),
            const SizedBox(width: Gap.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Skin.label(context, size: 14.5, color: Skin.inkOn(context))),
                  Text(
                    plan == null
                        ? 'Its day to finish by has passed'
                        : done
                            ? "Today's ${plan.minutesPerDay} min done · ${plan.daysLeft} days left"
                            : '$today of ${plan.minutesPerDay} min today · ${plan.daysLeft} days left',
                    style: Skin.meta(context, size: 10.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ));
    }
    if (rows.isEmpty) return const [];
    return [
      const SizedBox(height: Gap.l),
      const SectionTitle('Finishing'),
      const SizedBox(height: Gap.m),
      _card(context, Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows)),
    ];
  }

  /// A new daily goal: the streak, the ring and the days count by it at
  /// once, and so do the home-screen widgets, drawn again now.
  Future<void> _setGoal(int minutes) async {
    await _stats.setGoal(minutes);
    await const SpeechService().refreshWidgets();
  }

  @override
  Widget build(BuildContext context) {
    final streak = _stats.streak();
    final best = _stats.bestStreak();
    final week = _stats.lastDays(7);
    final todayMin = week.last;
    final totals = _stats.totals();
    final top = [for (final e in totals.books.entries) if (!_hidden.contains(e.key)) e]
      ..sort((a, b) => b.value.compareTo(a.value));
    final ink = Skin.inkOn(context);
    final accent = Skin.accentMarkOf(context);
    final goal = _stats.goal.inMinutes;
    final list = ListView(
                  padding: EdgeInsets.fromLTRB(
                      Gap.page, Gap.s, Gap.page, Gap.xxl + MediaQuery.viewPaddingOf(context).bottom),
                  children: [
                    _card(
                      context,
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    DotText('$streak', dot: 9, color: ink, off: ink.withValues(alpha: 0.07)),
                                    const SizedBox(height: Gap.m),
                                    Text(streak == 1 ? 'DAY STREAK' : 'DAYS STREAK', style: Skin.meta(context)),
                                    if (best > streak) ...[
                                      const SizedBox(height: 2),
                                      Text('BEST $best', style: Skin.meta(context, size: 10)),
                                    ],
                                  ],
                                ),
                              ),
                              _TodayRing(minutes: todayMin, goal: goal, color: accent),
                            ],
                          ),
                          // How much a day needs to count, beside the streak
                          // it makes.
                          const SizedBox(height: Gap.l),
                          Text('MINUTES A DAY', style: Skin.meta(context, size: 10)),
                          const SizedBox(height: Gap.s),
                          ChoiceRow<int>(
                            options: [for (final m in StatsStore.goals) (m, '$m')],
                            value: goal,
                            minSegment: 40,
                            onChanged: (m) => unawaited(_setGoal(m)),
                          ),
                        ],
                      ),
                    ),
                    ..._finishing(context),
                    const SizedBox(height: Gap.l),
                    const SectionTitle('This week'),
                    const SizedBox(height: Gap.m),
                    _card(context, _WeekBars(minutes: week, goal: goal, color: accent)),
                    const SizedBox(height: Gap.l),
                    const SectionTitle('Twenty weeks'),
                    const SizedBox(height: Gap.m),
                    _card(context, _YearDots(stats: _stats, color: ink)),
                    const SizedBox(height: Gap.l),
                    // The whole history and each book's are Premium's; the
                    // week, the streak and twenty weeks stay free.
                    const SectionTitle('All told', premium: true),
                    const SizedBox(height: Gap.m),
                    if (!premiumOwned)
                      _locked(context)
                    else
                      _card(
                        context,
                        Wrap(
                          runSpacing: Gap.l,
                          children: [
                            _figure(context, _hours(totals.listenMs), 'listened'),
                            _figure(context, _hours(totals.readMs), 'read'),
                            _figure(context, _thousands(totals.words), 'words heard'),
                            _figure(context, '${totals.chapters}', totals.chapters == 1 ? 'chapter finished' : 'chapters finished'),
                          ],
                        ),
                      ),
                    if (premiumOwned && top.isNotEmpty) ...[
                      const SizedBox(height: Gap.l),
                      const SectionTitle('Most read', premium: true),
                      const SizedBox(height: Gap.s),
                      for (final e in top.take(5)) _bookRow(context, e.key, e.value),
                    ],
                    const SizedBox(height: Gap.l),
                    OutlinedButton.icon(
                      onPressed: () => addWidget(context, 'streak'),
                      icon: const Icon(Icons.widgets_outlined, size: 18),
                      label: const Text('Put the streak on your home screen'),
                    ),
                    const SizedBox(height: Gap.l),
                    Text(
                      'A day counts toward the streak with $goal minutes of listening or reading. '
                      'Days start at 4 am, so late nights count toward the day before.',
                      style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)),
                    ),
                  ],
                );
    if (widget.embedded) return list;
    return Scaffold(
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenTopBar(title: 'Stats', onBack: () => Navigator.of(context).maybePop()),
              Expanded(child: list),
            ],
          ),
        ),
      ),
    );
  }

  /// In place of the whole history where Premium holds it: kept all the
  /// same, so it is all there once it is opened.
  Widget _locked(BuildContext context) => _card(
        context,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your hours, words and chapters since the first day, and the books you read most. '
              'They are being kept, and all show with Premium.',
              style: Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.4),
            ),
            const SizedBox(height: Gap.s),
            TextButton(
              onPressed: () async {
                if (await premiumGate(context, PremiumFeature.fullStats) && mounted) setState(() {});
              },
              child: const Text('Open the whole history'),
            ),
          ],
        ),
      );

  Widget _card(BuildContext context, Widget child) => Container(
        padding: const EdgeInsets.all(Gap.l),
        decoration: BoxDecoration(
          color: Skin.capsuleOn(context),
          borderRadius: BorderRadius.circular(Radii.card),
        ),
        child: child,
      );

  Widget _figure(BuildContext context, String value, String label) => FractionallySizedBox(
        widthFactor: 0.5,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Its figures roll as they change (listening on meanwhile).
            RollingText(value, style: Skin.title(context, size: 28)),
            Text(label.toUpperCase(), style: Skin.meta(context, size: 10)),
          ],
        ),
      );

  Widget _bookRow(BuildContext context, String id, int ms) {
    final book = _books[id];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Gap.xs),
      child: Row(
        children: [
          SizedBox(width: 34, child: book == null ? null : BookCover(entry: book, width: 34, titled: false)),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Text(book?.title ?? 'A book no longer here',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: Skin.title(context, size: 16)),
          ),
          Text(_hours(ms), style: Skin.meta(context)),
        ],
      ),
    );
  }

  static String _hours(int ms) {
    final m = (ms / 60000).round();
    if (m < 60) return '${m}m';
    return '${m ~/ 60}h ${m % 60}m';
  }

  static String _thousands(int n) => n < 10000 ? '$n' : '${(n / 1000).round()}k';
}

/// Today's minutes as a ring that closes at the goal.
class _TodayRing extends StatelessWidget {
  const _TodayRing({required this.minutes, required this.goal, required this.color});

  final int minutes;
  final int goal;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          SizedBox(
            width: 72,
            height: 72,
            child: CustomPaint(
              painter: _RingPainter(
                (minutes / goal).clamp(0.0, 1.0),
                color,
                Skin.inkOn(context).withValues(alpha: 0.12),
              ),
              child: Center(child: RollingText('$minutes', style: Skin.title(context, size: 22))),
            ),
          ),
          const SizedBox(height: Gap.xs),
          Text(minutes >= goal ? 'DONE TODAY' : 'OF $goal MIN TODAY', style: Skin.meta(context, size: 9.5)),
        ],
      );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.color, this.track);

  final double value;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect.deflate(4), 0, math.pi * 2, false, stroke..color = track);
    if (value > 0) canvas.drawArc(rect.deflate(4), -math.pi / 2, math.pi * 2 * value, false, stroke..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color;
}

/// Seven bars, today on the right, with the goal as a faint line.
class _WeekBars extends StatelessWidget {
  const _WeekBars({required this.minutes, required this.goal, required this.color});

  final List<int> minutes;
  final int goal;
  final Color color;

  /// The tallest a bar is drawn.
  static const _tallest = 96.0;

  @override
  Widget build(BuildContext context) {
    final top = math.max(goal * 2, minutes.fold<int>(0, math.max)).toDouble();
    final now = dayOf(dayKey(DateTime.now()));
    const letters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    // The bars, and the minutes above them and the days below at the
    // reader's text size (meta lines are 1.45 high): a fixed 140 cut them
    // off once the phone's text was set larger.
    final scale = MediaQuery.textScalerOf(context);
    final words = (scale.scale(9.5) + scale.scale(10)) * 1.45;
    return SizedBox(
      height: _tallest + 4 + 6 + words + 6,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < minutes.length; i++)
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(minutes[i] == 0 ? '' : '${minutes[i]}', style: Skin.meta(context, size: 9.5)),
                  const SizedBox(height: 4),
                  Container(
                    height: math.max(4, _tallest * minutes[i] / top),
                    margin: const EdgeInsets.symmetric(horizontal: 6),
                    decoration: BoxDecoration(
                      color: minutes[i] >= goal ? color : color.withValues(alpha: minutes[i] == 0 ? 0.12 : 0.45),
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    letters[now.subtract(Duration(days: minutes.length - 1 - i)).weekday - 1],
                    style: Skin.meta(context, size: 10),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Twenty weeks, one dot a day, brighter for more.
class _YearDots extends StatelessWidget {
  const _YearDots({required this.stats, required this.color});

  final StatsStore stats;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final days = stats.lastDays(7 * 20);
    return LayoutBuilder(
      builder: (context, c) {
        final step = c.maxWidth / 20;
        final dot = math.min(step * 0.62, 11.0);
        return SizedBox(
          height: step * 7,
          child: CustomPaint(painter: _DaysPainter(days, color, dot, step, stats.goal.inMinutes)),
        );
      },
    );
  }
}

class _DaysPainter extends CustomPainter {
  _DaysPainter(this.days, this.color, this.dot, this.step, this.goal);

  final List<int> days;
  final Color color;
  final double dot;
  final double step;
  final int goal;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < days.length; i++) {
      final m = days[i];
      final level = m == 0 ? 0.08 : (m < goal ? 0.3 : (m < goal * 4 ? 0.65 : 1.0));
      canvas.drawCircle(
        Offset((i ~/ 7) * step + step / 2, (i % 7) * step + step / 2),
        dot / 2,
        Paint()..color = color.withValues(alpha: level),
      );
    }
  }

  @override
  bool shouldRepaint(_DaysPainter old) => old.days.join() != days.join() || old.color != color || old.goal != goal;
}

/// Ask the launcher to add a TomeVoice widget ([kind]: player, playerStamp,
/// playerWide, streak, streakWide), or say how to add one by hand.
Future<void> addWidget(BuildContext context, String kind) async {
  final ok = await const SpeechService().pinWidget(kind);
  if (!ok && context.mounted) {
    showSnack(
      context,
      'Press and hold an empty spot on your home screen, then Widgets → TomeVoice.',
      long: true,
    );
  }
}
