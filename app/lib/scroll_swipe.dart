import 'package:flutter/material.dart';

import 'prefs.dart';
import 'theme.dart';
import 'ui.dart';

// A sideways swipe on the scrolling text, and what it does. Only in Scroll:
// on pages a sideways swipe turns the page. Nothing until the reader picks
// something (Aa, Layout, under Scroll).

/// What a sideways swipe on the scrolling text does.
enum ScrollSwipe {
  nothing('Nothing'),
  contents('Contents'),
  bookmarks('Bookmarks'),
  nextChapter('Next chapter'),
  previousChapter('Previous chapter'),
  playPause('Play or pause'),
  bars('Show or hide the bars'),
  look('Aa: how the page looks'),
  search('Search the book');

  const ScrollSwipe(this.label);

  final String label;

  /// The swipe stored as [name]; one not known (or none) does nothing.
  static ScrollSwipe byName(String? name) => values.where((s) => s.name == name).firstOrNull ?? nothing;
}

/// How far a finger must go across, in logical pixels, to be a swipe.
const swipeDistance = 72.0;

/// As fast across as this, in logical pixels a second, a shorter flick is a
/// swipe too (but never one shorter than [swipeFlickDistance]).
const swipeSpeed = 700.0;
const swipeFlickDistance = 32.0;

/// Which way a sideways drag went, when it was a swipe: -1 to the left, 1
/// to the right, 0 when it was not one. [dx] is how far it went across
/// (left is less than 0), [vx] how fast it was going as it ended. A flick
/// back against the way it went is no swipe.
int swipeSide({required double dx, required double vx}) {
  if (dx == 0) return 0;
  final side = dx < 0 ? -1 : 1;
  if (vx != 0 && vx.sign != side && vx.abs() > swipeSpeed / 2) return 0;
  if (dx.abs() >= swipeDistance) return side;
  if (dx.abs() >= swipeFlickDistance && vx.abs() >= swipeSpeed && vx.sign == side) return side;
  return 0;
}

/// Under Scroll in Layout: what a swipe to the left and to the right do.
class ScrollSwipeRows extends StatelessWidget {
  const ScrollSwipeRows({super.key, required this.prefs, required this.apply});

  final ListeningPrefs prefs;

  /// Makes a change and saves it, as the sheet's other settings do.
  final void Function(void Function() change) apply;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SwipeRow(
            title: 'Swipe left',
            value: ScrollSwipe.byName(prefs.swipeLeft),
            onPick: (s) => apply(() => prefs.swipeLeft = s.name),
          ),
          _SwipeRow(
            title: 'Swipe right',
            value: ScrollSwipe.byName(prefs.swipeRight),
            onPick: (s) => apply(() => prefs.swipeRight = s.name),
          ),
          const SizedBox(height: Gap.xs),
          Text(
            'A quick sideways swipe across the text, away from the screen’s edges (those are Android’s back).',
            style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context)),
          ),
        ],
      );
}

class _SwipeRow extends StatelessWidget {
  const _SwipeRow({required this.title, required this.value, required this.onPick});

  final String title;
  final ScrollSwipe value;
  final ValueChanged<ScrollSwipe> onPick;

  Future<void> _pick(BuildContext context) async {
    final picked = await showModalBottomSheet<ScrollSwipe>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      sheetAnimationStyle: sheetMotion(context),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(title, subtitle: 'In Scroll, across the text'),
              for (final s in ScrollSwipe.values)
                SheetAction(
                  icon: s == value ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                  label: s.label,
                  onTap: () => Navigator.pop(ctx, s),
                ),
              const SizedBox(height: Gap.s),
            ],
          ),
        ),
      ),
    );
    if (picked != null && picked != value) onPick(picked);
  }

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: () => _pick(context),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: Text(title, style: Skin.ui(size: 16, weight: FontWeight.w500, color: Skin.inkOn(context))),
              ),
              const SizedBox(width: Gap.m),
              Flexible(
                child: Text(
                  value.label,
                  textAlign: TextAlign.end,
                  style: Skin.ui(size: 14.5, weight: FontWeight.w600, color: Skin.inkSoftOn(context)),
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: Skin.inkFaintOn(context)),
            ],
          ),
        ),
      );
}
