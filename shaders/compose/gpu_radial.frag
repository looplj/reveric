#version 460 core

uniform Params {
  vec4 srcRect;
  vec4 radial;
  vec4 flash;
} params;
uniform sampler2D uTexture;
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 fragColor;

#define uSrcRect params.srcRect
#define uCenter params.radial.xy
#define uStrength params.radial.z
#define uSpin params.radial.w
#define uFlash params.flash.x
#define uOpacity 1.0
#include "radial_blur.glsl"

void main() {
  fragColor = applyRadialBlur(uv);
}
