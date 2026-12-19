import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'article.dart';
import 'shared_text.dart';

const _channel = MethodChannel('tomevoice/tts');

Future<bool> articleOnWifi() async {
  try {
    return await _channel.invokeMethod<bool>('articleWifi') ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// The native browser has a dedicated persistent WebView profile. Its
/// rendered DOM is returned in a temporary file, not fetched again by Dart.
Future<FetchedPage?> openArticleBrowser(Uri url) async {
  final answer = await _channel.invokeMapMethod<String, Object?>('articleBrowser', {'url': url.toString()});
  final path = answer?['file'];
  if (path is! String) return null;
  final file = File(path);
  try {
    final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    return FetchedPage(url: Uri.parse(data['url'] as String), html: data['html'] as String);
  } finally {
    if (await file.exists()) await file.delete();
  }
}

Future<bool> clearArticleLogins() async =>
    (await _channel.invokeMapMethod<String, Object?>('articleBrowser', {'clear': true}))?['cleared'] == true;

Future<ArticleAction> showArticlePreview(BuildContext context, Article? article, String? problem, Uri url) async {
  final estimated = article == null ? 0 : (article.words / 165).ceil();
  final short = article == null || article.suspicious;
  final expected = article?.expectedWords;
  final missingWords = article != null && expected != null && article.words * 2 < expected;
  return await showDialog<ArticleAction>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(article?.title ?? 'Article preview'),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (article != null) ...[
            Text([article.site, if (article.byline != null) article.byline!,
              if (article.published != null) dateLabel(article.published!)].join(' · ')),
            const SizedBox(height: 12),
            Text('${article.webView ? 'WebView' : 'Fast HTTP'} · ${article.words} words · about $estimated min'),
            if (article.language != null) Text('Language: ${article.language}'),
          ] else Text(url.host),
          if (short || problem != null) ...[
            const SizedBox(height: 16),
            Text(
              problem ?? 'This may be a short preview or a paywall. '
                  '${missingWords ? 'The site reports $expected words. ' : ''}'
                  'Open the browser extractor to check the full article.',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, ArticleAction.cancel), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(context, ArticleAction.browser), child: const Text('Open in Browser Extractor')),
        FilledButton(
          onPressed: article == null ? null : () => Navigator.pop(context, ArticleAction.save),
          child: const Text('Save & Read'),
        ),
      ],
    ),
  ) ?? ArticleAction.cancel;
}
