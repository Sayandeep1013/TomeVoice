# 07 — Platform: Android

As of 2.12.0 (3 December 2026; what it added is marked *2.12.0*). There is no `android/` folder in the repository: CI runs
`flutter create`, copies `app/android_overlay/` over what it made, and
`tools/prepare_android.py` writes the manifest's permissions, services, receivers and
activity-aliases and the Gradle settings ([app/android_overlay/README.md](../app/android_overlay/README.md)).
What this chapter says of the manifest is what that script writes.

## 7.1 Targets and deadlines

| | |
|---|---|
| Minimum SDK | 26 (Android 8.0) |
| Target SDK | **36 (Android 16)** |
| ABIs | arm64-v8a (the main APK), armeabi-v7a (`TomeVoice-<version>-32bit.apk`); x86_64 only for CI's emulator |
| Distribution | APKs on GitHub Releases, signed with one key so each update installs over the last; the app offers new versions itself, from GitHub. A separate Google Play build (`TV_STORE=play`) is in closed testing; it offers Play's own updates in the app ([7.8](#78-play-store-compliance-checklist)) |
| Application id | `app.tomevoice` since 0.6 (never to change again); the Kotlin package is still `app.tomevoice.tomevoice_spike`. CI's `variant=test` builds `app.tomevoice.test` ("TomeVoice Test", `TV_APP_ID` / `TV_APP_LABEL`), which installs beside the real app with a library of its own and is never released |

**The target-SDK deadline has already passed.** As of 31 August 2026, new apps and
updates on Google Play must target Android 16 (API 36); existing apps must target at
least API 35. An extension route to 1 November 2026 exists but does not apply to a new
app. There is no version of this project that ships targeting anything older, so API 36
is a starting constraint rather than a migration task — which is a small mercy.

**16 KB page alignment is mandatory.** Android 16 supports devices with a 16 KB memory
page size, and every native library we ship must be aligned to 16 KB boundaries. It is a
build-flag problem, not a code problem, but it fails at *runtime on real devices* rather
than at build time, so it needs an explicit automated check. See
[C-28](09-challenges-and-solutions.md#c-28).

*As built:* the native libraries come in through packages (Flutter's engine, sherpa-onnx
with ONNX Runtime, QuickJS, Tesseract with Leptonica, libjpeg and libpng, and since 2.12.0
libarchive through libarchive-android, about 0.9 MB a CPU, for comics in RAR and 7-Zip);
there is no native code of TomeVoice's own. CI's "Check the APKs" step runs
`tools/check_16kb.py` on each APK: OCR's libraries must be aligned (a failure stops the
run), and any other 64-bit library that is not, libarchive's among them, is warned about.
32-bit phones have 4 KB pages only.

**Memory limits are tightening.** Android 17 introduces explicit per-app memory limits.
Combined with Kokoro's several-hundred-megabyte runtime footprint, this makes device
gating for Tier 2 voices a correctness requirement, not an optimisation.

## 7.2 Background playback

This is where TTS reader apps most often fail, and users judge them entirely on it. An
app that stops reading when the screen locks is not a usable audiobook app.

**Foreground service.** Since Android 14, every foreground service must declare a type
and hold the matching permission. Reading aloud uses `mediaPlayback`, which is permitted
to run indefinitely provided a persistent notification is shown.

```xml
<uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK" />
<uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC" />
<uses-permission android:name="android.permission.WAKE_LOCK" />
<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />

<service
    android:name=".ReadAloudService"
    android:exported="true"
    android:foregroundServiceType="mediaPlayback">
    <intent-filter>
        <action android:name="android.media.browse.MediaBrowserService" />
    </intent-filter>
</service>
```

*As built*, four foreground services, each with the one type its work is:

| Service | Type | What it does |
|---|---|---|
| `ReadAloudService` | `mediaPlayback` | Reading aloud: the card, the media session, the media browser (exported for the resume card and Android Auto). After 2.11.2 an audiobook the reader has plays under the same service and card, through `AudiobookPlayer.kt` (Android's `MediaPlayer` on the reading's audio attributes, its speed changed with the pitch kept), with the same lock screen, headset buttons and audio focus as a voice |
| `KeepAliveService` (`KeepAlive.kt`) | `dataSync` | Long jobs the app's Dart does: chapters downloading, a book's memory being built, a voice downloading ([below](#long-jobs-in-the-background-23)) |
| `OcrService` (`Ocr.kt`) | `dataSync` | Scanned pages read by OCR, with the screen off ([03 §3.3](03-document-pipeline.md#33-pdf-the-hard-one)) |
| `AudioExportService` (`AudioExport.kt`) | `dataSync` | Saving a book as audio (AAC in MP4, MP3, or WAV since 2.11.0), with the screen off |

The other permissions: `INTERNET` and `ACCESS_NETWORK_STATE`; `RECORD_AUDIO`, asked for
only when the reader taps the microphone (speaking into the journal or to AI chat,
`Dictation.kt`, Android's own speech recogniser); `USE_BIOMETRIC`, for the secret shelf's
lock (`BiometricPrompt`, the phone's PIN allowed too); and, in the GitHub build only,
`REQUEST_INSTALL_PACKAGES` (its own updates) and `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`
([7.4](#74-oem-battery-management)). There is no `CAMERA` permission: photos of pages
(2.11.0) are taken by the phone's camera app through `ACTION_IMAGE_CAPTURE`, and an app
that declares `CAMERA` must hold it before it may even ask the camera app, so CI's check
of the Play app bundle fails if the merged manifest declares it ([7.5](#75-file-access)).
A comic's pages are read by OCR (since 2.12.0, `ComicOcr.kt`) through `ReadingCore`, the
engine that outlives the activity, so a comic listened to goes on with the screen off
under the reading's own service. Two WorkManager jobs run with the app closed, each in
a Flutter engine of its own and never beside the app's: the check for new chapters
(`NovelCheckWorker.kt`) and memories built every hour or so (`MemoryBuildWorker.kt`).

Constraints to respect:

- The service must be started **from the foreground** (a user tapping play), then it may
  continue in the background. Background-initiated starts throw
  `ForegroundServiceStartNotAllowedException`.
- On Android 15+, a `BOOT_COMPLETED` receiver **may not** launch a `mediaPlayback`
  foreground service. "Resume reading on boot" is therefore not implementable and should
  not be designed.
- The notification must be genuinely useful — title, chapter, play/pause, ±30 s or
  ±sentence, and a close action.
  - *As built (v0.5.0):* on Android 13+ the card in the shade is drawn from the
    MediaSession, not from the notification's actions. Its controls are the
    PlaybackState's: play/pause, previous/next (by chapter), a seek bar through the
    chapter (`ACTION_SEEK_TO` plus `METADATA_KEY_DURATION`), and up to two custom actions
    (here, speed and Save). The picture is `METADATA_KEY_ALBUM_ART`, and the card takes its colours
    from it. The notification's small icon is drawn top left, so it must be the app's
    mark, not a state. The notification's own actions (with Stop) still serve Android 12
    and older.

**MediaSession.** A `MediaSession` gives us lock-screen controls, Bluetooth headset
buttons, Android Auto, Wear, and the system media output switcher. It also makes the
system treat us as a real media app for audio-focus arbitration. This is not optional
polish; without it, headset play/pause simply will not work.

Metadata should read like an audiobook: book title as album, chapter as track, author as
artist, cover as artwork, and duration/position from the scheduler's estimate so the
scrubber works.

**As built (1.4.0): the voice outlives the activity.** Reading is Dart's
(the scheduler, `BackgroundReading`), so the Flutter engine must outlive `MainActivity`:

- **One engine.** `ReadingCore.kt` keeps a single `FlutterEngine` in
  `FlutterEngineCache` (`"tomevoice"`). `MainActivity.provideFlutterEngine` returns it;
  `ReadAloudService` makes it when there is no activity and runs `backgroundMain()`
  (`lib/main.dart`) on it: the library is opened and the book read, nothing drawn. When
  an activity attaches to an engine already running Dart, `MainActivity` sends a
  `shown` event and Dart builds the app if it only read (`backgroundMain`) and applies
  edge to edge to the new window (each activity has its own `PlatformPlugin`); a
  widget's request is re-sent, and Back goes to Flutter until it next reports
  whether it can pop (`setFrameworkHandlesBack(true)`: it reported to the old
  activity).
- **Reading's calls are the engine's.** The voice (one warm `TextToSpeech`), the
  `PcmPlayer`, audio focus and the noisy receiver (on the application context), and the
  card live in `ReadingCore`, which answers `listEngines`, `synthesise`, `player*`,
  `requestFocus`, `session` and the new calls with or without an activity
  (`ReadingCore.handle`). `MainActivity` puts its own handler on the channel while
  attached (asking `ReadingCore` first) and answers pickers, the window and prompts;
  with no activity `ReadingCore.alone` answers what needs no screen (`outputDir`,
  `webUserAgent`, `refreshWidgets`...) and quietly turns down the rest.
- **The engine goes** when an activity that is finishing lets go with nothing being
  read (`shouldDestroyEngineWithHost`, decided in `cleanUpFlutterEngine`), or 3 s after
  a reading ends with no activity (`ReadingCore.idle`). The next opening starts afresh,
  as before.
- **One library.** `openLibrary()` (`home_shell.dart`) opens the store, prefs, sources,
  rules, marks, stats and natural voices once per folder: the shelves and a book read
  with no screen share one `LibraryStore` (two would write over each other's
  `library.json`).

| Path | What happens |
|---|---|
| App opened | A new engine runs `main()`; or the cached one is shown (`shown`: built if needed, edge to edge again) |
| Back at the root | `moveTaskToBack` (unchanged): the activity is kept, the voice reads on |
| Home | The activity stops, stays attached; the voice reads on |
| Swiped from Recents, playing | The process is kept (a foreground service); the activity finishes but keeps the engine; `onTaskRemoved` leaves the reading alone. A reader page left open keeps reading in the engine |
| Swiped from Recents, paused | `onTaskRemoved` sends `stop`: the place is saved, the service leaves the foreground 2 s later and stops, the engine goes 3 s after; the card becomes the resume card |
| Swiped, downloading or building a memory | The engine stays while Dart has long work going (`KeepAlive.busy`), kept in the foreground by `KeepAliveService`; the work goes on, and the engine goes 3 s after the last job ends. A phone that ends the whole process anyway: the work picks up where it stopped when TomeVoice is opened, and says so |
| Swiped, nothing read | The activity takes the engine with it (and Android kills a process with no foreground service on a swipe): a fresh start next time |
| Android closes the activity | The engine stays; the next activity shows the app as it was. A file dialog open at that moment (a book, picture, font, backup or folder) answers the new activity, and Dart gets the pick (`PendingPicks.kt`, 2.9.2; [7.5](#75-file-access)) |
| Process killed | Everything goes; the place was saved within the last half minute (every 30 s while reading, since 1.5.0); Android 11+ keeps a resume card |
| Resume card's Play | System UI binds with `EXTRA_RECENT` and calls `prepare`/`play`; nothing reading: the service goes foreground at once with the book (buffering), `ReadingCore.play` starts the engine at `backgroundMain` if none, Dart takes the request (`MediaRequests`) and reads it from its place (`BackgroundReading.playFromOutside`) |
| Headset Play, app closed | The session's media button receiver (a `getForegroundService` PendingIntent to the service, kept by Android across reboots) starts the service with the key: Play, as above |
| Android Auto | Binds to the browser: "Continue" (the book read last) and "Recent", playable, with covers and progress; a book picked carries on if it is the one on the card, else Dart switches (a page reading another book stops) |
| Open with, Share | `OpenActivity` hands the file, or several shared pictures (2.11.0), to MainActivity in TomeVoice's own task (1.3.0); with a book reading and no activity, that MainActivity rejoins the engine and imports them (the `openFiles` event, or `pendingOpen` once the shelf is built) |
| A widget's play | With a reading on the card, to the service (play or pause); otherwise it opens the app and plays, as before |
| Restore, in-app update | The process ends (unchanged) |

**Media browser.** `ReadAloudService` is a framework `MediaBrowserService` (its session was
already a framework `MediaSession`), exported with the `MediaBrowserService` filter.
`onGetRoot`: System UI's `EXTRA_RECENT` request gets the `recent` root (one item, the
book Play would read: the resume card shows the first); Android Auto, Wear, the
Assistant and system apps get the full root; any other app an empty one. Items are
read from `library.json` in Kotlin (`Shelf`), as the widgets read it. **Books on a
secret shelf are never listed or played from outside the app**, open or not: only the
app knows whether the shelf is open (Dart refuses one too, if asked). A secret book
that was reading shows "TomeVoice" on the card; after the process dies its resume
card's Play reads the last ordinary book instead.

**Android Auto.** The manifest carries `com.google.android.gms.car.application`
(`res/xml/automotive_app_desc.xml`: `<uses name="media"/>`). A sideloaded build (the
GitHub APK) shows in Android Auto only with its developer settings' **Unknown sources**
on (tap the version in Android Auto's settings ten times, then the menu > Developer
settings).

**Wake locks.** A partial wake lock while synthesising, released when the buffer is
full. Neural synthesis is CPU-heavy and can be throttled or suspended by the system
mid-sentence otherwise. Do not hold it continuously — that is a battery complaint
waiting to happen.

## 7.3 Audio focus and routing

| Event | Behaviour |
|---|---|
| Transient focus loss (notification) | Duck to ~20% |
| Transient focus loss, no duck (call) | Pause; resume on focus return if the user had not manually paused |
| Permanent focus loss (other media app) | Pause, do not auto-resume |
| Headphones unplugged / Bluetooth disconnect (`ACTION_AUDIO_BECOMING_NOISY`) | Pause immediately |
| Bluetooth reconnect | Do not auto-resume |
| Output device change | Rebuild the audio device; keep the buffer |

**Bluetooth latency** deserves specific attention. A2DP adds 150–250 ms between the
buffer and the ear, and more on some codecs. Word highlighting will visibly lead the
audio. Detect the output route, apply a stored per-route offset, and expose the
calibration slider described in [§5.9](05-tts-controls-spec.md#59-highlighting).

### Long jobs in the background (2.3)

Chapter downloads, a book's memory being built and a natural voice downloading are
Dart's, on the app's engine. `keep_alive.dart` (with `KeepAlive.kt`) keeps them going:

- One `dataSync` foreground service, `KeepAliveService`, asked for **as a job begins**,
  while the reader is in the app (Android 12+ refuses a start from the background). The
  downloads' own `DownloadService` used to start with their first progress update, which
  could come with the app already behind, and then nothing kept them alive. A start that
  is refused anyway is asked for again when the app is next in front.
- A partial wake lock, ten minutes at a time, renewed every four while the engine lives.
- The engine stays while a job runs (`MainActivity.cleanUpFlutterEngine`,
  `ReadingCore`'s retire), as for a book read aloud; it went with the activity before,
  so a swipe from Recents ended the work under a still-running service.
- One quiet notification: what runs, how far, and Stop (the reader's own Pause or Cancel).
- Android 15's six hours a day for `dataSync` (`onTimeout`): the jobs are held (no
  reader's pause written), a notification says so, and they go on when the app is next
  in front, with a line saying why they paused.
- Resumable jobs are written to `keep_alive.json` while they run; one a run ended under
  is picked up the next time the app is opened. A memory goes on from its last noted
  chapter: each batch's notes and the chapters' `noted` flags are one SQLite transaction
  (rollback journal), so nothing is noted twice or half-noted.
- A one-time, quiet hint when the reader starts a job and battery saving is on for
  TomeVoice: Android's own question in the GitHub build, the list of apps in the Play
  build. Settings > Listening has a "Keeps stopping?" line for makers' own killers.
- Play: the keep-alive needs a `dataSync` declaration for memory building ("Network
  processing", Other). Chapter downloads are not declared there by the owner's choice;
  `keepDownloadsAlive` in `keep_alive.dart` is the one switch to leave them out
  (`keepVoiceDownloadsAlive` the same for a voice's download). Both are `true` in both
  builds as of 2.11.2.

OCR and saving as audio have services of their own (`OcrService`, `AudioExportService`,
both `dataSync`), with their own notification and Stop; while a book is being saved as
audio the engine stays too (`ReadingCore`'s retire). An OCR reading keeps each page's
text as it is read, so a stop of any kind goes on from the first page without one
([03 §3.3](03-document-pipeline.md#33-pdf-the-hard-one)).

## 7.4 OEM battery management

Stock Android behaves. Several large OEMs do not: aggressive background-process killers
on Xiaomi/MIUI, Samsung, Huawei, OPPO, vivo and OnePlus terminate foreground services
that stock Android would keep alive. This is the single most common source of
one-star "stops playing randomly" reviews for apps in this category, and it is not a bug
we can fix in code.

Mitigation, in order:

1. Do everything correctly — proper FGS type, MediaSession, notification — so we are as
   protected as the platform allows.
2. Detect the manufacturer and, on known-aggressive OEMs, show a **one-time**,
   dismissible card explaining how to exempt the app from battery optimisation, with a
   deep link to the right settings screen.
3. Request `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` only when the user opts in from that
   card. Requesting it unprompted is a Play policy risk.
4. Persist playback position **continuously** (every sentence), so that if we are killed
   anyway, reopening resumes exactly where the audio stopped rather than where the last
   checkpoint was.

Point 4 is the real defence: we cannot always prevent being killed, but we can make
being killed nearly harmless.

*As built (1.4.0):* Settings > Listening > **Keep reading with the screen
off** says whether Android's battery optimisation leaves TomeVoice alone
(`PowerManager.isIgnoringBatteryOptimizations`) and opens Android's own question
(`ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`, which needs the
`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` permission: a Play concern, [7.8](#78-play-store-compliance-checklist)), else the
list of apps, else the app's settings page. On Xiaomi (Redmi, POCO), Samsung, OPPO,
realme, OnePlus, vivo (iQOO), Huawei and Honor a line under it links to the maker's
page on dontkillmyapp.com (Honor's is the Huawei page; there is none for Nothing,
which behaves as Android does). It is a row, not the one-time card of point 2: no hint
pops up after a first listen with the screen off. The Play build has no
`REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`: the same row opens Android's list of apps
instead of asking. Since 2.3.0 a quiet, one-time hint appears when a long job starts
with battery saving on for TomeVoice, and Settings > Listening has a "Keeps stopping?"
line ([Long jobs](#long-jobs-in-the-background-23)).

## 7.5 File access

Android's Storage Access Framework is the only sanctioned route to user files.

- **Import** via `ACTION_OPEN_DOCUMENT`, taking a **persistable** URI permission so the
  book is still readable after a reboot.
- **Copy into app storage** on import, by default. SAF URIs can be revoked, the source
  file can move or be deleted, and re-parsing a 900-page PDF because the user tidied
  their Downloads folder is a bad experience. Offer "link without copying" for users
  managing large libraries, with a clear warning.
- **Folder watching** via `ACTION_OPEN_DOCUMENT_TREE` for users with an existing library
  folder.
- **Do not request** `MANAGE_EXTERNAL_STORAGE`. It requires a Play policy declaration
  and review for a use case SAF already covers; asking for it is a rejection risk with
  no benefit.
- **Share target.** Register for the relevant MIME types so "Open with TomeVoice" works
  from any file manager, email client or browser download.

*As built (1.4.0):* Add books opens `ACTION_OPEN_DOCUMENT` for any type (`*/*`), several
files at once, with no MIME filter: Android often labels an `.epub` as a zip or
octet-stream, and a filtered picker hid them. Every book is **copied** into the library
folder (`books/<id>/source.<ext>`, [11](11-data-model-and-storage.md)); there is no
"link without copying" and no watched folder. Open with and Share to TomeVoice go through
`OpenActivity`, which hands the file (or the shared link or words) to the TomeVoice
already open. A folder is picked with `ACTION_OPEN_DOCUMENT_TREE` only for automatic
backups. No `MANAGE_EXTERNAL_STORAGE`.

Since then:

- **Open with types.** `OpenActivity` takes PDF, DjVu (`image/vnd.djvu`, `image/x-djvu`),
  EPUB, DOCX, ODT, RTF, MOBI and AZW3 (as file managers and browsers label it), FB2,
  plain text, Markdown and HTML; since 2.12.0 also Word 97-2003 (`application/msword`)
  and comics (`application/vnd.comicbook+zip`, `application/vnd.comicbook-rar`, and
  `application/x-cbz`, `x-cbr`, `x-cbt`, `x-cb7` as file managers give them). Pictures are
  not an Open with target.
- **Audiobooks** (2.12.0). A third intent filter takes `SEND` and `SEND_MULTIPLE`
  for audio (`AUDIOBOOK_MIME_TYPES` in `prepare_android.py`: MPEG, MP4, M4A, M4B, AAC, Ogg,
  Opus), and a fourth `VIEW` for an M4B only: TomeVoice is no music player, so an MP3
  is shared to it, not opened with it. **An audiobook folder** in Add books picks a
  folder with `ACTION_OPEN_DOCUMENT_TREE`; its audio files and pictures, two folders
  deep, are copied in (`audiobookFolderFiles` in `MainActivity`), and the right to the
  folder is let go after unless TomeVoice already held it (a backup folder). Copying shows
  progress by bytes and checks for room first, keeping 200 MB free.
- **Shared pictures** (2.11.0). A second intent filter on `OpenActivity`, written by
  `tools/prepare_android.py`, takes `SEND` and `SEND_MULTIPLE` for `image/*`, so pictures
  shared from a gallery or files, one or many, become one book of pages. `MainActivity`
  reads `EXTRA_STREAM` (a list for several, else the share's clip), copies each in, and
  sends Dart one `openFiles` event with all of them (`pendingOpen` is now a list); files
  that could not be copied are named. CI's "Verify the overlay landed" step checks
  the manifest has `SEND_MULTIPLE` and the `image/*` type.
- **A lone file with no type** (after 2.13.0). The Files app shares a HEIC photo it has
  no type for as `application/octet-stream`, which the `image/*` filter never offered to
  TomeVoice. A fifth filter takes `SEND` (one file, Share only, never Open with) for
  `application/octet-stream`. On arrival `sortUntyped` (`pictures.dart`) looks at the
  first bytes of any file with no real type: a picture (HEIF brands `heic`, `heix`,
  `heif`, `mif1` and the rest, or PNG, JPEG and so on) is typed as one and joins the
  pictures of pages; a book's bytes, a book's name or plain words go to the importer as
  before; anything else is turned away with "TomeVoice opens books and pictures of
  pages, and this is neither." Android cannot filter a share by name, so TomeVoice is
  offered for any such file; that message is the price.
- **Pictures of pages** (2.10.0) are picked with the same `ACTION_OPEN_DOCUMENT`, typed
  `image/*`, several at once; pictures picked among books are taken the same way. They
  are bound into one PDF on a background thread (`ImagesPdf.kt`, `bindPictures` in
  `MainActivity`), with progress sent to Dart, then imported as a scan
  ([03 §3.3](03-document-pipeline.md#33-pdf-the-hard-one)). On Android 8, HEIC photos
  are named apart as left out (Android reads HEIF only from 9); since 2.12.0 that note
  sits at the top of the OCR sheet.
- **Photos taken in the app** (2.11.0, `takePhoto` in `MainActivity`). *Take photos* sends
  `ACTION_IMAGE_CAPTURE` with `EXTRA_OUTPUT` set to a `content://` address of an empty
  file in `cache/camera`, served by `ShareProvider.kt` (the only files written through it,
  and only by the app given that address, with a write grant). The camera app takes the
  photo, so no `CAMERA` permission is declared (see [7.2](#72-background-playback)). The
  call waits in `PendingPicks` (`REQ_CAMERA`) like a file dialog, so an activity Android
  made anew while the camera was open still gets the photo; a camera app that wrote
  nothing to the file counts as no photo. The photos are deleted once their book is made
  or given up (`dropPhotos`).
- **The clipboard** is read through the platform for the paste sheet, its plain text and
  its HTML both (`clipboard` in `MainActivity`), so copied headings and lists can be kept.
- **A pick survives the activity** (2.9.2, `PendingPicks.kt`). Android may close
  `MainActivity` while its file dialog is open (short of memory, or Developer options >
  Don't keep activities) and hand the answer to a new one. The waiting call is kept for
  the life of the engine, not on the activity, so the new activity answers it and the
  book, picture, font, backup or folder is not lost. An activity finishing for good
  answers its calls as closed; one waiting more than ten minutes with no activity is
  answered as closed, so the engine can go; a dialog that cannot open says so at once
  instead of leaving the next one "already open". The lock screen asked on older phones
  waits the same way.
- **Android's own backup** (2.5.0, `res/xml/backup_rules.xml` and
  `data_extraction_rules.xml`). Cloud backup takes nothing past 25 MB, which a library
  always is, so only the small files go, each named in the list: settings and catalogues,
  the journal, chats, marks, stats, `memory_series.json`, the installed sources, and since
  2.11.0 `vocabulary.json` and `rules.json`. They come back on a reinstall from the same
  Google account; the books come back from TomeVoice's own backup. Keys and passwords
  (`.secrets.json`), the AI call log and the sources' sign-ins are never included. A
  phone-to-phone transfer takes everything else except, since 2.11.0, the caches:
  `elevenlabs/` and `cloud_voices/` (sentences made on the reader's own keys, up to 400 MB
  each), `memory_series/` (a series read as one, made again when opened), `incoming/`
  (imports half done) and `.restore/` (a backup being restored), each excluded both in the
  phone's storage for the app and in the app's own storage. Audiobooks' audio and
  dictionaries (2.12.0) go with such a transfer, though TomeVoice's own backups
  leave them out ([11 §11.5](11-data-model-and-storage.md#115-backup-and-restore)).

## 7.6 Size and delivery

The base AAB must stay small. The large contributors are ONNX Runtime, PDFium, and the
Flutter engine itself.

- Per-ABI splits via the AAB, so a device downloads one architecture.
- No neural voice pre-bundled; everything downloads on demand.
- Consider Play Feature Delivery for the neural runtime itself, so users who never leave
  Tier 0 never download ONNX Runtime at all. This is a meaningful saving and worth
  measuring.
- Play's compressed download limit for an AAB is 200 MB before additional delivery
  mechanisms are needed; our budget of ~120 MB leaves headroom.

*As built (1.4.0):* no AAB. Each release has one APK per CPU, built with only that CPU's
native code (`TV_ABIS` in CI; `abiFilters` alone was ignored, so `prepare_android.py`
excludes the rest at packaging) and with native libraries stored compressed
(`useLegacyPackaging`). The APK was about 27 MB at 1.0.0 and has carried OCR and an MP3
encoder since; CI prints each APK's size beside the latest release's. No voice is in the
APK.

What is known of where the size goes, from the build script's notes
(`tools/prepare_android.py`, `app/android_overlay/app/proguard-rules.pro`); there is no
full breakdown of a release APK:

- **One CPU per APK.** sherpa-onnx and other plugins ship native code for four CPUs,
  which made the 64-bit APK 101 MB before `TV_ABIS` kept only its own.
- **Compressed native code** (`useLegacyPackaging`): about half the download; Android
  unpacks it when installing.
- **No BouncyCastle post-quantum tables.** PdfBox-Android brings the whole provider; its
  `org/bouncycastle/pqc/` resources, 4.1 MB and about a seventh of the APK, are excluded,
  as no PDF needs them.
- **Tesseract** (OCR): 3.0 MB of native code for arm64-v8a, 2.7 MB for armeabi-v7a, as
  stored (7.2 and 5.3 MB installed). The standard single-threaded build, not the OpenMP
  one, so OCR never takes every core from the voice.
- **jump3r** (MP3): 353 KB of pure Java as published, shrunk by R8 to the encoder.
- **libarchive** (since 2.12.0, comics in RAR and 7-Zip): libarchive-android 1.1.6, its
  native library 0.94 MB for arm64-v8a and 0.91 MB for armeabi-v7a, 16 KB aligned.
  Audiobooks add nothing: they play through Android's own `MediaPlayer`.
- **R8.** Release builds are shrunk. The app's own Kotlin is no longer kept whole
  (2.6.2: about 100 KB less code to load), and neither is PdfBox-Android, which was 82%
  of what R8 had to keep. Tesseract4Android's classes
  are kept whole (about 80 KB), as its native code calls them by name.
- **Theme icons** (2.9.0): a few KB for all of them, two white layers tinted per theme
  in XML ([7.9](#79-the-launcher-the-display-and-the-home-screen)).
- **Play's in-app update library** (`com.google.android.play:app-update`) is in the
  Play build only.

## 7.7 Accessibility

The product's audience includes screen-reader users, so this needs care beyond the
usual.

- Every control labelled for TalkBack, with meaningful state announcements.
- **The conflict:** TalkBack speaks the UI while we speak the book, through the same
  output. Two voices at once is unusable. Handle it explicitly — when TalkBack is active
  and playback starts, duck or pause our output during TalkBack announcements, and keep
  our own controls terse so the collision window is short.
- Full keyboard/D-pad navigation; the app must be operable on a TV or with a physical
  keyboard.
- Respect system font scale in the UI (not necessarily in the book view, which has its
  own size control).
- Minimum touch targets 48 dp; the play/pause target should be considerably larger.

*As built (1.4.0):* TalkBack reads the pages and turns them (1.3.0), with the page turns
and the bars as accessibility actions. Small type, icons and controls meet WCAG AA contrast
in every theme, the word being read included (`contrast.dart`). The player's chips and
scrubber take taps in a band around them, though the upright player's scrubber reaches
39 dp, not 48 ([12](12-roadmap-and-milestones.md)). Not built: ducking or pausing the book
during TalkBack's own announcements.

Since 2.6.3, motion follows the phone: with Android's "remove animations" on, or with
Settings > Appearance > Animations off, everything changes at once and the scenes stand
still; scenes also stand still while battery saver is on.

## 7.8 Play Store compliance checklist

There is a separate Google Play build, made from the branch `play` (`main` plus anything
Play-only) and in closed testing since 20 November 2026. Nothing is removed from the
GitHub build for Play's sake. How it is made:

- **Dart:** `--dart-define=TV_STORE=play` sets `playBuild` (`store_build.dart`), a
  constant, so what the Play build leaves out is not compiled in.
- **Manifest:** with `TV_STORE=play`, `tools/prepare_android.py` takes out
  `REQUEST_INSTALL_PACKAGES` and `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` (`PLAY_FORBIDDEN`).
  Everything else is the same, the four foreground services included.
- **Kotlin:** the script copies `app/android_overlay_play/` over the GitHub build's
  sources. Today that is one file, `PlayUpdates.kt`, the real one in place of a stand-in
  that answers "nothing", and Gradle adds `com.google.android.play:app-update` 2.1.0.

What `playBuild` leaves out, as the code has it:

- updating itself from GitHub (and its Source code and Releases links);
- asking to be left out of battery saving (Android's list of apps opens instead);
- any built-in web-novel source list, and the starter novels: the Play build comes with
  no sources, and the reader adds a list they trust (`SourceStore.builtIn`);
- sources that offer whole books (EPUB or PDF files);
- natural voices whose recordings are not open, unless the reader turns on More voices
  (since 2.11.0 also among the few voices offered before the catalogue has loaded,
  `firstNeuralVoices`), and those with no licence granted even then;
- GitHub as the way to report a problem (it opens an email instead), and the privacy
  page, which is a page of its own for the Play version.

**In-app updates** (2.9.0, `PlayUpdates.kt`, `play_update.dart`). Play alone updates apps
when it gets round to it, so the Play build asks Play whether a newer version is out:
"check" gives the version code, how many days Play has had it and its size; Update starts
a flexible update, downloaded in the background while reading goes on; once it is down,
Restart installs it (`completeUpdate`). Settings > About has "Tell me about new versions"
and Check for updates. Play answers only for a copy installed from Play; any other copy
gets "Google Play could not say".

The checklist below predates the Play build.

- Target API 36; native libraries 16 KB aligned.
- Foreground service type declared, with a Play Console justification for
  `mediaPlayback`.
- Data Safety: no data collected in the default configuration; declare the cloud-voice
  exception (the voices on the reader's own key, in the Play build since 2.13.0: the
  book's text shared with ElevenLabs, OpenAI, Google or Microsoft at the reader's request).
- Notification permission requested in context, not on first launch.
- No `MANAGE_EXTERNAL_STORAGE`, no `QUERY_ALL_PACKAGES`.
- AI-generated voice disclosure in the listing.
- Content rating: the app has no content of its own; users supply files.
- Attribution page listing every CC-BY voice and open-source component.

## 7.9 The launcher, the display and the home screen

Added after the first design, each a small piece of platform code.

**Icon follows the theme** (2.9.0, Settings > Appearance; `LauncherIcon.kt`,
`launcher_icon.dart`). Android has no call to change an app's icon, so each icon is a
launcher entry of its own: `prepare_android.py` takes the launcher filter off
`MainActivity` and writes an `activity-alias` of it per icon. `.IconClassic` (the classic
icon) is the only one enabled on a fresh install; there is one `.Icon_<key>` per theme
icon in `res/mipmap-anydpi-v26/ic_launcher_t_*.xml`, 41 as of 2.11.0 (a day and a night
icon for themes that have both, one for a scene with one look), so 42 aliases in all.
Dart says which key the theme on screen wants ("paper_day"; none for the reader's own
colours or the wallpaper's, which get the classic icon). The change is made only once the
app is out of sight (`onStop`, then 3 s more, and a finishing `onDestroy`), never while
the reader is in it, because some launchers redraw and Android closes the task the old
entry started. The new alias is enabled before the old one is turned off, so there is never a
moment with no entry, and `DONT_KILL_APP` keeps a reading going. Every icon is the
TomeVoice mark as two white layers tinted per theme in XML, with the same monochrome
layer, so a launcher's themed (one-colour) icons stay as they were.

After 2.11.2 two cases no longer count as leaving. `onUserLeaveHint` also comes when the
app opens a screen of its own (a file picker, the share sheet, Play's update): those are
started through `startActivityForResult` or `startIntentSenderForResult`, which now set
`startingOwn` (cleared in `onResume`, or at once if the start throws), and the leave hint
then passes. A permission dialog opens inside TomeVoice's task without any start of its
own, so `somethingElseOnTop()` asks whether the task's top activity belongs to another
package, and the switch waits then too. Before, changing the theme and then picking a
file or answering a permission closed the task and left the reader on the home screen.

After 2.13.0 the change moved from `onUserLeaveHint` to `onStop`. Back out of the library
puts the task behind (`moveTaskToBack`) without a leave hint, so after Back alone the icon
waited for the next Home. And turning off the entry that started the task closes it a
moment later, even with `DONT_KILL_APP` (that keeps the process, not the window): a leave
hint comes while the window still shows, so a quick look away and back saw TomeVoice close
to the home screen. Now `LauncherIcon.outOfSight` (from `onStop`) waits `SETTLE_MS` (3 s)
and `inSight` (from `onStart`) puts the change off if the reader comes back first. It
never happens for a moment's stop (turned round), under a screen of the app's own or of
another app in its task (`startingOwn`, `somethingElseOnTop()`), or with the screen off or
locked, where the reader would wake to the home screen instead of the book. A theme asked
for while the app is already out of sight (dark mode coming on while a book reads on)
changes after the same wait. The icon still changes, at the latest at the next leave.

**Steady 60 Hz** (2.9.2, Settings > Appearance, off by default; `DisplayRate.kt`). On a
120 Hz phone Android picks 120 while something moves and less at rest. Steady asks for
the screen's 60 Hz mode at the same resolution (`preferredDisplayModeId`) and keeps it,
so each frame has 16.7 ms: a book opening while the GPU's clock is still low misses fewer
frames ([C-39](09-challenges-and-solutions.md#c-39)), and scrolling is a little less
fluid. It is offered only where it means something (`fastScreen`: a mode faster than 61
Hz and a 60 Hz mode at the resolution in use). The setting is also kept in Android's own
preferences, so each new window is put at 60 Hz in `onCreate`, before its first frame,
without waiting for Dart; the app sends its own setting at each start too, in case a
restore changed it. The test app can be launched at 60 Hz with `--es tv_rate 60`, for
measuring; TomeVoice itself never reads that extra.

**Home-screen widgets** (`Widgets.kt`, `WidgetConfigActivity.kt`). Five: Now reading,
Now reading (stamp), Now reading (wide), Streak and Streak (wide), with "Show on the
widget" to pick a widget's book. Android widgets cannot load fonts or draw dots, so each
face is drawn in Kotlin as one picture, on one background thread. They read the library,
the cover colours and the stats straight from the app's files, so they are right with the
app closed. A widget's Play goes to the reading service when a book is on the card
([7.2](#72-background-playback)).
