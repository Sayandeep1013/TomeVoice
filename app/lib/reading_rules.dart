import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:tomevoice_document/tomevoice_document.dart'
    show
        BlockRole,
        Book,
        BookMetadata,
        Section,
        SourceKind,
        SpeechHintKind,
        Speakable,
        TextStretch,
        makeBlock,
        speechHints;

import 'safe_file.dart';
import 'skip_presets.dart';

export 'skip_presets.dart' show SkipPreset, defaultPresets, quietStretches;

/// "Say Zorian as Zor-ee-an": what the voice is told, never what the page
/// shows. [book] limits it to one book; null is every book.
///
/// With [regex], [from] is a regular expression, used as written (in any
/// case unless [matchCase], as a word is), and [to] may put back what its groups found with
/// $1, $2 (see [patternProblem] for the patterns a rule may have).
///
/// With [matchCase], a word or pattern is found only in the case written
/// ("US", not "us"). Without [wholeWords], a word is found inside longer
/// ones too ("colour" in "colourful"); a pattern says its own edges.
class SayRule {
  const SayRule({
    required this.from,
    required this.to,
    this.book,
    this.regex = false,
    this.matchCase = false,
    this.wholeWords = true,
  });

  final String from;
  final String to;
  final String? book;
  final bool regex;
  final bool matchCase;
  final bool wholeWords;

  /// Whether it finds [from] inside longer words: a word's rule with
  /// [wholeWords] off.
  bool get inWords => !regex && !wholeWords;

  /// What makes two rules the same rule: a word in any case (or in its own,
  /// with [matchCase]), whole or not, a pattern as written, and the book.
  String get key {
    final what = regex
        ? 're:$from'
        : matchCase
            ? 'case:$from'
            : from.toLowerCase();
    return '$what${inWords ? '|in' : ''}|${book ?? ''}';
  }

  /// The same rule for [book] (null for every book).
  SayRule forBook(String? book) =>
      SayRule(from: from, to: to, book: book, regex: regex, matchCase: matchCase, wholeWords: wholeWords);

  /// Kept only when not as it comes, so a rules.json reads as before.
  Map<String, Object?> toJson() => {
        'from': from,
        'to': to,
        if (book != null) 'book': book,
        if (regex) 'regex': true,
        if (matchCase) 'case': true,
        if (inWords) 'inWords': true,
      };

  static SayRule? fromJson(Object? json) {
    if (json is! Map) return null;
    final from = json['from'] is String ? json['from'] as String : '';
    final to = json['to'] is String ? json['to'] as String : '';
    if (from.trim().isEmpty) return null;
    final book = json['book'] is String ? json['book'] as String : null;
    final matchCase = json['case'] == true;
    // A pattern's saying is kept as it is: a space can be what it says.
    if (json['regex'] == true) {
      return SayRule(from: from.trim(), to: to, book: book, regex: true, matchCase: matchCase);
    }
    return SayRule(
      from: from.trim(),
      to: to.trim(),
      book: book,
      matchCase: matchCase,
      wholeWords: json['inWords'] != true,
    );
  }
}

/// "Don't read lines containing 'Patreon'". In web novels, from [plugin]
/// (one site), or from every site when null: such lines are left out of
/// the chapters. With [book] (one book) or [everyBook], in books (web
/// novels too): the voice passes over them and the page still shows them
/// (see [skippedLine]). A rule from before books had them is a web one.
class SkipRule {
  const SkipRule({required this.text, this.plugin, this.book, this.everyBook = false});

  final String text;
  final String? plugin;
  final String? book;
  final bool everyBook;

  /// Whether it is for books (one or every one) rather than for sites.
  bool get forBooks => book != null || everyBook;

  /// What makes two rules the same rule.
  String get key => '${text.toLowerCase()}|${plugin ?? ''}|${book ?? ''}|$everyBook';

  Map<String, Object?> toJson() => {
        'text': text,
        if (plugin != null && !forBooks) 'plugin': plugin,
        if (book != null) 'book': book,
        if (everyBook && book == null) 'books': true,
      };

  static SkipRule? fromJson(Object? json) {
    if (json is! Map) return null;
    final text = (json['text'] is String ? json['text'] as String : '').trim();
    if (text.isEmpty) return null;
    final book = json['book'] is String ? json['book'] as String : null;
    final every = book == null && json['books'] == true;
    return SkipRule(
      text: text,
      plugin: book != null || every ? null : (json['plugin'] is String ? json['plugin'] as String : null),
      book: book,
      everyBook: every,
    );
  }
}

/// The presets the reader switched on or off, for every book or for one.
/// One not here is as it comes ([SkipPreset.byDefault]).
typedef PresetChoices = Map<SkipPreset, bool>;

/// What rules.json holds.
typedef _Stored = ({
  List<SayRule> say,
  List<SkipRule> skip,
  PresetChoices presets,
  Map<String, PresetChoices> bookPresets,
});

/// The reader's own rules for reading aloud, kept in `rules.json` at the
/// library root (so a backup carries them).
class ReadingRules {
  ReadingRules._();

  static final instance = ReadingRules._();

  /// Bumped on every change, so a reader can say the sentence again.
  final changes = ValueNotifier<int>(0);

  File? _file;
  List<SayRule> say = const [];
  List<SkipRule> skip = const [];

  /// What the voice passes over in every book (see [SkipPreset]).
  PresetChoices presets = const {};

  /// Books with choices of their own, in place of every book's.
  Map<String, PresetChoices> bookPresets = const {};

  static File fileIn(String root) => File('$root/rules.json');

  Future<void> attach(Directory root) async {
    _file = fileIn(root.path);
    final raw = _read(_file!);
    say = raw.say;
    skip = raw.skip;
    presets = raw.presets;
    bookPresets = raw.bookPresets;
  }

  static _Stored _read(File f) {
    try {
      if (f.existsSync()) {
        final json = jsonDecode(f.readAsStringSync()) as Map;
        final stored = json['presets'] is Map ? json['presets'] as Map : const {};
        final books = stored['books'] is Map ? stored['books'] as Map : const {};
        return (
          say: (json['say'] as List? ?? const []).map(SayRule.fromJson).whereType<SayRule>().toList(),
          skip: (json['skip'] as List? ?? const []).map(SkipRule.fromJson).whereType<SkipRule>().toList(),
          presets: _choicesFrom(stored['every']),
          bookPresets: {
            for (final e in books.entries)
              if (e.key is String && e.value is Map) e.key as String: _choicesFrom(e.value),
          },
        );
      }
    } on Object {
      // Start with none, keeping the unreadable file as rules.json.broken
      // (the next save would write over a person's pronunciations).
      try {
        if (f.existsSync()) f.renameSync('${f.path}.broken');
      } on Object {
        // Nothing to keep.
      }
    }
    return (say: const [], skip: const [], presets: const {}, bookPresets: const {});
  }

  static PresetChoices _choicesFrom(Object? json) => {
        if (json is Map)
          for (final e in json.entries)
            if (SkipPreset.byName(e.key) case final p? when e.value is bool) p: e.value as bool,
      };

  static Map<String, bool> _choicesJson(PresetChoices c) => {for (final e in c.entries) e.key.name: e.value};

  /// The skip texts for a web novel from [plugin]; synchronous, for the
  /// isolate that loads a novel.
  static List<String> skipTextsSync(String root, String? plugin) => [
        for (final r in _read(fileIn(root)).skip)
          if (!r.forBooks && (r.plugin == null || r.plugin == plugin)) r.text,
      ];

  /// The rules for sites alone: what a web novel's chapters leave out.
  List<SkipRule> get siteSkip => [for (final r in skip) if (!r.forBooks) r];

  /// The "don't read lines like this" texts the voice passes over in
  /// [bookId]: its own, then every book's, in lower case (see
  /// [skippedLine]).
  List<String> skipFor(String bookId) => [
        for (final r in skip)
          if (r.book == bookId) r.text.toLowerCase(),
        for (final r in skip)
          if (r.everyBook && r.book == null) r.text.toLowerCase(),
      ];

  /// The say rules that apply to [bookId]: its own first, then every book's.
  List<SayRule> sayFor(String bookId) => [
        for (final r in say)
          if (r.book == bookId) r,
        for (final r in say)
          if (r.book == null) r,
      ];

  Future<void> addSay(SayRule rule) async {
    say = [
      for (final r in say)
        if (r.key != rule.key) r,
      rule,
    ];
    await _save();
  }

  /// [old] changed into [rule], in its place in the list (a pattern's
  /// place is its turn: see [respell]); one already there for [rule]'s
  /// word or pattern and book gives way.
  Future<void> replaceSay(SayRule old, SayRule rule) async {
    // The rule itself, or (the rules read again since) the same rule.
    var at = say.indexWhere((r) => identical(r, old));
    if (at < 0) at = say.indexWhere((r) => r.key == old.key);
    if (at < 0) return addSay(rule);
    say = [
      for (final (i, r) in say.indexed)
        if (i == at)
          rule
        else if (r.key != rule.key)
          r,
    ];
    await _save();
  }

  /// [rules] added at once (a list of pronunciations taken in), each that
  /// is not here already for its word and book; this phone's own stay.
  Future<void> addAll(List<SayRule> rules) async {
    final have = {for (final r in say) r.key};
    final fresh = [
      for (final r in rules)
        if (have.add(r.key)) r,
    ];
    if (fresh.isEmpty) return;
    say = [...say, ...fresh];
    await _save();
  }

  Future<void> removeSay(SayRule rule) async {
    say = [for (final r in say) if (!identical(r, rule)) r];
    await _save();
  }

  Future<void> addSkip(SkipRule rule) async {
    skip = [
      for (final r in skip)
        if (r.key != rule.key) r,
      rule,
    ];
    await _save();
  }

  Future<void> removeSkip(SkipRule rule) async {
    skip = [for (final r in skip) if (!identical(r, rule)) r];
    await _save();
  }

  /// Book [from]'s own pronunciations, skipped lines and presets as book
  /// [to]'s (a web novel moved to another source). Whether it had any.
  Future<bool> moveBook(String from, String to) async {
    final presets = bookPresets[from];
    if (presets == null && !say.any((r) => r.book == from) && !skip.any((r) => r.book == from)) return false;
    say = [for (final r in say) r.book == from ? r.forBook(to) : r];
    skip = [for (final r in skip) r.book == from ? SkipRule(text: r.text, book: to) : r];
    if (presets != null) {
      bookPresets = {
        for (final e in bookPresets.entries)
          if (e.key != from) e.key: e.value,
        to: presets,
      };
    }
    await _save();
    return true;
  }

  /// Whether [p] is on in [book] (its own choice, when it has its own),
  /// or in every book when [book] is null.
  bool presetOn(SkipPreset p, {String? book}) =>
      (book == null ? null : bookPresets[book]?[p]) ?? presets[p] ?? p.byDefault;

  /// The presets on in [book]: what its voice passes over.
  Set<SkipPreset> presetsFor(String? book) => {
        for (final p in SkipPreset.values)
          if (presetOn(p, book: book)) p,
      };

  /// Whether [book] has its presets of its own, rather than every book's.
  bool hasOwnPresets(String book) => bookPresets.containsKey(book);

  /// Switch [p]: for [book] when it has its own presets, else for every
  /// book (as a book's speed is set).
  Future<void> setPreset(SkipPreset p, bool on, {String? book}) async {
    final own = book == null ? null : bookPresets[book];
    if (own != null) {
      bookPresets = {...bookPresets, book!: {...own, p: on}};
    } else {
      presets = {...presets, p: on};
    }
    await _save();
  }

  /// Give [book] presets of its own, starting from every book's; or, not
  /// [own], back to every book's.
  Future<void> setOwnPresets(String book, bool own) async {
    if (own == hasOwnPresets(book)) return;
    bookPresets = own
        ? {
            ...bookPresets,
            book: {for (final p in SkipPreset.values) p: presetOn(p)},
          }
        : {
            for (final e in bookPresets.entries)
              if (e.key != book) e.key: e.value,
          };
    await _save();
  }

  Future<void> _save() async {
    changes.value++;
    // Not over the rules a restore is adding (see RestoreGate).
    if (RestoreGate.shut) return;
    try {
      await writeSafely(_file, jsonEncode({
        'say': [for (final r in say) r.toJson()],
        'skip': [for (final r in skip) r.toJson()],
        if (presets.isNotEmpty || bookPresets.isNotEmpty)
          'presets': {
            if (presets.isNotEmpty) 'every': _choicesJson(presets),
            if (bookPresets.isNotEmpty) 'books': {for (final e in bookPresets.entries) e.key: _choicesJson(e.value)},
          },
      }));
    } on Object {
      // Kept in memory until the next change.
    }
  }

  /// Back to nothing, as a library with no rules.json starts.
  @visibleForTesting
  void reset() {
    _file = null;
    say = const [];
    skip = const [];
    presets = const {};
    bookPresets = const {};
  }
}

/// A sentence as the voice is to say it, with the way back to the page's
/// text: the voice reports word positions in what it was given, and the
/// highlight belongs on the page's words.
class Respelled {
  const Respelled(this.text, this._spans);

  /// Unchanged text.
  const Respelled.same(this.text) : _spans = const [];

  final String text;

  /// Replaced stretches, in order: (start in [text], end in [text],
  /// start in the original, end in the original).
  final List<(int, int, int, int)> _spans;

  bool get changed => _spans.isNotEmpty;

  /// What was said differently, in order: a stretch of the original and
  /// what is said in its place ('' for nothing).
  List<({int start, int end, String said})> get changes => [
        for (final (s, e, os, oe) in _spans) (start: os, end: oe, said: text.substring(s, e)),
      ];

  /// Position [o] in [text] as a position in the original. Inside a
  /// replacement it maps to the replaced word's start, or its end if [end].
  int toOriginal(int o, {bool end = false}) {
    var shift = 0;
    for (final (s, e, os, oe) in _spans) {
      if (o < s) break;
      if (o < e || (end && o == e)) return end ? oe : os;
      shift = oe - e;
    }
    return o + shift;
  }

  /// The replaced stretches as plain lists, to go with the audio to another
  /// isolate.
  List<List<int>> get spanList => [
        for (final (s, e, os, oe) in _spans) [s, e, os, oe],
      ];

  /// [text] said with the stretches of [spanList] replaced.
  static Respelled fromSpanList(String text, List<Object?> list) => Respelled(text, [
        for (final l in list)
          if (l case [final int s, final int e, final int os, final int oe]) (s, e, os, oe),
      ]);
}

/// [text] with English titles before a name said in full: "Mr. Bennet" as
/// "Mister Bennet". espeak-ng, which the natural voices read English through,
/// takes the full stop of "Mr." before a capital letter as a sentence's end,
/// and the voice then says "Mister." and "Bennet" as two sentences: the name
/// came out garbled or not at all. Case matters ("MR." is left), and only a
/// title followed by a capitalised word is said in full. "St." is "Saint"
/// only when the word before it is not capitalised ("St. John", not "Main
/// St. Then"). Positions map back as for [respell].
Respelled sayTitles(String text) {
  if (!text.contains('.')) return Respelled.same(text);
  final hits = <(int, int, String)>[];
  for (final m in _titleBeforeName.allMatches(text)) {
    final title = m.group(1)!;
    if (title == 'St' && _afterCapitalised(text, m.start)) continue;
    hits.add((m.start, m.end, _titles[title]!));
  }
  return _respell(text, hits, const []);
}

const _titles = {
  'Mr': 'Mister',
  'Mrs': 'Missus',
  'Ms': 'Miz',
  'Dr': 'Doctor',
  'St': 'Saint',
  'Prof': 'Professor',
  'Capt': 'Captain',
  'Col': 'Colonel',
  'Gen': 'General',
  'Lt': 'Lieutenant',
  'Sgt': 'Sergeant',
  'Rev': 'Reverend',
  'Mme': 'Madame',
  'Mlle': 'Mademoiselle',
  'Messrs': 'Messieurs',
};

/// A title and its full stop, as a word of its own, before spaces and a
/// capital letter.
final _titleBeforeName = RegExp(
  r"(?<![\p{L}\p{N}.'’-])(" + _titles.keys.join('|') + r')\.(?=\s+\p{Lu})',
  unicode: true,
);

/// Whether the word just before [at] in [text] starts with a capital
/// ("Main" of "Main St.").
bool _afterCapitalised(String text, int at) {
  var i = at;
  while (i > 0 && text[i - 1] == ' ') {
    i--;
  }
  if (i == at || i == 0 || !_letter.hasMatch(text[i - 1])) return false;
  while (i > 0 && _letter.hasMatch(text[i - 1])) {
    i--;
  }
  return _capital.hasMatch(text[i]);
}

final _letter = RegExp(r'\p{L}', unicode: true);
final _capital = RegExp(r'\p{Lu}', unicode: true);

/// [unit] as its voice says it: its silent stretches (a footnote's marker,
/// shown on the page but not read) left out, and what the reader's
/// [presets] pass over ([quiet]: an author's note, a row of symbols; see
/// quietStretches), a web address said as its site while [presets] say so
/// (spelled out, a link went on letter by letter), a bracketed citation
/// left out, then the reader's own [rules]. Positions map back to the page
/// as for [respell]. A sentence the presets leave with nothing to say is
/// said as nothing, and so passed over; one left so by its marks and
/// citations alone is left as it is, for the lines-with-nothing-to-say rule
/// to pass over.
Respelled respellUnit(
  Speakable unit,
  List<SayRule> rules, {
  Set<SkipPreset> presets = defaultPresets,
  List<TextStretch> quiet = const [],
}) {
  final text = unit.text;
  bool fits(TextStretch s) => s.start >= 0 && s.end <= text.length && s.start < s.end;
  final left = quiet.where(fits).toList();
  final hits = <(int, int, String)>[
    for (final s in mergeStretches([...unit.silent.where(fits), ...left])) (s.start, s.end, ''),
  ];
  for (final h in speechHints(text)) {
    // A citation left out takes the space before it ("before [12], it").
    final start = h.kind == SpeechHintKind.citation && h.start > 0 && text[h.start - 1] == ' ' ? h.start - 1 : h.start;
    if (_overlaps(hits, start, h.end)) continue;
    final say = switch (h.kind) {
      SpeechHintKind.url => presets.contains(SkipPreset.links) ? _siteOf(text.substring(h.start, h.end)) : null,
      SpeechHintKind.citation => '',
      SpeechHintKind.email || SpeechHintKind.symbols => null,
    };
    if (say != null) hits.add((start, h.end, say));
  }
  final said = _respell(text, hits, rules);
  if (said.text.contains(_sayable) || left.isNotEmpty) return said;
  return _respell(text, const [], rules);
}

/// The longest paragraph passed over whole when it contains a skipped
/// line's words: a line such as "Support me on Patreon". In a longer one
/// only the sentences that contain them are, so the story around them is
/// still read.
const lineLength = 300;

/// What the reader's "don't read lines like this" ([texts], in lower case:
/// see ReadingRules.skipFor) leaves unsaid of [unit], a sentence of [book]:
/// all of it when it contains one of them, or when its paragraph does and
/// is no longer than a line ([lineLength]); else nothing. As the presets'
/// stretches, never taken off the page: the highlight and every place stay.
List<TextStretch> skippedLine(Book book, Speakable unit, List<String> texts) {
  if (texts.isEmpty || unit.text.isEmpty) return const [];
  final whole = [(start: 0, end: unit.text.length)];
  final said = unit.text.toLowerCase();
  if (texts.any(said.contains)) return whole;
  final i = unit.sectionIndex;
  final section = i >= 0 && i < book.sections.length && book.sections[i].index == i
      ? book.sections[i]
      : book.sections.where((s) => s.index == i).firstOrNull;
  if (section == null || unit.blockIndex < 0 || unit.blockIndex >= section.blocks.length) return const [];
  final block = section.blocks[unit.blockIndex];
  if (block.text.length > lineLength || unit.sentenceIndex < 0 || unit.sentenceIndex >= block.sentences.length) {
    return const [];
  }
  final sentence = block.sentences[unit.sentenceIndex];
  if (sentence.startOffset < 0 || sentence.endOffset > block.text.length) return const [];
  // Not the sentence it was found in (a book parsed again since): read.
  if (sentence.of(block.text).trim() != unit.text) return const [];
  final line = block.text.toLowerCase();
  return texts.any(line.contains) ? whole : const [];
}

/// Letters or digits in any script: something to say.
final _sayable = RegExp(r'[\p{L}\p{N}]', unicode: true);

bool _overlaps(List<(int, int, String)> hits, int s, int e) => hits.any((h) => s < h.$2 && e > h.$1);

/// How a web address is said: its site ("youtu.be" for
/// https://youtu.be/Vg_HBVOvVWk?t=44). A bare name in a sentence, such as
/// Amazon.com, is said as written (null).
String? _siteOf(String url) {
  final m = RegExp(r'^(?:[a-z][a-z0-9+.-]*://)?(www\.)?([^/?#\s]+)(.*)$', caseSensitive: false).firstMatch(url);
  if (m == null) return null;
  final bare = !url.contains('://') && m.group(1) == null && (m.group(3) ?? '').isEmpty;
  return bare ? null : m.group(2);
}

/// [text] with [rules] applied: each rule's word, whole and in any case,
/// replaced by how it should sound. The longest words are tried first, so
/// "Kael Ardent" wins over "Kael".
///
/// Which wins where two would change the same words: what the page and the
/// presets leave out or say otherwise (see [respellUnit]) first; then the
/// regular expressions, one after another in the order given (a book's own
/// before every book's, each list in the order its rules were made); then
/// the words, longest first. A stretch one has changed is not changed
/// again: every rule looks at the sentence as the page has it.
Respelled respell(String text, List<SayRule> rules) => _respell(text, const [], rules);

/// A rule's word as a pattern, made once (a list taken in from a file can
/// hold hundreds, tried on every sentence).
final _patterns = <String, RegExp>{};

RegExp _patternOf(String word, {bool matchCase = false, bool wholeWords = true}) {
  if (_patterns.length > 20000) _patterns.clear();
  final escaped = RegExp.escape(word);
  return _patterns['${matchCase ? 'c' : '-'}${wholeWords ? 'w' : '-'}$word'] ??= RegExp(
      wholeWords ? '(?<![\\p{L}\\p{N}])$escaped(?![\\p{L}\\p{N}])' : escaped,
      caseSensitive: matchCase,
      unicode: true);
}

/// The longest pattern a rule may have.
const longestPattern = 200;

/// The longest sentence the patterns are tried on: a page read as one
/// sentence (a scan with no full stops) is said without them rather than
/// held up.
const longestForPatterns = 3000;

/// A rule's regular expression as it is used: in any case (or only in its
/// own, with [matchCase]), Unicode-aware.
RegExp _compile(String pattern, {bool matchCase = false}) =>
    RegExp(pattern, caseSensitive: matchCase, unicode: true);

/// Rules' patterns, made once; null for one that is no pattern (a
/// rules.json written by hand), which is then never used.
final _regexes = <String, RegExp?>{};

/// The longest one pattern may take over one sentence before it is used
/// no more (see [patternTooSlow]).
const slowPattern = Duration(milliseconds: 250);

/// Patterns that took longer than [slowPattern] over a sentence, used no
/// more until the app starts again: one that held the voice up once does
/// not on every sentence after.
final _slow = <String>{};

/// Whether [pattern] held the voice up and is used no more (see
/// [slowPattern]).
bool patternTooSlow(String pattern) => _slow.contains(pattern);

@visibleForTesting
void markPatternSlow(String pattern, {bool slow = true}) => slow ? _slow.add(pattern) : _slow.remove(pattern);

RegExp? _regexOf(String pattern, {bool matchCase = false}) {
  if (_regexes.length > 2000) _regexes.clear();
  return _regexes.putIfAbsent('${matchCase ? 'c' : '-'}$pattern', () {
    if (patternProblem(pattern) != null) return null;
    try {
      return _compile(pattern, matchCase: matchCase);
    } on Object {
      return null;
    }
  });
}

/// Lines a pattern that could match nothing is tried on (see
/// [patternProblem]).
const _probes = [
  '',
  ' ',
  'a',
  'Ch. 12 picks up where Lv.5 left off~ [TL: hm] “Noooo,” she said, 5k gold! 3.5 x2 — end.',
];

/// Why [pattern] cannot be a rule's regular expression, in a few plain
/// words, or null when it can be. Too long; not a pattern at all; one that
/// can match nothing (it would say something between every two letters, or
/// nowhere); or one that can take so long on a sentence that the voice
/// stalls (see [_stallRisk]), or did ([patternTooSlow]). [sample] is tried
/// too.
String? patternProblem(String pattern, {String sample = ''}) {
  if (pattern.trim().isEmpty) return 'Type a pattern';
  if (pattern.length > longestPattern) return 'Too long: $longestPattern characters at most';
  final RegExp re;
  try {
    re = _compile(pattern);
  } on FormatException catch (e) {
    return 'Not a pattern: ${_plain(e.message)}';
  }
  if (_stallRisk(pattern) case final risk?) return risk;
  if (_slow.contains(pattern)) return 'Too slow: it held the voice up on a long sentence';
  try {
    for (final line in [..._probes, if (sample.length <= longestForPatterns) sample]) {
      for (final m in re.allMatches(line)) {
        if (m.end == m.start) return 'It can match nothing at all: it needs at least one letter or mark';
      }
    }
  } on Object {
    return 'Not a pattern';
  }
  return null;
}

/// [pattern] as the plain words it finds, when it finds only those: its
/// marks written with a backslash ("Mr\." is "Mr.") and a word's edge at
/// either end ("\bDr\.\b" is "Dr.", as a word is found whole anyway). What
/// a rule's pattern becomes when Regular expression is turned off. Null for
/// a real pattern, one with a "?", a class, a group or the like in it: it
/// stays as written, and is then looked for letter for letter.
String? plainOfPattern(String pattern) {
  var p = pattern.trim();
  if (p.startsWith(r'\b')) p = p.substring(2);
  if (p.endsWith(r'\b') && !p.endsWith(r'\\b')) p = p.substring(0, p.length - 2);
  final out = StringBuffer();
  for (var i = 0; i < p.length; i++) {
    final c = p[i];
    if (c == r'\') {
      // A mark written with a backslash is that mark; a letter or a digit
      // after one (\d, \s, \1) is a pattern's own.
      if (i + 1 >= p.length) return null;
      final next = p[++i];
      if (_letterOrDigit.hasMatch(next)) return null;
      out.write(next);
      continue;
    }
    if (r'.^$*+?()[]{}|'.contains(c)) return null;
    out.write(c);
  }
  final plain = out.toString().trim();
  return plain.isEmpty ? null : plain;
}

final _letterOrDigit = RegExp(r'[\p{L}\p{N}]', unicode: true);

String _plain(String message) {
  final m = message.split('\n').first.trim();
  return m.isEmpty ? 'it does not read as one' : m;
}

/// The most unbounded repeats of anything at all (".*", "[^x]+", "\S*")
/// one pattern may have: each one more multiplies the time a sentence it
/// does not match takes (".*.*.*x" took seconds over one long sentence).
const _broadRepeats = 2;

/// A group in a pattern: whether a repeat, or a choice, is inside it.
typedef _Inside = ({bool repeat, bool choice});

/// Why [pattern] could take so long over a sentence that the voice stalls,
/// or null. A repeated group with a repeat in it ("(a+)+", "(?:\w*\s)*",
/// "(x{2,})+") or a choice in it ("(a|a)+", "(.|\s)*"), which can take
/// exponentially long; or more than [_broadRepeats] repeats of anything.
String? _stallRisk(String pattern) {
  final open = <_Inside>[];
  // The group just closed, when a repeat or a choice is inside it.
  _Inside? closed;
  // Whether what came last matches almost anything (".", "\S", "[^x]").
  var broad = false;
  var broadRepeats = 0;
  for (var i = 0; i < pattern.length; i++) {
    final c = pattern[i];
    final justClosed = closed;
    final afterBroad = broad;
    closed = null;
    broad = false;
    if (c == r'\') {
      i++;
      broad = i < pattern.length && 'SWD'.contains(pattern[i]);
      continue;
    }
    if (c == '[') {
      // A class, up to its closing bracket ("[]" is an empty one, as in
      // JavaScript, whose patterns Dart's are).
      i++;
      broad = i < pattern.length && pattern[i] == '^';
      if (broad) i++;
      while (i < pattern.length && pattern[i] != ']') {
        if (pattern[i] == r'\') {
          i++;
          if (i < pattern.length && 'SWD'.contains(pattern[i])) broad = true;
        }
        i++;
      }
      continue;
    }
    final braces = c == '{' ? _braces.firstMatch(pattern.substring(i)) : null;
    if (c == '+' || c == '*' || braces != null) {
      if (justClosed != null && justClosed.repeat) return 'A repeat inside a repeat, such as (a+)+, can stall the voice';
      if (justClosed != null) return 'A repeated choice, such as (a|b)+, can stall the voice: write [ab]+ instead';
      final unbounded = braces == null || (braces.group(1) != null && braces.group(2)!.isEmpty);
      if (afterBroad && unbounded && ++broadRepeats > _broadRepeats) {
        return 'More than $_broadRepeats repeats of anything, such as .*, can stall the voice';
      }
      if (open.isNotEmpty) open.last = (repeat: true, choice: open.last.choice);
      if (braces != null) i += braces.group(0)!.length - 1;
      continue;
    }
    if (c == '.') {
      broad = true;
    } else if (c == '|') {
      if (open.isNotEmpty) open.last = (repeat: open.last.repeat, choice: true);
    } else if (c == '(') {
      open.add((repeat: false, choice: false));
    } else if (c == ')' && open.isNotEmpty) {
      final inner = open.removeLast();
      if (open.isNotEmpty) {
        open.last = (repeat: open.last.repeat || inner.repeat, choice: open.last.choice || inner.choice);
      }
      closed = inner.repeat || inner.choice ? inner : null;
    }
    // "(a+)?" repeats nothing: a "?" after a group leaves [closed] null.
  }
  return null;
}

/// "{2}", "{2,}" or "{2,5}" after something: how often it is repeated.
final _braces = RegExp(r'^\{(?:(\d*),(\d*)|\d+)\}');

/// [to] with what [m]'s groups found put in: $1 to $99 (the most the
/// pattern has: "$12" is group 1 and a "2" when it has fewer than 12),
/// ${name} for a named group, and $$ for a dollar sign. A group that found
/// nothing puts in nothing.
String expandGroups(String to, Match m) {
  if (!to.contains(r'$')) return to;
  return to.replaceAllMapped(_group, (g) {
    if (g[1] != null) return r'$';
    final name = g[2];
    if (name != null) {
      final n = int.tryParse(name);
      if (n != null) return n <= m.groupCount ? (m.group(n) ?? '') : '';
      if (m is RegExpMatch && m.groupNames.contains(name)) return m.namedGroup(name) ?? '';
      return '';
    }
    final digits = g[3]!;
    var n = int.parse(digits);
    var rest = '';
    if (n > m.groupCount && digits.length == 2) {
      n = int.parse(digits[0]);
      rest = digits[1];
    }
    return '${n <= m.groupCount ? (m.group(n) ?? '') : ''}$rest';
  });
}

final _group = RegExp(r'\$(?:(\$)|\{(\w+)\}|(\d{1,2}))');

/// A ready-made regular expression to pick in a rule's sheet: what it is
/// for, the pattern, what is said in its place, and a line it changes.
typedef ReadyMade = ({String title, String pattern, String say, String example});

/// Rules that web novels and books often want, ready to pick.
const readyMadeRules = <ReadyMade>[
  (
    title: 'Ch. 12 as Chapter 12',
    pattern: r'\bCh\.?\s*(\d+)\b',
    say: r'Chapter $1',
    example: 'Ch. 12 picks up where Ch.11 left off.',
  ),
  (
    title: 'Vol. 3 as Volume 3',
    pattern: r'\bVol\.?\s*(\d+)\b',
    say: r'Volume $1',
    example: 'The war ends in Vol. 3.',
  ),
  (
    title: 'Lv. 5 as Level 5',
    pattern: r'\bLv\.?\s*(\d+)\b',
    say: r'Level $1',
    example: 'Lv.5 Goblin, Lv. 12 Hunter',
  ),
  (
    title: '5k as 5 thousand',
    pattern: r'\b(\d+(?:\.\d+)?)\s?k\b',
    say: r'$1 thousand',
    example: 'The bounty rose from 5k to 7.5k gold.',
  ),
  (
    title: 'Translator notes in brackets',
    pattern: r'\s*\[(?:TL|T/N|TN|Ed|PR)(?:\s*note)?\s*:[^\]]*\]',
    say: '',
    example: '“Senior Brother [TL: shixiong, an older disciple] is back!”',
  ),
  (
    title: 'Tildes said as nothing',
    pattern: r'~+',
    say: '',
    example: '“Senpai~, wait~~!” ~~~',
  ),
  (
    title: 'Nooooo as Noo',
    pattern: r'(\p{L})(\1)\1{2,}',
    say: r'$1$2',
    example: '“Nooooo!” Aaaaargh. Hmmmmm.',
  ),
];

/// [text] with the stretches in [fixed] replaced, then [rules] where they do
/// not overlap those: the patterns in the order given, then the words (see
/// [respell]).
Respelled _respell(String text, List<(int, int, String)> fixed, List<SayRule> rules) {
  if (rules.isEmpty && fixed.isEmpty) return Respelled.same(text);
  final hits = [...fixed];
  bool free(int s, int e) => !hits.any((h) => s < h.$2 && e > h.$1);
  if (text.length <= longestForPatterns) {
    for (final r in rules) {
      if (!r.regex) continue;
      final re = _slow.contains(r.from) ? null : _regexOf(r.from, matchCase: r.matchCase);
      if (re == null) continue;
      // A bad rule never stops the voice: what it found so far stays, and
      // one that held it up is used no more.
      final took = Stopwatch()..start();
      try {
        for (final m in re.allMatches(text)) {
          if (m.end == m.start || !free(m.start, m.end)) continue;
          hits.add((m.start, m.end, expandGroups(r.to, m)));
        }
      } on Object {
        continue;
      } finally {
        if (took.elapsed > slowPattern) _slow.add(r.from);
      }
    }
  }
  // Longest first; of the same length, in the order given (a book's own
  // before every book's): a sort that moved them could let either win.
  final ordered = [
    for (var i = 0; i < rules.length; i++)
      if (!rules[i].regex) (i, rules[i]),
  ]..sort((a, b) {
      final longer = b.$2.from.length.compareTo(a.$2.from.length);
      return longer != 0 ? longer : a.$1.compareTo(b.$1);
    });
  for (final (_, r) in ordered) {
    for (final m in _patternOf(r.from, matchCase: r.matchCase, wholeWords: r.wholeWords).allMatches(text)) {
      if (!free(m.start, m.end)) continue;
      hits.add((m.start, m.end, r.to));
    }
  }
  if (hits.isEmpty) return Respelled.same(text);
  hits.sort((a, b) => a.$1.compareTo(b.$1));
  final out = StringBuffer();
  final spans = <(int, int, int, int)>[];
  var at = 0;
  for (final (s, e, to) in hits) {
    out.write(text.substring(at, s));
    final start = out.length;
    out.write(to);
    spans.add((start, out.length, s, e));
    at = e;
  }
  out.write(text.substring(at));
  return Respelled(out.toString(), spans);
}

/// A stretch of a paragraph said otherwise, and what is said there ('' for
/// nothing).
typedef SaidChange = ({int start, int end, String said});

/// What [preset] does to its own example (see [SkipPreset.example]), a
/// paragraph at a time: the paragraph as the page shows it, and what of it
/// is said otherwise. Worked out as a book is read aloud, so it shows what
/// happens.
List<({String text, List<SaidChange> changes})> presetExample(SkipPreset preset) {
  final blocks = [
    for (final p in preset.example)
      p.startsWith('# ')
          ? makeBlock(role: BlockRole.heading, text: p.substring(2))
          : makeBlock(role: BlockRole.paragraph, text: p),
  ];
  final book = Book(
    id: 'example',
    metadata: const BookMetadata(title: 'Example'),
    sections: [Section(id: 's0', index: 0, title: blocks.first.text, blocks: blocks)],
    toc: const [],
    source: SourceKind.unknown,
  );
  return [
    for (final (i, b) in blocks.indexed) (text: b.text, changes: _saidIn(book, i, {preset})),
  ];
}

/// How block [b] of [book]'s first section is said with [on]: its changes,
/// as offsets in the block's text.
List<SaidChange> _saidIn(Book book, int b, Set<SkipPreset> on) {
  final block = book.sections.first.blocks[b];
  final out = <SaidChange>[];
  for (final (i, s) in block.sentences.indexed) {
    final raw = s.of(block.text);
    final text = raw.trim();
    if (text.isEmpty) continue;
    final at = s.startOffset + raw.length - raw.trimLeft().length;
    final unit = Speakable(
      sectionIndex: 0,
      blockIndex: b,
      sentenceIndex: i,
      text: text,
      role: block.role,
      blockId: block.id,
    );
    final said = respellUnit(unit, const [], presets: on, quiet: quietStretches(book, unit, on));
    out.addAll([for (final c in said.changes) (start: c.start + at, end: c.end + at, said: c.said)]);
  }
  return out;
}
