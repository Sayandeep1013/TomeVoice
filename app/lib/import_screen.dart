import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tomevoice_document/tomevoice_document.dart'
    show EncryptedDocumentException, ParseException, UnsupportedDocumentException;

import 'audiobook.dart' show importAudiobooksAmong;
import 'catalogues_screen.dart';
import 'highlight_import.dart';
import 'library_store.dart';
import 'noveldokusha_import.dart';
import 'reader_backup_import.dart';
import 'ocr.dart' show ScannedPdf;
import 'sources/source_engine.dart';
import 'speech_service.dart';
import 'theme.dart';
import 'ui.dart';

const _svc = SpeechService();

/// Bringing books and highlights from other reading apps and shops.
///
/// Most shops sell books locked to their own apps (DRM), and TomeVoice
/// never unlocks a book. So for each place this says, plainly, what can
/// come out of it and how, then takes what comes: book files (EPUB, PDF and
/// the rest), and highlights, which are put into the books they belong to.
class ImportScreen extends StatelessWidget {
  const ImportScreen({super.key, required this.store, this.onBooks});

  final LibraryStore store;

  /// Pick book files and add them as the library does (its shelf shows
  /// them arriving). Without it, they are added here.
  final Future<void> Function()? onBooks;

  Future<void> _books(BuildContext context) async {
    final add = onBooks;
    if (add != null) {
      Navigator.of(context).pop();
      await add();
      return;
    }
    await importBookFiles(context, store);
  }

  @override
  Widget build(BuildContext context) {
    final soft = Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.45);
    return Scaffold(
      body: DecoratedBox(
        decoration: Skin.groundDecoration(context),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ScreenTopBar(title: 'Import from another app', onBack: () => Navigator.of(context).maybePop()),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.xxl + MediaQuery.viewPaddingOf(context).bottom),
                  children: [
                    Text(
                      'Shops sell most books locked (DRM) to their own apps, and TomeVoice never unlocks a book. '
                      'What can come out, and how, for each:',
                      style: soft,
                    ),
                    const SizedBox(height: Gap.l),
                    const SectionTitle('Books'),
                    _Source(
                      name: 'Kindle',
                      steps: const [
                        'Some Kindle books can now be downloaded as EPUB or PDF, where the author allows it: on '
                            'amazon.com, Content & Devices, Books, the book\'s More actions, Download EPUB (or PDF).',
                        'Your own documents sent to Kindle: Content & Devices, Docs, Actions, Download.',
                        'Other Kindle books are locked to Kindle and cannot come across.',
                        'If a download comes as a .zip, open it in Files first and choose the EPUB inside.',
                      ],
                      action: 'Choose the downloaded books',
                      onTap: () => unawaited(_books(context)),
                    ),
                    _Source(
                      name: 'Google Play Books',
                      steps: const [
                        'On play.google.com: Library, Books, the book\'s menu (⋮), Export, Download EPUB (or PDF). '
                            'Books you uploaded yourself export as they were.',
                        'If you get an .acsm file instead, the publisher sells that book locked: it cannot be '
                            'opened here.',
                      ],
                      action: 'Choose the downloaded books',
                      onTap: () => unawaited(_books(context)),
                    ),
                    _Source(
                      name: 'Kobo',
                      steps: const [
                        'On kobo.com: My Account, My Books, the book\'s Actions, Download. A book without DRM '
                            'comes as an EPUB; an .acsm means it is locked.',
                      ],
                      action: 'Choose the downloaded books',
                      onTap: () => unawaited(_books(context)),
                    ),
                    _Source(
                      name: 'AO3, Calibre and other files',
                      steps: const [
                        'AO3: on a work, Download, EPUB.',
                        'Calibre: copy the books\' files to the phone, or turn on Calibre\'s content server and add '
                            'it under Catalogues (http://your-computer:8080/opds).',
                        'Any EPUB, PDF, DjVu (scanned too), Word (.docx or .doc), MOBI/AZW without DRM, FB2, RTF, HTML or text file, and comics: CBZ, CBR, CBT.',
                      ],
                      action: 'Choose book files',
                      onTap: () => unawaited(_books(context)),
                      second: 'Catalogues',
                      onSecond: () => Navigator.of(context).push(MaterialPageRoute<void>(
                        builder: (_) => CataloguesScreen(store: store),
                      )),
                    ),
                    _Source(
                        name: 'NovelDokusha',
                        steps: const [
                          'In NovelDokusha: Settings, Backup, Create backup. It saves a .zip: your web novels, '
                              'where you were in them and the chapters downloaded.',
                        ],
                        action: 'Choose the backup',
                        onTap: () => unawaited(importFromNovelDokusha(context, store)),
                      ),
                    const SizedBox(height: Gap.l),
                    const SectionTitle('Highlights and notes'),
                    Text(
                      'Each highlight is put in its book, at the sentence it was made at, as a quote, with its note. '
                      'Add the books first; one whose book is not here, or another edition\'s, is said and left out.',
                      style: soft,
                    ),
                    const SizedBox(height: Gap.m),
                    _Source(
                      name: 'ReadEra: highlights, bookmarks and places',
                      steps: const [
                        'In ReadEra: the menu, Settings, Backup & Restore. Turn on Auto Backup, then tap Create a backup: '
                            "it saves a .bak file in the ReadEra/Backups folder, with every book's quotes, notes, bookmarks "
                            'and where you were.',
                        'Add the books here first. Each quote goes to its sentence, in its colour or the nearest one '
                            'here, and a book opens where you were in ReadEra, unless you are further on here.',
                        "A book's quotes shared from ReadEra as a .txt file work too.",
                      ],
                      action: 'Choose the .bak file',
                      onTap: () => unawaited(_fromReaderApp(context, store, ReaderApp.readEra)),
                    ),
                    _Source(
                      name: 'Moon+ Reader: highlights, bookmarks and places',
                      steps: const [
                        'In Moon+ Reader: the menu, Options, then Backup at the bottom, Local storage. It saves a file in '
                            'the Books/MoonReader/Backup folder (.mrstd from the free app, .mrpro from Moon+ Reader Pro), '
                            "with every book's highlights, notes, bookmarks and where you were.",
                        'Add the books here first. Each highlight goes to its sentence, in its colour or the nearest '
                            'one here, and a book opens where you were in Moon+, unless you are further on here.',
                        "A book's notes exported from Moon+ (.mrexpt or .txt) work too.",
                      ],
                      action: 'Choose the backup file',
                      onTap: () => unawaited(_fromReaderApp(context, store, ReaderApp.moonReader)),
                    ),
                    _Source(
                      name: 'Kindle highlights',
                      steps: const [
                        'Connect the Kindle to a computer (or the phone, with a USB cable) and copy '
                            'documents/My Clippings.txt from it. It holds every highlight and note made on that Kindle.',
                        'Highlights made in the Kindle app on a phone are not in it: there, a book\'s Notebook can be '
                            'shared, but not yet read here.',
                      ],
                      action: 'Choose My Clippings.txt',
                      onTap: () => unawaited(_highlights(context, store, _Kind.kindle)),
                    ),
                    _Source(
                      name: 'KOReader highlights',
                      steps: const [
                        'Beside each book KOReader keeps a folder named like the book with .sdr after it. Copy the '
                            'metadata file inside (metadata.epub.lua, for an EPUB) to the phone; several at once is fine.',
                      ],
                      action: 'Choose the metadata files',
                      onTap: () => unawaited(_highlights(context, store, _Kind.koreader)),
                    ),
                    _Source(
                      name: 'Kobo highlights',
                      steps: const [
                        'Connect the Kobo to a computer (or the phone, with a USB cable) and copy the file '
                            'KoboReader.sqlite from its hidden .kobo folder. It holds every highlight and note made on '
                            'that Kobo, for its own books and ones you added.',
                        'Highlights exported from kobo.com come in as text: see the next one.',
                      ],
                      action: 'Choose KoboReader.sqlite',
                      onTap: () => unawaited(_highlights(context, store, _Kind.kobo)),
                    ),
                    _Source(
                      name: 'Kobo highlights from kobo.com (.txt, .md)',
                      steps: const [
                        'On kobo.com: My Books, then Export annotations for the book, as text (.txt) or Markdown (.md). '
                            'Its PDF and HTML exports are not read here.',
                        'Kobo does not publish how these files are laid out, so this reader is built to be forgiving: '
                            'each paragraph is a highlight, a line starting "Note:" is its note, and the title at the '
                            "top (or the file's name) says the book.",
                        'If a file does not import as it should, tell us with About, Report a problem.',
                      ],
                      action: 'Choose the .txt or .md file',
                      onTap: () => unawaited(_highlights(context, store, _Kind.koboText)),
                    ),
                    _Source(
                      name: 'Google Play Books highlights',
                      steps: const [
                        'In Play Books: your picture, Play Books settings, turn on "Save notes, highlights and '
                            'bookmarks in Google Drive". Each book gets a Google Doc in the "Play Books Notes" folder '
                            '(a book noted before is filled in once you add a note to it).',
                        "Open the book's Doc in Google Docs, File, Download, Microsoft Word (.docx) or Markdown (.md), "
                            'and choose that file here.',
                      ],
                      action: 'Choose the downloaded Doc',
                      onTap: () => unawaited(_highlights(context, store, _Kind.playBooks)),
                    ),
                    _Source(
                      name: 'Libby highlights',
                      steps: const [
                        'In Libby: Shelf, the book (or Timeline, for one returned), Reading Journey, Actions, Export '
                            "Reading Data, Data. It saves a .json file with the book's highlights and notes.",
                        'Its Spreadsheet export is read too: see the next one.',
                      ],
                      action: 'Choose the .json file',
                      onTap: () => unawaited(_highlights(context, store, _Kind.libby)),
                    ),
                    _Source(
                      name: 'Libby spreadsheet (.csv)',
                      steps: const [
                        'In Libby: the book\'s Reading Journey, Actions, Export Reading Data, Spreadsheet, Highlights. '
                            'It saves a .csv file of that book\'s highlights and notes.',
                        'Libby does not publish its columns, so this reader is built to be forgiving: it finds them by '
                            "their names (Highlight or Quote, Note, Chapter, Date). The book is the one the file names, "
                            "or the file's own name.",
                        'If a file does not import as it should, tell us with About, Report a problem.',
                      ],
                      action: 'Choose the .csv file',
                      onTap: () => unawaited(_highlights(context, store, _Kind.libbySheet)),
                    ),
                    _Source(
                      name: 'Any highlights spreadsheet (.csv)',
                      steps: const [
                        'A .csv with a column of highlighted words, named Highlight, Quote, Text or Passage. Columns '
                            'named Note, Chapter, Location or Page, Date, Title and Author are used too; others are left '
                            'out. Readwise\'s export works as it is.',
                        'With no Title column, the book is the one the file is named after (Dune.csv).',
                        'Commas, semicolons or tabs between columns all work.',
                      ],
                      action: 'Choose the .csv file',
                      onTap: () => unawaited(_highlights(context, store, _Kind.sheet)),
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

enum _Kind { kindle, koreader, kobo, koboText, playBooks, libby, libbySheet, sheet }

/// Highlights from [kind]'s files, picked, put into the library's books.
Future<void> _highlights(BuildContext context, LibraryStore store, _Kind kind) async {
  final List<PickedFile> files;
  try {
    files = await _svc.pickDocuments();
  } on Object {
    if (context.mounted) showSnack(context, 'The file picker could not open. Try again.');
    return;
  }
  if (files.isEmpty || !context.mounted) return;
  final found = <ForeignHighlight>[];
  String? problem;
  for (final f in files) {
    try {
      found.addAll(switch (kind) {
        _Kind.kindle => parseKindleClippings(await File(f.path).readAsString()),
        _Kind.koreader => parseKoreaderSidecar(await File(f.path).readAsString(), fileName: f.name),
        _Kind.kobo => readKoboDatabase(f.path),
        _Kind.koboText => parseHighlightsText(decodeHighlightFile(await File(f.path).readAsBytes()), fileName: f.name),
        _Kind.playBooks => parsePlayBooksNotes(await File(f.path).readAsBytes(), fileName: f.name),
        _Kind.libby => parseLibbyJourney(await File(f.path).readAsString()),
        _Kind.libbySheet ||
        _Kind.sheet =>
          parseHighlightsCsv(decodeHighlightFile(await File(f.path).readAsBytes()), fileName: f.name),
      });
    } on HighlightFileException catch (e) {
      problem = files.length > 1 ? '${f.name}: ${e.message}' : e.message;
    } on Object {
      // Not text: said below if nothing came of any.
    }
  }
  if (!context.mounted) return;
  if (found.isEmpty) {
    showSnack(
      context,
      problem ??
          switch (kind) {
            _Kind.kindle => "No highlights in that file. It should be My Clippings.txt from the Kindle's documents folder.",
            _Kind.koreader => "No highlights in that file. It should be a metadata….lua file from a book's .sdr folder.",
            _Kind.kobo => "No highlights in that file. It should be KoboReader.sqlite from the Kobo's .kobo folder.",
            _Kind.koboText => "No highlights in that file. It should be the .txt or .md file kobo.com's Export annotations saves.",
            _Kind.playBooks => "No highlights in that file. It should be a book's Play Books Notes Doc, downloaded as .docx or .md.",
            _Kind.libby => "No highlights in that file. It should be the .json file Libby's Export Reading Data saves.",
            _Kind.libbySheet => "No highlights in that file. It should be the Highlights .csv Libby's Export Reading Data saves.",
            _Kind.sheet => 'No highlights in that file. It should be a .csv with a column of highlighted words.',
          },
      long: true,
    );
    return;
  }
  // A file that names no book, and whose name says none either.
  final unnamed = found.where((h) => h.title.trim().isEmpty).length;
  if (unnamed == found.length) {
    showSnack(
      context,
      "That file does not say which book its highlights are from. Rename it to the book's title, keeping its "
      'ending (Dune.csv, Dune.txt), and choose it again.',
      long: true,
    );
    return;
  }
  found.removeWhere((h) => h.title.trim().isEmpty);
  final report = await _withProgress(
    context,
    'Placing ${found.length} highlights…',
    (progress) => importHighlights(store, found,
        onProgress: (title, done, total) => progress.value = '$title (${done + 1} of $total)'),
  );
  if (report != null && context.mounted) {
    showSnack(
      context,
      [
        report.summary,
        if (unnamed > 0) '$unnamed ${unnamed == 1 ? 'highlight did' : 'highlights did'} not say their book.',
        if (problem != null) problem,
      ].join(' '),
      long: true,
    );
  }
}

/// Everything [app] kept of its books, from its backup (or its highlights
/// shared as text): highlights, notes, bookmarks and places, put into the
/// same books here.
Future<void> _fromReaderApp(BuildContext context, LibraryStore store, ReaderApp app) async {
  final List<PickedFile> files;
  try {
    files = await _svc.pickDocuments();
  } on Object {
    if (context.mounted) showSnack(context, 'The file picker could not open. Try again.');
    return;
  }
  if (files.isEmpty || !context.mounted) return;
  String? problem;
  // Books were read from the files (a failure after is said by _withProgress).
  var read = false;
  final report = await _withProgress(context, 'Reading the backup…', (progress) async {
    final books = <ForeignBook>[];
    for (final f in files) {
      try {
        books.addAll(await readReaderAppFileOff(app, f.path, fileName: f.name, temp: '${store.root.path}/incoming'));
      } on ReaderBackupException catch (e) {
        problem = files.length > 1 ? '${f.name}: ${e.message}' : e.message;
      } on Object {
        problem ??= "${f.name} could not be read. It should be ${app.label}'s ${app.fileWords}.";
      }
    }
    if (books.isEmpty) return null;
    read = true;
    progress.value = 'Finding ${books.length == 1 ? 'the book' : '${books.length} books'} in your library…';
    return importReaderBackup(store, books,
        app: app.label, onProgress: (title, done, total) => progress.value = '$title (${done + 1} of $total)');
  });
  if (!context.mounted) return;
  if (report != null) {
    showSnack(context, [report.summary, if (problem != null) problem].join(' '), long: true);
  } else if (!read) {
    showSnack(context, problem ?? "Nothing to bring in from that file. It should be ${app.label}'s ${app.fileWords}.", long: true);
  }
}

/// [work] under a dialog that says what it is doing; null if it failed
/// (said in a snack bar).
Future<T?> _withProgress<T>(BuildContext context, String first, Future<T> Function(ValueNotifier<String>) work) async {
  final progress = ValueNotifier<String>(first);
  final nav = Navigator.of(context, rootNavigator: true);
  unawaited(showDialog<void>(
    context: context,
    animationStyle: sheetMotion(context),
    barrierDismissible: false,
    builder: (ctx) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('Importing'),
        content: Row(
          children: [
            const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
            const SizedBox(width: Gap.l),
            Expanded(child: ValueListenableBuilder<String>(valueListenable: progress, builder: (_, v, __) => Text(v))),
          ],
        ),
      ),
    ),
  ));
  try {
    return await work(progress);
  } on Object catch (e) {
    if (context.mounted) showSnack(context, e is PlatformException ? (e.message ?? e.code) : '$e', long: true);
    return null;
  } finally {
    nav.pop();
    progress.dispose();
  }
}

/// Book files picked and added to the library, saying how it went (from
/// Settings; the library adds them itself, showing them arrive).
Future<void> importBookFiles(BuildContext context, LibraryStore store) async {
  final List<PickedFile> files;
  try {
    files = await _svc.pickDocuments();
  } on Object {
    if (context.mounted) showSnack(context, 'The file picker could not open. Try again.');
    return;
  }
  if (files.isEmpty || !context.mounted) return;
  final failures = <String>[];
  var added = 0;
  await _withProgress(context, 'Adding ${files.length == 1 ? files.first.name : '${files.length} books'}…', (progress) async {
    // Audiobooks' files (and pictures brought with them) made into
    // audiobooks first (audiobook.dart); the rest are books.
    final audio = await importAudiobooksAmong(store, files, failures, onBook: (name) => progress.value = name);
    added += audio.added.length;
    final books = audio.rest;
    for (final (i, f) in books.indexed) {
      progress.value = '${f.name} (${i + 1} of ${books.length})';
      try {
        await store.importFile(f);
        added++;
      } on Object catch (e) {
        final message = switch (e) {
          ScannedPdf() => 'a scanned PDF: add it from the Library to read its pages.',
          UnsupportedDocumentException(:final message) => message,
          EncryptedDocumentException(:final message) => message,
          ParseException(:final message) => message,
          PlatformException(:final message, :final code) => message ?? code,
          _ => '$e',
        };
        failures.add(books.length > 1 ? '${f.name}: $message' : message);
      }
    }
  });
  if (!context.mounted) return;
  showSnack(
    context,
    [
      if (added > 0) 'Added ${added == 1 ? 'the book' : '$added books'} to your library.',
      ...failures.take(2),
    ].join(' '),
    long: true,
  );
}

/// Web novels from a NovelDokusha backup (.zip): details, chapter lists,
/// places and downloaded chapters.
Future<void> importFromNovelDokusha(BuildContext context, LibraryStore store) async {
  final List<PickedFile> files;
  try {
    files = await _svc.pickDocuments();
  } on Object catch (e) {
    debugPrint('File picker failed: $e');
    if (context.mounted) showSnack(context, 'The file picker could not open. Try again.');
    return;
  }
  if (files.isEmpty || !context.mounted) return;
  final report = await _withProgress(context, 'Reading the backup…', (progress) async {
    final json = await _svc.readNovelDokushaBackup(files.first.path);
    return importNovelDokushaJson(store, SourceEngine.instance.store, json,
        onProgress: (title, done, total) => progress.value = '$title (${done + 1} of $total)');
  });
  if (report == null || !context.mounted) return;
  showSnack(
    context,
    report.novels == 0
        ? 'That backup has no web novels in its library.'
        : 'Imported ${report.novels} ${report.novels == 1 ? 'novel' : 'novels'} '
            'with ${report.chapters} downloaded ${report.chapters == 1 ? 'chapter' : 'chapters'}.'
            '${report.unmatched.isEmpty ? '' : ' Install a source for ${report.unmatched.join(', ')} to get new chapters.'}',
    long: true,
  );
}

/// One place to import from: its name, how to get what it gives out, and
/// what to do with that.
class _Source extends StatefulWidget {
  const _Source({required this.name, required this.steps, this.action, this.onTap, this.second, this.onSecond});

  final String name;
  final List<String> steps;
  final String? action;
  final VoidCallback? onTap;
  final String? second;
  final VoidCallback? onSecond;

  @override
  State<_Source> createState() => _SourceState();
}

class _SourceState extends State<_Source> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final faint = Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.45);
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.s),
      child: Material(
        color: Skin.capsuleOn(context),
        shape: Skin.cardShape(context, Radii.row),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.m),
                child: Row(
                  children: [
                    Expanded(child: Text(widget.name, style: Skin.label(context, size: 16, color: Skin.inkOn(context)))),
                    AnimatedRotation(
                      turns: _open ? 0.5 : 0,
                      duration: Motion.of(context, Motion.quick),
                      curve: Motion.out,
                      child: Icon(Icons.expand_more_rounded, color: Skin.inkSoftOn(context)),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: Motion.of(context, Motion.standard),
              curve: Motion.out,
              alignment: Alignment.topCenter,
              child: !_open
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.m),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, step) in widget.steps.indexed)
                            Padding(
                              padding: const EdgeInsets.only(bottom: Gap.s),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: 22,
                                    child: Text('${i + 1}', style: Skin.meta(context, color: Skin.accentInkOf(context))),
                                  ),
                                  Expanded(child: Text(step, style: faint)),
                                ],
                              ),
                            ),
                          if (widget.action != null || widget.second != null)
                            Wrap(
                              alignment: WrapAlignment.end,
                              spacing: Gap.s,
                              children: [
                                if (widget.second != null)
                                  OutlinedButton(onPressed: widget.onSecond, child: Text(widget.second!)),
                                if (widget.action != null)
                                  FilledButton(onPressed: widget.onTap, child: Text(widget.action!)),
                              ],
                            ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
