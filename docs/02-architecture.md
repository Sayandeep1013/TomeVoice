# 02 — Architecture

How TomeVoice is put together as of 2.12.0 (3 December 2026; what it added is marked *2.12.0*), Android only. Where the
build differs from the first design (2026-09-01), the table in §2.3 says so; the
reasoning behind each choice is in the [decision log](10-decisions-adr.md), and what
each release added is in the [changelog](../CHANGELOG.md). The AI companion (2.0 and
after) is outlined in §2.9 and described in full in [14](14-ai-companion.md). Where
every part lives in the repository is in §2.8 and §2.10.

## 2.1 The two contracts

Almost every hard problem in this project dissolves if two interfaces are defined
correctly and everything else is written against them. Get these wrong and the codebase
becomes a per-format, per-engine combinatorial mess.

**Contract A — the Document Model.** Every input format is normalised into one linear,
addressable stream of text. The reader renders it. The speech engine consumes it.
Neither knows what a PDF is.

**Contract B — the Synthesis Result.** Every voice returns raw PCM *plus word
timings*, never "fire and forget playback". Everything the product promises —
highlighting, word gaps, pause shaping, scrubbing, page turns that follow the voice — is
a pure function of those two things.

If you remember nothing else from this document: **we never call
`TextToSpeech.speak()`**. The phone's voices go through `synthesizeToFile()`, natural
voices through sherpa-onnx's `generate()`, voices on the reader's own key (ElevenLabs,
OpenAI, Google Cloud, Microsoft Azure, since 2.9.0) are asked for 16-bit PCM over HTTPS,
and a book's own recorded narration is decoded from its audio files; each gives bytes
back, and TomeVoice runs its own player. See [ADR-003](10-decisions-adr.md#adr-003) for
why this is not optional.

## 2.2 Layer diagram

```
+----------------------------------------------------------------------+
|  APP  (Flutter, app/lib)                                             |
|  Library - book page - reader (scroll, pages, a PDF's pages) -       |
|  player - Now Playing - voices - web novels - catalogues - journal - |
|  Saved, Vocabulary, Stats, Settings - themes and scenes (liquid      |
|  glass) - imports (paste, pictures of pages, highlights) - logs -    |
|  comic reader - audiobook player - dictionaries (2.12.0)       |
+---------------+--------------------------------+---------------------+
                |                                |
+---------------v--------------+  +--------------v---------------------+
|  READING                     |  |  LISTENING                         |
|  ReadingLayout, places,      |<>|  PlaybackScheduler (~10 s ahead,   |
|  pages, highlight            |  |  clause pieces, speed restretch),  |
|                              |  |  listening session, media session  |
+---------------+--------------+  +--------------+---------------------+
                |                                |
                |        +-----------------------v---------------------+
                |        |  AUDIO PIPELINE  (packages/tomevoice_audio) |
                |        |  edge trim -> stretch -> word gap ->        |
                |        |  punctuation -> sentence pause -> gain      |
                |        +-----------------------+---------------------+
                |                                |
                |        +-----------------------v---------------------+
                |        |  VOICES   (Contract B)                      |
                |        |  the phone's TTS (ReadingCore.kt) -         |
                |        |  natural voices (sherpa-onnx, worker        |
                |        |  isolate) - own-key voices (ElevenLabs,     |
                |        |  OpenAI, Google, Azure; both builds) -      |
                |        |  a book's narration (SMIL clips)            |
                |        +---------------------------------------------+
                |
+---------------v------------------------------------------------------+
|  DOCUMENT MODEL   (Contract A, packages/tomevoice_document)          |
|  Book -> Section -> Block -> Sentence; ReadingCursor                 |
+---------------+------------------------------------------------------+
                |
+---------------v------------------------------------------------------+
|  INGESTION    EPUB - PDF (text from PdfText.kt) - scans, as pages,   |
|               then OCR (Ocr.kt) - pictures of pages (ImagesPdf.kt) - |
|               DOCX/ODT/DOC - MOBI/AZW3 - FB2 - RTF - DjVu (drawn for |
|               OCR when it has no text) - HTML/MD/TXT - pasted or     |
|               shared text and links - web novels - comics (pages     |
|               only; OCR when listened to)                            |
+---------------+------------------------------------------------------+
                |
+---------------v------------------------------------------------------+
|  ANDROID  (app/android_overlay, Kotlin)                              |
|  ReadingCore (the cached Flutter engine, TTS, player, audio focus) - |
|  PcmPlayer (AudioTrack) - ReadAloudService (foreground service,      |
|  MediaSession, media browser) - PdfText/PdfPages - Ocr - ImagesPdf - |
|  AudioExport - KeepAlive - LauncherIcon - DisplayRate - PlayUpdates  |
|  - AudiobookPlayer (MediaPlayer) - ComicArchive - ComicOcr -         |
|  widgets - WorkManager and data-sync services - JSON files on disk   |
+----------------------------------------------------------------------+
```

## 2.3 Technology choices

| Concern | First design (2026-09-01) | Built (2.11.2, and after it) |
|---|---|---|
| App framework | Flutter, Android and Windows | Flutter (3.47.8, Dart 3.13.7 in CI), **Android only**; Windows not started ([08](08-platform-windows.md)) |
| Language | Dart, C/C++ through FFI for DSP and inference | Dart, Kotlin on the Android side, and one fragment shader (`shaders/glass.frag`, for liquid glass). No C/C++ of our own: native code comes in through packages (sherpa-onnx, QuickJS, Tesseract, SQLite, and libarchive since 2.12.0) |
| Natural voices | sherpa-onnx | sherpa-onnx's Dart package, pinned at **1.13.8**: Piper, Kokoro and Kitten models ([04 §4.5](04-tts-engine-contract.md#45-adapter-piper-via-sherpa-onnx)) |
| Voices on the reader's own key | not planned | ElevenLabs (`eleven_labs.dart`) and OpenAI, Google Cloud and Microsoft Azure (`cloud_voices.dart`), called over `dart:io` straight from the phone with the reader's key; each sentence made once at normal speed and kept on the phone. GitHub build since 2.9.0 (one screen for all four since 2.9.1: `voice_keys_screen.dart`), the Play build too since 2.13.0 |
| PDF text | PDFium through `pdfrx`, glyph geometry | **PdfBox-Android** 2.0.27.0 (`PdfText.kt`): text, paragraphs and each line's position; the clean-up is Dart (`formats/pdf.dart`) |
| PDF pages | PDFium through `pdfrx` | Android's own `PdfRenderer` (`PdfPages.kt`), no library; white margins found on the phone and cut (`page_crop.dart`), or cut where the reader sets them, and a contrast for faint pages, both per book (`pdf_look.dart`, 2.11.0) |
| EPUB rendering | A WebView with an epub.js-style renderer | **Flutter text** drawn from the Document Model: the scrolling page (`reader_text.dart`) and pages cut from the same `TextPainter`s (`paged_view.dart`). No WebView ([ADR-005](10-decisions-adr.md#adr-005)) |
| EPUB, DOCX parsing | Dart, in-process | As planned, plus ODT, MOBI/AZW3, FB2 and RTF, all Dart; since 2.12.0 Word 97-2003 `.doc` (`formats/doc.dart`), and a DjVu with no text layer drawn into a PDF of pictures for OCR (`djvu_scan.dart`, with `jb2.dart`, `iw44.dart`, `zp.dart`, `bitonal_pdf.dart`, ported from DjVuLibre), all Dart |
| Comics | not planned | After 2.11.2: CBZ and CBT read in place by Dart (`formats/comic.dart`, `comic_archive.dart`); CBR and CB7 repacked into a CBZ on the phone by **libarchive** 3.8.1 through libarchive-android 1.1.6 (`ComicArchive.kt`); their own reader (`comic_reader.dart`), read aloud by Tesseract a page at a time (`ComicOcr.kt`) ([ADR-030](10-decisions-adr.md#adr-030)) |
| Audiobooks the reader has | not planned | After 2.11.2: Android's own `MediaPlayer` (`AudiobookPlayer.kt`), no library; tags and chapters read in Dart (`audio_tags.dart`); their own player screen (`audiobook_screen.dart`) on the same media session ([ADR-031](10-decisions-adr.md#adr-031)) |
| Dictionaries | not planned (the phone's dictionary app) | After 2.11.2: StarDict read in Dart in a worker isolate (`dictionary/`); none shipped ([ADR-033](10-decisions-adr.md#adr-033)) |
| Persistence | SQLite through Drift | **JSON files**, written atomically ([11](11-data-model-and-storage.md), [ADR-012](10-decisions-adr.md#adr-012)); a book's AI memory is SQLite (§2.9) |
| Audio output | `miniaudio` through FFI | One streaming `AudioTrack` (`PcmPlayer.kt`) fed PCM16, gapless, its playback head the clock for the highlight; opened in the power-saving performance mode since 1.5.0 |
| Pitch and time | A C++ core around a GPL stretcher | Speed is the voice's own rate wherever the voice has one. A WSOLA stretcher in Dart (`stages/stretch.dart`, pitch kept) does the rest: a book's recorded narration, the own-key voices (made at normal speed, stretched to the reading speed), and a natural voice's change of speed, heard at once from what is already made (2.8.0). No pitch shifter: only the phone's own voices take a pitch (`takesPitch`), and the others' pitch row says so (2.11.0) |
| Web novels | not planned | LNReader's source plugins in QuickJS (`flutter_qjs`), in a pool of background isolates ([ADR-019](10-decisions-adr.md#adr-019)). The Play build ships no source list and no starter novels: the reader adds a list |
| OCR | v1.x | Tesseract4Android 4.9.0 on the phone (`Ocr.kt`). Since 2.7.0 several pages at once, each on its own thread with its own engine: half of the cores left after two, at most four, fewer where memory is short, one on a phone Android calls low on memory |
| Saving as audio | v1.x | AAC in MP4 by Android's encoder and muxer, MP3 by jump3r 1.0.5 (LAME in Java), or WAV as the samples themselves (2.11.0) (`AudioExport.kt`); chapter marks written by Dart |
| Background work | not specified | WorkManager 2.10.0 for the check for new chapters (`NovelCheckWorker.kt`) and building memories with the app closed (`MemoryBuildWorker.kt`); data-sync foreground services for OCR, saving as audio, and the long jobs Dart does (downloads, building memories, voices: `KeepAlive.kt`, `keep_alive.dart`, 2.3.0) |
| Catalogues | not planned | OPDS 1.2 (Atom, searched through OpenSearch) and OPDS 2 (JSON, searched through its URI template), read into the same feeds and entries (`opds.dart`, `opds2.dart`) |
| The reader's own fonts | not planned | A `.ttf` or `.otf` file copied into the library's `fonts/` folder and loaded from its bytes at run time by Flutter's `FontLoader` (`own_fonts.dart`) |
| Themes and scenes | not planned | Colour themes are palettes (`theme.dart`). Scenes (2.6.0) draw a backdrop behind every screen and dress the controls (`scene.dart` and its parts `scene_crafted.dart`, `scene_light.dart`, `scene_sketch.dart`, `scene_topo.dart`, `scene_glass.dart`): drawn in code, most over a painting in `assets/scenes/` (WebP, made by `tools/scene_art.py`), each backdrop and textured piece drawn once at its size and kept |
| Liquid glass | not planned | `GlassSurface` (`scene_glass.dart`) runs `shaders/glass.frag` through Flutter's `FragmentProgram` over the scene's backdrop or the theme's wash, so the rim bends what is behind it; painted glass without the bending if the shader cannot load. The Liquid glass scene has it everywhere; `glassControls` in `prefs.json` puts it on any theme's buttons, pills, toggles and play buttons (2.10.0), and outlined buttons too (2.11.0). The menu drawer is the same drawer made of frosted glass, as tall and wide as without it, its chosen row a glass capsule (`_glassDrawer`, `home_shell.dart`, 2.11.1); docked like it, flush with the screen's top, bottom and left, an even frost with its rim and shadow only along its free right edge (`GlassPanel`, `scene_glass.dart`). By night on glass the label on the accent is white where white reaches 3:1 on it (`Skin.onAccentFor`, `theme.dart`, 2.11.0); since 2.14.0 always white, on a deeper tone of the accent (`Skin.nightGlassTint`), glass by night a step lighter than what is under it, and the library player frosted over the still ground (`GlassSurface.still`, ADR-034) |
| Launcher icon | not planned | One `activity-alias` of `MainActivity` per theme icon, written into the manifest by `tools/prepare_android.py`, all off but the classic one; `launcher_icon.dart` says which the theme wants and `LauncherIcon.kt` swaps them as the reader leaves the app (2.9.0). The icons are two white layers tinted per theme in XML (`tools/brand/make_theme_icons.py`) |
| Screen refresh | not specified | Android's choice by default; Steady 60 Hz (2.9.2) asks for the phone's 60 Hz mode at the same resolution (`DisplayRate.kt`), set in `onCreate` before the first frame from Android's own preferences so it never waits for Dart |
| Updates | not planned | GitHub build: checks GitHub releases and installs the APK through Android's installer (`app_update.dart`, `update_flow.dart`). Play build: Google Play's in-app updates (`play_update.dart`; the real `PlayUpdates.kt` from `app/android_overlay_play`, a stand-in that answers "nothing" in the GitHub build) (2.9.0) |
| Two builds | not planned | One code base. `playBuild` (`store_build.dart`, `--dart-define=TV_STORE=play`) leaves out what Google Play does not allow: the built-in source list and the starter web novels (Browse and Sources stay, for a list the reader adds), sources that offer whole book files, updating from GitHub, asking to be left out of battery saving, and the voices whose recordings are not open (`play_build_test.dart` checks it). `prepare_android.py` drops the matching manifest entries and adds Play's update library. The GitHub build loses nothing for Play's sake |
| AI companion (2.0) | not planned | The reader's own keys for any provider with an OpenAI-compatible API, and Anthropic's own format (`ai_anthropic.dart`, 2.6.3), called over `dart:io` straight from the phone; each book's memory in SQLite with FTS5 through `sqlite3` (FFI); building with the app closed by WorkManager (`MemoryBuildWorker.kt`). No model on the phone ([14](14-ai-companion.md)) |
| Error log | not specified | Dart and Kotlin errors in a local log, scrubbed of titles and paths; since 1.6.0 native crashes and "not responding" closes are read from Android's record of past exits (Android 11 and later, `PastExits.kt`) |
| Logs to share | not specified | The voice log (2.6.1, `voice_log.dart`) and the tap log (2.6.4, `tap_log.dart`), both on `note_log.dart`: off unless the reader turns them on, kept in internal storage, shared by the reader as a text file, never sent by the app and never in a backup |
| Messages at the bottom | not specified | After 2.11.2 every message goes through `showSnack` (`ui.dart`). A screen says where its floor is (`SnackFloor`): the reader above its player, the library above its Continue dock, Now Playing above its scrubber (`SnackAbove`); a message eases to the floor when it moves, and import messages wait their turn (`snack_floor_test.dart`) |
| Premium | not planned | After 2.11.2 a preview only (`premium.dart`): an open lock beside each of 13 features, a Premium screen in Settings → About; nothing is locked or sold ([ADR-032](10-decisions-adr.md#adr-032)). Buying it through Google Play is built for the Play build and switched off until its day is set (`premium_store.dart`, `Billing.kt`, [ADR-037](10-decisions-adr.md#adr-037)) |

## 2.4 Contract A: the Document Model

`packages/tomevoice_document/lib/src/model.dart`, simplified:

```dart
class Book {
  final String id;
  final BookMetadata metadata;      // title, authors, language, cover, description, series
  final List<Section> sections;     // EPUB spine items, a PDF's chapters, a web novel's chapters
  final List<TocEntry> toc;
  final SourceKind source;          // epub | text | markdown | html | pdf | docx | rtf | odt
                                    // | fb2 | mobi | djvu | web; since 2.12.0
                                    // | doc | comic | audiobook
  final Narration? narration;       // an EPUB 3's media overlays, when it has them
}

class Section {
  final String id;
  final int index;
  final String? title;
  final List<Block> blocks;
}

/// The unit of layout AND the unit of "should this be spoken at all".
class Block {
  final String id;
  final BlockRole role;             // heading | paragraph | listItem | quote | caption
                                    // | footnote | table | code | pageNumber
                                    // | runningHeader | figure | math
  final String text;                // whitespace-collapsed
  final List<Sentence> sentences;
  final String? language;
  final Anchor anchor;              // EpubAnchor | PageAnchor (a PDF page) | OffsetAnchor
  final String? image;              // a picture block's file, with its size
}

class Sentence {
  final int startOffset, endOffset; // within Block.text
  final List<WordSpan> words;       // already tokenised
  final List<TextStretch> silent;   // shown but not spoken: a footnote's marker
}

/// A place in a book: what is saved, synced and carried across re-parses.
class ReadingCursor { final int sectionIndex, blockIndex, sentenceIndex; }
```

Three properties matter more than the exact field names:

1. **Roles drive skip rules.** `runningHeader`, `pageNumber`, `footnote`, `caption` and
   `figure` are classified *at ingestion time*, so "do not read footnotes" is a filter over
   the model (`defaultSkippedRoles`, Read notes aloud) rather than a regex hack in the
   speech layer.
2. **A place is a sentence, not a scroll offset.** The first design made anchors
   format-native (an EPUB CFI, PDF quads) so reflow could never lose the place. As built,
   the place is section, block and sentence numbers (`ReadingCursor`). Reflow cannot move
   it, and when a better parser renumbers a book, `relocateCursor` finds the saved
   sentence again by its words ([11 §11.4](11-data-model-and-storage.md#114-places)).
   Anchors are still recorded (an EPUB block's file and element, a PDF block's page) but
   nothing depends on them being CFIs.
3. **Sentences are pre-tokenised.** Segmentation is done once at ingestion, so the
   scheduler never has to; `ReadingLayout` (`reading_layout.dart`) flattens a book into
   the units the voice reads, with constant-time lookups between units, items and
   chapters.

**Scans and pictures of pages.** A PDF whose pages are pictures has no text to put in
the model. Since 2.7.0 it is not held back until OCR has read it: it comes in at once
as a book of its real pages (`scanPagesBook`, `scan` on its library entry), with the
platform's text of the PDF kept beside it (`pdf.json`) for OCR to start from. It opens
in the page view; Listen and Play offer OCR. Once OCR has read every page, the book is
made again from that text, as any PDF is, and reads aloud from the page the reader was
on.
Pictures of pages (2.10.0: photos, screenshots, JPG, PNG, WEBP, HEIC; 2.11.0: photos
taken in the app with the phone's camera app, and pictures shared to TomeVoice) are
listed in a pages sheet to reorder or take out (`pictures_sheet.dart`, at first in the
order of their names), then bound into one PDF by `ImagesPdf.kt`, a page a picture,
turned upright by their EXIF, at 300 pixels to the inch, and come in the same way. A DjVu
with no text layer (2.12.0) is drawn into such a PDF too (`djvu_scan.dart`).

**Comics and audiobooks (2.12.0)** stretch the model rather than fill it. A comic's
book is its pages only, a block each, with no sentences: its words are read by OCR when
it is listened to and spoken through the same scheduler, never kept in `parsed.json`
([03 §3.11](03-document-pipeline.md#311-comics-after-2112)). An audiobook has no text at
all: its place is the same `ReadingCursor`, read as the track and the milliseconds into
it, and it is played by `MediaPlayer` without Contract B
([03 §3.12](03-document-pipeline.md#312-audiobooks-the-reader-has-after-2112)).

## 2.5 Contract B — the Synthesis Result

`packages/tomevoice_audio/lib/src/types.dart`:

```dart
class SynthesisResult {
  final AudioBuffer audio;               // mono float PCM and its sample rate
  final List<WordTiming> wordTimings;
  final String engineId;
  final Set<Capability> appliedNatively; // what the engine honoured itself
}

class WordTiming {
  final int charStart, charEnd;          // into the text the voice was given
  final int frameStart, frameEnd;        // into the audio
  final WordTimingSource source;         // engineReported | modelDurations | aligned
                                         // | anchored | estimated
}
```

`appliedNatively` is the mechanism behind "degrade loudly": the pipeline knows what it
must still do itself.

`WordTimingSource` is the honesty field. The phone's voices report each word
(`engineReported`). Natural voices report none, so their timings are worked out from
the pauses in the audio (`anchored`, [04 §4.7](04-tts-engine-contract.md#47-deriving-word-timings-for-neural-engines));
a long stretch with no pause in it stays `estimated`, and the reader then highlights the
sentence rather than confidently highlighting the wrong word. `modelDurations` and
`aligned` are in the enum for routes not built. Of the own-key voices, ElevenLabs says
when each letter is said ("with-timestamps") and Google Cloud where marks set in the
text fall (not for its Chirp, Studio and Journey voices); for OpenAI's, Azure's and
those Google voices each word's share of the speech is guessed by its letters and
punctuation. Since 2.11.0 those guesses are marked as such (`timingsEstimated`) and
never used as reported times: reading aloud works the words out from the pauses, as for
a natural voice, and a long stretch with no pause lights the sentence.

What the voice is given is not always the page's text: a footnote marker is silent, a
long link is said as its site, the reader's pronunciation rules respell words (since
2.11.0 also find-and-replace rules with regular expressions), a line like one the reader
chose not to hear is passed over (`skippedLine`, in the scheduler's `respell` in
`listening_session.dart`), and since
2.9.2 an English natural voice says a title before a name in full ("Mr. Bennet" as
"Mister Bennet": `sayTitles`, `reading_rules.dart`), as espeak-ng took the full stop for
a sentence's end and lost the name. Each change carries its source range (`SpokenText`,
`speech.dart`; `Respelled` in the app), so a word the voice reports is highlighted on the
page's own words: the page still lights "Mr.".

## 2.6 The audio pipeline

This is where the promised control surface is actually implemented
(`buildStandardPipeline` in `packages/tomevoice_audio/lib/tomevoice_audio.dart`).

Stage order is load-bearing. Device measurement (2026-09-02) and
`packages/tomevoice_audio/test/ordering_test.dart` pin it. Do not restore the
earlier "pitch then stretch then trim" sketch — that deleted injected gaps and
halved them at 2×.

```
SynthesisResult (pcm + wordTimings)
        |
        +-- 1. Edge trim            engine lead-in/tail silence
        |                           MUST run first: later stages insert silence
        |                           the trimmer cannot distinguish from padding
        |
        +-- 2. Time stretch         the resampling stub; reading gives it 1.0,
        |                           because speed is the voice's own rate
        |
        +-- 3. Word gap injection   insert N ms of silence at every word boundary
        |                           MUST run after (2), or the gaps get stretched too
        |
        +-- 4. Punctuation pauses   comma / clause / colon / dash
        |
        +-- 5. Sentence pause       0 when reading: the scheduler appends the pause
        |                           after each sentence (sentence or paragraph) as
        |                           silent frames when the PCM is encoded
        |
        +-- 6. Gain                 volume, trim, loudness levelling, compression,
        |                           limiter
        |
        +--> PCM16 -> PcmPlayer (one streaming AudioTrack)
```

Natural voices already pause well at punctuation, so for them (since 1.5.0) a
punctuation pause is how long the silence there is in all, the voice's own included
(`PunctuationPauses.topUp`); before, the two were added and every comma paused twice.

The pipeline runs on a background isolate (`renderInBackground`, `speech_service.dart`):
on the UI isolate it cost a dropped frame per sentence. Real stretching (WSOLA,
`TimeStretchStage`, pitch kept) happens outside stage 2, before the pipeline sees the
audio, wherever the voice cannot be asked for the speed itself: a book's recorded
narration (`narration.dart`), since a recording has no rate of its own to set; the
own-key voices, whose sentences are kept at normal speed and stretched to the reading
speed as they are read back (`cloud_voices.dart`, `eleven_labs.dart`), so another speed
costs nothing more; and a natural voice's change of speed, bridged from what is already
made (§2.7; `restretchAll` in `scheduler.dart`, on another isolate).

Every stage returns a **timing remap function** alongside its output buffer. The
pipeline composes them so the final word timings — the ones highlighting uses — refer
to the *post-processed* audio, not the raw synth output. Forgetting this is the single
most likely source of "highlighting drifts after I change the speed" bugs.

## 2.7 The lookahead scheduler

Synthesis is not instant: a natural voice makes a sentence in a fraction of its length
on the developer's phone (Kristin, a Piper voice, at about 10.9 times real time), but
Kokoro keeps up only on fast phones, and on slower ones makes speech barely faster than
it is said (83 to 86% of its length, measured 26 November 2026). Playback must therefore
never wait on synthesis except for the very first words.

```
cursor --> [ sentence n   ] playing
           [ sentence n+1 ] in the AudioTrack's queue
           [ sentence n+2 ] in the queue          (about 10 s queued in all)
           [ sentence n+3 ] being made            <-- one at a time
```

As built (`PlaybackScheduler`, `scheduler.dart`):

- **About 10 seconds of audio stay queued** ahead of what is audible. The highlight is the
  player's hardware position, not a timer: asked every 40 ms while the page can be seen,
  every 300 ms with the screen off or the app away (since 1.5.0; before, 25 times a
  second throughout).
- **One sentence is made at a time.** Android's `TextToSpeech` has a single
  `UtteranceProgressListener`: two overlapping `synthesizeToFile` calls steal it and
  playback dies after one sentence, so `SpeechService` is strictly one at a time.
- **Natural voices run on a worker isolate** (`NeuralEngine`, `neural_voices.dart`) that
  keeps the model loaded (one model, or two on a phone with at least 5,200 MB of memory)
  and lets it go after 3 minutes unused; since 2.6.2 it is loaded again the moment Play
  is pressed, while what was made before the pause plays. A sentence is made at full
  priority when little is queued for the time it will take (less than twice that, plus
  1.5 s), at a lower one when well ahead, so the screen keeps moving. Inside the worker a sentence over 200 characters is made
  in pieces (of at least 70) cut where it pauses anyway and joined, so a jump waits for
  one piece, not the whole sentence. The voice is loaded, and run once unheard, as a
  book opens, at the background's priority (2.6.5).
- **The first words come quickly.** The first sentence after Play or a jump has its
  first clause made and queued alone (`firstClauseEnd`), for every voice (2.6.0): an
  engine says nothing of a sentence until it has made all of it. With a natural voice,
  so has any sentence made while little is queued ahead of it (`makeInPieces`: less
  than 3 s queued, or less than the time it is expected to take plus 1.5 s), and the
  rest of it
  is queued a piece at a time as each is made (`clausePieces`: pieces of at least 40
  characters once the rest is over 80), so the first is heard while the next are made
  (2.9.2). Comfortably ahead, a sentence is made whole, which sounds better.
- **A change of speed alone is heard at once** with a natural voice (2.8.0): the
  sentences already made are stretched to the new speed, pitch kept, from the start of
  the one being heard (`_restretch`), and the voice makes the ones after at the new speed
  itself. The sentence being made meanwhile is not called off: it is stretched as it
  arrives (2.9.2). A change too big to stretch well (outside `restretchRange`, 0.6 to
  1.7 times) is made again. A counter of changes makes sure that two quick changes both
  count.
- **Any other change that invalidates audio** (voice, pitch, gap, a pronunciation rule),
  or a speed change with the phone's voice, drops what is queued and goes on from the
  sentence being read, once the changes stop coming for 300 ms (`remakeAfter`), so a run
  of taps on + or − restarts the voice once; the old audio plays on until then. A change
  made while paused is heard on resume.
- **On a jump** the queue is dropped and refilled from the target sentence. Previous,
  Next or a tapped sentence while a sentence is still being made reads the target from
  its start, all of it (2.9.2).
- **A voice that fails** reads on in the phone's voice for the book's language rather
  than stopping ([04 §4.9](04-tts-engine-contract.md#49-engine-selection-and-fallback));
  for an own-key voice that means no credit or no internet. A natural voice that runs
  dry twice at a speed for being slower than speech says so, once, and suggests a slower
  speed or the phone's voice (2.8.0). A book in a language the phone's speech engine has
  no voice for says so, instead of handing its text to a voice of another language, and
  an engine that fails outright stops reading at once with a line saying why (2.4.0).

The voice log (2.6.1, `voice_log.dart`) is written from here: how long each start took
to be heard, each sentence's making against its length, each time the voice ran dry,
engine errors, restretches and natural voices loading.

## 2.8 Module layout

The first design drew one `lib/` tree with `domain/`, `data/`, `engine/` and `ui/`. The
repository is two pure-Dart packages, the Flutter app with its Android sources, and the
tools:

```
packages/tomevoice_audio/      Contract B and the pipeline. Pure Dart, tested with the
                               plain Dart SDK: stages/ (edges, stretch, stretch_stub,
                               word_gap, punctuation, pauses, gain), align.dart (word
                               timings from pauses), analysis.dart, wav.dart,
                               resample.dart
packages/tomevoice_document/   Contract A and every format. Pure Dart: model.dart,
                               ingest.dart, detect.dart, encoding.dart, segment.dart,
                               language.dart, navigate.dart, reading_layout.dart,
                               speech.dart, narration.dart, narration_plan.dart,
                               formats/ (epub, html_blocks, pdf, office, mobi, fb2, rtf,
                               djvu and bzz, text, web, media_overlays; since 2.12.0
                               doc, comic, and jb2, iw44, zp and bitonal_pdf for
                               drawing a DjVu's pages);
                               test/corpus/ (real books with goldens); tool/ (dump_book)
app/lib/                       The Flutter app: about 170 files in a mostly flat folder,
                               with ai/ (the AI companion, §2.9), sources/
                               (web-novel plugins) and dictionary/ (StarDict, after
                               2.11.2). §2.10 says which file does
                               what
app/shaders/                   glass.frag, the liquid glass shader
app/android_overlay/           Kotlin and resources laid over the scaffolding that
                               `flutter create` makes in CI (its README says how),
                               including every theme's launcher icon
app/android_overlay_play/      What the Play build lays over that: the real
                               PlayUpdates.kt
app/assets/                    fonts, the starter book, the voice catalogue, the bundled
                               JavaScript for LNReader plugins, the scenes' paintings
                               (scenes/), the licences
tools/                         prepare_android.py (manifest and Gradle patches, both
                               builds), voice_catalog.py, check_16kb.py, scene_art.py,
                               brand/ (logo and theme icons), phone/ (measuring on a
                               phone), the spike's verifier (bin/measure.dart,
                               bin/make_fixture.dart), lnreader_libs/
mobile-qa/                     Maestro flows and the CI emulator script
```

The dependency rule held: the two packages depend on neither Flutter nor each other. No
parser imports a voice; no voice imports a parser. The app is the only place both meet.

## 2.9 The AI layer (2.0)

The AI reading companion (2.0, with AI chat from 2.4.0 and series from 2.5.0) sits
beside the reading and listening layers and reads from both; neither depends on it.
Everything is in `app/lib/ai/`; [14](14-ai-companion.md) has the whole of it, and this
section only places it.

```
  reader (Talk, Explain this, Who or what is, Previously...) - book page
  (Memory) - journal (talks, chats) - Main menu > AI chat, Book memories
                |
+---------------v------------------------------------------------------+
|  TALK AND CHAT  (ai/talk, ai/chat)                                   |
|  answer pack from the memory, within the spoiler line - tools the    |
|  AI calls to look things up - citations - kept chats and notes       |
+---------------+------------------------------------------------------+
                |
+---------------v------------------------------------------------------+
|  MEMORY  (ai/memory)            one memory.db per book (SQLite, FTS5)|
|  word index - Builder (chapter notes, merged into the graph) -       |
|  story so far - theories - meaning search - series - hand-off        |
+---------------+------------------------------------------------------+
                |
+---------------v------------------------------------------------------+
|  KEY RING AND CLIENT  (ai_keys, ai_router, ai_client, ai_anthropic)  |
|  the reader's keys, a job each, rotated when a quota is spent;       |
|  OpenAI chat format (or Anthropic's) over dart:io, to the provider   |
+----------------------------------------------------------------------+
```

- **No server, no model on the phone.** Calls go from the phone to the providers the
  reader picked, with their keys. Keys are kept with the other passwords (`Secrets`),
  in internal storage and out of backups. Nothing is sent until the reader adds a key
  and agrees to what is sent (`ai_consent.dart`, 2.2.0).
- **Off the UI isolate.** The client uses only `dart:io`, and the Builder, Talk, the
  word index and the memory's screens read and write it in `Isolate.run`, each from a
  top-level function given plain values (a closure made in a method would carry the
  object, which cannot be sent).
- **Two engines never write at once.** With the app open, `MemoryService` builds one book
  at a time; with it closed, `MemoryBuildWorker` starts an engine of its own, as
  `NovelCheckWorker` does, and never while the app's engine or a new-chapter check is
  running. With the app behind other apps, the keep-alive service (`KeepAlive.kt`)
  keeps a build going.

## 2.10 Where the code is

`app/lib/` by feature. Only the files a newcomer is likely to look for are named; each
file starts with a comment saying what it is for.

| Feature | Files |
|---|---|
| Start-up and the shell | `main.dart`, `home_shell.dart` (opens the library and every store, the drawer) |
| The library | `library_store.dart` (the shelf, every book's folder, imports, scans), `index_file.dart`, `library_screen.dart`, `book_screen.dart`, `book_card.dart`, `organise.dart`, `series.dart`, `duplicates.dart`, `secret_shelf.dart` |
| Adding books | `import_screen.dart` (Add books, and From Kindle, Play Books, Kobo…), `paste_sheet.dart` (2.10.0: a copied link or text in a box to put right first), `shared_text.dart` (a link becomes an article, words a book), `article.dart`, `pictures.dart` and `pictures_sheet.dart` (pictures of pages, picked, taken or shared, with `ImagesPdf.kt`), `book_replace.dart`, `book_actions.dart` (Rename, 2.11.0), `book_folders.dart` with `BookFolders.kt` (2.15.0: watched folders, books that appear by themselves) |
| Highlights from other apps | `highlight_import.dart` (2.9.0): Kindle's My Clippings.txt, KOReader, Kobo's KoboReader.sqlite and kobo.com's export, Play Books' notes Doc, Libby's JSON and spreadsheet, any highlights spreadsheet; each put at the sentence it was made at, as a quote. `reader_backup_import.dart` (2.15.0): ReadEra's and Moon+ Reader's backups, with bookmarks and places too |
| The reader | `reader_screen.dart`, `reader_controller.dart`, `reader_text.dart`, `paged_view.dart`, `pages_view.dart` (a PDF's real pages), `page_crop.dart`, `pdf_look.dart` and `pdf_look_sheet.dart` (a book's own margins and contrast, 2.11.0), `reader_chrome.dart`, `reader_sheets.dart`, `reader_player_bar.dart`, `hyphenation.dart` (2.15.0: justified text broken with hyphens where it is laid out) |
| Listening | `listening_session.dart`, `scheduler.dart`, `speech_service.dart`, `listen_sheet.dart` (the voice list), `voices.dart`, `narration.dart`, `cast.dart` and `speakers.dart` (a voice per character), `reading_rules.dart` (pronunciations, regular-expression rules, skipped lines, titles said in full), `rules_screen.dart` (Settings → Reading rules), `pronunciation_list.dart` (a list shared as a file) |
| Natural voices | `neural_voices.dart` (catalogue, downloads, the worker isolate, the speed test), `neural_screen.dart` |
| Voices on the reader's own key | `eleven_labs.dart`, `cloud_voices.dart`, `voice_keys_screen.dart` (all four on one screen), `eleven_screen.dart`, `cloud_screen.dart`. In both builds (the Play build since 2.13.0) |
| Scans and OCR | `ocr.dart` (languages and their data), `ocr_jobs.dart` (a scan being read, page by page, resumable), `ocr_sheet.dart`; `Ocr.kt` does the reading; `djvu_scan.dart` (since 2.12.0: a DjVu with no text drawn into a PDF of pictures, on an isolate) |
| Comics (2.12.0) | `comic_archive.dart` (import, repack, pages, `comic.json`), `comic_reader.dart` (pages, strip, right to left, read aloud by OCR, balloons in rows); `ComicArchive.kt` (libarchive), `ComicOcr.kt` (Tesseract, on `ReadingCore`) |
| Audiobooks (2.12.0) | `audiobook.dart` (import, one book per album, `audiobook.json`), `audio_tags.dart` (ID3, MP4 and Ogg tags and chapters), `audiobook_player.dart` (the session, the place, sleep timer), `audiobook_screen.dart`; `AudiobookPlayer.kt` (`MediaPlayer`) |
| Dictionaries (2.12.0) | `dictionary/`: `stardict.dart` (the format), `dictionary_import.dart`, `dictionary_worker.dart` (the look-ups, in a worker isolate), `dictionaries.dart` (the list), `dictionaries_screen.dart` (Settings → Dictionaries), `lookup.dart` and `lookup_sheet.dart` (Look up's sheet), `entry_text.dart` (HTML, Pango and XDXF meanings as plain text) |
| Saving as audio | `export_audio.dart`, `export_audio_sheet.dart`, `mp3_chapters.dart`, `mp4_chapters.dart`, `wav_chapters.dart` (2.11.0); `AudioExport.kt` (with `WavWriter`) |
| Words | `vocabulary.dart`, `vocabulary_screen.dart` (2.9.0: words looked up or kept, reviewed in 1, 3, 7, 14 and 30 days), `highlights.dart`, `marks.dart`, `saved_screen.dart`, `quote_export.dart` (quotes, bookmarks and the journal as Markdown or plain text) |
| Journal | `journal.dart`, `journal_page.dart`, `journal_screen.dart`, `notebook.dart`, `interview.dart` (Interview me), `dictation.dart` (with `Dictation.kt`) |
| Stats and goals | `stats.dart` (days, the streak goal, Finish by), `stats_screen.dart`, `history_screen.dart` |
| Themes and motion | `theme.dart` (palettes), `page_style.dart`, `page_tone.dart`, `own_colours.dart`, `wallpaper_colours.dart`, `contrast.dart` (WCAG checks every palette passes), `scene*.dart` (scenes and liquid glass), `motion.dart` (the give of a press, eased motion, the Animations switch), `launcher_icon.dart` |
| Web novels | `sources/` (plugin host in QuickJS, store, network, cookies), `browse_screen.dart`, `novel_screen.dart`, `novel_move.dart`, `novel_link.dart`, `updates.dart`, `background_check.dart` (with `NovelCheckWorker.kt`, the app closed), `download_queue.dart`, `book_source_screen.dart` (a source's whole-book downloads, 2.5.0; not in the Play build), `web_reader.dart` |
| Backup and sync | `backup.dart`, `backup_flow.dart`, `auto_backup.dart`, `sync.dart`, `kosync.dart`; `LibraryBackup.kt` writes and unpacks the zip |
| Long jobs | `keep_alive.dart` (with `KeepAlive.kt`: downloads, memory builds and voice downloads go on behind other apps and pick up after the app is ended, 2.3.0); `ai/memory/memory_background.dart` (with `MemoryBuildWorker.kt`, the app closed) |
| Updates and builds | `store_build.dart` (`playBuild`), `app_update.dart` and `update_flow.dart` (GitHub), `play_update.dart` (Play) |
| Logs and reports | `error_log.dart`, `note_log.dart`, `voice_log.dart`, `tap_log.dart` (each with its sheet), `problem_report.dart`, `frame_print.dart` (frame timings in the test app only) |
| Settings and guide | `settings_screen.dart`, `prefs.dart`, `guide.dart`, `secrets.dart`, `premium.dart` (since 2.12.0: the Premium preview's marks and screen) |
| Messages | `ui.dart`: `showSnack`, `SnackFloor`, `SnackAbove` (since 2.12.0: every message at the bottom, above the screen's player or dock) |

On the Android side (`app/android_overlay/app/src/main/kotlin/…`), besides the files
named in §2.2: `MainActivity.kt` (since 2.12.0 it also keeps the launcher icon from
changing under a picker or a permission dialog) and `ReadingCore.kt` (the one cached engine),
`PendingPicks.kt` (a file dialog's answer kept for the engine when Android closes the
activity behind it, 2.9.2), `BrowserCheck.kt` (Cloudflare pages in a WebView),
`NarrationAudio.kt`, `NovelDokushaImport.kt`, `ShareProvider.kt`, `Widgets.kt`,
`SourcesBridge.kt`, `ErrorLog.kt`, `PastExits.kt`.
