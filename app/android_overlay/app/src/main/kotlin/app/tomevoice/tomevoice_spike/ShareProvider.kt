package app.tomevoice.tomevoice_spike

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException

/**
 * Hands a picture made in the app (a quote card) or a list of
 * pronunciations to the app it is shared with, or a downloaded update to
 * Android's installer: read-only and only for that one use.
 *
 * Android will not let a file path cross apps; a content:// address served
 * from here does. Only files in cache/share are served, so nothing else in
 * the app's storage can be reached through it. Written rather than taken
 * from androidx (FileProvider) to add no dependency.
 *
 * One more way in: the camera app writes a photo of a page to the address
 * of a file in cache/camera (MainActivity.takePhoto), made empty for it
 * beforehand. Those are the only files written through here, and only by
 * the app given that one address.
 */
class ShareProvider : ContentProvider() {

    companion object {
        private const val CAMERA = "camera"

        fun dir(cache: File): File = File(cache, "share").apply { mkdirs() }

        /** Where the camera app puts the photos taken for a book of pages. */
        fun cameraDir(cache: File): File = File(cache, CAMERA).apply { mkdirs() }

        fun uriFor(authority: String, file: File): Uri =
            Uri.Builder().scheme("content").authority(authority).appendPath(file.name).build()

        /** The address the camera app writes the photo [file] (in [cameraDir]) to. */
        fun cameraUriFor(authority: String, file: File): Uri =
            Uri.Builder().scheme("content").authority(authority).appendPath(CAMERA).appendPath(file.name).build()

        private fun isCamera(uri: Uri): Boolean = uri.pathSegments.size == 2 && uri.pathSegments[0] == CAMERA
    }

    private fun fileFor(uri: Uri): File {
        val ctx = context ?: throw FileNotFoundException()
        val camera = isCamera(uri)
        if (!camera && uri.pathSegments.size != 1) throw FileNotFoundException()
        val name = uri.lastPathSegment ?: throw FileNotFoundException()
        val base = if (camera) cameraDir(ctx.cacheDir) else dir(ctx.cacheDir)
        val file = File(base, name)
        if (file.canonicalFile.parentFile != base.canonicalFile || !file.isFile) {
            throw FileNotFoundException(name)
        }
        return file
    }

    // Android creates this before anything else in the app's process (an
    // activity, a widget, a service, a background check), so the error log
    // is set up here: it then hears of a crash wherever one happens. A log
    // that could not be set up must not stop the app from starting.
    override fun onCreate(): Boolean {
        try {
            context?.let { ErrorLog.install(it) }
        } catch (_: Throwable) {
        }
        return true
    }

    // A photo is written by the camera app given its address; everything
    // else is only read.
    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor =
        ParcelFileDescriptor.open(
            fileFor(uri),
            if (isCamera(uri)) ParcelFileDescriptor.parseMode(mode) else ParcelFileDescriptor.MODE_READ_ONLY,
        )

    override fun getType(uri: Uri): String = when {
        uri.lastPathSegment?.endsWith(".png") == true -> "image/png"
        uri.lastPathSegment?.endsWith(".jpg") == true -> "image/jpeg"
        uri.lastPathSegment?.endsWith(".apk") == true -> "application/vnd.android.package-archive"
        uri.lastPathSegment?.endsWith(".json") == true -> "application/json"
        uri.lastPathSegment?.endsWith(".txt") == true -> "text/plain"
        else -> "application/octet-stream"
    }

    // Some apps ask for the name and size before reading.
    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?,
    ): Cursor {
        val file = fileFor(uri)
        val cursor = MatrixCursor(arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE))
        cursor.addRow(arrayOf<Any>(file.name, file.length()))
        return cursor
    }

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?,
    ): Int = 0
}
