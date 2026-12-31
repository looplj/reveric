// 职责: 在真实 macOS GPU 上端到端验证 Run compose 引擎并渲染目标动效样片（含画布/Shader/WSOLA 混音与 -xerror 校验）。
// 关联文件:
//   lib/shared/services/compose/render_orchestrator.dart
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/audio_mixer.dart
//   lib/shared/services/ai/compose_run_command_handler.dart

import 'dart:io';

import 'package:drift/native.dart';
import 'package:reveric/shared/database/novel_content_database.dart'
    show NovelContentDatabase;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/services/compose/library.dart';
import 'package:reveric/shared/services/compose/render_orchestrator.dart';
import 'package:reveric/shared/services/compose/spec.dart';

const _demoPhonePath =
    '/Users/September_1/Projects/Freedom/Growth/jinyuan-edit/work/phone.mp4';
const _demoFilmPath =
    '/Users/September_1/Projects/Freedom/Growth/jinyuan-edit/work-v2/film.mp4';
const _demoRefPath =
    '/Users/September_1/Projects/Freedom/Growth/jinyuan-edit/work/ref.mp4';

const _targetDemoScript = r'''
// Reveric Compose — 目标动效复刻（1080x1920 @ 48fps, 822 帧 = 17.125s）
const W = 1080, H = 1920, FPS = 48;
const T0 = 317, T1 = 888, SKIP = 66;
const TOTAL_FRAMES = T1 - SKIP; // 822 frames

const keys = [94, 99, 103, 110, 114, 119, 123, 127, 141, 146, 151, 155, 159, 172, 177, 182, 188];

// UI 节奏映射至音乐重拍
const t0 = [0, 12, 29, 51, 78, 94, 127, 141, 159, 172, 188, 210, 227, 241, 252, 270, 290, 304, 325, 335, 354];
const t1 = [0, 8, 21, 35, 58, 72, 98, 107, 122, 132, 148, 165, 182, 192, 199, 211, 225, 239, 255, 265, 284];
const timing = pchip(t1.map(function (x, i) { return [x, t0[i]]; }));
function whenSec(oldF) { return interp(oldF, t0, t1) / FPS; }

// 手机录屏按 6fps 离散索引对齐，充分利用解码 LRU 缓存
function phoneTime(idx) {
  return Math.max(0, Math.round(idx)) / 6.0;
}

// 横屏打斗画面的人物追踪轨迹（288px 代理坐标 -> 1920px）
const trackPts = [
  [0,167],[9,164],[15,160],[21,145],[26,127],[32,120],[40,124],[45,118],[54,123],
  [66,125],[73,132],[82,146],[89,153],[95,152],[101,151],[110,155],[117,157],
  [122,156],[126,147],[131,133],[134,120],[138,117],[144,127],[148,129],[153,124],
  [161,124],[169,125],[175,124],[180,142],[186,149],[189,142],[192,124],[195,112],
  [198,112],[202,117],[207,127],[210,124],[216,118],[222,122],[228,139],[232,147],
  [236,146],[241,142],[247,143],[252,144],[256,148],[261,147],[271,147],[280,148],
  [294,148],[306,146],[315,144],[325,141],[344,134],[357,128],
];
const camXSpline = cubicSpline(trackPts);

// 曲线变速（输出帧 -> 源 24fps 帧号, 导数 = speed / 2）
const speedPts = [
  [317,0,1.07],[335,11,1.5],[356,31,1.72],[368,41,2.1],[390,68,1.97],[406,79,1.05],
  [428,90,1.00],[449,102,1.15],[469,112,1.0],[483,119,1.0],[502,131,1.31],[512,136,1.0],
  [530,145,1.0],[557,159,1.05],[582,170,1.0],[602,180,1.0],[618,188,1.1],[634,200,1.76],
  [646,209,1.1],[665,219,1.28],[694,236,1.0],[711,245,1.25],[728,257,1.35],[745,268,1.14],
  [759,275,1.0],[781,286,1.0],[808,302,1.17],[834,317,1.0],[852,326,1.18],[888,355,1.9],
];
const battleFrameMap = hermiteSpline(speedPts.map(function (p) { return [p[0], p[1], p[2] / 2]; }));
const shortRun = [0,1,2,3,4,5,6,7,8,10,12,14,17,19,21,22,69,71,73,74,76,77,78];
const flightQ = { 12: 0.11, 13: 0.24, 14: 0.58, 15: 1.0, 16: 0.85, 17: 0.43, 18: 0.18, 19: 0.06 };

function drawTap(ctx, x, y, u) {
  const r = mix(17, 91, 1 - (1-u)*(1-u));
  ctx.fillOval(x, y, r, r, '#A9CDFF', {opacity:70/255*(1-u)});
  ctx.strokeOval(x, y, r, r, '#D8EAFF', 4, {opacity:1-u});
}

function renderOpening(ctx, f) {
  const amt = smoothstep(f, 9, 35);
  const iso = smoothstep(f, 49, 81);
  let scale = 0.89 + 0.063 * easeOutCubic(f, -2, 24) + 0.31 * amt;
  scale = mix(scale, 1.19, iso);
  let anchor = mix(616, 945, amt);
  anchor = mix(anchor, 940, iso);
  const left = 540 - 426 * scale;
  const top = anchor - 567 * scale;
  const srcIdx = Math.min(21, Math.floor(f * 0.35));
  const shade = 0.81 * smoothstep(f, 16, 29) * (1 - smoothstep(f, 56, 79));
  const phoneAlpha = (1 - iso) * (1 - shade);

  if (phoneAlpha > 0.002) {
    const phoneDst = [left, top + 99 * scale, 852 * scale, 1821 * scale];
    ctx.drawVideo('phone', phoneTime(srcIdx), {
      srcRect: [0, 99, 852, 1821],
      dstRect: phoneDst,
      radius: 50 * scale,
      opacity: phoneAlpha,
      border: { color: '#535459', width: 2 },
    });
    // 遮盖原位置的芯片以便弹出独立高亮层
    if (f >= 14) {
      ctx.fillRRect(
        [left + 609 * scale, top + 234 * scale, 187 * scale, 74 * scale],
        35 * scale, '#161719', { opacity: phoneAlpha }
      );
    }
    if (f >= 35) {
      ctx.fillRRect(
        [left + 71 * scale, top + 375 * scale, 380 * scale, 60 * scale],
        30 * scale, '#191b18', { opacity: phoneAlpha }
      );
    }
  }

  // 弹出式高亮芯片：「视频」与「gpt-6.3-astra」
  const chips = [
    { x: 610, y: 235, x2: 795, y2: 306, r: 35, t1: 20, t2: 41, dx: -37, zoomBoost: 0.12, hasTap: true },
    { x: 73, y: 376, x2: 450, y2: 434, r: 29, t1: 41, t2: 67, dx: 99, zoomBoost: 0.27, hasTap: false },
  ];
  for (let i = 0; i < chips.length; i++) {
    const c = chips[i];
    if ((c.t1 === 20 && f < 14) || (c.t1 === 41 && f < 35)) continue;
    const a = smoothstep(f, c.t1 - 6, c.t1 + 3) * (1 - smoothstep(f, c.t2 - 4, c.t2 + 5));
    let opacity = mix(phoneAlpha, 1, a);
    if (c.t1 === 41) {
      opacity = Math.max(opacity, smoothstep(f, 61, 69)) * (1 - smoothstep(f, 62, 71));
    }
    if (opacity <= 0.002) continue;
    let cx = left + (c.x + c.x2) / 2 * scale + c.dx * a;
    let cy = top + (c.y + c.y2) / 2 * scale + 24 * a;
    const z = scale * (1 + c.zoomBoost * a);
    const w = (c.x2 - c.x) * z;
    const h = (c.y2 - c.y) * z;
    if (a > 0.02) {
      std.fx.glow(ctx, cx, cy, c.x2 - c.x, c.y2 - c.y, {
        radius: 28, blur: 24, color: '#66bcff', opacity: 0.65 * a,
      });
    }
    ctx.drawVideo('phone', phoneTime(5), {
      srcRect: [c.x, c.y, c.x2 - c.x, c.y2 - c.y],
      dstRect: [cx - w / 2, cy - h / 2, w, h],
      radius: c.r * z,
      opacity: opacity,
      border: a > 0.35 ? { color: '#c1dfff', width: 3 } : undefined,
    });
    if (c.hasTap) {
      const u = clamp((f - 29 + 3) / 19);
      if (u > 0 && u < 1) {
        drawTap(ctx, cx, cy, u);
      }
    }
  }

  if (f > 58) {
    const a = smoothstep(f, 63, 78);
    const pw = 760 * scale, ph = 426 * scale;
    ctx.drawVideo('phone', phoneTime(5), {
      srcRect: [46, 354, 760, 426],
      dstRect: [540 - pw / 2, anchor - ph / 2, pw, ph],
      radius: 28 * scale,
      opacity: a,
    });
  }
}

function renderTyping(ctx, f) {
  const u = smoothstep(f, 72, 100);
  const slide = smoothstep(f, 232, 251);
  let z = 1 + 0.052 * smoothstep(f, 97, 190) - 0.07 * smoothstep(f, 190, 213) + 0.035 * smoothstep(f, 214, 229);
  z *= 1 - 0.44 * slide;
  const cx = 540 + 105 * slide;
  const cy = 940 - 220 * slide;
  const a = smoothstep(f, 71, 82) * (1 - smoothstep(f, 233, 245));
  if (a <= 0.002) return;

  const baseW = 912;
  const htSrc = 426 + Math.round(u * 101);
  const scaleToCard = baseW / 760;
  const cardW = baseW * z;
  const cardH = htSrc * scaleToCard * z;
  const x0 = cx - cardW / 2;
  const y0 = cy - cardH / 2;
  const rad = 28 * scaleToCard * z;

  // 顶部「Reveric」大标题
  const logoAlpha = a * u * (1 - slide);
  if (logoAlpha > 0.002) {
    ctx.drawText('Reveric', {
      x: 540,
      y: cy - (cardH / 2 + 137 * z) + 41 * (1 - u),
      fontSize: 108 * z,
      fontFamily: 'Arial',
      weight: 800,
      color: '#FFFFFF',
      anchorX: 0.5,
      anchorY: 0.5,
      opacity: logoAlpha,
    });
  }

  // 卡片底部环境投影
  std.fx.glow(ctx, cx, cy + 33, 840 * z, 530 * z, {
    radius: 56 * z, blur: 60 * z, color: '#010104', opacity: a * 0.72,
  });

  const defocus = f > 232 ? smoothstep(f, 232, 242) * 11 : 0;
  ctx.saveLayer({ opacity: a, blur: defocus });
  ctx.save();
  ctx.clipRRect([x0, y0, cardW, cardH], rad);

  // 卡片底色填充（垂直拉高以容纳三行打字机提示词）
  ctx.fillRRect([x0, y0, cardW, cardH], rad, '#181a18');
  const pxScale = scaleToCard * z;
  // 顶栏（模型选择器）
  ctx.drawVideo('phone', phoneTime(112), {
    srcRect: [46, 354, 760, 95],
    dstRect: [x0, y0, cardW, 95 * pxScale],
  });
  // 底栏（附件与发送按钮）
  ctx.drawVideo('phone', phoneTime(112), {
    srcRect: [46, 654, 760, 126],
    dstRect: [x0, y0 + (htSrc - 126) * pxScale, cardW, 126 * pxScale],
  });
  // 打字前显示占位提示和未激活发送按钮
  if (f < 94) {
    ctx.drawVideo('phone', phoneTime(5), {
      srcRect: [86, 455, 688, 137],
      dstRect: [x0 + 40 * pxScale, y0 + 101 * pxScale, 688 * pxScale, 137 * pxScale],
    });
    ctx.drawVideo('phone', phoneTime(5), {
      srcRect: [682, 662, 106, 106],
      dstRect: [x0 + 636 * pxScale, y0 + (htSrc - 118) * pxScale, 106 * pxScale, 106 * pxScale],
    });
  }
  if (f >= 233) {
    const sendIdx = Math.min(123, 120 + Math.floor((f - 231) / 3));
    ctx.drawVideo('phone', phoneTime(sendIdx), {
      srcRect: [682, 662, 106, 106],
      dstRect: [x0 + 636 * pxScale, y0 + (htSrc - 118) * pxScale, 106 * pxScale, 106 * pxScale],
    });
  }

  // 三行打字机文本 + 闪烁光标
  let n = 0;
  for (let i = 0; i < keys.length; i++) {
    if (f >= keys[i]) n++;
  }
  if (n > 0) {
    const lines = ['做一个打斗视频，', '画面要酷，', '姿势要帅'];
    for (let j = 0; j < lines.length; j++) {
      const line = lines[j];
      const count = Math.min(n, line.length);
      if (count <= 0) break;
      const yy = y0 + (180 + j * 87) * z;
      ctx.drawText(line, {
        x: x0 + 60 * z,
        y: yy,
        fontSize: 63 * z,
        weight: 600,
        color: j < 2 ? '#fafafa' : '#cae7ff',
        anchorX: 0,
        anchorY: 0.5,
        maxChars: count,
      });
      n -= count;
      if (n <= 0 && f < 228 && (f < 200 || f >= 214)) {
        const curX = x0 + (67 + 63 * count) * z;
        ctx.fillRRect([curX, yy - 32 * z, 4 * z, 64 * z], 2 * z, '#9ed8ff');
      }
    }
  }

  // 发送按钮按下缩放脉冲
  const pulse = Math.sin(Math.PI * clamp((f - 221) / 12));
  if (pulse > 0.001) {
    const btnSize = (124 - 16 * pulse) * z;
    const bx = x0 + 828 * z;
    const by = y0 + cardH - 79 * z;
    ctx.fillRRect([x0 + 770 * z, y0 + cardH - 143 * z, 127 * z, 129 * z], 25 * z, '#181a18');
    ctx.drawVideo('phone', phoneTime(112), {
      srcRect: [684, 662, 103, 103],
      dstRect: [bx - btnSize / 2, by - btnSize / 2, btnSize, btnSize],
      radius: btnSize / 2,
    });
  }

  ctx.restore(); // end clipRRect

  // 卡片边框与滑动扫光（std.fx.rimLight）
  ctx.strokeRRect([x0, y0, cardW, cardH], rad, '#686e7b', 2 * z);
  if (f > 82) {
    std.fx.rimLight(ctx, [x0, y0, cardW, cardH], rad, {
      centerX: (f - 86) * 9 * z,
      spread: 170 * z,
      color: '#b3ddff',
      width: 3 * z,
      opacity: 0.95,
    });
  }
  ctx.restore(); // end saveLayer

  if (f < 236) {
    const uTap = clamp((f - 227 + 3) / 19);
    if (uTap > 0 && uTap < 1) {
      drawTap(ctx, cx + 371 * z, cy + (cardH / 2 - 79 * z), uTap);
    }
  }
}

function renderChat(ctx, f) {
  const show = smoothstep(f, 241, 250);
  if (show <= 0.001) return;
  const turn = smoothstep(f, 275, 311);
  const focus = smoothstep(f, 301, 325);
  const out = smoothstep(f, 334, 353);
  const z = 1.20 + 0.08 * smoothstep(f, 248, 295) + 0.107 * focus;
  const cy = 705 - 130 * turn - 99 * focus + 120 * out;
  const xx = 540 - 426 * z;

  function layRect(loc, zoom, dy) {
    const w = (loc[2] - loc[0]) * z * zoom;
    const h = (loc[3] - loc[1]) * z * zoom;
    const cx = xx + (loc[0] + loc[2]) * z / 2;
    const cy2 = cy + ((loc[1] + loc[3]) / 2 - 410) * z + (dy || 0);
    return [cx - w / 2, cy2 - h / 2, w, h];
  }

  // 用户气泡（lumaKey 去黑底）
  const bubbleDst = layRect([213, 337, 797, 488], 0.93 + 0.07 * show, 0);
  const bubbleOpacity = show * (1 - 0.18 * focus) * (1 - out);
  if (bubbleOpacity > 0.002) {
    ctx.drawVideo('phone', phoneTime(177), {
      srcRect: [213, 337, 584, 151],
      dstRect: bubbleDst,
      opacity: bubbleOpacity,
      effects: [{ type: 'lumaKey', gain: 17.0, lift: [10 / 255, 10 / 255, 16 / 255], mode: 'luma' }],
    });
    if (f >= 335) {
      // 隐藏气泡里的「姿势要帅」，由独立大字接管飞出
      const sx = bubbleDst[2] / 584;
      const sy = bubbleDst[3] / 151;
      ctx.fillRRect(
        [bubbleDst[0] + 316 * sx, bubbleDst[1] + 78 * sy, 126 * sx, 38 * sy],
        4, '#1b1d24', { opacity: bubbleOpacity }
      );
    }
  }

  // AI 回复正文与「执行过程」任务卡片
  if (f >= 243) {
    const idx = Math.min(204, Math.round(interp(
      f, [243, 268, 275, 295, 304, 337], [128, 149, 152, 159, 163, 191]
    )));
    const mainH = idx < 157 ? 360 : (idx >= 163 ? 268 : 630);
    const mainAlpha = smoothstep(f, 243, 255) * (1 - out) * (1 - 0.23 * focus);
    if (mainAlpha > 0.002) {
      ctx.drawVideo('phone', phoneTime(idx), {
        srcRect: [55, 530, 673, mainH],
        dstRect: layRect([55, 530, 728, 530 + mainH], 1, 35 * (1 - smoothstep(f, 243, 255))),
        opacity: mainAlpha,
        effects: [{ type: 'lumaKey', gain: 23.0, mode: 'max' }],
      });
    }
    if (idx >= 163) {
      const entry = easeOutCubic(f, 302, 315);
      const taskAlpha = entry * (1 - out);
      if (taskAlpha > 0.002) {
        ctx.drawVideo('phone', phoneTime(idx), {
          srcRect: [55, 798, 673, 362],
          dstRect: layRect([55, 798, 728, 1160], 0.97 + 0.03 * entry, 45 * (1 - entry)),
          opacity: taskAlpha,
          effects: [{ type: 'lumaKey', gain: 23.0, mode: 'max' }],
        });
      }
    }
  }

  // 底部输入框淡出
  if (f < 311) {
    const footAlpha = 0.72 * show * (1 - smoothstep(f, 280, 308));
    if (footAlpha > 0.002) {
      const fw = 944, fh = 944 * 249 / 798;
      const fy = 1425 + 200 * (1 - show) + 130 * focus;
      ctx.drawVideo('phone', phoneTime(177), {
        srcRect: [27, 1616, 798, 249],
        dstRect: [540 - fw / 2, fy - fh / 2, fw, fh],
        radius: 31,
        opacity: footAlpha,
      });
    }
  }

  // 「姿势要帅」从对话气泡中放大飞到画面中央
  if (f >= 335) {
    const a = smoothstep(f, 335, 354);
    const tx = xx + 591 * z;
    const ty = cy + 23 * z;
    ctx.drawText('姿势要帅', {
      x: mix(tx, 540, a),
      y: mix(ty, 945, a),
      fontSize: mix(28 * z, 164, a),
      weight: 800,
      color: '#f3f9ff',
      strokeColor: '#f3f9ff',
      strokeWidth: mix(1, 3.5, a),
      anchorX: 0.5,
      anchorY: 0.5,
    });
  }
}

const slope = 0.244, titleY = 945;
const slashSparks = std.motion.emitter({
  kind:'line', seed:197, rate:560, durationSec:0.25, lifeSec:20/FPS,
  origin:sec=>{
    const x = W * (sec / 0.25);
    return [x, titleY - (x-W/2)*slope];
  },
  angle:0, spread:Math.PI, speed:{min:80,max:600}, trailSec:1.4/FPS,
  strokeWidth:3.2, color:'#A8D1FF', blendMode:'plus',
});

function renderTitleSlash(ctx, t) {
  const cut = Math.pow(clamp((t - 306) / 11), 2);
  const scaleGrow = 1 + (51 / 692) * easeOutCubic(t, 284, 311) + (520 / 692) * cut;
  const v = clamp((t - 284) / 7);
  const edge = (t - 287) / 19;
  const offset = cut * 240;
  for (const side of [-1,1]) {
    const far = titleY + side*H;
    ctx.save();
    ctx.translate(-side*offset, side*offset);
    ctx.clipPath([['M',-W,titleY+1.5*W*slope],['L',2*W,titleY-1.5*W*slope],
      ['L',2*W,far],['L',-W,far],['Z']]);
    const style = {x:W/2, y:titleY, anchorX:0.5, anchorY:0.5, fontSize:164*scaleGrow, weight:800};
    ctx.drawText('姿势要帅', {...style, strokeWidth:3.5*scaleGrow,
      gradient:{type:'linear',units:'bounds',from:[0,0],to:[0,1],
        colors:['#F3F9FF', 'rgb('+Math.round(243-53*v)+','+Math.round(249-48*v)+',255)']}});
    if (edge > -0.6 && edge < 1.8) {
      ctx.drawText('姿势要帅', {...style, blendMode:'plus', opacity:0.55*v,
        gradient:{type:'linear',units:'bounds',from:[edge-0.22,-0.3],to:[edge+0.22,1.3],
          colors:['#00DCF0FF','#DCF0FF','#00DCF0FF']}});
    }
    ctx.restore();
  }
  if (t > 295) {
    const glintX = (-35 + 610 * smoothstep(t, 295, 309)) / 540;
    ctx.drawShader('beamGlint',{blendMode:'plus',params:{
      glintX, slope, centerY:titleY/H, strength:clamp((t-295)/8), cut,
    }});
    slashSparks(ctx, (t-295)/FPS);
  }
}

function renderBattle(ctx, frame) {
  const n = frame - T0;
  const origT = n < shortRun.length ? frame : frame + SKIP;
  const srcFrame = n < shortRun.length
    ? shortRun[n]
    : Math.max(0, Math.min(359, Math.round(battleFrameMap(origT))));

  // 动态人物追踪横转竖裁切 + 交战时拉宽画幅
  const u = smoothstep(srcFrame, 66, 100);
  const v = smoothstep(srcFrame, 98, 124);
  const w = smoothstep(srcFrame, 188, 209);
  const cropW = 607.5 + (196 * u + 144 * v) * (1 - w);
  const cx = camXSpline(srcFrame) * 1920 / 288;
  const sx = clamp(cx - cropW / 2, 0, 1920 - cropW);
  const drawH = Math.min(H, Math.round((1080 / cropW) * W * 0.5) * 2);
  const top = Math.floor((H - drawH) / 2);

  // 入场闪白 + 水平动感模糊
  let blurAmount = 0, blurMix = 0;
  let flashAlpha = 1.0, flashBeta = 0.0;
  if (origT < 325) {
    const k = 1 - smoothstep(origT, 315, 325);
    if (k > 0.05) {
      blurAmount = 0.13 * k;
      blurMix = k * 0.8;
    }
    flashAlpha = 1.0 - 0.42 * k * k;
    flashBeta = (154 / 255) * k * k;
  }

  // 缩短跑步时的白光剑气掠过（第 12..19 帧）
  const q = flightQ[n] || 0;
  let streakStrength = 0, streakOffset = 0;
  if (q > 0) {
    blurAmount = Math.max(blurAmount, 0.205 * q);
    blurMix = Math.max(blurMix, 0.84 * q);
    streakStrength = q;
    streakOffset = (n - 15) * 0.07;
  }

  // 结尾平滑淡黑
  if (origT > 871) {
    flashAlpha *= 1 - smoothstep(origT, 871, 887);
  }

  const effects = [{ type: 'colorGrade', sCurve: 6 / 255, sharpen: 0.14 }];
  if (blurMix > 0.001 || flashBeta > 0.001 || streakStrength > 0.001 || flashAlpha < 0.999) {
    effects.push({
      type: 'directionalBlur',
      amount: blurAmount,
      mix: blurMix,
      angle: 0,
      flashAlpha: flashAlpha,
      flashBeta: flashBeta,
      streakStrength: streakStrength,
      streakOffset: streakOffset,
      streakColor: [106 / 255, 128 / 255, 147 / 255],
    });
  }
  ctx.drawVideo('film', srcFrame / 24.0, {
    srcRect: [sx, 0, cropW, 1080],
    dstRect: [0, top, W, drawH],
    effects: effects,
  });
}

compose({
  config: {
    width: W,
    height: H,
    fps: FPS,
    durationFrames: TOTAL_FRAMES,
    sources: {
      phone: { path: '__PHONE_PATH__' },
      film: { path: '__FILM_PATH__' },
      ref: { path: '__REF_PATH__' },
    },
  },

  renderFrame(ctx, frame, t) {
    if (frame < T0) {
      std.fx.ambientBg(ctx, { grain: 0.0038, seed: 3 });
      const f = Math.round(timing(Math.min(frame, 284)));
      if (f < 82) renderOpening(ctx, f);
      if (f >= 71 && f <= 249) renderTyping(ctx, f);
      if (f >= 233 && f < 354) renderChat(ctx, f);
      if (frame >= 284) renderTitleSlash(ctx, frame);
    } else {
      ctx.clear('#000000');
      renderBattle(ctx, frame);
    }
  },

  renderAudio(audio) {
    const r = rng(121);
    // 1. 键盘逐字敲击声（17 次）
    for (let k = 0; k < keys.length; k++) {
      audio.addTap(whenSec(keys[k]), {
        gain: 0.127 + r.range(-0.018, 0.018),
        pitchHz: r.range(340, 610),
        pan: 0.18 * Math.sin(k),
        seed: 200 + k,
      });
    }
    // 2. UI 按钮与转场点击声
    const clicks = [29, 51, 227, 304, 316];
    for (let i = 0; i < clicks.length; i++) {
      const f = clicks[i];
      audio.addTap(whenSec(f), {
        gain: 0.225,
        pitchHz: f !== 227 ? 740 : 430,
        seed: 400 + i,
      });
    }
    // 3. 立体声气浪转场扫风
    const sweeps = [
      [0.08,0.37,0.045],[0.88,0.41,0.046],[3.68,0.33,0.079],[4.65,0.36,0.037],
      [5.31,0.46,0.065],[5.91,0.56,0.090],[6.28,0.32,0.089],[7.17,0.28,0.044],
      [12.95,0.41,0.054],[15.46,0.34,0.058],
    ];
    for (let i = 0; i < sweeps.length; i++) {
      const a = sweeps[i][0], d = sweeps[i][1], v = sweeps[i][2];
      audio.addSweep(a, d, { gain: v, lowHz: 90, highHz: 1200, reverse: false, seed: 500 + i });
      audio.addSweep(a + d * 0.86, d * 0.76, { gain: v * 0.55, lowHz: 140, highHz: 3100, reverse: true, seed: 600 + i });
    }
    // 4. 关键节拍低频重击
    const impacts = [21, 182, 200, 273, 316, 406, 513, 602, 760];
    for (let i = 0; i < impacts.length; i++) {
      audio.addSubImpact(impacts[i] / FPS, { gain: 0.33, freqHz: 54, dropHz: 1.65, decaySec: 0.46 });
    }
    // 5. 剑光火花声
    for (let f = 298; f < 315; f += 3) {
      audio.addSparkle(f / FPS, 0.047, {
        gain: 0.012 + 0.002 * (f - 298),
        lowHz: 900,
        highHz: 9500,
        pan: r.range(-0.6, 0.6),
        seed: 700 + f,
      });
    }
    // 6. 打斗原声按曲线变速 WSOLA 变速不变调对齐
    const ramp = timeMap(speedPts.map(function (p) {
      return [(p[0] - T0) / FPS, p[1] / 24.0];
    }));
    audio.addClip('film', {
      atSec: T0 / FPS,
      durationSec: (T1 - T0) / FPS,
      timeMap: ramp,
      gain: 1.0,
      envelope: [
        [0,0],[0.03,0.89],[1.25,0.88],[1.85,0.89],[5.66,0.88],[6.0,0.95],
        [8.84,0.91],[9.17,0.95],[9.95,0.91],[11.33,1.04],[11.85,0],
      ],
    });
    // 7. 劈字剑气瞬态（取自原片 7.32s..7.84s）
    audio.addClip('film', {
      atSec: 6.145,
      sourceStartSec: 7.32,
      durationSec: 0.52,
      gain: 0.49,
      hanningBoost: 2.1,
    });
    // 8. 参考 BGM（带动态避让包络）
    audio.addClip('ref', {
      bus: 'music',
      atSec: 0,
      sourceStartSec: 0,
      durationSec: T1 / FPS,
      gain: 1.0,
      envelope: [
        [0,0.40],[0.05,0.50],[3.2,0.50],[4.9,0.44],[5.68,0.44],[6.26,0.34],
        [6.54,0.17],[6.61,0.38],[8.31,0.38],[8.44,0.33],[12.40,0.35],[12.60,0.28],
        [13.04,0.34],[15.6,0.34],[15.77,0.22],[16.40,0.33],[17.24,0.28],[17.99,0],
      ],
    });
    // 9. V3 等功率无痕剪切（压缩 1.375s 跑步段，对齐白光掠影）
    audio.setCrossfadeCut({
      skipSec: SKIP / FPS,
      fxStartSec: 322000 / 48000,
      fxEndSec: 329500 / 48000,
      musicStartSec: 304000 / 48000,
      musicEndSec: 315000 / 48000,
    });
    audio.setLimiter({ drive: 1.23, ceiling: 0.948 });
  },
});
''';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('verify Layer 1 orthogonal primitives, new GPU shaders and Layer 2 stdlib', (
    tester,
  ) async {
    const showcaseScript = r'''
      compose({
        config: { width: 540, height: 960, fps: 24, durationFrames: 48 },
        renderFrame(ctx, frame, t) {
          const p = frame / 47;
          std.fx.ambientBg(ctx, { grain: 0.003, seed: frame });

          // 1. Rich multi-span text + shadow
          ctx.drawText([
            { text: "Layer 1 ", color: "#FFFFFF", weight: 800 },
            { text: "× ", color: "#64D2FF", weight: 700 },
            { text: "Layer 2", color: "#FFB86C", weight: 800, italic: true },
          ], {
            x: 270, y: 72, anchorX: 0.5, anchorY: 0.5, fontSize: 42,
            shadow: { color: "rgba(0,0,0,0.6)", blur: 10, dx: 0, dy: 4 },
          });

          // 2. Progress ring (SVG path + trimEnd) & animated barChart
          std.chart.progressRing(ctx, 135, 220, 68, easeOutCubic(p), {
            strokeWidth: 14,
            label: Math.round(easeOutCubic(p) * 100) + "%",
            gradient: {
              type: "linear", units: "bounds", from: [0, 0], to: [1, 1],
              colors: ["#56B4FF", "#A78BFA"],
            },
          });
          std.chart.bar(ctx, [250, 150, 240, 145], [
            { label: "Q1", value: 45, color: "#60A5FA" },
            { label: "Q2", value: 78, color: "#818CF8" },
            { label: "Q3", value: 100, color: "#34D399" },
          ], p, { stagger: 0.12, labelFontSize: 20 });

          // 3. 3D perspective card flip (mat4 + transform)
          std.fx.cardFlip3D(ctx, 270, 445, easeInOutCubic(p),
            function () {
              ctx.drawRRect([110, 365, 320, 160], 24, {
                gradient: { type: "linear", units: "bounds", from: [0, 0], to: [1, 1], colors: ["#1E3A8A", "#3B82F6"] },
                shadow: { color: "rgba(59,130,246,0.45)", blur: 24, dx: 0, dy: 8 },
              });
              ctx.drawText("FRONT 3D", { x: 270, y: 445, anchorX: 0.5, anchorY: 0.5, fontSize: 34, weight: 800 });
            },
            function () {
              ctx.drawRRect([110, 365, 320, 160], 24, {
                gradient: { type: "linear", units: "bounds", from: [0, 0], to: [1, 1], colors: ["#7C2D12", "#F97316"] },
                shadow: { color: "rgba(249,115,22,0.45)", blur: 24, dx: 0, dy: 8 },
              });
              ctx.drawText("BACK 3D", { x: 270, y: 445, anchorX: 0.5, anchorY: 0.5, fontSize: 34, weight: 800 });
            }
          );

          // 4. Offscreen saveLayer with GPU bloomGlow + displacement + radialBlur
          ctx.saveLayer({
            effects: [
              { type: "bloomGlow", threshold: 0.55, intensity: 0.9, radius: 0.018 },
              { type: "displacement", mode: "shockwave", center: [0.5, 0.72], radius: p * 0.45, width: 0.06, strength: 0.03 },
              { type: "radialBlur", center: [0.5, 0.72], strength: 0.05 * Math.sin(p * Math.PI) },
            ],
          });
          ctx.drawVertices({
            mode: "triangles",
            positions: [120, 720, 270, 580, 420, 720],
            colors: ["#38BDF8", "#F472B6", "#FACC15"],
          });
          ctx.restore();

          // 5. ChromaKey shader smoke on a green-background offscreen layer
          ctx.saveLayer({
            effects: [{ type: "chromaKey", keyColor: "#00FF00", similarity: 0.28, smoothness: 0.08, spill: 0.5 }],
          });
          ctx.fillRect([40, 760, 120, 70], "#00FF00");
          ctx.fillOval(100, 795, 24, 24, "#F8FAFC");
          ctx.restore();

          // 6. Karaoke highlight text
          std.text.karaoke(ctx, "正交原语 + JS 标准库", p, {
            x: 270, y: 880, fontSize: 36, weight: 700,
          });
        },
      });
    ''';

    final orchestrator = ComposeRenderOrchestrator();
    final sheet = await orchestrator.renderFrames(
      source: showcaseScript,
      frameNumbers: const [0, 16, 32, 47],
      resolveSources: (_) async => const {},
    );
    expect(sheet.jpeg.length, greaterThan(10000));
    final outDir = Directory(
      p.join(Directory.current.path, 'build', 'compose_demo'),
    );
    await outDir.create(recursive: true);
    final file = File(p.join(outDir.path, 'primitives_sheet.jpg'));
    await file.writeAsBytes(sheet.jpeg, flush: true);
    expect(file.lengthSync(), greaterThan(10000));
  }, semanticsEnabled: false, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('render target motion-graphics demo on real GPU via Compose engine', (
    tester,
  ) async {
    final phone = File(_demoPhonePath);
    final film = File(_demoFilmPath);
    final ref = File(_demoRefPath);
    final hasDemoSources =
        phone.existsSync() && film.existsSync() && ref.existsSync();

    // 1. 验证 spec 与 ComposeLibrary
    expect(composeSpec('shaders')['ok'], isTrue);
    final support = await Directory.systemTemp.createTemp('compose_int_support_');
    final orchestrator = ComposeRenderOrchestrator();
    try {
      if (!hasDemoSources) {
        // 无本地三份素材时退化为自包含 GPU 着色器冒烟渲染，确保跨机可测。
        const smokeScript = r'''
          compose({
            config: { width: 360, height: 640, fps: 24, durationFrames: 24 },
            renderFrame(ctx, frame, t) {
              std.fx.ambientBg(ctx, { grain: 0.004, seed: frame });
              std.chart.progressRing(ctx, 180, 120, 44, t, { label: Math.round(t * 100) + "%" });
              ctx.drawText("姿势要帅", {
                x:180, y:320, anchorX:0.5, anchorY:0.5, fontSize:56, weight:800,
              });
              ctx.drawShader('beamGlint', {blendMode:'plus',params:{
                glintX:t, slope:0.244, centerY:0.5, strength:1, cut:clamp((frame-12)/12),
              }});
            },
            renderAudio(audio) {
              audio.addSubImpact(0.5, { gain: 0.4 });
            },
          });
        ''';
        final valid = await orchestrator.validate(smokeScript);
        expect(valid.config.durationFrames, 24);
        final outFile = File(p.join(support.path, 'smoke.mp4'));
        final res = await orchestrator.renderVideo(
          source: smokeScript,
          resolveSources: (_) async => const {},
          outputFile: outFile,
        );
        expect(res.file.existsSync(), isTrue);
        expect(res.hasAudio, isTrue);
        return;
      }

      final script = _targetDemoScript
          .replaceAll('__PHONE_PATH__', phone.path)
          .replaceAll('__FILM_PATH__', film.path)
          .replaceAll('__REF_PATH__', ref.path);

      final validation = await orchestrator.validate(script);
      expect(validation.config.width, 1080);
      expect(validation.config.height, 1920);
      expect(validation.config.fps, 48);
      expect(validation.config.durationFrames, 822);

      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      final library = ComposeLibrary('demo_work', db);
      final saved = await library.publish(
        composeId: null,
        expectedRevision: null,
        name: 'Reveric-姿势要帅-Compose',
        source: script,
        config: validation.config,
        diagnostics: validation.diagnostics,
      );
      expect(saved['revision'], 1);

      final outDir = Directory(
        p.join(Directory.current.path, 'build', 'compose_demo'),
      );
      await outDir.create(recursive: true);

      final sources = {'phone': phone, 'film': film, 'ref': ref};

      // 2. 先渲染 16 帧关键时刻拼图（验证 UI 弹出、打字机、聊天、剑光劈字、冲刺剑气、打斗追踪）
      final sheet = await orchestrator.renderFrames(
        source: script,
        frameNumbers: const [
          12, 22, 42, 77,
          105, 148, 182, 210,
          245, 274, 294, 306,
          314, 332, 440, 620,
        ],
        resolveSources: (_) async => sources,
      );
      final sheetFile = File(p.join(outDir.path, 'contact_sheet.jpg'));
      await sheetFile.writeAsBytes(sheet.jpeg, flush: true);
      expect(sheetFile.lengthSync(), greaterThan(50000));

      // 3. 完整渲染 1080x1920 @ 48fps MP4（含 WSOLA 变速音频与 -xerror 全片校验）
      final mp4File = File(p.join(outDir.path, 'Reveric-Compose-姿势要帅.mp4'));
      final watch = Stopwatch()..start();
      final result = await orchestrator.renderVideo(
        source: script,
        resolveSources: (_) async => sources,
        outputFile: mp4File,
        crf: 15,
        onProgress: (stage, progress, done, total) {
          if (stage != 'render' || done % 90 == 0 || done == total) {
            // ignore: avoid_print
            print(
              '[ComposeDemo] stage=$stage progress=${(progress * 100).toStringAsFixed(1)}% ($done/$total) elapsed=${watch.elapsed.inSeconds}s',
            );
          }
        },
      );
      watch.stop();
      // ignore: avoid_print
      print(
        '[ComposeDemo] DONE: ${result.file.path} '
        '${result.width}x${result.height}@${result.fps}fps '
        '${result.durationSec.toStringAsFixed(2)}s '
        'audio=${result.hasAudio} '
        'size=${(result.bytes / (1024 * 1024)).toStringAsFixed(2)}MB '
        'elapsed=${watch.elapsed.inSeconds}s',
      );
      expect(result.file.existsSync(), isTrue);
      expect(result.width, 1080);
      expect(result.height, 1920);
      expect(result.fps, 48);
      expect(result.hasAudio, isTrue);
      expect(result.durationSec, closeTo(822 / 48.0, 0.25));
      expect(result.bytes, greaterThan(5 * 1024 * 1024));
    } finally {
      if (await support.exists()) {
        await support.delete(recursive: true);
      }
    }
  }, semanticsEnabled: false, timeout: const Timeout(Duration(minutes: 20)));
}
