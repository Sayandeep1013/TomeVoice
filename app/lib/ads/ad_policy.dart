import 'ad_units.dart';

/// Where the app is when an ad would show, and what it knows then.
class AdContext {
  const AdContext({
    required this.premium,
    required this.canRequestAds,
    required this.sdkReady,
    this.readingAloud = false,
    this.inReader = false,
    this.firstDays = false,
  });

  /// The reader has Premium: no ad, anywhere.
  final bool premium;

  /// Google's consent (UMP) lets ads be asked for.
  final bool canRequestAds;

  /// The ads SDK is in this build and started, and the format has an id.
  final bool sdkReady;

  /// A book or audiobook is being read aloud now.
  final bool readingAloud;

  /// The reader or Now Playing is the screen on top.
  final bool inReader;

  /// The reader's first days with the app (see [AdPolicy.gentleDays]).
  final bool firstDays;
}

/// The natural breaks a full-screen ad may come at (the owner, 13 Dec 2026),
/// all under the same caps; never in the reader, never over reading aloud.
enum AdBreak {
  openBook('A book opening'),
  closeBook('A book closed'),
  finished('A book finished'),
  leftBrowse('Back from browsing'),
  added('A book added from Browse'),
  imported('A book imported'),
  jobDone('A long job finished'),
  appReturn('Back in the app');

  const AdBreak(this.said);

  final String said;
}

/// Why an ad may not show, or that it may.
enum AdVerdict {
  allowed('Allowed now'),
  premium('Premium: no ads'),
  noConsent('Consent does not allow ads yet'),
  notReady('No ads in this build, or no ad id for it'),
  readingAloud('Not while a book is read aloud'),
  inReader('Never in the reader or Now Playing'),
  firstDays('Not in the first days: only an ad the reader asks for'),
  capped('Too soon after the last one');

  const AdVerdict(this.said);

  final String said;
}

/// How often and where ads may show: "moderate, not intrusive". Kept apart
/// from the SDK so it is tested on its own (test/ads_test.dart).
class AdPolicy {
  AdPolicy({DateTime Function()? clock})
      : _clock = clock ?? DateTime.now,
        _started = (clock ?? DateTime.now)();

  final DateTime Function() _clock;

  /// When the app opened (this policy was made).
  final DateTime _started;

  /// An interstitial (or a rewarded interstitial, which shares its count) at
  /// most once in this long (the owner, 13 Dec 2026, after testers asked for
  /// more full-screen ads: five minutes, was ten).
  static const interstitialGap = Duration(minutes: 5);

  /// A full-screen ad as a book is closed only after this long in it: not
  /// for a book opened by mistake and closed at once.
  static const minTimeInBook = Duration(minutes: 1);

  /// The same for coming back from a source or a catalogue.
  static const minTimeBrowsing = Duration(minutes: 1);

  /// Back in the app after at least this long away is a break too.
  static const appReturnAfter = Duration(minutes: 30);

  /// A loaded full-screen ad is loaded again after this long: Google lets
  /// one be shown for an hour.
  static const loadedFor = Duration(minutes: 50);

  /// None in the first minutes after the app opens: the reader came to read.
  static const firstInterstitialAfter = Duration(minutes: 3);

  /// An app open ad at most once in this long.
  static const appOpenGap = Duration(hours: 4);

  /// The app must have been away at least this long for an app open ad: not
  /// for a glance at a message.
  static const appOpenAwayAtLeast = Duration(minutes: 2);

  /// For this many days from the first start only an ad the reader asks for
  /// (a rewarded one) shows: the app is met first (the owner, 12 Dec 2026).
  static const gentleDays = 7;

  /// Native cards in a list of results: after the third, then one in every
  /// ten more.
  static const firstInListAfter = 3;
  static const inListEvery = 10;

  /// A native card among the reader's own books (and among a source's
  /// covers): one after every this many (the owner, 13 Dec 2026).
  static const amongBooksEvery = 12;

  /// Whether a native card follows result [i] (from 0) of a list.
  static bool adAfterResult(int i) =>
      i + 1 >= firstInListAfter && (i + 1 - firstInListAfter) % inListEvery == 0;

  DateTime? _lastInterstitial;
  DateTime? _lastAppOpen;
  DateTime? _bookOpened;

  /// Now, by this policy's clock.
  DateTime get now => _clock();

  /// A book was opened in its reader (or an audiobook in its player).
  void bookOpened() => _bookOpened = _clock();

  /// The book opened last was closed: whether it was open long enough for a
  /// full-screen ad to follow (asked once for each opening).
  bool bookClosed() {
    final opened = _bookOpened;
    _bookOpened = null;
    return opened != null && _clock().difference(opened) >= minTimeInBook;
  }

  /// Whether [format] may show now, in [at].
  AdVerdict check(AdFormat format, AdContext at, {Duration? away}) {
    if (at.premium) return AdVerdict.premium;
    if (!at.canRequestAds) return AdVerdict.noConsent;
    if (!at.sdkReady) return AdVerdict.notReady;
    // Nothing of an ad in the reader or Now Playing: the page is the book's.
    if (at.inReader) return AdVerdict.inReader;
    if (at.firstDays && format != AdFormat.rewarded) return AdVerdict.firstDays;
    switch (format) {
      case AdFormat.banner || AdFormat.collapsibleBanner || AdFormat.native:
        // Silent, in a screen of their own: reading aloud goes on.
        return AdVerdict.allowed;
      case AdFormat.rewarded:
        // The reader asks for it; reading aloud pauses for it (Ads.show).
        return AdVerdict.allowed;
      case AdFormat.interstitial || AdFormat.rewardedInterstitial:
        if (at.readingAloud) return AdVerdict.readingAloud;
        if (waitFor(format) > Duration.zero) return AdVerdict.capped;
        return AdVerdict.allowed;
      case AdFormat.appOpen:
        if (at.readingAloud) return AdVerdict.readingAloud;
        if (away != null && away < appOpenAwayAtLeast) return AdVerdict.capped;
        if (waitFor(format) > Duration.zero) return AdVerdict.capped;
        return AdVerdict.allowed;
    }
  }

  /// How long until [format]'s cap lets it show again (zero: now).
  Duration waitFor(AdFormat format) {
    final now = _clock();
    Duration left(DateTime? last, Duration gap) {
      if (last == null) return Duration.zero;
      final d = last.add(gap).difference(now);
      return d.isNegative ? Duration.zero : d;
    }

    switch (format) {
      case AdFormat.interstitial || AdFormat.rewardedInterstitial:
        final first = _started.add(firstInterstitialAfter).difference(now);
        final cap = left(_lastInterstitial, interstitialGap);
        return first > cap ? first : cap;
      case AdFormat.appOpen:
        return left(_lastAppOpen, appOpenGap);
      default:
        return Duration.zero;
    }
  }

  /// [format] was shown now: its cap starts.
  void shown(AdFormat format) {
    switch (format) {
      case AdFormat.interstitial || AdFormat.rewardedInterstitial:
        _lastInterstitial = _clock();
      case AdFormat.appOpen:
        _lastAppOpen = _clock();
      default:
        break;
    }
  }

  /// Reading aloud pauses for [format] while it shows.
  static bool pausesReading(AdFormat format) => format.fullScreen;
}
