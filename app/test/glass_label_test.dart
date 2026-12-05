// The label on an accent fill: white by night on liquid glass, on the deeper
// tone of the accent glass then takes; the palette's own otherwise.
//
// Until 2.13 the label by night was white only where white already reached
// 3:1 on the accent, and dark on a pale one (Forest's amber, a pale blue).
// Apple's tinted glass in dark mode keeps a white label on every colour (its
// yellow Done button has a white tick; black only with Increase Contrast),
// its colour mapped to a deeper tone over dark content. So the rule changed
// on purpose (ADR-034): white always, and the tint deepened until white
// reads at 4.5:1, small text's measure, not 3:1.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_color_utilities/material_color_utilities.dart' show Hct;
import 'package:tomevoice_spike/contrast.dart';
import 'package:tomevoice_spike/theme.dart';

void main() {
  test('by night on glass the label is white, and white reads at 4.5:1 on the glass accent, in every theme', () {
    for (final p in [...Palette.all, Palette.glass]) {
      if (p.only == Brightness.light) continue;
      final label = Skin.onAccentFor(p, Brightness.dark, glass: true);
      expect(label, Colors.white, reason: p.id);
      final fill = Skin.accentFillFor(p, Brightness.dark, glass: true);
      expect(contrast(label, fill), greaterThanOrEqualTo(smallText), reason: '${p.id}: ${contrast(label, fill)}');
      // As the glass lays it on by night (nine tenths over the night's
      // ground), it only grows darker, and white reads better still.
      for (final g in groundOf(p, Brightness.dark)) {
        final face = Color.alphaBlend(fill.withValues(alpha: 0.9), g);
        expect(contrast(label, face), greaterThanOrEqualTo(smallText), reason: '${p.id} over $g');
      }
    }
  });

  test('the glass accent by night keeps the accent hue, and one deep enough stays as it is', () {
    for (final p in Palette.all) {
      final fill = Skin.accentFillFor(p, Brightness.dark, glass: true);
      if (fill == p.accent) continue;
      final a = Hct.fromInt(p.accent.toARGB32());
      final f = Hct.fromInt(fill.toARGB32());
      // Hue drifts a little where a deep tone cannot hold all the chroma.
      final drift = ((a.hue - f.hue + 540) % 360 - 180).abs();
      if (a.chroma > 12) expect(drift, lessThan(12), reason: p.id);
      expect(f.tone, lessThan(a.tone), reason: '${p.id}: deeper, never lighter');
    }
    // The glass theme's blue, lightened to read on the night's ground
    // (readable), goes back toward the deep blue it was drawn in (0071E3),
    // as Apple's tinted blue glass in dark mode is: a blue, not a grey.
    final blue = Hct.fromInt(Skin.accentFillFor(Palette.glass, Brightness.dark, glass: true).toARGB32());
    expect(blue.hue, closeTo(Hct.fromInt(0xFF0071E3).hue, 12));
    expect(blue.tone, closeTo(Hct.fromInt(0xFF0071E3).tone, 6));
    // Clear glass and a dark fill are not tints.
    expect(Skin.nightGlassTint(const Color(0x33FFFFFF)), const Color(0x33FFFFFF));
    expect(Skin.nightGlassTint(const Color(0xFF1A2147)), const Color(0xFF1A2147));
  });

  test('by day, or without glass, the palette keeps its own label and its own accent', () {
    for (final p in [Palette.glass, ...Palette.scenes]) {
      expect(Skin.onAccentFor(p, Brightness.light, glass: true), p.onAccent);
      expect(Skin.onAccentFor(p, Brightness.dark, glass: false), p.onAccent);
      expect(Skin.accentFillFor(p, Brightness.light, glass: true), p.accent);
      expect(Skin.accentFillFor(p, Brightness.dark, glass: false), p.accent);
    }
  });

  test('a pale accent by night on glass now takes a white label too, on a deeper tone of itself', () {
    // Before 2.13 this kept its dark label (0xFF101418); see the top.
    final pale = Palette.glass.copyWith(accent: const Color(0xFFB8D8FF), onAccent: const Color(0xFF101418));
    expect(Skin.onAccentFor(pale, Brightness.dark, glass: true), Colors.white);
    final fill = Skin.accentFillFor(pale, Brightness.dark, glass: true);
    expect(contrast(Colors.white, fill), greaterThanOrEqualTo(smallText));
    expect(Hct.fromInt(fill.toARGB32()).hue, closeTo(Hct.fromInt(0xFFB8D8FF).hue, 12));
  });
}
