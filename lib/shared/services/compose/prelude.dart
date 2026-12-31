// 职责: 构建代码合成沙箱的 JS 预置库（Layer 1 绘图上下文、数学/物理/样条/矩阵工具与 Layer 2 纯 JS 动效标准库 std.*）。
// 关联文件:
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/spec.dart
//   lib/shared/services/compose/motion.dart

import '../../models/editing/transitions.dart';
import 'camera_prelude.dart';
import 'components_prelude.dart';
import 'motion.dart';
import 'shader_prelude.dart';
import 'text_prelude.dart';

/// 注入到 QuickJS 的合成预置环境。
/// 暴露数学/物理/样条/矩阵工具、Layer 1 `ctx` 原语、Layer 2 `std.*` 动效组件、`Sequence`、`gpu.*` 与 `compose({...})` 注册入口。
final String composeJsPrelude =
    '''
(function (global) {
  'use strict';

  function clamp(x, lo, hi) {
    if (lo === undefined) lo = 0;
    if (hi === undefined) hi = 1;
    return x < lo ? lo : (x > hi ? hi : x);
  }

  function mix(a, b, u) {
    return a + (b - a) * u;
  }

  function smoothstep(x, a, b) {
    if (b === a) return x < a ? 0 : 1;
    var u = clamp((x - a) / (b - a), 0, 1);
    return u * u * (3 - 2 * u);
  }

  function easeInCubic(x, a, b) {
    if (a !== undefined && b !== undefined) {
      if (b === a) return x < a ? 0 : 1;
      x = clamp((x - a) / (b - a), 0, 1);
    } else {
      x = clamp(x, 0, 1);
    }
    return x * x * x;
  }

  function easeOutCubic(x, a, b) {
    if (a !== undefined && b !== undefined) {
      if (b === a) return x < a ? 0 : 1;
      x = clamp((x - a) / (b - a), 0, 1);
    } else {
      x = clamp(x, 0, 1);
    }
    var inv = 1 - x;
    return 1 - inv * inv * inv;
  }

  function easeInOutCubic(x, a, b) {
    if (a !== undefined && b !== undefined) {
      if (b === a) return x < a ? 0 : 1;
      x = clamp((x - a) / (b - a), 0, 1);
    } else {
      x = clamp(x, 0, 1);
    }
    return x < 0.5 ? 4 * x * x * x : 1 - Math.pow(-2 * x + 2, 3) / 2;
  }

  function easeOutQuart(u) {
    u = clamp(u, 0, 1);
    var inv = 1 - u;
    return 1 - inv * inv * inv * inv;
  }

  function easeInOutQuart(u) {
    u = clamp(u, 0, 1);
    return u < 0.5 ? 8 * u * u * u * u : 1 - Math.pow(-2 * u + 2, 4) / 2;
  }

  function easeOutExpo(u) {
    u = clamp(u, 0, 1);
    return u >= 1 ? 1 : 1 - Math.pow(2, -10 * u);
  }

  function easeOutBack(u, overshoot) {
    u = clamp(u, 0, 1);
    var c1 = overshoot === undefined ? 1.70158 : overshoot;
    var c3 = c1 + 1;
    return 1 + c3 * Math.pow(u - 1, 3) + c1 * Math.pow(u - 1, 2);
  }

  function easeOutBounce(u) {
    u = clamp(u, 0, 1);
    var n1 = 7.5625, d1 = 2.75;
    if (u < 1 / d1) return n1 * u * u;
    if (u < 2 / d1) return n1 * (u -= 1.5 / d1) * u + 0.75;
    if (u < 2.5 / d1) return n1 * (u -= 2.25 / d1) * u + 0.9375;
    return n1 * (u -= 2.625 / d1) * u + 0.984375;
  }

  function interp(x, xs, ys) {
    var n = xs.length;
    if (n === 0) return 0;
    if (x <= xs[0]) return ys[0];
    if (x >= xs[n - 1]) return ys[n - 1];
    var lo = 0, hi = n - 1;
    while (hi - lo > 1) {
      var mid = (lo + hi) >> 1;
      if (xs[mid] <= x) lo = mid; else hi = mid;
    }
    var span = xs[hi] - xs[lo];
    if (span === 0) return ys[lo];
    var t = (x - xs[lo]) / span;
    return ys[lo] + (ys[hi] - ys[lo]) * t;
  }

  // Remotion-style piecewise interpolation with extrapolation and optional easing
  function interpolate(value, inputRange, outputRange, opts) {
    var n = Math.min(inputRange.length, outputRange.length);
    if (n === 0) return 0;
    if (n === 1) return outputRange[0];
    var o = opts || {};
    var exL = o.extrapolateLeft || o.extrapolate || 'extend';
    var exR = o.extrapolateRight || o.extrapolate || 'extend';
    var easing = typeof o.easing === 'function' ? o.easing : null;

    var seg = 0;
    if (value <= inputRange[0]) {
      if (exL === 'clamp') return outputRange[0];
      seg = 0;
    } else if (value >= inputRange[n - 1]) {
      if (exR === 'clamp') return outputRange[n - 1];
      seg = n - 2;
    } else {
      var lo = 0, hi = n - 1;
      while (hi - lo > 1) {
        var mid = (lo + hi) >> 1;
        if (inputRange[mid] <= value) lo = mid; else hi = mid;
      }
      seg = lo;
    }
    var span = inputRange[seg + 1] - inputRange[seg];
    if (span === 0) return outputRange[seg];
    var t = (value - inputRange[seg]) / span;
    if (easing && t >= 0 && t <= 1) {
      t = easing(t);
    }
    return outputRange[seg] + (outputRange[seg + 1] - outputRange[seg]) * t;
  }

  // Analytical damped harmonic oscillator spring (Remotion-compatible semantics)
  function spring(opts) {
    var o = opts || {};
    var frame = (o.frame || 0) - (o.delay || 0);
    var from = o.from === undefined ? 0 : o.from;
    var to = o.to === undefined ? 1 : o.to;
    if (frame <= 0) return from;
    var fps = o.fps || 48;
    var cfg = o.config || {};
    var mass = Math.max(0.01, cfg.mass === undefined ? $springMass : cfg.mass);
    var stiffness = Math.max(0.01, cfg.stiffness === undefined ? $springStiffness : cfg.stiffness);
    var damping = Math.max(0.01, cfg.damping === undefined ? $springDamping : cfg.damping);
    var t = frame / fps;
    var w0 = Math.sqrt(stiffness / mass);
    var zeta = damping / (2 * Math.sqrt(stiffness * mass));
    var progress;
    if (zeta < 1) {
      var wd = w0 * Math.sqrt(1 - zeta * zeta);
      progress = 1 - Math.exp(-zeta * w0 * t) * (
        Math.cos(wd * t) + (zeta * w0 / wd) * Math.sin(wd * t)
      );
    } else if (Math.abs(zeta - 1) < 1e-5) {
      progress = 1 - Math.exp(-w0 * t) * (1 + w0 * t);
    } else {
      var sq = Math.sqrt(zeta * zeta - 1);
      var r1 = -w0 * (zeta - sq);
      var r2 = -w0 * (zeta + sq);
      progress = 1 - (r2 * Math.exp(r1 * t) - r1 * Math.exp(r2 * t)) / (r2 - r1);
    }
    if (cfg.overshootClamping) {
      progress = clamp(progress, 0, 1);
    }
    return from + (to - from) * progress;
  }

  // Easing maps a whole interval to one second, independent of the playback rate.
  function springEase(u, config) {
    if (u <= 0 || u >= 1) { return clamp(u); }
    return spring({frame:u, fps:1, config});
  }

'''
    r'''
  // Exact Fritsch-Carlson monotone cubic PCHIP interpolator
  function pchip(points) {
    var n = points.length;
    if (n === 0) return function () { return 0; };
    if (n === 1) { var c = points[0][1]; return function () { return c; }; }
    var xs = new Array(n), ys = new Array(n);
    for (var i = 0; i < n; i++) { xs[i] = points[i][0]; ys[i] = points[i][1]; }
    if (n === 2) {
      return function (x) { return interp(x, xs, ys); };
    }
    var h = new Array(n - 1);
    var delta = new Array(n - 1);
    for (var i = 0; i < n - 1; i++) {
      h[i] = xs[i + 1] - xs[i];
      delta[i] = (ys[i + 1] - ys[i]) / h[i];
    }
    var d = new Array(n);
    for (var i = 1; i < n - 1; i++) {
      if (delta[i - 1] * delta[i] <= 0) {
        d[i] = 0;
      } else {
        var w1 = 2 * h[i] + h[i - 1];
        var w2 = h[i] + 2 * h[i - 1];
        d[i] = (w1 + w2) / (w1 / delta[i - 1] + w2 / delta[i]);
      }
    }
    function edgeSlope(h0, h1, m0, m1) {
      var s = ((2 * h0 + h1) * m0 - h0 * m1) / (h0 + h1);
      if (s * m0 <= 0) return 0;
      if (m0 * m1 <= 0 && Math.abs(s) > Math.abs(3 * m0)) return 3 * m0;
      return s;
    }
    d[0] = edgeSlope(h[0], h[1], delta[0], delta[1]);
    d[n - 1] = edgeSlope(h[n - 2], h[n - 3], delta[n - 2], delta[n - 3]);
    return _buildHermiteEvaluator(xs, ys, d);
  }

  // Exact clamped cubic spline
  function cubicSpline(points) {
    var n = points.length;
    if (n === 0) return function () { return 0; };
    if (n === 1) { var c = points[0][1]; return function () { return c; }; }
    var xs = new Array(n), ys = new Array(n);
    for (var i = 0; i < n; i++) { xs[i] = points[i][0]; ys[i] = points[i][1]; }
    if (n === 2) {
      return function (x) { return interp(x, xs, ys); };
    }
    var h = new Array(n - 1);
    for (var i = 0; i < n - 1; i++) h[i] = xs[i + 1] - xs[i];
    var a = new Array(n), b = new Array(n), c = new Array(n), rhs = new Array(n);
    b[0] = 2 * h[0];
    c[0] = h[0];
    rhs[0] = 6 * ((ys[1] - ys[0]) / h[0]);
    for (var i = 1; i < n - 1; i++) {
      a[i] = h[i - 1];
      b[i] = 2 * (h[i - 1] + h[i]);
      c[i] = h[i];
      rhs[i] = 6 * ((ys[i + 1] - ys[i]) / h[i] - (ys[i] - ys[i - 1]) / h[i - 1]);
    }
    a[n - 1] = h[n - 2];
    b[n - 1] = 2 * h[n - 2];
    rhs[n - 1] = -6 * ((ys[n - 1] - ys[n - 2]) / h[n - 2]);
    for (var i = 1; i < n; i++) {
      var m = a[i] / b[i - 1];
      b[i] -= m * c[i - 1];
      rhs[i] -= m * rhs[i - 1];
    }
    var M = new Array(n);
    M[n - 1] = rhs[n - 1] / b[n - 1];
    for (var i = n - 2; i >= 0; i--) {
      M[i] = (rhs[i] - c[i] * M[i + 1]) / b[i];
    }
    var d = new Array(n);
    d[0] = 0;
    for (var i = 0; i < n - 1; i++) {
      if (i > 0) {
        d[i] = (ys[i + 1] - ys[i]) / h[i] - h[i] * (2 * M[i] + M[i + 1]) / 6;
      }
    }
    d[n - 1] = 0;
    return _buildHermiteEvaluator(xs, ys, d);
  }

  // Exact CubicHermiteSpline over [[x, y, slope], ...]
  function hermiteSpline(points) {
    var n = points.length;
    if (n === 0) return function () { return 0; };
    if (n === 1) { var c = points[0][1]; return function () { return c; }; }
    var xs = new Array(n), ys = new Array(n), ds = new Array(n);
    for (var i = 0; i < n; i++) {
      xs[i] = points[i][0];
      ys[i] = points[i][1];
      ds[i] = points[i][2];
    }
    return _buildHermiteEvaluator(xs, ys, ds);
  }

  function _buildHermiteEvaluator(xs, ys, ds) {
    var n = xs.length;
    return function (x) {
      var lo = 0, hi = n - 1;
      if (x <= xs[0]) { lo = 0; hi = 1; }
      else if (x >= xs[n - 1]) { lo = n - 2; hi = n - 1; }
      else {
        while (hi - lo > 1) {
          var mid = (lo + hi) >> 1;
          if (xs[mid] <= x) lo = mid; else hi = mid;
        }
      }
      var h = xs[hi] - xs[lo];
      var t = (x - xs[lo]) / h;
      var t2 = t * t;
      var t3 = t2 * t;
      var h00 = 2 * t3 - 3 * t2 + 1;
      var h10 = t3 - 2 * t2 + t;
      var h01 = -2 * t3 + 3 * t2;
      var h11 = t3 - t2;
      return h00 * ys[lo] + h10 * h * ds[lo] + h01 * ys[hi] + h11 * h * ds[hi];
    };
  }

  function rng(seed) {
    var s = (seed >>> 0) || 1;
    function next() {
      s = (s + 0x6D2B79F5) >>> 0;
      var t = Math.imul(s ^ (s >>> 15), 1 | s);
      t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    }
    return {
      next: next,
      range: function (a, b) { return a + (b - a) * next(); },
      normal: function () {
        var u = Math.max(1e-12, next());
        var v = next();
        return Math.sqrt(-2 * Math.log(u)) * Math.cos(6.283185307179586 * v);
      },
    };
  }

  // Column-major 4x4 matrix helpers for 2D/2.5D/3D perspective transforms
  var mat4 = {
    identity: function () {
      return [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1];
    },
    multiply: function (a, b) {
      var out = new Array(16);
      for (var c = 0; c < 4; c++) {
        for (var r = 0; r < 4; r++) {
          out[c * 4 + r] =
            a[0 * 4 + r] * b[c * 4 + 0] +
            a[1 * 4 + r] * b[c * 4 + 1] +
            a[2 * 4 + r] * b[c * 4 + 2] +
            a[3 * 4 + r] * b[c * 4 + 3];
        }
      }
      return out;
    },
    compose: function () {
      var acc = mat4.identity();
      for (var i = 0; i < arguments.length; i++) {
        acc = mat4.multiply(acc, arguments[i]);
      }
      return acc;
    },
    translate: function (x, y, z) {
      return [1,0,0,0, 0,1,0,0, 0,0,1,0, x || 0, y || 0, z || 0, 1];
    },
    scale: function (sx, sy, sz) {
      return [sx,0,0,0, 0, sy === undefined ? sx : sy, 0,0, 0,0, sz === undefined ? 1 : sz, 0, 0,0,0,1];
    },
    perspective: function (distance) {
      var d = distance === undefined ? 1000 : distance;
      var p = d === 0 ? 0 : -1 / d;
      return [1,0,0,0, 0,1,0,0, 0,0,1,p, 0,0,0,1];
    },
    rotateX: function (rad) {
      var c = Math.cos(rad), s = Math.sin(rad);
      return [1,0,0,0, 0,c,s,0, 0,-s,c,0, 0,0,0,1];
    },
    rotateY: function (rad) {
      var c = Math.cos(rad), s = Math.sin(rad);
      return [c,0,-s,0, 0,1,0,0, s,0,c,0, 0,0,0,1];
    },
    rotateZ: function (rad) {
      var c = Math.cos(rad), s = Math.sin(rad);
      return [c,s,0,0, -s,c,0,0, 0,0,1,0, 0,0,0,1];
    },
  };

  // 4x5 ColorFilter matrix helpers (compatible with Flutter ColorFilter.matrix)
  var colorMatrix = {
    identity: function () {
      return [1,0,0,0,0, 0,1,0,0,0, 0,0,1,0,0, 0,0,0,1,0];
    },
    grayscale: function (amount) {
      var a = amount === undefined ? 1 : clamp(amount, 0, 1);
      var inv = 1 - a;
      var r = 0.2126 * a, g = 0.7152 * a, b = 0.0722 * a;
      return [
        inv + r, g, b, 0, 0,
        r, inv + g, b, 0, 0,
        r, g, inv + b, 0, 0,
        0, 0, 0, 1, 0,
      ];
    },
    saturate: function (s) {
      var inv = 1 - s;
      var r = 0.2126 * inv, g = 0.7152 * inv, b = 0.0722 * inv;
      return [
        r + s, g, b, 0, 0,
        r, g + s, b, 0, 0,
        r, g, b + s, 0, 0,
        0, 0, 0, 1, 0,
      ];
    },
    brightness: function (bias) {
      var b = (bias || 0) * 255;
      return [1,0,0,0,b, 0,1,0,0,b, 0,0,1,0,b, 0,0,0,1,0];
    },
    contrast: function (c) {
      var t = (1 - c) * 127.5;
      return [c,0,0,0,t, 0,c,0,0,t, 0,0,c,0,t, 0,0,0,1,0];
    },
    sepia: function (amount) {
      var a = amount === undefined ? 1 : clamp(amount, 0, 1);
      var inv = 1 - a;
      return [
        inv + 0.393 * a, 0.769 * a, 0.189 * a, 0, 0,
        0.349 * a, inv + 0.686 * a, 0.168 * a, 0, 0,
        0.272 * a, 0.534 * a, inv + 0.131 * a, 0, 0,
        0, 0, 0, 1, 0,
      ];
    },
    invert: function (amount) {
      var a = amount === undefined ? 1 : clamp(amount, 0, 1);
      var s = 1 - 2 * a;
      var t = 255 * a;
      return [s,0,0,0,t, 0,s,0,0,t, 0,0,s,0,t, 0,0,0,1,0];
    },
  };

  function copyRect(r) {
    if (!Array.isArray(r) || r.length !== 4) {
      invalid('rect', 'expected [x, y, width, height]');
    }
    return r.slice();
  }

  function number(field, v, min = -Infinity, max = Infinity, index) {
    if (!Number.isFinite(v) || v < min || v > max) {
      if (index !== undefined) { field += '[' + index + ']'; }
      invalid(field, 'expected a finite number in [' + min + ', ' + max + ']');
    }
    return v;
  }

  function integer(field, v, min, max) {
    if (!Number.isInteger(v)) {
      invalid(field, 'expected an integer');
    }
    return number(field, v, min, max);
  }

  function vector(field, v, n) {
    if (!Array.isArray(v) || v.length !== n) {
      invalid(field, 'expected ' + n + ' coordinates');
    }
    return Array.from(v, x => number(field, x));
  }

  const hexColor = /^#(?:[a-f\d]{3}|[a-f\d]{6}|[a-f\d]{8})$/i;
  function validateColor(field, value) {
    if (typeof value !== 'string' || !hexColor.test(value)) {
      invalid(field, 'expected #RGB, #RRGGBB or #AARRGGBB');
    }
  }

  function rgba(field, value) {
    validateColor(field, value);
    const color = parseInt(value.slice(1), 16);
    if (value.length === 4) {
      return [(color >> 8) / 15, ((color >> 4) & 15) / 15, (color & 15) / 15, 1];
    }
    return [((color >> 16) & 255) / 255, ((color >> 8) & 255) / 255, (color & 255) / 255,
      value.length === 9 ? (color >>> 24) / 255 : 1];
  }

  function options(field, value, allowed) {
    if (!value || typeof value !== 'object' || Array.isArray(value)) {
      invalid(field, 'expected an options object');
    }
    for (const key in value) {
      if (!Object.hasOwn(value, key)) { continue; }
      if (!allowed.has(key)) { invalid(field + '.' + key, 'unknown option'); }
      if (value[key] === null) { invalid(field + '.' + key, 'omit unused options instead of passing null'); }
    }
    return value;
  }

  const textureFields = new Set(['scale','time','seed','colors']);
  const flowFields = new Set(['type','scale','time','seed','strength']);

  function checkFieldParams(field, p, flow) {
    options(field, p, flow ? flowFields : textureFields);
    if (p.scale !== undefined && number(field + '.scale', p.scale) <= 0) {
      invalid(field + '.scale', 'expected a positive scale');
    }
    if (p.time !== undefined) { number(field + '.time', p.time); }
    if (p.seed !== undefined) { integer(field + '.seed', p.seed, 0, 65535); }
    if (flow) {
      if (p.strength !== undefined) { number(field + '.strength', p.strength, 0, 1); }
    } else if (p.colors !== undefined) {
      if (!Array.isArray(p.colors) || p.colors.length !== 2) {
        invalid(field + '.colors', 'expected two hex colors');
      }
      validateColor(field + '.colors[0]', p.colors[0]);
      validateColor(field + '.colors[1]', p.colors[1]);
    }
  }

  function prepareEffects(ctx, op) {
    const effects=op.effects;
    if (!Array.isArray(effects)) { return; }
    for (let i = 0; i < effects.length; i++) {
      if (typeof effects[i]?.type === 'object') {
        if (op.effects === effects) { op.effects=effects.slice(); }
        op.effects[i]=shaderCall(ctx,effects[i].type,effects[i],'effect');
      } else if (effects[i]?.type === 'flowDisplacement') {
        checkFieldParams('effects[' + i + ']', effects[i], true);
      }
    }
  }

  function flag(field, value) {
    if (value !== undefined && typeof value !== 'boolean') {
      invalid(field, 'expected a boolean');
    }
  }

  function callback(field, fn) {
    if (typeof fn !== 'function') { invalid(field, 'expected a drawing callback'); }
  }

  function withFrame(ctx, frame, draw, duration) {
    const savedDuration=ctx._shaderDuration;
    ctx._shaderDuration=duration ?? savedDuration ?? ctx.durationFrames;
    const previous = ctx.frame;
    ctx.frame = frame;
    ctx.t = frame / ctx.fps;
    try {
      draw(ctx);
    } finally {
      ctx._shaderDuration=savedDuration;
      ctx.frame = previous;
      ctx.t = previous / ctx.fps;
    }
  }

  const sequenceFields = new Set(['from','durationInFrames']);
  const sceneFields = new Set([...sequenceFields,'draw']);
  function Sequence(ctx, opts, fn) {
    const o = options('sequence', opts, sequenceFields);
    callback('sequence.draw', fn);
    const from = number('sequence.from', o.from ?? 0);
    const duration = integer('sequence.durationInFrames', o.durationInFrames, 1, Number.MAX_SAFE_INTEGER);
    const local = ctx.frame - from;
    if (local < 0 || local >= duration) { return false; }
    const progress = duration === 1 ? 1 : clamp(local / (duration - 1));
    ctx.save();
    try {
      withFrame(ctx, local, c => fn(c, c.frame, c.t, progress),duration);
    } finally {
      ctx.restore();
    }
    return true;
  }

  function invalid(field, message) {
    var error = new TypeError(field + ': ' + message);
    error.field = field;
    throw error;
  }

  function checkPoints(points, field, sourceTimes) {
    if (!Array.isArray(points) || points.length < 2) {
      invalid(field, 'expected at least two [time, value] pairs');
    }
    points.forEach(function (pair, i) {
      if (!Array.isArray(pair) || pair.length !== 2 ||
          !Number.isFinite(pair[0]) || !Number.isFinite(pair[1]) ||
          (sourceTimes && (pair[0] < 0 || pair[1] < 0)) ||
          (i > 0 && pair[0] <= points[i - 1][0])) {
        invalid(field + '[' + i + ']', 'expected finite values and strictly increasing times');
      }
    });
  }

  var timeMaps = new WeakSet();
  function timeMap(points, opts) {
    checkPoints(points, 'timeMap.points', true);
    var mode = (opts && opts.interpolation) || 'linear';
    if (mode !== 'linear' && mode !== 'pchip') {
      invalid('timeMap.interpolation', 'expected linear or pchip');
    }
    var data = Object.freeze(points.map(function (p) { return Object.freeze(p.slice()); }));
    var evaluate = keyframes(data, { easing: mode });
    var ramp = Object.freeze({ points: data, interpolation: mode, at: evaluate });
    timeMaps.add(ramp);
    return ramp;
  }

  function keyframes(points, opts) {
    checkPoints(points, 'keyframes', false);
    var o = opts || {};
    var mode = o.easing || 'linear';
    var xs = points.map(function (p) { return p[0]; });
    var ys = points.map(function (p) { return p[1]; });
    var curve;
    if (mode === 'pchip' || mode === 'spline') {
      curve = mode === 'pchip' ? pchip(points) : cubicSpline(points);
    } else {
      var easing = typeof mode === 'function' ? mode :
        mode === 'smooth' ? function (u) { return smoothstep(u, 0, 1); } :
        mode === 'spring' ? u => springEase(u, o.config) : null;
      if (mode !== 'linear' && !easing) {
        invalid('keyframes.easing', 'expected linear, smooth, pchip, spline, spring or a function');
      }
      curve = function (x) { return interpolate(x, xs, ys, { easing: easing }); };
    }
    return function (x) {
      if (!Number.isFinite(x)) { invalid('keyframes.time', 'expected a finite time'); }
      if (x <= xs[0]) { return ys[0]; }
      if (x >= xs[xs.length - 1]) { return ys[ys.length - 1]; }
      return curve(x);
    };
  }

  // Layout and metadata requests suspend the current frame only. The host
  // answers from the declared sources or Flutter's paragraph engine.
  var maxTextLayouts = 64;
  var beats = new Map();
  var sourceInfo = new Map(), textLayouts = new Map();
  var pause = {}, pending = null;
  var staticGroups = new Map();
  function request(kind, key, args) {
    pending = { kind: kind, key: key, args: args };
    throw pause;
  }

  function layoutText(text, opts) {
    if (typeof text !== 'string') { invalid('layoutText.text', 'expected a string'); }
    var args = [text, opts || {}];
    var key = safeStringify(args);
    // Keep this frame's working set across retries, even for cached groups.
    batch.layoutKeys.add(key);
    if (batch.layoutKeys.size > maxTextLayouts) { throw pause; }
    var layout = textLayouts.get(key);
    if (!layout) { request('layout', key, args); }
    textLayouts.delete(key);
    textLayouts.set(key, layout);
    return Object.assign({}, layout, {
      caretAt: function (i) {
        if (!Number.isInteger(i) || i < 0 || i > text.length) {
          invalid('caretAt', 'index outside text');
        }
        return layout.carets[i];
      },
      boundsOf: function (start, end) {
        if (!Number.isInteger(start) || !Number.isInteger(end) ||
            start < 0 || end > text.length || start > end) {
          invalid('boundsOf', 'expected a valid half-open UTF-16 range');
        }
        var left = Infinity, top = Infinity, right = -Infinity, bottom = -Infinity;
        for (var i = start; i < end; i++) {
          var b = layout.glyphs[i];
          if (b[2] === 0 && b[3] === 0) { continue; }
          left = Math.min(left, b[0]); top = Math.min(top, b[1]);
          right = Math.max(right, b[0] + b[2]); bottom = Math.max(bottom, b[1] + b[3]);
        }
        var caret = layout.carets[start];
        return left === Infinity ? [caret[0], caret[1], 0, caret[2]] :
          [left, top, right - left, bottom - top];
      }
    });
  }

  function mediaSource(key, time, crop) {
    if (!sourceInfo.has(key)) { request('source', key, key); }
    var info = sourceInfo.get(key);
    return Object.assign({}, info, {
      key: key, time: time, rect: crop || [0, 0, info.width, info.height],
      at: function (t) {
        if (!Number.isFinite(t) || t < 0) { invalid('source.at', 'expected seconds >= 0'); }
        return mediaSource(key, t, crop);
      },
      freeze: function (t) { return this.at(t === undefined ? time : t); },
      crop: function (x, y, w, h) {
        if (![x,y,w,h].every(Number.isFinite) || w <= 0 || h <= 0 ||
            x < 0 || y < 0 || x+w > info.width || y+h > info.height) {
          invalid('source.crop', 'expected a positive rectangle inside the source');
        }
        return mediaSource(key, time, [x,y,w,h]);
      }
    });
  }

  function drawSource(ctx, media, opts) {
    var o = Object.assign({}, opts);
    var src = media.rect.slice();
    var ratio = src[2] / src[3];
    var w = o.width === undefined ? (o.height === undefined ? src[2] : o.height * ratio) : o.width;
    var h = o.height === undefined ? w / ratio : o.height;
    var center = o.center || [ctx.width / 2, ctx.height / 2];
    var dst = o.dstRect ? copyRect(o.dstRect) : [center[0]-w/2, center[1]-h/2, w, h];
    if (!dst.every(Number.isFinite) || dst[2] < 0 || dst[3] < 0) {
      invalid('draw.dstRect', 'expected [x,y,width,height] with non-negative dimensions');
    }
    if (dst[2] === 0 || dst[3] === 0) { return dst; }
    if (o.fit === 'cover') {
      var sw = Math.min(src[2], src[3] * dst[2] / dst[3]);
      var sh = Math.min(src[3], src[2] * dst[3] / dst[2]);
      var focus = o.focus || [0.5, 0.5];
      src = [src[0]+clamp(src[2]*focus[0]-sw/2,0,src[2]-sw),
             src[1]+clamp(src[3]*focus[1]-sh/2,0,src[3]-sh), sw, sh];
    } else if (o.fit === 'contain') {
      var dw = Math.min(dst[2], dst[3]*ratio), dh = dw / ratio;
      dst = [dst[0]+(dst[2]-dw)/2, dst[1]+(dst[3]-dh)/2, dw, dh];
    } else if (o.fit && o.fit !== 'stretch') {
      invalid('draw.fit', 'expected contain, cover or stretch');
    }
    delete o.width; delete o.height; delete o.center; delete o.fit; delete o.focus;
    o.srcRect = src; o.dstRect = dst;
    if (media.isImage) { ctx.drawImage(media.key, o); }
    else { ctx.drawVideo(media.key, media.time, o); }
    return dst;
  }

  function layer(ctx, opts, fn) {
    callback('layer.draw', fn);
    var o = opts || {};
    ctx.save();
    try {
      if (o.position) { ctx.translate(o.position[0], o.position[1]); }
      if (o.rotation) { ctx.rotate(o.rotation); }
      if (o.scale !== undefined) {
        if (Array.isArray(o.scale)) { ctx.scale(o.scale[0], o.scale[1]); }
        else { ctx.scale(o.scale); }
      }
      if (o.anchor) { ctx.translate(-o.anchor[0], -o.anchor[1]); }
      var composite = o.opacity !== undefined || o.blur || o.effects ||
        o.blendMode || o.colorMatrix || o.inverseMask;
      if (composite) {
        ctx.saveLayer({ rect: o.rect, opacity: o.opacity, blur: o.blur,
          effects: o.effects, blendMode: o.blendMode, colorMatrix: o.colorMatrix });
      }
      try {
        if (o.mask) { ctx.clipPath(o.mask); }
        fn(ctx);
        if (o.inverseMask) { ctx.drawPath(o.inverseMask, { color: '#fff', blendMode: 'dstOut' }); }
      } finally {
        if (composite) { ctx.restore(); }
      }
    } finally {
      ctx.restore();
    }
  }

  function schedule(ctx, entries, kind, delay = 0) {
    if (!Array.isArray(entries)) { invalid(kind, 'expected a list of scenes'); }
    number(kind + '.delayFrames', delay, 0);
    let cursor = 0;
    entries.forEach((entry, i) => {
      const field = kind + '[' + i + ']';
      options(field, entry, sceneFields);
      const from = number(field + '.from', entry.from ?? cursor) + i * delay;
      const durationInFrames = integer(field + '.durationInFrames', entry.durationInFrames, 1, Number.MAX_SAFE_INTEGER);
      callback(field + '.draw', entry.draw);
      Sequence(ctx, {from, durationInFrames}, entry.draw);
      if (kind === 'timeline') { cursor = from + durationInFrames; }
    });
  }

  function makeCtx(frame, cfg) {
    var ops = [];
    var ctx = {
      _ops: ops,
      frame: frame,
      absoluteFrame: frame,
      absoluteT: frame / cfg.fps,
      fps: cfg.fps,
      t: frame / cfg.fps,
      width: cfg.width,
      height: cfg.height,
      durationFrames: cfg.durationFrames,
      params: Object.freeze({...defaults, ...batch.binding?.params}),
      progress: batch.binding?.progress ?? frame / Math.max(1, cfg.durationFrames-1),
      drawInput: function (slot = 'input', opts = {}) {
        if (!(cfg.role === 'effect' && slot === 'input') &&
            !(cfg.role === 'transition' && (slot === 'from' || slot === 'to'))) {
          invalid('drawInput', 'expected input for effects or from/to for transitions');
        }
        ctx.saveLayer(opts);
        if (ctx.width !== cfg.width || ctx.height !== cfg.height) {
          ctx.scale(ctx.width / cfg.width, ctx.height / cfg.height);
        }
        ops.push({op:'save',editingInput:slot});
        ctx.restore();
        ctx.restore();
      },

      beat: function (key, timeSec) {
        if (typeof key !== 'string' || !Object.prototype.hasOwnProperty.call(cfg.sources || {}, key)) {
          invalid('beat', 'expected a declared audio source');
        }
        var t = timeSec === undefined ? ctx.t : timeSec;
        if (!Number.isFinite(t) || t < 0) { invalid('beat.timeSec', 'expected seconds >= 0'); }
        if (!beats.has(key)) { request('beat', key, key); }
        var data = beats.get(key), ms = t * 1000;
        var band = data.bands[Math.floor(ms / 10 + 1e-9)] || [0,0,0,0,0];
        var index = data.peaks.length - 1;
        while (index >= 0 && data.peaks[index].at > ms) { index--; }
        var hit = data.peaks[index], age = hit ? (ms-hit.at)/1000 : null;
        return { index:index, age:age, pulse:hit ? hit.strength*Math.exp(-age*12) : 0,
          energy:band[0]/1000, low:band[1]/1000, mid:band[2]/1000,
          high:band[3]/1000, transient:band[4]/1000 };
      },
      source: function (key) {
        if (typeof key !== 'string' || !Object.prototype.hasOwnProperty.call(cfg.sources || {}, key)) {
          invalid('source', 'undeclared source ' + key);
        }
        return mediaSource(key, 0);
      },
      draw: function (media, opts) { return drawSource(ctx, media, opts); },
      layoutText: layoutText,
      keyframes: function (points, opts) {
        var evaluate = typeof points === 'function' ? points : keyframes(points, opts);
        return evaluate(opts && opts.unit === 'frames' ? ctx.frame : ctx.t);
      },
      layer: function (opts, fn) { layer(ctx, opts, fn); },
      camera: function (opts, fn) {
        layer(ctx, { anchor: opts.focus, position: opts.center || [ctx.width/2, ctx.height/2],
          scale: opts.zoom, rotation: opts.rotation }, fn);
      },
      staticLayer: function (key, fn) {
        if (typeof key !== 'string' || !key || typeof fn !== 'function') {
          invalid('staticLayer', 'expected an immutable name and drawing callback');
        }
        var start = ops.length;
        ctx.saveLayer({textureKey:key, rect:[0,0,ctx.width,ctx.height]});
        ctx.cached(key, fn, true);
        ctx.restore();
        ops[start].groupLength = ops.length - start;
      },
      cached: function (key, fn, texture) {
        if (typeof key !== 'string' || !key) { invalid('cached.key', 'expected a nonempty string'); }
        key = (texture ? 'texture:' : 'ops:') + ctx.width + 'x' + ctx.height + ':' + key;
        if (!staticGroups.has(key)) {
          var start = ops.length;
          layer(ctx, {}, fn);
          var group = ops.splice(start);
          if (staticGroups.size >= 32) { staticGroups.delete(staticGroups.keys().next().value); }
          staticGroups.set(key, group);
        }
        staticGroups.get(key).forEach(function (op) { ops.push(Object.assign({}, op)); });
      },
      timeline: function (entries) { schedule(ctx, entries, 'timeline'); },
      parallel: function (entries) { schedule(ctx, entries, 'parallel'); },
      stagger: function (delayFrames, entries) { schedule(ctx, entries, 'stagger', delayFrames); },
      // ---- Layer 1: State & Transform Stack ----
      clear: function (color) {
        ops.push({ op: 'clear', color: color || '#000000' });
      },
      save: function () { ops.push({ op: 'save' }); },
      restore: function () { ops.push({ op: 'restore' }); },
      translate: function (dx, dy) {
        ops.push({ op: 'translate', dx: dx || 0, dy: dy || 0 });
      },
      rotate: function (angle, cx, cy) {
        var o = { op: 'rotate', angle: angle || 0 };
        if (cx !== undefined) o.cx = cx;
        if (cy !== undefined) o.cy = cy;
        ops.push(o);
      },
      scale: function (sx, sy, cx, cy) {
        var o = { op: 'scale', sx: sx === undefined ? 1 : sx, sy: sy === undefined ? sx : sy };
        if (cx !== undefined) o.cx = cx;
        if (cy !== undefined) o.cy = cy;
        ops.push(o);
      },
      skew: function (sx, sy) {
        ops.push({ op: 'skew', sx: sx || 0, sy: sy || 0 });
      },
      transform: function (matrix) {
        ops.push({ op: 'transform', matrix: Array.prototype.slice.call(matrix) });
      },

      // ---- Layer 1: Clipping & Offscreen Compositing ----
      clipRect: function (rect) {
        ops.push({ op: 'clipRect', rect: copyRect(rect) });
      },
      clipRRect: function (rect, radius) {
        var o = { op: 'clipRRect', rect: copyRect(rect) };
        if (Array.isArray(radius)) o.radii = radius;
        else o.radius = radius || 0;
        ops.push(o);
      },
      clipPath: function (path, opts) {
        ops.push(Object.assign({ op: 'clipPath', path: path }, opts || {}));
      },
      saveLayer: function (opts) {
        var o = Object.assign({ op: 'saveLayer' }, opts || {});
        if (o.rect) o.rect = copyRect(o.rect);
        if (o.effects) { prepareEffects(ctx,o); }
        ops.push(o);
      },

      // ---- Layer 1: Shapes & Vector Paths ----
      drawRect: function (rect, opts) {
        ops.push(Object.assign({ op: 'drawRect', rect: copyRect(rect) }, opts || {}));
      },
      fillRect: function (rect, color, opts) {
        ops.push(Object.assign({ op: 'drawRect', rect: copyRect(rect), style: 'fill', color: color || '#FFFFFF' }, opts || {}));
      },
      strokeRect: function (rect, color, strokeWidth, opts) {
        ops.push(Object.assign({ op: 'drawRect', rect: copyRect(rect), style: 'stroke', color: color || '#FFFFFF', strokeWidth: strokeWidth || 1 }, opts || {}));
      },
      drawRRect: function (rect, radius, opts) {
        var o = Object.assign({ op: 'drawRRect', rect: copyRect(rect) }, opts || {});
        if (Array.isArray(radius)) o.radii = radius;
        else o.radius = radius || 0;
        ops.push(o);
      },
      fillRRect: function (rect, radius, color, opts) {
        var o = Object.assign({ op: 'drawRRect', rect: copyRect(rect), style: 'fill', color: color || '#FFFFFF' }, opts || {});
        if (Array.isArray(radius)) o.radii = radius;
        else o.radius = radius || 0;
        ops.push(o);
      },
      strokeRRect: function (rect, radius, color, strokeWidth, opts) {
        var o = Object.assign({ op: 'drawRRect', rect: copyRect(rect), style: 'stroke', color: color || '#FFFFFF', strokeWidth: strokeWidth || 1 }, opts || {});
        if (Array.isArray(radius)) o.radii = radius;
        else o.radius = radius || 0;
        ops.push(o);
      },
      drawOval: function (cx, cy, rx, ry, opts) {
        ops.push(Object.assign({ op: 'drawOval', cx: cx, cy: cy, rx: rx, ry: ry === undefined ? rx : ry }, opts || {}));
      },
      fillOval: function (cx, cy, rx, ry, color, opts) {
        ops.push(Object.assign({ op: 'drawOval', cx: cx, cy: cy, rx: rx, ry: ry, style: 'fill', color: color || '#FFFFFF' }, opts || {}));
      },
      strokeOval: function (cx, cy, rx, ry, color, strokeWidth, opts) {
        ops.push(Object.assign({ op: 'drawOval', cx: cx, cy: cy, rx: rx, ry: ry, style: 'stroke', color: color || '#FFFFFF', strokeWidth: strokeWidth || 1 }, opts || {}));
      },
      drawLine: function (x1, y1, x2, y2, color, strokeWidth, opts) {
        ops.push(Object.assign({
          op: 'drawLine', x1: x1, y1: y1, x2: x2, y2: y2,
          style: 'stroke', color: color || '#FFFFFF', strokeWidth: strokeWidth || 1,
        }, opts || {}));
      },
      drawPath: function (path, opts) {
        ops.push(Object.assign({ op: 'drawPath', path: path }, opts || {}));
      },

      // ---- Layer 1: Rich Text ----
      drawText: function (textOrSpans, opts) {
        if (Array.isArray(textOrSpans)) {
          ops.push(Object.assign({ op: 'drawText', spans: textOrSpans }, opts || {}));
        } else {
          ops.push(Object.assign({ op: 'drawText', text: String(textOrSpans == null ? '' : textOrSpans) }, opts || {}));
        }
      },

      // ---- Layer 1: Media, Shaders & Batch GPU Primitives ----
      drawVideo: function (source, timeSec, opts) {
        var o = Object.assign({ op: 'drawVideo', source: source, timeSec: timeSec || 0 }, opts || {});
        if (o.srcRect) o.srcRect = copyRect(o.srcRect);
        if (o.dstRect) o.dstRect = copyRect(o.dstRect);
        if (o.effects) { prepareEffects(ctx,o); }
        ops.push(o);
      },
      drawImage: function (source, opts) {
        var o = Object.assign({ op: 'drawImage', source: source }, opts || {});
        if (o.srcRect) o.srcRect = copyRect(o.srcRect);
        if (o.dstRect) o.dstRect = copyRect(o.dstRect);
        if (o.effects) { prepareEffects(ctx,o); }
        ops.push(o);
      },
      drawMesh: function (mesh, opts = {}) {
        ops.push(shaderCall(ctx,mesh,opts,'drawMesh'));
      },
      drawShader: function (shaderName, opts = {}) {
        const local = ctx.width !== cfg.width || ctx.height !== cfg.height;
        if (typeof shaderName !== 'string') {
          drawFragment(ctx,ops,shaderName,opts);
          return;
        }
        if (opts?.inputs !== undefined) { invalid('drawShader.inputs', 'expected a dual-input fragment handle'); }
        var o = Object.assign({ op: 'drawShader', shader: shaderName }, opts || {});
        if (o.rect) o.rect = copyRect(o.rect);
        else if (local) { o.rect = [0,0,ctx.width,ctx.height]; }
        if (shaderName === 'noise' || shaderName === 'fbm' || shaderName === 'voronoi') {
          if (o.params !== undefined) { checkFieldParams('params', o.params, false); }
        }
        ops.push(o);
      },
      drawParticles: function (opts) {
        ops.push(batchOp('drawParticles', opts, ['items']));
      },
      drawVertices: function (opts) {
        ops.push(batchOp('drawVertices', opts, ['positions','colors','indices']));
      },
      drawAtlas: function (source, opts) {
        ops.push(batchOp('drawAtlas', Object.assign({}, opts, { source: source }),
          ['transforms','rects','colors']));
      },

      // ---- Convenience Timeline Helper ----
      sequence: function (from, durationInFrames, fn) {
        return Sequence(ctx, { from: from, durationInFrames: durationInFrames }, fn);
      },
    };
    return ctx;
  }

'''
    '\n$composeTextPrelude\n$composeComponentsPrelude\n$composeCameraPrelude\n'
    r'''
  const std = {
    layout: { flex, align },
    text: { animated: animatedText, typewriter, karaoke },
    camera: { perspective, shake: cameraShake },
    fx: { ambientBg, glow, rimLight, cardFlip3D },
    chart: { bar: barChart, progressRing },
  };
'''
    '\n$composeMotion\n$composeShaderPrelude\n'
    r'''
  function makeAudio() {
    var plan = { events: [], limiter: { drive: 1.0, ceiling: 0.96 }, crossfadeCut: null };
    return {
      _plan: plan,
      addClip: function (source, opts) {
        if (opts && opts.timeMap !== undefined && !timeMaps.has(opts.timeMap)) {
          invalid('addClip.timeMap', 'expected a timeMap() result');
        }
        plan.events.push(Object.assign({ kind: 'clip', source: source }, opts || {}));
      },
      addTap: function (atSec, opts) {
        if (opts && opts.pitchHz !== undefined && (!Number.isFinite(opts.pitchHz) || opts.pitchHz <= 0)) {
          invalid('addTap.pitchHz', 'expected a positive number');
        }
        plan.events.push(Object.assign({ kind: 'tap', atSec: atSec }, opts || {}));
      },
      addSweep: function (atSec, durationSec, opts) {
        plan.events.push(Object.assign({ kind: 'sweep', atSec: atSec, durationSec: durationSec }, opts || {}));
      },
      addSubImpact: function (atSec, opts) {
        if (opts && opts.decaySec !== undefined &&
            (!Number.isFinite(opts.decaySec) || opts.decaySec <= 0 || opts.decaySec > 300)) {
          invalid('addSubImpact.decaySec', 'expected seconds in (0, 300]');
        }
        plan.events.push(Object.assign({ kind: 'subImpact', atSec: atSec }, opts || {}));
      },
      addSparkle: function (atSec, durationSec, opts) {
        plan.events.push(Object.assign({ kind: 'sparkle', atSec: atSec, durationSec: durationSec }, opts || {}));
      },
      addPcm: function (atSec, samples, opts) {
        var arr = samples instanceof Float32Array || samples instanceof Float64Array
          ? samples.slice() : Array.isArray(samples) ? samples : Array.prototype.slice.call(samples);
        plan.events.push(Object.assign({ kind: 'pcm', atSec: atSec, samples: arr }, opts || {}));
      },
      setCrossfadeCut: function (opts) {
        plan.crossfadeCut = Object.assign({}, opts || {});
      },
      setLimiter: function (opts) {
        plan.limiter = Object.assign({ drive: 1.0, ceiling: 0.96 }, opts || {});
      },
    };
  }

  var registered = null, defaults = {};
  function compose(definition) {
    if (!definition || typeof definition !== 'object') {
      throw new TypeError('compose() expects an object with config and renderFrame.');
    }
    if (!definition.config || typeof definition.config !== 'object') {
      throw new TypeError('compose() requires a config object.');
    }
    if (typeof definition.renderFrame !== 'function') {
      throw new TypeError('compose() requires a renderFrame(ctx, frame, t) function.');
    }
    registered = definition;
    defaults = Object.fromEntries(Object.entries(definition.config.params ?? {}).map(([k,v])=>[k,v.default]));
  }

  global.clamp = clamp;
  global.mix = mix;
  global.smoothstep = smoothstep;
  global.easeInCubic = easeInCubic;
  global.easeOutCubic = easeOutCubic;
  global.easeInOutCubic = easeInOutCubic;
  global.easeOutQuart = easeOutQuart;
  global.easeInOutQuart = easeInOutQuart;
  global.easeOutExpo = easeOutExpo;
  global.easeOutBack = easeOutBack;
  global.easeOutBounce = easeOutBounce;
  global.interp = interp;
  global.interpolate = interpolate;
  global.spring = spring;
  global.pchip = pchip;
  global.cubicSpline = cubicSpline;
  global.hermiteSpline = hermiteSpline;
  global.rng = rng;
  global.mat4 = mat4;
  global.colorMatrix = colorMatrix;
  global.Sequence = Sequence;
  global.keyframes = keyframes;
  global.timeMap = timeMap;
  global.std = std;
  global.gpu = gpu;
  global.compose = compose;

  function safeStringify(value) {
    return JSON.stringify(value, function (_k, v) {
      if (typeof v === 'number' && !Number.isFinite(v)) {
        throw new RangeError('Non-finite number in compose payload');
      }
      return v;
    });
  }

  // Imported packages replace only declared media slots. Keep the script's drawing code intact.
  global.__compose_bind_assets = function (entries) {
    const sources = {...registered.config.sources};
    for (const [key, id] of entries) {
      if (!Object.hasOwn(sources,key)) { invalid('sources','unknown asset slot'); }
      sources[key] = {asset_id:id};
    }
    registered = {...registered,config:{...registered.config,sources}};
  };

  global.__compose_get_config = function () {
    if (!registered) {
      throw new Error('Script did not call compose({ config, renderFrame }).');
    }
    shadersSealed=true;
    if (!shaderDefs.length) { return safeStringify(registered.config); }
    const defs=shaderDefs.splice(0);
    return packPayload({config:registered.config,programs:defs},defs,true);
  };

  // Keep numeric buffers out of JSON. Copy mutable views at the drawing call,
  // so the same scratch buffer can be reused for the next frame.
  function batchOp(kind, opts, fields) {
    var op = Object.assign({ op: kind }, opts);
    fields.forEach(function (field) {
      var data = op[field];
      if (ArrayBuffer.isView(data)) {
        if (!(data instanceof Float32Array || data instanceof Float64Array ||
              data instanceof Uint32Array || data instanceof Uint16Array)) {
          invalid(kind + '.' + field, 'expected Float32/64Array or Uint16/32Array');
        }
        op[field] = data.slice();
      }
    });
    return op;
  }

  // Each packet contains one JSON string followed by its binary buffers.
  // Keep the indices local to the packet, including after a host request.
  function packPayload(value, ops, programs = false) {
    var packet = [null];
    for (var i = 0; i < ops.length; i++) {
      var op = ops[i];
      if (op.op !== 'drawParticles' && op.op !== 'drawAtlas' && op.op !== 'drawVertices' &&
          op.kind !== 'pcm' && !programs) { continue; }
      Object.keys(op).forEach(function (field) {
        var view = op[field];
        if (!ArrayBuffer.isView(view)) { return; }
        var type = view instanceof Float32Array ? 'f32' :
          view instanceof Float64Array ? 'f64' : view instanceof Uint32Array ? 'u32' : 'u16';
        op[field] = { bufferIndex: packet.length, type: type };
        packet.push(view);
      });
    }
    packet[0] = safeStringify(value);
    return packet;
  }

  // Only construct paths after serialization has failed.
  function nonFiniteField(value, path, seen) {
    if (typeof value === 'number' && !Number.isFinite(value)) { return path; }
    if (!value || typeof value !== 'object' || seen.has(value)) { return; }
    seen.add(value);
    for (var key of Object.keys(value)) {
      var child = Array.isArray(value) ? path + '[' + key + ']' : path ? path + '.' + key : key;
      var issue = nonFiniteField(value[key], child, seen);
      if (issue) { return issue; }
    }
  }

  var batch;
  global.__compose_render_frames = function (frames, answer, budget, binding) {
    if (!registered) { throw new Error('Script did not call compose().'); }
    if (frames) {
      batch = { binding, frames: frames, out: [], remaining: budget, layoutKeys: new Set() };
    } else {
      if (!batch || !pending) { throw new Error('No pending frame'); }
      if (pending.kind === 'beat') {
        beats.set(pending.key, answer);
      } else if (pending.kind === 'source') {
        sourceInfo.set(pending.key, answer);
      } else {
        if (textLayouts.size >= maxTextLayouts) { textLayouts.delete(textLayouts.keys().next().value); }
        textLayouts.set(pending.key, answer);
      }
    }
    var cfg = registered.config;
    while (batch.out.length < batch.frames.length) {
      var f = batch.frames[batch.out.length];
      var ctx = makeCtx(f, cfg);
      pending = null;
      try {
        var result = registered.renderFrame(ctx, f, f / cfg.fps);
        if (result && typeof result.then === 'function') {
          invalid('renderFrame', 'expected a synchronous frame callback');
        }
        if (pending || batch.layoutKeys.size > maxTextLayouts) { throw pause; }
        var packet = packPayload({frame: f, ops: ctx._ops}, ctx._ops);
        // The context contains closures which reference it. Drop the large
        // drawing graph immediately, without waiting for cycle collection.
        ctx._ops.length = 0;
        batch.out.push(packet);
        batch.layoutKeys.clear();
        var bytes = packet[0].length * 2;
        for (var i = 1; i < packet.length; i++) { bytes += packet[i].byteLength; }
        batch.remaining -= bytes;
        if (batch.remaining < bytes) { break; }
      } catch (e) {
        if (batch.layoutKeys.size > maxTextLayouts) {
          batch = null;
          return safeStringify({ code: 'resource_limit', frame: f, field: 'layoutText',
            error: 'Expected at most ' + maxTextLayouts + ' distinct text layouts per frame.' });
        }
        if (e === pause && pending) {
          return safeStringify({ request: pending.kind, args: pending.args, frame: f });
        }
        var failed = batch.out.length;
        batch = null;
        if (e instanceof RangeError && e.message === 'Non-finite number in compose payload') {
          for (var j = 0; j < ctx._ops.length; j++) {
            var op = ctx._ops[j], field = nonFiniteField(op, '', new Set());
            if (field) {
              return safeStringify({error:String(e), frame:f, op_index:j, op:op.op, field:field});
            }
          }
        }
        ctx._ops.length = 0;
        return scriptFailure(e, {frame:f, batch_index:failed, field:e && e.field});
      }
    }
    var done = batch.out;
    batch = null;
    return done;
  };

  function scriptFailure(e, details) {
    // QuickJS can throw null if it cannot allocate an exception object.
    // Scripts may also throw null explicitly, so don't assert an OOM in that case.
    var memory = e && e.name === 'InternalError' && /out of memory/i.test(e.message);
    details.code = memory ? 'memory_limit' : 'invalid_script';
    details.error = e === null ? 'QuickJS raised null without details (possible heap exhaustion or explicit throw null)' : String(e);
    return safeStringify(details);
  }

  global.__compose_render_audio = function (params) {
    if (!registered) {
      throw new Error('Script did not call compose({ config, renderFrame }).');
    }
    var audio = makeAudio();
    audio.params = Object.freeze({...defaults, ...params});
    try {
      if (typeof registered.renderAudio === 'function') {
        registered.renderAudio(audio);
      }
      return packPayload(audio._plan, audio._plan.events);
    } catch (e) {
      var field = e && e.field;
      if (e instanceof RangeError) { field = field || nonFiniteField(audio._plan, 'audio', new Set()); }
      return scriptFailure(e, {field:field});
    }
  };
})(globalThis);
''';
