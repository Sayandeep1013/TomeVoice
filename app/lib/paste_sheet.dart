import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard;
import 'package:tomevoice_document/tomevoice_document.dart' show countWords;

import 'shared_text.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';

// Paste a link or text: what was copied, in a field to look at and change
// (a link with a word too many, a passage with a line to drop) before it
// goes in. A link opens as its page; anything else becomes a book.

/// What the reader chose to add: [text], and [html] when the words are
/// still as they were copied with their look (headings, bold, lists).
typedef Pasted = ({String text, String? html});

/// Longer than this, the copy is shown, not put in the field: a field
/// holding a whole book's words is slow to draw and to type in.
const pasteEditLimit = 20000;

/// The paste sheet: a copied link already in its box, else the box empty
/// (Paste puts copied words in). Null if closed.
Future<Pasted?> askPaste(BuildContext context) async {
  final copied = await _clipboard();
  if (!context.mounted) return null;
  return showModalBottomSheet<Pasted>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => PasteSheet(initial: copied),
  );
}

/// The clipboard's words and HTML; Flutter's own read (words only) when the
/// platform's cannot be had (a widget test).
Future<Pasted?> _clipboard() async {
  try {
    final c = await const SpeechService().clipboard();
    if (c != null) return (text: c.text, html: c.html);
  } on Object {
    // Read below.
  }
  try {
    final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    return t == null ? null : (text: t, html: null);
  } on Object {
    return null;
  }
}

/// What the words in the paste sheet will become, said under the field.
String pasteNote(String text, {required bool keepsLook}) {
  final t = tidyShared(text);
  if (t.isEmpty) return 'Paste a link to a web page, or any words to read as a book.';
  final link = sharedLink(t);
  if (link != null) {
    final host = link.host.startsWith('www.') ? link.host.substring(4) : link.host;
    return 'A link: Open reads the page on $host as an article (a link to a book file adds that book).';
  }
  final words = countWords(t);
  final n = words == 1 ? '1 word' : '$words words';
  return keepsLook
      ? 'Words ($n): added as a book, with the headings, bold and lists they were copied with.'
      : 'Words ($n): added as a book you can read and listen to.';
}

class PasteSheet extends StatefulWidget {
  const PasteSheet({super.key, this.initial});

  /// What the clipboard held as the sheet opened.
  final Pasted? initial;

  @override
  State<PasteSheet> createState() => _PasteSheetState();
}

class _PasteSheetState extends State<PasteSheet> {
  late final TextEditingController _field;

  /// The field's focus: Clear puts the cursor back in it, to type.
  final _focus = FocusNode();

  /// The copy's words when too long for the field (see [pasteEditLimit]).
  String? _long;

  /// The copy's HTML, and the words it came with: kept only while the
  /// field still holds those words, as copied.
  String? _html;
  String _htmlText = '';

  @override
  void initState() {
    super.initState();
    _field = TextEditingController();
    // A copied link is put in, to look at and put right; copied words wait
    // for Paste, so the box opens clean.
    final first = widget.initial;
    if (first != null && sharedLink(tidyShared(first.text)) != null) _take(first);
    _field.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _field.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _take(Pasted? p) {
    final text = p?.text ?? '';
    _html = p?.html;
    _htmlText = text;
    if (text.length > pasteEditLimit) {
      _long = text;
      _field.text = '';
    } else {
      _long = null;
      _field.text = text;
      _field.selection = TextSelection.collapsed(offset: text.length);
    }
  }

  String get _text => _long ?? _field.text;

  bool get _keepsLook => _html != null && _text == _htmlText && sharedLink(tidyShared(_text)) == null;

  Future<void> _pasteAgain() async {
    final p = await _clipboard();
    if (!mounted) return;
    if (p == null || p.text.trim().isEmpty) {
      showSnack(context, 'Nothing to paste. Copy a link or some text first.');
      return;
    }
    _take(p);
    setState(() {});
  }

  void _clear() {
    _long = null;
    _html = null;
    _field.clear();
    setState(() {});
    _focus.requestFocus();
  }

  void _done() {
    final text = _text;
    if (tidyShared(text).isEmpty) return;
    Navigator.pop<Pasted>(context, (text: text, html: _keepsLook ? _html : null));
  }

  @override
  Widget build(BuildContext context) {
    final text = _text;
    final empty = tidyShared(text).isEmpty;
    final isLink = !empty && sharedLink(tidyShared(text)) != null;
    final faint = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context)).copyWith(height: 1.4);
    final edited = _html != null && !_keepsLook && !isLink;
    return Padding(
      // Above the keyboard.
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SheetHeader('Paste a link or text'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
                // Rounded like a row, not a pill: it holds lines of words.
                child: _long != null
                    ? _LongCopy(text: _long!)
                    : FormFields(
                        children: [
                          TextField(
                            autofillHints: null, // nothing to autofill (it offered a phone number)
                            controller: _field,
                            focusNode: _focus,
                            autofocus: _field.text.isEmpty,
                            minLines: isLink ? 1 : 3,
                            maxLines: 8,
                            keyboardType: TextInputType.multiline,
                            textCapitalization: TextCapitalization.sentences,
                            style: Skin.ui(size: 15.5, weight: FontWeight.w500, color: Skin.inkOn(context)),
                            decoration: InputDecoration(
                              hintText: 'https://… or the words to read',
                              suffixIcon: empty
                                  ? null
                                  : IconButton(
                                      tooltip: 'Clear',
                                      icon: const Icon(Icons.close_rounded),
                                      onPressed: _clear,
                                    ),
                            ),
                          ),
                        ],
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.m, Gap.xl, 0),
                child: Text(
                  [
                    pasteNote(text, keepsLook: _keepsLook),
                    if (edited) 'Changed here, so it goes in as plain words.',
                  ].join(' '),
                  style: faint,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.l, Gap.xl, Gap.m),
                // Side by side when they fit; on a narrow screen or with a
                // large font, the main button goes under, to the right.
                child: OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  overflowAlignment: OverflowBarAlignment.end,
                  overflowSpacing: Gap.s,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextButton.icon(
                          onPressed: () => unawaited(_pasteAgain()),
                          icon: const Icon(Icons.content_paste_rounded, size: 20),
                          label: const Text('Paste'),
                        ),
                        if (_long != null) TextButton(onPressed: _clear, child: const Text('Clear')),
                      ],
                    ),
                    FilledButton.icon(
                      onPressed: empty ? null : _done,
                      icon: Icon(isLink ? Icons.public_rounded : Icons.menu_book_rounded, size: 20),
                      label: Text(isLink ? 'Open' : 'Add as book'),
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

/// A copy too long for the field: its start, and how much more there is.
class _LongCopy extends StatelessWidget {
  const _LongCopy({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final start = text.substring(0, 600).trimRight();
    final words = countWords(text);
    return Container(
      padding: const EdgeInsets.all(Gap.l),
      decoration: BoxDecoration(
        color: Skin.inkOn(context).withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$start…',
              maxLines: 8,
              overflow: TextOverflow.ellipsis,
              style:
                  Skin.ui(size: 14.5, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.4)),
          const SizedBox(height: Gap.s),
          Text('Too long to change here: all $words words go in as they are.', style: Skin.meta(context)),
        ],
      ),
    );
  }
}
