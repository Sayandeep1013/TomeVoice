// Word 97-2003 (.doc), lib/src/formats/doc.dart: documents made here, as
// Word lays them out ([MS-CFB], [MS-DOC]): a compound file of streams,
// its WordDocument stream's text in pieces (a byte a character or two),
// the paragraphs' styles and properties, the fields; and two real ones,
// made by a word processor (test/fixtures/README.md).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

// ------------------------------------------------------------ compound file

const _end = 0xFFFFFFFE, _free = 0xFFFFFFFF, _fatSector = 0xFFFFFFFD;

void _u16(BytesBuilder b, int v) => b.add([v & 0xFF, (v >> 8) & 0xFF]);
void _u32(BytesBuilder b, int v) => b.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);

Uint8List _le32(int v) => Uint8List.fromList([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);

/// A compound file (version 3: 512-byte sectors) holding [streams] at its
/// top: those under 4096 bytes in the mini stream, as Word keeps them.
Uint8List compoundFile(Map<String, List<int>> streams) {
  const ss = 512, mini = 64;
  final names = streams.keys.toList();
  final sectors = <Uint8List>[];
  final fat = <int>[];

  int chain(List<int> data, int size) {
    if (data.isEmpty) return _end;
    final first = sectors.length;
    final n = (data.length + size - 1) ~/ size;
    for (var i = 0; i < n; i++) {
      final s = Uint8List(ss);
      final from = i * size;
      s.setRange(0, (data.length - from).clamp(0, size), data.sublist(from));
      sectors.add(s);
      fat.add(i == n - 1 ? _end : first + i + 1);
    }
    return first;
  }

  // The mini stream and its FAT.
  final miniStream = BytesBuilder();
  final miniFat = <int>[];
  final starts = <String, int>{};
  for (final name in names) {
    final data = streams[name]!;
    if (data.length >= 4096 || data.isEmpty) continue;
    final first = miniStream.length ~/ mini;
    final n = (data.length + mini - 1) ~/ mini;
    miniStream.add(data);
    miniStream.add(Uint8List(n * mini - data.length));
    for (var i = 0; i < n; i++) {
      miniFat.add(i == n - 1 ? _end : first + i + 1);
    }
    starts[name] = first;
  }
  for (final name in names) {
    final data = streams[name]!;
    if (data.length >= 4096) starts[name] = chain(data, ss);
  }
  final miniBytes = miniStream.takeBytes();
  final rootStart = chain(miniBytes, ss);
  final miniFatBytes = BytesBuilder();
  for (final v in miniFat) {
    _u32(miniFatBytes, v);
  }
  final miniFatData = miniFatBytes.takeBytes();
  final miniFatStart = chain(miniFatData, ss);

  // The directory: the root, then each stream, each the right sibling of
  // the one before (a tree all on one side, which a reader must take).
  final dir = BytesBuilder();
  void entry(String name, int type, int right, int child, int start, int size) {
    final e = Uint8List(128);
    final units = name.codeUnits;
    for (var i = 0; i < units.length; i++) {
      e[2 * i] = units[i] & 0xFF;
      e[2 * i + 1] = units[i] >> 8;
    }
    final d = ByteData.sublistView(e);
    d.setUint16(64, name.isEmpty ? 0 : 2 * (units.length + 1), Endian.little);
    d.setUint8(66, type);
    d.setUint8(67, 1);
    d.setUint32(68, _free, Endian.little);
    d.setUint32(72, right, Endian.little);
    d.setUint32(76, child, Endian.little);
    d.setUint32(116, start, Endian.little);
    d.setUint32(120, size, Endian.little);
    dir.add(e);
  }

  entry('Root Entry', 5, _free, names.isEmpty ? _free : 1, miniBytes.isEmpty ? _end : rootStart, miniBytes.length);
  for (var i = 0; i < names.length; i++) {
    final data = streams[names[i]]!;
    entry(names[i], 2, i == names.length - 1 ? _free : i + 2, _free, starts[names[i]] ?? _end, data.length);
  }
  while (dir.length % ss != 0) {
    entry('', 0, _free, _free, 0, 0);
  }
  final dirStart = chain(dir.takeBytes(), ss);

  // The FAT, in sectors of its own after the rest.
  var fatSectors = 1;
  while ((sectors.length + fatSectors) > fatSectors * (ss ~/ 4)) {
    fatSectors++;
  }
  final fatStart = sectors.length;
  for (var i = 0; i < fatSectors; i++) {
    fat.add(_fatSector);
  }
  while (fat.length < fatSectors * (ss ~/ 4)) {
    fat.add(_free);
  }
  for (var i = 0; i < fatSectors; i++) {
    final s = BytesBuilder();
    for (var k = 0; k < ss ~/ 4; k++) {
      _u32(s, fat[i * (ss ~/ 4) + k]);
    }
    sectors.add(s.takeBytes());
  }

  final header = ByteData(512);
  const magic = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];
  for (var i = 0; i < 8; i++) {
    header.setUint8(i, magic[i]);
  }
  header
    ..setUint16(0x18, 0x3E, Endian.little)
    ..setUint16(0x1A, 3, Endian.little)
    ..setUint16(0x1C, 0xFFFE, Endian.little)
    ..setUint16(0x1E, 9, Endian.little)
    ..setUint16(0x20, 6, Endian.little)
    ..setUint32(0x2C, fatSectors, Endian.little)
    ..setUint32(0x30, dirStart, Endian.little)
    ..setUint32(0x38, 4096, Endian.little)
    ..setUint32(0x3C, miniFatData.isEmpty ? _end : miniFatStart, Endian.little)
    ..setUint32(0x40, (miniFatData.length + ss - 1) ~/ ss, Endian.little)
    ..setUint32(0x44, _end, Endian.little)
    ..setUint32(0x48, 0, Endian.little);
  for (var i = 0; i < 109; i++) {
    header.setUint32(0x4C + 4 * i, i < fatSectors ? fatStart + i : _free, Endian.little);
  }
  final out = BytesBuilder()..add(header.buffer.asUint8List());
  sectors.forEach(out.add);
  return out.takeBytes();
}

// ------------------------------------------------------------ Word document

/// A paragraph for [wordDocument]: its text (with its end: "\r", or "\x07"
/// for a table cell's), its style (by its index in [styles]) and its
/// property changes; [unicode] puts it in a piece of two bytes a character.
class Para {
  Para(this.text, {this.style = 0, this.sprms = const [], this.unicode = false, this.hidden = const []});
  final String text;
  final int style;
  final List<int> sprms;
  final bool unicode;

  /// Words of [text] marked deleted (changes tracked).
  final List<String> hidden;
}

/// A style of the style sheet: its built-in number (0xFFE for one of the
/// document's own) and its name.
typedef Style = ({int sti, String name});

const _styles = <Style>[
  (sti: 0, name: 'Normal'),
  (sti: 1, name: 'heading 1'),
  // A German Word's names: the built-in number is what says.
  (sti: 2, name: 'Überschrift 2'),
  (sti: 19, name: 'toc 1'),
  (sti: 0xFFE, name: 'heading 3'),
];

// Paragraph property changes.
const _inTable = [0x16, 0x24, 1];
const _rowEnd = [0x16, 0x24, 1, 0x17, 0x24, 1];
const _listItem = [0x0B, 0x46, 1, 0];
List<int> _outline(int level) => [0x40, 0x26, level];

/// A Word 97 document of [paras], then [footnotes] (text after the main
/// text, which is not read), with [title] and [author] in its summary.
Uint8List wordDocument(
  List<Para> paras, {
  List<Para> footnotes = const [],
  String? title,
  String? author,
  int nFib = 0xC1,
  int ident = 0xA5EC,
  int flags = 0x0200,
  List<Style> styles = _styles,
  Map<String, List<int>> extra = const {},
}) {
  final word = BytesBuilder();
  const fibSize = 154 + 93 * 8;
  word.add(Uint8List(1024)); // the FIB, written last
  // The pieces: each run of paragraphs alike in width, at its place in the
  // stream.
  final pieces = <({int cp, int length, int fc, bool compressed})>[];
  final ends = <({int from, int to, Para para})>[];
  final hiddenRuns = <(int, int)>[];
  var cp = 0;
  final all = [...paras, ...footnotes];
  for (var i = 0; i < all.length; i++) {
    final p = all[i];
    final width = p.unicode ? 2 : 1;
    final from = word.length;
    final bytes = p.unicode ? [for (final c in p.text.codeUnits) ...[c & 0xFF, c >> 8]] : latin1.encode(p.text);
    word.add(bytes);
    if (pieces.isNotEmpty && pieces.last.compressed == !p.unicode && pieces.last.fc + pieces.last.length * width == from) {
      final last = pieces.removeLast();
      pieces.add((cp: last.cp, length: last.length + p.text.length, fc: last.fc, compressed: last.compressed));
    } else {
      pieces.add((cp: cp, length: p.text.length, fc: from, compressed: !p.unicode));
    }
    for (final h in p.hidden) {
      final at = p.text.indexOf(h);
      hiddenRuns.add((from + at * width, from + (at + h.length) * width));
    }
    ends.add((from: from, to: word.length, para: p));
    cp += p.text.length;
    if (i < all.length - 1 && all[i + 1].unicode != p.unicode) {
      // A gap between pieces, as Word leaves.
      word.add(Uint8List(6));
    }
  }
  final ccpText = paras.fold<int>(0, (n, p) => n + p.text.length);

  // Paragraph properties: pages (FKPs) of runs, one a paragraph, a gap
  // between them a run of none; eight runs a page.
  void pad(int to) => word.add(Uint8List(to - word.length));
  pad((word.length + 511) ~/ 512 * 512);
  final papPages = <(int, int)>[];
  final allRuns = <({int from, int to, List<int>? papx})>[];
  for (final e in ends) {
    if (allRuns.isNotEmpty && allRuns.last.to < e.from) allRuns.add((from: allRuns.last.to, to: e.from, papx: null));
    allRuns.add((from: e.from, to: e.to, papx: [e.para.style & 0xFF, e.para.style >> 8, ...e.para.sprms]));
  }
  for (var first = 0; first < allRuns.length; first += 8) {
    final runs = allRuns.sublist(first, first + 8 > allRuns.length ? allRuns.length : first + 8);
    papPages.add((runs.first.from, word.length ~/ 512));
    final page = Uint8List(512);
    final d = ByteData.sublistView(page);
    final crun = runs.length;
    for (var i = 0; i < crun; i++) {
      d.setUint32(4 * i, runs[i].from, Endian.little);
    }
    d.setUint32(4 * crun, runs.last.to, Endian.little);
    var top = 511;
    for (var i = 0; i < crun; i++) {
      final papx = runs[i].papx;
      if (papx == null) continue;
      final stored = papx.length.isOdd ? [(papx.length + 1) ~/ 2, ...papx] : [0, papx.length ~/ 2, ...papx];
      top = (top - stored.length) & ~1;
      page.setRange(top, top + stored.length, stored);
      page[4 * (crun + 1) + 13 * i] = top ~/ 2;
    }
    page[511] = crun;
    word.add(page);
  }

  // Character properties: the deleted words, the rest none.
  final chpPage = word.length ~/ 512;
  final textFrom = 1024, textTo = ends.last.to;
  {
    final bounds = <int>{textFrom, textTo};
    for (final (a, b) in hiddenRuns) {
      bounds.addAll([a, b]);
    }
    final sorted = bounds.toList()..sort();
    final page = Uint8List(512);
    final d = ByteData.sublistView(page);
    final crun = sorted.length - 1;
    for (var i = 0; i < sorted.length; i++) {
      d.setUint32(4 * i, sorted[i], Endian.little);
    }
    const chpx = [3, 0x00, 0x08, 1]; // sprmCFRMarkDel on
    page.setRange(500, 504, chpx);
    for (var i = 0; i < crun; i++) {
      final hidden = hiddenRuns.any((r) => r.$1 == sorted[i]);
      page[4 * (crun + 1) + i] = hidden ? 250 : 0;
    }
    page[511] = crun;
    word.add(page);
  }

  // The table stream: the style sheet, the bin tables, the piece table.
  final table = BytesBuilder();
  final stshFc = table.length;
  _u16(table, 18);
  _u16(table, styles.length);
  _u16(table, 10);
  table.add(Uint8List(14));
  for (var i = 0; i < styles.length; i++) {
    final s = styles[i];
    final std = BytesBuilder();
    _u16(std, s.sti);
    _u16(std, 1); // a paragraph style
    _u16(std, 0);
    _u16(std, 0);
    _u16(std, 0);
    _u16(std, s.name.length);
    for (final c in s.name.codeUnits) {
      _u16(std, c);
    }
    _u16(std, 0);
    final bytes = std.takeBytes();
    _u16(table, bytes.length);
    table.add(bytes);
  }
  final stshLcb = table.length - stshFc;

  ({int fc, int lcb}) bte(List<(int, int)> pages) {
    final fc = table.length;
    for (final (from, _) in pages) {
      _u32(table, from);
    }
    _u32(table, textTo);
    for (final (_, page) in pages) {
      _u32(table, page);
    }
    return (fc: fc, lcb: table.length - fc);
  }

  final chpBte = bte([(textFrom, chpPage)]);
  final papBte = bte(papPages);

  final clxFc = table.length;
  table.addByte(0x01); // a Prc, which is passed over
  _u16(table, 3);
  table.add([0x00, 0x08, 0x00]);
  table.addByte(0x02);
  final plc = BytesBuilder();
  for (final p in pieces) {
    _u32(plc, p.cp);
  }
  _u32(plc, pieces.last.cp + pieces.last.length);
  for (final p in pieces) {
    _u16(plc, 0);
    _u32(plc, p.compressed ? (p.fc * 2) | 0x40000000 : p.fc);
    _u16(plc, 0);
  }
  final plcBytes = plc.takeBytes();
  _u32(table, plcBytes.length);
  table.add(plcBytes);
  final clxLcb = table.length - clxFc;

  // The FIB.
  final wordBytes = word.takeBytes();
  final fib = ByteData.sublistView(wordBytes, 0, fibSize);
  fib
    ..setUint16(0, ident, Endian.little)
    ..setUint16(2, nFib, Endian.little)
    ..setUint16(0x0A, flags, Endian.little)
    ..setUint16(32, 14, Endian.little)
    ..setUint16(62, 22, Endian.little)
    ..setInt32(64 + 12, ccpText, Endian.little)
    ..setInt32(64 + 16, cp - ccpText, Endian.little)
    ..setUint16(152, 93, Endian.little);
  void pair(int index, int fc, int lcb) {
    fib.setUint32(154 + 8 * index, fc, Endian.little);
    fib.setUint32(154 + 8 * index + 4, lcb, Endian.little);
  }

  pair(1, stshFc, stshLcb);
  pair(12, chpBte.fc, chpBte.lcb);
  pair(13, papBte.fc, papBte.lcb);
  pair(33, clxFc, clxLcb);

  return compoundFile({
    'WordDocument': wordBytes,
    flags & 0x0200 != 0 ? '1Table' : '0Table': table.takeBytes(),
    if (title != null || author != null) '\u0005SummaryInformation': summary(title: title, author: author),
    ...extra,
  });
}

/// A SummaryInformation property set: its code page, title and author.
Uint8List summary({String? title, String? author, int codepage = 1252}) {
  final props = <(int, List<int>)>[
    (1, [2, 0, 0, 0, codepage & 0xFF, codepage >> 8, 0, 0]),
    if (title != null) (2, _lpstr(title, codepage)),
    if (author != null) (4, _lpstr(author, codepage)),
  ];
  final section = BytesBuilder();
  var at = 8 + 8 * props.length;
  final offsets = <int>[];
  for (final (_, data) in props) {
    offsets.add(at);
    at += data.length;
  }
  _u32(section, at);
  _u32(section, props.length);
  for (var i = 0; i < props.length; i++) {
    _u32(section, props[i].$1);
    _u32(section, offsets[i]);
  }
  for (final (_, data) in props) {
    section.add(data);
  }
  final out = BytesBuilder();
  _u16(out, 0xFFFE);
  _u16(out, 0);
  _u32(out, 0x00020006);
  out.add(Uint8List(16));
  _u32(out, 1);
  out.add(Uint8List(16)); // FMTID_SummaryInformation, not checked
  _u32(out, 48);
  out.add(section.takeBytes());
  return out.takeBytes();
}

List<int> _lpstr(String s, int codepage) {
  final bytes = codepage == 1200
      ? [for (final c in '$s\u0000'.codeUnits) ...[c & 0xFF, c >> 8]]
      : [...latin1.encode(s), 0];
  final padded = [...bytes, ...List.filled((4 - bytes.length % 4) % 4, 0)];
  return [0x1E, 0, 0, 0, ..._le32(bytes.length), ...padded];
}

List<String> _texts(Book book) => [
      for (final s in book.sections)
        for (final b in s.blocks) b.text,
    ];

// cp1252's curly quotes, as Word keeps them in a piece of a byte each.
final _open = String.fromCharCode(0x93), _close = String.fromCharCode(0x94);

void main() {
  group('a Word 97-2003 document', () {
    final novel = wordDocument(
      [
        Para('Contents\r'),
        // A table of contents: a field whose result is its lines.
        Para('\x13 TOC \\o "1-3" \\h \x14Chapter One\t1\r', style: 3),
        Para('Chapter Two\t4\x15\r', style: 3),
        Para('Chapter One\r', style: 1),
        Para('The keeper said ${_open}good night$_close and climbed the stairs.\r'),
        Para('He read \x13 HYPERLINK "http://example.com/" \x14the logbook\x15 by the lamp, '
            'and the date was \x13 DATE \\@ "d MMMM" \x14ninth of May\x15.\r'),
        Para('The gulls were quiet tonight SECRET WORDS and the sea calm.\r', hidden: ['SECRET WORDS ']),
        Para('Light the lamp\r', sprms: _listItem),
        Para('Trim the wick\r', sprms: _listItem),
        // A table of data: a row read as one.
        Para('Night\x07', sprms: _inTable),
        Para('Wind\x07', sprms: _inTable),
        Para('\x07', sprms: _rowEnd),
        Para('Monday\x07', sprms: _inTable),
        Para('Calm\x07', sprms: _inTable),
        Para('\x07', sprms: _rowEnd),
        Para('A heading by its outline level\r', sprms: _outline(1)),
        Para('Глава вторая\r', style: 1, unicode: true),
        Para('Текст — второй главы.\r', unicode: true),
        Para('In German Word\r', style: 2, unicode: true),
        Para('A style of its own named heading 3\r', style: 4),
        Para('Page one ends\x0cand page two begins.\r'),
        Para('Tabs\tand\x0bline breaks\xa0and a non\x1ebreaking hyphen and a soft\x1fhyphen.\r'),
      ],
      footnotes: [Para('A footnote that is not read.\r')],
      title: 'The Lantern Keeper',
      author: 'A. Keeper',
    );

    test('is known by its first bytes, whatever its name', () {
      expect(detectFormat(novel), SourceKind.doc);
      expect(detectFormat(novel, filename: 'novel.bin'), SourceKind.doc);
      expect(detectFormat(novel, filename: 'novel.doc'), SourceKind.doc);
    });

    test('its text, chapters by its headings, its title and author', () {
      final book = ingestBytes(novel, filename: 'lantern.doc');
      expect(book.source, SourceKind.doc);
      expect(book.metadata.title, 'The Lantern Keeper');
      expect(book.metadata.authors, ['A. Keeper']);
      expect(book.sections.map((s) => s.title), [
        'The Lantern Keeper',
        'Chapter One',
        'Глава вторая',
      ]);
      final texts = _texts(book);
      expect(texts, [
        'Contents',
        'Chapter One',
        'The keeper said “good night” and climbed the stairs.',
        'He read the logbook by the lamp, and the date was ninth of May.',
        'The gulls were quiet tonight and the sea calm.',
        'Light the lamp',
        'Trim the wick',
        'Night Wind',
        'Monday Calm',
        'A heading by its outline level',
        'Глава вторая',
        'Текст — второй главы.',
        'In German Word',
        'A style of its own named heading 3',
        'Page one ends',
        'and page two begins.',
        'Tabs and line breaks and a non-breaking hyphen and a softhyphen.',
      ]);
      final roles = {
        for (final s in book.sections)
          for (final b in s.blocks) b.text: b.role,
      };
      expect(roles['Chapter One'], BlockRole.heading);
      expect(roles['In German Word'], BlockRole.heading);
      expect(roles['A style of its own named heading 3'], BlockRole.heading);
      expect(roles['A heading by its outline level'], BlockRole.heading);
      expect(roles['Light the lamp'], BlockRole.listItem);
      expect(roles['Night Wind'], BlockRole.table);
      expect(roles['Contents'], BlockRole.paragraph);
      expect(texts.join(' '), isNot(contains('footnote')));
      expect(texts.join(' '), isNot(contains('HYPERLINK')));
    });

    test('with no summary, named by its file', () {
      final bare = wordDocument([Para('Only a line.\r')]);
      final book = ingestBytes(bare, filename: 'My Notes.doc');
      expect(book.metadata.title, 'My Notes');
      expect(_texts(book), ['Only a line.']);
    });

    test('its table stream as 0Table, and its summary in UTF-16', () {
      final doc = wordDocument([Para('Words.\r')], flags: 0);
      expect(_texts(ingestBytes(doc, filename: 'a.doc')), ['Words.']);
      const tale = 'Сказка';
      final russian = wordDocument(
        [Para('Words.\r')],
        extra: {'\u0005SummaryInformation': summary(title: tale, codepage: 1200)},
      );
      expect(ingestBytes(russian, filename: 'b.doc').metadata.title, tale);
      // In a code page not known here (Shift-JIS): the file's name, not a
      // title in the wrong letters.
      final japanese = wordDocument(
        [Para('Words.\r')],
        extra: {'\u0005SummaryInformation': summary(title: 'garbled', author: 'garbled', codepage: 932)},
      );
      final book = ingestBytes(japanese, filename: 'Monogatari.doc');
      expect(book.metadata.title, 'Monogatari');
      expect(book.metadata.authors, isEmpty);
      // Cyrillic in windows-1251 is known.
      final cyrillic = wordDocument(
        [Para('Words.\r')],
        extra: {'\u0005SummaryInformation': summary(title: '\xd1\xea\xe0\xe7\xea\xe0', codepage: 1251)},
      );
      expect(ingestBytes(cyrillic, filename: 'c.doc').metadata.title, tale);
    });

    test('cut short, or damaged, it fails with a message', () {
      for (final cut in [600, 2000, novel.length ~/ 2, novel.length - 100]) {
        expect(
          () => ingestBytes(Uint8List.sublistView(novel, 0, cut), filename: 'cut.doc'),
          throwsA(anyOf(isA<ParseException>(), isA<UnsupportedDocumentException>())),
          reason: 'cut at $cut',
        );
      }
      final noise = Uint8List.fromList(novel);
      for (var i = 1024; i < noise.length; i += 7) {
        noise[i] ^= 0x5A;
      }
      try {
        ingestBytes(noise, filename: 'noise.doc');
      } on ParseException {
        // A message, not a crash.
      } on UnsupportedDocumentException {
        // As good.
      }
    });
  });

  group('real documents (Apache POI test files, see test/fixtures/README.md)', () {
    Uint8List fixture(String name) => File('test/fixtures/$name').readAsBytesSync();

    test('headings, a table with a table in it, links and cross-references', () {
      final book = ingestBytes(fixture('poi-sample-word-document.doc'), filename: 'poi-sample-word-document.doc');
      expect(book.source, SourceKind.doc);
      expect(book.metadata.title, 'Sample Word Document');
      // Chapters at the first level with two headings: the Title style and
      // Heading 1.
      expect(book.sections.map((s) => s.title), ['Sample Word Document Title', 'Heading Level 1']);
      expect(_texts(book), [
        'Sample Word Document Title',
        'And now for a subtitle',
        'Main Heading',
        'Heading Level 1',
        'Heading Level 2',
        'Heading Level 3',
        'This is a sample Microsoft Word Document.',
        'This document includes text that is BOLD and ITALIC.',
        'This is a table',
        'Nested table More of our nested table',
        'The table has things in it',
        'Apache Tika: http://tika.apache.org/ Tika',
        'Apache POI: http://poi.apache.org/ POI',
        'This paragraph is in the default text style',
        'This one is in a different one, the Signature style',
        'This is back to the default again',
        // Two REF fields: their results, not their codes.
        'This links to The Main Heading Bookmark and The Level 3 Bookmark. That’s it!',
      ]);
      final roles = {
        for (final s in book.sections)
          for (final b in s.blocks) b.text: b.role,
      };
      expect(roles['Heading Level 2'], BlockRole.heading);
      expect(roles['Nested table More of our nested table'], BlockRole.table);
      expect(_texts(book).join(' '), isNot(contains('HYPERLINK')));
      expect(_texts(book).join(' '), isNot(contains('REF ')));
    });

    test('lists, and changes tracked: what was put in is read, what was taken out is not', () {
      final book = ingestBytes(fixture('poi-tracked-changes.doc'), filename: 'poi-tracked-changes.doc');
      expect(book.metadata.title, 'Power Tools for Smart Litigators');
      final texts = _texts(book);
      final roles = {
        for (final s in book.sections)
          for (final b in s.blocks) b.text: b.role,
      };
      expect(roles['Proactive and open communication'], BlockRole.listItem);
      expect(roles['Ongoing risk management'], BlockRole.listItem);
      expect(texts.where((t) => roles[t] == BlockRole.listItem).length, greaterThan(50));
      // Put in with changes tracked.
      expect(texts, contains('Adding something here for tracked changes'));
      expect(texts.join(' '), contains('a logical my insert structure'));
      // Taken out with changes tracked.
      expect(texts.join(' '), isNot(contains('The two top level models making up the framework are')));
      expect(
        texts,
        containsAllInOrder([
          'Overview iControl Project Management frame work is a logical my insert structure intended to provide a '
              'simplified, yet comprehensive representation of a complex process that is independent of the tools and '
              'methods used in any particular situation, other than unforeseen catastrophes.',
          startsWith('A. I Project Management Team Model'),
        ]),
      );
    });
  });

  group('refused, saying why', () {
    test('a spreadsheet, a slide show, a locked .docx, another compound file', () {
      Matcher says(String words) =>
          throwsA(isA<UnsupportedDocumentException>().having((e) => e.message, 'message', contains(words)));
      expect(() => ingestBytes(compoundFile({'Workbook': List.filled(100, 1)}), filename: 'sums.xls'), says('Excel'));
      expect(
        () => ingestBytes(compoundFile({'PowerPoint Document': List.filled(100, 1)}), filename: 'talk.ppt'),
        says('PowerPoint'),
      );
      expect(
        () => ingestBytes(
          compoundFile({'EncryptionInfo': List.filled(100, 1), 'EncryptedPackage': List.filled(5000, 2)}),
          filename: 'locked.docx',
        ),
        says('password'),
      );
      expect(() => ingestBytes(compoundFile({'__substg1.0_0037001F': List.filled(40, 3)}), filename: 'mail.msg'),
          says('not a Word document'));
    });

    test('a locked .doc, and one from Word 95', () {
      expect(
        () => ingestBytes(wordDocument([Para('Secret.\r')], flags: 0x0200 | 0x0100), filename: 'locked.doc'),
        throwsA(isA<UnsupportedDocumentException>().having((e) => e.message, 'message', contains('password'))),
      );
      expect(
        () => ingestBytes(wordDocument([Para('Old.\r')], nFib: 0x65), filename: 'old.doc'),
        throwsA(isA<UnsupportedDocumentException>().having((e) => e.message, 'message', contains('Word 95'))),
      );
      // As Word 6 and 95 marked their files (A5DC; A699 on the Mac).
      for (final ident in [0xA5DC, 0xA699]) {
        expect(
          () => ingestBytes(wordDocument([Para('Old.\r')], nFib: 0x68, ident: ident), filename: 'old.doc'),
          throwsA(isA<UnsupportedDocumentException>().having((e) => e.message, 'message', contains('Word 95'))),
        );
      }
    });

    test('a .doc that is not a compound file: read as what it is, or refused', () {
      final html = utf8.encode('<html><body><h1>Saved from the web</h1><p>As a Word file.</p></body></html>');
      expect(detectFormat(Uint8List.fromList(html), filename: 'page.doc'), SourceKind.html);
      expect(_texts(ingestBytes(Uint8List.fromList(html), filename: 'page.doc')), contains('As a Word file.'));
      // Word for Windows 2's own format.
      final winword2 = Uint8List.fromList([0x9B, 0xA5, 0x21, 0x00, ...List.filled(300, 0), 1, 2, 3]);
      expect(
        () => ingestBytes(winword2, filename: 'ancient.doc'),
        throwsA(isA<UnsupportedDocumentException>().having((e) => e.message, 'message', contains('older Word'))),
      );
    });
  });
}
