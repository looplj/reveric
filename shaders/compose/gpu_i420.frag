#version 460 core

// Pack BT.709 limited-range Y, U and V planes into consecutive byte groups.
// A render-target row holds one Y row or two half-width chroma rows.
uniform Params { vec4 size; } params;
uniform sampler2D uImage;
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 fragColor;

#define uSize params.size
#include "i420.glsl"

void main() {
  fragColor = packI420(floor(uv * params.size.xy * vec2(0.25, 1.5)));
}
