import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../ui.dart';
import 'dictionaries.dart';
import 'lookup_sheet.dart' show DictionaryEntries;

/// "1 word", "12,345 words".
String dictionaryWordCount(int n) {
  final s = n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
  return '$s ${n == 1 ? 'word' : 'words'}';
}

/// A dictionary opened from Settings > Dictionaries, to look up any word
/// without a book that has it: a search field over its words. Empty, the
/// words from the start, A to Z, more as the list is scrolled; typed in,
/// the words that start with what is typed. A word tapped shows its entry.
///
/// With no [dictionary], every one that is on, in the reader's order: each
/// one's entries for the word typed (as Look up finds them), then words
/// that start with it.
class DictionaryBrowser extends StatefulWidget {
  const DictionaryBrowser({super.key, this.dictionary, this.query = '', this.dictionaries});

  /// The one dictionary to look in; null, every one that is on.
  final DictionaryEntry? dictionary;

  /// What the search field starts with.
  final String query;

  /// The reader's, unless a test's.
  final Dictionaries? dictionaries;

  @override
  State<DictionaryBrowser> createState() => _DictionaryBrowserState();
}

class _DictionaryBrowserState extends State<DictionaryBrowser> {
  Dictionaries get _d => widget.dictionaries ?? Dictionaries.instance;

  /// Words asked of the worker at a time.
  static const _page = 100;

  /// Words that start as typed, shown for each dictionary when all are
  /// looked in; "More in …" opens that one for the rest.
  static const _perDictionary = 20;

  late final _search = TextEditingController(text: widget.query);
  final _foundScroll = ScrollController();
  Timer? _wait;

  // Going through the one dictionary from the start.
  final _words = <DictionaryWord>[];
  var _next = 0;
  int? _total;
  var _loading = false;

  // What was found for what is typed: null until the first answer comes.
  List<DictionaryWord>? _found;
  var _foundFor = '';

  /// Counted up by every search: an answer to an older one is let go.
  var _asked = 0;

  bool get _searching => _search.text.trim().isNotEmpty;

  bool get _more => _total == null || _next < _total!;

  @override
  void initState() {
    super.initState();
    if (widget.dictionary != null) unawaited(_loadMore());
    if (_searching) unawaited(_find(widget.query));
  }

  @override
  void dispose() {
    _wait?.cancel();
    _search.dispose();
    _foundScroll.dispose();
    super.dispose();
  }

  /// The next page of the one dictionary's words (more than one, if a page
  /// was mostly a word written over and over).
  Future<void> _loadMore() async {
    final d = widget.dictionary;
    if (d == null || _loading || !_more) return;
    _loading = true;
    try {
      var got = 0;
      do {
        final page = await _d.browse(d, from: _next, count: _page);
        if (!mounted) return;
        final stuck = page.next <= _next;
        setState(() {
          _words.addAll(page.words);
          _total = stuck ? _next : page.total;
          _next = page.next;
        });
        got += page.words.length;
      } while (got < _page ~/ 2 && _more);
    } finally {
      _loading = false;
    }
  }

  void _changed(String text) {
    _wait?.cancel();
    if (text.trim().isEmpty) {
      _asked++;
      setState(() => _found = null);
      return;
    }
    setState(() {});
    _wait = Timer(const Duration(milliseconds: 150), () => unawaited(_find(text)));
  }

  Future<void> _find(String text) async {
    final asked = ++_asked;
    final q = text.trimLeft();
    final d = widget.dictionary;
    final found = d != null ? await _d.startingWith(d, q, max: _page) : await _d.search(q, max: _perDictionary);
    if (!mounted || asked != _asked) return;
    setState(() {
      _found = found;
      _foundFor = q.trim();
    });
    if (_foundScroll.hasClients) _foundScroll.jumpTo(0);
  }

  void _clear() {
    _search.clear();
    _changed('');
  }

  Future<void> _open(DictionaryWord w) => showDictionaryWord(context, w, entries: _d.entries);

  /// The one dictionary [id], opened with what is typed.
  void _openOne(String id) {
    final d = _d.all.where((x) => x.id == id).firstOrNull;
    if (d == null) return;
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => DictionaryBrowser(dictionary: d, query: _search.text, dictionaries: widget.dictionaries),
    )));
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.dictionary;
    final on = _d.enabled;
    final String meta;
    if (d != null) {
      meta = dictionaryWordCount(d.words);
    } else if (on.length == 1) {
      meta = 'In ${on.single.name}';
    } else {
      meta = on.isEmpty ? '' : 'In ${on.length} dictionaries, in this order';
    }
    return Scaffold(
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenTopBar(title: d?.name ?? 'Look up a word', onBack: () => Navigator.of(context).maybePop()),
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.xs),
                child: SearchField(
                  controller: _search,
                  autofocus: true,
                  hint: d == null ? 'Look up any word' : 'Find a word',
                  onChanged: _changed,
                  onClear: _searching ? _clear : null,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.page, Gap.xs, Gap.page, Gap.s),
                child: Text(meta.toUpperCase(), style: Skin.meta(context)),
              ),
              Expanded(
                // The list from the start is kept, out of sight, while a
                // search shows: cleared, it is where it was.
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Offstage(
                      offstage: _searching,
                      child: TickerMode(
                        enabled: !_searching,
                        child: d == null ? _allEmpty(context) : _browse(context),
                      ),
                    ),
                    if (_searching) _results(context),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  EdgeInsets _listPadding(BuildContext context) => EdgeInsets.fromLTRB(
        Gap.page - Gap.s,
        0,
        Gap.page - Gap.s,
        Gap.xl + MediaQuery.viewPaddingOf(context).bottom,
      );

  Widget _say(BuildContext context, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(Gap.page, Gap.m, Gap.page, Gap.m),
        child: Text(
          text,
          style: Skin.ui(size: 15, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.4),
        ),
      );

  Widget _spinner(BuildContext context) => Padding(
        padding: const EdgeInsets.all(Gap.xl),
        child: Center(
          child: SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(strokeWidth: 2.5, color: Skin.accentInkOf(context)),
          ),
        ),
      );

  Widget _row(BuildContext context, DictionaryWord w) => Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(Radii.row),
          onTap: () => unawaited(_open(w)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.s, vertical: Gap.m),
            child: Text(
              w.headword,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Skin.ui(
                size: 16,
                weight: w.exact ? FontWeight.w600 : FontWeight.w400,
                color: Skin.inkOn(context),
              ),
            ),
          ),
        ),
      );

  /// The one dictionary's words from the start, more as it is scrolled.
  Widget _browse(BuildContext context) {
    if (!_more && _words.isEmpty) return _say(context, 'This dictionary has no words.');
    final more = _more;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 1500) unawaited(_loadMore());
        return false;
      },
      child: ListView.builder(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: _listPadding(context),
        itemCount: _words.length + (more ? 1 : 0),
        itemBuilder: (context, i) => i < _words.length ? _row(context, _words[i]) : _spinner(context),
      ),
    );
  }

  /// Every dictionary that is on, nothing typed yet.
  Widget _allEmpty(BuildContext context) => _say(
        context,
        _d.enabled.isEmpty
            ? 'Your dictionaries are all turned off. Turn one on, or go back and tap one to open it.'
            : 'Type a word to look it up in each dictionary that is on.',
      );

  Widget _results(BuildContext context) {
    final found = _found;
    final one = widget.dictionary != null;
    if (!one && _d.enabled.isEmpty) return _allEmpty(context);
    if (found == null) return Align(alignment: Alignment.topCenter, child: _spinner(context));
    if (found.isEmpty) {
      return _say(
        context,
        one ? 'No word here starts with “$_foundFor”.' : 'No word in your dictionaries starts with “$_foundFor”.',
      );
    }
    if (one) {
      return ListView.builder(
        controller: _foundScroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: _listPadding(context),
        // Only the first [_page] are asked for: say so under them.
        itemCount: found.length + (found.length >= _page ? 1 : 0),
        itemBuilder: (context, i) => i < found.length
            ? _row(context, found[i])
            : _say(context, 'The first $_page words that start with “$_foundFor”. Type more of it to find the rest.'),
      );
    }
    // Each dictionary's name over what it has, in the reader's order.
    final items = <Widget Function(BuildContext)>[];
    for (var k = 0; k < found.length;) {
      final id = found[k].dictionaryId;
      final name = found[k].dictionary;
      final top = k == 0 ? 0.0 : Gap.l;
      var starting = 0;
      // With one dictionary on, the line over the list names it already.
      if (_d.enabled.length > 1) {
        items.add((c) => Padding(padding: EdgeInsets.fromLTRB(Gap.s, top, Gap.s, Gap.xs), child: Eyebrow(name)));
      }
      for (; k < found.length && found[k].dictionaryId == id; k++) {
        final w = found[k];
        // The worker sends one word more than is shown, when it has one:
        // the sign that there are more.
        if (!w.exact && ++starting > _perDictionary) continue;
        items.add((c) => _row(c, w));
      }
      if (starting > _perDictionary) {
        items.add((c) => Align(
              alignment: Alignment.centerLeft,
              child: TextButton(onPressed: () => _openOne(id), child: Text('More in $name')),
            ));
      }
    }
    return ListView.builder(
      controller: _foundScroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: _listPadding(context),
      itemCount: items.length,
      itemBuilder: (context, i) => items[i](context),
    );
  }
}

/// [word]'s entry in a sheet over the list, laid out as Look up lays out
/// entries; Back returns to the list as it was. [entries] reads it (the
/// reader's dictionaries', unless a test's).
Future<void> showDictionaryWord(
  BuildContext context,
  DictionaryWord word, {
  Future<List<DictionaryHit>> Function(DictionaryWord word)? entries,
}) =>
    showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: sheetMotion(context),
      useSafeArea: true,
      isScrollControlled: true,
      builder: (_) => _WordSheet(word: word, entries: entries ?? Dictionaries.instance.entries),
    );

class _WordSheet extends StatefulWidget {
  const _WordSheet({required this.word, required this.entries});

  final DictionaryWord word;
  final Future<List<DictionaryHit>> Function(DictionaryWord word) entries;

  @override
  State<_WordSheet> createState() => _WordSheetState();
}

class _WordSheetState extends State<_WordSheet> {
  late final Future<List<DictionaryHit>> _hits = widget.entries(widget.word);

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    final word = widget.word;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: height * 0.82),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(word.headword, subtitle: word.dictionary),
            Flexible(
              child: FutureBuilder<List<DictionaryHit>>(
                future: _hits,
                builder: (context, snap) {
                  final Widget body;
                  if (snap.connectionState != ConnectionState.done) {
                    body = Padding(
                      padding: const EdgeInsets.all(Gap.xl),
                      child: Center(
                        child: SizedBox.square(
                          dimension: 24,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Skin.accentInkOf(context)),
                        ),
                      ),
                    );
                  } else if (snap.data?.isEmpty ?? true) {
                    body = Padding(
                      padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
                      child: Text(
                        'This entry could not be read.',
                        style: Skin.ui(size: 15, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.45),
                      ),
                    );
                  } else {
                    final hits = snap.data!;
                    body = SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl),
                      child: SelectionArea(
                        child: DictionaryEntries(
                          hits,
                          showDictionary: false,
                          showHeadword: hits.any((h) => h.headword != word.headword),
                        ),
                      ),
                    );
                  }
                  return fadeSwitch(context, KeyedSubtree(key: ValueKey(snap.connectionState), child: body), fit: true);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
