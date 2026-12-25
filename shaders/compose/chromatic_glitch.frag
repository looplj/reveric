#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uDstRect;
uniform vec4 uSrcRect;
uniform float uShift;      // chromatic shift in normalized coords
uniform float uGlitch;     // horizontal slice jitter 0..1
uniform float uTime;
uniform float uOpacity;
uniform sampler2D uTexture;

out vec4 fragColor;

float hash11(float p) {
  p = fract(p * 0.1031);
  p *= p + 33.33;
  p *= p + p;
  return fract(p);
}

vec4 sampleSrc(vec2 uv) {
  vec2 c = clamp(uv, vec2(0.0), vec2(1.0));
  vec2 texUv = uSrcRect.xy + c * uSrcRect.zw;
  return texture(uTexture, clamp(texUv, vec2(0.0005), vec2(0.9995)));
}

void main() {
  vec2 uv = (FlutterFragCoord().xy - uDstRect.xy) / max(uDstRect.zw, vec2(1.0));
  if (uGlitch > 0.001) {
    float band = floor(uv.y * 28.0);
    float rnd = hash11(band + floor(uTime * 24.0) * 13.7);
    if (rnd > 1.0 - uGlitch * 0.45) {
      uv.x += (hash11(band * 3.1 + uTime) - 0.5) * uGlitch * 0.12;
    }
  }
  vec4 sr = sampleSrc(uv + vec2(uShift, 0.0));
  vec4 sg = sampleSrc(uv);
  vec4 sb = sampleSrc(uv - vec2(uShift, 0.0));
  float a = max(sr.a, max(sg.a, sb.a)) * uOpacity;
  fragColor = vec4(vec3(sr.r, sg.g, sb.b) * uOpacity, a);
}
