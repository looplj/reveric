// 职责: 用原生段落的字素、光标和行度量生成 Compose 文字动画。
// 关联文件:
//   lib/shared/services/compose/prelude.dart
//   lib/shared/services/compose/text_layout.dart
//   lib/shared/services/compose/spec.dart

const composeTextPrelude = r'''
  const textPaint = ['fontFamily','italic','weight','letterSpacing','lineHeight','color','gradient',
    'strokeColor','strokeWidth','strokeGradient','shadow','blendMode','colorMatrix','blur','opacity'];
  const textOptions = new Set([...textPaint,'frame','from','stagger','durationInFrames','timestampsSec','enter',
    'x','y','anchorX','anchorY','align','fontSize','maxWidth','maxHeight','maxLines','minFontSize',
    'autoFit','safeMargin','split','keywords','highlightColor','sheenProgress']);
  const enterTracks = ['x','y','scale','opacity','blur','rotation'];
  const enterFields = new Set([...enterTracks,'easing','config']);
  function validateTimestamp(value, index) {
    number('text.animated.timestampsSec', value, 0, Infinity, index);
  }

  function animatedText(ctx, value, opts = {}) {
    const o = options('text.animated', opts, textOptions);
    const split = o.split ?? 'grapheme';
    if (!['grapheme','word','line'].includes(split)) { invalid('text.animated.split', 'expected grapheme, word or line'); }
    const runs = Array.isArray(value) ? value : [{text:value}];
    runs.forEach((r,i) => {
      if (!r || typeof r.text !== 'string') { invalid('text.animated.text['+i+']', 'expected a text span'); }
      if (r.fontSize !== undefined) { number('text.animated.text['+i+'].fontSize', r.fontSize, 0.001, 4096); }
    });
    const text = runs.map(r => r.text).join('');
    const margin = number('text.animated.safeMargin', o.safeMargin ?? 0, 0);
    const width = number('text.animated.maxWidth', o.maxWidth ?? ctx.width-2*margin, 1, 65536);
    const height = number('text.animated.maxHeight', o.maxHeight ?? ctx.height-2*margin, 1);
    const font = number('text.animated.fontSize', o.fontSize ?? 48, 0.001, 4096);
    const min = number('text.animated.minFontSize', o.minFontSize ?? Math.min(12,font), 0.001, font);
    const frame = number('text.animated.frame', o.frame ?? ctx.frame);
    const from = number('text.animated.from', o.from ?? 0);
    const stagger = number('text.animated.stagger', o.stagger ?? 2, 0);
    const duration = integer('text.animated.durationInFrames', o.durationInFrames ?? 12, 1, Number.MAX_SAFE_INTEGER);
    const enter = options('text.animated.enter', o.enter ?? {}, enterFields);
    const easing = enter.easing ?? 'easeOutCubic';
    if (!['linear','spring','easeOutCubic'].includes(easing)) {
      invalid('text.animated.enter.easing','expected linear, spring or easeOutCubic');
    }
    for (const key of enterTracks) {
      if (enter[key] === undefined) { continue; }
      const field = 'text.animated.enter.' + key;
      const pair = vector(field, enter[key], 2);
      if (key === 'opacity' || key === 'blur' || key === 'scale') {
        pair.forEach(v => number(field, v, 0, key === 'opacity' ? 1 : Infinity));
      }
    }
    number('text.animated.blur', o.blur ?? 0, 0);
    number('text.animated.opacity', o.opacity ?? 1, 0, 1);
    if (o.sheenProgress !== undefined) { number('text.animated.sheenProgress', o.sheenProgress); }
    if (o.maxLines !== undefined) { integer('text.animated.maxLines', o.maxLines, 1, 1000); }
    flag('text.animated.autoFit', o.autoFit);
    flag('text.animated.italic', o.italic);
    if (o.align !== undefined && !['left','center','right','justify'].includes(o.align)) {
      invalid('text.animated.align', 'expected left, center, right or justify');
    }
    if (o.weight !== undefined) { number('text.animated.weight',o.weight,0,1000); }
    if (o.lineHeight !== undefined) { number('text.animated.lineHeight',o.lineHeight,0,100); }
    if (o.letterSpacing !== undefined) { number('text.animated.letterSpacing',o.letterSpacing,-4096,4096); }
    if (o.fontFamily !== undefined && typeof o.fontFamily !== 'string') {
      invalid('text.animated.fontFamily','expected a string');
    }
    if (o.keywords !== undefined && !Array.isArray(o.keywords)) { invalid('text.animated.keywords','expected an array'); }
    if (o.timestampsSec !== undefined) {
      if (!Array.isArray(o.timestampsSec)) { invalid('text.animated.timestampsSec','expected an array of seconds'); }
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
    const left = number('text.animated.x',o.x ?? margin) - box.width*number('text.animated.anchorX',o.anchorX ?? 0,0,1);
    const top = number('text.animated.y',o.y ?? margin) - box.height*number('text.animated.anchorY',o.anchorY ?? 0,0,1);
    const style = {align:'left',fontSize:size};
    for (const key of textPaint) {
      if (o[key] !== undefined) { style[key] = o[key]; }
    }
    var highlights=[];
    (o.keywords || []).forEach(function(keyword) {
      if (typeof keyword !== 'string' || !keyword) { invalid('text.animated.keywords','expected nonempty strings'); }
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
      const p = easing === 'spring' ? springEase(u, enter.config) :
        easing === 'linear' ? u : easeOutCubic(u);
      function at(key, base) {
        var a=enter[key];
        return a===undefined ? base : mix(a[0],a[1],p);
      }
      var x=left+b[0]+b[2]/2+at('x',0), y=top+b[1]+b[3]/2+at('y',0);
      var ink=Object.assign({},style,{x:x,y:y,anchorX:0.5,anchorY:0.5,blur:Math.max(0,at('blur',o.blur||0)),
        opacity:(o.opacity===undefined ? 1 : o.opacity)*clamp(at('opacity',p))});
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

  function typewriter(ctx, lines, charCount, o = {}) {
    if (!Array.isArray(lines)) { invalid('text.typewriter.lines', 'expected an array of strings'); }
    let remaining = Math.floor(number('text.typewriter.charCount', charCount));
    const x = o.x ?? 0, y = o.y ?? 0;
    const fontSize = o.fontSize ?? 48;
    const lineStep = o.lineStep ?? fontSize * 1.38;
    const style = {fontSize, fontFamily:o.fontFamily, weight:o.weight ?? 600};
    let cursorBox, cursorOffset, cursorY;
    for (let i = 0; i < lines.length && remaining > 0; i++) {
      const line = lines[i];
      if (typeof line !== 'string') { invalid('text.typewriter.lines['+i+']', 'expected a string'); }
      if (!line) { continue; }
      // Measure the whole line once across frames. Only a moving caret needs the prefix layout.
      const full = ctx.layoutText(line, {...style, _split:'typewriter'});
      const count = full.ranges.length;
      const visible = remaining >= count ? line : line.slice(0, full.ranges[remaining-1][1]);
      const yy = y + i * lineStep;
      ctx.drawText(visible, {...style, x, y:yy, anchorX:0, anchorY:0.5,
        color:o.colors?.[i] ?? o.color ?? '#FFFFFF', opacity:o.opacity ?? 1});
      remaining -= count;
      if (o.showCursor) {
        cursorBox = visible === line ? full : ctx.layoutText(visible, style);
        cursorOffset = visible.length;
        cursorY = yy;
      }
    }
    if (!cursorBox) { return; }
    const [cx, cy, height] = cursorBox.caretAt(cursorOffset);
    const curX = x + cx + (o.cursorGap ?? fontSize * 0.1);
    const curY = cursorY - cursorBox.height / 2 + cy + height / 2;
    const curW = o.cursorWidth ?? Math.max(3, fontSize * 0.065);
    const curH = o.cursorHeight ?? fontSize * 1.02;
    ctx.fillRRect([curX, curY - curH / 2, curW, curH], curW / 2, o.cursorColor ?? '#9ED8FF');
  }

  function karaoke(ctx, text, progress, o = {}) {
    const u = clamp(number('text.karaoke.progress', progress));
    const x = o.x ?? ctx.width / 2, y = o.y ?? ctx.height * 0.8;
    const fontSize = o.fontSize ?? 64;
    const anchorX = o.anchorX ?? 0.5, anchorY = o.anchorY ?? 0.5;
    const {baseColor, activeColor, ...style} = o;
    Object.assign(style, {x, y, fontSize, anchorX, anchorY});
    ctx.drawText(text, {...style, color:baseColor ?? 'rgba(255,255,255,0.38)'});
    if (u === 0) { return; }
    const active = {...style, color:activeColor ?? '#66D1FF'};
    if (u === 1) { ctx.drawText(text, active); return; }
    const box = ctx.layoutText(text, {
      fontSize, fontFamily:o.fontFamily, weight:o.weight, italic:o.italic,
      letterSpacing:o.letterSpacing, lineHeight:o.lineHeight, align:o.align,
      maxWidth:o.maxWidth, maxLines:o.maxLines, ellipsis:o.ellipsis,
    });
    const left = x - box.width * anchorX, top = y - box.height * anchorY;
    // Sum widths in the same order so the final boundary matches the total exactly.
    const target = u * box.lines.reduce((sum, line) => sum + Math.max(0, line.width), 0);
    if (target === 0) { return; }
    let offset = 0;
    for (const line of box.lines) {
      if (line.width <= 0) { continue; }
      const end = offset + line.width;
      if (target > end) { offset = end; continue; }
      const width = clamp(target - offset, 0, line.width);
      const x0 = left + line.left, x1 = x0 + width;
      const y0 = top + line.top, y1 = y0 + line.height;
      ctx.save();
      if (offset === 0) {
        ctx.clipRect([x0, y0, width, line.height]);
      } else {
        ctx.clipPath([
          ['M',left,top], ['L',left+box.width,top], ['L',left+box.width,y0],
          ['L',x1,y0], ['L',x1,y1], ['L',x0,y1], ['L',x0,y0], ['L',left,y0], ['Z']
        ]);
      }
      ctx.drawText(text, active);
      ctx.restore();
      return;
    }
  }
''';
