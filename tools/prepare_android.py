#!/usr/bin/env python3
"""Patch the Android project that `flutter create` generates.

Run from the `app/` directory after `flutter create` and after the overlay is
copied in. The generated project cannot know about any of this:

1. **Package visibility for TTS engines.** Since Android 11 an app only sees
   packages it declares an interest in. Without a <queries> entry for the
   TTS_SERVICE intent, `TextToSpeech.getEngines()` returns almost nothing.
   The same goes for the dictionary and translate apps a held word goes to.

2. **SDK levels.** minSdk 26 (`onRangeStart`, AudioFocusRequest), targetSdk 36
   (Google Play requirement since 31 August 2026, docs/07 section 7.1).

3. **Reading with the screen off.** A mediaPlayback foreground service and the
   permissions it needs. Without it Android freezes the app seconds after the
   screen turns off and the next sentence is never synthesised.

4. **Open with / Share to TomeVoice** intent filters for document types, on
   OpenActivity, which hands the file to the running reader in its own task.
   singleTask alone did not do it: a file manager opens files for a result,
   and that started a second copy inside the file manager's task.

5. **PDF text extraction** via PdfBox-Android (Apache-2.0, GPL-3.0 compatible),
   without BouncyCastle's post-quantum tables, which it drags in and no PDF
   needs.

6. **A stable signing key** when TV_KEYSTORE is set, so each CI build installs
   over the last one instead of requiring an uninstall that wipes the library.
   TV_KEYSTORE names the file; CI decodes it only for the build steps, so it
   need not exist yet when this runs.

7. The launcher label, which `flutter create` sets to the project name.

8. **The app's identity:** applicationId app.tomevoice, labelled "TomeVoice".
   TV_APP_ID and TV_APP_LABEL, when set, name a separate test app instead (CI
   builds app.tomevoice.test, "TomeVoice Test", with variant=test): it installs
   beside the real one with a library of its own, so a risky build never
   touches the reader's books.

9. **Saving a book as audio with the screen off.** A dataSync foreground
   service (AudioExportService) and its permission: the reading service is
   mediaPlayback and belongs to reading aloud.

10. **Reading from outside the app.** The reading service is a media browser
    (exported, with the MediaBrowserService filter), so the system's resume
    card (Android 11+) and Android Auto can list the books and start one; the
    meta-data names TomeVoice a media app to Android Auto
    (res/xml/automotive_app_desc.xml in the overlay).

11. **Battery optimisation.** REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, for the
    one-tap question in Settings > Listening. Fine for the GitHub build; a
    Play build must justify it or leave it out (docs/18).

12. Web novels: WorkManager for the check for new chapters made with the app
    closed (NovelCheckWorker.kt). Long jobs the app's own Dart does (chapters
    downloading, a book's memory being built, a voice downloading) keep going
    in the background in one data-sync service (KeepAlive.kt).

13. **OCR for scanned PDFs** (Ocr.kt): Tesseract4Android, Apache-2.0 like the
    Tesseract, Leptonica, libjpeg and libpng it bundles, from JitPack (it is
    not on Maven Central), which is asked for that one group and nothing else.
    A dataSync foreground service reads the pages with the screen off.

14. **Saving as MP3** (AudioExport.kt, Mp3Writer): jump3r, the LAME encoder
    3.98.4 ported to Java, LGPL 2.1 or later (GPL-3.0 compatible), from Maven
    Central. Android has no MP3 encoder of its own.

15. **The icon follows the theme** (Settings > Appearance): the launcher entry
    is an activity-alias of MainActivity, one per theme icon that
    tools/brand/make_theme_icons.py wrote (mipmap-anydpi-v26/ic_launcher_t_*),
    each off but the classic one; LauncherIcon.kt turns one on.

16. **Ads, in the Play build only** (lib/ads, Ads.kt in android_overlay_ads):
    Google Mobile Ads and its consent library (UMP), the AdMob app id in the
    manifest, and the real Ads.kt over the stand-in, only for a Play build
    with an AdMob app id: the Play test app (TV_TEST=1) takes Google's test
    app id; the Play app takes ADMOB_APP_ID, empty until the owner's AdMob
    app exists, so until then it has no ads SDK and no AD_ID permission.
    The GitHub build never has any of it (CI checks its APK).

Idempotent: running it twice changes nothing the second time.
"""

from __future__ import annotations

import os
import re
import shutil
import sys
from pathlib import Path
from xml.sax.saxutils import escape

# The id Android knows the app by, and its name on the launcher. The id was
# changed once, in 0.6, from the template's app.tomevoice.tomevoice_spike; it
# must never change again, or every install becomes a different app with an
# empty library. TV_APP_ID / TV_APP_LABEL replace both only for the test app.
APPLICATION_ID = "app.tomevoice"
APP_LABEL = "TomeVoice"

MIN_SDK = 26
TARGET_SDK = 36
PDFBOX = 'implementation("com.tom-roush:pdfbox-android:2.0.27.0")'
# Web novels: WorkManager runs the check for new chapters with the app closed
# (NovelCheckWorker.kt). Apache-2.0 (AndroidX).
WORK = 'implementation("androidx.work:work-runtime:2.10.0")'

# The Play build only: Google Play's in-app updates (PlayUpdates.kt in
# android_overlay_play), so the app itself says a new version is out and
# installs it with a restart. The GitHub build updates from GitHub and has
# a stand-in without this library.
PLAY_UPDATE = 'implementation("com.google.android.play:app-update:2.1.0")'

# The Play build only: Premium, bought through Google Play (Billing.kt in
# android_overlay_play; lib/premium_store.dart). It brings the BILLING
# permission with it, which Play wants in an upload before a product can be
# made. The GitHub build keeps a stand-in without this library.
PLAY_BILLING = 'implementation("com.android.billingclient:billing:9.2.1")'

# Ads, in the Play build only (16 above; lib/ads/ad_units.dart says why in
# native code). Google Mobile Ads brings the advertising id permission
# (com.google.android.gms.permission.AD_ID) with it; UMP is Google's consent
# library (the GDPR message), named here rather than left to come with it.
ADS_SDK = 'implementation("com.google.android.gms:play-services-ads:24.4.0")'
UMP = 'implementation("com.google.android.ump:user-messaging-platform:3.2.0")'

# Google's sample AdMob app id, for test builds: it serves only test ads.
TEST_ADMOB_APP_ID = "ca-app-pub-3940256099942544~3347511713"

# The owner's real AdMob app id (ca-app-pub-...~...), for the released Play
# build. EMPTY ON PURPOSE until that AdMob app is made: while it is empty a
# released Play build has no ads SDK, no AD_ID permission and shows no ads.
# Set it together with AdUnits.real in app/lib/ads/ad_units.dart.
ADMOB_APP_ID = ""


def ads_app_id(play: bool, test: bool) -> str | None:
    """The AdMob app id this build carries, or None for a build without ads
    (every GitHub build; the Play app while ADMOB_APP_ID is empty)."""
    if not play:
        return None
    if test:
        return TEST_ADMOB_APP_ID
    return ADMOB_APP_ID or None


def _ads_meta(app_id: str) -> str:
    # Initialisation and loading off the main thread, as Google advises.
    return f"""        <meta-data
            android:name="com.google.android.gms.ads.APPLICATION_ID"
            android:value="{app_id}" />
        <meta-data
            android:name="com.google.android.gms.ads.flag.OPTIMIZE_INITIALIZATION"
            android:value="true" />
        <meta-data
            android:name="com.google.android.gms.ads.flag.OPTIMIZE_AD_LOADING"
            android:value="true" />
"""


# The standard (single-threaded) build, not -openmp: OCR runs beside reading
# aloud, and the OpenMP one would take every core from the voice. Its native
# code per CPU, compressed as the APK stores it: 3.0 MB for arm64-v8a, 2.7 MB
# for armeabi-v7a (7.2 and 5.3 MB installed). Its 64-bit libraries are
# aligned for 16 KB pages (checked: tools/check_16kb.py); 32-bit phones have
# 4 KB pages only.
TESSERACT = 'implementation("cz.adaptech.tesseract4android:tesseract4android:4.9.0")'
TESSERACT_GROOVY = "implementation 'cz.adaptech.tesseract4android:tesseract4android:4.9.0'"

# Saving as MP3 (AudioExport.kt, Mp3Writer): jump3r 1.0.5, LAME 3.98.4 in
# Java, LGPL 2.1 or later, on Maven Central. Pure Java, nothing native: no
# library to align for 16 KB pages, every CPU (the emulator's too), any
# Android the app runs on (Java 6 bytecode). 353 KB as published, with no
# dependencies; R8 keeps only the encoder (AudioExport.kt wires it itself,
# as jump3r's own wrapper needs javax.sound, which Android has not).
JUMP3R = 'implementation("de.sciss:jump3r:1.0.5")'
JUMP3R_GROOVY = "implementation 'de.sciss:jump3r:1.0.5'"

# Comics packed with RAR (CBR) or 7-Zip (CB7), unpacked into a CBZ at import
# (ComicArchive.kt): libarchive (BSD-2-Clause, with zlib, bzip2, xz, lz4,
# zstd and mbedTLS, all GPL-3.0 compatible), built for Android by Hai Zhang's
# libarchive-android (Apache-2.0), on Maven Central. libarchive's RAR readers
# are its own, not RARLAB's UnRAR (whose licence is not GPL compatible). Its
# native library per CPU, compressed as the APK stores it: 0.94 MB for
# arm64-v8a (aligned for 16 KB pages), 0.91 MB for armeabi-v7a.
# 1.1.6 (libarchive 3.8.1): 1.1.7 asks for compileSdk 37, which this AGP
# does not support yet; move to it with the next compileSdk.
LIBARCHIVE = 'implementation("me.zhanghai.android.libarchive:library:1.1.6")'
LIBARCHIVE_GROOVY = "implementation 'me.zhanghai.android.libarchive:library:1.1.6'"

JITPACK = """
// Tesseract4Android is published on JitPack only. Nothing else is fetched
// from there.
repositories {
    maven {
        url = uri("https://jitpack.io")
        content { includeGroup("cz.adaptech.tesseract4android") }
    }
}
"""

JITPACK_GROOVY = """
repositories {
    maven {
        url 'https://jitpack.io'
        content { includeGroup 'cz.adaptech.tesseract4android' }
    }
}
"""

QUERIES_BLOCK = """    <!-- Required since Android 11 for TextToSpeech.getEngines() to see
         installed engines. -->
    <queries>
        <intent>
            <action android:name="android.intent.action.TTS_SERVICE" />
        </intent>
        <!-- The dictionary and translate apps a held word or sentence goes
             to (MainActivity processText): invisible without these. -->
        <intent>
            <action android:name="android.intent.action.PROCESS_TEXT" />
            <data android:mimeType="text/plain" />
        </intent>
        <intent>
            <action android:name="android.intent.action.TRANSLATE" />
        </intent>
        <!-- The phone's speech recogniser, for speaking into the journal
             (Dictation.kt): SpeechRecognizer cannot find it without this. -->
        <intent>
            <action android:name="android.speech.RecognitionService" />
        </intent>
    </queries>
"""

PERMISSIONS = """    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK" />
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
    <uses-permission android:name="android.permission.WAKE_LOCK" />
    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />
    <uses-permission android:name="android.permission.USE_BIOMETRIC" />
    <uses-permission android:name="android.permission.RECORD_AUDIO" />
"""

# Exported for the media browser: System UI binds to it for the resume card,
# Android Auto to list and play the books. ReadAloudService decides who sees
# what (onGetRoot); its other starts are its own notification's, widgets' and
# media buttons'.
SERVICE = """        <service
            android:name=".ReadAloudService"
            android:exported="true"
            android:foregroundServiceType="mediaPlayback">
            <intent-filter>
                <action android:name="android.media.browse.MediaBrowserService" />
            </intent-filter>
        </service>
"""

# Android Auto: a media app, with the TomeVoice mark on its notifications.
AUTO = """        <meta-data
            android:name="com.google.android.gms.car.application"
            android:resource="@xml/automotive_app_desc" />
        <meta-data
            android:name="com.google.android.gms.car.notification.SmallIcon"
            android:resource="@drawable/ic_stat_tomevoice" />
"""

# Settings > Listening asks Android to let TomeVoice run with the screen off.
BATTERY = """    <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS" />
"""

# Saving a book as audio (AudioExport.kt): a job that goes on with the screen
# off, while nothing is read aloud. Its own blocks, so a manifest patched
# before them gains them too.
# For the three dataSync services: saving as audio, the keep-alive for long
# jobs (downloads, memories) and OCR.
DATA_SYNC_PERMISSION = """    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_DATA_SYNC" />
"""

EXPORT_SERVICE = """        <service
            android:name=".AudioExportService"
            android:exported="false"
            android:foregroundServiceType="dataSync" />
"""

# Long jobs the app's Dart does (chapters downloading, a book's memory being
# built, a voice downloading) show their progress and keep the app alive with
# the screen off (KeepAlive.kt, keep_alive.dart). In place of the downloads'
# own DownloadService, which it replaced.
KEEP_ALIVE_SERVICE = """        <service
            android:name=".KeepAliveService"
            android:exported="false"
            android:foregroundServiceType="dataSync" />
"""

# Scanned pages read as text (Ocr.kt): a file being read in, page by page,
# with the screen off.
OCR_SERVICE = """        <service
            android:name=".OcrService"
            android:exported="false"
            android:foregroundServiceType="dataSync" />
"""

# The home-screen widgets (Widgets.kt) and the screen that picks a widget's book.
WIDGETS = """        <receiver
            android:name=".PlayerWidget"
            android:exported="true"
            android:label="Now reading">
            <intent-filter>
                <action android:name="android.appwidget.action.APPWIDGET_UPDATE" />
            </intent-filter>
            <meta-data
                android:name="android.appwidget.provider"
                android:resource="@xml/widget_player_small_info" />
        </receiver>
        <receiver
            android:name=".PlayerStampWidget"
            android:exported="true"
            android:label="Now reading (stamp)">
            <intent-filter>
                <action android:name="android.appwidget.action.APPWIDGET_UPDATE" />
            </intent-filter>
            <meta-data
                android:name="android.appwidget.provider"
                android:resource="@xml/widget_player_stamp_info" />
        </receiver>
        <receiver
            android:name=".PlayerWidgetWide"
            android:exported="true"
            android:label="Now reading (wide)">
            <intent-filter>
                <action android:name="android.appwidget.action.APPWIDGET_UPDATE" />
            </intent-filter>
            <meta-data
                android:name="android.appwidget.provider"
                android:resource="@xml/widget_player_wide_info" />
        </receiver>
        <receiver
            android:name=".StreakWidget"
            android:exported="true"
            android:label="Streak">
            <intent-filter>
                <action android:name="android.appwidget.action.APPWIDGET_UPDATE" />
            </intent-filter>
            <meta-data
                android:name="android.appwidget.provider"
                android:resource="@xml/widget_streak_small_info" />
        </receiver>
        <receiver
            android:name=".StreakWidgetWide"
            android:exported="true"
            android:label="Streak (wide)">
            <intent-filter>
                <action android:name="android.appwidget.action.APPWIDGET_UPDATE" />
            </intent-filter>
            <meta-data
                android:name="android.appwidget.provider"
                android:resource="@xml/widget_streak_wide_info" />
        </receiver>
        <activity
            android:name=".WidgetConfigActivity"
            android:exported="true"
            android:label="Show on the widget"
            android:theme="@android:style/Theme.DeviceDefault.Dialog">
            <intent-filter>
                <action android:name="android.appwidget.action.APPWIDGET_CONFIGURE" />
            </intent-filter>
        </activity>
"""

# Serves pictures made to share (quote cards) to the app they are shared with.
PROVIDER = """        <provider
            android:name=".ShareProvider"
            android:authorities="${applicationId}.share"
            android:exported="false"
            android:grantUriPermissions="true" />
"""

DOC_MIME_TYPES = [
    "application/pdf",
    # DjVu, by its registered type and the one most file managers give it.
    "image/vnd.djvu",
    "image/x-djvu",
    "application/epub+zip",
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
    # Word 97-2003 (.doc).
    "application/msword",
    "application/vnd.oasis.opendocument.text",
    "application/rtf",
    "text/rtf",
    "application/x-mobipocket-ebook",
    "application/vnd.amazon.ebook",
    # AZW3 (KF8), as file managers and browsers label it.
    "application/vnd.amazon.mobi8-ebook",
    "application/x-mobi8-ebook",
    "application/x-fictionbook+xml",
    # Comics: CBZ, CBR, CBT (CB7), by their registered types and the ones
    # file managers give them.
    "application/vnd.comicbook+zip",
    "application/vnd.comicbook-rar",
    "application/x-cbz",
    "application/x-cbr",
    "application/x-cbt",
    "application/x-cb7",
    "text/plain",
    "text/markdown",
    "text/html",
]


# Open with and Share to TomeVoice land on OpenActivity, which hands them to
# the running TomeVoice in its own task (see OpenActivity.kt): MainActivity
# opened by a file manager joined the file manager's task as a second copy.
# What an audiobook's files are shared as (audiobook.dart).
AUDIOBOOK_MIME_TYPES = [
    "audio/mpeg",
    "audio/mp4",
    "audio/x-m4a",
    "audio/x-m4b",
    "audio/m4b",
    "audio/aac",
    "audio/ogg",
    "audio/opus",
]


def _open_activity() -> str:
    data = "\n".join(
        f'                <data android:mimeType="{m}" />' for m in DOC_MIME_TYPES
    )
    audio = "\n".join(
        f'                <data android:mimeType="{m}" />' for m in AUDIOBOOK_MIME_TYPES
    )
    return f"""        <activity
            android:name=".OpenActivity"
            android:exported="true"
            android:excludeFromRecents="true"
            android:noHistory="true"
            android:taskAffinity=""
            android:theme="@android:style/Theme.NoDisplay">
            <!-- Open with TomeVoice -->
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.BROWSABLE" />
{data}
            </intent-filter>
            <!-- Share to TomeVoice -->
            <intent-filter>
                <action android:name="android.intent.action.SEND" />
                <category android:name="android.intent.category.DEFAULT" />
{data}
            </intent-filter>
            <!-- Pictures of pages shared to TomeVoice, one or several from a
                 gallery: made one book of their pages (pictures.dart). Not
                 for Open with: TomeVoice is no picture viewer. -->
            <intent-filter>
                <action android:name="android.intent.action.SEND" />
                <action android:name="android.intent.action.SEND_MULTIPLE" />
                <category android:name="android.intent.category.DEFAULT" />
                <data android:mimeType="image/*" />
            </intent-filter>
            <!-- A lone file shared with no type of its own: how the Files app
                 shares a HEIC photo it has no type for. Only one, and only
                 Share, never Open with. What it is is found from its first
                 bytes on arrival (sortUntyped in pictures.dart): a picture
                 joins the pictures of pages, a book comes in as one, and
                 anything else is turned away with a plain word. -->
            <intent-filter>
                <action android:name="android.intent.action.SEND" />
                <category android:name="android.intent.category.DEFAULT" />
                <data android:mimeType="application/octet-stream" />
            </intent-filter>
            <!-- Audiobooks shared to TomeVoice, one file or several
                 (audiobook.dart), and an M4B opened with it. Not Open with
                 for MP3 and the rest: TomeVoice is no music player. -->
            <intent-filter>
                <action android:name="android.intent.action.SEND" />
                <action android:name="android.intent.action.SEND_MULTIPLE" />
                <category android:name="android.intent.category.DEFAULT" />
{audio}
            </intent-filter>
            <intent-filter>
                <action android:name="android.intent.action.VIEW" />
                <category android:name="android.intent.category.DEFAULT" />
                <data android:mimeType="audio/x-m4b" />
                <data android:mimeType="audio/m4b" />
            </intent-filter>
        </activity>
"""


# The launcher entries (15 above). MainActivity loses its own LAUNCHER filter
# and each alias carries one; only .IconClassic starts on, so a fresh install
# shows the classic icon until the reader's theme picks another.
def _icon_aliases(res: Path) -> str:
    keys = sorted(f.stem[len("ic_launcher_t_"):] for f in (res / "mipmap-anydpi-v26").glob("ic_launcher_t_*.xml"))
    def alias(name: str, icon: str, enabled: bool, round_: str = "") -> str:
        return f"""        <activity-alias
            android:name=".{name}"
            android:targetActivity=".MainActivity"
            android:icon="@mipmap/{icon}"
            android:roundIcon="@mipmap/{round_ or icon}"
            android:enabled="{'true' if enabled else 'false'}"
            android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity-alias>
"""
    return alias("IconClassic", "ic_launcher", True, "ic_launcher_round") + "".join(alias(f"Icon_{k}", f"ic_launcher_t_{k}", False) for k in keys)


# What the Google Play build (TV_STORE=play) may not have: installing other
# APKs (the GitHub self-updater's) and asking to be left out of battery
# saving (private/play-store-report-2026-11-20.html, section 1).
PLAY_FORBIDDEN = (
    "android.permission.REQUEST_INSTALL_PACKAGES",
    "android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS",
)


def patch_manifest(path: Path, label: str = APP_LABEL, play: bool = False, ads_id: str | None = None) -> str:
    text = path.read_text(encoding="utf-8")
    notes = []

    if "android.intent.action.TTS_SERVICE" not in text:
        text = text.replace("</manifest>", QUERIES_BLOCK + "</manifest>", 1)
        notes.append("TTS queries")

    if "FOREGROUND_SERVICE_MEDIA_PLAYBACK" not in text:
        text, n = re.subn(r"(<manifest\b[^>]*>\n?)", r"\1" + PERMISSIONS, text, count=1)
        if n != 1:
            raise SystemExit("manifest: no <manifest> tag")
        notes.append("permissions")

    if not play and "REQUEST_IGNORE_BATTERY_OPTIMIZATIONS" not in text:
        text, n = re.subn(r"(<manifest\b[^>]*>\n?)", r"\1" + BATTERY, text, count=1)
        if n != 1:
            raise SystemExit("manifest: no <manifest> tag")
        notes.append("battery permission")

    if ".ArticleBrowserActivity" not in text:
        browser = (
            '        <activity android:name=".ArticleBrowserActivity" android:exported="false" '
            'android:process=":article_browser" android:theme="@android:style/Theme.Material.Light.NoActionBar" '
            'android:configChanges="orientation|screenSize|screenLayout|keyboardHidden|smallestScreenSize" />\n'
        )
        text = text.replace("</application>", browser + "    </application>", 1)
        notes.append("article browser")
    if ".ReadAloudService" not in text:
        if "</application>" not in text:
            raise SystemExit("manifest: no </application>")
        text = text.replace("</application>", SERVICE + "    </application>", 1)
        notes.append("service")

    if "FOREGROUND_SERVICE_DATA_SYNC" not in text:
        text, n = re.subn(r"(<manifest\b[^>]*>\n?)", r"\1" + DATA_SYNC_PERMISSION, text, count=1)
        if n != 1:
            raise SystemExit("manifest: no <manifest> tag")
        notes.append("data sync permission")

    if ".AudioExportService" not in text:
        if "</application>" not in text:
            raise SystemExit("manifest: no </application>")
        text = text.replace("</application>", EXPORT_SERVICE + "    </application>", 1)
        notes.append("export service")

    if "com.google.android.gms.car.application" not in text:
        text = text.replace("</application>", AUTO + "    </application>", 1)
        notes.append("Android Auto")

    if ".OcrService" not in text:
        text = text.replace("</application>", OCR_SERVICE + "    </application>", 1)
        notes.append("OCR service")

    if ".PlayerWidget" not in text:
        text = text.replace("</application>", WIDGETS + "    </application>", 1)
        notes.append("widgets")

    # Long jobs kept going in the background (KeepAlive.kt).
    if ".KeepAliveService" not in text:
        text = text.replace("</application>", KEEP_ALIVE_SERVICE + "    </application>", 1)
        notes.append("keep-alive service")

    if ".ShareProvider" not in text:
        text = text.replace("</application>", PROVIDER + "    </application>", 1)
        notes.append("share provider")

    if ".IconClassic" not in text:
        launcher = re.compile(
            r"[ \t]*<intent-filter>\s*<action android:name=\"android\.intent\.action\.MAIN\"\s*/>\s*"
            r"<category android:name=\"android\.intent\.category\.LAUNCHER\"\s*/>\s*</intent-filter>\n?"
        )
        text, n = launcher.subn("", text, count=1)
        if n != 1:
            raise SystemExit("manifest: MainActivity's launcher filter not found")
        text = text.replace("</application>", _icon_aliases(path.parents[0] / "res") + "    </application>", 1)
        notes.append("theme icons")

    if ".OpenActivity" not in text:
        text = text.replace("</application>", _open_activity() + "    </application>", 1)
        notes.append("open-with activity")

    # Android's own backup leaves out the keys and passwords
    # (res/xml/backup_rules.xml, data_extraction_rules.xml).
    if "android:dataExtractionRules" not in text:
        text, n = re.subn(
            r"(<application\b)",
            r'\1 android:fullBackupContent="@xml/backup_rules"'
            r' android:dataExtractionRules="@xml/data_extraction_rules"',
            text,
            count=1,
        )
        if n != 1:
            raise SystemExit("manifest: no <application> tag")
        notes.append("backup rules")

    text, n = re.subn(r'android:launchMode="singleTop"', 'android:launchMode="singleTask"', text)
    if n:
        notes.append("singleTask")

    text, n = re.subn(
        r'(<application\b[^>]*?android:label=")[^"]*(")',
        lambda m: m.group(1) + escape(label, {'"': "&quot;"}) + m.group(2),
        text,
        count=1,
    )
    if n:
        notes.append(f"label {label}")

    # Ads (16 above): only a Play build with an AdMob app id.
    if ads_id and "com.google.android.gms.ads.APPLICATION_ID" not in text:
        if not play:
            raise SystemExit("manifest: ads are for the Play build only")
        text = text.replace("</application>", _ads_meta(ads_id) + "    </application>", 1)
        notes.append("ads app id")

    if play:
        for name in PLAY_FORBIDDEN:
            text, n = re.subn(r'[ \t]*<uses-permission android:name="' + re.escape(name) + r'" />\n', "", text)
            if n:
                notes.append(f"play: without {name.rsplit('.', 1)[-1]}")

    path.write_text(text, encoding="utf-8")
    return "manifest: " + (", ".join(notes) if notes else "already patched")


# Native code for the CPU this APK is for (TV_ABIS, set per build in CI),
# stored compressed: about half the download. And no BouncyCastle
# post-quantum data: PdfBox-Android brings the whole provider, whose SIKE and
# Picnic tables (org/bouncycastle/pqc/, 4.1 MB of Java resources, a seventh of
# the APK) no PDF uses. R8 shrinks code, not Java resources like these.
PACKAGING = """

android {
    packaging {
        jniLibs {
            useLegacyPackaging = true
            val keep = (System.getenv("TV_ABIS") ?: "arm64-v8a,armeabi-v7a").split(",")
            excludes += listOf("arm64-v8a", "armeabi-v7a", "x86", "x86_64")
                .filter { it !in keep }
                .map { "lib/$it/**" }
        }
        resources {
            excludes += "org/bouncycastle/pqc/**"
        }
    }
}
"""

SIGNING_BLOCK = """    signingConfigs {
        create("tomevoice") {
            storeFile = file(System.getenv("TV_KEYSTORE"))
            storePassword = System.getenv("TV_KEYSTORE_PASSWORD")
            keyAlias = System.getenv("TV_KEY_ALIAS") ?: "tomevoice"
            keyPassword = System.getenv("TV_KEYSTORE_PASSWORD")
            storeType = "pkcs12"
        }
    }

"""


def patch_gradle(path: Path, signing: bool, app_id: str = APPLICATION_ID, play: bool = False, ads: bool = False) -> str:
    text = path.read_text(encoding="utf-8")
    original = text
    notes = []

    # The id Android knows the app by (see APPLICATION_ID). Only the
    # applicationId: the namespace, and so the Kotlin package and class
    # names, stay the same for the test app.
    text, n = re.subn(r'applicationId\s*=\s*"[^"]*"', f'applicationId = "{app_id}"', text)
    if n:
        notes.append(f"applicationId {app_id}")

    # Kotlin DSL uses `minSdk = flutter.minSdkVersion`, Groovy uses
    # `minSdkVersion flutter.minSdkVersion`. Handle both, plus already-numeric
    # values from a previous run or a newer template.
    patterns = [
        (r"minSdk(?:Version)?\s*=\s*[\w.]+", f"minSdk = {MIN_SDK}"),
        (r"minSdkVersion\s+[\w.]+", f"minSdkVersion {MIN_SDK}"),
        (r"targetSdk(?:Version)?\s*=\s*[\w.]+", f"targetSdk = {TARGET_SDK}"),
        (r"targetSdkVersion\s+[\w.]+", f"targetSdkVersion {TARGET_SDK}"),
    ]
    for pattern, replacement in patterns:
        text, count = re.subn(pattern, replacement, text)
        if count:
            notes.append(f"{replacement} ({count})")

    # Each APK carries native code for its own CPU only: plugins such as
    # sherpa-onnx ship all four, which made the 64-bit APK 101 MB. CI sets
    # TV_ABIS per build. Native libraries are stored compressed: a download
    # of about half the size (Android unpacks them when installing).
    if "TV_ABIS" not in text and path.suffix == ".kts":
        # Excluded at packaging: ndk.abiFilters alone left the plugins' other
        # CPUs in the APK (checked in a CI build).
        text = text.rstrip() + PACKAGING
        notes.append("one CPU per APK, compressed native libraries, no BouncyCastle PQC data")

    if PDFBOX not in text:
        if path.suffix == ".kts":
            text = text.rstrip() + f"\n\ndependencies {{\n    {PDFBOX}\n}}\n"
        else:
            text = text.rstrip() + "\n\ndependencies {\n    implementation 'com.tom-roush:pdfbox-android:2.0.27.0'\n}\n"
        notes.append("pdfbox")

    # Web novels: the background check for new chapters (NovelCheckWorker.kt).
    if WORK not in text and path.suffix == ".kts":
        text = text.rstrip() + f"\n\ndependencies {{\n    {WORK}\n}}\n"
        notes.append("workmanager")

    if TESSERACT not in text and TESSERACT_GROOVY not in text:
        if path.suffix == ".kts":
            text = text.rstrip() + "\n" + JITPACK + f"\ndependencies {{\n    {TESSERACT}\n}}\n"
        else:
            text = text.rstrip() + "\n" + JITPACK_GROOVY + f"\ndependencies {{\n    {TESSERACT_GROOVY}\n}}\n"
        notes.append("tesseract (OCR)")

    if play and PLAY_UPDATE not in text and path.suffix == ".kts":
        text = text.rstrip() + f"\n\ndependencies {{\n    {PLAY_UPDATE}\n}}\n"
        notes.append("play in-app updates")

    if play and PLAY_BILLING not in text and path.suffix == ".kts":
        text = text.rstrip() + f"\n\ndependencies {{\n    {PLAY_BILLING}\n}}\n"
        notes.append("play billing (Premium)")

    # Ads (16 above): the Play build with an AdMob app id only.
    if ads and ADS_SDK not in text:
        if not play or path.suffix != ".kts":
            raise SystemExit("gradle: ads are for the Play build only (Kotlin DSL)")
        text = text.rstrip() + f"\n\ndependencies {{\n    {ADS_SDK}\n    {UMP}\n}}\n"
        notes.append("ads SDK and consent (UMP)")

    if JUMP3R not in text and JUMP3R_GROOVY not in text:
        if path.suffix == ".kts":
            text = text.rstrip() + f"\n\ndependencies {{\n    {JUMP3R}\n}}\n"
        else:
            text = text.rstrip() + f"\n\ndependencies {{\n    {JUMP3R_GROOVY}\n}}\n"
        notes.append("jump3r (MP3)")

    if LIBARCHIVE not in text and LIBARCHIVE_GROOVY not in text:
        if path.suffix == ".kts":
            text = text.rstrip() + f"\n\ndependencies {{\n    {LIBARCHIVE}\n}}\n"
        else:
            text = text.rstrip() + f"\n\ndependencies {{\n    {LIBARCHIVE_GROOVY}\n}}\n"
        notes.append("libarchive (CBR, CB7)")

    if 'proguardFiles("proguard-rules.pro")' not in text and path.suffix == ".kts":
        text, n = re.subn(
            r"(\n(\s*)release \{\n)",
            lambda m: m.group(1) + m.group(2) + '    proguardFiles("proguard-rules.pro")\n',
            text,
            count=1,
        )
        if n:
            notes.append("proguard rules")

    if signing and 'create("tomevoice")' not in text:
        if path.suffix != ".kts" or "    buildTypes {" not in text:
            raise SystemExit("gradle: cannot place signingConfigs — CHECK THE TEMPLATE")
        text = text.replace("    buildTypes {", SIGNING_BLOCK + "    buildTypes {", 1)
        text, n = re.subn(
            r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
            'signingConfig = signingConfigs.getByName("tomevoice")',
            text,
        )
        if n != 1:
            raise SystemExit("gradle: release signingConfig line not found — CHECK THE TEMPLATE")
        notes.append("release signed with the TomeVoice key")

    if text != original:
        path.write_text(text, encoding="utf-8")
        return "gradle: " + ", ".join(notes)
    if not notes:
        return "gradle: nothing matched — CHECK THE TEMPLATE"
    return "gradle: already patched"


def main() -> int:
    app_dir = Path(sys.argv[1]) if len(sys.argv) > 1 else Path.cwd()

    # Unset or empty: the real app.
    app_id = os.environ.get("TV_APP_ID") or APPLICATION_ID
    label = os.environ.get("TV_APP_LABEL") or APP_LABEL
    if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+", app_id):
        raise SystemExit(f"TV_APP_ID {app_id!r} is not an application id")
    if app_id != APPLICATION_ID:
        print(f"variant: {app_id} ({label}), a separate app beside {APPLICATION_ID}")

    manifest = app_dir / "android/app/src/main/AndroidManifest.xml"
    if not manifest.exists():
        raise SystemExit(f"not found: {manifest} (run flutter create first)")
    play = os.environ.get("TV_STORE") == "play"
    if play:
        print("store: Google Play (no self-updater, no battery exemption request)")
        # Play's own sources over the GitHub build's stand-ins (PlayUpdates.kt).
        play_overlay = app_dir / "android_overlay_play"
        if play_overlay.is_dir():
            shutil.copytree(play_overlay, app_dir / "android", dirs_exist_ok=True)
            print("store: Play's in-app updates and billing")
    ads_id = ads_app_id(play, os.environ.get("TV_TEST") == "1")
    if ads_id:
        # The real Ads.kt over the stand-in (lib/ads/ad_units.dart).
        shutil.copytree(app_dir / "android_overlay_ads", app_dir / "android", dirs_exist_ok=True)
        print(f"store: ads ({'Google test app id' if ads_id == TEST_ADMOB_APP_ID else 'AdMob app ' + ads_id})")
    elif play:
        print("store: no ads (no AdMob app id yet: ADMOB_APP_ID is empty)")
    print(patch_manifest(manifest, label, play=play, ads_id=ads_id))

    gradle_candidates = [
        app_dir / "android/app/build.gradle.kts",
        app_dir / "android/app/build.gradle",
    ]
    gradle = next((p for p in gradle_candidates if p.exists()), None)
    if gradle is None:
        raise SystemExit("no android/app/build.gradle[.kts] found")
    # The path is enough: CI names it here and writes the key there only for
    # the two build steps, deleting it straight after. Gradle reads it when it
    # signs, and fails loudly if it is missing then.
    keystore = os.environ.get("TV_KEYSTORE", "")
    signing = bool(keystore)
    if not signing:
        print("gradle: TV_KEYSTORE not set — release APK uses the throwaway debug key")
    elif not Path(keystore).exists():
        print(f"gradle: {keystore} is written just before the build")
    print(patch_gradle(gradle, signing, app_id, play=play, ads=bool(ads_id)))
    print(patch_repositories(app_dir))
    print(patch_gradle_properties(app_dir / "android/gradle.properties"))

    return 0


# Flutter's engine is on Flutter's own server and nowhere else. The same
# words in Kotlin and Groovy.
ENGINE_REPOSITORY = """
        exclusiveContent {
            forRepository {
                maven {
                    url = uri("https://storage.googleapis.com/download.flutter.io")
                }
            }
            filter { includeGroup("io.flutter") }
        }"""


def patch_repositories(app_dir: Path) -> str:
    """io.flutter asked of Flutter's server only, whatever repositories the
    plugins add. Gradle asked Maven Central for the engine first, which does
    not have it, and once Central was refusing CI's machines (HTTP 429) no
    build without the engine in its cache could pass."""
    path = next((f for f in (app_dir / "android/build.gradle.kts", app_dir / "android/build.gradle") if f.exists()), None)
    if path is None:
        raise SystemExit("no android/build.gradle[.kts] found")
    text = path.read_text(encoding="utf-8")
    if "exclusiveContent" in text:
        return "repositories: the engine's already set"
    text, n = re.subn(r"(allprojects\s*\{\s*repositories\s*\{)", lambda m: m[1] + ENGINE_REPOSITORY, text, count=1)
    if not n:
        raise SystemExit(f"{path.name}: no allprojects repositories to add the engine's to")
    path.write_text(text, encoding="utf-8", newline="\n")
    return "repositories: the engine from Flutter's server only"


def patch_gradle_properties(path: Path) -> str:
    """Gradle's build cache on: CI keeps ~/.gradle/caches between runs, so the
    Kotlin, dex and R8 work of an unchanged Android side is reused instead of
    redone. The outputs are the same either way; only the time changes."""
    text = path.read_text(encoding="utf-8") if path.exists() else ""
    if re.search(r"^org\.gradle\.caching\s*=", text, re.M):
        return "gradle.properties: build cache already set"
    if text and not text.endswith("\n"):
        text += "\n"
    path.write_text(text + "org.gradle.caching=true\n", encoding="utf-8", newline="\n")
    return "gradle.properties: build cache on"


if __name__ == "__main__":
    raise SystemExit(main())
