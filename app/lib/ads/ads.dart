import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener, AppLifecycleState, WidgetsBinding;

import '../audiobook_player.dart';
import '../listening_session.dart';
import '../premium_store.dart';
import '../scheduler.dart';
import '../sources/bridge.dart';
import 'ad_policy.dart';
import 'ad_units.dart';
import 'ads_backend.dart';

export 'ad_policy.dart';
export 'ad_units.dart';
export 'ads_backend.dart';

/// Whatever reads aloud, as ads see it: a full-screen ad pauses it first.
abstract class ReadingAloud {
  bool get isReadingAloud;

  /// Pause what reads aloud; the way to resume it, or null when nothing was.
  Future<Future<void> Function()?> pause();
}

/// The book read aloud in the reader or in the background, and an
/// audiobook.
class LiveReadingAloud implements ReadingAloud {
  const LiveReadingAloud();

  @override
  bool get isReadingAloud =>
      PlaybackScheduler.playingNow != null || (AudiobookSession.current.value?.playing ?? false);

  @override
  Future<Future<void> Function()?> pause() async {
    // The background reading first: its own pause keeps its card right.
    final bg = BackgroundReading.current.value;
    if (bg != null && bg.playing) {
      await bg.pause(now: true);
      return () async {
        if (identical(BackgroundReading.current.value, bg)) await bg.resume(rewind: true);
      };
    }
    final s = PlaybackScheduler.playingNow;
    if (s != null) {
      await s.pause(now: true);
      return () async {
        if (s.alive) await s.resume(rewind: true);
      };
    }
    final book = AudiobookSession.current.value;
    if (book != null && book.playing) {
      await book.pause();
      return () async {
        if (book.isCurrent) await book.play();
      };
    }
    return null;
  }
}

/// The Ads lab's switches (test builds only), kept beside the logs.
class AdsLabPrefs {
  AdsLabPrefs({this.pretendNoPremium = false, this.preview = false, this.debugEea = false, this.firstWeek = false});

  /// Ads show in the test app, whose Premium is always on today.
  bool pretendNoPremium;

  /// A banner at the library's foot and a native card in catalogue results.
  bool preview;

  /// Consent asked as though the phone were in the EEA.
  bool debugEea;

  /// As though the reader were in their first week, when ads are few.
  bool firstWeek;

  /// What the test app starts with (the owner, 13 Dec 2026): ads shown in
  /// place and Premium pretended away, so a tester sees ads at once with
  /// nothing to switch on.
  factory AdsLabPrefs.forTesters() => AdsLabPrefs(pretendNoPremium: true, preview: true);

  static const fileName = 'ads-lab.json';

  /// Kept files written before testers' defaults are read as a fresh start.
  static const _defaults = 2;

  Map<String, Object?> toJson() => {
        'defaults': _defaults,
        'pretendNoPremium': pretendNoPremium,
        'preview': preview,
        'debugEea': debugEea,
        'firstWeek': firstWeek,
      };

  static AdsLabPrefs fromJson(Object? j) => j is Map && j['defaults'] == _defaults
      ? AdsLabPrefs(
          pretendNoPremium: j['pretendNoPremium'] == true,
          preview: j['preview'] == true,
          debugEea: j['debugEea'] == true,
          firstWeek: j['firstWeek'] == true,
        )
      : AdsLabPrefs.forTesters();
}

/// Where a full-screen or inline ad is: for the lab's cards.
/// How a rewarded ad the reader asked for went.
enum RewardEnd { earned, closedEarly, unavailable }

enum AdSlotStatus { idle, loading, ready, showing, failed }

@immutable
class AdSlot {
  const AdSlot(this.status, [this.message]);
  final AdSlotStatus status;
  final String? message;

  static const idle = AdSlot(AdSlotStatus.idle);
}

/// Ads in the Play build: consent, the SDK, the formats, the caps, and
/// reading aloud paused around a full-screen ad. Does nothing (and is
/// compiled out) in the GitHub build: every way in checks [adsBuild].
class Ads extends ChangeNotifier {
  Ads({
    AdsBackend? backend,
    AdPolicy? policy,
    ReadingAloud? reading,
    bool Function()? premium,
    bool Function()? firstDays,
    String Function(AdFormat)? unitOf,
    bool? enabled,
  })  : _backendGiven = backend,
        policy = policy ?? AdPolicy(),
        reading = reading ?? const LiveReadingAloud(),
        _premium = premium ?? (() => Premium.instance.bought),
        _firstDays = firstDays ?? (() => Premium.instance.daysIn < AdPolicy.gentleDays),
        _unitOf = unitOf ?? AdUnits.of,
        enabled = enabled ?? adsBuild;

  static Ads? _instance;

  /// The app's one.
  static Ads get instance => _instance ??= Ads();

  @visibleForTesting
  static set instanceForTests(Ads? ads) => _instance = ads;

  final AdsBackend? _backendGiven;
  late final AdsBackend backend = _backendGiven ?? ChannelAdsBackend();
  final AdPolicy policy;
  final ReadingAloud reading;
  final bool Function() _premium;
  final bool Function() _firstDays;
  final String Function(AdFormat) _unitOf;

  /// This build may show ads at all (the Play build).
  final bool enabled;

  /// The lab's switches; defaults outside the lab.
  AdsLabPrefs lab = AdsLabPrefs();
  Directory? _labDir;

  bool _sdk = false;
  bool _initialized = false;
  ConsentState consent = const ConsentState();
  StreamSubscription<AdEvent>? _events;
  final _slots = <AdFormat, AdSlot>{};

  /// What happened lately, newest last: the lab shows it.
  final log = <String>[];

  /// Settings shows Privacy choices while this is true.
  final privacyRequired = ValueNotifier<bool>(false);

  /// Told of each reward earned (the lab says what it would give).
  void Function(AdEvent reward)? onReward;

  /// Waiting for a full-screen ad to be closed: reading aloud resumes then.
  Completer<void>? _closed;

  /// The SDK is in this build.
  bool get sdkAvailable => _sdk;

  /// The SDK has started.
  bool get initialized => _initialized;

  /// Premium as ads see it: the lab may pretend it is not owned.
  bool get premium => adsLabOn && lab.pretendNoPremium ? false : _premium();

  /// The lab's switches count (test builds of the Play build).
  bool get adsLabOn => enabled && adsLab;

  /// The reader's first days with ads in the app: few of them then.
  bool get firstDays => adsLabOn ? lab.firstWeek : _firstDays();

  AdSlot slot(AdFormat f) => _slots[f] ?? AdSlot.idle;

  void _set(AdFormat f, AdSlot s) {
    _slots[f] = s;
    notifyListeners();
  }

  void _note(String line) {
    final t = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    log.add('${two(t.hour)}:${two(t.minute)}:${two(t.second)}  $line');
    if (log.length > 60) log.removeAt(0);
    notifyListeners();
  }

  /// Where [format] stands now, by the policy.
  AdVerdict verdict(AdFormat format, {bool inReader = false, Duration? away}) => policy.check(
        format,
        AdContext(
          premium: premium,
          canRequestAds: consent.canRequestAds,
          sdkReady: _sdk && _initialized && _unitOf(format).isNotEmpty,
          readingAloud: reading.isReadingAloud,
          inReader: inReader,
          firstDays: firstDays,
        ),
        away: away,
      );

  /// Ads may be drawn at all (inline ones, by the policy).
  bool get canShowInline =>
      enabled && !premium && consent.canRequestAds && _sdk && _initialized;

  /// Placements in the app show ads: always in a Play build that has them,
  /// and in the test app only while the lab's "Show ads in place" is on.
  bool get placementsOn => enabled && (!adsLabOn || lab.preview);

  /// Whether a placement of [format] (a banner at a screen's foot, a native
  /// card in a list) shows now.
  bool inPlace(AdFormat format) => placementsOn && verdict(format) == AdVerdict.allowed;

  // ------------------------------------------------- full-screen breaks

  int _readers = 0;
  bool _jobPending = false;
  DateTime? _loadedAt;
  DateTime? _browsingSince;
  DateTime? _hiddenAt;
  AppLifecycleListener? _life;

  /// A reader is open (a book, an audiobook's player, a comic, a web novel):
  /// no full-screen ad comes over it.
  bool get readerOpen => _readers > 0;

  /// Keep one full-screen ad loaded for the next break, unless none could
  /// show (Premium, consent, the first days, ads in place off). A break
  /// never waits for one to load.
  void preload() {
    const f = AdFormat.interstitial;
    if (!placementsOn || whyNot(f) != null || firstDays) return;
    final s = slot(f).status;
    if (!_stale && (s == AdSlotStatus.ready || s == AdSlotStatus.loading || s == AdSlotStatus.showing)) return;
    unawaited(load(f));
  }

  /// The loaded full-screen ad is too old to show (Google keeps one an hour).
  bool get _stale {
    final at = _loadedAt;
    return slot(AdFormat.interstitial).status == AdSlotStatus.ready &&
        at != null &&
        policy.now.difference(at) > AdPolicy.loadedFor;
  }

  /// At [at], a natural break: the full-screen ad, if one is loaded and the
  /// policy allows it now (the caps, nothing read aloud, not the first
  /// days), then the next one loaded. Never in a reader, unless
  /// [evenInReader] (the Finished card: the book is over). Returns whether
  /// it showed; once it is closed.
  Future<bool> atBreak(AdBreak at, {bool evenInReader = false}) async {
    if (!placementsOn) return false;
    if (readerOpen && !evenInReader) return false;
    const f = AdFormat.interstitial;
    if (slot(f).status != AdSlotStatus.ready || _stale) {
      preload();
      return false;
    }
    _note('${at.said}: a break');
    final shown = await show(f);
    if (shown) _jobPending = false;
    preload();
    return shown;
  }

  /// A reader opens: none over it until it closes.
  void readerOpened() {
    _readers++;
    policy.bookOpened();
    preload();
  }

  /// The reader closed: the break after it, if it was open a while.
  Future<bool> readerClosed() async {
    if (_readers > 0) _readers--;
    if (!policy.bookClosed()) return false;
    return atBreak(AdBreak.closeBook);
  }

  /// A source or a catalogue was opened from Browse.
  void browsingStarted() => _browsingSince ??= policy.now;

  /// Back in Browse: the break, if it was a while.
  Future<bool> browsingEnded() async {
    final since = _browsingSince;
    _browsingSince = null;
    if (since == null || policy.now.difference(since) < AdPolicy.minTimeBrowsing) return false;
    return atBreak(AdBreak.leftBrowse);
  }

  /// A long job the reader waited for ended (Save as audio, a voice's
  /// download, OCR of a whole scan): the break now if the app is in front
  /// with no reader open, else as they come back to the app with none open.
  Future<bool> jobDone() async {
    // Nothing to show (no SDK, Premium, no consent): nothing asked of the
    // app's state either (a job's own tests run without it).
    if (!placementsOn || whyNot(AdFormat.interstitial) != null) return false;
    final state = WidgetsBinding.instance.lifecycleState;
    if ((state == null || state == AppLifecycleState.resumed) && !readerOpen) return atBreak(AdBreak.jobDone);
    _jobPending = true;
    return false;
  }

  /// The app went to the background (the lifecycle listener calls it).
  void appHidden() => _hiddenAt ??= policy.now;

  /// The app came back: a long job that ended meanwhile is a break, and so is
  /// coming back after [AdPolicy.appReturnAfter] or more away (owner, 13 Dec
  /// 2026), though never into an open reader nor over reading aloud. The ad
  /// may have gone stale while away: loaded again first, the one short wait.
  Future<bool> appResumed() async {
    final hidden = _hiddenAt;
    _hiddenAt = null;
    if (readerOpen) return false;
    if (_jobPending) {
      _jobPending = false;
      return atBreak(AdBreak.jobDone);
    }
    if (hidden == null || policy.now.difference(hidden) < AdPolicy.appReturnAfter) return false;
    const f = AdFormat.interstitial;
    if (!placementsOn || whyNot(f) != null || firstDays) return false;
    final s = slot(f).status;
    if ((s != AdSlotStatus.ready && s != AdSlotStatus.loading && s != AdSlotStatus.showing) || _stale) {
      await load(f);
      if (readerOpen) return false;
    }
    return atBreak(AdBreak.appReturn);
  }

  /// The app opened: read the lab's switches, then ask for consent and
  /// start the SDK, unless Premium means no ad will ever show.
  Future<void> start() async {
    if (!enabled) return;
    _life ??= AppLifecycleListener(onHide: appHidden, onShow: () => unawaited(appResumed()));
    if (adsLabOn) await _loadLab();
    // Whether it was bought is known first: a reader with Premium is never
    // asked about ads. Bought later, every ad goes at once.
    await Premium.instance.ready;
    Premium.instance.addListener(notifyListeners);
    _events ??= backend.events.listen(_onEvent);
    _sdk = await backend.available();
    notifyListeners();
    if (!_sdk) return;
    // With no ad id in this build there is nothing to ask consent for.
    if (!AdFormat.values.any((f) => _unitOf(f).isNotEmpty)) return;
    if (premium) {
      // Already chosen once: Settings still offers to change it.
      consent = await backend.consentState();
      privacyRequired.value = consent.privacyOptionsRequired;
      notifyListeners();
      return;
    }
    await askConsent();
  }

  /// Ask Google's consent (the form only where the law needs one), then
  /// start the SDK if ads may be asked for.
  Future<void> askConsent() async {
    if (!enabled || !_sdk) return;
    consent = await backend.consent(debugEea: adsLabOn && lab.debugEea);
    privacyRequired.value = consent.privacyOptionsRequired;
    _note('Consent: ${consent.status}, ads ${consent.canRequestAds ? 'allowed' : 'not allowed'}'
        '${consent.error == null ? '' : ' (${consent.error})'}');
    if (consent.canRequestAds) await _initialize();
  }

  Future<void> _initialize() async {
    if (_initialized) return;
    await backend.initialize(test: adsLabOn);
    _initialized = true;
    _note('SDK started');
    preload();
  }

  /// Settings > Privacy choices.
  Future<void> showPrivacyOptions() async {
    if (!enabled || !_sdk) return;
    consent = await backend.showPrivacyOptions();
    privacyRequired.value = consent.privacyOptionsRequired;
    _note('Privacy choices: ads ${consent.canRequestAds ? 'allowed' : 'not allowed'}');
    if (consent.canRequestAds) await _initialize();
  }

  /// The lab: forget the consent choice.
  Future<void> resetConsent() async {
    if (!adsLabOn || !_sdk) return;
    await backend.resetConsent();
    consent = await backend.consentState();
    privacyRequired.value = consent.privacyOptionsRequired;
    _note('Consent forgotten');
  }

  /// Why [format] cannot be loaded now, or null if it can. The lab's Load
  /// and every placement ask this first: the build, Premium and consent.
  String? whyNot(AdFormat format) {
    if (!enabled) return 'No ads in this build';
    if (!_sdk) return 'The ads SDK is not in this build';
    if (premium) return 'Premium hides every ad (the lab can pretend you have no Premium)';
    if (!consent.canRequestAds) return 'Consent does not allow ads yet';
    if (!_initialized) return 'The ads SDK has not started yet';
    if (_unitOf(format).isEmpty) return 'No ad unit id for this format';
    return null;
  }

  /// The ad unit [format] is asked from.
  String unitOf(AdFormat format) => _unitOf(format);

  /// Load a full-screen [format].
  Future<void> load(AdFormat format) async {
    assert(format.fullScreen, 'inline ads load in their own view');
    final why = whyNot(format);
    if (why != null) {
      _set(format, AdSlot(AdSlotStatus.failed, why));
      return;
    }
    _set(format, const AdSlot(AdSlotStatus.loading));
    final error = await backend.load(format, _unitOf(format));
    if (error == null && format == AdFormat.interstitial) _loadedAt = policy.now;
    _set(format, error == null ? const AdSlot(AdSlotStatus.ready) : AdSlot(AdSlotStatus.failed, error));
    _note('${format.title}: ${error == null ? 'loaded' : 'failed to load: $error'}');
  }

  /// Show the loaded full-screen [format]. Reading aloud is paused first and
  /// resumed once the ad is closed, only if it was playing. [ignoreCaps]:
  /// the lab shows it whatever the caps say; a placement never does.
  /// Returns whether it showed.
  Future<bool> show(AdFormat format, {bool ignoreCaps = false, bool inReader = false}) async {
    assert(format.fullScreen, 'inline ads show in their own view');
    if (whyNot(format) case final why?) {
      _set(format, AdSlot(AdSlotStatus.failed, why));
      return false;
    }
    if (!ignoreCaps) {
      final v = verdict(format, inReader: inReader);
      if (v != AdVerdict.allowed) {
        _note('${format.title}: not shown (${v.said})');
        return false;
      }
    }
    if (slot(format).status != AdSlotStatus.ready) {
      _set(format, const AdSlot(AdSlotStatus.failed, 'Load it first'));
      return false;
    }
    // Never an ad's sound over the book: paused first, and resumed after
    // only if it was playing.
    final resume = AdPolicy.pausesReading(format) ? await reading.pause() : null;
    if (resume != null) _note('Reading aloud paused for the ad');
    final closed = _closed = Completer<void>();
    _set(format, const AdSlot(AdSlotStatus.showing));
    final began = await backend.show(format);
    if (!began) {
      _closed = null;
      _set(format, const AdSlot(AdSlotStatus.failed, 'Could not show it'));
      if (resume != null) await resume();
      return false;
    }
    policy.shown(format);
    await closed.future;
    _set(format, AdSlot.idle);
    if (resume != null) {
      await resume();
      _note('Reading aloud resumed');
    }
    return true;
  }

  /// Whether a rewarded ad may be offered now.
  bool get canReward => whyNot(AdFormat.rewarded) == null;

  bool _earned = false;

  /// The reader asked to watch an ad for something: found, shown, and
  /// whether it was watched to the point where it earns it.
  Future<RewardEnd> watchForReward() async {
    const f = AdFormat.rewarded;
    if (!canReward) return RewardEnd.unavailable;
    if (slot(f).status != AdSlotStatus.ready) await load(f);
    if (slot(f).status != AdSlotStatus.ready) return RewardEnd.unavailable;
    _earned = false;
    if (!await show(f)) return RewardEnd.unavailable;
    return _earned ? RewardEnd.earned : RewardEnd.closedEarly;
  }

  void _onEvent(AdEvent e) {
    final where = e.viewId == null ? e.format.title : '${e.format.title} (view ${e.viewId})';
    switch (e.kind) {
      case 'dismissed' || 'failedToShow':
        if (e.kind == 'failedToShow') _note('$where: failed to show: ${e.message}');
        final c = _closed;
        _closed = null;
        if (c != null && !c.isCompleted) c.complete();
      case 'reward':
        _earned = true;
        _note('$where: reward ${e.rewardAmount} ${e.rewardType}');
        onReward?.call(e);
      case 'loaded' when e.format.inline:
        _set(e.format, const AdSlot(AdSlotStatus.ready));
      case 'failedToLoad' when e.format.inline:
        _set(e.format, AdSlot(AdSlotStatus.failed, e.message));
      default:
        break;
    }
    if (e.kind != 'reward' && e.kind != 'failedToShow') _note('$where: ${e.kind}${e.message == null ? '' : ' (${e.message})'}');
  }

  /// An inline view of [format] began loading (the lab's cards follow it).
  void inlineLoading(AdFormat format) {
    _slots[format] = const AdSlot(AdSlotStatus.loading);
    scheduleMicrotask(notifyListeners);
  }

  // ------------------------------------------------------------ the lab

  Future<void> _loadLab() async {
    try {
      final dir = await SourcesBridge.sourcesRoot();
      if (dir == null) return;
      _labDir = Directory(dir);
      final f = File('$dir/${AdsLabPrefs.fileName}');
      lab = await f.exists() ? AdsLabPrefs.fromJson(jsonDecode(await f.readAsString())) : AdsLabPrefs.forTesters();
      notifyListeners();
    } on Object {
      // Not on a phone (the tests): the switches as they were given.
    }
  }

  /// Change the lab's switches and keep them.
  Future<void> setLab(void Function(AdsLabPrefs) change) async {
    if (!adsLabOn) return;
    final wasPremium = premium;
    change(lab);
    notifyListeners();
    final dir = _labDir;
    if (dir != null) {
      try {
        await File('${dir.path}/${AdsLabPrefs.fileName}').writeAsString(jsonEncode(lab.toJson()));
      } on Object {
        // Kept for this run only.
      }
    }
    // No longer hidden by Premium: consent and the SDK, as at a start.
    if (wasPremium && !premium && _sdk) await askConsent();
    preload();
  }

  @override
  void dispose() {
    _life?.dispose();
    Premium.instance.removeListener(notifyListeners);
    unawaited(_events?.cancel());
    privacyRequired.dispose();
    super.dispose();
  }
}
