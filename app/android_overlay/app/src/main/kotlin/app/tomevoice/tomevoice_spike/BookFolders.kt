package app.tomevoice.tomevoice_spike

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * Folders the reader picked for books to appear from by themselves (Dart:
 * book_folders.dart). Android's folder picker (pickFolder) gives TomeVoice
 * a lasting leave to read the folder; no storage permission is asked for,
 * so the GitHub and Play builds are the same.
 *
 * A folder is looked through with one query per folder in it, asking only
 * for each child's id, name, type, size and when it changed: nothing is
 * opened, nothing stat'ed one by one, so a Download folder of thousands of
 * files is quick. Hidden folders, KOReader's ".sdr" ones and "Android" are
 * passed over, as are the folders in [skipTrees] (where TomeVoice writes its
 * own EPUBs and backups). Which kinds of file count is Dart's to say.
 *
 * Its calls come on reading's channel (ReadingCore.handle), and each is
 * done on a thread of its own here, never on the main one.
 */
object BookFolders {

    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()

    /** How many folders down a scan goes ("Books/Fantasy/Author/Series"). */
    private const val DEPTH = 4

    /** The most entries one scan looks at; past it, the scan says it stopped short. */
    private const val MOST = 6000

    /** Reading's channel: true when [call] was one of these (and is answered). */
    fun handle(ctx: Context, call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "bookFolderScan" -> scan(
                ctx,
                call.argument<String>("tree").orEmpty(),
                (call.argument<List<String>>("extensions") ?: emptyList()).map { it.lowercase() }.toSet(),
                call.argument<List<String>>("skipTrees") ?: emptyList(),
                result,
            )
            "bookFolderCopy" -> copy(
                ctx,
                call.argument<String>("tree").orEmpty(),
                call.argument<List<Map<String, Any?>>>("docs") ?: emptyList(),
                result,
            )
            "bookFolderReadable" -> {
                val tree = call.argument<String>("tree").orEmpty()
                result.success(
                    try {
                        ctx.contentResolver.persistedUriPermissions.any { it.uri.toString() == tree && it.isReadPermission }
                    } catch (_: Exception) {
                        false
                    }
                )
            }
            "bookFolderRelease" -> {
                val uri = Uri.parse(call.argument<String>("tree").orEmpty())
                try {
                    ctx.contentResolver.releasePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                    )
                } catch (_: Exception) {
                    try {
                        ctx.contentResolver.releasePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    } catch (_: Exception) {
                    }
                }
                result.success(null)
            }
            else -> return false
        }
        return true
    }

    /**
     * The files in folder [tree] (and its folders, [DEPTH] down) whose names
     * end in one of [extensions]: each one's document id, where it is in
     * the folder ("Fantasy/Book.epub"), name, type, size (-1 when not told)
     * and when it changed (ms, 0 when not told). "capped" when the folder
     * was bigger than one scan looks at.
     */
    private fun scan(ctx: Context, tree: String, extensions: Set<String>, skipTrees: List<String>, result: MethodChannel.Result) {
        io.execute {
            try {
                val uri = Uri.parse(tree)
                val skip = skipTrees.mapNotNull {
                    try {
                        DocumentsContract.getTreeDocumentId(Uri.parse(it))
                    } catch (_: Exception) {
                        null
                    }
                }.toSet()
                val root = DocumentsContract.getTreeDocumentId(uri)
                val files = mutableListOf<Map<String, Any?>>()
                val columns = arrayOf(
                    DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                    DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                    DocumentsContract.Document.COLUMN_MIME_TYPE,
                    DocumentsContract.Document.COLUMN_SIZE,
                    DocumentsContract.Document.COLUMN_LAST_MODIFIED,
                )
                // Folders still to look in: (document, where it is, how deep).
                val waiting = ArrayDeque<Triple<String, String, Int>>()
                waiting.add(Triple(root, "", 0))
                var seen = 0
                var capped = false
                while (waiting.isNotEmpty() && !capped) {
                    val (doc, prefix, depth) = waiting.removeFirst()
                    val children = DocumentsContract.buildChildDocumentsUriUsingTree(uri, doc)
                    val cursor = ctx.contentResolver.query(children, columns, null, null, null)
                    // The folder itself unreadable is the reader's to know; one inside it is passed over.
                    if (cursor == null) {
                        if (depth == 0) throw java.io.FileNotFoundException("That folder is gone")
                        continue
                    }
                    cursor.use { c ->
                        while (c.moveToNext()) {
                            if (++seen > MOST) {
                                capped = true
                                break
                            }
                            val id = c.getString(0) ?: continue
                            val name = c.getString(1) ?: continue
                            if (name.startsWith(".")) continue
                            val mime = c.getString(2).orEmpty()
                            if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                                if (depth + 1 > DEPTH) continue
                                if (name.endsWith(".sdr", ignoreCase = true)) continue
                                if (name.equals("Android", ignoreCase = true) || name.equals("LOST.DIR", ignoreCase = true)) continue
                                if (id in skip) continue
                                waiting.add(Triple(id, "$prefix$name/", depth + 1))
                                continue
                            }
                            val ext = name.substringAfterLast('.', "").lowercase()
                            if (ext !in extensions) continue
                            files.add(
                                mapOf(
                                    "id" to id,
                                    "path" to prefix + name,
                                    "name" to name,
                                    "mime" to mime,
                                    "size" to (if (c.isNull(3)) -1L else c.getLong(3)),
                                    "modified" to (if (c.isNull(4)) 0L else c.getLong(4)),
                                )
                            )
                        }
                    }
                }
                main.post { result.success(mapOf("files" to files, "capped" to capped)) }
            } catch (e: SecurityException) {
                main.post { result.error("FOLDER", "TomeVoice can no longer read that folder. Pick it again.", null) }
            } catch (e: java.io.FileNotFoundException) {
                main.post { result.error("FOLDER", "That folder is gone. Pick it again, or another.", null) }
            } catch (e: IllegalArgumentException) {
                main.post { result.error("FOLDER", "That folder is gone. Pick it again, or another.", null) }
            } catch (e: Throwable) {
                main.post { result.error("FOLDER_IO", e.message ?: "That folder could not be read", null) }
            }
        }
    }

    /**
     * The documents [docs] ({id, name, size}) of folder [tree] copied in,
     * each under incoming/ in a folder of its own, as a picked file is
     * (MainActivity.copyIn), for the library's import to take. Answers
     * {files: [{id, path, name, mime}], error}: the ones copied, and what
     * went wrong last (one that failed is passed over; the phone out of room
     * stops the rest). One that would not fit at all is refused first.
     */
    private fun copy(ctx: Context, tree: String, docs: List<Map<String, Any?>>, result: MethodChannel.Result) {
        io.execute {
            val incoming = File(ctx.getExternalFilesDir(null) ?: ctx.filesDir, "incoming").apply { mkdirs() }
            val total = docs.sumOf { (it["size"] as? Number)?.toLong()?.coerceAtLeast(0L) ?: 0L }
            DiskSpace.short(incoming, total)?.let { said ->
                main.post { result.error("SPACE", said, null) }
                return@execute
            }
            val uri = Uri.parse(tree)
            val out = mutableListOf<Map<String, String>>()
            var error: String? = null
            for (d in docs) {
                val id = d["id"] as? String ?: continue
                val name = ((d["name"] as? String) ?: "document").replace(Regex("[\\\\/:*?\"<>|]"), "_")
                val dir = File(incoming, java.util.UUID.randomUUID().toString()).apply { mkdirs() }
                val dest = File(dir, name)
                try {
                    val doc = DocumentsContract.buildDocumentUriUsingTree(uri, id)
                    ctx.contentResolver.openInputStream(doc).use { input ->
                        requireNotNull(input) { "Could not open $name" }
                        dest.outputStream().use { input.copyTo(it, 1 shl 16) }
                    }
                    out.add(mapOf("id" to id, "path" to dest.absolutePath, "name" to name, "mime" to (ctx.contentResolver.getType(doc) ?: "")))
                } catch (e: Exception) {
                    // Nothing half copied is left behind.
                    dir.deleteRecursively()
                    if (e is SecurityException) {
                        error = "TomeVoice can no longer read that folder. Pick it again."
                        break
                    }
                    if (DiskSpace.isFull(e)) {
                        error = DiskSpace.FULL
                        break
                    }
                    error = "$name: ${e.message ?: "could not be read"}"
                }
            }
            main.post { result.success(mapOf("files" to out, "error" to error)) }
        }
    }
}
