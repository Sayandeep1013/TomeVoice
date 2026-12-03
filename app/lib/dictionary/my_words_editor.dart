import 'dart:async';

import 'package:flutter/material.dart';

import '../book_tint.dart';
import '../theme.dart';
import '../ui.dart';
import 'dictionaries.dart';

/// Add a word to My words, or change one already there ([editing]): the
/// word and what it means, in a sheet. [word] and [meaning] start the
/// fields (a word held in a book, its meaning from Vocabulary). What was
/// kept; null when nothing was.
Future<MyWord?> showMyWordEditor(
  BuildContext context, {
  String word = '',
  String meaning = '',
  MyWord? editing,
}) =>
    showModalBottomSheet<MyWord>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => carryTint(
        context,
        _MyWordEditor(
          word: editing?.word ?? word,
          meaning: meaning.isNotEmpty ? meaning : editing?.meaning ?? '',
          editing: editing,
        ),
      ),
    );

/// The sheet owns its fields' controllers, let go only once it is gone.
class _MyWordEditor extends StatefulWidget {
  const _MyWordEditor({required this.word, required this.meaning, required this.editing});

  final String word;
  final String meaning;
  final MyWord? editing;

  @override
  State<_MyWordEditor> createState() => _MyWordEditorState();
}

class _MyWordEditorState extends State<_MyWordEditor> {
  late final _word = TextEditingController(text: widget.word);
  late final _meaning = TextEditingController(text: widget.meaning);
  var _saving = false;

  /// The word being changed: [_MyWordEditor.editing], or the one already
  /// in My words that the reader chose to edit instead of adding it again.
  late MyWord? _editing = widget.editing;

  @override
  void initState() {
    super.initState();
    _word.addListener(_changed);
    _meaning.addListener(_changed);
  }

  @override
  void dispose() {
    _word.dispose();
    _meaning.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  /// A word is enough: its meaning can be written later. Not a word that
  /// is in My words already ([_other]): that one is edited instead.
  bool get _complete => tidyWord(_word.text).isNotEmpty && _other == null;

  /// Another word of My words written as this one is: never added twice.
  MyWord? get _other {
    final w = MyWords.instance.byWord(_word.text);
    return w == null || w.key == _editing?.key ? null : w;
  }

  /// Edit [w], the word already in My words, instead: its own word and
  /// meaning in the fields.
  void _editInstead(MyWord w) {
    _editing = w;
    _word.text = w.word;
    _meaning.text = w.meaning;
  }

  Future<void> _save() async {
    if (!_complete || _saving) return;
    setState(() => _saving = true);
    final kept = await MyWords.instance.put(word: _word.text, meaning: _meaning.text, was: _editing?.word);
    if (mounted) Navigator.pop(context, kept);
  }

  @override
  Widget build(BuildContext context) {
    final soft = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.4);
    final editing = _editing;
    final other = _other;
    final off = !(Dictionaries.instance.all.where((d) => d.mine).firstOrNull?.enabled ?? true);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader(editing == null ? 'Add a word' : 'Edit “${editing.word}”', subtitle: MyWords.name),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      autofillHints: null, // nothing to autofill (it offered a phone number)
                      controller: _word,
                      autofocus: widget.word.isEmpty,
                      textInputAction: TextInputAction.next,
                      style: Skin.ui(size: 17, weight: FontWeight.w600, color: Skin.inkOn(context)),
                      decoration: const InputDecoration(labelText: 'Word'),
                    ),
                    const SizedBox(height: Gap.m),
                    TextField(
                      autofillHints: null, // nothing to autofill (it offered a phone number)
                      controller: _meaning,
                      autofocus: widget.word.isNotEmpty,
                      minLines: 3,
                      maxLines: 8,
                      keyboardType: TextInputType.multiline,
                      textCapitalization: TextCapitalization.sentences,
                      style: Skin.ui(size: 15.5, weight: FontWeight.w400, color: Skin.inkOn(context)).copyWith(height: 1.4),
                      decoration: const InputDecoration(
                        labelText: 'What it means',
                        helperText: 'You can leave it for later',
                        alignLabelWithHint: true,
                      ),
                    ),
                    if (other != null) ...[
                      const SizedBox(height: Gap.s),
                      Text('“${other.word}” is in My words already.', style: soft),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          onPressed: () => setState(() => _editInstead(other)),
                          icon: const Icon(Icons.edit_outlined),
                          label: Text('Edit “${other.word}”'),
                        ),
                      ),
                    ],
                    if (off) ...[
                      const SizedBox(height: Gap.s),
                      Text('My words is turned off, so Look up does not show it. Turn it on in Settings > Dictionaries.',
                          style: soft),
                    ],
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, Gap.m),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                    const SizedBox(width: Gap.s),
                    FilledButton(
                      onPressed: _complete && !_saving ? () => unawaited(_save()) : null,
                      child: const Text('Save'),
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
}
