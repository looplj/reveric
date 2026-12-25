#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uDstRect;      // dst x, y, w, h in canvas pixels
uniform vec4 uSrcRect;      // l, t, w, h in normalized [0..1]
uniform float uBlurAmount;  // normalized blur width (0..0.25)
uniform float uBlurMix;     // 0..1 blend of blurred smear
uniform float uAngle;       // blur direction in radians (0 = horizontal)
uniform float uFlashAlpha;  // exposure multiplier (1.0 = normal)
uniform float uFlashBeta;   // additive flash (0..1)
uniform float uStreakStrength; // 0..1 diagonal white flight streak
uniform float uStreakOffset;   // vertical shift of diagonal streak
uniform vec3 uStreakColor;
uniform float uOpacity;
uniform sampler2D uTexture;

out vec4 fragColor;

vec4 sampleSrc(vec2 uv) {
  vec2 c = clamp(uv, vec2(0.0), vec2(1.0));
  vec2 texUv = uSrcRect.xy + c * uSrcRect.zw;
  return texture(uTexture, clamp(texUv, vec2(0.0005), vec2(0.9995)));
}

void main() {
  vec2 uv = (FlutterFragCoord().xy - uDstRect.xy) / max(uDstRect.zw, vec2(1.0));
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

  fragColor = vec4(rgb * uOpacity, col.a * uOpacity);
}
