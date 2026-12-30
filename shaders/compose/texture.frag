#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uDstRect;
uniform float uMode;
uniform float uScale;
uniform float uTime;
uniform float uSeed;
uniform vec4 uLow;
uniform vec4 uHigh;
uniform float uOpacity;
out vec4 fragColor;

#include "noise.glsl"

float voronoi(vec2 p) {
  vec2 cell = floor(p), local = fract(p);
  float nearest = 1.0;
  for (int y = -1; y <= 1; y++) {
    for (int x = -1; x <= 1; x++) {
      vec2 offset = vec2(float(x), float(y));
      vec2 id = cell + offset;
      vec2 phase = vec2(hashCell(id), hashCell(id + 17.0)) * 6.2831853;
      vec2 site = 0.5 + 0.45 * sin(phase + uTime);
      vec2 d = offset + site - local;
      nearest = min(nearest, dot(d, d));
    }
  }
  return sqrt(nearest);
}

void main() {
  vec2 p = fieldPoint(FlutterFragCoord().xy - uDstRect.xy, uDstRect.zw, uScale, uSeed);
  float value;
  if (uMode < 0.5) {
    value = noise2d(p + vec2(0.3, -0.2) * uTime);
  } else if (uMode < 1.5) {
    value = grain(p + vec2(0.14, -0.21) * uTime);
  } else {
    value = voronoi(p);
  }
  fragColor = mix(uLow, uHigh, value) * uOpacity;
}
