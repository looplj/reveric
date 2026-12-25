#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uDstRect;    // dst x, y, w, h in canvas pixels
uniform vec4 uSrcRect;    // l, t, w, h in normalized [0..1]
uniform float uGain;      // e.g. 17.0 or 23.0
uniform vec3 uLift;       // optional RGB lift e.g. (10/255, 10/255, 16/255)
uniform float uOpacity;
uniform float uMode;      // 0 = maxRGB * gain, 1 = luma * gain
uniform sampler2D uTexture;

out vec4 fragColor;

void main() {
  vec2 uv = (FlutterFragCoord().xy - uDstRect.xy) / max(uDstRect.zw, vec2(1.0));
  vec2 texUv = uSrcRect.xy + clamp(uv, vec2(0.0), vec2(1.0)) * uSrcRect.zw;
  vec3 rgb = texture(uTexture, clamp(texUv, vec2(0.0005), vec2(0.9995))).rgb;

  float key = uMode < 0.5
    ? max(rgb.r, max(rgb.g, rgb.b))
    : dot(rgb, vec3(0.299, 0.587, 0.114));
  float a = clamp(key * uGain, 0.0, 1.0) * uOpacity;
  vec3 col = clamp(rgb + uLift, 0.0, 1.0);
  fragColor = vec4(col * a, a);
}
