// 职责: 提供 Run compose spec 的按主题内置语法与 API 规范文本（覆盖 Layer 1 正交原语与 Layer 2 JS 标准库）。
// 关联文件:
//   lib/shared/services/compose/prelude.dart
//   lib/shared/services/compose/motion.dart
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/ai/compose_run_command_handler.dart

/// 查询代码合成引擎（Run compose）的内置规范。
Map<String, dynamic> composeSpec(String? topic) {
  final key = (topic == null || topic.trim().isEmpty) ? 'core' : topic.trim();
  final doc = _topics[key];
  if (doc == null) {
    throw FormatException(
      'Unknown compose spec topic "$key". Available: ${_topics.keys.join(', ')}.',
    );
  }
  return {
    'ok': true,
    'topic': key,
    'available_topics': _topics.keys.toList(growable: false),
    'spec': doc,
  };
}

const _topics = <String, String>{
  'core': '''# Reveric Compose JS Specification (Core)

A compose script is a self-contained JavaScript program executed inside Reveric's sandboxed QuickJS runtime.
Architecture is strictly two-layered:
- **Layer 1 (`ctx.*`)**: Orthogonal GPU canvas primitives (transforms, SVG paths, gradients, masks, rich text, media, composable post-process shader chains, particles, vertices).
- **Layer 2 (`std.*`, `Sequence`, `spring`, `interpolate`, `mat4`, `colorMatrix`)**: Pure-JS motion-graphics standard library built on top of Layer 1.

Export a composition via `compose({ config, renderFrame, renderAudio })`:

```js
compose({
  config: {
    width: 1080,
    height: 1920,
    fps: 48,              // 12..60
    durationFrames: 480,  // 1..3600
    sources: {
      phone: { asset_id: "ast_..." },      // or { path: "relative/or/authorized.mp4" }
      film:  { asset_id: "ast_..." },
      bgm:   { asset_id: "ast_..." },
    },
  },
  renderFrame(ctx, frame, t) {
    // ctx.frame, ctx.fps, ctx.t, ctx.width, ctx.height, ctx.durationFrames are available.
    // Use ctx.sequence(from, durationInFrames, (localFrame, localT, progress) => { ... }) for scenes.
  },
  renderAudio(audio) {
    // Optional: schedule source audio clips, speed ramps, synth SFX and limiter.
  },
});
```

Frame callbacks must be synchronous and deterministic. Use frame/t or seeded rng, never mutable counters. Uncached source metadata or text layout can restart the current frame. Plan static curves outside renderFrame.
- For multi-track animation, path following, shape morphs, repeaters, particles or a perspective camera, read `Run compose spec` with topic `motion`.
- Use `Run compose inspect` with source or compose_id to check rendered thumbnails and mixed audio. Defaults to up to 16 evenly spaced frames. Specify frames or all_frames:true for exact coverage. Warnings are heuristic. Use review_frames with Run compose frames to check transition boundaries visually before patching.
- Use `Run compose validate` with `frames` or `all_frames:true` to check a draft before saving. Validation checks frame plans and audio, not rendered pixels.
- `patch` applies unique, non-overlapping `edits:[{old_text,new_text}]` against `compose_id` + `expected_revision`. `preview` accepts `start_sec` and `end_sec` on the original timeline.

Limits:
- Source size <= 256 KiB; width/height even integers in 160..3840; fps in 12..60; durationFrames in 1..3600; <= 1024 draw ops/frame.
- No network, filesystem, or DOM access inside the script.
- Use `Run compose spec` with `topic` = `drawing`, `stdlib`, `motion`, `shaders`, `audio`, or `examples`.
''',
  'drawing': '''# Layer 1 Drawing Primitives (`ctx`)

All coordinates are in logical output canvas pixels (origin top-left).
`rect` is `[x, y, width, height]`. Color is `#RGB`, `#RRGGBB`, `#AARRGGBB`, `rgb(r,g,b)`, or `rgba(r,g,b,a)`.

## State & 2D/2.5D Transform Stack
- `ctx.clear(color)`
- `ctx.save()`, `ctx.restore()`
- `ctx.translate(dx, dy)`
- `ctx.rotate(angleRad, cx?, cy?)`
- `ctx.scale(sx, sy?, cx?, cy?)`
- `ctx.skew(sx, sy)`
- `ctx.transform(matrix16)` — 16-element column-major 4×4 matrix (pair with `mat4.perspective` / `mat4.rotateY` for 3D flips)

## Clipping & Offscreen Compositing
- `ctx.clipRect(rect)`
- `ctx.clipRRect(rect, radiusOrRadii)` — `radius` number or `[tl, tr, br, bl]`
- `ctx.clipPath(svgPathOrCommands, { fillType: 'nonZero'|'evenOdd' })`
- `ctx.saveLayer({ rect?, opacity?, blendMode?, blur?, colorMatrix?, effects? })`
  - Supports Porter-Duff alpha matte blend modes (`dstIn`, `srcIn`, `dstOut`, `srcOut`, `srcATop`, `dstOver`, `xor`, `plus`, `screen`, `multiply`, `overlay`, `softLight`, `hardLight`, `difference`, `lighten`, `darken`).
  - Passing `effects: [...]` applies any GPU post-process shader chain to the entire layer group!

## Unified Paint Options (shared by shapes & paths)
`{ style: 'fill'|'stroke', color, gradient, opacity, blendMode, blur, blurStyle, shadow: { color, blur, dx, dy }, colorMatrix, strokeWidth, strokeCap, strokeJoin }`
- `gradient`:
  - `{ type: 'linear', from: [x0,y0], to: [x1,y1], colors: [...], stops?: [...], units?: 'userSpace'|'bounds' }`
  - `{ type: 'radial', center: [cx,cy], radius: r, colors: [...], stops?: [...], units?: 'userSpace'|'bounds' }`
  - `{ type: 'sweep', center: [cx,cy], startAngle, endAngle, colors: [...], stops?: [...], units?: 'userSpace'|'bounds' }`

## Grouping and cameras
- `ctx.layer({position:[x,y],anchor:[ax,ay],scale,rotation,mask,inverseMask,opacity,blur,colorMatrix,blendMode,effects}, c => {...})` automatically restores state. All options optional. Scale is a number or [sx,sy], rotation radians, anchor in local pixels, position in parent pixels. Masks are SVG paths in the local space.
- `ctx.camera({focus:[x,y],zoom,rotation,center}, draw)` puts the focus point at center (default canvas center). Animate focus to follow a subject.
- `ctx.staticLayer('name', draw)` rasterizes an immutable, isolated, transparent full-canvas layer. Reuses its texture across frames of this render, with LRU eviction (32 entries, 48 MiB mobile / 128 MiB desktop). Keep content within the canvas and use a distinct key for each variant. Animate the enclosing layer. Example: `ctx.staticLayer('paper', c => c.fillRect([0,0,c.width,c.height], '#EFEAE1'))`.
- `ctx.cached('name', draw)` replays static drawing instructions (32 groups per session). Keep all inputs immutable. Include changing inputs in the key or animate the enclosing layer.

## Shapes, SVG Paths & Batch GPU Primitives
- `ctx.drawRect(rect, opts)` / `ctx.fillRect(rect, color, opts)` / `ctx.strokeRect(rect, color, strokeWidth, opts)`
- `ctx.drawRRect(rect, radiusOrRadii, opts)` / `ctx.fillRRect(rect, radiusOrRadii, color, opts)` / `ctx.strokeRRect(rect, radiusOrRadii, color, strokeWidth, opts)`
- `ctx.drawOval(cx, cy, rx, ry, opts)` / `ctx.fillOval(cx, cy, rx, ry, color, opts)` / `ctx.strokeOval(cx, cy, rx, ry, color, strokeWidth, opts)`
- `ctx.drawLine(x1, y1, x2, y2, color, strokeWidth, opts)`
- `ctx.drawPath(svgPathStringOrCommands, { trimStart, trimEnd, fillType, ...paintOpts })`
  - Full SVG path grammar `M/m/L/l/H/h/V/v/Q/q/T/t/C/c/S/s/A/a/Z/z` + `trimStart`/`trimEnd` (0..1) for path draw-on animations!
- `ctx.drawParticles({ kind: 'circle'|'line'|'rect', items: Float32Array, stride, color?, opacity?, strokeWidth?, blendMode?, blur? })`
  - Pack up to 4096 particles into a flat `Float32Array`. Set `stride` to 3 for circles (x, y, r) or 4 for lines (x1, y1, x2, y2) and rectangles (x, y, w, h). Append RGBA values in 0..1 to each record for stride 7 or 8.
  - `ctx.drawParticles({ kind: 'circle', items: new Float32Array([10,20,3, 40,50,6]), stride: 3 })` draws two circles.
- `ctx.drawVertices({ mode: 'triangles'|'triangleStrip'|'triangleFan', positions: [x0,y0,...], colors?: [...], indices?: [...], color?, gradient?, opacity?, blendMode? })`
  - Mesh positions are flat XY pairs (3..65536 vertices). Use Float32Array for coordinates, Uint16Array for indices, Uint32Array for ARGB colors.
- `ctx.drawAtlas(imageKey, {rects, transforms, colors?, opacity?, blendMode?})`: up to 4096 sprites, flat [x,y,width,height,...] source rectangles and [scale*cos(a),scale*sin(a),tx,ty,...] transforms; optional one ARGB tint per sprite. Same typed arrays as meshes.

## Rich Text
- `ctx.drawText(textOrSpans, { x, y, maxWidth, maxLines, ellipsis, fontSize, fontFamily, weight, italic, color, gradient, strokeColor, strokeGradient, strokeWidth, shadow, align, anchorX, anchorY, maxChars, lineHeight, letterSpacing, opacity, blendMode, blur, colorMatrix })`
  - `textOrSpans` can be a `String` OR an array of rich spans: `[{ text, color?, fontSize?, weight?, fontFamily?, italic?, letterSpacing?, backgroundColor? }, ...]`.
  - Use `gradient: { ..., units: 'bounds' }` to align gradients directly to the measured text box!

- `const box = ctx.layoutText(text, opts)` uses drawText font, alignment and wrapping options on a plain string (up to 4096 UTF-16 units). Returns width, height, lines, truncated, glyphs, `caretAt(i)` → [x,y,height], `boundsOf(start,end)` → [x,y,w,h]. Coordinates relative to paragraph top left; UTF-16 indices, end exclusive. Reuse a style and measure whole lines together.
  - Each frame can use up to 64 distinct text and options combinations, including measurements made by `std.*` components. Repeated measurements of the same combination count once.

## Media & Procedural Shaders
- `const src = ctx.source('phone')` exposes width, height, fps, duration (seconds), isImage. `src.at(sec)` or `src.freeze(sec)` samples a fixed frame. `.crop(x,y,w,h)` uses absolute source pixels.
- `ctx.draw(src.at(19).crop(46,354,760,424), {center:[540,960], width:938, radius:32})` derives the missing dimension from the crop aspect ratio and returns the destination rectangle. Alternatively supply dstRect; fit is stretch, contain, or cover. For cover, animate focus:[u,v] in normalized crop coordinates to reframe. Supports normal media paint options.
- `ctx.drawVideo(sourceKey, timeSec, { srcRect, dstRect, radius, opacity, blendMode, blur, colorMatrix, border: { color, width }, effects: [...] })`
- `ctx.drawImage(sourceKey, { srcRect, dstRect, radius, opacity, blendMode, blur, colorMatrix, border, effects })`
- `ctx.drawShader(shaderName, { rect?, opacity?, blendMode?, params: {...} })`
''',
  'stdlib': '''# Layer 2 Pure-JS Standard Library (`std.*`)

Built on Layer 1 primitives. See `motion` for `std.motion`, `std.motionPath`, `std.shape`, `std.morph`, `std.drawShape`, `std.repeat`, `std.emitter` and `std.camera3D`.

- `Sequence(ctx, { from, durationInFrames }, (localFrame, localT, progress) => ...)` / `ctx.sequence(from, durationInFrames, fn)`
- `std.animatedText(ctx, textOrSpans, options)` lays out rich text as one paragraph. Returns {count, width, height, fontSize, truncated}. Coordinates x/y, anchors, maxWidth, align, font, stroke, shadow and color follow drawText. Use safeMargin (px), maxHeight, maxLines, autoFit:true and minFontSize to constrain the paragraph. With a margin, x/y default to the margin.
  - split: 'grapheme' (default), 'word' or 'line'. Spaces do not consume cues. from, stagger (default 2) and durationInFrames (default 12) are frames. timestamps overrides start times by unit in absolute seconds. keywords is a string array, highlightColor sets the tint. Animate sheenProgress from 0 to 1.
  - enter uses [start,end] pairs for x/y offsets, opacity, rotation (radians), scale and blur. easing is 'linear', 'spring' (optional config) or cubic ease-out by default.
  - `std.animatedText(ctx, 'First light', {split:'word',timestamps:[0.2,0.6],safeMargin:50,autoFit:true,enter:{y:[36,0],scale:[0.8,1],blur:[8,0],easing:'spring'}})`
- `std.transition(ctx,{from:drawA,to:drawB,progress:p,type:'whipPan',direction:'left',motionBlur:0.8})` isolates scene callbacks (ctx,easedProgress). Use Sequence progress. At 0 only from runs, at 1 only to runs. Draw complete scenes, including their backgrounds. A hidden scene can be skipped.
  - Basics: fade (default), push, whipPan, wipe, mask (supply mask SVG path or (progress,ctx)=>path), zoom, matchZoom, glitch, lightLeak (color), defocus (blur).
  - Cuts and camera: flashWhite, flashBlack, dipColor (required hex color), zoomIn, zoomOut, spin, radialBlur, impact, lumaDissolve (bright incoming areas first), rgbSplit.
  - Optical and geometric: tunnel, swirl, ripple, stretch, cube, flip, split, iris, filmBurn, shutter. Textures: inkSpread, paperTear, brushReveal, particleDissolve.
  - direction left/right/up/down controls travel or rotation sense. For split and stretch it selects the axis. focus:[x,y] is in canvas pixels, default center. Use zoom for the scale factor and toFocus for the incoming zoom pivot.
  - easing accepts linear (default), smooth, easeInOutExpo, hold, spring, [x1,y1,x2,y2] or a function. Eased progress clamps to 0..1. Combine any preset with effects:{motionBlur,radialBlur,rgbSplit,flash,shake}. Each intensity is 0..1, peaks at the cut and vanishes at both endpoints. For impact, radialBlur and rgbSplit, explicit values override the corresponding built-in accents. Schedule sound once in renderAudio.

```js
compose({
  config:{width:1080,height:1920,fps:24,durationFrames:25},
  renderFrame(ctx,f){
    std.transition(ctx,{
      type:'zoomIn', progress:f/24, easing:'easeInOutExpo', focus:[540,860],
      effects:{motionBlur:0.8,radialBlur:0.5,rgbSplit:0.15,flash:0.3,shake:0.2},
      from:c=>{ c.clear('#151b29'); c.fillOval(540,860,140,140,'#fa6'); },
      to:c=>{ c.clear('#fa6'); c.fillRect([420,740,240,240],'#151b29'); }
    });
  },
  renderAudio(audio){
    audio.addSweep(0.25,0.5,{gain:0.12});
    audio.addSubImpact(12/24,{gain:0.25});
  }
});
```
- `const hit=ctx.beat('song')` analyzes a declared audio source once per session. Use hit.pulse for zoom or particles, hit.index for cuts. See audio for timing.
- `std.ambientBg(ctx, { base, glows: [{ x, y, falloff, strength, color }], grain, seed })`
- `std.glow(ctx, cx, cy, w, h, { radius, blur, color, opacity, blendMode })`
- `std.rimLight(ctx, rect, radius, { centerX, spread, color, width, opacity })`
- `std.tapRipple(ctx, cx, cy, progress, { minRadius, maxRadius, fillColor, strokeColor, strokeWidth })`
- `std.splitTitle(ctx, text, { cx, cy, fontSize, fontFamily, weight, color, strokeWidth, slope, splitOffset, sheenProgress, sheenStrength, shadowStrength, shadowColor, opacity })`
  - shadowStrength is a number in 0..1. shadowColor is #RRGGBB.
- `std.energySlash(ctx, { glintX, slope, centerY, strength, cut, haloColor, coreColor, flashColor, seed, sparkTime, sparkCount, sparkColor })`
- `std.typewriter(ctx, lines, charCount, { x, y, fontSize, lineStep, weight, color, colors, showCursor, cursorColor, cursorGap })`
- `std.cameraShake(ctx, frame, { intensity, decay, rotation, seed }, fn)`
- `std.progressRing(ctx, cx, cy, radius, progress, { strokeWidth, color, gradient, trackColor, label, fontSize })`
- `std.cardFlip3D(ctx, cx, cy, progress, renderFront, renderBack, { perspective })`
- `std.karaokeText(ctx, text, progress, { x, y, fontSize, baseColor, activeColor, weight, anchorX, anchorY })`
- `std.barChart(ctx, rect, [{ label, value, color }], progress, { gap, radius, stagger, maxValue })`
- `std.calloutZoom(ctx, sourceKey, timeSec, { srcRect, dstRect, radius, border, shadow, effects })`
''',
  'motion': '''# Animation, motion graphics, particles and cameras

Compile tracks, paths, morphs and emitters once outside renderFrame. Sample by frame or seconds, even for a single still. Coordinates are canvas pixels. Angles are radians except vertical camera fov (degrees).

## Multi-track animation
- `const sample = std.motion(tracks, {durationInFrames, from:0, iterations:1, alternate:false, easing:'linear'})`. Call `sample(frame)` for a named object of interpolated values. Each cycle includes both endpoints over durationInFrames (integer >= 2). Clamp before and after playback. Alternate reverses every other cycle.
- Each named track has at least two increasing `[progress,value,easing?]` keys. Progress is 0..1 within the cycle. Values in one track must be all numbers, equal-length numeric vectors, or hex colors (#RGB, #RRGGBB, #AARRGGBB). The optional easing applies from that key to the next. Use linear, hold, smooth, spring, easeInOutExpo, a CSS cubic Bézier [x1,y1,x2,y2] or a function such as easeOutCubic. Vector tracks can animate position, scale, orbit and rotation.
- `const path=std.motionPath([[x,y],...], {cubic:false,closed:false})`. Supply 2..1024 points. For connected cubic Béziers supply one start followed by triples of control1, control2, end. Read path.length and `path.at(progress)` for {position,rotation} by approximate arc length. Pass the result to ctx.layer to orient to the tangent.

## Vector graphics
- `std.shape(type,{center:[0,0],radius:50,...})` returns XY points. polygon and star accept sides and rotation, star also innerRadius. ellipse uses radius and ry. wave uses radius as amplitude, plus width, cycles, phase and samples.
- `const outline=std.morph(pointsA,pointsB,{samples:96,closed:true})` resamples two point lists by length. Use the same winding and starting landmark. `outline(progress)` returns interpolated points. Up to 1024 samples.
- `std.drawShape(ctx,points,{closed:true,...paint})` supports drawPath paint and trimStart/trimEnd. Use closed:false for waves and open outlines.
- `std.repeat(ctx,{count,origin,step,columns,from,stagger,radius,angle,sweep,orient}, (c,index,localFrame,localT)=>{})`. Linear copies use step:[dx,dy], grids add columns. For a ring set radius and optional sweep (default 2π), orient:true rotates each copy outward. from and stagger are in frames. Each copy saves and restores transforms. Count 1..256, subject to the 1024 ops/frame total.

## Particle emitter
- `const sparks=std.emitter(options)`. Call `sparks(ctx,seconds=ctx.t)` to draw one packed batch and return its live count. Use localT for sequence-relative timing. Birth positions and forces are deterministic on seeks.
- burst particles appear at startSec. rate particles/second start there too and stop before durationSec elapses. Default rate 60, or 0 with a burst. life (seconds) and speed (pixels/s) accept a number or [min,max]. Limit burst + ceil(rate × min(durationSec, maximum life)) to 4096.
- origin is [x,y] (default canvas center) or a function of birth seconds. area:[width,height] scatters around origin. angle is launch direction, spread is the full cone angle, acceleration:[ax,ay] is in pixels/s², drag is linear damping per second. Use a fixed unsigned 32-bit seed.
- kind: circle, rect or line. size:[start,end] animates radius or half-side, alpha:[start,end] controls opacity. color and endColor are hex. Lines use trailSec and strokeWidth. blur and blendMode are optional.

## Perspective camera
- In renderFrame call `const cam=std.camera3D(ctx,{position,target,up,roll,fov,near,far})`. Default camera looks at the canvas center, +x right, +y down, +z toward the camera. Default z=0 preserves canvas coordinates. Vertical fov defaults to 50 degrees, near/far to 1/1000000 pixels. `orbit:[yaw,pitch,distance]` replaces position and revolves around target. Avoid an up vector parallel to the sightline.
- `cam.project([x,y,z])` returns {x,y,depth,scale} or null outside near/far. `cam.draw([{size:[w,h],position:[x,y,z],anchor:[ax,ay],rotation:[rx,ry,rz],scale,billboard,draw(c,index){...}},...])` clips planes to their local rectangles and depth range, then draws far to near by center depth. Each callback uses local 2D pixels. Anchor defaults to plane center, billboard:true faces the camera. Up to 256 planes within the op budget. Intersecting planes have no per-pixel depth test.

```js
const keys=std.motion({p:[[0,0],[1,1]], yaw:[[0,-0.4],[1,0.4]]},
  {durationInFrames:72,easing:[0.42,0,0.58,1]});
const path=std.motionPath([[50,180],[180,40],[460,320],[590,180]],{cubic:true});
const outline=std.morph(std.shape('polygon',{sides:6}),std.shape('star',{sides:6}));
const sparks=std.emitter({rate:60,life:0.6,seed:7,speed:[12,45],color:'#FFD277',
  origin:t=>path.at(keys(t*24).p).position});
compose({
  config:{width:640,height:360,fps:24,durationFrames:72},
  renderFrame(ctx,f){
    ctx.clear('#101528');
    const {p,yaw}=keys(f);
    const cam=std.camera3D(ctx,{orbit:[yaw,0.12,430]});
    cam.draw([{size:[420,160],position:[320,180,-80],
      draw:c=>c.fillRRect([0,0,420,160],24,'#233B69')}]);
    sparks(ctx);
    ctx.layer(path.at(p),c=>std.drawShape(c,outline(p),{color:'#FFD277'}));
  }
});
```

## Math, easing, spring physics, splines and matrices

Built-in globals (no imports needed):
- `clamp(x, lo=0, hi=1)`, `mix(a, b, u)`, `smoothstep(x, a, b)`
- Easings: `easeInCubic`, `easeOutCubic`, `easeInOutCubic`, `easeOutQuart`, `easeInOutQuart`, `easeOutExpo`, `easeOutBack`, `easeOutBounce`
- `interpolate(value, inputRange, outputRange, { extrapolateLeft, extrapolateRight, extrapolate, easing })`
- `spring({ frame, fps=48, from=0, to=1, delay=0, config: { mass=1, stiffness=180, damping=18, overshootClamping=false } })`
- `const zoom = keyframes([[0,1],[0.5,1.4],[1,1]], {easing:'smooth'})` compiles once; call zoom(t) or ctx.keyframes(zoom). Inline `ctx.keyframes(points, {unit:'frames', easing:'pchip'})` uses frame numbers. Default seconds. Increasing times; clamped endpoints. Easing accepts linear, smooth, spring (config as above), pchip, spline or a function.
- `ctx.timeline([{durationInFrames:48,draw:(frame,t,p)=>{...}}, ...])` sequences entries. Explicit from overrides start. `ctx.parallel(entries)` starts together; `ctx.stagger(delayFrames, entries)` offsets successive starts. Times passed to draw are local.
- `const ramp = timeMap([[0,0],[1,0.7],[2,2]], {interpolation:'pchip'})` compiles one shared mapping. Use ramp.at(t-startSec) in drawVideo and timeMap:ramp, atSec:startSec in addClip; out-of-range times clamp to endpoints.
- `interp(x, xs, ys)` — piecewise linear interpolation
- `pchip(points)` — Fritsch-Carlson monotone cubic PCHIP interpolator over `[[x, y], ...]`
- `cubicSpline(points)` — clamped cubic spline over `[[x, y], ...]`
- `hermiteSpline(points)` — exact cubic Hermite spline over `[[x, y, slope], ...]` (ideal for speed ramps)
- `rng(seed)` — deterministic PRNG `{ next(), range(a, b), normal() }`
- `mat4` — `{ identity(), multiply(a, b), compose(...mats), translate(x,y,z), scale(sx,sy,sz), perspective(d), rotateX(r), rotateY(r), rotateZ(r) }`
- `colorMatrix` — `{ identity(), grayscale(a), saturate(s), brightness(b), contrast(c), sepia(a), invert(a) }`
''',
  'shaders': '''# Built-in Composable GPU Shaders

All shaders run cross-platform on Flutter Impeller/Skia with zero external dependencies.

## Procedural Shaders (via `ctx.drawShader(name, { rect?, opacity?, blendMode?, params })`)
1. `proceduralBg` — multi-glow dark studio backdrop + deterministic film grain (`base`, `glows`, `grain`, `seed`).
2. `beamGlint` — directional light beam / blade glint + trailing halo + flash bloom (`glintX`, `slope`, `centerY`, `strength`, `cut`, `haloColor`, `coreColor`, `flashColor`).

## Composable Post-Process Effects (via `effects: [{ type, ... }, ...]` on `drawVideo`, `drawImage`, or `saveLayer`)
Multiple effects in `effects` automatically chain in order via offscreen GPU passes!
1. `colorGrade` — `{ sCurve, sharpen, brightness, contrast, vignette }`
2. `directionalBlur` — `{ amount, mix, angle, flashAlpha, flashBeta, streakStrength, streakOffset, streakColor }`
3. `radialBlur` — `{ center: [x,y], strength, mode: 'zoom'|'spin', flash }`
4. `displacement` — `{ center: [x,y], mode: 'shockwave'|'wave', radius, width, strength, phase }`
5. `bloomGlow` — `{ threshold, intensity, radius }`
6. `lumaKey` — `{ gain, lift: [r,g,b], mode: 'max'|'luma' }`
7. `chromaKey` — `{ keyColor, similarity, smoothness, spill }`
8. `chromaticGlitch` — `{ shift, glitch, time }`
''',
  'audio': '''# Audio Orchestration (`renderAudio(audio)`)

All audio mixes into 48 kHz stereo float32 with optional soft limiter.

- In renderFrame, `ctx.beat(sourceKey, timeSec=ctx.t)` reads the source directly from 0 up to composition duration, independently of audio mixing. For a delayed clip pass t-atSec after it starts. For ramps pass ramp.at(t-atSec). Returns zero-based onset index (-1 before first), age in seconds (null before first), decaying pulse, energy, low/mid/high band levels and transient (positive energy change). Levels in 0..1, 10 ms windows, approximate crossovers 200 and 2000 Hz. This detects onsets, not a metronome. Add the clip separately to hear it.
- `audio.addClip(sourceKey, { atSec, sourceStartSec, durationSec, gain, pan, speed, fadeInSec, fadeOutSec, envelope, timeMap })`
  - `envelope`: `[[tSec, gain], ...]` relative to clip start
  - Pass the result of `timeMap([[outSec, srcSec], ...], {interpolation:'pchip'})` for pitch-preserving speed ramps. Output times are relative to the clip start and source times are absolute. Interpolation defaults to `linear`.
- `audio.addTap(atSec, { gain, pitchHz, pan, seed })` — crisp mechanical key / UI click with subtle echo. `pitchHz` is a positive frequency in Hz (default 480).
- `audio.addSweep(atSec, durationSec, { gain, lowHz, highHz, reverse, pan, seed })` — whoosh / air sweep
- `audio.addSubImpact(atSec, { gain, freqHz, dropHz, decaySec })` — cinematic low-end boom hit. `decaySec` is the time in seconds to reach 1% amplitude (default 0.46, range 0 < decaySec <= 300).
- `audio.addSparkle(atSec, durationSec, { gain, lowHz, highHz, pan, seed })` — metallic shimmer / sparks
- `audio.addPcm(atSec, samples, { gain, pan, channels })` — custom Float32 samples
- `audio.setCrossfadeCut({ skipSec, fxStartSec, fxEndSec, musicStartSec, musicEndSec })` — optional post-mix shortening cut
- `audio.setLimiter({ drive, ceiling })` — soft `tanh(x * drive) * ceiling` mastering (default drive=1.0, ceiling=0.96)
''',
  'examples': '''# Compact Example (Layer 1 + Layer 2)

```js
const camX = keyframes([[0, 960], [72, 720], [143, 1080]], {easing: "pchip"});
compose({
  config: {
    width: 1080,
    height: 1920,
    fps: 48,
    durationFrames: 144,
    sources: { film: { asset_id: "ast_demo" } },
  },
  renderFrame(ctx, frame, t) {
    const cropW = 607.5;
    ctx.drawVideo("film", t, {
      srcRect: [camX(frame) - cropW / 2, 0, cropW, 1080],
      dstRect: [0, 0, 1080, 1920],
      effects: [
        { type: "colorGrade", sCurve: 6 / 255, sharpen: 0.14 },
        { type: "radialBlur", center: [0.5, 0.5], strength: smoothstep(frame, 88, 96) * 0.14 },
      ],
    });
    ctx.sequence(96, 48, (lf, _lt, progress) => {
      const pop = spring({ frame: lf, fps: 48, from: 0.85, to: 1.0 });
      ctx.scale(pop, pop, 540, 945);
      const cut = Math.pow(clamp((lf - 14) / 14), 2);
      std.splitTitle(ctx, "姿势要帅", {
        cx: 540, cy: 945, fontSize: 164, weight: 800,
        color: "#F3F9FF", slope: 0.244, splitOffset: cut * 240,
        sheenProgress: lf / 20, sheenStrength: 0.45,
      });
      std.energySlash(ctx, {
        glintX: -0.06 + 1.15 * smoothstep(lf, 6, 22),
        slope: 0.244, centerY: 0.492,
        strength: clamp((lf - 6) / 8), cut,
        sparkTime: lf - 6,
      });
    });
  },
  renderAudio(audio) {
    audio.addSubImpact(2.3, { gain: 0.35, freqHz: 54 });
    audio.setLimiter({ drive: 1.2, ceiling: 0.95 });
  },
});
```
''',
};
