import 'dart:io';

import 'package:flutter/material.dart';

import 'theme.dart';
import 'ui.dart';

/// What the reader chose on the Finished card.
enum FinishedChoice { journal, again, library }

/// "6 H 5 M listened, over 12 days": the time a book took, from the
/// reading numbers. Empty when none was counted.
String finishedLine(Duration time, int days) {
  final minutes = time.inMinutes;
  if (minutes < 1) return '';
  final h = minutes ~/ 60, m = minutes % 60;
  final spent = h == 0 ? '$m M' : (m == 0 ? '$h H' : '$h H $m M');
  if (days <= 1) return '$spent listened and read, in a day';
  return '$spent listened and read, over $days days';
}

/// The end of a book, kept calm: its cover, that it is finished, how long
/// it took, and what next (write what stayed, listen again, or go back to
/// the library). It fades and rises in, line by line; nothing more.
class FinishedCard extends StatelessWidget {
  const FinishedCard({
    super.key,
    required this.title,
    this.cover,
    this.time = Duration.zero,
    this.days = 0,
    required this.onChoice,
  });

  final String title;

  /// The shown cover's picture, or null for none.
  final String? cover;

  /// Time spent on the book (listening and reading), and the days it
  /// took, from the first counted to today.
  final Duration time;
  final int days;
  final ValueChanged<FinishedChoice> onChoice;

  @override
  Widget build(BuildContext context) {
    final since = DateTime.now();
    final line = finishedLine(time, days);
    final accent = Skin.accentOf(context);
    var beat = 0;
    Widget lineIn(Widget child) => Entrance(index: beat++, since: since, always: true, child: child);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.l),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          lineIn(Container(
            width: 96,
            height: 144,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.card),
              color: Color.lerp(accent, Colors.black, 0.35),
              boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 18, offset: Offset(0, 8))],
            ),
            clipBehavior: Clip.antiAlias,
            child: cover == null
                ? Padding(
                    padding: const EdgeInsets.all(Gap.s),
                    child: Align(
                      alignment: Alignment.bottomLeft,
                      child: Text(title,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: Skin.ui(size: 12, weight: FontWeight.w700, color: Colors.white)),
                    ),
                  )
                : Image.file(File(cover!), fit: BoxFit.cover, cacheWidth: 300, gaplessPlayback: true),
          )),
          const SizedBox(height: Gap.l),
          lineIn(Text('FINISHED', style: Skin.meta(context, color: Skin.accentInkOf(context)))),
          const SizedBox(height: Gap.xs),
          lineIn(Text(
            'You finished $title',
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: Skin.heading(context, size: 24),
          )),
          if (line.isNotEmpty) ...[
            const SizedBox(height: Gap.s),
            lineIn(Text(line.toUpperCase(), textAlign: TextAlign.center, style: Skin.meta(context))),
          ],
          const SizedBox(height: Gap.l),
          // The one accent: what stayed with the reader, while it is fresh.
          lineIn(SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => onChoice(FinishedChoice.journal),
              child: const Text('Write what stayed with you'),
            ),
          )),
          const SizedBox(height: Gap.s),
          lineIn(Row(
            children: [
              Expanded(
                child: TextButton(
                  onPressed: () => onChoice(FinishedChoice.again),
                  child: const Text('Listen again'),
                ),
              ),
              Expanded(
                child: TextButton(
                  onPressed: () => onChoice(FinishedChoice.library),
                  child: const Text('Back to library'),
                ),
              ),
            ],
          )),
        ],
      ),
    );
  }
}

/// The Finished card as a sheet over the book's page. What was chosen, or
/// null when it was let go.
Future<FinishedChoice?> showFinishedSheet(
  BuildContext context, {
  required String title,
  String? cover,
  Duration time = Duration.zero,
  int days = 0,
}) =>
    showModalBottomSheet<FinishedChoice>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) => SingleChildScrollView(
        child: FinishedCard(
          title: title,
          cover: cover,
          time: time,
          days: days,
          onChoice: (c) => Navigator.of(ctx).pop(c),
        ),
      ),
    );
