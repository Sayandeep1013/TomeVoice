# 12 — Roadmap & Milestones

Where TomeVoice stands and what comes next, as of 2.12.0 (3 December 2026). The original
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
| 2.12.0 | 3 Dec | Comics (CBZ, CBR, CBT, CB7) in their own reader, read aloud by OCR; audiobooks the reader has (MP3, M4B, M4A, OPUS) in their own player, with an M4B's chapters; StarDict dictionaries for Look up; old Word `.doc`; OCR for a DjVu with no text layer; an AI composer like a chat app's, a new Talk sheet, AI answers that time out with Ask again; messages kept at the bottom above the player; Premium preview marks (nothing locked); a picker or permission dialog no longer closes the app after a theme change (PR #74) |
| 2.13.0 | 3 Dec | My words, a dictionary of the reader's own; the voices on the reader's own key in the Play build too; "Tell me about new versions" kept answering after Android remakes the screen |
| 2.14.0 | 6 Dec | Thermal, a scene in the colours of the book being read (a heat map's bands and drifting lobes); Liquid glass by night as Apple's dark mode ([ADR-034](10-decisions-adr.md#adr-034)); Play on an open comic reads it there; a lone HEIC shared from Files; Look up as tall as its meaning; Kokoro and Kitten at 2x and faster; PDF columns with narrow gutters; comics settled to stay in TomeVoice ([ADR-029](10-decisions-adr.md#adr-029)) |
| 2.15.0 | 10 Dec | ReadEra and Moon+ Reader backups (highlights, notes, bookmarks, places); red and violet highlights and underlined quotes; books that appear by themselves from watched folders ([ADR-035](10-decisions-adr.md#adr-035)); hyphenation in justified text ([ADR-036](10-decisions-adr.md#adr-036)); the motion pass (rolling figures, skeletons, sheets from the finger, a Finished card); the speed pass (the shelf first, the book being read laid out ahead, the opening words made ahead, scenes that rest) |
| 2.16.0 | 12 Dec | Bengali and Hindi PDFs read in the letters' proper order, joined letters kept ([03](03-document-pipeline.md)); Read with OCR for any PDF, and back to its own words; Bengali, Hindi and their neighbours' scans read whole, in the book's own language alone; the memory graph's Everyone, round a wheel ([14](14-ai-companion.md)); a built memory opens with no key; Premium and ads built for the Play build, switched off ([ADR-037](10-decisions-adr.md#adr-037)) |
| 2.17.0 | 15 Dec | A shorter press-and-hold menu (Read from here, quote, bookmark, copy; the rest under More); sideways swipes in the scroll, each picked in Aa, off until picked; Match case and Whole words only in reading rules ([05](05-tts-controls-spec.md)); from issue #102 |

### Where it is published

- **GitHub releases**: every release, as an APK and a 32-bit APK, with the changelog
  entry. This is the build with everything.
- **Obtainium**: the README and the website add TomeVoice set up to take the main APK.
- **Google Play**: a separate Play build (`variant=play`, [13](13-testing-and-qa.md)) has
  been in closed testing; its first production release (2.14.0) is in Google's review, and
  until Google publishes it the Play build is not public. It will be at
  `https://play.google.com/store/apps/details?id=app.tomevoice`. It leaves out what Play does
  not allow: the built-in source list and the two starter web novels (web novels work with
  source lists the reader adds), sources that offer whole books, updating itself from
  GitHub (it is offered Play's updates instead), asking to be left out of battery saving,
  and natural voices whose recordings are not open. Voices on your own key are in it
  since 2.13.0.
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
which built six of the rows the list had at 2.10.1, and for 2.12.0, which
built the other five (both below). What is left of it:

| To build | Today |
|---|---|
| Translating a whole sentence inside the app | A StarDict dictionary the reader adds, two-language ones too, gives words, not sentences; a sentence still goes to the phone's translate app |
| Comics: speech bubbles found and read in their order, and the rest of the owner's comic decisions | A page is read top to bottom by OCR ([below](#comics-what-is-built-and-what-the-owner-decided)) |

Built in 2.12.0 (3 December), from the list as it stood at 2.11.0:

| Was to build | Built |
|---|---|
| OCR for picture-only DjVu | Its pages drawn in Dart (JB2, IW44) into a PDF of pictures and read as a scan is (`djvu_scan.dart`, [03 §3.5](03-document-pipeline.md#35-other-formats)) |
| Comics: CBZ, CBR, CBT | A comic reader, read aloud by OCR, CB7 too ([03 §3.11](03-document-pipeline.md#311-comics-after-2112)) |
| An offline dictionary (StarDict) | Settings → Dictionaries; Look up answers from them first, offline (`dictionary/`; none ship with the app). Tap one to open it: browse A to Z or search it; the top bar's search looks a word up in every dictionary that is on (`dictionary_browser.dart`) |
| Legacy Word .doc | A pure-Dart reader (`formats/doc.dart`, [03 §3.4](03-document-pipeline.md#34-docx)) |
| Audiobooks the reader already has (MP3, M4B, M4A, OPUS), with an M4B's chapters | Their own player on Android's `MediaPlayer` ([03 §3.12](03-document-pipeline.md#312-audiobooks-the-reader-has-after-2112)) |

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

Planned, in no fixed order (rows done in 2.11.0 or since 2.12.0 are marked so):

| Planned | Today |
|---|---|
| Real audiobooks: MP3, M4B, M4A and OPUS imported and played, an M4B's chapters as chapters | **Done since 2.12.0:** their own player, with speed (pitch kept), skips of 10 or 30 s, chapters, a sleep timer and the place kept; backups name them but leave their audio out ([ADR-031](10-decisions-adr.md#adr-031)) |
| Premium and rewarded ads, in the Play build only (a one-time Play Billing purchase, AdMob) | No purchases, no ads in either build. **A preview since 2.12.0:** an open lock beside each of the 13 features Premium would hold, and a Premium screen in Settings → About, in both builds; nothing is locked or sold ([ADR-032](10-decisions-adr.md#adr-032)). **Built, not switched on:** buying it and its locks in the Play build, and the ads' placement ([ADR-037](10-decisions-adr.md#adr-037)); the GitHub build stays as it is |
| Cloud and ElevenLabs voices in the Play build (needs the Data safety form brought up to date) | **Done in 2.13.0:** in both builds alike; the Play Console's Data safety form and the Play privacy page must say so before the Play release |
| Pictures of pages: taking photos with the camera, putting pages in another order, sharing images into it | **Done in 2.11.0:** Take photos (through the camera app, no camera permission), a pages sheet to reorder or take out, pictures shared one or many |
| Renaming a book | **Done in 2.11.0:** from its menu or its page, kept through import again, OCR and a replaced file |
| Sending highlights to Readwise, Obsidian or Notion | Quotes, bookmarks and the journal export as Markdown or plain text (2.11.0) |
| Calibre's wireless connection | A Calibre library is browsed as an OPDS catalogue |
| Importing a Goodreads or StoryGraph CSV | Highlights import from Kindle, KOReader, Kobo, Play Books, Libby and spreadsheets (2.9.0, 2.9.2) |
| Liquid glass polish: a highlight that follows the phone's tilt | Not started; it needs a sensors package. **Done in 2.11.0:** the label on the accent white by night where it reads, and outlined buttons glass. **Done in 2.14.0:** glass by night lighter, as Apple's dark mode, the label on tinted glass always white, and the library player frosted once, not on every frame |
| Kokoro at 2× and faster swallowing a short name after "Mr." | A patch is parked; the title is said in full (2.9.2), but Kokoro can still drop the name at speed |

## Comics: what is built and what the owner decided

A brainstorm on 30 November 2026 planned comics, manga and manhwa on the branch
`comics-manga-manhwa`, perhaps as an app of their own ([ADR-029](10-decisions-adr.md#adr-029));
on 6 December 2026 the owner settled that they stay in TomeVoice, and the rest is built here.
The basics were then built into TomeVoice itself, since 2.12.0
([ADR-030](10-decisions-adr.md#adr-030), [03 §3.11](03-document-pipeline.md#311-comics-after-2112)).
The owner's decisions from that brainstorm, kept here so the branch is no longer needed:

| The owner decided (30 Nov) | Today |
|---|---|
| Every format in the first version: CBZ, CBR and CB7 (libarchive), image folders and zips of images, fixed-layout EPUB/KEPUB, PDF | **Built:** CBZ, CBT, CBR and CB7, and a zip of pictures whatever it is called; PDF comics open as scans. **Not built:** a folder of pictures, fixed-layout EPUB/KEPUB (still "its pages are pictures") |
| Speech bubbles found by an optional detector download (Apache-2.0 RT-DETR-v2, about 85 MB at fp16), fetched on the first comic listened to, as natural voices are | **Not built.** No detector: a page's lines are gathered into balloons and read in rows from the top, each row left to right (right to left for manga) |
| While reading aloud, pan and zoom to each bubble (a guided view), with a switch to keep the page still | **Not built.** The page follows the voice and the balloon read is outlined; in a long strip the balloon is scrolled into view |
| Manhwa and webtoons: the strip scrolls with the voice, top to bottom; scrolling away gives "Back to reading", as in a book | **Built:** a long strip (by itself for tall pages, or chosen), following the voice, with Back to reading. Tiled decoding of very tall strips is not built: pages are decoded at the screen's width, capped in pixels |
| OCR on Listen, a page or two ahead, the results kept; Tesseract, as for scans | **Built:** the page shown and the next, kept per page in the book's folder |
| Sound effects: a setting, off by default (skipped) | **Not built** as a setting; lettering Tesseract cannot read is passed over |
| Voices: the book's voice for speech bubbles, a narrator voice for caption boxes; speakers chosen by AI later | The book's voice for everything. **Not built:** the narrator's voice for captions, AI speakers |
| English first; raw Japanese, Korean and Chinese later | OCR reads in the comic's own language when its `ComicInfo.xml` names one Tesseract has, else English (the data downloaded once, asked first). **Not built:** anything made for Japanese, Korean or Chinese lettering (vertical text, a model for it) |
| Ways in: files on the phone, and a Mihon/Tachiyomi downloads folder (not now: Komga/Kavita OPDS, web manga sources) | **Built:** files on the phone, shared and opened. **Not built:** the Mihon/Tachiyomi folder |
| Find-and-replace rules for the voice, with a pattern switch per rule, a live preview and ready-made patterns | **Built in 2.11.0** ([05 §5.6](05-tts-controls-spec.md#56-pronunciation-control)) |
| An offline StarDict dictionary: a held word's meaning in a sheet, kept in Vocabulary | **Built since 2.12.0:** Settings → Dictionaries, the look-up sheet, a meaning kept in Vocabulary ([ADR-033](10-decisions-adr.md#adr-033)) |

Still open from the brainstorm: whether comics also become an app of their own.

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
| HUFF/CDIC-compressed Kindle books are refused | No parser for it (old Word `.doc` has one since 2.12.0) | A parser, as for MOBI's PalmDOC |
| A DjVu kept as a file a page ("indirect") is refused | An indirect book is many files and the app opens one (a DjVu with no text layer is drawn and read by OCR since 2.12.0) | Picking the folder |
| A comic's page is read in a simple order, rows from the top | No speech-bubble detector, so panels and bubbles are not found; lettering Tesseract cannot read is passed over | The bubble detector the owner chose ([above](#comics-what-is-built-and-what-the-owner-decided)) |
| A comic has no AI memory, Save as audio or Find a passage | Its words are read by OCR only as it is listened to, a page at a time | Reading all its pages first, at a cost in time and battery |
| A TomeVoice backup restored on another phone has no audiobook audio and no dictionaries | Backups name them but leave their files out, which can be gigabytes ([ADR-031](10-decisions-adr.md#adr-031), [ADR-033](10-decisions-adr.md#adr-033), [11 §11.5](11-data-model-and-storage.md#115-backup-and-restore)) | Adding the files again: an audiobook keeps its place, the dictionary list says what to add |
| Bengali PDFs set in legacy fonts (Bijoy, SutonnyMJ) read as Latin gibberish | The file's text is not Unicode | A conversion from those fonts' encodings to Unicode |
| Natural voices and voices on your own key have no pitch control | No pitch shifter was built ([C-14](09-challenges-and-solutions.md#c-14)); since 2.11.0 their pitch row says so | A formant-preserving shift in DSP |
| How TTS engines other than Google's report word timings is unmeasured | The test phone had only Google's | Measure on a phone with another engine (Samsung's, eSpeak's) |
| Opening a book on a 120 Hz phone can drop a few frames in its first moment | The phone lets its GPU slow down after a second or two at rest, and the first 150–300 ms of an animation are drawn on the slow GPU ([C-39](09-challenges-and-solutions.md#c-39)) | Turning on Steady 60 Hz (Settings > Appearance, off by default; 2.9.2): measured about 1 hitch an opening instead of about 4, scrolling a little less fluid |
| A scanned book has no AI memory, Talk or Save as audio until OCR has read it | A scan's pages are pictures with no words to send or speak (2.7.0) | Running OCR, which Listen and Play offer |
