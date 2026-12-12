package app.tomevoice.tomevoice_spike

import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/**
 * The whole library as one zip, and back.
 *
 * Streamed both ways: a library can be gigabytes of books and downloaded
 * chapters, so nothing is held in memory and progress is reported as it goes.
 * The Dart side decides what to do with a restored copy (replace or add); this
 * only writes the zip and unpacks one into a staging folder.
 */
object LibraryBackup {

    const val MANIFEST = "manifest.json"

    /** Far beyond any real library; a zip that unpacks to more is refused. */
    private const val MAX_BYTES = 16L shl 30
    private const val MAX_FILES = 500_000

    /**
     * What is this phone's own, at the library's top (a file, or a folder):
     * never backed up, and left where it is by a restore. The same list as
     * keptOnPhone in backup.dart (backup_test.dart checks they match).
     * - Natural voices are a download away (64 to 110 MB each). Carried,
     *   every voice made every backup that much bigger (docs/11: never).
     * - So is the OCR language data (Ocr.kt), and a scan still being read
     *   is this phone's: its text is backed up with its book once made.
     * - The update check's state names the APK to install: never carried.
     * - The error log (ErrorLog.kt), the voice log and the tap log, and
     *   whether each is on. They are kept in the app's private storage,
     *   which is the library's folder too only on a phone with no storage
     *   outside the app.
     * - The voices made on the reader's own keys (ElevenLabs, cloud voices),
     *   up to 400 MB each: a cache, kept in the app's private storage too.
     * - The reader's StarDict dictionaries (dictionaries/), up to hundreds
     *   of MB, their own files to add again; the list of them
     *   (dictionaries.json) is backed up.
     * - The Ads lab's switches (ads-lab.json, lib/ads/ads.dart): the Play
     *   test app's own.
     * - What Play said of Premium (premium.json, lib/premium_store.dart):
     *   asked again on another phone, never carried to it.
     */
    private val KEPT_ON_PHONE = setOf(
        "voices",
        "ocr",
        "app_update.json",
        ErrorLog.FILE,
        PastExits.SEEN,
        "voice-log.jsonl",
        "voice-log.on",
        "tap-log.jsonl",
        "tap-log.on",
        "elevenlabs",
        "cloud_voices",
        "dictionaries",
        "ads-lab.json",
        "premium.json",
    )

    /**
     * What is this phone's own in a book's folder (books/<id>/...): never
     * backed up, and kept with its book through a restore. The same list as
     * keptInBooks in backup.dart (backup_test.dart checks they match).
     * - An audiobook's audio files (audiobook.dart), which can be gigabytes:
     *   a backup, an automatic one above all, stays small. Its
     *   audiobook.json, cover, place, name and shelf are backed up; on a
     *   phone without the files it says so until they are added again.
     * - Those being brought in, not yet in its tracks.
     */
    private val KEPT_IN_BOOKS = setOf(
        "tracks",
        "tracks-new",
    )

    /**
     * What is never backed up: imports in flight, caches, site cookies; and
     * what this backup leaves out, [leaveOut] (each a file, or a folder ending
     * in "/", from the library's top: a secret shelf's books, see AutoBackup).
     */
    private fun skip(rel: String, includeChapters: Boolean, leaveOut: Collection<String> = emptyList()): Boolean {
        val top = rel.substringBefore('/')
        if (top.startsWith(".")) return true // .restore, .before-restore
        if (top == "incoming") return true
        if (rel.endsWith(".tmp")) return true
        if (rel == "sources/cookies.json") return true
        // A cached copy of a source list; fetched again when needed.
        if (rel.startsWith("sources/index-")) return true
        // A series read as one: made again each time it is opened.
        if (top == "memory_series") return true
        // Voices, OCR data, the update check and the logs: see KEPT_ON_PHONE.
        if (top in KEPT_ON_PHONE) return true
        if (!includeChapters && rel.startsWith("books/") && rel.split('/').getOrNull(2) == "ch") return true
        // An audiobook's audio files: see KEPT_IN_BOOKS.
        if (rel.startsWith("books/") && rel.split('/').let { it.size > 3 && it[2] in KEPT_IN_BOOKS }) return true
        if (leaveOut.any { if (it.endsWith("/")) rel.startsWith(it) else rel == it }) return true
        return false
    }

    private fun files(
        root: File,
        includeChapters: Boolean,
        sources: File?,
        leaveOut: Collection<String> = emptyList(),
    ): List<Pair<File, String>> {
        val out = mutableListOf<Pair<File, String>>()
        val base = root.absolutePath.trimEnd('/') + "/"
        root.walkTopDown().forEach { f ->
            if (!f.isFile) return@forEach
            val rel = f.absolutePath.removePrefix(base)
            if (!skip(rel, includeChapters, leaveOut)) out.add(f to rel)
        }
        // Web novels' sources moved to internal storage (SourceStore.open), out
        // of the library's folder: their lists, what is installed and each
        // source's own settings still travel, as sources/ (a restore adopts
        // them and installs the sources again from their lists). Never the
        // plugins' code, the site cookies or a cached list.
        val taken = out.map { it.second }.toSet()
        sources?.listFiles()?.forEach { f ->
            val name = f.name
            val carried = name == "repos.json" || name == "installed.json" ||
                (name.startsWith("storage-") && name.endsWith(".json"))
            val rel = "sources/$name"
            if (f.isFile && carried && rel !in taken) out.add(f to rel)
        }
        return out
    }

    /** Bytes a backup of [root] (and [sources]) would hold before compression. */
    fun size(root: File, includeChapters: Boolean, sources: File? = null): Long =
        files(root, includeChapters, sources).sumOf { it.first.length() }

    /**
     * Zip [root] into [out], [manifest] first, with what of [sources] (the
     * web novels' sources, in internal storage) is carried. [leaveOut] is
     * left out too, and each file in [swapped] goes in with the text given
     * in place of its own. [progress] gets bytes done and the total. Returns
     * the number of files written.
     */
    fun write(
        root: File,
        out: OutputStream,
        manifest: String,
        includeChapters: Boolean,
        sources: File? = null,
        leaveOut: Collection<String> = emptyList(),
        swapped: Map<String, String> = emptyMap(),
        progress: (Long, Long) -> Unit,
    ): Int {
        val list = files(root, includeChapters, sources, leaveOut + swapped.keys)
        val total = list.sumOf { it.first.length() }
        var done = 0L
        var lastReport = 0L
        ZipOutputStream(out.buffered(1 shl 16)).use { zip ->
            zip.putNextEntry(ZipEntry(MANIFEST))
            zip.write(manifest.toByteArray(Charsets.UTF_8))
            zip.closeEntry()
            for ((rel, text) in swapped) {
                zip.putNextEntry(ZipEntry(rel))
                zip.write(text.toByteArray(Charsets.UTF_8))
                zip.closeEntry()
            }
            val buf = ByteArray(1 shl 16)
            for ((file, rel) in list) {
                zip.putNextEntry(ZipEntry(rel).apply { time = file.lastModified() })
                file.inputStream().use { input ->
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        zip.write(buf, 0, n)
                        done += n
                        if (done - lastReport > (1 shl 20)) {
                            lastReport = done
                            progress(done, total)
                        }
                    }
                }
                zip.closeEntry()
            }
        }
        progress(total, total)
        return list.size + swapped.size
    }

    /**
     * Unpack a backup from [input] into [staging] (emptied first). Returns the
     * manifest's text, or throws if the zip is not a TomeVoice backup.
     */
    fun read(input: InputStream, staging: File, progress: (Long) -> Unit): String {
        staging.deleteRecursively()
        staging.mkdirs()
        val base = staging.canonicalPath + File.separator
        var manifest: String? = null
        var done = 0L
        var lastReport = 0L
        var files = 0
        ZipInputStream(input.buffered(1 shl 16)).use { zip ->
            val buf = ByteArray(1 shl 16)
            while (true) {
                val entry = zip.nextEntry ?: break
                if (entry.isDirectory) continue
                // A crafted zip must not fill the phone.
                if (++files > MAX_FILES) throw IllegalStateException("That backup has too many files")
                if (entry.name == MANIFEST) {
                    manifest = zip.readBytes().toString(Charsets.UTF_8)
                    continue
                }
                // A backup never holds a dot-file or dot-folder at its top:
                // those are a restore's own (.restore, .before-restore, its
                // journal) and the passwords'. One brought in could make a
                // replace delete the library it was moving aside.
                val top = entry.name.substringBefore('/')
                if (top.startsWith(".")) throw IllegalStateException("That backup has files TomeVoice never puts in one")
                // Older backups carried the natural voices: left out, so a
                // restore keeps the phone's own (and no megabytes are spent).
                // No backup carries OCR data, and one that did is not trusted.
                // Nor another phone's error log, nor anything else a backup
                // leaves out (skip).
                if (skip(entry.name, true)) continue
                val dest = File(staging, entry.name)
                // A name like "../../x" must not write outside the staging folder.
                if (!dest.canonicalPath.startsWith(base)) {
                    throw IllegalStateException("That backup has a file outside its folder")
                }
                dest.parentFile?.mkdirs()
                FileOutputStream(dest).use { o ->
                    while (true) {
                        val n = zip.read(buf)
                        if (n < 0) break
                        o.write(buf, 0, n)
                        done += n
                        if (done > MAX_BYTES) throw IllegalStateException("That backup is too large to restore")
                        if (done - lastReport > (1 shl 20)) {
                            lastReport = done
                            progress(done)
                        }
                    }
                }
                if (entry.time > 0) dest.setLastModified(entry.time)
            }
        }
        return manifest ?: run {
            staging.deleteRecursively()
            throw IllegalStateException("That file is not a TomeVoice backup")
        }
    }
}
