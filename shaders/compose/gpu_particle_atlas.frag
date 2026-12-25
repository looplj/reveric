#version 460 core

uniform sampler2D uAtlas;
layout(location = 0) in vec2 uv;
layout(location = 1) in vec4 color;
layout(location = 0) out vec4 fragColor;

void main() {
  fragColor = texture(uAtlas, uv) * color;
}
