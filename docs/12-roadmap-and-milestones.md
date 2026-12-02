# 12 — Roadmap & Milestones

Where TomeVoice stands and what comes next, as of 2.11.2 (2 December 2026). The original
plan (a 28-week, two-platform roadmap, Android and Windows, phases 0 to 6) is in this file's
git history; the plan for web novels and the new look (`docs/roadmap.html`) and the road
to 1.0 (`docs/road-to-1.0.html`), both of 23 October, are at the tag `v1.4.0`. What
actually shipped is in the [changelog](../CHANGELOG.md).

## Shipped

0.2 to 1.4.0, between 22 and 31 October 2026, Android only: the reader, the owned audio
pipeline, system and natural voices, eleven formats, web novels, widgets, stats, secret
shelves and backups; with 1.3.0 the fixes from a full review of the app on 30 October
(its market notes are kept privately); and with 1.4.0 everything that review asked
for and every idea it listed that was chosen, from saving as audio, a voice for each
character and an EPUB's own narration to sync, OCR, organising the library, reader
comforts and your own colours.

Before 1.4.0 went out, a second review of all its new code found 47 problems; all were
fixed, and an emulator crash in the reader (a fade drawn through a following layer) was
found on CI and fixed.

1.4.1 (31 October) and 1.4.2 (18 November) fixed what the first weeks of daily use
found: web novels opening the chapter asked for, at once, and reading on past a chapter
the site would not give. 1.5.0 (18 November) made a chapter picked while a book is
listened to only looked at, read "..." and commas as people do, and was smoother and
lighter on the battery.

From 1.6.0 on, one or two lines a release. The [changelog](../CHANGELOG.md) has the
details of each.

| Release | Date | What it brought |
|---|---|---|
| 1.6.0 | 18 Nov | The reading journal and its notebook; the Notebook paper and coloured part tabs in Contents; type weight, letter spacing and your own font; replacing a book's file; your own chapters for a TXT book; OPDS 2 catalogues; DjVu books, read by their hidden text |
| 2.0.0 | 19 Nov | The AI reading companion, on the reader's own keys: a memory of each book, Talk, Explain this, Who's who, the memory graph, theories, Previously… ([14](14-ai-companion.md)) |
| 2.1.0 | 20 Nov | Speaking into the journal; a series' memory carried on to the next book; Threads, Chapter by chapter, Find where…; a daily token limit per key; a guide to the AI |
| 2.2.0 | 20 Nov | The AI asks first (consent), shows every call it made, and takes reports; Interview me at a chapter's end; undo for merges; download speed and checks only while charging; a privacy page |
| 2.3.0 | 21 Nov | A book's Memory page made for everyday use; a clearer graph; chapter downloads, memory building and voice downloads keep going in the background; AgentRouter |
| 2.4.0 to 2.4.2 | 21 Nov | AI chat, with tools that look things up; a shorter, grouped menu; Bengali and older phones: no wrong-language voice, no endless retries; 100milionseek; deleting a chat takes only what it made; memories show again after opening AI chat |
| 2.5.0 | 23 Nov | Series memory; a journal for every book, web novels too; a calmer AI chat; a new graph; designer themes; sources that offer whole books (GitHub build only) |
| 2.6.0 | 23 Nov | Scene themes (Dungeon, Enchanted forest, Starship); quicker first words and speed taps; "Who or what is…" for any name; real PDF pages that open where you go; fixes from a full check of the app |
| 2.6.1 | 23 Nov | The voice log (About → Voice log), for a voice that lags or stops on a phone |
| 2.6.2 | 24 Nov | Choosing how far a book's memory goes; a painted forest; natural voices loaded again at Play on slower phones |
| 2.6.3 | 24 Nov | Painted scenes and two new ones; smooth motion and an Animations switch; Find a setting; twelve more AI providers |
| 2.6.4 | 25 Nov | Buttons answer the first tap again; a check of every place a tap could be lost; smoother opening and closing of a book; the tap log |
| 2.6.5, 2.6.6 | 25 Nov | Smoother screen changes and shelf switches (a shelf switch drops about 5 frames, not 11) |
| 2.7.0 | 25 Nov | Scanned PDFs open at once as their pages, OCR only when you listen, several pages at a time; the Sketch · chalk scene |
| 2.8.0 | 26 Nov | Black rose, Silver dragon and Old tome, scenes that dress the controls too; a natural voice's change of speed heard at once |
| 2.9.0 | 28 Nov | Light themes done properly and Paper the new default; Morris garden, Botanical, Ukiyo-e, Marble and gold and Topography; an icon in the theme's colours; cloud voices and ElevenLabs on your own key (GitHub build only); Vocabulary; Finish by; imports and highlights from Kindle, KOReader, Kobo, Play Books and Libby; updates from Google Play in the Play build |
| 2.9.1 | 28 Nov | Voices on your own key in one screen, and in every book's voice list |
| 2.9.2 | 30 Nov | Natural voices that keep up on slower phones; "Mr. Bennet" said whole; Steady 60 Hz; more highlight imports; fixes from a review of the code |
| 2.10.0 | 30 Nov | A paste box to put a link or text right first; Pictures of pages, made a book and read by OCR; Liquid glass, as a theme and as a switch for any theme's buttons |
| 2.10.1 | 30 Nov | Liquid glass polished: no shadows by night, glossier, clear toggles, room round the shelf's pills |
| 2.11.0 | 2 Dec | Find-and-replace rules for the voice with regular expressions, and "Don't read lines like this" in every book; a PDF's own margins, columns and contrast; Take photos, the pages put in order, pictures shared to TomeVoice; Rename a book; Restore → Add brings the journal, Vocabulary, AI chats, series and finish-by dates; bookmark and plain-text exports; WAV audio; pitch only where a voice takes one; guessed cloud word times lit as guesses; outlined buttons glass and a white glass label by night |
| 2.11.1 | 2 Dec | With Liquid glass buttons on, the menu drawer as tall and wide as without glass (it had floated in from the edges, shorter); only its chosen row changes |
| 2.11.2 | 2 Dec | The glass menu docked like the plain one (no floating look); Columns in the reader's Aa → Read; a PDF's columns drawn row by row split at the gutter; Restore → Add counts sources once and the AI's notes; a regex rule switched off becomes its plain words |

### Where it is published

- **GitHub releases**: every release, as an APK and a 32-bit APK, with the changelog
  entry. This is the build with everything.
- **Obtainium**: the README and the website add TomeVoice set up to take the main APK.
- **Google Play**: a separate Play build (`variant=play`, [13](13-testing-and-qa.md)) is in
  closed testing. It leaves out what Play does not allow: the built-in source list and the
  two starter web novels (web novels work with source lists the reader adds), sources that offer whole books,
  updating itself from GitHub (it is offered Play's updates instead), asking to be left
  out of battery saving, voices on your own key, and natural voices whose recordings are
  not open. Production follows once 12 testers have been opted in for 14 days.
- **Not IzzyOnDroid.**

## Also open

1. **Dusk's saved quotes:** a quote's colour under the Dusk page tone reads at about
   4.2:1 (3:1 under the sentence being read), short of AA; it needs a design call on
   Dusk's ink or the quote colours (the colour tests note Dusk's quotes are not yet held
   to the rule).
2. **Smaller things left from 1.4.0:** the upright player's scrubber reaches 39 dp, not
   48 (more would mean a taller player); a shared Wikipedia page's notes in other
   sections' names may still be read.

## To build: what older readers have and TomeVoice does not yet

Found on 25 November 2026 by checking a comparison with Librera Reader, KOReader and
@Voice Aloud against the code (most of what it said was missing is built: pronunciations,
running heads and page numbers left out, two-column order, OCR, DjVu, OPDS, sorting and
filters, Markdown export, audiobook export). Checked again against the code for 2.11.0,
which built six of the rows the list had at 2.10.1 (below): these are left.

| To build | Today |
|---|---|
| OCR for picture-only DjVu | Refused with a message (`djvu.dart`) |
| Comics: CBZ, CBR, CBT | A zip that is mostly pictures is refused on purpose. A plan is on the branch `comics-manga-manhwa` (`docs/comics-manga-plan.md` there); it may become an app of its own |
| An offline dictionary (StarDict) and translation in the app | A word goes to the phone's dictionary app, its sentence to the translate app |
| Legacy Word .doc | Refused with "Save it as .docx"; DOCX and ODT open |
| Audiobooks the reader already has (MP3, M4B, M4A, OPUS), played with an M4B's chapters | TomeVoice only makes audiobooks; also in the owner's queue below |

Built in 2.11.0, from the list as it stood at 2.10.1:

| Was to build | Built |
|---|---|
| Find-and-replace rules for the voice, with regular expressions | `SayRule.regex`: patterns tried in list order before plain words, with *Try it*, seven ready-made rules, and patterns that could stall the voice refused ([05 §5.6](05-tts-controls-spec.md#56-pronunciation-control)) |
| "Don't read lines like this" rules for every book | `SkipRule` with `book` or `books`, passed over by the voice in any book (`skippedLine`) |
| The reader's own margins and column choice on PDF pages | Margins Whole, Cut or Your own per book (`pdf_look.dart`); Columns Automatic, One or Two per text PDF (`PdfColumns`) ([03 §3.3](03-document-pipeline.md#33-pdf-the-hard-one)) |
| Contrast for faint scans | A Contrast slider per book for the real pages, also applied before OCR (`Ocr.kt`) |
| Exporting bookmarks; plain-text exports | Saved's Export asks Quotes, Bookmarks or Both; quotes, bookmarks and the journal as Markdown or plain text (`exportPlain`) |
| WAV export | 16-bit PCM WAV at the voice's rate, a book's chapters as cue points (`wav_chapters.dart`, `WavWriter`) |

## Next: the owner's queue

Planned, in no fixed order (rows done in 2.11.0 are marked so):

| Planned | Today |
|---|---|
| Real audiobooks: MP3, M4B, M4A and OPUS imported and played, an M4B's chapters as chapters | TomeVoice only makes audiobooks |
| Premium and rewarded ads, in the Play build only (a one-time Play Billing purchase, AdMob) | No purchases, no ads in either build |
| Cloud and ElevenLabs voices in the Play build (needs the Data safety form brought up to date) | GitHub build only |
| Pictures of pages: taking photos with the camera, putting pages in another order, sharing images into it | **Done in 2.11.0:** Take photos (through the camera app, no camera permission), a pages sheet to reorder or take out, pictures shared one or many |
| Renaming a book | **Done in 2.11.0:** from its menu or its page, kept through import again, OCR and a replaced file |
| Sending highlights to Readwise, Obsidian or Notion | Quotes, bookmarks and the journal export as Markdown or plain text (2.11.0) |
| Calibre's wireless connection | A Calibre library is browsed as an OPDS catalogue |
| Importing a Goodreads or StoryGraph CSV | Highlights import from Kindle, KOReader, Kobo, Play Books, Libby and spreadsheets (2.9.0, 2.9.2) |
| Liquid glass polish: a highlight that follows the phone's tilt | Not started; it needs a sensors package. **Done in 2.11.0:** the label on the accent white by night where it reads, and outlined buttons glass |
| Kokoro at 2× and faster swallowing a short name after "Mr." | A patch is parked; the title is said in full (2.9.2), but Kokoro can still drop the name at speed |

## From the earlier plans, not built

Ideas the plans of 23 October (web novels and the new look, the road to 1.0, and the
step-back review of v0.4.0) listed that were never built nor turned down. None is
scheduled.

| Idea | Where it came from | Today |
|---|---|---|
| Check for new chapters only for chosen categories | the web-novel plan | The check runs on Wi-Fi with the battery not low, and can be kept to while charging and to novels begun (2.1.0, 2.2.0); a novel the site marks completed is skipped once read to the end; categories do not narrow it |
| "Always ask" which shelf a new book goes to | the web-novel plan | New books go to the default category |
| On a tablet, the library and a book's page side by side | the road to 1.0 | Landscape gives the book page two columns; no two-pane layout |
| Shake the phone to add time to the sleep timer | the step-back review | The timer fades out over 30 s; no shake |
| A CI flow through web novels: add a source, search, read a chapter through a plugin | the step-back review | The QuickJS host is unit-tested in CI; real sites are checked by hand |

(A web novel's link shared from the browser opening its novel page, also from the
web-novel plan, came in 2.2.0.)

## Not planned

| | |
|---|---|
| The interface in other languages | The app's language stays English; books in any language are read in their own voice. |
| On-device AI | Kept out to keep the app light. The companion uses an AI service through the reader's own API keys instead. |
| An account or a TomeVoice server | There is none. Sync goes to a server of the reader's own; the AI and voices on your own key go straight from the phone to the service. |
| Windows | Not started. Android only for now; maybe later ([08](08-platform-windows.md)). |

## Known limits, and what could lift them

| Limit | Why | What could lift it |
|---|---|---|
| A jump with a natural voice waits for the clause being made (0.3 to 1.7 s, longer with Kokoro) | sherpa-onnx makes a sentence in one model run and cannot stop part-way. Since 2.9.2, while little is ready ahead, sentences are made a clause at a time, which shortens the wait | A streaming synthesiser that yields audio as it goes, or smaller pieces at a cost to intonation |
| No natural voice for Bengali | sherpa-onnx has not converted rhasspy's `bn_BD-google-medium` Piper voice | Convert it with sherpa-onnx's Piper export scripts, check its espeak-ng Bengali front end, then judge it by ear |
| Android Auto untested | No car with Android Auto | Google's Desktop Head Unit emulator on a PC (it needs Android SDK tools), or a friend's car |
| Old Word `.doc` and HUFF/CDIC-compressed Kindle books are refused | No parser for either | A parser for each, as for MOBI's PalmDOC |
| A DjVu with no text layer, and one kept as a file a page ("indirect"), are refused | DjVu is read by its hidden text only: its pictures (IW44, JB2) are not decoded, so OCR cannot run on them; an indirect book is many files and the app opens one | A JB2 and IW44 decoder feeding the OCR scanned PDFs get; for indirect books, picking the folder |
| Bengali PDFs set in legacy fonts (Bijoy, SutonnyMJ) read as Latin gibberish | The file's text is not Unicode | A conversion from those fonts' encodings to Unicode |
| Natural voices and voices on your own key have no pitch control | No pitch shifter was built ([C-14](09-challenges-and-solutions.md#c-14)); since 2.11.0 their pitch row says so | A formant-preserving shift in DSP |
| How TTS engines other than Google's report word timings is unmeasured | The test phone had only Google's | Measure on a phone with another engine (Samsung's, eSpeak's) |
| Opening a book on a 120 Hz phone can drop a few frames in its first moment | The phone lets its GPU slow down after a second or two at rest, and the first 150–300 ms of an animation are drawn on the slow GPU ([C-39](09-challenges-and-solutions.md#c-39)) | Turning on Steady 60 Hz (Settings > Appearance, off by default; 2.9.2): measured about 1 hitch an opening instead of about 4, scrolling a little less fluid |
| A scanned book has no AI memory, Talk or Save as audio until OCR has read it | A scan's pages are pictures with no words to send or speak (2.7.0) | Running OCR, which Listen and Play offer |
