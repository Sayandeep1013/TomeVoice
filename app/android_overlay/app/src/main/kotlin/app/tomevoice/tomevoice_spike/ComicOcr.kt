package app.tomevoice.tomevoice_spike

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapRegionDecoder
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.os.Build
import com.googlecode.tesseract.android.TessBaseAPI
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

/**
 * A comic's page read by Tesseract for its words, while it is listened to
 * (comic_reader.dart): the lines it finds, each with where it is on the page
 * and how sure Tesseract is, for Dart to gather into balloons and put in
 * reading order (comicBalloons in the documents package).
 *
 * Tesseract finds the page's blocks itself (PSM_AUTO; sparse text took
 * every line of the drawing for a word), and Dart, not Tesseract, puts the
 * lines into balloons and their order. A small page is made larger first
 * (lettering is small), a page is read in bands of a few million pixels (a
 * webtoon's strip can be 20,000 pixels tall), and each band is let go
 * before the next is drawn. One engine is kept between pages, for the
 * languages last asked for; [release] lets it go.
 *
 * Called on a thread of its own: a page takes a second or two.
 */
object ComicOcr {
    /**
     * Pages are read one at a time, beside the voice. At the usual priority:
     * the voice waits for the page, and at background priority Android
     * kept the thread to a little core, a page taking minutes.
     */
    val executor: java.util.concurrent.ExecutorService = java.util.concurrent.Executors.newSingleThreadExecutor { r ->
        Thread({
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_DEFAULT)
            r.run()
        }, "comic-ocr")
    }

    /** Pixels in a band, as Tesseract is given it. */
    private const val BAND_PIXELS = 3_000_000.0

    /** Lettering reads well with a page about this wide, and quickly. */
    private const val READ_WIDTH = 1200.0

    /** A picture drawn whole is drawn no larger than this (12 MP, 48 MB). */
    private const val WHOLE_PIXELS = 12_000_000L

    /** Bands overlap by this much of the page, so no line is cut in two. */
    private const val OVERLAP = 160

    @Volatile
    private var api: TessBaseAPI? = null
    private var loaded: String? = null

    /** The page being read given up (it took too long): Tesseract stops. */
    fun stop() {
        try {
            api?.stop()
        } catch (e: Exception) {
            // Already let go.
        }
    }

    @Synchronized
    fun release() {
        api?.recycle()
        api = null
        loaded = null
    }

    /**
     * The lines of the picture [bytes]: "width", "height" (the picture's
     * own pixels) and "lines", each "t" (text), "c" (confidence, 0 to 100)
     * and its box "l", "tp", "r", "b" in the picture's pixels.
     */
    @Synchronized
    fun read(bytes: ByteArray, languages: String, dataPath: String): Map<String, Any?> {
        val engine = engine(languages, dataPath)
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val w = bounds.outWidth
        val h = bounds.outHeight
        if (w <= 0 || h <= 0) throw IllegalArgumentException("This page's picture cannot be drawn")
        val started = android.os.SystemClock.elapsedRealtime()
        // Larger for small lettering (not past one and a half); smaller for
        // a wide page.
        val scale = (READ_WIDTH / w).coerceIn(0.5, 1.5)
        val bandHeight = max(400, min(h, (BAND_PIXELS / (w * scale * scale)).toInt()))
        // A page read smaller is decoded smaller too: never more pixels in
        // memory than are read.
        val sample = sampleFor(scale)
        val region = regionDecoder(bytes)
        var whole: Bitmap? = null
        var wholeSample = sample
        val lines = ArrayList<Map<String, Any?>>()
        try {
            if (region == null) {
                val (bmp, s) = decodeWhole(bytes, w, h, sample)
                whole = bmp
                wholeSample = s
            }
            var top = 0
            while (top < h) {
                val bottom = min(h, top + bandHeight)
                val band = when {
                    region != null -> region.decodeRegion(
                        Rect(0, top, w, bottom),
                        BitmapFactory.Options().apply { inSampleSize = sample },
                    )
                    else -> cut(whole!!, wholeSample, top, bottom)
                } ?: break
                try {
                    // Lines whose middle is in the overlap shared with the band
                    // above or below are the other band's.
                    val from = if (top == 0) top else top + OVERLAP / 2
                    val to = if (bottom >= h) bottom else bottom - OVERLAP / 2
                    readBand(engine, band, w, bottom - top, scale, top, from, to, lines)
                } finally {
                    // A cut of the whole picture may be the picture itself.
                    if (band !== whole) band.recycle()
                }
                if (bottom >= h) break
                top = bottom - OVERLAP
            }
        } finally {
            region?.recycle()
            whole?.recycle()
        }
        android.util.Log.i(
            "TomeVoice",
            "comic OCR: ${w}x$h page, ${lines.size} lines in ${android.os.SystemClock.elapsedRealtime() - started} ms",
        )
        return mapOf("width" to w, "height" to h, "lines" to lines)
    }

    private fun engine(languages: String, dataPath: String): TessBaseAPI {
        val key = "$dataPath|$languages"
        api?.let { if (loaded == key) return it }
        release()
        val fresh = TessBaseAPI()
        val ready = try {
            fresh.init(dataPath, languages)
        } catch (e: IllegalArgumentException) {
            false
        }
        if (!ready) {
            fresh.recycle()
            throw IllegalStateException("The text recognition data would not load")
        }
        // Tesseract's own layout: text blocks found, artwork passed over.
        // (Sparse text took every line of the drawing for a word to read.)
        fresh.setPageSegMode(TessBaseAPI.PageSegMode.PSM_AUTO)
        OcrService.headlines(fresh, languages)
        api = fresh
        loaded = key
        return fresh
    }

    private fun regionDecoder(bytes: ByteArray): BitmapRegionDecoder? = try {
        if (Build.VERSION.SDK_INT >= 31) {
            BitmapRegionDecoder.newInstance(bytes, 0, bytes.size)
        } else {
            @Suppress("DEPRECATION")
            BitmapRegionDecoder.newInstance(bytes, 0, bytes.size, false)
        }
    } catch (e: Exception) {
        // GIF, AVIF, BMP: drawn whole instead.
        null
    }

    /** [bmp]'s pixels as grey, one byte each, a few rows at a time. */
    private fun grey(bmp: Bitmap): ByteArray {
        val w = bmp.width
        val h = bmp.height
        val out = ByteArray(w * h)
        val rows = max(1, 262_144 / w)
        val px = IntArray(w * rows)
        var y = 0
        while (y < h) {
            val n = min(rows, h - y)
            bmp.getPixels(px, 0, w, 0, y, w, n)
            for (i in 0 until w * n) {
                val c = px[i]
                val r = (c shr 16) and 0xFF
                val g = (c shr 8) and 0xFF
                val b = c and 0xFF
                out[y * w + i] = ((r * 77 + g * 150 + b * 29) shr 8).toByte()
            }
            y += n
        }
        return out
    }

    /** The largest power of two a page read at [scale] can be decoded smaller by. */
    private fun sampleFor(scale: Double): Int {
        var sample = 1
        while (scale * sample * 2 <= 1.0) sample *= 2
        return sample
    }

    /**
     * A picture the region decoder cannot cut (GIF, AVIF, BMP), drawn whole
     * at 1/[sample] or smaller (to at most [WHOLE_PIXELS]); the bitmap, and
     * what it was divided by. Kept at that size: page pixels are its pixels
     * times the sample.
     */
    private fun decodeWhole(bytes: ByteArray, w: Int, h: Int, sample: Int): Pair<Bitmap, Int> {
        var s = sample
        while (w.toLong() * h / (s.toLong() * s) > WHOLE_PIXELS) s *= 2
        val opts = BitmapFactory.Options().apply { inSampleSize = s }
        val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
            ?: throw IllegalArgumentException("This page's picture cannot be drawn")
        // The decoder may divide by less than asked: what it did, from the size.
        val did = max(1, (w.toDouble() / bmp.width).roundToInt())
        return bmp to did
    }

    /** Page rows [top] to [bottom] of [whole], drawn at 1/[sample]. */
    private fun cut(whole: Bitmap, sample: Int, top: Int, bottom: Int): Bitmap? {
        val y = (top / sample).coerceIn(0, whole.height - 1)
        val rows = ((bottom - top + sample - 1) / sample).coerceIn(1, whole.height - y)
        return Bitmap.createBitmap(whole, 0, y, whole.width, rows)
    }

    /**
     * [band] (page rows [top] on, [pageWidth] by [pageHeight] page pixels,
     * decoded at whatever size) read at [scale] of the page's pixels: boxes
     * come back divided by [scale], in page pixels, whatever the band's own
     * size was.
     */
    private fun readBand(
        engine: TessBaseAPI,
        band: Bitmap,
        pageWidth: Int,
        pageHeight: Int,
        scale: Double,
        top: Int,
        from: Int,
        to: Int,
        out: ArrayList<Map<String, Any?>>,
    ) {
        val bw = max(1, (pageWidth * scale).roundToInt())
        val bh = max(1, (pageHeight * scale).roundToInt())
        // On white: a PNG's see-through parts are not read as black.
        val drawn = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
        try {
            val canvas = Canvas(drawn)
            canvas.drawColor(Color.WHITE)
            canvas.drawBitmap(band, null, Rect(0, 0, bw, bh), Paint(Paint.FILTER_BITMAP_FLAG))
            // Grey, one byte a pixel, as the scans' OCR gives Tesseract.
            val grey = grey(drawn)
            engine.setVariable("user_defined_dpi", "300")
            engine.setImage(grey, bw, bh, 1, bw)
            // Recognised through the call that can be stopped ([stop]); its
            // results stay for the iterator below.
            engine.getHOCRText(0)
            val it = engine.resultIterator ?: return
            try {
                it.begin()
                do {
                    val text = it.getUTF8Text(TessBaseAPI.PageIteratorLevel.RIL_TEXTLINE)?.trim() ?: continue
                    if (text.isEmpty()) continue
                    val box = it.getBoundingBox(TessBaseAPI.PageIteratorLevel.RIL_TEXTLINE)
                    if (box == null || box.size < 4) continue
                    val l = (box[0] / scale).roundToInt()
                    val t = (box[1] / scale).roundToInt() + top
                    val r = (box[2] / scale).roundToInt()
                    val b = (box[3] / scale).roundToInt() + top
                    val mid = (t + b) / 2
                    if (mid < from || mid >= to) continue
                    out.add(
                        mapOf(
                            "t" to text,
                            "c" to it.confidence(TessBaseAPI.PageIteratorLevel.RIL_TEXTLINE).toDouble(),
                            "l" to l, "tp" to t, "r" to r, "b" to b,
                        )
                    )
                } while (it.next(TessBaseAPI.PageIteratorLevel.RIL_TEXTLINE))
            } finally {
                it.delete()
            }
        } finally {
            engine.clear()
            drawn.recycle()
        }
    }
}
