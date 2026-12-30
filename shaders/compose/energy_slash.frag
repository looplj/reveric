#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec2 uSize;
uniform float uGlintX;      // normalized [ -0.1 .. 1.15 ]
uniform float uSlope;       // e.g. 0.244
uniform float uCenterY;     // normalized e.g. 0.492
uniform float uStrength;    // 0..1
uniform float uCut;         // 0..1 blade separation & bloom
uniform vec3 uHaloColor;    // e.g. (65, 151, 255) / 255
uniform vec3 uCoreColor;    // e.g. (250, 245, 234) / 255
uniform vec3 uFlashColor;   // e.g. (213, 227, 245) / 255

out vec4 fragColor;

void main() {
  vec2 frag = FlutterFragCoord().xy;
  // Work in 540x960 reference pixel units matching the exact math
  vec2 p = frag * (vec2(540.0, 960.0) / uSize);
  float cx = 270.0;
  float cy = uCenterY * 960.0;
  float glint = uGlintX * 540.0;

  // Convert the canvas slope into the reference space used by the beam.
  float d = p.y - cy + uSlope * (p.x - cx) * (uSize.x / uSize.y) * (960.0 / 540.0);
  float dx = p.x - glint;
  float g = exp(-((dx * dx) + (d * 1.35) * (d * 1.35)) / 2000.0) * uStrength;
  float trail = clamp((glint - p.x + 12.0) / 35.0, 0.0, 1.0);

  float halo = g * 0.88
    + exp(-abs(d) / (10.0 + uCut * 68.0)) * 0.44 * trail
    + exp(-abs(d) / (2.0 + uCut * 22.0)) * 0.70 * trail;
  float core = 1.45 * exp(-abs(d) / (1.0 + uCut * 15.0)) * trail
    + exp(-abs(d) / 4.0) * g;

  vec3 art = halo * uHaloColor
    + core * uCoreColor
    + (uCut * uCut) * uFlashColor;

  art = clamp(art, 0.0, 1.0);
  // Output premultiplied additive color (used with BlendMode.plus)
  fragColor = vec4(art, 1.0);
}
