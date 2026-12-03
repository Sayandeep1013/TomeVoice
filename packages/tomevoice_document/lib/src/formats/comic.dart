import 'dart:convert';
import 'dart:io' show ZLibDecoder;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:xml/xml.dart';

import '../build.dart';
import '../image_size.dart';
import '../model.dart';

/// Comic books: CBZ (a zip of pictures), CBT (a tar of them) and CBR/CB7
/// (RAR or 7-Zip, unpacked on the phone into a zip first: see the app's
/// ComicArchive.kt). A comic is its pages, a picture each, in the natural
/// order of their names ("page 2" before "page 10"); ComicInfo.xml, when it
/// has one, names it and says whether it reads right to left (manga).
///
/// Nothing is unpacked to read a page: the archive is listed once, and each
/// page is read from where it lies ([readComicEntry]), so a comic of 500
/// pages never sits in memory whole.

/// Random access to an archive's bytes: a file on the phone, or bytes in
/// memory ([ComicMemory]).
abstract class ComicBytes {
  int get length;

  /// [length] bytes from [offset], fewer at the end.
  Uint8List read(int offset, int length);
}

/// An archive held in memory.
class ComicMemory implements ComicBytes {
  ComicMemory(this.bytes);

  final Uint8List bytes;

  @override
  int get length => bytes.length;

  @override
  Uint8List read(int offset, int length) {
    final from = offset.clamp(0, bytes.length);
    final to = (offset + length).clamp(from, bytes.length);
    return Uint8List.sublistView(bytes, from, to);
  }
}

/// What a comic's archive is, by its first bytes, whatever it is called (a
/// .cbr is often a zip, and a .cbz now and then a RAR).
enum ComicContainer { zip, tar, rar, sevenZip }

/// The archive [head] (the first 512 bytes or more of a file) opens, or null
/// for anything that is not an archive a comic comes in.
ComicContainer? comicContainerOf(Uint8List head) {
  bool at(int offset, List<int> sig) {
    if (head.length < offset + sig.length) return false;
    for (var i = 0; i < sig.length; i++) {
      if (head[offset + i] != sig[i]) return false;
    }
    return true;
  }

  if (at(0, const [0x50, 0x4B, 0x03, 0x04]) || at(0, const [0x50, 0x4B, 0x05, 0x06])) return ComicContainer.zip;
  // "Rar!" 1A 07, then 00 (RAR 1.5 to 4) or 01 00 (RAR 5).
  if (at(0, const [0x52, 0x61, 0x72, 0x21, 0x1A, 0x07])) return ComicContainer.rar;
  if (at(0, const [0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])) return ComicContainer.sevenZip;
  if (isTarHeader(head)) return ComicContainer.tar;
  return null;
}

/// Whether [b] starts with a tar header: "ustar" where POSIX puts it, or (an
/// old tar, which has no mark) a header whose checksum adds up.
bool isTarHeader(Uint8List b) {
  if (b.length < 512) return false;
  if (String.fromCharCodes(b.sublist(257, 262)) == 'ustar') return true;
  // The checksum: the header's bytes added up, its own eight counted as spaces.
  final stored = _octal(b, 148, 8);
  if (stored == null || stored == 0) return false;
  var sum = 0;
  for (var i = 0; i < 512; i++) {
    sum += (i >= 148 && i < 156) ? 0x20 : b[i];
  }
  return sum == stored && b[0] != 0;
}

/// One file in a comic's archive: enough to read it from where it lies.
class ComicEntry {
  const ComicEntry({
    required this.name,
    required this.offset,
    required this.size,
    int? packedSize,
    this.method = 0,
    this.zipHeader = false,
  }) : packedSize = packedSize ?? size;

  /// Its path in the archive, folders apart by "/".
  final String name;

  /// Where its bytes start; for a zip ([zipHeader]), where its local header
  /// starts (its bytes follow that header, whose length only it says).
  final int offset;

  /// Its size unpacked, and as it lies in the archive.
  final int size;
  final int packedSize;

  /// 0: stored as it is; 8: deflated.
  final int method;
  final bool zipHeader;

  @override
  String toString() => name;
}

/// A comic's archive listed: its pages in reading order, and its
/// ComicInfo.xml when it has one.
class ComicIndex {
  const ComicIndex({required this.container, required this.pages, this.info});

  final ComicContainer container;
  final List<ComicEntry> pages;
  final ComicEntry? info;
}

/// The pages of the comic [src] holds, in order. Throws an
/// [UnsupportedDocumentException] for an archive Dart cannot open (RAR,
/// 7-Zip: the app unpacks those first) and a [ParseException] for one with no
/// pictures in it.
ComicIndex indexComic(ComicBytes src) {
  final head = src.read(0, 512);
  final container = comicContainerOf(head);
  final List<ComicEntry> all;
  switch (container) {
    case ComicContainer.zip:
      all = zipComicEntries(src);
    case ComicContainer.tar:
      all = tarComicEntries(src);
    case ComicContainer.rar:
    case ComicContainer.sevenZip:
      throw const UnsupportedDocumentException(
        'This comic is packed with RAR or 7-Zip. Import it from the phone\'s files: TomeVoice unpacks it then.',
      );
    case null:
      throw const UnsupportedDocumentException('This is not a comic book archive (CBZ, CBR or CBT).');
  }
  final pages = [
    for (final e in all)
      if (isComicPageName(e.name)) e,
  ]..sort((a, b) => naturalCompare(a.name, b.name));
  if (pages.isEmpty) throw const ParseException('There are no pictures in this comic.');
  ComicEntry? info;
  for (final e in all) {
    final base = e.name.split('/').last.toLowerCase();
    if (base != 'comicinfo.xml' || _hidden(e.name)) continue;
    // The one at the top, when there are several.
    if (info == null || e.name.split('/').length < info.name.split('/').length) info = e;
  }
  return ComicIndex(container: container!, pages: pages, info: info);
}

/// Picture files a comic's page can be: what Android draws.
const comicPageExtensions = {'jpg', 'jpeg', 'jpe', 'png', 'webp', 'gif', 'avif', 'bmp', 'heic', 'heif'};

/// Whether [path], a name in an archive, is one of a comic's pages: a
/// picture, not a Mac's resource fork (__MACOSX/, "._page.jpg"), nor a file
/// or folder hidden by its dot.
bool isComicPageName(String path) {
  if (path.endsWith('/') || _hidden(path)) return false;
  final base = path.split('/').last.toLowerCase();
  final dot = base.lastIndexOf('.');
  if (dot <= 0) return false;
  return comicPageExtensions.contains(base.substring(dot + 1));
}

/// Whether an archive of [names] is a comic's: nearly all its files are
/// pictures (beside a ComicInfo.xml, a thumbnail cache, a text file or two).
bool isPictureArchive(Iterable<String> names) {
  final files = [
    for (final n in names)
      if (!n.endsWith('/') && !_hidden(n) && !_litter.contains(n.split('/').last.toLowerCase())) n,
  ];
  final pictures = files.where(isComicPageName).length;
  return pictures > 0 && pictures * 10 >= files.length * 8;
}

/// Named or typed as a comic book: .cbz, .cbr, .cbt, .cb7, or the
/// application/vnd.comicbook(-rar) and x-cbz/x-cbr/x-cbt MIME types.
bool comicNamed(String? filename, String? mime) {
  final name = (filename ?? '').toLowerCase();
  final type = (mime ?? '').toLowerCase();
  return RegExp(r'\.cb[zrt7]$').hasMatch(name) || type.contains('comicbook') || RegExp(r'x-cb[zrt7]').hasMatch(type);
}

/// Whether an archive holding [names] is a comic: an archive of pictures,
/// or one with pictures that is called a comic. An EPUB, a Word or
/// OpenDocument file or a zipped FB2 (all zips) never is.
bool looksLikeComic(Iterable<String> names, {String? filename, String? mime}) {
  final all = names.toList();
  if (all.contains('META-INF/container.xml') ||
      all.contains('word/document.xml') ||
      (all.contains('content.xml') && all.contains('meta.xml')) ||
      all.any((n) => n.toLowerCase().endsWith('.fb2'))) {
    return false;
  }
  return isPictureArchive(all) || (comicNamed(filename, mime) && all.any(isComicPageName));
}

/// What archives of pictures carry beside them.
const _litter = {'comicinfo.xml', 'thumbs.db', 'desktop.ini', '.ds_store'};

bool _hidden(String path) {
  for (final part in path.split('/')) {
    final p = part.toLowerCase();
    if (p.startsWith('.') || p == '__macosx') return true;
  }
  return false;
}

/// Names compared as people read them: "page 2" before "page 10", case set
/// aside, a folder's pages together.
int naturalCompare(String a, String b) {
  final x = _chunks(a.toLowerCase());
  final y = _chunks(b.toLowerCase());
  for (var i = 0; i < x.length && i < y.length; i++) {
    final p = x[i];
    final q = y[i];
    final pd = _isDigit(p.codeUnitAt(0));
    final qd = _isDigit(q.codeUnitAt(0));
    int c;
    if (pd && qd) {
      final pn = p.replaceFirst(RegExp('^0+(?=.)'), '');
      final qn = q.replaceFirst(RegExp('^0+(?=.)'), '');
      c = pn.length != qn.length ? pn.length - qn.length : pn.compareTo(qn);
    } else {
      c = p.compareTo(q);
    }
    if (c != 0) return c;
  }
  if (x.length != y.length) return x.length - y.length;
  return a.compareTo(b);
}

bool _isDigit(int c) => c >= 0x30 && c <= 0x39;

List<String> _chunks(String s) {
  final out = <String>[];
  var start = 0;
  for (var i = 1; i <= s.length; i++) {
    if (i == s.length || _isDigit(s.codeUnitAt(i)) != _isDigit(s.codeUnitAt(i - 1))) {
      out.add(s.substring(start, i));
      start = i;
    }
  }
  return out.isEmpty ? [''] : out;
}

/// The files of the zip [src], from its central directory alone (zip64's
/// too). Throws a [ParseException] for a zip whose directory is missing.
List<ComicEntry> zipComicEntries(ComicBytes src) {
  final length = src.length;
  final tail = math.min(length, 22 + 0xFFFF);
  final end = src.read(length - tail, tail);
  var at = -1;
  for (var i = end.length - 22; i >= 0; i--) {
    if (_u32(end, i) == 0x06054b50) {
      at = i;
      break;
    }
  }
  if (at < 0) throw const ParseException('This comic looks damaged: its zip has no directory.');
  var count = _u16(end, at + 10);
  var dirSize = _u32(end, at + 12);
  var dirOffset = _u32(end, at + 16);
  if (count == 0xFFFF || dirSize == 0xFFFFFFFF || dirOffset == 0xFFFFFFFF) {
    final locator = at - 20;
    if (locator >= 0 && _u32(end, locator) == 0x07064b50) {
      final record = src.read(_u64(end, locator + 8), 56);
      if (record.length >= 56 && _u32(record, 0) == 0x06064b50) {
        count = _u64(record, 32);
        dirSize = _u64(record, 40);
        dirOffset = _u64(record, 48);
      }
    }
  }
  if (dirOffset < 0 || dirOffset + dirSize > length) {
    throw const ParseException('This comic looks damaged: its zip is cut short.');
  }
  final dir = src.read(dirOffset, dirSize);
  final out = <ComicEntry>[];
  var p = 0;
  for (var k = 0; k < count && p + 46 <= dir.length; k++) {
    if (_u32(dir, p) != 0x02014b50) break;
    final flags = _u16(dir, p + 8);
    final method = _u16(dir, p + 10);
    var compressed = _u32(dir, p + 20);
    var size = _u32(dir, p + 24);
    final nameLength = _u16(dir, p + 28);
    final extraLength = _u16(dir, p + 30);
    final commentLength = _u16(dir, p + 32);
    var offset = _u32(dir, p + 42);
    if (p + 46 + nameLength + extraLength > dir.length) break;
    final rawName = Uint8List.sublistView(dir, p + 46, p + 46 + nameLength);
    // UTF-8, or (without bit 11) the old DOS code page, whose ASCII (all a
    // page's digits need) reads the same.
    final name = utf8.decode(rawName, allowMalformed: true);
    var e = p + 46 + nameLength;
    final extraEnd = e + extraLength;
    while (e + 4 <= extraEnd) {
      final id = _u16(dir, e);
      final n = _u16(dir, e + 2);
      if (id == 0x0001) {
        var q = e + 4;
        if (size == 0xFFFFFFFF && q + 8 <= e + 4 + n) {
          size = _u64(dir, q);
          q += 8;
        }
        if (compressed == 0xFFFFFFFF && q + 8 <= e + 4 + n) {
          compressed = _u64(dir, q);
          q += 8;
        }
        if (offset == 0xFFFFFFFF && q + 8 <= e + 4 + n) offset = _u64(dir, q);
      }
      e += 4 + n;
    }
    // Bit 0: encrypted. Such a page cannot be read; it is left out.
    if ((flags & 0x1) == 0) {
      out.add(ComicEntry(
        name: name.replaceAll('\\', '/'),
        offset: offset,
        size: size,
        packedSize: compressed,
        method: method,
        zipHeader: true,
      ));
    }
    p += 46 + nameLength + extraLength + commentLength;
  }
  return out;
}

/// The files of the tar [src]: POSIX (ustar, with pax's long names), GNU
/// (its long names) and the old kind.
List<ComicEntry> tarComicEntries(ComicBytes src) {
  final out = <ComicEntry>[];
  var at = 0;
  String? longName;
  while (at + 512 <= src.length) {
    final h = src.read(at, 512);
    if (h.every((b) => b == 0)) break;
    final size = _tarSize(h);
    if (size == null) throw const ParseException('This comic looks damaged: its tar is not whole.');
    final type = h[156];
    final data = at + 512;
    final next = data + ((size + 511) ~/ 512) * 512;
    if (type == 0x4C) {
      // GNU: the next file's long name.
      longName = _cString(src.read(data, size), 0, size);
    } else if (type == 0x78) {
      // pax: "<length> path=<name>\n" records for the next file.
      final records = utf8.decode(src.read(data, size), allowMalformed: true);
      final m = RegExp(r'\d+ path=([^\n]*)\n').firstMatch(records);
      if (m != null) longName = m.group(1);
    } else {
      var name = _cString(h, 0, 100);
      if (String.fromCharCodes(h.sublist(257, 262)) == 'ustar') {
        final prefix = _cString(h, 345, 155);
        if (prefix.isNotEmpty) name = '$prefix/$name';
      }
      name = longName ?? name;
      longName = null;
      // '0', NUL (an old tar's file) and '7' (contiguous) are files.
      if (type == 0x30 || type == 0 || type == 0x37) {
        out.add(ComicEntry(name: name.replaceAll('\\', '/'), offset: data, size: size));
      }
    }
    at = next;
  }
  return out;
}

int? _tarSize(Uint8List h) {
  // GNU's base-256, for files over 8 GB.
  if ((h[124] & 0x80) != 0) {
    var n = 0;
    for (var i = 125; i < 136; i++) {
      n = n * 256 + h[i];
    }
    return n;
  }
  return _octal(h, 124, 12);
}

int? _octal(Uint8List b, int at, int length) {
  var n = 0;
  var any = false;
  for (var i = at; i < at + length && i < b.length; i++) {
    final c = b[i];
    if (c == 0 || c == 0x20) {
      if (any) break;
      continue;
    }
    if (c < 0x30 || c > 0x37) return null;
    n = n * 8 + (c - 0x30);
    any = true;
  }
  return any ? n : 0;
}

String _cString(Uint8List b, int at, int length) {
  var end = at;
  while (end < at + length && end < b.length && b[end] != 0) {
    end++;
  }
  return utf8.decode(Uint8List.sublistView(b, at, end), allowMalformed: true);
}

/// Where [entry]'s own bytes begin in [src].
int comicDataOffset(ComicBytes src, ComicEntry entry) {
  if (!entry.zipHeader) return entry.offset;
  final header = src.read(entry.offset, 30);
  if (header.length < 30 || _u32(header, 0) != 0x04034b50) {
    throw ParseException('${entry.name} is damaged in this comic.');
  }
  return entry.offset + 30 + _u16(header, 26) + _u16(header, 28);
}

/// [entry]'s bytes, unpacked.
Uint8List readComicEntry(ComicBytes src, ComicEntry entry) {
  final raw = src.read(comicDataOffset(src, entry), entry.packedSize);
  if (raw.length < entry.packedSize) throw ParseException('${entry.name} is cut short in this comic.');
  if (entry.method == 0) return raw;
  if (entry.method != 8) throw ParseException('${entry.name} is packed in a way TomeVoice cannot unpack.');
  final out = ZLibDecoder(raw: true).convert(raw);
  return out is Uint8List ? out : Uint8List.fromList(out);
}

/// The first [want] bytes of [entry] unpacked (or all of it, when shorter):
/// enough for a picture's size ([imageSize]) without unpacking the rest.
Uint8List comicEntryHead(ComicBytes src, ComicEntry entry, {int want = 128 * 1024}) {
  final from = comicDataOffset(src, entry);
  if (entry.method == 0) return src.read(from, math.min(want, entry.packedSize));
  if (entry.method != 8) return Uint8List(0);
  final got = BytesBuilder(copy: false);
  final sink = ZLibDecoder(raw: true).startChunkedConversion(_Collect(got));
  var at = 0;
  try {
    while (at < entry.packedSize && got.length < want) {
      final piece = src.read(from + at, math.min(32 * 1024, entry.packedSize - at));
      if (piece.isEmpty) break;
      sink.add(piece);
      at += piece.length;
    }
    if (at >= entry.packedSize) sink.close();
  } on Object {
    // A damaged stream: what came before it is still the picture's head.
  }
  final bytes = got.takeBytes();
  return bytes.length > want ? Uint8List.sublistView(bytes, 0, want) : bytes;
}

class _Collect implements Sink<List<int>> {
  _Collect(this.into);

  final BytesBuilder into;

  @override
  void add(List<int> data) => into.add(data);

  @override
  void close() {}
}

/// A page's size in pixels, from its first bytes; null when its header does
/// not say (or is a kind [imageSize] does not read).
({int width, int height})? comicPageSize(ComicBytes src, ComicEntry entry) {
  try {
    return imageSize(comicEntryHead(src, entry));
  } on Object {
    return null;
  }
}

/// What a comic's ComicInfo.xml says of it (the Anansi project's schema,
/// which Mihon, Komga, Kavita and ComicRack write).
class ComicInfo {
  const ComicInfo({
    this.title,
    this.series,
    this.number,
    this.volume,
    this.summary,
    this.writers = const [],
    this.artists = const [],
    this.language,
    this.rightToLeft = false,
    this.webtoon = false,
  });

  final String? title;
  final String? series;
  final String? number;
  final String? volume;
  final String? summary;
  final List<String> writers;
  final List<String> artists;

  /// LanguageISO: "en".
  final String? language;

  /// Manga="YesAndRightToLeft": its pages turn from right to left.
  final bool rightToLeft;

  /// Format "Webtoon" (or "Web Comic"): one long strip, read scrolling down.
  final bool webtoon;

  /// "Saga 12: The Will", "Saga 12", "The Will", or null.
  String? get displayTitle {
    final s = series?.trim() ?? '';
    final t = title?.trim() ?? '';
    final n = number?.trim() ?? '';
    final v = volume?.trim() ?? '';
    if (s.isEmpty) return t.isEmpty ? null : t;
    // No '#': some title faces have none (Old Tome's drew a box).
    final numbered = n.isNotEmpty ? '$s $n' : (v.isNotEmpty ? '$s, vol. $v' : s);
    return t.isEmpty || t == s ? numbered : '$numbered: $t';
  }

  /// Its number in its series, when it is one.
  double? get seriesIndex => double.tryParse(number?.trim() ?? '') ?? double.tryParse(volume?.trim() ?? '');

  Map<String, Object?> toJson() => {
        if (title != null) 'title': title,
        if (series != null) 'series': series,
        if (number != null) 'number': number,
        if (volume != null) 'volume': volume,
        if (summary != null) 'summary': summary,
        if (writers.isNotEmpty) 'writers': writers,
        if (artists.isNotEmpty) 'artists': artists,
        if (language != null) 'language': language,
        if (rightToLeft) 'rtl': true,
        if (webtoon) 'webtoon': true,
      };

  static ComicInfo fromJson(Map<String, Object?> j) => ComicInfo(
        title: j['title'] as String?,
        series: j['series'] as String?,
        number: j['number'] as String?,
        volume: j['volume'] as String?,
        summary: j['summary'] as String?,
        writers: [for (final w in j['writers'] as List? ?? const []) if (w is String) w],
        artists: [for (final w in j['artists'] as List? ?? const []) if (w is String) w],
        language: j['language'] as String?,
        rightToLeft: j['rtl'] == true,
        webtoon: j['webtoon'] == true,
      );
}

/// [xml], a ComicInfo.xml, read; null when it is not one.
ComicInfo? parseComicInfo(String xml) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xml.replaceFirst(String.fromCharCode(0xFEFF), ''));
  } on Object {
    return null;
  }
  final root = doc.rootElement;
  if (root.localName.toLowerCase() != 'comicinfo') return null;
  String? field(String name) {
    for (final e in root.childElements) {
      if (e.localName.toLowerCase() == name.toLowerCase()) {
        final t = e.innerText.trim();
        return t.isEmpty ? null : t;
      }
    }
    return null;
  }

  List<String> people(List<String> names) => [
        for (final n in names)
          for (final p in (field(n) ?? '').split(RegExp(r'\s*[,;]\s*')))
            if (p.trim().isNotEmpty) p.trim(),
      ];

  final manga = (field('Manga') ?? '').toLowerCase();
  final format = (field('Format') ?? '').toLowerCase();
  return ComicInfo(
    title: field('Title'),
    series: field('Series'),
    number: field('Number'),
    volume: field('Volume'),
    summary: field('Summary'),
    writers: people(['Writer']).toSet().toList(),
    artists: people(['Penciller', 'Inker', 'Artist']).toSet().toList(),
    language: field('LanguageISO'),
    rightToLeft: manga == 'yesandrighttoleft',
    webtoon: format.contains('webtoon') || format.contains('web comic'),
  );
}

/// [index]'s ComicInfo.xml read from [src]; null when it has none, or none
/// that reads.
ComicInfo? readComicInfo(ComicBytes src, ComicIndex index) {
  final e = index.info;
  if (e == null || e.size > 4 * 1024 * 1024) return null;
  try {
    return parseComicInfo(utf8.decode(readComicEntry(src, e), allowMalformed: true));
  } on Object {
    return null;
  }
}

/// The id every block of a [comicPagesBook] starts with: "comic-p12".
const _comicBlock = 'comic-p';

/// The name a comic's cover (its first page) is kept by beside it:
/// "comic-cover.jpg".
String comicCoverName(ComicEntry first) {
  final base = first.name.split('/').last.toLowerCase();
  final dot = base.lastIndexOf('.');
  final ext = dot > 0 ? base.substring(dot + 1) : 'jpg';
  return 'comic-cover.${ext == 'jpe' ? 'jpg' : ext}';
}

/// A comic as a book: its pages, each one line ("Page 12") anchored to it,
/// in one chapter. It is shown as its pictures by the app's comic reader;
/// its place is a page ([comicPageOf]). Its words are read only when it is
/// listened to, by OCR, a page at a time.
Book comicPagesBook({
  required String id,
  required int pages,
  ComicInfo? info,
  String? filename,
  String? cover,
}) {
  final count = pages < 1 ? 1 : pages;
  final named = info?.displayTitle;
  final series = info?.series?.trim();
  return assembleBook(
    id: id,
    metadata: BookMetadata(
      title: named ?? titleFromFilename(filename) ?? 'Untitled comic',
      authors: info?.writers.isNotEmpty == true ? info!.writers : (info?.artists ?? const []),
      language: info?.language,
      cover: cover,
      description: info?.summary,
      series: series == null || series.isEmpty ? null : series,
      seriesIndex: series == null || series.isEmpty ? null : info?.seriesIndex,
    ),
    sections: [
      (
        title: 'Pages',
        blocks: [
          for (var p = 0; p < count; p++)
            makeBlock(role: BlockRole.paragraph, text: 'Page ${p + 1}', anchor: PageAnchor(p), id: '$_comicBlock$p'),
        ],
      ),
    ],
    source: SourceKind.comic,
    filename: filename,
  ).copyWith(wordCount: 0);
}

/// [bytes], a CBZ or CBT, as a [comicPagesBook].
Book parseComic(Uint8List bytes, {required String id, String? filename}) {
  final src = ComicMemory(bytes);
  final index = indexComic(src);
  return comicPagesBook(
    id: id,
    pages: index.pages.length,
    info: readComicInfo(src, index),
    filename: filename,
    cover: comicCoverName(index.pages.first),
  );
}

/// [book] is a [comicPagesBook].
bool isComicPagesBook(Book book) =>
    book.sections.isNotEmpty &&
    book.sections.first.blocks.isNotEmpty &&
    book.sections.first.blocks.first.id.startsWith(_comicBlock);

/// The page [cursor] is on in [book], a [comicPagesBook]; null for any other.
int? comicPageOf(Book book, ReadingCursor cursor) {
  if (!isComicPagesBook(book)) return null;
  final blocks = book.sections.first.blocks;
  final b = blocks[cursor.blockIndex.clamp(0, blocks.length - 1)];
  return int.tryParse(b.id.substring(_comicBlock.length));
}

/// The place of page [page] in a [comicPagesBook].
ReadingCursor comicCursorAt(int page) => ReadingCursor(blockIndex: page < 0 ? 0 : page);

/// Whether pages of these sizes are a long strip (a webtoon, a manhwa): most
/// of them at least twice as tall as they are wide.
bool looksLikeStrip(List<({int width, int height})?> sizes) {
  final known = [
    for (final s in sizes)
      if (s != null) s.height / s.width,
  ]..sort();
  if (known.isEmpty) return false;
  return known[known.length ~/ 2] >= 2.0;
}

// ------------------------------------------------------------- reading aloud

/// A line of text OCR found on a page, where it found it (in the page's
/// pixels), and how sure it was (0 to 100).
class ComicLine {
  const ComicLine(this.text, {required this.left, required this.top, required this.right, required this.bottom, this.confidence = 100});

  final String text;
  final int left;
  final int top;
  final int right;
  final int bottom;
  final double confidence;

  int get height => bottom - top;
  int get width => right - left;

  static ComicLine? fromJson(Object? j) {
    if (j is! Map) return null;
    final t = j['t'];
    if (t is! String) return null;
    int n(String k) => (j[k] as num?)?.round() ?? 0;
    return ComicLine(t, left: n('l'), top: n('tp'), right: n('r'), bottom: n('b'), confidence: (j['c'] as num?)?.toDouble() ?? 0);
  }
}

/// A speech balloon (or a caption box): lines OCR found together, read as
/// one, with the box round them in the page's pixels.
class ComicBalloon {
  const ComicBalloon(this.text, {required this.left, required this.top, required this.right, required this.bottom});

  final String text;
  final int left;
  final int top;
  final int right;
  final int bottom;

  Map<String, Object?> toJson() => {'t': text, 'l': left, 'tp': top, 'r': right, 'b': bottom};

  static ComicBalloon? fromJson(Object? j) {
    if (j is! Map || j['t'] is! String) return null;
    int n(String k) => (j[k] as num?)?.round() ?? 0;
    return ComicBalloon(j['t'] as String, left: n('l'), top: n('tp'), right: n('r'), bottom: n('b'));
  }
}

final _letter = RegExp(r'\p{L}', unicode: true);
final _wordish = RegExp(r'\p{L}{2,}', unicode: true);

/// Whether OCR's [line] is words, not a texture in the drawing read as
/// letters: sure enough, mostly letters, and a word of two letters or more.
bool comicLineIsText(ComicLine line, {double minConfidence = 50}) {
  final t = line.text.trim();
  if (t.length < 2 || line.confidence < minConfidence) return false;
  final visible = t.replaceAll(RegExp(r'\s'), '');
  if (visible.isEmpty) return false;
  final letters = _letter.allMatches(visible).length;
  if (letters < visible.length * 0.6) return false;
  return _wordish.hasMatch(t) || t == 'I' || t == 'A';
}

/// The balloons of a page, in reading order, from the lines OCR found on it.
///
/// Lines close above one another and overlapping side to side are one
/// balloon. Balloons are read in rows from the top; along a row, left to
/// right, or right to left for manga ([rightToLeft]). No panels are found,
/// nor any balloon detector run: this is the simple order, honest about it.
List<ComicBalloon> comicBalloons(List<ComicLine> lines, {bool rightToLeft = false}) {
  final kept = [
    for (final l in lines)
      if (comicLineIsText(l) && l.height > 0 && l.width > 0) l,
  ]..sort((a, b) => a.top - b.top);
  if (kept.isEmpty) return const [];

  // Lines into balloons (union-find over pairs that touch).
  final parent = List<int>.generate(kept.length, (i) => i);
  int find(int i) {
    while (parent[i] != i) {
      parent[i] = parent[parent[i]];
      i = parent[i];
    }
    return i;
  }

  for (var i = 0; i < kept.length; i++) {
    for (var j = i + 1; j < kept.length; j++) {
      final a = kept[i];
      final b = kept[j];
      final lineH = math.max(a.height, b.height);
      // Sorted by top: once a line starts well below this one, none after is near.
      if (b.top - a.bottom > lineH * 1.2) break;
      final gap = b.top - a.bottom;
      final overlap = math.min(a.right, b.right) - math.max(a.left, b.left);
      final centred = ((a.left + a.right) - (b.left + b.right)).abs() / 2 < math.max(a.width, b.width) * 0.6;
      if (gap <= lineH * 1.0 && (overlap > 0 || centred)) parent[find(j)] = find(i);
    }
  }
  final groups = <int, List<ComicLine>>{};
  for (var i = 0; i < kept.length; i++) {
    (groups[find(i)] ??= []).add(kept[i]);
  }
  final balloons = [
    for (final g in groups.values)
      ComicBalloon(
        comicSpeech([for (final l in g..sort((a, b) => a.top != b.top ? a.top - b.top : a.left - b.left)) l.text]),
        left: g.map((l) => l.left).reduce(math.min),
        top: g.map((l) => l.top).reduce(math.min),
        right: g.map((l) => l.right).reduce(math.max),
        bottom: g.map((l) => l.bottom).reduce(math.max),
      ),
  ]..removeWhere((b) => b.text.isEmpty);

  // Balloons into rows: one whose middle is within a row's height joins it.
  balloons.sort((a, b) => a.top - b.top);
  final rows = <List<ComicBalloon>>[];
  for (final b in balloons) {
    final mid = (b.top + b.bottom) / 2;
    final row = rows.isEmpty ? null : rows.last;
    if (row != null) {
      final top = row.map((r) => r.top).reduce(math.min);
      final bottom = row.map((r) => r.bottom).reduce(math.max);
      if (mid >= top && mid <= bottom) {
        row.add(b);
        continue;
      }
    }
    rows.add([b]);
  }
  return [
    for (final row in rows)
      ...(row..sort((a, b) => rightToLeft ? b.right - a.right : a.left - b.left)),
  ];
}

/// A balloon's lines as one passage to say: a word broken at a line's end
/// mended, stray marks dropped, and comic lettering's capitals made into
/// ordinary sentences (a voice spells some words out in capitals).
String comicSpeech(List<String> lines) {
  final buf = StringBuffer();
  for (final raw in lines) {
    final line = raw.trim().replaceAll(RegExp(r'[|_~`^\\{}<>]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (line.isEmpty) continue;
    if (buf.isEmpty) {
      buf.write(line);
      continue;
    }
    final sofar = buf.toString();
    // "WON-" then "DERFUL": one word. A dash after a space is a pause.
    if (RegExp(r'\p{L}-$', unicode: true).hasMatch(sofar) && RegExp(r'^\p{L}', unicode: true).hasMatch(line)) {
      buf
        ..clear()
        ..write(sofar.substring(0, sofar.length - 1))
        ..write(line);
    } else {
      buf
        ..write(' ')
        ..write(line);
    }
  }
  final text = buf.toString().trim();
  final letters = _letter.allMatches(text).map((m) => m.group(0)!).join();
  if (letters.isEmpty) return '';
  final upper = letters.runes.where((r) {
    final c = String.fromCharCode(r);
    return c != c.toLowerCase();
  }).length;
  if (upper < letters.runes.length * 0.7) return text;
  return _sentenceCase(text);
}

/// All capitals as a sentence is written: its first letter, the first after
/// a full stop, and "I" (with "I'm", "I'll") kept capital.
String _sentenceCase(String text) {
  final lower = text.toLowerCase();
  final out = StringBuffer();
  var start = true;
  for (var i = 0; i < lower.length; i++) {
    final c = lower[i];
    if (start && _letter.hasMatch(c)) {
      out.write(c.toUpperCase());
      start = false;
    } else {
      out.write(c);
    }
    if (c == '.' || c == '!' || c == '?' || c == '…') start = true;
  }
  return out.toString().replaceAllMapped(
        RegExp(r"(^|[^\p{L}])i(?=$|[^\p{L}]|'[a-z])", unicode: true),
        (m) => '${m.group(1)}I',
      );
}

int _u16(Uint8List b, int at) => b[at] | (b[at + 1] << 8);

int _u32(Uint8List b, int at) => _u16(b, at) | (_u16(b, at + 2) << 16);

int _u64(Uint8List b, int at) => _u32(b, at) + _u32(b, at + 4) * 0x100000000;
