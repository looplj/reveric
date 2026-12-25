#include "sample_src.glsl"

vec4 applyRadialBlur(vec2 uv) {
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
  return vec4(col, avg.a * uOpacity);
}
