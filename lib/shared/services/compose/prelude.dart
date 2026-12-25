// 职责: 构建代码合成沙箱的 JS 预置库（数学/缓动/样条插值/DrawList 构建器/音频编排器）。
// 关联文件:
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/compose/spec.dart

/// 注入到 QuickJS 的合成预置环境。
/// 暴露纯数学/样条工具、`compose({...})` 注册入口和供宿主调用的 `__compose_*` 内部函数。
const String composeJsPrelude = r'''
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

  function easeOutCubic(x, a, b) {
    if (b === a) return x < a ? 0 : 1;
    var u = clamp((x - a) / (b - a), 0, 1);
    var inv = 1 - u;
    return 1 - inv * inv * inv;
  }

  function easeInOutCubic(x, a, b) {
    if (b === a) return x < a ? 0 : 1;
    var u = clamp((x - a) / (b - a), 0, 1);
    return u < 0.5 ? 4 * u * u * u : 1 - Math.pow(-2 * u + 2, 3) / 2;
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

  // Exact Fritsch-Carlson monotone cubic PCHIP interpolator (matches scipy.interpolate.PchipInterpolator)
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

  // Exact clamped cubic spline (matches scipy.interpolate.CubicSpline(..., bc_type='clamped'))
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
    // Solve tridiagonal system for second derivatives M (clamped: y'(x0)=0, y'(xn-1)=0)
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
    // Thomas algorithm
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
    // Convert to slopes d[i] at knots for fast evaluation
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

  function copyRect(r) {
    if (!Array.isArray(r) || r.length !== 4) {
      invalid('rect', 'expected [x, y, width, height]');
    }
    return r.slice();
  }

  function makeCtx() {
    var ops = [];
    return {
      _ops: ops,
      clear: function (color) {
        ops.push({ op: 'clear', color: color || '#000000' });
      },
      ambientBg: function (opts) {
        ops.push(Object.assign({ op: 'ambientBg' }, opts || {}));
      },
      drawVideo: function (source, timeSec, opts) {
        var o = Object.assign({ op: 'drawVideo', source: source, timeSec: timeSec || 0 }, opts || {});
        if (o.srcRect) o.srcRect = copyRect(o.srcRect);
        if (o.dstRect) o.dstRect = copyRect(o.dstRect);
        ops.push(o);
      },
      drawImage: function (source, opts) {
        var o = Object.assign({ op: 'drawImage', source: source }, opts || {});
        if (o.srcRect) o.srcRect = copyRect(o.srcRect);
        if (o.dstRect) o.dstRect = copyRect(o.dstRect);
        ops.push(o);
      },
      fillRRect: function (rect, radius, color, opts) {
        ops.push(Object.assign({
          op: 'fillRRect',
          rect: copyRect(rect),
          radius: radius || 0,
          color: color || '#FFFFFF',
        }, opts || {}));
      },
      strokeRRect: function (rect, radius, color, strokeWidth, opts) {
        ops.push(Object.assign({
          op: 'strokeRRect',
          rect: copyRect(rect),
          radius: radius || 0,
          color: color || '#FFFFFF',
          strokeWidth: strokeWidth || 1,
        }, opts || {}));
      },
      fillOval: function (cx, cy, rx, ry, color, opts) {
        ops.push(Object.assign({
          op: 'fillOval', cx: cx, cy: cy, rx: rx, ry: ry, color: color || '#FFFFFF',
        }, opts || {}));
      },
      strokeOval: function (cx, cy, rx, ry, color, strokeWidth, opts) {
        ops.push(Object.assign({
          op: 'strokeOval', cx: cx, cy: cy, rx: rx, ry: ry,
          color: color || '#FFFFFF', strokeWidth: strokeWidth || 1,
        }, opts || {}));
      },
      drawLine: function (x1, y1, x2, y2, color, strokeWidth, opts) {
        ops.push(Object.assign({
          op: 'drawLine', x1: x1, y1: y1, x2: x2, y2: y2,
          color: color || '#FFFFFF', strokeWidth: strokeWidth || 1,
        }, opts || {}));
      },
      glow: function (cx, cy, w, h, opts) {
        ops.push(Object.assign({ op: 'glow', cx: cx, cy: cy, w: w, h: h }, opts || {}));
      },
      rimLight: function (rect, radius, opts) {
        ops.push(Object.assign({ op: 'rimLight', rect: copyRect(rect), radius: radius || 0 }, opts || {}));
      },
      tapRipple: function (cx, cy, progress, opts) {
        ops.push(Object.assign({ op: 'tapRipple', cx: cx, cy: cy, progress: progress }, opts || {}));
      },
      drawText: function (text, opts) {
        ops.push(Object.assign({ op: 'drawText', text: String(text == null ? '' : text) }, opts || {}));
      },
      splitTitle: function (text, opts) {
        ops.push(Object.assign({ op: 'splitTitle', text: String(text == null ? '' : text) }, opts || {}));
      },
      energySlash: function (opts) {
        ops.push(Object.assign({ op: 'energySlash' }, opts || {}));
      },
      save: function () { ops.push({ op: 'save' }); },
      restore: function () { ops.push({ op: 'restore' }); },
      clipRRect: function (rect, radius) {
        ops.push({ op: 'clipRRect', rect: copyRect(rect), radius: radius || 0 });
      },
      saveLayer: function (opts) {
        ops.push(Object.assign({ op: 'saveLayer' }, opts || {}));
      },
    };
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
  function timeMap(points) {
    checkPoints(points, 'timeMap.points', true);
    var mode = 'linear';
    var data = Object.freeze(points.map(function (p) { return Object.freeze(p.slice()); }));
    var xs = data.map(function (pair) { return pair[0]; });
    var ys = data.map(function (pair) { return pair[1]; });
    function evaluate(x) { return interp(x, xs, ys); }
    var ramp = Object.freeze({ points: data, interpolation: mode, at: evaluate });
    timeMaps.add(ramp);
    return ramp;
  }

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
        var arr = Array.isArray(samples) ? samples : Array.prototype.slice.call(samples);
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

  var registered = null;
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
  }

  global.clamp = clamp;
  global.mix = mix;
  global.smoothstep = smoothstep;
  global.easeOutCubic = easeOutCubic;
  global.easeInOutCubic = easeInOutCubic;
  global.interp = interp;
  global.pchip = pchip;
  global.cubicSpline = cubicSpline;
  global.hermiteSpline = hermiteSpline;
  global.rng = rng;
  global.timeMap = timeMap;
  global.compose = compose;

  function safeStringify(value) {
    return JSON.stringify(value, function (_k, v) {
      if (typeof v === 'number' && !Number.isFinite(v)) {
        throw new RangeError('Non-finite number in compose payload');
      }
      return v;
    });
  }

  global.__compose_get_config = function () {
    if (!registered) {
      throw new Error('Script did not call compose({ config, renderFrame }).');
    }
    return safeStringify(registered.config);
  };

  global.__compose_render_frames = function (framesJson) {
    if (!registered) {
      throw new Error('Script did not call compose({ config, renderFrame }).');
    }
    var frames = JSON.parse(framesJson);
    var fps = registered.config.fps;
    var out = new Array(frames.length);
    for (var i = 0; i < frames.length; i++) {
      var f = frames[i];
      var ctx = makeCtx();
      registered.renderFrame(ctx, f, f / fps);
      out[i] = { frame: f, ops: ctx._ops };
    }
    return safeStringify(out);
  };

  global.__compose_render_audio = function () {
    if (!registered) {
      throw new Error('Script did not call compose({ config, renderFrame }).');
    }
    var audio = makeAudio();
    if (typeof registered.renderAudio === 'function') {
      registered.renderAudio(audio);
    }
    return safeStringify(audio._plan);
  };
})(globalThis);
''';
