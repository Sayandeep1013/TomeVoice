import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// A real PNG of [width] by [height] grey pixels of [shade]: small, valid,
/// and its size in its header as any PNG's is.
Uint8List tinyPng({int width = 2, int height = 3, int shade = 0x80}) {
  final raw = <int>[
    for (var y = 0; y < height; y++) ...[0, for (var x = 0; x < width; x++) shade],
  ];
  final out = BytesBuilder()..add(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  void chunk(String type, List<int> data) {
    final t = ascii.encode(type);
    out
      ..add(_be32(data.length))
      ..add(t)
      ..add(data)
      ..add(_be32(_crc32([...t, ...data])));
  }

  chunk('IHDR', [..._be32(width), ..._be32(height), 8, 0, 0, 0, 0]);
  chunk('IDAT', io.zlib.encode(raw));
  chunk('IEND', const []);
  return out.toBytes();
}

List<int> _be32(int v) => [(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];

int _crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c ^= b;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
    }
  }
  return c ^ 0xFFFFFFFF;
}

/// A ComicInfo.xml.
String comicInfoXml({
  String? title = 'The Will',
  String? series = 'Saga',
  String? number = '12',
  String writer = 'Brian K. Vaughan',
  String? manga,
  String language = 'en',
}) =>
    '''<?xml version="1.0" encoding="utf-8"?>
<ComicInfo xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  ${title == null ? '' : '<Title>$title</Title>'}
  ${series == null ? '' : '<Series>$series</Series>'}
  ${number == null ? '' : '<Number>$number</Number>'}
  <Writer>$writer</Writer>
  <Penciller>Fiona Staples</Penciller>
  <LanguageISO>$language</LanguageISO>
  ${manga == null ? '' : '<Manga>$manga</Manga>'}
</ComicInfo>
''';

/// The files of a comic, by name: pages out of order (as zips keep them),
/// some deflated and some stored, with the litter archives carry.
Map<String, List<int>> comicFiles({String? info, int pages = 3}) => {
      for (var i = pages; i >= 1; i--) 'Chapter 1/page $i.png': tinyPng(width: 2 + i, height: 3 + i),
      '__MACOSX/Chapter 1/._page 1.png': [0, 5, 22, 7],
      'Chapter 1/.hidden.png': tinyPng(),
      'Thumbs.db': [1, 2, 3],
      if (info != null) 'ComicInfo.xml': utf8.encode(info),
    };

/// [files] as a CBZ; [stored]: every file kept as it is, unpacked.
Uint8List cbz(Map<String, List<int>> files, {bool stored = false}) {
  final a = Archive();
  var i = 0;
  for (final e in files.entries) {
    // Every other file stored, the rest deflated, unless all are stored.
    final keep = stored || (i++).isOdd;
    a.addFile(keep ? ArchiveFile.noCompress(e.key, e.value.length, e.value) : ArchiveFile.bytes(e.key, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(a));
}

/// [files] as a CBT.
Uint8List cbt(Map<String, List<int>> files) {
  final a = Archive();
  for (final e in files.entries) {
    a.addFile(ArchiveFile.bytes(e.key, e.value));
  }
  return Uint8List.fromList(TarEncoder().encode(a));
}
