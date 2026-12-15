# Contributing to TomeVoice

Thank you for wanting to help. TomeVoice is a free, GPL-3.0 Android app that opens almost
any book and reads it aloud. It has no account, no server and no tracking, and it should
stay that way.

## Reporting a problem

- **From the app:** About → **Report a problem** fills in a new issue with the app and
  Android version, your phone's model and recent errors (never your books' titles or
  text), and shows you all of it before anything is sent.
- **A voice that sounds wrong:** use the **A voice sounds wrong** form, and add the
  Voice log from About → **Voice log**. Name the voice and give a sentence where you hear
  it; "sounds robotic" alone cannot be acted on.
- **A security problem:** report it privately, as [SECURITY.md](SECURITY.md) says.

## Suggesting an idea

Open an issue with the **An idea** form, one idea per issue. Say what you were doing when
you missed it and what you do today instead: an idea from real reading is far easier to
get right than a list of features.

Some things are left out on purpose, and issues asking for them will be closed:

- opening DRM-protected books;
- an account, or any TomeVoice server;
- AI running on the phone, or a translated interface;
- voices through unofficial endpoints (edge-tts), or voices whose licence forbids use in a
  free app (Coqui XTTS).

The reasons are in the decision log, [docs/10](../docs/10-decisions-adr.md).

## Changing the code

Anything bigger than a small fix: open an issue first, so we can agree on the shape
before you spend the time.

1. **Read [AGENTS.md](../AGENTS.md).** It is the map of the repository, written for
   people and coding assistants alike: where everything lives, the two builds, branches,
   style and licensing. The design is in [docs/](../docs/README.md).
2. **Branch from `main`.** Never name a branch like a release tag (`v2.16.0`).
3. **Keep the Google Play build in mind.** A difference between the GitHub and the Play
   build is one `playBuild` check (`app/lib/store_build.dart`), guarded by
   `app/test/play_build_test.dart`.
4. **Tests run on GitHub Actions.** A pull request runs the analyser, every test, the APK
   build and the emulator flows. There is no committed `android/` folder: CI runs
   `flutter create` and lays `app/android_overlay/` over it (see
   [docs/13](../docs/13-testing-and-qa.md)). The pure-Dart packages in `packages/` can be
   tested on their own with `dart test`.
5. **Add a line under `## Unreleased`** at the top of `CHANGELOG.md`, in plain words about
   what a reader sees.

### The rules every change keeps

- **Licences.** Every new dependency must be GPL-3.0 compatible, with its licence noted
  beside it in `app/pubspec.yaml`. Natural voices come only from the audited list in
  [docs/06](../docs/06-voice-catalog-and-licensing.md).
- **Privacy.** Keys (AI and voices) stay on the phone and out of backups. Nothing is sent
  anywhere the reader has not chosen. Never commit a key or a secret.
- **Words.** Plain words about what the reader sees and does, British spelling (colour,
  licence), no emoji, no pictorial icons for kinds of things.
- **Motion.** Eases out, never bounces, and respects the Animations switch in Settings.

### Coding assistants

Changes written with an AI assistant are welcome. You are still the author: read every
line, check it against the rules above, and say in the pull request how you tested it.
The same goes for issues: write about your own reading, not a list a chatbot made.

## Licence

TomeVoice is GPL-3.0. By sending a pull request you agree that your change is released
under the same licence.

## Behaviour

Everyone here follows the [Code of Conduct](CODE_OF_CONDUCT.md).
