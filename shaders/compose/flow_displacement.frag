#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uDstRect;
uniform vec4 uSrcRect;
uniform float uScale;
uniform float uTime;
uniform float uSeed;
uniform float uStrength;
uniform float uOpacity;
uniform sampler2D uTexture;
out vec4 fragColor;

#include "noise.glsl"
#include "sample_src.glsl"

void main() {
  vec2 pixel = FlutterFragCoord().xy - uDstRect.xy;
  vec2 size = uDstRect.zw;
  vec2 p = fieldPoint(pixel, size, uScale, uSeed);
  vec2 drift = vec2(0.31, -0.43) * uTime;
  vec2 flow = vec2(noise2d(p + drift), noise2d(p + 37.0 - drift.yx)) * 2.0 - 1.0;
  vec2 displaced = pixel + flow * (uStrength * min(size.x, size.y));
  fragColor = sampleSrc(displaced / size) * uOpacity;
}
