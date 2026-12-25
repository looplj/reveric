// 职责: 提供 Run compose spec 的按主题内置语法与 API 规范文本。
// 关联文件:
//   lib/shared/services/compose/prelude.dart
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
Export a global object via `compose({ config, renderFrame, renderAudio })`:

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
    // Emit declarative draw operations for frame (0..durationFrames-1), t = frame / fps.
  },
  renderAudio(audio) {
    // Optional: schedule source audio clips, speed ramps, synth SFX and limiter.
  },
});
```

Limits:
- Source size <= 256 KiB; width/height even integers in 160..3840; fps in 12..60; durationFrames in 1..3600.
- No network, filesystem, or DOM access inside the script.
- Use `Run compose spec` with `topic` = `drawing`, `motion`, `shaders`, `audio`, or `examples` for details.
''',
  'drawing': '''# Drawing Context (`ctx`) API

All coordinates are in output canvas pixels (origin top-left).
`rect` is `[x, y, width, height]`. Color is `#RRGGBB` or `#AARRGGBB` or `rgba(r,g,b,a)`.

- `ctx.clear(color)`
- `ctx.ambientBg({ base, glows: [{ x, y, radius, strength, color }], grain, seed })`
  Renders GPU radial glow background with deterministic film grain.
- `ctx.drawVideo(sourceKey, timeSec, opts)` / `ctx.drawImage(sourceKey, opts)`
  - `srcRect`: `[sx, sy, sw, sh]` in source pixels (optional, defaults to full frame)
  - `dstRect`: `[dx, dy, dw, dh]` in canvas pixels (required)
  - `radius`: corner radius in canvas px
  - `opacity`: 0..1 (default 1)
  - `blendMode`: `srcOver` | `plus` | `screen` | `multiply` | `overlay`
  - `blur`: Gaussian blur sigma in px
  - `border`: `{ color, width }`
  - `effects: [{type, ...}]`
    - `lumaKey`: `{ gain, lift: [r,g,b], mode: 'max'|'luma' }` — removes dark UI background cleanly
    - `colorGrade`: `{ sCurve, sharpen, brightness, contrast, vignette }` — GPU film color grading
    - `directionalBlur`: `{ amount, mix, angle, flashAlpha, flashBeta, streakStrength, streakOffset, streakColor }`
    - `chromaticGlitch`: `{ shift, glitch, time }`
- `ctx.fillRRect(rect, radius, color, { opacity, blur, blendMode })`
- `ctx.strokeRRect(rect, radius, color, strokeWidth, { opacity, blendMode })`
- `ctx.fillOval(cx, cy, rx, ry, color, { opacity, blur })`
- `ctx.strokeOval(cx, cy, rx, ry, color, strokeWidth, { opacity })`
- `ctx.drawLine(x1, y1, x2, y2, color, strokeWidth, { opacity, blendMode })`
- `ctx.glow(cx, cy, w, h, { radius, blur, color, opacity })`
- `ctx.rimLight(rect, radius, { centerX, spread, color, width, opacity })`
- `ctx.tapRipple(cx, cy, progress, { maxRadius, fillColor, strokeColor, strokeWidth })`
- `ctx.drawText(text, { x, y, maxWidth, fontSize, fontFamily, weight, color, align, anchorX, anchorY, strokeColor, strokeWidth, maxChars, opacity, lineHeight })`
- `ctx.splitTitle(text, { cx, cy, fontSize, fontFamily, weight, color, strokeColor, strokeWidth, slope, splitOffset, sheenProgress, sheenStrength, shadowStrength, opacity })`
  Renders metallic sheen text split along diagonal `dy + slope * dx = 0` into two opposing halves.
- `ctx.energySlash({ glintX, slope, centerY, strength, cut, haloColor, coreColor, flashColor, seed, sparkTime, sparkCount })`
  Additive GPU sword-glint beam + flying sparks + flash bloom.
- `ctx.save()`, `ctx.restore()`, `ctx.clipRRect(rect, radius)`, `ctx.saveLayer({ opacity, blur, blendMode })`
''',
  'motion': '''# Math, Easing & Spline Prelude

Built-in globals (no imports needed):
- `clamp(x, lo=0, hi=1)`, `mix(a, b, u)`
- `smoothstep(x, a, b)` — cubic Hermite smoothstep 0..1
- `easeOutCubic(x, a, b)` — fast attack, gentle settle `1 - (1-u)^3`
- `easeInOutCubic(x, a, b)`
- `interp(x, xs, ys)` — piecewise linear interpolation (like `np.interp`)
- `pchip(points)` — Fritsch-Carlson monotone cubic PCHIP interpolator over `[[x, y], ...]`, returns `fn(x)`
- `cubicSpline(points)` — clamped natural cubic spline over `[[x, y], ...]`, returns `fn(x)`
- `hermiteSpline(points)` — exact cubic Hermite spline over `[[x, y, slope], ...]`, returns `fn(x)` (ideal for speed-ramped frame mapping!)
- `rng(seed)` — deterministic PRNG `{ next(), range(a, b), normal() }`
''',
  'shaders': '''# Built-in GPU Shaders

All shaders run cross-platform on Flutter Impeller/Skia without external dependencies:
1. `ambient_bg` (via `ctx.ambientBg`) — multi-glow dark studio backdrop + subtle film grain.
2. `film_grade` (via `drawVideo(..., { effects: [{type: 'colorGrade'}] })`) — S-curve contrast + unsharp sharpen + vignette.
3. `motion_blur` (via `drawVideo(..., { effects: [{type: 'directionalBlur'}] })`) — 13-tap directional motion smear + exposure flash + diagonal flight streak.
4. `energy_slash` (via `ctx.energySlash`) — silver-blue / custom-color sword glint, trailing beam, sparks and flash bloom.
5. `luma_key` (via `drawVideo(..., { effects: [{type: 'lumaKey'}] })`) — extracts bright UI bubbles/cards cleanly off black screen recordings.
6. `chromatic_glitch` (via `drawVideo(..., { effects: [{type: 'chromaticGlitch'}] })`) — RGB channel split + horizontal glitch bands.
''',
  'audio': '''# Audio Orchestration (`renderAudio(audio)`)

All audio mixes into 48 kHz stereo float32 with optional soft limiter.

- `audio.addClip(sourceKey, { atSec, sourceStartSec, durationSec, gain, pan, speed, fadeInSec, fadeOutSec, envelope, timeMap })`
  - `envelope`: `[[tSec, gain], ...]` relative to clip start
  - Pass the result of `timeMap([[outSec, srcSec], ...])` for pitch-preserving speed ramps. Output times are relative to the clip start and source times are absolute.
- `audio.addTap(atSec, { gain, pitchHz, pan, seed })` — crisp mechanical key / UI click with subtle echo. `pitchHz` is a positive frequency in Hz (default 480).
- `audio.addSweep(atSec, durationSec, { gain, lowHz, highHz, reverse, pan, seed })` — whoosh / air sweep
- `audio.addSubImpact(atSec, { gain, freqHz, dropHz, decaySec })` — cinematic low-end boom hit. `decaySec` is the time in seconds to reach 1% amplitude (default 0.46, range 0 < decaySec <= 300).
- `audio.addSparkle(atSec, durationSec, { gain, lowHz, highHz, pan, seed })` — metallic shimmer / sparks
- `audio.addPcm(atSec, samples, { gain, pan, channels })` — custom Float32 samples
- `audio.setCrossfadeCut({ skipSec, fxStartSec, fxEndSec, musicStartSec, musicEndSec })` — optional post-mix shortening cut
- `audio.setLimiter({ drive, ceiling })` — soft `tanh(x * drive) * ceiling` mastering (default drive=1.0, ceiling=0.96)
''',
  'examples': '''# Compact Example

```js
compose({
  config: {
    width: 1080,
    height: 1920,
    fps: 48,
    durationFrames: 144,
    sources: { film: { asset_id: "ast_demo" } },
  },
  renderFrame(ctx, frame, t) {
    const camX = pchip([[0, 960], [72, 720], [143, 1080]]);
    const cx = camX(frame);
    const cropW = 607.5;
    ctx.drawVideo("film", t, {
      srcRect: [cx - cropW / 2, 0, cropW, 1080],
      dstRect: [0, 0, 1080, 1920],
      effects: [{ type: 'colorGrade', sCurve: 6 / 255, sharpen: 0.14 }],
    });
    if (frame >= 96) {
      const cut = Math.pow(clamp((frame - 110) / 14), 2);
      ctx.splitTitle("姿势要帅", {
        cx: 540, cy: 945, fontSize: 164, weight: 700,
        color: "#F3F9FF", slope: 0.244, splitOffset: cut * 240,
        sheenProgress: (frame - 96) / 20, sheenStrength: 0.25,
      });
      ctx.energySlash({
        glintX: -0.06 + 1.15 * smoothstep(frame, 102, 118),
        slope: 0.244, centerY: 0.492,
        strength: clamp((frame - 102) / 8), cut,
        sparkTime: frame - 102,
      });
    }
  },
  renderAudio(audio) {
    audio.addSubImpact(2.3, { gain: 0.35, freqHz: 54 });
    audio.setLimiter({ drive: 1.2, ceiling: 0.95 });
  },
});
```
''',
};
