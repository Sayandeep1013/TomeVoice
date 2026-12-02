import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../book_tint.dart' show carryTint;
import '../motion.dart';
import '../tap_log.dart';
import '../theme.dart';

/// The box a question to the AI is written in, as a phone's chat apps have
/// it: one rounded box, the words across its whole width on top and its
/// buttons in a row inside it underneath (a mode on the left; expand, the
/// microphone and send on the right). It grows a line at a time up to
/// [maxLines], then scrolls inside; the buttons stay where they are. Once
/// the words run to three lines, expand opens them full screen.
///
/// Shared by the AI chat and Talk in a book.
class AiComposer extends StatefulWidget {
  const AiComposer({
    super.key,
    required this.controller,
    required this.onSend,
    this.focusNode,
    this.hint = 'Ask',
    this.leading,
    this.listening,
    this.onMic,
    this.busy = false,
    this.onStop,
    this.ready = true,
    this.sendTooltip = 'Send',
    this.maxLines = 6,
  });

  final TextEditingController controller;

  /// Sent: the words as they are (the caller trims and clears).
  final ValueChanged<String> onSend;
  final FocusNode? focusNode;
  final String hint;

  /// The left of the button row: a mode (Talk's Ask or Theory), or nothing.
  final Widget? leading;

  /// Dictation, when there is any: whether it is listening, and the
  /// microphone's tap. No [onMic]: no microphone.
  final ValueListenable<bool>? listening;
  final VoidCallback? onMic;

  /// An answer is on its way: send becomes stop ([onStop]), or a ring
  /// while it comes when it cannot be stopped.
  final bool busy;
  final VoidCallback? onStop;

  /// Whether anything may be sent yet (the chat's books still loading).
  final bool ready;
  final String sendTooltip;
  final int maxLines;

  /// The words' style in the box, and the room round them, for measuring.
  static TextStyle textStyle(BuildContext c) =>
      Skin.ui(size: 16, weight: FontWeight.w400, color: Skin.inkOn(c)).copyWith(height: 1.38);
  static const _textPadding = EdgeInsets.fromLTRB(18, 14, 18, 4);

  @override
  State<AiComposer> createState() => _AiComposerState();
}

class _AiComposerState extends State<AiComposer> {
  FocusNode? _ownFocus;
  FocusNode get _focus => widget.focusNode ?? (_ownFocus ??= FocusNode());

  /// Told when this composer is built anew (busy, the mode, the hint), for
  /// the full-screen editor, a route of its own, to follow.
  final _changed = ValueNotifier<int>(0);
  bool _expanded = false;

  @override
  void didUpdateWidget(AiComposer old) {
    super.didUpdateWidget(old);
    // After the frame: the editor is in another route, not to be marked
    // for building while this one builds.
    if (_expanded) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _changed.value++;
      });
    }
  }

  @override
  void dispose() {
    _changed.dispose();
    _ownFocus?.dispose();
    super.dispose();
  }

  bool get _hasText => widget.controller.text.trim().isNotEmpty;

  void _send() {
    if (!_hasText || !widget.ready || widget.busy) return;
    widget.onSend(widget.controller.text);
  }

  /// The words full screen, in the same controller; back where they were
  /// once collapsed, or sent.
  Future<void> _expand() async {
    final hadFocus = _focus.hasFocus;
    _expanded = true;
    final sent = await Navigator.of(context).push<bool>(PageRouteBuilder<bool>(
      opaque: true,
      transitionDuration: Motion.of(context, Motion.page),
      reverseTransitionDuration: Motion.of(context, Motion.standard),
      pageBuilder: (_, __, ___) => carryTint(context, _ComposerEditor(host: this)),
      transitionsBuilder: (_, animation, __, child) {
        final eased = CurvedAnimation(parent: animation, curve: Motion.out, reverseCurve: Motion.out);
        return FadeTransition(
          opacity: eased,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, 0.03), end: Offset.zero).animate(eased),
            child: child,
          ),
        );
      },
    ));
    _expanded = false;
    if (!mounted) return;
    if (sent != true && hadFocus) _focus.requestFocus();
  }

  /// How many lines the words take in the box, [width] wide.
  int _lines(BuildContext context, double width) {
    final text = widget.controller.text;
    if (text.isEmpty) return 1;
    final painter = TextPainter(
      text: TextSpan(text: text, style: AiComposer.textStyle(context)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout(maxWidth: (width - AiComposer._textPadding.horizontal).clamp(1.0, double.infinity));
    final lines = painter.computeLineMetrics().length;
    painter.dispose();
    return lines;
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(28);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: composerFill(context),
        borderRadius: radius,
        border: Border.all(color: Skin.outlineOn(context)),
      ),
      // Over the fill, so a press's ink shows on it, not under it.
      child: Material(
        type: MaterialType.transparency,
        child: LayoutBuilder(
          builder: (context, c) => ListenableBuilder(
            listenable: widget.controller,
            builder: (context, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // It opens upward a line at a time, the newest line in view.
                AnimatedSize(
                  duration: Motion.of(context, Motion.quick),
                  curve: Motion.out,
                  alignment: Alignment.bottomCenter,
                  child: TextField(
                    controller: widget.controller,
                    focusNode: _focus,
                    minLines: 1,
                    maxLines: widget.maxLines,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    textCapitalization: TextCapitalization.sentences,
                    // Nothing here to fill in: left on (Flutter's default),
                    // the phone's autofill guessed at the box and offered
                    // a phone number over the keyboard.
                    autofillHints: null,
                    style: AiComposer.textStyle(context),
                    decoration: composerDecoration(context, widget.hint, AiComposer._textPadding),
                  ),
                ),
                _buttons(context, expandable: _lines(context, c.maxWidth) >= 3),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buttons(BuildContext context, {required bool expandable}) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.s, 0, Gap.xs, Gap.xs),
        child: Row(
          children: [
            Expanded(
              child: Align(alignment: Alignment.centerLeft, child: widget.leading ?? const SizedBox.shrink()),
            ),
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.quick),
              switchInCurve: Motion.out,
              switchOutCurve: Motion.out,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: ScaleTransition(scale: Tween(begin: 0.8, end: 1.0).animate(a), child: child),
              ),
              child: expandable
                  ? IconButton(
                      key: const ValueKey('expand'),
                      tooltip: 'Expand',
                      icon: Icon(Icons.open_in_full_rounded, size: 20, color: Skin.inkSoftOn(context)),
                      onPressed: () => unawaited(_expand()),
                    )
                  : const SizedBox.shrink(key: ValueKey('none')),
            ),
            if (widget.onMic != null) ComposerMic(listening: widget.listening, onTap: widget.onMic!),
            SendDisc(
              tooltip: widget.busy && widget.onStop != null ? 'Stop' : widget.sendTooltip,
              busy: widget.busy,
              canStop: widget.onStop != null,
              enabled: widget.busy ? widget.onStop != null : _hasText && widget.ready,
              onTap: widget.busy ? widget.onStop : _send,
            ),
          ],
        ),
      );
}

/// What the composer's box is filled with: a field's fill on the sheet's
/// own colour, so the words read on it over a scene's picture as on a sheet.
Color composerFill(BuildContext c) {
  final field = Theme.of(c).inputDecorationTheme.fillColor ?? Skin.capsuleOn(c);
  return Color.alphaBlend(field, Theme.of(c).colorScheme.surface.withValues(alpha: 1));
}

/// The bare field inside the box: the box is its edge and fill.
InputDecoration composerDecoration(BuildContext c, String hint, EdgeInsets padding) => InputDecoration(
      hintText: hint,
      hintMaxLines: 2,
      hintStyle: AiComposer.textStyle(c).copyWith(color: Skin.inkFaintOn(c)),
      filled: false,
      isDense: true,
      contentPadding: padding,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      errorBorder: InputBorder.none,
      focusedErrorBorder: InputBorder.none,
    );

/// The microphone: lit while it listens.
class ComposerMic extends StatelessWidget {
  const ComposerMic({super.key, this.listening, required this.onTap});

  final ValueListenable<bool>? listening;
  final VoidCallback onTap;

  static final _never = ValueNotifier<bool>(false);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: listening ?? _never,
        builder: (context, on, _) => IconButton(
          tooltip: on ? 'Stop listening' : 'Speak',
          isSelected: on,
          icon: Icon(Icons.mic_none_rounded, color: Skin.inkSoftOn(context)),
          selectedIcon: Icon(Icons.mic_rounded, color: Skin.accentInkOf(context)),
          onPressed: onTap,
        ),
      );
}

/// Send: a round accent button with an arrow up; stop while an answer
/// comes (a ring when it cannot be stopped); faded while there is nothing
/// to send. On glass where controls are glass, as the play disc is.
class SendDisc extends StatelessWidget {
  const SendDisc({
    super.key,
    required this.tooltip,
    required this.busy,
    required this.canStop,
    required this.enabled,
    required this.onTap,
  });

  final String tooltip;
  final bool busy;
  final bool canStop;

  /// Drawn full (words to send, or an answer to stop) or faded.
  final bool enabled;

  /// Null: nothing a tap can do (an answer coming that cannot be stopped).
  final VoidCallback? onTap;

  static const size = 38.0;

  @override
  Widget build(BuildContext context) {
    final accent = Skin.accentOf(context);
    final fill = enabled || (busy && !canStop) ? accent : accent.withValues(alpha: 0.4);
    final ink = Skin.onAccentOf(context);
    final Widget face = busy && !canStop
        ? SizedBox(
            key: const ValueKey('ring'),
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: ink),
          )
        : Icon(
            busy ? Icons.stop_rounded : Icons.arrow_upward_rounded,
            key: ValueKey(busy),
            size: 22,
            color: enabled ? ink : ink.withValues(alpha: 0.75),
          );
    final disc = Skin.glassDisc(
      context,
      fill: fill,
      child: Material(
        color: Skin.discFill(context, fill),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: const CircleBorder(),
          // Faded is only a look: a tap still asks, and send reads the words
          // as they are then (typed or dictated a moment before the box was
          // drawn anew).
          onTap: tapAnswered(tooltip, onTap),
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: AnimatedSwitcher(
                duration: Motion.of(context, Motion.quick),
                switchInCurve: Motion.pop,
                switchOutCurve: Motion.out,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: ScaleTransition(scale: Tween(begin: 0.7, end: 1.0).animate(a), child: child),
                ),
                child: face,
              ),
            ),
          ),
        ),
      ),
    );
    // A finger's 48 dp round the disc.
    return SizedBox(
      width: 48,
      height: 48,
      child: Center(
        child: Semantics(
          button: true,
          enabled: enabled,
          child: Tooltip(
            message: tooltip,
            child: tapTagged('button', tooltip, enabled ? Jelly.listen(child: disc) : disc),
          ),
        ),
      ),
    );
  }
}

/// The composer's words full screen: a big page to write on, collapse at
/// the top, and the composer's own buttons along the bottom. Sending from
/// here closes it and sends.
class _ComposerEditor extends StatefulWidget {
  const _ComposerEditor({required this.host});

  final _AiComposerState host;

  @override
  State<_ComposerEditor> createState() => _ComposerEditorState();
}

class _ComposerEditorState extends State<_ComposerEditor> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _send() {
    final host = widget.host;
    if (!host.mounted || !host._hasText || !host.widget.ready || host.widget.busy) return;
    Navigator.of(context).pop(true);
    host._send();
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ListenableBuilder(
      listenable: Listenable.merge([host._changed, host.widget.controller]),
      builder: (context, _) {
        final w = host.widget;
        return Scaffold(
          body: DecoratedBox(
            decoration: Skin.groundDecoration(context),
            child: SafeArea(
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Gap.xs, Gap.xs, Gap.s, 0),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Collapse',
                          icon: Icon(Icons.close_fullscreen_rounded, color: Skin.inkOn(context)),
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: TextField(
                      controller: w.controller,
                      focusNode: _focus,
                      autofocus: true,
                      expands: true,
                      minLines: null,
                      maxLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      keyboardType: TextInputType.multiline,
                      textInputAction: TextInputAction.newline,
                      textCapitalization: TextCapitalization.sentences,
                      // As in the box: nothing to autofill.
                      autofillHints: null,
                      style: AiComposer.textStyle(context).copyWith(fontSize: 18, height: 1.45),
                      decoration: composerDecoration(
                        context,
                        w.hint,
                        const EdgeInsets.fromLTRB(Gap.page, Gap.s, Gap.page, Gap.l),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.s, Gap.m + bottom),
                    child: Row(
                      children: [
                        Expanded(
                          child: Align(alignment: Alignment.centerLeft, child: w.leading ?? const SizedBox.shrink()),
                        ),
                        if (w.onMic != null) ComposerMic(listening: w.listening, onTap: w.onMic!),
                        SendDisc(
                          tooltip: w.busy && w.onStop != null ? 'Stop' : w.sendTooltip,
                          busy: w.busy,
                          canStop: w.onStop != null,
                          enabled: w.busy ? w.onStop != null : host._hasText && w.ready,
                          onTap: w.busy ? w.onStop : _send,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
