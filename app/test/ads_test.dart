// Ads (lib/ads): the policy (caps, Premium, never over a book read aloud,
// consent first) with a fake ads SDK, and that the GitHub build has none.
// Runs in the ordinary test run (the GitHub build) and, in CI's play and
// play-test variants, with TV_STORE=play (and TV_TEST=1) too.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/ads/ads.dart';
import 'package:tomevoice_spike/premium_store.dart';
import 'package:tomevoice_spike/store_build.dart';

class FakeBackend implements AdsBackend {
  FakeBackend({this.sdk = true, this.allow = true});

  bool sdk;
  bool allow;
  int consentAsked = 0;
  int initialized = 0;
  final shown = <AdFormat>[];
  final loaded = <AdFormat>[];
  final _events = StreamController<AdEvent>.broadcast();

  void emit(AdEvent e) => _events.add(e);

  @override
  Future<bool> available() async => sdk;

  @override
  Future<ConsentState> consent({bool debugEea = false}) async {
    consentAsked++;
    return ConsentState(canRequestAds: allow, status: allow ? 'obtained' : 'required', privacyOptionsRequired: true);
  }

  @override
  Future<ConsentState> consentState() async => const ConsentState(status: 'unknown');

  @override
  Future<ConsentState> showPrivacyOptions() async => ConsentState(canRequestAds: allow);

  @override
  Future<void> resetConsent() async {}

  @override
  Future<void> initialize({bool test = false}) async => initialized++;

  @override
  Future<String?> load(AdFormat format, String unit) async {
    loaded.add(format);
    return null;
  }

  @override
  Future<bool> show(AdFormat format) async {
    shown.add(format);
    return true;
  }

  @override
  Future<double?> bannerHeight(double width) async => 50;

  @override
  Future<void> openInspector() async {}

  @override
  Stream<AdEvent> get events => _events.stream;
}

class FakeReading implements ReadingAloud {
  FakeReading({this.playing = false});

  bool playing;
  int pauses = 0;
  int resumes = 0;

  @override
  bool get isReadingAloud => playing;

  @override
  Future<Future<void> Function()?> pause() async {
    if (!playing) return null;
    playing = false;
    pauses++;
    return () async {
      playing = true;
      resumes++;
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  var now = DateTime(2026, 12, 3, 10);
  DateTime clock() => now;

  setUp(() {
    now = DateTime(2026, 12, 3, 10);
    // Not for sale here, in the Play test app's build too: what Premium does
    // is premium_store_test.dart's.
    Premium.instanceForTests = Premium(sold: false);
  });
  tearDown(() => Premium.instanceForTests = null);

  AdContext at({
    bool premium = false,
    bool consent = true,
    bool ready = true,
    bool reading = false,
    bool inReader = false,
    bool firstDays = false,
  }) =>
      AdContext(
        premium: premium,
        canRequestAds: consent,
        sdkReady: ready,
        readingAloud: reading,
        inReader: inReader,
        firstDays: firstDays,
      );

  group('policy', () {
    test('Premium hides every ad', () {
      final p = AdPolicy(clock: clock);
      now = now.add(const Duration(hours: 1));
      for (final f in AdFormat.values) {
        expect(p.check(f, at(premium: true)), AdVerdict.premium, reason: f.name);
      }
    });

    test('nothing before consent allows ads, nor without the SDK', () {
      final p = AdPolicy(clock: clock);
      now = now.add(const Duration(hours: 1));
      for (final f in AdFormat.values) {
        expect(p.check(f, at(consent: false)), AdVerdict.noConsent, reason: f.name);
        expect(p.check(f, at(ready: false)), AdVerdict.notReady, reason: f.name);
      }
    });

    test('nothing in the reader or Now Playing', () {
      final p = AdPolicy(clock: clock);
      now = now.add(const Duration(hours: 1));
      for (final f in AdFormat.values) {
        expect(p.check(f, at(inReader: true)), AdVerdict.inReader, reason: f.name);
      }
    });

    test('in the first days, only an ad the reader asks for', () {
      final p = AdPolicy(clock: clock);
      now = now.add(const Duration(hours: 1));
      for (final f in AdFormat.values) {
        expect(
          p.check(f, at(firstDays: true)),
          f == AdFormat.rewarded ? AdVerdict.allowed : AdVerdict.firstDays,
          reason: f.name,
        );
      }
      expect(AdPolicy.gentleDays, 7);
    });

    test('no interstitial or app open ad while a book is read aloud; inline and rewarded go on', () {
      final p = AdPolicy(clock: clock);
      now = now.add(const Duration(hours: 1));
      expect(p.check(AdFormat.interstitial, at(reading: true)), AdVerdict.readingAloud);
      expect(p.check(AdFormat.rewardedInterstitial, at(reading: true)), AdVerdict.readingAloud);
      expect(p.check(AdFormat.appOpen, at(reading: true)), AdVerdict.readingAloud);
      expect(p.check(AdFormat.banner, at(reading: true)), AdVerdict.allowed);
      expect(p.check(AdFormat.native, at(reading: true)), AdVerdict.allowed);
      expect(p.check(AdFormat.rewarded, at(reading: true)), AdVerdict.allowed);
      expect(AdPolicy.pausesReading(AdFormat.rewarded), isTrue);
      expect(AdPolicy.pausesReading(AdFormat.banner), isFalse);
    });

    test('interstitials: none in the first minutes, then at most one in five minutes', () {
      final p = AdPolicy(clock: clock);
      expect(p.check(AdFormat.interstitial, at()), AdVerdict.capped);
      now = now.add(AdPolicy.firstInterstitialAfter);
      expect(p.check(AdFormat.interstitial, at()), AdVerdict.allowed);
      p.shown(AdFormat.interstitial);
      expect(p.check(AdFormat.interstitial, at()), AdVerdict.capped);
      // A rewarded interstitial shares the count.
      expect(p.check(AdFormat.rewardedInterstitial, at()), AdVerdict.capped);
      now = now.add(const Duration(minutes: 4, seconds: 59));
      expect(p.waitFor(AdFormat.interstitial), const Duration(seconds: 1));
      now = now.add(const Duration(seconds: 1));
      expect(p.check(AdFormat.interstitial, at()), AdVerdict.allowed);
      expect(AdPolicy.interstitialGap, const Duration(minutes: 5));
    });

    test('native cards: after the third result, then one in every ten; among books one in twelve', () {
      expect([for (var i = 0; i < 30; i++) if (AdPolicy.adAfterResult(i)) i], [2, 12, 22]);
      expect(AdPolicy.amongBooksEvery, 12);
    });

    test('a book closed counts for an ad only after a minute in it, once for each opening', () {
      final p = AdPolicy(clock: clock);
      expect(p.bookClosed(), isFalse, reason: 'no book was opened');
      p.bookOpened();
      now = now.add(const Duration(seconds: 59));
      expect(p.bookClosed(), isFalse);
      p.bookOpened();
      now = now.add(AdPolicy.minTimeInBook);
      expect(p.bookClosed(), isTrue);
      expect(p.bookClosed(), isFalse, reason: 'once for each opening');
    });

    test('app open: once in four hours, and only after a real time away', () {
      final p = AdPolicy(clock: clock);
      expect(p.check(AdFormat.appOpen, at(), away: const Duration(seconds: 20)), AdVerdict.capped);
      expect(p.check(AdFormat.appOpen, at(), away: const Duration(minutes: 10)), AdVerdict.allowed);
      p.shown(AdFormat.appOpen);
      now = now.add(const Duration(hours: 3));
      expect(p.check(AdFormat.appOpen, at(), away: const Duration(minutes: 10)), AdVerdict.capped);
      now = now.add(const Duration(hours: 1));
      expect(p.check(AdFormat.appOpen, at(), away: const Duration(minutes: 10)), AdVerdict.allowed);
    });
  });

  group('Ads', () {
    Ads make(FakeBackend b, FakeReading r, {bool premium = false, bool enabled = true, bool firstDays = false}) => Ads(
          backend: b,
          reading: r,
          policy: AdPolicy(clock: clock),
          premium: () => premium,
          firstDays: () => firstDays,
          unitOf: (_) => 'test-unit',
          enabled: enabled,
        );

    test('a build without ads asks nothing of the SDK', () async {
      final b = FakeBackend();
      final ads = make(b, FakeReading(), enabled: false);
      await ads.start();
      expect(b.consentAsked, 0);
      expect(b.initialized, 0);
      expect(ads.whyNot(AdFormat.interstitial), isNotNull);
      await ads.load(AdFormat.interstitial);
      expect(b.loaded, isEmpty);
    });

    test('with Premium no consent form is asked and the SDK never starts', () async {
      final b = FakeBackend();
      final ads = make(b, FakeReading(), premium: true);
      await ads.start();
      expect(b.consentAsked, 0);
      expect(b.initialized, 0);
      await ads.load(AdFormat.interstitial);
      expect(b.loaded, isEmpty);
      expect(ads.slot(AdFormat.interstitial).message, contains('Premium'));
    });

    test('ads load only once consent allows them', () async {
      final b = FakeBackend(allow: false);
      final ads = make(b, FakeReading());
      await ads.start();
      expect(b.consentAsked, 1);
      expect(b.initialized, 0);
      expect(ads.privacyRequired.value, isTrue);
      await ads.load(AdFormat.interstitial);
      expect(b.loaded, isEmpty);
      expect(ads.slot(AdFormat.interstitial).message, contains('Consent'));

      b.allow = true;
      await ads.askConsent();
      expect(b.initialized, 1);
      await ads.load(AdFormat.interstitial);
      // (Started, the next full-screen ad may have been loaded already.)
      expect(b.loaded, isNotEmpty);
      expect(b.loaded.toSet(), {AdFormat.interstitial});
      expect(ads.slot(AdFormat.interstitial).status, AdSlotStatus.ready);
    });

    test('no SDK in the build: nothing asked', () async {
      final b = FakeBackend(sdk: false);
      final ads = make(b, FakeReading());
      await ads.start();
      expect(b.consentAsked, 0);
      expect(ads.whyNot(AdFormat.banner), contains('SDK'));
    });

    test('a full-screen ad pauses reading aloud and resumes it once closed', () async {
      final b = FakeBackend();
      final r = FakeReading(playing: true);
      final ads = make(b, r);
      await ads.start();
      await ads.load(AdFormat.rewarded);
      final showing = ads.show(AdFormat.rewarded);
      await pumpEventQueue();
      expect(b.shown, [AdFormat.rewarded]);
      expect(r.pauses, 1);
      expect(r.playing, isFalse, reason: 'never an ad over the book');
      expect(r.resumes, 0, reason: 'not before the ad is closed');
      b.emit(const AdEvent(AdFormat.rewarded, 'reward', rewardAmount: 1, rewardType: 'day'));
      b.emit(const AdEvent(AdFormat.rewarded, 'dismissed'));
      expect(await showing, isTrue);
      expect(r.resumes, 1);
      expect(r.playing, isTrue);
    });

    test('nothing was playing: nothing is resumed after the ad', () async {
      final b = FakeBackend();
      final r = FakeReading();
      final ads = make(b, r);
      await ads.start();
      await ads.load(AdFormat.rewarded);
      final showing = ads.show(AdFormat.rewarded);
      await pumpEventQueue();
      b.emit(const AdEvent(AdFormat.rewarded, 'dismissed'));
      await showing;
      expect(r.pauses, 0);
      expect(r.resumes, 0);
      expect(r.playing, isFalse);
    });

    test('placements keep to the caps and never interrupt reading aloud; the lab may ignore the caps', () async {
      final b = FakeBackend();
      final r = FakeReading();
      final ads = make(b, r);
      await ads.start();
      await ads.load(AdFormat.interstitial);
      // Too soon after the app opened.
      expect(await ads.show(AdFormat.interstitial), isFalse);
      expect(b.shown, isEmpty);

      now = now.add(AdPolicy.firstInterstitialAfter);
      r.playing = true;
      expect(await ads.show(AdFormat.interstitial), isFalse, reason: 'reading aloud');
      expect(await ads.show(AdFormat.interstitial, inReader: true), isFalse);
      r.playing = false;

      final first = ads.show(AdFormat.interstitial);
      await pumpEventQueue();
      b.emit(const AdEvent(AdFormat.interstitial, 'dismissed'));
      expect(await first, isTrue);

      await ads.load(AdFormat.interstitial);
      expect(await ads.show(AdFormat.interstitial), isFalse, reason: 'capped');
      final lab = ads.show(AdFormat.interstitial, ignoreCaps: true);
      await pumpEventQueue();
      b.emit(const AdEvent(AdFormat.interstitial, 'dismissed'));
      expect(await lab, isTrue);
      expect(b.shown, [AdFormat.interstitial, AdFormat.interstitial]);
    });

    // The test app's lab as a tester gets it: ads in place, no Premium.
    Ads makeForBreaks(FakeBackend b, FakeReading r, {bool premium = false, bool firstDays = false}) {
      final ads = make(b, r, premium: premium, firstDays: firstDays);
      ads.lab = AdsLabPrefs(preview: true, firstWeek: firstDays);
      return ads;
    }

    Future<bool> dismissedAfter(FakeBackend b, Future<bool> showing) async {
      await pumpEventQueue();
      b.emit(const AdEvent(AdFormat.interstitial, 'dismissed'));
      return showing;
    }

    test('one full-screen ad is kept loaded once the SDK starts, and loaded again after it shows', () async {
      final b = FakeBackend();
      final ads = makeForBreaks(b, FakeReading());
      await ads.start();
      await pumpEventQueue();
      expect(b.loaded, [AdFormat.interstitial]);
      expect(ads.slot(AdFormat.interstitial).status, AdSlotStatus.ready);
      now = now.add(AdPolicy.firstInterstitialAfter);
      expect(await dismissedAfter(b, ads.atBreak(AdBreak.imported)), isTrue);
      await pumpEventQueue();
      expect(b.loaded, [AdFormat.interstitial, AdFormat.interstitial]);
    });

    test('a book: a break before it opens (not for Play), none while it is open, one as it is closed after a minute', () async {
      final b = FakeBackend();
      final r = FakeReading();
      final ads = makeForBreaks(b, r);
      await ads.start();
      await pumpEventQueue();
      now = now.add(AdPolicy.firstInterstitialAfter);

      // Opening: shown first.
      expect(await dismissedAfter(b, ads.atBreak(AdBreak.openBook)), isTrue);
      ads.readerOpened();
      await pumpEventQueue();
      // In the reader nothing comes over it, whatever happens.
      now = now.add(AdPolicy.interstitialGap);
      expect(await ads.atBreak(AdBreak.added), isFalse);
      expect(await ads.jobDone(), isFalse);
      // The book over, the Finished card put away: allowed in the reader.
      expect(await dismissedAfter(b, ads.atBreak(AdBreak.finished, evenInReader: true)), isTrue);
      // Closed within the gap: none (the next one loaded meanwhile).
      await pumpEventQueue();
      expect(ads.slot(AdFormat.interstitial).status, AdSlotStatus.ready);
      expect(await ads.readerClosed(), isFalse);

      // Opened by mistake and closed at once, after the gap: none.
      now = now.add(AdPolicy.interstitialGap);
      ads.readerOpened();
      await pumpEventQueue();
      expect(await ads.readerClosed(), isFalse);

      // Read a minute: shown as it is closed.
      ads.readerOpened();
      now = now.add(AdPolicy.minTimeInBook);
      expect(await dismissedAfter(b, ads.readerClosed()), isTrue);

      // Read on in the background after the gap: never stopped for an ad.
      ads.readerOpened();
      now = now.add(AdPolicy.interstitialGap);
      r.playing = true;
      expect(await ads.readerClosed(), isFalse);
      expect(r.pauses, 0);
      expect(b.shown.length, 3);
    });

    test('back from browsing a while is a break; a quick look is not', () async {
      final b = FakeBackend();
      final ads = makeForBreaks(b, FakeReading());
      await ads.start();
      await pumpEventQueue();
      now = now.add(AdPolicy.firstInterstitialAfter);
      ads.browsingStarted();
      now = now.add(const Duration(seconds: 30));
      expect(await ads.browsingEnded(), isFalse);
      ads.browsingStarted();
      now = now.add(AdPolicy.minTimeBrowsing);
      expect(await dismissedAfter(b, ads.browsingEnded()), isTrue);
    });

    test('none in the first minutes after the app opens, nor in the first days, nor with Premium', () async {
      final b = FakeBackend();
      final ads = makeForBreaks(b, FakeReading());
      await ads.start();
      await pumpEventQueue();
      expect(await ads.atBreak(AdBreak.openBook), isFalse, reason: 'the first minutes');
      for (final premium in [false, true]) {
        final b2 = FakeBackend();
        final other = makeForBreaks(b2, FakeReading(), premium: premium, firstDays: !premium);
        await other.start();
        await pumpEventQueue();
        now = now.add(AdPolicy.firstInterstitialAfter);
        expect(await other.atBreak(AdBreak.imported), isFalse);
        expect(b2.loaded, isEmpty, reason: 'not even loaded');
      }
      expect(b.shown, isEmpty);
    });

    test('back in the app after half an hour away is a break; a short time away, or back into a reader, is not', () async {
      final b = FakeBackend();
      final r = FakeReading();
      final ads = makeForBreaks(b, r);
      await ads.start();
      await pumpEventQueue();
      now = now.add(AdPolicy.firstInterstitialAfter);

      ads.appHidden();
      now = now.add(const Duration(minutes: 29));
      expect(await ads.appResumed(), isFalse, reason: 'not long enough away');

      ads.appHidden();
      now = now.add(AdPolicy.appReturnAfter);
      expect(await dismissedAfter(b, ads.appResumed()), isTrue);

      // Back into an open reader: none.
      ads.readerOpened();
      ads.appHidden();
      now = now.add(AdPolicy.appReturnAfter);
      expect(await ads.appResumed(), isFalse);
      // (Its closing may show one: closed at once if so.)
      await dismissedAfter(b, ads.readerClosed());

      // Away long enough for the loaded ad to go stale: loaded again first.
      await pumpEventQueue();
      ads.appHidden();
      now = now.add(const Duration(hours: 2));
      final before = b.loaded.length;
      expect(await dismissedAfter(b, ads.appResumed()), isTrue);
      expect(b.loaded.length, greaterThan(before));

      // While a book reads on in the background: none, and it is not stopped.
      await pumpEventQueue();
      ads.appHidden();
      now = now.add(AdPolicy.appReturnAfter);
      r.playing = true;
      expect(await ads.appResumed(), isFalse);
      expect(r.pauses, 0);
    });

    test("the test app starts with ads in place and Premium pretended away; old kept switches are read as a fresh start", () {
      final fresh = AdsLabPrefs.forTesters();
      expect(fresh.preview, isTrue);
      expect(fresh.pretendNoPremium, isTrue);
      expect(fresh.firstWeek, isFalse);
      final old = AdsLabPrefs.fromJson({'pretendNoPremium': true, 'preview': false});
      expect(old.preview, isTrue);
      final kept = AdsLabPrefs.fromJson(AdsLabPrefs(preview: false).toJson());
      expect(kept.preview, isFalse, reason: 'a switch turned off since stays off');
    });

    test("in the test app, ads show in place only with the lab's switch on", () async {
      final b = FakeBackend();
      final ads = make(b, FakeReading());
      ads.lab = AdsLabPrefs();
      await ads.start();
      // Off: nothing in place in the test app; a Play build without the lab
      // (adsLab false) always shows them.
      expect(ads.placementsOn, !adsLab);
      expect(ads.inPlace(AdFormat.banner), !adsLab);
      ads.lab.preview = true;
      expect(ads.inPlace(AdFormat.banner), isTrue);
      expect(ads.inPlace(AdFormat.native), isTrue);
    });

    test('an ad watched to its end earns the one use; closed early or not there, it does not', () async {
      final b = FakeBackend();
      final r = FakeReading(playing: true);
      final ads = make(b, r);
      expect(await ads.watchForReward(), RewardEnd.unavailable, reason: 'not started');
      await ads.start();

      Future<RewardEnd> watch({required bool toTheEnd}) async {
        final shown = b.shown.length;
        final end = ads.watchForReward();
        while (b.shown.length == shown) {
          await Future<void>.delayed(Duration.zero);
        }
        if (toTheEnd) {
          b.emit(const AdEvent(AdFormat.rewarded, 'reward', rewardAmount: 1, rewardType: 'Reward'));
        }
        b.emit(const AdEvent(AdFormat.rewarded, 'dismissed'));
        return end;
      }

      expect(await watch(toTheEnd: true), RewardEnd.earned);
      expect(r.pauses, 1, reason: 'the book was paused for it');
      expect(r.resumes, 1);
      expect(await watch(toTheEnd: false), RewardEnd.closedEarly, reason: "the last one's reward does not count");
      expect(b.shown, [AdFormat.rewarded, AdFormat.rewarded]);
    });

    test('an ad that failed to show still lets reading resume', () async {
      final b = FakeBackend();
      final r = FakeReading(playing: true);
      final ads = make(b, r);
      await ads.start();
      await ads.load(AdFormat.appOpen);
      final showing = ads.show(AdFormat.appOpen, ignoreCaps: true);
      await pumpEventQueue();
      b.emit(const AdEvent(AdFormat.appOpen, 'failedToShow', message: '3: no fill'));
      await showing;
      expect(r.resumes, 1);
    });
  });

  group('builds', () {
    test('the GitHub build has no ads at all', () {
      if (playBuild) return;
      expect(adsBuild, isFalse);
      expect(adsLab, isFalse);
      for (final f in AdFormat.values) {
        expect(AdUnits.of(f), isEmpty, reason: f.name);
      }
      expect(Ads().enabled, isFalse);
    });

    test("test builds use Google's test ad units; a released Play build none until real ids are set", () {
      for (final id in AdUnits.test.values) {
        expect(id, startsWith('ca-app-pub-3940256099942544/'));
      }
      expect(AdUnits.test.keys.toSet(), AdFormat.values.toSet());
      if (playBuild && testBuild) {
        expect(adsLab, isTrue);
        for (final f in AdFormat.values) {
          expect(AdUnits.of(f), AdUnits.test[f]);
        }
      }
      // The owner's AdMob units: the four formats the app places, all from
      // the one AdMob account; the rest stay empty (no ad of that kind).
      for (final f in [AdFormat.banner, AdFormat.native, AdFormat.interstitial, AdFormat.rewarded]) {
        expect(AdUnits.real[f], startsWith('ca-app-pub-9215848662981918/'), reason: '$f');
      }
      for (final f in [AdFormat.collapsibleBanner, AdFormat.rewardedInterstitial, AdFormat.appOpen]) {
        expect(AdUnits.real[f], isEmpty, reason: '$f is not placed anywhere');
      }
      if (playBuild && !testBuild) {
        expect(adsLab, isFalse);
        for (final f in AdFormat.values) {
          expect(AdUnits.of(f), AdUnits.real[f], reason: 'never a test id in a released build');
          expect(AdUnits.of(f), isNot(startsWith('ca-app-pub-3940256099942544')));
        }
      }
    });
  });
}
