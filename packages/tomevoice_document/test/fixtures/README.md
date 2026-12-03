# Test fixtures

Small real files that `test/djvu_test.dart`, `test/djvu_scan_test.dart` and
`test/doc_test.dart` read (and `app/test/djvu_import_test.dart`, which imports the first
and `game-of-comedy-p8-scan.djvu` as the app does). Everything else those tests read is
built in the test, by `test/djvu_fixture.dart` and `test/doc_test.dart`.

## DjVu

| File | Size | What it is | Origin | Licence |
|---|---|---|---|---|
| `game-of-comedy.djvu` | 49 KB | *A Game of Comedy: A Dramatic Sketch in One Act, from the French* (Boston: Walter H. Baker, 1902), by Sherwin Lawrence Cook, all 20 pages of the scan: a bundled DjVu (FORM:DJVM) of 20 pages, each holding only its INFO chunk and its text layer (TXTz, ABBYY's OCR with column, region, paragraph, line and word zones), byte for byte as archive.org served them on 18 November 2026. The pictures (Sjbz, FG44, BG44) and the encoder's note (CIDa) are left out, and the DIRM directory, which lists the files, was written again for what is left, with the pages' own ids, by `bundle` in `test/djvu_fixture.dart` | Internet Archive, Library of Congress collection: https://archive.org/details/gameofcomedydram00cook (`gameofcomedydram00cook.djvu`) | Public domain in the United States: published there in 1902 (works published before 1930 are). The Library of Congress "is unaware of any copyright restrictions for this item" |
| `game-of-comedy-p8.djvu` | 3 KB | Page 8 of the same scan as a one-page DjVu (FORM:DJVU): its INFO and TXTz chunks, byte for byte, and nothing else | As above | As above |
| `game-of-comedy-p8-scan.djvu` | 30 KB | Page 8 of the same scan whole, as a one-page DjVu (FORM:DJVU): all its chunks byte for byte (INFO, CIDa, the black-and-white layer Sjbz, the colour layers FG44 and BG44, the text layer TXTz), for drawing a page with no text layer for OCR (the tests take the TXTz out to make one) | As above | As above |

All three were cut from the archive.org file (609 KB) by a script (not kept) that copied
those chunks and nothing else. The scan has no outline (NAVM) and no metadata; the tests
build those.

## Word 97-2003 (.doc)

Two real .doc files (made by a word processor, not by a test), unchanged but for their names, from Apache POI's
test files (https://github.com/apache/poi/tree/trunk/test-data/document), as its trunk
had them on 3 December 2026.

| File | Size | What it is | Origin | Licence |
|---|---|---|---|---|
| `poi-sample-word-document.doc` | 32 KB | "Sample Word Document": a Title, headings at levels 1 to 3, a table with a table in it, two HYPERLINK fields and two REF fields (cross-references to bookmarks), a paragraph in another style | Apache POI, `test-data/document/Bug51686.doc` | Apache License 2.0 (Apache POI's test data) |
| `poi-tracked-changes.doc` | 75 KB | "Power Tools for Smart Litigators": numbered and bulleted lists, and changes tracked by several authors (words put in, and words taken out that are not to be read) | Apache POI, `test-data/document/MarkAuthorsTable.doc` | Apache License 2.0 (Apache POI's test data) |
