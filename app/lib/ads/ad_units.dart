import '../store_build.dart';

/// Ads, in the Google Play build only.
///
/// How they are kept out of the GitHub build: the Google Mobile Ads SDK is
/// native code (lib/ads talks to it over the "tomevoice/ads" channel and two
/// platform views, app/android_overlay_ads/.../Ads.kt). tools/prepare_android.py
/// copies that file and adds the SDK to Gradle only for a Play build that
/// has an AdMob app id: the Play test app (Google's test id) or, once the
/// owner fills in [AdUnits] and prepare_android.py's ADMOB_APP_ID, the real
/// Play app. Every other build keeps the stand-in from app/android_overlay,
/// which answers "no ads here": no SDK, no AD_ID permission, no
/// APPLICATION_ID in its manifest (CI checks the GitHub APK for each). This
/// way no pubspec or lockfile differs between the builds: the
/// google_mobile_ads plugin would have needed a second pubspec.lock for Play.
///
/// On the Dart side every way in starts from [adsBuild], a constant false in
/// the GitHub build, so the compiler drops the rest.
const adsBuild = playBuild;

/// The Ads lab (Settings > About > Ads lab): the Play build as the test app
/// only (CI's variant=play-test), with Google's test ads.
const adsLab = playBuild && testBuild;

/// The ad formats, as the lab lists them.
enum AdFormat {
  banner('Banner', 'A strip at the foot of a screen; it stays while the screen is open'),
  collapsibleBanner('Collapsible banner', 'Opens large over the screen once, then folds down to a strip'),
  native('Native ad', 'A card drawn like the app, marked "Ad", among books or results'),
  interstitial('Interstitial', 'Full screen, between two screens; closes after a few seconds'),
  rewarded('Rewarded', 'A video the reader chooses to watch for a reward'),
  rewardedInterstitial('Rewarded interstitial', 'Full screen with a reward, offered between screens; can be skipped'),
  appOpen('App open', 'Full screen as the app comes back from the background');

  const AdFormat(this.title, this.line);

  final String title;

  /// What it is, in one line.
  final String line;

  /// Shown over everything, with sound: reading aloud pauses for it.
  bool get fullScreen => switch (this) {
        AdFormat.interstitial || AdFormat.rewarded || AdFormat.rewardedInterstitial || AdFormat.appOpen => true,
        _ => false,
      };

  /// Drawn in a screen, as a platform view (no sound unless tapped).
  bool get inline => !fullScreen;
}

/// The ad unit ids: Google's test units in the test app, the owner's real
/// ones in a released Play build.
class AdUnits {
  const AdUnits._();

  /// Google's test ids (developers.google.com/admob/android/test-ads): they
  /// always fill, with ads marked "Test Ad", and never pay or count.
  static const test = {
    AdFormat.banner: 'ca-app-pub-3940256099942544/9214589741',
    AdFormat.collapsibleBanner: 'ca-app-pub-3940256099942544/2014213617',
    AdFormat.native: 'ca-app-pub-3940256099942544/2247696110',
    AdFormat.interstitial: 'ca-app-pub-3940256099942544/1033173712',
    AdFormat.rewarded: 'ca-app-pub-3940256099942544/5224354917',
    AdFormat.rewardedInterstitial: 'ca-app-pub-3940256099942544/5354046379',
    AdFormat.appOpen: 'ca-app-pub-3940256099942544/9257395921',
  };

  /// The owner's real ids, from the AdMob app made for TomeVoice on
  /// 16 Dec 2026 (app id in prepare_android.py's ADMOB_APP_ID). A format left
  /// empty shows no ad in a released Play build: only the four the app
  /// places have a unit (banner, native card, full screen, rewarded).
  static const real = <AdFormat, String>{
    AdFormat.banner: 'ca-app-pub-9215848662981918/9177620938',
    AdFormat.collapsibleBanner: '',
    AdFormat.native: 'ca-app-pub-9215848662981918/2612212587',
    AdFormat.interstitial: 'ca-app-pub-9215848662981918/5238375927',
    AdFormat.rewarded: 'ca-app-pub-9215848662981918/3099297740',
    AdFormat.rewardedInterstitial: '',
    AdFormat.appOpen: '',
  };

  /// The id this build asks [format] from; empty: none.
  static String of(AdFormat format) {
    if (!adsBuild) return '';
    return (testBuild ? test[format] : real[format]) ?? '';
  }

  /// Any format has an id in this build.
  static bool get any => AdFormat.values.any((f) => of(f).isNotEmpty);
}
