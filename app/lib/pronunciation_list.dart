import 'dart:convert';
import 'dart:io';

import 'reading_rules.dart';

/// A word and how it is said, as a list carries it: found only in the
/// case written ([matchCase]), or inside longer words too ([inWords]), as
/// a [SayRule] can be.
typedef Pronunciation = ({String word, String say, bool matchCase, bool inWords});

/// A [Pronunciation], found in any case and as a whole word unless said
/// otherwise.
Pronunciation said(String word, String say, {bool matchCase = false, bool inWords = false}) =>
    (word: word, say: say, matchCase: matchCase, inWords: inWords);

/// [r] as a list carries it.
Pronunciation _ofRule(SayRule r) => said(r.from, r.to, matchCase: r.matchCase, inWords: r.inWords);

/// What makes two of a list's words the same word, as [SayRule.key] tells
/// two rules apart.
String _wordKey(Pronunciation w) =>
    '${w.matchCase ? 'case:${w.word}' : w.word.toLowerCase()}${w.inWords ? '|in' : ''}';

/// The same for a list's patterns: as written, and in any case or not.
String _patternKey(Pronunciation p) => '${p.matchCase ? 'case:' : ''}${p.word}';

/// A list's word or pattern as its file carries it: its settings only when
/// not as they come, so a TomeVoice from before them reads the rest.
Map<String, Object?> _flags(Pronunciation w) => {
      if (w.matchCase) 'case': true,
      if (w.inWords) 'inWords': true,
    };

/// Pronunciations to pass on: one book's, several books' (a series), or
/// every book's, as a small file another phone adds to its own (see
/// [planImport]). The file is JSON; plain text, a word and how it is said
/// on each line, is read too.
class PronunciationList {
  const PronunciationList({required this.name, required this.words, this.books = const [], this.patterns = const []});

  /// What it is for: a book's or a series' name.
  final String name;
  final List<Pronunciation> words;

  /// Regular-expression rules (see SayRule.regex), each a pattern and what
  /// is said in its place, in the order they are tried. Only the JSON form
  /// carries them, under a key of their own: a TomeVoice from before them
  /// leaves them out rather than take a pattern for a word.
  final List<Pronunciation> patterns;

  /// The books it was made from: their ids (the same book on another phone
  /// has the same one) and titles.
  final List<({String id, String title})> books;

  /// What the file says it is.
  static const kind = 'tomevoice-pronunciations';

  /// The most words a list is read with, and the longest word and saying.
  static const mostWords = 5000;
  static const mostPatterns = 200;
  static const longestWord = 80;
  static const longestSaying = 200;

  /// The longest file read as a list.
  static const largestFile = 2 * 1024 * 1024;

  /// The list as a file: JSON, two spaces in, its words in alphabetical
  /// order so it reads as a glossary.
  String encode() => const JsonEncoder.withIndent('  ').convert({
        'kind': kind,
        'version': 1,
        'name': name,
        if (books.isNotEmpty)
          'books': [
            for (final b in books) {'id': b.id, 'title': b.title},
          ],
        'words': [
          for (final w in _sorted(words)) {'word': w.word, 'say': w.say, ..._flags(w)},
        ],
        if (patterns.isNotEmpty)
          'patterns': [
            for (final p in patterns) {'pattern': p.word, 'say': p.say, ..._flags(p)},
          ],
      });

  /// The list as plain text: "Zorian = Zor-ee-an", a word a line. Its
  /// patterns are not (see [patterns]), nor a word with a setting of its
  /// own (in its case alone, or inside longer words): plain text cannot say
  /// so, and it would be found where it should not.
  String encodeText() => [
        '# TomeVoice pronunciations: $name',
        for (final w in _sorted(words))
          if (!w.matchCase && !w.inWords) '${w.word} = ${w.say}',
      ].join('\n');

  static List<Pronunciation> _sorted(List<Pronunciation> words) =>
      [...words]..sort((a, b) => a.word.toLowerCase().compareTo(b.word.toLowerCase()));

  /// The list in [text]: TomeVoice's own file, a rules.json, a map of
  /// words to how they are said, or plain text with a word and its saying
  /// on each line ("Zorian = Zor-ee-an", "Zorian → Zor-ee-an", or a tab
  /// between). [fileName] names a list that does not name itself. Null
  /// when nothing in it is a pronunciation.
  static PronunciationList? decode(String text, {String? fileName}) {
    final source = text.startsWith(_bom) ? text.substring(1) : text;
    Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException {
      json = null;
    }
    final (name, books, raw) = json == null ? _fromText(source) : _fromJson(json);
    final words = _clean(raw);
    final patterns = json == null ? const <Pronunciation>[] : _cleanPatterns(_patternsIn(json));
    if (words.isEmpty && patterns.isEmpty) return null;
    return PronunciationList(
      name: name == null || name.trim().isEmpty ? _nameFrom(fileName) : name.trim(),
      words: words,
      books: books,
      patterns: patterns,
    );
  }

  /// The list in [file] (see [decode]), [name] its name as it was picked;
  /// null when there is none in it, or it is too large to be one.
  static Future<PronunciationList?> read(File file, {String? name}) async {
    try {
      if (await file.length() > largestFile) return null;
      return decode(utf8.decode(await file.readAsBytes(), allowMalformed: true), fileName: name ?? file.path);
    } on FileSystemException {
      return null;
    }
  }

  /// [lists] as one: the first saying of a word (or pattern) kept, the
  /// books of each.
  static PronunciationList join(List<PronunciationList> lists) {
    if (lists.length == 1) return lists.single;
    final seen = <String>{};
    final seenPatterns = <String>{};
    return PronunciationList(
      name: lists.map((l) => l.name).toSet().join(', '),
      words: [
        for (final l in lists)
          for (final w in l.words)
            if (seen.add(_wordKey(w))) w,
      ],
      books: [for (final l in lists) ...l.books],
      patterns: [
        for (final l in lists)
          for (final p in l.patterns)
            if (seenPatterns.add(_patternKey(p))) p,
      ],
    );
  }

  static final _bom = String.fromCharCode(0xFEFF);

  static (String?, List<({String id, String title})>, List<Pronunciation>) _fromJson(Object json) {
    if (json is List) return (null, const [], _pairs(json));
    if (json is! Map) return (null, const [], const []);
    final name = json['name'] is String ? (json['name'] as String).trim() : null;
    final books = [
      if (json['books'] case final List list)
        for (final b in list)
          if (b is Map && b['id'] is String && b['title'] is String) (id: b['id'] as String, title: b['title'] as String),
    ];
    if (json['words'] is List) return (name, books, _pairs(json['words'] as List));
    // A rules.json, from this app's library folder.
    if (json['say'] is List) return (name, books, _pairs(json['say'] as List));
    // A list of patterns alone (see _patternsIn): its name is no word.
    if (json['patterns'] is List) return (name, books, const <Pronunciation>[]);
    // {"Zorian": "Zor-ee-an", ...}
    return (
      name,
      books,
      [
        for (final e in json.entries)
          if (e.key is String && e.value is String) said(e.key as String, e.value as String),
      ],
    );
  }

  /// [{"word": …, "say": …}] (or "from" and "to", as rules.json has them),
  /// or [[word, say]]. A rules.json's patterns are not words (see
  /// [_patternsIn]).
  static List<Pronunciation> _pairs(List list) {
    final out = <Pronunciation>[];
    for (final item in list) {
      if (item is Map && item['regex'] == true) continue;
      if (item is Map) {
        final word = item['word'] ?? item['from'];
        final say = item['say'] ?? item['to'];
        if (word is String && say is String) {
          out.add(said(word, say, matchCase: item['case'] == true, inWords: item['inWords'] == true));
        }
      } else if (item is List && item.length >= 2 && item[0] is String && item[1] is String) {
        out.add(said(item[0] as String, item[1] as String));
      }
      if (out.length > mostWords) break;
    }
    return out;
  }

  /// The patterns in [json]: a list's own ({"pattern": …, "say": …}), or
  /// a rules.json's ({"from": …, "to": …, "regex": true}).
  static List<Pronunciation> _patternsIn(Object json) {
    if (json is! Map) return const [];
    final out = <Pronunciation>[];
    void add(Object? pattern, Object? say, Object? matchCase) {
      if (pattern is String && out.length <= mostPatterns) {
        out.add(said(pattern, say is String ? say : '', matchCase: matchCase == true));
      }
    }

    if (json['patterns'] case final List list) {
      for (final p in list) {
        if (p is Map) add(p['pattern'], p['say'], p['case']);
      }
    }
    if (json['say'] case final List list) {
      for (final r in list) {
        if (r is Map && r['regex'] == true) add(r['from'], r['to'], r['case']);
      }
    }
    return out;
  }

  /// [patterns] as rules can hold them: each once, as written, and none
  /// that could not be a rule's (see patternProblem) or says too much.
  static List<Pronunciation> _cleanPatterns(List<Pronunciation> patterns) {
    final seen = <String>{};
    final out = <Pronunciation>[];
    for (final p in patterns) {
      final pattern = p.word.trim();
      if (p.say.length > longestSaying || patternProblem(pattern) != null) continue;
      final kept = said(pattern, p.say, matchCase: p.matchCase);
      if (!seen.add(_patternKey(kept))) continue;
      out.add(kept);
      if (out.length == mostPatterns) break;
    }
    return out;
  }

  /// "# TomeVoice pronunciations: Mother of Learning" names a text list.
  static final _textName = RegExp(r'^#\s*tomevoice pronunciations?\s*[:–—-]\s*(.+)$', caseSensitive: false);

  /// A word, then = or → or -> or => or a tab, then how it is said.
  static final _line = RegExp(r'^(.+?)\s*(?:=>|->|→|=|\t)\s*(.+)$');

  static (String?, List<({String id, String title})>, List<Pronunciation>) _fromText(String text) {
    String? name;
    final words = <Pronunciation>[];
    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#') || line.startsWith('//')) {
        name ??= _textName.firstMatch(line)?.group(1)?.trim();
        continue;
      }
      final m = _line.firstMatch(line);
      if (m != null) words.add(said(m.group(1)!, m.group(2)!));
      if (words.length > mostWords) break;
    }
    return (name, const [], words);
  }

  static final _space = RegExp(r'\s+');
  static final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

  /// [words] as rules can hold them: spaces made one, quotes around taken
  /// off, the first of a word kept (in any case, unless it is found only in
  /// its own), and nothing kept that has
  /// no letter in it, says nothing, says the word as it is, or is too long
  /// to be a word.
  static List<Pronunciation> _clean(List<Pronunciation> words) {
    final seen = <String>{};
    final out = <Pronunciation>[];
    for (final w in words) {
      final word = _unquoted(w.word.replaceAll(_space, ' ').trim());
      final say = _unquoted(w.say.replaceAll(_space, ' ').trim());
      if (word.isEmpty || say.isEmpty || word == say) continue;
      if (word.length > longestWord || say.length > longestSaying || !_letterOrDigit.hasMatch(word)) continue;
      final kept = said(word, say, matchCase: w.matchCase, inWords: w.inWords);
      if (!seen.add(_wordKey(kept))) continue;
      out.add(kept);
      if (out.length == mostWords) break;
    }
    return out;
  }

  static String _unquoted(String s) {
    if (s.length >= 2) {
      final first = s[0], last = s[s.length - 1];
      if ((first == '"' && last == '"') || (first == '“' && last == '”') || (first == "'" && last == "'")) {
        return s.substring(1, s.length - 1).trim();
      }
    }
    return s;
  }

  /// "Mother of Learning pronunciations.json" names Mother of Learning.
  static String _nameFrom(String? fileName) {
    var n = (fileName ?? '').replaceAll('\\', '/').split('/').last;
    final dot = n.lastIndexOf('.');
    if (dot > 0) n = n.substring(0, dot);
    n = n.replaceAll(RegExp(r'[_]+'), ' ').replaceAll(RegExp(r'\s*pronunciations?\s*$', caseSensitive: false), '').trim();
    return n.isEmpty ? 'Pronunciations' : n;
  }

  /// The list for [books] (ids; null for every book) out of [rules]: the
  /// first saying of a word kept, in the order [books] are given, when two
  /// of them say it differently. [titles] names the books. Patterns go in
  /// as their own, in their order.
  static PronunciationList of(
    List<SayRule> rules, {
    required String name,
    required List<String?> books,
    Map<String, String> titles = const {},
  }) {
    final seen = <String>{};
    final seenPatterns = <String>{};
    return PronunciationList(
      name: name,
      words: [
        for (final b in books)
          for (final r in rules)
            if (!r.regex && r.book == b && seen.add(_wordKey(_ofRule(r)))) _ofRule(r),
      ],
      books: [
        for (final b in books)
          if (b != null) (id: b, title: titles[b] ?? ''),
      ],
      patterns: [
        for (final b in books)
          for (final r in rules)
            if (r.regex && r.book == b && seenPatterns.add(_patternKey(_ofRule(r)))) _ofRule(r),
      ],
    );
  }

  /// How many rules it holds: its words and its patterns.
  int get size => words.length + patterns.length;

  /// A name for the file: [name] with what a file's name cannot hold taken
  /// out, then "pronunciations.json".
  static String fileNameFor(String name) {
    final printable = String.fromCharCodes(name.codeUnits.where((c) => c >= 0x20));
    var n = printable.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').replaceAll(_space, ' ').trim();
    if (n.length > 60) n = n.substring(0, 60).trim();
    return n.isEmpty ? 'pronunciations.json' : '$n pronunciations.json';
  }
}

/// What taking a list in for some books would do: the rules it adds, the
/// words this phone already says that way, and those it says its own way
/// there, which stay as they are (this phone wins).
class ImportPlan {
  const ImportPlan({required this.add, required this.same, required this.kept});

  final List<SayRule> add;
  final List<Pronunciation> same;
  final List<({Pronunciation theirs, String mine})> kept;

  /// The words (and patterns) added, each once (to every book it went to).
  List<Pronunciation> get added {
    final seen = <String>{};
    return [
      for (final r in add)
        if (seen.add(r.regex ? 're:${_patternKey(_ofRule(r))}' : _wordKey(_ofRule(r)))) _ofRule(r),
    ];
  }

  bool get changesNothing => add.isEmpty;
}

/// What adding [words] for [books] (ids; null for every book) does to
/// [have], this phone's rules. A word this phone says some way where it
/// would go (that book's own rule, or every book's) is not changed: this
/// phone wins, and the word is [ImportPlan.kept] unless it is said the same
/// way ([ImportPlan.same]). [patterns] are taken in the same way, a
/// pattern the same only as written.
ImportPlan planImport(
  List<SayRule> have,
  List<Pronunciation> words,
  Iterable<String?> books, {
  List<Pronunciation> patterns = const [],
}) {
  final targets = books.toSet();
  final add = <SayRule>[];
  final same = <Pronunciation>[];
  final kept = <({Pronunciation theirs, String mine})>[];
  for (final (w, regex) in [for (final w in words) (w, false), for (final p in patterns) (p, true)]) {
    var added = false;
    var already = false;
    String? mine;
    for (final book in targets) {
      final here = _sayingIn(have, w, book, regex: regex);
      if (here == null) {
        add.add(SayRule(
          from: w.word,
          to: w.say,
          book: book,
          regex: regex,
          matchCase: w.matchCase,
          wholeWords: regex || !w.inWords,
        ));
        added = true;
      } else if (here.toLowerCase() == w.say.toLowerCase()) {
        already = true;
      } else {
        mine ??= here;
      }
    }
    if (mine != null) {
      kept.add((theirs: w, mine: mine));
    } else if (already && !added) {
      same.add(w);
    }
  }
  return ImportPlan(add: add, same: same, kept: kept);
}

/// How [have] says [word] (a pattern, with [regex]) in [book]: its own
/// rule, else every book's; in every book (null), every book's rule alone.
/// The same rule is the same word with the same settings (see
/// [SayRule.key]).
String? _sayingIn(List<SayRule> have, Pronunciation word, String? book, {bool regex = false}) {
  final key = regex ? _patternKey(word) : _wordKey(word);
  bool same(SayRule r) =>
      r.regex == regex && (regex ? _patternKey(_ofRule(r)) : _wordKey(_ofRule(r))) == key;
  String? find(String? b) => have.where((r) => r.book == b && same(r)).firstOrNull?.to;
  return find(book) ?? (book == null ? null : find(null));
}
