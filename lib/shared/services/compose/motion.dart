// 职责: 为 Compose JS 标准库提供按绝对时间采样的动画、图形、粒子与场景转场。
// 关联文件:
//   lib/shared/services/compose/prelude.dart
//   lib/shared/services/compose/spec.dart
//   lib/shared/services/compose/draw_list.dart

import 'dart:convert';

import '../../models/editing/transitions.dart';

final _transitionPresets = jsonEncode({
  for (final entry in transitionPresets.entries)
    entry.key: {
      if (entry.value.direction) 'direction': true,
      if (entry.value.focus) 'focus': true,
      if (entry.value.params.isNotEmpty) 'params': entry.value.params.toList(),
      'mode': ?entry.value.shaderMode,
    },
});

final composeMotion =
    r'''
(function (std) {
  const tau = 2 * Math.PI;

  function colorString(channels) {
    return (
      '#' +
      [3, 0, 1, 2]
        .map(i =>
          Math.round(clamp(channels[i]) * 255)
            .toString(16)
            .padStart(2, '0')
        )
        .join('')
    );
  }

  // A CSS cubic Bézier maps x to time. Invert x before sampling y.
  function easing(e, field) {
    if (typeof e === 'function') {
      return e;
    }
    if (Array.isArray(e)) {
      const [x1, y1, x2, y2] = vector(field, e, 4);
      number(field, x1, 0, 1);
      number(field, x2, 0, 1);
      const at = (t, a, b) => 3 * t * (1 - t) * ((1 - t) * a + t * b) + t * t * t;
      return u => {
        let lo = 0,
          hi = 1;
        for (let i = 0; i < 24; i++) {
          const t = (lo + hi) / 2;
          if (at(t, x1, x2) < u) {
            lo = t;
          } else {
            hi = t;
          }
        }
        return at((lo + hi) / 2, y1, y2);
      };
    }
    switch (e) {
      case 'linear':
        return u => u;
      case 'easeInOutExpo':
        return u => u === 0 || u === 1 ? u :
          (u < 0.5 ? 0.5 * Math.pow(2, 20*u-10) : 1 - 0.5 * Math.pow(2, 10-20*u));
      case 'hold':
        return () => 0;
      case 'smooth':
        return u => smoothstep(u, 0, 1);
      case 'spring':
        return springEase;
      default:
        invalid(field, 'expected linear, hold, smooth, spring, easeInOutExpo, a cubic Bézier or a function');
    }
  }

  function track(field, keys, defaultEase) {
    if (!Array.isArray(keys) || keys.length < 2) {
      invalid(field, 'expected at least two keyframes');
    }
    const initial = keys[0]?.[1];
    const color = typeof initial === 'string',
      array = Array.isArray(initial);
    if (array && !initial.length) {
      invalid(field, 'empty vector');
    }
    const points = keys.map((key, i) => {
      const path = field + '[' + i + ']';
      if (!Array.isArray(key) || key.length < 2 || key.length > 3) {
        invalid(path, 'expected [progress,value,easing?]');
      }
      const t = number(path, key[0], 0, 1);
      if (i && t <= keys[i - 1][0]) {
        invalid(path, 'times must increase');
      }
      const v = color
        ? rgba(path, key[1])
        : array
          ? vector(path, key[1], initial.length)
          : [number(path, key[1])];
      return { t, v, ease: key.length === 3 ? easing(key[2], path) : defaultEase };
    });
    return p => {
      let lo = 0,
        hi = points.length - 1;
      while (hi - lo > 1) {
        const mid = (hi + lo) >> 1;
        if (points[mid].t <= p) {
          lo = mid;
        } else {
          hi = mid;
        }
      }
      const a = points[lo],
        b = points[hi];
      const u = p <= a.t ? 0 : p >= b.t ? 1 : number(field, a.ease((p - a.t) / (b.t - a.t)));
      const values = u === 1 ? b.v.slice() : a.v.map((v, i) => mix(v, b.v[i], u));
      return color ? colorString(values) : array ? values : values[0];
    };
  }

  const motionFields = new Set(['from','durationInFrames','iterations','alternate','easing']);
  function tracks(tracks, opts = {}) {
    options('motion.tracks', opts, motionFields);
    flag('motion.tracks.alternate', opts.alternate);
    const from = number('motion.tracks.from', opts.from ?? 0);
    const duration = integer('motion.tracks.durationInFrames', opts.durationInFrames, 2, Number.MAX_SAFE_INTEGER);
    const cycles = integer('motion.tracks.iterations', opts.iterations ?? 1, 1, Number.MAX_SAFE_INTEGER);
    const ease = easing(opts.easing ?? 'linear', 'motion.tracks.easing');
    if (!tracks || typeof tracks !== 'object' || Array.isArray(tracks) || !Object.keys(tracks).length) {
      invalid('motion.tracks', 'expected named tracks');
    }
    const entries = Object.keys(tracks).map(k => [k, track('motion.tracks.' + k, tracks[k], ease)]);
    const alternate = opts.alternate === true;
    return frame => {
      const t = clamp(number('motion.tracks.frame', frame) - from, 0, duration * cycles - 1);
      const cycle = Math.floor(t / duration);
      let p = clamp((t - cycle * duration) / (duration - 1));
      if (alternate && cycle % 2) {
        p = 1 - p;
      }
      const out = Object.create(null);
      for (const [key, sample] of entries) {
        out[key] = sample(p);
      }
      return out;
    };
  }

  const pathFields = new Set(['cubic','closed']);
  // Sample a polyline or connected cubic segments by distance, including tangent.
  function motionPath(points, opts = {}) {
    options('motion.path', opts, pathFields);
    flag('motion.path.cubic', opts.cubic);
    flag('motion.path.closed', opts.closed);
    if (!Array.isArray(points) || points.length < 2 || points.length > 1024) {
      invalid('motion.path.points', 'expected 2..1024 points');
    }
    const pts = points.map(p => vector('motion.path.points', p, 2));
    const table = [pts[0]],
      distances = [0];
    let length = 0;
    function add(p) {
      const q = table[table.length - 1];
      const d = Math.hypot(p[0] - q[0], p[1] - q[1]);
      if (d > 0) {
        length += d;
        distances.push(length);
        table.push(p);
      }
    }
    if (opts.cubic) {
      if ((pts.length - 1) % 3) {
        invalid('motion.path.points', 'expected 1 + 3n cubic points');
      }
      for (let i = 0; i + 3 < pts.length; i += 3) {
        for (let j = 1; j <= 48; j++) {
          const t = j / 48,
            s = 1 - t;
          add(
            [0, 1].map(
              k =>
                s * s * s * pts[i][k] +
                3 * s * s * t * pts[i + 1][k] +
                3 * s * t * t * pts[i + 2][k] +
                t * t * t * pts[i + 3][k]
            )
          );
        }
      }
    } else {
      pts.slice(1).forEach(add);
    }
    if (opts.closed) {
      add(pts[0]);
    }
    if (!(length > 0) || !Number.isFinite(length)) {
      invalid('motion.path.points', 'invalid path length');
    }
    return Object.freeze({
      length,
      at(progress) {
        const distance = clamp(number('motion.path.progress', progress)) * length;
        let lo = 0,
          hi = table.length - 1;
        while (hi - lo > 1) {
          const mid = (lo + hi) >> 1;
          if (distances[mid] <= distance) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
        const a = table[lo],
          b = table[hi],
          u = (distance - distances[lo]) / (distances[hi] - distances[lo]);
        return {
          position: [mix(a[0], b[0], u), mix(a[1], b[1], u)],
          rotation: Math.atan2(b[1] - a[1], b[0] - a[0]),
        };
      },
    });
  }

  const polygonFields = new Set(['center','radius','rotation','sides']);
  const starFields = new Set([...polygonFields,'innerRadius']);
  const ellipseFields = new Set([...polygonFields,'ry']);
  const waveFields = new Set(['center','radius','samples','cycles','phase','width']);
  function createShape(type, o = {}) {
    options('shape.create', o, type === 'wave' ? waveFields : type === 'star' ? starFields
      : type === 'ellipse' ? ellipseFields : polygonFields);
    const [cx, cy] = vector('shape.create.center', o.center ?? [0, 0], 2);
    const r = number('shape.create.radius', o.radius ?? 50, 0);
    const angle = number('shape.create.rotation', o.rotation ?? -Math.PI / 2);
    const pts = [];
    if (type === 'wave') {
      const steps = integer('shape.create.samples', o.samples ?? 64, 2, 1023);
      const cycles = number('shape.create.cycles', o.cycles ?? 1);
      const phase = number('shape.create.phase', o.phase ?? 0);
      const width = number('shape.create.width', o.width ?? 200, 0);
      for (let i = 0; i <= steps; i++) {
        pts.push([cx + width * (i / steps - 0.5), cy + r * Math.sin(phase + (tau * cycles * i) / steps)]);
      }
      return pts;
    }
    if (!['polygon', 'star', 'ellipse'].includes(type)) {
      invalid('shape.create.type', 'expected polygon, star, ellipse or wave');
    }
    const star = type === 'star';
    const n =
      integer('shape.create.sides', o.sides ?? (type === 'ellipse' ? 64 : 5), 3, star ? 512 : 1024) * (star ? 2 : 1);
    const inner = number('shape.create.innerRadius', o.innerRadius ?? r * 0.45, 0);
    const ry = type === 'ellipse' ? number('shape.create.ry', o.ry ?? r, 0) : r;
    for (let i = 0; i < n; i++) {
      const a = angle + (tau * i) / n,
        inset = star && i % 2;
      pts.push([cx + (inset ? inner : r) * Math.cos(a), cy + (inset ? inner : ry) * Math.sin(a)]);
    }
    return pts;
  }

  const morphFields = new Set(['samples','closed']);
  function morph(from, to, opts = {}) {
    options('shape.morph', opts, morphFields);
    flag('shape.morph.closed', opts.closed);
    const closed = opts.closed !== false;
    const a = motionPath(from, { closed }),
      b = motionPath(to, { closed });
    const n = integer('shape.morph.samples', opts.samples ?? 96, closed ? 3 : 2, 1024);
    const pairs = Array.from({ length: n }, (_, i) => {
      const t = i / (closed ? n : n - 1);
      return [a.at(t).position, b.at(t).position];
    });
    return progress => {
      const p = clamp(number('shape.morph.progress', progress));
      return pairs.map(([u, v]) => [mix(u[0], v[0], p), mix(u[1], v[1], p)]);
    };
  }

  function drawShape(ctx, points, paint = {}) {
    if (!Array.isArray(points) || points.length < 2 || points.length > 1024) {
      invalid('shape.draw.points', 'expected 2..1024 points');
    }
    const path = points.map((p, i) => {
      if (!Array.isArray(p) || p.length !== 2) { invalid('shape.draw.points', 'expected 2 coordinates'); }
      return [i === 0 ? 'M' : 'L', number('shape.draw.points', p[0]), number('shape.draw.points', p[1])];
    });
    flag('shape.draw.closed', paint.closed);
    const { closed = true, ...style } = paint;
    if (closed) {
      path.push(['Z']);
    }
    ctx.drawPath(path, style);
  }

  const repeatFields = new Set(['count','origin','step','columns','angle','sweep','radius','stagger','from','orient','frame']);
  function repeat(ctx, o, draw) {
    options('motion.repeat', o, repeatFields);
    flag('motion.repeat.orient', o.orient);
    const frame = number('motion.repeat.frame', o.frame ?? ctx.frame);
    const count = integer('motion.repeat.count', o.count, 1, 256);
    const origin = vector('motion.repeat.origin', o.origin ?? [0, 0], 2);
    const step = vector('motion.repeat.step', o.step ?? [0, 0], 2);
    const columns = integer('motion.repeat.columns', o.columns ?? count, 1, 256);
    const angle = number('motion.repeat.angle', o.angle ?? 0);
    const sweep = number('motion.repeat.sweep', o.sweep ?? tau);
    const radius = number('motion.repeat.radius', o.radius ?? 0, 0);
    const stagger = number('motion.repeat.stagger', o.stagger ?? 0, 0);
    const from = number('motion.repeat.from', o.from ?? 0);
    callback('motion.repeat.draw', draw);
    for (let i = 0; i < count; i++) {
      const f = frame - from - i * stagger;
      if (f < 0) {
        continue;
      }
      const a = angle + (sweep * i) / count;
      const x = origin[0] + step[0] * (i % columns) + radius * Math.cos(a);
      const row = o.columns === undefined ? i : Math.floor(i / columns);
      const y = origin[1] + step[1] * row + radius * Math.sin(a);
      ctx.layer({ position: [x, y], rotation: o.orient ? a : 0 }, c => withFrame(c, f, local => draw(local, i, f, local.t)));
    }
  }

  const rangeFields = new Set(['min','max']);
  function range(field, value, min) {
    if (typeof value === 'number') {
      number(field, value, min);
      return [value, value];
    }
    options(field, value, rangeFields);
    const low = number(field + '.min', value.min, min);
    return [low, number(field + '.max', value.max, low)];
  }

  function ramp(field, value, max) {
    const pair = Array.isArray(value) ? vector(field, value, 2) : [value, value];
    return pair.map((v, i) => number(field, v, 0, max, i));
  }

  const emitterFields = new Set(['kind','seed','burst','rate','startSec','durationSec','lifeSec','origin','area',
    'speed','angle','spread','acceleration','drag','size','alpha','trailSec','strokeWidth','blur','blendMode','color','endColor']);
  // Particle identity depends on birth index. A seek only visits potentially live particles.
  function emitter(o = {}) {
    options('motion.emitter', o, emitterFields);
    const kind = o.kind ?? 'circle';
    if (!['circle', 'rect', 'line'].includes(kind)) {
      invalid('motion.emitter.kind', 'expected circle, rect or line');
    }
    const seed = integer('motion.emitter.seed', o.seed ?? 1, 0, 4294967295);
    const burst = integer('motion.emitter.burst', o.burst ?? 0, 0, 4096);
    const rate = number('motion.emitter.rate', o.rate ?? (burst ? 0 : 60), 0, 1000000);
    const start = number('motion.emitter.startSec', o.startSec ?? 0);
    const duration = o.durationSec === undefined ? Infinity : number('motion.emitter.durationSec', o.durationSec, 0);
    const life = range('motion.emitter.lifeSec', o.lifeSec ?? 1, 0.0001);
    if (burst + Math.ceil(rate * Math.min(duration, life[1])) > 4096) {
      invalid('motion.emitter.rate', 'at most 4096 potentially live particles');
    }
    const origin =
      typeof o.origin === 'function'
        ? o.origin
        : o.origin === undefined
          ? null
          : vector('motion.emitter.origin', o.origin, 2);
    const [w, h] = vector('motion.emitter.area', o.area ?? [0, 0], 2);
    const speed = range('motion.emitter.speed', o.speed ?? {min:60, max:160}, 0);
    const angle = number('motion.emitter.angle', o.angle ?? -Math.PI / 2);
    const spread = number('motion.emitter.spread', o.spread ?? tau, 0, tau);
    const [ax, ay] = vector('motion.emitter.acceleration', o.acceleration ?? [0, 0], 2);
    const drag = number('motion.emitter.drag', o.drag ?? 0, 0);
    const size = ramp('motion.emitter.size', o.size ?? [4, 0], Infinity);
    const alpha = ramp('motion.emitter.alpha', o.alpha ?? [1, 0], 1);
    const trail = number('motion.emitter.trailSec', o.trailSec ?? 0.05, 0);
    const strokeWidth = number('motion.emitter.strokeWidth', o.strokeWidth ?? 2, 0);
    const blur = number('motion.emitter.blur', o.blur ?? 0, 0);
    const blendMode = o.blendMode ?? 'srcOver';
    const first = rgba('motion.emitter.color', o.color ?? '#FFF');
    const last = o.endColor === undefined ? first : rgba('motion.emitter.endColor', o.endColor);
    const stride = kind === 'circle' ? 7 : 8;

    // Closed form for v' = a - drag*v, with a stable zero-drag limit.
    function travel(v, a, t) {
      if (drag * t < 1e-6) {
        return v * t + (a * t * t) / 2;
      }
      const k = -Math.expm1(-drag * t) / drag;
      return v * k + (a * (t - k)) / drag;
    }

    // Snap arithmetic noise at exact birth/death boundaries (e.g. 0.3 - 0.1).
    const lastBirth = duration === Infinity ? Infinity : Math.ceil(duration * rate - 1e-10);
    return function (ctx, seconds = ctx.t) {
      const t = number('motion.emitter.time', seconds) - start;
      if (t < -1e-12) {
        return 0;
      }
      const begin = Math.max(0, Math.floor((t - life[1]) * rate + 1e-10) + 1);
      const end = Math.min(lastBirth, Math.floor(t * rate + 1e-10) + 1);
      const streams = rate > 0 ? Math.max(0, end - begin) : 0;
      const initial = t < life[1] - 1e-12 ? burst : 0;
      if (!initial && !streams) {
        return 0;
      }
      const items = new Float32Array((initial + streams) * stride);
      let cursor = 0;
      for (let i = 0; i < initial + streams; i++) {
        const index = i < initial ? i : burst + begin + i - initial;
        const birth = i < initial ? 0 : (index - burst) / rate;
        const random = rng(seed ^ Math.imul(index + 1, 0x9e3779b1));
        const age = Math.max(0, t - birth),
          lifetime = random.range(life[0], life[1]);
        if (age >= lifetime - 1e-12) {
          continue;
        }
        const u = age / lifetime;
        const center =
          typeof origin === 'function'
            ? vector('motion.emitter.origin', origin(start + birth), 2)
            : (origin ?? [ctx.width / 2, ctx.height / 2]);
        const x0 = center[0] + (random.next() - 0.5) * w,
          y0 = center[1] + (random.next() - 0.5) * h;
        const a = angle + spread * (random.next() - 0.5),
          velocity = random.range(speed[0], speed[1]);
        const vx = velocity * Math.cos(a),
          vy = velocity * Math.sin(a);
        const x = x0 + travel(vx, ax, age),
          y = y0 + travel(vy, ay, age);
        const r = Math.max(0, mix(size[0], size[1], u));
        if (kind === 'line') {
          const prior = Math.max(0, age - trail);
          items[cursor++] = x0 + travel(vx, ax, prior);
          items[cursor++] = y0 + travel(vy, ay, prior);
          items[cursor++] = x;
          items[cursor++] = y;
        } else if (kind === 'rect') {
          items[cursor++] = x - r;
          items[cursor++] = y - r;
          items[cursor++] = 2 * r;
          items[cursor++] = 2 * r;
        } else {
          items[cursor++] = x;
          items[cursor++] = y;
          items[cursor++] = r;
        }
        for (let k = 0; k < 3; k++) {
          items[cursor++] = mix(first[k], last[k], u);
        }
        items[cursor++] = clamp(mix(alpha[0], alpha[1], u) * mix(first[3], last[3], u));
      }
      if (cursor) {
        ctx.drawParticles({ kind, stride, items: items.subarray(0, cursor), strokeWidth, blur, blendMode });
      }
      return cursor / stride;
    };
  }

  std.motion = { tracks, path: motionPath, repeat, emitter };
  std.shape = { create: createShape, morph, draw: drawShape };

  const transitionFields = new Set(['type','from','to','progress','easing','direction','focus','params','effects']);
'''
    '  const transitions = new Map(Object.entries($_transitionPresets));\n'
    '  const effectFields = new Set(${jsonEncode(transitionEffects.toList())});\n'
    r'''
  for (const preset of transitions.values()) {
    preset.params = new Set(preset.params);
  }

  std.transition = function (ctx, o) {
    options('transition', o, transitionFields);
    callback('transition.from', o.from);
    callback('transition.to', o.to);
    const kind = o.type ?? 'fade', d = o.direction ?? 'left';
    const preset = transitions.get(kind);
    if (!preset) { invalid('transition.type', 'unknown transition'); }
    const params = options('transition.params', o.params ?? {}, preset.params);
    const fx = options('transition.effects', o.effects === undefined ? {} : o.effects, effectFields);
    for (const key in fx) {
      if (Object.hasOwn(fx, key)) { number('transition.effects.' + key, fx[key], 0, 1); }
    }
    if (o.direction !== undefined && !preset.direction && fx.motionBlur === undefined) {
      invalid('transition.direction', 'expected a directional preset or motionBlur');
    }
    if (o.focus !== undefined && !preset.focus && fx.radialBlur === undefined) {
      invalid('transition.focus', 'expected a focused preset or radialBlur');
    }
    const w = ctx.width, h = ctx.height, rect = [0, 0, w, h];
    const dx = d === 'left' ? -1 : d === 'right' ? 1 : 0;
    const dy = d === 'up' ? -1 : d === 'down' ? 1 : 0;
    if (!dx && !dy) { invalid('transition.direction', 'expected left, right, up or down'); }
    const focus = vector('transition.focus', o.focus ?? [w/2, h/2], 2);
    const center = [focus[0]/w, focus[1]/h];
    const toFocus = params.toFocus === undefined ? focus : vector('transition.params.toFocus', params.toFocus, 2);
    const zoom = number('transition.params.zoom', params.zoom ?? (kind === 'zoomIn' || kind === 'zoomOut' ? 2.4 : 1.35), 0.001);
    const blur = number('transition.params.blur', params.blur ?? 16, 0);
    if (kind === 'dipColor' || params.color !== undefined) { validateColor('transition.params.color', params.color); }
    function maskPath(path) {
      if (!(typeof path === 'string' && path.trim()) && !(Array.isArray(path) && path.length)) {
        invalid('transition.params.mask', 'expected a nonempty path or callback');
      }
      return path;
    }
    if (kind === 'mask' && typeof params.mask !== 'function') { maskPath(params.mask); }
    const raw = clamp(number('transition.progress', o.progress));
    const ease = easing(o.easing ?? 'linear', 'transition.easing');
    const p = raw === 0 || raw === 1 ? raw : clamp(number('transition.easing', ease(raw)));
    function scene(fn, options) {
      ctx.layer({opacity:1, rect, ...options}, c => {
        c.clipRect(rect);
        fn(c, p);
      });
    }
    if (p === 0 || p === 1) {
      scene(p === 0 ? o.from : o.to);
      return;
    }

    const peak = Math.sin(p * Math.PI);
    const pulse = kind === 'impact' ? peak * peak : peak;
    const shake = (fx.shake ?? (kind === 'impact' ? 0.85 : 0)) * pulse;
    const radial = (fx.radialBlur ?? (kind === 'radialBlur' ? 1 : 0)) * peak;
    const rgb = (fx.rgbSplit ?? (kind === 'rgbSplit' ? 1 : 0)) * peak;
    const flash = (fx.flash ?? (kind === 'impact' ? 0.32 : 0)) * Math.pow(peak, 6);
    const filters = [];
    const motionBlur = fx.motionBlur ?? (kind === 'whipPan' ? 0.8 : 0);
    if (motionBlur) {
      filters.push({type:'directionalBlur', amount:0.22*motionBlur*peak, mix:peak, angle:dx ? 0 : Math.PI/2});
    }
    if (radial) { filters.push({type:'radialBlur', center, strength:0.28*radial}); }
    if (rgb) { filters.push({type:'chromaticGlitch', shift:0.035*rgb, glitch:0}); }

    // Apply lens effects once to the composite, including the moving seam.
    function composite() {
      drawTransition();
      if (flash) { ctx.fillRect(rect, '#fff', {opacity:flash}); }
    }
    if (!shake && !filters.length) { composite(); return; }
    const layerOptions = {rect};
    if (filters.length) { layerOptions.effects = filters; }
    if (shake) {
      layerOptions.anchor = [w/2,h/2];
      layerOptions.position = [w*(0.5+0.04*shake*Math.sin(53*p)), h*(0.5+0.04*shake*Math.cos(37*p))];
      layerOptions.scale = 1 + 0.12*shake;
    }
    ctx.save();
    try {
      ctx.clipRect(rect);
      ctx.layer(layerOptions, composite);
    } finally { ctx.restore(); }

    function drawTransition() {
      const mode = preset.mode;
      if (mode !== undefined) {
        const pass = (incoming, opacity = 1) => scene(incoming ? o.to : o.from, {
          opacity, effects:[{type:'sceneTransition', mode, progress:p, incoming, center, direction:[dx,dy]}]
        });
        if (kind === 'flip' || kind === 'shutter') {
          pass(p >= 0.5);
        } else if (kind === 'split') {
          scene(o.to);
          pass(false);
        } else if (kind === 'cube' || kind === 'tunnel' || kind === 'particleDissolve') {
          pass(false);
          pass(true);
        } else if (['spin','swirl','ripple','stretch'].includes(kind)) {
          pass(false);
          pass(true, smoothstep(p, 0.25, 0.75));
        } else {
          scene(o.from);
          pass(true);
        }
        return;
      }
      if (kind === 'flashWhite' || kind === 'flashBlack' || kind === 'dipColor') {
        scene(p < 0.5 ? o.from : o.to);
        const color = kind === 'dipColor' ? params.color : kind === 'flashWhite' ? '#fff' : '#000';
        ctx.fillRect(rect, color, {opacity:1-Math.abs(2*p-1)});
      } else if (kind === 'push' || kind === 'whipPan') {
        const u = kind === 'push' ? p : smoothstep(p,0,1);
        scene(o.from,{position:[dx*w*u,dy*h*u]});
        scene(o.to,{position:[dx*w*(u-1),dy*h*(u-1)]});
      } else if (kind === 'wipe' || kind === 'mask') {
        scene(o.from);
        ctx.save();
        try {
          if (kind === 'mask') { ctx.clipPath(typeof params.mask === 'function' ? maskPath(params.mask(ctx,p)) : params.mask); }
          else { ctx.clipRect([dx<0?w*(1-p):0,dy<0?h*(1-p):0,dx?w*p:w,dy?h*p:h]); }
          scene(o.to);
        } finally { ctx.restore(); }
      } else {
        const a = {}, b = {opacity:p};
        if (kind === 'zoom' || kind === 'matchZoom' || kind === 'zoomIn' || kind === 'zoomOut') {
          a.position = a.anchor = focus;
          b.position = b.anchor = toFocus;
          a.scale = kind === 'zoomOut' ? 1 : mix(1,zoom,p);
          b.scale = kind === 'zoomIn' ? 1 : mix(kind === 'matchZoom' ? 1/zoom : zoom,1,p);
        } else if (kind === 'glitch') {
          a.effects = b.effects = [{type:'chromaticGlitch',shift:0.03*peak,glitch:peak,time:ctx.t}];
        } else if (kind === 'defocus') {
          a.blur = b.blur = blur*peak;
        } else if (kind === 'impact') {
          b.opacity = smoothstep(p,0.42,0.58);
        }
        scene(o.from,a);
        scene(o.to,b);
        if (kind === 'lightLeak') {
          ctx.drawRect(rect,{gradient:{type:'radial',center:[p*w,h/2],radius:Math.max(w,h),
            colors:['#FFFFFF',params.color ?? '#FF9D52','#00FF8222']},opacity:peak,blendMode:'screen'});
        }
      }
    }
  };
})(std);
''';
