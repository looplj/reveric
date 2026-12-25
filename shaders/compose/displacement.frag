#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uDstRect;     // dst x, y, w, h in canvas pixels
uniform vec4 uSrcRect;     // l, t, w, h in normalized [0..1]
uniform vec2 uCenter;      // focal center in normalized [0..1]
uniform float uMode;       // 0 = shockwave ring, 1 = sine wave / heat haze
uniform float uRadius;     // shockwave radius [0..1.5]
uniform float uWidth;      // ring thickness or wave frequency
uniform float uStrength;   // displacement amplitude [0..0.15]
uniform float uPhase;      // wave phase / time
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
  vec2 disp = vec2(0.0);

  if (uMode < 0.5) {
    // Radial shockwave / ripple ring
    vec2 aspect = vec2(uDstRect.z / max(uDstRect.w, 1.0), 1.0);
    vec2 diff = (uv - uCenter) * aspect;
    float dist = length(diff);
    float band = (dist - uRadius) / max(uWidth, 0.005);
    float env = exp(-(band * band));
    vec2 dir = dist > 0.0001 ? normalize(diff) / aspect : vec2(0.0);
    disp = dir * sin(band * 3.14159265) * env * uStrength;
  } else {
    // Wave / heat haze distortion
    float freq = max(uWidth, 1.0);
    disp.x = sin(uv.y * freq + uPhase) * uStrength;
    disp.y = cos(uv.x * freq + uPhase * 0.7) * uStrength * 0.5;
  }

  vec4 tex = sampleSrc(uv + disp);
  fragColor = tex * uOpacity;
}
