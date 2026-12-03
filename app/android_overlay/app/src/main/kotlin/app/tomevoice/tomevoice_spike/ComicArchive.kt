package app.tomevoice.tomevoice_spike

import me.zhanghai.android.libarchive.Archive
import me.zhanghai.android.libarchive.ArchiveEntry
import me.zhanghai.android.libarchive.ArchiveException
import android.os.StatFs
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.charset.StandardCharsets
import java.util.zip.Deflater
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

/**
 * A comic packed with RAR (CBR) or 7-Zip (CB7) made into a zip (a CBZ),
 * which Dart then reads a page at a time (comic.dart in the documents
 * package). Read with libarchive (BSD-2-Clause; its RAR 4, RAR 5 and 7-Zip
 * readers are its own, not RARLAB's UnRAR code), through Hai Zhang's
 * libarchive-android (Apache-2.0).
 *
 * Only the pages (pictures) and a ComicInfo.xml are kept, each kept as it is
 * (pictures are compressed already): no level of deflate is spent on them.
 * One page is in memory at a time. A password-protected or damaged archive,
 * or one in several parts, says so in [ComicArchiveException].
 */
object ComicArchive {
    class ComicArchiveException(message: String) : Exception(message)

    private val pictures = setOf("jpg", "jpeg", "jpe", "png", "webp", "gif", "avif", "bmp", "heic", "heif")

    /** No page larger than this is copied: a damaged size, not a picture. */
    private const val MAX_ENTRY = 256L * 1024 * 1024

    private const val MB = 1024L * 1024

    /** Left free on the phone, whatever a comic needs: the rest of it goes on working. */
    private const val KEEP_FREE = 200 * MB

    /** Free space is looked at again after this much is written. */
    private const val CHECK_EVERY = 32 * MB

    private const val NO_SPACE = "There is not enough free space on the phone for this comic."

    private fun freeAt(dir: File): Long = try {
        StatFs(dir.absolutePath).availableBytes
    } catch (e: IllegalArgumentException) {
        Long.MAX_VALUE
    }

    /**
     * The comic at [source] as a zip at [out]; how many pages it kept.
     * [progress] is told after each file, with the bytes read so far of the
     * file's whole size.
     */
    fun repack(source: File, out: File, progress: (Long, Long) -> Unit): Int {
        out.parentFile?.mkdirs()
        val total = source.length()
        val dir = out.absoluteFile.parentFile ?: File(".")
        // The pictures unpacked (about the comic's size), with room to spare.
        if (freeAt(dir) < (total * 1.1).toLong() + 100 * MB) throw ComicArchiveException(NO_SPACE)
        try {
            return repackInto(source, out, total, dir, progress)
        } catch (e: java.io.IOException) {
            out.delete()
            // The phone filled up as it was written.
            if (freeAt(dir) < KEEP_FREE) throw ComicArchiveException(NO_SPACE)
            throw e
        } catch (e: Throwable) {
            out.delete()
            throw e
        }
    }

    private fun repackInto(source: File, out: File, total: Long, dir: File, progress: (Long, Long) -> Unit): Int {
        var pages = 0
        var sinceCheck = 0L
        val archive = Archive.readNew()
        try {
            Archive.setCharset(archive, StandardCharsets.UTF_8.name().toByteArray(StandardCharsets.UTF_8))
            Archive.readSupportFilterAll(archive)
            Archive.readSupportFormatRar(archive)
            Archive.readSupportFormatRar5(archive)
            Archive.readSupportFormat7zip(archive)
            Archive.readSupportFormatZip(archive)
            Archive.readSupportFormatTar(archive)
            try {
                Archive.readOpenFileName(archive, source.absolutePath.toByteArray(StandardCharsets.UTF_8), 64L * 1024)
            } catch (e: ArchiveException) {
                throw ComicArchiveException("This comic's archive could not be opened. It may be damaged.")
            }
            val buffer = ByteBuffer.allocate(256 * 1024)
            ZipOutputStream(FileOutputStream(out).buffered(1 shl 16)).use { zip ->
                zip.setLevel(Deflater.NO_COMPRESSION)
                val seen = HashSet<String>()
                while (true) {
                    val entry = try {
                        Archive.readNextHeader(archive)
                    } catch (e: ArchiveException) {
                        if (pages > 0) break
                        throw ComicArchiveException(why(e))
                    }
                    if (entry == 0L) break
                    val name = (ArchiveEntry.pathnameUtf8(entry)
                        ?: ArchiveEntry.pathname(entry)?.let { String(it, StandardCharsets.UTF_8) }
                        ?: "").replace('\\', '/')
                    val isFile = ArchiveEntry.filetype(entry) == ArchiveEntry.AE_IFREG
                    if (!isFile || !wanted(name) || !seen.add(name)) {
                        Archive.readDataSkip(archive)
                        continue
                    }
                    if (ArchiveEntry.isDataEncrypted(entry)) {
                        throw ComicArchiveException("This comic is locked with a password. TomeVoice cannot open it.")
                    }
                    if (ArchiveEntry.sizeIsSet(entry) && ArchiveEntry.size(entry) > MAX_ENTRY) {
                        Archive.readDataSkip(archive)
                        continue
                    }
                    zip.putNextEntry(ZipEntry(name).apply { time = 0L })
                    try {
                        while (true) {
                            buffer.clear()
                            Archive.readData(archive, buffer)
                            val n = buffer.position()
                            if (n <= 0) break
                            zip.write(buffer.array(), buffer.arrayOffset(), n)
                            sinceCheck += n
                            if (sinceCheck >= CHECK_EVERY) {
                                sinceCheck = 0
                                if (freeAt(dir) < KEEP_FREE) throw ComicArchiveException(NO_SPACE)
                            }
                        }
                    } catch (e: ArchiveException) {
                        throw ComicArchiveException(why(e))
                    }
                    zip.closeEntry()
                    if (!name.lowercase().endsWith("comicinfo.xml")) pages++
                    progress(Archive.filterBytes(archive, -1).coerceAtMost(total), total)
                }
            }
        } finally {
            try {
                Archive.free(archive)
            } catch (_: Exception) {
            }
        }
        if (pages == 0) throw ComicArchiveException("There are no pictures in this comic.")
        return pages
    }

    private fun wanted(name: String): Boolean {
        val parts = name.split('/')
        if (parts.any { it.startsWith(".") || it.equals("__MACOSX", ignoreCase = true) }) return false
        val base = parts.last().lowercase()
        if (base == "comicinfo.xml") return true
        val dot = base.lastIndexOf('.')
        return dot > 0 && base.substring(dot + 1) in pictures
    }

    private fun why(e: ArchiveException): String {
        val m = (e.message ?: "").lowercase()
        return when {
            "passphrase" in m || "encrypt" in m || "password" in m ->
                "This comic is locked with a password. TomeVoice cannot open it."
            "multivolume" in m || "multi-volume" in m || "volume" in m ->
                "This comic is one part of several (a multi-part RAR). Join the parts into one file first."
            else -> "This comic's archive could not be read: it may be damaged (${e.message ?: "unknown error"})."
        }
    }
}
