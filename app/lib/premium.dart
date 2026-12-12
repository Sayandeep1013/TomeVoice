import 'dart:async';

import 'package:flutter/material.dart';

import 'ads/ads.dart';
import 'page_tone.dart';
import 'premium_store.dart';
import 'theme.dart';
import 'ui.dart';

export 'premium_store.dart';

/// TomeVoice Premium: what it holds is marked with a small lock wherever it
/// is offered, open while it is owned. In the GitHub build every lock is
/// open and nothing is sold; in the Play build too, until [premiumFrom] is
/// set. From then on a closed lock asks first ([premiumGate]).
///
/// The rule behind the list (private/play/monetisation-plan): nothing a
/// reader needs to read or listen goes behind it. Premium is for comfort,
/// craft and looks.

/// Whether what Premium holds is open to this reader: always in the GitHub
/// build; in the Play build once bought, or kept from before it was sold
/// (premium_store.dart).
bool get premiumOwned => Premium.instance.owned;

/// What Premium holds, in the order the Premium screen lists it; billing
/// will read the same list.
enum PremiumFeature {
  designerThemes('Designer themes', 'Eight more colour themes, from Library to Maple'),
  scenes('Scenes', 'A place drawn behind every screen, liquid glass among them'),
  ownColours('Colours of your own', 'Pick the page, the accent and the text yourself'),
  glassButtons('Liquid glass buttons', 'Glass controls in any theme'),
  themedIcon('An icon in your theme', "The app's icon takes the theme's colours"),
  pageTones('More page tones', 'Vellum and Lamplight, beside the five'),
  ownFont('A font of your own', 'Any .ttf or .otf on your phone, on the page'),
  characterVoices('A voice for each character', 'Who speaks is read in a voice you give them'),
  wholeBookAudio('Whole books as audio', 'Saved in one go; one chapter at a time stays free'),
  ocrEveryPage('Scans read to the last page', 'The first 30 pages of each stay free'),
  autoBackups('Automatic backups', 'Daily or weekly, to a folder you pick'),
  sync('Sync', 'Places and quotes on your own server, or with KOReader'),
  fullStats('Every stat', 'All you have read, and each book on its own');

  const PremiumFeature(this.title, this.detail);

  /// Its name on the Premium screen.
  final String title;

  /// One line on what it is.
  final String detail;
}

/// The colour themes Premium holds, by id: the designer colours, every
/// scene, and the reader's own. Paper, Forest, Lavender, Ocean, Black and
/// the wallpaper's stay free.
bool premiumTheme(String id) =>
    id == 'own' || Palette.designer.any((p) => p.id == id) || Palette.scenes.any((p) => p.id == id);

/// Which of Premium's features the theme [id] is.
PremiumFeature premiumThemeFeature(String id) => id == 'own'
    ? PremiumFeature.ownColours
    : Palette.scenes.any((p) => p.id == id)
        ? PremiumFeature.scenes
        : PremiumFeature.designerThemes;

/// The theme [id] as it may be shown: the starting one in place of a theme
/// Premium holds and this reader does not have (one that came in a backup).
/// What was chosen stays kept, and shows again with Premium.
String? openTheme(String? id) =>
    id != null && !premiumOwned && premiumTheme(Palette.idNow(id) ?? id) ? Palette.start.id : id;

/// The page tone [id] as it may be shown, as [openTheme].
PageTone openTone(String? id) {
  final tone = PageTone.byId(id);
  return premiumTone(tone) && !premiumOwned ? PageTone.byId('app') : tone;
}

/// The pages of a scan OCR reads free; Premium would read past them.
const ocrFreePages = 30;

/// The page tones Premium holds: the designer ones after the five.
bool premiumTone(PageTone tone) => tone == PageTone.vellum || tone == PageTone.lamplight;

/// Where this reader stands with Premium, in a line.
String get premiumSaid {
  final p = Premium.instance;
  if (!p.sold) return 'You have Premium (preview: nothing is locked yet)';
  if (p.bought) return 'You have Premium. Thank you.';
  if (p.early) {
    return 'Every feature stays open on this phone: you were here before Premium.'
        '${adsBuild ? ' Buying it removes the ads.' : ''}';
  }
  if (p.pending) return 'Your payment is on its way';
  return 'Bought once, yours for good${adsBuild ? ', with no ads' : ''}';
}

/// What a screen reader says of a mark.
String get _said => premiumOwned ? 'Premium, unlocked' : 'Premium';

/// The lock a mark is drawn with: open while Premium is owned.
IconData get premiumIcon => premiumOwned ? Icons.lock_open_rounded : Icons.lock_rounded;

/// A small lock beside a label, a row or a section's title that Premium
/// holds: open while it is owned. In the accent as type, quiet; [color]
/// where it sits on a fill of its own (a chosen segment).
class PremiumMark extends StatelessWidget {
  const PremiumMark({super.key, this.size = 15, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Premium.instance,
        builder: (context, _) => Semantics(
          label: _said,
          child: ExcludeSemantics(
            child: Icon(
              premiumIcon,
              size: size,
              color: color ?? Skin.accentInkOf(context).withValues(alpha: 0.85),
            ),
          ),
        ),
      );
}

/// [child] (a label) with a [PremiumMark] after it, when [premium]; the
/// label gives way first, so a long one is cut before the mark is.
class WithPremiumMark extends StatelessWidget {
  const WithPremiumMark({super.key, required this.child, this.premium = true, this.size = 15, this.gap = 6});

  final Widget child;
  final bool premium;
  final double size;
  final double gap;

  @override
  Widget build(BuildContext context) {
    if (!premium) return child;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: child),
        SizedBox(width: gap),
        PremiumMark(size: size),
      ],
    );
  }
}

/// A lock on a little disc, for the corner of a swatch or a preview (a
/// theme, a scene, a page tone), drawn on the card colour so it reads on
/// any ground under it.
class PremiumBadge extends StatelessWidget {
  const PremiumBadge({super.key, this.size = 18});

  final double size;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Premium.instance,
        builder: (context, _) => Semantics(
          label: _said,
          child: ExcludeSemantics(
            child: Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Skin.capsuleOn(context).withValues(alpha: 0.94),
                shape: BoxShape.circle,
                border: Border.all(color: Skin.outlineOn(context)),
              ),
              child: Icon(premiumIcon, size: size * 0.62, color: Skin.accentInkOf(context)),
            ),
          ),
        ),
      );
}

/// [child] (a swatch, a preview) with a [PremiumBadge] in its top right
/// corner, [inset] in, when [premium].
class PremiumCorner extends StatelessWidget {
  const PremiumCorner({super.key, required this.child, this.premium = true, this.inset = 5, this.size = 18});

  final Widget child;
  final bool premium;
  final double inset;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (!premium) return child;
    return Stack(
      children: [
        child,
        Positioned(top: inset, right: inset, child: IgnorePointer(child: PremiumBadge(size: size))),
      ],
    );
  }
}

/// Whether the reader may use [feature] now. Yes at once when it is open to
/// them; else a sheet says what it is and offers Premium, and, where [once]
/// names what a single use is ("Save this book"), a short ad for that one
/// use. True when they may go on.
Future<bool> premiumGate(BuildContext context, PremiumFeature feature, {String? once}) async {
  if (premiumOwned) return true;
  return await showModalBottomSheet<bool>(
        context: context,
        sheetAnimationStyle: sheetMotion(context),
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _PremiumSheet(feature: feature, once: once),
      ) ==
      true;
}

class _PremiumSheet extends StatefulWidget {
  const _PremiumSheet({required this.feature, this.once});

  final PremiumFeature feature;
  final String? once;

  @override
  State<_PremiumSheet> createState() => _PremiumSheetState();
}

class _PremiumSheetState extends State<_PremiumSheet> {
  bool _loadingAd = false;
  String? _problem;
  bool _left = false;

  @override
  void initState() {
    super.initState();
    Premium.instance.addListener(_owned);
  }

  @override
  void dispose() {
    Premium.instance.removeListener(_owned);
    super.dispose();
  }

  /// Open to the reader now, however it came to be (bought here, a payment
  /// that went through, bought on the Premium screen): they go on with what
  /// they were doing. Not while a screen is over this one: it would be that
  /// one that closed ([_everything] asks again once it has gone).
  void _owned() {
    if (mounted && premiumOwned && (ModalRoute.of(context)?.isCurrent ?? false)) _leave(true);
  }

  void _leave(bool may) {
    if (_left) return;
    _left = true;
    Navigator.pop(context, may);
  }

  Future<void> _everything() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PremiumScreen()));
    if (mounted && premiumOwned) _leave(true);
  }

  Future<void> _watch() async {
    setState(() {
      _loadingAd = true;
      _problem = null;
    });
    final end = await Ads.instance.watchForReward();
    if (!mounted) return;
    if (end == RewardEnd.earned) {
      _leave(true);
      return;
    }
    setState(() {
      _loadingAd = false;
      _problem = end == RewardEnd.closedEarly
          ? 'The ad was closed before its end, so nothing was unlocked.'
          : 'No ad could be shown now. Try again in a little while.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final once = widget.once;
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(widget.feature.title, subtitle: 'In TomeVoice Premium', premium: true),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.l),
              child: Text(
                '${widget.feature.detail}. Premium is bought once and is yours for good: '
                'all ${PremiumFeature.values.length} extras${adsBuild ? ', and no ads' : ''}.',
                style: Skin.ui(size: 15, weight: FontWeight.w400, color: Skin.inkSoftOn(context)).copyWith(height: 1.45),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
              child: const PremiumBuy(),
            ),
            // Only where one use makes sense, and an ad can be had.
            if (once != null && Ads.instance.canReward)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.s, Gap.xl, 0),
                child: OutlinedButton.icon(
                  onPressed: _loadingAd ? null : () => unawaited(_watch()),
                  icon: const Icon(Icons.smart_display_outlined, size: 20),
                  label: Text(_loadingAd ? 'Finding an ad…' : '$once: watch a short ad'),
                ),
              ),
            if (_problem case final p?)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.s, Gap.xl, 0),
                child: Text(p, style: Skin.ui(size: 13.5, weight: FontWeight.w500, color: Skin.dangerOn(context))),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.s, Gap.xl, Gap.m),
              // One under the other where they do not fit side by side.
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.center,
                children: [
                  TextButton(onPressed: () => _leave(false), child: const Text('Not now')),
                  TextButton(
                    onPressed: () => unawaited(_everything()),
                    child: const Text('See everything in it'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Buying Premium: the button with Play's own price on it, what became of
/// the last try, and Restore. Nothing where it is not sold or is bought.
class PremiumBuy extends StatefulWidget {
  const PremiumBuy({super.key});

  @override
  State<PremiumBuy> createState() => _PremiumBuyState();
}

class _PremiumBuyState extends State<PremiumBuy> {
  Premium get _premium => Premium.instance;
  bool _busy = false;
  String? _said;

  @override
  void initState() {
    super.initState();
    unawaited(_premium.loadPrice());
  }

  Future<void> _do(Future<String?> Function() what) async {
    setState(() {
      _busy = true;
      _said = null;
    });
    final said = await what();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _said = said;
    });
  }

  Future<String?> _buy() async => switch (await _premium.buy()) {
        PurchaseEnd.owned || PurchaseEnd.cancelled => null,
        // Said below, for as long as it is so.
        PurchaseEnd.pending => null,
        PurchaseEnd.failed => 'Google Play could not be reached, or could not take the payment. '
            'Nothing was bought. Try again in a little while.',
      };

  Future<String?> _restore() async {
    if (!await _premium.refresh()) return 'Google Play could not be reached. Check the connection and try again.';
    if (_premium.bought || _premium.pending) return null;
    return 'Google Play has no Premium for the account it is signed in to here. '
        'If you bought it with another Google account, choose that one in the Play Store and try again.';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _premium,
        builder: (context, _) {
          if (!_premium.sold || _premium.bought) return const SizedBox.shrink();
          final price = _premium.price;
          final soft = Skin.ui(size: 13.5, weight: FontWeight.w500, color: Skin.inkSoftOn(context)).copyWith(height: 1.4);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_premium.pending)
                Text(
                  'Your payment is on its way. Premium opens by itself once Google Play has it.',
                  style: soft,
                )
              else
                FilledButton(
                  onPressed: _busy ? null : () => unawaited(_do(_buy)),
                  child: Text(price == null ? 'Get Premium' : 'Get Premium · $price'),
                ),
              TextButton(
                onPressed: _busy ? null : () => unawaited(_do(_restore)),
                child: const Text('Restore a purchase'),
              ),
              if (_said case final s?) Text(s, style: soft),
            ],
          );
        },
      );
}

/// TomeVoice Premium: whether it is owned, what it holds, and (where it is
/// sold) buying it.
class PremiumScreen extends StatelessWidget {
  const PremiumScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        body: DecoratedBox(
          decoration: Skin.groundDecoration(context),
          child: SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenTopBar(title: 'TomeVoice Premium', onBack: () => Navigator.of(context).maybePop()),
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(
                        Gap.page, 0, Gap.page, Gap.xxl + MediaQuery.viewPaddingOf(context).bottom),
                    children: [
                      Row(
                        children: [
                          PremiumMark(size: 20, color: Skin.accentInkOf(context)),
                          const SizedBox(width: Gap.s),
                          Expanded(
                            child: ListenableBuilder(
                              listenable: Premium.instance,
                              builder: (context, _) => Text(
                                premiumSaid,
                                style: Skin.ui(size: 15, weight: FontWeight.w600, color: Skin.inkOn(context)),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: Gap.l),
                      if (Premium.instance.sold) ...[
                        const PremiumBuy(),
                        const SizedBox(height: Gap.l),
                      ],
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
                        decoration: Skin.panel(
                          context,
                          BoxDecoration(
                            color: Skin.capsuleOn(context),
                            borderRadius: BorderRadius.circular(Radii.card),
                            border: Border.all(color: Skin.outlineOn(context)),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [for (final f in PremiumFeature.values) _feature(context, f)],
                        ),
                      ),
                      const SizedBox(height: Gap.l),
                      Text(
                        'Reading and listening stay free: every book, every voice, the journal and the AI. '
                        'The ${premiumOwned ? 'open lock' : 'lock'} beside a setting marks what Premium holds.',
                        style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context))
                            .copyWith(height: 1.45),
                      ),
                      if (premiumLab) ...[
                        const SizedBox(height: Gap.xl),
                        const _Pretend(),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _feature(BuildContext context, PremiumFeature f) => MergeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.s + 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: PremiumMark(size: 16),
              ),
              const SizedBox(width: Gap.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(f.title, style: Skin.ui(size: 15.5, weight: FontWeight.w600, color: Skin.inkOn(context))),
                    Text(f.detail,
                        style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context))),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

/// The test app only: Play sells it nothing, so each way a reader can stand
/// with Premium is put on from here.
class _Pretend extends StatelessWidget {
  const _Pretend();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Premium.instance,
        builder: (context, _) {
          final p = Premium.instance;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SectionTitle('Test app: pretend'),
              const SizedBox(height: Gap.m),
              ChoiceRow<int>(
                options: const [(0, 'Not bought'), (1, 'Here before'), (2, 'Bought')],
                value: p.bought ? 2 : (p.early ? 1 : 0),
                onChanged: (v) => unawaited(
                    p.pretend(v == 2 ? PurchaseState.owned : PurchaseState.none, early: v == 1)),
              ),
            ],
          );
        },
      );
}
