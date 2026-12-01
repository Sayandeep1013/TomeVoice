// A save as WAV: the header AudioExport.kt and wav_chapters.dart write the
// same way, and a book's chapters as cue points with their labels, and the
// file's tags, written after the samples, which never move.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/mp4_chapters.dart';
import 'package:tomevoice_spike/wav_chapters.dart';

import 'wav_fixtures.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('tomevoice_wav'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('the header: 16-bit PCM, one channel, at the rate given, its sizes right', () {
    final h = wavHeader(sampleRate: 22050, dataBytes: 1000, after: 60);
    expect(h, hasLength(wavHeaderBytes));
    final d = ByteData.sublistView(h);
    expect(ascii.decode(h.sublist(0, 4)), 'RIFF');
    expect(d.getUint32(4, Endian.little), 36 + 1000 + 60);
    expect(ascii.decode(h.sublist(8, 16)), 'WAVEfmt ');
    expect(d.getUint32(16, Endian.little), 16);
    expect(d.getUint16(20, Endian.little), 1, reason: 'PCM');
    expect(d.getUint16(22, Endian.little), 1, reason: 'mono');
    expect(d.getUint32(24, Endian.little), 22050);
    expect(d.getUint32(28, Endian.little), 44100, reason: 'bytes a second');
    expect(d.getUint16(32, Endian.little), 2);
    expect(d.getUint16(34, Endian.little), 16);
    expect(ascii.decode(h.sublist(36, 40)), 'data');
    expect(d.getUint32(40, Endian.little), 1000);
    // Past 2 GB the sizes are still read as unsigned.
    final big = ByteData.sublistView(wavHeader(sampleRate: 24000, dataBytes: 3000000000));
    expect(big.getUint32(40, Endian.little), 3000000000);
  });

  test("a book: each chapter a cue point at its sample, named, and the book's tags", () async {
    final path = '${tmp.path}/book.wav';
    final wav = fakeWav(48000 * 3);
    File(path).writeAsBytesSync(wav);
    final e = String.fromCharCode(0xE9);
    await writeWavChapters(
      path,
      sampleRate: 24000,
      marks: [
        const ChapterMark(Duration.zero, 'Chapter 1'),
        // A frame's own time, as the renderer works it out from the frame.
        ChapterMark(const Duration(microseconds: 30001 * 1000000 ~/ 24000), 'Chapter 2: Caf$e'),
        const ChapterMark(Duration(seconds: 2), 'Odd'),
      ],
      tags: const AudioTags(title: 'Emma', artist: 'Jane Austen', album: 'Emma', genre: 'Audiobook', audiobook: true),
    );
    final b = File(path).readAsBytesSync();
    final chunks = chunksOf(b);
    expect(chunks.map((c) => c.id), ['fmt ', 'data', 'cue ', 'LIST', 'LIST']);
    final data = chunks[1].data;
    expect(data, wav.sublist(wavHeaderBytes), reason: 'the samples changed');

    final cue = ByteData.sublistView(chunks[2].data);
    expect(cue.getUint32(0, Endian.little), 3);
    expect(chunks[2].data.length, 4 + 24 * 3);
    final points = [
      for (var i = 0; i < 3; i++)
        (
          id: cue.getUint32(4 + 24 * i, Endian.little),
          position: cue.getUint32(8 + 24 * i, Endian.little),
          chunk: ascii.decode(chunks[2].data.sublist(12 + 24 * i, 16 + 24 * i)),
          offset: cue.getUint32(24 + 24 * i, Endian.little),
        ),
    ];
    expect(points.map((p) => p.id), [1, 2, 3]);
    expect(points.map((p) => p.offset), [0, 30001, 48000], reason: 'a chapter not at its sample');
    expect(points.map((p) => p.position), [0, 30001, 48000]);
    expect(points.map((p) => p.chunk), everyElement('data'));

    final labels = listOf(chunks[3].data, 'adtl');
    expect(labels.map((l) => l.id), everyElement('labl'));
    expect([for (final l in labels) ByteData.sublistView(l.data).getUint32(0, Endian.little)], [1, 2, 3]);
    expect([for (final l in labels) zeroEnded(l.data.sublist(4))], ['Chapter 1', 'Chapter 2: Caf$e', 'Odd']);

    final info = {for (final t in listOf(chunks[4].data, 'INFO')) t.id: zeroEnded(t.data)};
    expect(info, {'INAM': 'Emma', 'IART': 'Jane Austen', 'IPRD': 'Emma', 'IGNR': 'Audiobook'});
  });

  test('a chapter: no cue points, its tags only; written again, the same file', () async {
    final path = '${tmp.path}/chapter.wav';
    File(path).writeAsBytesSync(fakeWav(1001, rate: 16000));
    const tags = AudioTags(title: 'Emma - Chapter 2', genre: 'Audiobook');
    await writeWavChapters(path, sampleRate: 16000, tags: tags);
    final once = File(path).readAsBytesSync();
    final chunks = chunksOf(once);
    expect(chunks.map((c) => c.id), ['fmt ', 'data', 'LIST']);
    expect(chunks[1].data.length, 1000, reason: 'a half sample counted');
    expect(ByteData.sublistView(chunks[0].data).getUint32(4, Endian.little), 16000);
    final info = {for (final t in listOf(chunks[2].data, 'INFO')) t.id: zeroEnded(t.data)};
    expect(info, {'INAM': 'Emma - Chapter 2', 'IGNR': 'Audiobook'});

    // Written again (the tags replaced), nothing doubles.
    await writeWavChapters(path, sampleRate: 16000, tags: tags);
    expect(File(path).readAsBytesSync(), once);
  });

  test('no marks and no names: the samples alone, a sound WAV still', () async {
    final path = '${tmp.path}/bare.wav';
    File(path).writeAsBytesSync(fakeWav(200));
    await writeWavChapters(path, sampleRate: 24000, tags: const AudioTags());
    expect(chunksOf(File(path).readAsBytesSync()).map((c) => c.id), ['fmt ', 'data']);
  });

  test('anything else is not taken for a WAV', () async {
    final path = '${tmp.path}/not.wav';
    File(path).writeAsBytesSync(List.filled(100, 1));
    await expectLater(writeWavChapters(path, sampleRate: 24000), throwsFormatException);
  });

  test('cue points and frames: a time back to its own sample', () {
    for (final rate in [16000, 22050, 24000, 44100]) {
      for (final frame in [0, 1, 12345, 24000 * 3600 * 20]) {
        expect(frameOf(Duration(microseconds: frame * 1000000 ~/ rate), rate), frame, reason: '$frame at $rate');
      }
    }
  });
}
