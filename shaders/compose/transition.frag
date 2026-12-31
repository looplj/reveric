#include <flutter/runtime_effect.glsl>
precision highp float;

uniform vec4 uDstRect;
uniform vec4 uSrcRect;
uniform vec2 uCenter;
uniform vec2 uDirection;
uniform float uProgress;
uniform float uMode;
uniform float uIncoming;
uniform float uOpacity;
uniform sampler2D uTexture;
out vec4 fragColor;

#include "sample_src.glsl"

const float PI = 3.14159265;

#include "noise.glsl"

vec2 rotateBy(vec2 q, float a) {
  float c = cos(a), s = sin(a);
  return vec2(c*q.x - s*q.y, s*q.x + c*q.y);
}

// Reflect beyond the frame instead of stretching a single row of edge pixels.
vec4 reflected(vec2 uv) {
  return sampleSrc(1.0 - abs(mod(uv, 2.0) - 1.0));
}

// Orient either axis so the incoming edge is at x = 0.
vec2 orient(vec2 uv) {
  vec2 q = abs(uDirection.x) > 0.5 ? uv : uv.yx;
  return vec2(dot(uDirection, vec2(1)) < 0.0 ? 1.0-q.x : q.x, q.y);
}

vec4 orientedSample(vec2 q) {
  if (dot(uDirection, vec2(1)) < 0.0) { q.x = 1.0-q.x; }
  return sampleSrc(abs(uDirection.x) > 0.5 ? q : q.yx);
}

// IDs match transitionPresets in models/editing/transitions.dart.
const float mode_spin = 0.0;
const float mode_tunnel = 1.0;
const float mode_swirl = 2.0;
const float mode_ripple = 3.0;
const float mode_stretch = 4.0;
const float mode_cube = 5.0;
const float mode_flip = 6.0;
const float mode_split = 7.0;
const float mode_shutter = 8.0;
const float mode_lumaDissolve = 9.0;
const float mode_iris = 10.0;
const float mode_filmBurn = 11.0;
const float mode_inkSpread = 12.0;
const float mode_paperTear = 13.0;
const float mode_brushReveal = 14.0;
const float mode_particleDissolve = 15.0;

vec4 transitionPixel(vec2 uv) {
  float p = uProgress, peak = sin(PI*p);
  vec2 size = uDstRect.zw;
  vec2 aspect = size / min(size.x, size.y);
  vec2 delta = (uv-uCenter) * aspect;
  float r = length(delta);
  float radius = length(max(uCenter, 1.0-uCenter) * aspect);
  float dist = r / radius;
  float signDir = uDirection.x + uDirection.y;
  vec2 q = orient(uv);
  if (uMode == mode_spin) {
    float angle = signDir * (p-uIncoming) * PI;
    return reflected(uCenter + rotateBy(delta, angle) / (aspect * (1.0+0.45*peak)));
  }
  if (uMode == mode_tunnel) {
    float rim = p*1.16 - 0.08;
    float magnify = 1.0 + peak * (0.6 + 1.2 / (0.15+dist));
    vec4 col = reflected(uCenter + rotateBy(delta, peak*signDir*0.48) / (aspect*magnify));
    float reveal = 1.0-smoothstep(rim-0.075, rim+0.075, dist);
    col.rgb *= 1.0 - 0.48*peak*(1.0-reveal);
    return col * mix(1.0, reveal, uIncoming);
  }
  if (uMode == mode_swirl) {
    float angle = 5.0 * signDir * peak * pow(max(0.0, 1.0-dist), 2.0);
    return reflected(uCenter + rotateBy(delta, angle) / aspect);
  }
  if (uMode == mode_ripple) {
    float wave = sin(48.0*r - 18.0*p) * exp(-6.0*abs(dist-p));
    return reflected(uv + (uv-uCenter) * 0.065*peak*wave / max(r, 0.001));
  }
  if (uMode == mode_stretch) {
    vec2 axis = abs(uDirection);
    return sampleSrc(uCenter + (uv-uCenter) / (1.0 + axis * (3.0*peak*peak)));
  }
  if (uMode == mode_cube) { // perspective-correct each face around the shared edge
    float s = sin(p*PI*0.5), c = cos(p*PI*0.5);
    float seam = s/(s+c);
    if ((q.x < seam) != (uIncoming > 0.5)) { return vec4(0); }
    float span = mix(1.0-seam, seam, uIncoming);
    float side = abs(q.x-seam)/max(span, 0.00001);
    float depth = 1.0 - 0.38 * side * (1.0-span);
    float x = side * (1.0 - 0.38*(1.0-span)) / depth;
    q.x = mix(x, 1.0-x, uIncoming);
    q.y = (q.y-0.5) / depth + 0.5;
    if (abs(q.y-0.5) > 0.5) { return vec4(0,0,0,1); }
    vec4 col = orientedSample(q);
    col.rgb *= 1.0 - (1.0-span)*(0.28+0.22*side);
    return col;
  }
  if (uMode == mode_flip) {
    float width = abs(cos(PI*p));
    float x = (q.x-0.5) / max(width, 0.0001);
    float depth = 1.0 + 0.44*peak*x*(1.0-2.0*uIncoming);
    q = vec2(x, q.y-0.5) / max(depth, 0.01);
    if (max(abs(q.x), abs(q.y)) > 0.5 || width < 0.001) { return vec4(0,0,0,1); }
    vec4 col = orientedSample(q+0.5);
    col.rgb *= 0.4+0.6*width;
    return col;
  }
  if (uMode == mode_split) { // slide two halves apart
    if (abs(q.x-0.5) < 0.5*p) { return vec4(0); }
    return orientedSample(vec2(q.x-sign(q.x-0.5)*0.5*p, q.y));
  }
  if (uMode == mode_shutter) { // six blades
    float a = atan(delta.y, delta.x+0.000001) + p*PI*signDir;
    float blade = mod(a+PI/6.0, PI/3.0)-PI/6.0;
    float opening = abs(1.0-2.0*p);
    if (dist*cos(blade) < opening) { return sampleSrc(uv); }
    float shade = 0.025 + 0.085*(blade+PI/6.0)*dist;
    return vec4(shade, shade, shade*1.15, 1);
  }

  vec4 col = sampleSrc(uv);
  float edge = 0.0;
  float softness = 0.01;
  if (uMode == mode_lumaDissolve) { // bright areas arrive first
    float luma = dot(col.rgb, vec3(0.2126, 0.7152, 0.0722)) / max(col.a, 0.0001);
    edge = 1.16*p - 0.08 - (1.0-luma);
    softness = 0.08;
  } else if (uMode == mode_iris) {
    edge = p*1.02 - 0.01 - dist;
  } else if (uMode == mode_filmBurn) {
    edge = p*1.6 - 0.3 - q.x + 0.36*(grain(uv*aspect*4.0)-0.5);
    softness = 0.055;
    float heat = exp(-14.0*abs(edge))*peak;
    vec3 fire = vec3(1.0, 0.28+0.70*heat, 0.07+0.70*heat*heat);
    return mix(col*smoothstep(-softness, softness, edge), vec4(fire,1), min(1.0,1.6*heat));
  } else if (uMode == mode_inkSpread) {
    vec2 paper = uv*aspect;
    float ink = grain(paper*5.0 + noise2d(paper*9.0));
    edge = p*1.08 - 0.04 - dist + peak*0.52*(ink-0.5);
    softness = 0.03;
    col.rgb *= 0.58 + 0.42*smoothstep(0.0, 0.06, edge);
  } else if (uMode == mode_paperTear) {
    float tear = grain(vec2(3.17,q.y*12.0)) - 0.5;
    edge = p*1.26 - 0.13 - q.x + 0.17*tear;
    softness = 0.002;
    float fibers = 0.01 + 0.018*noise2d(uv*aspect*140.0);
    col.rgb = mix(vec3(1.0,0.96,0.88)*col.a, col.rgb, smoothstep(fibers, fibers+0.003, edge));
  } else if (uMode == mode_brushReveal) {
    float stroke = floor(q.y*7.0);
    float bristle = noise2d(vec2(q.y*380.0, q.x*3.0));
    edge = p*1.52 - 0.26 - q.x + 0.09*sin(q.y*22.0) +
           0.12*(bristle-0.5) + 0.16*(hashCell(vec2(stroke,2))-0.5);
    softness = 0.013;
  } else if (uMode == mode_particleDissolve) { // disperse and reassemble small image fragments
    vec2 grid = aspect*72.0;
    vec2 cell = floor(uv*grid);
    float t = hashCell(cell);
    float drift = peak*(1.0-smoothstep(0.0,0.3,abs(t-p)));
    vec2 scatter = vec2(hashCell(cell+7.0),hashCell(cell+31.0))-0.5;
    col = reflected(uv + (scatter+0.32*uDirection)*(uIncoming-0.5)*drift*0.42/aspect);
    edge = mix(1.0, p*1.04-0.02-t, uIncoming);
  }
  return col * smoothstep(-softness, softness, edge);
}

void main() {
  vec2 uv = (FlutterFragCoord().xy-uDstRect.xy)/uDstRect.zw;
  fragColor = transitionPixel(uv) * uOpacity;
}
