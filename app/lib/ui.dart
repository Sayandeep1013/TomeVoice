import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show BoxHitTestResult, PipelineOwner, RenderDecoratedBox, RenderLeaderLayer, RenderProxyBox, ShaderMaskLayer;

import 'scene.dart';
import 'motion.dart';
import 'premium.dart';
import 'tap_log.dart';
import 'theme.dart';

/// The shared pieces every screen is built from. Each exists once, so a
/// search box, a setting or a choice looks the same wherever it appears.

/// [child] laid out and drawn as it is, taking a tap anywhere in a band
/// [above] dp over it and [below] dp under it: a control drawn thinner than
/// a finger's 48 dp (a row of choices, a slider, a row of chips) reaches that
/// tall. Each tap in the band is tried on the child's middle line, at the
/// same place across, so a margin inside it counts too; one that finds
/// nothing there goes on to what is behind. The band must lie in the
/// parent's room (a parent passes on only a tap inside itself), and what is
/// laid out after the child (below it, in a column) is asked first, so it
/// keeps its own taps.
class TapBand extends SingleChildRenderObjectWidget {
  const TapBand({super.key, this.above = 0, this.below = 0, required super.child});

  final double above;
  final double below;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTapBand(above, below);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) => (renderObject as _RenderTapBand)
    ..above = above
    ..below = below;
}

class _RenderTapBand extends RenderProxyBox {
  _RenderTapBand(this.above, this.below);

  double above;
  double below;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (position.dx < 0 || position.dx >= size.width || position.dy < -above || position.dy >= size.height + below) {
      return false;
    }
    // A drag begun in the band keeps the same shift, so a slider follows
    // the finger across.
    final middle = Offset(position.dx, size.height / 2);
    return result.addWithPaintOffset(
      offset: position - middle,
      position: position,
      hitTest: (result, at) => super.hitTest(result, position: at),
    );
  }
}

/// A section heading in Bodoni, with an optional quiet note on the right.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.note, this.size = 21, this.premium = false});

  final String text;
  final String? note;
  final double size;

  /// Premium holds what is under it: a lock after the title (premium.dart).
  final bool premium;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: premium
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: WithPremiumMark(child: Text(text, style: Skin.heading(context, size: size))),
                  )
                : Text(text, style: Skin.heading(context, size: size)),
          ),
          if (note != null)
            Text(note!.toUpperCase(), style: Skin.meta(context)),
        ],
      );
}

/// An uppercase label above a group ("CONTINUE", "READING").
class Eyebrow extends StatelessWidget {
  const Eyebrow(this.text, {super.key, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) =>
      Text(text.toUpperCase(), style: Skin.meta(context, color: color));
}

/// A small outlined fact: "EPUB", "ENGLISH", "2 H 45 M".
class TagChip extends StatelessWidget {
  const TagChip(this.label, {super.key, this.accent = false});

  final String label;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final color = accent ? Skin.accentInkOf(context) : Skin.inkFaintOn(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.pill),
        border: Border.all(color: color.withValues(alpha: accent ? 0.8 : 0.45)),
      ),
      child: Text(label.toUpperCase(), style: Skin.meta(context, size: 10, color: color)),
    );
  }
}

/// A thin rounded progress bar.
class Progress extends StatelessWidget {
  const Progress(this.value, {super.key, this.height = 3, this.track, this.color});

  final double value;
  final double height;
  final Color? track;

  /// The fill: the accent as a mark, unless given (the soft accent on a
  /// dark band, where the deep one by day would not show).
  final Color? color;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(height),
        // Moves to a new value instead of stepping to it.
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: value.clamp(0.0, 1.0)),
          duration: Motion.of(context, Motion.standard),
          curve: Motion.out,
          builder: (context, v, _) => LinearProgressIndicator(
            value: v,
            minHeight: height,
            color: color ?? Skin.accentMarkOf(context),
            backgroundColor: track ?? Skin.inkOn(context).withValues(alpha: 0.12),
          ),
        ),
      );
}

/// One choice among a few, as a single row of segments. Falls back to a
/// scrolling row of pills when the options do not fit, so nothing ever wraps
/// onto a second line. The highlight slides to the chosen segment.
class ChoiceRow<T> extends StatefulWidget {
  const ChoiceRow({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
    this.minSegment = 62,
    this.premium = const {},
  });

  final List<(T, String)> options;
  final T? value;
  final ValueChanged<T> onChanged;

  /// The narrowest a segment may be.
  final double minSegment;

  /// The options Premium holds: a small lock after their label.
  final Set<T> premium;

  /// Room a segment's lock takes after its label.
  static const _markRoom = _Segment.markSize + _Segment.markGap;

  /// Width of [label] as a segment draws it, padding included.
  static double _segmentWidth(String label, TextScaler scale) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: Skin.ui(size: 13.5, weight: FontWeight.w700)),
      textDirection: TextDirection.ltr,
      textScaler: scale,
      maxLines: 1,
    )..layout();
    return painter.width + Gap.m * 2 + 2;
  }

  @override
  State<ChoiceRow<T>> createState() => _ChoiceRowState<T>();
}

class _ChoiceRowState<T> extends State<ChoiceRow<T>> {
  /// Where the highlight last stood, so that when nothing is chosen (a
  /// speed between presets) it fades out where it was instead of jumping.
  int _last = 0;

  /// For a row that scrolls: brings the chosen segment into view.
  final _scroll = ScrollController();
  int? _shown;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _reveal(int index, double left, double width, double viewport) {
    if (_shown == index) return;
    final first = _shown == null;
    _shown = index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final target = (left - (viewport - width) / 2).clamp(0.0, _scroll.position.maxScrollExtent);
      final d = Motion.of(context, Motion.standard);
      if (first || d == Duration.zero) {
        _scroll.jumpTo(target);
      } else {
        _scroll.animateTo(target, duration: d, curve: Motion.emphasized);
      }
    });
  }

  // The segments are drawn 32 dp tall in a 38 dp track: a tap across the
  // track, or a little past its edges, is the segment's under it, a finger's
  // 48 dp in all.
  @override
  Widget build(BuildContext context) => TapBand(
        above: _reach,
        below: _reach,
        child: LayoutBuilder(builder: _row),
      );

  Widget _row(BuildContext context, BoxConstraints c) {
    final options = widget.options;
    // Each segment as wide as its label needs (so "Newsreader" is not
    // cut to "Newsrea…" beside "Sans"), sharing out what is left over.
    final widths = [
      for (final (value, label) in options)
        (ChoiceRow._segmentWidth(label, MediaQuery.textScalerOf(context)) +
                (widget.premium.contains(value) ? ChoiceRow._markRoom : 0))
            .clamp(widget.minSegment, 400.0),
    ];
    final needed = widths.fold<double>(6, (a, b) => a + b);
    final fits = needed <= c.maxWidth;
    // Where each segment is laid out, for the highlight behind it.
    final flexes = [for (final w in widths) w.round()];
    final flexSum = flexes.fold<int>(0, (a, b) => a + b);
    final spans = fits ? [for (final f in flexes) (c.maxWidth - 6) * f / flexSum] : widths;
    final selected = options.indexWhere((o) => o.$1 == widget.value);
    if (selected >= 0) _last = selected;
    final at = options.isEmpty ? 0 : _last.clamp(0, options.length - 1);
    final left = spans.take(at).fold<double>(0, (a, b) => a + b);
    final duration = Motion.of(context, Motion.standard);
    // Liquid glass: the track a capsule of clear glass, the highlight a
    // drop of the accent's glass sliding along it (scene_glass.dart).
    final glass = Skin.glassOn(context);
    final pill = BorderRadius.circular(Radii.pill);
    final segments = [
      for (var i = 0; i < options.length; i++)
        _Segment(
          label: options[i].$2,
          selected: i == selected,
          premium: widget.premium.contains(options[i].$1),
          onTap: () => widget.onChanged(options[i].$1),
          flex: fits ? flexes[i] : null,
          width: fits ? null : widths[i],
        ),
    ];
    final track = Container(
      padding: const EdgeInsets.all(3),
      constraints: BoxConstraints(minWidth: c.maxWidth),
      // A row that scrolls has its ground on the window round it (below).
      // Glass: the track is clear glass round it (below), not a fill.
      decoration: !fits || glass ? null : BoxDecoration(color: Skin.raisedOn(context), borderRadius: pill),
      child: Stack(
        children: [
          if (options.isNotEmpty)
            AnimatedPositioned(
              duration: duration,
              // It slides with a spring: a little past the chosen segment,
              // stretching, and back.
              curve: Motion.arrive,
              left: left,
              width: spans[at],
              top: 0,
              bottom: 0,
              child: AnimatedOpacity(
                opacity: selected >= 0 ? 1 : 0,
                duration: duration,
                curve: Motion.out,
                child: glass
                    ? Skin.glass(context, fill: Skin.accentOf(context), radius: pill)
                    : DecoratedBox(
                        decoration: BoxDecoration(
                          color: Skin.accentOf(context),
                          borderRadius: BorderRadius.circular(Radii.pill),
                        ),
                      ),
              ),
            ),
          Row(
            mainAxisSize: fits ? MainAxisSize.max : MainAxisSize.min,
            children: segments,
          ),
        ],
      ),
    );
    if (fits) return glass ? Skin.glass(context, fill: Skin.capsuleOn(context), radius: pill, child: track) : track;
    if (selected >= 0) _reveal(selected, left, spans[at], c.maxWidth);
    // Too many to fit: the segments scroll inside a pill that stays
    // put (scrolling the pill itself cut its ends off square), and fade
    // at the edge so it is plainly more than what shows.
    return ClipRRect(
      borderRadius: BorderRadius.circular(Radii.pill),
      child: _onGlassOr(
        glass,
        (child) => Skin.glass(context, fill: Skin.capsuleOn(context), radius: pill, child: child),
        (child) => DecoratedBox(decoration: BoxDecoration(color: Skin.raisedOn(context)), child: child),
        ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => const LinearGradient(
            colors: [Colors.black, Colors.black, Colors.transparent],
            stops: [0, 0.88, 1],
          ).createShader(rect),
          child: SingleChildScrollView(controller: _scroll, scrollDirection: Axis.horizontal, child: track),
        ),
      ),
    );
  }

  /// How far past the track's edges a tap still picks a segment.
  static const _reach = 5.0;
}

/// [child] in [onGlass] when [glass], else in [plain].
Widget _onGlassOr(bool glass, Widget Function(Widget) onGlass, Widget Function(Widget) plain, Widget child) =>
    glass ? onGlass(child) : plain(child);

class _Segment extends StatelessWidget {
  const _Segment({
    required this.label,
    required this.selected,
    required this.onTap,
    this.premium = false,
    this.flex,
    this.width,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  /// Premium holds it: a lock after the label, in the label's colour.
  final bool premium;
  static const markSize = 13.0;
  static const markGap = 4.0;

  /// Share of the row when the segments fill it; null when it scrolls.
  final int? flex;

  /// Width when the row scrolls, so the highlight knows where it is.
  final double? width;

  @override
  Widget build(BuildContext context) {
    // The fill is the highlight sliding behind the row; the label only
    // changes colour.
    final body = Semantics(
      selected: selected,
      button: true,
      child: Material(
        type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(Radii.pill),
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.pill),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: 9),
            child: AnimatedDefaultTextStyle(
              duration: Motion.of(context, Motion.standard),
              curve: Motion.out,
              style: Skin.ui(
                size: 13.5,
                weight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? Skin.onAccentOf(context) : Skin.inkSoftOn(context),
              ),
              child: premium
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                        const SizedBox(width: markGap),
                        PremiumMark(
                          size: markSize,
                          color: selected ? Skin.onAccentOf(context) : Skin.accentInkOf(context).withValues(alpha: 0.85),
                        ),
                      ],
                    )
                  : Text(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
            ),
          ),
        ),
      ),
    );
    if (flex != null) return Expanded(flex: flex!, child: body);
    return width == null ? body : SizedBox(width: width, child: body);
  }
}

/// − value + : for speed and text size.
class StepperControl extends StatelessWidget {
  const StepperControl({
    super.key,
    required this.value,
    required this.onMinus,
    required this.onPlus,
    this.minusTooltip = 'Less',
    this.plusTooltip = 'More',
    this.valueStyle,
  });

  final String value;
  final VoidCallback? onMinus;
  final VoidCallback? onPlus;
  final String minusTooltip;
  final String plusTooltip;
  final TextStyle? valueStyle;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          RoundButton(
            icon: Icons.remove_rounded,
            tooltip: minusTooltip,
            onTap: onMinus,
            color: Skin.raisedOn(context),
            iconColor: onMinus == null ? Skin.inkFaintOn(context) : Skin.inkOn(context),
          ),
          Expanded(
            // The new value rises into place as the old one leaves.
            child: AnimatedSwitcher(
              duration: Motion.of(context, Motion.quick),
              switchInCurve: Motion.out,
              switchOutCurve: const Interval(0.5, 1),
              transitionBuilder: fadeRise,
              child: Text(
                value,
                key: ValueKey((value, valueStyle?.fontSize, valueStyle?.fontFamily)),
                textAlign: TextAlign.center,
                style: valueStyle ??
                    Skin.ui(size: 22, weight: FontWeight.w700, color: Skin.inkOn(context), tabular: true),
              ),
            ),
          ),
          RoundButton(
            icon: Icons.add_rounded,
            tooltip: plusTooltip,
            onTap: onPlus,
            color: Skin.raisedOn(context),
            iconColor: onPlus == null ? Skin.inkFaintOn(context) : Skin.inkOn(context),
          ),
        ],
      );
}

/// A row in a settings list: title, optional detail, and whatever sits on
/// the right (a value, a switch, a chevron).
class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.title,
    this.subtitle,
    this.value,
    this.icon,
    this.trailing,
    this.onTap,
    this.logName,
  });

  final String title;
  final String? subtitle;
  final String? value;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// What the tap log calls this row, when its [title] is the reader's own
  /// words (a tag, a note): never those.
  final String? logName;

  @override
  Widget build(BuildContext context) => Jelly.listen(
        strength: onTap == null ? 0 : 0.22,
        child: _tagged(
        'row',
        logName ?? title,
        onTap,
        InkWell(
        onTap: tapAnswered(logName ?? title, onTap),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.page, vertical: Gap.m),
            child: Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 22, color: Skin.inkSoftOn(context)),
                  const SizedBox(width: Gap.l),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title,
                          style: Skin.ui(size: 16, weight: FontWeight.w500, color: Skin.inkOn(context))),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(subtitle!,
                            style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context))),
                      ],
                    ],
                  ),
                ),
                if (value != null) ...[
                  const SizedBox(width: Gap.m),
                  Text(value!,
                      style: Skin.ui(
                          size: 14.5, weight: FontWeight.w600, color: Skin.inkSoftOn(context), tabular: true)),
                ],
                if (trailing != null) ...[const SizedBox(width: Gap.s), trailing!],
                if (trailing == null && onTap != null && value == null)
                  Icon(Icons.chevron_right_rounded, color: Skin.inkFaintOn(context)),
              ],
            ),
          ),
        ),
      ),
      ),
      );
}

/// [child] tagged for the tap log, when it takes a tap at all.
Widget _tagged(String kind, String name, VoidCallback? onTap, Widget child) =>
    onTap == null ? child : tapTagged(kind, name, child);

/// A setting that is on or off.
class SwitchRow extends StatelessWidget {
  const SwitchRow({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.padding = const EdgeInsets.symmetric(horizontal: Gap.page, vertical: Gap.s),
    this.premium = false,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final EdgeInsets padding;

  /// Premium holds it: a lock after the title (premium.dart).
  final bool premium;

  @override
  Widget build(BuildContext context) => Jelly.listen(
        strength: 0.22,
        child: tapTagged(
        'switch row',
        title,
        InkWell(
        onTap: tapAnswered(title, () => onChanged(!value)),
        child: Padding(
          padding: padding,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    WithPremiumMark(
                      premium: premium,
                      child: Text(title,
                          style: Skin.ui(size: 16, weight: FontWeight.w500, color: Skin.inkOn(context))),
                    ),
                    if (subtitle != null)
                      Text(subtitle!,
                          style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context))),
                  ],
                ),
              ),
              // Glass where controls are glass (Skin.toggle).
              Skin.toggle(
                context,
                value: value,
                onChanged: (v) {
                  TapLog.instance.answered(title);
                  onChanged(v);
                },
              ),
            ],
          ),
        ),
      ),
      ),
      );
}

/// A list tile with a switch at its end, the whole tile toggling it: the
/// theme's [SwitchListTile], or where controls are glass the same tile with
/// a switch of glass (Skin.toggle).
class ToggleTile extends StatelessWidget {
  const ToggleTile({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.contentPadding,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? subtitle;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    if (!Skin.glassOn(context)) {
      return SwitchListTile(
        contentPadding: contentPadding,
        value: value,
        onChanged: onChanged,
        title: title,
        subtitle: subtitle,
      );
    }
    return MergeSemantics(
      child: ListTile(
        contentPadding: contentPadding,
        title: title,
        subtitle: subtitle,
        enabled: onChanged != null,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        trailing: Skin.toggle(context, value: value, onChanged: onChanged),
      ),
    );
  }
}

/// The one search field.
/// Whether [text] is found by [query]: each word typed starts a word of the
/// text ("back up" finds "Back up library", "ai" finds "AI settings" but not
/// "Daily"). A query of no words (only marks) is looked for as it is.
bool wordsMatch(String text, String query) {
  final split = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
  final q = query.trim().toLowerCase();
  final asked = q.split(split).where((w) => w.isNotEmpty).toList();
  if (asked.isEmpty) return q.isNotEmpty && text.toLowerCase().contains(q);
  final has = text.toLowerCase().split(split);
  return asked.every((w) => has.any((h) => h.startsWith(w)));
}

class SearchField extends StatelessWidget {
  const SearchField({
    super.key,
    required this.hint,
    required this.onChanged,
    this.controller,
    this.autofocus = false,
    this.onClear,
  });

  final String hint;
  final ValueChanged<String> onChanged;
  final TextEditingController? controller;
  final bool autofocus;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) => TextField(
        autofillHints: null, // nothing to autofill (it offered a phone number)
        controller: controller,
        autofocus: autofocus,
        style: Skin.ui(size: 15, weight: FontWeight.w500, color: Skin.inkOn(context)),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search_rounded, size: 20),
          hintText: hint,
          suffixIcon: onClear == null
              ? null
              : IconButton(
                  tooltip: 'Clear',
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: onClear,
                ),
        ),
        onChanged: onChanged,
      );
}

/// What a screen says when it has nothing to show yet.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.action,
  });

  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.xxl, vertical: Gap.xxl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // A scene theme's own picture (a candle on a skull, glowing
            // mushrooms, a ringed planet) in place of the icon.
            Bob(
              child: Skin.sceneOf(context) != null
                  ? SceneEmptyArt(Skin.sceneOf(context)!)
                  : Icon(icon, size: 40, color: Skin.accentInkOf(context).withValues(alpha: 0.85)),
            ),
            const SizedBox(height: Gap.l),
            Text(title, textAlign: TextAlign.center, style: Skin.heading(context, size: 24)),
            const SizedBox(height: Gap.s),
            Text(
              body,
              textAlign: TextAlign.center,
              style: Skin.ui(size: 15, weight: FontWeight.w400, color: Skin.inkSoftOn(context))
                  .copyWith(height: 1.45),
            ),
            if (action != null) ...[const SizedBox(height: Gap.xl), action!],
          ],
        ),
      );
}

/// One action in a bottom sheet menu.
class SheetAction extends StatelessWidget {
  const SheetAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
    this.detail,
    this.logName,
  });

  final IconData icon;
  final String label;
  final String? detail;
  final VoidCallback onTap;
  final bool danger;

  /// What the tap log calls this action, when its [label] is the reader's
  /// own words (a tag, a folder): never those.
  final String? logName;

  @override
  Widget build(BuildContext context) {
    final color = danger ? Skin.dangerOn(context) : Skin.inkOn(context);
    return Jelly.listen(
      strength: 0.22,
      child: tapTagged(
      'sheet action',
      logName ?? label,
      InkWell(
      onTap: tapAnswered(logName ?? label, onTap),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.xl, vertical: 14),
        child: Row(
          children: [
            Icon(icon, color: danger ? color : Skin.inkSoftOn(context), size: 22),
            const SizedBox(width: Gap.l),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: Skin.ui(size: 16, weight: FontWeight.w500, color: color)),
                  if (detail != null)
                    Text(detail!,
                        style: Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context))),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
    ),
    );
  }
}

/// A sheet's own heading, under the drag handle.
class SheetHeader extends StatelessWidget {
  const SheetHeader(this.title, {super.key, this.subtitle, this.trailing, this.premium = false});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  /// Premium holds what the sheet offers: a lock after the title.
  final bool premium;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.m),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PopIn(
                    child: WithPremiumMark(
                      premium: premium,
                      size: 17,
                      gap: 8,
                      child: Text(title,
                          maxLines: 2, overflow: TextOverflow.ellipsis, style: Skin.heading(context, size: 24)),
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: Gap.xs),
                    Text(subtitle!.toUpperCase(), style: Skin.meta(context)),
                  ],
                ],
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      );
}

/// A short message at the bottom of the screen, styled by the theme: the
/// one way every message in the app is shown.
///
/// Where it floats is not the caller's to say: each screen it shows on puts
/// it just above whatever is at its foot (the player, the dock, Now
/// Playing's scrubber; see [SnackFloor]), or a little above the phone's own
/// bar when nothing is, and moves it there as that comes and goes. A place
/// worked out once as it was shown left it floating mid-screen when the
/// player or Now Playing went away under it.
///
/// [queue]: after the message showing now, instead of in its place.
/// [duration]: how long it stays, instead of 3 s (4 with a button; 8 when
/// [long]).
void showSnack(
  BuildContext context,
  String text, {
  bool long = false,
  String? actionLabel,
  VoidCallback? onAction,
  bool queue = false,
  Duration? duration,
}) =>
    showSnackOn(ScaffoldMessenger.maybeOf(context), text,
        long: long, actionLabel: actionLabel, onAction: onAction, queue: queue, duration: duration);

/// [showSnack] on [messenger]: for a message said once the screen that asks
/// for it has gone (a sheet just closed).
void showSnackOn(
  ScaffoldMessengerState? messenger,
  String text, {
  bool long = false,
  String? actionLabel,
  VoidCallback? onAction,
  bool queue = false,
  Duration? duration,
}) {
  if (messenger == null) return;
  if (!queue) messenger.hideCurrentSnackBar();
  messenger.showSnackBar(_Snack(
    content: Text(text),
    action: actionLabel == null || onAction == null ? null : SnackBarAction(label: actionLabel, onPressed: onAction),
    // A message with a button (Undo) would otherwise stay until dismissed.
    persist: false,
    duration: duration ?? Duration(seconds: long ? 8 : (onAction == null ? 3 : 4)),
  ));
}

/// Where a message floats with nothing at the screen's foot: a little above
/// the phone's own bar (the Scaffold keeps it clear of that and of the
/// keyboard).
const _snackFoot = EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.l);

/// The message [showSnack] shows: a floating [SnackBar] that, on each
/// screen showing it, sits where that screen's [SnackFloor] says, and
/// glides there (easing out) when that changes while it is up.
class _Snack extends SnackBar {
  const _Snack({super.key, required super.content, super.action, super.persist, super.duration, super.animation})
      : super(behavior: SnackBarBehavior.floating);

  // The messenger shows a copy made with its animation: one of these, so
  // the copy still finds its floor.
  @override
  SnackBar withAnimation(Animation<double> newAnimation, {Key? fallbackKey}) => _Snack(
        key: key ?? fallbackKey,
        content: content,
        action: action,
        persist: persist,
        duration: duration,
        animation: newAnimation,
      );

  @override
  State<SnackBar> createState() => _SnackState();
}

class _SnackState extends State<SnackBar> {
  @override
  Widget build(BuildContext context) {
    // The screen this copy shows on (each Scaffold shows its own): its
    // floor, not the one of the screen that asked for the message.
    final route = ModalRoute.of(context);
    if (route == null) return _at(context, null);
    return ValueListenableBuilder<EdgeInsets?>(
      valueListenable: _RouteFloor.of(route),
      builder: (context, margin, _) => _at(context, margin),
    );
  }

  Widget _at(BuildContext context, EdgeInsets? margin) => TweenAnimationBuilder<EdgeInsets>(
        tween: EdgeInsetsTween(end: margin ?? _snackFoot),
        duration: Motion.of(context, Motion.standard),
        curve: Motion.out,
        builder: (context, margin, _) => SnackBar(
          content: widget.content,
          action: widget.action,
          behavior: SnackBarBehavior.floating,
          persist: widget.persist,
          duration: widget.duration,
          animation: widget.animation,
          margin: margin,
        ),
      );
}

/// Says where messages ([showSnack]) float over the screen it is on: just
/// above its foot's own controls, [lift] over the usual place, or exactly
/// at [margin] (from the foot of the screen's safe area) as that changes;
/// the usual place while either is null. A message already up moves with
/// it. One screen (route) has one floor at a time: the last one built,
/// and only while it is shown (a place of the shell's not picked is not).
class SnackFloor extends StatefulWidget {
  const SnackFloor({super.key, this.lift, this.margin, required this.child})
      : assert(lift == null || margin == null);

  final double? lift;
  final ValueListenable<EdgeInsets?>? margin;
  final Widget child;

  @override
  State<SnackFloor> createState() => _SnackFloorState();
}

class _SnackFloorState extends State<SnackFloor> {
  /// [SnackFloor.lift], as a margin.
  final _lifted = ValueNotifier<EdgeInsets?>(null);
  _RouteFloor? _floor;

  ValueListenable<EdgeInsets?> get _source => widget.margin ?? _lifted;

  void _place() {
    final lift = widget.lift;
    _lifted.value = lift == null || lift <= 0 ? null : _snackFoot.copyWith(bottom: _snackFoot.bottom + lift);
  }

  void _claim() {
    final route = ModalRoute.of(context);
    final floor = route == null ? null : _RouteFloor.of(route);
    if (!identical(floor, _floor)) {
      _floor?.release(this);
      _floor = floor;
    }
    if (Visibility.of(context)) {
      floor?.claim(this, _source);
    } else {
      floor?.release(this);
    }
  }

  @override
  void initState() {
    super.initState();
    _place();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _claim();
  }

  @override
  void didUpdateWidget(SnackFloor oldWidget) {
    super.didUpdateWidget(oldWidget);
    _place();
    if (!identical(oldWidget.margin, widget.margin)) _claim();
  }

  @override
  void dispose() {
    _floor?.release(this);
    _lifted.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Messages float just above [child] on the screen it is on (across its
/// width only, with [across]): Now Playing's scrubber, over the fade at the
/// foot of its text, clear of its controls. Measured in the screen's own
/// Scaffold each time [child] is laid out or drawn, so a screen sliding in
/// or turning on its side keeps it right.
class SnackAbove extends StatefulWidget {
  const SnackAbove({super.key, this.across = false, required this.child});

  final bool across;
  final Widget child;

  @override
  State<SnackAbove> createState() => _SnackAboveState();
}

class _SnackAboveState extends State<SnackAbove> {
  final _margin = ValueNotifier<EdgeInsets?>(null);
  bool _due = false;

  @override
  void dispose() {
    _margin.dispose();
    super.dispose();
  }

  /// After this frame, once everything is where it is going.
  void _measureSoon() {
    if (_due) return;
    _due = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _due = false;
      if (mounted) _measure();
    });
  }

  void _measure() {
    final box = context.findRenderObject() as RenderBox?;
    final scaffold = Scaffold.maybeOf(context)?.context;
    final ground = scaffold?.findRenderObject() as RenderBox?;
    if (box == null || ground == null || !box.hasSize || !ground.hasSize || !box.attached || !ground.attached) return;
    final at = box.localToGlobal(Offset.zero, ancestor: ground);
    // Where the Scaffold stands a floating message: on the phone's bar.
    final foot = ground.size.height - MediaQuery.viewPaddingOf(scaffold!).bottom;
    _margin.value = EdgeInsets.fromLTRB(
      widget.across ? at.dx : Gap.l,
      0,
      widget.across ? math.max(0.0, ground.size.width - at.dx - box.size.width) : Gap.l,
      math.max(Gap.l, foot - at.dy + Gap.s),
    );
  }

  @override
  Widget build(BuildContext context) => SnackFloor(
        margin: _margin,
        child: _Laid(onLaid: _measureSoon, child: widget.child),
      );
}

/// [child], calling [onLaid] each time it is laid out or drawn.
class _Laid extends SingleChildRenderObjectWidget {
  const _Laid({required this.onLaid, required super.child});

  final VoidCallback onLaid;

  @override
  _RenderLaid createRenderObject(BuildContext context) => _RenderLaid(onLaid);

  @override
  void updateRenderObject(BuildContext context, _RenderLaid renderObject) => renderObject.onLaid = onLaid;
}

class _RenderLaid extends RenderProxyBox {
  _RenderLaid(this.onLaid);

  VoidCallback onLaid;

  // Every tap goes on to the child, inside it or not: one that takes a band
  // past its edges (TapBand, the scrubber's) keeps it.
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      hitTestChildren(result, position: position);

  @override
  void performLayout() {
    super.performLayout();
    onLaid();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    onLaid();
  }
}

/// The floor of one screen (route), as its messages read it: the margin of
/// the [SnackFloor] that has it now. Told of a change after the frame it
/// came in, so a floor set while the screen is built does not rebuild the
/// message in the middle of that.
class _RouteFloor extends ChangeNotifier implements ValueListenable<EdgeInsets?> {
  static final _floors = Expando<_RouteFloor>('snack floor');

  static _RouteFloor of(Route<Object?> route) => _floors[route] ??= _RouteFloor();

  Object? _owner;
  ValueListenable<EdgeInsets?>? _source;
  bool _due = false;

  @override
  EdgeInsets? get value => _source?.value;

  void claim(Object owner, ValueListenable<EdgeInsets?> source) {
    if (identical(owner, _owner) && identical(source, _source)) return;
    _source?.removeListener(_changed);
    _owner = owner;
    _source = source..addListener(_changed);
    _changed();
  }

  void release(Object owner) {
    if (!identical(owner, _owner)) return;
    _source?.removeListener(_changed);
    _owner = null;
    _source = null;
    _changed();
  }

  void _changed() {
    if (_due) return;
    _due = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _due = false;
        notifyListeners();
      })
      ..ensureVisualUpdate();
  }
}

/// A scrolling list's foot (or its [top] edge) fading into the ground, in
/// two plain draws over the strip and nothing else: what is under it is let
/// go of, more of it nearer the edge, and the ground is drawn in behind it,
/// filling only what was let go. It looks as a mask over a copy of the
/// ground did, which had the GPU draw the strip offscreen and blend it back
/// on every frame anything on the screen moved (and a mask over all of the
/// list, before that, a pass of the whole list).
///
/// [ground] is the ground as it is laid under the list, at [size], inside a
/// [CompositedTransformTarget] of [link] above this: the strip draws the
/// part of it that lies under the strip, found from where the strip is in
/// it, so a diagonal or vignetted ground meets itself with no seam (a
/// painted band of one colour never matched it, and read as a bar).
class GroundFade extends LeafRenderObjectWidget {
  const GroundFade({super.key, required this.link, required this.size, required this.ground, this.top = false});

  final LayerLink link;
  final Size size;
  final Decoration ground;
  final bool top;

  @override
  RenderGroundFade createRenderObject(BuildContext context) =>
      RenderGroundFade(link, size, ground, top, MediaQuery.devicePixelRatioOf(context));

  @override
  void updateRenderObject(BuildContext context, RenderGroundFade renderObject) => renderObject
    ..link = link
    ..groundSize = size
    ..ground = ground
    ..top = top
    ..dpr = MediaQuery.devicePixelRatioOf(context);
}

/// [GroundFade]'s strip.
class RenderGroundFade extends RenderBox {
  RenderGroundFade(this._link, this._groundSize, this._ground, this._top, this._dpr);

  LayerLink _link;
  set link(LayerLink v) {
    if (v == _link) return;
    _link = v;
    markNeedsPaint();
  }

  Size _groundSize;
  set groundSize(Size v) {
    if (v == _groundSize) return;
    _groundSize = v;
    markNeedsPaint();
  }

  Decoration _ground;
  set ground(Decoration v) {
    if (v == _ground) return;
    _ground = v;
    markNeedsPaint();
  }

  bool _top;
  set top(bool v) {
    if (v == _top) return;
    _top = v;
    markNeedsPaint();
  }

  double _dpr;
  set dpr(double v) {
    if (v == _dpr) return;
    _dpr = v;
    markNeedsPaint();
  }

  /// Where the whole ground was, from the strip's top left, when it was
  /// last drawn.
  @visibleForTesting
  Offset? groundAt;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    // A scene's painting coming in later is drawn when it comes.
    sceneArtReady.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    sceneArtReady.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  /// The ground's top left, from the strip's: the strip's place in the
  /// box of [_link]'s target, turned round.
  Offset _whereGroundIs() {
    var r = parent;
    while (r != null && !(r is RenderLeaderLayer && r.link == _link)) {
      r = r.parent;
    }
    if (r == null) return Offset.zero;
    return -MatrixUtils.transformPoint(getTransformTo(r), Offset.zero);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    final canvas = context.canvas;
    final strip = offset & size;
    canvas.drawRect(
      strip,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: _top ? const [Colors.transparent, Colors.black] : const [Colors.black, Colors.transparent],
        ).createShader(strip),
    );
    final at = groundAt = _whereGroundIs();
    paintGround(canvas, (offset + at) & _groundSize, _ground, _dpr, blend: BlendMode.dstOver, only: strip);
  }
}

/// The fields of a form, one under another with room between them: each a
/// little taller than a search field and rounded like a row, so the label
/// that floats up out of one sits clear of the one above.
class FormFields extends StatelessWidget {
  const FormFields({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fields = theme.inputDecorationTheme;
    OutlineInputBorder? rounded(InputBorder? border) =>
        border is OutlineInputBorder ? border.copyWith(borderRadius: BorderRadius.circular(Radii.row)) : null;
    return Theme(
      data: theme.copyWith(
        inputDecorationTheme: fields.copyWith(
          isDense: false,
          contentPadding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 18),
          border: rounded(fields.border),
          enabledBorder: rounded(fields.enabledBorder),
          focusedBorder: rounded(fields.focusedBorder),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: Gap.l),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// A Scaffold with a drawer that Back closes before anything else. While
/// the drawer is open the app takes Back itself: otherwise, on a page that
/// lets Back leave the app ([canPop]), Android took the whole app to the
/// background with its drawer still open. With the drawer shut and
/// [canPop] false, Back calls [onBack].
class DrawerBackScaffold extends StatefulWidget {
  const DrawerBackScaffold({
    super.key,
    required this.canPop,
    required this.onBack,
    required this.drawer,
    required this.body,
  });

  final bool canPop;
  final VoidCallback onBack;
  final Widget drawer;
  final Widget body;

  @override
  State<DrawerBackScaffold> createState() => _DrawerBackScaffoldState();
}

class _DrawerBackScaffoldState extends State<DrawerBackScaffold> {
  final _scaffold = GlobalKey<ScaffoldState>();
  bool _drawerOpen = false;

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: widget.canPop && !_drawerOpen,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_drawerOpen) {
            _scaffold.currentState?.closeDrawer();
          } else {
            widget.onBack();
          }
        },
        child: Scaffold(
          key: _scaffold,
          drawer: widget.drawer,
          onDrawerChanged: (open) {
            if (open != _drawerOpen) setState(() => _drawerOpen = open);
          },
          body: widget.body,
        ),
      );
}

/// A screen opened from the drawer (Saved, Journal, Settings…): its top bar
/// shows Menu, which opens the drawer again, where a screen opened from
/// another screen shows Back. Back itself still leaves it.
class DrawerPage extends InheritedWidget {
  const DrawerPage({super.key, required this.openDrawer, required super.child});

  final VoidCallback openDrawer;

  /// Opens the drawer, for a screen opened from it; null for any other.
  static VoidCallback? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DrawerPage>()?.openDrawer;

  @override
  bool updateShouldNotify(DrawerPage oldWidget) => false;
}

/// Ask for a short piece of text (a category name). Null if cancelled.
/// [message] says what it is for, above the field; [email] asks for an
/// email address (its keyboard, and no capital put on its first letter).
Future<String?> askText(
  BuildContext context, {
  required String title,
  String? message,
  String initial = '',
  String hint = '',
  String action = 'Save',
  bool email = false,
}) async {
  final result = await showDialog<String>(
    context: context,
    animationStyle: sheetMotion(context),
    builder: (ctx) => _AskText(
      title: title,
      message: message,
      initial: initial,
      hint: hint,
      action: action,
      email: email,
    ),
  );
  final trimmed = result?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// [askText]'s dialog. It owns its field's controller, let go only once
/// the dialog is gone: disposed as the call returned, the field still
/// drawn while the dialog faded out used it after it was disposed.
class _AskText extends StatefulWidget {
  const _AskText({
    required this.title,
    required this.message,
    required this.initial,
    required this.hint,
    required this.action,
    required this.email,
  });

  final String title;
  final String? message;
  final String initial;
  final String hint;
  final String action;
  final bool email;

  @override
  State<_AskText> createState() => _AskTextState();
}

class _AskTextState extends State<_AskText> {
  late final TextEditingController _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.message != null) ...[
              Text(widget.message!,
                  style: Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.45)),
              const SizedBox(height: Gap.l),
            ],
            TextField(
              // An email address may be filled in; other words have nothing to fill.
              autofillHints: widget.email ? const [AutofillHints.email] : null,
              controller: _controller,
              autofocus: true,
              keyboardType: widget.email ? TextInputType.emailAddress : null,
              autocorrect: !widget.email,
              textCapitalization: widget.email ? TextCapitalization.none : TextCapitalization.sentences,
              style: Skin.ui(size: 16, weight: FontWeight.w500, color: Skin.inkOn(context)),
              decoration: InputDecoration(hintText: widget.hint),
              onSubmitted: (v) => Navigator.pop(context, v),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, _controller.text), child: Text(widget.action)),
        ],
      );
}

/// A yes/no question. True only if confirmed.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      animationStyle: sheetMotion(context),
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    ) ==
    true;

// ---- motion --------------------------------------------------------------

/// How a bottom sheet or a dialog comes and goes, the same everywhere: in at
/// the pace of a screen arriving and settling as it lands, away a little
/// quicker. At once when the phone is set to remove animations. For
/// showModalBottomSheet's sheetAnimationStyle and showDialog's
/// animationStyle.
AnimationStyle sheetMotion(BuildContext context) => Motion.reduced(context)
    ? AnimationStyle.noAnimation
    : const AnimationStyle(
        duration: Motion.page,
        reverseDuration: Motion.standard,
        curve: Motion.out,
        reverseCurve: Motion.out,
      );

/// [child] fading in (and rising the last little way into place) when it
/// first shows, and again whenever [trigger] changes, without being rebuilt:
/// a new screen in the same place arrives the way a pushed one does.
///
/// With [overGround], for a whole screen (or most of one): [child] is not
/// faded itself, the screen's ground is laid over it instead, going at
/// 1 - t, as [CalmPageTransitionsBuilder] does. Faded, a whole screen was
/// drawn offscreen and blended back on every frame of the fade, just as the
/// phone's GPU had clocked down; the ground over it is one rectangle and
/// looks the same, the ground being what showed through.
class FadeIn extends StatefulWidget {
  const FadeIn({
    super.key,
    this.trigger,
    this.arrive = true,
    this.overGround = false,
    this.duration = Motion.page,
    required this.child,
  });

  final Object? trigger;

  /// False: shown as it is at first, fading in only when [trigger] changes
  /// (for something whose arrival is already faded by what holds it).
  final bool arrive;

  /// The ground laid over [child] instead of [child] faded (see above).
  final bool overGround;

  /// How long it takes to come in.
  final Duration duration;

  final Widget child;

  @override
  State<FadeIn> createState() => _FadeInState();
}

class _FadeInState extends State<FadeIn> with SingleTickerProviderStateMixin {
  late final _controller =
      AnimationController(vsync: this, duration: widget.duration, value: widget.arrive ? 0 : 1);
  late final _t = CurvedAnimation(parent: _controller, curve: Motion.out);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _controller.value = 1;
    } else if (_controller.status == AnimationStatus.dismissed) {
      _controller.forward();
    }
  }

  @override
  void didUpdateWidget(FadeIn old) {
    super.didUpdateWidget(old);
    _controller.duration = widget.duration;
    if (old.trigger != widget.trigger && !Motion.reduced(context)) _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _t.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rising = AnimatedBuilder(
      animation: _t,
      child: widget.child,
      builder: (context, child) => Transform.translate(offset: Offset(0, _rise * (1 - _t.value)), child: child),
    );
    if (!widget.overGround) return FadeTransition(opacity: _t, child: rising);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        rising,
        Positioned.fill(
          child: GroundCover(
            ground: Skin.groundDecoration(context),
            shown: _t,
            screen: MediaQuery.sizeOf(context),
          ),
        ),
      ],
    );
  }

  /// How far it rises as it fades in, in logical pixels (see
  /// [CalmPageTransitionsBuilder]: grown instead, every letter in it was
  /// drawn anew at each size).
  static const _rise = 8.0;
}

/// Whether the page whose arrival is [arriving] is still in the first part
/// of it, where nothing of it shows yet: the screen below goes first (the
/// first 30% of [CalmPageTransitionsBuilder]'s), so a heavy first frame
/// built now lands before the page begins to show. Null (no page coming
/// in): false.
bool unseenYet(Animation<double>? arriving) =>
    arriving != null && arriving.status == AnimationStatus.forward && arriving.value < 0.2;

/// The screen's [ground] laid over this box at 1 - [shown]: nothing at all
/// once [shown] is 1. The ground is the whole screen's (of [screen]'s size,
/// where the screen is), so a gradient or a scene's painting meets the
/// ground around the box with no seam. Only this box is drawn again as
/// [shown] moves (nothing is built again), and its opacity is in its paint,
/// never a layer (see paintGround).
class GroundCover extends LeafRenderObjectWidget {
  const GroundCover({super.key, required this.ground, required this.shown, required this.screen});

  final Decoration ground;
  final Animation<double> shown;
  final Size screen;

  @override
  RenderGroundCover createRenderObject(BuildContext context) =>
      RenderGroundCover(ground, shown, screen, MediaQuery.devicePixelRatioOf(context));

  @override
  void updateRenderObject(BuildContext context, RenderGroundCover renderObject) => renderObject
    ..ground = ground
    ..shown = shown
    ..screen = screen
    ..dpr = MediaQuery.devicePixelRatioOf(context);
}

/// [GroundCover]'s box.
class RenderGroundCover extends RenderBox {
  RenderGroundCover(this._ground, this._shown, this._screen, this._dpr);

  Decoration _ground;
  set ground(Decoration v) {
    if (v == _ground) return;
    _ground = v;
    markNeedsPaint();
  }

  Animation<double> _shown;
  set shown(Animation<double> v) {
    if (v == _shown) return;
    if (attached) {
      _shown.removeListener(markNeedsPaint);
      v.addListener(markNeedsPaint);
    }
    _shown = v;
    markNeedsPaint();
  }

  Size _screen;
  set screen(Size v) {
    if (v == _screen) return;
    _screen = v;
    markNeedsPaint();
  }

  double _dpr;
  set dpr(double v) {
    if (v == _dpr) return;
    _dpr = v;
    markNeedsPaint();
  }

  /// How much of the ground it laid over when it was last drawn: for tests.
  @visibleForTesting
  double? coverDrawn;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _shown.addListener(markNeedsPaint);
    // A scene's painting coming in later is drawn when it comes.
    sceneArtReady.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _shown.removeListener(markNeedsPaint);
    sceneArtReady.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  bool hitTestSelf(Offset position) => false;

  @override
  void paint(PaintingContext context, Offset offset) {
    final cover = (1 - _shown.value).clamp(0.0, 1.0);
    coverDrawn = cover;
    if (cover <= 0 || size.isEmpty) return;
    // The screen's top left in this box's painting: the box's place on the
    // screen, turned round.
    final screenAt = offset - localToGlobal(Offset.zero);
    paintGround(context.canvas, screenAt & _screen, _ground, _dpr, opacity: cover, only: offset & size);
  }
}

/// The page's own ground under a book's text, for [EdgeFade] to lay back
/// in at the faded edges: its paper (a plain colour or a gradient, no
/// picture) and the vignette over it.
@immutable
class EdgeGround {
  const EdgeGround({required this.paper, this.vignette});

  final BoxDecoration paper;
  final Color? vignette;

  @override
  bool operator ==(Object other) => other is EdgeGround && other.paper == paper && other.vignette == vignette;

  @override
  int get hashCode => Object.hash(paper, vignette);
}

/// A book's text fading out at its top and its foot instead of being cut
/// off against the bars: in from the top edge [t] of [top], 18 dp of fade,
/// and up from the foot [t] of [foot], 28 dp of fade (all of it hidden
/// beyond those).
///
/// Over a plain [ground] (no scene behind the page, no picture in the
/// paper, nothing moving under the edges), the two edges are drawn over the
/// text: what is under them faded out ([BlendMode.dstIn], a strip each) and
/// the page's paper and vignette laid back in behind ([BlendMode.dstOver]).
/// Two strips, drawn as the text is, with no layer: a mask over the text
/// ([ground] null) drew the whole page offscreen and blended it back on
/// every frame the text moved or its words lit up. The ground is found in
/// the page's own box (the paper's), not a layer following it: a follower
/// layer there took Android's emulators down.
class EdgeFade extends SingleChildRenderObjectWidget {
  const EdgeFade({super.key, required this.top, required this.foot, required this.t, this.ground, super.child});

  final double top;
  final double foot;
  final double t;
  final EdgeGround? ground;

  @override
  RenderEdgeFade createRenderObject(BuildContext context) =>
      RenderEdgeFade(top, foot, t, ground, MediaQuery.devicePixelRatioOf(context));

  @override
  void updateRenderObject(BuildContext context, RenderEdgeFade renderObject) => renderObject
    ..top = top
    ..foot = foot
    ..t = t
    ..ground = ground
    ..dpr = MediaQuery.devicePixelRatioOf(context);
}

/// [EdgeFade]'s box.
class RenderEdgeFade extends RenderProxyBox {
  RenderEdgeFade(this._top, this._foot, this._t, this._ground, this._dpr);

  double _top;
  set top(double v) {
    if (v == _top) return;
    _top = v;
    markNeedsPaint();
  }

  double _foot;
  set foot(double v) {
    if (v == _foot) return;
    _foot = v;
    markNeedsPaint();
  }

  double _t;
  set t(double v) {
    if (v == _t) return;
    _t = v;
    markNeedsPaint();
  }

  EdgeGround? _ground;
  set ground(EdgeGround? v) {
    if (v == _ground) return;
    final was = masked;
    _ground = v;
    if (was != masked) markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  double _dpr;
  set dpr(double v) {
    if (v == _dpr) return;
    _dpr = v;
    markNeedsPaint();
  }

  /// Whether the text is faded by a mask over it (a layer drawn offscreen),
  /// not by strips over its edges.
  bool get masked => _ground == null;

  @override
  bool get alwaysNeedsCompositing => child != null && masked;

  /// Where the top's fade begins and the foot's ends, as parts of [h]; and
  /// where the top's ends and the foot's begins.
  ({double a, double a2, double b, double b2}) _edges(double h) {
    final a = (_t * _top / h).clamp(0.0, 0.5);
    final b = (1 - _t * _foot / h).clamp(0.5, 1.0);
    return (a: a, a2: (a + 18 / h).clamp(a, b), b: b, b2: (b - 28 / h).clamp(a, b));
  }

  Shader _mask(Rect rect) {
    final h = rect.height <= 0 ? 1.0 : rect.height;
    final e = _edges(h);
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [Colors.transparent, Colors.transparent, Colors.black, Colors.black, Colors.transparent, Colors.transparent],
      stops: [0, e.a, e.a2, e.b2, e.b, 1],
    ).createShader(rect);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) {
      layer = null;
      return;
    }
    if (masked) {
      final old = layer;
      final mask = old is ShaderMaskLayer ? old : ShaderMaskLayer();
      mask
        ..shader = _mask(Offset.zero & size)
        ..maskRect = offset & size
        ..blendMode = BlendMode.dstIn;
      layer = mask;
      context.pushLayer(mask, super.paint, offset);
      return;
    }
    layer = null;
    context.paintChild(child, offset);
    if (size.isEmpty) return;
    final h = size.height;
    final e = _edges(h);
    final canvas = context.canvas;
    final ground = _groundRect(offset);
    if (e.a2 > 0) {
      final strip = Rect.fromLTWH(offset.dx, offset.dy, size.width, e.a2 * h);
      _lay(canvas, strip, ground, const [Colors.transparent, Colors.transparent, Colors.black], [0, e.a / e.a2, 1]);
    }
    if (e.b2 < 1) {
      final strip = Rect.fromLTRB(offset.dx, offset.dy + e.b2 * h, offset.dx + size.width, offset.dy + h);
      _lay(canvas, strip, ground, const [Colors.black, Colors.transparent, Colors.transparent],
          [0, ((e.b - e.b2) / (1 - e.b2)).clamp(0.0, 1.0), 1]);
    }
  }

  /// The page's ground in this box's painting: the paper's box above it
  /// (PageGround's), or the screen's when it is not found.
  Rect _groundRect(Offset offset) {
    final paper = _ground?.paper;
    var r = parent;
    while (r != null && !(r is RenderDecoratedBox && r.decoration == paper)) {
      r = r.parent;
    }
    if (r is RenderDecoratedBox && r.hasSize) {
      return (offset - MatrixUtils.transformPoint(getTransformTo(r), Offset.zero)) & r.size;
    }
    final view = WidgetsBinding.instance.platformDispatcher.implicitView;
    final screen = view == null ? size : view.physicalSize / view.devicePixelRatio;
    return (offset - localToGlobal(Offset.zero)) & screen;
  }

  /// [strip]'s text faded by [colors] at [stops] (top to bottom), and the
  /// page's ground, laid where [ground] is, put back behind it.
  void _lay(Canvas canvas, Rect strip, Rect ground, List<Color> colors, List<double> stops) {
    // Each stop past the last: a gradient with two at one place (the bars
    // away, the fade starting at the very edge) is left to the engine to
    // make sense of, and some do not.
    final c = <Color>[];
    final s = <double>[];
    for (var i = 0; i < stops.length; i++) {
      if (s.isNotEmpty && stops[i] <= s.last) continue;
      c.add(colors[i]);
      s.add(stops[i]);
    }
    if (s.length < 2) return;
    colors = c;
    stops = s;
    canvas.drawRect(
      strip,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: colors,
          stops: stops,
        ).createShader(strip),
    );
    final g = _ground!;
    // Behind the text, front to back: the vignette, then the paper.
    final edge = g.vignette;
    if (edge != null) {
      canvas.drawRect(
        strip,
        Paint()
          ..blendMode = BlendMode.dstOver
          ..shader = RadialGradient(
            radius: 1.05,
            colors: [edge.withValues(alpha: 0), edge],
            stops: const [0.62, 1],
          ).createShader(ground),
      );
    }
    paintGround(canvas, ground, g.paper, _dpr, blend: BlendMode.dstOver, only: strip);
  }
}

/// A sliver fading in when it first shows: a list taking the place of a
/// spinner arrives instead of snapping in.
class SliverFadeIn extends StatefulWidget {
  const SliverFadeIn({super.key, required this.sliver});

  final Widget sliver;

  @override
  State<SliverFadeIn> createState() => _SliverFadeInState();
}

class _SliverFadeInState extends State<SliverFadeIn> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: Motion.page);
  late final _t = CurvedAnimation(parent: _controller, curve: Motion.out);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (Motion.reduced(context)) {
      _controller.value = 1;
    } else if (_controller.status == AnimationStatus.dismissed) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _t.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SliverFadeTransition(opacity: _t, sliver: widget.sliver);
}

/// Room for [child] that opens and closes smoothly as it comes and goes
/// (null: nothing), the child fading in as it does, instead of pushing what
/// is below it down in one jump.
Widget growIn(BuildContext context, Widget? child) => AnimatedSize(
      duration: Motion.of(context, Motion.standard),
      curve: Motion.out,
      alignment: Alignment.topCenter,
      child: child == null ? const SizedBox(width: double.infinity) : FadeIn(child: child),
    );

/// A row that folds shut, fading, when [open] turns false, and opens again
/// when it turns true; with [appear], it also opens from nothing when it is
/// first built. What is below moves up or down with it instead of jumping.
class Fold extends StatelessWidget {
  const Fold({super.key, this.open = true, this.appear = false, required this.child});

  final bool open;
  final bool appear;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: appear ? 0 : 1, end: open ? 1 : 0),
        duration: Motion.of(context, Motion.standard),
        curve: Motion.out,
        child: child,
        // The same widgets at rest as in motion, so the row keeps its state.
        builder: (context, t, child) => ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: t,
            child: Opacity(opacity: t, child: child),
          ),
        ),
      );
}

/// An [Image.frameBuilder] that fades the picture in over [under] (what shows
/// while it decodes) instead of popping over it; one already in memory shows
/// at once.
ImageFrameBuilder fadeInOver(Widget under) => (context, child, frame, sync) {
      if (sync) return child;
      return Stack(
        fit: StackFit.passthrough,
        children: [
          under,
          AnimatedOpacity(
            opacity: frame == null ? 0 : 1,
            duration: Motion.of(context, Motion.standard),
            curve: Motion.out,
            child: child,
          ),
        ],
      );
    };

/// One state of a screen giving way to another in the same room (nothing
/// yet, the results, the list): the two cross-fade, each filling the room,
/// instead of one cutting to the other. Give each state its own key; one
/// with the same key is only rebuilt, keeping its scroll and its state.
/// [instant]: this change is not shown (the first state after nothing, while
/// the whole screen is already fading in).
///
/// With [fit], the switch is only as tall as what it shows, from the top,
/// and eases to a new height (a sheet that is short when what it says is
/// short); otherwise it fills the room it is given. A state that itself
/// fills the room it has (a plain [Center], an [Expanded]) still does, so
/// with [fit] centre with `heightFactor: 1`.
Widget fadeSwitch(BuildContext context, Widget child, {bool instant = false, bool fit = false}) {
  final duration = instant ? Duration.zero : Motion.of(context, Motion.standard);
  final switcher = AnimatedSwitcher(
    duration: duration,
    switchInCurve: Motion.out,
    switchOutCurve: Motion.out,
    layoutBuilder: (current, previous) => fit
        // As wide as the room (the text keeps its side), as tall as it is.
        ? Stack(alignment: Alignment.topCenter, fit: StackFit.passthrough, children: [...previous, if (current != null) current])
        : Stack(fit: StackFit.expand, children: [...previous, if (current != null) current]),
    child: child,
  );
  return fit ? AnimatedSize(duration: duration, curve: Motion.out, alignment: Alignment.topCenter, child: switcher) : switcher;
}

/// An [AnimatedSwitcher] transition: the new child fades in while rising a
/// little; the old one fades out the same way.
Widget fadeRise(Widget child, Animation<double> animation) => FadeTransition(
      opacity: animation,
      child: SlideTransition(
        position: animation.drive(Tween(begin: const Offset(0, 0.15), end: Offset.zero)),
        child: child,
      ),
    );

/// An [AnimatedSwitcher] transition for something that opens below what is
/// above it (a search field, a progress card): it unfolds downwards and
/// fades in, and folds away the same way.
Widget revealDown(Widget child, Animation<double> animation) =>
    FadeTransition(opacity: animation, child: _Reveal(animation: animation, child: child));

class _Reveal extends AnimatedWidget {
  const _Reveal({required Animation<double> animation, required this.child}) : super(listenable: animation);

  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: (listenable as Animation<double>).value.clamp(0.0, 1.0),
          child: child,
        ),
      );
}

/// Fades and lifts [child] into place the first time a list shows, each row
/// a beat after the one before. A row built later (scrolled to, or rebuilt)
/// is simply there: lists do not animate while you scroll them.
class Entrance extends StatefulWidget {
  const Entrance({super.key, required this.index, required this.since, required this.child, this.always = false});

  /// It comes in whenever it is first built, however long after [since]
  /// (the menu's rows, built as it opens).
  final bool always;

  /// The row's place in the list.
  final int index;

  /// When the list first showed; null for no entrance at all.
  final DateTime? since;

  final Widget child;

  /// Rows built more than this after [since] are being scrolled to.
  static const window = Duration(milliseconds: 400);

  @override
  State<Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<Entrance> with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  CurvedAnimation? _curve;
  CurvedAnimation? _spring;
  Animation<double> get _t => _curve ?? kAlwaysCompleteAnimation;

  /// The rise, settling as it ends.
  Animation<double> get _s => _spring ?? kAlwaysCompleteAnimation;

  @override
  void initState() {
    super.initState();
    final since = widget.since;
    if (!widget.always && (since == null || DateTime.now().difference(since) > Entrance.window)) return;
    // At most eight beats, so a long list does not keep the last rows waiting.
    final delay = 35.0 * widget.index.clamp(0, 8);
    final total = delay + Motion.page.inMilliseconds + 120;
    final controller = AnimationController(vsync: this, duration: Duration(milliseconds: total.round()));
    _controller = controller;
    _curve = CurvedAnimation(parent: controller, curve: Interval(delay / total, 1, curve: Motion.out));
    _spring = CurvedAnimation(parent: controller, curve: Interval(delay / total, 1, curve: Motion.arrive));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = _controller;
    if (controller == null || controller.isAnimating || controller.isCompleted) return;
    if (Motion.reduced(context)) {
      controller.value = 1;
    } else {
      controller.forward();
    }
  }

  @override
  void dispose() {
    _curve?.dispose();
    _spring?.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // A row with no entrance gets no layers either: most rows are these.
    if (_controller == null) return widget.child;
    return FadeTransition(
      opacity: _t,
      child: AnimatedBuilder(
        animation: _s,
        child: widget.child,
        builder: (context, child) {
          // Rising, not growing: grown, every letter on it was drawn anew
          // at each size (see CalmPageTransitionsBuilder).
          return Transform.translate(offset: Offset(0, 18 * (1 - _s.value)), child: child);
        },
      ),
    );
  }
}

/// For a screen that follows something changing often while another screen
/// covers it (the reader saves its place every second or so): work handed
/// to [whenShown] is done at once while the screen shows, and otherwise
/// kept, once, for when the screen above has gone. Nothing is rebuilt
/// behind the reader, and nothing while it leaves.
///
/// The screen puts [shownGate] round what its build returns.
mixin WhenShown<T extends StatefulWidget> on State<T> {
  final _owed = <VoidCallback>{};
  ModalRoute<Object?>? _route;
  Animation<double>? _leaving;

  /// Whether nothing covers this screen: its route is the top one, and no
  /// screen above it is still on its way out.
  bool get shown {
    final route = _route;
    return route == null || (route.isCurrent && (route.secondaryAnimation?.isDismissed ?? true));
  }

  /// [work] now if the screen shows, else once it does.
  void whenShown(VoidCallback work) {
    if (shown) {
      work();
    } else {
      _owed.add(work);
    }
  }

  /// Done once this screen has finished arriving (at once if it has, or is
  /// leaving). Heavy content put in place while the screen still slides in
  /// (a book's whole chapter list) made the transition stutter.
  Future<void> arrived() {
    final arriving = _route?.animation;
    if (arriving == null || arriving.status != AnimationStatus.forward) return Future.value();
    final done = Completer<void>();
    void settled(AnimationStatus status) {
      if (status == AnimationStatus.forward) return;
      arriving.removeStatusListener(settled);
      done.complete();
    }

    arriving.addStatusListener(settled);
    return done.future;
  }

  /// [child], watching this screen's route. Only this small widget hears
  /// the route change, so the screen is not rebuilt when one is pushed.
  Widget shownGate(Widget child) => _RouteWatch(onRoute: _onRoute, child: child);

  void _onRoute(ModalRoute<Object?>? route) {
    _route = route;
    if (_owed.isEmpty || route == null || !route.isCurrent) return;
    // The screen above is going: catch up once it has gone, so the work
    // does not land in the frames of its transition.
    final leaving = route.secondaryAnimation;
    if (leaving == null || leaving.isDismissed) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _pay());
    } else {
      _leaving ??= leaving..addStatusListener(_onLeaving);
    }
  }

  void _onLeaving(AnimationStatus status) {
    if (!status.isDismissed) return;
    _stopWatching();
    _pay();
  }

  void _stopWatching() {
    _leaving?.removeStatusListener(_onLeaving);
    _leaving = null;
  }

  void _pay() {
    if (!mounted || !shown || _owed.isEmpty) return;
    final work = [..._owed];
    _owed.clear();
    for (final w in work) {
      w();
    }
  }

  @override
  void dispose() {
    _stopWatching();
    super.dispose();
  }
}

class _RouteWatch extends StatefulWidget {
  const _RouteWatch({required this.onRoute, required this.child});

  final ValueChanged<ModalRoute<Object?>?> onRoute;
  final Widget child;

  @override
  State<_RouteWatch> createState() => _RouteWatchState();
}

class _RouteWatchState extends State<_RouteWatch> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Called again whenever the route stops or starts being the top one.
    widget.onRoute(ModalRoute.of(context));
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The top of a pushed screen: a round back button and the screen's title.
/// Opened from the drawer ([DrawerPage]), the button is Menu instead, as on
/// the library.
class ScreenTopBar extends StatelessWidget {
  const ScreenTopBar({super.key, required this.title, required this.onBack, this.actions = const []});

  final String title;
  final VoidCallback onBack;

  /// Buttons at the end of the bar.
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final menu = DrawerPage.maybeOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.page, Gap.m),
      child: Row(
        children: [
          menu != null
              ? RoundButton(icon: Icons.menu_rounded, tooltip: 'Menu', onTap: menu)
              : RoundButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onTap: onBack),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Text.rich(titleWithDashes(title, Skin.heading(context, size: 26, weight: FontWeight.w500))),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// [text] in the title face, its dashes in the interface face: Bodoni
/// Moda's hyphen and dashes are hairlines that vanish at a title's size
/// ("Standard Ebooks - Newest Ebooks" read as a gap).
TextSpan titleWithDashes(String text, TextStyle style) {
  final dash = RegExp(r'[-‐-―−]+');
  if (!dash.hasMatch(text)) return TextSpan(text: text, style: style);
  final dashStyle = style.copyWith(
    fontFamily: Skin.uiFamily,
    fontVariations: [FontVariation('wght', (style.fontWeight ?? FontWeight.w500).value.toDouble())],
  );
  final spans = <TextSpan>[];
  var at = 0;
  for (final m in dash.allMatches(text)) {
    if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
    spans.add(TextSpan(text: m[0], style: dashStyle));
    at = m.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return TextSpan(style: style, children: spans);
}

/// A page's top bar ([child]) that stays put while the page scrolls under it:
/// a long chapter list used to carry Back, Search and the menu off the top.
/// Once something slides beneath, the bar frosts over so they stay legible.
class PinnedBar extends StatelessWidget {
  const PinnedBar({super.key, required this.child});

  final Widget child;

  /// The round buttons (44) with a little room above and below.
  static const height = Gap.s + 44 + Gap.s;

  @override
  Widget build(BuildContext context) => SliverPersistentHeader(pinned: true, delegate: _PinnedBarDelegate(child));
}

/// The pinned bar's frost, made once and kept: a new filter at each build
/// of the bar was a new filter for the engine to set up again.
final _pinnedBlur = ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18);

class _PinnedBarDelegate extends SliverPersistentHeaderDelegate {
  _PinnedBarDelegate(this.child);

  final Widget child;

  @override
  double get minExtent => PinnedBar.height;

  @override
  double get maxExtent => PinnedBar.height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final under = overlapsContent || shrinkOffset > 0;
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedOpacity(
          opacity: under ? 1 : 0,
          duration: Motion.of(context, Motion.standard),
          curve: Motion.out,
          child: ClipRect(
            child: BackdropFilter(
              filter: _pinnedBlur,
              child: ColoredBox(color: Skin.ground(context).colors.first.withValues(alpha: 0.78)),
            ),
          ),
        ),
        Align(alignment: Alignment.topCenter, child: child),
      ],
    );
  }

  @override
  bool shouldRebuild(_PinnedBarDelegate old) => old.child != child;
}
