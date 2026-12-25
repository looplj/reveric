#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uDstRect;     // dst x, y, w, h in canvas pixels
uniform vec4 uSrcRect;     // l, t, w, h in normalized [0..1]
uniform vec2 uCenter;      // focal center in normalized [0..1]
uniform float uStrength;   // zoom or spin blur amount [0..0.3]
uniform float uSpin;       // 0 = radial zoom burst, 1 = rotational spin
uniform float uFlash;      // optional additive white bloom [0..1]
uniform float uOpacity;
uniform sampler2D uTexture;

out vec4 fragColor;

#include "radial_blur.glsl"

void main() {
  vec2 uv = (FlutterFragCoord().xy - uDstRect.xy) / max(uDstRect.zw, vec2(1.0));
  fragColor = applyRadialBlur(uv);
}
