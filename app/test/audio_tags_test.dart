// An audiobook's own tags, cover and chapters, read from its files: an
// MP3's ID3v2 tag (2.2, 2.3 and 2.4, with CHAP frames), an M4B's iTunes
// items, Nero chpl box and QuickTime chapter track, and an Opus file's
// comments. Each fixture is built here, a few hundred bytes.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/audio_tags.dart';
import 'package:tomevoice_spike/mp3_chapters.dart';
import 'package:tomevoice_spike/mp4_chapters.dart';

import 'mp3_fixtures.dart';
import 'mp4_fixtures.dart';

/// A JPEG's first bytes: enough to be taken for one.
final _jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 5, 6]);

List<int> _u32(int v) => [(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];
List<int> _u16(int v) => [(v >> 8) & 0xFF, v & 0xFF];
List<int> _le32(int v) => [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];
List<int> _syncSafe(int n) => [(n >> 21) & 0x7F, (n >> 14) & 0x7F, (n >> 7) & 0x7F, n & 0x7F];

/// An ID3v2.4 frame (sync-safe size, no flags).
List<int> _frame24(String id, List<int> data) => [...ascii.encode(id), ..._syncSafe(data.length), 0, 0, ...data];

/// An ID3v2.4 tag of [frames].
Uint8List _tag24(List<List<int>> frames) {
  final body = [for (final f in frames) ...f];
  return Uint8List.fromList([...ascii.encode('ID3'), 4, 0, 0, ..._syncSafe(body.length), ...body]);
}

/// A full box: version, flags, then [body].
Uint8List _full(String type, List<int> body, {int version = 0}) => mp4Box(type, [version, 0, 0, 0, ...body]);

Future<String> _file(Directory dir, String name, List<int> bytes) async {
  final f = File('${dir.path}/$name');
  await f.writeAsBytes(bytes);
  return f.path;
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('tv_audio_tags'));
  tearDown(() => tmp.deleteSync(recursive: true));

  group('an MP3', () {
    test('ID3v2.3 as TomeVoice writes it: tags, cover and CHAP chapters', () async {
      final tag = id3Tag(
        tags: AudioTags(title: 'Part One', artist: 'Jane Austen', album: 'Emma', cover: _jpeg),
        marks: const [
          ChapterMark(Duration.zero, 'Opening'),
          ChapterMark(Duration(minutes: 3, seconds: 2), 'Highbury'),
          ChapterMark(Duration(minutes: 9), 'Mr Knightley'),
        ],
        length: const Duration(minutes: 20),
      );
      final path = await _file(tmp, 'emma.mp3', [...tag, ...fakeFrames]);
      final t = await readAudioTags(path);
      expect((t.title, t.artist, t.album), ('Part One', 'Jane Austen', 'Emma'));
      expect(t.cover, _jpeg);
      expect([
        for (final c in t.chapters) (c.start, c.title)
      ], [
        (Duration.zero, 'Opening'),
        (const Duration(minutes: 3, seconds: 2), 'Highbury'),
        (const Duration(minutes: 9), 'Mr Knightley'),
      ]);
    });

    test('ID3v2.4: UTF-8 and UTF-16 text, track and disc numbers, the front cover over another picture', () async {
      List<int> picture(int type, List<int> bytes) =>
          [0, ...ascii.encode('image/jpeg'), 0, type, ...ascii.encode('d'), 0, ...bytes];
      final back = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE1, 9, 9]);
      final tag = _tag24([
        _frame24('TIT2', [3, ...utf8.encode('Pather Panchali – ১')]),
        // UTF-16 with its byte order mark, little-endian.
        _frame24('TPE1', [
          1,
          0xFF,
          0xFE,
          for (final c in 'Bibhutibhushan'.codeUnits) ...[c, 0]
        ]),
        _frame24('TPE2', [0, ...latin1.encode('Narrator Ltd')]),
        _frame24('TALB', [3, ...utf8.encode('Pather Panchali')]),
        _frame24('TRCK', [0, ...ascii.encode('3/12')]),
        _frame24('TPOS', [0, ...ascii.encode('2/2')]),
        _frame24('APIC', picture(4, back)),
        _frame24('APIC', picture(3, _jpeg)),
      ]);
      final t = parseId3(tag)!;
      expect(t.title, 'Pather Panchali – ১');
      expect(t.artist, 'Bibhutibhushan');
      expect(t.albumArtist, 'Narrator Ltd');
      expect(t.album, 'Pather Panchali');
      expect((t.track, t.disc), (3, 2));
      expect(t.cover, _jpeg, reason: 'the front cover, not the back');
    });

    test('ID3v2.2: three-letter frames', () async {
      List<int> frame(String id, List<int> data) =>
          [...ascii.encode(id), (data.length >> 16) & 0xFF, (data.length >> 8) & 0xFF, data.length & 0xFF, ...data];
      final body = [
        ...frame('TT2', [0, ...ascii.encode('Old Tag')]),
        ...frame('TP1', [0, ...ascii.encode('Someone')]),
        ...frame('TAL', [0, ...ascii.encode('An Album')]),
        ...frame('TRK', [0, ...ascii.encode('7')]),
        ...frame('PIC', [0, ...ascii.encode('JPG'), 3, 0, ..._jpeg]),
      ];
      final tag = Uint8List.fromList([...ascii.encode('ID3'), 2, 0, 0, ..._syncSafe(body.length), ...body]);
      final path = await _file(tmp, 'old.mp3', [...tag, ...fakeFrames]);
      final t = await readAudioTags(path);
      expect((t.title, t.artist, t.album, t.track), ('Old Tag', 'Someone', 'An Album', 7));
      expect(t.cover, _jpeg);
    });

    test('a file with no tag, or not audio, has none; nothing throws', () async {
      final bare = await _file(tmp, 'bare.mp3', fakeFrames);
      expect((await readAudioTags(bare)).title, isNull);
      final cut = await _file(tmp, 'cut.mp3', [...ascii.encode('ID3'), 3, 0, 0, 0, 0, 0x7F, 0x7F, 1, 2]);
      expect((await readAudioTags(cut)).chapters, isEmpty);
      expect((await readAudioTags('${tmp.path}/missing.mp3')).title, isNull);
    });
  });

  group('an M4B', () {
    test('iTunes items, cover and Nero chapters, as TomeVoice writes them', () async {
      final made = fakeMp4(moovFirst: false);
      final path = await _file(tmp, 'book.m4b', made.bytes);
      await writeChaptersAndTags(
        path,
        marks: const [
          ChapterMark(Duration.zero, 'Prologue'),
          ChapterMark(Duration(minutes: 12, milliseconds: 500), 'One'),
        ],
        tags: AudioTags(
            title: 'The Book', artist: 'A. Writer', album: 'The Book (Unabridged)', cover: _jpeg, audiobook: true),
      );
      final t = await readAudioTags(path);
      expect((t.title, t.artist, t.album), ('The Book', 'A. Writer', 'The Book (Unabridged)'));
      expect(t.cover, _jpeg);
      expect([
        for (final c in t.chapters) (c.start, c.title)
      ], [
        (Duration.zero, 'Prologue'),
        (const Duration(minutes: 12, milliseconds: 500), 'One'),
      ]);
    });

    test('a QuickTime chapter track: its titles read from mdat; preferred to chpl', () async {
      // Two chapters in a text track (id 2) the audio track (id 1) names
      // in its tref/chap, timescale 1000; the titles in mdat, one chunk.
      final titles = ['Chapter the First', 'Café'];
      final samples = [
        for (final t in titles) [..._u16(utf8.encode(t).length), ...utf8.encode(t)]
      ];
      final ftyp = mp4Box('ftyp', [...ascii.encode('M4B '), 0, 0, 0, 0]);
      final mdat = mp4Box('mdat', [for (final s in samples) ...s]);
      Uint8List moov(int chunkAt) => mp4Box('moov', [
            ..._full('mvhd', [0, 0, 0, 0, 0, 0, 0, 0, ..._u32(1000), ..._u32(3600000), ...List.filled(80, 0)]),
            ...mp4Box('trak', [
              ..._full('tkhd', [0, 0, 0, 0, 0, 0, 0, 0, ..._u32(1), ...List.filled(60, 0)]),
              ...mp4Box('tref', mp4Box('chap', _u32(2))),
            ]),
            ...mp4Box('trak', [
              ..._full('tkhd', [0, 0, 0, 0, 0, 0, 0, 0, ..._u32(2), ...List.filled(60, 0)]),
              ...mp4Box(
                'mdia',
                [
                  ..._full('mdhd', [0, 0, 0, 0, 0, 0, 0, 0, ..._u32(1000), ..._u32(3600000), 0, 0, 0, 0]),
                  ...mp4Box(
                    'minf',
                    mp4Box('stbl', [
                      // 0 to 90 s, then 90 s on.
                      ..._full('stts', [..._u32(2), ..._u32(1), ..._u32(90000), ..._u32(1), ..._u32(3510000)]),
                      ..._full(
                          'stsz', [..._u32(0), ..._u32(2), ..._u32(samples[0].length), ..._u32(samples[1].length)]),
                      ..._full('stsc', [..._u32(1), ..._u32(1), ..._u32(2), ..._u32(1)]),
                      ..._full('stco', [..._u32(1), ..._u32(chunkAt)]),
                    ]),
                  ),
                ],
              ),
            ]),
            // A converter's chpl too: the track's are the ones kept.
            ...mp4Box('udta', chplBox(const [ChapterMark(Duration.zero, 'wrong')])),
          ]);
      final chunkAt = ftyp.length + moov(0).length + 8;
      final bytes = [...ftyp, ...moov(chunkAt), ...mdat];
      final path = await _file(tmp, 'apple.m4b', bytes);
      final t = await readAudioTags(path);
      expect([
        for (final c in t.chapters) (c.start, c.title)
      ], [
        (Duration.zero, 'Chapter the First'),
        (const Duration(seconds: 90), 'Café'),
      ]);
      expect(t.duration, const Duration(hours: 1));
    });
  });

  group('an Ogg Opus file', () {
    /// One Ogg page holding [packets] whole.
    List<int> page(List<List<int>> packets, int sequence) {
      final lacing = <int>[];
      for (final p in packets) {
        var n = p.length;
        while (n >= 255) {
          lacing.add(255);
          n -= 255;
        }
        lacing.add(n);
      }
      return [
        ...ascii.encode('OggS'),
        0,
        sequence == 0 ? 2 : 0,
        ...List.filled(8, 0),
        ..._le32(0x1234),
        ..._le32(sequence),
        ...List.filled(4, 0),
        lacing.length,
        ...lacing,
        for (final p in packets) ...p,
      ];
    }

    test('its comments: tags, CHAPTERnnn chapters and a picture block', () async {
      final picture = [
        ..._u32(3),
        ..._u32(10),
        ...ascii.encode('image/jpeg'),
        ..._u32(0),
        ...List.filled(16, 0),
        ..._u32(_jpeg.length),
        ..._jpeg,
      ];
      final comments = [
        'TITLE=Chapter file',
        'ARTIST=Some Author',
        'ALBUM=Long Book',
        'TRACKNUMBER=4',
        'CHAPTER000=00:00:00.000',
        'CHAPTER000NAME=Start',
        'CHAPTER001=00:01:02.500',
        'CHAPTER001NAME=Later',
        'METADATA_BLOCK_PICTURE=${base64.encode(picture)}',
      ];
      final tags = [
        ...ascii.encode('OpusTags'),
        ..._le32(3),
        ...ascii.encode('abc'),
        ..._le32(comments.length),
        for (final c in comments) ...[..._le32(utf8.encode(c).length), ...utf8.encode(c)],
      ];
      final head = [...ascii.encode('OpusHead'), 1, 1, 0, 0, 0x80, 0xBB, 0, 0, 0, 0, 0];
      final path = await _file(tmp, 'book.opus', [
        ...page([head], 0),
        ...page([tags], 1)
      ]);
      final t = await readAudioTags(path);
      expect((t.title, t.artist, t.album, t.track), ('Chapter file', 'Some Author', 'Long Book', 4));
      expect(t.cover, _jpeg);
      expect([
        for (final c in t.chapters) (c.start, c.title)
      ], [
        (Duration.zero, 'Start'),
        (const Duration(minutes: 1, seconds: 2, milliseconds: 500), 'Later'),
      ]);
    });
  });
}
