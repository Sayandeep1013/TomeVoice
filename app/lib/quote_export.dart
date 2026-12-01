import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData, PlatformException;

import 'folders.dart';
import 'journal.dart';
import 'library_store.dart';
import 'marks.dart';
import 'prefs.dart';
import 'theme.dart';
import 'ui.dart';

/// One book's quotes, bookmarks and journal, as they go into an export.
typedef BookQuotes = ({
  String title,
  String author,
  List<Mark> quotes,
  List<Mark> bookmarks,
  List<JournalEntry> journal,
});

/// What an export from Saved takes, and how its file is named for it.
enum ExportMarks {
  quotes('Quotes', 'quotes'),
  bookmarks('Bookmarks', 'bookmarks'),
  both('Both', 'quotes and bookmarks');

  const ExportMarks(this.label, this.words);
  final String label;
  final String words;

  bool get takesQuotes => this != bookmarks;
  bool get takesBookmarks => this != quotes;
}

/// The quotes and bookmarks to export: every book's ([bookId] null) or one
/// book's, by book, leaving out what Saved does not show (a shut secret
/// shelf's, see LibraryStore.marksShown). Books in the order of their
/// newest mark, as Saved shows them.
///
/// With [journal], the journal instead of the marks (the Journal's own
/// Export).
Future<List<BookQuotes>> quotesToExport(LibraryStore store, {String? bookId, bool journal = false}) async {
  final shown = await store.marksShown();
  final entries = {for (final e in await store.list(all: true)) e.id: e};
  final byBook = <String, List<Mark>>{};
  for (final m in journal ? const <Mark>[] : MarkStore.instance.all) {
    if (!shown(m)) continue;
    if (bookId != null && m.bookId != bookId) continue;
    byBook.putIfAbsent(m.bookId, () => []).add(m);
  }
  // The journal too, as Saved shows it: not a book's on a shut secret
  // shelf (in the library, but not on the shelves shown).
  final shelved = {for (final e in await store.list()) e.id};
  final thoughts = <String, List<JournalEntry>>{};
  for (final j in journal ? JournalStore.instance.all : const <JournalEntry>[]) {
    if (bookId != null && j.bookId != bookId) continue;
    if (entries.containsKey(j.bookId) && !shelved.contains(j.bookId)) continue;
    thoughts.putIfAbsent(j.bookId, () => []).add(j);
    byBook.putIfAbsent(j.bookId, () => []);
  }
  return [
    for (final MapEntry(key: id, value: marks) in byBook.entries)
      (
        title: entries[id]?.title ?? marks.firstOrNull?.bookTitle ?? thoughts[id]?.first.bookTitle ?? '',
        author: entries[id]?.authorLine ?? '',
        quotes: [for (final m in marks) if (m.kind == MarkKind.quote) m],
        bookmarks: [for (final m in marks) if (m.kind == MarkKind.bookmark) m],
        journal: thoughts[id] ?? const [],
      ),
  ];
}

/// [books] with only what [what] takes of their marks.
List<BookQuotes> marksOf(List<BookQuotes> books, ExportMarks what) => [
      for (final b in books)
        (
          title: b.title,
          author: b.author,
          quotes: what.takesQuotes ? b.quotes : const [],
          bookmarks: what.takesBookmarks ? b.bookmarks : const [],
          journal: b.journal,
        ),
    ];

/// [books] as Markdown (see [exportText]).
String quotesMarkdown(List<BookQuotes> books) => exportText(books);

/// [books] as text to export: each book's title and author, then its quotes
/// in the order they come in the book, under their chapters, each with its
/// note and colour; then its bookmarks, in book order under their chapters,
/// each with its words and note; then its journal, in the order written.
///
/// Markdown, or with [plain] the same words as plain text: no marks, a
/// quote's words (and a bookmark's) in quotation marks, and each heading a
/// line of its own.
String exportText(List<BookQuotes> books, {bool plain = false}) {
  final out = StringBuffer();
  String two(int n) => n.toString().padLeft(2, '0');
  // A note or answer of several lines, each after the first under it.
  String hang(String s, [String indent = '  ']) => s.trim().split('\n').map((l) => l.trim()).join('\n$indent');
  // The book's words, quoted.
  void words(String text) {
    final lines = [for (final l in text.trim().split('\n')) l.trim()];
    if (plain) {
      out.writeln('“${lines.join('\n')}”');
    } else {
      for (final l in lines) {
        out.writeln('> ${_lineStart(l)}');
      }
    }
  }

  for (final b in books) {
    if (b.quotes.isEmpty && b.bookmarks.isEmpty && b.journal.isEmpty) continue;
    if (out.isNotEmpty) out.write(plain ? '\n\n' : '\n');
    final title = _inline(b.title.isEmpty ? 'Untitled' : b.title);
    out.writeln(plain ? title : '# $title');
    if (b.author.trim().isNotEmpty) out.writeln(plain ? _inline(b.author) : '\n*${_inline(b.author.trim())}*');

    final quotes = [...b.quotes]..sort(_inBookOrder);
    String? chapter;
    var first = true;
    for (final m in quotes) {
      if (first || m.chapter != chapter) {
        chapter = m.chapter;
        final c = _inline(chapter ?? 'Without a chapter');
        out.writeln(plain ? '\n$c' : '\n## $c');
      }
      first = false;
      out.writeln();
      words(m.text);
      if (!plain) out.writeln();
      final note = m.note?.trim();
      final list = plain ? '' : '- ';
      if (note != null && note.isNotEmpty) out.writeln('${list}Note: ${hang(note)}');
      out.writeln('${list}Colour: ${m.colour.label}');
    }

    // The bookmarks: places to come back to, by chapter.
    if (b.bookmarks.isNotEmpty) {
      out.writeln(plain ? '\nBookmarks' : '\n## Bookmarks');
      String? under;
      var opening = true;
      for (final m in [...b.bookmarks]..sort(_inBookOrder)) {
        if (opening || m.chapter != under) {
          under = m.chapter;
          final c = _inline(under ?? 'Without a chapter');
          out.writeln(plain ? '\n$c' : '\n### $c\n');
        }
        final note = m.note?.trim();
        if (plain) {
          out.writeln();
          words(m.text);
          if (note != null && note.isNotEmpty) out.writeln('Note: ${hang(note)}');
        } else {
          final lines = [for (final l in m.text.trim().split('\n')) _lineStart(l.trim())];
          out.writeln('- ${lines.join('\n  ')}');
          if (note != null && note.isNotEmpty) out.writeln('  - Note: ${hang(note, '    ')}');
        }
        opening = false;
      }
    }

    // The journal, in the order it was written.
    if (b.journal.isNotEmpty) {
      out.writeln(plain ? '\nJournal' : '\n## Journal');
      for (final j in [...b.journal]..sort((x, y) => x.created.compareTo(y.created))) {
        final d = j.created.toLocal();
        final label = j.stamp.label;
        final head = '${_inline('${label[0].toUpperCase()}${label.substring(1)}')}, '
            '${d.year}-${two(d.month)}-${two(d.day)}';
        out.writeln(plain ? '\n$head' : '\n### $head');
        if (!plain) out.writeln();
        if (j.isTalk) {
          for (final l in j.talk) {
            final who = l.mine ? 'Me' : 'AI';
            out.writeln(plain ? '$who: ${hang(l.text)}' : '- **$who:** ${hang(l.text)}');
          }
        } else if (j.isPage) {
          for (final line in j.page.trim().split('\n')) {
            out.writeln(plain ? line.trim() : _lineStart(line.trim()));
          }
        } else {
          for (final a in j.answers) {
            if (a.isEmpty) continue;
            final said = [if (a.pick != null) a.pick!.trim(), if (a.text.trim().isNotEmpty) a.text.trim()].join(': ');
            out.writeln(plain ? '${_inline(a.question)} ${hang(said)}' : '- **${_inline(a.question)}** ${hang(said)}');
          }
        }
      }
    }
  }
  return out.toString();
}

int _inBookOrder(Mark a, Mark b) {
  final s = a.at.sectionIndex.compareTo(b.at.sectionIndex);
  if (s != 0) return s;
  final p = a.at.blockIndex.compareTo(b.at.blockIndex);
  if (p != 0) return p;
  final t = a.at.sentenceIndex.compareTo(b.at.sentenceIndex);
  return t != 0 ? t : a.created.compareTo(b.created);
}

/// A title on one line.
String _inline(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

final _structural = RegExp(r'^(#|>|[-+*] |=|\d+[.)] )');

/// A quoted line that would read as Markdown's own (a heading, a list)
/// kept as words.
String _lineStart(String line) => _structural.hasMatch(line) ? '\\$line' : line;

/// A file name from [title], for an export of [what] ("quotes", "journal"):
/// no characters a folder refuses, and .txt for [plain] text, .md for
/// Markdown.
String exportFileName(String title, {String what = 'quotes', bool plain = false}) {
  final clean = title.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  final short = clean.length > 80 ? clean.substring(0, 80).trim() : clean;
  final fallback = '${what[0].toUpperCase()}${what.substring(1)}';
  return '${short.isEmpty ? fallback : short} - $what.${plain ? 'txt' : 'md'}';
}

String _count(int n, String one, String many) => '$n ${n == 1 ? one : many}';

/// Export [books]' quotes and bookmarks (or, with [journal], their
/// journal) as Markdown or plain text, as the reader picks (the format is
/// remembered): saved as a file named after [name] in a folder they pick
/// (remembered too), or copied to paste elsewhere. A book with both quotes
/// and bookmarks asks which go: it starts on [start] (Saved's tab), both
/// when none is given.
Future<void> exportQuotes(
  BuildContext context,
  List<BookQuotes> books, {
  required String name,
  bool journal = false,
  MarkKind? start,
}) async {
  int sum(int Function(BookQuotes b) f) => books.fold<int>(0, (n, b) => n + f(b));
  final quotes = journal ? 0 : sum((b) => b.quotes.length);
  final bookmarks = journal ? 0 : sum((b) => b.bookmarks.length);
  final entries = journal ? sum((b) => b.journal.length) : 0;
  if (journal ? entries == 0 : quotes + bookmarks == 0) {
    showSnack(context, journal ? 'Nothing in the journal to export.' : 'No quotes or bookmarks to export.');
    return;
  }
  final choose = quotes > 0 && bookmarks > 0;
  var what = !choose
      ? (quotes > 0 ? ExportMarks.quotes : ExportMarks.bookmarks)
      : switch (start) {
          MarkKind.quote => ExportMarks.quotes,
          MarkKind.bookmark => ExportMarks.bookmarks,
          null => ExportMarks.both,
        };
  final prefs = ListeningPrefs.loaded ?? ListeningPrefs.memory;
  var plain = prefs.exportPlain;
  final known = prefs.exportFolder;
  String fileName() => exportFileName(name, what: journal ? 'journal' : what.words, plain: plain);
  String counted() => journal
      ? _count(entries, 'journal entry', 'journal entries')
      : [
          if (what.takesQuotes) _count(quotes, 'quote', 'quotes'),
          if (what.takesBookmarks) _count(bookmarks, 'bookmark', 'bookmarks'),
        ].join(' and ');
  final how = await showModalBottomSheet<String>(
    context: context,
    sheetAnimationStyle: sheetMotion(context),
    useSafeArea: true,
    // Two rows of choices above the actions: scrolls on a short screen or
    // with large text, rather than overflowing.
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetHeader('Export', subtitle: counted()),
              if (choose)
                Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.m),
                  child: ChoiceRow<ExportMarks>(
                    options: [for (final w in ExportMarks.values) (w, w.label)],
                    value: what,
                    onChanged: (v) => setSheet(() => what = v),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.m),
                child: ChoiceRow<bool>(
                  options: const [(false, 'Markdown'), (true, 'Plain text')],
                  value: plain,
                  onChanged: (v) => setSheet(() => plain = v),
                ),
              ),
              SheetAction(
                icon: Icons.save_alt_rounded,
                label: known == null ? 'Save as a file' : 'Save to ${known.name}',
                logName: known == null ? null : 'Save to a folder',
                detail: known == null ? 'In a folder on your phone or in Drive' : fileName(),
                onTap: () => Navigator.pop(ctx, 'save'),
              ),
              if (known != null)
                SheetAction(
                  icon: Icons.drive_folder_upload_outlined,
                  label: 'Save to another folder',
                  onTap: () => Navigator.pop(ctx, 'other'),
                ),
              SheetAction(
                icon: Icons.copy_rounded,
                label: 'Copy',
                detail: 'To paste into notes, a document or an email',
                onTap: () => Navigator.pop(ctx, 'copy'),
              ),
              const SizedBox(height: Gap.s),
            ],
          ),
        ),
      ),
    ),
  );
  if (how == null || !context.mounted) return;
  if (plain != prefs.exportPlain) {
    prefs.exportPlain = plain;
    prefs.save();
  }
  final text = exportText(journal ? books : marksOf(books, what), plain: plain);
  final format = plain ? 'plain text' : 'Markdown';
  if (how == 'copy') {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) showSnack(context, 'Copied as $format.');
    return;
  }
  const folders = Folders();
  var folder = how == 'save' ? known : null;
  try {
    folder ??= await folders.pick();
    if (folder == null || !context.mounted) return;
    if (folder.uri != known?.uri) {
      prefs.exportFolder = folder;
      prefs.save();
    }
    final saved = await folders.writeText(folder, fileName(), text, mime: plain ? 'text/plain' : 'text/markdown');
    if (context.mounted) showSnack(context, 'Saved $saved to ${folder.name}.');
  } on PlatformException catch (e) {
    // The folder was taken away (or deleted): asked for again next time.
    if (e.code == 'FOLDER' && prefs.exportFolder?.uri == folder?.uri) {
      prefs.exportFolder = null;
      prefs.save();
    }
    if (context.mounted) showSnack(context, 'Could not save the file: ${e.message ?? e.code}', long: true);
  }
}

/// The Export button of Saved, of a book's page and of the Journal.
class ExportQuotesButton extends StatelessWidget {
  const ExportQuotesButton({super.key, required this.store, this.bookId, this.journal = false, this.start});

  /// The journal's, not the quotes and bookmarks.
  final bool journal;

  final LibraryStore store;

  /// One book's; every book's when null.
  final String? bookId;

  /// Which of quotes and bookmarks the export starts on (Saved's tab); both
  /// when null.
  final MarkKind? start;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Export',
        icon: Icon(Icons.ios_share_rounded, size: 22, color: Skin.inkSoftOn(context)),
        onPressed: () async {
          final books = await quotesToExport(store, bookId: bookId, journal: journal);
          if (!context.mounted) return;
          final name = bookId != null && books.length == 1 ? books.single.title : 'TomeVoice ${_today()}';
          await exportQuotes(context, books, name: name, journal: journal, start: start);
        },
      );

  static String _today() {
    final d = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }
}
