import 'package:flutter/material.dart';

import 'page_tone.dart';
import 'theme.dart';
import 'ui.dart';

/// TomeVoice Premium, as a preview: what it would hold is marked with a
/// small lock wherever it is offered, open while it is owned. Nothing is
/// locked yet, and nothing is sold: the marks are there to be looked at
/// until the features are settled. They show in both builds for now.
///
/// The rule behind the list (private/play/monetisation-plan): nothing a
/// reader needs to read or listen goes behind it. Premium is for comfort,
/// craft and looks.

/// Whether this reader owns Premium. Always true for now: nothing is locked.
/// It will come from Play Billing later (the purchase Play keeps for the
/// reader's Google account, remembered here for when the phone is offline).
bool get premiumOwned => true;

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

/// The pages of a scan OCR reads free; Premium would read past them.
const ocrFreePages = 30;

/// The page tones Premium holds: the designer ones after the five.
bool premiumTone(PageTone tone) => tone == PageTone.vellum || tone == PageTone.lamplight;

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
  Widget build(BuildContext context) => Semantics(
        label: _said,
        child: ExcludeSemantics(
          child: Icon(
            premiumIcon,
            size: size,
            color: color ?? Skin.accentInkOf(context).withValues(alpha: 0.85),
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
  Widget build(BuildContext context) => Semantics(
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

/// TomeVoice Premium: that it is owned, and what it holds. A preview: no
/// price and nothing to buy yet.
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
                            child: Text(
                              premiumOwned
                                  ? 'You have Premium (preview: nothing is locked yet)'
                                  : 'Premium (preview: nothing is locked yet)',
                              style: Skin.ui(size: 15, weight: FontWeight.w600, color: Skin.inkOn(context)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: Gap.l),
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
                        'The open lock beside a setting marks what Premium holds.',
                        style: Skin.ui(size: 13.5, weight: FontWeight.w400, color: Skin.inkFaintOn(context))
                            .copyWith(height: 1.45),
                      ),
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
