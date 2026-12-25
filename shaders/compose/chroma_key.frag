#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uDstRect;      // dst x, y, w, h in canvas pixels
uniform vec4 uSrcRect;      // l, t, w, h in normalized [0..1]
uniform vec3 uKeyColor;     // target chroma color to key out (default green 0,1,0)
uniform float uSimilarity;  // color distance threshold [0.01..0.8]
uniform float uSmoothness;  // edge feather width [0.01..0.5]
uniform float uSpill;       // despill strength [0..1]
uniform float uOpacity;
uniform sampler2D uTexture;

out vec4 fragColor;

vec2 rgbToCbCr(vec3 c) {
  float cb = -0.168736 * c.r - 0.331264 * c.g + 0.5 * c.b;
  float cr =  0.5 * c.r - 0.418688 * c.g - 0.081312 * c.b;
  return vec2(cb, cr);
}

void main() {
  vec2 uv = (FlutterFragCoord().xy - uDstRect.xy) / max(uDstRect.zw, vec2(1.0));
  vec2 texUv = uSrcRect.xy + clamp(uv, vec2(0.0), vec2(1.0)) * uSrcRect.zw;
  vec4 tex = texture(uTexture, clamp(texUv, vec2(0.0005), vec2(0.9995)));
  vec3 rgb = tex.rgb;

  float dist = distance(rgbToCbCr(rgb), rgbToCbCr(uKeyColor));
  float alpha = smoothstep(uSimilarity, uSimilarity + max(uSmoothness, 0.005), dist);
  float finalAlpha = alpha * tex.a * uOpacity;

  // Suppress green/key spill along semi-transparent edges
  if (uSpill > 0.001) {
    float luma = dot(rgb, vec3(0.299, 0.587, 0.114));
    float spillMask = 1.0 - smoothstep(uSimilarity, uSimilarity + max(uSmoothness, 0.005) * 2.5, dist);
    rgb = mix(rgb, vec3(luma), spillMask * uSpill * 0.65);
  }

  fragColor = vec4(rgb * finalAlpha, finalAlpha);
}
