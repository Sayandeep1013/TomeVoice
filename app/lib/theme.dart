import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show BoxHitTestResult, BoxParentData, RenderShiftedBox;
import 'package:flutter/services.dart' show PredictiveBackEvent;
import 'package:material_color_utilities/material_color_utilities.dart' show Hct;

import 'contrast.dart';
import 'motion.dart';
import 'own_fonts.dart' show OwnFonts;
import 'scene.dart';
import 'slider_shapes.dart';
import 'tap_log.dart';

/// The visual language, in one place.
///
/// The ground is the forest-to-amber diagonal the app has always had; the
/// type is a fashion-magazine set (docs/10 ADR-018):
///
/// * Bodoni Moda for titles, the wordmark and chapter openings: a Didone with
///   optical sizes, so it is crisp at 15 px in a list and elegant at 40 px.
/// * Figtree for everything you tap or read as interface. Small labels are
///   uppercase with gentle tracking and tabular numbers.
/// * Newsreader (or Literata, a sans, or the phone's serif) for the page.
///
/// One accent, amber, used sparingly. Spacing comes from [Gap], corners from
/// [Radii], durations and curves from [Motion]; nothing else should invent
/// its own.
class Skin {
  const Skin._();

  /// The colour theme in use (Paper, Forest, Lavender, Ocean, Black, the
  /// reader's own or the wallpaper's). The colours below read from it, so
  /// every screen follows a change.
  static Palette palette = Palette.start;

  /// The cover colour of the book being read, which the whole app follows
  /// when book colours are on (set by the shell, read by the app's theme).
  static int? followTint;

  /// The next change of the app's theme is to be made at once (a book's
  /// colour followed), not eased; read and cleared by [takeSnapTheme].
  static bool snapThemeOnce = false;

  /// Whether this build's theme change is to be made at once, clearing it.
  static bool takeSnapTheme() {
    final snap = snapThemeOnce;
    snapThemeOnce = false;
    return snap;
  }

  /// The palette for [c]: a book's own inside its [TintScope], otherwise
  /// the app's.
  static Palette paletteOf(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<TintScope>()?.palette ?? palette;

  /// The accent where [c] is: the book's on its screens.
  static Color accentOf(BuildContext c) => paletteOf(c).accent;
  static Color accentSoftOf(BuildContext c) => paletteOf(c).accentSoft;
  static Color accentDeepOf(BuildContext c) => paletteOf(c).accentDeep;
  static Color onAccentOf(BuildContext c) =>
      onAccentFor(paletteOf(c), isDark(c) ? Brightness.dark : Brightness.light, glass: glassOn(c));

  /// The label on an accent fill. By night on liquid glass it is always
  /// white, as on Apple's tinted glass in dark mode (its yellow Done button
  /// has a white tick; black only with Increase Contrast): the fill is then
  /// [accentFillFor]'s deeper tone of the accent, on which white reads at
  /// 4.5:1 (ADR-034). By day, and without glass, the palette's own.
  static Color onAccentFor(Palette p, Brightness b, {required bool glass}) =>
      glass && b == Brightness.dark ? Colors.white : p.onAccent;

  /// The accent as a fill under [onAccentFor]'s label: by night on glass the
  /// tone of it that takes a white label ([nightGlassTint]), else itself.
  static Color accentFillFor(Palette p, Brightness b, {required bool glass}) =>
      glass && b == Brightness.dark ? nightGlassTint(p.accent) : p.accent;

  /// The accent as a fill where [c] is (a chosen chip, a badge, the add
  /// button), under [onAccentOf]'s label.
  static Color accentFillOf(BuildContext c) =>
      accentFillFor(paletteOf(c), isDark(c) ? Brightness.dark : Brightness.light, glass: glassOn(c));

  static final _nightTints = <Color, Color>{};

  /// Tinted glass by night: [fill] at the tone on which a white label reads
  /// at 4.5:1, its hue and colourfulness kept, as Apple's tinted glass maps
  /// its colour to a deeper tone over dark content rather than greying it.
  /// A fill that is not a tint (clear, or as dark as the night already)
  /// stays as it is; so does one deep enough. Its alpha is kept.
  static Color nightGlassTint(Color fill) {
    if (fill.a <= 0.5 || fill.computeLuminance() <= 0.08) return fill;
    final solid = fill.withValues(alpha: 1);
    final deep = _nightTints.putIfAbsent(solid, () => readableOn(solid, const [Colors.white], smallText, darker: true));
    return deep.withValues(alpha: fill.a);
  }

  /// The accent as text or an icon: the deep one on a light ground, the soft
  /// one on a dark ground, where the full one (a fill) would not read.
  static Color accentInkOf(BuildContext c) => isDark(c) ? accentSoftOf(c) : accentDeepOf(c);

  /// The accent as a control's mark (a bar's fill, a switch that is on): the
  /// deep one by day, where the full one is too pale on white.
  static Color accentMarkOf(BuildContext c) => isDark(c) ? accentOf(c) : accentDeepOf(c);

  // ---- ground ----------------------------------------------------------
  static Color get mint => palette.day[0];
  static Color get mintDeep => palette.day[1];
  static Color get cream => palette.day[2];
  static Color get peach => palette.day[3];

  // ---- ink -------------------------------------------------------------
  // The soft and faint inks are just dark enough for small text at 4.5:1
  // on every light ground here, deepest band and a chosen row's wash
  // included (see contrast.dart), so the two now meet; the faint one stays
  // quiet by its size, capitals and tracking.
  static const ink = Color(0xFF14170F);
  static const inkSoft = Color(0xFF464E41);
  static const inkFaint = Color(0xFF464E41);

  // ---- warning ---------------------------------------------------------
  // Errors and what cannot be undone, in red; by day and by night each just
  // strong enough for small text at 4.5:1.
  static const danger = Color(0xFF8C2713);
  static const nightDanger = Color(0xFFFF8F77);

  /// The warning red where [c] is.
  static Color dangerOn(BuildContext c) => paletteOf(c).dangerFor(Theme.of(c).brightness);

  /// A gentler warning in amber (a voice that may not be sold with), at the
  /// red's tone a shade further from the ground, so it reads wherever the
  /// red does.
  static Color cautionOn(BuildContext c) {
    final red = Hct.fromInt(dangerOn(c).toARGB32());
    final amber = Hct.fromInt(0xFFC98A2B);
    return Color(Hct.from(amber.hue, amber.chroma, red.tone + (isDark(c) ? 0.5 : -0.5)).toInt());
  }

  // ---- chrome ----------------------------------------------------------
  static Color get capsule => palette.dayCapsule;
  static const capsuleEdge = Color(0x1A14170F);
  static const dark = Color(0xFF1C1F17);
  static const darkSoft = Color(0xFF2A2E24);

  // ---- accent ----------------------------------------------------------
  // The accent is amber in Forest; the names stay for every palette.
  static Color get amber => palette.accent;
  static Color get amberSoft => palette.accentSoft;

  /// Text on an accent fill.
  static Color get onAmber => palette.onAccent;

  // ---- dark theme ------------------------------------------------------
  //
  // Not an inversion. The light ground travels mint -> cream, so the dark one
  // travels deep forest -> warm ember through the same diagonal.
  static Color get nightTop => palette.night[0];
  static Color get nightMid => palette.night[1];
  static Color get nightWarm => palette.night[2];
  static Color get nightBottom => palette.night[3];
  // By night the faint ink is just light enough for small text at 4.5:1 on
  // a capsule, and the ink on the word read aloud in Lavender's wash.
  static const nightInk = Color(0xFFF8EFDF);
  static const nightInkSoft = Color(0xFFB9B2A0);
  static const nightInkFaint = Color(0xFFB4AE9F);
  static Color get nightCapsule => palette.nightCapsule;

  /// Sheets, the player, the Continue card: the deepest surface.
  static Color get nightSheet => palette.nightSheet;

  static bool isDark(BuildContext c) =>
      Theme.of(c).brightness == Brightness.dark;

  /// The diagonal wash everything sits on.
  static LinearGradient ground(BuildContext c) => groundFor(Theme.of(c).brightness);

  static LinearGradient groundFor(Brightness b, [Palette? p]) {
    final pal = p ?? palette;
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: b == Brightness.dark ? pal.night : pal.day,
      stops: b == Brightness.dark ? const [0.0, 0.30, 0.72, 1.0] : const [0.0, 0.28, 0.72, 1.0],
    );
  }

  /// [icon], drawn by hand in the Sketch scene where it has a drawing of its
  /// own (the player's), else the icon itself.
  static Widget icon(BuildContext c, IconData icon, {Key? key, double? size, Color? color}) =>
      sceneOf(c) == Scene.sketch && sketchDraws(icon)
          ? SketchIcon(icon, key: key, size: size, color: color)
          : Icon(icon, key: key, size: size, color: color);

  /// A card's shape at [radius]: in a scene, edged in its material
  /// (scene_crafted.dart).
  static ShapeBorder cardShape(BuildContext c, double radius) {
    final scene = sceneOf(c);
    final r = BorderRadius.circular(radius);
    return scene == null ? RoundedRectangleBorder(borderRadius: r) : SceneEdge(scene, borderRadius: r);
  }

  /// [child], a round button of [fill] (the player's play disc), set on
  /// glass of that colour in the glass scene; as it is elsewhere. Its own
  /// fill should then be [discFill], clear.
  static Widget glassDisc(BuildContext c, {required Color fill, required Widget child}) =>
      glassOn(c) ? glass(c, fill: fill, radius: BorderRadius.circular(999), child: child) : child;

  /// What a round button's own fill is: [fill], or nothing over glass.
  static Color discFill(BuildContext c, Color fill) => glassOn(c) ? Colors.transparent : fill;

  /// Whether the controls are liquid glass where [c] is (buttons, pills,
  /// toggles, switches, sliders, play discs, the drawer, sheets, dialogs and
  /// menus): in the glass scene, or with the switch on in any theme.
  static bool glassOn(BuildContext c) =>
      sceneOf(c)?.glass == true || (Theme.of(c).extension<GlassLook>()?.on ?? false);

  /// The glass scene whose light glass where [c] is takes: by day or by night.
  static Scene glassLookOf(BuildContext c) => isDark(c) ? Scene.glassNight : Scene.glassDay;

  /// [child] on liquid glass tinted [fill] where that is the accent: it bends
  /// the ground behind it, the scene's backdrop or the theme's wash. With
  /// [frostFor], the colour of the words on it, it is frosted (for a control
  /// floating over moving text or covers): what is behind it is blurred
  /// under a tint thick enough for those words (frostTint).
  ///
  /// By night a tinted fill (the accent's) is laid on at the deeper tone a
  /// white label reads on (nightGlassTint), the label being white then.
  ///
  /// With [still], frosted glass is frosted over the ground behind it (the
  /// scene's backdrop or the theme's wash, drawn once), not over the live
  /// screen: no blur of what scrolls under it at every frame. For a large
  /// pane whose frost is so thick that what scrolls under it hardly shows
  /// (the library's player: solid by night, a sixth of it by day).
  static Widget glass(BuildContext c,
      {required Color fill, required BorderRadius radius, Color? frostFor, bool still = false, Widget? child}) {
    final scene = sceneOf(c);
    final night = isDark(c);
    return GlassSurface(
      scene: scene,
      night: night,
      wash: scene == null ? ground(c) : null,
      fill: night ? nightGlassTint(fill) : fill,
      radius: radius,
      frost: frostFor == null ? null : frostTint(c, fill, frostFor),
      still: still,
      child: child,
    );
  }

  /// Frosted glass's tint under words of [label]: [fill] made opaque (or,
  /// for clear glass, the theme's sheet, which every word here reads on),
  /// laid on just thickly enough that [label] reads at 4.5:1 whatever the
  /// blur leaves behind it, from white to black, with the glass's own light
  /// on top. The blur only helps; the guarantee is the tint's.
  static Color frostTint(BuildContext c, Color fill, Color label) {
    final opaque = fill.a >= 0.6 ? fill.withValues(alpha: 1) : Theme.of(c).colorScheme.surface.withValues(alpha: 1);
    final base = frostBaseFor(opaque, dark: isDark(c));
    return base.withValues(alpha: frostAlpha(base, label));
  }

  /// Frosted glass's colour: by night [base] lifted a step toward white, as
  /// Apple's regular glass in dark mode is a platter a little lighter than
  /// the content under it rather than a hole in it (ADR-034); by day [base].
  static Color frostBaseFor(Color base, {required bool dark}) =>
      dark ? Color.lerp(base, Colors.white, nightFrostLift)! : base;

  /// How far frosted glass by night is lifted toward white (frostBaseFor).
  static const nightFrostLift = 0.06;

  static final _frosts = <(Color, Color), double>{};

  /// How much of [base] frosted glass needs for [label] (see frostTint).
  static double frostAlpha(Color base, Color label) => _frosts.putIfAbsent((base, label), () {
        // The light glass lays over its face: a glow and a sheen, a sixth
        // of white at most.
        final light = Colors.white.withValues(alpha: 0.16);
        // What can be under it, once blurred: words melt into the page
        // around them, so never darker than half ink (a dark label, on a
        // light page) or lighter than half (a light one, at night). Read
        // over pure white and black, the frost had to be all but solid,
        // and the page under it no longer showed at all.
        final darkLabel = luminance(label) < 0.5;
        final unders = darkLabel ? const [Colors.white, Color(0xFF808080)] : const [Colors.black, Color(0xFF808080)];
        bool reads(double a) {
          for (final under in unders) {
            final face = Color.alphaBlend(base.withValues(alpha: a), under);
            if (contrast(label, face) < smallText) return false;
            if (contrast(label, Color.alphaBlend(light, face)) < smallText) return false;
          }
          return true;
        }

        for (var a = 0.3; a < 1; a += 0.02) {
          if (reads(a)) return a;
        }
        return 1.0;
      });

  /// Room at each end of a slider that has none of its own for its thumb
  /// to sit whole at the track's ends: a glass thumb (GlassThumbShape) is a
  /// capsule wider than the track's end, and grows while held; the theme's
  /// pill is narrow enough to need none.
  static double sliderEnds(BuildContext c) => glassOn(c) ? 26 : 0;

  /// A switch: of glass where controls are glass (GlassSwitch), else the
  /// theme's own.
  static Widget toggle(BuildContext c, {required bool value, required ValueChanged<bool>? onChanged}) {
    if (!glassOn(c)) return Switch(value: value, onChanged: onChanged);
    return GlassSwitch(
      value: value,
      onChanged: onChanged,
      night: isDark(c),
      on: accentMarkOf(c),
      off: inkOn(c).withValues(alpha: isDark(c) ? 0.16 : 0.12),
    );
  }

  /// A pill or a round button floating over the page (the reader's search
  /// matches, auto-scroll, the way back, the pen): on the bar's colour with a
  /// shadow under it; where controls are glass, frosted glass of that
  /// colour, so the words under it are a blur and never fight its own.
  static Widget floating(BuildContext c, {required ShapeBorder shape, required BorderRadius radius, required Widget child}) {
    if (!glassOn(c)) {
      return Material(color: darkOn(c), shape: shape, elevation: 4, child: child);
    }
    return glass(
      c,
      fill: darkOn(c),
      radius: radius,
      frostFor: onDark(c),
      child: Material(type: MaterialType.transparency, shape: shape, clipBehavior: Clip.antiAlias, child: child),
    );
  }

  /// The scene where [c] is, when the theme is a scene theme (scene.dart).
  static Scene? sceneOf(BuildContext c) => paletteOf(c).sceneFor(Theme.of(c).brightness);

  /// What a screen is drawn on: the diagonal wash, or a scene's backdrop.
  static Decoration groundDecoration(BuildContext c) {
    final scene = sceneOf(c);
    final wash = ground(c);
    return scene == null ? BoxDecoration(gradient: wash) : SceneGround(scene, wash, thermal: thermalOf(c));
  }

  /// A panel (a settings group, the player, the dock): [plain] in a colour
  /// theme, the scene's own material in a scene, with [plain]'s corners and
  /// shadow. [lit] for the player and the dock.
  static Decoration panel(BuildContext c, BoxDecoration plain, {bool lit = false}) {
    final scene = sceneOf(c);
    if (scene == null) return plain;
    return ScenePanel(scene,
        radius: plain.borderRadius?.resolve(TextDirection.ltr), shadow: plain.boxShadow, lit: lit, thermal: thermalOf(c));
  }

  /// Thermal's colours where [c] is: its palette's, so a book's page is in
  /// its book's (null in any other theme).
  static ThermalRamp? thermalOf(BuildContext c) {
    final p = paletteOf(c);
    return p.scene == Scene.thermal ? thermalRampForId(p.id) : null;
  }

  /// The colour at the foot of the ground: the navigation bar sits on it, so
  /// the bottom of the screen has no seam.
  static Color groundFoot(BuildContext c) => isDark(c) ? nightBottom : peach;

  // The type is the palette's: the same in every palette here, a reader's
  // own colours and the wallpaper's fitted to their grounds.
  static Color inkOn(BuildContext c) => paletteOf(c).inkFor(Theme.of(c).brightness);
  static Color inkSoftOn(BuildContext c) => paletteOf(c).inkSoftFor(Theme.of(c).brightness);
  static Color inkFaintOn(BuildContext c) => paletteOf(c).inkFaintFor(Theme.of(c).brightness);
  static Color capsuleOn(BuildContext c) => isDark(c) ? paletteOf(c).nightCapsule : paletteOf(c).dayCapsule;
  static Color darkOn(BuildContext c) => darkFor(paletteOf(c), Theme.of(c).brightness);
  static Color onDark(BuildContext c) => onDarkFor(paletteOf(c), Theme.of(c).brightness);

  /// The bar under a player, a scroller's bubble, a floating pill, in [p]
  /// and [b], and what is written on it (and on a snack bar). By night the
  /// deepest surface; by day a light one in the theme's own tint, never the
  /// near-black it once was (a light theme is light all the way through).
  static Color darkFor(Palette p, Brightness b) => b == Brightness.dark ? p.nightSheet : p.dayBar;
  static Color onDarkFor(Palette p, Brightness b) => b == Brightness.dark ? p.nightInk : p.dayInk;

  /// A snack bar or a tooltip in [p] and [b]: lifted off the ground in the
  /// theme's tint, by day a shade deeper than the bar.
  static Color snackFor(Palette p, Brightness b) =>
      b == Brightness.dark ? Color.lerp(p.nightSheet, Colors.white, 0.12)! : p.daySnack;

  /// A faint veil on the bar ([darkOn]): a chip, a handle's track.
  static Color veilOnDark(BuildContext c) => onDark(c).withValues(alpha: isDark(c) ? 0.08 : 0.07);

  /// A hairline: borders of rows, fields and dividers.
  static Color outlineOn(BuildContext c) =>
      isDark(c) ? Colors.white.withValues(alpha: 0.09) : capsuleEdge;

  /// Something raised on a sheet (a choice, a voice row).
  static Color raisedOn(BuildContext c) => raisedFor(Theme.of(c).brightness);
  static Color raisedFor(Brightness b) => raised;
  static final raised = Colors.white.withValues(alpha: 0.07);

  /// The discs for the prev/next pair: by day in the theme's own tint.
  static Color disc(BuildContext c) =>
      isDark(c) ? const Color(0x2EF2EADA) : Color.lerp(paletteOf(c).daySheet, paletteOf(c).day[1], 0.45)!;

  // ---- type ------------------------------------------------------------

  static const titleFamily = 'BodoniModa';
  static const uiFamily = 'Figtree';

  /// Bodoni Moda: titles, the wordmark, chapter openings. Its optical size
  /// follows the point size, which is what keeps the hairlines readable small.
  static TextStyle title(BuildContext c,
          {double size = 22, Color? color, FontWeight? weight, bool italic = false}) {
    final w = weight ?? (size < 24 ? FontWeight.w600 : FontWeight.w500);
    return TextStyle(
      fontFamily: titleFamily,
      fontSize: size,
      height: 1.12,
      letterSpacing: -size * 0.004,
      fontWeight: w,
      fontStyle: italic ? FontStyle.italic : FontStyle.normal,
      fontVariations: [
        FontVariation('wght', w.value.toDouble()),
        FontVariation('opsz', size.clamp(6, 96).toDouble()),
      ],
      color: color ?? inkOn(c),
    );
  }

  /// A screen's or a sheet's own name ("Library", "Settings"), and the
  /// wordmark: [title], but in a scene its place's lettering (a gothic
  /// hand in the dungeon, an uncial in the forest, carved capitals by the sun).
  /// Never a book's words.
  static TextStyle heading(BuildContext c, {double size = 26, Color? color, FontWeight? weight}) {
    final scene = sceneOf(c);
    if (scene == null) return title(c, size: size, color: color, weight: weight);
    final (family, scale, track, w) = switch (scene) {
      Scene.forest => ('UncialAntiqua', 0.92, 0.0, FontWeight.w400),
      Scene.silverWitch => ('Almendra', 1.0, 0.01, FontWeight.w400),
      Scene.solar => ('Cinzel', 0.9, 0.05, FontWeight.w400),
      Scene.dungeon => ('PirataOne', 1.12, 0.01, FontWeight.w400),
      Scene.sketch => ('Caveat', 1.22, 0.0, FontWeight.w600),
      Scene.blackRose => ('CormorantGaramond', 1.12, 0.01, FontWeight.w600),
      Scene.silverDragon => ('MarcellusSC', 0.94, 0.06, FontWeight.w400),
      Scene.oldTome => ('IMFellEnglish', 1.1, 0.0, FontWeight.w400),
      // Morris's own types were Golden and Troy; IM Fell is of that
      // printing. Roman capitals cut in stone for marble.
      Scene.morris => ('IMFellEnglish', 1.08, 0.0, FontWeight.w400),
      Scene.botanical => ('CormorantGaramond', 1.14, 0.01, FontWeight.w600),
      Scene.ukiyoe => ('MarcellusSC', 0.94, 0.08, FontWeight.w400),
      Scene.marble => ('Cinzel', 0.9, 0.06, FontWeight.w400),
      // A survey map's plain, wide lettering.
      Scene.topoDay || Scene.topoNight => ('Figtree', 0.96, 0.06, FontWeight.w700),
      // Plain, tight and bold, as a phone's own titles are.
      Scene.glassDay || Scene.glassNight => ('Figtree', 1.0, -0.01, FontWeight.w700),
      // Wide, rounded and bold, as a heat map's story headlines are.
      Scene.thermal => ('Unbounded', 0.84, -0.01, FontWeight.w600),
    };
    final s = size * scale;
    return TextStyle(
      fontFamily: family,
      fontSize: s,
      height: 1.15,
      letterSpacing: s * track,
      fontWeight: w,
      fontVariations: [FontVariation('wght', w.value.toDouble())],
      color: color ?? inkOn(c),
      // The place's light on the letters (none by day: ink on paper).
      shadows: scene.light
          ? null
          // No glow on the instrument: a soft dark drop under the letters.
          : scene.isThermal
          ? [Shadow(color: Colors.black.withValues(alpha: 0.55), offset: const Offset(0, 1.5), blurRadius: 6)]
          : [
              Shadow(
                  color: accentOf(c).withValues(alpha: scene.kin == Scene.solar ? 0.55 : 0.35),
                  blurRadius: scene.kin == Scene.solar ? 10 : 14),
            ],
    );
  }

  /// Interface text: buttons, rows, settings.
  static TextStyle label(BuildContext c,
          {Color? color, double size = 14, FontWeight? weight}) =>
      ui(size: size, weight: weight ?? FontWeight.w500, color: color ?? inkSoftOn(c));

  /// Instrumentation: format, language, time left, positions. Written in
  /// capitals by the caller; quiet, tracked and with tabular figures.
  static TextStyle meta(BuildContext c, {Color? color, double size = 11}) => ui(
        size: size,
        weight: FontWeight.w600,
        color: color ?? inkFaintOn(c),
        tracking: 0.07,
        tabular: true,
      ).copyWith(height: 1.45);

  /// Figtree at any weight; the building block of [label] and [meta].
  static TextStyle ui({
    double size = 14,
    FontWeight weight = FontWeight.w500,
    Color? color,
    double tracking = 0,
    bool tabular = false,
  }) =>
      TextStyle(
        fontFamily: uiFamily,
        fontSize: size,
        fontWeight: weight,
        fontVariations: [FontVariation('wght', weight.value.toDouble())],
        letterSpacing: size * tracking,
        fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
        color: color,
      );

  /// The page. [family] is the reader's choice (see [BookFont]).
  ///
  /// [spacing] is added between letters; [weight] (300 to 600) makes the
  /// type lighter or heavier than as designed (400).
  static TextStyle page(BuildContext c,
      {double size = 19,
      BookFont font = BookFont.newsreader,
      double height = 1.6,
      double spacing = 0,
      int weight = 400}) {
    final variable = font == BookFont.newsreader || font == BookFont.literata;
    final w = weight.clamp(100, 900);
    return TextStyle(
      fontFamily: font == BookFont.own ? (OwnFonts.family ?? 'serif') : font.family,
      fontSize: size,
      height: height,
      letterSpacing: (font == BookFont.sans ? 0.05 : 0.1) + spacing,
      fontWeight: FontWeight.values[((w / 100).round() - 1).clamp(0, 8)],
      fontVariations: variable
          ? [
              FontVariation('wght', w.toDouble()),
              FontVariation('opsz', size.clamp(7, 72).toDouble()),
            ]
          : font == BookFont.sans
              ? [FontVariation('wght', w + 20.0)]
              : null,
      color: inkOn(c),
    );
  }

  /// Wash behind the sentence being spoken.
  static Color sentenceWash(BuildContext c) => sentenceWashOf(paletteOf(c), Theme.of(c).brightness);

  /// Stronger wash behind the word being spoken.
  static Color wordWash(BuildContext c) => wordWashOf(paletteOf(c), Theme.of(c).brightness);

  static Color sentenceWashOf(Palette p, Brightness b) =>
      p.accent.withValues(alpha: b == Brightness.dark ? 0.20 : 0.16);

  static Color wordWashOf(Palette p, Brightness b) =>
      p.accent.withValues(alpha: b == Brightness.dark ? 0.55 : 0.45);

  // ---- shape -----------------------------------------------------------
  static const capsuleRadius = BorderRadius.all(Radius.circular(Radii.pill));

  static List<BoxShadow> lift(BuildContext c) => [
        BoxShadow(
          color: Colors.black.withValues(alpha: isDark(c) ? 0.35 : 0.07),
          blurRadius: 18,
          offset: const Offset(0, 6),
        ),
      ];

  // ---- the Flutter theme -----------------------------------------------

  /// Everything Material draws by itself (sliders, switches, sheets, dialogs,
  /// snack bars, menus, fields, the navigation bar) takes its look from here,
  /// so no screen has to restyle a widget by hand.
  static final _themes = <String, ThemeData>{};

  /// How many themes are kept: each book's cover colour makes one, and a
  /// big library's would all stay in memory (twice, after a switch between
  /// light and dark). The least lately used goes first.
  static const _themesKept = 96;

  /// The Flutter theme for [p] in [b], built once.
  /// Liquid glass buttons in every theme (Settings > Appearance): set with
  /// the palette, before the themes are made.
  static bool glassControls = false;

  static ThemeData themeFor(Palette p, Brightness b) {
    final key = '${p.id}/${b.name}/${glassControls ? 'glass' : ''}';
    final kept = _themes.remove(key);
    if (kept != null) return _themes[key] = kept;
    final previous = palette;
    palette = p;
    final ThemeData made;
    try {
      made = theme(b);
    } finally {
      palette = previous;
    }
    _themes[key] = made;
    while (_themes.length > _themesKept) {
      _themes.remove(_themes.keys.first);
    }
    return made;
  }

  static ThemeData theme(Brightness b) {
    final dark = b == Brightness.dark;
    // The accent taken now, not read through Skin's getters: some colours
    // below are worked out in closures as a control is built, by when
    // Skin.palette is the app's again, so a book's page in its own theme
    // (book_tint.dart) drew a scene's filled button in the app's accent.
    final amber = palette.accent;
    final amberSoft = palette.accentSoft;
    final deep = palette.accentDeep;
    // A control's mark (a switch that is on, a bar's fill): the full accent
    // is too pale on a light ground, so by day it is the deep one. A slider
    // by day is on light sheets, capsules and the player's light bar.
    final mark = dark ? amber : deep;
    final slide = dark ? amber : sliderMarkOf(palette);
    final inkColor = palette.inkFor(b);
    final soft = palette.inkSoftFor(b);
    final faint = palette.inkFaintFor(b);
    final sheet = dark ? nightSheet : palette.daySheet;
    final outline = dark ? Colors.white.withValues(alpha: 0.10) : capsuleEdge;
    // The label on the accent's glass: white by night (onAccentFor), on the
    // deeper tone glass then takes (Skin.glass). The colour scheme's
    // primary is the accent itself, so its label is the palette's own.
    final onFill = onAccentFor(palette, b, glass: palette.sceneFor(b)?.glass == true || glassControls);
    final scheme = ColorScheme.fromSeed(seedColor: amber, brightness: b).copyWith(
      primary: amber,
      onPrimary: palette.onAccent,
      secondary: amberSoft,
      onSecondary: palette.onAccent,
      surface: sheet,
      onSurface: inkColor,
      onSurfaceVariant: soft,
      surfaceContainerHighest: Color.lerp(sheet, dark ? Colors.white : inkColor, dark ? 0.12 : 0.05),
      surfaceContainerHigh: Color.lerp(sheet, dark ? Colors.white : inkColor, dark ? 0.07 : 0.03),
      surfaceContainer: sheet,
      surfaceContainerLow: sheet,
      surfaceContainerLowest: sheet,
      outline: faint,
      outlineVariant: outline,
      surfaceTint: Colors.transparent,
    );
    TextStyle uiStyle(double size, FontWeight w, [Color? color]) =>
        ui(size: size, weight: w, color: color ?? inkColor);
    final pill = RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.pill));
    // In a scene (scene_crafted.dart): its sheets, dialogs, menus and
    // drawer edged in its material, its own knob, its own buttons.
    final scene = palette.sceneFor(b);
    // Buttons of liquid glass: always in the glass scene, and in any theme
    // with the switch on (scene_glass.dart).
    final glass = scene?.glass == true || glassControls;
    // An outlined button's edge. In a scene with controls of its own: its
    // silver, or its gilt.
    final outlineEdge = BorderSide(
      color: switch (scene) {
        null => outline,
        Scene.blackRose => const Color(0x99DDE4F4),
        Scene.silverDragon => const Color(0x99DCE6F6),
        Scene.oldTome => const Color(0xAAD2AA5C),
        Scene.forest => const Color(0x995E9A4A),
        Scene.silverWitch => const Color(0x99C8D4E8),
        Scene.solar => const Color(0x99FFCA70),
        Scene.dungeon => const Color(0x997A6656),
        Scene.sketch => const Color(0x99EDE9E0),
        Scene.morris => const Color(0xB33E5A3A),
        Scene.botanical => const Color(0xCCC6A25A),
        Scene.ukiyoe => const Color(0xCC1F1B17),
        Scene.marble => const Color(0xCCC09A4E),
        Scene.topoDay => const Color(0x994A453D),
        Scene.topoNight => const Color(0x99B8BEC7),
        Scene.glassDay => const Color(0x40000000),
        Scene.glassNight => const Color(0x40FFFFFF),
        Scene.thermal => const Color(0x33FFFFFF),
      },
      width: scene == null ? 1 : 1.2,
    );
    ShapeBorder edged(BorderRadius r) => scene == null ? RoundedRectangleBorder(borderRadius: r) : SceneEdge(scene, borderRadius: r);
    // Glass: sheets, dialogs and menus are panes of it, rounder (concentric
    // with the phone's corners), their rims lit and a sheen along their tops,
    // in the glass scene's light by day or by night.
    final look = glass ? (dark ? Scene.glassNight : Scene.glassDay) : null;
    ShapeBorder pane(BorderRadius r, BorderRadius glassy) =>
        look == null ? edged(r) : SceneEdge(look, borderRadius: glassy, sheen: true);

    return ThemeData(
      useMaterial3: true,
      brightness: b,
      extensions: [GlassLook(glass)],
      colorScheme: scheme,
      fontFamily: uiFamily,
      scaffoldBackgroundColor: dark ? nightBottom : peach,
      splashFactory: InkSparkle.splashFactory,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: mark,
        selectionColor: amber.withValues(alpha: 0.32),
        selectionHandleColor: mark,
      ),
      iconTheme: IconThemeData(color: inkColor, size: 22),
      dividerTheme: DividerThemeData(color: outline, thickness: 1, space: 1),
      // A track set into the page and a pill to pull, which lifts as it is
      // held (see slider_shapes.dart).
      sliderTheme: SliderThemeData(
        trackHeight: 6,
        activeTrackColor: slide,
        inactiveTrackColor: inkColor.withValues(alpha: 0.12),
        thumbColor: dark ? amberSoft : slide,
        overlayColor: glass ? Colors.transparent : amber.withValues(alpha: 0.12),
        // Glass: a groove of glass and a capsule of it that grows into a
        // lens while held (scene_glass.dart); no halo, the lens is the sign.
        trackShape: glass ? GlassTrackShape(night: dark) : const InsetTrackShape(),
        thumbShape: glass
            ? GlassThumbShape(night: dark)
            : scene == null
                ? const PillThumbShape()
                : SceneKnobShape(scene),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
        tickMarkShape: SliderTickMarkShape.noTickMark,
        activeTickMarkColor: Colors.transparent,
        inactiveTickMarkColor: Colors.transparent,
        valueIndicatorColor: sheet,
        valueIndicatorTextStyle: uiStyle(13, FontWeight.w600),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? mark : soft,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? mark.withValues(alpha: 0.42)
              : inkColor.withValues(alpha: 0.14),
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? mark : faint,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? mark : Colors.transparent,
        ),
        // The deep accent by day takes a light tick; by night the accent
        // (not glass) takes the palette's own label.
        checkColor: WidgetStatePropertyAll(dark ? palette.onAccent : palette.daySheet),
        side: BorderSide(color: faint, width: 1.5),
        // Glass: the light caught on its edge and a gloss at its top.
        shape: glass ? GlassCheckShape(night: dark) : RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: mark,
        linearTrackColor: inkColor.withValues(alpha: 0.12),
        circularTrackColor: Colors.transparent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: sheet,
        modalBackgroundColor: sheet,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: inkColor.withValues(alpha: 0.22),
        dragHandleSize: const Size(36, 4),
        modalBarrierColor: Colors.black.withValues(alpha: 0.45),
        shape: pane(const BorderRadius.vertical(top: Radius.circular(Radii.card)),
            const BorderRadius.vertical(top: Radius.circular(Radii.pane))),
        clipBehavior: Clip.antiAlias,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: sheet,
        surfaceTintColor: Colors.transparent,
        shape: pane(BorderRadius.circular(Radii.card), BorderRadius.circular(Radii.pane)),
        titleTextStyle: TextStyle(
          fontFamily: titleFamily,
          fontSize: 24,
          fontWeight: FontWeight.w500,
          fontVariations: const [FontVariation('wght', 500), FontVariation('opsz', 24)],
          color: inkColor,
        ),
        contentTextStyle: uiStyle(15, FontWeight.w400, soft),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: snackFor(palette, b),
        contentTextStyle: uiStyle(14, FontWeight.w500, onDarkFor(palette, b)),
        // By day a light card on a light ground: a soft shadow lifts it.
        elevation: dark ? 0 : 3,
        actionTextColor: dark ? amberSoft : deep,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.row),
          side: dark ? BorderSide.none : const BorderSide(color: capsuleEdge),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: sheet,
        surfaceTintColor: Colors.transparent,
        shape: pane(BorderRadius.circular(Radii.row), BorderRadius.circular(Radii.card)),
        textStyle: uiStyle(15, FontWeight.w500),
        labelTextStyle: WidgetStatePropertyAll(uiStyle(15, FontWeight.w500)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: dark ? Colors.white.withValues(alpha: 0.07) : capsule,
        hintStyle: uiStyle(15, FontWeight.w400, faint),
        prefixIconColor: faint,
        suffixIconColor: faint,
        contentPadding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Radii.pill),
          borderSide: BorderSide(color: outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Radii.pill),
          borderSide: BorderSide(color: outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(Radii.pill),
          borderSide: BorderSide(color: mark, width: 1.4),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: dark ? nightBottom : peach,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        elevation: 0,
        height: 66,
        indicatorColor: amber.withValues(alpha: dark ? 0.20 : 0.22),
        indicatorShape: pill,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            size: 24,
            color: s.contains(WidgetState.selected) ? (dark ? amberSoft : deep) : soft,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => uiStyle(
            12,
            s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
            s.contains(WidgetState.selected) ? inkColor : soft,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          // Glass draws its own face (scene_glass.dart): nothing under it.
          backgroundColor: glass ? Colors.transparent : amber,
          foregroundColor: onFill,
          shape: pill,
          padding: const EdgeInsets.symmetric(horizontal: Gap.xl, vertical: 14),
          textStyle: uiStyle(15, FontWeight.w700),
          // On the board: scribbled in with chalk, a chalk rim round it. In
          // a scene with controls of its own: its glass, slate or leather.
          backgroundBuilder: glass
              ? (context, states, child) => states.contains(WidgetState.disabled)
                  ? child!
                  : Skin.glass(context, fill: amber, radius: BorderRadius.circular(999), child: child)
              : scene == Scene.sketch
              ? (context, states, child) => CustomPaint(
                    painter: states.contains(WidgetState.disabled) ? null : SketchFillPainter(amber),
                    child: child,
                  )
              : scene != null
                  ? (context, states, child) => CustomPaint(
                        painter: states.contains(WidgetState.disabled) ? null : SceneFillPainter(scene, amber),
                        child: child,
                      )
                  : null,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: dark ? amberSoft : deep,
          shape: pill,
          textStyle: uiStyle(15, FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: inkColor,
          side: outlineEdge,
          shape: pill,
          padding: const EdgeInsets.symmetric(horizontal: Gap.xl, vertical: 14),
          textStyle: uiStyle(15, FontWeight.w600),
          // Liquid glass: clear glass, its rim the edge (scene_glass.dart),
          // as a filled button is the accent's glass. One that cannot be
          // pressed stays a plain outline.
          backgroundBuilder: glass
              ? (context, states, child) => states.contains(WidgetState.disabled)
                  ? child!
                  : Skin.glass(context, fill: Colors.transparent, radius: BorderRadius.circular(999), child: child)
              : null,
        ).copyWith(
          side: glass
              ? WidgetStateProperty.resolveWith(
                  (s) => s.contains(WidgetState.disabled) ? outlineEdge : BorderSide.none,
                )
              : null,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: inkColor),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: soft,
        titleTextStyle: uiStyle(16, FontWeight.w500),
        subtitleTextStyle: uiStyle(13.5, FontWeight.w400, faint),
        contentPadding: const EdgeInsets.symmetric(horizontal: Gap.xl),
        minVerticalPadding: Gap.m,
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: sheet,
        surfaceTintColor: Colors.transparent,
        width: 300,
        shape: edged(const BorderRadius.horizontal(right: Radius.circular(Radii.card))),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: snackFor(palette, b),
          borderRadius: BorderRadius.circular(Radii.chip),
          border: dark ? null : Border.all(color: capsuleEdge),
        ),
        textStyle: uiStyle(12.5, FontWeight.w500, onDarkFor(palette, b)),
      ),
      // One way of arriving on a screen, everywhere.
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: CalmPageTransitionsBuilder(),
          TargetPlatform.iOS: CalmPageTransitionsBuilder(),
          TargetPlatform.macOS: CalmPageTransitionsBuilder(),
          TargetPlatform.windows: CalmPageTransitionsBuilder(),
          TargetPlatform.linux: CalmPageTransitionsBuilder(),
          TargetPlatform.fuchsia: CalmPageTransitionsBuilder(),
        },
      ),
    );
  }

  static const dark2 = Color(0xFF232820);
}

/// A colour theme: the ground the app sits on by day and by night, its
/// surfaces, and its one accent. Type, spacing and shape stay the same in
/// every palette here; a reader's own colours and the wallpaper's have the
/// type's tones fitted to their grounds. Each keeps what it draws text and
/// icons with readable on every surface it is drawn on (see contrast.dart).
class Palette {
  const Palette({
    required this.id,
    required this.label,
    required this.day,
    required this.night,
    required this.accent,
    required this.accentSoft,
    required this.accentDeep,
    required this.onAccent,
    required this.nightCapsule,
    required this.nightSheet,
    Color? dayCapsule,
    this.daySheet = const Color(0xFFF7F1E6),
    this.only,
    this.dayInk = Skin.ink,
    this.dayInkSoft = Skin.inkSoft,
    this.dayInkFaint = Skin.inkFaint,
    this.nightInk = Skin.nightInk,
    this.nightInkSoft = Skin.nightInkSoft,
    this.nightInkFaint = Skin.nightInkFaint,
    this.dayDanger = Skin.danger,
    this.nightDanger = Skin.nightDanger,
    this.scene,
    this.nightScene,
  }) : _dayCapsule = dayCapsule;

  final String id;
  final String label;

  /// The light ground, top left to bottom right.
  final List<Color> day;

  /// The dark ground, top left to bottom right.
  final List<Color> night;

  /// Buttons, the spoken word, the selected choice.
  final Color accent;

  /// The accent on dark surfaces, where the full one is too heavy.
  final Color accentSoft;

  /// The accent as text on a light ground, where the full one is too pale.
  /// Each palette's is just deep enough for small text at 4.5:1 on its
  /// deepest band (see contrast.dart).
  final Color accentDeep;

  /// Text on an accent fill.
  final Color onAccent;
  final Color nightCapsule;
  final Color nightSheet;
  /// A card on the light ground: the ground's lightest band most of the way
  /// to white, so it is light in the theme's own tint, never a slab of pure
  /// white; all but opaque, as the dark theme's are.
  Color get dayCapsule => _dayCapsule ?? Color.lerp(day[0], Colors.white, 0.62)!.withAlpha(0xF2);
  final Color? _dayCapsule;
  final Color daySheet;

  /// The bar under a player by day: the ground's deeper band let into the
  /// sheet, a light surface in the theme's own colour.
  Color get dayBar => Color.lerp(day[1], daySheet, 0.55)!;

  /// A snack bar or a tooltip by day: a shade deeper than [dayBar].
  Color get daySnack => Color.lerp(day[1], daySheet, 0.30)!;

  /// A palette that only exists in one brightness (Black, Paper).
  final Brightness? only;

  /// The type by day and by night: the same in every palette here, a
  /// reader's own and the wallpaper's fitted to their grounds.
  final Color dayInk;
  final Color dayInkSoft;
  final Color dayInkFaint;
  final Color nightInk;
  final Color nightInkSoft;
  final Color nightInkFaint;

  /// The warning red by day and by night.
  final Color dayDanger;
  final Color nightDanger;

  /// A scene theme's place (scene.dart): its art behind every screen, its
  /// frames and panels. Null for a colour theme.
  final Scene? scene;

  /// The place by night, for the one scene that has both (Topography); else
  /// [scene], whichever the brightness.
  final Scene? nightScene;

  /// The place shown in [b].
  Scene? sceneFor(Brightness b) => b == Brightness.dark ? (nightScene ?? scene) : scene;

  Color inkFor(Brightness b) => b == Brightness.dark ? nightInk : dayInk;
  Color inkSoftFor(Brightness b) => b == Brightness.dark ? nightInkSoft : dayInkSoft;
  Color inkFaintFor(Brightness b) => b == Brightness.dark ? nightInkFaint : dayInkFaint;
  Color dangerFor(Brightness b) => b == Brightness.dark ? nightDanger : dayDanger;

  static const forest = Palette(
    id: 'forest',
    label: 'Forest',
    day: [Color(0xFFBFD8C6), Color(0xFFA9CBB6), Color(0xFFEBE0CE), Color(0xFFE7D3BF)],
    night: [Color(0xFF16241C), Color(0xFF1F3128), Color(0xFF33291F), Color(0xFF3D2E1F)],
    accent: Color(0xFFE07B39),
    accentSoft: Color(0xFFF2A05B),
    accentDeep: Color(0xFF803500),
    onAccent: Color(0xFF1A120B),
    nightCapsule: Color(0xF23A4238),
    nightSheet: Color(0xFF0E120C),
  );

  static const lavender = Palette(
    id: 'lavender',
    label: 'Lavender',
    day: [Color(0xFFDCD3F2), Color(0xFFCFC3EC), Color(0xFFEDE3F0), Color(0xFFEAD7E4)],
    night: [Color(0xFF1C1830), Color(0xFF28213F), Color(0xFF35263F), Color(0xFF3D2A40)],
    accent: Color(0xFFB48CF2),
    accentSoft: Color(0xFFCBAEFF),
    accentDeep: Color(0xFF5B37B3),
    onAccent: Color(0xFF1A1229),
    nightCapsule: Color(0xF2403A55),
    nightSheet: Color(0xFF120F1D),
    daySheet: Color(0xFFF6F2FB),
  );

  static const ocean = Palette(
    id: 'ocean',
    label: 'Ocean',
    day: [Color(0xFFC9DFE6), Color(0xFFB5D3DE), Color(0xFFE3E4DA), Color(0xFFE6D8C8)],
    night: [Color(0xFF0E1D25), Color(0xFF15303C), Color(0xFF1C2B33), Color(0xFF25303A)],
    accent: Color(0xFFE8805E),
    accentSoft: Color(0xFFF2A385),
    accentDeep: Color(0xFF8E3715),
    onAccent: Color(0xFF1F0F0A),
    nightCapsule: Color(0xF2324650),
    nightSheet: Color(0xFF0A151B),
    daySheet: Color(0xFFF3F5F2),
  );

  /// True black for OLED screens: the pixels are off.
  static const black = Palette(
    id: 'black',
    label: 'Black',
    day: [Color(0xFF000000), Color(0xFF000000), Color(0xFF050505), Color(0xFF0A0A0A)],
    night: [Color(0xFF000000), Color(0xFF000000), Color(0xFF050505), Color(0xFF0A0A0A)],
    accent: Color(0xFFE07B39),
    accentSoft: Color(0xFFF2A05B),
    accentDeep: Color(0xFFB4561C),
    onAccent: Color(0xFF1A120B),
    nightCapsule: Color(0xF21A1A1A),
    nightSheet: Color(0xFF121212),
    only: Brightness.dark,
  );

  /// Warm paper by day, the same paper under a lamp by night: cream and
  /// sepia ink, then deep brown with cream type. The theme a new reader
  /// starts in. Its caramel is light enough to mark a control on the brown
  /// and dark enough for the dark label on a button to read at 4.5:1.
  static final paper = readable(const Palette(
    id: 'paper',
    label: 'Paper',
    day: [Color(0xFFF3EBDD), Color(0xFFEFE4D1), Color(0xFFF2E7D5), Color(0xFFEADBC3)],
    night: [Color(0xFF231D16), Color(0xFF2A231A), Color(0xFF2F261C), Color(0xFF352A1E)],
    accent: Color(0xFFC47C40),
    accentSoft: Color(0xFFD99C63),
    accentDeep: Color(0xFF884517),
    onAccent: Color(0xFF1E140B),
    nightCapsule: Color(0xF241372C),
    nightSheet: Color(0xFF17130E),
    dayCapsule: Color(0xF2FDF9F1),
    daySheet: Color(0xFFFBF6EC),
    // Sepia type, as printed.
    dayInk: Color(0xFF221A12),
    dayInkSoft: Color(0xFF54473A),
    dayInkFaint: Color(0xFF54473A),
  ));

  /// Designer: oxblood leather and brass.
  static final library = readable(const Palette(
    id: 'library',
    label: 'Library',
    day: [Color(0xFFE9DCCB), Color(0xFFE2CFB8), Color(0xFFEEE3D2), Color(0xFFE6D2BC)],
    night: [Color(0xFF21140F), Color(0xFF2D1A14), Color(0xFF33241A), Color(0xFF3B2A1C)],
    accent: Color(0xFFD4A24A),
    accentSoft: Color(0xFFDCB46E),
    accentDeep: Color(0xFF9E6B23),
    onAccent: Color(0xFF1A120B),
    nightCapsule: Color(0xF2463530),
    nightSheet: Color(0xFF150D09),
    daySheet: Color(0xFFF7F2EA),
  ));

  /// Designer: green tea and clay.
  static final matcha = readable(const Palette(
    id: 'matcha',
    label: 'Matcha',
    day: [Color(0xFFD9E3C8), Color(0xFFCBD9B4), Color(0xFFEEEADB), Color(0xFFE6DFC9)],
    night: [Color(0xFF161D12), Color(0xFF1F2A19), Color(0xFF2A2A1C), Color(0xFF30301F)],
    accent: Color(0xFFD98F55),
    accentSoft: Color(0xFFE0A577),
    accentDeep: Color(0xFFB5652E),
    onAccent: Color(0xFF1A120B),
    nightCapsule: Color(0xF2394334),
    nightSheet: Color(0xFF0E120B),
    daySheet: Color(0xFFF7F5EE),
  ));

  /// Designer: faded rose and plum ink.
  static final rosewater = readable(const Palette(
    id: 'rosewater',
    label: 'Rosewater',
    day: [Color(0xFFF0DCDA), Color(0xFFE9CCCB), Color(0xFFF3E6E0), Color(0xFFEDD9D2)],
    night: [Color(0xFF24171A), Color(0xFF2F1D22), Color(0xFF33232A), Color(0xFF3A2630)],
    accent: Color(0xFFE08A98),
    accentSoft: Color(0xFFE6A1AC),
    accentDeep: Color(0xFFA84A5C),
    onAccent: Color(0xFF1A120B),
    nightCapsule: Color(0xF247383C),
    nightSheet: Color(0xFF170E10),
    daySheet: Color(0xFFF9F3F1),
  ));

  /// Designer: blue-grey stone and copper.
  static final slate = readable(const Palette(
    id: 'slate',
    label: 'Slate',
    day: [Color(0xFFD5DAE0), Color(0xFFC6CDD6), Color(0xFFE6E4E0), Color(0xFFDED9D2)],
    night: [Color(0xFF15191F), Color(0xFF1D232B), Color(0xFF242930), Color(0xFF2A2F36)],
    accent: Color(0xFFD8925A),
    accentSoft: Color(0xFFDFA77B),
    accentDeep: Color(0xFFA8602A),
    onAccent: Color(0xFF1A120B),
    nightCapsule: Color(0xF2383D44),
    nightSheet: Color(0xFF0D1014),
    daySheet: Color(0xFFF3F2F1),
  ));

  /// Designer: desert sand and terracotta.
  static final dune = readable(const Palette(
    id: 'dune',
    label: 'Dune',
    day: [Color(0xFFEBDDC4), Color(0xFFE3D0B0), Color(0xFFF1E6D3), Color(0xFFE9D6BA)],
    night: [Color(0xFF221A12), Color(0xFF2E2318), Color(0xFF372A1C), Color(0xFF3E2F1F)],
    accent: Color(0xFFE08A5E),
    accentSoft: Color(0xFFE6A17E),
    accentDeep: Color(0xFFB2552E),
    onAccent: Color(0xFF1A120B),
    nightCapsule: Color(0xF2473D33),
    nightSheet: Color(0xFF16100B),
    daySheet: Color(0xFFF8F3EB),
  ));

  /// Designer: indigo and old gold.
  static final midnightInk = readable(const Palette(
    id: 'midnight-ink',
    label: 'Midnight Ink',
    day: [Color(0xFFD6DAEB), Color(0xFFC7CDE6), Color(0xFFE5E3EC), Color(0xFFDDD8E5)],
    night: [Color(0xFF0F1328), Color(0xFF161C38), Color(0xFF1C2040), Color(0xFF23264A)],
    accent: Color(0xFFD9A646),
    accentSoft: Color(0xFFE0B76B),
    accentDeep: Color(0xFF8A6A1E),
    onAccent: Color(0xFF1A120B),
    nightCapsule: Color(0xF231374F),
    nightSheet: Color(0xFF090C1A),
    daySheet: Color(0xFFF3F2F6),
  ));

  /// Designer: aubergine and apricot.
  static final plum = readable(const Palette(
    id: 'plum',
    label: 'Plum',
    day: [Color(0xFFE3D6E3), Color(0xFFD9C6D8), Color(0xFFEEE4EA), Color(0xFFE8D9E2)],
    night: [Color(0xFF1E1420), Color(0xFF2A1B2C), Color(0xFF311F32), Color(0xFF382338)],
    accent: Color(0xFFE89A6A),
    accentSoft: Color(0xFFECAE87),
    accentDeep: Color(0xFFA8582E),
    onAccent: Color(0xFF1A120B),
    nightCapsule: Color(0xF2433645),
    nightSheet: Color(0xFF130D14),
    daySheet: Color(0xFFF7F2F5),
  ));

  /// Designer: autumn leaves and cinnamon.
  static final maple = readable(const Palette(
    id: 'maple',
    label: 'Maple',
    day: [Color(0xFFF0D9C2), Color(0xFFE8C9A8), Color(0xFFF2E5D5), Color(0xFFECD5BC)],
    night: [Color(0xFF24150D), Color(0xFF321D11), Color(0xFF3A2414), Color(0xFF432A17)],
    accent: Color(0xFFE07A4A),
    accentSoft: Color(0xFFE6946E),
    accentDeep: Color(0xFFA8401F),
    onAccent: Color(0xFF1A120B),
    nightCapsule: Color(0xF24A382D),
    nightSheet: Color(0xFF170D08),
    daySheet: Color(0xFFF9F3EC),
  ));

  /// The designer themes, each a reading place or a material: the same make
  /// as the five, fitted by [readable] so every word on them reads.
  static final designer = [library, matcha, rosewater, slate, dune, midnightInk, plum, maple];

  /// What each designer theme is made of, for its swatch.
  static const designerNotes = {
    'library': 'Oxblood leather and brass',
    'matcha': 'Green tea and clay',
    'rosewater': 'Faded rose and plum ink',
    'slate': 'Blue-grey stone and copper',
    'dune': 'Desert sand and terracotta',
    'midnight-ink': 'Indigo and old gold',
    'plum': 'Aubergine and apricot',
    'maple': 'Autumn leaves and cinnamon',
  };

  /// Scene themes: a place drawn behind every screen (scene.dart), each
  /// dark only, its type fitted by [readable] like the rest.
  static final dungeon = readable(const Palette(
    id: 'scene-dungeon',
    label: 'Dungeon',
    day: [Color(0xFF130E0B), Color(0xFF17110D), Color(0xFF140E0A), Color(0xFF0C0806)],
    night: [Color(0xFF130E0B), Color(0xFF17110D), Color(0xFF140E0A), Color(0xFF0C0806)],
    accent: Color(0xFFE8782A),
    accentSoft: Color(0xFFF29A55),
    accentDeep: Color(0xFFA04A12),
    onAccent: Color(0xFF1A0E06),
    nightCapsule: Color(0xF2221A15),
    nightSheet: Color(0xFF100B08),
    only: Brightness.dark,
    scene: Scene.dungeon,
  ));

  static final forestScene = readable(const Palette(
    id: 'scene-forest',
    label: 'Enchanted forest',
    day: [Color(0xFF0C2216), Color(0xFF0A1B11), Color(0xFF08160E), Color(0xFF050D08)],
    night: [Color(0xFF0C2216), Color(0xFF0A1B11), Color(0xFF08160E), Color(0xFF050D08)],
    // The glow of its mushrooms.
    accent: Color(0xFF3CBF96),
    accentSoft: Color(0xFF6FD8B6),
    accentDeep: Color(0xFF1A6E55),
    onAccent: Color(0xFF0A1A14),
    nightCapsule: Color(0xF2142A1B),
    nightSheet: Color(0xFF07120B),
    only: Brightness.dark,
    scene: Scene.forest,
  ));

  static final silverWitch = readable(const Palette(
    id: 'scene-silver-witch',
    label: 'Silver witch',
    day: [Color(0xFF0C1220), Color(0xFF0A0F1B), Color(0xFF080C16), Color(0xFF04070D)],
    night: [Color(0xFF0C1220), Color(0xFF0A0F1B), Color(0xFF080C16), Color(0xFF04070D)],
    // Moonlit silver.
    accent: Color(0xFFB8C8E8),
    accentSoft: Color(0xFFD6E0F4),
    accentDeep: Color(0xFF5A6E96),
    onAccent: Color(0xFF0A0F1B),
    nightCapsule: Color(0xF2161E30),
    nightSheet: Color(0xFF070B14),
    only: Brightness.dark,
    scene: Scene.silverWitch,
  ));

  static final solar = readable(const Palette(
    id: 'scene-solar',
    label: 'Space · solar',
    day: [Color(0xFF100B06), Color(0xFF0D0905), Color(0xFF0A0704), Color(0xFF050302)],
    night: [Color(0xFF100B06), Color(0xFF0D0905), Color(0xFF0A0704), Color(0xFF050302)],
    // The sun's gold.
    accent: Color(0xFFFFB238),
    accentSoft: Color(0xFFFFCA70),
    accentDeep: Color(0xFFA86A10),
    onAccent: Color(0xFF1A1004),
    nightCapsule: Color(0xF2201608),
    nightSheet: Color(0xFF080503),
    only: Brightness.dark,
    scene: Scene.solar,
  ));

  /// Chalk on a slate, one warm red (scene_sketch.dart).
  static final sketch = readable(const Palette(
    id: 'scene-sketch',
    label: 'Sketch · chalk',
    day: [Color(0xFF1C1F22), Color(0xFF181A1D), Color(0xFF141618), Color(0xFF0F1012)],
    night: [Color(0xFF1C1F22), Color(0xFF181A1D), Color(0xFF141618), Color(0xFF0F1012)],
    // Dusty vermilion: the red of a painted call button.
    accent: Color(0xFFD25B44),
    accentSoft: Color(0xFFE58C76),
    accentDeep: Color(0xFF9E3D2A),
    onAccent: Color(0xFF1C0907),
    nightCapsule: Color(0xF2222528),
    nightSheet: Color(0xFF121416),
    // Warm ivory, as chalk is.
    nightInk: Color(0xFFF0E9DA),
    nightInkSoft: Color(0xFFCBC3B2),
    nightInkFaint: Color(0xFF979082),
    only: Brightness.dark,
    scene: Scene.sketch,
  ));

  /// Black roses at a moonlit window: silver type, a blood-rose accent.
  static final blackRose = readable(const Palette(
    id: 'scene-black-rose',
    label: 'Black rose',
    day: [Color(0xFF0D0F1A), Color(0xFF0A0C16), Color(0xFF080911), Color(0xFF040509)],
    night: [Color(0xFF0D0F1A), Color(0xFF0A0C16), Color(0xFF080911), Color(0xFF040509)],
    accent: Color(0xFFD45C74),
    accentSoft: Color(0xFFE88A9C),
    accentDeep: Color(0xFF8E2438),
    onAccent: Color(0xFF1A0609),
    nightCapsule: Color(0xF2151828),
    nightSheet: Color(0xFF080A13),
    // Moonlit silver.
    nightInk: Color(0xFFEEF1FA),
    nightInkSoft: Color(0xFFC3CAE0),
    nightInkFaint: Color(0xFF8E96AE),
    only: Brightness.dark,
    scene: Scene.blackRose,
  ));

  /// Silver jewellery on black velvet: silver its light, sapphire its
  /// stones.
  static final silverDragon = readable(const Palette(
    id: 'scene-silver-dragon',
    label: 'Silver dragon',
    day: [Color(0xFF14161C), Color(0xFF101217), Color(0xFF0C0E12), Color(0xFF07080A)],
    night: [Color(0xFF14161C), Color(0xFF101217), Color(0xFF0C0E12), Color(0xFF07080A)],
    // Polished silver, a little steel in it: white-silver under the words
    // read aloud left them at 3.8:1.
    accent: Color(0xFFAEBBD0),
    accentSoft: Color(0xFFD4DCEA),
    accentDeep: Color(0xFF66748C),
    onAccent: Color(0xFF12151C),
    nightCapsule: Color(0xF2181B22),
    nightSheet: Color(0xFF0B0C10),
    nightInk: Color(0xFFF2F5FA),
    nightInkSoft: Color(0xFFC6CDD9),
    nightInkFaint: Color(0xFF8D95A4),
    only: Brightness.dark,
    scene: Scene.silverDragon,
  ));

  /// An old book's worn leather: parchment type, gilt for its light.
  static final oldTome = readable(const Palette(
    id: 'scene-old-tome',
    label: 'Old tome',
    day: [Color(0xFF221509), Color(0xFF1C1108), Color(0xFF170E06), Color(0xFF0E0804)],
    night: [Color(0xFF221509), Color(0xFF1C1108), Color(0xFF170E06), Color(0xFF0E0804)],
    // Gilt.
    accent: Color(0xFFD9B36A),
    accentSoft: Color(0xFFE8CC92),
    accentDeep: Color(0xFF8E6A26),
    onAccent: Color(0xFF1C1206),
    nightCapsule: Color(0xF22A1A0E),
    nightSheet: Color(0xFF140C06),
    // Parchment.
    nightInk: Color(0xFFF2E6CF),
    nightInkSoft: Color(0xFFD2C2A4),
    nightInkFaint: Color(0xFF9C8D72),
    only: Brightness.dark,
    scene: Scene.oldTome,
  ));

  /// Thermal: a heat map's contour ribbons behind flat near-black, white
  /// type and white pills; its one accent the ramp's coral.
  static final thermal = readable(const Palette(
    id: 'scene-thermal',
    label: 'Thermal',
    day: [Color(0xFF1E1F1E), Color(0xFF1E1F1E), Color(0xFF1E1F1E), Color(0xFF181918)],
    night: [Color(0xFF1E1F1E), Color(0xFF1E1F1E), Color(0xFF1E1F1E), Color(0xFF181918)],
    accent: Color(0xFFF1746C),
    accentSoft: Color(0xFFF59A93),
    accentDeep: Color(0xFFC4524B),
    onAccent: Color(0xFF1A1210),
    nightCapsule: Color(0xF2262726),
    nightSheet: Color(0xFF1A1B1A),
    nightInk: Color(0xFFF4F4F1),
    nightInkSoft: Color(0xFFC9C9C3),
    nightInkFaint: Color(0xFF9C9C95),
    only: Brightness.dark,
    scene: Scene.thermal,
  ));

  /// Morris garden: Willow Bough on linen, printed in indigo.
  static final morris = readable(const Palette(
    id: 'scene-morris',
    label: 'Morris garden',
    day: [Color(0xFFF4EEDF), Color(0xFFEDE5D0), Color(0xFFF2EBDB), Color(0xFFE8DEC8)],
    night: [Color(0xFFF4EEDF), Color(0xFFEDE5D0), Color(0xFFF2EBDB), Color(0xFFE8DEC8)],
    accent: Color(0xFF2F5277),
    accentSoft: Color(0xFF6E8FB3),
    accentDeep: Color(0xFF23415F),
    onAccent: Color(0xFFF7F2E6),
    nightCapsule: Color(0xF2FBF7EC),
    nightSheet: Color(0xFFF8F3E7),
    dayCapsule: Color(0xF2FBF7EC),
    daySheet: Color(0xFFF8F3E7),
    dayInk: Color(0xFF1E2620),
    dayInkSoft: Color(0xFF3F4A40),
    dayInkFaint: Color(0xFF4A5548),
    only: Brightness.light,
    scene: Scene.morris,
  ));

  /// Botanical: Redouté's rose on watercolour paper, dusty rose and gold.
  static final botanical = readable(const Palette(
    id: 'scene-botanical',
    label: 'Botanical',
    day: [Color(0xFFFAF4EA), Color(0xFFF5EBDD), Color(0xFFF8F0E5), Color(0xFFF1E5D6)],
    night: [Color(0xFFFAF4EA), Color(0xFFF5EBDD), Color(0xFFF8F0E5), Color(0xFFF1E5D6)],
    accent: Color(0xFFB85068),
    accentSoft: Color(0xFFE3A3B0),
    accentDeep: Color(0xFF8E3247),
    onAccent: Color(0xFFFFF8F4),
    nightCapsule: Color(0xF2FFFBF5),
    nightSheet: Color(0xFFFDF8F0),
    dayCapsule: Color(0xF2FFFBF5),
    daySheet: Color(0xFFFDF8F0),
    dayInk: Color(0xFF2A2622),
    dayInkSoft: Color(0xFF4E4740),
    dayInkFaint: Color(0xFF5A5249),
    only: Brightness.light,
    scene: Scene.botanical,
  ));

  /// Ukiyo-e: the Red Fuji on washi, sumi ink and a vermilion seal.
  static final ukiyoe = readable(const Palette(
    id: 'scene-ukiyoe',
    label: 'Ukiyo-e',
    day: [Color(0xFFF3ECDB), Color(0xFFECE3CE), Color(0xFFF1E9D7), Color(0xFFE6DCC5)],
    night: [Color(0xFFF3ECDB), Color(0xFFECE3CE), Color(0xFFF1E9D7), Color(0xFFE6DCC5)],
    accent: Color(0xFFC8442E),
    accentSoft: Color(0xFFE58A6E),
    accentDeep: Color(0xFF9A2E1C),
    onAccent: Color(0xFFFFF6EA),
    nightCapsule: Color(0xF2F8F2E4),
    nightSheet: Color(0xFFF7F1E3),
    dayCapsule: Color(0xF2F8F2E4),
    daySheet: Color(0xFFF7F1E3),
    dayInk: Color(0xFF1C1915),
    dayInkSoft: Color(0xFF423B33),
    dayInkFaint: Color(0xFF4E463D),
    only: Brightness.light,
    scene: Scene.ukiyoe,
  ));

  /// Marble and gold: white veined stone, gold leaf.
  static final marble = readable(const Palette(
    id: 'scene-marble',
    label: 'Marble and gold',
    day: [Color(0xFFF8F6F2), Color(0xFFF1EEE8), Color(0xFFF6F4EF), Color(0xFFEAE6DE)],
    night: [Color(0xFFF8F6F2), Color(0xFFF1EEE8), Color(0xFFF6F4EF), Color(0xFFEAE6DE)],
    accent: Color(0xFFC09A4E),
    accentSoft: Color(0xFFDCC07E),
    accentDeep: Color(0xFF7A5A1C),
    onAccent: Color(0xFF231A0A),
    nightCapsule: Color(0xF2FCFBF8),
    nightSheet: Color(0xFFFBFAF7),
    dayCapsule: Color(0xF2FCFBF8),
    daySheet: Color(0xFFFBFAF7),
    dayInk: Color(0xFF1F1D19),
    dayInkSoft: Color(0xFF45413A),
    dayInkFaint: Color(0xFF524D45),
    only: Brightness.light,
    scene: Scene.marble,
  ));

  /// Topography: a survey map's contour lines, by day on warm paper and by
  /// night on charcoal, following light and dark like the plain themes.
  static final topo = readable(const Palette(
    id: 'scene-topo',
    label: 'Topography',
    day: [Color(0xFFF4F1E9), Color(0xFFEFEBE1), Color(0xFFF2EFE6), Color(0xFFE9E4D8)],
    night: [Color(0xFF17191C), Color(0xFF141619), Color(0xFF16181B), Color(0xFF101214)],
    accent: Color(0xFFE8603C),
    accentSoft: Color(0xFFFF9A72),
    accentDeep: Color(0xFFA63D1E),
    onAccent: Color(0xFF1A0C06),
    nightCapsule: Color(0xF2202328),
    nightSheet: Color(0xFF131518),
    dayCapsule: Color(0xF2FCFBF7),
    daySheet: Color(0xFFFBF9F4),
    dayInk: Color(0xFF1E2024),
    dayInkSoft: Color(0xFF45484D),
    dayInkFaint: Color(0xFF50545A),
    nightInk: Color(0xFFEEF0F2),
    nightInkSoft: Color(0xFFBEC3C9),
    nightInkFaint: Color(0xFFA3A9B0),
    scene: Scene.topoDay,
    nightScene: Scene.topoNight,
  ));

  /// Liquid glass: clear glass over a grid, light by day and dark by night,
  /// one blue (scene_glass.dart).
  static final glass = readable(const Palette(
    id: 'scene-glass',
    label: 'Liquid glass',
    day: [Color(0xFFF0F1F4), Color(0xFFECEDF1), Color(0xFFEEEFF2), Color(0xFFE2E4EA)],
    night: [Color(0xFF151A38), Color(0xFF11152E), Color(0xFF121733), Color(0xFF0A0D20)],
    // Deep enough that white reads on it, as on a phone's own blue buttons.
    accent: Color(0xFF0071E3),
    accentSoft: Color(0xFF68A0FF),
    accentDeep: Color(0xFF0057B2),
    onAccent: Color(0xFFFFFFFF),
    nightCapsule: Color(0x33FFFFFF),
    nightSheet: Color(0xFF1A2147),
    dayCapsule: Color(0x66FFFFFF),
    daySheet: Color(0xFFF7F7F9),
    dayInk: Color(0xFF111216),
    dayInkSoft: Color(0xFF3C3F46),
    dayInkFaint: Color(0xFF5A5E66),
    nightInk: Color(0xFFF4F5F7),
    nightInkSoft: Color(0xFFC4C7CE),
    nightInkFaint: Color(0xFFA2A6AE),
    scene: Scene.glassDay,
    nightScene: Scene.glassNight,
  ));

  static final scenes = [
    forestScene, silverWitch, solar, dungeon, sketch, blackRose, silverDragon, oldTome, thermal,
    // By day.
    morris, botanical, ukiyoe, marble,
    // By day and by night.
    topo, glass,
  ];

  static final all = [paper, forest, lavender, ocean, black, ...designer, ...scenes];

  /// The theme a new reader starts in, and the one shown for a theme that
  /// is no longer there.
  static Palette get start => paper;

  static Palette byId(String? id) => all.where((p) => p.id == idNow(id)).firstOrNull ?? start;

  /// [id] as it is now: a scene taken away gives the one its readers have
  /// instead.
  static String? idNow(String? id) => _retired[id] ?? id;

  /// Scenes taken away (2.6.3), and the one each reader of them now has.
  static const _retired = {
    'scene-starship': 'scene-solar',
    'scene-obsidian': 'scene-solar',
    'scene-gothic': 'scene-dungeon',
  };

  /// This palette with its accent taken from [seed], a book cover's colour:
  /// the same grounds, and an accent of the seed's hue at the tones the
  /// palettes use, each moved as little as it takes for text on it and it
  /// on the ground to read (see [readable]). A pale seed is given enough
  /// colour to be an accent. A scene keeps its own: its light (a torch's
  /// ember, a mushroom's glow, neon) is part of the place. But Thermal, whose
  /// light is a heat map's false colour: all of it, the grounds too, takes
  /// the cover's hue (scene_thermal.dart [thermalRampFor]), as a music
  /// player takes the album's.
  Palette withTint(int seed) {
    if (scene == Scene.thermal) return _thermalTint(seed);
    if (scene != null) return this;
    final key = '${id.split('~').first}~${seed.toRadixString(16)}';
    return _tinted[key] ??= () {
      final hct = Hct.fromInt(seed);
      final chroma = math.max(hct.chroma, 36.0);
      Color tone(double t) => Color(Hct.from(hct.hue, chroma, t).toInt());
      return readable(copyWith(
        id: key,
        accent: tone(66),
        accentSoft: tone(78),
        accentDeep: tone(40),
        onAccent: tone(10),
      ));
    }();
  }

  Palette _thermalTint(int seed) {
    final key = '${id.split('~').first}~${seed.toRadixString(16)}';
    return _tinted[key] ??= () {
      final r = thermalRampFor(seed);
      final a = Hct.fromInt(r.accent.toARGB32());
      Color tone(double t) => Color(Hct.from(a.hue, a.chroma, t).toInt());
      final grounds = [r.ground, r.ground, r.ground, Color.lerp(r.ground, Colors.black, 0.2)!];
      return readable(copyWith(
        id: key,
        day: grounds,
        night: grounds,
        accent: r.accent,
        accentSoft: tone(math.min(a.tone + 12, 90)),
        accentDeep: tone(math.max(a.tone - 22, 30)),
        onAccent: r.onAccent,
        nightCapsule: r.face.withValues(alpha: 0.95),
        nightSheet: Color.lerp(r.ground, Colors.black, 0.15),
      ));
    }();
  }

  /// Tinted palettes, worked out once each: every book's card asks.
  static final _tinted = <String, Palette>{};

  /// This palette with the colours given in place of its own.
  Palette copyWith({
    String? id,
    String? label,
    List<Color>? day,
    List<Color>? night,
    Color? accent,
    Color? accentSoft,
    Color? accentDeep,
    Color? onAccent,
    Color? nightCapsule,
    Color? nightSheet,
    Color? dayCapsule,
    Color? daySheet,
    Color? dayInk,
    Color? dayInkSoft,
    Color? dayInkFaint,
    Color? nightInk,
    Color? nightInkSoft,
    Color? nightInkFaint,
    Color? dayDanger,
    Color? nightDanger,
  }) =>
      Palette(
        id: id ?? this.id,
        label: label ?? this.label,
        day: day ?? this.day,
        night: night ?? this.night,
        accent: accent ?? this.accent,
        accentSoft: accentSoft ?? this.accentSoft,
        accentDeep: accentDeep ?? this.accentDeep,
        onAccent: onAccent ?? this.onAccent,
        nightCapsule: nightCapsule ?? this.nightCapsule,
        nightSheet: nightSheet ?? this.nightSheet,
        dayCapsule: dayCapsule ?? _dayCapsule,
        daySheet: daySheet ?? this.daySheet,
        only: only,
        dayInk: dayInk ?? this.dayInk,
        dayInkSoft: dayInkSoft ?? this.dayInkSoft,
        dayInkFaint: dayInkFaint ?? this.dayInkFaint,
        nightInk: nightInk ?? this.nightInk,
        nightInkSoft: nightInkSoft ?? this.nightInkSoft,
        nightInkFaint: nightInkFaint ?? this.nightInkFaint,
        dayDanger: dayDanger ?? this.dayDanger,
        nightDanger: nightDanger ?? this.nightDanger,
        scene: scene,
        nightScene: nightScene,
      );

  /// The brightness this palette is shown in, given the reader's choice.
  ThemeMode modeFor(ThemeMode chosen) => switch (only) {
        Brightness.dark => ThemeMode.dark,
        Brightness.light => ThemeMode.light,
        null => chosen,
      };
}

/// The only spacings the interface uses.
class Gap {
  const Gap._();
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
  static const double xxl = 32;

  /// Side margin of every screen.
  static const double page = 20;
}

/// The only corner radii the interface uses.
class Radii {
  const Radii._();

  /// Small chips, covers, badges.
  static const double chip = 10;

  /// Rows, fields, menus, snack bars.
  static const double row = 16;

  /// Cards and sheets.
  static const double card = 24;

  /// Panes of glass (a sheet, a dialog, the drawer): concentric with a
  /// phone's own rounded corners.
  static const double pane = 30;

  /// Buttons and pills.
  static const double pill = 999;
}

/// The durations and curves the interface moves with: everything eases out,
/// quick to start and soft to stop, never bouncing past where it lands.
/// With animations off (Settings, or the phone's own setting), none of it
/// moves.
class Motion {
  const Motion._();

  /// A press, a check appearing, a colour changing.
  static const quick = Duration(milliseconds: 150);

  /// A control changing state: a segment sliding, a header swapping.
  static const standard = Duration(milliseconds: 220);

  /// A screen arriving, a sheet's content changing.
  static const page = Duration(milliseconds: 300);

  /// The page following the voice on to the next sentence or page: long
  /// enough to see which way it went, short enough to keep up with speech.
  static const follow = Duration(milliseconds: 360);

  /// A long way travelled in one move (back to a far place in the book):
  /// slower, so the eye can tell where it ended up.
  static const travel = Duration(milliseconds: 520);

  /// Arriving and settling.
  static const Curve out = Curves.easeOutCubic;

  /// Arriving: quick at first, easing gently to a stop, never past it (a
  /// screen settling, a card coming in, a mark stretching).
  static const Curve arrive = Curves.easeOutCubic;

  /// Small things coming in (a check, an icon): a little quicker to settle.
  static const Curve pop = Curves.easeOutQuart;

  /// Moving from one place to another.
  static const Curve emphasized = Curves.easeInOutCubicEmphasized;

  /// Whether the phone is set to remove animations.
  static bool reduced(BuildContext c) => MediaQuery.maybeDisableAnimationsOf(c) ?? false;

  /// [d], or no time at all when the phone is set to remove animations.
  static Duration of(BuildContext c, Duration d) => reduced(c) ? Duration.zero : d;
}

/// A fade-through: the screen below fades away, then the new one fades in
/// while rising the last little way into place. Every screen shares the same
/// ground, so nothing slides across it; only what is on it changes.
///
/// It rises rather than grows: a screen drawn at a new size on every frame
/// had each of its letters drawn anew at that size, frame after frame, for
/// as long as it grew (the phone's renderer keeps letters by size), and
/// that was the dropped frames of a book's page coming in.
///
/// Android's predictive back still works: during the gesture the screen
/// shrinks and fades with the finger, showing the one below.
class CalmPageTransitionsBuilder extends PageTransitionsBuilder {
  const CalmPageTransitionsBuilder();

  @override
  Duration get transitionDuration => Motion.page;

  // Going back is a beat quicker than arriving: between standard and page,
  // on purpose, so it has no name of its own in Motion.
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 250);

  // Arriving: after the screen below has gone (the first 30%).
  static const _arrive = Interval(0.3, 1, curve: Curves.easeOutCubic);
  // Leaving: gone in the first 30%, so the screen below can come back.
  static const _leave = Interval(0.7, 1);
  // The screen rises the last little way into place as it fades in, and
  // sinks a little less as it goes (how far, in logical pixels).
  static const _rise = 20.0;
  static final _arriveRise =
      Tween<double>(begin: _rise, end: 0).chain(CurveTween(curve: const Interval(0.3, 1, curve: Motion.arrive)));
  static final _leaveRise = Tween<double>(begin: _rise * 0.6, end: 0).chain(CurveTween(curve: _leave));
  static final _gestureScale = Tween<double>(begin: 0.9, end: 1);
  // The screen below, while another arrives on top / leaves it.
  static final _makeWay = Tween<double>(begin: 1, end: 0).chain(CurveTween(curve: const Interval(0, 0.3)));
  static final _comeBack =
      Tween<double>(begin: 1, end: 0).chain(CurveTween(curve: const Interval(0, 0.7, curve: Curves.easeInCubic)));

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // Called on every frame of either animation, so the choice below follows
    // the gesture and the direction as they change.
    final gesture = route.popGestureInProgress;
    final reduced = Motion.reduced(context);
    final leaving = animation.status == AnimationStatus.reverse;
    final Animation<double> opacity;
    // The screen's size (only under the finger) and how far it still has
    // to rise.
    var size = 1.0;
    var rise = 0.0;
    if (gesture) {
      opacity = animation;
      size = _gestureScale.evaluate(animation);
    } else if (reduced) {
      // A short cross-fade, nothing moving.
      opacity = animation.drive(CurveTween(curve: leaving ? const Interval(0.5, 1) : const Interval(0, 0.5)));
    } else {
      opacity = animation.drive(CurveTween(curve: leaving ? _leave : _arrive));
      rise = (leaving ? _leaveRise : _arriveRise).evaluate(animation);
    }
    final Animation<double> below = gesture || reduced
        ? kAlwaysCompleteAnimation
        : secondaryAnimation.drive(secondaryAnimation.status == AnimationStatus.reverse ? _comeBack : _makeWay);
    // A screen part faded is not faded itself: the ground is laid over it,
    // at what of the screen is not to show. A whole screen faded is drawn
    // off-screen and blended back at every frame (no cache for it on the
    // phone's renderer), which at 120 pictures a second was the stutter of
    // every book opened and screen changed; the ground over it is one
    // rectangle, and looks the same, the ground being what shows through
    // (the screen below has gone to it by the time this one shows, and a
    // screen leaving has the ground behind it). Not shown at all, it is
    // left out, so the screen leaving beneath it still shows. The back
    // gesture still fades the screen itself, showing the one below.
    final shown = gesture ? 1.0 : below.value * opacity.value;
    final hidden = shown <= 0;
    final Animation<double> fade =
        gesture ? opacity : (hidden ? kAlwaysDismissedAnimation : kAlwaysCompleteAnimation);
    final cover = gesture || hidden ? 0.0 : (1 - shown).clamp(0.0, 1.0);
    return _BackGesture(
      route: route,
      // While this screen has faded for one above it, the ground shows
      // instead of black.
      child: DecoratedBox(
        decoration: below.value < 1 ? Skin.groundDecoration(context) : const BoxDecoration(),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            FadeTransition(
              opacity: fade,
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(size, size, 1)..setTranslationRaw(0, rise, 0),
                child: child,
              ),
            ),
            Positioned.fill(
              child: IgnorePointer(
                // Its opacity in its paint, never a layer (see paintGround).
                // At rest it draws nothing: a book's page stays plain.
                child: PaintedGround(
                  key: const ValueKey('transition ground'),
                  ground: Skin.groundDecoration(context),
                  opacity: cover,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Hands Android's back gesture to [route], so the screen follows the finger
/// and the one below shows before letting go.
class _BackGesture extends StatefulWidget {
  const _BackGesture({required this.route, required this.child});

  final PageRoute<dynamic> route;
  final Widget child;

  @override
  State<_BackGesture> createState() => _BackGestureState();
}

class _BackGestureState extends State<_BackGesture> with WidgetsBindingObserver {
  bool get _enabled => widget.route.isCurrent && widget.route.popGestureEnabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (backEvent.isButtonEvent || !_enabled) return false;
    widget.route.handleStartBackGesture(progress: 1 - backEvent.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) =>
      widget.route.handleUpdateBackGestureProgress(progress: 1 - backEvent.progress);

  @override
  void handleCancelBackGesture() => widget.route.handleCancelBackGesture();

  @override
  void handleCommitBackGesture() => widget.route.handleCommitBackGesture();

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The typeface the book's own text is set in.
enum BookFont {
  newsreader('Newsreader', 'Newsreader'),
  literata('Literata', 'Literata'),
  sans('Sans', 'Figtree'),
  system('Phone', 'serif'),

  /// The reader's own, from a font file (own_fonts.dart): offered once
  /// one is added.
  own('Yours', 'serif');

  const BookFont(this.label, this.family);

  final String label;
  final String family;

  static BookFont byName(String? name) =>
      BookFont.values.where((f) => f.name == name).firstOrNull ?? BookFont.newsreader;
}

/// A floating capsule. The single chrome primitive: pills, circular buttons and
/// the bottom bar are all this with different padding. One that can be
/// tapped gives a little under the finger.
class Capsule extends StatefulWidget {
  const Capsule({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.padding = const EdgeInsets.symmetric(horizontal: Gap.l, vertical: 10),
    this.color,
    this.border = true,
    this.radius,
    this.logName,
    this.frostFor,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsets padding;
  final Color? color;
  final bool border;
  final BorderRadius? radius;

  /// What the tap log calls this button (a round button's tooltip); never
  /// the reader's own words.
  final String? logName;

  /// Where controls are glass, the colour of what is written on it, when it
  /// floats over moving text or covers: then it is frosted (Skin.glass).
  final Color? frostFor;

  @override
  State<Capsule> createState() => _CapsuleState();
}

class _CapsuleState extends State<Capsule> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final r = widget.radius ?? Skin.capsuleRadius;
    // Glass in any theme with the switch on: drawn as a scene's capsule is,
    // its glass the place's own (the glass scene's light).
    final scene = Skin.sceneOf(context) ?? (Skin.glassOn(context) ? Skin.glassLookOf(context) : null);
    if (scene != null) {
      // In a scene: stone, wood or a ship's hatch, the well over it.
      final body = Padding(padding: widget.padding, child: widget.child);
      final fill = widget.color ?? Skin.capsuleOn(context);
      final tappable = widget.onTap == null
          ? body
          : InkWell(
              onTap: tapAnswered(widget.logName ?? '', widget.onTap),
              onLongPress: widget.onLongPress,
              onHighlightChanged: (down) => setState(() => _down = down),
              // Glass lights up where it is touched instead (scene_glass.dart).
              splashFactory: Skin.glassOn(context) ? NoSplash.splashFactory : null,
              highlightColor: Skin.glassOn(context) ? Colors.transparent : null,
              child: body,
            );
      final capsule = Material(
        type: MaterialType.transparency,
        shape: Skin.glassOn(context) ? RoundedRectangleBorder(borderRadius: r) : SceneButton.shape(scene, r),
        clipBehavior: Clip.antiAlias,
        // Glass bends what is behind it, so it is drawn knowing where it is.
        child: Skin.glassOn(context)
            ? Skin.glass(context, fill: fill, radius: r, frostFor: widget.frostFor, child: tappable)
            : Ink(decoration: SceneButton(scene, fill, r), child: tappable),
      );
      if (widget.onTap == null) return capsule;
      return Jelly(pressed: _down, child: tapTagged('button', widget.logName ?? '', capsule));
    }
    final body = Container(
      padding: widget.padding,
      decoration: BoxDecoration(
        borderRadius: r,
        border: widget.border ? Border.all(color: Skin.outlineOn(context), width: 1) : null,
      ),
      child: widget.child,
    );
    final capsule = Material(
      color: widget.color ?? Skin.capsuleOn(context),
      borderRadius: r,
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      // Only wrap a well when this capsule is itself a target. Nested InkWells
      // (play inside the bottom bar, Remove inside a row) steal or swallow taps.
      child: widget.onTap == null
          ? body
          : InkWell(
              onTap: tapAnswered(widget.logName ?? '', widget.onTap),
              onLongPress: widget.onLongPress,
              onHighlightChanged: (down) => setState(() => _down = down),
              child: body,
            ),
    );
    if (widget.onTap == null) return capsule;
    return Jelly(pressed: _down, child: tapTagged('button', widget.logName ?? '', capsule));
  }
}

/// [ground] (a screen's: [Skin.groundDecoration]) laid over [rect] on
/// [canvas], at [opacity] and with [blend], in one draw with both in its
/// paint. Over a whole screen, an Opacity round it had the GPU draw it
/// offscreen and blend it back, frame after frame. With [only], just that
/// part of it is drawn (a strip of a whole screen's ground), and nothing
/// round it: no clip, no fill of the rest.
void paintGround(Canvas canvas, Rect rect, Decoration ground, double dpr,
    {double opacity = 1, BlendMode blend = BlendMode.srcOver, Rect? only}) {
  final area = only == null ? rect : rect.intersect(only);
  if (opacity <= 0 || area.isEmpty) return;
  if (ground is SceneGround) {
    paintSceneGround(canvas, rect, ground, dpr, opacity: opacity, blend: blend, only: area);
    return;
  }
  if (ground is BoxDecoration &&
      ground.image == null &&
      ground.border == null &&
      ground.borderRadius == null &&
      ground.boxShadow == null &&
      ground.backgroundBlendMode == null) {
    final paint = Paint()..blendMode = blend;
    if (ground.gradient case final gradient?) {
      paint
        ..shader = gradient.createShader(rect)
        ..color = Color.fromRGBO(0, 0, 0, opacity);
    } else {
      final color = ground.color ?? Colors.transparent;
      paint.color = color.withValues(alpha: color.a * opacity);
    }
    canvas.drawRect(area, paint);
    return;
  }
  // Any other ground: its own painter, gathered first only when it must be
  // faded or blended as one.
  final plain = opacity >= 1 && blend == BlendMode.srcOver;
  canvas.save();
  if (area != rect) canvas.clipRect(area);
  if (!plain) {
    canvas.saveLayer(area, Paint()
      ..color = Color.fromRGBO(0, 0, 0, opacity)
      ..blendMode = blend);
  }
  final painter = ground.createBoxPainter();
  painter.paint(canvas, rect.topLeft, ImageConfiguration(size: rect.size, devicePixelRatio: dpr));
  painter.dispose();
  if (!plain) canvas.restore();
  canvas.restore();
}

/// A screen's [ground] painted where this is, at [opacity] and with [blend]
/// (see [paintGround]): the page change lays it over a screen going, and
/// [GroundFade] lays it in behind a shelf's foot.
class PaintedGround extends StatelessWidget {
  const PaintedGround({super.key, required this.ground, this.opacity = 1, this.blend = BlendMode.srcOver});

  final Decoration ground;
  final double opacity;
  final BlendMode blend;

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _GroundPainter(ground, MediaQuery.devicePixelRatioOf(context), opacity, blend));
}

class _GroundPainter extends CustomPainter {
  // A scene's painting coming in later is drawn when it comes.
  _GroundPainter(this.ground, this.dpr, this.opacity, this.blend) : super(repaint: sceneArtReady);

  final Decoration ground;
  final double dpr;
  final double opacity;
  final BlendMode blend;

  @override
  void paint(Canvas canvas, Size size) =>
      paintGround(canvas, Offset.zero & size, ground, dpr, opacity: opacity, blend: blend);

  @override
  bool shouldRepaint(_GroundPainter old) =>
      old.ground != ground || old.dpr != dpr || old.opacity != opacity || old.blend != blend;
}

/// A screen's ground with [child] on it; in a scene, what moves in the
/// place (scene.dart [SceneLife]) between the two.
class Ground extends StatelessWidget {
  const Ground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scene = Skin.sceneOf(context);
    return DecoratedBox(
      decoration: Skin.groundDecoration(context),
      child: scene == null
          ? child
          : Stack(
              fit: StackFit.passthrough,
              children: [Positioned.fill(child: SceneLife(scene, thermal: Skin.thermalOf(context))), child],
            ),
    );
  }
}

/// Circular icon button — the reader's top bar and the library header.
///
/// The circle is drawn at [size], but it takes a finger's 48 dp, as Android
/// asks of a target: it sits in the middle of a 48 dp square, and a tap
/// anywhere in that square is its own.
class RoundButton extends StatelessWidget {
  const RoundButton({
    super.key,
    required this.icon,
    this.onTap,
    this.onLongPress,
    this.size = 44,
    this.color,
    this.iconColor,
    this.tooltip,
    this.frosted = false,
  });

  final IconData icon;
  final VoidCallback? onTap;

  /// Press and hold; the tooltip then shows only to a screen reader.
  final VoidCallback? onLongPress;
  final double size;
  final Color? color;
  final Color? iconColor;
  final String? tooltip;

  /// Where controls are glass, frosted: for a button floating over moving
  /// text (the reader's top bar), whose words would show through clear
  /// glass. Each is a blur on every frame, so not for one over a still
  /// ground.
  final bool frosted;

  @override
  Widget build(BuildContext context) {
    final button = _TapTarget(
      child: SizedBox(
        width: size,
        height: size,
        child: Capsule(
          onTap: onTap,
          onLongPress: onLongPress,
          padding: EdgeInsets.zero,
          color: color,
          logName: tooltip,
          frostFor: frosted ? iconColor ?? Skin.inkOn(context) : null,
          child: Icon(
            icon,
            size: size * 0.46,
            color: iconColor ?? Skin.inkOn(context),
          ),
        ),
      ),
    );
    // With no tooltip, it is the drawing of another's button (a menu's),
    // which has the node a screen reader finds.
    if (tooltip == null) return button;
    // One node for a screen reader, named by the tooltip, the size of the
    // whole target.
    return Semantics(
      container: true,
      button: onTap != null,
      child: Tooltip(
        message: tooltip!,
        triggerMode: onLongPress == null ? null : TooltipTriggerMode.manual,
        child: button,
      ),
    );
  }
}

/// [child] in the middle of a square at least 48 dp across (a finger's
/// target), with a tap anywhere in that square handed to [child] as if at
/// its centre, as Material pads its own buttons. The drawing keeps its
/// size; only the room it takes and the reach of a tap grow.
class _TapTarget extends SingleChildRenderObjectWidget {
  const _TapTarget({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTapTarget();
}

class _RenderTapTarget extends RenderShiftedBox {
  _RenderTapTarget() : super(null);

  static const _min = kMinInteractiveDimension;

  @override
  double computeMinIntrinsicWidth(double height) => math.max(super.computeMinIntrinsicWidth(height), _min);

  @override
  double computeMaxIntrinsicWidth(double height) => math.max(super.computeMaxIntrinsicWidth(height), _min);

  @override
  double computeMinIntrinsicHeight(double width) => math.max(super.computeMinIntrinsicHeight(width), _min);

  @override
  double computeMaxIntrinsicHeight(double width) => math.max(super.computeMaxIntrinsicHeight(width), _min);

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) {
    final child = this.child;
    if (child == null) return constraints.constrain(const Size(_min, _min));
    final inner = child.getDryLayout(constraints.loosen());
    return constraints.constrain(Size(math.max(inner.width, _min), math.max(inner.height, _min)));
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.constrain(const Size(_min, _min));
      return;
    }
    child.layout(constraints.loosen(), parentUsesSize: true);
    size = constraints.constrain(Size(math.max(child.size.width, _min), math.max(child.size.height, _min)));
    (child.parentData! as BoxParentData).offset = Alignment.center.alongOffset(size - child.size as Offset);
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (super.hitTest(result, position: position)) return true;
    final child = this.child;
    // Outside the drawing but inside the square: the drawing's own, at its
    // centre. Outside the square: not this button's.
    if (child == null || !size.contains(position)) return false;
    final centre = child.size.center(Offset.zero);
    return result.addWithRawTransform(
      transform: MatrixUtils.forceToPoint(centre),
      position: centre,
      hitTest: (result, _) => child.hitTest(result, position: centre),
    );
  }
}

/// A part of the app in one book's colours: [palette] is the app's with the
/// book's accent (see [BookTint]).
class TintScope extends InheritedWidget {
  const TintScope({super.key, required this.palette, required super.child});

  final Palette palette;

  @override
  bool updateShouldNotify(TintScope oldWidget) => oldWidget.palette.id != palette.id;
}

/// Whether buttons are liquid glass in this theme (Skin.glassOn).
class GlassLook extends ThemeExtension<GlassLook> {
  const GlassLook(this.on);

  final bool on;

  @override
  GlassLook copyWith({bool? on}) => GlassLook(on ?? this.on);

  @override
  GlassLook lerp(GlassLook? other, double t) => t < 0.5 ? this : (other ?? this);
}
