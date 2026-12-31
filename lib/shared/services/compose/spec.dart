// 职责: 提供 Run compose spec 的按主题内置语法与 API 规范文本（覆盖 Layer 1 正交原语与 Layer 2 JS 标准库）。
// 关联文件:
//   lib/shared/services/compose/prelude.dart
//   lib/shared/services/compose/motion.dart
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/ai/compose_run_command_handler.dart

import '../../models/editing/transitions.dart';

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

final _topics = <String, String>{
  'core': '''# Reveric Compose JS Specification (Core)

A compose script is a self-contained JavaScript program executed inside Reveric's sandboxed QuickJS runtime.
Register the composition with `compose`. On desktop, declare `gpu.fragment` and `gpu.mesh` once outside the callbacks. During drawing use:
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
    // Use ctx.sequence(from, durationInFrames, (c, localFrame, localT, progress) => { ... }) for scenes.
  },
  renderAudio(audio) {
    // Optional: schedule source audio clips, speed ramps, synth SFX and limiter.
  },
});
```

Timeline bindings (Run editing):
- Use config.role 'clip' (default), 'effect' or 'transition'. Persist media as asset_id. Effects and transitions are visual-only. Inspect them with editing frames or preview after binding.
- Declare config.params, e.g. `{amount:{type:'number',min:0,max:1,default:0.5,label:'Glow'},ink:{type:'color',default:'#FFFFFF'}}`. Other types: boolean and string. Read ctx.params per frame. audio.params has static clip values.
- Effects draw the current clip or lower timeline using `ctx.drawInput('input',{effects:[{type:'bloomGlow',intensity:ctx.params.amount}]})`. The options are saveLayer options. Multiple calls are allowed. Effects hold their last frame after durationFrames.
- Transitions receive eased ctx.progress in [0,1], e.g. `ctx.drawInput('from'); ctx.drawInput('to',{opacity:ctx.progress})`. The script's frame clock spans its full duration over the transition window.

Frame callbacks must be synchronous and deterministic. Use frame/t or seeded rng, never mutable counters. Uncached source metadata or text layout can restart the current frame. Plan static curves outside renderFrame.
- For multi-track animation, path following, shape morphs, repeaters, particles or camera moves, read `Run compose spec` with topic `motion`.
- `ctx.frame` and `ctx.t` (seconds) start at zero in each sequence and staggered copy. `ctx.absoluteFrame` and `ctx.absoluteT` always refer to the full composition. `ctx.fps` and `ctx.durationFrames` describe the full output. Drawing callbacks receive the current context first. Use `stdlib` for layout, sequences, text, FX, charts and transitions. See `shaders` for built-in effects and desktop GLSL fragments, filters and two-input transitions. See `mesh` for desktop vertex animation.
- `Run compose validate` checks frame plans and audio. Supply source or compose_id. By default validate, write and patch check frames nearest 0%, 25%, 50%, 75% and 100% of the interval from frame 0 to the last frame, removing duplicates. Check diagnostics.validated_frames for coverage. For validate, pass frames for exact indices or all_frames:true for the full timeline. For saved scripts use `compose frames` with 1–16 exact frame indices to see pixels. To review motion use `compose preview` and pass the completed MP4 file_path to `videos visualize` as path. See the media skill for interval and audio checks.
- `patch` applies unique, non-overlapping `edits:[{old_text,new_text}]` against `compose_id` + `expected_revision`. `preview` accepts `start_sec` and `end_sec` on the original timeline.

Limits:
- Source size <= 256 KiB; width/height even integers in 160..3840; fps in 12..60; durationFrames in 1..3600; <= 1024 draw ops/frame.
- No network, filesystem, or DOM access inside the script.
- Use `Run compose spec` with `topic` = `drawing`, `stdlib`, `motion`, `shaders`, `mesh`, `audio`, or `examples`.
''',
  'drawing': '''# Layer 1 Drawing Primitives (`ctx`)

Use logical canvas pixels from the top left (+x right, +y down). Normalized image or shader coordinates use x/width and y/height, so [0.5,0.5] is the center for any aspect ratio. Angles use radians unless labeled Deg.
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
- `gradient` takes at least two colors. Omit stops for even spacing or give one nondecreasing number in 0..1 per color. Coordinates default to userSpace pixels. In bounds units use fractions of the local bounds, with radial radius relative to the larger side.
  - `{ type: 'linear', from: [x0,y0], to: [x1,y1], colors: [...], stops?: [...], units?: 'userSpace'|'bounds' }`
  - `{ type: 'radial', center: [cx,cy], radius: r, colors: [...], stops?: [...], units?: 'userSpace'|'bounds' }`
  - `{ type: 'sweep', center: [cx,cy], startAngle, endAngle, colors: [...], stops?: [...], units?: 'userSpace'|'bounds' }`

## Grouping and cameras
- `ctx.layer({position:[x,y],anchor:[ax,ay],scale,rotation,mask,inverseMask,opacity,blur,colorMatrix,blendMode,effects}, c => {...})` automatically restores state. All options optional. Scale is a number or [sx,sy], rotation radians, anchor in local pixels, position in parent pixels. Masks are SVG paths in the local space.
- `ctx.camera({focus:[x,y],zoom,rotation,center}, draw)` puts the focus point at center (default canvas center). Animate focus to follow a subject.
- `ctx.staticLayer('name', draw)` rasterizes an immutable, isolated, transparent full-canvas layer. Reuses its texture across frames of this render, with LRU eviction (32 entries, 48 MiB mobile / 128 MiB desktop). Keep content within the canvas and use a distinct key for each variant. Animate the enclosing layer. Example: `ctx.staticLayer('paper', c => c.fillRect([0,0,c.width,c.height], '#EFEAE1'))`.
- `ctx.cached('name', draw)` replays static drawing instructions (32 groups per session). Both cached and staticLayer isolate drawing instructions by logical canvas width and height. Use separate keys for other variations, including different content in two inputs of the same size.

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
- `ctx.drawShader(nameOrFragment, { rect?, opacity?, blendMode?, params?, inputs? })` (see shaders)
- `ctx.drawMesh(mesh, { opacity?, blendMode?, params? })` (desktop, see mesh)
''',
  'stdlib':
      '''# Layer 2 Pure-JS Standard Library (`std.*`)

Built on Layer 1 primitives. See `motion` for `std.motion.tracks`, `std.motion.path`, `std.shape.create`, `std.shape.morph`, `std.shape.draw`, `std.motion.repeat`, `std.motion.emitter` and `std.camera.perspective`.

## Rectangle layout
Both helpers take [x,y,width,height] in logical pixels and draw nothing. Compute static layouts outside renderFrame. Measure dynamic labels with ctx.layoutText first.
- `std.layout.flex(rect,{direction:'row',gap:0,align:'start',items})` returns one rect per item in order. A row item specifies width OR a positive flex weight. For 'column' use height OR flex. Fixed sizes and gaps are nonnegative and never shrink. Flex items share the remaining length proportionally (zero on overflow). Omitted cross sizes fill the parent. align places smaller items on the cross axis using 'start', 'center' or 'end'.
  - For main-axis alignment, use `{flex:1}` as a spacer and skip drawing its rect. Put one before fixed items to push them to the end, one on each side to center them, or one between two items to push them to opposite ends.
- `std.layout.align(rect,{width,height,alignment:'center',inset:0})` returns one rect. A uniform nonnegative inset shrinks the available area before alignment. Omitted sizes fill it. Choose topLeft, topCenter, topRight, centerLeft, center, centerRight, bottomLeft, bottomCenter or bottomRight. Draw in stacking order.
  - Oversized children keep their requested size and overflow according to the anchor. For example, center splits overflow equally on both sides and topRight keeps the top and right edges fixed. Use `ctx.clipRect(parentRect)` if drawing must stay inside the parent.
- `const [avatar,info]=std.layout.flex([80,1200,920,160],{gap:24,align:'center',items:[{width:120,height:120},{flex:1}]}); const badge=std.layout.align(info,{width:160,height:56,alignment:'topRight',inset:12});`

## Sequences
- `Sequence(ctx,{from,durationInFrames},draw)` / `ctx.sequence(from,durationInFrames,draw)`. Each calls `draw(c,localFrame,localT,progress)` only within [from,from+durationInFrames). The duration is a positive integer. The last frame has progress 1, including a one-frame sequence. Nested offsets are relative to the parent. State and clock are restored on return.
  - `ctx.sequence(96,48,(c,f,t,p)=>std.text.animated(c,'Hello',{stagger:2}))` starts at absolute frame 96 in the root context. Do not add 96 again. Pass `frame:c.absoluteFrame` to std.text.animated, std.motion.repeat or std.camera.shake for an explicit absolute time sample.

## Text animation
- `std.text.animated(ctx, textOrSpans, options)` lays out rich text as one paragraph. Returns {count, width, height, fontSize, truncated}. Coordinates x/y, anchors, maxWidth, align, font, stroke, shadow and color follow drawText. Use safeMargin (px), maxHeight, maxLines, autoFit:true and minFontSize to constrain the paragraph. With a margin, x/y default to the margin.
  - split: 'grapheme' (default), 'word' or 'line'. Spaces do not consume cues. frame defaults to ctx.frame. from (0), stagger (2, nonnegative) and durationInFrames (12, positive integer) are frames. timestampsSec[i] overrides the start of unit i in seconds on the current clock. keywords is a string array, highlightColor sets the tint. Animate sheenProgress from 0 to 1.
  - enter uses [start,end] pairs for x/y offsets, opacity, rotation (radians), scale and blur. easing is 'linear', 'spring' (optional config) or 'easeOutCubic' (default). Scale and blur must be nonnegative, opacity must be in 0..1.
  - `std.text.animated(ctx, 'First light', {split:'word',timestampsSec:[0.2,0.6],safeMargin:50,autoFit:true,enter:{y:[36,0],scale:[0.8,1],blur:[8,0],easing:'spring'}})`
- `std.text.typewriter(ctx, lines, charCount, { x, y, fontSize, lineStep, weight, color, colors, showCursor, cursorColor, cursorGap })` shows charCount grapheme clusters across an array of strings. Spaces count. Moving to the next line consumes no extra character. With showCursor:true the cursor stays after the last visible character even when charCount exceeds the text length.
- `std.text.karaoke(ctx, text, progress, { x, y, fontSize, baseColor, activeColor, weight, anchorX, anchorY, maxWidth, align })` highlights text from left to right, one line at a time from top to bottom. Each line gets a share of progress (0..1) proportional to its rendered width.

## Scene transitions
- `std.transition(ctx,{type:'whipPan',progress:p,from:drawA,to:drawB,direction:'left',effects:{motionBlur:0.8}})`. Render complete scenes via `(c,easedProgress)=>{...}`. At 0 only from runs, at 1 only to runs. A hidden scene can be skipped. Use Sequence progress. easing accepts linear (default), smooth, easeInOutExpo, hold, spring, [x1,y1,x2,y2] or a function. Progress clamps to 0..1.
  - Choose a type (default fade) from ${transitionPresets.keys.join(', ')}. lumaDissolve reveals bright incoming areas first.
  - Only use `params` for the chosen preset. mask requires `params:{mask:(c,p)=>path}` or a fixed path. dipColor requires `params:{color:'#20304A'}`, lightLeak accepts color (default #FF9D52). defocus accepts blur in pixels (default 16, 0 disables). zoom and matchZoom accept zoom (positive factor, default 1.35), zoomIn and zoomOut default to 2.4. Except for zoomIn, zoom presets accept toFocus:[x,y] in pixels for the incoming pivot. Other presets take no params.
  - `direction` (left/right/up/down, default left) sets travel, axis or spin for ${transitionPresets.keys.where((name) => transitionPresets[name]!.direction).join(', ')} or a motionBlur effect. `focus:[x,y]` in canvas pixels (default center) applies to ${transitionPresets.keys.where((name) => transitionPresets[name]!.focus).join(', ')} or a radialBlur effect.
  - Combine any preset with `effects:{${transitionEffects.join(',')}}`. Each intensity is 0..1, peaks at the midpoint and vanishes at the endpoints. Defaults are zero except whipPan motionBlur 0.8, impact shake 0.85 and flash 0.32, radialBlur or rgbSplit intensity 1 for their namesake presets. Values override these defaults, including 0. Schedule sound once in renderAudio.

```js
compose({
  config:{width:1080,height:1920,fps:24,durationFrames:25},
  renderFrame(ctx,f){
    std.transition(ctx,{
      type:'zoomIn', progress:f/24, easing:'easeInOutExpo', focus:[540,860], params:{zoom:2.4},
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

## Effects
- `std.fx.ambientBg(ctx,{base:'#08090C',glows:[{x:0.5,y:0.5,falloff:5,strength:0.3,color:'#30AACC'}],grain:0.004,seed:3})` draws proceduralBg. x and y are fractions of width and height. Offscreen lights are allowed. Supply up to 3 lights with all five fields. Omit glows for studio lighting or use [] for none. Larger nonnegative falloff narrows the glow. Strength is nonnegative, grain is 0..1. Use hex colors.
- `std.fx.glow(ctx, cx, cy, w, h, { radius, blur, color, opacity, blendMode })`
- `std.fx.rimLight(ctx, rect, radius, { centerX, spread, color, width, opacity })` accepts #RGB, #RRGGBB or #AARRGGBB (default #B3DDFF). Use opacity to control transparency. Only the RGB channels of color are used.
- `std.fx.cardFlip3D(ctx, cx, cy, progress, renderFront, renderBack, { perspective })` calls the visible face as `(c,progress)=>{...}`.

## Charts
- `std.chart.progressRing(ctx, cx, cy, radius, progress, { strokeWidth, color, gradient, trackColor, label, fontSize })`
- `std.chart.bar(ctx, rect, [{ label, value, color }], progress, { gap, radius, stagger, maxValue })`
''',
  'motion': '''# Animation, motion graphics, particles and cameras

Compile tracks, paths, morphs and emitters once outside renderFrame. Sample by frame or seconds, even for a single still. Coordinates are canvas pixels. Angles are radians except vertical camera fovDeg (degrees).

## Multi-track animation
- `const sample = std.motion.tracks(tracks, {durationInFrames, from:0, iterations:1, alternate:false, easing:'linear'})`. Call `sample(frame)` for a named object of interpolated values. Each cycle includes both endpoints over durationInFrames (integer >= 2). Clamp before and after playback. Alternate reverses every other cycle.
- Each named track has at least two increasing `[progress,value,easing?]` keys. Progress is 0..1 within the cycle. Values in one track must be all numbers, equal-length numeric vectors, or hex colors (#RGB, #RRGGBB, #AARRGGBB). The optional easing applies from that key to the next. Use linear, hold, smooth, spring, easeInOutExpo, a CSS cubic Bézier [x1,y1,x2,y2] or a function such as easeOutCubic. Vector tracks can animate position, scale, orbit and rotation.
- `const path=std.motion.path([[x,y],...], {cubic:false,closed:false})`. Supply 2..1024 points. For connected cubic Béziers supply one start followed by triples of control1, control2, end. Read path.length and `path.at(progress)` for {position,rotation} by approximate arc length. Pass the result to ctx.layer to orient to the tangent.

## Vector graphics
- `std.shape.create(type,{center:[0,0],radius:50,...})` returns XY points. polygon and star accept sides and rotation, star also innerRadius. ellipse uses radius and ry. wave uses radius as amplitude, plus width, cycles, phase and samples.
- `const outline=std.shape.morph(pointsA,pointsB,{samples:96,closed:true})` resamples two point lists by length. Use the same winding and starting landmark. `outline(progress)` returns interpolated points. Up to 1024 samples.
- `std.shape.draw(ctx,points,{closed:true,...paint})` supports drawPath paint and trimStart/trimEnd. Use closed:false for waves and open outlines.
- `std.motion.repeat(ctx,{frame,count,origin,step,columns,from,stagger,radius,angle,sweep,orient}, (c,index,localFrame,localT)=>{})`. Linear copies use step:[dx,dy], grids add columns. For a ring set radius and optional sweep (default 2π), orient:true rotates each copy outward. frame defaults to ctx.frame. Each copy starts at from + index × stagger (both default 0 frames), receives its own local clock and restores time and transforms on return. Count 1..256, subject to the 1024 ops/frame total.

## Particle emitter
- `const sparks=std.motion.emitter(options)`. Call `sparks(ctx,seconds=ctx.t)` to draw one packed batch and return its live count. The default follows sequence time. Pass ctx.absoluteT for a full-film emitter. Birth positions and forces are deterministic on seeks.
- burst particles appear at startSec. rate particles/second start there too and stop before durationSec elapses. Default rate 60, or 0 with a burst. lifeSec (default 1, minimum 0.0001 seconds) and speed (default {min:60,max:160} pixels/s) accept a number or a random range `{min,max}` with min <= max. Limit burst + ceil(rate × min(durationSec, maximum life)) to 4096.
- origin is [x,y] (default canvas center) or a function of birth seconds. area:[width,height] scatters around origin. angle is launch direction, spread is the full cone angle, acceleration:[ax,ay] is in pixels/s², drag is linear damping per second. Use a fixed unsigned 32-bit seed.
- kind: circle, rect or line. size (radius or half-side in pixels, default [4,0]) and alpha (opacity in 0..1, default [1,0]) take a fixed number or a [start,end] ramp over the lifetime. color and endColor are hex. Lines use trailSec and strokeWidth. blur and blendMode are optional.

## Cameras
- `std.camera.shake(ctx,{frame:ctx.frame,intensity:12,strength:1,rotation:0.012,seed:77},c=>{...})` uses deterministic offsets up to intensity pixels and rotation radians. strength is the current amplitude multiplier in 0..1. For decay use `strength:Math.exp(-6*ctx.t)` inside a sequence.
- In renderFrame call `const cam=std.camera.perspective(ctx,{position,target,up,roll,fovDeg,near,far})`. Default camera looks at the canvas center, +x right, +y down, +z toward the camera. Default z=0 preserves canvas coordinates. Vertical fovDeg defaults to 50 (1..175), near/far to 1/1000000 pixels. `orbit:[yaw,pitch,distance]` replaces position and revolves around target. Avoid an up vector parallel to the sightline.
- `cam.project([x,y,z])` returns {x,y,depth,scale} or null outside near/far. `cam.draw([{size:[w,h],position:[x,y,z],anchor:[ax,ay],rotation:[rx,ry,rz],scale,billboard,draw(c,index){...}},...])` clips planes to their local rectangles and depth range, then draws far to near by center depth. Each callback uses local 2D pixels. Anchor defaults to plane center, billboard:true faces the camera. Up to 256 planes within the op budget. Intersecting planes have no per-pixel depth test.

```js
const keys=std.motion.tracks({p:[[0,0],[1,1]], yaw:[[0,-0.4],[1,0.4]]},
  {durationInFrames:72,easing:[0.42,0,0.58,1]});
const path=std.motion.path([[50,180],[180,40],[460,320],[590,180]],{cubic:true});
const outline=std.shape.morph(std.shape.create('polygon',{sides:6}),std.shape.create('star',{sides:6}));
const sparks=std.motion.emitter({rate:60,lifeSec:0.6,seed:7,speed:{min:12,max:45},color:'#FFD277',
  origin:t=>path.at(keys(t*24).p).position});
compose({
  config:{width:640,height:360,fps:24,durationFrames:72},
  renderFrame(ctx,f){
    ctx.clear('#101528');
    const {p,yaw}=keys(f);
    const cam=std.camera.perspective(ctx,{orbit:[yaw,0.12,430]});
    cam.draw([{size:[420,160],position:[320,180,-80],
      draw:c=>c.fillRRect([0,0,420,160],24,'#233B69')}]);
    sparks(ctx);
    ctx.layer(path.at(p),c=>std.shape.draw(c,outline(p),{color:'#FFD277'}));
  }
});
```

## Math, easing, spring physics, splines and matrices

For easing:'spring', keyframes, tracks, text entrances and transitions sample the same spring over a normalized one-second interval with exact endpoints. Use the global `spring` function with the actual frame and fps to simulate elapsed time instead.

Built-in globals (no imports needed):
- `clamp(x, lo=0, hi=1)`, `mix(a, b, u)`, `smoothstep(x, a, b)`
- Easings: `easeInCubic`, `easeOutCubic`, `easeInOutCubic`, `easeOutQuart`, `easeInOutQuart`, `easeOutExpo`, `easeOutBack`, `easeOutBounce`
- `interpolate(value, inputRange, outputRange, { extrapolateLeft, extrapolateRight, extrapolate, easing })`
- `spring({ frame, fps=48, from=0, to=1, delay=0, config: { mass=1, stiffness=180, damping=18, overshootClamping=false } })`
- `const zoom = keyframes([[0,1],[0.5,1.4],[1,1]], {easing:'smooth'})` compiles once; call zoom(t) or ctx.keyframes(zoom). Inline `ctx.keyframes(points, {unit:'frames', easing:'pchip'})` uses frame numbers. Default seconds. Increasing times; clamped endpoints. Easing accepts linear, smooth, spring (config as above), pchip, spline or a function.
- `ctx.timeline([{durationInFrames:48,draw:(c,frame,t,p)=>{...}}, ...])` sequences entries. Explicit from overrides start. `ctx.parallel(entries)` starts together; `ctx.stagger(delayFrames, entries)` offsets successive starts. Times passed to draw are local.
- `const ramp = timeMap([[0,0],[1,0.7],[2,2]], {interpolation:'pchip'})` compiles one shared mapping. Use ramp.at(t-startSec) in drawVideo and timeMap:ramp, atSec:startSec in addClip; out-of-range times clamp to endpoints.
- `interp(x, xs, ys)` — piecewise linear interpolation
- `pchip(points)` — Fritsch-Carlson monotone cubic PCHIP interpolator over `[[x, y], ...]`
- `cubicSpline(points)` — clamped cubic spline over `[[x, y], ...]`
- `hermiteSpline(points)` — exact cubic Hermite spline over `[[x, y, slope], ...]` (ideal for speed ramps)
- `rng(seed)` — deterministic PRNG `{ next(), range(a, b), normal() }`
- `mat4` — `{ identity(), multiply(a, b), compose(...mats), translate(x,y,z), scale(sx,sy,sz), perspective(d), rotateX(r), rotateY(r), rotateZ(r) }`
- `colorMatrix` — `{ identity(), grayscale(a), saturate(s), brightness(b), contrast(c), sepia(a), invert(a) }`
''',
  'shaders': '''# Composable GPU shaders

## Custom GLSL (desktop only)
Declare once outside callbacks. `gpu.fragment(glsl)` is shorthand for `gpu.fragment({fragment:glsl})`. Options are name (diagnostic label), fragment (required), uniforms and either input:true for filters or inputs for two scenes. Use the returned handle directly. Built-in shader names remain strings.
- Write `vec4 mainImage(vec2 uv)`. UV runs from top left (0,0) to bottom right (1,1). Return straight RGBA, 0..1. The engine premultiplies alpha and applies opacity. GLSL globals are vec2 resolution (logical draw size), float time (local seconds), frame (local frame), progress (0..1 in current sequence or composition), PI and TAU.
- Declare up to 16 `uniforms` by name with type 'float', 'vec2', 'vec3' or 'vec4'. Supply every value in `params` as a finite number or array of exactly that length. Do not declare uniforms in GLSL.
- Draw procedural textures with `ctx.drawShader(handle,{rect,params,opacity,blendMode})`. All options are optional except declared params. Default rect covers the current logical canvas. Raster size follows the canvas transform and output scale, capped proportionally at 3840 pixels per side or the device limit. GLSL resolution stays in logical pixels.
- For a single source, set `input:true` and call `sampleSource(uv)` for straight RGBA clamped to the crop. Use `effects:[{type:handle,params}]` on images, videos or layers. Effects run in order, including built-ins.
- Compose uses a subset of GLSL 4.60 core compiled by impellerc. You can use helper functions, structs, local vectors and matrices (`mat2`, `mat3`, `mat4`) and standard math such as `mix`, `smoothstep` and `dot`. Use unqualified helper parameters and return values. Explicit `in`, `out` and `inout` qualifiers are forbidden even in helpers. Use `dFdx`, `dFdy` and `fwidth` only in fragment code. Read textures through the supplied sampling functions. The engine supplies the version, bindings, stage inputs/outputs and main(). Omit preprocessor directives, includes and sampler declarations. Names starting with gl_ or rv_ are reserved.
- Use `for(int i=0;i<8;i++){...}` with braces, a decimal literal bound from 1 to 256 and `i++` or `++i`. The compiler rejects `while`, `do` and dynamic bounds. Use `break` for early exit.
- The product of bounds along each loop nesting chain must be at most 256. Two successive 20-step loops are valid. Nested 16×16 passes and 16×17 fails. The check treats each function independently, so account for repeated helper calls when estimating per-pixel cost.
- Desktop Flutter GPU allows up to 8 programs per script, 32 calls per frame and 16 KiB per stage in Compose. `validate` compiles all definitions. For shader_compile_error check details.shader, stage and 1-based line in that GLSL string.

```js
const waves = gpu.fragment({
  name:'waves', uniforms:{tint:'vec3'},
  fragment:`vec4 mainImage(vec2 uv){
    float light=0.5+0.5*cos(20.0*uv.y+3.0*sin(uv.x*TAU+time));
    return vec4(tint*light,1.0);
  }`
});
const glass = gpu.fragment({
  name:'glass',input:true,uniforms:{amount:'float'},
  fragment:`vec4 mainImage(vec2 uv){
    return sampleSource(uv+vec2(0.0,amount*sin(uv.x*24.0-time)));
  }`
});
compose({config:{width:640,height:360,fps:24,durationFrames:72},
  renderFrame(ctx){
    ctx.layer({effects:[{type:glass,params:{amount:0.04}}]},
      c=>c.drawShader(waves,{params:{tint:[0.3,0.9,1]}}));
  }
});

```

## Two input scenes (desktop only)
- Declare exactly two distinct names in `inputs:['from','to']` to get `sampleFrom(uv)` and `sampleTo(uv)`. Each name starts with a lowercase ASCII letter and contains 1..64 ASCII letters or digits. Capitalize the first letter after sample. Avoid uniform names that match a slot or its sampler. Omit `input` entirely.
- Use `ctx.drawShader(handle,{inputs:{from:c=>...,to:c=>...},params,rect,opacity,blendMode})`. Supply a synchronous drawing callback for each slot. Both run in declaration order. The handle cannot be used as an effect or mesh. Each callback starts with its own transparent canvas at (0,0), with c.width and c.height equal to the destination rect size. Balance saves and restores inside each callback. The outer transform and clip apply to the composite.
- Within these callbacks, `c.drawImage('photo')` and `c.drawVideo('film',c.t)` stretch to fill the local canvas when dstRect is omitted. Set dstRect explicitly for custom placement.
- Sample normalized UVs with clamped edges. Samples and return values use straight RGBA. Each call charges two input textures and one output against the shared 32 × 1024 × 1024 pixel budget per rendered frame. Nested draws count too. Use smaller rects when only part of the canvas needs the effect.
- In timeline transitions GLSL progress follows the exact eased ctx.progress at the root. Sequences use local progress. Draw the two timeline slots with drawInput as below. In a clip, draw media or graphics in both callbacks. For an effect, combine drawInput('input') with a mask or displacement map.

```js
const warp = gpu.fragment({
  name:'warp', inputs:['from','to'], uniforms:{amount:'float'},
  fragment:`vec4 mainImage(vec2 uv) {
    vec4 a = sampleFrom(uv);
    vec4 b = sampleTo(uv);
    vec2 shift = (a.rg-b.rg) * amount;
    return mix(sampleFrom(uv+shift*progress),
               sampleTo(uv-shift*(1.0-progress)), progress);
  }`
});
compose({
  config:{role:'transition',width:640,height:360,fps:24,durationFrames:25},
  renderFrame(ctx) {
    ctx.drawShader(warp,{
      inputs:{from:c=>c.drawInput('from'), to:c=>c.drawInput('to')},
      params:{amount:0.08}
    });
  }
});
```

## Built-ins (all platforms)

## Procedural Shaders (via `ctx.drawShader(name, { rect?, opacity?, blendMode?, params })`)
1. `proceduralBg` uses the same parameters as `std.fx.ambientBg`. Up to three lights, x/y in fractions of width/height. Higher falloff narrows the light.
2. `beamGlint` — directional light beam / blade glint + trailing halo + flash bloom (`glintX`, `slope`, `centerY`, `strength`, `cut`, `haloColor`, `coreColor`, `flashColor`).
3. `noise` (smooth value noise), `fbm` (four octaves for clouds) and `voronoi` (distance to the nearest moving site) take `params:{scale:6,seed:0,time:0,colors:['#000','#fff']}`. Two hex colors map low to high, including alpha (#AARRGGBB). The pattern starts at the rect's top left.

For these textures and flowDisplacement, scale is a positive number of base cells across the shorter side, seed is an integer 0..65535 and time is in seconds. All are optional. Pass time:ctx.t for motion or omit it for a still pattern. Keep seed fixed to avoid flicker.

## Composable Post-Process Effects (via `effects: [{ type, ... }, ...]` on `drawVideo`, `drawImage`, or `saveLayer`)
Apply effects in array order. Shader centers use normalized fractions of the target width and height. Directional blur angle is in radians.
1. `colorGrade` — `{ sCurve, sharpen, brightness, contrast, vignette }`
2. `directionalBlur` — `{ amount, mix, angle, flashAlpha, flashBeta, streakStrength, streakOffset, streakColor }`
3. `radialBlur` — `{ center: [x,y], strength, mode: 'zoom'|'spin', flash }`
4. `displacement` — `{ center: [x,y], mode: 'shockwave'|'wave', radius, width, strength, phase }`
5. `bloomGlow` — `{ threshold, intensity, radius }`
6. `lumaKey` — `{ gain, lift: [r,g,b], mode: 'max'|'luma' }`
7. `chromaKey` — `{ keyColor, similarity, smoothness, spill }`
8. `chromaticGlitch` — `{ shift, glitch, time }`
9. `flowDisplacement` — `{ scale:6, seed:0, time:0, strength:0.04 }` warps the source with a two-axis noise field. Strength (0..1) is the maximum offset per axis as a fraction of the shorter side. Zero disables the effect.

```js
const panels = std.layout.flex([0,0,480,240], {gap:6, items:[{flex:1},{flex:1},{flex:1}]})
  .map(rect => std.layout.align(rect, {inset:6}));
const textures = ['noise','fbm','voronoi'];
compose({
  config:{width:480,height:240,fps:24,durationFrames:72},
  renderFrame(ctx) {
    ctx.clear('#081527');
    const params = {scale:4, seed:17, time:ctx.t, colors:['#142457','#65F8D4']};
    panels.forEach((rect,i) => ctx.drawShader(textures[i], {rect, params}));
    ctx.layer({effects:[{type:'flowDisplacement',time:ctx.t,strength:0.035}]},
      c => c.fillRect([0,118,480,4], '#fff'));
  }
});
```
''',
  'mesh': '''# Animated grid meshes (desktop Flutter GPU)
Declare `gpu.mesh({name?,grid,attributes?,uniforms?,varyings?,vertex,fragment})` outside frame and audio callbacks. See shaders for shared GLSL limits, uniforms and local time. A mesh has no input texture.
- grid:[columns,rows] counts cells, both positive integers. (columns+1)*(rows+1) must be at most 65535, with at most 131072 vertices across all meshes.
- Optional JS `attributes(u,v)` runs once per grid vertex at registration, u and v in 0..1. Return four finite numbers for attr (default four zeros).
- `vec2 mainVertex(vec2 uv,vec4 attr)` returns local pixel coordinates. `vec4 mainImage(vec2 uv)` returns straight RGBA. UV interpolates across triangles. For extra interpolated data, declare up to four varyings using the same types as uniforms, write them in mainVertex and read them in mainImage.
- `ctx.drawMesh(handle,{params,opacity,blendMode})` inherits Canvas transforms and clips. resolution is the logical composition size.
- Meshes use 4× MSAA when the GPU supports offscreen multisampling, otherwise single sampling. Draw touching meshes consecutively with the default `srcOver` and no intervening commands so they share one pass. Other blend modes such as `screen` and `plus` use separate passes. They still get MSAA when supported, but shared edges may show seams.

```js
const silk = gpu.mesh({
  name:'silk',grid:[64,24],
  attributes:(u,v)=>[u*400-200,v*160-80,u*8,0],
  uniforms:{amplitude:'float'},varyings:{tint:'vec3'},
  vertex:`vec2 mainVertex(vec2 uv, vec4 attr){
    float wave=sin(attr.z-3.0*time);
    tint=vec3(0.4+0.3*wave,0.7,1.0);
    return attr.xy+vec2(0.0,amplitude*wave);
  }`,
  fragment:`vec4 mainImage(vec2 uv){return vec4(tint,1.0);}`
});
compose({config:{width:640,height:360,fps:24,durationFrames:72},
  renderFrame(ctx){
    ctx.clear('#101828');
    ctx.layer({position:[320,180],rotation:0.15},
      c=>c.drawMesh(silk,{params:{amplitude:30}}));
  }
});
```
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
- `audio.addPcm(atSec, samples, { gain, pan, channels })` — 48 kHz Float32Array or Float64Array samples. Use channels:1 for mono or channels:2 for interleaved stereo.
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
    ctx.sequence(96, 48, (ctx, lf, _lt, progress) => {
      const pop = spring({ frame: lf, fps: 48, from: 0.85, to: 1.0 });
      ctx.scale(pop, pop, 540, 945);
      const cut = Math.pow(clamp((lf - 14) / 14), 2);
      ctx.drawText("破晓", {
        x:540, y:945, anchorX:0.5, anchorY:0.5, fontSize:164, weight:800,
        gradient:{type:'linear', units:'bounds', from:[0,0], to:[0,1],
          colors:['#FFFFFF','#93C8FA']},
      });
      ctx.drawShader('beamGlint', {blendMode:'plus',params:{
        glintX:-0.06 + 1.15 * smoothstep(lf,6,22), slope:0.244, centerY:945/1920,
        strength:clamp((lf-6)/8), cut,
      }});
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
