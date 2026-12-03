// Audiobooks the reader already has: files brought in together made into
// books (grouped by album, put in order by their numbers or their names),
// kept in the library like any book, and played on from where they were
// left, the place kept as the book's.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ReadingCursor, SourceKind;
import 'package:tomevoice_spike/audio_tags.dart';
import 'package:tomevoice_spike/audiobook.dart';
import 'package:tomevoice_spike/audiobook_player.dart';
import 'package:tomevoice_spike/book_card.dart' show progressLine;
import 'package:tomevoice_spike/library_store.dart';
import 'package:tomevoice_spike/listening_session.dart' show BackgroundReading;
import 'package:tomevoice_spike/mp3_chapters.dart';
import 'package:tomevoice_spike/mp4_chapters.dart' show AudioTags, ChapterMark;
import 'package:tomevoice_spike/scheduler.dart' show PlayState;
import 'package:tomevoice_spike/speech_service.dart';

import 'mp3_fixtures.dart';

AudioPick _pick(String name,
        {String? album, String? title, int? track, int? disc, List<ChapterMark> marks = const []}) =>
    AudioPick(
      PickedFile(path: '/in/$name', name: name),
      AudioFileTags(album: album, title: title, track: track, disc: disc, chapters: marks),
    );

List<String> _names(List<AudioPick> picks) => [for (final p in picks) p.name];

/// The player, played by the test: what it was asked, and where it is.
class _FakeEngine implements AudiobookEngine {
  final calls = <String>[];
  final events$ = StreamController<Map<String, Object?>>.broadcast();
  String? path;
  int positionMs = 0;
  int length = 600000;
  bool playingNow = false;
  double speed = 1;

  /// Loads wait here, one each, while [hold] is set: the test lets each
  /// finish, as a long file opening slowly would.
  bool hold = false;
  final waiting = <Completer<void>>[];

  @override
  Future<int> load(String path, int positionMs) async {
    calls.add('load ${path.split('/').last} $positionMs');
    if (hold) {
      final c = Completer<void>();
      waiting.add(c);
      await c.future;
    }
    this.path = path;
    this.positionMs = positionMs;
    playingNow = false;
    return length;
  }

  @override
  Future<bool> play() async {
    calls.add('play');
    playingNow = true;
    return true;
  }

  @override
  Future<void> pause() async {
    calls.add('pause');
    playingNow = false;
  }

  @override
  Future<void> seek(int positionMs) async {
    calls.add('seek $positionMs');
    this.positionMs = positionMs;
  }

  @override
  Future<void> setSpeed(double speed) async => this.speed = speed;

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<({int durationMs, bool playing, int positionMs})> position() async =>
      (positionMs: positionMs, durationMs: length, playing: playingNow);

  @override
  Future<void> release() async {
    calls.add('release');
    playingNow = false;
  }

  @override
  Stream<Map<String, Object?>> get events => events$.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('files brought in together', () {
    test('names in a person\'s order: numbers by their value, case aside', () {
      final names = ['Part 10.mp3', 'part 2.mp3', 'Part 1.mp3', 'Intro.mp3', 'CD 2/01.mp3', 'CD 1/02.mp3'];
      names.sort(naturalCompare);
      expect(names, ['CD 1/02.mp3', 'CD 2/01.mp3', 'Intro.mp3', 'Part 1.mp3', 'part 2.mp3', 'Part 10.mp3']);
    });

    test('go in the order their tags number them, disc first; by name when the numbers do not tell', () {
      expect(
        _names(orderTracks([
          _pick('b.mp3', track: 2, disc: 1),
          _pick('a.mp3', track: 1, disc: 2),
          _pick('c.mp3', track: 1, disc: 1),
        ])),
        ['c.mp3', 'b.mp3', 'a.mp3'],
      );
      // One without a number, or two with the same: the names decide.
      expect(_names(orderTracks([_pick('02.mp3', track: 1), _pick('01.mp3')])), ['01.mp3', '02.mp3']);
      expect(_names(orderTracks([_pick('Track 10.mp3', track: 1), _pick('Track 9.mp3', track: 1)])),
          ['Track 9.mp3', 'Track 10.mp3']);
    });

    test('are one audiobook an album; untagged ones together; an M4B with no album by itself', () {
      final groups = groupAudiobooks([
        _pick('dune1.mp3', album: 'Dune'),
        _pick('emma.m4b'),
        _pick('dune2.mp3', album: 'DUNE '),
        _pick('x.mp3'),
        _pick('y.mp3'),
        _pick('other.m4b'),
      ]);
      expect([
        for (final g in groups) _names(g)
      ], [
        ['dune1.mp3', 'dune2.mp3'],
        ['emma.m4b'],
        ['x.mp3', 'y.mp3'],
        ['other.m4b'],
      ]);
      // A folder's files are one book whatever their tags say.
      expect(groupAudiobooks([_pick('a.mp3', album: 'A'), _pick('b.mp3', album: 'B')], oneBook: true), hasLength(1));
    });

    test('are named by their album, else what their names share; a chapter each, by its file\'s name', () {
      final d = describeAudiobook([_pick('Dune - 01 - The Beginning.mp3'), _pick('Dune - 02 - Arrakis.mp3')]);
      expect(d.title, 'Dune');
      expect([
        for (final c in d.chapters) (c.title, c.track, c.startMs)
      ], [
        ('Dune - 01 - The Beginning', 0, 0),
        ('Dune - 02 - Arrakis', 1, 0),
      ]);
      expect(chapterTitleFromName('CD 1/03 - The Storm.mp3'), 'The Storm');
      expect(chapterTitleFromName('Track 07.mp3'), 'Track 07', reason: 'a bare number keeps the name');
      // Titles that tell the files apart name their chapters.
      final titled = describeAudiobook([
        _pick('1.mp3', album: 'Emma', title: 'Volume I'),
        _pick('2.mp3', album: 'Emma', title: 'Volume II'),
      ]);
      expect(titled.title, 'Emma');
      expect([for (final c in titled.chapters) c.title], ['Volume I', 'Volume II']);
    });

    test('one file\'s own chapters are its chapters; a first mark a moment in starts at the start', () {
      final d = describeAudiobook([
        _pick('book.m4b', title: 'Persuasion', marks: const [
          ChapterMark(Duration(milliseconds: 1200), 'Chapter 1'),
          ChapterMark(Duration(minutes: 30), 'Chapter 2'),
        ]),
      ]);
      expect(d.title, 'Persuasion');
      expect([for (final c in d.chapters) (c.title, c.startMs)], [('Chapter 1', 0), ('Chapter 2', 1800000)]);
      // A first mark well in: what comes before it is a chapter too.
      final late = describeAudiobook([
        _pick('book.m4b', marks: const [ChapterMark(Duration(minutes: 1), 'One')]),
      ]);
      expect([for (final c in late.chapters) (c.title, c.startMs)], [('Opening', 0), ('One', 60000)]);
    });
  });

  group('an audiobook', () {
    const book = Audiobook(
      title: 'Two Files',
      authors: ['Someone'],
      tracks: [
        AudioTrack(file: 'tracks/001.mp3', name: 'a.mp3', durationMs: 60000),
        AudioTrack(file: 'tracks/002.mp3', name: 'b.mp3', durationMs: 40000),
      ],
      chapters: [
        AudioChapter(title: 'A', track: 0, startMs: 0),
        AudioChapter(title: 'A2', track: 0, startMs: 30000),
        AudioChapter(title: 'B', track: 1, startMs: 0),
      ],
    );

    test('knows the chapter at a place, where it ends, and how far through it is', () {
      expect(book.chapterAt(0, 10000), 0);
      expect(book.chapterAt(0, 30000), 1);
      expect(book.chapterAt(1, 5), 2);
      expect(book.chapterEndMs(0), 30000);
      expect(book.chapterEndMs(1), 60000, reason: 'the end of its track');
      expect(book.totalMs, 100000);
      expect(book.progressAt(1, 20000), closeTo(0.8, 1e-9));
    });

    test('is kept with its files named by where they are in its folder', () {
      final back = Audiobook.fromJson(Map<String, Object?>.from(jsonDecode(jsonEncode(book.toJson())) as Map));
      expect(back.title, 'Two Files');
      expect([
        for (final t in back.tracks) (t.file, t.name, t.durationMs)
      ], [
        ('tracks/001.mp3', 'a.mp3', 60000),
        ('tracks/002.mp3', 'b.mp3', 40000),
      ]);
      expect([for (final c in back.chapters) c.title], ['A', 'A2', 'B']);
    });

    test('its place is the book\'s: the track, and the milliseconds into it', () {
      final p = audioPlaceOf(book, const ReadingCursor(sectionIndex: 1, blockIndex: 12345));
      expect((p.track, p.ms, p.trackMs), (1, 12345, 40000));
      expect(audioCursor(p).blockIndex, 12345);
      expect(audioPlaceOf(book, const ReadingCursor(sectionIndex: 9)).track, 1,
          reason: 'a track past the end is the last');
    });
  });

  group('in the library', () {
    late Directory tmp;
    late LibraryStore store;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('tv_audiobook');
      store = LibraryStore(tmp);
    });
    tearDown(() async {
      await AudiobookSession.current.value?.stop();
      AudiobookSession.engineFor = ChannelAudiobookEngine.new;
      // The places written, and the stop's own writes done, before the
      // folder goes.
      await store.settlePlaces();
      await _settle();
      tmp.deleteSync(recursive: true);
    });

    /// An MP3 as a picker leaves it, under incoming/.
    PickedFile mp3(String name, {String? title, String? album, Uint8List? cover}) {
      final f = File('${tmp.path}/incoming/${name.hashCode}/$name')..createSync(recursive: true);
      final tag = id3Tag(tags: AudioTags(title: title, artist: 'The Author', album: album, cover: cover));
      f.writeAsBytesSync([...tag, ...fakeFrames, ...utf8.encode(name)]);
      return PickedFile(path: f.path.replaceAll(r'\', '/'), name: name, mime: 'audio/mpeg');
    }

    Future<LibraryEntry> twoFiles() async {
      final failures = <String>[];
      final got = await importAudiobooksAmong(
          store,
          [
            mp3('02 Second.mp3', title: 'Second', album: 'The Book'),
            mp3('01 First.mp3',
                title: 'First', album: 'The Book', cover: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 7, 7])),
            PickedFile(path: '${tmp.path}/incoming/n/notes.txt', name: 'notes.txt'),
          ],
          failures);
      expect(failures, isEmpty);
      expect(_names2(got.rest), ['notes.txt'], reason: 'what is not audio goes in as a book');
      expect(got.added, hasLength(1));
      return got.added.single;
    }

    test('two files of one album are one audiobook: in order, its cover, its files in its folder', () async {
      final e = await twoFiles();
      expect(e.source, SourceKind.audiobook);
      expect(e.isAudiobook, isTrue);
      expect(e.formatLabel, 'AUDIOBOOK');
      expect(e.title, 'The Book');
      expect(e.authors, ['The Author']);
      final dir = store.bookDir(e.id);
      final book = await Audiobook.load(dir);
      expect([
        for (final t in book.tracks) (t.file, t.name)
      ], [
        ('tracks/001.mp3', '01 First.mp3'),
        ('tracks/002.mp3', '02 Second.mp3'),
      ]);
      expect([for (final c in book.chapters) c.title], ['First', 'Second']);
      expect(File('$dir/tracks/001.mp3').readAsStringSync(encoding: latin1), endsWith('01 First.mp3'));
      expect(e.cover, isNotNull);
      expect(File(e.cover!).readAsBytesSync().sublist(0, 3), [0xFF, 0xD8, 0xFF]);
      expect((await store.list()).single.id, e.id);
      // There is no text in it to read.
      expect((await store.loadLayout(e.id)).isEmpty, isTrue);
    });

    test('brought in again, it keeps its place and the name given it', () async {
      final e = await twoFiles();
      await store.saveCursor(e.id, const ReadingCursor(sectionIndex: 1, blockIndex: 5000), 0.6, where: 'Second');
      await store.renameBook(e.id, 'Our Book');
      final again = await twoFiles();
      expect(again.id, e.id, reason: 'the same files are the same book');
      final kept = (await store.list()).single;
      expect(kept.title, 'Our Book');
      expect(kept.cursor.sectionIndex, 1);
      expect(kept.cursor.blockIndex, 5000);
      expect(kept.progress, 0.6);
    });

    test('restored without its files, it says so; the same files added again play on from its place', () async {
      final e = await twoFiles();
      await store.saveCursor(e.id, const ReadingCursor(sectionIndex: 1, blockIndex: 9000), 0.7, where: 'Second');
      // What a backup brings: all but its audio files (backup.dart, keptInBooks).
      Directory('${store.bookDir(e.id)}/tracks').deleteSync(recursive: true);
      final away = (await store.list()).single;
      expect(away.audioAway, isTrue);
      expect(progressLine(away), audioFilesAwayText);
      await expectLater(AudiobookSession.forBook(store, away), throwsA(isA<AudioFilesAway>()));

      final again = await twoFiles();
      expect(again.id, e.id, reason: 'the same files are the same book');
      final back = (await store.list()).single;
      expect(back.audioAway, isFalse);
      expect((back.cursor.sectionIndex, back.cursor.blockIndex), (1, 9000));
      expect(back.progress, 0.7);
      final s = await AudiobookSession.forBook(store, back);
      expect((s.place.value.track, s.place.value.ms), (1, 9000));
    });

    test('photos picked with its files are not taken as its cover, nor deleted', () async {
      PickedFile photo(String name) {
        final f = File('${tmp.path}/incoming/${name.hashCode}/$name')..createSync(recursive: true);
        f.writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0, 1, 2]);
        return PickedFile(path: f.path.replaceAll(r'\', '/'), name: name, mime: 'image/jpeg');
      }

      final failures = <String>[];
      final pages = [photo('page 1.jpg'), photo('page 2.jpg')];
      final got = await importAudiobooksAmong(store, [mp3('01 One.mp3', album: 'Pages'), ...pages], failures);
      expect(failures, isEmpty);
      expect(got.added, hasLength(1));
      expect(_names2(got.rest), ['page 1.jpg', 'page 2.jpg'], reason: 'a book of their pages, as they would be');
      for (final p in pages) {
        expect(File(p.path).existsSync(), isTrue);
      }
    });

    test('the phone out of room says so', () {
      expect(isStorageFull(const FileSystemException('write', '/x', OSError('No space left on device', 28))), isTrue);
      expect(isStorageFull(const FileSystemException('write', '/x', OSError('Permission denied', 13))), isFalse);
      expect('${const StorageFull()}', contains('out of storage space'));
    });

    /// [n] files of one album, a chapter each.
    Future<LibraryEntry> files(int n) async {
      final failures = <String>[];
      final got = await importAudiobooksAmong(
          store, [for (var i = 1; i <= n; i++) mp3('0$i Part $i.mp3', title: 'Part $i', album: 'Parts')], failures);
      expect(failures, isEmpty);
      return got.added.single;
    }

    test('Next pressed twice as a file opens plays the second, its place there, and on from it', () async {
      final engine = _FakeEngine();
      AudiobookSession.engineFor = () => engine;
      final s = await AudiobookSession.forBook(store, await files(4));
      await s.play();
      engine.hold = true;
      final first = s.nextChapter();
      final second = s.nextChapter();
      await _settle();
      while (engine.waiting.isNotEmpty) {
        engine.waiting.removeAt(0).complete();
        await _settle();
      }
      await Future.wait([first, second]);
      expect(engine.path!.split('/').last, '003.mp3', reason: 'the last load is the track the place is on');
      expect(s.place.value.track, 2);
      expect(s.state.value, PlayState.playing);
      expect(engine.calls.last, 'play');

      // Its end: on into the one after it, not one further.
      engine.hold = false;
      engine.events$.add({'type': 'audiobook', 'event': 'ended'});
      await _settle();
      expect(s.place.value.track, 3);
      expect(engine.path!.split('/').last, '004.mp3');
    });

    test('stopped while its file opens, it plays when asked again', () async {
      final engine = _FakeEngine();
      AudiobookSession.engineFor = () => engine;
      final s = await AudiobookSession.forBook(store, await twoFiles());
      engine.hold = true;
      final first = s.play();
      await _settle();
      expect(s.state.value, PlayState.loading);
      await s.stop();
      engine.waiting.removeAt(0).complete();
      await first;
      expect(s.state.value, PlayState.paused);
      expect(s.problem.value, isNull, reason: 'a load let go says nothing');

      engine.hold = false;
      await s.play();
      expect(s.state.value, PlayState.playing);
      expect([for (final c in engine.calls) if (c.startsWith('load')) c], hasLength(2));
    });

    test('plays on from its place, saves it as it goes, and moves on into the next file', () async {
      final engine = _FakeEngine();
      AudiobookSession.engineFor = () => engine;
      final e = await twoFiles();
      await store.saveCursor(e.id, const ReadingCursor(sectionIndex: 0, blockIndex: 42000), 0.1);
      final s = await AudiobookSession.forBook(store, (await store.list()).single);
      expect((s.place.value.track, s.place.value.ms), (0, 42000));
      expect(AudiobookSession.current.value, isNull, reason: 'shown, not yet playing');

      await s.play();
      expect(AudiobookSession.current.value, same(s));
      expect(engine.calls, ['load 001.mp3 42000', 'play']);
      expect(s.state.value, PlayState.playing);
      expect(SpeechService.ownsCard(s), isTrue, reason: 'its card is up, on the reading session');

      // Heard on, then paused: the place is saved.
      engine.positionMs = 50000;
      await s.pause();
      var kept = (await store.list()).single;
      expect((kept.cursor.sectionIndex, kept.cursor.blockIndex), (0, 50000));
      expect(kept.where, 'First');

      // The card's next and previous skip by time; its seek bar is the chapter's.
      await s.skip(const Duration(seconds: -10));
      expect(s.place.value.ms, 40000);

      // The end of the first file: on into the second.
      await s.play();
      engine.events$.add({'type': 'audiobook', 'event': 'ended'});
      await _settle();
      expect(engine.calls.last, 'play');
      expect(engine.calls, contains('load 002.mp3 0'));
      expect(s.place.value.track, 1);
      expect(s.chapterNow.title, 'Second');

      // Stopped: let go, its place kept for next time.
      engine.positionMs = 7000;
      await s.stop();
      expect(AudiobookSession.current.value, isNull);
      expect(engine.calls.last, 'release');
      kept = (await store.list()).single;
      expect((kept.cursor.sectionIndex, kept.cursor.blockIndex), (1, 7000));
      final next = await AudiobookSession.forBook(store, kept);
      expect((next.place.value.track, next.place.value.ms), (1, 7000));
    });

    test('a voice claiming the player stops it; the card\'s pause and the phone\'s audio pause it', () async {
      final engine = _FakeEngine();
      AudiobookSession.engineFor = () => engine;
      final e = await twoFiles();
      final s = await AudiobookSession.forBook(store, e);
      await s.play();
      engine.events$.add({'type': 'action', 'action': 'pause'});
      await _settle();
      expect(s.state.value, PlayState.paused);
      await s.play();
      engine.events$.add({'type': 'focusLossTransient'});
      await _settle();
      expect(s.playing, isFalse);
      engine.events$.add({'type': 'focusGain'});
      await _settle();
      expect(s.playing, isTrue, reason: 'a short loss ends, and it plays on');
      // A book read aloud claims the player.
      BackgroundReading.claim(null);
      await _settle();
      expect(AudiobookSession.current.value, isNull);
      expect(s.state.value, PlayState.paused);
    });
  });
}

List<String> _names2(List<PickedFile> files) => [for (final f in files) f.name];

/// Long enough for what an event set going (files written, a track
/// opened) to be done.
Future<void> _settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
