// 职责: 构建代码合成沙箱的 JS 预置库（Layer 1 绘图上下文、数学/物理/样条/矩阵工具与 Layer 2 纯 JS 动效标准库 std.*）。
// 关联文件:
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/spec.dart
//   lib/shared/services/compose/motion.dart

import 'motion.dart';
import 'shader_prelude.dart';

/// 注入到 QuickJS 的合成预置环境。
/// 暴露数学/物理/样条/矩阵工具、Layer 1 `ctx` 原语、Layer 2 `std.*` 动效组件、`Sequence` 与 `compose({...})` 注册入口。
const String composeJsPrelude =
    r'''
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
    var mass = Math.max(0.01, cfg.mass === undefined ? 1 : cfg.mass);
    var stiffness = Math.max(0.01, cfg.stiffness === undefined ? 180 : cfg.stiffness);
    var damping = Math.max(0.01, cfg.damping === undefined ? 18 : cfg.damping);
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

  function parseHexRgb(hex, fallback) {
    if (typeof hex !== 'string') return fallback || [255, 255, 255];
    var s = hex.trim();
    if (s.charAt(0) === '#') {
      var h = s.slice(1);
      if (h.length === 3) {
        h = h.replace(/./g, c => c + c);
      }
      if (h.length === 6) {
        return [
          parseInt(h.slice(0, 2), 16),
          parseInt(h.slice(2, 4), 16),
          parseInt(h.slice(4, 6), 16),
        ];
      }
      if (h.length === 8) {
        return [
          parseInt(h.slice(2, 4), 16),
          parseInt(h.slice(4, 6), 16),
          parseInt(h.slice(6, 8), 16),
        ];
      }
    }
    return fallback || [255, 255, 255];
  }

  function rgbaStr(r, g, b, a) {
    return 'rgba(' + Math.round(clamp(r, 0, 255)) + ',' +
      Math.round(clamp(g, 0, 255)) + ',' +
      Math.round(clamp(b, 0, 255)) + ',' +
      clamp(a, 0, 1).toFixed(4) + ')';
  }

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
    if (duration!==undefined) { ctx._shaderDuration=duration; }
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
        mode === 'spring' ? function (u) {
          return spring({ frame: u * 48, fps: 48, config: o.config });
        } : null;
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
        key = (texture ? 'texture:' : 'ops:') + key;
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
        if (typeof shaderName !== 'string') {
          ops.push(shaderCall(ctx,shaderName,opts,'drawShader'));
          return;
        }
        var o = Object.assign({ op: 'drawShader', shader: shaderName }, opts || {});
        if (o.rect) o.rect = copyRect(o.rect);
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

  // =========================================================================
  // Layer 2: Pure JS Motion-Graphics Standard Library (`std.*`)
  // Built 100% on top of Layer 1 orthogonal primitives — zero Dart coupling!
  // =========================================================================
  const textPaint = ['fontFamily','italic','weight','letterSpacing','lineHeight','color','gradient',
    'strokeColor','strokeWidth','strokeGradient','shadow','blendMode','colorMatrix','blur','opacity'];
  const textOptions = new Set([...textPaint,'frame','from','stagger','durationInFrames','timestampsSec','enter',
    'x','y','anchorX','anchorY','align','fontSize','maxWidth','maxHeight','maxLines','minFontSize',
    'autoFit','safeMargin','split','keywords','highlightColor','sheenProgress']);
  const enterTracks = ['x','y','scale','opacity','blur','rotation'];
  const enterFields = new Set([...enterTracks,'easing','config']);
  function validateTimestamp(value, index) {
    number('animatedText.timestampsSec', value, 0, Infinity, index);
  }

  function animatedText(ctx, value, opts = {}) {
    const o = options('animatedText', opts, textOptions);
    const split = o.split ?? 'grapheme';
    if (!['grapheme','word','line'].includes(split)) { invalid('animatedText.split', 'expected grapheme, word or line'); }
    const runs = Array.isArray(value) ? value : [{text:value}];
    runs.forEach((r,i) => {
      if (!r || typeof r.text !== 'string') { invalid('animatedText.text['+i+']', 'expected a text span'); }
      if (r.fontSize !== undefined) { number('animatedText.text['+i+'].fontSize', r.fontSize, 0.001, 4096); }
    });
    const text = runs.map(r => r.text).join('');
    const margin = number('animatedText.safeMargin', o.safeMargin ?? 0, 0);
    const width = number('animatedText.maxWidth', o.maxWidth ?? ctx.width-2*margin, 1, 65536);
    const height = number('animatedText.maxHeight', o.maxHeight ?? ctx.height-2*margin, 1);
    const font = number('animatedText.fontSize', o.fontSize ?? 48, 0.001, 4096);
    const min = number('animatedText.minFontSize', o.minFontSize ?? Math.min(12,font), 0.001, font);
    const frame = number('animatedText.frame', o.frame ?? ctx.frame);
    const from = number('animatedText.from', o.from ?? 0);
    const stagger = number('animatedText.stagger', o.stagger ?? 2, 0);
    const duration = integer('animatedText.durationInFrames', o.durationInFrames ?? 12, 1, Number.MAX_SAFE_INTEGER);
    const enter = options('animatedText.enter', o.enter ?? {}, enterFields);
    const easing = enter.easing ?? 'easeOutCubic';
    if (!['linear','spring','easeOutCubic'].includes(easing)) {
      invalid('animatedText.enter.easing','expected linear, spring or easeOutCubic');
    }
    for (const key of enterTracks) {
      if (enter[key] === undefined) { continue; }
      const field = 'animatedText.enter.' + key;
      const pair = vector(field, enter[key], 2);
      if (key === 'opacity' || key === 'blur' || key === 'scale') {
        pair.forEach(v => number(field, v, 0, key === 'opacity' ? 1 : Infinity));
      }
    }
    number('animatedText.blur', o.blur ?? 0, 0);
    number('animatedText.opacity', o.opacity ?? 1, 0, 1);
    if (o.sheenProgress !== undefined) { number('animatedText.sheenProgress', o.sheenProgress); }
    if (o.maxLines !== undefined) { integer('animatedText.maxLines', o.maxLines, 1, 1000); }
    flag('animatedText.autoFit', o.autoFit);
    flag('animatedText.italic', o.italic);
    if (o.align !== undefined && !['left','center','right','justify'].includes(o.align)) {
      invalid('animatedText.align', 'expected left, center, right or justify');
    }
    if (o.weight !== undefined) { number('animatedText.weight',o.weight,0,1000); }
    if (o.lineHeight !== undefined) { number('animatedText.lineHeight',o.lineHeight,0,100); }
    if (o.letterSpacing !== undefined) { number('animatedText.letterSpacing',o.letterSpacing,-4096,4096); }
    if (o.fontFamily !== undefined && typeof o.fontFamily !== 'string') {
      invalid('animatedText.fontFamily','expected a string');
    }
    if (o.keywords !== undefined && !Array.isArray(o.keywords)) { invalid('animatedText.keywords','expected an array'); }
    if (o.timestampsSec !== undefined) {
      if (!Array.isArray(o.timestampsSec)) { invalid('animatedText.timestampsSec','expected an array of seconds'); }
      o.timestampsSec.forEach(validateTimestamp);
    }
    var box, styled;
    function measure(size) {
      styled = runs.map(function(r) {
        return Object.assign({}, r, {fontSize:(r.fontSize || font)*size/font});
      });
      return ctx.layoutText(text, {_split:split, _runs:styled, fontSize:size, maxWidth:width,
        align:o.align, weight:o.weight, italic:o.italic, fontFamily:o.fontFamily,
        lineHeight:o.lineHeight, letterSpacing:o.letterSpacing, maxLines:o.maxLines});
    }
    function fits(b) {
      return !b.truncated && b.height <= height && b.lines.every(function(l){ return l.width <= width+0.01; });
    }
    var size = font;
    box = measure(size);
    if (o.autoFit && !fits(box)) {
      var hi = font, lo = min;
      for (var j=0; j<10 && hi-lo>0.25; j++) {
        var mid=(lo+hi)/2;
        if (fits(measure(mid))) { lo=mid; } else { hi=mid; }
      }
      size=lo; box=measure(size);
    }
    const left = number('animatedText.x',o.x ?? margin) - box.width*number('animatedText.anchorX',o.anchorX ?? 0,0,1);
    const top = number('animatedText.y',o.y ?? margin) - box.height*number('animatedText.anchorY',o.anchorY ?? 0,0,1);
    const style = {align:'left',fontSize:size};
    for (const key of textPaint) {
      if (o[key] !== undefined) { style[key] = o[key]; }
    }
    var highlights=[];
    (o.keywords || []).forEach(function(keyword) {
      if (typeof keyword !== 'string' || !keyword) { invalid('animatedText.keywords','expected nonempty strings'); }
      for (var at=text.indexOf(keyword);at>=0;at=text.indexOf(keyword,at+keyword.length)) {
        highlights.push([at,at+keyword.length]);
      }
    });
    box.ranges.forEach(function(range,i){
      var start=range[0], end=range[1], b=box.boundsOf(start,end);
      const time = o.timestampsSec?.[i] === undefined ? from+i*stagger : o.timestampsSec[i]*ctx.fps;
      const f = frame-time;
      if (f < 0) { return; }
      const u = duration === 1 ? 1 : clamp(f/(duration-1));
      const p = easing === 'spring' && u<1 ? spring({frame:f,fps:ctx.fps,config:enter.config}) :
        easing === 'linear' ? u : easeOutCubic(u);
      function at(key, base) {
        var a=enter[key];
        return a===undefined ? base : mix(a[0],a[1],p);
      }
      var x=left+b[0]+b[2]/2+at('x',0), y=top+b[1]+b[3]/2+at('y',0);
      var ink=Object.assign({},style,{x:x,y:y,anchorX:0.5,anchorY:0.5,blur:Math.max(0,at('blur',o.blur||0)),
        opacity:(o.opacity===undefined ? 1 : o.opacity)*clamp(at('opacity',easeOutCubic(u)))});
      var offset=0, parts=[];
      styled.forEach(function(run){
        var a=offset; offset+=run.text.length;
        if (offset<=start || a>=end) { return; }
        var part=Object.assign({},run,{text:run.text.slice(Math.max(0,start-a),end-a)});
        if (highlights.some(function(h){return h[1]>start && h[0]<end;})) { part.color=o.highlightColor || '#FFD65A'; }
        parts.push(part);
      });
      if (o.sheenProgress !== undefined) {
        var edge=left+(width+160)*o.sheenProgress-80;
        ink.gradient={type:'linear',from:[edge-80,y],to:[edge+80,y],colors:[
          parts[0].color || o.color || '#FFFFFF','#FFFFFF',parts[0].color || o.color || '#FFFFFF']};
      }
      var angle=at('rotation',0), scale=at('scale',1);
      if (angle || scale!==1) {
        ctx.save(); ctx.rotate(angle,x,y); ctx.scale(scale,scale,x,y);
      }
      ctx.drawText(parts,ink);
      if (angle || scale!==1) { ctx.restore(); }
    });
    return {width:box.width,height:box.height,fontSize:size,count:box.ranges.length,truncated:!fits(box)};
  }

  const ambientFields = new Set(['base','glows','grain','seed']);
  const glowFields = new Set(['x','y','falloff','strength','color']);
  const titleFields = new Set(['cx','cy','fontSize','fontFamily','weight','color','strokeWidth',
    'slope','splitOffset','sheenProgress','sheenStrength','shadeStrength','shadeColor','opacity']);
  const slashColors = ['haloColor','coreColor','flashColor','sparkColor'];
  const slashFields = new Set(['glintX','slope','centerY','strength','cut',...slashColors,
    'seed','sparkFrame','sparkCount']);
  const shakeFields = new Set(['frame','intensity','strength','rotation','seed']);

  const flexFields = new Set(['direction','items','gap','align']);
  const itemFields = new Set(['width','height','flex']);
  const alignFields = new Set(['width','height','alignment','inset']);
  const anchors = ['topLeft','topCenter','topRight','centerLeft','center','centerRight',
    'bottomLeft','bottomCenter','bottomRight'];

  function layoutRect(field, rect) {
    if (!Array.isArray(rect) || rect.length !== 4 || !rect.every(Number.isFinite) ||
        rect[2] < 0 || rect[3] < 0) {
      invalid(field, 'expected [x,y,width,height] with non-negative dimensions');
    }
  }

  function align(rect, opts = {}) {
    layoutRect('align.rect', rect);
    const o = options('align', opts, alignFields);
    const anchor = anchors.indexOf(o.alignment ?? 'center');
    if (anchor < 0) { invalid('align.alignment', 'expected a nine-point alignment'); }
    const inset = number('align.inset', o.inset ?? 0, 0);
    const w = rect[2] - 2 * inset, h = rect[3] - 2 * inset;
    if (w < 0 || h < 0) { invalid('align.inset', 'inset exceeds the parent bounds'); }
    const width = number('align.width', o.width ?? w, 0);
    const height = number('align.height', o.height ?? h, 0);
    return [rect[0] + inset + (w-width) * (anchor % 3) / 2,
            rect[1] + inset + (h-height) * Math.floor(anchor / 3) / 2, width, height];
  }

  function flex(rect, opts) {
    layoutRect('flex.rect', rect);
    const o = options('flex', opts, flexFields);
    const row = (o.direction ?? 'row') === 'row';
    if (!row && o.direction !== 'column') { invalid('flex.direction', 'expected row or column'); }
    const gap = number('flex.gap', o.gap ?? 0, 0);
    const align = o.align ?? 'start';
    if (align !== 'start' && align !== 'center' && align !== 'end') {
      invalid('flex.align', 'expected start, center or end');
    }
    const items = o.items;
    if (!Array.isArray(items)) { invalid('flex.items', 'expected an array'); }
    const main = row ? 'width' : 'height', cross = row ? 'height' : 'width';
    const extent = row ? rect[3] : rect[2];
    let remaining = (row ? rect[2] : rect[3]) - gap * (items.length - 1);
    let total = 0;
    for (let i = 0; i < items.length; i++) {
      const field = 'flex.items[' + i + ']';
      const item = options(field, items[i], itemFields);
      if (item[cross] !== undefined) { number(field + '.' + cross, item[cross], 0); }
      if (item.flex === undefined) {
        remaining -= number(field + '.' + main, item[main], 0);
      } else {
        if (item[main] !== undefined || number(field + '.flex', item.flex) <= 0) {
          invalid(field + '.flex', 'use a positive weight instead of a fixed ' + main);
        }
        total += item.flex;
      }
    }
    let cursor = row ? rect[0] : rect[1];
    const factor = align === 'center' ? 0.5 : align === 'end' ? 1 : 0;
    return items.map(item => {
      const size = item[main] ?? Math.max(0, remaining) * (item.flex / total);
      const span = item[cross] ?? extent;
      const offset = (row ? rect[1] : rect[0]) + (extent - span) * factor;
      const box = row ? [cursor, offset, size, span] : [offset, cursor, span, size];
      cursor += size + gap;
      return box;
    });
  }

  var std = {
    flex, align,
    animatedText: animatedText,
    ambientBg: function (ctx, opts = {}) {
      options('ambientBg', opts, ambientFields);
      if (opts.base !== undefined) { validateColor('ambientBg.base', opts.base); }
      number('ambientBg.grain', opts.grain ?? 0.004, 0, 1);
      number('ambientBg.seed', opts.seed ?? 3);
      if (opts.glows !== undefined) {
        if (!Array.isArray(opts.glows) || opts.glows.length > 3) {
          invalid('ambientBg.glows', 'expected up to three lights');
        }
        opts.glows.forEach((g, i) => {
          const field = 'ambientBg.glows[' + i + ']';
          options(field, g, glowFields);
          number(field+'.x', g.x);
          number(field+'.y', g.y);
          number(field+'.falloff', g.falloff, 0);
          number(field+'.strength', g.strength, 0);
          validateColor(field+'.color', g.color);
        });
      }
      ctx.drawShader('proceduralBg', { params: opts });
    },

    glow: function (ctx, cx, cy, w, h, opts) {
      var o = opts || {};
      var opacity = o.opacity === undefined ? 0.4 : o.opacity;
      if (opacity <= 0.001) return;
      ctx.drawRRect(
        [cx - w / 2, cy - h / 2, w, h],
        o.radius === undefined ? 24 : o.radius,
        {
          style: 'fill',
          color: o.color || '#8974FF',
          opacity: opacity,
          blur: o.blur === undefined ? 26 : o.blur,
          blendMode: o.blendMode || 'srcOver',
        }
      );
    },

    rimLight: function (ctx, rect, radius, opts) {
      var r = copyRect(rect);
      var o = opts || {};
      var opacity = o.opacity === undefined ? 1 : clamp(o.opacity, 0, 1);
      if (opacity <= 0.001) return;
      var width = o.width === undefined ? 3 : o.width;
      var spread = Math.max(1, o.spread === undefined ? 170 : o.spread);
      var centerX = r[0] + (o.centerX || 0);
      var rgb = parseHexRgb(o.color || '#B3DDFF', [179, 221, 255]);
      var half = width / 2;
      ctx.drawRRect(
        [r[0] + half, r[1] + half, r[2] - width, r[3] - width],
        radius || 0,
        {
          style: 'stroke',
          strokeWidth: width,
          gradient: {
            type: 'linear',
            from: [centerX - spread * 2.2, r[1]],
            to: [centerX + spread * 2.2, r[1]],
            colors: [
              rgbaStr(rgb[0], rgb[1], rgb[2], 0),
              rgbaStr(rgb[0], rgb[1], rgb[2], 0.45 * opacity),
              rgbaStr(rgb[0], rgb[1], rgb[2], opacity),
              rgbaStr(rgb[0], rgb[1], rgb[2], 0.45 * opacity),
              rgbaStr(rgb[0], rgb[1], rgb[2], 0),
            ],
            stops: [0.0, 0.30, 0.50, 0.70, 1.0],
          },
        }
      );
    },

    tapRipple: function (ctx, cx, cy, progress, opts) {
      var u = progress || 0;
      if (u <= 0 || u >= 1) return;
      var o = opts || {};
      var minR = o.minRadius === undefined ? 17 : o.minRadius;
      var maxR = o.maxRadius === undefined ? 91 : o.maxRadius;
      var r = minR + (maxR - minR) * (1 - (1 - u) * (1 - u));
      ctx.fillOval(cx, cy, r, r, o.fillColor || '#A9CDFF', {
        opacity: (70 / 255) * (1 - u),
      });
      ctx.strokeOval(cx, cy, r, r, o.strokeColor || '#D8EAFF', o.strokeWidth === undefined ? 4 : o.strokeWidth, {
        opacity: 1 - u,
      });
    },

    // Diagonal split metallic sheen title built from Layer 1 clipPath + gradient drawText
    splitTitle: function (ctx, text, opts) {
      if (!text) { return; }
      var o = options('splitTitle', opts ?? {}, titleFields);
      const opacity = number('splitTitle.opacity',o.opacity ?? 1,0,1);
      const cx = number('splitTitle.cx',o.cx ?? ctx.width/2);
      const cy = number('splitTitle.cy',o.cy ?? ctx.height/2);
      const fontSize = number('splitTitle.fontSize',o.fontSize ?? 164,0.001);
      const weight = number('splitTitle.weight',o.weight ?? 800,0,1000);
      const slope = number('splitTitle.slope',o.slope ?? 0.244);
      const splitOffset = number('splitTitle.splitOffset',o.splitOffset ?? 0);
      const sheenProgress = number('splitTitle.sheenProgress',o.sheenProgress ?? -1);
      const sheenStrength = number('splitTitle.sheenStrength',o.sheenStrength ?? 0,0,1);
      const shadeStrength = number('splitTitle.shadeStrength',o.shadeStrength ?? (o.shadeColor ? 1 : 0),0,1);
      const strokeWidth = number('splitTitle.strokeWidth',o.strokeWidth ?? 4,0);
      for (const key of ['color','shadeColor']) {
        if (o[key] !== undefined && (typeof o[key] !== 'string' || !/^#[0-9a-f]{6}$/i.test(o[key]))) {
          invalid('splitTitle.'+key, 'expected #RRGGBB');
        }
      }
      if (opacity <= 0.001) { return; }
      const baseRgb = parseHexRgb(o.color ?? '#F3F9FF');
      var topCol = rgbaStr(baseRgb[0], baseRgb[1], baseRgb[2], 1);
      var botCol = rgbaStr(
        baseRgb[0] * (1 - 0.22 * shadeStrength),
        baseRgb[1] * (1 - 0.22 * shadeStrength) + 7 * shadeStrength,
        baseRgb[2] * (1 - 0.22 * shadeStrength) + 16 * shadeStrength,
        1
      );
      if (o.shadeColor !== undefined) {
        var shade = parseHexRgb(o.shadeColor);
        botCol = rgbaStr(mix(baseRgb[0],shade[0],shadeStrength),
          mix(baseRgb[1],shade[1],shadeStrength), mix(baseRgb[2],shade[2],shadeStrength), 1);
      }
      var metalGrad = {
        type: 'linear',
        units: 'bounds',
        from: [0, 0],
        to: [0, 1],
        colors: [topCol, botCol],
      };
      var showSheen = sheenStrength > 0.005 && sheenProgress > -0.6 && sheenProgress < 1.8;
      var sheenGrad = showSheen ? {
        type: 'linear',
        units: 'bounds',
        from: [sheenProgress - 0.22, -0.3],
        to: [sheenProgress + 0.22, 1.3],
        colors: [
          'rgba(220,240,255,0)',
          rgbaStr(220, 240, 255, sheenStrength * 0.45),
          'rgba(220,240,255,0)',
        ],
        stops: [0.0, 0.5, 1.0],
      } : null;

      var extent = Math.max(ctx.width, ctx.height) * 2.5;
      var xL = cx - extent;
      var xR = cx + extent;
      var yL = cy - slope * (xL - cx);
      var yR = cy - slope * (xR - cx);
      var sides = [-1, 1];
      for (var i = 0; i < 2; i++) {
        var side = sides[i];
        var farY = side > 0 ? cy + extent : cy - extent;
        var clipD = 'M' + xL + ',' + yL + 'L' + xR + ',' + yR + 'L' + xR + ',' + farY + 'L' + xL + ',' + farY + 'Z';
        ctx.save();
        ctx.translate(-side * splitOffset, side * splitOffset);
        ctx.clipPath(clipD);
        ctx.drawText(text, {
          x: cx,
          y: cy,
          anchorX: 0.5,
          anchorY: 0.5,
          fontSize: fontSize,
          fontFamily: o.fontFamily,
          weight: weight,
          strokeWidth: strokeWidth,
          gradient: metalGrad,
          opacity: opacity,
        });
        if (sheenGrad) {
          ctx.drawText(text, {
            x: cx,
            y: cy,
            anchorX: 0.5,
            anchorY: 0.5,
            fontSize: fontSize,
            fontFamily: o.fontFamily,
            weight: weight,
            blendMode: 'plus',
            gradient: sheenGrad,
            opacity: opacity,
          });
        }
        ctx.restore();
      }
    },

    // Additive GPU glint beam + JS-generated deterministic flying spark particles
    energySlash: function (ctx, opts) {
      const o = options('energySlash', opts ?? {}, slashFields);
      const strength = number('energySlash.strength',o.strength ?? 1,0,1);
      const cut = number('energySlash.cut',o.cut ?? 0,0,1);
      const slope = number('energySlash.slope',o.slope ?? 0.244);
      const centerY = number('energySlash.centerY',o.centerY ?? 0.492);
      const glintX = number('energySlash.glintX',o.glintX ?? 0.5);
      const sparkFrame = number('energySlash.sparkFrame',o.sparkFrame ?? -1);
      const sparkCount = integer('energySlash.sparkCount',o.sparkCount ?? 140,0,300);
      const seed = integer('energySlash.seed',o.seed ?? 197,0,4294967295);
      for (const key of slashColors) {
        if (o[key] !== undefined) { validateColor('energySlash.'+key,o[key]); }
      }
      if (strength <= 0.001 && cut <= 0.001) { return; }

      ctx.drawShader('beamGlint', {
        blendMode: 'plus',
        params: {
          glintX: glintX,
          slope: slope,
          centerY: centerY,
          strength: strength,
          cut: cut,
          haloColor: o.haloColor,
          coreColor: o.coreColor,
          flashColor: o.flashColor,
        },
      });

      if (sparkFrame > 0 && sparkCount > 0) {
        var rand = rng(seed);
        var sx = ctx.width / 540.0;
        var sy = ctx.height / 960.0;
        var cyRef = centerY * 960.0;
        var sc = o.sparkColor ? parseHexRgb(o.sparkColor, [168, 209, 255]) : [168, 209, 255];
        var sr = sc[0] / 255, sg = sc[1] / 255, sb = sc[2] / 255;
        var items = new Float32Array(sparkCount * 8);
        var used = 0;
        for (var j = 0; j < sparkCount; j++) {
          var x = rand.range(0, 540);
          var y = cyRef - (x - 270) * slope * sx / sy;
          var dx = rand.range(0, 5);
          var dy = rand.normal() * 4;
          var jitter = rand.range(-1, 2);
          var bright = rand.range(80 / 255, 1.0);
          var age = sparkFrame - x * 0.021 - jitter;
          if (age > 0 && age < 20) {
            x += age * dx;
            y += age * dy;
            var fade = (1.0 - age / 20.0) * bright;
            items[used++] = x * sx;
            items[used++] = y * sy;
            items[used++] = (x + dx * 1.4) * sx;
            items[used++] = (y + dy * 1.4) * sy;
            items[used++] = clamp(sr * fade, 0, 1);
            items[used++] = clamp(sg * fade, 0, 1);
            items[used++] = clamp(sb * fade, 0, 1);
            items[used++] = 1;
          }
        }
        if (used > 0) {
          ctx.drawParticles({
            kind: 'line',
            stride: 8,
            blendMode: 'plus',
            strokeWidth: Math.max(1.2, 1.6 * sx),
            items: items.subarray(0, used),
          });
        }
      }
    },

    typewriter: function (ctx, lines, charCount, opts) {
      var o = opts || {};
      var remaining = Math.floor(charCount || 0);
      if (remaining <= 0) return;
      var x = o.x || 0;
      var y = o.y || 0;
      var fontSize = o.fontSize || 48;
      var lineStep = o.lineStep || fontSize * 1.38;
      var colors = o.colors || null;
      var style = { fontSize: fontSize, fontFamily: o.fontFamily, weight: o.weight || 600 };
      for (var j = 0; j < lines.length && remaining > 0; j++) {
        var chars = Array.from(lines[j]);
        var visible = remaining >= chars.length ? lines[j] : chars.slice(0, remaining).join('');
        if (!visible) continue;
        var yy = y + j * lineStep;
        ctx.drawText(visible, Object.assign({}, style, {
          x: x, y: yy, anchorX: 0, anchorY: 0.5,
          color: colors && colors[j] ? colors[j] : o.color || '#FFFFFF',
          opacity: o.opacity === undefined ? 1 : o.opacity,
        }));
        remaining -= chars.length;
        if (remaining <= 0 && o.showCursor) {
          var box = ctx.layoutText(visible, style);
          var caret = box.caretAt(visible.length);
          var curX = x + caret[0] + (o.cursorGap === undefined ? fontSize * 0.1 : o.cursorGap);
          var curY = yy - box.height / 2 + caret[1] + caret[2] / 2;
          var curW = o.cursorWidth || Math.max(3, fontSize * 0.065);
          var curH = o.cursorHeight || fontSize * 1.02;
          ctx.fillRRect([curX, curY - curH / 2, curW, curH], curW / 2, o.cursorColor || '#9ED8FF');
        }
      }
    },

    cameraShake: function (ctx, opts, draw) {
      const o = options('cameraShake', opts, shakeFields);
      callback('cameraShake.draw', draw);
      const frame = number('cameraShake.frame', o.frame ?? ctx.frame);
      const intensity = number('cameraShake.intensity', o.intensity ?? 12, 0);
      const strength = number('cameraShake.strength', o.strength ?? 1, 0, 1);
      const rotation = number('cameraShake.rotation', o.rotation ?? 0.012, 0);
      const seed = integer('cameraShake.seed', o.seed ?? 77, 0, 4294967295);
      const random = rng(seed + Math.floor(frame) * 31);
      const offset = () => (random.next() * 2 - 1) * strength;
      const dx = offset() * intensity, dy = offset() * intensity;
      const angle = offset() * rotation;
      ctx.save();
      try {
        ctx.translate(dx, dy);
        if (angle) { ctx.rotate(angle, ctx.width / 2, ctx.height / 2); }
        draw(ctx);
      } finally { ctx.restore(); }
    },

    progressRing: function (ctx, cx, cy, radius, progress, opts) {
      var o = opts || {};
      var sw = o.strokeWidth || 12;
      var u = clamp(progress || 0, 0, 1);
      if (o.trackColor !== 'none') {
        ctx.strokeOval(cx, cy, radius, radius, o.trackColor || 'rgba(255,255,255,0.16)', sw);
      }
      if (u > 0.001) {
        // Circle path starting from 12 o'clock clockwise
        var d = 'M' + cx + ',' + (cy - radius) +
          'A' + radius + ',' + radius + ' 0 1 1 ' + cx + ',' + (cy + radius) +
          'A' + radius + ',' + radius + ' 0 1 1 ' + cx + ',' + (cy - radius);
        ctx.drawPath(d, {
          style: 'stroke',
          strokeWidth: sw,
          strokeCap: o.strokeCap || 'round',
          color: o.color || '#56B4FF',
          gradient: o.gradient,
          trimStart: 0,
          trimEnd: u,
          opacity: o.opacity === undefined ? 1 : o.opacity,
          shadow: o.shadow,
        });
      }
      if (o.label !== undefined && o.label !== null) {
        ctx.drawText(String(o.label), {
          x: cx,
          y: cy,
          anchorX: 0.5,
          anchorY: 0.5,
          fontSize: o.fontSize || radius * 0.45,
          weight: o.weight || 700,
          color: o.labelColor || '#FFFFFF',
        });
      }
    },

    cardFlip3D: function (ctx, cx, cy, progress, renderFront, renderBack, opts) {
      var o = opts || {};
      callback('cardFlip3D.front', renderFront);
      callback('cardFlip3D.back', renderBack);
      var u = clamp(number('cardFlip3D.progress', progress));
      var angle = u * Math.PI;
      var showBack = u >= 0.5;
      var persp = o.perspective === undefined ? 1200 : o.perspective;
      var m = mat4.compose(
        mat4.translate(cx, cy, 0),
        mat4.perspective(persp),
        mat4.rotateY(showBack ? angle - Math.PI : angle),
        mat4.translate(-cx, -cy, 0)
      );
      ctx.save();
      ctx.transform(m);
      try {
        (showBack ? renderBack : renderFront)(ctx, u);
      } finally {
        ctx.restore();
      }
    },

    karaokeText: function (ctx, text, progress, opts) {
      var o = opts || {};
      var u = clamp(progress || 0, 0, 1);
      var x = o.x === undefined ? ctx.width / 2 : o.x;
      var y = o.y === undefined ? ctx.height * 0.8 : o.y;
      var fontSize = o.fontSize || 64;
      var anchorX = o.anchorX === undefined ? 0.5 : o.anchorX;
      var anchorY = o.anchorY === undefined ? 0.5 : o.anchorY;
      var style = Object.assign({}, o, {
        x: x, y: y, fontSize: fontSize, anchorX: anchorX, anchorY: anchorY,
      });
      ctx.drawText(text, Object.assign({}, style, { color: o.baseColor || 'rgba(255,255,255,0.38)' }));
      if (u > 0) {
        // Position and paint can change every frame without changing the layout.
        var box = ctx.layoutText(text, {
          fontSize: fontSize, fontFamily: o.fontFamily, weight: o.weight, italic: o.italic,
          letterSpacing: o.letterSpacing, lineHeight: o.lineHeight, align: o.align,
          maxWidth: o.maxWidth, maxLines: o.maxLines, ellipsis: o.ellipsis,
        });
        var left = x - box.width * anchorX;
        var top = y - box.height * anchorY;
        ctx.save();
        ctx.clipRect([left, top, box.width * u, box.height]);
        ctx.drawText(text, Object.assign({}, style, { color: o.activeColor || '#66D1FF' }));
        ctx.restore();
      }
    },

    barChart: function (ctx, rect, items, progress, opts) {
      var r = copyRect(rect);
      if (!items || items.length === 0) return;
      var o = opts || {};
      var u = clamp(progress === undefined ? 1 : progress, 0, 1);
      var maxVal = o.maxValue || 0;
      if (maxVal <= 0) {
        for (var i = 0; i < items.length; i++) {
          if (items[i].value > maxVal) maxVal = items[i].value;
        }
      }
      if (maxVal <= 0) maxVal = 1;
      var gap = o.gap === undefined ? 18 : o.gap;
      var labelH = o.labelHeight === undefined ? 40 : o.labelHeight;
      var plotH = Math.max(10, r[3] - labelH);
      var barW = (r[2] - gap * (items.length - 1)) / items.length;
      var radius = o.radius === undefined ? 12 : o.radius;
      for (var i = 0; i < items.length; i++) {
        var it = items[i];
        var stagger = o.stagger ? clamp((u - i * o.stagger) / Math.max(0.1, 1 - items.length * o.stagger), 0, 1) : u;
        var eased = easeOutCubic(stagger);
        var bh = Math.max(2, (it.value / maxVal) * plotH * eased);
        var bx = r[0] + i * (barW + gap);
        var by = r[1] + plotH - bh;
        ctx.drawRRect([bx, by, barW, bh], [radius, radius, 4, 4], {
          color: it.color || o.color || '#58B6FF',
          gradient: it.gradient || o.gradient,
        });
        if (it.label) {
          ctx.drawText(it.label, {
            x: bx + barW / 2,
            y: r[1] + plotH + labelH * 0.55,
            anchorX: 0.5,
            anchorY: 0.5,
            fontSize: o.labelFontSize || 24,
            color: o.labelColor || '#D0D7E2',
          });
        }
      }
    },

    calloutZoom: function (ctx, source, timeSec, opts) {
      var o = opts || {};
      var dst = copyRect(o.dstRect);
      var radius = o.radius === undefined ? Math.min(dst[2], dst[3]) / 2 : o.radius;
      if (o.shadow !== false) {
        ctx.drawRRect(dst, radius, {
          color: '#000000',
          opacity: 0.45,
          blur: o.shadowBlur || 24,
        });
      }
      ctx.drawVideo(source, timeSec, {
        srcRect: o.srcRect,
        dstRect: dst,
        radius: radius,
        opacity: o.opacity === undefined ? 1 : o.opacity,
        border: o.border || { color: '#FFFFFF', width: 4 },
        effects: o.effects,
      });
    },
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
