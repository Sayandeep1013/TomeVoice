# 10 — Decision Log (ADRs)

Each record: the decision, the alternatives considered, why they were rejected, and what
it costs us. Decisions are dated and may be superseded, never silently edited: where the
build went another way, a dated **Status note** under the record says how, and the
record's text is left as it was decided.

Status values: **Accepted** · **Proposed** · **Superseded** · **Open**

| ADR | Decision | Status (since 2.12.0, 3 December 2026) |
|---|---|---|
| [001](#adr-001) | Flutter | Accepted; Android only so far |
| [002](#adr-002) | Tiered TTS | Accepted; the cloud tier built in 2.9.0 ([ADR-022](#adr-022)) |
| [003](#adr-003) | Synthesise to PCM, own player | Accepted; proven |
| [004](#adr-004) | One Document Model | Accepted |
| [005](#adr-005) | EPUB in a WebView, PDF through PDFium | **Superseded** by what was built |
| [006](#adr-006) | sherpa-onnx | Accepted; 1.13.8 |
| [007](#adr-007) | Kokoro gated, never the default | Accepted |
| [008](#adr-008) | No eSpeak-NG | Superseded by ADR-014 |
| [009](#adr-009) | Permissive voices only, an allowlist | **Superseded in part**, 2026-10-29; the Play build: [ADR-021](#adr-021) |
| [010](#adr-010) | No DRM | Accepted |
| [011](#adr-011) | Local-first | Accepted |
| [012](#adr-012) | SQLite through Drift | **Superseded**: JSON files |
| [013](#adr-013) | Own Windows speech plugin | Accepted, not built |
| [014](#adr-014) | GPL-3.0 | Accepted |
| [015](#adr-015) | Word timings with provenance | Accepted |
| [016](#adr-016) | Dart locally, APKs in CI | Accepted; amended by [ADR-028](#adr-028) |
| [017](#adr-017) | The "specimen" look | Amended by ADR-018 |
| [018](#adr-018) | A fashion-magazine type set | Accepted; Paper the default since 2.9.0 |
| [019](#adr-019) | LNReader plugins in QuickJS | Accepted; no list built into the Play build |
| [020](#adr-020) | The GitHub build keeps every feature and voice | Accepted |
| [021](#adr-021) | A Play build from a `play` branch, behind `playBuild` | Accepted |
| [022](#adr-022) | Cloud voices on the reader's own key, in both builds | Accepted; the Play build too since 2.13.0 |
| [023](#adr-023) | Motion eases out, and an Animations switch | Accepted |
| [024](#adr-024) | Scenes: a backdrop drawn once, one moving layer | Accepted |
| [025](#adr-025) | Liquid glass from our own shader, not a package | Accepted |
| [026](#adr-026) | The launcher icon through activity-aliases | Accepted |
| [027](#adr-027) | No AI on the phone, no translated interface | Accepted |
| [028](#adr-028) | Checks on GitHub Actions, nothing heavy on the laptop | Accepted |
| [029](#adr-029) | Comics kept on a branch of their own | **Superseded in part** by [ADR-030](#adr-030); a separate app **Open** |
| [030](#adr-030) | Comics in TomeVoice, read aloud by whole-page OCR, rows from the top | Accepted; bubbles **Open** |
| [031](#adr-031) | Audiobooks on Android's MediaPlayer; backups leave their audio out | Accepted |
| [032](#adr-032) | Premium as a preview: open locks only, nothing locked, both builds | Accepted; the marks stay in both builds (10 Dec 2026); what Premium holds **Open** |
| [033](#adr-033) | StarDict dictionaries the reader adds, none shipped, kept out of backups | Accepted |
| [034](#adr-034) | Liquid glass by night as Apple's dark mode: lighter, white labels on tinted glass | Accepted |
| [035](#adr-035) | Books found in folders through SAF, never all-files access | Accepted (2.15.0) |
| [036](#adr-036) | Hyphenation by the reader, only where text is laid out, following Justify text | Accepted (2.15.0) |
| [037](#adr-037) | Premium sold and ads shown in the Play build only, gently, and never to a reader's loss | Accepted; switched on in 2.18.0 (ads, and Premium from 16 Dec 2026) |

Facts these decisions rest on that can change upstream are listed at the end, with what
to re-check: [Recheck triggers](#recheck-triggers).

---

## ADR-001
**Flutter as the application framework** — Accepted, 2026-09-01

**Context.** One codebase must produce a good Android app and a good Windows desktop
app, both able to load native libraries for neural inference and DSP.

**Decision.** Flutter, with C/C++ via FFI for inference and audio.

**Alternatives rejected.**

- *React Native + React Native Windows.* Windows support is real but second-class:
  community/Microsoft-maintained rather than first-party-stable, with a thinner
  ecosystem for desktop. For an app whose desktop half is a first-class deliverable,
  that is the wrong asymmetry.
- *.NET MAUI.* Excellent Windows story, weaker Android polish, and no comparable path to
  the on-device neural TTS ecosystem we depend on.
- *Electron plus a separate mobile app.* Two codebases, and Electron's footprint is
  poor value for a reading app.
- *Native Kotlin + native WinUI.* Best possible result per platform, roughly double the
  work, and every feature in [05](05-tts-controls-spec.md) would be implemented twice.

**Consequences.** Flutter's desktop targets are stable but less battle-tested than
mobile; expect to write more platform plugins than a mobile-only app would
([ADR-013](#adr-013)). Text rendering for the EPUB view goes through a WebView rather
than Flutter widgets ([ADR-005](#adr-005)).

**Status note, 1.4.0.** Flutter held. Only the Android half exists; Windows is not
started ([08](08-platform-windows.md)). The Android side is Kotlin over platform channels
(`app/android_overlay`), not C/C++ through FFI.

---

## ADR-002
**Tiered TTS: system voices by default, neural voices as an upgrade** — Accepted, 2026-09-01

**Context.** Neural voices are the headline feature, but they cost hundreds of megabytes
of download and RAM, and the best one does not fit on a large share of Android devices
([C-16](09-challenges-and-solutions.md#c-16)).

**Decision.** Four tiers — system, Piper, Kokoro, optional bring-your-own-key cloud.
System is the default; neural is discovered and downloaded deliberately.

**Alternatives rejected.**

- *Neural-only.* Enormous first-run download, excludes low-end devices, and throws away
  the free word timings system engines provide.
- *Bundle one neural voice.* Adds 60–130 MB to the base download for a voice most users
  will replace, and complicates per-ABI packaging.

**Consequences.** First-run quality is only as good as the user's installed system voice,
which varies. Mitigated by making the Voice Store prominent and the first neural download
a single tap.

**Status note, 1.4.0.** System voices are the default; Piper voices arrived in 1.0.0 and
Kokoro and Kitten in 1.4.0, all opt-in with a warning first rather than one tap. The
bring-your-own-key cloud tier was not built.

**Status note, 2.10.1.** The fourth tier came in 2.9.0, in the GitHub build only (the Play
build too since 2.13.0): ElevenLabs, OpenAI, Google Cloud and Microsoft Azure on the
reader's own key ([ADR-022](#adr-022)). The phone's voices are still the default.

---

## ADR-003
**Synthesise to PCM and run our own player; never call `speak()`** — Accepted, 2026-09-01

**The pivotal decision.**

**Context.** The product promises word-gap control, pitch on every voice, arbitrary
speed, pause shaping and precise scrubbing. Platform "speak this text" APIs offer none of
that beyond a rate and pitch slider.

**Decision.** Every engine returns PCM plus word timings
([Contract B](04-tts-engine-contract.md)). We own the audio pipeline and the player.

**Alternatives rejected.**

- *Use `speak()` and expose only what the platform supports.* Simplest by far, and it
  makes the differentiating features impossible. Word gap does not exist on any engine
  ([C-12](09-challenges-and-solutions.md#c-12)).
- *SSML for everything.* Only partially supported, absent entirely from Piper and Kokoro,
  destroys prosody when used per word, and breaks Android's `onRangeStart` offsets by
  changing the indexed string.

**Consequences.** Significant. We must implement audio focus, ducking, interruption,
device changes, buffering and the media session ourselves — everything `speak()` would
have handled. This is the largest architectural cost in the project. It is also what
makes the product distinctive, and it is unavoidable given the requirements.

**Status note.** Proven first, by the audio spike on the phone (2026-09-01 and 02): the
word gap measured as asked on real audio, at 1.0x and 2.0x
([13 §13.13](13-testing-and-qa.md#1313-the-audio-spike)). Every release since has kept to
it: `synthesizeToFile`, sherpa-onnx `generate`, a book's own recording decoded, one
streaming `AudioTrack` that TomeVoice feeds.

---

## ADR-004
**One Document Model for all formats** — Accepted, 2026-09-01

**Context.** Four-plus input formats times two consumers (renderer, speech engine) is a
combinatorial mess if handled directly.

**Decision.** All formats normalise to Book → Section → Block → Sentence → Word with
format-native anchors. Parsers know nothing about speech; engines know nothing about
formats.

**Consequences.** Some format-specific richness is flattened. Fixed-layout EPUBs and
complex PDF tables do not fit the model well and get special handling. Worth it: every
feature in [05](05-tts-controls-spec.md) is written once.

---

## ADR-005
**EPUB rendered in a WebView; PDF rendered natively via PDFium** — Accepted, 2026-09-01;
**superseded by what was built** (see the status note)

**Context.** An EPUB is HTML and CSS. A PDF is a page-description format. They want
different renderers.

**Decision.** WebView (`flutter_inappwebview`) with a controlled epub.js-style renderer
for EPUB; PDFium via `pdfrx` for PDF, with our own text overlay.

**Alternatives rejected.**

- *Render EPUB with Flutter widgets.* Full control and better integration, but it means
  reimplementing enough of CSS to survive real books. Fidelity losses show up immediately
  on anything with a designed layout.
- *Render PDF in the WebView with PDF.js.* Slower, heavier, and it hides the glyph
  geometry that reading-order analysis needs ([C-01](09-challenges-and-solutions.md#c-01)).

**Consequences.** Two rendering paths and two highlighting implementations — an injected
script resolving CFIs to client rects for EPUB, a quad overlay for PDF. Both feed the
same Document Model, so the layer above is shared.

**Status note, 1.4.0.** Neither half was built this way; the change was made while
building, not recorded at the time.

- **EPUB (and every other format)** is drawn with Flutter text from the Document Model:
  a scrolling page (0.2.0) and pages cut from the same `TextPainter`s (1.0.8), with the
  sentence and word highlighted in the same text. No WebView, no CFIs: the place is a
  sentence ([02 §2.4](02-architecture.md#24-contract-a-the-document-model)). The cost the
  rejected alternative named is real: a book's own CSS is not honoured.
- **PDF text** comes from PdfBox-Android (`PdfText.kt`), its clean-up in Dart; **PDF
  pages** are drawn by Android's own `PdfRenderer` (`PdfPages.kt`), which needs no
  library. `pdfrx` is not used ([03 §3.3](03-document-pipeline.md#33-pdf-the-hard-one)).

---

## ADR-006
**sherpa-onnx as the neural TTS runtime** — Accepted, 2026-09-01

**Context.** We need Piper and Kokoro on Android and Windows from Dart.

**Decision.** sherpa-onnx via its published Dart/Flutter FFI bindings.

**Why it wins.** It is Apache-2.0; it covers Piper, VITS, Kokoro and Matcha behind one
API; and it has published, actively maintained Android and Windows Flutter packages
(v1.13.7, released 2026-09-01).

**Correction, 2026-09-01.** An earlier draft of this ADR claimed sherpa-onnx had
"deliberately removed its eSpeak-NG and `piper-phonemize` dependencies to stay Apache-2.0
clean". **That was wrong.** The removal is a *proposal* for a future 2.0.0
([issue #3731](https://github.com/k2-fsa/sherpa-onnx/issues/3731), opened 2026-07-08); the
shipping 1.13.x line still bundles eSpeak-NG — v1.13.5's release notes read "Fix
installing espeak-ng-data directory". Using sherpa-onnx today means shipping GPL-3.0
eSpeak-NG.

Under [ADR-014](#adr-014) (GPL-3.0) that is harmless, and in fact welcome — see
[ADR-008](#adr-008). The choice of runtime stands unchanged. Had we gone permissive or
closed, this finding would have forced either a custom sherpa-onnx build with eSpeak-NG
excluded, or a wait for 2.0.0.

**Alternatives rejected.**

- *ONNX Runtime directly.* More control, but we would rebuild tokenisation,
  phonemisation and model plumbing per architecture for no gain.
- *Per-engine native libraries.* Piper's engine is GPL-3.0, which under
  [ADR-014](#adr-014) is now permitted — so this stays available as a fallback if
  sherpa-onnx ever blocks us, rather than being ruled out.

**Consequences.** We depend on an upstream project for a core capability. The known gap
is word timings ([C-13](09-challenges-and-solutions.md#c-13)); the plan is an upstream
contribution to expose model durations, with proportional estimation until then.

**Status note, 1.4.0.** Shipped in 1.0.0 and pinned at **1.13.8**, full-precision models
only (the fp16 ones abort ONNX Runtime on phones). Word timings come from the pauses in
the audio (`PauseAligner`), not from an upstream contribution
([04 §4.7](04-tts-engine-contract.md#47-deriving-word-timings-for-neural-engines)).

---

## ADR-007
**Kokoro is device-gated and never the default** — Accepted, 2026-09-01

**Context.** Measured runtime footprint is several hundred megabytes; Android heap
ceilings vary by device and Android 17 adds explicit per-app limits.

**Decision.** Tier 2 is offered only on devices passing a memory gate, unloads
aggressively when idle, and falls back gracefully with an explanation on load failure.

**Quantisation: ship fp32, not int8. Revised 2026-09-01.** An earlier draft said "ship
int8 only on mobile". The measurements say otherwise
([issue #2374](https://github.com/k2-fsa/sherpa-onnx/issues/2374), iPhone 15):

| | Package | Runtime footprint | Synthesis time |
|---|---|---|---|
| fp32 | 319 MB | 837 MB | **19.41 s** |
| int8 | 103 MB | 786 MB | **39.13 s** |

int8 saves 216 MB on disk but only **51 MB of runtime memory** — it does not move the
number the memory gate actually cares about — while **doubling synthesis time**. Since
the gate already excludes devices that cannot hold ~800 MB, int8 buys download size at
the cost of the latency budget in [C-17](09-challenges-and-solutions.md#c-17), on exactly
the weakest devices that pass.

So: **fp32 by default on both platforms**, with int8 offered as an explicit
"smaller download, slower speech" choice for storage-constrained users who have the RAM.
Re-measure on Android reference devices during Phase 3 — these figures are iOS and may
not transfer.

**Consequences.** The best voice is unavailable to some users, and it is a larger
download than it needed to be. We state both reasons rather than hiding the option: a
visible "your device does not have enough memory for this voice" is more respectful than
an unexplained absence.

**Status note, 1.4.0.** Built as decided, with the gate made concrete: Kokoro
(`kokoro-multi-lang-v1_0`, full precision, 334 MB) is offered only on phones with at
least 5,200 MB of memory, and read with only once the phone's own speed test shows it
keeps up. No int8 option is offered
([04 §4.6](04-tts-engine-contract.md#46-adapter-kokoro-via-sherpa-onnx)).

---

## ADR-008
**No eSpeak-NG in the shipped binary** — **Superseded by [ADR-014](#adr-014)**, 2026-09-01

**Original context.** eSpeak-NG is the default grapheme-to-phoneme front end for both
Piper and Kokoro and is GPL-3.0. Linking it propagates GPL to the whole application,
which was unacceptable while the project licence was undecided.

**Original decision.** Ship no eSpeak-NG; use a licence-clean front end plus permissive
lexicons and rule-based out-of-vocabulary fallback.

**Why it is superseded.** The project adopted GPL-3.0 on 2026-09-01. eSpeak-NG's licence
is now aligned with our own, so the constraint disappears entirely.

**Replacement decision.** **Use eSpeak-NG as the grapheme-to-phoneme front end.** It is
what both Piper and Kokoro were trained against, so it produces the phoneme distribution
the models expect — a lexicon-plus-rules substitute would have been both more work and
worse. It also brings far wider language coverage, and lets us consume sherpa-onnx's
1.13.x line exactly as shipped rather than maintaining a custom build.

**Consequence.** The language roadmap widens considerably, and
[C-22](09-challenges-and-solutions.md#c-22) is closed rather than mitigated. If
sherpa-onnx 2.0.0 later drops eSpeak-NG, the documented escape hatches — supplying a
`lexicon.txt`, or passing pre-tokenised phoneme strings — make that a migration rather
than a blocker.

---

## ADR-009
**Permissively licensed voices only, from an audited allowlist** — Accepted, 2026-09-01;
**superseded in part**, 2026-10-29

**Context.** Piper's voice catalogue mixes CC0, CC-BY, MIT, Apache and non-commercial
licences with no machine-readable commercial-use flag.

**Decision.** We host our own signed catalogue containing only voices with a human
`verdict: approved`. Never enumerate an upstream list at runtime. Store each licence with
its voice, surface it in the UI, honour CC-BY attribution.

**Consequences.** Manual audit work per voice, and re-audit on catalogue updates. Fewer
voices at launch than a "just list everything upstream has" approach. This is the correct
trade.

**Status note, 2026-10-29.** The developer decided the GitHub build keeps every voice,
non-commercial ones included, each with its licence shown; only a Play build would leave
them out. What stands: the catalogue is TomeVoice's own,
shipped in the app (`tools/voice_catalog.py`, not signed or hosted), never an upstream
list read at run time, and each voice carries the licence its model card states. In 1.4.0
that is 180 Piper voices, of which 38 are non-commercial, 2 have no licence and 24 an
unclear one ([06 §6.4](06-voice-catalog-and-licensing.md#64-the-per-voice-trap)).

**Status note, 2.10.1.** The Play build came ([ADR-021](#adr-021)), and did a little more than
leave those voices out: it lists the open ones, and a **More voices** switch there adds the
non-commercial ones and those with an unclear licence, never one whose licence is "Not
settled" and never a game character's voice (`offeredInPlay` in `neural_voices.dart`).

**Status note, 2.11.0.** One gap closed: the few voices the app offers before the
catalogue has been read (`firstNeuralVoices`) now carry their licences and pass through
`offeredInPlay` in the Play build too, so a voice with no licence granted is never offered
there, not even in the moment before the catalogue loads.

---

## ADR-010
**No DRM support, ever** — Accepted, 2026-09-01

**Context.** Kindle and Adobe ADEPT books are encrypted. Readium LCP is implementable but
requires paid per-application certification.

**Decision.** Out of scope permanently. Detect encryption and explain clearly, without
suggesting workarounds.

**Consequences.** A real reduction in addressable content. State it in the store listing
so users learn it before installing, not after.

---

## ADR-011
**Local-first, no account required** — Accepted, 2026-09-01

**Decision.** The app is fully functional offline, forever, with no account. Books never
leave the device. Sync, when it arrives, is opt-in and carries state only — never book
files. Cloud voices are bring-your-own-key.

**Consequences.** No server costs and a strong privacy story, at the cost of the
frictionless sync a cloud-first product would have. Given the audience — people reading
their own files, often books they care about privately — this is the right side of the
trade.

**Status note, 1.4.0.** Held. Sync arrived in 1.4.0, opt-in, through the reader's own
WebDAV folder or KOReader sync server, carrying places, quotes, bookmarks and listening
time, never books. Cloud voices were not built. What does go out: requests to web-novel
sites and catalogues, voice and OCR data downloads, the starter's two web novels on a
first launch, and the check for new versions on GitHub every few hours (on by default,
and can be turned off).

**Status note, 2.10.1.** Still no account and no TomeVoice server. Three things that leave
the phone were added, each only when the reader sets it up:

- **AI (2.0.0):** a book's chapters and the reader's questions go to the AI provider of
  the reader's own key, straight from the phone, and nothing at all until the reader adds
  a key and agrees to what is sent (2.2.0). Books on a secret shelf, and any book kept
  away from the AI, are never sent.
- **Cloud voices (2.9.0; the Play build too since 2.13.0):** the sentences to be read go
  to the service of the reader's own key ([ADR-022](#adr-022)).
- **Android's own backup (2.5.0):** after a reinstall from the same Google account, Android
  brings back settings, catalogues, the journal, chats, marks, stats and installed
  sources; not the books, and never keys or passwords.

The Play build checks for updates through Play, not GitHub.

---

## ADR-012
**SQLite via Drift for all local state** — Accepted, 2026-09-01; **superseded** by plain
JSON files (see the status note)

**Decision.** One database for library, reading state, settings, dictionaries, the voice
catalogue cache and the parsed-document cache. Files (books, voice models, covers) live
on disk and are referenced by path.

**Alternatives rejected.** Key-value stores lack the querying the library view needs;
a document store adds a dependency for no gain over SQLite's JSON support.

**Status note, 1.4.0.** Never built. The library is plain JSON files written atomically
(`library.json`, each book's `parsed.json` and `cursor.json`, `prefs.json`, `marks.json`
and the rest), readable over USB and by the widgets and Android Auto, and a backup is a
zip of the folder ([11](11-data-model-and-storage.md)). The cost showed at scale: saving a
place rewrote the whole index, and 1.4.0 had to batch those writes.

**Status note, 2.10.1.** SQLite came back for one thing, in 2.0.0: each book's AI memory
(`memory.db`, through the `sqlite3` package, with full-text search) holds the word index,
the chapter notes and the graph, which need the querying JSON files lack. The rest of the
library is still JSON.

---

## ADR-013
**Our own Windows speech plugin instead of `flutter_tts`** — Accepted, 2026-09-01

**Context.** `flutter_tts` claims Windows support but has a documented history of
`MissingPluginException` on core methods there, and it is a *play the text* API where we
need *bytes plus word markers*.

**Decision.** A focused C++/WinRT plugin around `SpeechSynthesizer`,
`SynthesizeTextToStreamAsync` and word-boundary metadata.

**Consequences.** A few hundred lines of C++ to maintain, and we own its bugs. In
exchange we get exactly Contract B and drop a dependency we would otherwise be fighting.
The Android side may still use platform channels to the system `TextToSpeech` API
directly, for the same reason.

**Status note, 1.4.0.** Not built: Windows is not started. The Android side did exactly
what the last paragraph says: its own platform channel to `TextToSpeech`
(`ReadingCore.kt`), no `flutter_tts`.

---

## ADR-014
**Project licence: GPL-3.0** — Accepted, 2026-09-01

**Context.** The licence is not a formality here. It determines whether eSpeak-NG is
usable (and therefore our language coverage), whether GPL DSP libraries are available,
and whether the per-voice non-commercial filter constrains the voice catalogue.

**Decision.** **TomeVoice is licensed GPL-3.0.** The repository is public.

**What this unlocks — three previously open problems close at once:**

| Was | Now |
|---|---|
| [C-22](09-challenges-and-solutions.md#c-22) eSpeak-NG is GPL-3.0, S1 blocker | Use it. Best-matched G2P for Piper and Kokoro, widest language coverage |
| [C-23](09-challenges-and-solutions.md#c-23) Piper engine relicensed to GPL-3.0, S1 | Link it directly if it ever beats going through sherpa-onnx |
| [C-14](09-challenges-and-solutions.md#c-14) GPL/commercial pitch-shift libraries, S2 open audit | Use a GPL stretcher. No custom DSP implementation needed to unblock Phase 3 |

**Secondary benefit.** A public repository gets free, unmetered GitHub Actions on
standard runners, which is what makes the no-local-toolchain workflow in
[ADR-016](#adr-016) viable at zero cost.

**Alternatives rejected.**

- *Permissive (MIT/Apache-2.0).* Keeps every GPL constraint while giving up copyleft.
  We would have to write our own G2P and lexicon, our own pitch/time stretcher, and
  either wait for sherpa-onnx 2.0.0 or maintain a custom eSpeak-NG-free build —
  several weeks of work and narrower language coverage at launch, bought for a
  permissiveness the project has no commercial need for.
- *Closed source.* All of the above, plus a per-voice commercial-use audit that would
  exclude part of the Piper catalogue.

**Consequences.** Source must be published, and no closed commercial fork is possible.
Both stores accept GPL-3.0 applications. The per-voice licence audit
([ADR-009](#adr-009)) still applies for attribution and for voices whose terms restrict
redistribution, but the non-commercial filter no longer constrains us.

---

## ADR-015
**Word timings are a first-class contract field with an honest provenance flag** — Accepted, 2026-09-01

**Context.** Timing quality varies enormously by engine, and estimated timings are good
enough for gap injection but visibly wrong for highlighting.

**Decision.** `WordTiming.source` records how the timing was obtained. The UI degrades
highlighting granularity automatically when the source is `estimated`.

**Consequences.** Word-level highlighting is available on system voices at launch but
only sentence-level on neural voices until the duration-output work lands. That
difference must be visible in the voice picker so users are not confused by it — and it
must not be promised in marketing before it exists.

**Status note.** The audio spike decided, before it had an answer (2026-09-01), what each
answer about system voices would mean: word granularity on Google's TTS and at least one
other engine, proceed as documented; on Google's only, proceed with the promise made
engine-conditional; utterance granularity only, reopen this ADR; no `onRangeStart` at all,
stop and re-decide with the developer. The answer (2026-09-02): word granularity on
Google's TTS, the only engine on the test phone. Strictly that is the second branch, and
how other engines report is still unmeasured; any voice that reports nothing gets timings
from its pauses instead. Natural voices got word highlighting the same way: a new source,
`anchored`, for timings matched to the pauses in the audio, highlighted word by word; only
`estimated` falls back to the sentence
([04 §4.7](04-tts-engine-contract.md#47-deriving-word-timings-for-neural-engines)).

**Status note, 2.11.0.** The cloud voices whose services say no word times (OpenAI, Azure,
Google's Chirp and Studio voices) had their letter-share guesses handed on as if
reported, against this record's rule. Now the guesses are marked estimated
(`timingsEstimated`) and put right from the pauses like a natural voice's; a long stretch
with no pause lights the sentence
([04 §4.11](04-tts-engine-contract.md#411-voices-on-the-readers-own-key)).

---

## ADR-016
**No local Flutter toolchain; Dart SDK locally, APKs built in CI** — Accepted, 2026-09-01

**Context.** The developer does not want a local Flutter/Gradle/Android SDK installation,
citing repeated Gradle friction, and normally builds through hosted CI.

**Decision.**

| Layer | Where |
|---|---|
| Audio pipeline, document model, all logic and tests | **Local, standalone Dart SDK** (no Flutter, no Gradle) |
| APK and Windows builds | **GitHub Actions**, public repository |
| Install and listen | **`adb install`** onto a physical device |

This works because the intellectually risky code is pure Dart. The audio pipeline is
`(Float32List, List<WordTiming>, Settings) -> (Float32List, List<WordTiming>)` — it has
no Flutter dependency, so `dart test` gives millisecond feedback with no Gradle present.
Only the platform adapters (Kotlin/JNI, C++/WinRT) and the UI need a real build, and
those are small, stable surfaces that change rarely.

The GPL-3.0 decision ([ADR-014](#adr-014)) makes the repository public, and public
repositories get free unmetered GitHub Actions on standard runners — so the CI half costs
nothing.

**Alternatives rejected.**

- *Full local Flutter install.* Fastest iteration, including hot reload, but it is exactly
  the Gradle friction the developer asked to avoid. Deferred, not forbidden — revisit at
  Phase 1 when UI iteration begins.
- *Pure CI, nothing local.* Zero footprint, but every "did that gap land at 120 ms?"
  becomes a five-minute wait. Unusable for DSP work.
- *Switch to React Native + Expo EAS.* The developer's familiar toolchain, but it does not
  survive contact with the requirements: `expo-speech` exposes neither PCM nor word
  boundaries, so a custom native module is needed either way — and Expo Go cannot load
  custom native modules, so EAS dev builds carry the same round-trip cost. Meanwhile
  `sherpa_onnx` ships maintained Dart FFI bindings with no React Native equivalent, so we
  would hand-write JSI bindings for two platforms. EAS's advantage cancels out and the
  neural tier gets harder. [ADR-001](#adr-001) stands.

**Consequences.** No hot reload, and a 5–15 minute round trip for anything device-side.
Acceptable during the audio spike, where iteration is local and only finished work is
pushed to the device. It becomes a real cost in Phase 1; mitigation is either installing
Flutter at that point or prototyping UI as static HTML/CSS locally before translating to
widgets once.

**Status note, 1.4.0.** Held, with one loosening: to check app code before a push, a
Flutter SDK (the version CI pins) is unzipped into a scratch folder for the session, used
for `dart analyze` and `flutter test`, and deleted afterwards; QuickJS cannot be built
there, so those checks stub it and CI tests the real engine. Every APK is still built in
CI ([13 §13.12](13-testing-and-qa.md#1312-reproducible-builds)). No Windows build exists.

**Status note, 2.10.1.** Amended by [ADR-028](#adr-028): since 25 November 2026 tests run
only on GitHub Actions, and the only check on the developer's laptop is a quick
`flutter analyze`.

---

## ADR-017
**Visual direction: the "specimen" aesthetic** — Accepted, 2026-09-01

**Context.** The developer supplied a reference screenshot — a font-specimen application
(72pt.app displaying the *Ojuju* typeface) — as the visual direction for the Android app.

**Decision.** Adopt that visual language: a soft gradient ground, floating capsule/pill
controls over content rather than fixed bars, rounded chips for secondary actions,
monospace uppercase metadata labels, oversized display type as the focal element, and
very little chrome.

**Why it fits beyond taste.** A font specimen and a reading app share a job: present
type as the subject rather than as the interface. Floating controls that sit over the
page suit a reader where the text should dominate and controls should recede. The
monospace metadata treatment maps naturally onto the technical readouts this app has —
voice name, speed, word gap, position — and gives them a place to live that is
visually distinct from book content.

**Constraints this imposes.** Content typography must be independently controlled by the
user (size, spacing, theme) and cannot inherit the specimen's display face — so the
aesthetic governs *chrome*, not the book text. Floating controls must not occlude text
being read; they need an auto-hide policy tied to playback state. Contrast on a gradient
ground needs verification against accessibility targets in both themes.

**Scope.** Applies from Phase 1, when there is real UI. The audio spike is deliberately
unstyled.

## ADR-018
**Type and design system: a fashion-magazine set** — Accepted, 2026-10-23. Amends ADR-017.

**Context.** On the phone, Ojuju (titles) and Space Mono (all small labels, letterspaced in
capitals) read as a hobby project: Ojuju is a display face that tires in lists, and
monospace labels are slow to read. Every screen also restyled Flutter widgets by hand, with
13 different corner radii and about 20 paddings, and the Flutter theme was never set, so
sliders, switches and dialogs fell back to stock Material in places.

**Decision.** Titles in **Bodoni Moda** (a Didone with optical sizes, chosen by the
developer from a comparison of five pairings), interface in **Figtree**, small labels in
Figtree capitals with tabular figures, the page in **Newsreader** with Literata, a sans
and the phone's serif as reader choices. All SIL OFL, bundled, listed on the About screen.
Spacing from `Gap`, corners from `Radii`, one `ThemeData` built from `Skin` for every
Material component, and one shared widget for each repeated piece (`ui.dart`).

**Kept from ADR-017.** The forest-to-amber ground, floating capsule controls, one amber
accent, and type as the subject rather than the interface.

**Consequences.** About 2 MB of fonts (one variable file per family, upright only for the
page faces since book text has no inline italics). Weights and optical sizes are set with
font variations, because Flutter does not map `FontWeight` to a variable font's axes.

**Status note, 2.10.1.** The set holds for the plain themes. Two things moved around it:

- **Paper is the default** for new readers since 2.9.0, light or dark; the
  forest-to-amber ground stays as the Forest theme.
- **Scene themes bring their own lettering** for screen names, buttons and panels
  (2.6.0 on), for example Cormorant Garamond, Marcellus SC and IM Fell English for the
  three scenes of 2.8.0, all SIL OFL and bundled. Scenes dress the
  controls too, not only the backdrop ([ADR-024](#adr-024)), and liquid glass can dress any
  theme's buttons ([ADR-025](#adr-025)).

## ADR-019
**Web novels run LNReader's source plugins in QuickJS** — Accepted, 2026-10-23.

**Context.** The developer wants NovelDokusha's flow (search sites, add a novel, get new
chapters) in TomeVoice. NovelDokusha hard-codes 26 Kotlin scrapers; half of their English
sites are dead or hijacked in 2026, and the project is unmaintained.

**Decision.** Run LNReader plugins (MIT, 319 sources, fixed by their community almost
daily) in an embedded QuickJS (`kodjodevf/flutter_qjs`, pinned by commit). Give them the
real libraries they are written against (cheerio 1.0.0-rc.12, htmlparser2, dayjs), bundled
once with esbuild, plus a host shim with LNReader's `require`. Only fetch and storage cross
into Dart. Plugins run in a pool of background isolates.

**Rejected.** Mangayomi's Dart re-implementation of cheerio: it breaks the madara,
lightnovelwp and readnovelfull families. Own JSON selector rules: we would own every site's
breakage. NovelDokusha's scrapers: dead sites, no maintainer.

**Rights.** TomeVoice ships no scrapers of its own. A new install starts with LNReader's
public plugin list already added (the developer's call, 2026-10-23: an empty Sources screen
left new users nothing to do), so its sites can be installed at once; the list can be
removed, and any other LNReader-format list added. The Sources screen says the sites belong
to their owners.

**Consequences.** About 3 MB more APK (QuickJS, the bundle). QuickJS's native build cannot
run on the developer's Windows PC without MSVC, so local checks stub the engine and CI tests
it.

**Status note, 1.4.0.** Held. Since 1.4.0 each plugin runs in a QuickJS context of its own,
its cookies kept for it alone, its requests kept off the phone's own network, and its code
checked against its SHA-256 at install and on every load. Libraries some plugins need
(protobufjs, @noble/ciphers) are bundled separately and loaded only for them.

**Status note, 2.10.1.** Held in the GitHub build. Since 2.5.0 a source may offer a book's
EPUB or PDF to download, with the reader's sign-in kept for that source. The Play build
([ADR-021](#adr-021)) comes with no source list (`SourceStore.builtIn` is empty there):
Browse and Sources stay, for a list the reader adds, and a source's book files are not
opened.

---

## ADR-020
**The GitHub build keeps every feature and every voice** — Accepted, 2026-10-29; held when
the Play build began, 2026-11-20

**Context.** A Google Play build was first planned on 29 October 2026. Its audit listed what
Play would not take from the app as it was: the GitHub self-updater, the request to be left
out of battery saving, a built-in list of web-novel sites, and voices whose recordings are
not openly licensed. The easy way would have been one build, cut down to what Play allows.

**Decision.** The open-source GitHub build stays complete. Nothing is removed from it for a
store's sake: what a store will not take is left out of that store's build only.

**Alternatives rejected.**

- *One build for both.* Play's limits for every reader: fewer voices, no self-update, an
  empty Sources screen, for people who never asked for a store.
- *No Play build.* Decided on 31 October ("no Play for now"), and reversed on 20 November
  ([ADR-021](#adr-021)).

**Consequences.** Two builds to keep apart and to test. Each difference is one check of
`playBuild` in shared code, and a test (`play_build_test.dart`, "the GitHub build keeps
everything") fails if the GitHub build loses something.

**Status note, 2.10.1.** Held. ADR-009's status note of the same date is the voices' side of
it.

## ADR-021
**A separate Google Play build, from a `play` branch, behind one `playBuild` switch** —
Accepted, 2026-11-20

**Context.** On 20 November 2026 the owner decided to publish on Play. A review of Play's
policies that day listed what the Play build must not have
([C-40](09-challenges-and-solutions.md#c-40)). Two builds had to come from one codebase
without a fork that drifts.

**Decision.**

- **One switch.** A compile-time constant, `playBuild` (`store_build.dart`), set by
  `--dart-define=TV_STORE=play`. CI's `variant=play` builds the Play app bundle with it;
  `variant=play-test` builds it as the test app, to try on a phone.
- **What the Play build leaves out:** the built-in source list and the starter web
  novels (Browse and Sources stay, for a list the reader adds), a source's book files,
  the GitHub self-updater (Play's in-app updates instead), the request to be left out of
  battery saving, voices on the reader's own key ([ADR-022](#adr-022)), and voices whose
  recordings are not open unless the reader turns on More voices
  ([ADR-009](#adr-009)). Problem reports go by email; About has no GitHub links.
- **The Android side.** `tools/prepare_android.py` takes `REQUEST_INSTALL_PACKAGES` and
  `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` out of the Play manifest (`PLAY_FORBIDDEN`), and
  copies Play's in-app updates (`app/android_overlay_play`) over the GitHub build's
  stand-in. The GitHub build has no Play library at all.
- **Two long-lived branches.** `main` has everything, and GitHub releases come from it.
  `play` is `main` plus anything Play-only (its listing, version codes); `main` is merged
  into it after each release, never the other way for a Play-only change. Feature work
  goes on short branches from `main`.

**Alternatives rejected.**

- *A fork, or a second repository.* Every fix made twice.
- *A runtime setting.* The forbidden permissions would still be in the manifest, and Play
  checks the manifest.

**Consequences.** Every feature asks one more question: is it allowed on Play? Uploads wait
while a review runs, so the Play build skips releases. Both builds share the app id
`app.tomevoice`.

**Status note, 2.10.1.** Built as decided. So far every Play-only difference is a
`playBuild` check in shared code, and `play` has matched `main` after each release (it does
at 2.10.1). On Play: closed testing since 2.2.0, approved on 23 November 2026; 2.10.0 sent
for review on 30 November.

## ADR-022
**Cloud voices on the reader's own key, in both builds** — Accepted, 2026-11-28 (2.9.0); the Play
build too since 2.13.0

**Context.** ADR-002's fourth tier, bring-your-own-key cloud voices, was not built by 1.4.0.
Natural voices made on the phone are slow on weak phones, and Bengali has none.

**Decision.** ElevenLabs (the voices of the reader's own account), OpenAI, Google Cloud and
Microsoft Azure, each on the reader's own key, straight from the phone to the service.
TomeVoice has no account or server in between. A key is added once, under Settings →
Listening → Voices on your own key (2.9.1); each book's voice list then shows those voices
in its language. Keys are kept out of backups. Each sentence is paid for once and kept,
the cost is said before Save as audio, and a voice that cannot speak hands the book to the
phone's own voice ([C-41](09-challenges-and-solutions.md#c-41)). They are not in the Play
build.

**Alternatives rejected.**

- *edge-tts.* An undocumented endpoint, against Microsoft's terms
  ([C-24](09-challenges-and-solutions.md#c-24)).
- *A TomeVoice relay with its own billing.* A server, an account and someone else's money
  to handle, against [ADR-011](#adr-011).
- *ElevenLabs only.* Ten times the price of the others or more.

**Consequences.** The reader can spend real money, so every place that makes speech must
use what is kept first. A book's sentences leave the phone for that one service, and only
when the reader picks such a voice. Bringing them to the Play build is planned, not done.

**Status note, 2.13.0.** The owner brought them to the Play build (3 December): the
`playBuild` checks around them are gone, so both builds open the services and show the
voices alike. What a key sends is said on Voices on your own key and on each service's
screen; the Play Console's Data safety form declares the book's text as shared with the
service the reader picks, optional and at the reader's request.

## ADR-023
**Motion eases out, never bounces, and an Animations switch turns it off** — Accepted,
2026-11-24 (2.6.3)

**Context.** 2.6.3 added motion across the app. On the phone, the owner found it still
overshot at times and felt rough, and looked for a way to turn animation off and found
none. He also did not want book covers to squeeze when tapped.

**Decision.**

- **Ease out:** quick to start, soft to stop (`easeOutCubic`, `easeOutQuart`), and
  never past where it lands: no springs, no bounce, no wobble.
- **Presses** give a little and ease back. Book covers stay as they are.
- **Settings → Appearance → Animations.** Off, everything changes at once and the scenes
  stand still, as with the phone's own "remove animations", which is honoured too.
- **Each scene moves in its own way**, never one effect copied to all.

**Alternatives rejected.** Springy motion (what the owner called rough). Only the phone's
own setting (he looked for one in the app).

**Consequences.** Nothing playful is added without asking. Every new motion must check the
switch. Things that grow in size cost the phone more than things that move
([C-39](09-challenges-and-solutions.md#c-39)), so screens rise into place instead (2.6.6).

**Status, 2.15.0 (the motion pass).** Every sheet, dialog and popup menu now goes through
`sheetMotion`, so the switch stops them all; fixed-length scrolls and a page curl land at
once with it off; PopIn rises and fades with no scale. Added, all easing out and all
instant with the switch off: `RollingText` (only the digits that changed roll),
`ChangeGlow`, `OriginReveal` (a sheet opens from the tapped point by a growing clip, no
scale), `Skeleton` (outlines instead of spinners), `MorphButton` (a button becomes its
progress) and `CardSnapPhysics` (critically damped, never past the card). Exaggeration,
anticipation and squash were left out, as decided.

## ADR-024
**Scenes: a backdrop drawn once, and one moving layer** — Accepted, 2026-11-23 (2.6.0); held
since

**Context.** Scene themes (2.6.0) draw a place behind every screen. A backdrop drawn again
at every frame, under lists that scroll, costs every frame, and on a 120 Hz phone whose GPU
slows when idle that is where frames drop ([C-39](09-challenges-and-solutions.md#c-39)).
The owner wants scenes to dress the controls too, not only the backdrop, without lag.

**Decision.**

- **Drawn once.** A backdrop is drawn (or its painting decoded) once, at the screen's
  size, into a kept image, so a list scrolls over it as over a plain colour. Textured
  pieces of panels and buttons are drawn once and kept too.
- **One moving layer.** What moves (torches, fireflies, falling petals) is drawn on a layer
  of its own, about 30 times a second (it waits 26 ms between pictures instead of waking at
  every frame of the display), only while it can be seen, and not at all with animations
  off or battery saver on (`SceneLife` in `scene.dart`).
- **No blurs.** A glow is two wider, fainter strokes where a blurred one would be: the GPU
  keeps no copy of a blur.
- **Text never on the art.** Only on its dark, or on a panel. The page read stays plain.

**Alternatives rejected.** A ticker at the display's rate, which drew two to four times the
pictures (changed in 2.6.2). Blurred glows, which made Space · solar twice as slow to draw
as the others (changed in 2.8.0).

**Consequences.** Memory for the kept images (a few backdrops are kept, newest last). Each
new scene is measured on the owner's phone before it ships. The paintings are public
domain, or were made for TomeVoice with ChatGPT's image generation (2.8.0), credited under
About → licences.

## ADR-025
**Liquid glass from TomeVoice's own fragment shader, not a package** — Accepted, 2026-11-30
(2.10.0)

**Context.** The owner asked for glossy liquid glass, in Apple's style, not a dim
see-through theme. The Flutter package for it, `liquid_glass_renderer`, was a prerelease
with open bugs on Android's GLES renderer.

**Decision.** One fragment shader, `app/shaders/glass.frag`, draws each button, pill, toggle
and play button as a rounded rectangle of clear glass. It bends a picture already kept,
the scene's backdrop or a plain theme's colour washes drawn once, only in a band along its
rim, so the face stays clear; adds a rim of light and a glow where a finger presses; and is
drawn again only when something moves it (a list scrolling, a screen sliding in). Panels,
the player and sheets are frosted glass painted without the shader. If the shader cannot
load, glass is painted without the bending. It is a theme of its own (Liquid glass) and a
switch for any theme's controls (Settings → Appearance, off by default).

**Alternatives rejected.**

- *`liquid_glass_renderer`.* A prerelease, with Android GLES bugs.
- *A live backdrop,* the books seen scrolling under the shelf's pills: tried for 2.10.1
  and taken out again at the owner's word.

**Consequences.** The shader leans on how Flutter hands it coordinates (`FlutterFragCoord`
in the shape's own logical pixels, its place on the screen passed in), so a Flutter
upgrade must re-check it ([recheck triggers](#recheck-triggers)). On the owner's phone,
scrolling with glass measured 7.7 ms of raster time at the 95th percentile, against 8.7 ms
for Topography. Left: outlined buttons are not glass; a highlight that follows the phone's
tilt would need a sensors package.

**Status note, 2.11.0.** Outlined buttons are glass too, with Liquid glass buttons on or in
the Liquid glass theme, keeping a scene's own edge colour. By night on glass the label on
the accent is white wherever white reaches 3:1 on it (`Skin.onAccentFor`), as on a phone's
own glass buttons. Still left: the highlight that follows the phone's tilt.

**Status note, 2.14.0.** By night glass now follows Apple's dark mode
([ADR-034](#adr-034)): lighter than what is under it, its rim lit all round, the label on
the accent's glass always white on a deeper tone of the accent, and the library's player
frosted over the still ground instead of a live blur.

## ADR-026
**The launcher icon follows the theme through activity-aliases** — Accepted, 2026-11-28
(2.9.0)

**Context.** The owner wanted the app's icon in the theme's colours. Android has no call to
change an app's icon while it runs.

**Decision.** One launcher entry per theme icon, each an `activity-alias` of MainActivity
(41 of them, written by `tools/prepare_android.py`), only the classic one on at install.
`LauncherIcon.kt` turns the wanted one on and the others off as the reader leaves the app,
the new one first. Settings → Appearance → Icon follows the theme; off gives the classic
icon. The icons are two white layers tinted per theme in XML, a few KB in all.

**Alternatives rejected.** Android's themed icons alone: they follow the wallpaper, not the
app's theme. A single icon: what the owner asked to change.

**Consequences.** MainActivity has no launcher entry of its own, so tests start it through
its alias. Changing entries while the app is in use can upset a launcher, hence the change
only on leaving ([C-44](09-challenges-and-solutions.md#c-44)).

**Status note, since 2.12.0.** "On leaving" was taken too widely. Android calls the same
leave hint when the app opens a screen of its own (a file picker, a share sheet, Play's
update), and a permission dialog opens inside the app's task too; switching the entry
then closed the task with the picker or dialog in it, and the reader landed on the home
screen. Now an activity the app starts itself is marked and its leave hint passes, and
the switch also waits while another app's screen is on top of TomeVoice's task
(`somethingElseOnTop` in `MainActivity.kt`).

## ADR-027
**No AI on the phone, and no translated interface** — Accepted, 2026-10-31

**Context.** The review of 30 October 2026 left both on the table: the app's interface in
Bengali and Hindi, and an AI model running on the phone.

**Decision.**

- **The interface stays in English.** Books are read in any language, with voices in
  theirs; only the app's own words are English.
- **No AI model on the phone**, to keep the app as light as possible. When AI came, in
  2.0.0, it came on the reader's own keys, straight from the phone to the provider, and
  nothing is sent until the reader adds a key and agrees.

**Alternatives rejected.** An on-device model: a large download and memory beside the
natural voices ([C-16](09-challenges-and-solutions.md#c-16)). A translated interface: the
owner chose not to.

**Consequences.** The AI needs a key and the internet, and sends text to the provider the
reader chose ([C-37](09-challenges-and-solutions.md#c-37),
[C-42](09-challenges-and-solutions.md#c-42)). Readers who do not read English get an
English interface.

## ADR-028
**Checks run on GitHub Actions; nothing heavy on the developer's laptop** — Accepted,
2026-11-25. Amends ADR-016.

**Context.** After red CI runs, a Linux virtual machine (WSL) was set up on the morning of
25 November 2026 to run the whole Flutter test suite locally. While it ran, it took so much
memory and processor that the owner feared the laptop would crash, and it was slow.

**Decision.**

- **Never run the WSL check again.**
- **Tests run on CI:** `variant=check` (analysis and tests, no APK) or `variant=test`
  (the test app's APK too).
- **A quick `flutter analyze` on Windows** (no virtual machine, under a minute) is still
  fine before a push.
- **One run to green.** A failing test is read whole, and every broken assumption fixed at
  once, so CI goes green in one run rather than by trial and error.

**Alternatives rejected.** Local WSL (above). A full local Flutter and Gradle install
([ADR-016](#adr-016)).

**Consequences.** Each round of tests is a CI run of several minutes. The Dart packages
still test with the plain Dart SDK; device flows and listening on the phone are as before.

**Status note, 11 December 2026.** Tightened by the owner: nothing Flutter or Dart stays on
the laptop. The `TomeVoiceDev` WSL distro was unregistered, and `G:\tools\flutter` and
`G:\tools\pub-cache` were deleted, because agents running the quick `flutter analyze` kept
filling the C: drive with `Pub` and `.dartServer` caches. All checks, `flutter analyze`
included, now run on GitHub Actions (`variant=check`). A local SDK needs the owner's
explicit yes for that session, and is deleted afterwards.

## ADR-029
**Comics kept on a branch of their own, perhaps a separate app** — Accepted, 2026-11-30;
superseded: comics stay in TomeVoice, never a separate app (owner, 2026-12-06)

**Context.** Comics (CBZ, CBR, CBT) are on the README's "Not built yet" list. A brainstorm
on 30 November 2026 found that reading comics, manga and manhwa aloud is a different
problem from a book: speech bubbles found on the page and put in order, sound effects,
panning to the bubble being read, long manhwa strips.

**Decision.** Comics, manga and manhwa are planned on the `comics-manga-manhwa` branch (its
`docs/comics-manga-plan.md`), never folded into `main` without asking. The owner may make
them a separate app. Find-and-replace rules for the voice and an offline StarDict
dictionary, from the same brainstorm, stay ordinary TomeVoice work.

**Alternatives rejected.** Building comics into `main` now: a fourth app inside the three
([C-38](09-challenges-and-solutions.md#c-38)).

**Consequences.** Nothing is built yet; the branch holds the plan.

**Status note, 2.11.0.** Find-and-replace rules for the voice, with regular expressions,
came in 2.11.0. The StarDict dictionary is not built, and comics stay on their branch.

**Status note, since 2.12.0 (3 December 2026).** Superseded in part: basic comics were
built into `main` after all ([ADR-030](#adr-030)), and the StarDict dictionary with them
([ADR-033](#adr-033)). The owner's decisions from the branch's plan are kept in
[12](12-roadmap-and-milestones.md#comics-what-is-built-and-what-the-owner-decided), so the
branch is no longer needed for them. Whether comics also become an app of their own is
still open.

**Status note, 6 December 2026: settled.** Comics do not become an app of their own. They
stay in TomeVoice, and what is still to come for them (speech bubbles, panning, picture
folders) is built here too, for whoever wants it (owner: "we just add that here too .. if
anyone needs they can have it here").

---

## ADR-030
**Comics in TomeVoice, read aloud by whole-page OCR in rows from the top** — Accepted,
2026-12-03 (2.12.0)

**Context.** Comics (CBZ, CBR, CBT) were on the README's "Not built yet" list. The plan of
30 November ([ADR-029](#adr-029)) wanted a speech-bubble detector
(a model of about 85 MB to download) and a guided view, a large piece of work.

**Decision.** Build the reader and its formats now, with Read aloud by the OCR TomeVoice
already has: CBZ and CBT read in place by Dart; CBR and CB7 repacked into a CBZ on the
phone with libarchive (BSD-2, through libarchive-android, Apache-2.0), never RARLAB's
UnRAR, whose licence is not GPL-compatible. A page is read by Tesseract when it is
listened to, the next one ahead, and its lines are gathered into balloons and read **in
rows from the top of the page, each row left to right, or right to left for manga**. No
bubble detector, no panels.

**Alternatives rejected.** Waiting for the detector: no comics at all until it is done.
RARLAB's UnRAR (a licence that is not GPL-compatible) or junrar (RAR4 only), as the plan
of 30 November found.

**Consequences.** On a page with panels side by side, or balloons out of line, the order
can be wrong, and lettering Tesseract cannot read is passed over. libarchive adds about
0.9 MB of native code per CPU. A comic has no words until it is listened to, so it gets
no AI memory and no Save as audio. The detector, the guided view and the rest of the
owner's choices stay planned ([12](12-roadmap-and-milestones.md#comics-what-is-built-and-what-the-owner-decided)).

## ADR-031
**Audiobooks the reader has: Android's MediaPlayer, and backups leave their audio out** —
Accepted, 2026-12-03 (2.12.0)

**Context.** Playing audiobooks the reader already has (MP3, M4B, M4A, OPUS), with an M4B's
chapters, was on the "Not built yet" list and in the owner's queue. Such books are hundreds of megabytes to gigabytes, and
TomeVoice's backups, automatic ones among them, are one zip of the library folder.

**Decision.**

- **The platform's player.** Android's own `MediaPlayer` plays them
  (`AudiobookPlayer.kt`), its speed changed with the pitch kept; no player library is
  added. They share the reading's media session, card, lock screen, headset buttons and
  audio focus. Tags and chapters are read in Dart (`audio_tags.dart`).
- **Backups name them but leave the audio out.** An audiobook's `tracks/` (and
  `tracks-new/`, while it comes in) are never in a backup (`keptInBooks` in `backup.dart`,
  `KEPT_IN_BOOKS` in `LibraryBackup.kt`, kept equal by a test). Its `audiobook.json`,
  cover, place, name and shelf are backed up. A Replace keeps the audio on the phone for
  the audiobooks the backup has. On a phone without the files the book says "Audio files
  not on this phone: add them again", and the same files added again are the same book,
  its place kept. The restore warning says so.

**Alternatives rejected.** A player library: a new dependency for what the platform does.
Audio in backups: a backup, above all an automatic one, would grow by gigabytes.

**Consequences.** A restore on a new phone asks for the audio files again. Playback is only
as good as the phone's own decoders.

## ADR-032
**Premium as a preview: open locks only, nothing locked, in both builds** — Accepted,
2026-12-03 (2.12.0)

**Context.** Premium (a one-time purchase in the Play build) is in the owner's plans
([12](12-roadmap-and-milestones.md#next-the-owners-queue)), but what it should hold is
not settled. The rule behind it: nothing a reader needs to read or listen goes behind it;
it is for comfort, craft and looks.

**Decision.** A small open lock is shown beside each of the 13 features Premium would hold
(`PremiumFeature` in `premium.dart`: designer themes, scenes, your own colours, liquid
glass buttons, a themed icon, more page tones, your own font, a voice per character,
whole books as audio, scans read past 30 pages, automatic backups, sync, every stat), and
Settings → About has a Premium screen listing them. `premiumOwned` is always true: nothing
is locked and nothing is sold. The marks show in both builds for now.

**Alternatives rejected.** Locking features before the list is settled; showing nothing
until billing is built, which would leave the list unseen.

**Consequences.** The GitHub build shows marks for a purchase it will not have, for now.
Billing is a decision still to make.

**Status, 10 December 2026.** The owner decided the marks stay in the GitHub build too, as
in the Play build. The GitHub build still locks nothing ([ADR-020](#adr-020)).

**Status, 12 December 2026.** For the Play build, superseded by [ADR-037](#adr-037) once its
day is set.

## ADR-033
**StarDict dictionaries the reader adds; none shipped; kept out of backups** — Accepted,
2026-12-03 (2.12.0)

**Context.** Look up sent a held word to the phone's dictionary app. An offline dictionary
in the app was on the "Not built yet" list, and the owner chose StarDict in the brainstorm
of 30 November ([ADR-029](#adr-029)).

**Decision.** TomeVoice reads StarDict, the format most free dictionaries come in, in Dart
(`dictionary/`): added from Settings → Dictionaries as a `.zip`, `.tar.gz`, `.tar.bz2`,
`.tar.xz` or their files picked together (`.ifo`, `.idx` or `.idx.gz`, `.dict` or
`.dict.dz`, `.syn`). No dictionary ships with the app. Their files stay on the phone
(`dictionaries/`, in `keptOnPhone`); the list of them, `dictionaries.json`, is backed up,
so a new phone names what to add again. The phone's dictionary and translate apps stay a
tap away. After 2.12.0, **My words**, the reader's own words and meanings, is a dictionary
in the same list, edited in the app and carried in backups (it is small).

**Alternatives rejected.** Bundling a dictionary: none is shipped; the reader adds the ones
they want. Carrying them in backups: they can be hundreds of megabytes each.

**Consequences.** A reader must find and add dictionaries themselves. Sentences are not
translated in the app ([12](12-roadmap-and-milestones.md)).

## ADR-034
**Liquid glass by night follows Apple's dark mode: lighter than what is under it, a white
label on tinted glass** — Accepted, 2026-12-06 (2.14.0)

**Context.** The owner's verdict on liquid glass ([ADR-025](#adr-025)) by night: far too
dark. Clear glass by night was 6% white over the night's ground, so a pill was little
more than its rim; the frosted player was solid `nightSheet`, the darkest surface there
is; the label on the accent's glass stayed dark wherever white did not already reach 3:1
on the accent (Forest's amber, any pale accent).

**What Apple does** (read on 6 December 2026, from the sources below):

- Glass has no colour of its own; it takes the colour of what is behind it. Each piece
  "continuously adapts based on what's behind it" and small pieces flip between a light
  and a dark style; "regular" glass "blurs and adjusts the luminosity of background
  content", and over dark content it is darker, but still a platter, not a hole: it
  "illuminates from within" when touched, and lights "travel around the material,
  defining its silhouette" (WWDC25 *Meet Liquid Glass*; HIG *Materials*).
- Lensing, not scattering, is how it shows itself: it "bends, shapes, and concentrates
  light"; larger pieces are more opaque, with deeper shadows and stronger lensing.
- Shadows adapt: stronger over text, weaker over a plain light ground. Over a dark ground
  a shadow does nothing; the edge light separates instead.
- *Clear* glass is "permanently more transparent"; it needs "a dimming layer" only behind
  bright content: "a dark dimming layer of 35% opacity" if what is under it is bright,
  none "if the underlying content is sufficiently dark".
- Tinting "generates a range of tones that are mapped to content brightness underneath",
  as coloured glass changes "hue, brightness and saturation depending on what's behind
  without deviating too much from the intended color". In the HIG's own pictures the
  tinted Done button keeps a **white** label in dark mode, on yellow too; it turns black
  only with Increase Contrast. Labels and symbols on untinted glass are monochrome: light
  over dark, dark over light.

Sources: [HIG Materials](https://developer.apple.com/design/human-interface-guidelines/materials),
[HIG Color, Liquid Glass color](https://developer.apple.com/design/human-interface-guidelines/color#Liquid-Glass-color),
[WWDC25 Meet Liquid Glass](https://developer.apple.com/videos/play/wwdc2025/219/),
[WWDC25 Get to know the new design system](https://developer.apple.com/videos/play/wwdc2025/356/).
Apple publishes no numbers for the material; the values below are TomeVoice's, set to
these rules and to its own contrast checks.

**Decision.** By night (by day nothing changes):

| What | Before | Now |
|---|---|---|
| Clear glass's face (buttons, pills not chosen, outlined buttons, a toggle row's track) | 6% white in the shader, 15% painted | 14% white in the shader, 20% painted: a step lighter than the ground |
| What the rim bends (lensing) | as it is | lifted 12% toward white, so the band is light, not a dark ring |
| Top glow, sheen | 10%, 24% | 14%, 30% (by day 8%, 26%) |
| Rim line where it faces away from the light | 22% of full | 40%, the whole silhouette lit; the gloss band inside it 0.42 (was 0.34), painted 0.36 (was 0.22) |
| Hairline round it | 12% white | 22% white |
| Tinted glass (the accent: a chosen pill, a main button, play) | the accent at 78% | the accent at the tone on which white reads at 4.5:1, its hue kept (`Skin.nightGlassTint`), laid on at 90% |
| Label on tinted glass | white only where white reached 3:1 on the accent | always white (`Skin.onAccentFor`); a plain accent fill under it (a chip, a badge) takes the same deeper tone (`Skin.accentFillOf`) |
| Frosted glass (floating pills, the player) | the sheet's colour | the sheet lifted 6% toward white (`Skin.frostBaseFor`), still thick enough for its words at 4.5:1 |
| Frost of the glass scene's panels | `A6233070`, lit `E6202C66` | `E6283472`, lit `E626326E`: lighter and thicker, so the night's blue washes under them sway the faint ink less |
| Cast shadow | none | none: over the night's ground a shadow only smudged the edge |
| Dimming layer | none | none: the night's grounds are dark, where Apple adds none |

The colour scheme's `onPrimary` (the label on a plain accent fill) is the palette's own
again, and so is a ticked check box's tick by night: neither is glass.

The library's player, with glass on, is frosted over the still ground behind it (the
scene's backdrop or the theme's wash, softened in the shader by two rings of samples)
instead of over the live screen (`GlassSurface.still`). Its frost was already solid by
night (no tint thin enough lets the faint line on it read over anything) and let through a
sixth by day, so the blur of the shelf scrolling under it, about 4 ms of every frame of a
scroll, showed next to nothing. Without a `BackdropFilter` there is no read-back of the
screen under it, no blur passes and no break in the frame's drawing on every frame; the
pane is drawn once and kept while the shelf moves. The small frosted controls over the
reader's text (the top bar's round buttons, Back to reading) keep the live blur, where
letters do pass under them. The pinned bar's blur is made once and kept.

**Alternatives rejected.**

- *A white label only where white already reached 3:1* (2.11.0): Apple keeps it white on
  every tint, and the pale accents were the ones that looked flat by night.
- *Deepening to 3:1 (a bold label's measure):* the counts on the shelves' pills are small
  text; 4.5:1 serves them too. The glass theme's blue, lightened to `4E94FF` to read on
  the night's ground, goes back by night to `2374DE`, near the `0071E3` it was drawn in.
- *A smaller blur radius for the player:* the engine already blurs a large radius at a
  lower resolution; the cost is the reading back of the screen, which any blur has.

**Consequences.** By night the accent's glass is a deeper tone of the accent than the
accent itself where the accent is pale (Forest's amber goes toward burnt orange). The
player no longer shows the covers scrolling under it, even faintly. Checked by
`glass_label_test.dart` (white on every theme's glass accent at 4.5:1, its hue kept) and
`glass_controls_test.dart` (the still frost has no blur; the night's frost is lighter and
still readable). Needs a look on a phone, by night, in the Liquid glass theme and in a
theme with a pale accent with Liquid glass buttons on.

---

## ADR-035
**Books found in folders through SAF, never all-files access** — Accepted, 2026-12-10
(2.15.0)

**Context.** ReadEra and others find the books on a phone by themselves; TomeVoice added
every book by hand. All-files access (`MANAGE_EXTERNAL_STORAGE`) is rarely allowed on Play
and would split the two builds ([ADR-020](#adr-020), [ADR-021](#adr-021)).

**Decision.** The reader picks folders with `ACTION_OPEN_DOCUMENT_TREE`, and TomeVoice
keeps the persistable permission. It offers what is there once, then adds new files
quietly 5 s after the shelf shows and when the app comes back (at most every 10 minutes),
through the normal import (copied in). Files are known by document id, size and time in
`book_folders.json`; a file added or declined is never offered again, and more than 12 new
at once are offered, not added.

**Consequences.** The same in both builds; no background job (it looks only while the app
runs); the Download root cannot be picked on Android 11 and later; books take their space
twice (the folder and the library); the permission does not travel in a backup, so on
another phone each folder shows Pick again.

---

## ADR-036
**Hyphenation belongs to the reader, happens only where text is laid out, and follows
Justify text** — Accepted, 2026-12-10 (2.15.0)

**Context.** Justified text in a phone's narrow column opens wide gaps between words.

**Decision.** Liang's algorithm with GPL-compatible hyph-utf8 patterns, loaded per book
language. Soft hyphens exist only in the laid-out text, and the reader draws the hyphen
itself, since Flutter 3.47 draws none. On whenever text is justified and patterns exist,
with no setting ([03 §3.13](03-document-pipeline.md#313-hyphenation-where-text-is-laid-out-only-2150)).

**Alternatives rejected.** A pub package (one more dependency, and the patterns are still
needed). Breaking lines ourselves with real hyphens (several layouts per paragraph, and a
forced break stops the line being justified). Waiting for Flutter 3.50's
`Hyphens.manual` (its known stray hyphens and overhang).

**Consequences.** About 110 KB of APK; justified text set a hyphen's width narrower; one
reflow if the patterns arrive after the first frame. Revisit when CI's Flutter draws the
hyphen: `hyphenation_test.dart` fails then.

## ADR-037
**Premium sold and ads shown in the Play build only, gently, and never to a reader's
loss** — Accepted, 2026-12-12; built, not switched on

**Context.** The project has to pay for itself, and the owner wants the app to stay free to
those who use it from GitHub. [ADR-032](#adr-032) listed what Premium would hold;
[ADR-020](#adr-020) says the GitHub build loses nothing.

**Decision.**
- The GitHub build has every feature, no ads and no purchase, for good.
- In the Play build Premium is one purchase, for good, through Google Play Billing. It
  opens the 13 features of [ADR-032](#adr-032) and removes the ads.
- Nothing is locked until `premiumFrom` (`premium_store.dart`) is given a day. Whoever
  installed TomeVoice before that day keeps every feature on that phone; they see ads
  unless they buy it.
- A lock asks before it stops: what it is, Play's own price, Restore, and for a whole book
  saved as audio or a long scan, a short ad for that one use. The first 30 pages of a scan
  are read free, and the rest can be read later without reading those again.
- Ads: one banner at the library's foot, never in the reader or Now Playing. For the first
  seven days none but those the reader asks for (`AdPolicy.gentleDays`).
- What was bought is remembered for when there is no signal, and let go only when Play says
  no at two starts running. What a reader set (a theme, their own colours) is kept while
  locked, and comes back with Premium.

**Alternatives rejected.** A subscription (there is no server or running cost to rent).
Locking features people already use. Full-screen ads between screens. Checking purchases on
a server: there is none ([ADR-011](#adr-011)).

**Consequences.** With no server, a changed copy of the app can open the locks; the GitHub
build has them open anyway. Having been here before Premium does not follow a reader to a
new phone, as it is known only from this phone's install date.

**Status, 13 December 2026: more ads, still none in the reader.** The owner's testers, told
ads were coming, met only the library's banner and found it very little; the owner asked for
more, not intrusive. So, in the Play build, after the first seven days and without Premium
(`ads/ad_views.dart`, `ads/ad_policy.dart`, built, still switched off):
- **Banners** at the foot of the library, Browse, Updates and History (one, shared by the
  four), Stats from a widget, and the screens the drawer opens, except AI chat (its box to
  write in is at the foot) and About. Hidden while the keyboard is up.
- **Native cards** drawn like the app and marked "Ad": after the third result of a catalogue,
  a search across sources, then one in every ten more; one after every twelve covers of a
  source; and one after every twelve of the reader's own books, in the list and the grid.
- **Full-screen ads** (interstitials) at natural breaks only, the owner's list: a book (an
  audiobook, a comic, a web novel) opening to read, but not when it is opened to play; a
  book closed after a minute or more in it; the Finished card put away; back in Browse after
  a minute or more in a source or a catalogue; a book added from Browse; books imported from
  the phone; a long job done (Save as audio, a voice downloaded, a whole scan read by OCR;
  if the app is away then, as the reader comes back); and, after testers asked for more,
  back in the app after half an hour or more away (not into an open reader). All share one
  cap: five minutes apart (ten at first), none in the first three minutes after the app
  opens, none while anything reads aloud, none in a reader (but the Finished card), no daily
  limit. One is kept loaded, so a
  break never waits for it. This reverses the rejection of full-screen ads above. Not
  chosen: an ad on Play, an ad on leaving a drawer screen, collapsible banners, a rewarded
  ad for a day of Premium.
- **The test app** (`variant=play-test`, now a 64-bit and a 32-bit APK for testers) starts
  with "Show ads in place" on and Premium pretended away, so a tester sees ads with nothing
  to switch on.

**Status, 16 December 2026: switched on in 2.18.0, the next Play update.** TomeVoice went public on
Google Play on 16 December (2.14.0). The AdMob app "TomeVoice: Read Books Aloud" was made
that day, with four units (banner, native, full screen, rewarded); their ids are in
`AdUnits.real` and the app id in `ADMOB_APP_ID`, so the released Play build carries the ads
SDK, and CI fails a Play bundle without it or with Google's test id. `app-ads.txt` is at
`https://nofilterr.in/app-ads.txt`. Premium is still not sold (`premiumFrom` empty): Google
Play lets it be sold only once the payments profile's verification is through, so for now
nothing is locked and the ads cannot be bought away. The site, `llms.txt` and the privacy
policy now say the GitHub build has no ads and the Play build has. Open: whether shipping the
closed Google Mobile Ads library beside third-party GPL-3.0 code (eSpeak-NG, through
sherpa-onnx) is allowed; to be settled before the update goes out.

**Status, 16 December 2026 (later): Premium sold too, in the same update.** The one-time
product `premium` ("TomeVoice Premium", purchase option `lifetime`, ₹499 in India, Google's
local prices elsewhere) was made and activated in the Play Console once 2.18.0 (65) was on
the internal track; Play accepted it with the payments profile's BillDesk verification still
open. The owner wanted it sold as soon as possible, so `premiumFrom` is 16 December 2026:
whoever installed TomeVoice before that day keeps every Premium feature on that phone, and
2.18.0 is (66). The site, `llms.txt`, README and the privacy policy now say the Play build
sells Premium and the GitHub build has everything free.

**Status, 16 December 2026 (sent for review): the licence question, settled for now.** The
open question above (closed Google libraries, the Mobile Ads SDK and Play Billing, in a
build that also carries GPL-3.0 code by others) is answered with *ship it*, for these
reasons, and with this plan if anyone objects:

- **The GitHub build is the reference build.** It carries no closed ads or billing code,
  sells nothing and locks nothing, and anyone can build it from the public source. Every
  feature of the Play build is in it.
- **The Play build's extra libraries are Google's system-like services**, called through
  their published interfaces. TomeVoice's own code is the owner's, who may add those
  libraries to it; the grey area is only the third-party GPL-3.0 parts (eSpeak-NG through
  sherpa-onnx, the Piper engine).
- **GPL-3.0 section 8 restores the licence** to a first-time violator who stops the
  violation within 30 days of being told by a copyright holder. The cure is ready: a Play
  update without the ads and billing libraries (built as the Play build was
  before 2.18.0, with CI's ads check lifted), Premium features opened for everyone.
- **Not done:** a GPL-3.0 section 7 additional permission for linking with Google Play
  services. It would cover TomeVoice's own code only, not eSpeak-NG's, and would need any
  outside contributor's consent.

Revisit with a lawyer if the Play build's income grows to matter, and at once if a
copyright holder writes. The update, 2.18.0 (66) with the ads, Premium, the new
description, the Ads, Advertising ID and Data safety declarations, went to Google's review
on 16 December 2026; it is published only after the payments profile's BillDesk
verification is through, since an unverified profile is stopped from selling.

---

## Recheck triggers

The facts above were checked against primary sources on 2026-09-01 (18 claims, of which
two were wrong and one incomplete; ADR-006, ADR-007 and ADR-008 were rewritten for it) and
on the phone on 2026-09-02. One lesson outlived that pass: the `onRangeStart` parameter
order was verified against the documentation and was still wrong on the device. What a
device can settle should be settled on a device before code is built on top of it.

The rows added for 2.10.1 (Flutter, Google Play, the cloud voices, the glass package) and
since 2.12.0 (libarchive-android) come from the code and the release notes, not from a new
check against primary sources.

Some of these facts change upstream. When one does, re-check what rests on it:

| Watch | Trigger | What to re-check |
|---|---|---|
| sherpa-onnx **2.0.0** | a major release | eSpeak-NG is to be removed. Piper voices need it: migrate to a supplied `lexicon.txt` or pre-tokenised phonemes, deliberately. `app/pubspec.yaml` pins 1.13.8; do not upgrade across 2.0 by default ([ADR-006](#adr-006), [§4.8](04-tts-engine-contract.md#48-phonemisation)) |
| sherpa-onnx word timings | a release that exposes the models' durations | natural voices could take model timings instead of pause anchors ([C-13](09-challenges-and-solutions.md#c-13)) |
| sherpa-onnx's `tts-models` release | new or changed voices | run `tools/voice_catalog.py --check`, read each new licence ([C-23](09-challenges-and-solutions.md#c-23)); a Bengali Piper voice would lift a known limit ([12](12-roadmap-and-milestones.md)) |
| Kokoro or Kitten licence | any upstream change | whether the HD tier can stay |
| Android's yearly target-SDK rule | around August | bump `TARGET_SDK` in `tools/prepare_android.py`, then run the emulator job on the new Android: Back, the media session, background reading ([C-28](09-challenges-and-solutions.md#c-28)) |
| Android 17's per-app memory limits | Android 17 stable | Kokoro's 5,200 MB gate ([C-16](09-challenges-and-solutions.md#c-16)) |
| `flutter_qjs` (one maintainer, pinned by commit) | any move of the pin | build and test the real QuickJS engine in CI before relying on it ([ADR-019](#adr-019)) |
| Flutter, pinned at **3.47.8** (Dart 3.13.7) | any move of `FLUTTER_VERSION` in `.github/workflows/build.yml` | re-lock both `pubspec.lock` files with the new SDK (`-f relock=true`); the glass shader's coordinates (`FlutterFragCoord` in the shape's own pixels, no flip on Android in 3.47, [ADR-025](#adr-025)); whether Impeller still redraws offscreen passes and letters at every frame, the reason for [C-39](09-challenges-and-solutions.md#c-39)'s rules, measured back to back against the old build |
| Google Play's policies | a policy email, a rejected review, or Play's yearly changes | what `playBuild` leaves out (`play_build_test.dart`) and `PLAY_FORBIDDEN` in `tools/prepare_android.py`; the foreground-service declarations, chapter downloads being undeclared (`keepDownloadsAlive` in `keep_alive.dart`); Data safety for whatever is sent ([C-40](09-challenges-and-solutions.md#c-40), [ADR-021](#adr-021)) |
| Play Billing (`com.android.billingclient:billing:9.2.1`, in `tools/prepare_android.py`) | a new major version, or Play's yearly minimum | `Billing.kt` against the new version's calls, built with `variant=play-test`, then a purchase by a licence tester ([ADR-037](#adr-037)) |
| Play's in-app updates (`com.google.android.play:app-update:2.1.0`, in `tools/prepare_android.py`) | a new version | the Play build's update offer, built with `variant=play-test` and tried on a phone |
| ElevenLabs, OpenAI, Google Cloud and Azure text-to-speech | a change of price, model, voice list or API | the prices in `cloud_voices.dart` (`cloudDollarsPerMillion`, `OpenAiModel`) and `eleven_labs.dart` (`creditsPerChar`), which the keys screen and Save as audio's cost show; the endpoints there ([C-41](09-challenges-and-solutions.md#c-41), [ADR-022](#adr-022)) |
| `liquid_glass_renderer` | a stable release that fixes Android's GLES renderer | whether it would do better than TomeVoice's own shader ([ADR-025](#adr-025)) |
| libarchive-android, pinned at **1.1.6** (libarchive 3.8.1) in `tools/prepare_android.py` | the next compileSdk (1.1.7 asks for compileSdk 37, which the Android Gradle plugin in use does not take yet) | move to it; CBR and CB7 import, and its native library's 16 KB alignment ([ADR-030](#adr-030)) |
| Flutter's `Hyphens.manual` | CI's Flutter reaching 3.50 (`hyphenation_test.dart` fails when the engine draws the hyphen itself) | the reader's own hyphen drawing in `reader_text.dart` and `paged_view.dart` ([ADR-036](#adr-036)) |
