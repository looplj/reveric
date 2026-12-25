#include "sample_src.glsl"

vec4 applyMotionBlur(vec2 uv) {
  vec4 base = sampleSrc(uv);
  vec4 col = base;

  if (uBlurAmount > 0.001 && uBlurMix > 0.001) {
    vec2 dir = vec2(cos(uAngle), sin(uAngle)) * uBlurAmount;
    vec4 acc = vec4(0.0);
    // 13-tap box blur approximating directional smear
    for (int i = -6; i <= 6; i++) {
      float f = float(i) / 6.0;
      acc += sampleSrc(uv + dir * f * 0.5);
    }
    vec4 smear = acc / 13.0;
    col = mix(base, smear, clamp(uBlurMix, 0.0, 1.0));
  }

  vec3 rgb = clamp(col.rgb * uFlashAlpha + vec3(uFlashBeta) * col.a, 0.0, 1.0);

  if (uStreakStrength > 0.001) {
    float d = (uv.y - 0.40 - 0.29 * uv.x - uStreakOffset) / 0.135;
    float g = exp(-(d * d));
    rgb = clamp(rgb + uStreakColor * g * uStreakStrength * col.a, 0.0, 1.0);
  }

  return vec4(rgb * uOpacity, col.a * uOpacity);
}
