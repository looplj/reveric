#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uDstRect;      // dst x, y, w, h in canvas pixels
uniform vec4 uSrcRect;      // l, t, w, h in normalized [0..1]
uniform float uThreshold;   // luminance threshold [0..1]
uniform float uIntensity;   // additive bloom gain [0..2.5]
uniform float uRadius;      // normalized blur radius [0.002..0.06]
uniform float uOpacity;
uniform sampler2D uTexture;

out vec4 fragColor;

vec4 sampleSrc(vec2 uv) {
  vec2 c = clamp(uv, vec2(0.0), vec2(1.0));
  vec2 texUv = uSrcRect.xy + c * uSrcRect.zw;
  return texture(uTexture, clamp(texUv, vec2(0.0005), vec2(0.9995)));
}

vec3 brightPass(vec3 premulRgb, float threshold) {
  float lum = dot(premulRgb, vec3(0.2126, 0.7152, 0.0722));
  float factor = smoothstep(threshold, threshold + 0.25, lum);
  return premulRgb * factor;
}

void main() {
  vec2 uv = (FlutterFragCoord().xy - uDstRect.xy) / max(uDstRect.zw, vec2(1.0));
  vec4 base = sampleSrc(uv);
  float aspect = uDstRect.z / max(uDstRect.w, 1.0);
  vec2 stepUv = vec2(uRadius / max(aspect, 0.25), uRadius);

  // 13-tap 2-ring radial bloom kernel
  vec3 glow = brightPass(base.rgb, uThreshold) * 0.20;
  for (int i = 0; i < 6; i++) {
    float a1 = float(i) * 1.04719755;
    float a2 = a1 + 0.52359878;
    vec2 d1 = vec2(cos(a1), sin(a1)) * stepUv * 0.55;
    vec2 d2 = vec2(cos(a2), sin(a2)) * stepUv;
    glow += brightPass(sampleSrc(uv + d1).rgb, uThreshold) * 0.085;
    glow += brightPass(sampleSrc(uv + d2).rgb, uThreshold) * 0.0483333;
  }

  vec3 added = glow * uIntensity;
  float glowA = clamp(max(added.r, max(added.g, added.b)), 0.0, 1.0);
  float outA = clamp(max(base.a, glowA), 0.0, 1.0) * uOpacity;
  vec3 outRgb = clamp(base.rgb + added, 0.0, 1.0) * uOpacity;
  fragColor = vec4(outRgb, outA);
}
