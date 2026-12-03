import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' show Inflate;

// StarDict dictionaries, read as StarDict itself reads them: the .ifo says
// what the dictionary is, the .idx lists its words in order (each with
// where its entry lies in the .dict and how long it is), the .dict (or the
// dictzipped .dict.dz) holds the entries, and an optional .syn names other
// words for an entry ("ran" for "run"). Pure Dart: no plugin, no network.

/// What a dictionary's .ifo says about it.
class StarDictInfo {
  const StarDictInfo({
    required this.name,
    required this.wordCount,
    this.synWordCount = 0,
    this.idxFileSize = 0,
    this.offsetBits = 32,
    this.sameTypeSequence,
    this.author = '',
    this.description = '',
    this.version = '',
  });

  /// Its bookname.
  final String name;
  final int wordCount;
  final int synWordCount;
  final int idxFileSize;

  /// 32, or 64 for a dictionary past 4 GB (idxoffsetbits).
  final int offsetBits;

  /// The kinds of the fields every entry holds, in order ("m", "tm", "h"),
  /// when they are the same for all; null when each field names its own.
  final String? sameTypeSequence;
  final String author;
  final String description;
  final String version;

  /// Read an .ifo's [text]. Throws a [FormatException] for a file that is
  /// not one.
  static StarDictInfo parse(String text) {
    final lines = const LineSplitter().convert(text.replaceFirst(String.fromCharCode(0xFEFF), ''));
    if (lines.isEmpty || !lines.first.trim().startsWith("StarDict's dict ifo file")) {
      throw const FormatException("Not a StarDict .ifo: it does not start as one");
    }
    final v = <String, String>{};
    for (final line in lines.skip(1)) {
      final at = line.indexOf('=');
      if (at <= 0) continue;
      v[line.substring(0, at).trim().toLowerCase()] = line.substring(at + 1).trim();
    }
    final name = v['bookname'] ?? '';
    final seq = v['sametypesequence'];
    return StarDictInfo(
      name: name.isEmpty ? 'Dictionary' : name,
      wordCount: int.tryParse(v['wordcount'] ?? '') ?? 0,
      synWordCount: int.tryParse(v['synwordcount'] ?? '') ?? 0,
      idxFileSize: int.tryParse(v['idxfilesize'] ?? '') ?? 0,
      offsetBits: v['idxoffsetbits'] == '64' ? 64 : 32,
      sameTypeSequence: seq == null || seq.isEmpty ? null : seq,
      author: v['author'] ?? '',
      description: v['description'] ?? '',
      version: v['version'] ?? '',
    );
  }
}

/// StarDict's order of words: g_ascii_strcasecmp on their UTF-8 bytes (only
/// A to Z folded, every other byte as it is, unsigned). The .idx and .syn
/// are sorted by it (and by strcmp among words it calls the same).
int _fold(int b) => b >= 0x41 && b <= 0x5A ? b + 32 : b;

/// A sorted list of words held as StarDict wrote it: the file's bytes, and
/// where each word starts in them. 100,000 words are a few megabytes and an
/// array of starts, found by binary search, never a list of strings.
class _WordList {
  _WordList(this.bytes, this.starts, this.order);

  final Uint8List bytes;

  /// Where each word starts, in the file's order (a .syn names entries by
  /// that number).
  final Int32List starts;

  /// The words in StarDict's order, when the file was not sorted as it
  /// should be (some tools write them so); null when it was.
  final Int32List? order;

  int get length => starts.length;

  int _at(int sorted) => order == null ? sorted : order![sorted];

  /// Where word [i]'s terminating zero is.
  int _end(int i) {
    var p = starts[i];
    while (bytes[p] != 0) {
      p++;
    }
    return p;
  }

  String word(int i) => utf8.decode(Uint8List.sublistView(bytes, starts[i], _end(i)), allowMalformed: true);

  /// Word [i] against [key] in StarDict's case-blind order (only the first
  /// [limit] bytes of the word, for a prefix).
  int _compare(int i, Uint8List key, {int? limit}) {
    var p = starts[i];
    final n = limit ?? key.length;
    for (var j = 0;; j++, p++) {
      final a = bytes[p];
      if (j == n) return limit != null || a == 0 ? 0 : 1;
      if (a == 0) return -1;
      final d = _fold(a) - _fold(key[j]);
      if (d != 0) return d;
    }
  }

  /// Word [i] against word [k], both of this list, case-blind.
  int _compareWords(int i, int k) {
    var p = starts[i], q = starts[k];
    for (;; p++, q++) {
      final a = bytes[p], b = bytes[q];
      final d = _fold(a) - _fold(b);
      if (d != 0) return d;
      if (a == 0) return 0;
    }
  }

  /// The first word, in StarDict's order, not before [key].
  int _lowerBound(Uint8List key, {int? limit}) {
    var lo = 0, hi = length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (_compare(_at(mid), key, limit: limit) < 0) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  bool _sameBytes(int i, Uint8List key) {
    final s = starts[i];
    for (var j = 0; j < key.length; j++) {
      if (bytes[s + j] != key[j]) return false;
    }
    return bytes[s + key.length] == 0;
  }

  /// The words that are [word] whatever its capitals (A to Z), as numbers
  /// in the file's order: the one written exactly so first.
  List<int> find(String word) {
    if (word.isEmpty || length == 0) return const [];
    final key = Uint8List.fromList(utf8.encode(word));
    final out = <int>[];
    for (var s = _lowerBound(key); s < length; s++) {
      final i = _at(s);
      if (_compare(i, key) != 0) break;
      if (_sameBytes(i, key)) {
        out.insert(0, i);
      } else {
        out.add(i);
      }
    }
    return out;
  }

  /// Up to [max] words that start with [prefix], in order.
  List<int> startingWith(String prefix, {int max = 3}) {
    if (prefix.isEmpty || length == 0) return const [];
    final key = Uint8List.fromList(utf8.encode(prefix));
    final out = <int>[];
    for (var s = _lowerBound(key, limit: key.length); s < length && out.length < max; s++) {
      final i = _at(s);
      if (_compare(i, key, limit: key.length) != 0) break;
      out.add(i);
    }
    return out;
  }

  /// The words at places [from] to [from] + [count] in StarDict's order
  /// (as numbers in the file's order): for going through them all, a page
  /// at a time. Past the end, fewer or none.
  List<int> range(int from, int count) {
    final start = from.clamp(0, length);
    final end = (start + math.max(count, 0)).clamp(0, length);
    return [for (var s = start; s < end; s++) _at(s)];
  }

  /// [bytes] as a list of words, each followed by [tail] bytes (an entry's
  /// place and size, or a synonym's entry number). Sorted, if the file was
  /// not. A last word cut short is left out.
  static _WordList read(Uint8List bytes, int tail) {
    // Counted first, so the starts fit in one array of their size.
    var n = 0;
    for (var p = 0; p < bytes.length;) {
      final z = bytes.indexOf(0, p);
      if (z < 0 || z + 1 + tail > bytes.length) break;
      n++;
      p = z + 1 + tail;
    }
    final starts = Int32List(n);
    var p = 0;
    for (var i = 0; i < n; i++) {
      starts[i] = p;
      p = bytes.indexOf(0, p) + 1 + tail;
    }
    final list = _WordList(bytes, starts, null);
    for (var i = 1; i < n; i++) {
      if (list._compareWords(i - 1, i) > 0) {
        final order = Int32List(n);
        for (var k = 0; k < n; k++) {
          order[k] = k;
        }
        final sorted = order.toList()..sort(list._compareWords);
        order.setAll(0, sorted);
        return _WordList(bytes, starts, order);
      }
    }
    return list;
  }
}

/// A dictionary's .idx: its words, and where each one's entry is.
class StarIndex {
  StarIndex._(this._words, this.offsetBits);

  final _WordList _words;
  final int offsetBits;

  int get length => _words.length;

  /// Read an .idx's [bytes] (whole, never compressed).
  static StarIndex parse(Uint8List bytes, {int offsetBits = 32}) =>
      StarIndex._(_WordList.read(bytes, offsetBits == 64 ? 12 : 8), offsetBits);

  String word(int i) => _words.word(i);

  /// Where entry [i] is in the .dict, and how long it is.
  ({int offset, int size}) place(int i) {
    final p = _words._end(i) + 1;
    final b = ByteData.sublistView(_words.bytes);
    if (offsetBits == 64) {
      return (offset: b.getUint32(p) * 0x100000000 + b.getUint32(p + 4), size: b.getUint32(p + 8));
    }
    return (offset: b.getUint32(p), size: b.getUint32(p + 4));
  }

  /// The entries for [word], whatever its capitals: the one written so first.
  List<int> find(String word) => _words.find(word);

  /// Up to [max] entries whose words start with [prefix].
  List<int> startingWith(String prefix, {int max = 3}) => _words.startingWith(prefix, max: max);

  /// The entries at places [from] to [from] + [count] in the dictionary's
  /// order of words (A to Z, whatever the capitals), for going through it.
  List<int> range(int from, int count) => _words.range(from, count);
}

/// A dictionary's .syn: other words for its entries.
class StarSynonyms {
  StarSynonyms._(this._words);

  final _WordList _words;

  static StarSynonyms parse(Uint8List bytes) => StarSynonyms._(_WordList.read(bytes, 4));

  int get length => _words.length;

  /// The entry numbers (.idx's) that [word] is another word for.
  List<int> find(String word) {
    final b = ByteData.sublistView(_words.bytes);
    return [for (final i in _words.find(word)) b.getUint32(_words._end(i) + 1)];
  }
}

/// Where the entries' bytes come from: a plain .dict, or a dictzipped
/// .dict.dz read a chunk at a time.
abstract class DictData {
  /// [size] bytes at [offset] of the entries, uncompressed. Sizes come from
  /// the .idx, which is not trusted: an entry is cut at the end of the
  /// entries and at [maxEntry], and one past the end throws.
  Future<Uint8List> read(int offset, int size);

  /// The most of an entry read: no dictionary's entry comes near it.
  static const maxEntry = 4 * 1024 * 1024;

  /// [path] as entries' data: a .dz must be a dictzip (an import turns a
  /// plain gzip into a .dict first).
  static Future<DictData> open(String path) async {
    if (!path.toLowerCase().endsWith('.dz')) return _PlainData(path, await File(path).length());
    final f = await File(path).open();
    try {
      final head = await f.read(64 * 1024);
      final z = Dictzip.parseHeader(head, await f.length());
      if (z == null) throw const FormatException('The .dict.dz is not a dictzip');
      return _DictzipData(path, z);
    } finally {
      await f.close();
    }
  }
}

class _PlainData implements DictData {
  _PlainData(this.path, this.length);

  final String path;
  final int length;

  @override
  Future<Uint8List> read(int offset, int size) async {
    if (offset < 0 || offset >= length) throw const FormatException('The entry lies past the end of the dictionary');
    size = size.clamp(0, (length - offset).clamp(0, DictData.maxEntry));
    final f = await File(path).open();
    try {
      await f.setPosition(offset);
      return await f.read(size);
    } finally {
      await f.close();
    }
  }
}

/// A dictzip's header: gzip, with a "RA" field naming the size of each
/// compressed chunk of [chunkLength] bytes, so any one can be inflated on
/// its own (each ends in a full flush).
class Dictzip {
  const Dictzip({required this.chunkLength, required this.offsets});

  final int chunkLength;

  /// Where each chunk starts in the file; one more, where the last ends.
  final List<int> offsets;

  int get chunkCount => offsets.length - 1;

  /// The dictzip header at the start of a file of [fileLength] bytes
  /// ([head], its first bytes), or null when it is a plain gzip or none.
  static Dictzip? parseHeader(Uint8List head, int fileLength) {
    if (head.length < 12 || head[0] != 0x1f || head[1] != 0x8b || head[2] != 8) return null;
    final flags = head[3];
    if (flags & 4 == 0) return null;
    final b = ByteData.sublistView(head);
    final xlen = b.getUint16(10, Endian.little);
    var p = 12;
    final extraEnd = p + xlen;
    if (extraEnd > head.length) return null;
    int? chlen;
    List<int>? sizes;
    while (p + 4 <= extraEnd) {
      final si1 = head[p], si2 = head[p + 1];
      final len = b.getUint16(p + 2, Endian.little);
      final data = p + 4;
      if (si1 == 0x52 && si2 == 0x41 && len >= 6) {
        // VER, CHLEN, CHCNT, then CHCNT sizes.
        chlen = b.getUint16(data + 2, Endian.little);
        final count = b.getUint16(data + 4, Endian.little);
        if (6 + count * 2 > len) return null;
        sizes = [for (var i = 0; i < count; i++) b.getUint16(data + 6 + i * 2, Endian.little)];
      }
      p = data + len;
    }
    if (chlen == null || sizes == null || chlen == 0) return null;
    p = extraEnd;
    // The file's name and a comment, each ending in a zero, then the header's CRC.
    for (final bit in const [8, 16]) {
      if (flags & bit == 0) continue;
      final z = head.indexOf(0, p);
      if (z < 0) return null;
      p = z + 1;
    }
    if (flags & 2 != 0) p += 2;
    final offsets = <int>[p];
    for (final s in sizes) {
      offsets.add(offsets.last + s);
    }
    if (offsets.last > fileLength) return null;
    return Dictzip(chunkLength: chlen, offsets: offsets);
  }
}

class _DictzipData implements DictData {
  _DictzipData(this.path, this.zip);

  final String path;
  final Dictzip zip;

  /// The last few chunks inflated: a word's neighbours are often looked up
  /// next, and an entry may span two.
  final _cache = <int, Uint8List>{};

  @override
  Future<Uint8List> read(int offset, int size) async {
    final whole = zip.chunkCount * zip.chunkLength;
    if (offset < 0 || offset >= whole) throw const FormatException('The entry lies past the end of the dictionary');
    size = size.clamp(0, (whole - offset).clamp(0, DictData.maxEntry));
    if (size <= 0) return Uint8List(0);
    final first = offset ~/ zip.chunkLength;
    final last = (offset + size - 1) ~/ zip.chunkLength;
    if (last >= zip.chunkCount) throw const FormatException('The entry lies past the end of the dictionary');
    final out = BytesBuilder(copy: false);
    RandomAccessFile? f;
    try {
      for (var c = first; c <= last; c++) {
        var plain = _cache.remove(c);
        if (plain == null) {
          f ??= await File(path).open();
          await f.setPosition(zip.offsets[c]);
          final packed = await f.read(zip.offsets[c + 1] - zip.offsets[c]);
          plain = Inflate(packed).getBytes();
          // Every chunk but the last is exactly chunkLength when inflated;
          // the last at most that.
          final lastChunk = c == zip.chunkCount - 1;
          if (plain.length > zip.chunkLength || (!lastChunk && plain.length != zip.chunkLength)) {
            throw const FormatException('A chunk of the dictionary is damaged');
          }
        }
        _cache[c] = plain;
        if (_cache.length > 6) _cache.remove(_cache.keys.first);
        final from = c == first ? offset - c * zip.chunkLength : 0;
        // The last chunk may end before the size the .idx gave.
        final to = c == last ? math.min(offset + size - c * zip.chunkLength, plain.length) : plain.length;
        if (from > to) throw const FormatException('The entry lies past the end of the dictionary');
        out.add(Uint8List.sublistView(plain, from, to));
      }
    } finally {
      await f?.close();
    }
    return out.takeBytes();
  }
}

/// One field of an entry: its kind (StarDict's letter: "m" plain meaning,
/// "t" phonetics, "h" HTML, "g" Pango markup, "x" XDXF…) and its text.
/// Pictures and sounds (capital kinds) are passed over.
class DictField {
  const DictField(this.type, this.text);

  final String type;
  final String text;

  @override
  String toString() => '$type:$text';
}

/// An entry's [data] as its fields: by [sameTypeSequence] when the .ifo has
/// one, else each field naming its own kind.
List<DictField> parseEntry(Uint8List data, String? sameTypeSequence) {
  final out = <DictField>[];
  String text(int from, int to) => utf8.decode(Uint8List.sublistView(data, from, to), allowMalformed: true);
  void add(int type, int from, int to) {
    // Capitals are binary (sounds, pictures): not shown.
    if (type >= 0x41 && type <= 0x5A) return;
    out.add(DictField(String.fromCharCode(type), text(from, to)));
  }

  var p = 0;
  if (sameTypeSequence != null) {
    final types = sameTypeSequence.codeUnits;
    for (var k = 0; k < types.length && p <= data.length; k++) {
      final t = types[k];
      final lastOne = k == types.length - 1;
      final binary = t >= 0x41 && t <= 0x5A;
      if (lastOne) {
        // The last field has no end mark nor size: it runs to the end.
        add(t, p, data.length);
        p = data.length;
      } else if (binary) {
        if (p + 4 > data.length) break;
        final n = ByteData.sublistView(data).getUint32(p);
        add(t, p + 4, (p + 4 + n).clamp(0, data.length));
        p += 4 + n;
      } else {
        var z = data.indexOf(0, p);
        if (z < 0) z = data.length;
        add(t, p, z);
        p = z + 1;
      }
    }
    return out;
  }
  while (p < data.length) {
    final t = data[p++];
    if (t >= 0x41 && t <= 0x5A) {
      if (p + 4 > data.length) break;
      final n = ByteData.sublistView(data).getUint32(p);
      add(t, p + 4, (p + 4 + n).clamp(0, data.length));
      p += 4 + n;
    } else {
      var z = data.indexOf(0, p);
      if (z < 0) z = data.length;
      add(t, p, z);
      p = z + 1;
    }
  }
  return out;
}

/// A dictionary opened to look words up in.
class StarDict {
  StarDict({required this.info, required this.index, required this.data, this.synonyms});

  final StarDictInfo info;
  final StarIndex index;
  final StarSynonyms? synonyms;
  final DictData data;

  /// The entry [i]: its word, and its fields.
  Future<({String word, List<DictField> fields})> entry(int i) async {
    final at = index.place(i);
    final bytes = await data.read(at.offset, at.size);
    return (word: index.word(i), fields: parseEntry(bytes, info.sameTypeSequence));
  }

  /// The dictionary in [dir], as an import keeps it (dict.ifo, dict.idx,
  /// dict.dict or dict.dict.dz, and dict.syn): the word lists read whole
  /// into memory (best done off the UI isolate: see [StarDictFiles]).
  static Future<StarDict> open(String dir) async {
    final files = await StarDictFiles.read(dir);
    return files.open();
  }
}

/// A dictionary's word lists, read from its folder: plain bytes, so they
/// cross from the isolate that read them without a copy.
class StarDictFiles {
  StarDictFiles({required this.dir, required this.info, required this.index, required this.dictPath, this.synonyms});

  final String dir;
  final StarDictInfo info;
  final StarIndex index;
  final StarSynonyms? synonyms;
  final String dictPath;

  static Future<StarDictFiles> read(String dir) async {
    final info = StarDictInfo.parse(await File('$dir/dict.ifo').readAsString(encoding: const Utf8Codec(allowMalformed: true)));
    final index = StarIndex.parse(await File('$dir/dict.idx').readAsBytes(), offsetBits: info.offsetBits);
    final syn = File('$dir/dict.syn');
    final synonyms = await syn.exists() ? StarSynonyms.parse(await syn.readAsBytes()) : null;
    final dz = File('$dir/dict.dict.dz');
    final dictPath = await dz.exists() ? dz.path : '$dir/dict.dict';
    return StarDictFiles(dir: dir, info: info, index: index, dictPath: dictPath, synonyms: synonyms);
  }

  Future<StarDict> open() async =>
      StarDict(info: info, index: index, synonyms: synonyms, data: await DictData.open(dictPath));
}
