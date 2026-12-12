import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../theme.dart';
import 'ads.dart';

/// A native Android view of the ads SDK (Ads.kt), drawn in place as
/// Google's own Flutter plugin draws its ads (initSurfaceAndroidView): into
/// a texture (texture layer hybrid composition) where it can, hybrid
/// composition only where it must. Hybrid composition everywhere
/// (initExpensiveAndroidView), tried first, made every frame of the whole
/// app wait on Android while an ad was on screen: on the developer's phone
/// 58% of frames ran late scrolling the Ads lab (median 18 ms against 8.3 ms
/// at 120 Hz), against 4% with no ad view; 2% with the texture (3 Dec 2026).
class _AdPlatformView extends StatelessWidget {
  const _AdPlatformView({required this.viewType, required this.params});

  final String viewType;
  final Map<String, Object?> params;

  @override
  Widget build(BuildContext context) => PlatformViewLink(
        viewType: viewType,
        surfaceFactory: (context, controller) => AndroidViewSurface(
          controller: controller as AndroidViewController,
          // None: a drag over an ad scrolls the page; a tap still reaches it.
          gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
          hitTestBehavior: PlatformViewHitTestBehavior.opaque,
        ),
        onCreatePlatformView: (p) {
          final c = PlatformViewsService.initSurfaceAndroidView(
            id: p.id,
            viewType: viewType,
            layoutDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
            creationParams: params,
            creationParamsCodec: const StandardMessageCodec(),
            onFocus: () => p.onFocusChanged(true),
          );
          c.addOnPlatformViewCreatedListener(p.onPlatformViewCreated);
          unawaited(c.create());
          return c;
        },
      );
}

/// An anchored adaptive banner as wide as its place (or the collapsible
/// kind, which opens large once and folds down to the same strip). It
/// loads itself; nothing at all while ads may not show.
class BannerAdSlot extends StatefulWidget {
  const BannerAdSlot({super.key, this.format = AdFormat.banner, this.ads});

  /// [AdFormat.banner] or [AdFormat.collapsibleBanner].
  final AdFormat format;

  /// Ads.instance unless given.
  final Ads? ads;

  @override
  State<BannerAdSlot> createState() => _BannerAdSlotState();
}

class _BannerAdSlotState extends State<BannerAdSlot> {
  Ads get _ads => widget.ads ?? Ads.instance;
  double? _height;
  double? _askedFor;

  Future<void> _size(double width) async {
    if (_askedFor == width) return;
    _askedFor = width;
    final h = await _ads.backend.bannerHeight(width);
    if (mounted) setState(() => _height = h);
  }

  @override
  Widget build(BuildContext context) {
    if (_ads.whyNot(widget.format) != null) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth.isFinite ? box.maxWidth : MediaQuery.sizeOf(context).width;
      unawaited(_size(width));
      final h = _height;
      if (h == null || h <= 0) return const SizedBox.shrink();
      return SizedBox(
        width: width,
        height: h,
        child: _AdPlatformView(
          viewType: 'tomevoice/ad_banner',
          params: {
            'unit': _ads.unitOf(widget.format),
            'format': widget.format.name,
            'width': width.floor(),
            if (widget.format == AdFormat.collapsibleBanner) 'collapsible': 'bottom',
          },
        ),
      );
    });
  }
}

/// How a native ad is laid out.
enum NativeAdStyle {
  /// A card with the ad's picture or video, as among results in Browse.
  card(340),

  /// A row as tall as a book's, for the library's list.
  row(124);

  const NativeAdStyle(this.height);
  final double height;
}

/// A native ad drawn like the app: the theme's card colour, ink and accent,
/// rounded, marked "Ad" (Ads.kt builds it as Google's NativeAdView, which
/// counts its impressions and clicks). Nothing while ads may not show.
class NativeAdCard extends StatelessWidget {
  const NativeAdCard({super.key, this.style = NativeAdStyle.card, this.ads});

  final NativeAdStyle style;
  final Ads? ads;

  @override
  Widget build(BuildContext context) {
    final ads = this.ads ?? Ads.instance;
    if (ads.whyNot(AdFormat.native) != null) return const SizedBox.shrink();
    final scale = MediaQuery.devicePixelRatioOf(context);
    return SizedBox(
      height: style.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(Radii.card),
        child: _AdPlatformView(
          viewType: 'tomevoice/ad_native',
          params: {
            'unit': ads.unitOf(AdFormat.native),
            'style': style.name,
            'card': Color.alphaBlend(Skin.capsuleOn(context), Theme.of(context).colorScheme.surface).toARGB32(),
            'ink': Skin.inkOn(context).toARGB32(),
            'faint': Skin.inkFaintOn(context).toARGB32(),
            'accent': Skin.accentOf(context).toARGB32(),
            'onAccent': Skin.onAccentOf(context).toARGB32(),
            'outline': Skin.outlineOn(context).toARGB32(),
            'radius': Radii.card * scale,
          },
        ),
      ),
    );
  }
}

/// The library with a banner at its foot, where ads may show (the Play
/// build, after the first days, without Premium); just [child] else. In the
/// test app only while the Ads lab's "Show ads in place" is on.
class AdFoot extends StatelessWidget {
  const AdFoot({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!adsBuild) return child;
    return ListenableBuilder(
      listenable: Ads.instance,
      builder: (context, under) {
        final ads = Ads.instance;
        final show = (!adsLab || ads.lab.preview) && ads.verdict(AdFormat.banner) == AdVerdict.allowed;
        // The same tree with or without the banner: the library under it
        // keeps its state as it comes and goes.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [Expanded(child: under!), if (show) const BannerAdSlot()],
        );
      },
      child: child,
    );
  }
}

/// A native card among catalogue results, while the Ads lab's "Show ads in
/// place" is on (test builds of the Play build only); nothing else.
class AdInResults extends StatelessWidget {
  const AdInResults({super.key});

  @override
  Widget build(BuildContext context) {
    if (!adsLab) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: Ads.instance,
      builder: (context, _) {
        final ads = Ads.instance;
        if (!ads.lab.preview || ads.verdict(AdFormat.native) != AdVerdict.allowed) return const SizedBox.shrink();
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: Gap.s),
          child: NativeAdCard(),
        );
      },
    );
  }
}
