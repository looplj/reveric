vec4 sampleSrc(vec2 uv) {
  vec2 c = clamp(uv, vec2(0.0), vec2(1.0));
  vec2 texUv = uSrcRect.xy + c * uSrcRect.zw;
  return texture(uTexture, clamp(texUv, vec2(0.0005), vec2(0.9995)));
}
