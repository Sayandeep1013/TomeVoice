// The label on an accent fill: white by night on liquid glass, where white
// reads as a bold control label does; the palette's own otherwise.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tomevoice_spike/contrast.dart';
import 'package:tomevoice_spike/theme.dart';

void main() {
  test('by night on glass the label is white where white reads on the accent', () {
    final p = Palette.glass;
    final label = Skin.onAccentFor(p, Brightness.dark, glass: true);
    if (contrast(Colors.white, p.accent) >= largeText) {
      expect(label, Colors.white);
    } else {
      expect(label, p.onAccent);
    }
    expect(contrast(label, p.accent), greaterThanOrEqualTo(largeText));
  });

  test('by day, or without glass, the palette keeps its own label', () {
    for (final p in [Palette.glass, ...Palette.scenes]) {
      expect(Skin.onAccentFor(p, Brightness.light, glass: true), p.onAccent);
      expect(Skin.onAccentFor(p, Brightness.dark, glass: false), p.onAccent);
    }
  });

  test('a pale accent keeps a dark label by night even on glass', () {
    final pale = Palette.glass.copyWith(accent: const Color(0xFFB8D8FF), onAccent: const Color(0xFF101418));
    expect(Skin.onAccentFor(pale, Brightness.dark, glass: true), const Color(0xFF101418));
  });
}
