# 11 — Data Model & Storage

How TomeVoice keeps your library on the phone, as built (not as first planned: the
original plan's SQLite/Drift database, full-text index and migrations were never built;
see git history for that version of this page), as of 2.12.0 (3 December 2026; what it added is marked *2.12.0*).
Everything is plain JSON files, written atomically, with no server and no account. The
one exception came with 2.0: each book's AI memory is a SQLite file of its own (11.9).
What each release added is in the [changelog](../CHANGELOG.md).

## 11.1 Where things live

**The library folder:** the app's external files folder,
`Android/data/<app id>/files/` (`app.tomevoice`, or `app.tomevoice.test` for the test
app). Readable over USB, and what a backup zips. On a phone with no storage outside the
app it is the internal folder below, which is why the backup's skip list (11.5) names
files that normally live there.

```
library.json            the shelf: categories, the default one, and every book's entry (with
                        its tags, its series and number, and a print of its text; see 11.7;
                        a TXT book's chapter rule as "chapters", see 11.8; "scan" for a scan
                        not read by OCR yet and "ocr" with the languages one was read in,
                        see 11.10; 2.11.0: "ownTitle" for a renamed book and a PDF's
                        "columns", see 11.10)
books/<id>/             one folder per book (id: 16 hex digits, or web- and 16 more)
  source.<ext>          the book's own file, as imported (EPUB, PDF, ...); pictures of pages
                        are bound into a PDF first (11.10)
  parsed.json           the book read into TomeVoice's model, {"v": <parse version>, "book": ...}
  cursor.json           the place: {"cursor": {section, block, sentence}, "progress": 0..1,
                        "where": the chapter's name, "at": when it was saved}
  img/                  pictures and covers taken from the book; custom_cover_<time>.*
  novel.json            a web novel: its site, details and chapter list
  ch/                   a web novel's downloaded chapters, <index>.json (ch/orphaned/ for ones
                        its site no longer lists; they come back if it lists them again)
  read.json             a web novel's chapters marked read or unread by hand, by address
  offered.json          a web novel's freshly fetched chapter list kept aside when it looked
                        wrong (every chapter at a new address), for the reader to take
  moving.json           a web novel's move to another source under way (11.3)
  pdf.json              a scan's text as the platform read it (pages and bookmarks), kept for
                        OCR to start from (11.10)
  ocr.json              a scanned PDF's text, read once by OCR, never read again
  memory.db             2.0: the AI companion's memory of the book (SQLite; see 11.9)
  comic.json            since 2.12.0, a comic (source.cbz or source.cbt): its pages' sizes
                        and what its ComicInfo.xml says (11.10)
  comic_view.json       a comic as the reader last showed it: pages or strip, right to left,
                        fit (11.10)
  comic_ocr/<langs>/    a comic's pages as OCR read them, <page>.json, read once (11.10)
  audiobook.json        since 2.12.0, an audiobook: its tracks, chapters and tags (11.10)
  cover.<ext>           an audiobook's cover
  tracks/               an audiobook's audio files; tracks-new/ while they are copied in;
                        never backed up (11.5)
marks.json              quotes (with colour and note) and bookmarks, for every book; "left"
                        on those of a book removed from an open shelf (see 11.6); highlights
                        imported from other apps land here too (11.10); since 2.15.0 the
                        colours red and violet, and "underline": true on an underlined quote
book_folders.json       since 2.15.0: the folders books appear from (uri, name, lostTold)
                        and what was seen in each, by document id (size, modified, added,
                        skipped or failed); backed up. Android's right to read a folder is
                        not, so on another phone each shows Pick again
marks_removed.json      the marks removed on this phone, by id, with their book and when,
                        kept half a year, so sync tells other phones of those and no others
journal.json            the reading journal: every book's entries, newest first (see 11.8)
vocabulary.json         2.9.0: words looked up or kept, to learn (11.10)
fonts/                  the reader's own fonts, .ttf and .otf files as added (see 11.8)
stats.json              each day's listening and reading, the streak goal, and each book's
                        Finish by day (11.10)
prefs.json              listening and reading settings (voice per language and per book,
                        speeds, pauses, page, theme, sync and catalogue settings, which
                        web novels download their new chapters by themselves; see 11.10)
rules.json              reading rules: how words are said (words and, from 2.11.0, regular
                        expressions), lines left out of web novels or passed over in
                        books, and the skip presets chosen (11.10)
tints.json              colours taken from each book's cover
updates.json            web novels' new-chapter checks and their results; chapter counts
                        and new chapters to download that a check with the app closed
                        leaves for the app
downloads.json          the chapter download queue, so it carries on after a restart
keep_alive.json         2.3.0: the long jobs a run left going (downloads, memory builds) to
                        pick up on the next start, and whether the battery hint was given
sync_state.json         what sync last sent and saw (WebDAV, KOReader)
starter.json            what the first-launch shelf has added, so it is never added twice
premium.json            the Play build only: whether Premium was bought, as Google Play last
                        said, and the first day; never backed up
app_update.json         the update check's state; names the APK to install, never backed up
chats/                  2.4.0: AI chats, <id>.json each, and notes.json (11.9)
memory_series.json      2.5.0: the series whose memories are read together (11.9)
memory_series/<id>.db   2.5.0: a series' All books view, made from its books' memories (11.9)
kept-memories/<id>/     2.6.0: the AI memory of a removed book, memory.db and kept.json (11.9)
.restore-journal.json   a library being replaced, until the swap is settled
.restore-report.txt     what the last restore did, shown once
incoming/<uuid>/<name>  a file picked or opened from another app, while it is imported;
                        swept after an hour if a crash left it
voices/                 downloaded natural voices (a 25 to 334 MB download each), each in a
                        folder with speed-test.txt (what the speed test measured on this
                        phone, 2.6.2); never backed up
ocr/                    never backed up: tessdata/ (OCR language data, downloaded on
                        request), languages.json (the languages picked last), and jobs/<id>/
                        (2.7.0: a scan being read; 11.10)
dictionaries/           since 2.12.0: StarDict dictionaries the reader added, a folder
                        each; never backed up (11.10)
dictionaries.json       the list of them, in order, and which are on; since 2.13.0 also
                        My words' place and switch (`myWords`); backed up
my_words.json           since 2.13.0: My words, the reader's own words and meanings;
                        backed up (11.10)
```

**Internal storage** (`filesDir`, which no other app can read):

```
sources/                web-novel sources: repos.json (the lists), installed.json,
                        plugins/<id>.js (code, checked by SHA-256 at install and on load),
                        storage-<id>.json (each plugin's own settings), cookies per plugin,
                        index-*.json (cached lists), moved.json, restored.json,
                        browser-hosts.json, lists-checked.json, agent.txt
errors.jsonl            the local error log (about 50 entries), scrubbed of titles and paths;
                        errors.exits, when it last asked Android how runs ended
voice-log.jsonl         2.6.1: the voice log (About > Voice log; off unless voice-log.on is
                        there): timings, engine errors and voices, a sentence only as its
                        length and alphabet; last 4000 notes; shared by the reader as a text
                        file; never in a backup
tap-log.jsonl           2.6.4: the tap log (About > Tap log; off unless tap-log.on is there):
                        each tap's place in dp, how long held, the app's own button under it
                        (by its name, or a plain name for the reader's own words) and whether
                        it answered, stuck frames; last 3000 notes; shared as a text file;
                        never in a backup
.secrets.json           catalogue and sync passwords, this phone's sync id and, from 2.0,
                        the AI keys, and from 2.9.0 the voice services' keys; never backed up
                        (builds before 1.4 kept it in the library folder, and moved it here
                        the first time it was read)
.ai_usage.json          2.0: each AI key's calls and tokens per day, thirty days kept
.ai_log.json            2.2.0: What was sent, the last 300 calls to the AI
elevenlabs/             2.9.0: ElevenLabs sentences as made, <hash>.pcm and <hash>.json
                        (11.10)
cloud_voices/           2.9.0: the same for OpenAI, Google Cloud and Azure (11.10)
elevenlabs_voices.json  the account's voices, as last listed
cloud_voices_<service>.json
                        each cloud service's voices, as last listed
```

**Android's own preferences** (`SharedPreferences`), for Kotlin that must know
something before Dart runs: `display_rate` (Steady 60 Hz, so a window is set to 60 Hz
before its first frame), `memory_builds` and `novel_checks` (the Dart entry point the
background workers start), `widgets` (the book each widget shows). Which launcher icon
shows is not a file: it is whichever `activity-alias` is enabled (`LauncherIcon.kt`).

The `cache/tts` folder holds the voice's sentence audio while it is read; it is emptied
when the voice engine starts. `cache/share` holds what is being shared to another app
(a quote card, an update to install), and `cache/camera` (2.11.0) the photos of pages the
camera app writes for a book being made, deleted once it is made or given up; these are
the only folders `ShareProvider` serves, and `cache/camera` the only one written through
it.

## 11.2 The book model

`packages/tomevoice_document`: a **Book** has **Sections** (chapters), a section has
**Blocks** (paragraphs, headings, footnotes, captions, pictures), a block has
**Sentences**. A sentence can hold stretches shown but not spoken (footnote markers),
and hints for how a voice should say something. **ReadingLayout** flattens a book into
the units the voice reads, in order; with `displayOnly`, footnotes and captions are
laid out where they stand without being spoken (unless the reader turns on Read notes
aloud).

A place (**ReadingCursor**) is section, block and sentence numbers. Opening a book
turns it into a unit with `unitForCursor`.

## 11.3 Writing safely

- **One write at a time per file, never half-written.** `writeSafely` writes a temp
  file beside the target (its name salted per engine) and renames it over the target.
  A crash leaves the old file or the new one, never a mix. Every JSON file above goes
  through it, the newer ones too (vocabulary, stats, chats, series, OCR jobs, the
  keep-alive's state, the logs when they are cut to their last notes).
- **The shelf's index is read once and kept in memory** (`LibraryStore`); every change
  is applied to that copy in one step and written out. Before a change it checks
  `library.json`'s time and size against the last read or write: another engine (a
  book read with no screen, the closed-app chapter check) that wrote it in between
  makes it read the file again first, so neither writes over the other's books. Places
  this copy holds and has not written yet (11.4) are laid back over what it reads,
  unless the other engine saved a later one.
- **library.json is written as it always was** (pretty-printed, read over USB and by the
  widgets and Android Auto), but each book's part is encoded once and kept with its
  entry (`index_file.dart`): a write encodes only the books that changed since the last,
  and a large index's parts are made on a background isolate once it is read.
- **Damaged files are kept aside, not written over.** An unreadable `library.json`
  becomes `library.json.broken`; an entry of the wrong shape is passed over and a copy
  of the file kept.
- **One engine writes the library at a time.** The check for new chapters made with the
  app closed starts an engine of its own only while the app's is down; while it is up
  (TomeVoice open, left in the background, or reading with no screen), the worker asks
  that engine to check instead (SourcesBridge's "runCheck") and posts what it found. The
  check's own engine writes no `library.json`, stops before each write once the app
  opens (its leftovers wait in `updates.json`), and the app waits for it to end.
- **Nothing is changed while a restore runs** (2.9.2): a change asked for then says "A
  restore is running. Try again when it finishes." instead of failing later, and a
  new-chapter check running then stops quietly.
- **A web novel moved to another source** has its new folder made whole first (each
  download moved to its chapter's place there, one that matches none to `ch/orphaned/`),
  then its entry swapped in one write; the old folder goes last. `moving.json` in the
  old folder names every file's way while it happens, so a move that stopped part way
  is put back on the next start.

## 11.4 Places

- `cursor.json` holds a book's place and is what a book opens at (`cursorFor`);
  `library.json` keeps a copy for the shelf, History, sync, the widgets and Android Auto
  (where you are, progress, when). Before 1.4.0 the place was saved about once a
  sentence while listening, and each save wrote the whole index again on the UI thread.
  Since 1.5.0 the voice saves its place every half minute while it reads on, and within
  a second and a half when it pauses, stops or moves into another chapter
  (`readingSaveEvery`, `listening_session.dart`).
- **Now `saveCursor`** writes `cursor.json` at once, every time, and the copy of the index
  in memory, which every page reads. `library.json` takes the first place in a while at
  once; places saved within five seconds of it wait and are written together at the end
  of that window (`placeWindow`). They are written at once when reading pauses (every
  player's pause), a screen is left (the app's navigator), the app is put away, before a
  backup, and before a restore adds to the library.
- **No place is lost if the app is stopped in between:** the place is in `cursor.json`,
  and the next run, on first reading the index, takes in every `cursor.json` written
  after `library.json` whose own time is later than the entry's (a large library is
  looked through on a background isolate). An older build's `cursor.json`, with no time
  in it, is taken only when it holds another place, and never moves a book up the shelf.
- Measured with a synthetic library of 1,000 books (750 KB `library.json`) on a desktop
  in the tests' debug mode (`app/test/place_writes_test.dart`): a saved place kept the UI
  thread busy for a median 22.9 ms before and 2.1 ms after; forty of them, 918 ms
  before, 90 ms after plus 8.6 ms to write them together. Encoding the index: 14.6 ms
  for every entry, 3.1 ms with one changed. Other runs, on a busier machine, moved every
  number but kept about a tenth. On a phone (AOT, slower storage) the proportions
  should hold; the absolute numbers are still to be taken there.
- **Books read again.** When reading improves, stored books are parsed again from their
  own file the next time they are opened: `_parsedVersion` in `library_store.dart` (in
  `parsed.json`'s `"v"`), and for PDFs `pdfParserVersion` (stored on the entry), since a
  PDF's text needs the platform. The place is carried across by the sentence's own
  words (`relocateCursor`), so a re-read book opens where you were. A scan made again
  from what OCR read reads aloud from the page the reader was on.

## 11.5 Backup and restore

- **A backup** is one zip of the library folder, `manifest.json` first, streamed so a
  large library never sits in memory (`LibraryBackup.kt`). Left out: imports in flight
  (`incoming/`), temp files, every dot-file at the top (`.restore-journal.json` and the
  like), cached source lists, site cookies, and downloaded chapters unless chosen. Also
  left out is what is this phone's own, one list kept in two places that a test checks
  match (`KEPT_ON_PHONE` in `LibraryBackup.kt`, `keptOnPhone` in `backup.dart`):
  `voices/` (natural voices), `ocr/` (OCR data, and a scan still being read: its text
  goes with its book once made), `app_update.json`, the error log and `errors.exits`,
  and the voice log and tap log with their `.on` flags, and since 2.11.0 `elevenlabs/`
  and `cloud_voices/` (the own-key voices' kept sentences, up to 400 MB each). Backups
  have left out the tap log since 2.9.2, as a restore always did, and since 2.11.0
  `memory_series/` too: a series' All books view is made again each time it is opened.
  After 2.11.2 the list has `dictionaries/` too (the StarDict files; `dictionaries.json`,
  the list of them, is backed up). The logs and keys live in internal storage,
  so they are named only for a phone whose library is there too. The web-novel sources'
  lists, installed list and settings are added from internal storage. A backup holding a
  secret shelf says so before it is made.
- **Inside a book's folder** (2.12.0) a second list, kept the same way
  (`KEPT_IN_BOOKS` in `LibraryBackup.kt`, `keptInBooks` in `backup.dart`, checked by
  `backup_test.dart`), leaves out an audiobook's `tracks/` and `tracks-new/`: its audio,
  which can be gigabytes, so a backup, an automatic one above all, stays small. The
  audiobook's `audiobook.json`, cover, place, name and shelf are backed up. Restored on a
  phone without the files, it says "Audio files not on this phone: add them again"; the
  same files added again are the same book, its place kept
  ([ADR-031](10-decisions-adr.md#adr-031)). The restore screen warns: "Natural voices,
  OCR languages and dictionaries stay on this phone."
- So a backup carries the books (with their AI memories), places, marks, the journal,
  vocabulary, stats with Finish by days, settings, reading rules, own fonts, AI chats and
  their notes, series, and the memories kept from removed books. It never carries a key
  or password (`.secrets.json`), the AI's use and log, or the own-key voices' kept
  sentences: those are in internal storage.
- **Restore** unpacks into a staging folder and checks every entry, then either **adds**
  or **replaces**.
  - **Add** brings the books you lack; for books in both, the further place, both
    phones' tags, this phone's series unless it has none (then the backup's), a print
    of the text from whichever has one, the backup's AI memory when this phone has
    none (a memory here is never replaced), and a name the reader gave it (this
    phone's, else the backup's). Quotes and bookmarks, stats days (the larger of each
    figure for a day on both) and reading rules are merged, memories kept from removed
    books are added, and the backup's settings only if asked. Since 2.11.0 Add also
    merges what only Replace brought before (`backup.dart`):
    - journal entries not here, by id, and one here that was changed there later, the
      whole kept newest first (entries of books not in the library too);
    - Vocabulary words: a word not here comes as it is; a word on both (whatever its
      capitals) keeps this phone's review state (its box, when it is due, whether it is
      learnt) and gains the places it was met there, a meaning if it has none here, and
      the earlier date it was kept;
    - AI chats (`chats/`, a file each): one not here comes, one on both is the
      backup's when it was said in there later; the AI's notes about the reader come
      too, each once;
    - memory series: a series on both gains the books it has there and lacks here, each
      after the book it follows there; a series not here comes with those of its books
      in no series here, when two or more are left (a book stays in its series here);
    - Finish by days, for books that have none here.
  - **Replace** is a journaled swap that a crash can finish or undo. This phone's
    voices, OCR data, update choice and logs stay. Since 2.6.0 it also keeps what the
    backup lacks and says so before the reader confirms: books on a secret shelf,
    downloaded chapters of web novels in the backup, and the memories kept from removed
    books, when the backup has none. After 2.11.2 it keeps the audio files of the
    audiobooks in both, and the dictionaries, which stay on the phone.
  - Restored sources are installed again from their lists; plugin code inside a backup
    is never run. Since 2.11.2 Add takes the backup's sources into the store the app
    reads (`SourceStore.takeIn`, chosen by `SourceStore.inUse`), counting only those
    neither installed nor already waiting to be, so a second Add of the same backup adds
    none; before, it merged them into a folder the app no longer read and counted them
    every time. Add also counts the AI's notes about the reader (`AddReport.notes`).
- **Automatic backups** write the same zip into a folder the reader picked, daily or
  weekly, keeping the newest five.
- **Android's own backup** (2.5.0, `data_extraction_rules.xml`, and `backup_rules.xml`
  for Android 11 and older): its cloud backup takes nothing past 25 MB, so it is given only
  the small files that bring a reinstall back to where it was, each named in the list:
  `prefs.json` (settings and catalogues), `journal.json`, `marks.json`, `stats.json`,
  `chats/`, `memory_series.json`, since 2.11.0 `vocabulary.json` and `rules.json`, and the
  sources' lists, installed list and plugins. Not the books: those come back from
  TomeVoice's own backup. A phone-to-phone transfer has no such cap and takes everything
  but `.secrets.json`, `.ai_usage.json`, `.ai_log.json` and the sources' cookies, and since
  2.11.0 but the caches: `elevenlabs/`, `cloud_voices/`, `memory_series/`, `incoming/` and
  `.restore/`, each left out both in the phone's storage for the app and in the app's own
  storage. Audiobooks' audio and dictionaries are not left out of a phone-to-phone
  transfer.

## 11.6 Secret shelves

A category can be secret. Its books are left out of everything shown (shelves, search,
Saved, stats, widgets, the media session, Android Auto) until it is opened with the
phone's lock, and it shuts again when the app is left. Removing a book from a secret
shelf removes its quotes and bookmarks with it. Notifications (new chapters, downloads)
never name a novel on a secret shelf, open or not, as they stay once the app is left;
exporting one as an EPUB asks for the lock first, and the NovelUpdates link is not
offered for one while the shelf is shut. A word looked up in a secret book is never
kept in Vocabulary, which anyone with the phone can open. Automatic backups leave a
secret shelf out unless the reader says otherwise.

- **Tags, series, filters and copies** are worked out from the books a page is given,
  which leave a shut shelf's out: no tag, series, format, language or count of its books
  is offered, a filter on one of its tags is dropped, a tag typed never takes its
  spelling from one of its books, renaming or removing a tag leaves its books' alone, and
  a book added that looks like one of its books is not named as a copy.
- **Quotes of removed books.** Before 1.4 a secret book's quotes stayed when it was
  removed, and they cannot be told from any other removed book's. So with a secret shelf
  shut, Saved and quote exports leave out the marks of every book no longer in the
  library, except those known to have left from an open shelf: from now on a removed
  open book's marks are stamped `left`. With the shelf open, or no secret shelf at all,
  they all show, and Saved offers to clear them together (Undo brings them back); with it
  shut it offers only those it shows. Hiding them is the safe side: a reader with a secret
  shelf sees an old removed book's quotes once the shelf is open, where showing them shut
  could put a secret line on screen.

## 11.7 Tags, series and copies

- **Tags** (`tags` on an entry): as many as a book needs, each once (case and spacing do
  not make another), set on its page, on several selected books, renamed or removed from
  the filter. **A series** (`series`, `seriesIndex`) comes from an EPUB's
  `calibre:series` or EPUB 3 `belongs-to-collection`, an FB2's `sequence`, or a title that
  names one ("A Song of Ice and Fire 3", "Mistborn, Book Two", "Leviathan Wakes (The
  Expanse #1)"; not "Fahrenheit 451"); `series: ""` is a book the reader took out of one,
  not looked for again. An entry with no `series` key (written before) has its title
  asked when it is read.
- **Orders and filters:** Sort by Author (family names, "Le Guin", "de la Mare"), by
  Series (each in its order), as well as the earlier ones; a series stands in its order
  under every sort. The View menu's Filter narrows every shelf to progress (not
  started, in progress, finished), format, language, tag and series; it is not kept past
  the app's closing.
- **Copies:** a print of each book's text (`print`: the 16 smallest hashes of its runs
  of five words, as base64; `text_print.dart`) is made on import, and on the first
  opening for a book imported before. Two books are offered as copies when their prints
  are alike, or their titles and authors are the same and their prints do not say they
  differ (two volumes of a series never are). Offered after an import and from Find
  duplicates; a copy is only ever removed by the reader.

## 11.8 The journal, own fonts and a book's chapters (1.6.0)

- **The journal** (`journal.json`, `journal.dart`): one list of entries for every book,
  newest first, written whole and atomically on each change; an unreadable file is kept
  aside as `journal.json.broken`. An entry has an `id`, its book (`book`) and the title
  it had then, when it was written (`created`) and last changed (`edited`), its
  `answers` (each the question as it was asked then, `q`, a `pick` tapped and the
  `text` written) or a free `page`, and a `stamp`: the place in the book (a
  `ReadingCursor`), the chapter's index, and the number and title it went by, with the
  chapter writing began in (`from`) when the voice read on meanwhile. The questions the
  reader set are kept in `prefs.json` (`journalQuestions`; TomeVoice's own when there are
  none), with whether the journal opens as a notebook (`journalNotebook`), whether it
  offers to write at a chapter's end (`journalAsk`, off by default) and whether it asks
  its questions aloud there (`journalInterview`, Interview me, 2.2.0). Since 2.5.0 a web
  novel has a journal too, and an entry can be about any chapter of a book, picked from
  its list.
- The journal sits at the library's root, so a backup carries it. While a secret shelf
  is shut its books' entries are not shown; removing a book from a secret shelf removes
  its entries, and a book removed from an open shelf keeps them. When a book's file is
  replaced or a web novel moves to another source, its entries move with it, each to
  where its sentence is in the new text (`rebook`).
- **Own fonts** (`own_fonts.dart`): a `.ttf` or `.otf` file the reader adds is copied
  into the library's `fonts/` folder, so a backup carries it, and loaded from its bytes
  by Flutter's `FontLoader`, each file under a family name of its own. The one in use is
  named in `prefs.json` (`ownFont`).
- **A TXT book's chapter rule** is kept on its entry in `library.json` as `chapters`:
  `{"kind": "lines", "pattern": ..., "regex": true}` or `{"kind": "words", "words": n}`;
  no key means TomeVoice's own chapters ([03 §3.5](03-document-pipeline.md#35-other-formats)).
- **Replacing a book's file** imports the new file as a book, moves the old one's
  quotes, bookmarks, journal entries, voices and reading rules to it (each place found
  again by its sentence), gives it the old one's place and shelf, and removes the old
  file ([03 §3.9](03-document-pipeline.md#39-indexing-and-caching)). Since 2.1.0 its AI
  memory goes with it too, and chapters whose text changed are read again.

## 11.9 The AI companion's files (2.0)

The AI reading companion (2.0 and after) adds these to what is kept;
[14](14-ai-companion.md) describes them in full (its 14.10 lists them together).

- **`books/<id>/memory.db`**: one SQLite file per book, made the first time the reader
  builds its memory or sets one of the book's AI settings, through the `sqlite3`
  package with FTS5. It holds the word index, each chapter's notes, the graph (entities
  and their names, events, facts and relations over time, threads, reveals, quotes), the
  story so far, the reader's theories, meaning-search vectors, and the book's AI
  settings (spoiler guard, "I've read up to", paused, kept away from the AI, the series
  it follows on from). Every row made from the text carries its
  chapter, and most their sentence. Its schema version is SQLite's `user_version`,
  upgraded in one transaction when it is opened. It uses the `DELETE` journal mode, so
  it is one file with nothing beside it: it is in the book's folder, so a backup carries
  it; **Forget this memory** deletes it. It is not JSON, so it is not written by
  `writeSafely`; each batch the Builder merges is one transaction instead.
- **`kept-memories/<id>/`** (2.6.0): removing a book keeps its memory unless the reader
  ticks "Also delete its book memory". The memory is moved out of the book's folder
  into a folder named by the book's id, with `kept.json` (`title`, `author`, how many
  `chapters` it was built to, `keptAt`). A book's id comes from its content (a web
  novel's, from its site and address), so the same book added again has the same id
  and its memory is moved back. Listed under Book memories, From removed books; carried
  by backups.
- **The keys** are in `.secrets.json` (internal storage), as one JSON value under
  `ai.ring`: each key's provider, name, address, secret and model per job, each job's
  order of keys, each key's daily token limit (`dailyCap`, 2.1.0), which keys are
  resting (until when) or refused, and whether the reader has agreed to what is sent
  (2.2.0). Never in a backup; a library restored on another phone asks for its keys
  again.
- **`.ai_usage.json`** (internal storage, beside the secrets): per key, per day, the
  calls, input tokens and output tokens; thirty days kept, written at most every two
  seconds. Only a guide: lost, it starts again. **`.ai_log.json`** beside it (2.2.0):
  What was sent, the last 300 calls (when, for which job, which provider and model,
  which book, tokens in and out). Neither is backed up.
- **Talks** are journal entries (`journal.json`) with a `talk` list of lines, each
  `{"by": "me" or "ai", "text": ...}`, instead of answers or a page.
- **AI chats** (2.4.0): one file a chat, `chats/<id>.json`, beside the library, and the
  notes the AI keeps about the reader in `chats/notes.json`. A chat about one book is
  also kept in that book's journal. Carried by backups and by Android's own.
- **Series** (2.5.0): `memory_series.json` beside the library (each series' id, name and
  books in order), carried by backups and by Android's own. Each series' All books view
  is a read-only memory made from its books' own in `memory_series/<id>.db`, made again
  when one of them changes.
- **The AI settings** are in `prefs.json`. The ones a reader is likely to look for:
  `talkAloud` (answers said aloud; `aiSpeak` in the code), `aiLength`, `aiRecapDays`,
  `aiOwnKnowledge`, `aiBackground`, `aiBackgroundWifi`, `aiBackgroundCharging`,
  `aiKeepTalks`, `aiUseJournal`, `aiGuardNew` (the spoiler guard for new memories),
  `aiAutoNew` (new chapters build by themselves, 2.6.2), `aiChatRemember` and
  `aiChatPast` (AI chat's notes and its look into earlier chats).

## 11.10 What came after 2.0

Files and keys added from 2.1 to 2.11.0, each where it is read; those added after
2.11.2 follow at the end.

- **Scans** (2.7.0). A PDF whose pages are pictures is stored at once with `scan: true`
  on its entry, a `parsed.json` of its pages only (`scanPagesBook`), and `pdf.json`: the
  platform's text of the PDF, pages with text keeping theirs, its bookmarks its
  chapters. OCR is a job in `ocr/jobs/<id>/` (the id is the book's): `job.json` (its
  name, which pages, the languages such as "ben+eng", when, any error), `pdf.json`,
  `source.pdf` only for a scan that is not a book in the library (a refused import's
  file; a book's own file stays in its folder), and `pages/<n>.txt`, written by
  `Ocr.kt` the moment each page is read. Whatever stops the reading (Stop, the app or
  phone killed), it goes on from the first page without a file. Once every page is read, the book is made again from that text,
  its `ocr.json` written and `pdf.json` removed, `scan` dropped and `ocr` set to the
  languages. `ocr/` is never
  backed up; the finished text is, with its book.
- **Pictures of pages** (2.10.0). The pictures are bound by `ImagesPdf.kt` into one
  PDF, a page each, and that PDF is what is kept as `source.pdf`; the pictures
  themselves are not kept (photos taken in the app wait in `cache/camera` until then,
  2.11.0). From there it is a scan like any other.
- **Reading rules** (`rules.json`, `reading_rules.dart`): `{"say": [...], "skip": [...],
  "presets": {"every": ..., "books": {<book id>: ...}}}`. A `say` rule is `from`, `to`,
  optional `book` (none: every book) and, since 2.11.0, optional `"regex": true`, when
  `from` is a regular expression and `to` may hold `$1`, `$2`; the list's order is the
  patterns' order of trying. A `skip` rule is `text` with `plugin` (one web-novel site;
  none: every site), or since 2.11.0 `book` (one book) or `"books": true` (every book),
  which the voice passes over in books instead of leaving out of a site's chapters; a rule
  from before has neither and is a site rule. A pronunciation list shared as a file
  (`pronunciation_list.dart`) carries patterns under `patterns`
  (`[{"pattern": ..., "say": ...}]`, at most 200), apart from its words, so an older
  TomeVoice leaves them out rather than take a pattern for a word.
- **A book's own name** (2.11.0, Rename). The entry's `title` is the name shown
  everywhere; once renamed, `ownTitle` holds the book's own title, from its file or
  source. Importing it again, OCR or a replaced file writes the new making's title to
  `ownTitle` and keeps the name (`namedAs`); going back to the book's own title drops
  `ownTitle`. The book's file is never changed.
- **A PDF's columns** (2.11.0): `columns` on its entry, `one` or `two`, absent for
  Automatic (`PdfColumns`). Changing it sets the entry's `pdfParser` to 0, so the text is
  read again from the file (11.4 carries the place).
- **A book's real pages** (2.11.0, `pdf_look.dart`): `pdfLookByBook` in `prefs.json`,
  book id to `{"margins": "off" | "auto" | "own", "own": {"l", "t", "r", "b",
  "mirror"}, "contrast": 0..1}`, each part only when set; a book with nothing of its own
  is not kept, and follows `pdfCrop` (the last Whole or Cut chosen for any book). The own
  margins are fractions of the page's width or height, at most 0.4 a side and 0.75 for
  two facing sides. Being in `prefs.json`, they go with backups.
- **Vocabulary** (2.9.0, `vocabulary.dart`): `vocabulary.json` at the library's root,
  `{"words": [...]}`, each with the `word`, where it was `seen` (its book's id and
  title, the sentence, the place as a `ReadingCursor`, and when; the last five places),
  when it was `added`, the reader's own `meaning`, and for review its `box`, when it is
  next `due` and whether it is `learnt`. A word known comes back after 1, 3, 7, 14 and
  then 30 days; one not known, the next day. Carried by backups.
- **Stats and Finish by** (`stats.dart`): `stats.json` holds `days`, keyed by date,
  each with time listened (`listen`) and read (`read`) in ms, `words` heard, `chapters`
  finished and time per book (`books`); `goalMinutes`, the streak goal; and since 2.9.0
  `finishBy`, book id to the day to finish it by ("2026-12-15"). A day starts at 4 am
  (2.6.0), so a late night counts with the day before. Carried by backups, and by
  Android's own.
- **Highlights from other apps** (2.9.0, 2.9.2; `highlight_import.dart`) are not kept
  apart: each becomes a quote in `marks.json`, in the library's book of that title, at
  the sentence whose words it has. One whose book or words are not found is counted
  and left out. Since 2.15.0 (`reader_backup_import.dart`), ReadEra's and Moon+
  Reader's backups bring bookmarks and places too. A place is taken only when it is
  further on, the same rule as restore's Add (11.5). A highlight whose words are in the
  book more than once is put at the one nearest where the other app says it was, its
  letter count corrected by the highlights found only once.
- **Voices on the reader's own key** (2.9.0; in the Play build too since 2.13.0). The keys are in
  `.secrets.json`: `elevenlabs.key` and `elevenlabs.model`, `cloud.<service>.key` for
  `openai`, `google` and `azure`, with `cloud.azure.region`, `cloud.openai.model` and
  `cloud.openai.style`. A book's voice is named in `prefs.json` as any voice is, as
  `eleven:<voice id>` or `cloud:<service>:<voice>`. Each sentence is made once at normal
  speed and kept in internal storage, in `elevenlabs/` or `cloud_voices/`, as
  `<hash>.pcm` (16-bit PCM) and `<hash>.json` (its word timings); the hash is of the
  voice, the model and the text. Heard again, at any speed, nothing more is paid. Each
  folder keeps at most 400 MB, and the sentences heard least lately go first. The voice
  lists are kept as `elevenlabs_voices.json` and `cloud_voices_<service>.json`.
- **Logs to share**: the voice log (2.6.1) and the tap log (2.6.4) are described in
  11.1. Both are on `note_log.dart`: off unless a flag file (`voice-log.on`,
  `tap-log.on`) is there; on, notes gather in memory and are added to the file a few
  seconds later, and the file is cut to its last notes now and then.
- **Long jobs** (2.3.0): `keep_alive.json` names the jobs a run left going, so
  downloads and memory builds pick up on the next start and say so, and whether the
  one-time battery hint was given.
- **Settings in `prefs.json`** added since 1.6.0 that change what the app does on the
  phone: `palette` (the theme, a scene among them; `paper` by default since 2.9.0),
  `animations`, `sceneOnPage` (a scene's painting behind the page, 2.8.0),
  `glassControls` (liquid glass on any theme's controls, 2.10.0), `iconFollowsTheme`
  (on unless turned off, 2.9.0), `steady60` (also kept by `DisplayRate.kt`, 2.9.2),
  `pausesFollowSpeed` (shorter pauses when faster, 2.6.0), `downloadPace`,
  `checkCharging` and `checkStartedOnly` (2.2.0 and 2.1.0, for web novels),
  `exportPlain` (quotes, bookmarks and the journal last exported as plain text rather
  than Markdown, 2.11.0; `exportFolder` is where they went), and the AI's (11.9).

Added in 2.12.0 (3 December):

- **Comics** ([03 §3.11](03-document-pipeline.md#311-comics-after-2112)). The entry's
  `source` is `comic`, its file `source.cbz` or `source.cbt` (a RAR or 7-Zip repacked into
  a CBZ first) and its cover in `img/`. Its `parsed.json` holds the pages only, one block
  each, which is what the place counts. `comic.json` keeps each page's size and what
  `ComicInfo.xml` says (series, number, writer, language, right to left, long strip), made
  again when the format moves on; `comic_view.json` keeps `mode` (pages or strip), `rtl`
  and `fit`, each only once the reader has chosen it; `comic_ocr/<languages>/<page>.json`
  keeps the lines OCR read on a page, so a page is read once. They
  are backed up with the book.
- **Audiobooks** ([03 §3.12](03-document-pipeline.md#312-audiobooks-the-reader-has-after-2112)).
  The entry's `source` is `audiobook`. `audiobook.json` (`"v": 1`) holds the title,
  authors, `tracks` (each its `file` in `tracks/`, its `name` and its length in `ms`) and
  `chapters` (each its `title`, its `track` and its start in `ms`). The place is the usual cursor, read as the
  track (`section`) and the milliseconds into it (`block`). Listening minutes count in
  `stats.json` as a voice's do. The audio in `tracks/` is never backed up (11.5).
- **Dictionaries** (`dictionary/`). `dictionaries/<id>/` holds one StarDict dictionary's
  files as added; `dictionaries.json`, `{"dictionaries": [...]}`, lists them in the order
  they are asked, each `{"id", "name", "words", "on"}`. The files stay on the phone; the
  list is backed up, so a new phone shows what to add again. A meaning kept from the
  look-up sheet goes into Vocabulary as any word does.
- **My words** (since 2.13.0, `dictionary/my_words.dart`). The reader's own dictionary:
  `my_words.json` at the library's root, each word with its meaning, written atomically as
  `vocabulary.json` is (a file that cannot be read is set aside as `.broken`). Its place
  in the order and its switch are `myWords: {at, on}` in `dictionaries.json`, beside the
  StarDict list, so an older TomeVoice reading a newer backup sees no missing dictionary.
  It is found by the same word forms as Look up ("running" finds "run"). It is backed up:
  Restore → Add puts a word that is not here, and under a word both have, the backup's
  meaning if it says something different, once; Replace takes the backup's.
- **A DjVu drawn for OCR** ([03 §3.5](03-document-pipeline.md#35-other-formats)). It is
  kept as the PDF drawn from it (`source.pdf`, a scan as above), under the DjVu's own id,
  with `drawnFrom: "djvu"` on its entry so the shelf and the reader say DJVU.
- **A `.doc`** is kept as its own file (`source.doc`) and read like any other book.

- **The book being read, laid out ahead** (2.15.0). `LibraryStore.layOutAhead` lays out
  the current book 800 ms after the shelf shows and keeps it in the two-place layout
  cache, so Continue or Play needs no parse; an open meanwhile waits for that run.
