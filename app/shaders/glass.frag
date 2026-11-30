#version 460 core

// Liquid glass (scene_glass.dart): a rounded rectangle of clear glass over
// the scene's backdrop. Inside a band along its rim the backdrop is sampled
// from further in, most at the very edge and none past the band, so lines
// behind it bend there and the face stays clear; the colours part a little
// right at the rim; a light frost, a lift in colour, a tint, a glow at the
// top and a shade at the foot; a thin bright rim where the edge faces the
// light (upper left), fainter where the light leaves (lower right); and a
// glow spreading from a finger while it presses.
//
// FlutterFragCoord is in the shape's own logical pixels (from its top left);
// where that is on the screen comes in uGlobal, and the backdrop is the
// whole screen's at uDpr.

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;     // the shape, logical pixels
uniform float uRadius;  // its corners
uniform vec2 uGlobal;   // its top left on the screen, logical pixels
uniform float uDpr;
uniform vec2 uImage;    // the backdrop, physical pixels
uniform vec4 uTint;     // colour laid over, its alpha how much
uniform float uNight;   // 1 by night
uniform float uPress;   // 0 to 1 while pressed
uniform vec2 uTouch;    // where, in the shape's pixels

uniform sampler2D uBackdrop;

out vec4 fragColor;

float roundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec3 backdrop(vec2 local) {
  vec2 uv = (local + uGlobal) * uDpr / uImage;
  return texture(uBackdrop, clamp(uv, vec2(0.0), vec2(1.0))).rgb;
}

void main() {
  vec2 pos = FlutterFragCoord().xy;
  vec2 halfSize = uSize * 0.5;
  vec2 p = pos - halfSize;
  float r = min(uRadius, min(halfSize.x, halfSize.y));
  float d = roundBox(p, halfSize, r);

  // Its edge, smoothed over one physical pixel.
  float cover = clamp(0.5 - d * uDpr, 0.0, 1.0);
  if (cover <= 0.0) {
    fragColor = vec4(0.0);
    return;
  }

  // The way out of the glass here.
  float e = 0.5;
  vec2 n = vec2(roundBox(p + vec2(e, 0.0), halfSize, r) - roundBox(p - vec2(e, 0.0), halfSize, r),
                roundBox(p + vec2(0.0, e), halfSize, r) - roundBox(p - vec2(0.0, e), halfSize, r));
  n = n / max(length(n), 1e-4);

  // The bending: in a band along the rim, strongest at the edge; narrow on
  // a small button, so a line behind curves with its rim rather than
  // folding into a ring inside it.
  float depth = -d;
  float bevel = clamp(min(halfSize.x, halfSize.y) * 0.42, 5.0, 16.0);
  float t = clamp(depth / bevel, 0.0, 1.0);
  float k = pow(1.0 - t, 2.4);
  vec2 from = pos - n * (k * bevel * 1.5);

  // The colours parting at the rim.
  float split = k * 1.6;
  vec3 col = vec3(backdrop(from + n * split).r, backdrop(from).g, backdrop(from - n * split).b);

  // A light frost.
  vec3 frost = (backdrop(from + vec2(0.8, 0.0)) + backdrop(from - vec2(0.8, 0.0)) +
                backdrop(from + vec2(0.0, 0.8)) + backdrop(from - vec2(0.0, 0.8))) * 0.25;
  col = mix(col, frost, 0.2);

  // Colour lifted, then the tint.
  float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
  col = mix(vec3(luma), col, 1.35);
  col = mix(col, uTint.rgb, uTint.a);

  // Its top glows, its foot is in shade.
  float y = pos.y / max(uSize.y, 1.0);
  col += (1.0 - smoothstep(0.0, 0.55, y)) * mix(0.07, 0.05, uNight);
  col *= 1.0 - smoothstep(0.65, 1.0, y) * mix(0.05, 0.2, uNight);

  // The gloss: a soft sheen across its upper left, where the light falls.
  vec2 hc = (p - vec2(-0.3 * halfSize.x, -0.55 * halfSize.y)) / max(halfSize * vec2(0.75, 0.38), vec2(1.0));
  col = mix(col, vec3(1.0), exp(-2.2 * dot(hc, hc)) * mix(0.24, 0.13, uNight));

  // The rim light.
  vec2 light = normalize(vec2(-0.55, -0.83));
  float facing = dot(n, light);
  float lit = pow(max(facing, 0.0), 1.6) + 0.55 * pow(max(-facing, 0.0), 1.6);
  float edgeLine = 1.0 - smoothstep(0.0, 1.4, depth);
  float gloss = (1.0 - smoothstep(0.0, 5.0, depth)) * 0.32;
  float rim = (edgeLine * (0.16 + 0.84 * lit) + gloss * lit) * mix(1.0, 0.9, uNight);
  col = mix(col, vec3(1.0), clamp(rim, 0.0, 1.0));

  // A press: light spreading from the finger.
  float reach = max(uSize.x, uSize.y) * 0.9;
  col += uPress * 0.2 * (1.0 - smoothstep(0.0, reach, distance(pos, uTouch)));

  fragColor = vec4(clamp(col, 0.0, 1.0) * cover, cover);
}
