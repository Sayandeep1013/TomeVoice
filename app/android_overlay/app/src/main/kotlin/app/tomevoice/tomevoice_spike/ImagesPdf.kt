package app.tomevoice.tomevoice_spike

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.media.ExifInterface
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDPage
import com.tom_roush.pdfbox.pdmodel.PDPageContentStream
import com.tom_roush.pdfbox.pdmodel.common.PDRectangle
import com.tom_roush.pdfbox.pdmodel.graphics.image.JPEGFactory
import java.io.File
import kotlin.math.max

/**
 * Pictures of pages (photos, screenshots, scans saved as JPG/PNG/WEBP/HEIC)
 * bound into one PDF, a page a picture, in the order given. Dart imports it
 * as any scanned PDF: it opens as its pages, and OCR reads it to listen.
 *
 * Each picture is turned the way the camera says it was held (EXIF), made
 * no bigger than [LONG_SIDE] pixels on its long side, laid on white (a PNG's
 * see-through parts) and kept as a JPEG. Its page is sized so that its
 * pixels are 300 to the inch: OCR draws pages at about 300 dpi, so it reads
 * each picture at the size it was kept.
 */
object ImagesPdf {
    /** Long side, in pixels: a phone's photo of a page, still sharp for OCR. */
    private const val LONG_SIDE = 2800

    private const val DPI = 300f

    @Volatile
    private var initialised = false

    /**
     * [paths] as one PDF at [out], called [title]. Pictures that cannot be read are passed
     * over and named in "skipped"; when none can be, it throws.
     */
    fun bind(ctx: Context, paths: List<String>, title: String?, out: File, progress: (Int, Int) -> Unit): Map<String, Any?> {
        if (!initialised) {
            PDFBoxResourceLoader.init(ctx.applicationContext)
            initialised = true
        }
        val skipped = mutableListOf<String>()
        var pages = 0
        PDDocument().use { doc ->
            for ((i, path) in paths.withIndex()) {
                val bitmap = try {
                    load(path)
                } catch (e: Throwable) {
                    null
                }
                if (bitmap == null) {
                    skipped.add(File(path).name)
                    progress(i + 1, paths.size)
                    continue
                }
                try {
                    val image = JPEGFactory.createFromImage(doc, bitmap, 0.9f)
                    val w = bitmap.width * 72f / DPI
                    val h = bitmap.height * 72f / DPI
                    val page = PDPage(PDRectangle(w, h))
                    doc.addPage(page)
                    PDPageContentStream(doc, page).use { it.drawImage(image, 0f, 0f, w, h) }
                    pages++
                } finally {
                    bitmap.recycle()
                }
                progress(i + 1, paths.size)
            }
            if (pages == 0) throw IllegalArgumentException("None of those pictures could be read.")
            // The book's title (the import takes a PDF's own title first).
            if (!title.isNullOrBlank()) doc.documentInformation.title = title
            out.parentFile?.mkdirs()
            doc.save(out)
        }
        return mapOf("path" to out.path, "pages" to pages, "skipped" to skipped)
    }

    /** The picture at [path], upright, at most [LONG_SIDE] on its long side, opaque. */
    private fun load(path: String): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        // Decoded at a power of two smaller first, so a 50 MP photo never
        // sits whole in memory; scaled the rest of the way after.
        var sample = 1
        while (max(bounds.outWidth, bounds.outHeight) / (sample * 2) >= LONG_SIDE) sample *= 2
        val opts = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        var bmp = BitmapFactory.decodeFile(path, opts) ?: return null

        val long = max(bmp.width, bmp.height)
        val matrix = Matrix()
        if (long > LONG_SIDE) {
            val s = LONG_SIDE.toFloat() / long
            matrix.postScale(s, s)
        }
        when (orientation(path)) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.postScale(-1f, 1f)
            }
        }
        if (!matrix.isIdentity) {
            val turned = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, matrix, true)
            if (turned !== bmp) bmp.recycle()
            bmp = turned
        }
        // On white, with no alpha: a see-through PNG would otherwise be kept
        // with a mask beside it, and its clear parts drawn black by OCR.
        val opaque = Bitmap.createBitmap(bmp.width, bmp.height, Bitmap.Config.ARGB_8888)
        Canvas(opaque).apply {
            drawColor(Color.WHITE)
            drawBitmap(bmp, 0f, 0f, Paint(Paint.FILTER_BITMAP_FLAG))
        }
        opaque.setHasAlpha(false)
        bmp.recycle()
        return opaque
    }

    private fun orientation(path: String): Int = try {
        ExifInterface(path).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
    } catch (e: Throwable) {
        ExifInterface.ORIENTATION_NORMAL
    }
}
