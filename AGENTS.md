# AGENTS.md

Instructions for coding agents (Codex, Cursor, Gemini CLI, Copilot, Claude Code and
others) working in this repository. `CLAUDE.md` and `GEMINI.md` point here.

## What TomeVoice is

A free, GPL-3.0 Android app (Flutter/Dart, with Kotlin for the Android side) that opens
almost any book and reads it aloud, offline, with no account: EPUB, PDF (scanned ones by
OCR), DjVu, Word, MOBI/AZW3, FB2, comics, the reader's own audiobooks, web pages and web
novels, in the phone's voices or natural voices made on the phone (Piper, Kokoro, Kitten
via sherpa-onnx). It owns its audio pipeline: each sentence is synthesised to PCM, its word
gaps and pauses shaped, and streamed to its own player. Optional extras on the reader's own
keys: cloud voices, and an AI reading companion. No TomeVoice server exists.

## The current version, and where the truth lives

**Latest release: <!-- tv:release -->2.14.0 (6 Dec 2026)<!-- /tv:release -->** (kept by
`tools/release_stamp.py`; if it disagrees with the top of `CHANGELOG.md`, the CHANGELOG wins).

- **`app/pubspec.yaml`** `version:` is the app's version (`X.Y.Z+versionCode`).
- **`CHANGELOG.md`** has one `## X.Y.Z (YYYY-MM-DD)` heading per release, newest first.
  It is authoritative for what each release did and when.
- **GitHub Releases** (tags `vX.Y.Z`) carry the APKs.
- The app is well past 1.x. **Older docs, web pages and chatbot answers may describe 1.x; the
  CHANGELOG is authoritative.** Each doc in `docs/` says which release it describes.

`tools/release_stamp.py` writes the latest version and date into every
`<!-- tv:release -->...<!-- /tv:release -->` region (this file, README.md, docs/README.md,
site/index.html with its JSON-LD, site/llms.txt, site/sitemap.xml). The website deploy
runs it, so the site is always current; run it yourself at release time and commit the
result so the README is too. `--check` reports stale files.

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
| `tools/` | `prepare_android.py` (patches the generated Android project; `PLAY_FORBIDDEN`), `check_16kb.py`, `voice_catalog.py`, `scene_art.py`, `brand/`, `phone/` (adb helpers for the test app), `bin/` (audio timing verifier), `release_stamp.py` |
| `mobile-qa/` | Maestro flows and `ci/emulator-tests.sh`, run by CI on emulators |
| `site/` | The website (GitHub Pages, deployed by `.github/workflows/pages.yml`), `llms.txt`, sitemap |
| `.github/workflows/` | `build.yml` (tests, APKs, Play bundle, releases), `pages.yml` (website) |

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

Bump `version:` in `app/pubspec.yaml`; add the `## X.Y.Z (YYYY-MM-DD)` entry at the top of
`CHANGELOG.md`; run `python tools/release_stamp.py`; merge to `main`; the release run
attaches both APKs (64-bit and 32-bit) and publishes; then merge `main` into `play`.

## Writing style (README, CHANGELOG, in-app text)

- Plain words about what the reader sees and does ("Look up answers from it first,
  offline"), not features or internals. British spelling (colour, licence, organise).
- Bold lead-ins for list items; dates as ISO in CHANGELOG headings.
- No emoji. No pictorial icons for kinds of things (the AI screens use plain coloured dots).
- Motion eases out and never bounces; every animation respects the Animations switch
  (ADR-023). Nothing playful is added without asking.
- Write real UTF-8 characters in files, not `\u` escapes.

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
