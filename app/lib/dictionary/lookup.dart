import 'stardict.dart';

// Finding a word as it is met in a sentence: its forms, best first, and the
// entries each dictionary has for it.

/// The forms of [word] to look for, best first: as written (the punctuation
/// round it gone), then in small letters; then, for an English-looking
/// word, what it may come from ("running": "run", "studies": "study").
({List<String> asWritten, List<String> stems}) lookupForms(String word) {
  var w = word.trim().replaceAll('’', "'").replaceAll('‘', "'");
  // Marks (\p{M}) are part of a word: Bengali and Hindi vowel signs are
  // marks, and without them পানি was looked up as পান.
  w = w.replaceAll(RegExp(r'^[^\p{L}\p{M}\p{N}]+|[^\p{L}\p{M}\p{N}]+$', unicode: true), '');
  w = w.replaceFirst(RegExp(r"'s$"), '');
  if (w.isEmpty) return (asWritten: const [], stems: const []);
  final lower = w.toLowerCase();
  final asWritten = {w, lower}.toList();
  final stems = <String>{};
  if (RegExp(r'^[a-z]+$').hasMatch(lower) && lower.length > 3) {
    final n = lower.length;
    String cut(int k) => lower.substring(0, n - k);
    bool doubled(String s) => s.length > 2 && s[s.length - 1] == s[s.length - 2] && !'aeiouls'.contains(s[s.length - 1]);
    String undouble(String s) => s.substring(0, s.length - 1);
    if (lower.endsWith('ies') && n > 4) stems.add('${cut(3)}y');
    if (lower.endsWith('es')) stems.add(cut(2));
    if (lower.endsWith('s') && !lower.endsWith('ss')) stems.add(cut(1));
    if (lower.endsWith('ied') && n > 4) stems.add('${cut(3)}y');
    if (lower.endsWith('ed') && n > 4) {
      final base = cut(2);
      stems.add(base);
      stems.add('${base}e');
      if (doubled(base)) stems.add(undouble(base));
    }
    if (lower.endsWith('ing') && n > 5) {
      final base = cut(3);
      stems.add(base);
      stems.add('${base}e');
      if (doubled(base)) stems.add(undouble(base));
    }
    if (lower.endsWith('ier') && n > 4) stems.add('${cut(3)}y');
    if (lower.endsWith('iest') && n > 5) stems.add('${cut(4)}y');
    if (lower.endsWith('er') && n > 4) {
      final base = cut(2);
      stems.add(base);
      stems.add('${base}e');
      if (doubled(base)) stems.add(undouble(base));
    }
    if (lower.endsWith('est') && n > 5) {
      final base = cut(3);
      stems.add(base);
      stems.add('${base}e');
      if (doubled(base)) stems.add(undouble(base));
    }
    if (lower.endsWith('ily') && n > 4) stems.add('${cut(3)}y');
    if (lower.endsWith('ly') && n > 4) stems.add(cut(2));
  }
  stems.removeAll(asWritten);
  stems.removeWhere((s) => s.length < 2);
  return (asWritten: asWritten, stems: stems.toList());
}

/// The entries of [dict] for [word], best first, at most [max]: the word
/// as written, else a form it may come from, else another word the
/// dictionary has for it (its .syn), else words that start the same.
List<({int entry, bool close})> findEntries(StarDict dict, String word, {int max = 5}) {
  final forms = lookupForms(word);
  if (forms.asWritten.isEmpty) return const [];
  List<int> first(Iterable<String> words, List<int> Function(String) find) {
    for (final w in words) {
      final found = find(w);
      if (found.isNotEmpty) return found;
    }
    return const [];
  }

  var found = first(forms.asWritten, dict.index.find);
  if (found.isEmpty) found = first(forms.stems, dict.index.find);
  final syn = dict.synonyms;
  if (found.isEmpty && syn != null) found = first([...forms.asWritten, ...forms.stems], syn.find);
  if (found.isNotEmpty) {
    return [
      for (final i in found.toSet().take(max))
        if (i >= 0 && i < dict.index.length) (entry: i, close: false),
    ];
  }
  // Words that start as it does, its end cut back a letter at a time, but
  // never to less than most of it.
  final lower = forms.asWritten.last;
  final shortest = lower.length <= 3 ? lower.length : (lower.length * 0.6).ceil().clamp(3, lower.length);
  for (var n = lower.length; n >= shortest; n--) {
    final near = dict.index.startingWith(lower.substring(0, n), max: 3);
    if (near.isNotEmpty) return [for (final i in near) (entry: i, close: true)];
  }
  return const [];
}
