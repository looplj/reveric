#version 460 core

uniform Params {
  vec4 srcRect;
  vec4 motion;
  vec4 flashAndStreak;
  vec4 streakColor;
} params;
uniform sampler2D uTexture;
layout(location = 0) in vec2 uv;
layout(location = 0) out vec4 fragColor;

#define uSrcRect params.srcRect
#define uBlurAmount params.motion.x
#define uBlurMix params.motion.y
#define uAngle params.motion.z
#define uFlashAlpha params.motion.w
#define uFlashBeta params.flashAndStreak.x
#define uStreakStrength params.flashAndStreak.y
#define uStreakOffset params.flashAndStreak.z
#define uStreakColor params.streakColor.rgb
#define uOpacity 1.0
#include "motion_blur.glsl"

void main() {
  fragColor = applyMotionBlur(uv);
}
