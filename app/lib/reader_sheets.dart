import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

import 'ai/talk/phrase.dart';
import 'ai/talk/phrase_highlight.dart';
import 'book_tint.dart';
import 'marks.dart';
import 'theme.dart';
import 'ui.dart';
import 'motion.dart' show OriginReveal, TapOrigin;

// The reader's sheets: what can be done with a sentence held, and the
// book's bookmarks. What each choice does is the reader's.

/// Press and hold on a sentence: what can be done with it. The choice made
/// ('read', 'quote', 'share', 'bookmark', 'copy', 'lookup', 'translate',
/// 'say' or 'skip'), or null; Save as audio is [onSaveAsAudio]'s, once the
/// sheet has gone. [word] is the word under the finger ('' for none);
/// [web], a web novel's sentence (a line like it is left out of the page,
/// where a book's is only not read, and its chapter is saved as audio, not
/// the whole book). With [ai] (the AI has a
/// key, the book may be sent), also 'explain'. 'who' is offered for a word
/// that names someone or something ([namesSomething]: [around] are the
/// sentences near it): the book's memory first ([memory]: it has one), then
/// the AI or the web. The sheet opens at once; [known] turns true if the
/// memory turns out to know the word as a name, and the row is there then.
///
/// The everyday ones are what the sheet shows: Read from here, Save as a
/// quote, Bookmark here, Copy. The rest, which want a moment's attention
/// (the AI, the dictionary, pronunciations, what is not read), wait under
/// More, which opens out in its place; so the four are a short reach from
/// the thumb, and a late answer from the memory moves none of them.
Future<String?> showSentenceActions(
  BuildContext context, {
  required String sentence,
  required String word,
  required bool web,
  required VoidCallback onSaveAsAudio,
  bool ai = false,
  bool memory = false,
  Iterable<String> around = const [],
  ValueListenable<bool>? known,
}) {
  final guess = guessPhrase(sentence, word);
  final looks = word.isNotEmpty && namesSomething(guess, around: around);
  // Or a name the memory knows, though it looks like none ("the guild").
  bool who(bool known) => looks || (known && word.isNotEmpty && namesSomething(guess, known: true));
  final knows = known ?? const AlwaysStoppedAnimation(false);
  Widget whoRow(BuildContext ctx) => SheetAction(
        icon: Icons.person_search_rounded,
        label: 'Who or what is "${guess.text}"?',
        detail: switch ((memory, ai)) {
          (true, true) => "From the book's memory, or ask the AI",
          (true, false) => "From the book's memory, or search the web",
          (false, true) => 'Ask the AI, or search the web',
          (false, false) => 'Search the web for it',
        },
        onTap: () => Navigator.pop(ctx, 'who'),
      );
  // What More holds, said on its row.
  final inside = [
    if (ai) 'explain',
    if (word.isNotEmpty) 'look up',
    'translate',
    'share',
    'save as audio',
  ].take(4).join(', ');
  final moreDetail = '${inside[0].toUpperCase()}${inside.substring(1)} and more';
  final from = TapOrigin.recent;
  var more = false;
  return showModalBottomSheet<String>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    useSafeArea: true,
    isScrollControlled: true,
    builder: (ctx) => carryTint(
      context,
      // Opening out from the sentence held.
      OriginReveal(
        origin: from,
        child: SafeArea(
          child: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (ctx, setSheet) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // The sentence, with the name a "Who or what" would look
                  // up lit in it ("Six Finger", not "Finger").
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.m),
                    child: ValueListenableBuilder<bool>(
                      valueListenable: knows,
                      builder: (context, k, _) => PhraseInSentence(span: guess, lit: who(k)),
                    ),
                  ),
                  SheetAction(icon: Icons.play_arrow_rounded, label: 'Read from here', onTap: () => Navigator.pop(ctx, 'read')),
                  SheetAction(
                    icon: Icons.format_quote_rounded,
                    label: 'Save as a quote',
                    onTap: () => Navigator.pop(ctx, 'quote'),
                  ),
                  SheetAction(
                    icon: Icons.bookmark_add_outlined,
                    label: 'Bookmark here',
                    onTap: () => Navigator.pop(ctx, 'bookmark'),
                  ),
                  SheetAction(icon: Icons.copy_rounded, label: 'Copy', onTap: () => Navigator.pop(ctx, 'copy')),
                  if (!more)
                    SheetAction(
                      icon: Icons.more_horiz_rounded,
                      label: 'More',
                      detail: moreDetail,
                      onTap: () => setSheet(() => more = true),
                    ),
                  growIn(
                    ctx,
                    !more
                        ? null
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (ai)
                                SheetAction(
                                  icon: Icons.auto_awesome_rounded,
                                  label: 'Explain this',
                                  detail: 'What it means here, from what the AI remembers of the book',
                                  onTap: () => Navigator.pop(ctx, 'explain'),
                                ),
                              ValueListenableBuilder<bool>(
                                valueListenable: knows,
                                builder: (_, k, __) => who(k) ? whoRow(ctx) : const SizedBox.shrink(),
                              ),
                              if (word.isNotEmpty)
                                SheetAction(
                                  icon: Icons.menu_book_outlined,
                                  label: 'Look up "$word"',
                                  detail: 'In your dictionaries, and kept in Vocabulary to learn',
                                  onTap: () => Navigator.pop(ctx, 'lookup'),
                                ),
                              if (word.isNotEmpty)
                                SheetAction(
                                  icon: Icons.spellcheck_rounded,
                                  label: 'Keep "$word" to learn',
                                  detail: 'In Vocabulary, with this sentence, for review',
                                  onTap: () => Navigator.pop(ctx, 'vocab'),
                                ),
                              SheetAction(
                                icon: Icons.translate_rounded,
                                label: 'Translate',
                                detail: 'This sentence, in your translate app',
                                onTap: () => Navigator.pop(ctx, 'translate'),
                              ),
                              SheetAction(
                                icon: Icons.ios_share_rounded,
                                label: 'Share as a picture',
                                onTap: () => Navigator.pop(ctx, 'share'),
                              ),
                              SheetAction(
                                icon: Icons.save_alt_rounded,
                                label: 'Save as audio…',
                                detail: web ? 'This chapter, as you hear it' : 'This chapter or the whole book, as you hear it',
                                onTap: () {
                                  Navigator.pop(ctx);
                                  onSaveAsAudio();
                                },
                              ),
                              if (word.isNotEmpty)
                                SheetAction(
                                  icon: Icons.record_voice_over_outlined,
                                  label: 'Fix how "$word" is said',
                                  onTap: () => Navigator.pop(ctx, 'say'),
                                ),
                              SheetAction(
                                icon: Icons.visibility_off_outlined,
                                label: "Don't read lines like this",
                                detail: web
                                    ? 'Site notices, credits, links: left out from now on'
                                    : 'Notes, headers, page numbers: not read aloud from now on',
                                onTap: () => Navigator.pop(ctx, 'skip'),
                              ),
                            ],
                          ),
                  ),
                  const SizedBox(height: Gap.s),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// Every bookmark in a book, in the order of the book: a tap goes there
/// ([onOpen], once the sheet has gone), the bin takes one off ([onRemove]).
/// [marks] are read again as bookmarks are added or taken off.
Future<void> showBookmarks(
  BuildContext context, {
  required ReadingLayout layout,
  required List<Mark> Function() marks,
  required ValueChanged<int> onOpen,
  required ValueChanged<Mark> onRemove,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      sheetAnimationStyle: sheetMotion(context),
      builder: (ctx) => carryTint(
        context,
        ValueListenableBuilder<int>(
          valueListenable: MarkStore.instance.changes,
          builder: (ctx, _, __) {
            final kept = [
              for (final m in marks()) (m: m, u: unitOfMark(layout, m)),
            ]..sort((a, b) => a.u.compareTo(b.u));
            return ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.75),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SheetHeader('Bookmarks', subtitle: kept.isEmpty ? null : '${kept.length} in this book'),
                  if (kept.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xxl),
                      child: Text(
                        'None yet. Tap the bookmark at the top of the page to keep a place you want to come back to. '
                        'Where you stopped reading is kept on its own.',
                        style: Skin.label(ctx, size: 14),
                      ),
                    )
                  else
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.only(bottom: Gap.xl),
                        children: [
                          for (final x in kept)
                            ListTile(
                              key: ValueKey(x.m.id),
                              leading: Icon(Icons.bookmark_rounded, color: Skin.accentInkOf(ctx)),
                              title: Text(
                                (x.m.chapter ?? layout.chapterTitle(layout.chapterOfUnit(x.u))).toUpperCase(),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Skin.meta(ctx, size: 10.5),
                              ),
                              subtitle: Text(
                                x.m.text,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Skin.page(ctx, size: 15, height: 1.35).copyWith(color: Skin.inkOn(ctx)),
                              ),
                              trailing: IconButton(
                                tooltip: 'Remove bookmark',
                                icon: Icon(Icons.delete_outline_rounded, color: Skin.inkSoftOn(ctx)),
                                onPressed: () => onRemove(x.m),
                              ),
                              onTap: () {
                                Navigator.pop(ctx);
                                onOpen(x.u);
                              },
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
