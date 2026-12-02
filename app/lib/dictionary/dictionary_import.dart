import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';

import 'stardict.dart';

// Taking StarDict dictionaries in: from an archive as they are shared (.zip,
// .tar.gz, .tar.bz2, .tar.xz, .tar) or from their files picked together.
// Each is kept in a folder of its own, its files under fixed names
// (dict.ifo, dict.idx, dict.dict or dict.dict.dz, dict.syn): a word list
// that came gzipped is unpacked, a .dict.dz that is a plain gzip rather
// than a dictzip is too (a dictzip stays packed, read a chunk at a time).

/// A dictionary taken in: the folder it is kept in, under the dictionaries'.
class ImportedDictionary {
  const ImportedDictionary({required this.id, required this.name, required this.words});

  final String id;
  final String name;
  final int words;
}

/// What an import did: the dictionaries added, and what could not be, in words.
class DictionaryImport {
  const DictionaryImport(this.added, this.problems);

  final List<ImportedDictionary> added;
  final List<String> problems;
}

/// The kinds of file a StarDict dictionary is made of, by ending.
const _parts = ['.ifo', '.idx.gz', '.idx.dz', '.idx', '.dict.dz', '.dict.gz', '.dict', '.syn.gz', '.syn.dz', '.syn'];

/// [name]'s StarDict part ("ifo", "idx.gz"…) and the name without it, or
/// null for a file that is none.
({String base, String part})? dictionaryPart(String name) {
  final lower = name.toLowerCase();
  for (final p in _parts) {
    if (lower.endsWith(p) && lower.length > p.length) {
      return (base: name.substring(0, name.length - p.length), part: p.substring(1));
    }
  }
  return null;
}

bool _isArchive(String lower) => RegExp(r'\.(zip|tar|tgz|tbz2?|txz|tar\.(gz|bz2|xz))$').hasMatch(lower);

/// Take in the dictionaries in [files] (paths, each with the name it had
/// on the phone), keeping each in a new folder of [into]. Files of one
/// dictionary are told by their common name ("en-bn.ifo", "en-bn.idx").
/// Meant to run off the UI isolate: an archive is unpacked through files.
/// [move]: picked copies, moved rather than copied where they can be.
Future<DictionaryImport> importDictionaries(List<({String path, String name})> files, String into, {bool move = false}) async {
  await Directory(into).create(recursive: true);
  final work = Directory('$into/.taking-in-${DateTime.now().microsecondsSinceEpoch}');
  await work.create(recursive: true);
  final problems = <String>[];
  final added = <ImportedDictionary>[];
  // Each dictionary's files, by its name (with any folders it had in an archive).
  final groups = <String, Map<String, String>>{};
  final from = <String, String>{};
  var n = 0;
  try {
    for (final f in files) {
      final lower = f.name.toLowerCase();
      final part = dictionaryPart(f.name);
      if (part != null) {
        groups.putIfAbsent(part.base, () => {})[part.part] = f.path;
        from[part.base] = f.name;
      } else if (_isArchive(lower)) {
        try {
          final found = await _unpack(f.path, lower, '${work.path}/${n++}');
          if (found.isEmpty) problems.add('"${f.name}" has no StarDict dictionary in it.');
          for (final e in found.entries) {
            groups.putIfAbsent('${f.name}/${e.key}', () => {}).addAll(e.value);
            from['${f.name}/${e.key}'] = f.name;
          }
        } on Object catch (e) {
          problems.add('"${f.name}" could not be unpacked${_why(e)}.');
        }
      } else {
        problems.add('"${f.name}" is not part of a StarDict dictionary.');
      }
    }
    for (final g in groups.entries) {
      final named = from[g.key] ?? g.key;
      final parts = g.value;
      final ifo = parts['ifo'];
      final idx = parts['idx'] ?? parts['idx.gz'] ?? parts['idx.dz'];
      final dict = parts['dict'] ?? parts['dict.dz'] ?? parts['dict.gz'];
      if (ifo == null || idx == null || dict == null) {
        final lacks = [if (ifo == null) '.ifo', if (idx == null) '.idx', if (dict == null) '.dict or .dict.dz'];
        problems.add('"${_short(named)}" lacks its ${lacks.join(' and ')}: pick all its files together, or its archive.');
        continue;
      }
      try {
        added.add(await _keep(
          into: into,
          ifo: ifo,
          idx: (path: idx, packed: parts['idx'] == null),
          dict: (path: dict, packed: parts['dict'] == null),
          syn: parts['syn'] ?? parts['syn.gz'] ?? parts['syn.dz'],
          synPacked: parts['syn'] == null,
          move: move,
        ));
      } on Object catch (e) {
        problems.add('"${_short(named)}" could not be added${_why(e)}.');
      }
    }
  } finally {
    if (await work.exists()) await work.delete(recursive: true);
  }
  return DictionaryImport(added, problems);
}

String _short(String name) => name.split('/').last;

String _why(Object e) {
  if (e is FormatException) return ': ${e.message}';
  if (e is FileSystemException && e.osError?.errorCode == 28) return ': the phone is out of space';
  return '';
}

/// The StarDict files in the archive at [path] ([lower], its name), each
/// written to [into]: by dictionary (its path in the archive without the
/// ending), its parts.
Future<Map<String, Map<String, String>>> _unpack(String path, String lower, String into) async {
  await Directory(into).create(recursive: true);
  final found = <String, Map<String, String>>{};
  var k = 0;
  void keep(ArchiveFile f) {
    if (!f.isFile) return;
    final name = f.name.replaceAll(r'\', '/');
    if (name.split('/').contains('..')) return;
    final part = dictionaryPart(name);
    if (part == null) return;
    final out = '$into/${k++}.${part.part}';
    final stream = OutputFileStream(out);
    try {
      f.writeContent(stream);
    } finally {
      stream.closeSync();
    }
    found.putIfAbsent(part.base, () => {})[part.part] = out;
  }

  if (lower.endsWith('.zip')) {
    final input = InputFileStream(path);
    try {
      ZipDecoder().decodeStream(input).files.forEach(keep);
    } finally {
      input.closeSync();
    }
    return found;
  }
  // A tar, unpacked first to a plain one beside it when compressed.
  var tar = path;
  if (!lower.endsWith('.tar')) {
    tar = '$into/whole.tar';
    if (RegExp(r'\.(tgz|tar\.gz)$').hasMatch(lower)) {
      await File(path).openRead().transform(gzip.decoder).pipe(File(tar).openWrite());
    } else {
      final input = InputFileStream(path);
      final output = OutputFileStream(tar);
      try {
        final whole = RegExp(r'\.(txz|tar\.xz)$').hasMatch(lower)
            ? XZDecoder().decodeStream(input, output)
            : BZip2Decoder().decodeStream(input, output, verify: true);
        if (!whole) throw const FormatException('it arrived damaged');
      } finally {
        input.closeSync();
        output.closeSync();
      }
    }
  }
  final input = InputFileStream(tar);
  try {
    TarDecoder().decodeStream(input).files.forEach(keep);
  } finally {
    input.closeSync();
  }
  if (tar != path) await File(tar).delete();
  return found;
}

/// A file's first [n] bytes.
Future<Uint8List> _head(String path, int n) async {
  final f = await File(path).open();
  try {
    return await f.read(n);
  } finally {
    await f.close();
  }
}

/// [from] put at [to]: moved when [move] and the phone allows it, else copied.
Future<void> _place(String from, String to, {required bool move}) async {
  if (move) {
    try {
      await File(from).rename(to);
      return;
    } on FileSystemException {
      // Another storage: copied instead.
    }
  }
  await File(from).copy(to);
}

/// One dictionary's files checked and kept in a new folder of [into].
Future<ImportedDictionary> _keep({
  required String into,
  required String ifo,
  required ({String path, bool packed}) idx,
  required ({String path, bool packed}) dict,
  required String? syn,
  required bool synPacked,
  required bool move,
}) async {
  final info = StarDictInfo.parse(await File(ifo).readAsString(encoding: const Utf8Codec(allowMalformed: true)));
  final id = _idFor(info.name, into);
  final home = Directory('$into/.$id');
  await home.create(recursive: true);
  try {
    await File(ifo).copy('${home.path}/dict.ifo');
    // The word list, unpacked if it came gzipped (a .idx.dz is gzip too).
    final idxBytes = idx.packed ? const GZipDecoder().decodeBytes(await File(idx.path).readAsBytes()) : await File(idx.path).readAsBytes();
    final index = StarIndex.parse(idxBytes, offsetBits: info.offsetBits);
    if (index.length == 0) throw const FormatException('its word list is empty');
    if (idx.packed) {
      await File('${home.path}/dict.idx').writeAsBytes(idxBytes, flush: true);
    } else {
      await _place(idx.path, '${home.path}/dict.idx', move: move);
    }
    // The entries: a dictzip stays as it is; a plain gzip is unpacked.
    final dictFile = File(dict.path);
    final length = await dictFile.length();
    if (dict.packed) {
      final head = await _head(dict.path, 64 * 1024);
      if (head.length < 2 || head[0] != 0x1f || head[1] != 0x8b) {
        // Named .dz, but not packed at all.
        await _place(dict.path, '${home.path}/dict.dict', move: move);
      } else if (Dictzip.parseHeader(head, length) != null) {
        await _place(dict.path, '${home.path}/dict.dict.dz', move: move);
      } else {
        await dictFile.openRead().transform(gzip.decoder).pipe(File('${home.path}/dict.dict').openWrite());
      }
    } else {
      await _place(dict.path, '${home.path}/dict.dict', move: move);
    }
    if (syn != null) {
      final bytes = synPacked ? const GZipDecoder().decodeBytes(await File(syn).readAsBytes()) : await File(syn).readAsBytes();
      // A synonym list that cannot be read is left out, not the dictionary.
      try {
        StarSynonyms.parse(bytes);
        await File('${home.path}/dict.syn').writeAsBytes(bytes, flush: true);
      } on Object {
        // Without it.
      }
    }
    // Its first entry must read, or the dictionary is not kept: through the
    // word list already read, not read again.
    final dz = File('${home.path}/dict.dict.dz');
    final data = await DictData.open(await dz.exists() ? dz.path : '${home.path}/dict.dict');
    await StarDict(info: info, index: index, data: data).entry(0);
    await home.rename('$into/$id');
    return ImportedDictionary(id: id, name: info.name, words: index.length);
  } on Object {
    if (await home.exists()) await home.delete(recursive: true);
    rethrow;
  }
}

/// A folder name for a dictionary called [name], not yet taken in [into].
String _idFor(String name, String into) {
  var base = name.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  if (base.isEmpty) base = 'dictionary';
  if (base.length > 40) base = base.substring(0, 40);
  var id = base;
  for (var i = 2; Directory('$into/$id').existsSync() || Directory('$into/.$id').existsSync(); i++) {
    id = '$base-$i';
  }
  return id;
}
