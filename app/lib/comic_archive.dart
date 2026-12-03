import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:tomevoice_document/tomevoice_document.dart';

/// A comic on the phone: its archive read a page at a time (the documents
/// package's comic.dart), what it says of itself kept beside it in the
/// book's folder (comic.json: each page's size, its direction), and its
/// pages drawn at the size the screen needs ([ComicPageImage]).

/// An archive file read where it lies.
class ComicFile implements ComicBytes {
  ComicFile(String path) : _file = File(path).openSync(), length = File(path).lengthSync();

  final RandomAccessFile _file;

  @override
  final int length;

  @override
  Uint8List read(int offset, int length) {
    _file.setPositionSync(offset);
    return _file.readSync(length);
  }

  void close() => _file.closeSync();
}

/// [path]'s comic archive, when it is one: by its first bytes, and for a zip
/// or a tar by what it holds (pictures, not an EPUB's chapters). Quick: a
/// zip is known by its directory at the end, a tar by its headers.
ComicContainer? comicContainerOfFile(String path, {String? name, String? mime}) {
  ComicFile? f;
  try {
    f = ComicFile(path);
    final container = comicContainerOf(f.read(0, 512));
    switch (container) {
      case ComicContainer.rar:
      case ComicContainer.sevenZip:
        return container;
      case ComicContainer.zip:
        final names = [for (final e in zipComicEntries(f)) e.name];
        return looksLikeComic(names, filename: name, mime: mime) ? container : null;
      case ComicContainer.tar:
        final names = [for (final e in tarComicEntries(f)) e.name];
        return looksLikeComic(names, filename: name, mime: mime) ? container : null;
      case null:
        return null;
    }
  } on Object {
    return null;
  } finally {
    f?.close();
  }
}

/// A CBR or CB7 at [path] made into a CBZ at [out] on the phone
/// (ComicArchive.kt, libarchive); how many pages it has. Throws a
/// [ParseException] saying why it could not be (a password, a damaged or
/// multi-part archive).
Future<int> repackComic(String path, String out) async {
  try {
    return await const MethodChannel('tomevoice/tts').invokeMethod<int>('comicRepack', {'path': path, 'out': out}) ?? 0;
  } on PlatformException catch (e) {
    throw ParseException(e.message ?? 'This comic could not be opened.');
  } on MissingPluginException {
    throw const ParseException('This comic is packed with RAR or 7-Zip, which this phone cannot unpack.');
  }
}

/// The first 16 hex digits of [path]'s SHA-256, read a piece at a time: the
/// same id [bookIdOf] gives its bytes, for a file too large to hold.
String bookIdOfFile(String path) {
  final out = _Digest();
  final sink = sha256.startChunkedConversion(out);
  final f = File(path).openSync();
  try {
    while (true) {
      final piece = f.readSync(1 << 20);
      if (piece.isEmpty) break;
      sink.add(piece);
    }
  } finally {
    f.closeSync();
  }
  sink.close();
  return out.value!.toString().substring(0, 16);
}

class _Digest implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// A comic as the reader shows it: where its archive is, its pages (listed
/// from it), each one's size when known, and how it reads.
class ComicPages {
  ComicPages({
    required this.path,
    required this.pages,
    required this.sizes,
    this.info,
  });

  /// The archive (a CBZ or CBT: a CBR is kept as the CBZ it was made into).
  final String path;
  final List<ComicEntry> pages;

  /// Each page's size in pixels; null where its header did not say.
  final List<({int width, int height})?> sizes;

  final ComicInfo? info;

  int get count => pages.length;

  /// Its pages turn right to left (manga), as its ComicInfo says.
  bool get rightToLeft => info?.rightToLeft ?? false;

  /// One long strip (a webtoon, a manhwa): as its ComicInfo says, or by its
  /// pages' shape.
  bool get strip => (info?.webtoon ?? false) || looksLikeStrip(sizes);

  /// Page [i]'s width over its height; a usual page's when unknown.
  double aspectOf(int i) {
    final s = i >= 0 && i < sizes.length ? sizes[i] : null;
    return s == null ? 0.66 : s.width / s.height;
  }
}

/// What is kept beside a comic in its book's folder.
const comicFileName = 'comic.json';

/// Bumped when comic.json gains what an older one lacks: it is made again.
const _comicFileVersion = 1;

/// [source]'s pages, listed from it, with what comic.json in [dir] keeps
/// (made, and written, when it is missing). Off the screen's isolate.
Future<ComicPages> loadComicPages(String dir, String source) => Isolate.run(() => _load(dir, source));

ComicPages _load(String dir, String source) {
  final f = ComicFile(source);
  try {
    final index = indexComic(f);
    final kept = File('$dir/$comicFileName');
    try {
      final raw = jsonDecode(kept.readAsStringSync());
      if (raw is Map && raw['v'] == _comicFileVersion && raw['sizes'] is List && (raw['sizes'] as List).length == index.pages.length) {
        return ComicPages(
          path: source,
          pages: index.pages,
          sizes: [
            for (final s in raw['sizes'] as List)
              s is List && s.length == 2 && s[0] is int && s[1] is int ? (width: s[0] as int, height: s[1] as int) : null,
          ],
          info: raw['info'] is Map ? ComicInfo.fromJson(Map<String, Object?>.from(raw['info'] as Map)) : null,
        );
      }
    } on Object {
      // Made below.
    }
    final made = describeComic(f, index, source);
    try {
      writeComicFile(dir, made);
    } on Object {
      // Made again next time.
    }
    return made;
  } finally {
    f.close();
  }
}

/// [index] of [src] described: every page's size from its header, and its
/// ComicInfo.
ComicPages describeComic(ComicBytes src, ComicIndex index, String path) => ComicPages(
      path: path,
      pages: index.pages,
      sizes: [for (final p in index.pages) comicPageSize(src, p)],
      info: readComicInfo(src, index),
    );

void writeComicFile(String dir, ComicPages c) {
  final file = File('$dir/$comicFileName');
  final tmp = File('${file.path}.${Isolate.current.hashCode}.tmp');
  tmp.writeAsStringSync(jsonEncode({
    'v': _comicFileVersion,
    'sizes': [
      for (final s in c.sizes) s == null ? null : [s.width, s.height],
    ],
    if (c.info != null) 'info': c.info!.toJson(),
  }));
  tmp.renameSync(file.path);
}

/// Page [i]'s bytes, read from the archive on another isolate (a deflated
/// page is unpacked there).
Future<Uint8List> readComicPage(ComicPages comic, int i) {
  final path = comic.path;
  final entry = comic.pages[i];
  return Isolate.run(() {
    final f = ComicFile(path);
    try {
      return readComicEntry(f, entry);
    } finally {
      f.close();
    }
  });
}

/// A comic's page, drawn no wider than [maxWidth] pixels and no larger than
/// [maxPixels] (a long strip is drawn narrower rather than run a 3 GB
/// phone out of memory). Kept in Flutter's image cache by book and page, so
/// a page turned back to is not drawn again, and a comic of 500 pages holds
/// only the few round the one on screen.
@immutable
class ComicPageImage extends ImageProvider<ComicPageImage> {
  const ComicPageImage(this.comic, this.page, {this.bookId = '', this.maxWidth = 1600, this.maxPixels = 12000000});

  final ComicPages comic;
  final int page;
  final String bookId;
  final int maxWidth;
  final int maxPixels;

  @override
  Future<ComicPageImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(ComicPageImage key, ImageDecoderCallback decode) =>
      OneFrameImageStreamCompleter(_load(decode));

  Future<ImageInfo> _load(ImageDecoderCallback decode) async {
    final bytes = await readComicPage(comic, page);
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await decode(buffer, getTargetSize: (w, h) {
      var scale = 1.0;
      if (w > maxWidth) scale = maxWidth / w;
      final pixels = w * h * scale * scale;
      if (pixels > maxPixels) scale *= math.sqrt(maxPixels / pixels);
      if (scale >= 1) return ui.TargetImageSize(width: w, height: h);
      return ui.TargetImageSize(width: (w * scale).round().clamp(1, w), height: (h * scale).round().clamp(1, h));
    });
    final frame = await codec.getNextFrame();
    codec.dispose();
    return ImageInfo(image: frame.image, debugLabel: 'comic $bookId page $page');
  }

  @override
  bool operator ==(Object other) =>
      other is ComicPageImage &&
      other.comic.path == comic.path &&
      other.page == page &&
      other.maxWidth == maxWidth &&
      other.maxPixels == maxPixels;

  @override
  int get hashCode => Object.hash(comic.path, page, maxWidth, maxPixels);
}
