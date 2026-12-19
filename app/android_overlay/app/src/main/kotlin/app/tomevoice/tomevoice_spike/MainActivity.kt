package app.tomevoice.tomevoice_spike

import android.Manifest
import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Platform side of TomeVoice that needs the activity: file import, pickers,
 * the window, prompts, intents.
 *
 * Reading aloud (the voice, the player, the phone's audio, the card) is the
 * engine's, not the activity's: ReadingCore, for the life of the process. The
 * activity shows that one engine (provideFlutterEngine) and lets go of it
 * without ending the reading.
 */
class MainActivity : FlutterActivity() {

    private val channelName = "tomevoice/tts"
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private val pages = Executors.newSingleThreadExecutor()
    private var channel: MethodChannel? = null

    /** Speaking into the journal (Dictation.kt): this activity's, as the microphone is asked of it. */
    private var dictation: Dictation? = null

    /** Play's in-app updates in the Play build; a stand-in in the GitHub one. */
    private var playUpdates: PlayUpdates? = null

    /** Ads in the Play build (Ads.kt from android_overlay_ads); a stand-in with none in the GitHub one. */
    private var ads: Ads? = null

    /** Premium through Google Play in the Play build; a stand-in that sells nothing in the GitHub one. */
    private var billing: Billing? = null

    /** This activity came to an engine already running Dart (see onCreate). */
    private var rejoined = false

    /** Whether the engine goes with this activity, decided as it lets go. */
    private var engineGoes = false

    // A call waiting on Android's file dialog or the lock screen is kept in
    // PendingPicks, not here: Android may close this activity while that
    // screen is open and give the answer to the next one.

    /** Files opened with or shared to TomeVoice (several pictures at once, say): see handleViewIntent. */
    private var pendingOpen: List<Map<String, String>>? = null

    /** A link or words shared to TomeVoice: id, text and subject (see takeSharedText). */
    private var pendingShare: Map<String, String>? = null

    /** A widget was tapped: the book to open (and play), or the page to show. */
    private var pendingWidget: Map<String, Any>? = null

    companion object {
        private const val REQ_PICK = 71
        private const val REQ_NOTIFY = 72
        private const val REQ_IMAGE = 73
        private const val REQ_BACKUP = 74
        private const val REQ_RESTORE = 75
        private const val REQ_CONFIRM = 76
        private const val REQ_FOLDER = 77
        private const val REQ_CAMERA = 78
        private const val REQ_ARTICLE_BROWSER = 79

        /** The launch argument that has a PDF's extraction written out (dumpPdfIfAsked). */
        private const val EXTRA_DUMP_PDF = "dumpPdf"
        private const val LOG_TAG = "TomeVoice"
    }

    /**
     * [text] to an app that looks words up or translates them: Android's own
     * Translate when asked to translate (Android 10 and later), else every app
     * that offers to act on chosen text (dictionaries, Translate, Wikipedia).
     * False when the phone has none.
     */
    private fun processText(text: String, translate: Boolean): Boolean {
        if (text.isBlank()) return false
        if (translate && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val t = Intent(Intent.ACTION_TRANSLATE).putExtra(Intent.EXTRA_TEXT, text)
            if (t.resolveActivity(packageManager) != null) {
                try {
                    startActivity(t)
                    return true
                } catch (e: Exception) {
                    // Then the apps that act on chosen text.
                }
            }
        }
        val pick = Intent(Intent.ACTION_PROCESS_TEXT)
            .setType("text/plain")
            .putExtra(Intent.EXTRA_PROCESS_TEXT, text)
            .putExtra(Intent.EXTRA_PROCESS_TEXT_READONLY, true)
        @Suppress("DEPRECATION")
        if (packageManager.queryIntentActivities(pick, 0).isEmpty()) return false
        return try {
            startActivity(Intent.createChooser(pick, if (translate) "Translate with" else "Look up with"))
            true
        } catch (e: Exception) {
            false
        }
    }

    /**
     * The colours Android 12 and later make from the wallpaper for every app
     * (Material You): five families, each a tone per shade from 0 (white) to
     * 1000 (black), as ARGB. Null on older phones, which have none.
     */
    private fun systemColours(): Map<String, List<Int>>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return null
        val families = mapOf(
            "accent1" to intArrayOf(
                android.R.color.system_accent1_0, android.R.color.system_accent1_10,
                android.R.color.system_accent1_50, android.R.color.system_accent1_100,
                android.R.color.system_accent1_200, android.R.color.system_accent1_300,
                android.R.color.system_accent1_400, android.R.color.system_accent1_500,
                android.R.color.system_accent1_600, android.R.color.system_accent1_700,
                android.R.color.system_accent1_800, android.R.color.system_accent1_900,
                android.R.color.system_accent1_1000,
            ),
            "accent2" to intArrayOf(
                android.R.color.system_accent2_0, android.R.color.system_accent2_10,
                android.R.color.system_accent2_50, android.R.color.system_accent2_100,
                android.R.color.system_accent2_200, android.R.color.system_accent2_300,
                android.R.color.system_accent2_400, android.R.color.system_accent2_500,
                android.R.color.system_accent2_600, android.R.color.system_accent2_700,
                android.R.color.system_accent2_800, android.R.color.system_accent2_900,
                android.R.color.system_accent2_1000,
            ),
            "accent3" to intArrayOf(
                android.R.color.system_accent3_0, android.R.color.system_accent3_10,
                android.R.color.system_accent3_50, android.R.color.system_accent3_100,
                android.R.color.system_accent3_200, android.R.color.system_accent3_300,
                android.R.color.system_accent3_400, android.R.color.system_accent3_500,
                android.R.color.system_accent3_600, android.R.color.system_accent3_700,
                android.R.color.system_accent3_800, android.R.color.system_accent3_900,
                android.R.color.system_accent3_1000,
            ),
            "neutral1" to intArrayOf(
                android.R.color.system_neutral1_0, android.R.color.system_neutral1_10,
                android.R.color.system_neutral1_50, android.R.color.system_neutral1_100,
                android.R.color.system_neutral1_200, android.R.color.system_neutral1_300,
                android.R.color.system_neutral1_400, android.R.color.system_neutral1_500,
                android.R.color.system_neutral1_600, android.R.color.system_neutral1_700,
                android.R.color.system_neutral1_800, android.R.color.system_neutral1_900,
                android.R.color.system_neutral1_1000,
            ),
            "neutral2" to intArrayOf(
                android.R.color.system_neutral2_0, android.R.color.system_neutral2_10,
                android.R.color.system_neutral2_50, android.R.color.system_neutral2_100,
                android.R.color.system_neutral2_200, android.R.color.system_neutral2_300,
                android.R.color.system_neutral2_400, android.R.color.system_neutral2_500,
                android.R.color.system_neutral2_600, android.R.color.system_neutral2_700,
                android.R.color.system_neutral2_800, android.R.color.system_neutral2_900,
                android.R.color.system_neutral2_1000,
            ),
        )
        return families.mapValues { (_, ids) -> ids.map { getColor(it) } }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // An engine already running: the app is there, or a book was being
        // read or saved as audio with no activity, and this activity only
        // shows it. (Saving as audio, "tomevoice/export", is the engine's:
        // ReadingCore.exporter, attached to this activity in engineFor.)
        rejoined = flutterEngine.dartExecutor.isExecutingDart

        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel = ch
        dictation?.close()
        dictation = Dictation(this, flutterEngine)
        playUpdates?.close()
        playUpdates = PlayUpdates(this, flutterEngine)
        ads?.close()
        ads = Ads(this, flutterEngine)
        billing?.close()
        billing = Billing(this, flutterEngine)
        ch.setMethodCallHandler { call, result ->
            // Asking to show the notification is the activity's part of it.
            if (call.method == "session" && call.argument<Boolean>("active") == true) askToNotify()
            // Reading's calls are the engine's, answered with or without an
            // activity; the rest are this activity's.
            if (ReadingCore.handle(call, result)) return@setMethodCallHandler
            when (call.method) {
                "openTtsSettings" -> {
                    try {
                        startActivity(
                            Intent("com.android.settings.TTS_SETTINGS")
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "pickDocuments" -> pickDocuments(result)
                // Pictures of pages, several at once, to bind as one book.
                "pickPictures" -> pickDocuments(result, "image/*")
                // Or taken with the camera, one page at a time.
                "takePhoto" -> takePhoto(result, call.argument<Boolean>("fresh") == true)
                // Answered once they are gone: a book's first photo taken
                // straight after must not be swept away with them.
                "dropPhotos" -> io.execute {
                    ShareProvider.cameraDir(cacheDir).listFiles()?.forEach { it.delete() }
                    main.post { result.success(null) }
                }
                "bindPictures" -> bindPictures(
                    call.argument<List<String>>("paths").orEmpty(),
                    call.argument<String>("name") ?: "Pictures.pdf",
                    call.argument<String>("title"),
                    result,
                )
                // What was copied: its words, and its HTML when it came from
                // a page or a document (headings and lists kept in the book).
                "clipboard" -> {
                    val clip = (getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager).primaryClip
                    val item = if (clip != null && clip.itemCount > 0) clip.getItemAt(0) else null
                    result.success(
                        if (item == null) null else mapOf(
                            "text" to (item.text?.toString() ?: item.coerceToText(this)?.toString() ?: ""),
                            "html" to item.htmlText,
                        )
                    )
                }
                "pickImage" -> {
                    if (stillPicking(REQ_IMAGE)) {
                        result.error("PICK_IN_PROGRESS", "A picker is already open", null)
                    } else {
                        // A picture by default; any [type] asked for (a
                        // font: "*/*", as file managers label fonts as anything).
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = call.argument<String>("type") ?: "image/*"
                        }
                        startPick(REQ_IMAGE, intent, PendingPicks.Pick(result, this), "PICK")
                    }
                }
                // The files a share that started the app brought (see handleViewIntent).
                "pendingOpen" -> {
                    result.success(pendingOpen)
                    pendingOpen = null
                }
                "pendingShare" -> {
                    result.success(pendingShare)
                    pendingShare = null
                }
                "extractPdf" -> extractPdf(call.argument<String>("path"), result)
                "pdfInfo" -> {
                    val path = call.argument<String>("path").orEmpty()
                    pages.execute {
                        try {
                            val info = PdfPages.info(path, cacheDir)
                            main.post { result.success(info) }
                        } catch (e: Throwable) {
                            main.post { result.error("PDF_PAGES", e.message ?: "Cannot show pages", null) }
                        }
                    }
                }
                "pdfRender" -> {
                    val path = call.argument<String>("path").orEmpty()
                    val index = call.argument<Int>("page") ?: 0
                    val width = call.argument<Int>("width") ?: 1080
                    // Only this part of the page, when its margins are cut.
                    val crop = call.argument<List<Number>>("crop")?.map { it.toFloat() }?.toFloatArray()
                    pages.execute {
                        try {
                            val file = PdfPages.render(path, index, width, cacheDir, crop)
                            main.post { result.success(file) }
                        } catch (e: Throwable) {
                            main.post { result.error("PDF_PAGES", e.message ?: "Cannot draw page", null) }
                        }
                    }
                }
                // Where the print lies on pages, for Crop margins.
                "pdfPrint" -> {
                    val path = call.argument<String>("path").orEmpty()
                    val indices = call.argument<List<Number>>("pages").orEmpty().map { it.toInt() }
                    pages.execute {
                        try {
                            val found = PdfPages.prints(path, indices, cacheDir)
                            main.post { result.success(found) }
                        } catch (e: Throwable) {
                            main.post { result.error("PDF_PAGES", e.message ?: "Cannot look at the pages", null) }
                        }
                    }
                }
                // A scanned PDF read with OCR, in a foreground service (Ocr.kt).
                "ocrStart" -> {
                    try {
                        result.success(OcrService.start(this, call.arguments as Map<*, *>))
                    } catch (e: Exception) {
                        result.error("OCR", e.message ?: "The scan could not be read", null)
                    }
                }
                "ocrStop" -> {
                    OcrService.stop()
                    result.success(null)
                }
                "ocrStatus" -> result.success(OcrService.status())
                // A CBR or CB7 made into a CBZ for an import (ComicArchive.kt).
                "comicRepack" -> {
                    val source = File(call.argument<String>("path").orEmpty())
                    val out = File(call.argument<String>("out").orEmpty())
                    Thread {
                        android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND)
                        try {
                            var lastReport = 0L
                            val pages = ComicArchive.repack(source, out) { done, total ->
                                val now = System.currentTimeMillis()
                                if (now - lastReport > 250) {
                                    lastReport = now
                                    event(mapOf("type" to "importProgress", "done" to done, "total" to total))
                                }
                            }
                            main.post { result.success(pages) }
                        } catch (e: ComicArchive.ComicArchiveException) {
                            main.post { result.error("COMIC", e.message, null) }
                        } catch (e: Throwable) {
                            out.delete()
                            main.post { result.error("COMIC", "This comic could not be opened (${e.message ?: e.javaClass.simpleName}).", null) }
                        }
                    }.start()
                }
                "outputDir" -> result.success(outputDir().absolutePath)
                "launchArgs" -> result.success(launchArgs())
                // Text in an East Asian legacy encoding (GBK, Big5, Shift_JIS,
                // EUC-KR...), decoded by Android's own charsets for an import.
                "decodeCharset" -> {
                    val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                    val name = call.argument<String>("charset").orEmpty()
                    io.execute {
                        try {
                            // The Windows supersets: what files called these really are.
                            val charset = java.nio.charset.Charset.forName(
                                when (name.uppercase()) {
                                    "SHIFT_JIS", "SJIS" -> "windows-31j"
                                    "EUC-KR" -> "x-windows-949"
                                    else -> name
                                }
                            )
                            val text = String(bytes, charset)
                            main.post { result.success(text) }
                        } catch (e: Exception) {
                            main.post { result.error("CHARSET", e.message, null) }
                        }
                    }
                }
                // A word or a sentence held in the reader, to the phone's own
                // dictionary and translate apps: TomeVoice itself goes nowhere.
                "lookUp" -> result.success(processText(call.argument<String>("text").orEmpty(), translate = false))
                "translate" -> result.success(processText(call.argument<String>("text").orEmpty(), translate = true))
                "openUrl" -> {
                    val scheme = Uri.parse(call.argument<String>("url").orEmpty()).scheme?.lowercase()
                    if (scheme != "https" && scheme != "http" && scheme != "mailto") {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        // mailto: a problem report from the Play version,
                        // opened in the reader's email app for them to send.
                        val action = if (scheme == "mailto") Intent.ACTION_SENDTO else Intent.ACTION_VIEW
                        startActivity(
                            Intent(action, Uri.parse(call.argument<String>("url").orEmpty()))
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "readNovelDokushaBackup" -> {
                    val path = call.argument<String>("path").orEmpty()
                    // Its own thread: a backup can be large, and the shared
                    // executors serve speech and PDF pages.
                    Thread {
                        try {
                            val out = NovelDokushaImport.read(path, cacheDir)
                            main.post { result.success(out) }
                        } catch (e: Throwable) {
                            main.post { result.error("ND_IMPORT", e.message ?: "Cannot read that backup", null) }
                        }
                    }.start()
                }
                "backupSize" -> {
                    val chapters = call.argument<Boolean>("includeChapters") != false
                    Thread {
                        val bytes = try {
                            LibraryBackup.size(outputDir(), chapters, File(filesDir, "sources"))
                        } catch (e: Throwable) {
                            -1L
                        }
                        main.post { result.success(bytes) }
                    }.start()
                }
                "backupLibrary" -> {
                    if (stillPicking(REQ_BACKUP, REQ_RESTORE)) {
                        result.error("BUSY", "A backup or restore is already running", null)
                    } else {
                        val pick = PendingPicks.Pick(
                            result,
                            this,
                            manifest = call.argument<String>("manifest").orEmpty(),
                            chapters = call.argument<Boolean>("includeChapters") != false,
                        )
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "application/zip"
                            putExtra(Intent.EXTRA_TITLE, call.argument<String>("fileName") ?: "TomeVoice-backup.zip")
                        }
                        startPick(REQ_BACKUP, intent, pick, "BACKUP")
                    }
                }
                "pickBackup" -> {
                    if (stillPicking(REQ_BACKUP, REQ_RESTORE)) {
                        result.error("BUSY", "A backup or restore is already running", null)
                    } else {
                        val pick = PendingPicks.Pick(
                            result,
                            this,
                            staging = File(call.argument<String>("staging").orEmpty()),
                        )
                        // Any type: file managers label zips inconsistently.
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        startPick(REQ_RESTORE, intent, pick, "RESTORE")
                    }
                }
                "shareImage", "shareFile" -> {
                    // A picture in cache/share (or another file made to be
                    // passed on, as its type), with words to go with it.
                    try {
                        val file = File(call.argument<String>("path").orEmpty())
                        val shared = File(ShareProvider.dir(cacheDir), file.name)
                        if (file.canonicalPath != shared.canonicalPath) file.copyTo(shared, overwrite = true)
                        val uri = ShareProvider.uriFor("$packageName.share", shared)
                        val send = Intent(Intent.ACTION_SEND).apply {
                            type = call.argument<String>("mime") ?: "image/png"
                            putExtra(Intent.EXTRA_STREAM, uri)
                            call.argument<String>("text")?.let { putExtra(Intent.EXTRA_TEXT, it) }
                            clipData = android.content.ClipData.newRawUri("", uri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(Intent.createChooser(send, null).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SHARE", e.message ?: "Could not share", null)
                    }
                }
                "shareDir" -> result.success(ShareProvider.dir(cacheDir).absolutePath)
                "is64Bit" -> result.success(android.os.Process.is64Bit())
                "playUrl" -> {
                    stopSample()
                    val url = call.argument<String>("url").orEmpty()
                    try {
                        sampler = android.media.MediaPlayer().apply {
                            setAudioAttributes(
                                android.media.AudioAttributes.Builder()
                                    .setUsage(android.media.AudioAttributes.USAGE_MEDIA)
                                    .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SPEECH)
                                    .build()
                            )
                            setDataSource(url)
                            setOnPreparedListener { it.start() }
                            setOnCompletionListener {
                                stopSample()
                                event(mapOf("type" to "urlSampleDone", "url" to url))
                            }
                            setOnErrorListener { _, _, _ ->
                                stopSample()
                                event(mapOf("type" to "urlSampleFailed", "url" to url))
                                true
                            }
                            prepareAsync()
                        }
                        result.success(null)
                    } catch (e: Exception) {
                        stopSample()
                        result.error("SAMPLE", e.message, null)
                    }
                }
                "stopUrl" -> {
                    stopSample()
                    result.success(null)
                }
                "installApk" -> {
                    // A downloaded update (in cache/share) to Android's
                    // installer, which asks the reader to confirm. The first
                    // time, Android must be told TomeVoice may install apps.
                    if (!packageManager.canRequestPackageInstalls()) {
                        startActivity(
                            Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
                                .setData(android.net.Uri.parse("package:$packageName"))
                        )
                        result.success("permission")
                    } else {
                        try {
                            val file = File(call.argument<String>("path").orEmpty())
                            if (!isOwnUpdate(file)) {
                                file.delete()
                                result.success("notOurs")
                                return@setMethodCallHandler
                            }
                            val uri = ShareProvider.uriFor("$packageName.share", file)
                            startActivity(Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            })
                            result.success("started")
                        } catch (e: Exception) {
                            result.error("install", e.message, null)
                        }
                    }
                }
                "widgetLaunch" -> {
                    result.success(pendingWidget)
                    pendingWidget = null
                }
                "pinWidget" -> {
                    // Ask the launcher to put a widget on the home screen
                    // (Android shows its own "Add to home screen" sheet).
                    val mgr = getSystemService(android.appwidget.AppWidgetManager::class.java)
                    val cls = when (call.argument<String>("kind")) {
                        "playerWide" -> PlayerWidgetWide::class.java
                        "playerStamp" -> PlayerStampWidget::class.java
                        "streak" -> StreakWidget::class.java
                        "streakWide" -> StreakWidgetWide::class.java
                        else -> PlayerWidget::class.java
                    }
                    val ok = Build.VERSION.SDK_INT >= 26 && mgr != null && mgr.isRequestPinAppWidgetSupported &&
                        mgr.requestPinAppWidget(android.content.ComponentName(this, cls), null, null)
                    result.success(ok)
                }
                "refreshWidgets" -> {
                    Widgets.refreshAll(this)
                    result.success(null)
                }
                "restartApp" -> {
                    // After a restore every store must read the new files; a
                    // fresh process is the one sure way. The process must end
                    // at once: given time, the new activity starts in this
                    // process and dies with it (found on the phone).
                    result.success(null)
                    startActivity(
                        Intent.makeRestartActivityTask(
                            android.content.ComponentName(this, MainActivity::class.java)
                        )
                    )
                    Runtime.getRuntime().exit(0)
                }
                "volumeKeysTurnPages" -> {
                    volumeKeysTurnPages = call.argument<Boolean>("on") == true
                    result.success(null)
                }
                "keepScreenOn" -> {
                    if (call.argument<Boolean>("on") == true) {
                        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    } else {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }
                    result.success(null)
                }
                // Settings > Appearance > Steady 60 Hz (see DisplayRate).
                "fastScreen" -> result.success(DisplayRate.fastScreen(this))
                "steadyRate" -> {
                    DisplayRate.want(this, call.argument<Boolean>("on") == true)
                    result.success(null)
                }
                "screenBrightness" -> {
                    // The reader's own brightness while a book is open, from
                    // the phone's lowest (0) to full (1); below 0, the
                    // phone's own again. Only while this window is in front.
                    val level = call.argument<Number>("level")?.toFloat() ?: -1f
                    window.attributes = window.attributes.apply {
                        screenBrightness = if (level < 0f) {
                            WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        } else {
                            level.coerceIn(0f, 1f)
                        }
                    }
                    result.success(null)
                }
                "webUserAgent" -> {
                    try {
                        result.success(BrowserCheck.userAgent(this))
                    } catch (e: Exception) {
                        // No WebView installed: the built-in agent stays.
                        result.success(null)
                    }
                }
                // The check in a web view holding the cookies of the source
                // that met it alone (SourcesBridge's "browserFetch" is the
                // page through it nobody sees).
                "articleWifi" -> {
                    val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as android.net.ConnectivityManager
                    val capabilities = manager.getNetworkCapabilities(manager.activeNetwork)
                    result.success(capabilities?.hasTransport(android.net.NetworkCapabilities.TRANSPORT_WIFI) == true)
                }
                "articleBrowser" -> {
                    if (Build.VERSION.SDK_INT < 28) {
                        result.error("BROWSER_VERSION", "The article browser requires Android 9 or later.", null)
                    } else {
                        val intent = Intent(this, ArticleBrowserActivity::class.java)
                            .putExtra("url", call.argument<String>("url"))
                            .putExtra("clear", call.argument<Boolean>("clear") == true)
                        startPick(REQ_ARTICLE_BROWSER, intent, PendingPicks.Pick(result, this), "ARTICLE_BROWSER")
                    }
                }
                "browserCheck" -> {
                    val url = call.argument<String>("url")
                    val agent = call.argument<String>("userAgent")
                    if (url == null || agent == null) {
                        result.success(null)
                    } else {
                        try {
                            BrowserCheck.open(
                                { SourcesBridge.currentActivity() },
                                url,
                                agent,
                                BrowserCheck.Seed.of(call.argument<Any>("cookies"), call.argument<Any>("domain")),
                            ) { got -> result.success(got) }
                        } catch (e: Exception) {
                            result.error("BROWSER_CHECK", e.message ?: "No web view on this phone", null)
                        }
                    }
                }
                "deviceSecure" -> result.success(keyguard().isDeviceSecure)
                "confirmUser" -> confirmUser(call.argument<String>("title") ?: "TomeVoice", call.argument<String>("subtitle"), result)
                "hideRecents" -> {
                    hideRecents(call.argument<Boolean>("on") == true)
                    result.success(null)
                }
                "openSecuritySettings" -> {
                    try {
                        startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "appVersion" -> {
                    try {
                        @Suppress("DEPRECATION")
                        result.success(packageManager.getPackageInfo(packageName, 0).versionName)
                    } catch (e: Exception) {
                        result.success(null)
                    }
                }
                // The phone, for a problem report the reader reads and sends
                // themselves (About > Report a problem).
                "deviceInfo" -> result.success(
                    mapOf(
                        "android" to Build.VERSION.RELEASE,
                        "sdk" to Build.VERSION.SDK_INT,
                        "maker" to Build.MANUFACTURER,
                        "model" to Build.MODEL,
                    )
                )
                // What makes a phone slow or fast to speak, for the voice log
                // the reader shares themselves (About > Voice log): its
                // memory, cores, 32 or 64 bits, battery saver, and the
                // version of the speech engine in use ([engine]).
                "phoneDetails" -> {
                    val details = mutableMapOf<String, Any>()
                    try {
                        val am = getSystemService(android.content.Context.ACTIVITY_SERVICE) as android.app.ActivityManager
                        val mi = android.app.ActivityManager.MemoryInfo()
                        am.getMemoryInfo(mi)
                        details["memoryMb"] = mi.totalMem / 1048576L
                        details["freeMb"] = mi.availMem / 1048576L
                        details["lowRam"] = am.isLowRamDevice
                    } catch (e: Exception) {
                    }
                    try {
                        val pm = getSystemService(android.content.Context.POWER_SERVICE) as android.os.PowerManager
                        details["powerSave"] = pm.isPowerSaveMode
                    } catch (e: Exception) {
                    }
                    details["cores"] = Runtime.getRuntime().availableProcessors()
                    details["abis"] = Build.SUPPORTED_ABIS.joinToString(",")
                    details["is64"] = android.os.Process.is64Bit()
                    val engine = call.argument<String>("engine").orEmpty()
                    if (engine.isNotEmpty()) {
                        try {
                            @Suppress("DEPRECATION")
                            details["engineVersion"] = packageManager.getPackageInfo(engine, 0).versionName ?: ""
                        } catch (e: Exception) {
                        }
                    }
                    result.success(details)
                }
                // The wallpaper's colours, for a theme that follows them
                // (Settings > Appearance). Null before Android 12.
                "systemColours" -> result.success(systemColours())
                "setLauncherIcon" -> {
                    LauncherIcon.want(call.argument<String>("key"))
                    result.success(null)
                }
                "launcherIcon" -> result.success(LauncherIcon.current(this))
                "pickFolder" -> {
                    if (stillPicking(REQ_FOLDER)) {
                        result.error("BUSY", "A folder is already being chosen", null)
                    } else {
                        // A folder to write into from then on (automatic
                        // backups, quotes as Markdown).
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
                            addFlags(
                                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION
                            )
                        }
                        startPick(REQ_FOLDER, intent, PendingPicks.Pick(result, this), "FOLDER")
                    }
                }
                "folderOk" -> {
                    val tree = call.argument<String>("tree").orEmpty()
                    result.success(contentResolver.persistedUriPermissions.any {
                        it.uri.toString() == tree && it.isWritePermission
                    })
                }
                "writeToFolder", "copyToFolder", "listFolder", "deleteFromFolder", "backupToFolder" -> folderCall(call, result)
                else -> result.notImplemented()
            }
        }

        // Web novels: their own channel (SourcesBridge.kt), also registered
        // on the background check's engine, where this activity is not.
        SourcesBridge.attach(this, flutterEngine.dartExecutor.binaryMessenger, this)
        // A scan being read says how far it has got (ocr_jobs.dart), to the
        // engine rather than to this activity: what it does while no window
        // shows the app still reaches Dart, and an activity that goes takes
        // nothing from one that came after it.
        OcrService.onEvent = { e -> ReadingCore.event(e) }
        cleanSynthDir()
        handleViewIntent(intent)
        dumpPdfIfAsked(intent)
        // A widget's book for an app already running is told, as onNewIntent
        // tells it: the shelf asked once, when it first opened.
        if (takeWidgetIntent(intent) && rejoined) event(mapOf("type" to "widgetLaunch"))
        // The app in a new window: edge to edge again, and built if Dart was
        // only reading (backgroundMain).
        if (rejoined) event(mapOf("type" to "shown"))
    }

    // ---------------------------------------------------------------- engine

    /**
     * The one engine (ReadingCore), not one of this activity's own: the voice
     * is Dart's, and must not end with the activity.
     */
    override fun provideFlutterEngine(context: Context): FlutterEngine = ReadingCore.engineFor(this)

    /**
     * Kept while a book is being read or saved as audio, or Dart has long
     * work going (chapters downloading, a memory being built: KeepAlive): a
     * swipe from Recents, or Android closing the activity, leaves the voice
     * reading and the work going. With none, an activity that is finishing
     * takes it along, so the next opening starts afresh, as it always did
     * (decided in cleanUpFlutterEngine, which comes first). Never while a
     * newer activity takes the engine over.
     */
    override fun shouldDestroyEngineWithHost(): Boolean = engineGoes

    /** The engine's state is live: an activity's saved state must not overwrite it. */
    override fun shouldRestoreAndSaveState(): Boolean = false

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        engineGoes = isFinishing && !isChangingConfigurations && ReadingCore.shows(this) &&
            !ReadAloudService.isRunning() && !ReadAloudService.isStarting() && !ReadingCore.saving() &&
            !KeepAlive.busy()
        // Reading and a save carry on, and so does a call waiting on a file
        // dialog (PendingPicks: the next activity gets its answer); this
        // activity's own calls (the window, prompts) go with it. Finishing
        // for good, no next activity gets that answer: closed, then.
        if (isFinishing && !isChangingConfigurations) PendingPicks.closeFrom(this)
        ReadingCore.detach(this)
        channel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        BrowserCheck.allowLocalForTests = packageName == "app.tomevoice.test"
        super.onCreate(savedInstanceState)
        // Steady 60 Hz, if the reader chose it: before the first frame.
        DisplayRate.atStart(this, intent)
        // Back at the root, where Flutter has nothing to go back to, also
        // puts TomeVoice behind when Android handles it itself (predictive
        // back, Android 16): it finished an app another app had opened (a
        // file manager's Open with), and the book being read stopped with
        // it. Flutter registers its own callback whenever it has somewhere to
        // go back to; being registered later, that one is asked first.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(
                android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT
            ) { moveTaskToBack(true) }
        }
        // An engine already running (a book read on after the last activity
        // closed): Flutter said whether it has a page to go back to when that
        // changed, to the activity before, and says it again only when it next
        // changes. Until then Back goes to Flutter, which closes a page, or at
        // the root calls popSystemNavigator: TomeVoice goes behind, as ever.
        if (rejoined) setFrameworkHandlesBack(true)
        // Draw into the camera cutout too. Without this, landscape leaves a
        // dark strip down the cutout side and under the gesture bar, where
        // the window background shows instead of the app's gradient.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            }
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
    }

    override fun onPostResume() {
        super.onPostResume()
        // One key press (keyboard, D-pad, remote) puts Android in keyboard
        // navigation and it outlines the focused view. Flutter is a single
        // full-screen view, so that outline was a green line round the whole
        // screen, clipped by the rounded corners. Flutter draws its own focus.
        disableFocusHighlight(window.decorView)
    }

    // Back out of the library puts TomeVoice behind, as Home does, instead of
    // finishing it. Finishing ran onDestroy, which ended the reading service
    // and the player, so on Android 15 and older leaving with Back stopped the
    // book being read. Android 16 (predictive back, targetSdk 36) already
    // moved the app behind, which is why it never showed there.
    override fun popSystemNavigator(): Boolean {
        moveTaskToBack(true)
        return true
    }

    private fun disableFocusHighlight(view: View) {
        if (Build.VERSION.SDK_INT >= 26) view.defaultFocusHighlightEnabled = false
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) disableFocusHighlight(view.getChildAt(i))
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleViewIntent(intent)
        dumpPdfIfAsked(intent)
        if (takeWidgetIntent(intent)) event(mapOf("type" to "widgetLaunch"))
    }

    /** Keep what a widget asked for, for the app to act on. */
    private fun takeWidgetIntent(intent: Intent?): Boolean {
        val i = intent ?: return false
        val book = i.getStringExtra(Widgets.EXTRA_BOOK)
        val page = i.getStringExtra(Widgets.EXTRA_PAGE)
        if (book == null && page == null) return false
        pendingWidget = buildMap {
            if (book != null) put("book", book)
            if (page != null) put("page", page)
            if (i.getBooleanExtra(Widgets.EXTRA_PLAY, false)) put("play", true)
        }
        i.removeExtra(Widgets.EXTRA_BOOK)
        i.removeExtra(Widgets.EXTRA_PAGE)
        return true
    }

    /**
     * Whether the APK at [file] is an update of this app: the same package,
     * signed with the same key when Android can tell. Android itself refuses
     * a same-package update signed by someone else; this stops an APK for a
     * different package (installed as a second app, under TomeVoice's name)
     * from ever being offered.
     */
    private fun isOwnUpdate(file: File): Boolean {
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
        else @Suppress("DEPRECATION") PackageManager.GET_SIGNATURES
        val apk = packageManager.getPackageArchiveInfo(file.path, flags) ?: return false
        if (apk.packageName != packageName) return false
        val mine = packageManager.getPackageInfo(packageName, flags)
        val theirs = signers(apk)
        return theirs.isEmpty() || theirs == signers(mine)
    }

    private fun signers(p: android.content.pm.PackageInfo): Set<String> =
        if (Build.VERSION.SDK_INT >= 28) {
            p.signingInfo?.apkContentsSigners?.map { it.toCharsString() }?.toSet() ?: emptySet()
        } else {
            @Suppress("DEPRECATION")
            p.signatures?.map { it.toCharsString() }?.toSet() ?: emptySet()
        }

    /** A voice's sample, streamed (Settings → Natural voices). */
    private var sampler: android.media.MediaPlayer? = null

    private fun stopSample() {
        val s = sampler ?: return
        sampler = null
        try {
            s.stop()
        } catch (_: Exception) {
        }
        s.release()
    }

    /** Set by the reader while its pages want the volume keys. */
    @Volatile
    private var volumeKeysTurnPages = false

    /**
     * The volume keys turn the reader's pages while it asks for them (pages
     * shown, nothing read aloud): down for on, up for back, held to keep
     * turning. Both the press and the release are kept from the system, so
     * the volume does not change and its panel does not show.
     */
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val delta = when (event.keyCode) {
            KeyEvent.KEYCODE_VOLUME_DOWN -> 1
            KeyEvent.KEYCODE_VOLUME_UP -> -1
            else -> 0
        }
        if (delta == 0 || !volumeKeysTurnPages) return super.dispatchKeyEvent(event)
        if (event.action == KeyEvent.ACTION_DOWN) event(mapOf("type" to "pageKey", "delta" to delta))
        return true
    }

    private fun event(payload: Map<String, Any?>) {
        main.post { channel?.invokeMethod("platformEvent", payload) }
    }

    private fun outputDir(): File = getExternalFilesDir(null) ?: filesDir

    /** The file dialog closed: write the zip there, on its own thread. */
    private fun finishBackup(resultCode: Int, uri: Uri?) {
        val pick = PendingPicks.take(REQ_BACKUP) ?: return
        val reply = pick.reply
        if (resultCode != Activity.RESULT_OK || uri == null) {
            reply.success(null)
            return
        }
        val manifest = pick.manifest
        val chapters = pick.chapters
        Thread {
            try {
                val out = contentResolver.openOutputStream(uri, "wt")
                    ?: throw IllegalStateException("Android would not open that file for writing")
                var total = 0L
                val files = out.use {
                    LibraryBackup.write(outputDir(), it, manifest, chapters, File(filesDir, "sources")) { done, all ->
                        total = all
                        event(mapOf("type" to "backupProgress", "done" to done, "total" to all))
                    }
                }
                main.post { reply.success(mapOf("files" to files, "bytes" to total)) }
            } catch (e: Throwable) {
                // Leave no half-written backup behind to be trusted later.
                try {
                    android.provider.DocumentsContract.deleteDocument(contentResolver, uri)
                } catch (_: Throwable) {
                }
                main.post { reply.error("BACKUP", e.message ?: "The backup could not be written", null) }
            }
        }.start()
    }

    /** A backup was picked: unpack it into the staging folder. */
    private fun finishRestore(resultCode: Int, uri: Uri?) {
        val pick = PendingPicks.take(REQ_RESTORE) ?: return
        val reply = pick.reply
        val staging = pick.staging
        if (resultCode != Activity.RESULT_OK || uri == null || staging == null) {
            reply.success(null)
            return
        }
        Thread {
            try {
                val input = contentResolver.openInputStream(uri)
                    ?: throw IllegalStateException("Android would not open that file")
                val manifest = input.use {
                    LibraryBackup.read(it, staging) { done ->
                        event(mapOf("type" to "restoreProgress", "done" to done))
                    }
                }
                main.post { reply.success(manifest) }
            } catch (e: Throwable) {
                staging.deleteRecursively()
                main.post { reply.error("RESTORE", e.message ?: "That backup could not be read", null) }
            }
        }.start()
    }

    /**
     * Files in a folder the reader picked (pickFolder): one written, listed
     * or deleted, on a thread of its own (a backup takes a while). A folder
     * taken away, or gone, answers FOLDER.
     */
    private fun folderCall(call: MethodCall, result: MethodChannel.Result) {
        val tree = Uri.parse(call.argument<String>("tree").orEmpty())
        Thread {
            try {
                val out: Any? = when (call.method) {
                    "writeToFolder" -> {
                        val doc = createInFolder(
                            tree,
                            call.argument<String>("mime") ?: "text/plain",
                            call.argument<String>("name") ?: "TomeVoice.txt"
                        )
                        val stream = contentResolver.openOutputStream(doc, "wt")
                            ?: throw IllegalStateException("Android would not open the new file")
                        stream.use { it.write(call.argument<String>("text").orEmpty().toByteArray(Charsets.UTF_8)) }
                        queryDisplayName(doc)
                    }
                    // A file the app made (a novel as an EPUB), from its own
                    // storage only. Dart's temporary folder is code_cache:
                    // without it, every EPUB was refused.
                    "copyToFolder" -> {
                        val source = File(call.argument<String>("path").orEmpty()).canonicalFile
                        val ours = listOfNotNull(cacheDir, codeCacheDir, filesDir, externalCacheDir, getExternalFilesDir(null))
                            .map { it.canonicalPath + File.separator }
                        if (!source.isFile || ours.none { source.path.startsWith(it) }) {
                            throw IllegalStateException("That file is not one TomeVoice made")
                        }
                        val doc = createInFolder(
                            tree,
                            call.argument<String>("mime") ?: "application/octet-stream",
                            call.argument<String>("name") ?: source.name
                        )
                        try {
                            val stream = contentResolver.openOutputStream(doc, "wt")
                                ?: throw IllegalStateException("Android would not open the new file")
                            stream.use { out -> source.inputStream().use { it.copyTo(out) } }
                        } catch (e: Throwable) {
                            // No half-written copy is left behind.
                            try {
                                DocumentsContract.deleteDocument(contentResolver, doc)
                            } catch (_: Throwable) {
                            }
                            throw e
                        }
                        queryDisplayName(doc)
                    }
                    "listFolder" -> listFolder(tree)
                    "deleteFromFolder" -> {
                        val id = call.argument<String>("id").orEmpty()
                        DocumentsContract.deleteDocument(contentResolver, DocumentsContract.buildDocumentUriUsingTree(tree, id))
                        null
                    }
                    "backupToFolder" -> {
                        val doc = createInFolder(tree, "application/zip", call.argument<String>("name") ?: "TomeVoice-backup.zip")
                        try {
                            var total = 0L
                            val stream = contentResolver.openOutputStream(doc, "wt")
                                ?: throw IllegalStateException("Android would not open the new file")
                            val files = stream.use {
                                LibraryBackup.write(
                                    outputDir(),
                                    it,
                                    call.argument<String>("manifest").orEmpty(),
                                    call.argument<Boolean>("includeChapters") == true,
                                    File(filesDir, "sources"),
                                    // A secret shelf left out (AutoBackup).
                                    call.argument<List<String>>("leaveOut") ?: emptyList(),
                                    call.argument<Map<String, String>>("swapped") ?: emptyMap()
                                ) { _, all -> total = all }
                            }
                            mapOf("files" to files, "bytes" to total, "name" to queryDisplayName(doc))
                        } catch (e: Throwable) {
                            // Leave no half-written backup behind to be trusted later.
                            try {
                                DocumentsContract.deleteDocument(contentResolver, doc)
                            } catch (_: Throwable) {
                            }
                            throw e
                        }
                    }
                    else -> null
                }
                main.post { result.success(out) }
            } catch (e: SecurityException) {
                main.post { result.error("FOLDER", "TomeVoice may no longer write to that folder. Choose it again.", null) }
            } catch (e: java.io.FileNotFoundException) {
                main.post { result.error("FOLDER", "That folder is gone. Choose another.", null) }
            } catch (e: Throwable) {
                main.post { result.error("FOLDER_IO", e.message ?: "Could not write to that folder", null) }
            }
        }.start()
    }

    /** A new file [name] in the picked folder [tree]. */
    private fun createInFolder(tree: Uri, mime: String, name: String): Uri {
        val parent = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        return DocumentsContract.createDocument(contentResolver, parent, mime, name)
            ?: throw IllegalStateException("Android would not make a file in that folder")
    }

    private fun listFolder(tree: Uri): List<Map<String, Any?>> {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        val out = mutableListOf<Map<String, Any?>>()
        val columns = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED
        )
        contentResolver.query(children, columns, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                out.add(
                    mapOf(
                        "id" to c.getString(0),
                        "name" to c.getString(1),
                        "size" to (if (c.isNull(2)) 0L else c.getLong(2)),
                        "modified" to (if (c.isNull(3)) 0L else c.getLong(3))
                    )
                )
            }
        }
        return out
    }

    private fun folderName(tree: Uri): String? = try {
        val doc = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
        contentResolver.query(doc, arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME), null, null, null)
            ?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
    } catch (_: Exception) {
        null
    }

    private fun cleanSynthDir() {
        io.execute {
            // (cache/tts, the voice's, is emptied when its engine is made, in
            // ReadingCore: a book may be reading from it now.)
            // Builds before this one left a WAV per sentence in the library
            // folder. They are dead weight; nothing reads them.
            outputDir().listFiles()?.forEach {
                if (it.isFile && it.name.endsWith(".wav")) it.delete()
            }
            PdfPages.sweep(cacheDir)
        }
    }

    /** Intent extras, so a measurement run can be driven from adb. */
    private fun launchArgs(): Map<String, String> {
        val extras = intent?.extras ?: return emptyMap()
        return extras.keySet().associateWith { key ->
            @Suppress("DEPRECATION")
            extras.get(key)?.toString() ?: ""
        }
    }

    /**
     * A development tool, driven from adb like the measurement runs:
     * `--es dumpPdf <book id>` writes what the extractor reads of that PDF in
     * the library (its text, bookmarks and line layout, PdfText.dump) to
     * pdf-dump-<book id>.json beside the books, to pull off the phone and
     * study. It changes nothing, and says how it went in the log
     * (`adb logcat -s TomeVoice`).
     */
    private fun dumpPdfIfAsked(intent: Intent?) {
        val i = intent ?: return
        val id = i.getStringExtra(EXTRA_DUMP_PDF) ?: return
        // Once: not again when the activity is made anew.
        i.removeExtra(EXTRA_DUMP_PDF)
        // Any app may start this activity: only with USB debugging on, as
        // adb is, so no other app can set a book's extraction going.
        if (Settings.Global.getInt(contentResolver, Settings.Global.ADB_ENABLED, 0) != 1) {
            android.util.Log.w(LOG_TAG, "dumpPdf: USB debugging is off")
            return
        }
        // A book's folder, as LibraryStore.isBookId has them: never a path.
        if (!Regex("[A-Za-z0-9_-]{1,64}").matches(id)) {
            android.util.Log.w(LOG_TAG, "dumpPdf: not a book id")
            return
        }
        val dir = outputDir()
        val source = File(dir, "books/$id/source.pdf")
        if (!source.isFile) {
            android.util.Log.w(LOG_TAG, "dumpPdf: no PDF at ${source.absolutePath}")
            return
        }
        io.execute {
            val out = File(dir, "pdf-dump-$id.json")
            try {
                PdfText.dump(this, source.absolutePath, out)
                android.util.Log.i(LOG_TAG, "dumpPdf: wrote ${out.absolutePath}")
            } catch (e: Throwable) {
                android.util.Log.w(LOG_TAG, "dumpPdf: ${e.javaClass.simpleName}: ${e.message}")
            }
        }
    }

    // -------------------------------------------------------------- session

    private var askedNotify = false

    /**
     * The notification permission, asked as reading starts (ReadingCore puts
     * the card up). Once per launch: the session is updated on every
     * sentence, and a refusal must not bring the prompt back each time.
     */
    private fun askToNotify() {
        if (Build.VERSION.SDK_INT >= 33 && !askedNotify &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            askedNotify = true
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_NOTIFY)
        }
    }

    // --------------------------------------------------------------- import

    private fun pickDocuments(result: MethodChannel.Result, type: String = "*/*") {
        if (stillPicking(REQ_PICK)) {
            result.error("PICK_IN_PROGRESS", "A picker is already open", null)
            return
        }
        // "*/*" with no EXTRA_MIME_TYPES. DocumentsUI hides .epub/.pdf when we
        // whitelist types, because many managers label them zip, empty, or octet.
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            this.type = type
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startPick(REQ_PICK, intent, PendingPicks.Pick(result, this), "PICK")
    }

    /**
     * A photo of a page, taken with the phone's camera app, which writes it
     * to a file made for it in cache/camera (served by ShareProvider). The
     * camera app takes it: TomeVoice asks for no camera permission (an app
     * that declares CAMERA must hold it before it may even ask the camera
     * app). With [fresh], photos left from a book never made go first.
     * Answers the photo as a picked file, or null when the reader came back
     * without one. The answer waits in PendingPicks, as a picker's does, so
     * an activity Android made anew while the camera was open gives it.
     */
    private fun takePhoto(result: MethodChannel.Result, fresh: Boolean) {
        if (stillPicking(REQ_CAMERA)) {
            result.error("PICK_IN_PROGRESS", "The camera is already open", null)
            return
        }
        val dir = ShareProvider.cameraDir(cacheDir)
        if (fresh) dir.listFiles()?.forEach { it.delete() }
        // Named by when it was taken, so the pages sort in that order.
        val stamp = java.text.SimpleDateFormat("yyyyMMdd_HHmmss_SSS", java.util.Locale.US).format(java.util.Date())
        val file = File(dir, "Photo_$stamp.jpg")
        try {
            file.createNewFile()
        } catch (e: Exception) {
            result.error("CAMERA", e.message ?: "No room for the photo", null)
            return
        }
        val uri = ShareProvider.cameraUriFor("$packageName.share", file)
        val intent = Intent(android.provider.MediaStore.ACTION_IMAGE_CAPTURE).apply {
            putExtra(android.provider.MediaStore.EXTRA_OUTPUT, uri)
            // The camera app may write there, and only there.
            clipData = android.content.ClipData.newRawUri("", uri)
            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startPick(REQ_CAMERA, intent, PendingPicks.Pick(result, this, photo = file), "NO_CAMERA")
    }

    /** The camera app is back: the photo it wrote, or null (and its empty file gone). */
    private fun finishPhoto(resultCode: Int) {
        val pick = PendingPicks.take(REQ_CAMERA) ?: return
        val file = pick.photo
        // A camera app that keeps only a small picture of its own in the
        // answer has written nothing to the file: no photo, then.
        if (resultCode != Activity.RESULT_OK || file == null || !file.isFile || file.length() == 0L) {
            file?.delete()
            pick.reply.success(null)
            return
        }
        pick.reply.success(mapOf("path" to file.absolutePath, "name" to file.name, "mime" to "image/jpeg"))
    }

    /**
     * Whether a call asked from this activity still waits on one of
     * [requests]. One asked from an activity gone since, whose answer never
     * came (the app swiped from Recents with the dialog open while a book
     * read on), is answered as closed, so the dialog can open again.
     */
    private fun stillPicking(vararg requests: Int): Boolean {
        var busy = false
        for (request in requests) {
            val pick = PendingPicks.peek(request) ?: continue
            if (pick.askedFrom(this)) busy = true else PendingPicks.take(request)?.reply?.success(null)
        }
        return busy
    }

    /**
     * [intent] opened for its answer, with [pick] waiting on it (see
     * onActivityResult). A phone with nothing to open it answers at once,
     * as [code], and nothing is left waiting.
     */
    private fun startPick(request: Int, intent: Intent, pick: PendingPicks.Pick, code: String) {
        PendingPicks.put(request, pick)
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, request)
        } catch (e: Exception) {
            PendingPicks.take(request)?.reply?.error(code, e.message ?: "This phone has nothing to open that with", null)
        }
    }

    private fun keyguard() = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager

    /**
     * The phone's own lock: a fingerprint or face, or its PIN, pattern or
     * password. True once the owner has shown it is them; false when they
     * cancel, or the phone has no lock to ask for.
     */
    private fun confirmUser(title: String, subtitle: String?, result: MethodChannel.Result) {
        val keyguard = keyguard()
        if (!keyguard.isDeviceSecure) {
            result.success(false)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val builder = BiometricPrompt.Builder(this).setTitle(title)
            if (subtitle != null) builder.setSubtitle(subtitle)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                builder.setAllowedAuthenticators(
                    BiometricManager.Authenticators.BIOMETRIC_WEAK or BiometricManager.Authenticators.DEVICE_CREDENTIAL,
                )
            } else {
                @Suppress("DEPRECATION")
                builder.setDeviceCredentialAllowed(true)
            }
            val answered = AtomicBoolean(false)
            fun answer(ok: Boolean) {
                if (answered.compareAndSet(false, true)) result.success(ok)
            }
            builder.build().authenticate(
                CancellationSignal(),
                mainExecutor,
                object : BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(r: BiometricPrompt.AuthenticationResult?) = answer(true)

                    // Cancelled, or too many tries. (A finger not recognised
                    // is onAuthenticationFailed: the prompt stays up.)
                    override fun onAuthenticationError(code: Int, message: CharSequence?) = answer(false)
                },
            )
            return
        }
        @Suppress("DEPRECATION")
        val intent = keyguard.createConfirmDeviceCredentialIntent(title, subtitle)
        if (intent == null) {
            result.success(false)
            return
        }
        // A lock screen asked for before and not answered: no.
        PendingPicks.take(REQ_CONFIRM)?.reply?.success(false)
        startPick(REQ_CONFIRM, intent, PendingPicks.Pick(result, this), "CONFIRM")
    }

    /** Recents shows a blank card for TomeVoice (older phones: no screenshots either). */
    private fun hideRecents(on: Boolean) {
        if (Build.VERSION.SDK_INT >= 33) {
            setRecentsScreenshotEnabled(!on)
        } else if (on) {
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
        }
    }

    @Deprecated("startActivityForResult is what FlutterActivity still exposes")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (ReadingCore.exporter?.onActivityResult(requestCode, resultCode, data) == true) return
        // Each answer goes to the call waiting in PendingPicks, which may
        // have been asked from an activity Android has closed since.
        if (requestCode == REQ_ARTICLE_BROWSER) {
            val reply = PendingPicks.take(requestCode)?.reply ?: return
            if (resultCode != Activity.RESULT_OK || data == null) reply.success(null)
            else reply.success(mapOf("file" to data.getStringExtra("file"),
                "cleared" to data.getBooleanExtra("cleared", false)))
            return
        }
        if (requestCode == REQ_CONFIRM) {
            PendingPicks.take(REQ_CONFIRM)?.reply?.success(resultCode == Activity.RESULT_OK)
            return
        }
        if (requestCode == REQ_BACKUP) {
            finishBackup(resultCode, data?.data)
            return
        }
        if (requestCode == REQ_RESTORE) {
            finishRestore(resultCode, data?.data)
            return
        }
        if (requestCode == REQ_CAMERA) {
            finishPhoto(resultCode)
            return
        }
        if (requestCode == REQ_FOLDER) {
            val reply = PendingPicks.take(REQ_FOLDER)?.reply ?: return
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                reply.success(null)
                return
            }
            try {
                // Kept across restarts, until the reader takes it back.
                contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                )
                reply.success(mapOf("uri" to uri.toString(), "name" to (folderName(uri) ?: "Folder")))
            } catch (e: Exception) {
                reply.error("FOLDER", e.message ?: "Android would not let TomeVoice keep that folder", null)
            }
            return
        }
        if (requestCode == REQ_IMAGE) {
            val reply = PendingPicks.take(REQ_IMAGE)?.reply ?: return
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                reply.success(null)
                return
            }
            io.execute {
                try {
                    val file = copyIn(uri)
                    main.post { reply.success(file) }
                } catch (e: Exception) {
                    main.post { reply.error("PICK", e.message, null) }
                }
            }
            return
        }
        if (requestCode != REQ_PICK) return
        val reply = PendingPicks.take(REQ_PICK)?.reply ?: return
        if (resultCode != Activity.RESULT_OK || data == null) {
            reply.success(null)
            return
        }
        val uris = mutableListOf<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) uris.add(clip.getItemAt(i).uri)
        } else {
            data.data?.let { uris.add(it) }
        }
        if (uris.isEmpty()) {
            reply.success(null)
            return
        }
        // Copying a 25 MB PDF on the UI thread froze the app; do it on io.
        io.execute {
            val (copied, error) = copyAllIn(uris)
            main.post {
                if (copied.isEmpty() && error != null) {
                    reply.error("PICK", error, null)
                } else {
                    reply.success(copied)
                }
            }
        }
    }

    /**
     * "Open with TomeVoice" and "Share to TomeVoice": a book, or pictures
     * (one, or several from a gallery's Share) that Dart makes one book of
     * their pages. Copied in, then told to Dart together as openFiles, and
     * kept as pendingOpen for a share that started the app before Dart was
     * listening.
     */
    private fun handleViewIntent(intent: Intent?) {
        if (intent == null) return
        val uris: List<Uri> = when (intent.action) {
            Intent.ACTION_VIEW -> listOfNotNull(intent.data)
            Intent.ACTION_SEND -> {
                @Suppress("DEPRECATION")
                listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            }
            Intent.ACTION_SEND_MULTIPLE -> streams(intent)
            else -> emptyList()
        }
        if (uris.isEmpty()) {
            // No file: a link or words (Chrome's Share, chosen text).
            if (intent.action == Intent.ACTION_SEND) takeSharedText(intent)
            return
        }
        val theirs = uris.filter { it.scheme == "content" && it.authority?.startsWith(packageName) != true }
        if (theirs.isEmpty()) return
        // Do not re-import the same files when the activity is recreated.
        intent.action = Intent.ACTION_MAIN
        io.execute {
            val (files, error) = copyAllIn(theirs)
            main.post {
                if (files.isEmpty()) {
                    event(mapOf("type" to "openFailed", "message" to (error ?: "")))
                } else {
                    pendingOpen = files
                    event(mapOf("type" to "openFiles", "files" to files))
                    // Some of several could not be copied: said, not left
                    // out without a word (a book short of pages).
                    val failed = theirs.size - files.size
                    if (failed > 0) {
                        val what = if (failed == 1) "1 of the ${theirs.size} files" else "$failed of the ${theirs.size} files"
                        event(mapOf("type" to "openFailed", "message" to "$what (${error ?: "unreadable"})"))
                    }
                }
            }
        }
    }

    /** The files of a share of several (EXTRA_STREAM's list, else its clip), in the order given. */
    private fun streams(intent: Intent): List<Uri> {
        @Suppress("DEPRECATION")
        val listed = intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.filterIsInstance<Uri>()
        if (!listed.isNullOrEmpty()) return listed
        val clip = intent.clipData ?: return emptyList()
        return (0 until clip.itemCount).mapNotNull { clip.getItemAt(it).uri }
    }

    /**
     * Words shared to TomeVoice, EXTRA_TEXT with no file: Dart reads a link
     * as an article, anything else as a book. Kept as pendingShare as well,
     * as a file is kept as pendingOpen, for a share that started the app
     * before Dart was listening; the id lets Dart take one of the two.
     */
    private fun takeSharedText(intent: Intent) {
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
        if (text.isNullOrBlank()) return
        // Not read again when the activity is recreated.
        intent.action = Intent.ACTION_MAIN
        val share = mapOf(
            "id" to java.util.UUID.randomUUID().toString(),
            "text" to text,
            "subject" to (intent.getCharSequenceExtra(Intent.EXTRA_SUBJECT)?.toString() ?: ""),
        )
        pendingShare = share
        event(mapOf("type" to "sharedText") + share)
    }

    /**
     * [uris] copied in (on the io thread), with what went wrong last. A copy
     * that takes a while (an audiobook's files, gigabytes) is told to Dart
     * as copyProgress events, bytes done of all of them, and once more with
     * "finished" when it ends; one that would not fit is refused before it
     * starts, and one that runs out of room stops there, said plainly.
     */
    private fun copyAllIn(uris: List<Uri>): Pair<List<Map<String, String>>, String?> {
        val copied = mutableListOf<Map<String, String>>()
        val incoming = File(outputDir(), "incoming").apply { mkdirs() }
        val total = uris.sumOf { querySize(it) }
        DiskSpace.short(incoming, total)?.let { return copied to it }
        val name = queryDisplayName(uris.first()) ?: "Files"
        val shown = if (uris.size > 1) "$name and ${uris.size - 1} more" else name
        val started = System.currentTimeMillis()
        var told = 0L
        var done = 0L
        var error: String? = null
        for (uri in uris) {
            try {
                copied.add(copyIn(uri) { n ->
                    done += n
                    val now = System.currentTimeMillis()
                    // Only a copy that takes a while is shown: a book's file is in at once.
                    if (now - started > 500 && now - told > 250) {
                        told = now
                        event(mapOf("type" to "copyProgress", "name" to shown, "done" to done, "total" to maxOf(total, done)))
                    }
                })
            } catch (e: Exception) {
                error = e.message ?: ""
                if (e.message == DiskSpace.FULL) break
            }
        }
        if (told > 0) event(mapOf("type" to "copyProgress", "finished" to true))
        return copied to error
    }

    /** The size of the file at [uri], or 0 when it is not told. */
    private fun querySize(uri: Uri): Long {
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { c ->
                if (c.moveToFirst() && !c.isNull(0)) return c.getLong(0)
            }
        } catch (_: Exception) {
        }
        return 0
    }

    private fun copyIn(uri: Uri, copied: ((Int) -> Unit)? = null): Map<String, String> {
        val name = (queryDisplayName(uri) ?: "document")
            .replace(Regex("[\\\\/:*?\"<>|]"), "_")
        // Each file in a folder of its own, its name kept (the format and title
        // come from it): two picked at once with one name wrote over each other.
        val destDir = File(File(outputDir(), "incoming"), java.util.UUID.randomUUID().toString())
        destDir.mkdirs()
        val dest = File(destDir, name)
        try {
            contentResolver.openInputStream(uri).use { input ->
                requireNotNull(input) { "Could not open $uri" }
                dest.outputStream().use { output ->
                    val buf = ByteArray(1 shl 16)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        output.write(buf, 0, n)
                        copied?.invoke(n)
                    }
                }
            }
        } catch (e: Exception) {
            // Nothing half copied is left behind.
            destDir.deleteRecursively()
            if (DiskSpace.isFull(e)) throw java.io.IOException(DiskSpace.FULL, e)
            throw e
        }
        return mapOf(
            "path" to dest.absolutePath,
            "name" to name,
            "mime" to (contentResolver.getType(uri) ?: "")
        )
    }

    private fun queryDisplayName(uri: Uri): String? {
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) return cursor.getString(0)
                }
        } catch (_: Exception) {
        }
        return uri.lastPathSegment?.substringAfterLast('/')
    }

    private fun extractPdf(path: String?, result: MethodChannel.Result) {
        if (path.isNullOrBlank()) {
            result.error("NO_FILE", "No PDF path", null)
            return
        }
        io.execute {
            // Reading every page is long work on one core: at background
            // priority it gives way to drawing the app, whose frames fell
            // while a big PDF was read at the same priority as the screen.
            val priority = android.os.Process.getThreadPriority(android.os.Process.myTid())
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND)
            try {
                var lastReport = 0L
                val out = PdfText.extract(this, path) { done, total ->
                    val now = System.currentTimeMillis()
                    if (now - lastReport > 250 || done == total) {
                        lastReport = now
                        event(mapOf("type" to "importProgress", "done" to done, "total" to total))
                    }
                }
                main.post { result.success(out) }
            } catch (e: Throwable) {
                main.post { result.error("PDF", e.message ?: "Could not read this PDF", null) }
            } finally {
                android.os.Process.setThreadPriority(priority)
            }
        }
    }

    /**
     * The pictures at [paths] bound into one PDF named [name], titled
     * [title], under incoming/ (ImagesPdf), then imported by Dart as a scan.
     */
    private fun bindPictures(paths: List<String>, name: String, title: String?, result: MethodChannel.Result) {
        if (paths.isEmpty()) {
            result.error("NO_FILE", "No pictures", null)
            return
        }
        io.execute {
            val priority = android.os.Process.getThreadPriority(android.os.Process.myTid())
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND)
            try {
                val safe = name.replace(Regex("[\\\\/:*?\"<>|]"), "_")
                val dir = File(File(outputDir(), "incoming"), java.util.UUID.randomUUID().toString())
                var lastReport = 0L
                val out = ImagesPdf.bind(this, paths, title, File(dir, safe)) { done, total ->
                    val now = System.currentTimeMillis()
                    if (now - lastReport > 250 || done == total) {
                        lastReport = now
                        event(mapOf("type" to "importProgress", "done" to done, "total" to total))
                    }
                }
                main.post { result.success(out) }
            } catch (e: Throwable) {
                main.post { result.error("PICTURES", e.message ?: "Could not make a book of those pictures", null) }
            } finally {
                android.os.Process.setThreadPriority(priority)
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        if (dictation?.onPermission(requestCode, grantResults) == true) return
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    // The icon the theme wants goes on as the reader leaves (LauncherIcon.kt):
    // Home or Recents, not a picker or a share sheet of the app's own.
    // Android calls onUserLeaveHint for those too (any activity the app
    // starts itself, unless flagged NO_USER_ACTION), and switching the alias
    // then closed the task the picker was in: the reader landed on the home
    // screen and the pick was lost, after any theme change. So an activity
    // of the app's own starting is marked, and its leave hint passes.
    private var startingOwn = false

    override fun startActivityForResult(intent: Intent, requestCode: Int, options: Bundle?) {
        startingOwn = true
        try {
            super.startActivityForResult(intent, requestCode, options)
        } catch (t: Throwable) {
            // Nothing started, so no pause and no onResume to clear it.
            startingOwn = false
            throw t
        }
    }

    override fun startIntentSenderForResult(
        intent: android.content.IntentSender,
        requestCode: Int,
        fillInIntent: Intent?,
        flagsMask: Int,
        flagsValues: Int,
        extraFlags: Int,
        options: Bundle?,
    ) {
        startingOwn = true
        try {
            super.startIntentSenderForResult(intent, requestCode, fillInIntent, flagsMask, flagsValues, extraFlags, options)
        } catch (t: Throwable) {
            startingOwn = false
            throw t
        }
    }

    override fun onResume() {
        super.onResume()
        startingOwn = false
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (startingOwn) {
            startingOwn = false
            return
        }
        // A permission dialog is started by Android's own (final)
        // requestPermissions, which can't be marked above: it, or anything
        // else of another app's opened inside this task, is on top of the
        // task now, and switching would close it with the task.
        if (somethingElseOnTop()) return
        LauncherIcon.apply(applicationContext)
    }

    /** Another app's screen (a picker, a permission dialog) is on top of this task. */
    private fun somethingElseOnTop(): Boolean = try {
        val am = getSystemService(android.app.ActivityManager::class.java)
        val top = am?.appTasks
            ?.firstOrNull {
                @Suppress("DEPRECATION")
                val id = if (android.os.Build.VERSION.SDK_INT >= 29) it.taskInfo.taskId else it.taskInfo.id
                id == taskId
            }
            ?.taskInfo?.topActivity
        top != null && top.packageName != packageName
    } catch (_: Exception) {
        false
    }

    override fun onDestroy() {
        if (isFinishing) LauncherIcon.apply(applicationContext)
        stopSample()
        dictation?.close()
        dictation = null
        playUpdates?.close()
        playUpdates = null
        ads?.close()
        ads = null
        billing?.close()
        billing = null
        // The reading, the voice, the player and a save as audio are the
        // engine's and carry on (ReadingCore): leaving the app, by a swipe
        // from Recents too, does not stop a book being read or saved, nor
        // chapters downloading or a memory being built (KeepAlive). A scan
        // being read goes on too, telling the engine (configureFlutterEngine).
        io.shutdown()
        pages.execute { PdfPages.close() }
        pages.shutdown()
        super.onDestroy()
    }
}
