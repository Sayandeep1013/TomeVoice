import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tomevoice_document/tomevoice_document.dart' show ReadingCursor;

import 'audiobook.dart';
import 'library_store.dart';
import 'listen_sheet.dart' show SleepChoice;
import 'listening_session.dart' show BackgroundReading, nextSpeed, readingSaveEvery, resumeAfterLossWithin;
import 'prefs.dart';
import 'scheduler.dart' show PlayState;
import 'speech_service.dart';
import 'stats.dart';

/// What plays an audiobook's files: Android's own player
/// (AudiobookPlayer.kt), or a stand-in in tests.
abstract class AudiobookEngine {
  /// Open [path], paused [positionMs] into it; its length in ms. Throws
  /// when it cannot be played.
  Future<int> load(String path, int positionMs);

  /// Play on; false when nothing is open to play.
  Future<bool> play();
  Future<void> pause();
  Future<void> seek(int positionMs);

  /// The speed, the pitch kept (it takes effect at the next [play] while
  /// paused).
  Future<void> setSpeed(double speed);

  /// 0 to 1, on top of the phone's (the sleep timer's fade).
  Future<void> setVolume(double volume);
  Future<({int positionMs, int durationMs, bool playing})> position();
  Future<void> release();

  /// The platform's events: this player's ("audiobook": "ended" at a
  /// track's end, "error"), the card's buttons and the phone's audio.
  Stream<Map<String, Object?>> get events;
}

/// The engine on Android's MediaPlayer, over the reading channel.
class ChannelAudiobookEngine implements AudiobookEngine {
  ChannelAudiobookEngine();

  static const _channel = MethodChannel('tomevoice/tts');

  Future<void> _quiet(String method, [Object? args]) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on Object {
      // No platform (tests), or the player already let go.
    }
  }

  @override
  Future<int> load(String path, int positionMs) async {
    final raw =
        await _channel.invokeMapMethod<String, Object?>('audiobookLoad', {'path': path, 'positionMs': positionMs});
    return (raw?['durationMs'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<bool> play() async {
    try {
      return await _channel.invokeMethod<bool>('audiobookPlay') ?? false;
    } on Object {
      return false;
    }
  }

  @override
  Future<void> pause() => _quiet('audiobookPause');

  @override
  Future<void> seek(int positionMs) => _quiet('audiobookSeek', {'positionMs': positionMs});

  @override
  Future<void> setSpeed(double speed) => _quiet('audiobookSpeed', {'speed': speed});

  @override
  Future<void> setVolume(double volume) => _quiet('audiobookVolume', {'volume': volume});

  @override
  Future<({int positionMs, int durationMs, bool playing})> position() async {
    try {
      final raw = await _channel.invokeMapMethod<String, Object?>('audiobookPosition');
      return (
        positionMs: (raw?['positionMs'] as num?)?.toInt() ?? 0,
        durationMs: (raw?['durationMs'] as num?)?.toInt() ?? 0,
        playing: raw?['playing'] == true,
      );
    } on Object {
      return (positionMs: 0, durationMs: 0, playing: false);
    }
  }

  @override
  Future<void> release() => _quiet('audiobookRelease');

  @override
  Stream<Map<String, Object?>> get events => SpeechService.events;
}

/// Where an audiobook is: a track, so far into it, and how long that track
/// is (0 until the player says).
@immutable
class AudioPlace {
  const AudioPlace(this.track, this.ms, {this.trackMs = 0});

  final int track;
  final int ms;
  final int trackMs;

  @override
  bool operator ==(Object other) =>
      other is AudioPlace && other.track == track && other.ms == ms && other.trackMs == trackMs;

  @override
  int get hashCode => Object.hash(track, ms, trackMs);

  @override
  String toString() => 'AudioPlace($track, $ms of $trackMs)';
}

/// An audiobook's place as a reading's is kept (LibraryStore.saveCursor):
/// the track in the section, the milliseconds into it in the block.
ReadingCursor audioCursor(AudioPlace p) => ReadingCursor(sectionIndex: p.track, blockIndex: p.ms);

/// The place [c] keeps of [book].
AudioPlace audioPlaceOf(Audiobook book, ReadingCursor c) {
  final track = c.sectionIndex.clamp(0, book.tracks.length - 1);
  final ms = c.blockIndex < 0 ? 0 : c.blockIndex;
  return AudioPlace(track, ms, trackMs: book.tracks[track].durationMs);
}

/// An audiobook played: one at a time, in the foreground of the app or
/// with the screen off, on the same card (notification, lock screen,
/// headset, Android Auto's) as a book read aloud. Only one thing plays:
/// a voice starting stops it ([BackgroundReading.claim]), and it stops a
/// voice.
///
/// Its place is the book's, saved every half minute while it plays, and
/// at once when it pauses, stops or moves to another chapter. The minutes
/// it plays count as listening in the stats.
class AudiobookSession {
  AudiobookSession._(this.store, this._entry, this.book, AudioPlace place, this.engine) : place = ValueNotifier(place) {
    store.changes.addListener(_onLibrary);
  }

  void _onLibrary() => unawaited(_followLibrary());

  /// The audiobook playing, or paused with its card up; the library's
  /// player and Now Reading show it.
  static final current = ValueNotifier<AudiobookSession?>(null);

  /// What plays; a stand-in in tests.
  @visibleForTesting
  static AudiobookEngine Function() engineFor = ChannelAudiobookEngine.new;

  static const _svc = SpeechService();
  static ListeningPrefs get _prefs => ListeningPrefs.loaded ?? ListeningPrefs.memory;

  final LibraryStore store;
  final Audiobook book;
  final AudiobookEngine engine;
  LibraryEntry _entry;
  LibraryEntry get entry => _entry;
  String get id => _entry.id;

  /// Where it is; ticks about twice a second while it plays.
  final ValueNotifier<AudioPlace> place;

  /// Playing, paused, or loading a track.
  final state = ValueNotifier<PlayState>(PlayState.paused);

  /// Whether it plays (or is about to), for a play button.
  final playingNow = ValueNotifier<bool>(false);

  /// Why it could not play, said on its page; null when it can.
  final problem = ValueNotifier<String?>(null);

  /// Ticks as the sleep timer is set, runs down or stops it.
  final sleepChanges = ValueNotifier<int>(0);

  /// Its pages open: one stopped with none lets go of the library.
  int _pages = 0;
  StreamSubscription<Map<String, Object?>>? _events;
  Timer? _ticker;
  Timer? _statsTimer;
  DateTime _lastTick = DateTime.now();
  DateTime _savedAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _cardAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _savedChapter = -1;

  /// The track open in the player, or -1.
  int _loaded = -1;

  /// The load under way: done (never failing) when it is, whatever came of
  /// it. One at a time; see [_ensureLoaded].
  Future<void>? _loading;
  bool _disposed = false;

  bool _resumeOnFocus = false;
  Timer? _lossTimer;

  SleepChoice _sleep = SleepChoice.off;
  DateTime? _sleepAt;
  int _sleepChapter = -1;
  double _volume = 1;

  /// [e]'s session: the one playing, when it is [e]; else a new one, at
  /// the place kept, that takes the player when it plays.
  static Future<AudiobookSession> forBook(LibraryStore store, LibraryEntry e) async {
    final now = current.value;
    if (now != null && now.id == e.id) return now;
    final dir = store.bookDir(e.id);
    final book = await Audiobook.load(dir);
    // A backup restored here has its audiobook.json, never its files.
    for (final t in book.tracks) {
      if (!await File('$dir/${t.file}').exists()) throw const AudioFilesAway();
    }
    final cursor = await store.cursorFor(e.id);
    return AudiobookSession._(store, e, book, audioPlaceOf(book, cursor), engineFor());
  }

  /// Play [e] from its place without opening it: the library's player, the
  /// resume card, a headset's Play.
  static Future<void> startFrom(LibraryStore store, LibraryEntry e) async {
    final s = await forBook(store, e);
    await s.play();
  }

  /// Stop the audiobook playing, if any (a voice is about to read).
  static Future<void> stopCurrent() async => current.value?.stop();

  bool get isCurrent => identical(current.value, this);
  bool get playing => state.value == PlayState.playing || state.value == PlayState.loading;

  int get chapter => book.chapterAt(place.value.track, place.value.ms);
  AudioChapter get chapterNow => book.chapters[chapter];

  /// Where the current chapter starts and ends in its track (the end 0
  /// when not yet known).
  (int, int) chapterSpan([int? i]) {
    final c = i ?? chapter;
    final p = place.value;
    final ch = book.chapters[c];
    return (ch.startMs, book.chapterEndMs(c, trackMs: ch.track == p.track ? p.trackMs : 0));
  }

  double get speed => _prefs.speedFor(id);

  /// How far through the whole book, 0 to 1.
  double get progress => book.progressAt(place.value.track, place.value.ms, trackMs: place.value.trackMs);

  String get title => _entry.title;

  String get _trackPath => '${store.bookDir(id)}/${book.tracks[place.value.track].file}';

  // ------------------------------------------------------------ playing

  Future<void> play() async {
    if (_disposed) {
      // Stopped with no page, and asked again (the dock): back as it was.
      _disposed = false;
      store.changes.addListener(_onLibrary);
    }
    _forgetFocus();
    await _claim();
    if (!isCurrent) return;
    // Asked again after a chapter's-end sleep or the book's end: on from
    // the start when it was over.
    final p = place.value;
    if (p.track == book.tracks.length - 1 && p.trackMs > 0 && p.ms >= p.trackMs - 500) {
      _setPlace(AudioPlace(0, 0, trackMs: book.tracks.first.durationMs));
      _loaded = -1;
    }
    state.value = PlayState.loading;
    playingNow.value = true;
    _updateCard(force: true);
    final focus = await _svc.requestFocus();
    if (focus == SpeechService.focusFailed) {
      state.value = PlayState.paused;
      playingNow.value = false;
      problem.value = 'Another app has the sound. Try again.';
      _updateCard(force: true);
      return;
    }
    try {
      await _ensureLoaded();
    } on Object catch (e) {
      _failed(e);
      return;
    }
    if (!isCurrent || state.value != PlayState.loading) return;
    problem.value = null;
    await engine.setSpeed(speed);
    await engine.setVolume(_volume);
    if (focus == SpeechService.focusDelayed) {
      // A call is on: it plays when the call ends (focusGain).
      _resumeOnFocus = true;
      state.value = PlayState.paused;
      playingNow.value = false;
      _updateCard(force: true);
      return;
    }
    final ok = await engine.play();
    if (!isCurrent) return;
    if (!ok) {
      _failed('The player could not start');
      return;
    }
    state.value = PlayState.playing;
    _lastTick = DateTime.now();
    _startTicking();
    _armSleep();
    _updateCard(force: true);
  }

  Future<void> pause() async {
    if (!isCurrent) return;
    _resumeOnFocus = false;
    await _pause();
  }

  Future<void> _pause() async {
    _stopTicking();
    await engine.pause();
    await _poll();
    _countTime();
    state.value = PlayState.paused;
    playingNow.value = false;
    _updateCard(force: true);
    await _save();
  }

  Future<void> toggle() => playing ? pause() : play();

  /// The end: the place saved, the player let go, the card gone.
  Future<void> stop() async {
    if (!isCurrent) return;
    _stopTicking();
    _statsTimer?.cancel();
    _sleepTimerOff();
    _lossTimer?.cancel();
    // The card and the phone's sound let go at once, before anything else
    // is asked of the platform: a voice stopping this to read asks for them
    // next, and must not lose them to this stop landing after.
    final ended = _svc.session(active: false, owner: this);
    final paused = engine.pause();
    await _poll();
    _countTime();
    current.value = null;
    state.value = PlayState.paused;
    playingNow.value = false;
    await _events?.cancel();
    _events = null;
    // A load under way is let go with the player (answered as gone): none
    // is waited for again, and the next Play opens its track afresh.
    _loaded = -1;
    _loading = null;
    await paused;
    await engine.release();
    await _save();
    unawaited(store.settlePlaces().catchError((Object _) {}));
    unawaited(StatsStore.instance.flush());
    await ended;
    if (_pages <= 0) _dispose();
  }

  /// Its book was removed: stopped, its place not saved (which would make
  /// its folder again).
  Future<void> stopRemoved() async {
    _removed = true;
    if (isCurrent) await stop();
  }

  bool _removed = false;

  /// A page shows it (until [release]).
  void attach() => _pages++;

  /// Its page closed: a session that is not playing (nor paused with its
  /// card up) lets go of what it holds. One that is stays with the
  /// library's player.
  void release() {
    _pages--;
    if (!isCurrent && _pages <= 0) _dispose();
  }

  void _dispose() {
    _disposed = true;
    store.changes.removeListener(_onLibrary);
  }

  /// Move to [ms] into track [track]: played on there, or, paused, waits
  /// there.
  Future<void> seekTo(int track, int ms) async {
    final t = track.clamp(0, book.tracks.length - 1);
    final to = ms < 0 ? 0 : ms;
    if (_sleep == SleepChoice.chapterEnd && _sleepChapter >= 0) {
      _sleepChapter = book.chapterAt(t, to);
    }
    if (t != place.value.track) {
      _setPlace(AudioPlace(t, to, trackMs: book.tracks[t].durationMs));
      // A track open, or one on its way (another move a moment ago, a Play
      // still loading): the player follows to this one.
      if (_loaded >= 0 || _loading != null) {
        final was = playing;
        if (was) _stopTicking();
        _loaded = -1;
        try {
          await _ensureLoaded();
        } on Object catch (e) {
          _failed(e);
          return;
        }
        // On again only if it still plays: not stopped or paused meanwhile,
        // and not moved on by a later move, which plays it itself.
        if (was && isCurrent && playing && _loaded == place.value.track) {
          await engine.setSpeed(speed);
          final ok = await engine.play();
          if (ok && isCurrent && playing) {
            state.value = PlayState.playing;
            playingNow.value = true;
            _lastTick = DateTime.now();
            _startTicking();
          }
        }
      }
    } else {
      final p = place.value;
      _setPlace(AudioPlace(t, p.trackMs > 0 ? to.clamp(0, p.trackMs) : to, trackMs: p.trackMs));
      if (_loaded == t) await engine.seek(place.value.ms);
    }
    _updateCard(force: true);
    if (!playing) await _save();
  }

  /// Back (negative) or on by [by], into the track before or after when it
  /// runs past this one's start or end.
  Future<void> skip(Duration by) async {
    await _poll();
    final p = place.value;
    var track = p.track;
    var ms = p.ms + by.inMilliseconds;
    while (ms < 0 && track > 0) {
      track--;
      final length = book.tracks[track].durationMs;
      if (length <= 0) {
        ms = 0;
        break;
      }
      ms += length;
    }
    if (ms < 0) ms = 0;
    final length = track == p.track ? p.trackMs : book.tracks[track].durationMs;
    if (length > 0 && ms >= length) {
      if (track + 1 < book.tracks.length) {
        ms -= length;
        track++;
      } else {
        ms = length - 1;
      }
    }
    await seekTo(track, ms);
  }

  /// To chapter [i]'s start.
  Future<void> goToChapter(int i) async {
    final c = book.chapters[i.clamp(0, book.chapters.length - 1)];
    await seekTo(c.track, c.startMs);
  }

  /// Back a chapter: to this one's start when more than three seconds in,
  /// as a music player goes back to the start of a song.
  Future<void> previousChapter() async {
    await _poll();
    final i = chapter;
    final (start, _) = chapterSpan(i);
    final into = place.value.ms - (book.chapters[i].track == place.value.track ? start : 0);
    await goToChapter(into > 3000 || i == 0 ? i : i - 1);
  }

  Future<void> nextChapter() async {
    if (chapter + 1 < book.chapters.length) await goToChapter(chapter + 1);
  }

  /// [s], kept as this book's speed (or everyone's, as the voice's is).
  Future<void> setSpeed(double s) async {
    _prefs.setSpeed(s, book: id);
    _prefs.save();
    if (playing) await engine.setSpeed(s);
    _updateCard(force: true);
  }

  // --------------------------------------------------------------- sleep

  SleepChoice get sleep => _sleep;

  /// When the sleep timer stops it, for its page; null when it is off or
  /// set to the chapter's end.
  DateTime? get sleepAt => _sleepAt;

  void setSleep(SleepChoice choice) {
    _sleepTimerOff();
    _sleep = choice;
    final now = DateTime.now();
    _sleepAt = switch (choice) {
      SleepChoice.min15 => now.add(const Duration(minutes: 15)),
      SleepChoice.min30 => now.add(const Duration(minutes: 30)),
      SleepChoice.min60 => now.add(const Duration(hours: 1)),
      _ => null,
    };
    _sleepChapter = choice == SleepChoice.chapterEnd ? chapter : -1;
    _armSleep();
    sleepChanges.value++;
  }

  Timer? _sleepTimer;

  void _armSleep() {
    _sleepTimer?.cancel();
    final at = _sleepAt;
    if (at == null || !playing) return;
    _sleepTimer = Timer(at.difference(DateTime.now()), () {
      // It fades out over the last ten seconds (see _tick), then stops.
      _sleep = SleepChoice.off;
      _sleepAt = null;
      _resumeOnFocus = false;
      sleepChanges.value++;
      unawaited(_pause().whenComplete(() => _setVolume(1)));
    });
  }

  void _sleepTimerOff() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepAt = null;
    _sleepChapter = -1;
    _sleep = SleepChoice.off;
    if (_volume != 1) unawaited(_setVolume(1));
  }

  Future<void> _setVolume(double v) async {
    _volume = v;
    await engine.setVolume(v);
  }

  // ----------------------------------------------------------- following

  /// The one that plays: whatever else plays stops first.
  Future<void> _claim() async {
    if (isCurrent) return;
    final was = current.value;
    if (was != null) await was.stop();
    BackgroundReading.silence();
    current.value = this;
    _events = engine.events.listen(_onEvent);
    _statsTimer?.cancel();
    _statsTimer = Timer.periodic(const Duration(seconds: 15), (_) => _countTime());
    _savedChapter = chapter;
  }

  /// The player open on the place's track. Loads go one at a time and end
  /// on whatever track the place is on by then: Next pressed twice while
  /// the first track was still opening played that one, its place saying
  /// the second. A load let go (the book stopped) ends it quietly.
  Future<void> _ensureLoaded() async {
    while (isCurrent && _loaded != place.value.track) {
      final inFlight = _loading;
      if (inFlight != null) {
        await inFlight;
        continue;
      }
      final want = place.value.track;
      final gate = Completer<void>();
      final mine = gate.future;
      _loading = mine;
      try {
        final length = await engine.load(_trackPath, place.value.ms);
        if (!identical(_loading, mine)) return;
        _loaded = want;
        final p = place.value;
        if (length > 0 && p.track == want) {
          _setPlace(AudioPlace(want, p.ms > length ? length : p.ms, trackMs: length));
        }
      } on Object {
        // Let go by a stop: nothing to say.
        if (!identical(_loading, mine) || !isCurrent) return;
        rethrow;
      } finally {
        if (identical(_loading, mine)) _loading = null;
        gate.complete();
      }
    }
  }

  void _failed(Object e) {
    // A stopped book's load, let go, says nothing.
    if (!isCurrent) {
      _loaded = -1;
      return;
    }
    _stopTicking();
    state.value = PlayState.paused;
    playingNow.value = false;
    final text = e is PlatformException ? (e.message ?? 'This file could not be played') : '$e';
    problem.value = text;
    _loaded = -1;
    _updateCard(force: true);
  }

  void _setPlace(AudioPlace p) {
    place.value = p;
  }

  void _startTicking() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 500), (_) => unawaited(_tick()));
  }

  void _stopTicking() {
    _ticker?.cancel();
    _ticker = null;
  }

  Future<void> _poll() async {
    if (_loaded < 0 || !isCurrent) return;
    final p = await engine.position();
    if (_loaded != place.value.track) return;
    final trackMs = p.durationMs > 0 ? p.durationMs : place.value.trackMs;
    _setPlace(AudioPlace(place.value.track, p.positionMs, trackMs: trackMs));
  }

  Future<void> _tick() async {
    if (!isCurrent || state.value != PlayState.playing) return;
    await _poll();
    final now = DateTime.now();
    final c = chapter;
    // Set to stop at the chapter's end: it has, at the next one's start.
    if (_sleep == SleepChoice.chapterEnd && _sleepChapter >= 0 && c != _sleepChapter) {
      _sleep = SleepChoice.off;
      _sleepChapter = -1;
      _resumeOnFocus = false;
      sleepChanges.value++;
      await _pause();
      await goToChapter(c);
      return;
    }
    // The last ten seconds before the sleep timer stops it, quieter.
    final at = _sleepAt;
    if (at != null) {
      final left = at.difference(now).inMilliseconds;
      final v = left >= 10000 ? 1.0 : (left / 10000).clamp(0.0, 1.0);
      if ((v - _volume).abs() > 0.02) await _setVolume(v);
    }
    final moved = c != _savedChapter;
    if (moved || now.difference(_savedAt) >= readingSaveEvery) {
      // A chapter heard to its end, not one skipped to.
      if (moved && c == _savedChapter + 1) StatsStore.instance.addChapter();
      _savedChapter = c;
      unawaited(_save());
    }
    _updateCard(force: moved);
  }

  /// The track ended: on into the next, or the book is over.
  Future<void> _ended() async {
    final p = place.value;
    if (p.track + 1 < book.tracks.length) {
      _setPlace(AudioPlace(p.track + 1, 0, trackMs: book.tracks[p.track + 1].durationMs));
      try {
        await _ensureLoaded();
      } on Object catch (e) {
        _failed(e);
        return;
      }
      if (!isCurrent || state.value != PlayState.playing) return;
      await engine.play();
      unawaited(_save());
      _updateCard(force: true);
      return;
    }
    _stopTicking();
    _countTime();
    final end = p.trackMs > 0 ? p.trackMs : p.ms;
    _setPlace(AudioPlace(p.track, end, trackMs: p.trackMs));
    state.value = PlayState.paused;
    playingNow.value = false;
    _updateCard(force: true);
    await _save();
  }

  void _onEvent(Map<String, Object?> e) {
    if (!isCurrent) return;
    switch (e['type']) {
      case 'audiobook':
        switch (e['event']) {
          case 'ended':
            unawaited(_ended());
          case 'error':
            _failed(e['message'] ?? 'The audio stopped');
        }
      case 'action':
        if (!SpeechService.ownsCard(this)) return;
        switch (e['action']) {
          case 'play':
            if (!playing) unawaited(play());
          case 'pause':
            unawaited(pause());
          case 'stop':
            unawaited(stop());
          case 'next':
            unawaited(_cardSkip(1));
          case 'prev':
            unawaited(_cardSkip(-1));
          case 'seek':
            final (start, _) = chapterSpan();
            final ms = ((e['value'] as num?)?.toInt() ?? 0) * speed;
            unawaited(seekTo(chapterNow.track, start + ms.round()));
          case 'speed':
            unawaited(setSpeed(nextSpeed(speed)));
        }
      case 'noisy':
        // Unplugged: not another word out of the speaker.
        _resumeOnFocus = false;
        if (playing) unawaited(_pause());
      case 'focusLoss':
        _resumeOnFocus = false;
        if (playing) unawaited(_pause());
      case 'focusLossTransient':
        if (state.value == PlayState.playing) {
          _resumeOnFocus = true;
          _lossTimer?.cancel();
          _lossTimer = Timer(resumeAfterLossWithin, () => _resumeOnFocus = false);
          unawaited(_pause());
        }
      case 'focusGain':
        _lossTimer?.cancel();
        if (_resumeOnFocus && !playing) {
          _resumeOnFocus = false;
          // A couple of seconds back: the words the loss cut into.
          unawaited(skip(const Duration(seconds: -2)).then((_) => play()));
        }
        _resumeOnFocus = false;
    }
  }

  void _forgetFocus() {
    _resumeOnFocus = false;
    _lossTimer?.cancel();
  }

  /// The card's and a headset's next and previous, by what the reader chose
  /// for them: a chapter, or a skip of time (10 seconds for a sentence's
  /// worth, 30 for "30 seconds").
  Future<void> _cardSkip(int dir) async {
    switch (_prefs.skipBy) {
      case SkipBy.chapter:
        await (dir > 0 ? nextChapter() : previousChapter());
      case SkipBy.sentence:
        await skip(Duration(seconds: 10 * dir));
      case SkipBy.seconds:
        await skip(Duration(seconds: 30 * dir));
    }
  }

  // ------------------------------------------------------------ keeping

  Future<void> _save() {
    if (_removed) return Future<void>.value();
    _savedAt = DateTime.now();
    final p = place.value;
    return store.saveCursor(id, audioCursor(p), progress, where: chapterNow.title).catchError((Object _) {});
  }

  void _countTime() {
    final now = DateTime.now();
    final passed = now.difference(_lastTick);
    _lastTick = now;
    if (passed > const Duration(seconds: 20) || state.value != PlayState.playing) return;
    StatsStore.instance.addTime(id, passed, listening: true);
  }

  void _updateCard({bool force = false}) {
    if (!isCurrent) return;
    final now = DateTime.now();
    if (!force && now.difference(_cardAt) < const Duration(seconds: 5)) return;
    _cardAt = now;
    final secret = store.isSecret(id);
    final (start, end) = chapterSpan();
    final s = speed;
    final p = place.value;
    final into = chapterNow.track == p.track ? (p.ms - start).clamp(0, end > start ? end - start : 1 << 30) : 0;
    unawaited(_svc.session(
      active: true,
      owner: this,
      title: secret ? 'TomeVoice' : title,
      subtitle: secret ? '' : chapterNow.title,
      playing: playing,
      cover: secret ? null : _entry.shownCover,
      // In time at this speed, as a reading's is: the bar runs at real time.
      positionMs: (into / s).round(),
      durationMs: end > start ? ((end - start) / s).round() : 0,
      speed: s,
      book: secret ? null : id,
    ));
  }

  /// The library changed: a new name or cover goes on the card; the book
  /// removed stops.
  Future<void> _followLibrary() async {
    final e = (await store.list(all: true)).where((x) => x.id == id).firstOrNull;
    if (e == null) {
      await stopRemoved();
      return;
    }
    if (e.title != _entry.title || e.shownCover != _entry.shownCover) {
      _entry = e;
      _updateCard(force: true);
    } else {
      _entry = e;
    }
  }
}
