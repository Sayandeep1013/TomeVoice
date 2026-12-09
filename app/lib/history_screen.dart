import 'dart:async';

import 'package:flutter/material.dart';

import 'book_card.dart';
import 'library_store.dart';
import 'reader_screen.dart';
import 'stats.dart' show dayStartsAtHour;
import 'stats_screen.dart';
import 'theme.dart';
import 'ui.dart';

/// Books by when you last opened them, newest first and grouped by day, with
/// one-tap resume; and, in its second tab, the reading stats.
class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, required this.store});

  final LibraryStore store;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> with WhenShown<HistoryScreen> {
  List<LibraryEntry> _entries = const [];
  bool _loaded = false;

  /// The stats tab is showing, not the books.
  bool _stats = false;

  /// Rows folding away, before their books leave the history.
  final _leaving = <String>{};

  @override
  void initState() {
    super.initState();
    widget.store.changes.addListener(_refresh);
    widget.store.placeChanges.addListener(_placeSaved);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    widget.store.changes.removeListener(_refresh);
    widget.store.placeChanges.removeListener(_placeSaved);
    super.dispose();
  }

  /// A place saved: the time and progress shown here move on, but the
  /// reader covers this list while it saves, so it catches up when it shows.
  void _placeSaved() => whenShown(_refresh);

  Future<void> _refresh() async {
    final all = await widget.store.list();
    if (!mounted) return;
    setState(() {
      _entries = [for (final e in all) if (e.openedAt != null) e];
      _loaded = true;
    });
  }

  /// The row folds shut first, so the rows below close up over it instead
  /// of jumping.
  Future<void> _forget(LibraryEntry e) async {
    if (!_leaving.add(e.id)) return;
    setState(() {});
    await Future<void>.delayed(Motion.of(context, Motion.standard));
    await widget.store.forgetOpened(e.id);
    _leaving.remove(e.id);
    if (mounted) showSnack(context, 'Removed "${e.title}" from history.');
  }

  @override
  Widget build(BuildContext context) {
    // Group by day label, keeping the newest-first order.
    final groups = <String, List<LibraryEntry>>{};
    for (final e in _entries) {
      final day = relativeDay(e.openedAt!, startHour: dayStartsAtHour);
      groups.putIfAbsent(day[0].toUpperCase() + day.substring(1), () => []).add(e);
    }
    return shownGate(DecoratedBox(
      decoration: Skin.groundDecoration(context),
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.page, Gap.s),
              child: Row(
                children: [
                  RoundButton(
                    icon: Icons.menu_rounded,
                    tooltip: 'Menu',
                    size: 42,
                    onTap: () => Scaffold.maybeOf(context)?.openDrawer(),
                  ),
                  const SizedBox(width: Gap.m),
                  Text('History', style: Skin.heading(context, size: 28, weight: FontWeight.w500)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.s),
              child: ChoiceRow<bool>(
                options: const [(false, 'Books'), (true, 'Stats')],
                value: _stats,
                onChanged: (v) => setState(() => _stats = v),
              ),
            ),
            Expanded(child: _stats ? StatsScreen(store: widget.store, embedded: true) : _books(groups)),
          ],
        ),
      ),
    ));
  }

  Widget _books(Map<String, List<LibraryEntry>> groups) => CustomScrollView(
          slivers: [
            if (_loaded && _entries.isEmpty)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: EmptyState(
                    icon: Icons.history_rounded,
                    title: 'Nothing read yet',
                    body: 'Books you open show up here, newest first, so you can pick one up again in a tap.',
                  ),
                ),
              ),
            for (final g in groups.entries) ...[
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(Gap.page, Gap.l, Gap.page, Gap.s),
                sliver: SliverToBoxAdapter(child: Eyebrow(g.key)),
              ),
              SliverList.list(
                children: [
                  // Keyed by book, so a row stays with its book as the list
                  // changes around it.
                  for (final e in g.value)
                    Fold(
                      key: ValueKey(e.id),
                      open: !_leaving.contains(e.id),
                      child: _HistoryRow(
                        entry: e,
                        onOpen: () => openBook(context, widget.store, e),
                        onPlay: () => openBook(context, widget.store, e, autoplay: true),
                        onForget: () => _forget(e),
                      ),
                    ),
                ],
              ),

            ],
            const SliverToBoxAdapter(child: SizedBox(height: Gap.xxl)),
          ],
        );
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.entry,
    required this.onOpen,
    required this.onPlay,
    required this.onForget,
  });

  final LibraryEntry entry;
  final VoidCallback onOpen;
  final VoidCallback onPlay;
  final VoidCallback onForget;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final t = e.openedAt!;
    final time = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return InkWell(
      onTap: onOpen,
      onLongPress: onForget,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Gap.page, vertical: Gap.s),
        child: Row(
          children: [
            BookCover(entry: e, width: 44),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(e.title,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: Skin.title(context, size: 16.5)),
                  const SizedBox(height: 3),
                  Text(
                    '${progressLine(e)} · $time'.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Skin.meta(context, size: 10.5),
                  ),
                  const SizedBox(height: 5),
                  Progress(e.progress, height: 2.5),
                ],
              ),
            ),
            const SizedBox(width: Gap.s),
            IconButton(
              tooltip: 'Read aloud from here',
              onPressed: onPlay,
              icon: Icon(Icons.play_circle_fill_rounded, color: Skin.accentInkOf(context), size: 34),
            ),
            PopupMenuButton<String>(
              popUpAnimationStyle: sheetMotion(context),
              tooltip: 'Options',
              icon: Icon(Icons.more_vert_rounded, color: Skin.inkSoftOn(context)),
              onSelected: (_) => onForget(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'forget', child: Text('Remove from history')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
