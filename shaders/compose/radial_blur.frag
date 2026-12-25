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

vec4 sampleSrc(vec2 uv) {
  vec2 c = clamp(uv, vec2(0.0), vec2(1.0));
  vec2 texUv = uSrcRect.xy + c * uSrcRect.zw;
  return texture(uTexture, clamp(texUv, vec2(0.0005), vec2(0.9995)));
}

void main() {
  vec2 uv = (FlutterFragCoord().xy - uDstRect.xy) / max(uDstRect.zw, vec2(1.0));
  vec2 delta = uv - uCenter;
  vec4 acc = vec4(0.0);

  if (uSpin < 0.5) {
    // 11-tap radial zoom blur
    for (int i = 0; i < 11; i++) {
      float f = (float(i) / 10.0) * uStrength;
      acc += sampleSrc(uCenter + delta * (1.0 - f));
    }
  } else {
    // 11-tap rotational spin blur
    for (int i = -5; i <= 5; i++) {
      float a = (float(i) / 5.0) * uStrength;
      float ca = cos(a);
      float sa = sin(a);
      vec2 rot = vec2(delta.x * ca - delta.y * sa, delta.x * sa + delta.y * ca);
      acc += sampleSrc(uCenter + rot);
    }
  }

  vec4 avg = acc / 11.0;
  vec3 col = clamp(avg.rgb + vec3(uFlash) * avg.a, 0.0, 1.0) * uOpacity;
  fragColor = vec4(col, avg.a * uOpacity);
}
