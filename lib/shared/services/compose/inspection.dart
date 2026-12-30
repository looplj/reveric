// 职责: 汇总合成检查中的布局、像素、转场和混音异常，限制返回给 Agent 的诊断体积。
// 关联文件:
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/render_orchestrator.dart
//   lib/shared/services/compose/audio_mixer.dart

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' show MatrixUtils;
import 'package:vector_math/vector_math_64.dart' show Matrix4;

import 'draw_list.dart';

class ComposeInspection {
  final _issues = <Map<String, dynamic>>[];
  final _transitions = <int>{};
  final _review = <int>{};
  int _previousTransition = -2;
  double _progress = 0;
  int _count = 0;
  int _frame = 0;
  int _previousFrame = -1;
  int _runStart = -1;
  int _peakOps = 0;
  Uint8List? _previous;
  int _same = 0;
  int _black = 0;
  int _quiet = 0;
  int _clips = 0;
  double _peak = 0;
  int _audioSamples = 0;

  void _issue(String code, [int? op]) {
    _count++;
    if (_issues.length < 64) {
      _issues.add({'frame': _frame, 'op_index': ?op, 'code': code});
    }
  }

  void begin(ComposeFramePlan plan) {
    _frame = plan.frame;
    if (_previousTransition == _frame - 1 &&
        !plan.ops.any((o) => o['op'] == 'transition')) {
      _review.addAll([_frame - 2, _frame - 1, _frame]);
    }
    _peakOps = math.max(_peakOps, plan.ops.length);
    var passes = 0;
    for (final op in plan.ops) {
      if (op['op'] == 'transition') {
        _transitions.add(_frame);
        final progress = (op['progress'] as num).toDouble();
        if (_frame != _previousTransition + 1 ||
            progress < _progress ||
            progress == 1 ||
            (_progress < .5 && progress >= .5)) {
          _review.addAll([_frame - 1, _frame, _frame + 1]);
        }
        _progress = progress;
        _previousTransition = _frame;
      }
      if (op['effects'] case final List effects) {
        passes += effects.length;
      }
      if (op['op'] == 'saveLayer') {
        passes++;
      }
    }
    if (plan.ops.length >= 768 || passes >= 12) {
      _issue('high_draw_cost');
    }
  }

  Matrix4 transform(ui.Canvas canvas, Matrix4? parent) {
    final local = Matrix4.fromFloat64List(canvas.getTransform());
    return parent == null ? local : parent * local;
  }

  // 子画布先缩放到离屏纹理，检查坐标时还原到合成画布。
  Matrix4 layerTransform(
    ui.Canvas canvas,
    Matrix4? parent,
    ui.Rect rect,
    int width,
    int height,
  ) => transform(canvas, parent)
    ..translateByDouble(rect.left, rect.top, 0, 1)
    ..scaleByDouble(rect.width / width, rect.height / height, 1, 1);

  void bounds(
    int index,
    ui.Canvas canvas,
    ui.Rect local,
    int width,
    int height, {
    Matrix4? parent,
    bool text = false,
    bool truncated = false,
    double? sourceAspect,
  }) {
    final rect = MatrixUtils.transformRect(transform(canvas, parent), local);
    final frame = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    if (truncated) {
      _issue('text_truncated', index);
    }
    if (!rect.isFinite ||
        !frame.inflate(.5).contains(rect.topLeft) ||
        !frame.inflate(.5).contains(rect.bottomRight)) {
      _issue(text ? 'text_overflow' : 'layer_outside', index);
    } else if (text &&
        (rect.left < width * .05 ||
            rect.right > width * .95 ||
            rect.top < height * .05 ||
            rect.bottom > height * .95)) {
      _issue('text_unsafe', index);
    }
    if (sourceAspect != null &&
        sourceAspect > 0 &&
        !local.isEmpty &&
        (local.width / local.height / sourceAspect - 1).abs() > .03) {
      _issue('media_stretched', index);
    }
  }

  void pixels(Uint8List rgba) {
    var lit = 0, change = 0;
    final previous = _previous;
    for (var i = 0; i < rgba.length; i += 4) {
      if (rgba[i] > 12 || rgba[i + 1] > 12 || rgba[i + 2] > 12) {
        lit++;
      }
      if (previous != null) {
        for (var k = i; k < i + 3; k++) {
          change += (previous[k] - rgba[k]).abs();
        }
      }
    }
    if (lit < rgba.length * .00125) {
      _black++;
      _issue('black_frame');
    }
    if (previous != null && change < rgba.length * .375) {
      if (_same == 0) {
        _runStart = _previousFrame;
      }
      _same++;
      if (_same == 2) {
        _issue(_frame == _runStart + 2 ? 'static_run' : 'repeated_samples');
      }
    } else {
      _same = 0;
    }
    _previous = rgba;
    _previousFrame = _frame;
  }

  void audio(Float32List stereo) {
    for (var i = 0; i < stereo.length; i += 2) {
      final peak = math.max(stereo[i].abs(), stereo[i + 1].abs());
      _peak = math.max(_peak, peak);
      if (peak >= 1) {
        _clips++;
      }
      _quiet = peak <= .001 ? _quiet + 1 : 0;
      if (_quiet == 96000) {
        _count++;
      }
      if (_quiet == 96000 && _issues.length < 64) {
        _issues.add({
          'code': 'long_silence',
          'start_sec': (_audioSamples + 1 - _quiet) / 48000,
        });
      }
      _audioSamples++;
    }
  }

  Map<String, dynamic> result(List<int> frames, int durationFrames) => {
    if (frames.length <= 16)
      'checked_frames': frames
    else
      'checked_range': [frames.first, frames.last],
    'checked_frame_count': frames.length,
    'transition_frames': _transitions.take(64).toList(),
    'transition_frame_count': _transitions.length,
    'review_frames':
        (_review.where((f) => f >= 0 && f < durationFrames).toList()..sort())
            .take(16)
            .toList(),
    'black_frames': _black,
    'max_frame_ops': _peakOps,
    if (_audioSamples > 0) 'audio': {'peak': _peak, 'clipped_samples': _clips},
    'issue_count': _count + (_clips > 0 ? 1 : 0),
    'issues': [
      if (_clips > 0) {'code': 'audio_clipping'},
      ..._issues,
    ],
  };
}
