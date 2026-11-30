#version 460 core

// Live liquid glass (scene_glass.dart, GlassSurface with live): glass.frag's
// look, but over what is really behind it on the screen at this frame (book
// covers scrolling under the shelf's pills), not over a picture of the
// scene. Run as a backdrop filter: the engine hands it the screen so far as
// uBackdrop and that texture's size in physical pixels as uTexSize (the
// first two floats); FlutterFragCoord is in those pixels, from the top left.
// The filter is clipped to the glass's own rounded rectangle.
//
// Inside a band along the rim the screen is read from further in, so what
// passes under bends there; the middle is lightly frosted (a few taps) and
// tinted so a label on it reads over busy covers; a glow at the top, a sheen
// at the upper left, a glossy band and a thin bright rim, a press glow.

#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uTexSize;  // set by the engine
uniform vec4 uRect;     // the glass on the screen: left, top, width, height (logical)
uniform float uRadius;
uniform float uDpr;
uniform vec4 uTint;
uniform float uNight;
uniform float uPress;
uniform vec2 uTouch;    // in the glass's own logical pixels

uniform sampler2D uBackdrop;

out vec4 fragColor;

float roundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + vec2(r);
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

// The screen at [g], in global logical pixels.
vec3 screen(vec2 g) {
  vec2 uv = g * uDpr / uTexSize;
  return texture(uBackdrop, clamp(uv, vec2(0.0), vec2(1.0))).rgb;
}

void main() {
  vec2 g = FlutterFragCoord().xy / uDpr;
  vec2 pos = g - uRect.xy;
  vec2 size = uRect.zw;
  vec2 halfSize = size * 0.5;
  vec2 p = pos - halfSize;
  float r = min(uRadius, min(halfSize.x, halfSize.y));
  float d = roundBox(p, halfSize, r);
  if (d > 1.0) {
    fragColor = vec4(screen(g), 1.0);
    return;
  }

  float e = 0.5;
  vec2 n = vec2(roundBox(p + vec2(e, 0.0), halfSize, r) - roundBox(p - vec2(e, 0.0), halfSize, r),
                roundBox(p + vec2(0.0, e), halfSize, r) - roundBox(p - vec2(0.0, e), halfSize, r));
  n = n / max(length(n), 1e-4);

  // The bending band.
  float depth = max(-d, 0.0);
  float bevel = clamp(min(halfSize.x, halfSize.y) * 0.42, 5.0, 16.0);
  float t = clamp(depth / bevel, 0.0, 1.0);
  float k = pow(1.0 - t, 2.4);
  vec2 from = g - n * (k * bevel * 1.5);

  // The colours parting at the rim, and a light frost everywhere.
  float split = k * 1.6;
  vec3 col = vec3(screen(from + n * split).r, screen(from).g, screen(from - n * split).b);
  float f = 2.2;
  vec3 frost = (screen(from + vec2(f, 0.0)) + screen(from - vec2(f, 0.0)) + screen(from + vec2(0.0, f)) +
                screen(from - vec2(0.0, f)) + screen(from + vec2(f, f) * 0.7) + screen(from - vec2(f, f) * 0.7) +
                screen(from + vec2(f, -f) * 0.7) + screen(from + vec2(-f, f) * 0.7)) * 0.125;
  col = mix(col, frost, 0.6);
  float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
  col = clamp(mix(vec3(luma), col, 1.3), 0.0, 1.0);

  // The tint.
  col = mix(col, uTint.rgb, uTint.a);

  // Light laid over.
  float y = pos.y / max(size.y, 1.0);
  col = mix(col, vec3(1.0), (1.0 - smoothstep(0.0, 0.55, y)) * mix(0.08, 0.1, uNight));
  vec2 hc = (p - vec2(-0.3 * halfSize.x, -0.55 * halfSize.y)) / max(halfSize * vec2(0.75, 0.38), vec2(1.0));
  col = mix(col, vec3(1.0), exp(-2.2 * dot(hc, hc)) * mix(0.26, 0.24, uNight));
  col *= 1.0 - smoothstep(0.7, 1.0, y) * mix(0.05, 0.0, uNight);

  // The rim light and the glossy band.
  vec2 light = normalize(vec2(-0.55, -0.83));
  float facing = dot(n, light);
  float lit = pow(max(facing, 0.0), 1.6) + 0.55 * pow(max(-facing, 0.0), 1.6);
  float edgeLine = 1.0 - smoothstep(0.0, 1.4, depth);
  float gloss = (1.0 - smoothstep(0.0, 6.0, depth)) * 0.34;
  float rim = clamp((edgeLine * (0.22 + 0.78 * lit) + gloss * (0.3 + lit)) * mix(1.0, 1.05, uNight), 0.0, 1.0);
  col = mix(col, vec3(1.0), rim);

  // A press.
  float reach = max(size.x, size.y) * 0.9;
  col = mix(col, vec3(1.0), uPress * 0.22 * (1.0 - smoothstep(0.0, reach, distance(pos, uTouch))));

  // Outside the edge (its last pixel, smoothed): the screen as it was.
  float cover = clamp(0.5 - d * uDpr, 0.0, 1.0);
  fragColor = vec4(mix(screen(g), clamp(col, 0.0, 1.0), cover), 1.0);
}
