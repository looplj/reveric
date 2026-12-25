#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uDstRect;    // dst x, y, w, h in canvas pixels
uniform vec4 uSrcRect;    // l, t, w, h in normalized [0..1]
uniform vec2 uTexSize;
uniform float uSCurve;    // e.g. 6.0 / 255.0
uniform float uSharpen;   // e.g. 0.14
uniform float uBrightness; // additive bias [0..1]
uniform float uContrast;   // multiplier, default 1.0
uniform float uVignette;   // 0..1
uniform float uOpacity;
uniform sampler2D uTexture;

out vec4 fragColor;

#include "film_grade.glsl"

void main() {
  vec2 uv = (FlutterFragCoord().xy - uDstRect.xy) / max(uDstRect.zw, vec2(1.0));
  fragColor = applyFilmGrade(uv);
}
