import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;

import 'audiobook_player.dart' show AudiobookSession;
import 'auto_backup.dart';
import 'backup.dart';
import 'library_store.dart';
import 'listening_session.dart';
import 'safe_file.dart' show RestoreGate;
import 'sources/bridge.dart' show SourcesBridge;
import 'sources/source_store.dart' show SourceStore;
import 'speech_service.dart';
import 'stats.dart';
import 'theme.dart';
import 'ui.dart';

const _svc = SpeechService();

/// "92 MB", "640 KB".
String sizeLabel(int bytes) {
  if (bytes < 0) return '';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).ceil()} KB';
  final mb = bytes / (1024 * 1024);
  return mb < 10 ? '${mb.toStringAsFixed(1)} MB' : '${mb.round()} MB';
}

/// Settings → Back up library: choose what goes in, where it goes, then
/// write it with a progress bar.
Future<void> runBackup(BuildContext context, LibraryStore store) async {
  final sizes = await Future.wait([
    _svc.backupSize(includeChapters: true),
    _svc.backupSize(includeChapters: false),
  ]);
  // A backup is a plain file: it carries the secret shelves' books too.
  final secret = (await store.index(all: true)).categories.any((c) => c.secret);
  if (!context.mounted) return;
  final all = sizes[0];
  final lean = sizes[1];
  final includeChapters = await showModalBottomSheet<bool>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    useSafeArea: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader('Back up library', subtitle: 'One file with your books and places'),
          SheetAction(
            icon: Icons.inventory_2_outlined,
            label: 'Everything',
            detail: [
              if (all >= 0) 'About ${sizeLabel(all)}',
              'Books, places, categories, sources, settings, AI book memories and downloaded chapters',
            ].join(' · '),
            onTap: () => Navigator.pop(ctx, true),
          ),
          if (lean >= 0 && all - lean > 1024 * 1024)
            SheetAction(
              icon: Icons.compress_rounded,
              label: 'Without downloaded chapters',
              detail: 'About ${sizeLabel(lean)} · Web novel chapters download again after a restore',
              onTap: () => Navigator.pop(ctx, false),
            ),
          if (secret)
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.page, Gap.s, Gap.page, 0),
              child: Text(
                'The backup includes your secret shelf. Anyone who has the file can open its books.',
                style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context)),
              ),
            ),
          const SizedBox(height: Gap.s),
        ],
      ),
    ),
  );
  if (includeChapters == null || !context.mounted) return;

  final progress = ValueNotifier<double?>(null);
  var dialogOpen = false;
  // The save dialog comes first; the progress dialog only once writing starts.
  final sub = SpeechService.events.listen((e) {
    if (e['type'] != 'backupProgress') return;
    final total = (e['total'] as num?)?.toDouble() ?? 0;
    if (total > 0) progress.value = ((e['done'] as num?)?.toDouble() ?? 0) / total;
    if (!dialogOpen && context.mounted) {
      dialogOpen = true;
      unawaited(_progressDialog(context, 'Backing up', progress));
    }
  });
  String message;
  try {
    final r = await backUpLibrary(store, includeChapters: includeChapters);
    message = r == null ? '' : 'Backed up ${sizeLabel(r.bytes)}. Keep the file somewhere safe, such as Drive.';
  } on Object catch (e) {
    message = 'The backup failed: ${_reason(e)}';
  } finally {
    await sub.cancel();
  }
  if (!context.mounted) return;
  if (dialogOpen) Navigator.of(context, rootNavigator: true).pop();
  progress.dispose();
  if (message.isNotEmpty) showSnack(context, message, long: true);
}

/// Settings → Restore a backup: pick the file, unpack it, then add it to
/// the library or replace the library with it, and start again.
Future<void> runRestore(BuildContext context, LibraryStore store) async {
  final progress = ValueNotifier<double?>(null);
  var dialogOpen = false;
  final sub = SpeechService.events.listen((e) {
    if (e['type'] != 'restoreProgress' || dialogOpen || !context.mounted) return;
    dialogOpen = true;
    unawaited(_progressDialog(context, 'Reading the backup', progress));
  });
  StagedBackup? staged;
  try {
    staged = await pickBackup(store);
  } on Object catch (e) {
    await sub.cancel();
    if (!context.mounted) return;
    if (dialogOpen) Navigator.of(context, rootNavigator: true).pop();
    showSnack(context, 'That backup could not be used: ${_reason(e)}', long: true);
    return;
  }
  await sub.cancel();
  if (!context.mounted) return;
  if (dialogOpen) Navigator.of(context, rootNavigator: true).pop();
  if (staged == null) return;

  final info = staged.info;
  final made = MaterialLocalizations.of(context).formatMediumDate(info.created);
  // Nothing read on this phone yet: likely a new phone, where the backup's
  // settings are the ones wanted.
  var takeSettings = StatsStore.instance.days.isEmpty;
  final how = await showModalBottomSheet<String>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    useSafeArea: true,
    // Scrolls on a short screen or with large text, rather than overflowing.
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: StatefulBuilder(
        builder: (ctx, setSheet) => SingleChildScrollView(
          child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetHeader(
            'Restore a backup',
            subtitle: 'Made $made · ${info.books} ${info.books == 1 ? 'book' : 'books'}',
          ),
          SheetAction(
            icon: Icons.library_add_outlined,
            label: 'Add to my library',
            detail: 'Adds the books, quotes, journal, Vocabulary, AI chats, stats and reading rules you don\'t have. '
                'For books in both, keeps whichever place is further',
            onTap: () => Navigator.pop(ctx, takeSettings ? 'add+settings' : 'add'),
          ),
          SwitchRow(
            title: 'Also use the backup\'s settings',
            subtitle: 'Voice, speed, theme and page, for Add',
            value: takeSettings,
            onChanged: (v) => setSheet(() => takeSettings = v),
          ),
          SheetAction(
            icon: Icons.swap_horiz_rounded,
            label: 'Replace my library',
            detail: "Your books, places and settings become the backup's. Books it doesn't have are removed",
            danger: true,
            onTap: () => Navigator.pop(ctx, 'replace'),
          ),
          const SizedBox(height: Gap.s),
        ],
          ),
        ),
      ),
    ),
  );
  if (how == null || !context.mounted) {
    await staged.discard();
    return;
  }
  if (how == 'replace') {
    // Said in full: what goes, and what a backup without it keeps here.
    final p = await replacePreview(store.root, staged);
    if (!context.mounted) return;
    final warning = replaceWarning(
      made: made,
      gone: p.gone,
      secretKept: p.secretKept,
      chaptersKept: p.chaptersKept,
      memoriesKept: p.memoriesKept,
    );
    if (!await confirm(
      context,
      title: 'Replace your library?',
      body: '$warning\n\nThis cannot be undone.',
      action: 'Replace',
    )) {
      await staged.discard();
      return;
    }
  }
  if (!context.mounted) return;
  final adding = how != 'replace';
  unawaited(_progressDialog(context, adding ? 'Adding to your library' : 'Restoring', progress));
  // A book reading on in the background keeps saving its place and stats:
  // stopped first, it cannot write into the library being swapped or over
  // the files just merged.
  final reading = BackgroundReading.current.value;
  await reading?.stop();
  await reading?.saved;
  // An audiobook playing likewise.
  await AudiobookSession.stopCurrent();
  // What is kept in memory goes to disk, which Add merges by: the places
  // into library.json, and the day's reading time.
  await store.settlePlaces();
  await StatsStore.instance.flush();
  // From here nothing writes into the library until the app starts again:
  // no place, quote, stats, settings or sync's state, and no sync or
  // automatic backup starts (closing the picker brought the app back, which
  // asks for both). The writes under way land first, and a backup being
  // written, which reads the library, finishes.
  store.hold();
  await RestoreGate.close();
  await AutoBackup.idle();
  String said;
  try {
    if (adding) {
      // The backup's sources go to the store the app reads them from.
      final internal = await SourcesBridge.sourcesRoot();
      final sources = await SourceStore.inUse(Directory(internal ?? store.root.path), legacyRoot: store.root);
      said = addSummary(
          await addToLibrary(store.root, staged, settings: how == 'add+settings', sources: sources));
    } else {
      said = replaceSummary(made, await replaceLibrary(store.root, staged));
    }
  } on Object catch (e) {
    try {
      await staged.discard();
    } on Object {
      // Cleared at the next start.
    }
    said = switch (e) {
      // Put back as the app starts again, before anything reads it.
      RestoreUnsettled() => '$e',
      _ when adding => 'Adding the backup stopped part way, keeping what it had added: ${_reason(e)}',
      _ => 'The restore failed and your library was left as it was: ${_reason(e)}',
    };
  }
  try {
    await saveRestoreReport(store.root, said);
  } on Object {
    // Started again all the same: unsaid, the files are still read anew.
  }
  // Every store reads its files once, and what each holds may no longer be
  // what is on disk: start the app again, so all of them read the files as
  // they are now, restored or not.
  await _svc.restartApp();
}

Future<void> _progressDialog(BuildContext context, String title, ValueNotifier<double?> progress) =>
    showDialog<void>(
      context: context,
      animationStyle: sheetMotion(context),
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: Text(title),
          content: ValueListenableBuilder<double?>(
            valueListenable: progress,
            builder: (_, v, __) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(value: v, color: Skin.accentMarkOf(ctx)),
                const SizedBox(height: Gap.m),
                Text(v == null ? 'Working…' : '${(v * 100).round()}%'),
              ],
            ),
          ),
        ),
      ),
    );

String _reason(Object e) => switch (e) {
      PlatformException(:final message, :final code) => message ?? code,
      FormatException(:final message) => message,
      _ => '$e',
    };
