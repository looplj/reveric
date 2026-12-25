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

vec3 sampleSrc(vec2 uv) {
  vec2 c = clamp(uv, vec2(0.0), vec2(1.0));
  vec2 texUv = uSrcRect.xy + c * uSrcRect.zw;
  return texture(uTexture, clamp(texUv, vec2(0.0005), vec2(0.9995))).rgb;
}

vec3 sCurve(vec3 c, float strength) {
  return clamp(c - strength * sin(c * 6.2831853), 0.0, 1.0);
}

void main() {
  vec2 uv = (FlutterFragCoord().xy - uDstRect.xy) / max(uDstRect.zw, vec2(1.0));
  vec3 center = sCurve(sampleSrc(uv), uSCurve);

  vec3 col = center;
  if (uSharpen > 0.001) {
    vec2 stepUv = (1.0 / max(uTexSize, vec2(1.0))) / max(uSrcRect.zw, vec2(0.001));
    vec3 blur = (
      sCurve(sampleSrc(uv + vec2(-stepUv.x, 0.0)), uSCurve) +
      sCurve(sampleSrc(uv + vec2( stepUv.x, 0.0)), uSCurve) +
      sCurve(sampleSrc(uv + vec2(0.0, -stepUv.y)), uSCurve) +
      sCurve(sampleSrc(uv + vec2(0.0,  stepUv.y)), uSCurve)
    ) * 0.25;
    col = clamp(center * (1.0 + uSharpen) - blur * uSharpen, 0.0, 1.0);
  }

  col = clamp(col * uContrast + vec3(uBrightness), 0.0, 1.0);

  if (uVignette > 0.001) {
    vec2 p = uv - 0.5;
    float vig = 1.0 - dot(p, p) * 2.2 * uVignette;
    col *= clamp(vig, 0.0, 1.0);
  }

  fragColor = vec4(col * uOpacity, uOpacity);
}
