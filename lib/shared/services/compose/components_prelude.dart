// 职责: 为 Compose 脚本提供布局、视觉特效和图表组件。
// 关联文件:
//   lib/shared/services/compose/prelude.dart
//   lib/shared/services/compose/spec.dart
//   lib/shared/services/compose/shader_prelude.dart

const composeComponentsPrelude = r'''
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
    layoutRect('layout.align.rect', rect);
    const o = options('layout.align', opts, alignFields);
    const anchor = anchors.indexOf(o.alignment ?? 'center');
    if (anchor < 0) { invalid('layout.align.alignment', 'expected a nine-point alignment'); }
    const inset = number('layout.align.inset', o.inset ?? 0, 0);
    const w = rect[2] - 2 * inset, h = rect[3] - 2 * inset;
    if (w < 0 || h < 0) { invalid('layout.align.inset', 'inset exceeds the parent bounds'); }
    const width = number('layout.align.width', o.width ?? w, 0);
    const height = number('layout.align.height', o.height ?? h, 0);
    return [rect[0] + inset + (w-width) * (anchor % 3) / 2,
            rect[1] + inset + (h-height) * Math.floor(anchor / 3) / 2, width, height];
  }

  function flex(rect, opts) {
    layoutRect('layout.flex.rect', rect);
    const o = options('layout.flex', opts, flexFields);
    const row = (o.direction ?? 'row') === 'row';
    if (!row && o.direction !== 'column') { invalid('layout.flex.direction', 'expected row or column'); }
    const gap = number('layout.flex.gap', o.gap ?? 0, 0);
    const align = o.align ?? 'start';
    if (align !== 'start' && align !== 'center' && align !== 'end') {
      invalid('layout.flex.align', 'expected start, center or end');
    }
    const items = o.items;
    if (!Array.isArray(items)) { invalid('layout.flex.items', 'expected an array'); }
    const main = row ? 'width' : 'height', cross = row ? 'height' : 'width';
    const extent = row ? rect[3] : rect[2];
    let remaining = (row ? rect[2] : rect[3]) - gap * (items.length - 1);
    let total = 0;
    for (let i = 0; i < items.length; i++) {
      const field = 'layout.flex.items[' + i + ']';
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

  const ambientFields = new Set(['base','glows','grain','seed']);
  const glowFields = new Set(['x','y','falloff','strength','color']);

  function ambientBg(ctx, opts = {}) {
    options('fx.ambientBg', opts, ambientFields);
    if (opts.base !== undefined) { validateColor('fx.ambientBg.base', opts.base); }
    number('fx.ambientBg.grain', opts.grain ?? 0.004, 0, 1);
    number('fx.ambientBg.seed', opts.seed ?? 3);
    if (opts.glows !== undefined) {
      if (!Array.isArray(opts.glows) || opts.glows.length > 3) {
        invalid('fx.ambientBg.glows', 'expected up to three lights');
      }
      opts.glows.forEach((g, i) => {
        const field = 'fx.ambientBg.glows[' + i + ']';
        options(field, g, glowFields);
        number(field+'.x', g.x);
        number(field+'.y', g.y);
        number(field+'.falloff', g.falloff, 0);
        number(field+'.strength', g.strength, 0);
        validateColor(field+'.color', g.color);
      });
    }
    ctx.drawShader('proceduralBg', { params: opts });
  }

  function glow(ctx, cx, cy, w, h, opts) {
    var o = opts || {};
    var opacity = o.opacity === undefined ? 0.4 : o.opacity;
    if (opacity <= 0.001) { return; }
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
  }

  function rimLight(ctx, rect, radius, opts) {
    var r = copyRect(rect);
    var o = opts || {};
    const [red, green, blue] = rgba('fx.rimLight.color', o.color === undefined ? '#B3DDFF' : o.color);
    var opacity = o.opacity === undefined ? 1 : clamp(o.opacity, 0, 1);
    if (opacity <= 0.001) { return; }
    var width = o.width === undefined ? 3 : o.width;
    var spread = Math.max(1, o.spread === undefined ? 170 : o.spread);
    var centerX = r[0] + (o.centerX || 0);
    const rgb = Math.round(red * 255) + ',' + Math.round(green * 255) + ',' + Math.round(blue * 255);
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
          colors: [0, 0.45, 1, 0.45, 0].map(a => 'rgba(' + rgb + ',' + (a * opacity).toFixed(4) + ')'),
          stops: [0.0, 0.30, 0.50, 0.70, 1.0],
        },
      }
    );
  }

  function cardFlip3D(ctx, cx, cy, progress, renderFront, renderBack, opts) {
    var o = opts || {};
    callback('fx.cardFlip3D.front', renderFront);
    callback('fx.cardFlip3D.back', renderBack);
    var u = clamp(number('fx.cardFlip3D.progress', progress));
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
  }

  function progressRing(ctx, cx, cy, radius, progress, opts) {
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
  }

  function barChart(ctx, rect, items, progress, opts) {
    var r = copyRect(rect);
    if (!items || items.length === 0) { return; }
    var o = opts || {};
    var u = clamp(progress === undefined ? 1 : progress, 0, 1);
    var maxVal = o.maxValue || 0;
    if (maxVal <= 0) {
      for (var i = 0; i < items.length; i++) {
        if (items[i].value > maxVal) { maxVal = items[i].value; }
      }
    }
    if (maxVal <= 0) { maxVal = 1; }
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
  }
''';
