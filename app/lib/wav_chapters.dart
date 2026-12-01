import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'mp4_chapters.dart' show AudioTags, ChapterMark, utf8Within;

/// A save as a WAV file: 16-bit PCM, mono, at the voice's own rate, with a
/// book's chapters and the file's tags written in once it is made.
///
/// AudioExport.kt writes the samples after a 44-byte header (RIFF, fmt,
/// data). Here, the header is written again from what is on disk, and after
/// the samples go a `cue ` chunk, a point where each chapter starts, with a
/// `LIST`/`adtl` chunk naming each point (`labl`): the players and editors
/// that read WAV cue points show them as chapters. Tags are a `LIST`/`INFO`
/// chunk: title, artist, album, genre (a WAV has no place players read for
/// a cover). Text is UTF-8, as most players now read it.
///
/// A WAV's sizes are 32-bit: a file holds at most 4 GB ([maxWavBytes]),
/// about 24 hours at 24,000 samples a second. The audio is never moved.

/// The header AudioExport.kt writes before the samples.
const wavHeaderBytes = 44;

/// The most a WAV file holds: its RIFF size is a 32-bit count of the bytes
/// after the first eight.
const maxWavBytes = 0xFFFFFFFF;

/// The most bytes of a chapter's title, or a tag.
const _maxTextBytes = 1024;

/// The header of a WAV file of [dataBytes] of 16-bit mono samples at
/// [sampleRate], with [after] bytes of chunks after them.
Uint8List wavHeader({required int sampleRate, required int dataBytes, int after = 0}) {
  final d = ByteData(wavHeaderBytes);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      d.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  d.setUint32(4, wavHeaderBytes - 8 + dataBytes + after, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  d
    ..setUint32(16, 16, Endian.little)
    // PCM, one channel.
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, sampleRate, Endian.little)
    // Bytes a second, and a sample's bytes.
    ..setUint32(28, sampleRate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  d.setUint32(40, dataBytes, Endian.little);
  return d.buffer.asUint8List();
}

/// The chunks that go after the samples: [marks] as cue points with their
/// titles (none for no marks), and [tags] (none if it names nothing).
Uint8List wavChapterChunks({required int sampleRate, List<ChapterMark> marks = const [], AudioTags? tags}) {
  final b = BytesBuilder(copy: false);
  if (marks.isNotEmpty) {
    // Each point: its number, where it plays in order, the chunk it is in
    // ("data", from its start), and the sample it is at.
    final cue = ByteData(4 + 24 * marks.length)..setUint32(0, marks.length, Endian.little);
    for (var i = 0; i < marks.length; i++) {
      final frame = frameOf(marks[i].start, sampleRate);
      final at = 4 + 24 * i;
      cue
        ..setUint32(at, i + 1, Endian.little)
        ..setUint32(at + 4, frame, Endian.little)
        ..setUint32(at + 8, _fourCC('data'), Endian.little)
        ..setUint32(at + 12, 0, Endian.little)
        ..setUint32(at + 16, 0, Endian.little)
        ..setUint32(at + 20, frame, Endian.little);
    }
    b.add(_chunk('cue ', cue.buffer.asUint8List()));
    final labels = BytesBuilder(copy: false)..add(ascii.encode('adtl'));
    for (var i = 0; i < marks.length; i++) {
      final id = ByteData(4)..setUint32(0, i + 1, Endian.little);
      labels.add(_chunk('labl', [...id.buffer.asUint8List(), ...utf8Within(marks[i].title, _maxTextBytes), 0]));
    }
    b.add(_chunk('LIST', labels.takeBytes()));
  }
  if (tags != null) {
    final info = BytesBuilder(copy: false);
    for (final (id, value) in [
      ('INAM', tags.title),
      ('IART', tags.artist),
      ('IPRD', tags.album),
      ('IGNR', tags.genre),
    ]) {
      if (value == null || value.trim().isEmpty) continue;
      info.add(_chunk(id, [...utf8Within(value, _maxTextBytes), 0]));
    }
    if (info.length > 0) b.add(_chunk('LIST', [...ascii.encode('INFO'), ...info.takeBytes()]));
  }
  return b.takeBytes();
}

/// The sample [start] is at, at [sampleRate].
int frameOf(Duration start, int sampleRate) => (start.inMicroseconds * sampleRate / 1000000).round();

/// Write [marks] and [tags] into the WAV file at [path] (16-bit mono at
/// [sampleRate], as AudioExport.kt leaves it), in place: its header made
/// right for the samples on disk, the chunks after them, anything that was
/// after them replaced. The samples are never changed.
Future<void> writeWavChapters(
  String path, {
  required int sampleRate,
  List<ChapterMark> marks = const [],
  AudioTags? tags,
}) async {
  // Read and write, at no end: append mode keeps what is there.
  final f = await File(path).open(mode: FileMode.append);
  try {
    final length = await f.length();
    await f.setPosition(0);
    final head = await f.read(wavHeaderBytes);
    if (head.length < wavHeaderBytes ||
        ascii.decode(head.sublist(0, 4), allowInvalid: true) != 'RIFF' ||
        ascii.decode(head.sublist(8, 12), allowInvalid: true) != 'WAVE') {
      throw const FormatException('The audio is not a WAV file');
    }
    // The samples, as many as the header says (AudioExport.kt fills it in
    // at the end, and so does this, so chunks after them are not taken for
    // sound), or, with no size there, all the rest of the file. Whole
    // samples only: the last odd byte, if any, is not one.
    final said = ByteData.sublistView(head).getUint32(40, Endian.little);
    final data = (said > 0 && said <= length - wavHeaderBytes ? said : length - wavHeaderBytes) & ~1;
    final tail = wavChapterChunks(sampleRate: sampleRate, marks: marks, tags: tags);
    if (wavHeaderBytes - 8 + data + tail.length > maxWavBytes) {
      throw const FormatException('Too long for one WAV file, which holds at most 4 GB');
    }
    await f.setPosition(0);
    await f.writeFrom(wavHeader(sampleRate: sampleRate, dataBytes: data, after: tail.length));
    await f.setPosition(wavHeaderBytes + data);
    await f.writeFrom(tail);
    await f.truncate(wavHeaderBytes + data + tail.length);
    await f.flush();
  } finally {
    await f.close();
  }
}

/// A chunk: [id], the size of [payload], and it, padded to an even length
/// (the pad byte not counted in the size).
Uint8List _chunk(String id, List<int> payload) {
  final out = Uint8List(8 + payload.length + (payload.length & 1));
  out.setRange(0, 4, ascii.encode(id));
  ByteData.sublistView(out).setUint32(4, payload.length, Endian.little);
  out.setRange(8, 8 + payload.length, payload);
  return out;
}

/// [id]'s four letters as a little-endian number: as they lie in the file.
int _fourCC(String id) => ByteData.sublistView(ascii.encode(id)).getUint32(0, Endian.little);
