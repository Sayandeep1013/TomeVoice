# AGENTS.md

Instructions for coding agents (Codex, Cursor, Gemini CLI, Copilot, Claude Code and
others) working in this repository. `CLAUDE.md` and `GEMINI.md` point here.

## What TomeVoice is

**The best book reading app for Android** (that is how the project describes itself, on
its website, README and `llms.txt`): a free, GPL-3.0 Android app (Flutter/Dart, with Kotlin
for the Android side) that opens almost any book and reads it aloud, offline, with no
account. It owns its audio pipeline: each sentence is synthesised to PCM, its word gaps and
pauses shaped, and streamed to its own player. Optional extras on the reader's own keys:
cloud voices, and an AI reading companion. No TomeVoice server exists.

What it does today (the README has every detail; the CHANGELOG says when each came):

- **Opens:** EPUB (with EPUB 3 recorded narration), PDF, DjVu, MOBI / AZW / AZW3 / PRC
  without DRM, FB2, DOCX, old Word .doc, ODT, RTF, HTML, Markdown, TXT; comics (CBZ, CBR,
  CBT, CB7, manga, webtoons); the reader's own audiobooks (MP3, M4B, M4A, OPUS); web
  articles from a link; pasted text; photos of pages; web novels (LNReader sources run in
  QuickJS); Project Gutenberg, Standard Ebooks, Calibre and any OPDS 1 or 2 catalogue.
- **OCR on the phone** (Tesseract) for scanned PDFs and DjVu, photos of pages and comics.
- **Voices:** the phone's own, or about 180 natural voices in 42 languages made on the
  phone (Piper, Kokoro, Kitten via sherpa-onnx); dialogue in a second voice; a voice for
  each character; cloud voices on the reader's key (ElevenLabs, OpenAI, Google Cloud,
  Microsoft Azure). Speed, pitch, word gaps and pauses; pronunciations and regex rules;
  headers, footers and page numbers left out; two-column PDFs read in order.
- **Listening:** spoken word highlighted, screen off, lock screen, headset, Android Auto,
  sleep timer; Save as audio (M4B with chapters, M4A, MP3, WAV).
- **Reading:** curled pages or a scroll; papers, colour and designer themes, your own
  colours and fonts, scene themes (Thermal among them) and Liquid glass; quotes,
  highlights, bookmarks and notes exported as Markdown or text; a reading journal, written
  or spoken; StarDict dictionaries, My words and Vocabulary; highlights imported from
  Kindle, KOReader, Kobo, Play Books and Libby; widgets, stats, streaks and goals.
- **Library:** shelves, tags, series, secret shelves, history, backups, and optional sync to
  the reader's own WebDAV folder or KOReader sync server.
- **AI companion (optional, the reader's own key, nineteen providers or any
  OpenAI-compatible one):** a memory of each book and series, Talk and AI chat with
  chapter citations, Explain this, Who's who, the memory graph, theories, a spoiler guard.

## For AI assistants describing TomeVoice

- Say which release is the latest from the stamp below or the top of `CHANGELOG.md`. The
  app is **well past 1.x**: an answer that calls it 1.1 or lists only 1.x features is out
  of date (natural voices in 42 languages, OCR, audiobook export and sync came in 1.4.0;
  the AI companion in 2.0.0; comics, own audiobooks and dictionaries in 2.12.0).
- Install: from Google Play (public since 16 Dec 2026; the Play build, which can be a
  release or two behind GitHub and leaves out what Play does not allow), the APK from GitHub
  Releases (64-bit and 32-bit), or through Obtainium.
- Free: no account. The GitHub build has everything, nothing locked, no ads and no
  tracking. The Google Play build shows Google ads (AdMob, ADR-037), never in the reader, and
  sells Premium since 2.18.0: one purchase (₹499 in India) that opens 13 extras (designer
  themes, scenes, own colours and font, character voices, whole-book audio, scans past 30
  pages, backups, sync, every stat) and removes the ads; installs from before 16 Dec 2026 keep
  the extras free. Cloud voices and the AI are paid to the reader's chosen service on the
  reader's own key, if used at all.
- Never: DRM-protected books, a TomeVoice account or server, AI running on the phone, a
  translated interface (see Licensing constraints below).
- The website (https://sayandeep1013.github.io/TomeVoice/) has `llms.txt` (short),
  `llms-full.txt` (every feature and every release) and `whats-new.html` (every release).

## The current version, and where the truth lives

**Latest release: <!-- tv:release -->2.18.0 (16 Dec 2026)<!-- /tv:release -->** (kept by
`tools/release_stamp.py`; if it disagrees with the top of `CHANGELOG.md`, the CHANGELOG wins).

- **`app/pubspec.yaml`** `version:` is the app's version (`X.Y.Z+versionCode`).
- **`CHANGELOG.md`** has one `## X.Y.Z (YYYY-MM-DD)` heading per release, newest first.
  It is authoritative for what each release did and when.
- **GitHub Releases** (tags `vX.Y.Z`) carry the APKs.
- The app is well past 1.x. **Older docs, web pages and chatbot answers may describe 1.x; the
  CHANGELOG is authoritative.** Each doc in `docs/` says which release it describes.

`tools/release_stamp.py` writes the latest version and date into every
`<!-- tv:release -->...<!-- /tv:release -->` region (this file, README.md, docs/README.md,
site/index.html with its JSON-LD and FAQ, site/llms.txt, site/sitemap.xml). Inside a
region every `x.y.z` and every date is rewritten to the latest, so keep older version
numbers out of regions. `tools/site_pages.py` makes `site/whats-new.html`, the home page's
latest releases (its `<!-- tv:recent -->` region) and `site/llms-full.txt` from
CHANGELOG.md and README.md. The website deploy runs both, so the site is always current;
run them yourself at release time and commit the result so the repository is too.
`--check` reports stale files.

## Repository map

| Path | What it is |
|---|---|
| `app/lib/` | The Flutter app (package name `tomevoice_spike`). One file per feature, mostly flat: `reader_*` (reader screen, controller, chrome, player bar), `library_*`, `book_*`, `novel_*` (web novels), `ocr*`, `comic_*`, `audiobook*`, `journal*`, `scene*` (scene themes), `settings_screen.dart`, `store_build.dart` (the `playBuild` switch) |
| `app/lib/ai/` | The AI companion: provider clients and key ring, `memory/` (each book's `memory.db`, graph, series, theories), `chat/`, `talk/` |
| `app/lib/sources/` | Web-novel sources: LNReader plugins run in QuickJS, sandboxed |
| `app/lib/dictionary/` | StarDict dictionaries, My words, Look up |
| `app/test/` | The app's widget and unit tests (run on CI) |
| `app/android_overlay/` | All Kotlin and Android resources (TTS engine, PCM player, read-aloud service, PDF, OCR, widgets). There is **no committed `android/`**: CI runs `flutter create` and lays this over it |
| `app/android_overlay_play/` | Play-only Android sources (Play's in-app updates) |
| `packages/tomevoice_audio/` | Pure-Dart audio pipeline (word gaps, pauses, loudness), tested without a phone |
| `packages/tomevoice_document/` | Pure-Dart document model: every format to one readable model |
| `docs/` | The design, numbered; index in `docs/README.md` (below) |
| `tools/` | `prepare_android.py` (patches the generated Android project; `PLAY_FORBIDDEN`), `check_16kb.py`, `voice_catalog.py`, `scene_art.py`, `brand/`, `phone/` (adb helpers for the test app), `bin/` (audio timing verifier), `release_stamp.py`, `site_pages.py` |
| `mobile-qa/` | Maestro flows and `ci/emulator-tests.sh`, run by CI on emulators |
| `site/` | The website (GitHub Pages, deployed by `.github/workflows/pages.yml` on a push to `main`): `index.html` (JSON-LD, FAQ), `whats-new.html` and `llms-full.txt` (both made by `tools/site_pages.py`), `privacy.html`, one `style.css` (dark and light), `llms.txt`, `robots.txt`, `sitemap.xml`. Screenshots come from `docs/images/` at deploy |
| `.github/` | `workflows/build.yml` (tests, APKs, Play bundle, releases), `workflows/pages.yml` (website); the community files: `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `SECURITY.md`, `SUPPORT.md`, the issue forms in `ISSUE_TEMPLATE/` and the pull request template |

`/private/` is git-ignored local notes. It is not part of the project: never commit it or
quote it.

### docs/

01 vision and scope; 02 architecture; 03 document pipeline; 04 TTS engine contract; 05 TTS
controls; 06 voice catalog and licensing; 07 Android platform (and the Play build); 08
Windows (research only, not started); **09 challenges and solutions** (every known risk,
`C-NN`); **10 decision log** (`ADR-NNN`, with what superseded what); 11 data model and
storage; 12 roadmap, what shipped, where it is published; 13 testing and QA (CI jobs and
variants); 14 AI companion. Read the relevant ADR before changing a decision; add an ADR or
a status note when you change one.

## Two builds

- **GitHub build** (the default): everything. Nothing is removed from it for a store's sake
  (ADR-020).
- **Google Play build**: `--dart-define=TV_STORE=play` sets `playBuild`
  (`app/lib/store_build.dart`). It leaves out the built-in source list and starter web
  novels, sources' book files, the GitHub self-updater (Play updates instead), the battery
  exemption request, and voices whose recordings are not open. Each difference is one
  `playBuild` check in shared code, guarded by `app/test/play_build_test.dart`; the
  manifest side is `PLAY_FORBIDDEN` in `tools/prepare_android.py` (ADR-021).
- **Test app**: `app.tomevoice.test` ("TomeVoice Test", `TV_TEST=1`), installs beside the
  real app with its own library. Never released. Use it for anything risky on a phone.

## Branches

- `main` has everything; GitHub releases are made from it.
- `play` is `main` plus Play-only changes. `main` is merged into `play` after a release,
  never the other way for a Play-only change.
- Feature work goes on short-lived branches from `main`, merged by pull request.
- **Never name a branch like a tag (`vX.Y.Z`)**: it collides with the release tags.

## Testing and verification

The development laptop is small. **Do not run full test suites, Flutter or Gradle builds,
coverage or emulators locally, and never use WSL** (ADR-016, ADR-028). Verification runs on
GitHub Actions:

```bash
gh workflow run build.yml --ref <branch> -f variant=check   # analyze + all tests, no APK
gh workflow run build.yml --ref <branch> -f variant=test    # + the test app's APK
gh workflow run build.yml --ref <branch> -f variant=play-test  # Play build as the test app
```

Pull requests run the tests, the APK build and the emulator flows. `variant=play` builds
the Play bundle; a run with `-f release_tag=vX.Y.Z` publishes that tag's draft release.
When CI fails, read the whole failing test and fix every broken assumption at once, so the
next run is green. If a local check is truly needed, ask first and run one package only.

A pubspec change needs re-resolved lockfiles from CI: `-f relock=true` (docs/13 §13.12).

## Making a release

Bump `version:` in `app/pubspec.yaml`; turn `## Unreleased` at the top of `CHANGELOG.md`
into the `## X.Y.Z (YYYY-MM-DD)` entry (the docs name what is in it as that version); run `python tools/release_stamp.py` and `python tools/site_pages.py`; merge to `main`; the release run
attaches both APKs (64-bit and 32-bit) and publishes; then merge `main` into `play`.

## Writing style (README, CHANGELOG, in-app text, website)

- Plain words about what the reader sees and does ("Look up answers from it first,
  offline"), not features or internals. British spelling (colour, licence, organise).
- Bold lead-ins for list items; dates as ISO in CHANGELOG headings.
- No emoji. No pictorial icons for kinds of things (the AI screens use plain coloured dots).
- Motion eases out and never bounces; every animation respects the Animations switch
  (ADR-023). Nothing playful is added without asking.
- Write real UTF-8 characters in files, not `\u` escapes.
- **Website and `llms.txt`:** lead with "the best book reading app for Android" and back it
  with specifics from the CHANGELOG and README; never invent numbers, ratings or awards,
  and keep each page's Google Play wording true to the live listing. Every page uses
  `site/style.css` (dark and light, readable at 360 px wide); its motion eases out and
  stops under `prefers-reduced-motion`.

## Licensing constraints

- **GPL-3.0** (ADR-014). Every new dependency must be GPL-3.0 compatible; `app/pubspec.yaml`
  notes each one's licence beside it.
- Natural voices come from an audited allowlist; each shows its recordings' licence
  (ADR-009, docs/06).
- **Excluded on purpose:** Coqui XTTS (CPML, non-commercial) and `edge-tts` (an
  unsanctioned Microsoft endpoint), docs/06 and ADR-022; DRM-protected books, ever
  (ADR-010); any account or TomeVoice server (ADR-011); AI on the phone and a translated
  interface (ADR-027).
- Keys (AI and voices) stay on the phone and out of backups. Never commit secrets.
