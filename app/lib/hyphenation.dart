import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

// Hyphenation of justified text, as a printed book has it: words broken at
// a line's end with a hyphen, so the spaces between words stay even.
//
// Only the page's lines see it. A paragraph is set with soft hyphens
// (U+00AD) where its words may break, and the engine breaks lines at them;
// the hyphen at a break is drawn by the reader (the engine of this Flutter
// draws none). The book's own text is never changed: the voice, the word
// being read, search, quotes, bookmarks and the place all stay in its
// offsets, through [Hyphenated]. See docs/03 (Hyphenation).

/// The soft hyphen, U+00AD: a place a line may break inside a word.
const softHyphenUnit = 0xAD;
final softHyphen = String.fromCharCode(softHyphenUnit);

/// [s] without its soft hyphens.
String withoutSoftHyphens(String s) => s.contains(softHyphen) ? s.replaceAll(softHyphen, '') : s;

/// Words shorter than this are never broken.
const hyphenMinWord = 6;

/// Liang's hyphenation (TeX's) with one language's patterns: where a word may
/// be broken.
class Hyphenator {
  Hyphenator._(this._patterns, this._exceptions, this._longest, this._alphabet, this.leftMin, this.rightMin);

  /// Patterns as tools/hyphen_patterns.py writes them: `#` comments, then
  /// `@mins LEFT RIGHT`, then one pattern a line ("a1b2c"), then after
  /// `@exceptions` whole words with their breaks ("ta-ble").
  factory Hyphenator.parse(String source) {
    final patterns = <String, List<int>>{};
    final exceptions = <String, List<int>>{};
    final alphabet = <int>{};
    var left = 2, right = 2, longest = 0;
    var inExceptions = false;
    for (final raw in const LineSplitter().convert(source)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (line.startsWith('@')) {
        final parts = line.split(RegExp(r'\s+'));
        if (parts.first == '@mins' && parts.length >= 3) {
          left = int.tryParse(parts[1]) ?? left;
          right = int.tryParse(parts[2]) ?? right;
        } else if (parts.first == '@exceptions') {
          inExceptions = true;
        }
        continue;
      }
      for (final item in line.split(RegExp(r'\s+'))) {
        if (item.isEmpty) continue;
        if (inExceptions) {
          final word = StringBuffer();
          final at = <int>[];
          for (final c in item.codeUnits) {
            if (c == 0x2D) {
              at.add(word.length);
            } else {
              word.writeCharCode(c);
            }
          }
          exceptions[word.toString().toLowerCase()] = at;
          continue;
        }
        final letters = StringBuffer();
        final digits = <int>[0];
        for (final c in item.codeUnits) {
          if (c >= 0x30 && c <= 0x39) {
            digits[digits.length - 1] = c - 0x30;
          } else {
            letters.writeCharCode(c);
            digits.add(0);
            if (c != 0x2E) alphabet.add(c);
          }
        }
        final key = letters.toString();
        patterns[key] = digits;
        longest = math.max(longest, key.length);
      }
    }
    return Hyphenator._(patterns, exceptions, longest, alphabet, left, right);
  }

  final Map<String, List<int>> _patterns;
  final Map<String, List<int>> _exceptions;
  final int _longest;

  /// The letters the patterns know: a word with any other is left whole.
  final Set<int> _alphabet;

  /// Letters kept together at a word's start and end.
  final int leftMin;
  final int rightMin;

  final _words = <String, List<int>>{};
  final _texts = <String, Hyphenated>{};

  /// Where [word] may break: the indices of the letters a break may come
  /// before, in order. Empty for a word too short, or with letters the
  /// patterns do not know.
  List<int> points(String word) {
    final n = word.length;
    if (n < leftMin + rightMin || n < 2) return const [];
    final lower = word.toLowerCase();
    if (lower.length != n) return const [];
    final known = _words[lower];
    if (known != null) return known;
    for (final c in lower.codeUnits) {
      if (!_alphabet.contains(c)) return _keep(lower, const []);
    }
    final ex = _exceptions[lower];
    if (ex != null) {
      return _keep(lower, [for (final i in ex) if (i >= leftMin && i <= n - rightMin) i]);
    }
    final w = '.$lower.';
    final levels = List<int>.filled(w.length + 1, 0);
    for (var i = 0; i < w.length; i++) {
      final end = math.min(w.length, i + _longest);
      for (var j = i + 1; j <= end; j++) {
        final p = _patterns[w.substring(i, j)];
        if (p == null) continue;
        for (var k = 0; k < p.length; k++) {
          if (p[k] > levels[i + k]) levels[i + k] = p[k];
        }
      }
    }
    // A break before letter m of the word is before letter m + 1 of '.word.'.
    return _keep(lower, [
      for (var m = math.max(1, leftMin); m <= n - math.max(1, rightMin); m++)
        if (levels[m + 1].isOdd) m,
    ]);
  }

  List<int> _keep(String word, List<int> at) {
    if (_words.length > 20000) _words.clear();
    return _words[word] = at;
  }

  /// [word] with its breaks shown by [mark] ("hy-phen-ation"): for tests.
  String show(String word, {String mark = '-'}) {
    final at = points(word);
    final out = StringBuffer();
    for (var i = 0; i < word.length; i++) {
      if (at.contains(i)) out.write(mark);
      out.write(word[i]);
    }
    return out.toString();
  }

  /// [text] (a paragraph) with soft hyphens where its words may break.
  Hyphenated hyphenate(String text) {
    final known = _texts[text];
    if (known != null) return known;
    if (_texts.length > 400) _texts.clear();
    return _texts[text] = Hyphenated(text, breaksIn(text));
  }

  /// Where soft hyphens go in [text]: the offsets they go before. A word is
  /// left whole when it is short, the paragraph's last, capitalised (a
  /// name, most likely), or holds digits, a hyphen of its own, or the marks
  /// of an address or a path.
  List<int> breaksIn(String text) {
    final tokens = _token.allMatches(text).toList();
    final out = <int>[];
    // The paragraph's last word is never broken: half a word alone on the
    // last line.
    for (var t = 0; t < tokens.length - 1; t++) {
      final token = tokens[t].group(0)!;
      if (token.length < hyphenMinWord || _leaveWhole.hasMatch(token)) continue;
      for (final run in _letters.allMatches(token)) {
        final word = run.group(0)!;
        if (word.length < hyphenMinWord) continue;
        final first = word[0];
        if (first != first.toLowerCase()) continue;
        final base = tokens[t].start + run.start;
        for (final m in points(word)) {
          out.add(base + m);
        }
      }
    }
    return out;
  }

  static final _token = RegExp(r'\S+');
  static final _letters = RegExp(r'[\p{L}\p{M}]+', unicode: true);

  /// Digits; a hyphen, soft hyphen or slash of the word's own; the marks of
  /// an address (@ : / . between letters, www).
  static final _leaveWhole = RegExp(
      '[\\p{N}@/\\\\:_=#&+%<>|~\\-${String.fromCharCodes(const [0x2010, 0x2011, softHyphenUnit])}]|www|\\.\\p{L}',
      unicode: true);
}

/// A paragraph as set, with soft hyphens, and the way between its offsets
/// and the book's. [breaks] are offsets in the book's text, each with a soft
/// hyphen just before it in [text].
class Hyphenated {
  Hyphenated(this.original, List<int> breaks)
      : breaks = List.unmodifiable(breaks),
        text = _insert(original, breaks);

  final String original;
  final List<int> breaks;

  /// What the page sets.
  final String text;

  bool get isPlain => breaks.isEmpty;

  static String _insert(String original, List<int> breaks) {
    if (breaks.isEmpty) return original;
    final out = StringBuffer();
    var from = 0;
    for (final b in breaks) {
      out
        ..write(original.substring(from, b))
        ..writeCharCode(softHyphenUnit);
      from = b;
    }
    out.write(original.substring(from));
    return out.toString();
  }

  /// Offset [o] in the book's text, as one in [text]. A soft hyphen at a
  /// break goes with what follows it: a span from [o] holds it, one up to
  /// [o] does not.
  int shown(int o) {
    // The breaks before o.
    var lo = 0, hi = breaks.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (breaks[mid] < o) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return o + lo;
  }

  /// Offset [s] in [text], as one in the book's text: on a soft hyphen, the
  /// letter after it.
  int unshown(int s) {
    // The soft hyphens before s: the i-th is at breaks[i] + i.
    var lo = 0, hi = breaks.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (breaks[mid] + mid < s) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return (s - lo).clamp(0, original.length);
  }

  /// The same paragraph without the soft hyphen at [shownAt] (an offset in
  /// [text]); itself when none of its own is there.
  Hyphenated without(int shownAt) {
    for (var i = 0; i < breaks.length; i++) {
      if (breaks[i] + i == shownAt) return Hyphenated(original, [...breaks]..removeAt(i));
    }
    return this;
  }
}

/// Where a line ends in a soft hyphen: the soft hyphen's offset in the text
/// set, the line's top, and where the hyphen drawn there goes.
typedef HyphenSpot = ({int at, double lineTop, Offset paintAt});

/// The lines of a laid-out paragraph that end at a soft hyphen (the book's
/// own, or one set by [Hyphenator]), and where to draw the hyphen each
/// lacks. [boxesOf] is the paragraph's own getBoxesForSelection; [lead] is
/// the characters set before [text] (an indent's placeholder); [hyphen] is
/// "-" laid out in the paragraph's type. Left to right only.
List<HyphenSpot> hyphenSpots({
  required String text,
  required List<TextBox> Function(TextSelection) boxesOf,
  required TextPainter hyphen,
  int lead = 0,
}) {
  final out = <HyphenSpot>[];
  final mark = hyphen.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 1));
  if (mark.isEmpty) return out;
  final h = mark.first;
  for (var i = text.indexOf(softHyphen, 1); i >= 0 && i + 1 < text.length; i = text.indexOf(softHyphen, i + 1)) {
    final p = lead + i;
    final boxes = boxesOf(TextSelection(baseOffset: p - 1, extentOffset: p + 2));
    if (boxes.length < 2) continue;
    final first = boxes.first;
    // On one line: no break here.
    if (boxes.last.top < first.bottom - 0.5) continue;
    var right = first.right;
    for (final b in boxes) {
      if ((b.top - first.top).abs() < 0.5) right = math.max(right, b.right);
    }
    out.add((at: i, lineTop: first.top, paintAt: Offset(right - h.left, first.bottom - h.bottom)));
  }
  return out;
}

/// The soft hyphen (its offset in the text set) that ends the third of three
/// hyphenated lines in a row, if any: a ladder of hyphens down the edge is
/// what a typesetter avoids. [lineOf] numbers the line at a height.
int? thirdHyphenInARow(List<HyphenSpot> spots, int Function(double y) lineOf) {
  var run = 0, last = -2;
  for (final s in spots) {
    final line = lineOf(s.lineTop);
    run = line == last + 1 ? run + 1 : 1;
    last = line;
    if (run >= 3) return s.at;
  }
  return null;
}

/// The line of [lines] at height [y]: the first whose baseline is below it.
int lineAt(List<LineMetrics> lines, double y) {
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].baseline > y) return i;
  }
  return lines.length - 1;
}

/// "-" in [style], laid out once for a style and scale.
TextPainter hyphenPainter(TextStyle style, TextScaler scaler) {
  final last = _hyphen;
  if (last != null && last.$1 == style && last.$2 == scaler) return last.$3;
  final tp = TextPainter(
    text: TextSpan(text: '-', style: style),
    textDirection: TextDirection.ltr,
    textScaler: scaler,
  )..layout();
  _hyphen = (style, scaler, tp);
  return tp;
}

(TextStyle, TextScaler, TextPainter)? _hyphen;

/// The patterns shipped (app/assets/hyphenation), loaded once a language
/// is first needed and kept for the session.
class HyphenationPatterns {
  HyphenationPatterns._();

  /// Languages with patterns. Russian's are LPPL only (not GPL-compatible),
  /// German's are left out for their size.
  static const languages = {'en-us', 'en-gb', 'fr', 'es', 'it', 'pt', 'nl'};

  /// The patterns for a book in [tag] (its metadata's language, "en-GB",
  /// "fr", "por"), or null for a language without them. A book with no
  /// language is read as English, as its voice reads it.
  static String? keyFor(String? tag) {
    final t = (tag == null || tag.trim().isEmpty ? 'en' : tag).toLowerCase().replaceAll('_', '-').trim();
    final parts = t.split('-');
    final lang = parts.first;
    if (lang == 'en' || lang == 'eng') {
      final region = parts.length > 1 ? parts[1] : '';
      return const {'gb', 'uk', 'au', 'nz', 'ie', 'in', 'za'}.contains(region) ? 'en-gb' : 'en-us';
    }
    return const {
      'fr': 'fr', 'fre': 'fr', 'fra': 'fr',
      'es': 'es', 'spa': 'es',
      'it': 'it', 'ita': 'it',
      'pt': 'pt', 'por': 'pt',
      'nl': 'nl', 'dut': 'nl', 'nld': 'nl',
    }[lang];
  }

  static final _ready = <String, Hyphenator>{};
  static final _loading = <String, Future<Hyphenator?>>{};

  /// [key]'s patterns, if loaded.
  static Hyphenator? ready(String key) => _ready[key];

  /// Loads [key]'s patterns (once); null when they cannot be read.
  static Future<Hyphenator?> load(String key, {AssetBundle? bundle}) {
    if (!languages.contains(key)) return Future.value(null);
    return _loading[key] ??= () async {
      try {
        final source = await (bundle ?? rootBundle).loadString('assets/hyphenation/$key.txt', cache: false);
        return _ready[key] = Hyphenator.parse(source);
      } catch (_) {
        return null;
      }
    }();
  }
}
