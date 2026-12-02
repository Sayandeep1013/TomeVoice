import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

// Tiny StarDict dictionaries, made in the test as StarDict's own tools make
// them: an .ifo, an .idx sorted in StarDict's order, the .dict (or a
// dictzip of it), and a .syn.

/// StarDict's order: case-blind on A to Z (bytes, unsigned), then exact.
int stardictCompare(String a, String b) {
  final x = utf8.encode(a), y = utf8.encode(b);
  int fold(int c) => c >= 0x41 && c <= 0x5A ? c + 32 : c;
  for (var i = 0; i < x.length && i < y.length; i++) {
    final d = fold(x[i]) - fold(y[i]);
    if (d != 0) return d;
  }
  if (x.length != y.length) return x.length - y.length;
  for (var i = 0; i < x.length; i++) {
    if (x[i] != y[i]) return x[i] - y[i];
  }
  return 0;
}

/// One entry: its word and its data as the .dict holds it.
typedef FixtureEntry = (String word, List<int> data);

/// An entry of only a meaning, for sametypesequence=m.
FixtureEntry plain(String word, String meaning) => (word, utf8.encode(meaning));

/// The files of a dictionary called [base] in [dir]: returns their paths by
/// part ("ifo", "idx", "dict" or "dict.dz", "syn").
Map<String, String> writeStarDict(
  Directory dir,
  String base,
  List<FixtureEntry> entries, {
  String name = 'Test dictionary',
  String? sameType = 'm',
  Map<String, String> synonyms = const {},
  bool dictzip = false,
  int chunk = 64,
  bool storedChunks = false,
  bool sorted = true,
  bool offsets64 = false,
}) {
  dir.createSync(recursive: true);
  final list = [...entries];
  if (sorted) list.sort((a, b) => stardictCompare(a.$1, b.$1));
  final dict = BytesBuilder();
  final idx = BytesBuilder();
  for (final e in list) {
    idx.add(utf8.encode(e.$1));
    idx.addByte(0);
    final b = ByteData(offsets64 ? 12 : 8);
    if (offsets64) {
      b.setUint32(0, 0);
      b.setUint32(4, dict.length);
      b.setUint32(8, e.$2.length);
    } else {
      b.setUint32(0, dict.length);
      b.setUint32(4, e.$2.length);
    }
    idx.add(b.buffer.asUint8List());
    dict.add(e.$2);
  }
  final idxBytes = idx.takeBytes();
  final dictBytes = dict.takeBytes();
  final out = <String, String>{};
  final ifo = File('${dir.path}/$base.ifo');
  ifo.writeAsStringSync([
    "StarDict's dict ifo file",
    'version=${offsets64 ? '3.0.0' : '2.4.2'}',
    'bookname=$name',
    'wordcount=${list.length}',
    if (synonyms.isNotEmpty) 'synwordcount=${synonyms.length}',
    'idxfilesize=${idxBytes.length}',
    if (offsets64) 'idxoffsetbits=64',
    if (sameType != null) 'sametypesequence=$sameType',
    '',
  ].join('\n'));
  out['ifo'] = ifo.path;
  File('${dir.path}/$base.idx').writeAsBytesSync(idxBytes);
  out['idx'] = '${dir.path}/$base.idx';
  if (dictzip) {
    File('${dir.path}/$base.dict.dz').writeAsBytesSync(makeDictzip(dictBytes, chunk, stored: storedChunks));
    out['dict.dz'] = '${dir.path}/$base.dict.dz';
  } else {
    File('${dir.path}/$base.dict').writeAsBytesSync(dictBytes);
    out['dict'] = '${dir.path}/$base.dict';
  }
  if (synonyms.isNotEmpty) {
    final words = [for (final e in list) e.$1];
    final syn = BytesBuilder();
    final keys = synonyms.keys.toList()..sort(stardictCompare);
    for (final k in keys) {
      syn.add(utf8.encode(k));
      syn.addByte(0);
      final b = ByteData(4)..setUint32(0, words.indexOf(synonyms[k]!));
      syn.add(b.buffer.asUint8List());
    }
    File('${dir.path}/$base.syn').writeAsBytesSync(syn.takeBytes());
    out['syn'] = '${dir.path}/$base.syn';
  }
  return out;
}

/// [plain] as dictzip does it: gzip with an "RA" field, chunks of [chunk]
/// bytes each deflated on its own (zlib, a fresh dictionary each, as a full
/// flush leaves it) and ending in a sync flush's empty stored block, the
/// last one final. A whole gzip too. [stored]: the chunks before the last
/// as stored blocks instead. [claimedChunk]: the chunk length the header
/// says, when it lies.
Uint8List makeDictzip(Uint8List plain, int chunk, {bool stored = false, int? claimedChunk}) {
  final parts = <Uint8List>[];
  for (var at = 0; at < plain.length || parts.isEmpty; at += chunk) {
    final end = (at + chunk).clamp(0, plain.length);
    final data = Uint8List.sublistView(plain, at, end);
    final last = end >= plain.length;
    if (!stored || last) {
      final z = RawZLibFilter.deflateFilter(raw: true, level: 9);
      z.process(data, 0, data.length);
      final b = BytesBuilder();
      for (List<int>? o; (o = z.processed(flush: !last, end: last)) != null;) {
        b.add(o!);
      }
      parts.add(b.takeBytes());
    } else {
      final b = BytesBuilder()
        ..addByte(0)
        ..add([data.length & 0xFF, data.length >> 8, ~data.length & 0xFF, (~data.length >> 8) & 0xFF])
        ..add(data)
        // A full flush's empty stored block.
        ..add([0, 0, 0, 0xFF, 0xFF]);
      parts.add(b.takeBytes());
    }
    if (last) break;
  }
  final out = BytesBuilder();
  out.add([0x1f, 0x8b, 8, 4 | 8, 0, 0, 0, 0, 2, 3]);
  final ra = 6 + parts.length * 2;
  final xlen = 4 + ra;
  final said = claimedChunk ?? chunk;
  out.add([xlen & 0xFF, xlen >> 8, 0x52, 0x41, ra & 0xFF, ra >> 8, 1, 0, said & 0xFF, said >> 8, parts.length & 0xFF, parts.length >> 8]);
  for (final p in parts) {
    out.add([p.length & 0xFF, p.length >> 8]);
  }
  out.add([...utf8.encode('test.dict'), 0]);
  for (final p in parts) {
    out.add(p);
  }
  final crc = getCrc32(plain);
  final tail = ByteData(8)
    ..setUint32(0, crc, Endian.little)
    ..setUint32(4, plain.length, Endian.little);
  out.add(tail.buffer.asUint8List());
  return out.takeBytes();
}
