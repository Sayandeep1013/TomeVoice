import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'mp4_chapters.dart' show ChapterMark, Mp4Box, mp4Children, mp4TopBoxes;

/// What an audio file says about itself, for an audiobook brought in
/// (audiobook.dart): its tags, its cover and the chapters marked in it.
///
/// Read here, in Dart, from the file's own boxes and frames, since Android
/// reads no chapters at all: an MP3's ID3v2 tag (2.2, 2.3 and 2.4, with the
/// Chapter Frame Addendum's CHAP frames), an MP4's (an .m4b's or an .m4a's)
/// iTunes items, its Nero `chpl` box and its QuickTime chapter track, and an
/// Ogg file's (Opus or Vorbis) comments, CHAPTERnnn among them. The
/// writers for the same marks, for a book saved as audio, are
/// mp4_chapters.dart and mp3_chapters.dart. What is not found here (an
/// MP3's length, a file with no tag) the platform is asked for.
class AudioFileTags {
  const AudioFileTags({
    this.title,
    this.artist,
    this.albumArtist,
    this.album,
    this.track,
    this.disc,
    this.cover,
    this.chapters = const [],
    this.duration,
  });

  final String? title;
  final String? artist;
  final String? albumArtist;
  final String? album;

  /// Its number on the album ("3" of TRCK's "3/12"), and the disc's.
  final int? track;
  final int? disc;

  /// A JPEG or PNG picture.
  final Uint8List? cover;

  /// Where its chapters start, in order; empty when it marks none.
  final List<ChapterMark> chapters;

  /// How long it plays, when the file says (an MP4's movie header).
  final Duration? duration;

  static const none = AudioFileTags();

  /// These, with what they lack taken from [other].
  AudioFileTags orFrom(AudioFileTags other) => AudioFileTags(
        title: title ?? other.title,
        artist: artist ?? other.artist,
        albumArtist: albumArtist ?? other.albumArtist,
        album: album ?? other.album,
        track: track ?? other.track,
        disc: disc ?? other.disc,
        cover: cover ?? other.cover,
        chapters: chapters.isNotEmpty ? chapters : other.chapters,
        duration: duration ?? other.duration,
      );

  @override
  String toString() => 'AudioFileTags($title, $artist, $album, track $track, ${chapters.length} chapters)';
}

/// The largest tag or moov box read whole: anything larger is not a tag a
/// player would make.
const _maxTag = 48 << 20;

/// The tags of the audio file at [path]; [AudioFileTags.none] for a file
/// that has none, or that cannot be read.
Future<AudioFileTags> readAudioTags(String path) async {
  RandomAccessFile? f;
  try {
    f = await File(path).open();
    final length = await f.length();
    final head = await f.read(math.min(length, 12));
    if (head.length >= 10 && head[0] == 0x49 && head[1] == 0x44 && head[2] == 0x33) {
      // An ID3v2 tag: an MP3's (or an AAC stream's), read whole.
      final size = _id3Length(head);
      if (size <= 0 || size > _maxTag) return AudioFileTags.none;
      await f.setPosition(0);
      return parseId3(await f.read(math.min(size, length))) ?? AudioFileTags.none;
    }
    if (head.length >= 8 && ascii.decode(head.sublist(4, 8), allowInvalid: true) == 'ftyp') {
      return await readMp4Tags(f);
    }
    if (head.length >= 4 && head[0] == 0x4F && head[1] == 0x67 && head[2] == 0x67 && head[3] == 0x53) {
      // An Ogg file's comments come first; a cover among them may take
      // a few pages more than the first megabyte.
      await f.setPosition(0);
      final first = await f.read(math.min(length, 1 << 20));
      final tags = parseOgg(first);
      if (tags != null || first.length == length) return tags ?? AudioFileTags.none;
      await f.setPosition(0);
      return parseOgg(await f.read(math.min(length, 16 << 20))) ?? AudioFileTags.none;
    }
    return AudioFileTags.none;
  } on Object {
    return AudioFileTags.none;
  } finally {
    await f?.close();
  }
}

// ------------------------------------------------------------------ ID3v2

/// The whole length of the ID3v2 tag [head] starts (its header included,
/// and a 2.4 footer); 0 when it starts none.
int _id3Length(List<int> head) {
  if (head.length < 10 || head[0] != 0x49 || head[1] != 0x44 || head[2] != 0x33) return 0;
  if (head[3] < 2 || head[3] > 4) return 0;
  if (head.sublist(6, 10).any((b) => b >= 0x80)) return 0;
  final footer = head[3] == 4 && (head[5] & 0x10) != 0 ? 10 : 0;
  return 10 + _syncSafe(head, 6) + footer;
}

int _syncSafe(List<int> b, int at) => (b[at] << 21) | (b[at + 1] << 14) | (b[at + 2] << 7) | b[at + 3];

int _u32(List<int> b, int at) => (b[at] << 24) | (b[at + 1] << 16) | (b[at + 2] << 8) | b[at + 3];

int _u16(List<int> b, int at) => (b[at] << 8) | b[at + 1];

/// [b] with the unsynchronisation undone: each 0xFF 0x00 is 0xFF.
Uint8List _resync(Uint8List b) {
  final out = BytesBuilder(copy: false);
  var from = 0;
  for (var i = 0; i + 1 < b.length; i++) {
    if (b[i] == 0xFF && b[i + 1] == 0x00) {
      out.add(Uint8List.sublistView(b, from, i + 1));
      from = i + 2;
      i++;
    }
  }
  out.add(Uint8List.sublistView(b, math.min(from, b.length)));
  return out.takeBytes();
}

/// The tags in [tag], a whole ID3v2 tag from its "ID3"; null when it is
/// none, or a version this does not know.
AudioFileTags? parseId3(Uint8List tag) {
  if (tag.length < 10 || tag[0] != 0x49 || tag[1] != 0x44 || tag[2] != 0x33) return null;
  final major = tag[3];
  if (major < 2 || major > 4) return null;
  final flags = tag[5];
  var body = Uint8List.sublistView(tag, 10, math.min(tag.length, 10 + _syncSafe(tag, 6)));
  if ((flags & 0x80) != 0 && major < 4) body = _resync(body);
  var at = 0;
  if ((flags & 0x40) != 0 && major >= 3 && body.length >= 4) {
    // An extended header: its size counts itself in 2.4, not in 2.3.
    at = major == 3 ? 4 + _u32(body, 0) : _syncSafe(body, 0);
  }
  String? title, artist, albumArtist, album;
  int? track, disc;
  Uint8List? cover;
  var coverIsFront = false;
  final chapters = <ChapterMark>[];
  for (final (id, data) in _id3Frames(body, at, body.length, major)) {
    switch (id) {
      case 'TIT2' || 'TT2':
        title ??= _id3Text(data);
      case 'TPE1' || 'TP1':
        artist ??= _id3Text(data);
      case 'TPE2' || 'TP2':
        albumArtist ??= _id3Text(data);
      case 'TALB' || 'TAL':
        album ??= _id3Text(data);
      case 'TRCK' || 'TRK':
        track ??= _leadingNumber(_id3Text(data));
      case 'TPOS' || 'TPA':
        disc ??= _leadingNumber(_id3Text(data));
      case 'APIC' || 'PIC':
        final picture = _id3Picture(data, legacy: id == 'PIC');
        if (picture != null && (cover == null || (!coverIsFront && picture.front))) {
          cover = picture.bytes;
          coverIsFront = picture.front;
        }
      case 'CHAP':
        final mark = _id3Chapter(data, major, chapters.length);
        if (mark != null) chapters.add(mark);
    }
  }
  chapters.sort((a, b) => a.start.compareTo(b.start));
  return AudioFileTags(
    title: title,
    artist: artist,
    albumArtist: albumArtist,
    album: album,
    track: track,
    disc: disc,
    cover: cover,
    chapters: chapters,
  );
}

/// The frames of an ID3v2.[major] tag's [body], from [from] to [to]: each
/// one's id and data, its own unsynchronisation undone. Compressed and
/// encrypted frames are passed over.
Iterable<(String, Uint8List)> _id3Frames(Uint8List body, int from, int to, int major) sync* {
  final idLength = major == 2 ? 3 : 4;
  final header = major == 2 ? 6 : 10;
  var at = from;
  while (at + header <= to) {
    // Padding.
    if (body[at] == 0) return;
    final id = latin1.decode(Uint8List.sublistView(body, at, at + idLength));
    if (!_frameId.hasMatch(id)) return;
    final int size;
    if (major == 2) {
      size = (body[at + 3] << 16) | (body[at + 4] << 8) | body[at + 5];
    } else if (major == 3 || Uint8List.sublistView(body, at + 4, at + 8).any((b) => b >= 0x80)) {
      // 2.4's sizes are sync-safe; some writers put plain ones there.
      size = _u32(body, at + 4);
    } else {
      size = _syncSafe(body, at + 4);
    }
    final start = at + header;
    final end = start + size;
    if (end > to || size < 0) return;
    at = end;
    var data = Uint8List.sublistView(body, start, end);
    if (major == 3) {
      final f = body[start - 1];
      if ((f & 0xC0) != 0) continue;
      if ((f & 0x20) != 0 && data.isNotEmpty) data = Uint8List.sublistView(data, 1);
    } else if (major == 4) {
      final f = body[start - 1];
      if ((f & 0x0C) != 0) continue;
      if ((f & 0x40) != 0 && data.isNotEmpty) data = Uint8List.sublistView(data, 1);
      if ((f & 0x01) != 0 && data.length >= 4) data = Uint8List.sublistView(data, 4);
      if ((f & 0x02) != 0) data = _resync(data);
    }
    yield (id, data);
  }
}

final _frameId = RegExp(r'^[A-Z0-9]{3,4}$');

/// [bytes] as text in ID3's [encoding]: 0 Latin-1, 1 UTF-16 with a byte
/// order mark, 2 UTF-16 big-endian, 3 UTF-8.
String _decode(List<int> bytes, int encoding) {
  switch (encoding) {
    case 1 || 2:
      var bigEndian = encoding == 2;
      var from = 0;
      if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
        bigEndian = false;
        from = 2;
      } else if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
        bigEndian = true;
        from = 2;
      }
      final units = <int>[
        for (var i = from; i + 1 < bytes.length; i += 2)
          bigEndian ? (bytes[i] << 8) | bytes[i + 1] : bytes[i] | (bytes[i + 1] << 8),
      ];
      return String.fromCharCodes(units);
    case 3:
      return utf8.decode(bytes, allowMalformed: true);
    default:
      return latin1.decode(bytes);
  }
}

/// A text frame's text: its first value (2.4 may hold several), trimmed;
/// null when empty.
String? _id3Text(Uint8List data) {
  if (data.length < 2) return null;
  final text = _decode(Uint8List.sublistView(data, 1), data[0]).split(String.fromCharCode(0)).first.trim();
  return text.isEmpty ? null : text;
}

/// The end of the text starting at [from] in [data], ended by a zero (two,
/// on a two-byte boundary, in UTF-16): (where the zero is, where what
/// follows starts).
(int, int) _terminated(Uint8List data, int from, int encoding) {
  if (encoding == 1 || encoding == 2) {
    for (var i = from; i + 1 < data.length; i += 2) {
      if (data[i] == 0 && data[i + 1] == 0) return (i, i + 2);
    }
    return (data.length, data.length);
  }
  for (var i = from; i < data.length; i++) {
    if (data[i] == 0) return (i, i + 1);
  }
  return (data.length, data.length);
}

/// An APIC frame's picture (PIC in 2.2), and whether it is the front cover.
({Uint8List bytes, bool front})? _id3Picture(Uint8List data, {required bool legacy}) {
  if (data.length < 6) return null;
  final encoding = data[0];
  var at = 1;
  if (legacy) {
    at += 3;
  } else {
    while (at < data.length && data[at] != 0) {
      at++;
    }
    at++;
  }
  if (at >= data.length) return null;
  final type = data[at++];
  final (_, next) = _terminated(data, at, encoding);
  if (next >= data.length) return null;
  final bytes = Uint8List.fromList(Uint8List.sublistView(data, next));
  if (!_isPicture(bytes)) return null;
  return (bytes: bytes, front: type == 3);
}

/// A CHAP frame: its start, and the title in its TIT2 (else "Chapter n").
ChapterMark? _id3Chapter(Uint8List data, int major, int index) {
  final (idEnd, next) = _terminated(data, 0, 0);
  if (idEnd >= data.length || next + 16 > data.length) return null;
  final start = _u32(data, next);
  String? title;
  for (final (id, sub) in _id3Frames(data, next + 16, data.length, major)) {
    if (id == 'TIT2') title ??= _id3Text(sub);
  }
  return ChapterMark(Duration(milliseconds: start), title ?? 'Chapter ${index + 1}');
}

int? _leadingNumber(String? text) {
  final m = RegExp(r'^\s*(\d+)').firstMatch(text ?? '');
  return m == null ? null : int.tryParse(m.group(1)!);
}

bool _isPicture(List<int> b) =>
    (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) ||
    (b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47);

// -------------------------------------------------------------------- MP4

/// The tags of the MP4 file open in [f]: its moov read whole, and the
/// QuickTime chapter track's titles read from where they are in the file.
Future<AudioFileTags> readMp4Tags(RandomAccessFile f) async {
  final top = await mp4TopBoxes(f);
  final moov = top.where((b) => b.type == 'moov').firstOrNull;
  if (moov == null || moov.size > _maxTag) return AudioFileTags.none;
  await f.setPosition(moov.offset);
  final bytes = await f.read(moov.size);
  return parseMp4Moov(bytes, readAt: (offset, length) async {
    await f.setPosition(offset);
    return f.read(length);
  });
}

/// The tags in [moov], a whole moov box. [readAt] reads [length] bytes of
/// the file at [offset]: the chapter track's samples, which are in mdat.
/// Without it, only the Nero chapters are found.
Future<AudioFileTags> parseMp4Moov(Uint8List moov, {Future<Uint8List> Function(int offset, int length)? readAt}) async {
  final head = mp4Children(moov, 0, moov.length).firstOrNull;
  if (head == null || head.type != 'moov') return AudioFileTags.none;
  final kids = mp4Children(moov, head.offset + head.header, head.end);
  Mp4Box? child(Mp4Box box, String type) =>
      mp4Children(moov, box.offset + box.header, box.end).where((c) => c.type == type).firstOrNull;
  Mp4Box? path(Mp4Box from, List<String> types) {
    Mp4Box? at = from;
    for (final t in types) {
      if (at == null) return null;
      at = child(at, t);
    }
    return at;
  }

  Duration? duration;
  final mvhd = kids.where((b) => b.type == 'mvhd').firstOrNull;
  if (mvhd != null) duration = _mvhdDuration(moov, mvhd);

  String? title, artist, albumArtist, album;
  int? track, disc;
  Uint8List? cover;
  var chapters = <ChapterMark>[];
  final udta = kids.where((b) => b.type == 'udta').firstOrNull;
  if (udta != null) {
    final chpl = child(udta, 'chpl');
    if (chpl != null) chapters = _chpl(moov, chpl);
    final meta = child(udta, 'meta');
    if (meta != null) {
      // A full box in MP4 (four bytes of version and flags first), a plain
      // one in QuickTime's own files.
      var from = meta.offset + meta.header;
      if (from + 8 <= meta.end && ascii.decode(moov.sublist(from + 4, from + 8), allowInvalid: true) != 'hdlr') {
        from += 4;
      }
      final ilst = mp4Children(moov, from, meta.end).where((c) => c.type == 'ilst').firstOrNull;
      if (ilst != null) {
        for (final item in mp4Children(moov, ilst.offset + ilst.header, ilst.end)) {
          final data = child(item, 'data');
          if (data == null || data.size < data.header + 8) continue;
          final value = Uint8List.sublistView(moov, data.offset + data.header + 8, data.end);
          String? text() {
            final t = utf8.decode(value, allowMalformed: true).trim();
            return t.isEmpty ? null : t;
          }

          // The copyright sign that starts Apple's text items, as '@'.
          final key = item.type.codeUnitAt(0) == 0xA9 ? '@${item.type.substring(1)}' : item.type;
          switch (key) {
            case '@nam':
              title ??= text();
            case '@ART':
              artist ??= text();
            case 'aART':
              albumArtist ??= text();
            case '@alb':
              album ??= text();
            case 'trkn':
              if (value.length >= 4) track ??= _u16(value, 2);
            case 'disk':
              if (value.length >= 4) disc ??= _u16(value, 2);
            case 'covr':
              if (_isPicture(value)) cover ??= Uint8List.fromList(value);
          }
        }
      }
    }
  }

  // Apple's chapters: a text track the audio's tref/chap names, a sample
  // a chapter. Preferred to chpl when both are there (iTunes writes it;
  // chpl is often a converter's copy).
  if (readAt != null) {
    final traks = kids.where((b) => b.type == 'trak').toList();
    final byId = <int, Mp4Box>{};
    final wanted = <int>[];
    for (final t in traks) {
      final tkhd = child(t, 'tkhd');
      if (tkhd != null) {
        final at = tkhd.offset + tkhd.header;
        final version = moov[at];
        final idAt = at + (version == 1 ? 20 : 12);
        if (idAt + 4 <= tkhd.end) byId[_u32(moov, idAt)] = t;
      }
      final chap = path(t, ['tref', 'chap']);
      if (chap != null) {
        for (var i = chap.offset + chap.header; i + 4 <= chap.end; i += 4) {
          wanted.add(_u32(moov, i));
        }
      }
    }
    for (final id in wanted) {
      final t = byId[id];
      if (t == null) continue;
      final found = await _chapterTrack(moov, t, path, readAt);
      if (found.isNotEmpty) {
        chapters = found;
        break;
      }
    }
  }
  return AudioFileTags(
    title: title,
    artist: artist,
    albumArtist: albumArtist,
    album: album,
    track: track == 0 ? null : track,
    disc: disc == 0 ? null : disc,
    cover: cover,
    chapters: chapters,
    duration: duration,
  );
}

Duration? _mvhdDuration(Uint8List b, Mp4Box mvhd) {
  final at = mvhd.offset + mvhd.header;
  final d = ByteData.sublistView(b);
  final version = b[at];
  final int scale, length;
  if (version == 1) {
    if (at + 32 > mvhd.end) return null;
    scale = d.getUint32(at + 20);
    length = d.getUint64(at + 24);
  } else {
    if (at + 20 > mvhd.end) return null;
    scale = d.getUint32(at + 12);
    length = d.getUint32(at + 16);
  }
  if (scale == 0 || length == 0) return null;
  return Duration(microseconds: (length * 1000000 / scale).round());
}

/// A Nero `chpl` box's chapters: each start in units of 100 ns, and its
/// title (as ffmpeg reads it: version 1 has four bytes more before the
/// count).
List<ChapterMark> _chpl(Uint8List b, Mp4Box chpl) {
  final d = ByteData.sublistView(b);
  var at = chpl.offset + chpl.header;
  if (at + 5 > chpl.end) return const [];
  final version = b[at];
  at += 4;
  if (version != 0) at += 4;
  if (at >= chpl.end) return const [];
  final count = b[at++];
  final out = <ChapterMark>[];
  for (var i = 0; i < count && at + 9 <= chpl.end; i++) {
    final start = d.getUint64(at);
    final length = b[at + 8];
    if (at + 9 + length > chpl.end) break;
    final title = utf8.decode(b.sublist(at + 9, at + 9 + length), allowMalformed: true).trim();
    out.add(ChapterMark(Duration(microseconds: start ~/ 10), title.isEmpty ? 'Chapter ${i + 1}' : title));
    at += 9 + length;
  }
  out.sort((a, b) => a.start.compareTo(b.start));
  return out;
}

/// A QuickTime chapter track's chapters: when each sample starts (its
/// stts), where it is in the file (stsc, stsz, stco or co64), and the text
/// it holds (a 16-bit length, then UTF-8, or UTF-16 with its mark).
Future<List<ChapterMark>> _chapterTrack(
  Uint8List b,
  Mp4Box trak,
  Mp4Box? Function(Mp4Box, List<String>) path,
  Future<Uint8List> Function(int, int) readAt,
) async {
  final d = ByteData.sublistView(b);
  final mdhd = path(trak, ['mdia', 'mdhd']);
  final stbl = path(trak, ['mdia', 'minf', 'stbl']);
  if (mdhd == null || stbl == null) return const [];
  final mh = mdhd.offset + mdhd.header;
  final scale = b[mh] == 1 ? d.getUint32(mh + 20) : d.getUint32(mh + 12);
  if (scale == 0) return const [];
  Mp4Box? box(String type) => path(stbl, [type]);
  final stts = box('stts'), stsz = box('stsz'), stsc = box('stsc');
  final stco = box('stco'), co64 = box('co64');
  if (stts == null || stsz == null || stsc == null || (stco == null && co64 == null)) return const [];

  // Starts, in the track's time units.
  final starts = <int>[];
  var t = 0;
  final timeCount = d.getUint32(stts.offset + stts.header + 4);
  for (var i = 0; i < timeCount && starts.length < 10000; i++) {
    final at = stts.offset + stts.header + 8 + i * 8;
    if (at + 8 > stts.end) break;
    final n = d.getUint32(at);
    final delta = d.getUint32(at + 4);
    for (var k = 0; k < n && starts.length < 10000; k++) {
      starts.add(t);
      t += delta;
    }
  }
  // Sizes.
  final sz = stsz.offset + stsz.header;
  final fixed = d.getUint32(sz + 4);
  final sampleCount = math.min(d.getUint32(sz + 8), 10000);
  int sizeOf(int i) => fixed != 0 ? fixed : (sz + 12 + i * 4 + 4 <= stsz.end ? d.getUint32(sz + 12 + i * 4) : 0);
  // Chunks.
  final chunks = <int>[];
  if (co64 != null) {
    final n = d.getUint32(co64.offset + co64.header + 4);
    for (var i = 0; i < n; i++) {
      final at = co64.offset + co64.header + 8 + i * 8;
      if (at + 8 > co64.end) break;
      chunks.add(d.getUint64(at));
    }
  } else {
    final n = d.getUint32(stco!.offset + stco.header + 4);
    for (var i = 0; i < n; i++) {
      final at = stco.offset + stco.header + 8 + i * 4;
      if (at + 4 > stco.end) break;
      chunks.add(d.getUint32(at));
    }
  }
  // Samples per chunk, from the chunk each run of them starts at.
  final runs = <(int, int)>[];
  final runCount = d.getUint32(stsc.offset + stsc.header + 4);
  for (var i = 0; i < runCount; i++) {
    final at = stsc.offset + stsc.header + 8 + i * 12;
    if (at + 12 > stsc.end) break;
    runs.add((d.getUint32(at), d.getUint32(at + 4)));
  }
  if (runs.isEmpty || chunks.isEmpty) return const [];
  final offsets = <int>[];
  var run = 0;
  for (var c = 0; c < chunks.length && offsets.length < sampleCount; c++) {
    while (run + 1 < runs.length && runs[run + 1].$1 <= c + 1) {
      run++;
    }
    var at = chunks[c];
    for (var k = 0; k < runs[run].$2 && offsets.length < sampleCount; k++) {
      offsets.add(at);
      at += sizeOf(offsets.length - 1);
    }
  }
  final out = <ChapterMark>[];
  for (var i = 0; i < offsets.length && i < starts.length; i++) {
    final size = sizeOf(i);
    var title = '';
    if (size >= 2) {
      final sample = await readAt(offsets[i], math.min(size, 2 + 1024));
      if (sample.length >= 2) {
        final length = math.min(_u16(sample, 0), sample.length - 2);
        final text = Uint8List.sublistView(sample, 2, 2 + length);
        title = (text.length >= 2 && text[0] == 0xFE && text[1] == 0xFF
                ? _decode(text, 1)
                : utf8.decode(text, allowMalformed: true))
            .trim();
      }
    }
    out.add(ChapterMark(
        Duration(microseconds: (starts[i] * 1000000 / scale).round()), title.isEmpty ? 'Chapter ${i + 1}' : title));
  }
  return out;
}

// -------------------------------------------------------------------- Ogg

/// The comments at the start of an Ogg file ([head], its first bytes): an
/// Opus or a Vorbis stream's second packet. Null when they are not all
/// there, or it is neither.
AudioFileTags? parseOgg(Uint8List head) {
  final packets = <Uint8List>[];
  final packet = BytesBuilder(copy: false);
  int? serial;
  var at = 0;
  pages:
  while (at + 27 <= head.length && packets.length < 2) {
    if (head[at] != 0x4F || head[at + 1] != 0x67 || head[at + 2] != 0x67 || head[at + 3] != 0x53) break;
    final s = head[at + 14] | (head[at + 15] << 8) | (head[at + 16] << 16) | (head[at + 17] << 24);
    final segments = head[at + 26];
    if (at + 27 + segments > head.length) break;
    var data = at + 27 + segments;
    final mine = (serial ??= s) == s;
    for (var i = 0; i < segments; i++) {
      final lace = head[at + 27 + i];
      if (data + lace > head.length) break pages;
      if (mine) packet.add(Uint8List.sublistView(head, data, data + lace));
      data += lace;
      if (mine && lace < 255) {
        packets.add(packet.takeBytes());
        if (packets.length == 2) break pages;
      }
    }
    at = data;
  }
  if (packets.length < 2) return null;
  final c = packets[1];
  int from;
  if (c.length >= 8 && ascii.decode(c.sublist(0, 8), allowInvalid: true) == 'OpusTags') {
    from = 8;
  } else if (c.length >= 7 && c[0] == 3 && ascii.decode(c.sublist(1, 7), allowInvalid: true) == 'vorbis') {
    from = 7;
  } else {
    return null;
  }
  return parseVorbisComments(c, from);
}

/// Vorbis comments ("KEY=value", as Ogg Opus and Vorbis keep them) in [c]
/// from [from]: the vendor, then the comments. Chapters are CHAPTERnnn
/// (a start, "00:01:02.500") with CHAPTERnnnNAME.
AudioFileTags? parseVorbisComments(Uint8List c, int from) {
  int le32(int at) => c[at] | (c[at + 1] << 8) | (c[at + 2] << 16) | (c[at + 3] << 24);
  var at = from;
  if (at + 4 > c.length) return null;
  at += 4 + le32(at);
  if (at + 4 > c.length) return null;
  final count = le32(at);
  at += 4;
  final values = <String, String>{};
  for (var i = 0; i < count && at + 4 <= c.length; i++) {
    final length = le32(at);
    at += 4;
    if (length < 0 || at + length > c.length) break;
    final text = utf8.decode(Uint8List.sublistView(c, at, at + length), allowMalformed: true);
    at += length;
    final eq = text.indexOf('=');
    if (eq <= 0) continue;
    values.putIfAbsent(text.substring(0, eq).toUpperCase(), () => text.substring(eq + 1));
  }
  String? v(String key) {
    final t = values[key]?.trim();
    return t == null || t.isEmpty ? null : t;
  }

  Uint8List? cover;
  final block = v('METADATA_BLOCK_PICTURE');
  if (block != null) cover = _flacPicture(block);
  final old = v('COVERART');
  if (cover == null && old != null) {
    try {
      final b = base64.decode(old);
      if (_isPicture(b)) cover = b;
    } on FormatException {
      // No cover.
    }
  }
  final chapters = <ChapterMark>[];
  for (var n = 0; n < 1000; n++) {
    final key = 'CHAPTER${n.toString().padLeft(3, '0')}';
    final start = _clock(values[key]);
    if (start == null) {
      if (n > 1) break;
      continue;
    }
    final name = v('${key}NAME');
    chapters.add(ChapterMark(start, name ?? 'Chapter ${chapters.length + 1}'));
  }
  chapters.sort((a, b) => a.start.compareTo(b.start));
  return AudioFileTags(
    title: v('TITLE'),
    artist: v('ARTIST'),
    albumArtist: v('ALBUMARTIST') ?? v('ALBUM ARTIST'),
    album: v('ALBUM'),
    track: _leadingNumber(v('TRACKNUMBER')),
    disc: _leadingNumber(v('DISCNUMBER')),
    cover: cover,
    chapters: chapters,
  );
}

/// "01:02:03.500" (or "02:03", "3.5") as a time.
Duration? _clock(String? text) {
  final t = text?.trim();
  if (t == null || t.isEmpty) return null;
  final parts = t.split(':');
  if (parts.length > 3) return null;
  var seconds = 0.0;
  for (final p in parts) {
    final n = double.tryParse(p);
    if (n == null || n < 0) return null;
    seconds = seconds * 60 + n;
  }
  return Duration(microseconds: (seconds * 1000000).round());
}

/// The picture in a FLAC picture block, base64 (METADATA_BLOCK_PICTURE).
Uint8List? _flacPicture(String base) {
  try {
    final b = base64.decode(base.replaceAll(RegExp(r'\s'), ''));
    var at = 4;
    final mime = _u32(b, at);
    at += 4 + mime;
    final description = _u32(b, at);
    at += 4 + description + 16;
    final length = _u32(b, at);
    at += 4;
    if (at + length > b.length) return null;
    final picture = Uint8List.sublistView(b, at, at + length);
    return _isPicture(picture) ? Uint8List.fromList(picture) : null;
  } on Object {
    return null;
  }
}
