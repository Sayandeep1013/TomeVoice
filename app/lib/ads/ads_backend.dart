import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'ad_units.dart';

/// What Google's consent (the User Messaging Platform) says now.
@immutable
class ConsentState {
  const ConsentState({
    this.canRequestAds = false,
    this.privacyOptionsRequired = false,
    this.status = 'unknown',
    this.error,
  });

  /// Ads may be asked for.
  final bool canRequestAds;

  /// The reader must be able to change their choice: Settings shows
  /// Privacy choices.
  final bool privacyOptionsRequired;

  /// unknown, required, notRequired or obtained.
  final String status;

  /// What went wrong asking, when something did.
  final String? error;

  static ConsentState fromMap(Object? raw) {
    if (raw is! Map) return const ConsentState(error: 'No answer');
    return ConsentState(
      canRequestAds: raw['canRequestAds'] == true,
      privacyOptionsRequired: raw['privacyOptionsRequired'] == true,
      status: raw['status'] as String? ?? 'unknown',
      error: raw['error'] as String?,
    );
  }
}

/// Something an ad did: loaded, failed, showed, was closed, gave a reward.
@immutable
class AdEvent {
  const AdEvent(this.format, this.kind, {this.message, this.viewId, this.rewardAmount, this.rewardType});

  final AdFormat format;

  /// loaded, failedToLoad, showed, failedToShow, dismissed, impression,
  /// clicked, reward.
  final String kind;
  final String? message;

  /// The platform view it came from (a banner, a native ad).
  final int? viewId;
  final int? rewardAmount;
  final String? rewardType;

  static AdEvent? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final format = AdFormat.values.where((f) => f.name == raw['format']).firstOrNull;
    final kind = raw['kind'];
    if (format == null || kind is! String) return null;
    return AdEvent(
      format,
      kind,
      message: raw['message'] as String?,
      viewId: (raw['viewId'] as num?)?.toInt(),
      rewardAmount: (raw['amount'] as num?)?.toInt(),
      rewardType: raw['type'] as String?,
    );
  }

  @override
  String toString() => 'AdEvent(${format.name}, $kind${message == null ? '' : ', $message'})';
}

/// The ads SDK, as the app sees it: the real one over a channel, a fake in
/// tests.
abstract class AdsBackend {
  /// The SDK is in this build (false in the GitHub build's stand-in).
  Future<bool> available();

  /// Ask Google's consent whether a form is needed and show it if so.
  /// [debugEea]: as though the phone were in the EEA (test builds).
  Future<ConsentState> consent({bool debugEea = false});

  /// What consent says now, without asking.
  Future<ConsentState> consentState();

  /// The form to change the choice (Settings > Privacy choices).
  Future<ConsentState> showPrivacyOptions();

  /// Forget the choice (the lab, to see the form again).
  Future<void> resetConsent();

  /// Start the SDK; after consent allows it.
  Future<void> initialize({bool test = false});

  /// Load a full-screen [format] from [unit]: null when it loaded, else why not.
  Future<String?> load(AdFormat format, String unit);

  /// Show the loaded [format]: true when it began to show.
  Future<bool> show(AdFormat format);

  /// The height of an anchored adaptive banner [width] wide, in dp.
  Future<double?> bannerHeight(double width);

  /// Google's Ad inspector (test builds).
  Future<void> openInspector();

  /// What the ads do (full-screen ones and the platform views alike).
  Stream<AdEvent> get events;
}

/// The SDK over "tomevoice/ads" (Ads.kt; the stand-in answers nothing).
class ChannelAdsBackend implements AdsBackend {
  ChannelAdsBackend() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'event') {
        final e = AdEvent.fromMap(call.arguments);
        if (e != null) _events.add(e);
      }
      return null;
    });
  }

  static const _channel = MethodChannel('tomevoice/ads');
  final _events = StreamController<AdEvent>.broadcast();

  Future<T?> _ask<T>(String method, [Object? args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('ads: $method: ${e.message}');
      return null;
    }
  }

  @override
  Future<bool> available() async => await _ask<bool>('available') ?? false;

  @override
  Future<ConsentState> consent({bool debugEea = false}) async =>
      ConsentState.fromMap(await _ask<Object>('consent', {'debugEea': debugEea, 'test': testBuildForAds}));

  @override
  Future<ConsentState> consentState() async => ConsentState.fromMap(await _ask<Object>('consentState'));

  @override
  Future<ConsentState> showPrivacyOptions() async => ConsentState.fromMap(await _ask<Object>('privacyOptions'));

  @override
  Future<void> resetConsent() => _ask<void>('resetConsent');

  @override
  Future<void> initialize({bool test = false}) => _ask<void>('initialize', {'test': test});

  @override
  Future<String?> load(AdFormat format, String unit) async {
    final r = await _ask<Object>('load', {'format': format.name, 'unit': unit});
    if (r is! Map) return 'No answer from the ads SDK';
    return r['ok'] == true ? null : (r['error'] as String? ?? 'Failed');
  }

  @override
  Future<bool> show(AdFormat format) async => await _ask<bool>('show', {'format': format.name}) ?? false;

  @override
  Future<double?> bannerHeight(double width) async =>
      (await _ask<num>('bannerHeight', {'width': width.floor()}))?.toDouble();

  @override
  Future<void> openInspector() => _ask<void>('inspector');

  @override
  Stream<AdEvent> get events => _events.stream;
}

/// Test ads and the test device: the lab's builds only.
const testBuildForAds = adsLab;
