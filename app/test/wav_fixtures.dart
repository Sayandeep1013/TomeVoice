// WAV files laid out as AudioExport.kt leaves them, and ways to read back
// the chunks written into them: for the WAV tests and the save's.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/wav_chapters.dart';

/// The chunks of the WAV [b], after its RIFF header: id, and what each holds.
List<({String id, Uint8List data})> chunksOf(Uint8List b) {
  final d = ByteData.sublistView(b);
  expect(ascii.decode(b.sublist(0, 4)), 'RIFF');
  expect(d.getUint32(4, Endian.little), b.length - 8, reason: "the RIFF size is not the file's");
  expect(ascii.decode(b.sublist(8, 12)), 'WAVE');
  final out = <({String id, Uint8List data})>[];
  var at = 12;
  while (at + 8 <= b.length) {
    final size = d.getUint32(at + 4, Endian.little);
    expect(at + 8 + size, lessThanOrEqualTo(b.length), reason: 'a chunk runs past the file');
    out.add((id: ascii.decode(b.sublist(at, at + 4)), data: b.sublist(at + 8, at + 8 + size)));
    at += 8 + size + (size & 1);
  }
  expect(at, b.length, reason: 'something after the last chunk');
  return out;
}

/// The sub-chunks of a LIST chunk's [data], after its kind.
List<({String id, Uint8List data})> listOf(Uint8List data, String kind) {
  expect(ascii.decode(data.sublist(0, 4)), kind);
  final d = ByteData.sublistView(data);
  final out = <({String id, Uint8List data})>[];
  var at = 4;
  while (at + 8 <= data.length) {
    final size = d.getUint32(at + 4, Endian.little);
    out.add((id: ascii.decode(data.sublist(at, at + 4)), data: data.sublist(at + 8, at + 8 + size)));
    at += 8 + size + (size & 1);
  }
  expect(at, data.length);
  return out;
}

/// Text ending in a zero byte.
String zeroEnded(Uint8List b) {
  expect(b.last, 0, reason: 'not ended with a zero');
  return utf8.decode(b.sublist(0, b.length - 1));
}

/// A WAV as AudioExport.kt leaves one before its end is written: the header
/// with no sizes yet, then [samples] bytes of a pattern.
Uint8List fakeWav(int samples, {int rate = 24000}) =>
    Uint8List.fromList([...wavHeader(sampleRate: rate, dataBytes: 0), for (var i = 0; i < samples; i++) (i * 7) & 0xFF]);
