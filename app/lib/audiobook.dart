import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/services.dart';
import 'package:tomevoice_document/tomevoice_document.dart'
    show Book, BookMetadata, ReadingLayout, SourceKind, bookIdOf;

import 'audio_tags.dart';
import 'library_store.dart';
import 'pictures.dart' show isPicture;
import 'safe_file.dart';
import 'speech_service.dart' show PickedFile;

// Audiobooks the reader already has: MP3, M4B, M4A, OPUS (OGG and AAC
// too), brought in through the usual ways in (Books on this phone, Share
// and Open with, or a whole folder) and played in TomeVoice's own player
// (audiobook_player.dart, audiobook_screen.dart).
//
// A single file is one audiobook. Files brought in together are one
// audiobook when they share an album (or have none to tell them apart);
// an M4B is a whole book by itself unless it shares its album with others
// (a book in parts). Its tracks go in the order their tags number them,
// else in the order of their names, numbers counted as numbers ("2"
// before "10"). Its chapters are those marked in the files (an M4B's, an
// MP3's CHAP frames, an Opus file's CHAPTERnnn), else one a file.
//
// On the phone an audiobook is a book's folder like any other
// (books/<id>): its files under tracks/, in order, its cover, and
// audiobook.json, which names them by where they are in the folder (so a
// backup restored elsewhere still finds them). Its place is the book's
// place, as a reading's is (LibraryStore.saveCursor): the track in its
// section, the milliseconds into it in its block. So History, the widgets,
// the resume card and sync carry it as they carry any book's.

/// The file kinds an audiobook comes in.
const audiobookExtensions = {'.mp3', '.m4b', '.m4a', '.opus', '.ogg', '.oga', '.aac'};

/// What a file manager may call them, when the name says nothing.
const _audioMimes = {
  'audio/mpeg',
  'audio/mp3',
  'audio/mp4',
  'audio/x-m4a',
  'audio/m4a',
  'audio/x-m4b',
  'audio/m4b',
  'audio/aac',
  'audio/aacp',
  'audio/ogg',
  'audio/opus',
  'audio/x-opus+ogg',
};

String _extOf(String name) {
  final base = name.replaceAll(r'\', '/').split('/').last;
  final dot = base.lastIndexOf('.');
  return dot <= 0 ? '' : base.substring(dot).toLowerCase();
}

/// Whether [f] is an audiobook's file, by its name or its kind.
bool isAudiobookFile(PickedFile f) {
  final ext = _extOf(f.name);
  if (audiobookExtensions.contains(ext)) return true;
  if (ext.isNotEmpty && ext != '.bin') return false;
  return _audioMimes.contains(f.mime?.toLowerCase());
}

/// What an audiobook whose audio files are not on this phone says (on the
/// shelf, its page, a Play): a backup never carries them (backup.dart,
/// keptInBooks). The same files added again are the same book, its place
/// kept.
const audioFilesAwayText = 'Audio files not on this phone: add them again';

/// An audiobook played whose audio files are not on this phone.
class AudioFilesAway implements Exception {
  const AudioFilesAway();

  @override
  String toString() => audioFilesAwayText;
}

/// The phone ran out of room bringing an audiobook in. Nothing of it was
/// kept; an audiobook brought in again keeps its files as they were.
class StorageFull implements Exception {
  const StorageFull();

  @override
  String toString() => 'The phone is out of storage space. Free some up, then add the audiobook again.';
}

/// Whether [e] is the phone's storage running out (ENOSPC).
bool isStorageFull(Object e) {
  if (e is StorageFull) return true;
  if (e is! FileSystemException) return false;
  final os = e.osError;
  return os != null && (os.errorCode == 28 || os.message.toLowerCase().contains('no space'));
}

// ------------------------------------------------------------------ model

/// One of an audiobook's files, in its order.
class AudioTrack {
  const AudioTrack({required this.file, required this.name, this.durationMs = 0});

  /// Where it is in the book's folder: "tracks/001.mp3".
  final String file;

  /// Its name as it was brought in ("CD 1/01 Intro.mp3").
  final String name;

  /// How long it plays; 0 when the phone could not say.
  final int durationMs;

  AudioTrack withDuration(int ms) => AudioTrack(file: file, name: name, durationMs: ms);

  Map<String, Object?> toJson() => {'file': file, 'name': name, if (durationMs > 0) 'ms': durationMs};

  static AudioTrack fromJson(Map<String, Object?> j) => AudioTrack(
        file: j['file'] as String? ?? '',
        name: j['name'] as String? ?? '',
        durationMs: (j['ms'] as num?)?.toInt() ?? 0,
      );
}

/// Where a chapter starts: in which track, how far into it.
class AudioChapter {
  const AudioChapter({required this.title, required this.track, required this.startMs});

  final String title;
  final int track;
  final int startMs;

  Map<String, Object?> toJson() => {'title': title, 'track': track, 'ms': startMs};

  static AudioChapter fromJson(Map<String, Object?> j) => AudioChapter(
        title: j['title'] as String? ?? '',
        track: (j['track'] as num?)?.toInt() ?? 0,
        startMs: (j['ms'] as num?)?.toInt() ?? 0,
      );

  @override
  String toString() => 'AudioChapter($title, $track, $startMs)';
}

/// An audiobook as it is kept in its folder (audiobook.json).
class Audiobook {
  const Audiobook({required this.title, required this.authors, required this.tracks, required this.chapters});

  /// The file it is kept in, in its book's folder.
  static const fileName = 'audiobook.json';

  final String title;
  final List<String> authors;
  final List<AudioTrack> tracks;

  /// In order; at least one, at the start of the first track.
  final List<AudioChapter> chapters;

  Map<String, Object?> toJson() => {
        'v': 1,
        'title': title,
        'authors': authors,
        'tracks': [for (final t in tracks) t.toJson()],
        'chapters': [for (final c in chapters) c.toJson()],
      };

  static Audiobook fromJson(Map<String, Object?> j) {
    final tracks = [
      for (final t in j['tracks'] as List? ?? const [])
        if (t is Map) AudioTrack.fromJson(Map<String, Object?>.from(t)),
    ];
    final chapters = [
      for (final c in j['chapters'] as List? ?? const [])
        if (c is Map) AudioChapter.fromJson(Map<String, Object?>.from(c)),
    ]
      ..removeWhere((c) => c.track < 0 || c.track >= tracks.length)
      ..sort((a, b) => a.track != b.track ? a.track.compareTo(b.track) : a.startMs.compareTo(b.startMs));
    return Audiobook(
      title: j['title'] as String? ?? '',
      authors: [for (final a in j['authors'] as List? ?? const []) a.toString()],
      tracks: tracks,
      chapters: chapters.isEmpty && tracks.isNotEmpty
          ? [for (var i = 0; i < tracks.length; i++) AudioChapter(title: _stem(tracks[i].name), track: i, startMs: 0)]
          : chapters,
    );
  }

  /// The audiobook kept in book folder [dir]. Throws when there is none.
  static Future<Audiobook> load(String dir) async {
    final raw = jsonDecode(await File('$dir/$fileName').readAsString());
    if (raw is! Map) throw const FormatException('Not an audiobook');
    final book = fromJson(Map<String, Object?>.from(raw));
    if (book.tracks.isEmpty) throw const FormatException('An audiobook with no files');
    return book;
  }

  Future<void> save(String dir) => writeSafely(File('$dir/$fileName'), jsonEncode(toJson()));

  /// Its length, when every file's is known; 0 otherwise.
  int get totalMs => tracks.any((t) => t.durationMs <= 0) ? 0 : tracks.fold(0, (a, t) => a + t.durationMs);

  /// Where track [i] starts in the whole book, when the ones before it say.
  int startOf(int i) {
    var ms = 0;
    for (var k = 0; k < i && k < tracks.length; k++) {
      ms += tracks[k].durationMs;
    }
    return ms;
  }

  /// The chapter playing [ms] into track [track].
  int chapterAt(int track, int ms) {
    var at = 0;
    for (var i = 0; i < chapters.length; i++) {
      final c = chapters[i];
      if (c.track < track || (c.track == track && c.startMs <= ms)) {
        at = i;
      } else {
        break;
      }
    }
    return at;
  }

  /// Where chapter [i] ends in its track: where the next starts in it, else
  /// the track's end ([trackMs], the player's word for it, when the track
  /// is the one playing; else what was kept). 0 when nobody knows.
  int chapterEndMs(int i, {int trackMs = 0}) {
    final c = chapters[i];
    if (i + 1 < chapters.length && chapters[i + 1].track == c.track) return chapters[i + 1].startMs;
    final length = trackMs > 0 ? trackMs : tracks[c.track].durationMs;
    return length;
  }

  /// How far [ms] into track [track] is through the whole book, 0 to 1: by
  /// time when every length is known, else by tracks.
  double progressAt(int track, int ms, {int trackMs = 0}) {
    final total = totalMs;
    if (total > 0) return ((startOf(track) + ms) / total).clamp(0.0, 1.0);
    final length = trackMs > 0 ? trackMs : tracks[track].durationMs;
    final within = length > 0 ? (ms / length).clamp(0.0, 1.0) : 0.0;
    return ((track + within) / tracks.length).clamp(0.0, 1.0);
  }
}

/// The empty reading layout of an audiobook: there is no text in it to set
/// out. What asks a book for its layout (its page, the AI, sync with
/// KOReader) finds nothing to read, and plays nothing.
ReadingLayout audiobookLayout(LibraryEntry e) => ReadingLayout.build(Book(
      id: e.id,
      metadata: BookMetadata(title: e.title, authors: e.authors),
      sections: const [],
      toc: const [],
      source: SourceKind.audiobook,
    ));

// ------------------------------------------------------------- the platform

/// What Android tells of audio files (AudiobookPlayer.kt): their lengths
/// and tags, their pictures, and a folder's files copied in. Quiet where
/// there is no platform (tests): nothing is known.
class AudiobookFiles {
  const AudiobookFiles._();

  static const _channel = MethodChannel('tomevoice/tts');

  /// Each file's length (0 unknown) and the tags Android read.
  static Future<List<({int durationMs, AudioFileTags tags})>> probe(List<String> paths) async {
    List<Object?>? raw;
    try {
      raw = await _channel.invokeListMethod<Object?>('audiobookProbe', {'paths': paths});
    } on Object {
      raw = null;
    }
    return [
      for (var i = 0; i < paths.length; i++)
        () {
          final m = raw != null && i < raw.length && raw[i] is Map
              ? Map<String, Object?>.from(raw[i]! as Map)
              : const <String, Object?>{};
          String? s(String k) => (m[k] as String?)?.trim().isEmpty ?? true ? null : (m[k] as String).trim();
          int? n(String k) => int.tryParse(RegExp(r'^\s*(\d+)').firstMatch(s(k) ?? '')?.group(1) ?? '');
          return (
            durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
            tags: AudioFileTags(
              title: s('title'),
              artist: s('artist'),
              albumArtist: s('albumArtist'),
              album: s('album'),
              track: n('track'),
              disc: n('disc'),
            ),
          );
        }(),
    ];
  }

  /// The picture Android finds in the file at [path], or null.
  static Future<Uint8List?> picture(String path) async {
    try {
      return await _channel.invokeMethod<Uint8List>('audiobookPicture', {'path': path});
    } on Object {
      return null;
    }
  }

  /// The folders TomeVoice keeps the right to (a backup folder, say).
  static Future<List<String>> heldFolders() async {
    try {
      return (await _channel.invokeListMethod<Object?>('audiobookHeldFolders'))?.whereType<String>().toList() ??
          const [];
    } on Object {
      return const [];
    }
  }

  /// The audio files and pictures of folder [tree] (two folders deep),
  /// copied in. [release]: the right to the folder is let go after.
  static Future<List<PickedFile>> folderFiles(String tree, {required bool release}) async {
    final raw = await _channel.invokeListMethod<Object?>('audiobookFolderFiles', {'tree': tree, 'release': release});
    return [
      for (final m in raw ?? const [])
        if (m is Map) PickedFile.fromMap(m),
    ];
  }
}

// ------------------------------------------------------------ bringing in

/// A file brought in, with what it says of itself.
class AudioPick {
  const AudioPick(this.file, this.tags, {this.durationMs = 0});

  final PickedFile file;
  final AudioFileTags tags;

  /// How long it plays; 0 when not known.
  final int durationMs;

  String get name => file.name;
}

/// What each of [files] says of itself: its own tags, filled in with what
/// Android reads, and its length. One cover is kept, the first found: a
/// picture each of fifty tracks is a lot to hold for nothing. Each file's
/// tags are read on an isolate of their own (an Ogg file's may be 16 MB
/// to go through), so the app keeps drawing; [onRead] is told how many of
/// them are read.
Future<List<AudioPick>> readAudioPicks(List<PickedFile> files, {void Function(int done)? onRead}) async {
  final probed = await AudiobookFiles.probe([for (final f in files) f.path]);
  final out = <AudioPick>[];
  var covered = false;
  for (var i = 0; i < files.length; i++) {
    final path = files[i].path;
    var tags = (await Isolate.run(() => readAudioTags(path))).orFrom(probed[i].tags);
    onRead?.call(i + 1);
    if (covered && tags.cover != null) tags = _withoutCover(tags);
    covered = covered || tags.cover != null;
    final ms = probed[i].durationMs > 0 ? probed[i].durationMs : (tags.duration?.inMilliseconds ?? 0);
    out.add(AudioPick(files[i], tags, durationMs: ms));
  }
  return out;
}

AudioFileTags _withoutCover(AudioFileTags t) => AudioFileTags(
      title: t.title,
      artist: t.artist,
      albumArtist: t.albumArtist,
      album: t.album,
      track: t.track,
      disc: t.disc,
      chapters: t.chapters,
      duration: t.duration,
    );

String _key(String? s) => (s ?? '').toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

/// [picks], brought in together, as audiobooks: those sharing an album are
/// one, as are those with none (they came together); an M4B with no album
/// is a book by itself. With [oneBook] (a folder), all of them are one.
List<List<AudioPick>> groupAudiobooks(List<AudioPick> picks, {bool oneBook = false}) {
  if (oneBook || picks.length <= 1) return picks.isEmpty ? const [] : [picks];
  final groups = <String, List<AudioPick>>{};
  for (final p in picks) {
    final album = _key(p.tags.album);
    final key = album.isNotEmpty
        ? 'album $album'
        : _extOf(p.name) == '.m4b'
            ? 'file ${p.file.path}'
            : 'loose';
    (groups[key] ??= []).add(p);
  }
  return groups.values.toList();
}

/// [group]'s files in the order they play: by disc and track number when
/// every one has a number and no two the same, else by name ("CD 1/02"
/// before "CD 2/01", "2" before "10").
List<AudioPick> orderTracks(List<AudioPick> group) {
  final numbered = group.every((p) => p.tags.track != null) &&
      {for (final p in group) (p.tags.disc ?? 0, p.tags.track)}.length == group.length;
  final out = [...group];
  if (numbered) {
    out.sort((a, b) {
      final disc = (a.tags.disc ?? 0).compareTo(b.tags.disc ?? 0);
      if (disc != 0) return disc;
      final track = a.tags.track!.compareTo(b.tags.track!);
      return track != 0 ? track : naturalCompare(a.name, b.name);
    });
  } else {
    out.sort((a, b) => naturalCompare(a.name, b.name));
  }
  return out;
}

final _runs = RegExp(r'\d+|\D+');

/// [a] before [b] as a person orders names: letters without regard to
/// case, runs of digits by their value ("Part 2" before "Part 10").
int naturalCompare(String a, String b) {
  final x = _runs.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
  final y = _runs.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final p = x[i], q = y[i];
    final pn = int.tryParse(p), qn = int.tryParse(q);
    final c = pn != null && qn != null ? (pn != qn ? pn.compareTo(qn) : p.length.compareTo(q.length)) : p.compareTo(q);
    if (c != 0) return c;
  }
  final c = x.length.compareTo(y.length);
  return c != 0 ? c : a.compareTo(b);
}

/// A file's name without its folders and kind: "CD 1/01 Intro.mp3" is
/// "01 Intro".
String _stem(String name) {
  final base = name.replaceAll(r'\', '/').split('/').last;
  final dot = base.lastIndexOf('.');
  return dot > 0 ? base.substring(0, dot) : base;
}

/// A track's name as a chapter's title: its number and the marks after it
/// left off ("01 - Intro" is "Intro"); the name as it is when that leaves
/// nothing.
String chapterTitleFromName(String name) {
  final stem = _stem(name).replaceAll('_', ' ').trim();
  final bare =
      stem.replaceFirst(RegExp(r'^(?:track|chapter|part)?\s*\d+\s*[-.:)\]]*\s*', caseSensitive: false), '').trim();
  return bare.isEmpty ? stem : bare;
}

/// The title, authors and chapters of an audiobook of [ordered] (its files
/// in order): the album, else a single file's title, else what the names
/// share (else [fallbackTitle], a folder's name, else the first name).
({String title, List<String> authors, List<AudioChapter> chapters}) describeAudiobook(
  List<AudioPick> ordered, {
  String? fallbackTitle,
}) {
  String? first(String? Function(AudioFileTags t) of) {
    for (final p in ordered) {
      final v = of(p.tags)?.trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }

  final single = ordered.length == 1;
  final shared = _sharedName([for (final p in ordered) _stem(p.name)]);
  final title = first((t) => t.album) ??
      (single ? first((t) => t.title) : null) ??
      (shared.length >= 3 ? shared : null) ??
      fallbackTitle ??
      _stem(ordered.first.name);
  final author = first((t) => t.albumArtist) ?? first((t) => t.artist);

  // A file's own title names its chapter only when the files' titles tell
  // them apart (every track titled with the book's name says nothing).
  final titles = [for (final p in ordered) p.tags.title?.trim() ?? ''];
  final ownTitles = !single && titles.every((t) => t.isNotEmpty) && titles.toSet().length == titles.length;
  final chapters = <AudioChapter>[];
  for (var i = 0; i < ordered.length; i++) {
    final marks = ordered[i].tags.chapters;
    if (marks.isNotEmpty) {
      for (final (k, m) in marks.indexed) {
        // A first mark a moment in still starts at the start: nothing is
        // left before it.
        final at = k == 0 && m.start < const Duration(seconds: 2) ? 0 : m.start.inMilliseconds;
        chapters.add(AudioChapter(title: m.title, track: i, startMs: at));
      }
      if (chapters.where((c) => c.track == i).first.startMs > 0) {
        chapters.insert(
          chapters.indexWhere((c) => c.track == i),
          AudioChapter(title: single ? 'Opening' : chapterTitleFromName(ordered[i].name), track: i, startMs: 0),
        );
      }
    } else {
      chapters.add(AudioChapter(
        title: single ? title : (ownTitles ? titles[i] : chapterTitleFromName(ordered[i].name)),
        track: i,
        startMs: 0,
      ));
    }
  }
  return (title: title, authors: author == null ? const [] : _authors(author), chapters: chapters);
}

/// "A and B", "A; B", "A, B" as two authors; one name as it is.
List<String> _authors(String s) => [
      for (final a in s.split(RegExp(r'\s*;\s*|\s*/\s*|\s+&\s+')))
        if (a.trim().isNotEmpty) a.trim(),
    ];

/// What the names share at their start, its numbers and marks taken off
/// its end ("Dune - 01", "Dune - 02" share "Dune").
String _sharedName(List<String> names) {
  if (names.isEmpty) return '';
  if (names.length == 1) return names.single.trim();
  var prefix = names.first;
  for (final n in names.skip(1)) {
    var i = 0;
    while (i < prefix.length && i < n.length && prefix[i].toLowerCase() == n[i].toLowerCase()) {
      i++;
    }
    prefix = prefix.substring(0, i);
  }
  return prefix.replaceFirst(RegExp(r'[\s\d_.,:;()\[\]-]+$'), '').trim();
}

/// The id an audiobook of [ordered] has: its files' sizes and the start
/// and end of each, so the same files brought in again are the same book,
/// its place kept, without reading hours of audio.
Future<String> audiobookIdOf(List<AudioPick> ordered) async {
  final print = BytesBuilder(copy: false)..add(utf8.encode('audiobook'));
  for (final p in ordered) {
    final f = await File(p.file.path).open();
    try {
      final length = await f.length();
      print.add(utf8.encode('|$length|'));
      print.add(await f.read(64 * 1024));
      if (length > 128 * 1024) {
        await f.setPosition(length - 64 * 1024);
        print.add(await f.read(64 * 1024));
      }
    } finally {
      await f.close();
    }
  }
  return bookIdOf(Uint8List.fromList(sha256.convert(print.takeBytes()).bytes));
}

final _coverName = RegExp(r'^(cover|folder|front|album\s*art\w*)\b', caseSensitive: false);

/// A picture among [pictures] to be the cover: one called cover, folder or
/// front first, else the first.
PickedFile? coverAmong(List<PickedFile> pictures) {
  if (pictures.isEmpty) return null;
  for (final p in pictures) {
    if (_coverName.hasMatch(_stem(p.name).trim())) return p;
  }
  return pictures.first;
}

Future<void> _move(String from, String to) async {
  final source = File(from);
  try {
    await source.rename(to);
  } on FileSystemException {
    await source.copy(to);
    await source.delete();
  }
}

/// The audiobook of [ordered] (its files in order) made and put in the
/// library: its files moved into its folder, its cover found (in a file,
/// else [pictures], else what Android finds), and audiobook.json written.
/// Brought in again, it keeps its place, its shelf and the name given it
/// (a backup restored without its files: see audioFilesAwayText).
/// [onMoved] is told how many files are in. The files go into tracks-new
/// and take the place of the old tracks only once all are in: the phone
/// running out of room half way ([StorageFull]) leaves the audiobook as it
/// was, and nothing of the new.
Future<LibraryEntry> importAudiobook(
  LibraryStore store,
  List<AudioPick> ordered, {
  List<PickedFile> pictures = const [],
  String? fallbackTitle,
  void Function(int done)? onMoved,
}) async {
  if (ordered.isEmpty) throw ArgumentError('An audiobook needs files');
  final id = await audiobookIdOf(ordered);
  final dir = store.bookDir(id);
  final described = describeAudiobook(ordered, fallbackTitle: fallbackTitle);
  final folder = Directory(dir);
  final isNew = !await folder.exists();
  final tracksDir = Directory('$dir/tracks');
  final fresh = Directory('$dir/tracks-new');
  final width = math.max(3, '${ordered.length}'.length);
  final tracks = <AudioTrack>[];
  try {
    if (await fresh.exists()) await fresh.delete(recursive: true);
    await fresh.create(recursive: true);
    for (final (i, p) in ordered.indexed) {
      var ext = _extOf(p.name);
      if (!audiobookExtensions.contains(ext)) ext = '.audio';
      final name = '${'${i + 1}'.padLeft(width, '0')}$ext';
      await _move(p.file.path, '${fresh.path}/$name');
      await LibraryStore.dropIncoming(File(p.file.path));
      tracks.add(AudioTrack(file: 'tracks/$name', name: p.name, durationMs: p.durationMs));
      onMoved?.call(i + 1);
    }
    // Brought in again: its new files in place of the old.
    if (await tracksDir.exists()) await tracksDir.delete(recursive: true);
    await fresh.rename(tracksDir.path);
  } on Object catch (e) {
    try {
      if (isNew) {
        if (await folder.exists()) await folder.delete(recursive: true);
      } else if (await fresh.exists()) {
        await fresh.delete(recursive: true);
      }
    } on Object {
      // Gone with the next import of it.
    }
    if (isStorageFull(e)) throw const StorageFull();
    rethrow;
  }

  try {
    // The cover: the files' own, a picture brought with them, or Android's.
    String? cover;
    await for (final old in folder.list()) {
      if (old is File && old.path.replaceAll(r'\', '/').split('/').last.startsWith('cover.')) await old.delete();
    }
    Uint8List? art = ordered.map((p) => p.tags.cover).whereType<Uint8List>().firstOrNull;
    // (One brought for several books is the first one's.)
    PickedFile? picked;
    if (art == null) {
      picked = coverAmong([
        for (final p in pictures)
          if (await File(p.path).exists()) p
      ]);
    }
    if (picked != null) {
      var ext = _extOf(picked.name);
      if (ext.isEmpty) ext = '.jpg';
      cover = '$dir/cover$ext';
      await _move(picked.path, cover);
    } else {
      art ??= await AudiobookFiles.picture('$dir/${tracks.first.file}');
      if (art != null && art.isNotEmpty) {
        final png = art.length > 3 && art[0] == 0x89 && art[1] == 0x50;
        cover = '$dir/cover${png ? '.png' : '.jpg'}';
        await File(cover).writeAsBytes(art, flush: true);
      }
    }

    final book = Audiobook(
      title: described.title,
      authors: described.authors,
      tracks: tracks,
      chapters: described.chapters,
    );
    await book.save(dir);
    final entry = LibraryEntry(
      id: id,
      title: book.title,
      authors: book.authors,
      source: SourceKind.audiobook,
      wordCount: 0,
      sourcePath: '$dir/${tracks.first.file}',
      addedAt: DateTime.now(),
      cover: cover,
    );
    return await store.addAudiobook(entry);
  } on Object catch (e) {
    if (isStorageFull(e)) throw const StorageFull();
    rethrow;
  }
}

/// The audiobooks among [files] (picked or shared together) made and put
/// in the library, pictures brought with them taken as their covers; the
/// rest of the files are returned, to be brought in as books. Each that
/// could not be made is said in [failures]. [onBook] is told each one's
/// name as it is made, [onProgress] how far along it all is (each file's
/// tags read, then each moved in).
Future<({List<PickedFile> rest, List<LibraryEntry> added})> importAudiobooksAmong(
  LibraryStore store,
  List<PickedFile> files,
  List<String> failures, {
  void Function(String name)? onBook,
  void Function(int done, int total)? onProgress,
}) async {
  final audio = [
    for (final f in files)
      if (isAudiobookFile(f)) f
  ];
  if (audio.isEmpty) return (rest: files, added: const <LibraryEntry>[]);
  // Pictures are a cover only when they look it: one picture, or one
  // called cover, with nothing else but the audio. Others (photos of pages
  // picked with them) go in as they would have, never deleted unseen.
  final shown = [
    for (final f in files)
      if (!isAudiobookFile(f) && isPicture(f)) f
  ];
  final others = files.any((f) => !isAudiobookFile(f) && !isPicture(f));
  final asCovers = !others && (shown.length == 1 || shown.any((p) => _coverName.hasMatch(_stem(p.name).trim())));
  final pictures = asCovers ? shown : const <PickedFile>[];
  final rest = [
    for (final f in files)
      if (!isAudiobookFile(f) && !(asCovers && isPicture(f))) f
  ];
  final added = <LibraryEntry>[];
  final total = audio.length * 2;
  try {
    onBook?.call(audio.length == 1 ? audio.single.name : '${audio.length} audio files');
    final picks = await readAudioPicks(audio, onRead: (n) => onProgress?.call(n, total));
    var moved = audio.length;
    for (final group in groupAudiobooks(picks)) {
      final ordered = orderTracks(group);
      onBook?.call(ordered.first.tags.album ?? ordered.first.name);
      final before = moved;
      try {
        added.add(await importAudiobook(store, ordered,
            pictures: pictures, onMoved: (n) => onProgress?.call(before + n, total)));
      } on StorageFull catch (e) {
        // The rest would not fit either.
        failures.add('$e');
        break;
      } on Object catch (e) {
        failures.add('${ordered.first.name}: ${e is FileSystemException ? (e.message) : e}');
      }
      moved = before + ordered.length;
    }
  } finally {
    // What was not taken in (a picture not made the cover, a file that
    // failed) goes, as a picked file's copy does.
    for (final f in [...audio, ...pictures]) {
      if (await File(f.path).exists()) await LibraryStore.dropIncoming(File(f.path));
    }
  }
  return (rest: rest, added: added);
}

/// The audiobook in folder [tree] (Android's address of a folder the
/// reader picked, called [name]): its audio files, two folders deep (a
/// book's "CD 1", "CD 2"), are one book, in their order, with a picture
/// beside them as its cover. [release]: TomeVoice let go of its right to
/// the folder once they are copied (it kept none before). The copying
/// tells how far along it is as importProgress events (bytes); then
/// [onProgress] is told the files' tags read and moved in.
Future<LibraryEntry> importAudiobookFolder(LibraryStore store, String tree, String name,
    {required bool release, void Function(int done, int total)? onProgress}) async {
  final files = await AudiobookFiles.folderFiles(tree, release: release);
  final audio = [
    for (final f in files)
      if (isAudiobookFile(f)) f
  ];
  final pictures = [
    for (final f in files)
      if (!isAudiobookFile(f) && isPicture(f)) f
  ];
  try {
    if (audio.isEmpty) {
      throw const FormatException('There are no MP3, M4B, M4A or OPUS files in that folder.');
    }
    final total = audio.length * 2;
    final picks = await readAudioPicks(audio, onRead: (n) => onProgress?.call(n, total));
    return await importAudiobook(store, orderTracks(picks),
        pictures: pictures, fallbackTitle: name, onMoved: (n) => onProgress?.call(audio.length + n, total));
  } finally {
    for (final f in files) {
      if (await File(f.path).exists()) await LibraryStore.dropIncoming(File(f.path));
    }
  }
}
