#version 460 core

layout(location = 0) in vec3 position;
layout(location = 1) in vec4 box;
layout(location = 2) in vec4 tint;
uniform ParticleView {
  vec4 scale; // pixels to clip coordinates, half pixel, stroke radius
  vec4 shape; // circle, rectangle, round cap, extended cap
} view;
layout(location = 0) out vec4 color;
layout(location = 1) out vec4 segment;
layout(location = 2) out float rounded;

void main() {
  vec2 p;
  float halfPixel = view.scale.z;
  color = tint;
  segment = vec4(0.0);
  rounded = 0.0;
  if (view.shape.x > 0.0) {
    p = box.xy + position.yz * max(box.z, halfPixel);
  } else if (view.shape.y > 0.0) {
    p = box.xy + box.zw * vec2(position.x, 0.5);
    p.y += position.z * max(box.w * 0.5, halfPixel);
    color.a *= min(1.0, box.w / (2.0 * halfPixel));
  } else {
    vec2 delta = box.zw - box.xy;
    float len = length(delta);
    vec2 axis = len > 0.0 ? delta / len : vec2(1.0, 0.0);
    float radius = max(view.scale.w, halfPixel);
    float halfLength = len * 0.5 + radius * view.shape.w;
    vec2 size = vec2(halfLength, radius);
    vec2 local = position.yz * (size + 2.0 * halfPixel);
    p = box.xy + delta * 0.5 + mat2(axis, vec2(-axis.y, axis.x)) * local;
    segment = vec4(local, size) / (2.0 * halfPixel);
    rounded = view.shape.z;
    if (view.scale.w > 0.0) {
      color.a *= min(1.0, view.scale.w / halfPixel);
    }
    if (halfLength == 0.0) {
      color.a = 0.0;
    }
  }
  gl_Position = vec4(p * view.scale.xy + vec2(-1.0, 1.0), 0.0, 1.0);
}
