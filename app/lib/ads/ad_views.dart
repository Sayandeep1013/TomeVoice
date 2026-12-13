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

/// A screen with a banner at its foot, where ads may show (the Play build,
/// after the first days, without Premium); just [child] else. In the test
/// app only while the Ads lab's "Show ads in place" is on. Used for the
/// library, Browse, Updates, History and the screens the drawer opens (not
/// AI chat, whose box to write in is at its foot, nor About).
///
/// The banner sits above Android's own bar; the screen above it then has no
/// bottom inset of its own to leave. Hidden while the keyboard is up: never
/// a strip riding on the keys.
class AdFoot extends StatefulWidget {
  const AdFoot({super.key, required this.child});

  final Widget child;

  @override
  State<AdFoot> createState() => _AdFootState();
}

class _AdFootState extends State<AdFoot> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    if (adsBuild) WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    if (adsBuild) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // The keyboard came or went. Read from the window itself: a Scaffold takes
  // the keyboard out of its body's MediaQuery.
  @override
  void didChangeMetrics() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!adsBuild) return widget.child;
    final keyboard = View.of(context).viewInsets.bottom > 0;
    return ListenableBuilder(
      listenable: Ads.instance,
      builder: (context, under) {
        final show = !keyboard && Ads.instance.inPlace(AdFormat.banner);
        // The same tree with or without the banner: the screen under it
        // keeps its state as it comes and goes.
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: MediaQuery.removePadding(context: context, removeBottom: show, child: under!)),
            if (show) const SafeArea(top: false, child: BannerAdSlot()),
          ],
        );
      },
      child: widget.child,
    );
  }
}

/// A native card in a list, where ads may show; [hidden] else (and in the
/// GitHub build). [padding] is around it only when it shows.
class AdInList extends StatelessWidget {
  const AdInList({
    super.key,
    this.style = NativeAdStyle.card,
    this.padding = const EdgeInsets.symmetric(vertical: Gap.s),
    this.hidden = const SizedBox.shrink(),
  });

  final NativeAdStyle style;
  final EdgeInsetsGeometry padding;

  /// What stands in its place when no ad shows (a list's own gap).
  final Widget hidden;

  @override
  Widget build(BuildContext context) {
    if (!adsBuild) return hidden;
    return ListenableBuilder(
      listenable: Ads.instance,
      builder: (context, _) {
        if (!Ads.instance.inPlace(AdFormat.native)) return hidden;
        return Padding(padding: padding, child: NativeAdCard(style: style));
      },
    );
  }
}

/// A native card among catalogue or search results: after the third, then
/// one in every ten more ([AdPolicy.adAfterResult]).
class AdInResults extends StatelessWidget {
  const AdInResults({super.key});

  @override
  Widget build(BuildContext context) => const AdInList();
}

/// A grid of [count] covers as slivers, with a native card across it after
/// every [AdPolicy.amongBooksEvery] of them in the Play build (one grid, as
/// before, in the GitHub build). [grid] builds the grid of covers [start] to
/// [end] (end exclusive), [padding] its own padding, the first one's top and
/// the last one's bottom kept; between two grids [gap] is left (the grid's
/// own row spacing), with the card in it when it shows.
List<Widget> adGridSlivers({
  required int count,
  required EdgeInsets padding,
  required double gap,
  required Widget Function(int start, int end) grid,
}) {
  const every = AdPolicy.amongBooksEvery;
  if (!adsBuild || count <= every) {
    return [SliverPadding(padding: padding, sliver: grid(0, count))];
  }
  final out = <Widget>[];
  for (var start = 0; start < count; start += every) {
    final end = start + every < count ? start + every : count;
    final first = start == 0;
    final last = end == count;
    out.add(SliverPadding(
      padding: padding.copyWith(top: first ? padding.top : 0, bottom: last ? padding.bottom : 0),
      sliver: grid(start, end),
    ));
    if (!last) {
      out.add(SliverPadding(
        padding: EdgeInsets.fromLTRB(padding.left, gap, padding.right, 0),
        sliver: SliverToBoxAdapter(child: AdInList(padding: EdgeInsets.only(bottom: gap))),
      ));
    }
  }
  return out;
}

/// Opens a reader with [open] (a book, an audiobook's player, a comic, a web
/// novel) and waits for it to close, with the full-screen breaks around it
/// in the Play build: one before it opens, unless it is opened to [play]
/// (the owner: none on Play) or [adBefore] is false (opened from a widget or
/// a notification), and one after it closes if it was open a while. While
/// it is open no full-screen ad comes over it.
Future<void> aroundReader(
  BuildContext context,
  Future<void> Function() open, {
  bool play = false,
  bool adBefore = true,
}) async {
  if (!adsBuild) return open();
  final ads = Ads.instance;
  if (adBefore && !play) {
    await ads.atBreak(AdBreak.openBook);
    if (!context.mounted) return;
  }
  ads.readerOpened();
  try {
    await open();
  } finally {
    unawaited(ads.readerClosed());
  }
}

/// Opens a source or a catalogue from Browse with [open] and waits for it to
/// close; in the Play build, back from a while there is a full-screen break.
Future<void> aroundBrowsing(Future<void> Function() open) async {
  if (!adsBuild) return open();
  Ads.instance.browsingStarted();
  try {
    await open();
  } finally {
    unawaited(Ads.instance.browsingEnded());
  }
}

/// A natural break at [at] in the Play build (a book added, imported, a long
/// job done): the full-screen ad if one is loaded and allowed now. Nothing
/// in the GitHub build.
Future<void> adBreak(AdBreak at) async {
  if (adsBuild) await Ads.instance.atBreak(at);
}
