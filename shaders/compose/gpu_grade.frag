#version 460 core

uniform Params {
  vec4 srcRect;
  vec4 sizeAndCurve;
  vec4 grade;
} params;
uniform sampler2D uTexture;
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 fragColor;

#define uSrcRect params.srcRect
#define uTexSize params.sizeAndCurve.xy
#define uSCurve params.sizeAndCurve.z
#define uSharpen params.sizeAndCurve.w
#define uBrightness params.grade.x
#define uContrast params.grade.y
#define uVignette params.grade.z
#define uOpacity 1.0
#include "film_grade.glsl"

void main() {
  fragColor = applyFilmGrade(uv);
}
