#version 460 core

layout(location = 0) in vec3 position;
layout(location = 1) in vec4 box;
layout(location = 2) in vec4 tint;
layout(location = 3) in vec4 xform;
uniform AtlasView {
  vec4 scale; // pixels to clip coordinates, inverse atlas dimensions
} view;
layout(location = 0) out vec2 uv;
layout(location = 1) out vec4 color;

void main() {
  vec2 local = vec2(position.x, position.z * 0.5 + 0.5) * box.zw;
  vec2 p = xform.xy * local.x + vec2(-xform.y, xform.x) * local.y + xform.zw;
  gl_Position = vec4(p * view.scale.xy + vec2(-1.0, 1.0), 0.0, 1.0);
  uv = (box.xy + local) * view.scale.zw;
  color = vec4(tint.rgb * tint.a, tint.a);
}
