#version 460 core

uniform sampler2D uImage;
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 fragColor;

void main() {
  fragColor = texture(uImage, uv);
}
