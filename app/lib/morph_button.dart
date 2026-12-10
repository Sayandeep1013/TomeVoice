import 'package:flutter/material.dart';

import 'theme.dart';

/// Where a [MorphButton]'s work is.
enum WorkState { idle, busy, done }

/// A button that becomes its own progress: tapped, its long label gives way
/// to a ring (filling as the work goes, or going round while there is no
/// telling) and a few words of what is happening, the button easing to
/// their width; done, a tick and a word, then (the caller's choice) back to
/// its label. The same press that started the work is answered at once.
///
/// The ring is drawn, not scaled; the words fade, never grow. With
/// animations off every change is at once.
class MorphButton extends StatelessWidget {
  const MorphButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.state = WorkState.idle,
    this.progress,
    this.busyLabel,
    this.onBusyTap,
    this.doneLabel = 'Done',
    this.tonal = false,
  });

  final String label;
  final IconData? icon;

  /// Tapped at rest. Null: the button is off.
  final VoidCallback? onPressed;
  final WorkState state;

  /// How far the work is, 0 to 1; null while there is no telling.
  final double? progress;

  /// What is happening, beside the ring ("42%", "Pause"); none: the ring
  /// alone.
  final String? busyLabel;

  /// Tapped while busy (to stop or pause it); null: a tap does nothing.
  final VoidCallback? onBusyTap;
  final String doneLabel;

  /// The quieter, tonal look, for a second action.
  final bool tonal;

  @override
  Widget build(BuildContext context) {
    final d = Motion.of(context, Motion.standard);
    final tap = switch (state) {
      WorkState.idle => onPressed,
      WorkState.busy => onBusyTap ?? _still,
      WorkState.done => _still,
    };
    final content = AnimatedSize(
      duration: d,
      curve: Motion.out,
      child: AnimatedSwitcher(
        duration: d,
        switchInCurve: Motion.out,
        switchOutCurve: Motion.out,
        transitionBuilder: (child, a) => FadeTransition(opacity: a, child: child),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.center,
          children: [...previous, if (current != null) current],
        ),
        child: switch (state) {
          WorkState.idle => Row(
              key: const ValueKey('idle'),
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[Icon(icon, size: 18), const SizedBox(width: Gap.s)],
                Flexible(child: Text(label)),
              ],
            ),
          WorkState.busy => Row(
              key: const ValueKey('busy'),
              mainAxisSize: MainAxisSize.min,
              children: [
                Builder(
                  builder: (context) => SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      value: progress?.clamp(0.0, 1.0),
                      strokeWidth: 2.2,
                      color: IconTheme.of(context).color,
                      backgroundColor: IconTheme.of(context).color?.withValues(alpha: 0.2),
                    ),
                  ),
                ),
                if (busyLabel != null) ...[
                  const SizedBox(width: Gap.s),
                  Flexible(child: Text(busyLabel!, maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
              ],
            ),
          WorkState.done => Row(
              key: const ValueKey('done'),
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.check_rounded, size: 18),
                const SizedBox(width: Gap.s),
                Text(doneLabel),
              ],
            ),
        },
      ),
    );
    return Semantics(
      liveRegion: state != WorkState.idle,
      child: tonal
          ? FilledButton.tonal(onPressed: tap, child: content)
          : FilledButton(onPressed: tap, child: content),
    );
  }

  static void _still() {}
}
