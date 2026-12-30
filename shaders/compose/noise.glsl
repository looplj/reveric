// Fixed in composition space so seeking and scaled previews preserve the pattern.
float hashCell(vec2 cell) {
  vec3 v = fract(cell.xyx * vec3(0.1031, 0.1030, 0.0973));
  v += dot(v, v.yzx + 33.33);
  return fract((v.x + v.y) * v.z);
}

float noise2d(vec2 q) {
  vec2 i = floor(q), f = fract(q);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hashCell(i), hashCell(i + vec2(1, 0)), f.x),
             mix(hashCell(i + vec2(0, 1)), hashCell(i + vec2(1)), f.x), f.y);
}

float grain(vec2 q) {
  return noise2d(q) * 0.55 + noise2d(q * 2.6) * 0.28 +
         noise2d(q * 6.5) * 0.12 + noise2d(q * 18.0) * 0.05;
}

// Split the seed into two cell offsets so fractional coordinates keep their precision.
vec2 fieldPoint(vec2 pixel, vec2 size, float scale, float seed) {
  return pixel * (scale / min(size.x, size.y)) + vec2(mod(seed, 256.0), floor(seed / 256.0));
}
