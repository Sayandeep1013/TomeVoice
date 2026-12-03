package app.tomevoice.tomevoice_spike

import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.DocumentsContract
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Audiobooks the reader already has (MP3, M4B, M4A, OPUS, OGG, AAC),
 * played with the platform's own MediaPlayer: no player library is added
 * to the app. One track is open at a time; Dart (audiobook_player.dart)
 * moves from track to track, keeps the place, and puts the reading's card
 * up through the same session as a book read aloud (ReadAloudService), so
 * the lock screen, the notification and a headset's buttons reach it as
 * they reach any reading. Audio focus is asked for from Dart too
 * (requestFocus, ReadingCore), as for a voice.
 *
 * The speed changes with the pitch kept: PlaybackParams' time-stretching
 * (Sonic). Set while paused, Android would start playing, so a speed
 * chosen then waits for Play.
 *
 * Its calls arrive on the reading channel with or without an activity
 * (ReadingCore.handle); its events go back as platform events of type
 * "audiobook": "ended" at a track's end, "error" when it cannot go on.
 *
 * It also reads what Dart's own tag reader cannot: each file's length (and
 * its tags, when it has none Dart knows), its embedded picture, and the
 * audio files of a folder the reader picked, copied in.
 */
object AudiobookPlayer {

    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()

    private var player: MediaPlayer? = null
    private var prepared = false

    /** Bumped by every load and release: a late callback of an older player is ignored. */
    private var generation = 0
    private var speed = 1f
    private var volume = 1f

    /**
     * The load not answered yet. Answered once, whatever happens: prepared,
     * failed, or let go by another load or a release ("AUDIOBOOK_GONE"). A
     * load let go without an answer left Dart waiting for ever, its book
     * stuck loading.
     */
    private var pending: MethodChannel.Result? = null

    /** Answer the load [gen] is, if it is still the one waiting. */
    private fun answer(gen: Int, block: (MethodChannel.Result) -> Unit) {
        if (gen != generation) return
        val r = pending ?: return
        pending = null
        block(r)
    }

    /** The audio files a folder may hold, and the pictures that may be their cover. */
    private val AUDIO = setOf("mp3", "m4b", "m4a", "opus", "ogg", "oga", "aac")
    private val PICTURES = setOf("jpg", "jpeg", "png", "webp")

    /** Reading's channel: true when [call] was one of these (and is answered). */
    fun handle(ctx: Context, call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "audiobookLoad" -> load(
                ctx,
                call.argument<String>("path"),
                (call.argument<Number>("positionMs"))?.toInt() ?: 0,
                result,
            )
            "audiobookPlay" -> result.success(play())
            "audiobookPause" -> {
                pause()
                result.success(null)
            }
            "audiobookSeek" -> {
                seek((call.argument<Number>("positionMs"))?.toInt() ?: 0)
                result.success(null)
            }
            "audiobookSpeed" -> {
                setSpeed((call.argument<Number>("speed"))?.toFloat() ?: 1f)
                result.success(null)
            }
            "audiobookVolume" -> {
                volume = ((call.argument<Number>("volume"))?.toFloat() ?: 1f).coerceIn(0f, 1f)
                try {
                    player?.setVolume(volume, volume)
                } catch (_: Exception) {
                }
                result.success(null)
            }
            "audiobookPosition" -> result.success(position())
            "audiobookRelease" -> {
                release()
                result.success(null)
            }
            "audiobookProbe" -> probe(call.argument<List<String>>("paths") ?: emptyList(), result)
            "audiobookPicture" -> picture(call.argument<String>("path"), result)
            "audiobookHeldFolders" -> result.success(
                try {
                    ctx.contentResolver.persistedUriPermissions.map { it.uri.toString() }
                } catch (e: Exception) {
                    emptyList<String>()
                }
            )
            "audiobookFolderFiles" -> folderFiles(
                ctx,
                call.argument<String>("tree").orEmpty(),
                call.argument<Boolean>("release") == true,
                result,
            )
            else -> return false
        }
        return true
    }

    // ------------------------------------------------------------- playing

    /** Open [path] at [at] ms, paused; answers its length in ms. */
    private fun load(ctx: Context, path: String?, at: Int, result: MethodChannel.Result) {
        release()
        if (path == null || !File(path).isFile) {
            result.error("AUDIOBOOK", "That file is no longer on the phone", null)
            return
        }
        val gen = ++generation
        val mp = MediaPlayer()
        player = mp
        pending = result
        try {
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            // The CPU kept awake while it plays with the screen off, as the
            // reading service also does while its card says playing.
            mp.setWakeMode(ctx.applicationContext, PowerManager.PARTIAL_WAKE_LOCK)
            mp.setDataSource(path)
            mp.setOnPreparedListener { p ->
                if (gen != generation) return@setOnPreparedListener
                prepared = true
                try {
                    p.setVolume(volume, volume)
                    if (at > 0) p.seekTo(at.toLong(), MediaPlayer.SEEK_CLOSEST)
                } catch (_: Exception) {
                }
                answer(gen) { it.success(mapOf("durationMs" to p.duration.coerceAtLeast(0))) }
            }
            mp.setOnCompletionListener {
                if (gen == generation) ReadingCore.event(mapOf("type" to "audiobook", "event" to "ended"))
            }
            mp.setOnErrorListener { _, what, extra ->
                if (gen == generation) {
                    prepared = false
                    if (pending == null) {
                        ReadingCore.event(
                            mapOf("type" to "audiobook", "event" to "error", "message" to "The audio stopped ($what, $extra)")
                        )
                    }
                    answer(gen) { it.error("AUDIOBOOK", "This file could not be played ($what, $extra)", null) }
                }
                true
            }
            mp.prepareAsync()
        } catch (e: Exception) {
            // Answered here, not as let go.
            pending = null
            release()
            result.error("AUDIOBOOK", e.message ?: "This file could not be played", null)
        }
    }

    private fun play(): Boolean {
        val mp = player ?: return false
        if (!prepared) return false
        return try {
            // Setting the speed starts it playing; start() too, for a phone
            // that does not.
            mp.playbackParams = mp.playbackParams.setSpeed(speed).setPitch(1f)
            if (!mp.isPlaying) mp.start()
            true
        } catch (e: Exception) {
            try {
                mp.start()
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun pause() {
        try {
            player?.let { if (prepared && it.isPlaying) it.pause() }
        } catch (_: Exception) {
        }
    }

    private fun seek(ms: Int) {
        try {
            player?.let { if (prepared) it.seekTo(ms.coerceAtLeast(0).toLong(), MediaPlayer.SEEK_CLOSEST) }
        } catch (_: Exception) {
        }
    }

    private fun setSpeed(s: Float) {
        speed = s.coerceIn(0.5f, 3f)
        try {
            player?.let { if (prepared && it.isPlaying) it.playbackParams = it.playbackParams.setSpeed(speed).setPitch(1f) }
        } catch (_: Exception) {
            // The phone could not play at that speed: it plays on as it was.
        }
    }

    private fun position(): Map<String, Any> {
        val mp = player
        if (mp == null || !prepared) return mapOf("positionMs" to 0, "durationMs" to 0, "playing" to false, "ready" to false)
        return try {
            mapOf(
                "positionMs" to mp.currentPosition.coerceAtLeast(0),
                "durationMs" to mp.duration.coerceAtLeast(0),
                "playing" to mp.isPlaying,
                "ready" to true,
            )
        } catch (e: Exception) {
            mapOf("positionMs" to 0, "durationMs" to 0, "playing" to false, "ready" to false)
        }
    }

    /** The track let go: the book stopped, another opened, or the engine gone. */
    fun release() {
        generation++
        prepared = false
        pending?.let {
            pending = null
            it.error("AUDIOBOOK_GONE", "The file was let go before it was ready", null)
        }
        val mp = player ?: return
        player = null
        try {
            mp.release()
        } catch (_: Exception) {
        }
    }

    // ------------------------------------------------------------- reading

    /**
     * Each file's length, and the tags Android reads (for a file whose own
     * Dart could not), off the main thread.
     */
    private fun probe(paths: List<String>, result: MethodChannel.Result) {
        io.execute {
            val out = paths.map { path ->
                val r = MediaMetadataRetriever()
                try {
                    r.setDataSource(path)
                    fun key(k: Int): String? = r.extractMetadata(k)?.trim()?.ifEmpty { null }
                    mapOf(
                        "durationMs" to (key(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L),
                        "title" to key(MediaMetadataRetriever.METADATA_KEY_TITLE),
                        "artist" to key(MediaMetadataRetriever.METADATA_KEY_ARTIST),
                        "albumArtist" to key(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST),
                        "album" to key(MediaMetadataRetriever.METADATA_KEY_ALBUM),
                        "track" to key(MediaMetadataRetriever.METADATA_KEY_CD_TRACK_NUMBER),
                        "disc" to key(MediaMetadataRetriever.METADATA_KEY_DISC_NUMBER),
                    )
                } catch (e: Exception) {
                    emptyMap<String, Any?>()
                } finally {
                    try {
                        r.release()
                    } catch (_: Exception) {
                    }
                }
            }
            main.post { result.success(out) }
        }
    }

    /** The picture in the file at [path], as Android finds it; null for none. */
    private fun picture(path: String?, result: MethodChannel.Result) {
        io.execute {
            val r = MediaMetadataRetriever()
            val bytes = try {
                r.setDataSource(path)
                r.embeddedPicture
            } catch (e: Exception) {
                null
            } finally {
                try {
                    r.release()
                } catch (_: Exception) {
                }
            }
            main.post { result.success(bytes) }
        }
    }

    /**
     * The audio files (and pictures) in the folder [tree] the reader just
     * picked, and in its folders two deep (an audiobook's "CD 1", "CD 2"),
     * each copied under incoming/ as a picked file is. Answered as picked
     * files, each named by where it is in the folder ("CD 1/01.mp3"), so
     * the tracks can be put in order. [release]: the folder was not kept
     * by TomeVoice before (a backup folder): Android's leave to read it,
     * taken by the picker, is let go once it is copied.
     *
     * Copied on the io thread, its bytes counted as importProgress events
     * (one M4B is one file, and can be a gigabyte). When the phone has no
     * room for them it says so before copying anything, and if it runs out
     * part way the copies made so far go and it says so: "SPACE".
     */
    private fun folderFiles(ctx: Context, tree: String, release: Boolean, result: MethodChannel.Result) {
        io.execute {
            val made = mutableListOf<File>()
            try {
                val uri = Uri.parse(tree)
                val found = mutableListOf<Found>()
                walk(ctx, uri, DocumentsContract.getTreeDocumentId(uri), "", 0, found)
                val root = File(ctx.getExternalFilesDir(null) ?: ctx.filesDir, "incoming")
                root.mkdirs()
                val total = found.sumOf { it.size }
                DiskSpace.short(root, total)?.let { said ->
                    main.post { result.error("SPACE", said, null) }
                    return@execute
                }
                var done = 0L
                var told = 0L
                val out = found.map { f ->
                    val name = f.rel.substringAfterLast('/').replace(Regex("[\\\\:*?\"<>|]"), "_")
                    val dir = File(root, java.util.UUID.randomUUID().toString()).apply { mkdirs() }
                    made.add(dir)
                    val dest = File(dir, name)
                    ctx.contentResolver.openInputStream(DocumentsContract.buildDocumentUriUsingTree(uri, f.doc)).use { input ->
                        requireNotNull(input) { "Could not open ${f.rel}" }
                        dest.outputStream().use { output ->
                            val buf = ByteArray(1 shl 16)
                            while (true) {
                                val n = input.read(buf)
                                if (n < 0) break
                                output.write(buf, 0, n)
                                done += n
                                val now = System.currentTimeMillis()
                                if (now - told > 250) {
                                    told = now
                                    ReadingCore.event(mapOf("type" to "importProgress", "done" to done, "total" to maxOf(total, done)))
                                }
                            }
                        }
                    }
                    mapOf("path" to dest.absolutePath, "name" to f.rel, "mime" to "")
                }
                ReadingCore.event(mapOf("type" to "importProgress", "done" to done, "total" to maxOf(total, done)))
                if (release) {
                    try {
                        ctx.contentResolver.releasePersistableUriPermission(
                            uri,
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                        )
                    } catch (_: Exception) {
                    }
                }
                main.post { result.success(out) }
            } catch (e: SecurityException) {
                made.forEach { it.deleteRecursively() }
                main.post { result.error("FOLDER", "TomeVoice may not read that folder. Choose it again.", null) }
            } catch (e: Exception) {
                made.forEach { it.deleteRecursively() }
                if (DiskSpace.isFull(e)) {
                    main.post { result.error("SPACE", DiskSpace.FULL, null) }
                } else {
                    main.post { result.error("FOLDER", e.message ?: "That folder could not be read", null) }
                }
            }
        }
    }

    /** A file found in a picked folder: its document, where it is in the folder, its size (0 unknown). */
    private class Found(val doc: String, val rel: String, val size: Long)

    private fun walk(ctx: Context, tree: Uri, doc: String, prefix: String, depth: Int, out: MutableList<Found>) {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, doc)
        val columns = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
        )
        val folders = mutableListOf<Pair<String, String>>()
        ctx.contentResolver.query(children, columns, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val id = c.getString(0) ?: continue
                val name = c.getString(1) ?: continue
                val mime = c.getString(2).orEmpty()
                if (name.startsWith(".")) continue
                if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                    folders.add(id to name)
                    continue
                }
                val ext = name.substringAfterLast('.', "").lowercase()
                val size = if (c.isNull(3)) 0L else c.getLong(3)
                if (ext in AUDIO || ext in PICTURES) out.add(Found(id, prefix + name, size))
            }
        }
        if (depth >= 2) return
        for ((id, name) in folders) walk(ctx, tree, id, "$prefix$name/", depth + 1, out)
    }
}

/**
 * The phone's storage running out, as an import meets it: told before a
 * copy that would not fit, and when one runs out part way (ENOSPC). Used
 * by the copies of picked and shared files (MainActivity.copyIn) and of an
 * audiobook's folder (AudiobookPlayer).
 */
object DiskSpace {
    const val FULL = "The phone is out of storage space. Free some up, then try again."

    /** Room kept free past a copy: the phone itself needs some (as NovelDokushaImport keeps). */
    private const val SPARE = 200L shl 20

    /** Whether [e] (or what caused it) is the storage running out. */
    fun isFull(e: Throwable): Boolean {
        var t: Throwable? = e
        while (t != null) {
            val m = t.message.orEmpty()
            if (m.contains("ENOSPC") || m.contains("No space left", ignoreCase = true)) return true
            t = t.cause
        }
        return false
    }

    /** What to say when [bytes] would not fit in [dir], or null when they would (or are not known). */
    fun short(dir: File, bytes: Long): String? {
        if (bytes <= 0) return null
        val free = dir.usableSpace
        if (bytes + SPARE <= free) return null
        return "That needs ${mb(bytes)} and the phone has ${mb(free)} free, some of which it needs for itself. " +
            "Free some space, then try again."
    }

    private fun mb(bytes: Long): String =
        if (bytes >= 1L shl 30) String.format(java.util.Locale.US, "%.1f GB", bytes / (1L shl 30).toDouble())
        else "${(bytes + (1L shl 20) - 1) shr 20} MB"
}
