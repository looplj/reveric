#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec2 uSize;
uniform vec3 uBaseColor;
uniform vec4 uGlow1; // x, y, falloff, strength
uniform vec3 uGlow1Color;
uniform vec4 uGlow2; // x, y, falloff, strength
uniform vec3 uGlow2Color;
uniform vec4 uGlow3; // x, y, falloff, strength
uniform vec3 uGlow3Color;
uniform float uGrain;
uniform float uSeed;

out vec4 fragColor;

float hash12(vec2 p) {
  vec3 p3 = fract(vec3(p.xyx) * 0.1031);
  p3 += dot(p3, p3.yzx + 33.33);
  return fract((p3.x + p3.y) * p3.z);
}

void main() {
  vec2 frag = FlutterFragCoord().xy;
  // Normalize each axis independently, then measure circular falloff in widths.
  vec2 uv = frag / uSize;
  vec2 aspect = uSize / uSize.x;
  vec3 col = uBaseColor;

  vec2 d1 = (uv - uGlow1.xy) * aspect;
  col += exp(-dot(d1, d1) * uGlow1.z) * uGlow1Color * uGlow1.w;

  vec2 d2 = (uv - uGlow2.xy) * aspect;
  col += exp(-dot(d2, d2) * uGlow2.z) * uGlow2Color * uGlow2.w;

  vec2 d3 = (uv - uGlow3.xy) * aspect;
  col += exp(-dot(d3, d3) * uGlow3.z) * uGlow3Color * uGlow3.w;

  if (uGrain > 0.0) {
    float n = (hash12(frag + uSeed) + hash12(frag * 1.37 + uSeed + 19.7) - 1.0) * uGrain;
    col += vec3(n);
  }

  fragColor = vec4(clamp(col, 0.0, 1.0), 1.0);
}
