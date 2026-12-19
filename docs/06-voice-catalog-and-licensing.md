# 06 — Voice Catalog & Licensing

"Free AI TTS voices" is the easiest sentence in the brief to write and one of the
riskiest to implement. The models are free to *download*; they are not uniformly free to
*ship in a product*. This document is the audit, brought up to date with 2.12.0 (3 December 2026), which
changed no voice but added libraries (§6.6).

## 6.1 The rule

**Nothing enters a build without a licence entry.** Every library and font has a row in
§6.6 with its licence and a verdict, and every natural voice carries the licence of the
recordings it learned from in the catalogue, shown beside it in the app.

The first design went further: a voice with a licence that forbids commercial use would
not be offered at all. **As built, the GitHub build offers every voice, each with its
licence in plain words** (the developer's decision, 2026-10-29; TomeVoice is free and
GPL-3.0). **The Google Play build lists only the open ones**: the 153 whose recordings are
free for any use or free on conditions (`NeuralCatalog.offeredInPlay`,
[07 §7.8](07-platform-android.md#78-play-store-compliance-checklist)). Its **More voices**
switch in Natural voices adds the 54 whose recordings allow only non-commercial use or
whose licence is not stated. The other ten are never listed in it: the two with no licence
granted (Alan, "all rights reserved") and the eight voices of a game character (GLaDOS),
whose licence is not settled. The same rule covers the few voices the app knows before
the catalogue has been read (`firstNeuralVoices`, `neural_voices.dart`, offered when the
catalogue cannot be fetched): each carries its licence, and since 2.11.0 the Play build
filters them through `offeredInPlay` too, so Alan is never offered there, even in the
moment before the catalogue loads.

Voices on the reader's own key (§6.9) carry no licence of ours: they are the reader's own
account with a service, under that service's terms, in both builds.

The reason for the rule stands: discovering a licence problem after shipping costs a
takedown and a forced update; checking a licence costs ten minutes.

## 6.2 The tier model

| Tier | Engine | Download | RAM | Availability (2.11.2) |
|---|---|---|---|---|
| **0 — the phone's voices** | Android TTS engines | none | in the engine's own process (the app and Google's TTS read at about 404 MB together, against 213 MB for the app idle) | every phone; the default |
| **1 — natural** | Piper through sherpa-onnx | 25 to 125 MB a voice | a hundred MB or more a model (the app read with Kristin at 537 MB in all; [04 §4.5](04-tts-engine-contract.md#45-adapter-piper-via-sherpa-onnx)) | any phone, once chosen |
| **1 — natural, small** | Kitten through sherpa-onnx | 61 MB for eight voices | not measured | any phone, once chosen |
| **2 — natural HD** | Supertonic 3 through sherpa-onnx | 123 MB for ten Greek voices | tested after download | phones that pass the speed test |
| **2 — natural HD** | Kokoro through sherpa-onnx | 334 MB for 29 voices | about 850 MB | phones with at least 5,200 MB of memory that pass the speed test |
| **3 — cloud** | ElevenLabs, OpenAI, Google Cloud, Microsoft Azure, on the reader's own key | none (each sentence heard is kept, up to 400 MB for ElevenLabs and 400 MB for the rest) | none | either build, once the reader adds a key (GitHub 2.9.0; Play since 2.13.0) |

Tier 0 is the default on first launch: it works at once, needs no download, costs the app
little memory, and gives word timings for free. Natural voices are off until the reader turns
to Settings → Natural voices; a warning says what they cost before anything downloads,
and "No thanks" hides them.

Tier 3 was to be strictly bring-your-own-key (Azure, Google, ElevenLabs), never
credentials of ours and never a proxy. It was built so in 2.9.0, with OpenAI added, and
gathered on one screen in 2.9.1 (Settings → Listening → Voices on your own key): the phone
talks to the service with the reader's key, and there is no TomeVoice server in between
([04 §4.11](04-tts-engine-contract.md#411-voices-on-the-readers-own-key), §6.9). It is off
until a key is added, and nothing is sent before.

## 6.3 Licence findings for engines and runtimes

> **Framing note.** TomeVoice is **GPL-3.0** ([ADR-014](10-decisions-adr.md#adr-014)).
> That makes GPL components compatible rather than dangerous, and removes the
> commercial-use dimension from TomeVoice's own side. It does **not** remove the voices'
> own terms: redistribution limits and CC-BY attribution bind regardless.

**sherpa-onnx — Apache-2.0. Approved, used.** The natural-voice runtime, pinned at
**1.13.8**.

> **Correction, 2026-09-01.** An earlier version of this section claimed the project
> *"deliberately removed its eSpeak-NG and `piper-phonemize` dependencies to stay
> Apache-2.0 clean"*, and used that as the main reason to choose it. **The claim was
> false.** The removal is a proposal for a future 2.0.0
> ([issue #3731](https://github.com/k2-fsa/sherpa-onnx/issues/3731), opened 2026-07-08).
> The 1.13.x line still bundles eSpeak-NG — v1.13.5's notes read "Fix installing
> espeak-ng-data directory". Under GPL-3.0 this is harmless; under any other licence it
> would have been a launch-blocking discovery.

**Piper engine — GPL-3.0. Compatible, unused.** `rhasspy/piper` was MIT and was archived
in October 2025; development moved to `OHF-Voice/piper1-gpl`, which is GPL-3.0.
TomeVoice uses Piper's **ONNX model files** through sherpa-onnx: one integration instead
of two.

**eSpeak-NG — GPL-3.0. Approved and used**, inside sherpa-onnx, as the phonemiser the
Piper models were trained against ([§4.8](04-tts-engine-contract.md#48-phonemisation)).

**Kokoro-82M — Apache-2.0. Approved, used** (`kokoro-multi-lang-v1_0`). Its makers say it
learned from public-domain, openly licensed and synthetic audio.

**Kitten TTS nano 0.8 — Apache-2.0. Approved, used** (`kitten-nano-en-v0_8-fp32`).

**Supertonic 3 — OpenRAIL-M weights, optional download.** The Greek pack uses the
official sherpa-onnx INT8 archive dated 11 May 2026. Its ten preset voice styles
share four ONNX models and produce 44,100 Hz audio. The catalogue links the
[model's licence](https://huggingface.co/Supertone/supertonic-3/blob/main/LICENSE)
and labels the recordings' licence as unclear because the model card gives no
recording terms. It follows the existing More voices choice in the Play build.
Only the downloader and runtime configuration ship in the app. The weights
are fetched from the original sherpa-onnx release.

**Coqui XTTS v2 — CPML. Excluded.** The Coqui Public Model Licence is non-commercial and
not a free-software licence; we cannot ship the weights under our own terms. Voice
cloning waits for a model with compatible terms.

**`edge-tts` and similar — cannot ship.** They call an undocumented Microsoft Edge
"Read Aloud" endpoint that is not public or endorsed; it needs short-lived anti-abuse
tokens and filters cloud IP ranges, so it is also *technically* unreliable. Excluded on
both grounds.

**Cloud speech services — the reader's own account. Used, nothing shipped.** ElevenLabs,
OpenAI, Google Cloud Text-to-Speech and Azure Speech are called over plain HTTPS from
`dart:io` (`eleven_labs.dart`, `cloud_voices.dart`): no SDK of theirs is in the APK, no key
of ours, no proxy. Their terms bind the reader, whose account it is (§6.9).

**Rubber Band — GPL / commercial. Not used.** It was approved for pitch and time
stretching; as built, speed is each voice's own rate, a small WSOLA stretcher in Dart
(`TimeStretchStage`) serves a book's recorded narration, the cloud voices' kept sentences
and a natural voice's change of speed, and no pitch shifter was needed
([C-14](09-challenges-and-solutions.md#c-14)).

## 6.4 The per-voice trap

Even with a safe engine, **individual voices carry their own licences**, and Piper's
catalogue mixes public domain, CC0, CC-BY, MIT and several research-only or
non-commercial voices. There is no `commercial_ok` flag to filter on; the licence lives
in each voice's model card.

What still holds from the first design, and is built:

1. **Never enumerate an upstream voice list at run time and offer everything.** The app
   reads only its own catalogue (`app/assets/voices/catalog.json`), which
   `tools/voice_catalog.py` writes. A voice upstream adds next week is not offered until
   the script is run again and the change looked at (`--check` says what would change).
2. **Store the licence with the voice** and show it in the app. The script reads each
   voice's `MODEL_CARD` from `rhasspy/piper-voices` at a pinned revision (or, for the few
   that are not there, the model's own page) and records the licence's name, a note, and
   which of five kinds it is (`LicenceUse` in `neural_voices.dart`):

   | Kind | Shown as | Voices in 2.11.0 |
   |---|---|---|
   | `free` | Free for any use (public domain, CC0) | 61 |
   | `credit` | Free to use, on conditions (credit, share-alike, a notice) | 92 |
   | `noncommercial` | Non-commercial use only | 38 |
   | `restricted` | No licence granted | 2 |
   | `unclear` | Licence unclear | 24 |

   The counts are of the catalogue's 217 entries (180 Piper voices, 29 Kokoro and 8 Kitten
   speakers), unchanged since 1.4.0: the catalogue has not been made again since. The
   Kokoro and Kitten speakers are all `credit` (Apache-2.0, which asks for its notice). Each voice row shows its licence in a word or two, coloured by what it
   allows; a tap shows the whole of it.
3. **Honour attribution.** A voice's licence note says what its card asks for ("free to
   use with credit; changes share alike"), and a voice whose card asks to be named a
   certain way is listed so: Jenny as "Jenny (Dioco)".
4. **Re-audit on catalogue update**: run the script, read what changed.

What changed: the first design was an **allowlist of audited, permissive voices only**.
As built, the GitHub build lists the full-precision Piper voices sherpa-onnx converts,
the shared Kokoro and Kitten models and the Supertonic 3 INT8 pack, and lets
the reader see each licence before downloading; the Play build keeps the allowlist's
spirit, with a switch for the reader to widen it (§6.1).

## 6.5 Voice catalogue format

The first design hosted a signed JSON catalogue and cached it. As built, the catalogue
ships inside the app (`app/assets/voices/catalog.json`, "made by
tools/voice_catalog.py; do not edit by hand"), so the voice list works offline and
changes only with a release. Its shape:

```jsonc
{
  "about": "Natural voices TomeVoice offers. Made by tools/voice_catalog.py; …",
  "version": 1,
  "sources": { "models": "…/sherpa-onnx/releases/download/tts-models/ …",
               "cards": "https://huggingface.co/rhasspy/piper-voices (revision …)",
               "sherpaGenerator": "…/sherpa-onnx/blob/<commit>/scripts/piper/generate.py" },
  "packs": [
    { "id": "kokoro-multi-lang-v1_0", "engine": "kokoro", "name": "Kokoro",
      "blurb": "Bigger, slower and often more natural. Needs a fast phone.",
      "file": "model.onnx", "sampleRate": 24000, "bytes": 349886476,
      "minMemoryMb": 5200, "mustKeepUp": true, "licence": { … } }
  ],
  "voices": [
    { "id": "en_US-lessac-medium", "engine": "piper", "name": "Lessac", "locale": "en-US",
      "quality": "medium", "bytes": 67230653, "sampleRate": 22050, "speakers": 1,
      "sample": "https://huggingface.co/rhasspy/piper-voices/resolve/main/…/speaker_0.mp3",
      "licence": { "name": "Research licence", "use": "noncommercial", "note": "…",
                   "stated": "…", "dataset": "…", "card": "…" } },
    { "id": "kokoro-multi-lang-v1_0:af_heart", "engine": "kokoro",
      "pack": "kokoro-multi-lang-v1_0", "sid": 3, "lang": "en-us", "name": "Heart",
      "gender": "female", "grade": "A", "locale": "en-US", "quality": "high", … }
  ]
}
```

A speaker of a shared model names its `pack` and its speaker id (`sid`); its makers'
`grade` and the speaker's `gender` are shown where they say. `"frontend": "lexicon"` marks
the two Chinese voices read through a lexicon instead of eSpeak-NG
([04 §4.8](04-tts-engine-contract.md#48-phonemisation)).

`use` is set when the script is run, from what the model card says, not derived from a
string at run time.

## 6.6 Licence audit table

Status as of 2.11.2 (2026-12-02), and the build after it (2026-12-03), whose rows are
marked. Project licence: **GPL-3.0**; compatibility is judged
against that. Upstream licences change (Piper's did), so each row is to be re-checked when
its component is upgraded.

| Component | Licence | Verdict | Notes |
|---|---|---|---|
| **TomeVoice itself** | **GPL-3.0** | — | [ADR-014](10-decisions-adr.md#adr-014); `LICENSE` in the repository |
| sherpa-onnx (`sherpa_onnx` 1.13.8) | Apache-2.0 | **Used** | Bundles ONNX Runtime (MIT) and eSpeak-NG (GPL-3.0) |
| eSpeak-NG | GPL-3.0 | **Used** | Inside sherpa-onnx; see [C-22](09-challenges-and-solutions.md#c-22) |
| Kokoro-82M weights | Apache-2.0 | **Used** | Tier 2 |
| Kitten TTS nano 0.8 | Apache-2.0 | **Used** | |
| ElevenLabs, OpenAI, Google Cloud Text-to-Speech, Azure Speech | each service's terms, on the reader's own account | **Used, nothing shipped** | Both builds; plain HTTPS, no SDK in the APK (§6.9) |
| Piper voice models | **mixed, per voice** | **Shown per voice** | §6.4 |
| Piper engine (`piper1-gpl`) | GPL-3.0 | Compatible, unused | |
| Coqui XTTS v2 | CPML (non-commercial) | **Excluded** | Not free software |
| `edge-tts` | unsanctioned endpoint | **Excluded** | Terms, and anti-abuse tokens |
| PdfBox-Android 2.0.27.0 | Apache-2.0 | **Used** | PDF text; BouncyCastle's post-quantum tables left out |
| Tesseract4Android 4.9.0 | Apache-2.0 | **Used** | Bundles Tesseract, Leptonica, libjpeg and libpng |
| tessdata_fast (OCR language data) | Apache-2.0 | **Used** | Downloaded per language, never shipped |
| jump3r 1.0.5 (LAME 3.98.4 in Java) | LGPL-2.1 or later | **Used** | MP3 when saving as audio |
| QuickJS, `flutter_qjs` (pinned by commit) | MIT | **Used** | Web-novel sources |
| cheerio, htmlparser2 and friends, dayjs, core-js; protobufjs, long, @noble/ciphers | MIT, BSD-2/3-Clause, ISC, Apache-2.0 | **Used** | Bundled for LNReader plugins; listed in `app/assets/licenses/third_party.txt` |
| LNReader plugin host conventions | MIT | **Used** | The plugins themselves are downloaded from source lists, never shipped in the APK (a new install fetches two) |
| AndroidX WorkManager 2.10.0 | Apache-2.0 | **Used** | |
| Google Play Billing (`com.android.billingclient:billing` 9.2.1) | Android SDK licence (not open source) | **Used, Play build only**, from 2.16.0 | The GitHub build has a stand-in without it, and no BILLING permission (`tools/prepare_android.py`) |
| Google Play In-App Updates (`com.google.android.play:app-update` 2.1.0) | Google's Play Core SDK terms (not open source) | **Used, Play build only** | The GitHub build has a stand-in without it (`tools/prepare_android.py`) |
| `sqlite3` (Dart, FFI) over SQLite | MIT; SQLite public domain | **Used** | Each book's AI memory ([14](14-ai-companion.md)) |
| libarchive-android 1.1.6, over libarchive 3.8.1 (2.12.0) | Apache-2.0; libarchive BSD-2-Clause, with zlib (zlib), bzip2 (BSD-style), liblzma (0BSD), LZ4 (BSD-2), Zstandard (BSD-3), Mbed TLS (Apache-2.0) | **Used** | CBR and CB7 comics repacked on the phone. libarchive's own RAR readers, not RARLAB's UnRAR, whose licence is not GPL-compatible ([ADR-030](10-decisions-adr.md#adr-030)); listed in `third_party.txt` |
| DjVu decoders ported from DjVuLibre (`zp`, `bzz`, `jb2`, `iw44`) | GPL-2.0-or-later | **Used** | BZZ since 1.6.0 (a DjVu's text); since 2.12.0 the ZP-coder split out of it, and `jb2` and `iw44` added, for drawing a DjVu with no text layer. Each file carries its SPDX line and DjVuLibre's copyright; credited under About → licences since then (`main.dart`) |
| StarDict dictionaries (2.12.0) | each dictionary its own | **Used, nothing shipped** | The reader adds them; TomeVoice only reads the format ([ADR-033](10-decisions-adr.md#adr-033)) |
| Apache POI test files (2.12.0) | Apache-2.0 | **Tests only** | Two `.doc` files in `packages/tomevoice_document/test/fixtures/`; not in the APK |
| Flutter, Dart, `archive`, `xml`, `crypto`, `scrollable_positioned_list`, `material_color_utilities` | BSD-3-Clause, MIT, Apache-2.0 | **Used** | |
| Bodoni Moda, Figtree, Newsreader, Literata, Doto, Caveat; for the scenes Pirata One, Uncial Antiqua, Almendra, Cinzel, Cormorant Garamond, Marcellus SC, IM Fell English | SIL OFL 1.1 | **Used** | Bundled, licence texts in `app/assets/fonts/` ([ADR-018](10-decisions-adr.md#adr-018)) |
| Scene art (`app/assets/scenes/`) | public domain or CC0 (Durand, Grimshaw, NASA, Morris, Redouté, Hokusai); CC BY 2.0 (the Dungeon photograph, credited); made for TomeVoice with ChatGPT image generation (Black rose, Silver dragon, Old tome) | **Used** | Credits in `app/assets/licenses/third_party.txt`, shown under About → licences |
| *Pride and Prejudice* (the starter book) | public domain; Project Gutenberg's licence inside the book | **Used** | Project Gutenberg's #1342, unchanged |
| PDFium through `pdfrx`, miniaudio, Drift, `flutter_inappwebview`, Rubber Band, a CMUdict lexicon | various | **Not used** | Planned in the first design, not needed by what was built |

**Open items from the first design, closed or moot:**

1. The per-voice audit: done as the catalogue's licence field, shown per voice; the
   allowlist became a choice left to the reader (§6.4).
2. Reading fonts: chosen (ADR-018), all OFL.
3. Rubber Band's terms: moot, not used.
4. The GPL-3.0 `LICENSE` file: in the repository, and the source is public. Per-file
   licence headers were not added.
5. Store listing requirements for GPL-3.0: there is a Google Play build now, made from
   the same source with `--dart-define=TV_STORE=play` (`store_build.dart`), which leaves
   out the voices that are not open (§6.1)
   ([07 §7.8](07-platform-android.md#78-play-store-compliance-checklist)).

## 6.7 Voice download and storage

**Downloader** (`neural_voices.dart`). From sherpa-onnx's GitHub release, resumable (a
download cut off goes on from where it stopped; a broken archive starts over), and
unpacked file by file on another isolate so memory stays small whatever the voice's
size. Since 2.3.0 a download keeps going with TomeVoice behind other apps or the screen
off, under one quiet notification with **Stop**. There is no Wi-Fi-only rule; a warning
before the first download says what voices cost.

**Storage.** In the library folder's `voices/` (the app's external files folder), one
folder per model, with the phone's speed test result beside it. **Never backed up**: a
backup leaves natural voices out, as they are a download away, and since 2.6.0 a restore
that replaces the library keeps the voices already on the phone
([11](11-data-model-and-storage.md)).

**Size discipline.** No voice ships in the APK; the release APK was about 27 MB at
1.0.0. Remove and Remove all take voices off the phone at any time; nothing is deleted
without the reader asking.

**Preview before download.** Every voice but one (`fa_en-rezahedayatfar-ibrahimwalk-medium`) has a sample to hear first,
streamed (about 100 KB), so nobody spends 125 MB on a voice they dislike.

## 6.8 Store-facing disclosure

What the app says, and its Google Play listing should:

- Natural voices are synthetic, made on the phone by open models; their recordings'
  licences are shown.
- Natural voices send no text anywhere. The phone's own voices are the phone's: some of
  Google's need the internet, and TomeVoice says so when one cannot reach it.
- Voices on the reader's own key (both builds) send each sentence to the service the
  reader chose, with their key, and to nobody else (§6.9).
- TomeVoice collects nothing about listening: no account, no analytics. The voice log
  stays on the phone until the reader shares it. "Report a problem" shows exactly what it
  would send and opens a GitHub issue (an email in the Play build) for the reader to send
  themselves.

## 6.9 Voices on the reader's own key

Built in 2.9.0 ([04 §4.11](04-tts-engine-contract.md#411-voices-on-the-readers-own-key)).
The licensing position is simple because TomeVoice licenses nothing here:

- **No licence of ours.** The voices are the reader's own account with ElevenLabs, OpenAI,
  Google Cloud or Microsoft Azure, paid by that account and used under that service's
  terms. The ElevenLabs voices listed are the account's own (or its library's defaults).
  TomeVoice ships no voice, model or SDK of theirs, holds no key of its own, and runs no
  server or proxy: the phone sends each sentence straight to the service.
- **The key stays the reader's.** It is kept only once the service has accepted it, in
  `Secrets` in the app's own storage, never in a backup, and shown only by its last four
  characters. Removing it leaves the sentences already made until the reader clears them.
- **What is made is kept for that reader only.** Each sentence is asked for once and kept
  on the phone, so hearing it again costs nothing; nothing of it goes into backups or sync.
  Saving a book as audio in one of these voices says what it may cost first.
- **In both builds.** The Google Play build left them out through 2.12.0; after it, they are
  there as in the GitHub build, and Play's Data safety form declares the book's text
  shared with the service the reader picks (optional, at the reader's request, over HTTPS).
- **Cost, not licence, is what the reader is told:** about $4 to $30 a million characters
  at the cloud services (free characters each month at Google and Azure), ElevenLabs in
  its own credits.

## 6.10 Hyphenation patterns (2.15.0)

The hyph-utf8 sets shipped in `app/assets/hyphenation/`, each with its copyright and
licence in the file and in `LICENCES.txt` (shown with the About screen's licences):

| Set | Source | Licence | Bytes |
|---|---|---|---|
| en-us (English default) | hyph-en-us | all-permissive notice | 32,185 |
| en-gb (en-GB/AU/NZ/IE/IN/ZA) | hyph-en-gb | MIT | 56,319 |
| fr | hyph-fr | MIT | 9,798 |
| es | hyph-es | MIT | 41,412 |
| it | hyph-it | MIT (dual LPPL/MIT) | 3,196 |
| pt | hyph-pt | BSD-3-Clause | 4,113 |
| nl | hyph-nl | MIT | 85,201 |

About 235 KB as text, about 110 KB in the APK. Russian's patterns are LPPL 1.2 only and
stay out (not GPL compatible).
