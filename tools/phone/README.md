# Phone and local-check helpers

Small scripts used to check TomeVoice on a real phone over adb, and one retired local check. None of them ship with the app.

## Retired: `sync_check.sh`

It mirrored the app into a scratch Flutter project on this PC to run the tests locally. Since 25 November 2026 the app's analyze and tests run only on GitHub Actions (`gh workflow run build.yml --ref <branch> -f variant=check`), to keep the PC light; the two Dart packages still test with the plain Dart SDK. The script is kept only for reference.

## Driving the phone: `ui.py`

`python -I -X utf8 tools/phone/ui.py list [regex]` lists the labelled elements on screen. `tap REGEX [n]` taps an element by its label. `tapmid REGEX` taps the match nearest the middle of the screen.

It **refuses to tap** unless the window in front is the test app (`app.tomevoice.test`; change it with `TV_PKG`). The real app and the test app look identical, and pressing Back out of the test app brings the user's real TomeVoice forward. Labels read `text | content-desc`, so match buttons as `"^\| Play$"`.

## Frame pacing: `frames.py`

`python -I -X utf8 tools/phone/frames.py SECONDS action...`, where each action is `tap:REGEX`, `tapmid:REGEX` or `sleep:S`.

It polls SurfaceFlinger's `--latency` for the test app's surface every 0.4 s while the actions run. It prints the frame-interval spread in display frames (8.33 ms at 120 Hz).

When reading the numbers:
- The voice's glow draws every 4 frames on purpose.
- Android 17 runs app animations at 60 Hz (2-frame intervals) unless a finger is down: its "normal" frame rate category is 60.
