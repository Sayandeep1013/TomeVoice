import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show imageSize;

import 'article.dart';
import 'sources/net.dart';

/// An article is kept with its pictures as a small EPUB. The existing book
/// importer extracts its image files, and backup/sync carry the same source.
/// Unavailable images are dropped so the saved book has no remote requests.
Future<({String extension, Uint8List bytes})> articleFile(Article article, {required bool download}) async {
  var html = article.html;
  final archive = Archive();
  final manifest = StringBuffer();
  const maxImage = 3 * 1024 * 1024;
  const maxTotal = 15 * 1024 * 1024;
  final deadline = DateTime.now().add(const Duration(seconds: 45));
  var total = 0;
  var count = 0;
  for (final entry in article.images.entries) {
    var saved = false;
    final left = deadline.difference(DateTime.now());
    if (download && count < 12 && total < maxTotal && left > Duration.zero) {
      count++;
      try {
        final response = await Net.instance.request(
          entry.value.toString(),
          partition: 'article-images',
          headers: const {'Accept': 'image/jpeg,image/png,image/webp,image/gif', 'Accept-Language': 'el,en;q=0.9'},
          maxBytes: (maxTotal - total).clamp(0, maxImage),
          timeout: const Duration(seconds: 10),
          total: left < const Duration(seconds: 12) ? left : const Duration(seconds: 12),
        );
        final type = response.headers['content-type']?.split(';').first.trim().toLowerCase();
        final extension = const {'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'image/gif': 'gif'}[type];
        final size = imageSize(response.bytes);
        if (response.status == 200 && extension != null && size != null && size.width > 2 && size.height > 2) {
          final path = '${entry.key}.$extension';
          archive.add(ArchiveFile.bytes('OEBPS/$path', response.bytes));
          manifest.write('<item id="img$count" href="$path" media-type="$type"/>');
          html = html.replaceAll('src="${entry.key}"', 'src="$path"');
          total += response.bytes.length;
          saved = true;
        }
      } on Object {
        // The text and the other pictures still make a readable book.
      }
    }
    if (!saved) html = html.replaceAll(RegExp('<img src="${RegExp.escape(entry.key)}"[^>]*/>'), '');
  }
  if (manifest.isEmpty) return (extension: 'html', bytes: Uint8List.fromList(utf8.encode(html)));
  String esc(String s) => const HtmlEscape().convert(s);
  // Put mimetype first and uncompressed as required by EPUB.
  final book = Archive()
    ..add(ArchiveFile.string('mimetype', 'application/epub+zip')..compression = CompressionType.none)
    ..add(ArchiveFile.string('META-INF/container.xml',
        '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>'
        '</rootfiles></container>'))
    ..add(ArchiveFile.string('OEBPS/article.xhtml', html))
    ..add(ArchiveFile.string('OEBPS/nav.xhtml',
        '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
        '<head><title>Contents</title></head><body><nav epub:type="toc">'
        '<ol><li><a href="article.xhtml">${esc(article.title)}</a></li></ol></nav></body></html>'))
    ..add(ArchiveFile.string('OEBPS/content.opf',
        '<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="id">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:identifier id="id">${esc(article.url.toString())}</dc:identifier>'
        '<dc:title>${esc(article.title)}</dc:title><dc:language>${article.language ?? 'en'}</dc:language>'
        '<meta property="dcterms:modified">${DateTime.now().toUtc().toIso8601String().split('.').first}Z</meta>'
        '</metadata><manifest><item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>'
        '<item id="article" href="article.xhtml" media-type="application/xhtml+xml"/>$manifest'
        '</manifest><spine><itemref idref="article"/></spine></package>'));
  for (final f in archive) {
    book.add(f);
  }
  return (extension: 'epub', bytes: ZipEncoder().encodeBytes(book));
}
