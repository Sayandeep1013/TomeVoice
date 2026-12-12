# 03 — Document Pipeline

How a file on the phone, a web page, pasted words, photos of pages or a web novel's
chapter become something TomeVoice can both render and speak, as of 2.12.0 (3 December 2026; what it added is marked *2.12.0*). Everything here is pure Dart in `packages/tomevoice_document` unless it names a
Kotlin file or a file in `app/lib`; the entry point is `ingestBytes` (`ingest.dart`), and
for PDFs `ingestPdfText`, since only the platform can pull a PDF's text. What comes in
some other way is first made into one of these files by the app: photos of pages into a
PDF (§3.3), pasted or shared words into a `.txt` or `.html` file, a web page into an HTML
article (§3.10), a picture-only DjVu into a PDF of its pages (§3.5), a RAR or 7-Zip comic
into a CBZ (§3.11). Audiobooks the reader already has are not documents: they never
reach this pipeline (§3.12).

```
file  ->  detect  ->  parse  ->  classify  ->  segment  ->  speech text  ->  parsed.json
                       |            |             |             |
                    structure     roles       sentences +    what the voice
                    + raw text   (skip?)        words        is given
```

Two text streams come out of this, and keeping them distinct is essential:

- **Display text** — what the reader shows. Preserves the author's characters exactly.
- **Speech text** — what goes to the voice: a footnote's marker left out, a long link
  said as its site, a bracketed citation skipped, a name respelled by the reader's own
  rule.

They stay **aligned by character range**, because word highlighting happens in display
space while word timings arrive in speech space. Every change to the speech text carries
its source range (`SpokenText` in `speech.dart`; the app's `Respelled` for pronunciation
rules), and a word the voice reports is mapped back through them onto the page.

## 3.1 Format detection

Magic bytes first, then the file's name, then its MIME type (`detect.dart`). Phones hand
over EPUBs as `.zip`, `.bin` or with no name at all, so the extension alone is never
trusted.

| Signature | Format |
|---|---|
| `%PDF-` | PDF |
| `{\rtf` | RTF |
| `AT&TFORM` | DjVu |
| `D0 CF 11 E0` (a compound file) | Word 97-2003 `.doc` (since 2.12.0; an Excel or PowerPoint file in one is refused, saying what it is) |
| `BOOKMOBI` / `TEXtREAd` in the PalmDB header | MOBI / AZW / AZW3 / PRC |
| zip with `mimetype` = `application/epub+zip`, or `META-INF/container.xml` | EPUB |
| zip with `word/document.xml` | DOCX |
| zip with the OpenDocument text `mimetype` | ODT |
| zip holding a `.fb2`, or `<FictionBook` | FB2 |
| zip or tar (not an EPUB, Word, OpenDocument or zipped FB2) whose files are at least 80% pictures, or that holds pictures and is named or typed as a comic (`.cbz`, `.cbr`, `.cbt`, `.cb7`); `Rar!` or `7z` at the start | Comic: CBZ, CBT, CBR, CB7 (since 2.12.0, §3.11) |
| `<html` and the like | HTML |
| anything else that is text | TXT or Markdown, by name |

**What is refused, with a message** (`ingest.dart`):

- **Sound**, by its bytes (MP3, AAC, FLAC, Ogg, WAV, M4A and M4B) or its name
  (`.mp3`, `.m4a`, `.m4b`, `.ogg`, `.wav`, `.flac`, `.opus`): "That is already audio".
  Since 2.12.0 the app takes MP3, M4B, M4A, OPUS, OGG and AAC files as an
  audiobook before they get here (§3.12), so this is what a WAV or FLAC, or a sound file
  that slipped past, is told.
- **Pictures**, by their bytes or a `.jpg`, `.png`, `.webp` name. A book whose only
  content is pictures (an EPUB of page images, a fixed-layout comic EPUB) says its pages
  are pictures. Pictures of pages (picked in Add books, taken with the camera or shared
  to TomeVoice) never reach this point: the app binds them into a PDF first (§3.3). A zip
  of pictures is no longer refused: it is a comic (§3.11).
- **A `.doc` TomeVoice cannot read** (2.12.0): one from Word 95 or older, a
  password-locked one, a damaged one, each saying so; saving it as `.docx` is suggested.
- **An Adobe `.acsm` licence** (2.9.0), by its name or its `<fulfillmentToken`: it is a
  ticket to download a locked book, not the book, and the message says so.
- **A file that has no readable text**, and anything else unknown, with the list of
  formats TomeVoice reads.

**Protected books are refused, never opened** ([C-07](09-challenges-and-solutions.md#c-07)):
an EPUB whose `META-INF/encryption.xml` encrypts anything but fonts (font obfuscation
alone is not DRM; such books were once refused by mistake), an encrypted Kindle book,
and a password-protected PDF each get a plain message.

**Not built:** a folder of pictures or a fixed-layout EPUB/KEPUB opened as a comic, a
DjVu kept as a file a page ("indirect", §3.5), and HUFF/CDIC-compressed Kindle books.
What is planned for comics is in [12](12-roadmap-and-milestones.md#comics-what-is-built-and-what-the-owner-decided).

## 3.2 EPUB

EPUB is the easy format, which is why it was the reference implementation
(`formats/epub.dart`, `formats/html_blocks.dart`).

**Parse.** `META-INF/container.xml` -> the OPF. From the OPF: metadata (title, authors,
language, description, `calibre:series` or EPUB 3 `belongs-to-collection`), the
manifest and the **spine**. Chapters follow the book's own contents (the EPUB 3 nav, or
the NCX), not the spine: a whole book in one file with a contents of anchors still opens
by its chapters.

**Extract for speech.** Each spine item's XHTML is walked into blocks. The
element-to-role mapping does most of the classification:

| Element / attribute | Role |
|---|---|
| `h1`–`h6` | `heading` |
| `p`, `div` with text | `paragraph` |
| `li` | `listItem` |
| `blockquote` | `quote` |
| `figcaption`, `epub:type="caption"` | `caption` |
| `epub:type="footnote" \| "rearnote" \| "note"`, `role="doc-footnote"` | `footnote` |
| `epub:type="pagebreak"` | `pageNumber` |
| `table` | `table` |
| `pre`, `code` | `code` |
| `math`, MathML | `math` |
| `img` | `figure`: the picture stored under `books/<id>/img/` and shown in the text, never spoken |

**What is not read.** Covers, picture-only sections, contents pages, copyright pages,
Project Gutenberg's header and licence, and transcribers' notes are found and passed over
(`navigate.dart`, `html_blocks.dart`), so a book opens on its first chapter. Notes stay on
the page in small type and are not read unless the reader turns on Read notes aloud;
their markers are shown and silent (`Sentence.silent`).

**Hard parts.** Real books break rules: `<span>`-per-word markup from bad converters,
notes inline in the flow, drop caps split across elements
(`<span class="dropcap">O</span>nce upon`), right-to-left text. Adjacent inline runs are
joined and drop caps rejoined to their word before segmentation, or every drop cap
would become its own sentence. Right-to-left books (Arabic, Hebrew, Persian) are set and
turned right to left.

**A book's own narration.** An EPUB 3 with media overlays (SMIL) is read into clips of
audio, each with the stretch of text it says (`formats/media_overlays.dart`,
`narration.dart`); `NarrationAudio.kt` decodes the clips straight from the EPUB's bytes.
The reader can play the recording instead of a voice, its words lit as they are said.

**Anchors.** The first design gave each block an EPUB CFI so reflow could never lose the
place. As built, the place is section, block and sentence numbers (`ReadingCursor`),
which reflow cannot move either ([02 §2.4](02-architecture.md#24-contract-a-the-document-model)).

## 3.3 PDF: the hard one

A PDF does not contain paragraphs. It contains instructions to draw glyphs at
coordinates. Everything above that — words, lines, columns, reading order — is inferred.
It is never perfect.

**As built, the work is split in two.**

- **`PdfText.kt` (PdfBox-Android 2.0.27.0)** does the glyph work: fonts, ToUnicode maps,
  reading order within a page. It returns each page's text (paragraphs marked with
  U+2029, every page ended by a form feed, an empty page too), the line layout (each
  line's x, baseline, width and font size) and the runs set raised and smaller than
  their line (a note's mark), plus the PDF's bookmarks.
- **`formats/pdf.dart`** does the listening clean-up from that text and layout:
  - running heads and footers, and page numbers, are dropped (the first design kept
    them as roles to be turned back on; as built they are removed);
  - words broken by a hyphen at a line's end are mended ([C-02](09-challenges-and-solutions.md#c-02));
  - a paragraph split by a page break is joined;
  - notes at a page's foot become footnote blocks, shown and not read;
  - two columns are read one after the other (`_readingOrder`), or as the reader set
    the book's **Columns** (2.11.0, below);
  - lines set in by an indent start paragraphs, so two speakers' lines are two
    paragraphs;
  - a note's raised mark is not said (a power such as m² still is).

**Chapters.** The bookmarks are the chapter list: nested bookmarks are flattened, a lone
top bookmark (the book's own title) is unwrapped, and bookmarks named after pictures
("DSC01139.tif", "scan0001"), as image-to-PDF tools make them, are not chapters. A PDF
with no bookmarks takes its chapters from headings found in the text (three or more),
else one entry per ten pages.

**Re-reading.** `pdfParserVersion` (now 9) is stored with each PDF; when the clean-up
improves, a stored PDF is extracted again from its file the next time it opens, and the
place is carried across by the sentence's words.

**Columns** (2.11.0, `PdfColumns` in `formats/pdf.dart`). A text PDF's page (not a
scan's) has a Columns row: Automatic (found by TomeVoice, as before), One (every page's
lines as the PDF drew them, a page wrongly taken for two columns read straight across)
or Two (every page read down the left column, then the right, by its gutter, without
the checks that it has two; a line across the gutter, such as a title, still cuts the
page into bands). The choice is kept as `columns` in the book's `library.json` entry.
Changing it sets the book's `pdfParser` back to 0 and reads the text again from the file
at once (`setPdfColumns`, `library_store.dart`), so the place is carried across by its
sentence's words and bookmarks and quotes move to where their words are now; if the file
cannot be read again, the book keeps its old text and columns. A replaced file, an
import again or OCR keeps the choice.

Since 2.11.2 the same choice is under the reader's Aa → Read (`ListenController.pdfColumns`,
`listen_sheet.dart`): the voice stops and its place is saved, the text is read again,
and the reader is built anew on it (`BookLoader`, `reader_screen.dart`, which the book's
page now opens a text PDF through too). And a PDF that draws its columns a row at a time,
each left line and then the right one on the same baseline, is split at the gutter
where its lines are taken out (`LineStripper`, `PdfText.kt`): a word starting more than
2 ems past the end of the line so far begins a line of its own, so the two halves reach
the column reading above as lines of their own.

Since 2.14.0 (`pdfParserVersion` 9), a narrower gutter is found too. `PdfText.kt` notes
each gap in a line from 0.75 em up to 2 em (`gaps`: the line, where the word after it
starts, and the x either side), and `_narrowGutter` (`formats/pdf.dart`) splits a page's
rows at an x in the middle of the page only where six lines or more have a gap across it,
no more lines cross it without one between the first and the last, the words after the
gaps start at the same x on most of them, and most of them fill the page from its left
edge to its right. A loose line of justified text, a table with close columns or comments
beside code fail one of those and stay as drawn. Columns → Two needs two such lines, and
not the filling. A PDF extracted before this has no gaps and reads as before.

**Not built from the first design:** glyph-level geometry, column detection by
whitespace gutters across bands, the reading-order overlay and manual region editing
(the reader chooses One or Two columns for a whole book, not regions of a page),
and per-category accuracy targets ([C-01](09-challenges-and-solutions.md#c-01)).

**The real pages.** A PDF can also be shown as its pages (`PdfPages.kt`, Android's
`PdfRenderer`) while the voice reads the extracted text: zoom, a dark page at night, and
margins. Going to a chapter, a bookmark or a search hit opens its page
(2.6.0). With a dark page tone a typed PDF's pages are turned light on dark; a scan's
are only dimmed, its colours kept (`pages_view.dart`, 2.7.0), since a yellowed page
turned over looked like a photograph's negative.

Since 2.11.0 each book has its own look for its pages (`PdfLook`, `pdf_look.dart`; set
in Aa under *Show the real pages*, `pdf_look_sheet.dart`), kept in `prefs.json` under
`pdfLookByBook`:

- **Margins:** Whole (as printed), Cut (where each page's print lies is found and the
  margins cut away, `page_crop.dart`, as Crop margins did) or **Your own**: the edges
  dragged over a page, or set with sliders, with the print TomeVoice finds outlined, and
  *Mirror on facing pages* swapping left and right on every other page. No side is cut
  by more than 40% of the page, and two facing sides together by no more than 75%. A
  book not given its own margins follows the last Whole or Cut chosen for any book
  (`pdfCrop`).
- **Contrast:** a slider from 0 to 1 that darkens faint print and whitens yellowed
  paper (`contrastMatrix`: colours moved toward grey, then spread from a point seven
  tenths of the way to white). It is one `ColorFilter` matrix, merged with the night
  filter into a single pass where the page is drawn dark (`combinedMatrix`), and works on
  a PDF's pages, scans and pictures of pages alike.

**Scanned PDFs open at once** (2.7.0; [C-04](09-challenges-and-solutions.md#c-04)). A
PDF whose pages are mostly pictures used to wait for OCR to read every page before it
went on the shelf, which took over an hour for a long Bengali book. Now the import
(`library_store.dart`) catches the refusal from `formats/pdf.dart` and makes a book of
the pages instead: `scanPagesBook` (`formats/pdf.dart`) gives one line per page ("Page
12") anchored to it, cut into chapters at the PDF's bookmarks (not at a bookmark on
nearly every page, nor at ones named after pictures). The entry is marked
`LibraryEntry.scan`, the platform's text of the PDF is kept beside it as `pdf.json`, and
the book opens as its real pages, with zoom, turning and a place kept by page. Nothing in
it is read aloud, and it offers nothing that needs words: no AI memory, Talk or Save as
audio.

**OCR, only to listen.** Listen and Play on a scan, and the *Scanned pages* row on its
page, call `askForOcr` (`ocr_sheet.dart`): it offers OCR with the languages to read in,
says how far a reading has got, or carries on one that stopped. A PDF with only a few
pages of text is imported as a book from those, and OCR is offered for the rest
(`OcrOffer`, `ocrPagesToRead`: only the pages with no text of their own are read).

**OCR over a PDF's own words.** The words inside a PDF can be wrong where its pages look
right (an old font, a poor scan's own text), and nothing in the file says so. *Read with
OCR…* in any PDF book's menu asks for every page (`OcrOffer.again`), from the PDF's own
text, never from what OCR read before. A page OCR finds nothing on keeps its own words.
The book is marked `ocrOver`, and *Use the PDF's own words* (`LibraryStore.useOwnWords`)
puts what OCR read away and reads the file again. The place, bookmarks and quotes are
carried both ways by page first, then by words (`relocateCursor` with `pages`): a share of
the way through the book is another story when one reading missed words the other has.

**Scripts with a headline.** Bengali, Assamese, Hindi, Marathi, Nepali and Sanskrit letters
hang from a line along the top of each word, and Tesseract's page layout took many of their
lines for something other than text and left them out. Its large data files
(`tessdata_best`) switch on the remedy in their own settings
(`pageseg_devanagari_split_strategy`); the small ones used here have none, so
`OcrService.headlines` sets it. On 24 pages of a Bengali book the words read right went from
76% to 94% (and all of them were read, from 81%); on rough, tilted copies of eight pages,
from 56% to 91%. English read beside Bengali is unchanged. The large file, 11 MB and about
six times slower, then read hardly better (94% against 93% on eight pages).

**One language unless the reader adds another** (`defaultOcrLanguages`). Read in Bengali and
English together, a whole Bengali book of 443 pages came out with 938 English words where its
pages have 20: a word Tesseract is unsure of in one language wins in the other. On eight of
its pages, Bengali alone gave none, read more of the words right (93.1% against 91.5%) and
was about twice as fast. So a scan is offered in the book's own language only. Tesseract also
reads most long dashes in these scripts as `_`; `ocrPageText` makes them dashes again.

`OcrJobs` (`ocr_jobs.dart`) keeps each reading in `files/ocr/jobs/<id>/` (what to read,
in which languages, and `pages/<n>.txt` for each page read), so a stop of any kind
(Stop, the app or the phone killed) goes on from the first page without a file. `Ocr.kt`
draws each page with `PdfRenderer` at about 300 dpi (no page larger than 9 million
pixels), makes it grey and reads it with Tesseract (Tesseract4Android, Apache-2.0), in a
data-sync foreground service with Stop in its notification, so a 300-page scan goes on
with the screen off. Since 2.7.0 it reads several pages at once (`engines()`): half the
cores less one (at least one), no more than four, each engine on its own background thread; three on a
phone with under 7.5 GB of memory, two under 5.5 GB, one under 3.5 GB or on a phone
Android calls low on memory. Pages are drawn one at a time, as `PdfRenderer`
allows, and each is let go before it is read. The language data (`tessdata_fast`, one
file per language, pinned to one commit) is downloaded only when a scan in that language
is first read.

When the last page is read, `addOcrBook` makes the book again: what Tesseract read is
given the shape of a PDF's own text and goes through `formats/pdf.dart` like any PDF
(`ocrPdfText` in `ocr.dart`), the result is kept in the book's `ocr.json` and never read
again, and the place moves from the page to the first sentence on it (`scanPageOf`,
`_carryCursor`), so the book reads aloud from the page the reader was on. Its page says
the words may have mistakes. With the book's Contrast up (2.11.0), `Ocr.kt` makes each
grey page clearer the same way before Tesseract reads it (`clearer`): the darkest
hundredth of the page goes toward black and what most of the page is (the paper) toward
white, part way at less than full strength; a page that is nearly all one grey is left
as it is. There is no sharpening.

**Pictures of pages** (2.10.0, `pictures.dart`, `pictures_sheet.dart`, `ImagesPdf.kt`).
Photos or screenshots of a book, picked together (Add books → Pictures of pages, or among
the files picked with Books on this phone), taken in the app (2.11.0: *Take photos*, then
*Take another*), or shared to TomeVoice from a gallery or files, one or many (2.11.0),
become one book. `isPicture` tells them by type or name (JPG, PNG,
WEBP, HEIC/HEIF, BMP, GIF; never a DjVu or an SVG). They are put in the order of their
names, numbers as numbers (page 2 before page 10: `compareNatural`), and the reader names
the book; a lone picture with a name of its own offers it, a camera's name (`IMG_…`,
`PXL_…`, `Screenshot_…`) offers "Pages, 30 Nov 2026". Since 2.11.0 the pages are first
listed in a sheet with a small picture of each, to drag into another order or take out
(never the last one), before the book is made.

*Take photos* (`takePhoto`, `MainActivity.kt`) sends `ACTION_IMAGE_CAPTURE` to the phone's
camera app with an address in the app's cache (`cache/camera`, served by
`ShareProvider.kt`, the only files written through it); the camera app takes the photo,
so TomeVoice declares no `CAMERA` permission (an app that declares it must hold it before
it may even ask the camera app), and CI's check of the Play app bundle fails if the merged
manifest ever does.
Each photo is named by the time it was taken, so the pages sort in that order; the answer
waits in `PendingPicks` (`REQ_CAMERA`) like a file picker's. Pictures shared to the app
arrive through `SEND` and `SEND_MULTIPLE` for `image/*` (§3.10). `ImagesPdf.kt` then binds them into
a PDF with PdfBox-Android, a page each: every picture turned upright by its EXIF
orientation, scaled to no more than 2,800 pixels on its long side (decoded smaller first,
so a 50 MP photo never sits whole in memory), laid on white (a see-through PNG's clear
parts would read as black) and kept as a JPEG on a page sized at 300 pixels to the inch,
the size OCR draws pages at. A picture that cannot be read is left out and named; on
Android 8, which cannot read HEIC (Android reads HEIF only from 9), HEIC photos are named
apart as left out for that reason (found by their `ftyp` brand, else their name). The
PDF is imported like any file: it is a scan, so it opens as its pages, and OCR is offered
at once.

**Kinds of PDF, in practice.** Born-digital text reads cleanly. Scans that come with an
OCR text layer (Internet Archive's "Text PDF") read with the scanner's typos. Legacy-font
Bengali PDFs (Bijoy, SutonnyMJ: not Unicode) extract as Latin gibberish; that is the
file's encoding, and converting it is a job of its own.

**Bengali and Hindi PDFs with Unicode text** (after 2.15.0). A PDF keeps the shapes a
page is drawn with, and in these scripts they are not the letters as typed. ি, ে and ৈ are
drawn before the letter they follow, and the hook of a র্ after the one it comes before, so
গরিব came out as গিরব. And many PDFs (calibre's, for one) say what a plain letter's shape
stands for and nothing of the joined ones, which PDFBox then leaves out: রক্ষা came out as
"র া". `PdfGlyphs.kt` gives each such shape a private-use mark in the PDF's own table (in
memory, never in the file) and hands over what the embedded font calls it
("u0995_u09CD_u09B7"; `glyphs` in the extraction's map). `mendIndicPdf`
(`formats/pdf_indic.dart`), run on the extraction before anything reads it, turns the
names into letters and puts a text that is in drawn order (words beginning with a sign no
word can begin with) in typed order, keeping the line layout, raised runs and gaps in
step. Kalpurush, the font of many such books, has seven used shapes with no name; they
are listed by their number in it. Tried on a 443-page book: 58,006 words, none left
beginning with a sign, none with a shape unread. A font that keeps no names still loses
its joined letters, and OCR is the way to read that PDF.

## 3.4 DOCX

A zip of XML (`formats/office.dart`, which reads ODT the same way). `word/document.xml`
holds the body; `styles.xml` maps style IDs to names, which is how a heading is told from
a paragraph (`Heading1`..`Heading9`), and `footnotes.xml` / `endnotes.xml` hold the notes.

As built:

- **Tracked changes.** The *accepted* document is read: insertions in, deleted text
  (`w:delText`) out. There is no setting to flip it.
- **Comments** live outside the body and are not read.
- **Notes.** Shown after the paragraph that points at them (endnotes at the end), not
  read, their marks shown and not said.
- **Tables.** A table of data is read a row at a time; there is no "row 3, column 2"
  prefix.
- **Fields.** Field codes (`w:instrText`) are skipped, so a field's result text is read,
  not its code.
- **Hidden text** (`w:vanish`) is left out.
- **Text boxes.** A paragraph nested in a text box becomes a block of its own.

**Word 97-2003 `.doc`** (since 2.12.0, `formats/doc.dart`). A pure-Dart reader of the
binary format: the compound file, the FIB, the piece table (cp1252 and UTF-16 pieces).
Headings come from the style sheet's built-in style numbers, so a Word in any language
is read the same, or from outline levels; lists are kept; a table of short cells is read
a row at a time; a field's result is read without its code; the table of contents,
hidden and deleted text, footnotes, headers and footers are left out. Title and author
come from the file's SummaryInformation, only when its code page is known (UTF-16,
UTF-8 or a known single-byte page); else the file's name is the title. Excel,
PowerPoint, password-locked files and Word 95 or older are refused, each saying why; a
`.doc` that is really HTML, RTF or text is read as what it is. Android opens
`application/msword` in TomeVoice.

## 3.5 Other formats

- **MOBI / AZW / AZW3** (`formats/mobi.dart`): PalmDOC-compressed or uncompressed text;
  a KF8 book (AZW3, or the KF8 half of a joint `.mobi`) is rebuilt into its HTML parts
  and opened by its chapters, through the same HTML-to-blocks code as an EPUB; its notes
  are shown, not read. HUFF/CDIC-compressed books and anything encrypted get a clear
  message instead of garbage; a cut-short file says so.
- **FB2** (`formats/fb2.dart`): plain XML, often declared as windows-1251 or KOI8-R; its
  `sequence` gives the series.
- **DjVu** (`formats/djvu.dart`, `formats/bzz.dart`): a scan, read by its hidden text
  layer (the OCR under each page that archive.org's and most other scans carry), where it
  has one. The IFF container is walked in Dart: one page (FORM:DJVU)
  or a bundled book (FORM:DJVM and its DIRM directory, pages in its order, text in a file
  a page includes found too). TXTz, the outline (NAVM), annotations (ANTz, for the
  metadata's title and author) and the directory are BZZ-packed: a ZP-coder, a
  move-to-front list and a Burrows-Wheeler sort, ported from DjVuLibre. A page's zones
  say where its paragraphs and lines are; lines OCR left without paragraphs are told apart
  by the space between them, and lines cut into pieces are joined. The pages then go
  through the PDF path (`bookFromPdfText`, with the zones' boxes as its line layout):
  running heads and page numbers left out, words broken at line ends mended, bookmarks
  made chapters, each block keeping its page. One kept as a file a page ("indirect") is
  still refused with its own message.
- **A DjVu with no text layer** (since 2.12.0, `djvu_scan.dart`; `formats/jb2.dart`,
  `formats/iw44.dart`, `formats/zp.dart`, `formats/bitonal_pdf.dart`). Until then it was
  refused. Now its pages are drawn in Dart on a background isolate: the black-and-white
  layer (JB2, with shared Djbz dictionaries found by INCL), or, for a page kept as a
  photograph, its IW44 wavelets made black and white (a page larger than needed is drawn
  from its coarser wavelets at the smaller size, never whole first). The pages go into a
  1-bit PDF with the DjVu's outline, title and author, which is imported as a scanned PDF
  is (§3.3): its pages at once, OCR from the same sheet when the reader listens. A page
  that fails to draw is left white, so the pages keep their numbers. The book keeps the
  DjVu's own id (the same DjVu is the same book however it is drawn) and says DJVU on the
  shelf and in the reader (`LibraryEntry.drawnFrom`), through OCR too. The decoders are
  ported from DjVuLibre and carry its copyright lines.
- **RTF** (`formats/rtf.dart`): a small tokeniser that keeps the text, paragraph breaks
  and escaped characters, drops font tables, pictures and headers, and shows notes after
  their paragraph without reading them.
- **TXT, Markdown, HTML** (`formats/text.dart`): hard-wrapped lines joined into
  paragraphs, chapters found from their headings, a Project Gutenberg text named by its
  header and read without its header and licence. Markdown's marks are not read, its
  tables are read a row at a time, and fenced code is left out.
- **A TXT book's own chapters** (`TextChapters` in `formats/text.dart`, 1.6.0). TomeVoice
  finds the chapter lines it knows ("Chapter 12", "第12章", "XII") and cuts a long text
  with none into parts of about 4,000 words. A web novel saved as one TXT file often heads
  its chapters some other way ("#12 The Gate"), and was read as one long chapter or as
  parts that start mid-chapter. A plain-text book's page (not Markdown or HTML) has
  **Chapters**: TomeVoice's own finding; lines that start with what the reader types
  (capitals or not), or that a regular expression matches (`^#\d+`); or a chapter every
  so many words, cut where a paragraph ends. A line longer than 100 characters never
  starts a chapter by the reader's rule. Before anything changes, `previewTextChapters` says how many chapters
  the rule makes and their first titles, quickly enough to follow each letter typed; a
  rule that cannot be used (an empty one, a pattern that does not compile) or that
  matches no line leaves the book with TomeVoice's own chapters. The book is then split
  again (`setTextChapters`, `library_store.dart`): the place, bookmarks and quotes are
  carried across by their words (a voice reading it stops first and reads on at the same
  sentence), and the rule is kept on the book's entry (`chapters`
  in `library.json`), so a backup carries it.
- **Encodings.** BOM, then UTF-8, then the rest: a text in an East Asian legacy encoding
  (GBK, Big5, Shift_JIS, EUC-JP/KR) is decoded by Android's own charsets through the app
  (`encoding.dart`), and Windows code pages read as written.

## 3.6 Sentence and word segmentation

Sentence boundaries are not "split on period". The segmenter must survive `Dr. Smith`,
`e.g.`, `U.S.A.`, `3.14`, `Fig. 4`, ellipses, quotes closing after the terminator
(`"Stop!" he said.`), and languages that do not use spaces between words.

As built, it is TomeVoice's own (`segment.dart`), not ICU: lists of abbreviations and of
titles that stand before a name ("Capt. Smith", "Mt. Everest"), decimals kept whole,
the sentence ends of other scripts (the danda, CJK and Arabic stops), and quotes and
brackets closing after a stop. Russian and Ukrainian dialogue is not cut after "!" or
"?" inside it. An ellipsis ends a sentence only when a capital follows and at least four
words came before it (1.5.0): "I... I don't know" is one sentence, not "I..." said alone
and rushed, and a spaced ". . ." is one mark. Books were split again when next opened.

A sentence longer than **280 characters** is split at a clause boundary
(`maxSentenceChars`), because one synthesis call for a 900-character sentence means a
long stall before the first audio and a large buffer to discard on a jump. Chinese and
Japanese words are given their own units, so the highlight and the pause aligner know
where words fall.

## 3.7 Text normalisation for speech

The first design had TomeVoice expand numbers, dates, abbreviations, units and Roman
numerals itself before the voice saw them, with a table of rules. **That was not built.**
Numbers, dates and abbreviations are left to the voice, which reads them in its own
language.

What TomeVoice does change, each change with its source range:

| Kind | What happens | Where |
|---|---|---|
| A footnote's marker | shown, not said | `Sentence.silent` |
| A web address | said as its site ("example dot com"), not letter by letter (on by default) | `speech.dart`, Reading rules |
| A bracketed citation, `[12]`, `[1, 3]` | skipped | `speech.dart` |
| Rows of symbols, `***`, `o0o0o0o` | skipped, if chosen | `skip_presets.dart` |
| Authors' and translators' notes in web novels (`A/N:`, `[TL: …]`) | skipped, if chosen | `skip_presets.dart` |
| A chapter's title said twice | the repeat skipped, if chosen | `skip_presets.dart` |
| A word the reader respelled ("Zorian" as "Zor-ee-an") | said as respelled, for one book or every book | `reading_rules.dart` |
| A line the reader chose not to hear in web novels | left out of the chapter, for one site or every site | `reading_rules.dart` |
| A line the reader chose not to hear in a book (2.11.0), any book, web novels too | passed over by the voice, shown on the page, for one book or every book | `skippedLine` in `reading_rules.dart` |
| A find-and-replace rule with a regular expression (2.11.0) | what it matches said as its replacement, which can put back what the pattern caught (`$1`, `$2`, `${name}`) | `reading_rules.dart` |
| An English title before a name, "Mr. Bennet", "Dr. …", "St. John" (2.9.2) | said in full ("Mister Bennet") by natural voices in English, after the reader's own rules | `sayTitles` in `reading_rules.dart`, `spokenBy` in `neural_voices.dart` |

The titles row exists because espeak-ng, which the natural voices read English through,
took the full stop after "Mr." as a sentence's end and dropped or garbled the name; only
a title followed by a capitalised word is changed, and "St." is "Saint" only when the word
before it is not capitalised ("Main St. Then" stays).

None of these takes anything off the page: the page, the highlight and every saved place
stay as they were. Pronunciation lists can be shared as a file and taken in
(`pronunciation_list.dart`). Homographs (`read`, `lead`, `wind`) are left to the voice
and the reader's own rules ([C-21](09-challenges-and-solutions.md#c-21)).

**Regular-expression rules** (2.11.0). A pronunciation can be a pattern (the *Regular
expression* switch; `"regex": true` in `rules.json`), used in any case and Unicode-aware.
Which rule wins where two would change the same words: what the page and the presets
leave out or say otherwise first; then the patterns, one after another in list order (a
book's own before every book's); then the plain words, longest first. A stretch one rule
has changed is not changed again. Patterns are tried a sentence at a time, never on a
sentence longer than 3,000 characters (a scan's page read as one sentence is said without
them). A pattern cannot be saved when it is longer than 200 characters, is not a valid
pattern, can match nothing at all, or could stall the voice: a repeat inside a repeat
(`(a+)+`), a repeated choice (`(a|b)+`), or more than two unbounded repeats of anything
(`.*`) are refused (`patternProblem`), and one that takes longer than 250 ms over a
sentence is used no more until the app starts again. *Try it* shows what the voice will
say for the held sentence or a typed line, and seven ready-made rules are offered
(`readyMadeRules`: "Ch. 12" as "Chapter 12", Vol. and Lv. the same, "5k" as
"5 thousand", translators' notes in brackets, tildes, "Nooooo" shortened). A shared
pronunciation list carries them under `patterns` (only in its JSON form; plain text has
words alone).

**"Don't read lines like this" in every book** (2.11.0). Holding a line in any book
offers to pass over lines like it in this book or every book (`SkipRule` with `book` or
`books`). A sentence containing the text is passed over, and so is every sentence of a
paragraph of up to 300 characters that contains it (`skippedLine`, applied in the
scheduler's `respell` in `listening_session.dart`). Like the presets, it takes nothing
off the page. A web novel's site rules (`plugin`, or none) still leave such lines out of
its chapters, as before.

## 3.8 Language detection

A book's language comes from its metadata (EPUB `dc:language`) where it has one. It is
often wrong (EPUBs ship `en` on Bengali novels) and TXT, PDF and DOCX carry none, so the
text's script decides wherever it can (`language.dart`): Bengali, Devanagari, Arabic
(and Persian and Urdu by their own letters), Cyrillic, CJK with kana for Japanese, and
more. A Latin-script book keeps its metadata's language. A web novel's language is its
chapters' script, not the site's label.

There is no per-block switching: a book is read in one language's voice, with a
dialogue voice and character voices on top ([05 §5.10](05-tts-controls-spec.md#510-multi-voice-and-language)).

## 3.9 Indexing and caching

After ingestion the book is kept as `books/<id>/parsed.json`, `{"v": <parse version>,
"book": ...}`, beside the original file ([11](11-data-model-and-storage.md)).
Re-opening a book is then a read, not a re-parse. When reading improves enough
(`_parsedVersion` in `library_store.dart`, `pdfParserVersion` for PDFs), stored books are
parsed again from their own file the next time they open, and the place is carried
across by the sentence's words.

**Replacing a book's file** (`book_replace.dart`, 1.6.0). From a book's menu the reader
picks another file of the same book, a corrected edition or a better scan. It is
imported like any file, then takes the old book's place: every saved place in it (the
reading place, quotes, bookmarks, journal entries) is found again in the new text by
its sentence (`followSentence`: the same words, the copy nearest to as far through the
book; a changed sentence by its nearest unchanged neighbour; failing both, as far
through the new book as it was through the old), and the book's voices, reading rules
and shelf move with it, and so do a name the reader gave it and its PDF columns (2.11.0).
The old file is removed. Picking the very same file changes nothing.

**Renaming a book** (2.11.0, `renameBook` in `book_actions.dart` and
`library_store.dart`). From its menu or its page. The name is kept in the book's
`library.json` entry as its `title`, with the book's own title kept aside as `ownTitle`;
the file is not changed. The reader, the lock-screen player, widgets, search, sorting and
an audio file saved from it go by the name (`loadLayout` gives the layout the new
title). Importing the book again, reading it by OCR or replacing its file keeps the name
(`namedAs`), and *Back to the book's own title* undoes it.

Not built from the first design: a full-text search index (search runs over the reading
layout on a background isolate instead) and a separate alignment map on disk.

## 3.10 Web pages, web novels, catalogues and imports

**Web novels.** Sources are LNReader plugins run in QuickJS ([ADR-019](10-decisions-adr.md#adr-019)).
A chapter arrives as the site's HTML and becomes a section through the same HTML-to-blocks
code as an EPUB (`formats/web.dart`), with site furniture dropped: "Read the latest
chapters at…" watermarks, translator and editor credits, Previous/Next links, rows of
dashes. A web novel is a book whose sections are its chapters. The reader lays out a
window of them (up to ten downloaded chapters before the place and thirty from it,
`webWindow`), joins the next ones on as the voice reaches the end, and fetches three
ahead (`web_reader.dart`). Chapters are kept by their address on the site, so a site
that re-files its list does not move downloads, places or quotes.

**Shared links and words** (`shared_text.dart`, `article.dart`). A link shared from a
browser, or pasted, becomes an article: the page read the forgiving way a browser reads
it (`html_tree.dart`), its menus, ads and comments left out, then made into an HTML
document the documents package reads like any book, on the Articles shelf (never a secret
one). A Wikipedia page is kept whole without its lists of sources. An article's id is its
address, so the same link again opens it at once, without the network. A link to a book
file is downloaded and imported as that file. A link to a novel on the site of an
installed web-novel source opens the novel's page there instead of an article
(`novel_link.dart`, 2.2.0). Any other words become a book named from their first line,
its id the hash of its words, so the same words again open the same book. Shared links
and words are taken one at a time.

**Shared files.** Open with and Share land on `OpenActivity`; `MainActivity.kt` copies
each file in and tells Dart of them together (the `openFiles` event, and `pendingOpen` for
a share that started the app). Since 2.11.0 pictures can be shared too, one (`SEND`) or
several (`SEND_MULTIPLE`) for `image/*` (the filter is written by
`tools/prepare_android.py`; it is not offered for Open with): they become one book of
pages, through the pages sheet (§3.3). If some of several cannot be copied, that is
said. A lone file shared as `application/octet-stream` (a HEIC photo from the Files app)
is taken too, and looked at by its first bytes before anything else (`sortUntyped` in
`pictures.dart`): a picture joins the pictures of pages, a book goes on as one, and
anything else is turned away with a plain word.

**The paste sheet** (`paste_sheet.dart`, 2.10.0). Add books → Paste a link or text opens
a box first, so a link with a word too many or a passage with a line to drop can be put
right before it goes in. A copied link is already in the box; copied words go in with
Paste. The note under the box says what the words will become: a link (Open reads the
page), or words (Add as book). The clipboard is read through the platform, words and
HTML both, so words copied from a web page or a document keep their headings, bold and
lists: while the box still holds exactly what was copied, the HTML goes in as an `.html`
book (`pastedPage`, which wraps a fragment in a page of its own and keeps only HTML that
has such tags); once changed, the words go in as plain `.txt`. A copy longer than 20,000
characters (`pasteEditLimit`) is shown, not put in the box, and goes in as it is.

**Highlights from other apps** (`highlight_import.dart`, `import_screen.dart`, 2.9.0 and
2.9.2). Add books → From Kindle, Play Books, Kobo… says what each shop and app lets out
and how (a shop's locked `.acsm` licence is explained, never unlocked), and takes
highlights and notes from:

| Source | File | Reader |
|---|---|---|
| Kindle | `My Clippings.txt` (notes joined to their highlight, bookmarks left out, a highlight made again kept once, its longest) | `parseKindleClippings` |
| KOReader | a book's `metadata.….lua` from its `.sdr` folder | `parseKoreaderSidecar` |
| Kobo e-reader | `KoboReader.sqlite` | `readKoboDatabase` |
| kobo.com | Export annotations, `.txt` or `.md`; read forgivingly, as Kobo publishes no layout | `parseHighlightsText` |
| Google Play Books | a book's Notes Doc, downloaded as `.docx` or Markdown | `parsePlayBooksNotes` |
| Libby | Export Reading Data, `.json`, or its Highlights `.csv` | `parseLibbyJourney`, `parseHighlightsCsv` |
| Any spreadsheet | a `.csv` with a column of highlighted words (Readwise's export works) | `parseHighlightsCsv` |

A highlight carries only its words and its book's title and author, so `importHighlights`
finds the library book by title (a subtitle aside, the author's surname when both name
one), then the sentence its first words are in (all of them, else the first 80 letters,
else the first 30), and keeps it there as a quote with its note. One whose book is not in
the library, or whose words that edition does not have, is counted and left out; one kept
already is not added twice; nothing is guessed. A file that names no book is asked to be
renamed to the book's title.

**Catalogues** (`opds.dart`, `opds2.dart`, `catalogues_screen.dart`). OPDS 1.2 feeds,
searched through OpenSearch, and OPDS 2 (JSON) feeds, searched through their URI
template; the client reads a feed as OPDS 2 when the server calls it JSON or it reads as
JSON, and both become the same feeds and entries. Project Gutenberg (its OPDS 2 catalogue
at `https://www.gutenberg.org/opds/`, its older Atom one read when that cannot be) and
Standard Ebooks are built in; a Calibre content server on the same network, or any other
OPDS catalogue, can be added. Add a catalogue tries the address first and says plainly
when it is a web page, not a catalogue, or when the catalogue is down (2.5.0). A book
downloaded from one is imported like any file.

**Sources that offer whole books** (`book_source_screen.dart`, 2.5.0). A web-novel source
can offer a book's EPUB or PDF instead of chapters; it is downloaded into the library and
imported like any file, with the reader's sign-in to the site kept for that source. The
Google Play build does not open such sources.

**NovelDokusha import.** Settings → Library → Import from NovelDokusha takes the zip
that NovelDokusha's own Settings → Backup writes.

- `NovelDokushaImport.kt` unpacks its Room database (`database.sqlite3`, tables `Book`,
  `Chapter`, `ChapterBody`) into the cache and reads the books in its library
  (`inLibrary = 1`): title, address, cover, description and last chapter read; each
  book's chapters in order, with their read marks; and each downloaded chapter's text. It
  writes them as JSON lines, one book's list and one chapter's text at a time, so neither
  side holds the whole library in memory.
- `noveldokusha_import.dart` matches each novel to an installed or listed source by its
  site's host and rewrites its addresses the way that plugin writes its paths, so the
  next check for new chapters finds them. Downloaded chapters (plain paragraphs separated
  by blank lines) become HTML paragraphs and are kept, readable offline at once. The
  place is the last chapter read, else the first unread one.
- NovelDokusha's local books (EPUBs imported into it, `local://`) come back as EPUBs made
  from the chapter text in the backup.

Its limits:

- Only the chapter is carried, not the place inside it.
- Read marks only choose the place; they do not become TomeVoice's read marks.
- Pictures in chapter text are left out.
- A novel whose site no source list knows is still imported and reads from the chapters
  that came with it, but gets no new chapters; the import names such novels, and
  "Move to another source" on the novel's page can join one to a source later.
- A database that unpacks to more than 2 GB, or would leave less than 256 MB free, is
  refused.

NovelDokusha (GPL-3.0, unmaintained) hard-codes 26 Kotlin scrapers, one per site; half
of its English sites were dead or hijacked by October 2026. That is why TomeVoice's own
sources are LNReader plugins, which their community keeps working
([ADR-019](10-decisions-adr.md#adr-019)).

## 3.11 Comics (2.12.0)

CBZ, CBR, CBT and CB7, in TomeVoice's own comic reader (`formats/comic.dart`,
`comic_archive.dart`, `comic_reader.dart`, `ComicArchive.kt`, `ComicOcr.kt`). A comic's
words are its pictures', so it is never refused for having no text, and it is not read
into blocks and sentences like a book ([ADR-030](10-decisions-adr.md#adr-030)).

**Import.** Known by its bytes (§3.1), whatever it is called: a zip or a tar is read in
place, by its central directory or its headers, a page inflated only when it is wanted.
RAR and 7-Zip are repacked on the phone into a CBZ that stores each page as it is
(`ComicArchive.kt`, with libarchive through libarchive-android: libarchive's own RAR
readers, not RARLAB's UnRAR, whose licence is not GPL-compatible); a password-protected,
damaged or many-part archive says so, and a repack is refused up front without room for
it. The comic is moved into its book's folder as `source.cbz` or `source.cbt`, through a
`.part` name. Pages go in the natural order of their names ("page 2" before "page 10");
`__MACOSX`, hidden files and `Thumbs.db` are passed over. A `ComicInfo.xml` gives the
title (as "Series 3: Title"), series, number, writer, language, whether it reads right to
left (manga) and whether it is a long strip (webtoon). The first page is the cover. What
the comic says of itself and each page's size are kept beside it as `comic.json`.

**The reader.** Pages one at a time (fit the page or its width, pinch and double-tap
zoom as a PDF's page does, swipe or tap a side), right to left for manga, or one long
strip for a webtoon (by itself when the pages are tall); a page slider; the place a page,
kept as any book's, with its progress on the shelf. How it is shown is kept per book in
`comic_view.json`. Pages are decoded off the UI thread at the screen's size, capped in
pixels. A comic's page says how many pages it has, not a chapter list, and offers no AI
memory, Save as audio, Find a passage or Replace the file.

**Read aloud by OCR.** Listen reads a page's words with Tesseract on the phone, the page
shown and the next ahead (`ComicOcr.kt`, called through `ReadingCore`, so it goes on with
the screen off and the activity gone): grey, at about 1,200 pixels wide, in Tesseract's
own layout mode, in bands of a few million pixels (a strip can be 20,000 pixels tall), at
the usual thread priority. A page not read in 60 seconds is given up with a message,
never waited on. The lines are gathered into balloons and said in a simple order: **rows
from the top of the page, each row left to right (right to left for manga)**
(`comicBalloons`). No bubble detector runs, and lettering Tesseract cannot read is passed
over. The voice is the book's, through the reading scheduler; the page follows it, the
balloon being read is outlined, a strip scrolls the balloon to a third of the way down
the screen, and "Back to reading" brings the voice's page back after the reader moves
away. What OCR read is kept per page in the book's folder
(`comic_ocr/<languages>/<page>.json`), so a page is read once.

**Not built:** speech bubbles found by a detector and read in panel order, a guided view
that pans and zooms to each bubble, sound effects as a setting, a narrator's voice for
caption boxes, Japanese, Korean and Chinese lettering, a folder of pictures or a
fixed-layout EPUB/KEPUB as a comic, and a Mihon/Tachiyomi downloads folder. The owner's
decisions on these are in
[12](12-roadmap-and-milestones.md#comics-what-is-built-and-what-the-owner-decided).

## 3.12 Audiobooks the reader has (2.12.0)

Not a document: an audiobook is played, not read (`audiobook.dart`, `audio_tags.dart`,
`audiobook_player.dart`, `audiobook_screen.dart`, `AudiobookPlayer.kt`). It is described
here because it comes in by the same ways as a book.

- **Ways in:** Books on this phone, Share (one file or several) and Open with (an M4B
  only: TomeVoice is no music player), and **An audiobook folder** in Add books. MP3,
  M4B, M4A, OPUS, OGG and AAC.
- **One book or several.** Files brought in together are one audiobook when they share an
  album (or have none to tell them apart); an M4B is a book by itself unless it shares its
  album with others. Tracks go in the order their disc and track tags give, else the
  natural order of their names.
- **Tags and chapters, read in Dart** (`audio_tags.dart`, on an isolate): ID3v2.2 to 2.4
  with `CHAP` frames; MP4 iTunes items, Nero `chpl` and a QuickTime chapter track; Ogg
  comments with `CHAPTERnnn`. With none, a chapter a file. The cover is the embedded
  picture, else `cover.jpg` or `folder.jpg`; a photo picked with the files is a cover only
  when it looks like one, and is otherwise imported as usual.
- **Copying in.** Into `tracks-new/`, which takes the place of `tracks/` only once every
  file is in, with progress by bytes; a check before copying keeps 200 MB free, and
  running out of room removes the partial copy and says so in plain words.
- **Played** by Android's own `MediaPlayer` ([07 §7.2](07-platform-android.md#72-background-playback)),
  not by the voice pipeline: there is no text, no word timing and no Contract B here.

How it is kept, and why backups name it but leave its audio out, is in
[11](11-data-model-and-storage.md) and [ADR-031](10-decisions-adr.md#adr-031).

## 3.13 Hyphenation, where text is laid out only (2.15.0)

With Justify text on, a body paragraph in a book whose language has patterns is set with
soft hyphens (U+00AD) where its words may break; the book's text, its units and offsets,
and what the voice is given never change ([ADR-036](10-decisions-adr.md#adr-036)).

- **Break points** come from Liang's algorithm (`hyphenation.dart`) with TeX's hyph-utf8
  patterns in `assets/hyphenation/`, loaded once per book language, lazily. Cached per word
  (20,000) and per paragraph (400).
- **Which words:** six letters or more; never a paragraph's last word, a capitalised word
  (names), a token with digits or a hyphen of its own, or one that looks like an address;
  only letters the patterns know; left-to-right books only. In pages, no more than two
  hyphenated lines in a row: the third's soft hyphen is taken out and the paragraph set
  again (at most four rounds).
- **Offsets.** `Hyphenated` maps between the book's offsets and the set text's by binary
  search. In pages, `_Laid.toPainter` and `toText` carry the sentence and word washes,
  saved quotes (washed and underlined), page starts, long-press places and TalkBack's text
  (soft hyphens taken out). In the scrolling page, `BlockText` maps its wash runs into the
  set text and long-press places back.
- **The hyphen is drawn by the reader.** Flutter 3.47 breaks a line at a soft hyphen but
  draws nothing there, so each line that ends at one is found with `getBoxesForSelection`
  and a "-" painted at its end in the text's type; justified lines are set a hyphen's width
  narrower, so the hyphen hangs just past the edge. `hyphenation_test.dart` fails when
  CI's Flutter starts drawing it (3.50's `Hyphens.manual`), the moment to change over.
- **Languages:** English (US, and GB for en-GB/AU/NZ/IE/IN/ZA), French, Spanish, Italian,
  Portuguese, Dutch. Russian is left out (its patterns are LPPL 1.2 only, not GPL
  compatible), German for its size (272 KB; `tools/hyphen_patterns.py` adds it). Licences
  in [06 §6.10](06-voice-catalog-and-licensing.md#610-hyphenation-patterns-2150).
