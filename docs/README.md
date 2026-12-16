# TomeVoice — Documentation

An Android reader that reads aloud: EPUB, PDF (scanned ones too, by OCR), DjVu, Word,
Kindle and other formats, photos of pages, web pages, web novels and OPDS catalogues (and,
in 2.12.0, comics and the reader's own audiobooks), in
the phone's own voices or natural voices made on the phone, with more control over the
voice than mainstream readers give, and a reading journal to write in as you go. From
2.0, an optional AI reading companion that works with the reader's own API keys; from
2.9, optional cloud voices on the reader's own keys too, in the Play build as well since 2.13.0. GPL-3.0.

## Where it stands

Android only (Windows is not started). The latest release is **<!-- tv:release -->2.18.0 (16 December 2026)<!-- /tv:release -->**;
what every release changed is in the [changelog](../CHANGELOG.md), and the APKs
are on [Releases](https://github.com/Sayandeep1013/TomeVoice/releases) (Obtainium can
follow them). A separate Google Play build, which leaves out what Play does not allow, has
been public since 16 Dec 2026, at <https://play.google.com/store/apps/details?id=app.tomevoice>
([12](12-roadmap-and-milestones.md#where-it-is-published)). The website,
<https://sayandeep1013.github.io/TomeVoice/>, has every release's notes on its What's new
page. The AI
reading companion (2.0 on) works with API keys the reader brings and no server of ours
([14 — AI Companion](14-ai-companion.md)). What it does not do yet is listed under
[Not built yet](../README.md#not-built-yet), and what is planned in
[12](12-roadmap-and-milestones.md).

What the releases since 1.4.0 added, in short:

- **1.4.1 and 1.4.2:** fixes from daily use; web novels open the chapter asked for, at
  once, and read on past a chapter the site would not give.
- **1.5.0:** a chapter, bookmark or passage picked while a book is listened to is only
  looked at (the voice keeps its place); "..." and commas read as people read them;
  smoother bars and page following; lighter on the battery.
- **1.6.0:** the reading journal and its notebook; the Notebook paper and coloured part
  tabs in Contents; type weight, letter spacing and your own font; replacing a book's
  file; your own chapters for a TXT book; Project Gutenberg's OPDS 2 catalogue and any
  OPDS 2 feed; DjVu books, read by their hidden text.
- **2.0 to 2.2:** the AI reading companion on the reader's own keys: a memory of each
  book, Talk, Who's who, the memory graph, theories; then speaking into the journal,
  series carried on, consent before anything is sent, a log of every call, and reports.
- **2.3 to 2.5:** long jobs that keep going in the background; AI chat, with tools that
  look things up; series memory; a journal for every book; designer themes; sources that
  offer whole books (GitHub build).
- **2.6.x:** scene themes, smooth motion with an Animations switch, the voice log and the
  tap log, twelve more AI providers (nineteen in all), taps that answer the first time,
  and smoother screens and shelves.
- **2.7 and 2.8:** scanned PDFs that open at once, with OCR only to listen, several pages
  at a time; Sketch · chalk, Black rose, Silver dragon and Old tome; a natural voice's
  change of speed heard at once.
- **2.9.x:** light themes and five light scenes; an icon in the theme's colours; cloud
  voices and ElevenLabs on your own key (GitHub build); Vocabulary; Finish by; imports
  and highlights from Kindle, KOReader, Kobo, Play Books and Libby; natural voices that
  keep up on slower phones; Steady 60 Hz.
- **2.10.x:** a paste box; Pictures of pages, made a book and read by OCR; Liquid glass.
- **2.11.0:** find-and-replace rules for the voice with regular expressions, and lines
  passed over in any book; a PDF's own margins, columns and contrast; photos taken in the
  app, pages put in order, pictures shared to TomeVoice; renaming a book; Restore → Add
  brings everything a backup carries; bookmarks and plain text in exports; WAV audio.
- **2.11.1 and 2.11.2:** the glass menu as tall, wide and docked as the plain one;
  Columns in the reader; a PDF's columns drawn row by row; Restore → Add fixes.
- **2.12.0 (3 December):** comics (CBZ, CBR, CBT, CB7) in
  their own reader, read aloud by OCR; audiobooks the reader has, with an M4B's chapters;
  StarDict dictionaries for Look up; old Word `.doc`; OCR for a DjVu with no text layer;
  an AI composer and a new Talk sheet, answers that time out with Ask again; messages
  kept above the player; Premium preview marks, nothing locked.
- **2.13.0 (3 December):** My words, a dictionary of the reader's own; voices on your own
  key in the Play build too; "Tell me about new versions" no longer goes quiet.
- **2.14.0 (6 December):** Thermal, a scene in the colours of the book being read; Liquid
  glass brighter by night; fixes to comics, a HEIC photo shared from Files, the Look up
  sheet, fast natural voices and two-column PDFs.

These documents began as the design written before the first line of code (2026-09-01).
Where the build went another way than the design, a document says so in an **As built**
or status note and keeps the design's reasoning beside it. Each document says which
release it describes: all of them describe 2.12.0 (3 December; what it
added is marked *2.12.0*), except [08](08-platform-windows.md), the
research for a Windows version that is not started.

## The documents

| # | Document | What it answers |
|---|---|---|
| 01 | [Vision & Scope](01-vision-and-scope.md) | What we are building, for whom, explicitly what we are not building, and where it stands |
| 02 | [Architecture](02-architecture.md) | Layers, the two contracts everything hangs off, the pipeline and scheduler as built, each technology choice (comics, audiobooks, dictionaries, Premium marks among them), where the code is |
| 03 | [Document Pipeline](03-document-pipeline.md) | How every format (`.doc` and DjVu drawn for OCR among them), a web page and a web novel's chapter become one readable and speakable model; OCR; a TXT book's own chapters; replacing a book's file; catalogues; the NovelDokusha import; comics and the reader's own audiobooks |
| 04 | [TTS Engine Contract](04-tts-engine-contract.md) | The phone's voices, natural voices, voices on your own key and a book's own narration; word timings; what was measured on the phone; what is not a voice (audiobooks) |
| 05 | [TTS Controls Spec](05-tts-controls-spec.md) | Every knob as specified, and as built: speed, pitch, word gap, pauses, pronunciation, what is skipped; the audiobook player's controls |
| 06 | [Voice Catalog & Licensing](06-voice-catalog-and-licensing.md) | The natural voices on offer, their recordings' licences, and every library's licence (libarchive and the DjVuLibre ports among them) |
| 07 | [Platform: Android](07-platform-android.md) | Background playback (audiobooks too), the media session and browser, foreground services, battery killers, files and what opens in TomeVoice, size, accessibility, the Play build, launcher icons, steady 60 Hz, widgets |
| 08 | [Platform: Windows](08-platform-windows.md) | **Not started.** The research, kept for if it comes |
| 09 | [Challenges & Solutions](09-challenges-and-solutions.md) | **Every known risk**, its severity, the chosen mitigation, and how it turned out |
| 10 | [Decision Log (ADRs)](10-decisions-adr.md) | Every architectural decision, what superseded it, and what to re-check when upstream changes |
| 11 | [Data Model & Storage](11-data-model-and-storage.md) | The files on the phone, writing safely, places, backups (and what they leave out: voices, dictionaries, audiobooks' audio), secret shelves, tags and series, the journal, your own fonts, comics' and audiobooks' files |
| 12 | [Roadmap & Milestones](12-roadmap-and-milestones.md) | What shipped in each release, where it is published, what is next, the owner's comics decisions, what is not planned, and the known limits |
| 13 | [Testing & QA](13-testing-and-qa.md) | What is tested where, the CI jobs and build variants, the emulator job, reproducible builds and the test app, phone checks, and the audio spike's measurements |
| 14 | [AI Companion](14-ai-companion.md) | Released in 2.0, described as of 2.12.0 (the composer, time limits, Ask again). The nineteen providers and the key ring, what is sent, each book's `memory.db`, building and keeping it up, web-novel chapters for it, answering, Who's who and the graph, AI chat, series |

Number 14 is now the AI companion. The documents once numbered 14 to 18 are retired:
the verification log of September 2026, the audio
spike's specification and build log, and the step-back review of v0.4.0 were finished
history, as were the HTML plans for 1.0 and for web novels and the NovelDokusha research;
16 and 18 were working notes, not part of these documents.
What still holds from them is in [03](03-document-pipeline.md),
[04](04-tts-engine-contract.md), [09](09-challenges-and-solutions.md),
[10](10-decisions-adr.md), [12](12-roadmap-and-milestones.md) and
[13](13-testing-and-qa.md); the originals are in git history, as of the tag `v1.4.0`
(`git show v1.4.0:docs/15-spike-audio-engine.md`). `docs/images/` holds the README's
screenshots.

## The five problems that shaped it

There was no blocker that killed the project. There were five that shaped the
architecture, and ignoring any of them would have meant building the wrong thing:

1. **No system TTS engine can control the gap between words.** Neither Android's
   `TextToSpeech` nor Windows' `SpeechSynthesizer` exposes it, so TomeVoice synthesises to
   PCM and owns the audio ([ADR-003](10-decisions-adr.md#adr-003)). *As built:* a gap of 0
   to 500 ms on every voice, measured on the phone's real audio before anything else was
   built.
2. **Neural voices give no word timings.** Highlighting and the word gap both need them
   ([C-13](09-challenges-and-solutions.md#c-13)). *As built:* they are worked out from
   the pauses in the audio, so natural voices are highlighted word by word too, and only a
   long stretch with no pause falls back to the sentence.
3. **The best-sounding open model is too heavy for cheap phones**
   ([C-16](09-challenges-and-solutions.md#c-16)). *As built:* Kokoro is offered only on
   phones with at least 5,200 MB of memory that pass a speed test; Piper voices serve the
   rest, and the phone's own voices are the default.
4. **The open TTS ecosystem is a licensing minefield, defused by choosing GPL-3.0**
   ([ADR-014](10-decisions-adr.md#adr-014)): eSpeak-NG, Piper's engine and GPL DSP
   libraries all became usable. What survived: XTTS is GPL-incompatible, `edge-tts` is an
   unsanctioned endpoint, and every Piper voice has a licence of its own. *As built:* each
   natural voice shows the licence of the recordings it learned from
   ([06](06-voice-catalog-and-licensing.md)).
5. **PDF is not a text format.** It describes ink on a page, and reading order is never
   fully solved ([C-01](09-challenges-and-solutions.md#c-01)). *As built:* PdfBox extracts
   the text, Dart cleans it up for listening, and scanned PDFs are read by OCR on the phone.

DRM'd books (Kindle AZW/KFX, Adobe ADEPT) are out of scope permanently — that is a legal
boundary, not a technical one.

## Verification

The load-bearing claims about other people's APIs, licences and store rules were checked
against primary sources on 2026-09-01 (two were wrong and corrected, one of them the stated
reason for a decision) and on a real phone on 2026-09-02, where one claim checked against
the documentation still turned out wrong. Sources are cited where each claim is made. What
can change upstream, and what rests on it, is in the
[recheck triggers](10-decisions-adr.md#recheck-triggers).

## Decisions already made

| | |
|---|---|
| Licence | **GPL-3.0**, public repository ([ADR-014](10-decisions-adr.md#adr-014)) |
| Framework | Flutter; Android only for now ([ADR-001](10-decisions-adr.md#adr-001)) |
| Toolchain | Dart SDK locally, APKs built in CI ([ADR-016](10-decisions-adr.md#adr-016)) |
| Look | A fashion-magazine type set over the "specimen" ground ([ADR-018](10-decisions-adr.md#adr-018), [ADR-017](10-decisions-adr.md#adr-017)) |
| Natural voices | sherpa-onnx, pinned at 1.13.8: Piper, Kokoro, Kitten ([ADR-006](10-decisions-adr.md#adr-006)) |
| Web novels | LNReader's source plugins in QuickJS; TomeVoice ships no scrapers ([ADR-019](10-decisions-adr.md#adr-019)) |
| Storage | Plain JSON files ([11](11-data-model-and-storage.md)); from 2.0, each book's AI memory is a SQLite file of its own ([14](14-ai-companion.md)) |
| AI | The reader's own keys: nineteen providers by name, or any OpenAI-compatible service, straight from the phone; no model on the phone, no server of ours ([14](14-ai-companion.md)) |
