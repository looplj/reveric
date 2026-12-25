#version 460 core

layout(location = 0) in vec4 color;
layout(location = 1) in vec4 segment;
layout(location = 2) in float rounded;
layout(location = 0) out vec4 fragColor;

void main() {
  float alpha = color.a;
  if (segment.w > 0.0) {
    // Impeller uses a one-pixel, luminance-adjusted edge for stroked lines.
    float r = rounded * segment.w;
    vec2 edge = abs(segment.xy) - segment.zw + r;
    float dist = length(max(edge, 0.0)) + min(max(edge.x, edge.y), 0.0) - r;
    float coverage = 1.0 - smoothstep(-0.5, 0.5, dist);
    float luma = dot(color.rgb, vec3(0.2126, 0.7152, 0.0722));
    alpha *= mix(1.0 - sqrt(1.0 - coverage), sqrt(coverage), luma);
  }
  fragColor = vec4(color.rgb * alpha, alpha);
}
