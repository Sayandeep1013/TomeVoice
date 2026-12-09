import 'dart:async';

import 'package:flutter/material.dart';

import '../book_tint.dart';
import '../speech_service.dart';
import '../theme.dart';
import '../ui.dart';
import 'dictionaries.dart';
import 'dictionaries_screen.dart';
import 'entry_text.dart';
import 'my_words_editor.dart';
import '../motion.dart' show OriginReveal;

/// What the reader asked for in the look-up sheet, beyond reading it.
enum LookUpChoice {
  /// The word to the phone's dictionary app, as before TomeVoice had its own.
  phoneApp,

  /// The word to the phone's translate app.
  translateApp,

  /// Settings > Dictionaries, to add one.
  dictionaries,
}

/// Look [word] up: TomeVoice's own sheet with what every dictionary the
/// reader added says, and the phone's dictionary and translate apps a tap
/// away. [say] puts a message up (the reader's own snack, above its bar).
///
/// [from]: where the word is on the screen; the sheet opens out from it.
Future<void> lookUpWord(BuildContext context, String word, {void Function(String message)? say, Offset? from}) async {
  final choice = await showLookUpSheet(context, word: word, from: from);
  if (choice == null || !context.mounted) return;
  void tell(String m) => say != null ? say(m) : showSnack(context, m);
  const svc = SpeechService();
  switch (choice) {
    case LookUpChoice.phoneApp:
      if (!await svc.lookUp(word)) tell('No app on this phone looks words up. A dictionary app can.');
    case LookUpChoice.translateApp:
      if (!await svc.translate(word)) tell('No app on this phone translates. Google Translate can.');
    case LookUpChoice.dictionaries:
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DictionariesScreen()));
  }
}

/// The sheet [lookUpWord] shows. [lookUp] and [state] are the reader's
/// dictionaries' unless given (a test's).
Future<LookUpChoice?> showLookUpSheet(
  BuildContext context, {
  required String word,
  Future<List<DictionaryHit>> Function(String word)? lookUp,
  DictionaryState? state,
  Offset? from,
}) =>
    showModalBottomSheet<LookUpChoice>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      useSafeArea: true,
      isScrollControlled: true,
      builder: (ctx) => carryTint(
        context,
        // Opening out from the word.
        OriginReveal(
          origin: from,
          child: LookUpSheet(
            word: word,
            lookUp: lookUp ?? Dictionaries.instance.lookUp,
            state: state ?? Dictionaries.instance.state,
            stateNow: state == null ? () => Dictionaries.instance.state : null,
          ),
        ),
      ),
    );

/// A word's entries, dictionary by dictionary, as the sheet lays them out.
/// A word none of them has can be added to My words from here, and one
/// they have given the reader's own meaning.
class LookUpSheet extends StatefulWidget {
  const LookUpSheet({super.key, required this.word, required this.lookUp, required this.state, this.stateNow});

  final String word;
  final Future<List<DictionaryHit>> Function(String word) lookUp;
  final DictionaryState state;

  /// What there is to look in now, asked again once a word is added to My
  /// words (its first word makes it one to look in); none: [state] stays.
  final DictionaryState Function()? stateNow;

  @override
  State<LookUpSheet> createState() => _LookUpSheetState();
}

class _LookUpSheetState extends State<LookUpSheet> {
  late var _state = widget.state;

  bool get _ready => _state == DictionaryState.ready;

  late var _hits = _find();

  Future<List<DictionaryHit>> _find() => _ready ? widget.lookUp(widget.word) : Future.value(const <DictionaryHit>[]);

  String get _shown => lookupForms(widget.word).asWritten.firstOrNull ?? widget.word.trim();

  /// [word] added to My words, or its meaning there changed; then looked
  /// up again, to show it.
  Future<void> _addToMine(String word) async {
    final mine = MyWords.instance;
    final kept = await showMyWordEditor(context, word: word, editing: mine.byWord(word));
    if (kept == null || !mounted) return;
    setState(() {
      _state = widget.stateNow?.call() ?? _state;
      _hits = _find();
    });
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: height * 0.82),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(_shown, subtitle: _ready ? 'In your dictionaries' : null),
            Flexible(
              child: FutureBuilder<List<DictionaryHit>>(
                future: _hits,
                builder: (context, snap) {
                  final Widget body;
                  if (!_ready) {
                    body = _none(context);
                  } else if (snap.connectionState != ConnectionState.done) {
                    body = Padding(
                      padding: const EdgeInsets.all(Gap.xl),
                      // As tall as the spinner: a plain Center fills the
                      // room, and the sheet would open at its tallest.
                      child: Center(
                        heightFactor: 1,
                        child: SizedBox.square(
                          dimension: 24,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Skin.accentInkOf(context)),
                        ),
                      ),
                    );
                  } else if (snap.data?.isEmpty ?? true) {
                    body = _notFound(context);
                  } else {
                    body = SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.m),
                      child: SelectionArea(child: DictionaryEntries(snap.data!)),
                    );
                  }
                  return fadeSwitch(context, KeyedSubtree(key: ValueKey(snap.connectionState), child: body), fit: true);
                },
              ),
            ),
            FutureBuilder<List<DictionaryHit>>(
              future: _hits,
              builder: (context, snap) => _buttons(
                context,
                // Until the dictionaries answer, nothing to add yet.
                !_ready || snap.connectionState == ConnectionState.done ? snap.data ?? const [] : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _words(BuildContext context, String text) => Text(
        text,
        style: Skin.ui(size: 15, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.45),
      );

  /// Nothing to look in: why, and where to put it right.
  Widget _none(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: switch (_state) {
            DictionaryState.allOff => [
                _words(context, 'Your dictionaries are all turned off. Turn one on in Settings > Dictionaries.'),
              ],
            DictionaryState.notHere => [
                _words(
                  context,
                  'Your dictionaries came back with a backup, which names them but does not carry their files, '
                  'so they are not on this phone. Add their files again in Settings > Dictionaries.',
                ),
              ],
            _ => [
                _words(
                  context,
                  'TomeVoice has no dictionary yet. Add a StarDict dictionary you have in Settings > Dictionaries > Add: '
                  'a .zip, .tar.gz or .tar.bz2, or its .ifo, .idx and .dict files. It then answers here, offline.',
                ),
                const SizedBox(height: Gap.m),
                _words(
                  context,
                  'A two-language one (English–Bengali, English–Hindi and the like) translates words the same way.',
                ),
                const SizedBox(height: Gap.m),
                _words(context, 'Or add this word and what it means to My words, your own dictionary.'),
              ],
          },
        ),
      );

  Widget _notFound(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.m),
        child: _words(context, '“$_shown” is not in your dictionaries, nor any word near it.'),
      );

  /// The sheet's buttons. With [hits] (null while they are looked for): a
  /// word none has offers to go into My words; one they have, the reader's
  /// own meaning (in My words too).
  Widget _buttons(BuildContext context, List<DictionaryHit>? hits) {
    final found = hits?.where((h) => !h.close).toList();
    final mine = hits?.where((h) => h.mine && !h.close).firstOrNull;
    return Padding(
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.m),
        child: Wrap(
          spacing: Gap.s,
          runSpacing: Gap.xs,
          alignment: WrapAlignment.end,
          children: [
            if (found != null && found.isEmpty)
              OutlinedButton.icon(
                onPressed: () => unawaited(_addToMine(_shown)),
                icon: const Icon(Icons.add_rounded),
                label: Text('Add “$_shown” to My words'),
              )
            else if (mine != null)
              TextButton.icon(
                onPressed: () => unawaited(_addToMine(mine.headword)),
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit your meaning'),
              )
            else if (found != null)
              TextButton.icon(
                onPressed: () => unawaited(_addToMine(found.first.headword)),
                icon: const Icon(Icons.edit_note_rounded),
                label: const Text('Add your own meaning'),
              ),
            if (!_ready)
              FilledButton.icon(
                onPressed: () => Navigator.pop(context, LookUpChoice.dictionaries),
                icon: Icon(_state == DictionaryState.allOff ? Icons.tune_rounded : Icons.add_rounded),
                label: Text(switch (_state) {
                  DictionaryState.allOff => 'Dictionaries',
                  DictionaryState.notHere => 'Add them again',
                  _ => 'Add a dictionary',
                }),
              ),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, LookUpChoice.phoneApp),
              icon: const Icon(Icons.menu_book_outlined),
              label: const Text('Dictionary app'),
            ),
            TextButton.icon(
              onPressed: () => Navigator.pop(context, LookUpChoice.translateApp),
              icon: const Icon(Icons.translate_rounded),
              label: const Text('Translate app'),
            ),
          ],
        ),
      );
  }
}

/// Dictionary entries as the look-up sheet lays them out: each dictionary's
/// name over its entries, each entry's word, then its text set as the
/// dictionary marks it (bold, italics, the quiet parts fainter). The same
/// wherever an entry is shown.
class DictionaryEntries extends StatelessWidget {
  const DictionaryEntries(this.hits, {super.key, this.showDictionary = true, this.showHeadword = true});

  final List<DictionaryHit> hits;

  /// Each dictionary's name over its entries: off where the page already
  /// names the one dictionary.
  final bool showDictionary;

  /// Each entry's word: off where the page's title is already that word.
  final bool showHeadword;

  @override
  Widget build(BuildContext context) {
    final ink = Skin.inkOn(context);
    final faint = Skin.inkFaintOn(context);
    final base = Skin.ui(size: 15.5, weight: FontWeight.w400, color: ink).copyWith(height: 1.45);
    final children = <Widget>[];
    String? last;
    for (final h in hits) {
      if (h.dictionary != last) {
        if (last != null) children.add(const SizedBox(height: Gap.l));
        if (showDictionary) {
          children.add(Padding(padding: const EdgeInsets.only(bottom: Gap.xs), child: Eyebrow(h.dictionary)));
        }
        last = h.dictionary;
      } else {
        // Another entry of the same dictionary: with no word over it, a
        // wider gap tells it apart.
        children.add(SizedBox(height: showHeadword ? Gap.m : Gap.l));
      }
      if (showHeadword) {
        children.add(Text.rich(
          TextSpan(children: [
            TextSpan(text: h.headword, style: Skin.title(context, size: 19)),
            if (h.close) TextSpan(text: '   NEAREST', style: Skin.meta(context)),
          ]),
        ));
      }
      final runs = entryRuns(h.fields);
      if (runs.isEmpty) continue;
      if (showHeadword) children.add(const SizedBox(height: Gap.xs));
      children.add(Text.rich(
        TextSpan(style: base, children: [
          for (final r in runs)
            TextSpan(
              text: r.text,
              style: TextStyle(
                fontWeight: r.bold ? FontWeight.w700 : null,
                fontVariations: r.bold ? const [FontVariation('wght', 700)] : null,
                fontStyle: r.italic ? FontStyle.italic : null,
                color: r.quiet ? faint : null,
              ),
            ),
        ]),
      ));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }
}
