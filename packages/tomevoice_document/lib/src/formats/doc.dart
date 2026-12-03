part of 'office.dart';

// Word 97-2003 (.doc): the binary format Word wrote before .docx, after
// Microsoft's [MS-DOC] and [MS-CFB] specifications. Pure Dart, read here
// whole: the compound file (a little FAT file system in one file) for its
// WordDocument and table streams, the FIB for where things are, the piece
// table for the text, and each paragraph's style for its headings.

/// Whether [bytes] begin as a compound file (OLE2) does: a .doc, and also
/// an .xls, a .ppt, an .msg or a password-locked .docx.
bool isCompoundFile(Uint8List bytes) =>
    bytes.length >= 8 &&
    bytes[0] == 0xD0 &&
    bytes[1] == 0xCF &&
    bytes[2] == 0x11 &&
    bytes[3] == 0xE0 &&
    bytes[4] == 0xA1 &&
    bytes[5] == 0xB1 &&
    bytes[6] == 0x1A &&
    bytes[7] == 0xE1;

/// Word 97-2003 (.doc). The main text only: paragraphs, with headings (the
/// Heading 1-9 and Title styles, whatever the document's language calls
/// them, or an outline level) starting chapters when there are at least two
/// of them, as in a .docx. Lists are list items; a table of short cells is
/// read a row at a time.
///
/// Not read: footnotes, endnotes, comments, headers and footers, text
/// boxes, hidden text, text deleted with changes tracked, a field's code
/// (its result is read: the date, the page number, a link's words) and a
/// table of contents. Pictures are left out.
///
/// Refuses, saying why: a spreadsheet or a slide show (a compound file too),
/// a password-locked document, and one from Word 95 or older.
Book parseDoc(Uint8List bytes, {required String id, String? filename}) {
  if (!isCompoundFile(bytes)) {
    throw const UnsupportedDocumentException(
      'This .doc is not a Word 97-2003 document (it may be from an older Word). '
      'Open it in Word or LibreOffice, save it as .docx and import that.',
    );
  }
  final cfb = _Cfb(bytes);
  final word = cfb.stream('WordDocument');
  if (word == null) throw _notWord(cfb);
  final doc = _WordDoc(word, cfb);
  final meta = _summaryMetadata(cfb.stream('\u0005SummaryInformation'), filename);
  resetBlockIds();
  return assembleBook(
    id: id,
    metadata: meta,
    sections: _sectionsByHeading(doc.paragraphs(), meta.title),
    source: SourceKind.doc,
    filename: filename,
  );
}

UnsupportedDocumentException _notWord(_Cfb cfb) {
  if (cfb.stream('Workbook') != null || cfb.stream('Book') != null) {
    return const UnsupportedDocumentException(
      'This is an Excel spreadsheet, not a Word document. TomeVoice reads books and documents.',
    );
  }
  if (cfb.stream('PowerPoint Document') != null) {
    return const UnsupportedDocumentException(
      'This is a PowerPoint slide show, not a Word document. Save it as a PDF and import that.',
    );
  }
  if (cfb.stream('EncryptedPackage') != null) {
    return const UnsupportedDocumentException(
      'This document is locked with a password. Open it in Word, take the password off '
      '(File > Info > Protect Document), save it and import it again.',
    );
  }
  return const UnsupportedDocumentException(
    'This file is not a Word document: it has no text TomeVoice can read.',
  );
}

// ------------------------------------------------------------------ CFB

/// A compound file: its streams by name, read through its FAT.
class _Cfb {
  _Cfb(this.bytes) {
    if (bytes.length < 512) throw const ParseException('This .doc is cut short.');
    final h = ByteData.sublistView(bytes);
    _shift = h.getUint16(0x1E, Endian.little);
    if (_shift != 9 && _shift != 12) throw const ParseException('This .doc looks damaged and could not be read.');
    _miniShift = h.getUint16(0x20, Endian.little);
    if (_miniShift != 6) throw const ParseException('This .doc looks damaged and could not be read.');
    final fatSectors = h.getUint32(0x2C, Endian.little);
    final firstDir = h.getUint32(0x30, Endian.little);
    _cutoff = h.getUint32(0x38, Endian.little);
    final firstMiniFat = h.getUint32(0x3C, Endian.little);
    var difat = h.getUint32(0x44, Endian.little);

    // Where the FAT's sectors are: 109 in the header, the rest in a chain.
    final fatAt = <int>[];
    for (var i = 0; i < 109 && fatAt.length < fatSectors; i++) {
      fatAt.add(h.getUint32(0x4C + 4 * i, Endian.little));
    }
    final perSector = (1 << _shift) ~/ 4;
    final seen = <int>{};
    while (fatAt.length < fatSectors && difat < _endOfChain && seen.add(difat)) {
      final at = _sectorAt(difat);
      for (var i = 0; i < perSector - 1 && fatAt.length < fatSectors; i++) {
        fatAt.add(_u32(at + 4 * i));
      }
      difat = _u32(at + 4 * (perSector - 1));
    }
    _fat = Uint32List(fatAt.length * perSector);
    for (var s = 0; s < fatAt.length; s++) {
      final at = _sectorAt(fatAt[s]);
      for (var i = 0; i < perSector; i++) {
        _fat[s * perSector + i] = _u32(at + 4 * i);
      }
    }

    final dir = _chain(firstDir, _fat, 1 << _shift, (n) => _sectorAt(n));
    for (var at = 0; at + 128 <= dir.length; at += 128) {
      final d = ByteData.sublistView(dir, at, at + 128);
      final nameLength = d.getUint16(64, Endian.little);
      final codes = [
        for (var i = 0; i + 1 < nameLength && i < 64; i += 2) d.getUint16(i, Endian.little),
      ];
      _entries.add((
        name: String.fromCharCodes(codes.takeWhile((c) => c != 0)),
        type: d.getUint8(66),
        left: d.getUint32(68, Endian.little),
        right: d.getUint32(72, Endian.little),
        child: d.getUint32(76, Endian.little),
        start: d.getUint32(116, Endian.little),
        size: d.getUint32(120, Endian.little),
      ));
    }
    if (_entries.isEmpty || _entries.first.type != 5) {
      throw const ParseException('This .doc looks damaged and could not be read.');
    }
    final root = _entries.first;
    _miniStream = _chain(root.start, _fat, 1 << _shift, (n) => _sectorAt(n), size: root.size);
    final miniFatBytes = _chain(firstMiniFat, _fat, 1 << _shift, (n) => _sectorAt(n));
    _miniFat = Uint32List(miniFatBytes.length ~/ 4);
    for (var i = 0; i < _miniFat.length; i++) {
      _miniFat[i] = ByteData.sublistView(miniFatBytes).getUint32(4 * i, Endian.little);
    }
  }

  final Uint8List bytes;
  late final int _shift, _miniShift, _cutoff;
  late final Uint32List _fat;
  late final Uint32List _miniFat;
  late final Uint8List _miniStream;
  final _entries = <({String name, int type, int left, int right, int child, int start, int size})>[];

  static const _endOfChain = 0xFFFFFFFA;

  int _u32(int at) {
    if (at < 0 || at + 4 > bytes.length) throw const ParseException('This .doc is cut short.');
    return bytes[at] | (bytes[at + 1] << 8) | (bytes[at + 2] << 16) | (bytes[at + 3] << 24);
  }

  int _sectorAt(int n) => (n + 1) << _shift;

  /// The bytes of the chain of sectors from [first], [size] of them (all of
  /// the chain when null).
  Uint8List _chain(int first, Uint32List fat, int sectorSize, int Function(int) at, {int? size, Uint8List? from}) {
    final source = from ?? bytes;
    final out = BytesBuilder(copy: false);
    final seen = <int>{};
    var n = first;
    var left = size ?? -1;
    while (n < _endOfChain && left != 0) {
      if (!seen.add(n)) {
        throw const ParseException('This .doc looks damaged and could not be read.');
      }
      final start = at(n);
      final take = left < 0 || left > sectorSize ? sectorSize : left;
      if (start + take > source.length) {
        // The last sector of a file cut by a byte or two is common: what
        // is there is kept.
        if (start < source.length) out.add(Uint8List.sublistView(source, start, source.length));
        break;
      }
      out.add(Uint8List.sublistView(source, start, start + take));
      if (left > 0) left -= take;
      if (n >= fat.length) break;
      n = fat[n];
    }
    return out.takeBytes();
  }

  /// The stream [name] at the top of the file (not one inside an embedded
  /// object), or null.
  Uint8List? stream(String name) {
    final root = _entries.first;
    final stack = [root.child];
    final seen = <int>{};
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      if (i >= _entries.length || !seen.add(i)) continue;
      final e = _entries[i];
      if (e.type == 2 && e.name == name) {
        if (e.size < _cutoff) {
          return _chain(e.start, _miniFat, 1 << _miniShift, (n) => n << _miniShift, size: e.size, from: _miniStream);
        }
        return _chain(e.start, _fat, 1 << _shift, (n) => _sectorAt(n), size: e.size);
      }
      stack
        ..add(e.left)
        ..add(e.right);
    }
    return null;
  }
}

// ----------------------------------------------------------------- Word

/// A paragraph's properties that matter here: its style's heading level or
/// its outline level, whether it is a list item, in a table, a table row's
/// end, or a contents line.
typedef _ParaProps = ({int level, bool list, bool inTable, bool rowEnd, bool contents});

const _plainPara = (level: 0, list: false, inTable: false, rowEnd: false, contents: false);

class _WordDoc {
  _WordDoc(this.word, _Cfb cfb) {
    if (word.length < 154) throw const ParseException('This .doc is cut short.');
    final h = ByteData.sublistView(word);
    final ident = h.getUint16(0, Endian.little);
    final nFib = h.getUint16(2, Endian.little);
    final flags = h.getUint16(0x0A, Endian.little);
    // Word 6 and 95 marked their files A5DC (A697-A699 on the Mac); 97 and
    // later A5EC.
    const older = {0xA5DC, 0xA697, 0xA698, 0xA699};
    if (ident != 0xA5EC && !older.contains(ident)) {
      throw const ParseException('This .doc looks damaged and could not be read.');
    }
    if (older.contains(ident) || nFib < 0xC0) {
      throw const UnsupportedDocumentException(
        'This .doc is from Word 95 or older, which TomeVoice cannot read. '
        'Open it in Word or LibreOffice, save it as .docx and import that.',
      );
    }
    if (flags & 0x0100 != 0 || flags & 0x8000 != 0) {
      throw const UnsupportedDocumentException(
        'This document is locked with a password. Open it in Word, take the password off '
        '(File > Info > Protect Document), save it and import it again.',
      );
    }
    final table = cfb.stream(flags & 0x0200 != 0 ? '1Table' : '0Table');
    if (table == null) throw const ParseException('This .doc looks damaged and could not be read.');
    this.table = table;

    // The FIB's arrays, each after a count: of 16-bit values, of 32-bit
    // ones (the text's length is the fourth), and of offset-length pairs.
    var at = 32;
    final csw = h.getUint16(at, Endian.little);
    at += 2 + 2 * csw;
    final cslw = h.getUint16(at, Endian.little);
    final lw = at + 2;
    if (cslw < 4) throw const ParseException('This .doc looks damaged and could not be read.');
    ccpText = h.getInt32(lw + 12, Endian.little);
    at = lw + 4 * cslw;
    final cbRgFcLcb = h.getUint16(at, Endian.little);
    _pairs = at + 2;
    _pairCount = cbRgFcLcb;
    if (_pairs + 8 * cbRgFcLcb > word.length || cbRgFcLcb < 34) {
      throw const ParseException('This .doc looks damaged and could not be read.');
    }
    _readPieces();
    _readStyles();
  }

  final Uint8List word;
  late final Uint8List table;
  late final int ccpText;
  late final int _pairs, _pairCount;

  /// The pieces of the text: from character [cp], [length] characters at
  /// [fc] in WordDocument, a byte each when [compressed], else two.
  final _pieces = <({int cp, int length, int fc, bool compressed})>[];

  /// A style's heading level (by its index), 0 for none; -1 for a contents
  /// line's style.
  final _styleLevels = <int>[];

  ({int fc, int lcb}) _pair(int index) {
    if (index >= _pairCount) return (fc: 0, lcb: 0);
    final h = ByteData.sublistView(word);
    return (fc: h.getUint32(_pairs + 8 * index, Endian.little), lcb: h.getUint32(_pairs + 8 * index + 4, Endian.little));
  }

  static const _stshf = 1, _plcfBteChpx = 12, _plcfBtePapx = 13, _clx = 33;

  void _readPieces() {
    final clx = _pair(_clx);
    if (clx.lcb == 0 || clx.fc + clx.lcb > table.length) {
      throw const ParseException('This .doc looks damaged and could not be read.');
    }
    final t = ByteData.sublistView(table);
    var at = clx.fc;
    final end = clx.fc + clx.lcb;
    while (at < end) {
      final kind = table[at];
      if (kind == 0x01) {
        at += 3 + t.getUint16(at + 1, Endian.little);
      } else if (kind == 0x02) {
        final lcb = t.getUint32(at + 1, Endian.little);
        final plc = at + 5;
        if (plc + lcb > table.length || lcb < 4) break;
        final n = (lcb - 4) ~/ 12;
        for (var i = 0; i < n; i++) {
          final cp = t.getUint32(plc + 4 * i, Endian.little);
          final next = t.getUint32(plc + 4 * (i + 1), Endian.little);
          final fcRaw = t.getUint32(plc + 4 * (n + 1) + 8 * i + 2, Endian.little);
          final compressed = fcRaw & 0x40000000 != 0;
          final fc = compressed ? (fcRaw & 0x3FFFFFFF) ~/ 2 : fcRaw;
          if (next > cp) _pieces.add((cp: cp, length: next - cp, fc: fc, compressed: compressed));
        }
        return;
      } else {
        break;
      }
    }
    throw const ParseException('This .doc looks damaged and could not be read.');
  }

  void _readStyles() {
    final stsh = _pair(_stshf);
    if (stsh.lcb < 4 || stsh.fc + stsh.lcb > table.length) return;
    final t = ByteData.sublistView(table, stsh.fc, stsh.fc + stsh.lcb);
    final cbStshi = t.getUint16(0, Endian.little);
    if (2 + cbStshi > t.lengthInBytes || cbStshi < 4) return;
    final cstd = t.getUint16(2, Endian.little);
    final base = t.getUint16(4, Endian.little);
    var at = 2 + cbStshi;
    for (var i = 0; i < cstd && at + 2 <= t.lengthInBytes; i++) {
      final cb = t.getUint16(at, Endian.little);
      final std = at + 2;
      at = std + cb;
      if (cb < 4 || at > t.lengthInBytes) {
        _styleLevels.add(0);
        continue;
      }
      final sti = t.getUint16(std, Endian.little) & 0x0FFF;
      var name = '';
      if (base + 2 <= cb) {
        final cch = t.getUint16(std + base, Endian.little);
        if (std + base + 2 + 2 * cch <= at) {
          name = String.fromCharCodes([
            for (var k = 0; k < cch; k++) t.getUint16(std + base + 2 + 2 * k, Endian.little),
          ]).toLowerCase();
        }
      }
      final h = RegExp(r'^heading\s*(\d)$').firstMatch(name);
      _styleLevels.add(switch (sti) {
        >= 1 && <= 9 => sti,
        62 => 1, // Title
        >= 19 && <= 27 => -1, // toc 1-9
        _ when h != null => int.parse(h.group(1)!),
        _ when _tocStyle.hasMatch(name) => -1,
        _ => 0,
      });
    }
  }

  // Formatted disk pages (FKPs) of 512 bytes, by page: paragraph and
  // character properties, each for a run of the file's bytes.
  final _papFkps = <int, List<(int, int, _ParaProps)>>{};
  final _chpFkps = <int, List<(int, int, bool)>>{};

  /// The 512-byte page [pn] of WordDocument holding [fc]'s properties, for
  /// a bin table (a PlcBte) of [pair].
  int? _fkpPage(int pair, int fc) {
    final bte = _pair(pair);
    if (bte.lcb < 8 || bte.fc + bte.lcb > table.length) return null;
    final t = ByteData.sublistView(table, bte.fc, bte.fc + bte.lcb);
    final n = (bte.lcb - 4) ~/ 8;
    var lo = 0, hi = n - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (t.getUint32(4 * mid, Endian.little) <= fc) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return t.getUint32(4 * (n + 1) + 4 * lo, Endian.little) & 0x3FFFFF;
  }

  /// The runs of a page: from, to and what [read] makes of the bytes at
  /// the offset its entry gives (0 for none).
  List<(int, int, T)> _fkp<T>(int pn, int entrySize, T Function(int at) read) {
    final at = pn * 512;
    if (at + 512 > word.length) return const [];
    final crun = word[at + 511];
    if (4 * (crun + 1) + entrySize * crun > 511) return const [];
    final h = ByteData.sublistView(word, at, at + 512);
    return [
      for (var i = 0; i < crun; i++)
        (
          h.getUint32(4 * i, Endian.little),
          h.getUint32(4 * (i + 1), Endian.little),
          read(word[at + 4 * (crun + 1) + entrySize * i] == 0 ? -1 : at + 2 * word[at + 4 * (crun + 1) + entrySize * i]),
        ),
    ];
  }

  T? _lookup<T>(List<(int, int, T)> runs, int fc) {
    for (final (from, to, v) in runs) {
      if (fc >= from && fc < to) return v;
    }
    return null;
  }

  _ParaProps _papAt(int fc) {
    final pn = _fkpPage(_plcfBtePapx, fc);
    if (pn == null) return _plainPara;
    final runs = _papFkps[pn] ??= _fkp(pn, 13, _papx);
    return _lookup(runs, fc) ?? _plainPara;
  }

  _ParaProps _papx(int at) {
    if (at < 0) return _styleProps(0, const []);
    var cb = word[at];
    int start, length;
    if (cb == 0) {
      cb = word[at + 1];
      start = at + 2;
      length = 2 * cb;
    } else {
      start = at + 1;
      length = 2 * cb - 1;
    }
    if (length < 2 || start + length > word.length) return _plainPara;
    final istd = word[start] | (word[start + 1] << 8);
    return _styleProps(istd, _sprms(start + 2, start + length));
  }

  _ParaProps _styleProps(int istd, List<(int, int)> sprms) {
    var level = istd < _styleLevels.length ? _styleLevels[istd] : 0;
    var list = false, inTable = false, rowEnd = false;
    for (final (sprm, value) in sprms) {
      switch (sprm) {
        case 0x2640: // sprmPOutLvl
          if (level == 0 && value < 6) level = value + 1;
        case 0x2416: // sprmPFInTable
          inTable = value != 0;
        case 0x2417: // sprmPFTtp
          rowEnd = value != 0;
        case 0x460B: // sprmPIlfo
          list = value != 0;
      }
    }
    return (level: level < 0 ? 0 : level, list: list, inTable: inTable, rowEnd: rowEnd, contents: level < 0);
  }

  /// Whether the character at [fc] is hidden, or deleted with its changes
  /// tracked.
  bool _hiddenAt(int fc) {
    final last = _lastChp;
    if (last != null && fc >= last.$1 && fc < last.$2) return last.$3;
    final pn = _fkpPage(_plcfBteChpx, fc);
    if (pn == null) return false;
    final runs = _chpFkps[pn] ??= _fkp(pn, 1, _chpx);
    for (final run in runs) {
      if (fc >= run.$1 && fc < run.$2) {
        _lastChp = run;
        return run.$3;
      }
    }
    return false;
  }

  (int, int, bool)? _lastChp;

  bool _chpx(int at) {
    if (at < 0) return false;
    final cb = word[at];
    if (at + 1 + cb > word.length) return false;
    for (final (sprm, value) in _sprms(at + 1, at + 1 + cb)) {
      // sprmCFRMarkDel, sprmCFVanish: on, or the opposite of the style's.
      if ((sprm == 0x0800 || sprm == 0x083C) && (value == 1 || value == 0x81)) return true;
    }
    return false;
  }

  /// The property changes from [from] to [to]: each its code and, for one
  /// of a byte or two, its value (0 for a longer one).
  List<(int, int)> _sprms(int from, int to) {
    final out = <(int, int)>[];
    var at = from;
    while (at + 2 <= to) {
      final sprm = word[at] | (word[at + 1] << 8);
      at += 2;
      var value = 0;
      int size;
      switch (sprm >> 13) {
        case 0 || 1:
          size = 1;
        case 2 || 4 || 5:
          size = 2;
        case 3:
          size = 4;
        case 7:
          size = 3;
        default:
          if (at >= to) return out;
          if (sprm == 0xD608 && at + 2 <= to) {
            size = (word[at] | (word[at + 1] << 8)) + 1;
          } else {
            size = word[at] + 1;
          }
      }
      if (at + size > to) break;
      if (size == 1) value = word[at];
      if (size == 2) value = word[at] | (word[at + 1] << 8);
      out.add((sprm, value));
      at += size;
    }
    return out;
  }

  /// The main text's paragraphs, in order, as a .docx's are made.
  List<_Para> paragraphs() {
    final paras = <_Para>[];
    final text = StringBuffer();
    // Fields open here: whether their code is still being read, and
    // whether their result is a table of contents (left out).
    final fields = <({StringBuffer code, bool result, bool hide})>[];
    bool hidden() => fields.any((f) => !f.result || f.hide);

    // A table row being read: its cells, each its paragraphs.
    final cells = <List<String>>[];
    var cell = <String>[];
    var rowLevel = <_ParaProps>[];

    void endRow() {
      if (cell.isNotEmpty) cells.add(cell);
      final texts = [for (final c in cells) collapseWhitespace(c.join(' '))];
      if (texts.every((t) => t.length <= _longestDataCell)) {
        final row = collapseWhitespace(texts.join(' '));
        if (row.isNotEmpty) paras.add((text: row, level: 0, list: false, note: false, table: true));
      } else {
        var i = 0;
        for (final c in cells) {
          for (final p in c) {
            final props = i < rowLevel.length ? rowLevel[i] : _plainPara;
            i++;
            final t = collapseWhitespace(p);
            if (t.isNotEmpty) paras.add((text: t, level: props.level, list: props.list, note: false, table: false));
          }
        }
      }
      cells.clear();
      cell = [];
      rowLevel = [];
    }

    void endParagraph(int fc, int mark) {
      final props = _papAt(fc);
      final raw = text.toString();
      text.clear();
      if (props.inTable || mark == 0x07) {
        if (props.rowEnd) {
          endRow();
          return;
        }
        cell.add(raw);
        rowLevel.add(props);
        if (mark == 0x07) {
          cells.add(cell);
          cell = [];
        }
        return;
      }
      if (cells.isNotEmpty || cell.isNotEmpty) endRow();
      if (props.contents) return;
      final t = collapseWhitespace(raw);
      if (t.isEmpty) return;
      paras.add((text: t, level: props.level, list: props.list, note: false, table: false));
    }

    for (final piece in _pieces) {
      if (piece.cp >= ccpText) break;
      final count = piece.cp + piece.length > ccpText ? ccpText - piece.cp : piece.length;
      final width = piece.compressed ? 1 : 2;
      if (piece.fc + count * width > word.length) {
        throw const ParseException('This .doc is cut short.');
      }
      for (var i = 0; i < count; i++) {
        final fc = piece.fc + i * width;
        final c = piece.compressed ? _cp1252(word[fc]) : word[fc] | (word[fc + 1] << 8);
        switch (c) {
          case 0x13:
            fields.add((code: StringBuffer(), result: false, hide: fields.isNotEmpty && fields.last.hide));
            continue;
          case 0x14:
            if (fields.isNotEmpty) {
              final f = fields.removeLast();
              fields.add((code: f.code, result: true, hide: f.hide || _tocField.hasMatch(f.code.toString())));
            }
            continue;
          case 0x15:
            if (fields.isNotEmpty) fields.removeLast();
            continue;
          case 0x0D || 0x07 || 0x0C:
            // A paragraph's end, a table cell's, a page's or section's. In
            // a field's code, the field was never closed: it is let go.
            if (fields.isNotEmpty && !fields.last.result) fields.clear();
            endParagraph(fc, c);
            continue;
        }
        if (fields.isNotEmpty && !fields.last.result) {
          fields.last.code.writeCharCode(c);
          continue;
        }
        if (hidden() || _hiddenAt(fc)) continue;
        final out = switch (c) {
          0x09 || 0x0B || 0xA0 => 0x20,
          0x1E => 0x2D, // a hyphen that does not break
          < 0x20 => -1, // a picture, a note's mark, a soft hyphen (0x1F)...
          >= 0xF000 && <= 0xF0FF => -1, // a symbol font's glyph
          _ => c,
        };
        if (out >= 0) text.writeCharCode(out);
      }
    }
    if (text.isNotEmpty) {
      final t = collapseWhitespace(text.toString());
      if (t.isNotEmpty) paras.add((text: t, level: 0, list: false, note: false, table: false));
    }
    if (cells.isNotEmpty || cell.isNotEmpty) endRow();
    return paras;
  }
}

int _cp1252(int b) => b < 0x80 ? b : _cp1252High.codeUnitAt(b - 0x80);

final _cp1252High = decodeSingleByte([for (var b = 0x80; b < 0x100; b++) b], 'windows-1252');

// ------------------------------------------------------------ metadata

/// The title and author from a compound file's SummaryInformation
/// property set, the title from [filename] when it has none, or when its
/// code page is not one known here (Shift-JIS, say): a title in the wrong
/// letters is worse than the file's name.
BookMetadata _summaryMetadata(Uint8List? info, String? filename) {
  String? title, author;
  try {
    if (info != null && info.length >= 48) {
      final h = ByteData.sublistView(info);
      final section = h.getUint32(44, Endian.little);
      final count = h.getUint32(section + 4, Endian.little);
      final props = <int, int>{};
      for (var i = 0; i < count && i < 256; i++) {
        props[h.getUint32(section + 8 + 8 * i, Endian.little)] = section + h.getUint32(section + 12 + 8 * i, Endian.little);
      }
      var codepage = 1252;
      final cp = props[1];
      if (cp != null && h.getUint32(cp, Endian.little) == 0x02) codepage = h.getUint16(cp + 4, Endian.little);
      String? text(int id) {
        final at = props[id];
        if (at == null || h.getUint32(at, Endian.little) != 0x1E) return null;
        final n = h.getUint32(at + 4, Endian.little);
        if (n == 0 || at + 8 + n > info.length) return null;
        final raw = Uint8List.sublistView(info, at + 8, at + 8 + n);
        final String s;
        if (codepage == 1200) {
          s = String.fromCharCodes([for (var k = 0; k + 1 < raw.length; k += 2) raw[k] | (raw[k + 1] << 8)]);
        } else if (codepage == 65001) {
          s = utf8.decode(raw, allowMalformed: true);
        } else {
          final charset = _singleByteCodepage(codepage);
          if (charset == null) return null;
          s = decodeSingleByte(raw, charset);
        }
        final t = collapseWhitespace(s.replaceAll('\u0000', ''));
        return t.isEmpty ? null : t;
      }

      title = text(2);
      author = text(4);
    }
  } on RangeError {
    // A damaged summary: the name stands in.
  }
  return BookMetadata(
    title: title ?? titleFromFilename(filename) ?? 'Untitled',
    authors: author == null ? const [] : [author],
  );
}

/// The single-byte character set Windows code page [codepage] is, when
/// [decodeSingleByte] knows it; null for any other.
String? _singleByteCodepage(int codepage) {
  final name = switch (codepage) {
    20866 => 'koi8-r',
    21866 => 'koi8-u',
    >= 28591 && <= 28605 => 'iso-8859-${codepage - 28590}',
    _ => 'windows-$codepage',
  };
  return isSingleByte(name) ? name : null;
}
