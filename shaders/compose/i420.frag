#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uSize;
uniform sampler2D uImage;
out vec4 fragColor;

#include "i420.glsl"

// For even sizes such as 854x480 the U and V rows do not align to RGBA.
// Use two luma rows per target row, and address the chroma as a byte stream.
float sampleByte(float index, float offset) {
  vec2 size = uSize.xy;
  float area = size.x * size.y;
  if (index < area) {
    float pos = index + offset;
    vec2 p = vec2(mod(pos, size.x), floor(pos / size.x)) + 0.5;
    return (16.0 + 219.0 * luma(p)) / 255.0;
  }
  float chromaIndex = (index - area) + offset;
  bool u = chromaIndex < area * 0.25;
  float pos = u ? chromaIndex : chromaIndex - area * 0.25;
  float width = size.x * 0.5;
  vec2 p = 2.0 * vec2(mod(pos, width), floor(pos / width)) + 0.5;
  vec3 weights = u ? vec3(-0.114572, -0.385428, 0.5) : vec3(0.5, -0.454153, -0.045847);
  return (128.0 + 224.0 * chroma(p, weights)) / 255.0;
}

void main() {
  vec2 dst = floor(FlutterFragCoord().xy);
  if (mod(uSize.x, 8.0) == 0.0 && mod(uSize.y, 4.0) == 0.0) {
    fragColor = packI420(dst);
  } else {
    float index = (dst.y * uSize.x * 0.5 + dst.x) * 4.0;
    fragColor = vec4(sampleByte(index,0.0), sampleByte(index,1.0),
                     sampleByte(index,2.0), sampleByte(index,3.0));
  }
}
