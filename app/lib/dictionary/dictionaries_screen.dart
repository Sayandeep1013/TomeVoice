import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../speech_service.dart';
import '../theme.dart';
import '../ui.dart';
import 'dictionaries.dart';
import 'dictionary_browser.dart';
import 'my_words_editor.dart';

/// Settings > Dictionaries: the StarDict dictionaries a held word is looked
/// up in, in order. Added from the phone; turned off, moved (hold one) or
/// removed here. None comes with TomeVoice, and none is downloaded. My
/// words, the reader's own, is always among them (first until moved): it
/// can be moved and turned off, never removed.
class DictionariesScreen extends StatefulWidget {
  const DictionariesScreen({super.key, this.dictionaries});

  /// The reader's, unless a test's.
  final Dictionaries? dictionaries;

  @override
  State<DictionariesScreen> createState() => _DictionariesScreenState();
}

class _DictionariesScreenState extends State<DictionariesScreen> {
  Dictionaries get _d => widget.dictionaries ?? Dictionaries.instance;
  bool _busy = false;

  String _count(int n) => dictionaryWordCount(n);

  /// Dictionary [d] opened to look up any word in; null, every one that is on.
  void _open(DictionaryEntry? d) => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => DictionaryBrowser(dictionary: d, dictionaries: widget.dictionaries),
      )));

  Future<void> _add() async {
    final List<PickedFile> files;
    try {
      files = await const SpeechService().pickDocuments();
    } on PlatformException catch (e) {
      if (mounted) showSnack(context, e.message ?? 'The files could not be picked.');
      return;
    }
    if (files.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await _d.add([for (final f in files) (path: f.path, name: f.name)]);
      if (!mounted) return;
      final added = switch (r.added.length) {
        0 => null,
        1 => 'Added “${r.added.single.name}” (${_count(r.added.single.words)}).',
        final n => 'Added $n dictionaries.',
      };
      final message = [if (added != null) added, ...r.problems].join(' ');
      if (message.isNotEmpty) showSnack(context, message, long: r.problems.isNotEmpty);
    } on Object catch (e) {
      if (mounted) showSnack(context, 'The dictionary could not be added: $e', long: true);
    } finally {
      for (final f in files) {
        await _dropCopy(File(f.path));
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(DictionaryEntry d) async {
    final sure = !d.present ||
        await confirm(
          context,
          title: 'Remove “${d.name}”?',
          body: 'Its files are deleted from this phone. Add it again from its files whenever you like.',
          action: 'Remove',
        );
    if (sure) await _d.remove(d.id);
  }

  /// A dictionary held to move: lifted a little off the page, its shadow
  /// under its own card (as Categories' rows are).
  Widget _lifted(Widget child, int index, Animation<double> animation) => AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          final t = Motion.out.transform(animation.value);
          return Transform.scale(
            scale: 1 + 0.02 * t,
            child: Stack(
              children: [
                // The card's own box: the item carries the gap below it.
                Positioned.fill(
                  bottom: Gap.s,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(Radii.card / 1.5),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: (Skin.isDark(context) ? 0.4 : 0.16) * t),
                          blurRadius: 18 * t,
                          offset: Offset(0, 6 * t),
                        ),
                      ],
                    ),
                  ),
                ),
                child!,
              ],
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        body: DecoratedBox(
          decoration: Skin.groundDecoration(context),
          child: SafeArea(
            bottom: false,
            child: ValueListenableBuilder<int>(
              valueListenable: _d.changes,
              builder: (context, _, __) {
                final list = _d.all;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ScreenTopBar(
                      title: 'Dictionaries',
                      onBack: () => Navigator.of(context).maybePop(),
                      actions: [
                        if (_d.hasAny)
                          RoundButton(icon: Icons.search_rounded, tooltip: 'Look up a word', onTap: () => _open(null)),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.m),
                      child: Text(
                        'Hold a word on the page and pick Look up: these answer, in this order, offline. '
                        'Tap one to open it and look up any word. '
                        'My words is your own: add a word and what it means. '
                        'Add StarDict dictionaries you have: a .zip, .tar.gz or .tar.bz2, or the .ifo, .idx and '
                        '.dict (or .dict.dz) files picked together. Two-language ones (English–Bengali, '
                        'English–Hindi…) translate. Hold one to move it.\n\n'
                        'StarDict ones stay on this phone: a backup names them but does not carry them. '
                        'My words goes with your backups.',
                        style: Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.4),
                      ),
                    ),
                    if (_busy)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.m),
                        child: Row(
                          children: [
                            SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Skin.accentInkOf(context)),
                            ),
                            const SizedBox(width: Gap.m),
                            Text('Adding…', style: Skin.ui(size: 14, color: Skin.inkSoftOn(context))),
                          ],
                        ),
                      ),
                    Expanded(
                      child: ReorderableListView.builder(
                        padding: EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.xxl + MediaQuery.viewPaddingOf(context).bottom),
                        itemCount: list.length,
                        proxyDecorator: _lifted,
                        onReorderItem: (from, to) => unawaited(_d.move(from, to)),
                        footer: Padding(
                          padding: const EdgeInsets.only(top: Gap.m),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: FilledButton.icon(
                              onPressed: _busy ? null : () => unawaited(_add()),
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Add'),
                            ),
                          ),
                        ),
                        itemBuilder: (context, i) {
                          final d = list[i];
                          final soft = Skin.inkSoftOn(context);
                          return Padding(
                            key: ValueKey(d.id),
                            padding: const EdgeInsets.only(bottom: Gap.s),
                            child: Material(
                              color: Skin.capsuleOn(context),
                              shape: Skin.cardShape(context, Radii.card / 1.5),
                              child: ListTile(
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.card / 1.5)),
                                onTap: d.present ? () => _open(d) : null,
                                title: Text(
                                  d.name,
                                  style: Skin.ui(
                                    size: 15.5,
                                    weight: FontWeight.w600,
                                    color: d.present ? Skin.inkOn(context) : Skin.inkFaintOn(context),
                                  ),
                                ),
                                subtitle: Text(
                                  switch (d) {
                                    DictionaryEntry(mine: true, words: 0) => 'No words yet',
                                    DictionaryEntry(mine: true) => '${_count(d.words)} of your own',
                                    DictionaryEntry(present: true) => _count(d.words),
                                    _ => 'Not on this phone: add its files again',
                                  },
                                  style: Skin.ui(size: 13, weight: FontWeight.w400, color: soft),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    // My words, empty: its first word is a tap away.
                                    if (d.mine && d.words == 0)
                                      TextButton(
                                        onPressed: () => unawaited(showMyWordEditor(context)),
                                        child: const Text('Add a word'),
                                      ),
                                    if (d.present)
                                      Switch(
                                        value: d.enabled,
                                        onChanged: (v) => unawaited(_d.setEnabled(d.id, v)),
                                      ),
                                    // My words is never removed: turned off, it is out of the way.
                                    if (!d.mine)
                                      IconButton(
                                        tooltip: 'Remove',
                                        icon: Icon(Icons.delete_outline_rounded, color: Skin.inkFaintOn(context)),
                                        onPressed: () => unawaited(_remove(d)),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
}

/// A picked file's copy gone (the picker copies each into a folder of its
/// own under incoming/), once it has been taken in.
Future<void> _dropCopy(File f) async {
  try {
    final slot = f.parent;
    if (slot.parent.path.replaceAll(r'\', '/').endsWith('/incoming')) await slot.delete(recursive: true);
  } on FileSystemException {
    // Swept with incoming/ at a later start.
  }
}
