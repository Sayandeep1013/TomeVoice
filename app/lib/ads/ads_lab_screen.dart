import 'dart:async';

import 'package:flutter/material.dart';

import '../premium.dart';
import '../theme.dart';
import '../ui.dart';
import 'ad_views.dart';
import 'ads.dart';

/// The Ads lab (Settings > About > Ads lab): every ad format with Google's
/// test ads, to try on the phone and choose which to ship. Only in the Play
/// build as the test app (CI's variant=play-test); a card for each format
/// with Load and Show, where it stands, and what went wrong in plain words.
class AdsLabScreen extends StatefulWidget {
  const AdsLabScreen({super.key});

  @override
  State<AdsLabScreen> createState() => _AdsLabScreenState();
}

class _AdsLabScreenState extends State<AdsLabScreen> {
  Ads get _ads => Ads.instance;

  /// The banner shown at the lab's foot, if one is, and a count that makes
  /// Load ask for a fresh one.
  AdFormat? _foot;
  int _footLoads = 0;

  /// The native ad shown in the lab, and its loads.
  NativeAdStyle? _native;
  int _nativeLoads = 0;

  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _ads.onReward = _rewarded;
    // The caps count down on the cards.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    if (_ads.onReward == _rewarded) _ads.onReward = null;
    super.dispose();
  }

  void _rewarded(AdEvent e) {
    if (!mounted) return;
    showSnack(
      context,
      'Reward earned: 24 hours of ${PremiumFeature.scenes.title} (pretend: nothing is unlocked)',
      long: true,
    );
  }

  void _say(String? why) {
    if (why != null && mounted) showSnack(context, why);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: DecoratedBox(
          decoration: Skin.groundDecoration(context),
          child: SafeArea(
            child: ListenableBuilder(
              listenable: _ads,
              builder: (context, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ScreenTopBar(title: 'Ads lab', onBack: () => Navigator.of(context).maybePop()),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(Gap.page, 0, Gap.page, Gap.xxl),
                      children: [
                        _intro(context),
                        const SizedBox(height: Gap.l),
                        _status(context),
                        const SizedBox(height: Gap.l),
                        _switches(context),
                        const SizedBox(height: Gap.l),
                        _consent(context),
                        for (final f in AdFormat.values) ...[
                          const SizedBox(height: Gap.l),
                          _card(context, f),
                        ],
                        const SizedBox(height: Gap.l),
                        _log(context),
                      ],
                    ),
                  ),
                  if (_foot case final f?) BannerAdSlot(key: ValueKey(('foot', f, _footLoads)), format: f),
                ],
              ),
            ),
          ),
        ),
      );

  TextStyle _body(BuildContext context) =>
      Skin.ui(size: 14, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.4);

  TextStyle _faint(BuildContext context) =>
      Skin.ui(size: 13, weight: FontWeight.w400, color: Skin.inkFaintOn(context)).copyWith(height: 1.35);

  Widget _panel(BuildContext context, List<Widget> children) => Container(
        padding: const EdgeInsets.all(Gap.l),
        decoration: Skin.panel(
          context,
          BoxDecoration(
            color: Skin.capsuleOn(context),
            borderRadius: BorderRadius.circular(Radii.card),
            border: Border.all(color: Skin.outlineOn(context)),
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );

  Widget _title(BuildContext context, String text) =>
      Text(text, style: Skin.ui(size: 16, weight: FontWeight.w600, color: Skin.inkOn(context)));

  Widget _intro(BuildContext context) => Text(
        "Google's test ads, one card for each kind, to try them and choose. Only this test app has the lab: "
        'the GitHub build has no ads at all, and the Play build shows none until real ad ids are set.',
        style: _body(context),
      );

  Widget _status(BuildContext context) {
    final c = _ads.consent;
    final lines = <(String, String)>[
      ('Ads SDK', !_ads.sdkAvailable ? 'not in this build' : (_ads.initialized ? 'started' : 'in this build, not started')),
      ('Consent', '${c.status}, ads ${c.canRequestAds ? 'allowed' : 'not allowed'}${c.error == null ? '' : ' (${c.error})'}'),
      ('Privacy choices', c.privacyOptionsRequired ? 'required: shown in Settings' : 'not required here'),
      ('Premium', _ads.premium ? 'owned: every ad hidden' : 'not owned (pretend)'),
      ('Reading aloud', _ads.reading.isReadingAloud ? 'yes: full-screen ads pause it' : 'no'),
    ];
    return _panel(context, [
      _title(context, 'Where things stand'),
      const SizedBox(height: Gap.s),
      for (final (k, v) in lines)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: '$k: ', style: Skin.ui(size: 13.5, weight: FontWeight.w600, color: Skin.inkOn(context))),
              TextSpan(text: v, style: _body(context)),
            ]),
          ),
        ),
    ]);
  }

  Widget _switches(BuildContext context) => _panel(context, [
        SwitchRow(
          title: "Pretend I don't have Premium",
          subtitle: 'Premium, once bought, hides every ad',
          value: _ads.lab.pretendNoPremium,
          padding: EdgeInsets.zero,
          onChanged: (v) => unawaited(_ads.setLab((l) => l.pretendNoPremium = v)),
        ),
        const SizedBox(height: Gap.s),
        SwitchRow(
          title: 'Show ads in place',
          subtitle: "Banners at the foot of the library, Browse and the drawer's screens; native cards among "
              'books and results; full-screen ads at breaks (a book opened or closed, back from Browse, books '
              'added, a long job done, back in the app after half an hour), five minutes apart, none in the '
              'first three',
          value: _ads.lab.preview,
          padding: EdgeInsets.zero,
          onChanged: (v) => unawaited(_ads.setLab((l) => l.preview = v)),
        ),
        const SizedBox(height: Gap.s),
        SwitchRow(
          title: 'Pretend it is my first week',
          subtitle: 'Only ads you ask for show in the app then: no banner in the library',
          value: _ads.lab.firstWeek,
          padding: EdgeInsets.zero,
          onChanged: (v) => unawaited(_ads.setLab((l) => l.firstWeek = v)),
        ),
        const SizedBox(height: Gap.s),
        SwitchRow(
          title: "Pretend I'm in the EEA",
          subtitle: 'Consent then asks with its form, as in Europe. Forget consent below, then Ask for consent',
          value: _ads.lab.debugEea,
          padding: EdgeInsets.zero,
          onChanged: (v) => unawaited(_ads.setLab((l) => l.debugEea = v)),
        ),
      ]);

  Widget _consent(BuildContext context) => _panel(context, [
        _title(context, 'Consent'),
        Text("Google's consent message (UMP): asked as the app opens; ads load only once it allows them.",
            style: _faint(context)),
        const SizedBox(height: Gap.m),
        Wrap(
          spacing: Gap.s,
          runSpacing: Gap.s,
          children: [
            FilledButton(onPressed: () => unawaited(_ads.askConsent()), child: const Text('Ask for consent')),
            OutlinedButton(
              onPressed: _ads.consent.privacyOptionsRequired ? () => unawaited(_ads.showPrivacyOptions()) : null,
              child: const Text('Privacy choices'),
            ),
            OutlinedButton(onPressed: () => unawaited(_ads.resetConsent()), child: const Text('Forget consent')),
            OutlinedButton(
              onPressed: _ads.initialized ? () => unawaited(_ads.backend.openInspector()) : null,
              child: const Text('Ad inspector'),
            ),
          ],
        ),
      ]);

  String _state(AdSlot s) => switch (s.status) {
        AdSlotStatus.idle => 'Not loaded',
        AdSlotStatus.loading => 'Loading…',
        AdSlotStatus.ready => 'Loaded',
        AdSlotStatus.showing => 'Showing',
        AdSlotStatus.failed => 'Failed',
      };

  String _rule(AdFormat f) {
    final v = _ads.verdict(f);
    final wait = _ads.policy.waitFor(f);
    final cap = switch (f) {
      AdFormat.interstitial || AdFormat.rewardedInterstitial =>
        'at most once in ${AdPolicy.interstitialGap.inMinutes} min, none in the first '
            '${AdPolicy.firstInterstitialAfter.inMinutes} min, never while reading aloud or in the reader',
      AdFormat.appOpen => 'at most once in ${AdPolicy.appOpenGap.inHours} h, after '
          '${AdPolicy.appOpenAwayAtLeast.inMinutes} min away, never while reading aloud',
      AdFormat.rewarded => 'only when the reader asks; reading aloud pauses for it',
      _ => 'never in the reader or Now Playing',
    };
    final left = wait > Duration.zero
        ? ' (${wait.inMinutes}:${(wait.inSeconds % 60).toString().padLeft(2, '0')} to go)'
        : '';
    return 'In the app: ${v.said}$left. Rule: $cap. The lab ignores the caps.';
  }

  Widget _card(BuildContext context, AdFormat f) {
    final s = _ads.slot(f);
    final failed = s.status == AdSlotStatus.failed;
    final buttons = <Widget>[];
    switch (f) {
      case AdFormat.banner || AdFormat.collapsibleBanner:
        buttons.add(FilledButton(
          onPressed: () {
            final why = _ads.whyNot(f);
            if (why != null) {
              _say(why);
              return;
            }
            _ads.inlineLoading(f);
            setState(() {
              _foot = f;
              _footLoads++;
            });
          },
          child: Text(_foot == f ? 'Load again' : 'Load at the foot'),
        ));
        if (_foot == f) {
          buttons.add(OutlinedButton(onPressed: () => setState(() => _foot = null), child: const Text('Remove')));
        }
      case AdFormat.native:
        for (final style in NativeAdStyle.values) {
          buttons.add(FilledButton.tonal(
            onPressed: () {
              final why = _ads.whyNot(f);
              if (why != null) {
              _say(why);
              return;
            }
              _ads.inlineLoading(f);
              setState(() {
                _native = style;
                _nativeLoads++;
              });
            },
            child: Text(style == NativeAdStyle.card ? 'Load as a card' : 'Load as a row'),
          ));
        }
        if (_native != null) {
          buttons.add(OutlinedButton(onPressed: () => setState(() => _native = null), child: const Text('Remove')));
        }
      default:
        buttons
          ..add(FilledButton.tonal(onPressed: () => unawaited(_ads.load(f)), child: const Text('Load')))
          ..add(FilledButton(
            onPressed: s.status == AdSlotStatus.ready ? () => unawaited(_ads.show(f, ignoreCaps: true)) : null,
            child: const Text('Show'),
          ));
    }
    return _panel(context, [
      Row(
        children: [
          Expanded(child: _title(context, f.title)),
          Text(_state(s).toUpperCase(),
              style: Skin.meta(context, color: failed ? Skin.dangerOn(context) : Skin.accentInkOf(context))),
        ],
      ),
      Text(f.line, style: _body(context)),
      if (failed && s.message != null) ...[
        const SizedBox(height: Gap.xs),
        Text(s.message!, style: Skin.ui(size: 13.5, weight: FontWeight.w500, color: Skin.dangerOn(context))),
      ],
      const SizedBox(height: Gap.xs),
      Text(_rule(f), style: _faint(context)),
      if (f == AdFormat.collapsibleBanner)
        Text('It opens large only on its first load; Load again for another.', style: _faint(context)),
      const SizedBox(height: Gap.m),
      Wrap(spacing: Gap.s, runSpacing: Gap.s, children: buttons),
      if (f == AdFormat.native && _native != null) ...[
        const SizedBox(height: Gap.m),
        NativeAdCard(key: ValueKey(('native', _native, _nativeLoads)), style: _native!),
      ],
    ]);
  }

  Widget _log(BuildContext context) => _panel(context, [
        _title(context, 'What happened'),
        const SizedBox(height: Gap.s),
        if (_ads.log.isEmpty) Text('Nothing yet.', style: _faint(context)),
        for (final line in _ads.log.reversed.take(30)) Text(line, style: _faint(context)),
      ]);
}
