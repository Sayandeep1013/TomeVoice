#version 460 core

// Liquid glass (scene_glass.dart): a rounded rectangle of clear glass over
// the scene's backdrop. Inside a band along its rim the backdrop is sampled
// from further in, most at the very edge and none past the band, so lines
// behind it bend there and the face stays clear (see-through: what is
// really behind it shows); the colours part a little right at the rim; a
// light frost, a lift in colour, a tint, a glow at the top and a shade at
// the foot; a thin bright rim where the edge faces the
// light (upper left), fainter where the light leaves (lower right); and a
// glow spreading from a finger while it presses.
//
// By night (ADR-034) the glass is a step lighter than the dark under it, as
// Apple's is in dark mode: what the rim bends is lifted toward white, the
// glow and the sheen are stronger, and the rim runs bright all the way
// round its silhouette, not only where it faces the light.
//
// Solid (uSolid 1): frosted over the still ground rather than the live
// screen, for a large frosted pane (the library's player). Its face is the
// backdrop under it, softened by a ring of samples, under the frost's tint;
// nothing behind it shows, so no blur of the live screen is needed.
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
uniform float uSolid;   // 1: frosted over the still ground (see above)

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

  // Colour lifted; by night lifted toward white too, the bent light
  // concentrated (lensing), so the rim band is not a dark ring.
  float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
  col = clamp(mix(vec3(luma), col, 1.35), 0.0, 1.0);
  col = mix(col, vec3(1.0), 0.12 * uNight);

  // Clear in the middle: what is really behind it (a panel, the ground)
  // shows through untouched; only the band along the rim is the bent
  // light, fading in toward the edge. Layered from here as see-through
  // paint (colour premultiplied by how much of it there is).
  float a = clamp(k * 1.15, 0.0, 0.92);
  vec3 c = col * a;

  // Solid: the still ground under the face, softened by two rings of
  // samples (6 and 14 px out), so the grid and the washes are a soft glow
  // under the frost; the glass is then wholly opaque.
  if (uSolid > 0.5) {
    vec3 under = backdrop(pos) * 0.2;
    for (int i = 0; i < 6; i++) {
      float ang = float(i) * 1.0472;
      vec2 dir = vec2(cos(ang), sin(ang));
      under += backdrop(pos + dir * 6.0) * 0.08 + backdrop(pos + dir.yx * 14.0) * 0.053333;
    }
    c = c + under * (1.0 - a);
    a = 1.0;
  }

  // The tint: a breath of light on clear glass, the accent on a chosen one.
  c = c * (1.0 - uTint.a) + uTint.rgb * uTint.a;
  a = a * (1.0 - uTint.a) + uTint.a;

  // Light laid over: [w] of white.
  float y = pos.y / max(uSize.y, 1.0);
  float glow = (1.0 - smoothstep(0.0, 0.55, y)) * mix(0.08, 0.14, uNight);
  c = c * (1.0 - glow) + glow;
  a = a * (1.0 - glow) + glow;

  // The gloss: a soft sheen across its upper left, where the light falls.
  vec2 hc = (p - vec2(-0.3 * halfSize.x, -0.55 * halfSize.y)) / max(halfSize * vec2(0.75, 0.38), vec2(1.0));
  float sheen = exp(-2.2 * dot(hc, hc)) * mix(0.26, 0.3, uNight);
  c = c * (1.0 - sheen) + sheen;
  a = a * (1.0 - sheen) + sheen;

  // A faint shade at its foot.
  float shade = smoothstep(0.7, 1.0, y) * mix(0.05, 0.0, uNight);
  c = c * (1.0 - shade);
  a = a * (1.0 - shade) + shade;

  // The rim light.
  vec2 light = normalize(vec2(-0.55, -0.83));
  float facing = dot(n, light);
  float lit = pow(max(facing, 0.0), 1.6) + 0.55 * pow(max(-facing, 0.0), 1.6);
  float edgeLine = 1.0 - smoothstep(0.0, 1.4, depth);
  // A glossy band inside the edge all the way round (the glass's thickness
  // catching light), strongest where it faces the light. By night the
  // line runs brighter round the whole silhouette (0.4 of full where it
  // faces away, against 0.22 by day) and the band is fuller.
  float gloss = (1.0 - smoothstep(0.0, 6.0, depth)) * mix(0.34, 0.42, uNight);
  float side = mix(0.22, 0.4, uNight);
  float rim = clamp((edgeLine * (side + (1.0 - side) * lit) + gloss * (0.3 + lit)) * mix(1.0, 1.1, uNight), 0.0, 1.0);
  c = c * (1.0 - rim) + rim;
  a = a * (1.0 - rim) + rim;

  // A press: light spreading from the finger.
  float reach = max(uSize.x, uSize.y) * 0.9;
  float press = uPress * 0.22 * (1.0 - smoothstep(0.0, reach, distance(pos, uTouch)));
  c = c * (1.0 - press) + press;
  a = a * (1.0 - press) + press;

  fragColor = vec4(clamp(c, 0.0, 1.0) * cover, clamp(a, 0.0, 1.0) * cover);
}
