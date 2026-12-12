package app.tomevoice.tomevoice_spike

import com.tom_roush.fontbox.cmap.CMapParser
import com.tom_roush.pdfbox.cos.COSArray
import com.tom_roush.pdfbox.cos.COSBase
import com.tom_roush.pdfbox.cos.COSDictionary
import com.tom_roush.pdfbox.cos.COSName
import com.tom_roush.pdfbox.cos.COSStream
import com.tom_roush.pdfbox.pdmodel.PDDocument
import java.util.Collections
import java.util.IdentityHashMap

/**
 * The shapes of a Bengali or Hindi PDF that it gives no letters for.
 *
 * Such a PDF's table of what each shape stands for (ToUnicode) often has the
 * plain letters and none of the joined ones, and PDFBox leaves a shape with
 * no letters out of the text: half the hard words of a book lost a letter.
 * The font inside the PDF mostly still names every shape after the letters
 * it joins. [mend] gives each such shape a mark of its own in the table, a
 * private-use character, so that it comes out in the text in its place, and
 * keeps what the font calls it in [names]; the Dart side turns the one into
 * letters by the other (formats/pdf_indic.dart).
 *
 * Only the document in memory is changed, never the file, and only fonts
 * whose table has letters of these scripts. Anything out of the ordinary
 * leaves the font as it was.
 */
internal class PdfGlyphs {
    /** What the font calls each marked shape, by its mark. */
    val names = LinkedHashMap<Int, String>()

    private val marks = HashMap<String, Int>()
    private val seen: MutableSet<COSBase> = Collections.newSetFromMap(IdentityHashMap())

    fun mend(doc: PDDocument) {
        for (page in doc.pages) {
            try {
                resources(doc, page.resources?.cosObject, 0)
            } catch (_: Exception) {
                // A page whose resources do not read: its fonts are left.
            }
        }
    }

    /** The fonts of [res], and of the drawings (forms) it holds. */
    private fun resources(doc: PDDocument, res: COSDictionary?, depth: Int) {
        if (res == null || depth > MAX_DEPTH || !seen.add(res)) return
        val fonts = res.getDictionaryObject(COSName.FONT) as? COSDictionary
        if (fonts != null) {
            for (key in fonts.keySet()) {
                val font = fonts.getDictionaryObject(key) as? COSDictionary ?: continue
                if (!seen.add(font)) continue
                try {
                    font(doc, font)
                } catch (_: Exception) {
                    // Left as it was.
                }
            }
        }
        val drawings = res.getDictionaryObject(COSName.XOBJECT) as? COSDictionary ?: return
        for (key in drawings.keySet()) {
            val form = drawings.getDictionaryObject(key) as? COSStream ?: continue
            if (form.getCOSName(COSName.SUBTYPE) != COSName.FORM) continue
            resources(doc, form.getDictionaryObject(COSName.RESOURCES) as? COSDictionary, depth + 1)
        }
    }

    private fun font(doc: PDDocument, font: COSDictionary) {
        // Shapes written by their number in the font itself: any other way
        // of writing them, and the numbers here would mean other shapes.
        if (font.getCOSName(COSName.SUBTYPE) != COSName.TYPE0) return
        if (font.getCOSName(COSName.ENCODING) != COSName.IDENTITY_H) return
        val inner = (font.getDictionaryObject(COSName.DESCENDANT_FONTS) as? COSArray)
            ?.getObject(0) as? COSDictionary ?: return
        val order = inner.getDictionaryObject(COSName.CID_TO_GID_MAP)
        if (order != null && order != COSName.IDENTITY) return
        val table = font.getDictionaryObject(COSName.TO_UNICODE) as? COSStream ?: return
        val said = table.createInputStream().use { it.readBytes() }.toString(Charsets.ISO_8859_1)
        if (!INDIC.containsMatchIn(said)) return
        val end = said.lastIndexOf("endcmap")
        if (end < 0) return

        val file = (inner.getDictionaryObject(COSName.FONT_DESC) as? COSDictionary)
            ?.getDictionaryObject(COSName.FONT_FILE2) as? COSStream ?: return
        val shapes = shapeNames(file.createInputStream().use { it.readBytes() }) ?: return
        if (shapes.none { INDIC_NAME.containsMatchIn(it) }) return

        val known = CMapParser().parse(said.toByteArray(Charsets.ISO_8859_1).inputStream())
        // "AAAAAA+Kalpurush": the part before is the PDF's own.
        val called = (font.getCOSName(COSName.BASE_FONT)?.name ?: "").substringAfter('+')
        val added = ArrayList<String>()
        for (shape in 1 until shapes.size) {
            if (!known.toUnicode(shape).isNullOrEmpty()) continue
            val name = when {
                shapes[shape] == NAMELESS -> "#$shape@$called/${shapes.size}"
                INDIC_NAME.containsMatchIn(shapes[shape]) -> shapes[shape]
                else -> continue
            }
            val mark = marks[name] ?: run {
                val next = FIRST_MARK + marks.size
                if (next > LAST_MARK) return@run null
                marks[name] = next
                names[next] = name
                next
            } ?: break
            added.add("<%04X> <%04X>".format(java.util.Locale.ROOT, shape, mark))
        }
        if (added.isEmpty()) return

        val out = StringBuilder(said.substring(0, end))
        // A hundred to a block is all the format allows.
        for (block in added.chunked(100)) {
            out.append('\n').append(block.size).append(" beginbfchar\n")
            for (line in block) out.append(line).append('\n')
            out.append("endbfchar\n")
        }
        out.append(said, end, said.length)
        val mended = doc.document.createCOSStream()
        mended.createOutputStream(COSName.FLATE_DECODE).use {
            it.write(out.toString().toByteArray(Charsets.ISO_8859_1))
        }
        font.setItem(COSName.TO_UNICODE, mended)
    }

    companion object {
        /** Private-use characters nobody else is likely to have in a text. */
        private const val FIRST_MARK = 0xEB00
        private const val LAST_MARK = 0xEFFF
        private const val MAX_DEPTH = 4
        private const val NAMELESS = ".notdef"

        /** A letter of these scripts (U+0900 to U+09FF) in a ToUnicode table. */
        private val INDIC = Regex("<09[0-9A-Fa-f]{2}")
        private val INDIC_NAME = Regex("^u(ni)?09[0-9A-Fa-f]{2}")

        /**
         * What the TrueType font [b] calls each of its shapes, from its
         * "post" table; null when it keeps no names (a table of any version
         * but 2.0). The names every font shares (a to z and the like) come
         * as "", but for the one a shape without a name has.
         */
        internal fun shapeNames(b: ByteArray): List<String>? {
            fun u16(at: Int) = ((b[at].toInt() and 0xFF) shl 8) or (b[at + 1].toInt() and 0xFF)
            fun u32(at: Int) = (u16(at).toLong() shl 16) or u16(at + 2).toLong()
            for (t in 0 until u16(4)) {
                val entry = 12 + t * 16
                if (String(b, entry, 4, Charsets.ISO_8859_1) != "post") continue
                val start = u32(entry + 8).toInt()
                val end = minOf(b.size.toLong(), start + u32(entry + 12)).toInt()
                if (u32(start) != 0x00020000L) return null
                val count = u16(start + 32)
                val own = ArrayList<String>()
                var at = start + 34 + count * 2
                while (at < end) {
                    val length = b[at].toInt() and 0xFF
                    if (at + 1 + length > end) break
                    own.add(String(b, at + 1, length, Charsets.ISO_8859_1))
                    at += 1 + length
                }
                return List(count) { i ->
                    val which = u16(start + 34 + i * 2)
                    when {
                        which == 0 -> NAMELESS
                        which < 258 -> ""
                        else -> own.getOrElse(which - 258) { "" }
                    }
                }
            }
            return null
        }
    }
}
