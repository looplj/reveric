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

#include "motion_blur.glsl"

void main() {
  vec2 uv = (FlutterFragCoord().xy - uDstRect.xy) / max(uDstRect.zw, vec2(1.0));
  fragColor = applyMotionBlur(uv);
}
