float luma(vec2 p) {
  return dot(texture(uImage, p / uSize.xy).rgb, vec3(0.2126, 0.7152, 0.0722));
}

float chroma(vec2 p, vec3 weights) {
  vec2 d = uSize.zw;
  vec2 q = p * d;
  vec3 sum = texture(uImage, q).rgb + texture(uImage, q + vec2(d.x, 0.0)).rgb
      + texture(uImage, q + vec2(0.0, d.y)).rgb + texture(uImage, q + d).rgb;
  return dot(sum * 0.25, weights);
}

vec4 packI420(vec2 dst) {
  vec2 size = uSize.xy;
  if (dst.y < size.y) {
    vec2 p = vec2(dst.x * 4.0, dst.y) + 0.5;
    return (16.0 + 219.0 * vec4(luma(p), luma(p + vec2(1,0)),
        luma(p + vec2(2,0)), luma(p + vec2(3,0)))) / 255.0;
  } else {
    float row = dst.y - size.y;
    bool u = row < size.y * 0.25;
    float x = dst.x * 8.0;
    float y = (u ? row : row - size.y * 0.25) * 4.0;
    vec2 p = (x >= size.x ? vec2(x - size.x, y + 2.0) : vec2(x, y)) + 0.5;
    vec3 weights = u ? vec3(-0.114572, -0.385428, 0.5) : vec3(0.5, -0.454153, -0.045847);
    return (128.0 + 224.0 * vec4(chroma(p, weights), chroma(p + vec2(2,0), weights),
        chroma(p + vec2(4,0), weights), chroma(p + vec2(6,0), weights))) / 255.0;
  }
}
