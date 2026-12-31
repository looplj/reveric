// 职责: 在固定逻辑画幅内把剪辑时间线求值为共享合成引擎的逐帧指令。
// 关联文件:
//   lib/shared/models/editing/document.dart
//   lib/shared/services/editing/compose_bridge.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/compose/text_layout.dart
import 'dart:math' as math;

import '../../models/editing/document.dart';
import '../../models/production/settings.dart';
import '../compose/draw_list.dart';
import '../compose/text_layout.dart';
import 'compose_bridge.dart';

typedef _Ops = List<Map<String, dynamic>>;
const _restore = <String, dynamic>{'op': 'restore'};

/// 时间、文字排版、旋转中心和脚本坐标不随输出分辨率变化。
class EditingTimelineEvaluator {
  EditingTimelineEvaluator(this.document, this.bridge, this.sourceSize) {
    final tracks =
        document.tracks.where((t) => t.kind != 'audio' && !t.hidden).toList()
          ..sort(
            (a, b) => a.kind == b.kind
                ? a.order.compareTo(b.order)
                : a.kind == 'video'
                ? -1
                : 1,
          );
    for (final track in tracks) {
      _tracks[track] = [];
    }
    for (final c in document.clips) {
      _byId[c.id] = c;
      _tracks[document.track(c.trackId)]?.add(c);
    }
    for (final t in document.transitions) {
      (_transitions[t.trackId] ??= []).add(t);
    }
  }
  final EditingDocument document;
  final EditingComposeBridge bridge;
  final Future<(int, int)> Function(String assetId) sourceSize;
  final _byId = <String, EditingClip>{};
  final _tracks = <EditingTrack, List<EditingClip>>{};
  final _transitions = <String, List<EditingTransition>>{};
  late final size = ProductionSettings.dimensions(document.ratio, '1080p');
  double get _w => size.$1.toDouble();
  double get _h => size.$2.toDouble();
  final _dimensions = <String, (int, int)>{};

  Future<ComposeFramePlan> evaluate(
    int frame,
    bool Function(EditingTrack, EditingClip) burns,
  ) async {
    _Ops ops = [
      {'op': 'clear', 'color': '#000000'},
    ];
    for (final entry in _tracks.entries) {
      final track = entry.key;
      final transition = _transitions[track.id]?.where((t) {
        final start = t.startAt(_byId[t.toClipId]!);
        return frame >= start && frame < start + t.durationFrames;
      }).firstOrNull;
      if (transition != null) {
        final from = _byId[transition.fromClipId]!,
            to = _byId[transition.toClipId]!;
        final local = frame - transition.startAt(to);
        final progress = local / (transition.durationFrames - 1);
        ops.addAll(
          await bridge.draw(
            local,
            size,
            transition: transition,
            from: await _clip(from, frame),
            to: await _clip(to, frame),
            progress: progress,
          ),
        );
        continue;
      }
      for (final clip in entry.value) {
        if (clip.startFrame <= frame &&
            frame < clip.endFrame &&
            (track.kind != 'text' || burns(track, clip))) {
          ops.addAll(await _clip(clip, frame));
        }
      }
    }
    for (final effect in document.effects) {
      if (effect.compose.enabled &&
          frame >= effect.startFrame &&
          frame < effect.endFrame) {
        final local = frame - effect.startFrame;
        ops = await bridge.draw(
          local,
          size,
          script: effect.compose,
          input: ops,
        );
      }
    }
    return ComposeFramePlan.timeline(
      frame: frame,
      ops: _grade(ops, document.colorGrade, frame),
      programs: bridge.programs,
    );
  }

  Future<_Ops> _clip(EditingClip c, int frame) async {
    final offset = frame - c.startFrame;
    final local = offset.clamp(0, c.durationFrames - 1);
    double value(String name, double base) => c.valueAt(name, local, base);
    final content = c.content;
    final (transform, alpha) = switch (content) {
      EditingVideoContent() => (content.transform, content.opacity),
      EditingTextContent() => (content.transform, content.opacity),
      _ => throw StateError('Audio clip in video layer'),
    };
    final scale = value('scale', transform.scale);
    final angle = value('rotation_deg', transform.rotationDeg) * math.pi / 180;
    var opacity = value('opacity', alpha);
    _Ops layer = [];
    if (content is EditingVideoContent) {
      if (content.fadeInFrames > 0) {
        opacity *= math.min(1, local / content.fadeInFrames);
      }
      if (content.fadeOutFrames > 0) {
        opacity *= math.min(
          1,
          (c.durationFrames - local) / content.fadeOutFrames,
        );
      }
      final source = content.source;
      final image = source.mediaType == 'image';
      // freeze 仅补没有源画面的部分。仍有余量时使用真实的前后画面。
      final int sample = image
          ? 0
          : offset
                .clamp(
                  -content.framesFromSourceStartAt(document.fps),
                  math.max(0, content.framesToSourceEndAt(document.fps) - 1),
                )
                .toInt();
      final crop = transform.crop ?? const [0.0, 0.0, 1.0, 1.0];
      final script = content.compose;
      final (width, height) = script == null
          ? (_dimensions[source.assetId] ??= await sourceSize(source.assetId))
          : size;
      final x = crop[0] * width, y = crop[1] * height;
      final w = (crop[2] - crop[0]) * width, h = (crop[3] - crop[1]) * height;
      final fit = math.min(_w / w, _h / h);
      final left = (_w - w * fit) / 2, top = (_h - h * fit) / 2;
      layer.add({
        'op': 'translate',
        'dx': -_w * transform.anchorX,
        'dy': -_h * transform.anchorY,
      });
      if (script == null) {
        final subject = content.subject;
        final time =
            content.sourceInUs / 1000000 +
            sample * content.speed / document.fps;
        Future<Map<String, dynamic>> draw(String id) async {
          final (sw, sh) = _dimensions[id] ??= await sourceSize(id);
          return {
            'op': image ? 'drawImage' : 'drawVideo',
            'source': id,
            if (!image) 'timeSec': time,
            'srcRect': [
              crop[0] * sw,
              crop[1] * sh,
              (crop[2] - crop[0]) * sw,
              (crop[3] - crop[1]) * sh,
            ],
            'dstRect': [left, top, w * fit, h * fit],
          };
        }

        if (subject != null && subject.effect == 'cutout') {
          // 蒙版红通道转为透明度；在独立图层内裁切，避免抹去下方轨道。
          layer.addAll([
            {'op': 'saveLayer'},
            await draw(source.assetId),
            {
              'op': 'saveLayer',
              'blendMode': 'dstIn',
              'colorMatrix': [
                0,
                0,
                0,
                0,
                0,
                0,
                0,
                0,
                0,
                0,
                0,
                0,
                0,
                0,
                0,
                1,
                0,
                0,
                0,
                0,
              ],
            },
            await draw(subject.maskId),
            _restore,
            _restore,
          ]);
        } else {
          layer.add(
            await draw(subject?.visualId ?? subject?.maskId ?? source.assetId),
          );
        }
      } else if (script.enabled) {
        layer.addAll([
          {
            'op': 'clipRect',
            'rect': [left, top, w * fit, h * fit],
          },
          {'op': 'translate', 'dx': left - x * fit, 'dy': top - y * fit},
          {'op': 'scale', 'sx': fit, 'sy': fit},
          ...await bridge.draw(
            local,
            size,
            script: script,
            sourceUs: content.sourceUsAt(sample, document.fps),
          ),
        ]);
      }
    } else if (content is EditingTextContent) {
      layer.addAll(_text(content, local, c.durationFrames, scale));
    }
    final sx = content is EditingTextContent ? 1.0 : scale;
    layer = [
      {'op': 'save'},
      {
        'op': 'translate',
        'dx': _w * value('x', transform.x),
        'dy': _h * value('y', transform.y),
      },
      if (angle != 0) {'op': 'rotate', 'angle': angle},
      if (sx != 1 || transform.flipX || transform.flipY)
        {
          'op': 'scale',
          'sx': transform.flipX ? -sx : sx,
          'sy': transform.flipY ? -sx : sx,
        },
      ...layer,
      _restore,
    ];
    for (final effect in c.effects) {
      if (effect.enabled) {
        layer = await bridge.draw(local, size, script: effect, input: layer);
      }
    }
    layer = _grade(layer, c.colorGrade, frame);
    if (opacity == 1 && c.blendMode == 'srcOver') {
      return layer;
    }
    return [
      {'op': 'saveLayer', 'opacity': opacity, 'blendMode': c.blendMode},
      ...layer,
      _restore,
    ];
  }

  _Ops _grade(_Ops ops, Map<String, double> grade, int frame) {
    if (grade.isEmpty) {
      return ops;
    }
    final saturation = grade['saturation'] ?? 1.0;
    final temperature = (grade['temperature'] ?? 0) * 40;
    final tint = (grade['tint'] ?? 0) * 40;
    final (r, g, b) = (
      .2126 * (1 - saturation),
      .7152 * (1 - saturation),
      .0722 * (1 - saturation),
    );
    final grain = grade['grain'] ?? 0;
    return [
      {
        'op': 'saveLayer',
        'colorMatrix': [
          r + saturation,
          g,
          b,
          0,
          temperature + tint / 2,
          r,
          g + saturation,
          b,
          0,
          -tint,
          r,
          g,
          b + saturation,
          0,
          -temperature + tint / 2,
          0,
          0,
          0,
          1,
          0,
        ],
        'effects': [
          {
            'type': 'colorGrade',
            'sCurve': grade['s_curve'] ?? 0,
            'sharpen': grade['sharpen'] ?? 0,
            'brightness': grade['brightness'] ?? 0,
            'contrast': grade['contrast'] ?? 1,
            'vignette': grade['vignette'] ?? 0,
          },
        ],
      },
      ...ops,
      if (grain > 0)
        {
          'op': 'drawShader',
          'shader': 'noise',
          'opacity': grain * .35,
          'blendMode': 'srcATop',
          'params': {'seed': frame, 'scale': 720},
        },
      _restore,
    ];
  }

  _Ops _text(
    EditingTextContent content,
    int frame,
    int duration,
    double scale,
  ) {
    final text = content.text.trim();
    final t = content.transform;
    final a = content.appearance;
    final fontSize =
        math.min(_w, _h) * (content.style == 'title' ? .075 : .05) * scale;
    final style = <String, dynamic>{
      'op': 'drawText',
      'text': text,
      'fontFamily': a['font_family'] ?? 'LXGWWenKai',
      'weight': a['weight'] ?? 400,
      'fontSize': fontSize,
      'maxWidth': _w * .84,
      'lineHeight': 1.4,
      'color': a['color'] ?? '#ffffff',
      'strokeColor': a['stroke_color'] ?? '#99000000',
      'strokeWidth': a['stroke_width'] ?? fontSize / 18,
      'shadow':
          a['shadow'] ?? {'color': '#80000000', 'dx': 0, 'dy': 1, 'blur': 0},
      'anchorX': t.anchorX,
      'anchorY': t.anchorY,
      'align': t.anchorX == .5
          ? 'center'
          : t.anchorX == 1
          ? 'right'
          : 'left',
      if (a['gradient'] != null)
        'gradient': {
          'colors': a['gradient'],
          'units': 'bounds',
          'from': [0, 0],
          'to': [0, 1],
        },
    };
    final keywords = (a['keywords'] as List?)?.cast<String>().where(
      (s) => s.isNotEmpty,
    );
    final matches = keywords == null || keywords.isEmpty
        ? const <RegExpMatch>[]
        : RegExp(
            keywords.map(RegExp.escape).join('|'),
          ).allMatches(text).toList();
    final highlight = a['highlight_color'] ?? '#ffe550';
    var cursor = 0;
    // 动画分组按文本顺序排列。保留跨组的命中，只着色组内相交的部分。
    List<Map<String, dynamic>>? spansFor(int start, int end) {
      while (cursor < matches.length && matches[cursor].end <= start) {
        cursor++;
      }
      if (cursor == matches.length || matches[cursor].start >= end) {
        return null;
      }
      final spans = <Map<String, dynamic>>[];
      for (var i = cursor; i < matches.length && matches[i].start < end; i++) {
        final match = matches[i];
        final left = math.max(start, match.start);
        final right = math.min(end, match.end);
        if (left > start) {
          spans.add({'text': text.substring(start, left)});
        }
        spans.add({'text': text.substring(left, right), 'color': highlight});
        start = right;
      }
      if (start < end) {
        spans.add({'text': text.substring(start, end)});
      }
      return spans;
    }

    final animation = a['animation'] as Map?;
    if (animation == null && matches.isNotEmpty) {
      style['spans'] = spansFor(0, text.length);
    }
    if (a['background_color'] == null && animation == null) {
      return [style];
    }
    final layout = measureComposeText(text, {
      ...style,
      if (animation != null) '_split': animation['split'] ?? 'grapheme',
    });
    final lines = layout['lines'] as List;
    final x = -(layout['width'] as double) * t.anchorX,
        y = -(layout['height'] as double) * t.anchorY;
    final ops = <Map<String, dynamic>>[];
    if (a['background_color'] != null && lines.isNotEmpty) {
      final left = lines.map((l) => l['left'] as double).reduce(math.min);
      final right = lines
          .map((l) => (l['left'] as double) + (l['width'] as double))
          .reduce(math.max);
      final pad = fontSize * .2;
      ops.add({
        'op': 'drawRRect',
        'rect': [x + left - pad, y, right - left + 2 * pad, layout['height']],
        'radius': a['background_radius'] ?? 0,
        'color': a['background_color'],
      });
    }
    if (animation == null) {
      return [...ops, style];
    }
    final ranges = layout['ranges'] as List;
    final glyphs = layout['glyphs'] as List;
    final enter = animation['enter_frames'] as int? ?? 12;
    final exit = animation['exit_frames'] as int? ?? 0;
    final stagger = animation['stagger_frames'] as int? ?? 0;
    final type = animation['type'];
    final easing = animation['easing'] ?? 'linear';
    double ease(double v) => EditingKeyframe.ease(easing, v.clamp(0.0, 1.0));
    final end = exit == 0 ? 1.0 : ease((duration - 1 - frame) / exit);
    for (var i = 0; i < ranges.length; i++) {
      final range = ranges[i] as List<int>;
      final elapsed = frame - stagger * i;
      if (elapsed < 0) {
        continue;
      }
      final p = type == 'typewriter'
          ? (stagger > 0 ||
                    enter == 0 ||
                    ease(frame / enter) * ranges.length > i
                ? 1.0
                : 0.0)
          : enter == 0
          ? 1.0
          : ease(elapsed / enter);
      final progress = math.min(p, end);
      if (progress <= 0) {
        continue;
      }
      final first = glyphs[range.first] as List<double>;
      final last = glyphs[range.last - 1] as List<double>;
      final left = math.min(first[0], last[0]);
      final right = math.max(first[0] + first[2], last[0] + last[2]);
      final token = text.substring(range.first, range.last);
      ops.add({
        ...style,
        'text': token,
        'spans': spansFor(range.first, range.last),
        'maxWidth': null,
        'align': 'left',
        'anchorX': .5,
        'anchorY': .5,
        'opacity': progress,
        'x': x + (left + right) / 2,
        'y':
            y +
            first[1] +
            first[3] / 2 +
            (type == 'slide' ? fontSize * (1 - progress) : 0),
        if (type == 'scale') 'fontSize': fontSize * (.5 + .5 * progress),
      });
    }
    return ops;
  }
}
