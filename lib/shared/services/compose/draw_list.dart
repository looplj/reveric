// 职责: 定义并严格校验代码合成引擎的配置、每帧 DrawList 与 AudioPlan 数据模型。
// 关联文件:
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/compose/audio_mixer.dart
//   lib/shared/services/compose/render_orchestrator.dart

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart' show visibleForTesting;

import '../../models/editing/transitions.dart';
import 'parameters.dart';

const composeMaxSourceBytes = 256 * 1024;
const composeMaxDurationFrames = 3600;
const composeMinFps = 12;
const composeMaxFps = 60;
const composeMinDimension = 160;
const composeMaxDimension = 3840;
const composeMaxOpsPerFrame = 1024;
const composeMaxAudioEvents = 2048;

class ComposeException implements Exception {
  const ComposeException(this.code, this.message, {this.details});

  final String code;
  final String message;
  final Map<String, dynamic>? details;

  @override
  String toString() => 'ComposeException($code): $message';
}

class ComposeSourceSpec {
  const ComposeSourceSpec({required this.key, this.assetId, this.path});

  final String key;
  final String? assetId;
  final String? path;

  factory ComposeSourceSpec.fromJson(String key, Object? raw) {
    if (raw is! Map) {
      throw ComposeException(
        'invalid_script',
        'Source "$key" must be an object with asset_id or path.',
      );
    }
    final assetId = raw['asset_id'];
    final path = raw['path'];
    final hasAsset = assetId is String && assetId.trim().isNotEmpty;
    final hasPath = path is String && path.trim().isNotEmpty;
    if (hasAsset == hasPath) {
      throw ComposeException(
        'invalid_script',
        'Source "$key" must specify exactly one of asset_id or path.',
      );
    }
    return ComposeSourceSpec(
      key: key,
      assetId: hasAsset ? assetId.trim() : null,
      path: hasPath ? path.trim() : null,
    );
  }

  Map<String, dynamic> toJson() => {
    if (assetId != null) 'asset_id': assetId,
    if (path != null) 'path': path,
  };
}

class ComposeConfig {
  const ComposeConfig({
    required this.width,
    required this.height,
    required this.fps,
    required this.durationFrames,
    required this.sources,
    this.role = 'clip',
    this.parameters = const ComposeParameters(),
  });

  final int width;
  final int height;
  final int fps;
  final int durationFrames;
  final Map<String, ComposeSourceSpec> sources;
  final String role;
  final ComposeParameters parameters;

  double get durationSeconds => durationFrames / fps;

  factory ComposeConfig.fromJson(Object? raw) {
    if (raw is! Map) {
      throw const ComposeException(
        'invalid_script',
        'compose() requires a config object.',
      );
    }
    final width = _reqInt(raw['width'], 'config.width');
    final height = _reqInt(raw['height'], 'config.height');
    final fps = _reqInt(raw['fps'], 'config.fps');
    final durationFrames = _reqInt(
      raw['durationFrames'],
      'config.durationFrames',
    );
    if (width < composeMinDimension ||
        width > composeMaxDimension ||
        width.isOdd ||
        height < composeMinDimension ||
        height > composeMaxDimension ||
        height.isOdd) {
      throw const ComposeException(
        'invalid_script',
        'config.width and config.height must be even integers in $composeMinDimension..$composeMaxDimension.',
      );
    }
    if (fps < composeMinFps || fps > composeMaxFps) {
      throw const ComposeException(
        'invalid_script',
        'config.fps must be an integer in $composeMinFps..$composeMaxFps.',
      );
    }
    if (durationFrames < 1 || durationFrames > composeMaxDurationFrames) {
      throw const ComposeException(
        'invalid_script',
        'config.durationFrames must be an integer in 1..$composeMaxDurationFrames.',
      );
    }
    final role = raw['role'] ?? 'clip';
    if (!const {'clip', 'effect', 'transition'}.contains(role)) {
      throw const ComposeException(
        'invalid_script',
        'Expected config.role clip, effect or transition.',
      );
    }
    final rawSources = raw['sources'];
    final sources = <String, ComposeSourceSpec>{};
    if (rawSources != null) {
      if (rawSources is! Map) {
        throw const ComposeException(
          'invalid_script',
          'config.sources must be an object mapping source keys to specs.',
        );
      }
      for (final entry in rawSources.entries) {
        final key = entry.key;
        if (key is! String || key.trim().isEmpty) {
          throw const ComposeException(
            'invalid_script',
            'Source keys must be non-empty strings.',
          );
        }
        sources[key] = ComposeSourceSpec.fromJson(key, entry.value);
      }
    }
    return ComposeConfig(
      width: width,
      height: height,
      fps: fps,
      durationFrames: durationFrames,
      role: role as String,
      parameters: ComposeParameters.parse(raw['params']),
      sources: Map.unmodifiable(sources),
    );
  }

  Map<String, dynamic> toJson() => {
    'width': width,
    'height': height,
    'fps': fps,
    'duration_frames': durationFrames,
    'duration_seconds': durationSeconds,
    if (role != 'clip') 'role': role,
    if (parameters.schema.isNotEmpty) 'params': parameters.schema,
    'sources': {
      for (final entry in sources.entries) entry.key: entry.value.toJson(),
    },
  };
}

/// 一次脚本加载共用的编译产物。帧指令只引用列表下标和当帧的参数。
class ComposeProgram {
  const ComposeProgram({
    required this.name,
    required this.key,
    required this.bundle,
    required this.input,
    required this.uniformCount,
    this.dualInput = false,
    this.vertices,
    this.indices,
  });
  final String name, key;
  final Uint8List bundle;
  final bool input;

  /// 由 drawShader 后的两段平铺指令供图，区别于 effects 上的单源滤镜。
  final bool dualInput;
  final int uniformCount;
  final Float32List? vertices;
  final Uint16List? indices;
  bool get mesh => vertices != null;
}

class ComposeFramePlan {
  static final _sceneTransitionModes = <int>{
    for (final preset in transitionPresets.values) ?preset.shaderMode,
  };

  /// 仅供测试构造可信指令。脚本输入必须经 [ComposeFramePlan.fromJson] 校验。
  @visibleForTesting
  const ComposeFramePlan({
    required this.frame,
    required this.ops,
    this.programs = const [],
  });

  /// 由时间线合并内部指令和已经通过 fromJson 校验的脚本帧。
  const ComposeFramePlan.timeline({
    required this.frame,
    required this.ops,
    required this.programs,
  });

  final List<ComposeProgram> programs;

  final int frame;

  /// 计划生成后，调用方须将指令及其数值缓冲区视为只读。
  final List<Map<String, dynamic>> ops;

  /// 仅比较绘制内容。帧号用于计算画面持续时间，不参与判重。
  bool hasSameDrawingAs(ComposeFramePlan other) =>
      identical(programs, other.programs) && _sameDrawValue(ops, other.ops);

  factory ComposeFramePlan.fromJson(
    int frame,
    Object? raw, {
    List<ComposeProgram> programs = const [],
  }) {
    if (raw is! List) {
      throw ComposeException(
        'invalid_script',
        'Frame $frame draw list must be an array.',
      );
    }
    if (raw.length > composeMaxOpsPerFrame) {
      throw ComposeException(
        'resource_limit',
        'Frame $frame exceeded maximum $composeMaxOpsPerFrame draw operations.',
      );
    }
    var shaderCalls = 0;
    void checkProgram(Map call, int index, {bool input = false}) {
      final id = call['program'], values = call['values'];
      if (id is! int ||
          id < 0 ||
          id >= programs.length ||
          programs[id].input != input ||
          programs[id].mesh != (!input && call['op'] == 'drawMesh') ||
          values is! List ||
          values.length != 4 * (1 + programs[id].uniformCount) ||
          values.any((x) => x is! num || x.abs() > 3.4028234e38)) {
        throw ComposeException(
          'invalid_script',
          'Invalid shader invocation.',
          details: {'frame': frame, 'op_index': index, 'field': 'program'},
        );
      }
      if (++shaderCalls > 32) {
        throw ComposeException(
          'resource_limit',
          'At most 32 custom shader calls per frame.',
          details: {'frame': frame, 'op_index': index},
        );
      }
    }

    final ops = <Map<String, dynamic>>[];
    // 回调各自拥有独立画布。分段符不能跨越 save 或 saveLayer 的边界。
    final inputs = <({int start, int depth, bool second})>[];
    var depth = 0;
    Never invalidInput(int index, String reason) {
      throw ComposeException(
        'invalid_script',
        'Frame $frame op[$index] drawShader.inputs: $reason.',
        details: {
          'frame': frame,
          'op_index': index,
          'field': 'drawShader.inputs',
        },
      );
    }

    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) {
        throw ComposeException(
          'invalid_script',
          'Frame $frame op[$i] must be an object.',
        );
      }
      final op = Map<String, dynamic>.from(item);
      final type = op['op'];
      if (type is! String || !_knownDrawOps.contains(type)) {
        throw ComposeException(
          'invalid_script',
          'Frame $frame op[$i] has unsupported op "$type".',
          details: {'frame': frame, 'op_index': i, 'op': type, 'field': 'op'},
        );
      }
      _validateDrawing(op, frame, i);
      if (type == 'drawMesh' ||
          (type == 'drawShader' && op.containsKey('program'))) {
        checkProgram(op, i);
        if (programs[op['program'] as int].dualInput) {
          // Rect.fromLTWH 以右下角保存尺寸。坐标过大时正宽高也会被舍入成空矩形。
          if (op['rect'] case [num x, num y, num w, num h]) {
            final right = x.toDouble() + w, bottom = y.toDouble() + h;
            if (!right.isFinite ||
                !bottom.isFinite ||
                right <= x ||
                bottom <= y) {
              invalidInput(i, 'expected a positive drawing rectangle');
            }
          } else {
            invalidInput(i, 'expected four rectangle coordinates');
          }
          inputs.add((start: i, depth: depth, second: false));
        }
      } else if (type == 'nextShaderInput' || type == 'endShaderInputs') {
        if (inputs.isEmpty ||
            inputs.last.depth != depth ||
            inputs.last.second != (type == 'endShaderInputs')) {
          invalidInput(i, 'unexpected $type or unbalanced save');
        }
        final group = inputs.removeLast();
        if (type == 'nextShaderInput') {
          inputs.add((start: group.start, depth: depth, second: true));
        }
      } else if (type == 'save' || type == 'saveLayer') {
        depth++;
      } else if (type == 'restore') {
        if (inputs.isNotEmpty && inputs.last.depth == depth) {
          invalidInput(i, 'restore outside the current input');
        }
        depth--;
      }
      final effects = op['effects'];
      if (effects is List) {
        for (var j = 0; j < effects.length; j++) {
          final effect = effects[j];
          if (effect is! Map) {
            continue;
          }
          if (effect['type'] == 'custom') {
            checkProgram(effect, i, input: true);
          } else if (effect['type'] == 'sceneTransition') {
            final mode = effect['mode'];
            if (mode is! int || !_sceneTransitionModes.contains(mode)) {
              throw ComposeException(
                'invalid_script',
                'Frame $frame op[$i] effects[$j].mode must be a registered sceneTransition integer.',
                details: {
                  'frame': frame,
                  'op_index': i,
                  'op': type,
                  'field': 'effects[$j].mode',
                },
              );
            }
          }
        }
      }
      ops.add(op);
    }
    if (inputs.isNotEmpty) {
      invalidInput(inputs.last.start, 'missing shader input boundary');
    }
    for (final (i, op) in ops.indexed) {
      if (op['op'] != 'saveLayer' || op['textureKey'] == null) {
        continue;
      }
      final length = op['groupLength'];
      if (length is! int ||
          length < 2 ||
          length > ops.length - i ||
          op['textureKey'] is! String) {
        throw ComposeException(
          'invalid_script',
          'Invalid static layer at frame $frame op[$i].',
        );
      }
      var depth = 1;
      for (var j = i + 1; j < i + length; j++) {
        final kind = ops[j]['op'];
        if (kind == 'save' || kind == 'saveLayer') {
          depth++;
        } else if (kind == 'restore') {
          depth--;
        }
        if ((depth == 0) != (j == i + length - 1)) {
          throw ComposeException(
            'invalid_script',
            'Unbalanced static layer at frame $frame op[$i].',
          );
        }
      }
    }
    return ComposeFramePlan(
      frame: frame,
      ops: List.unmodifiable(ops),
      programs: programs,
    );
  }
}

// 绘制指令只有 JSON 值和数值缓冲区。按键直接查找，避免为 Map 的每个值
// 计算深哈希，尤其是首个坐标就已变化的粒子和顶点数组。
bool _sameDrawValue(Object? a, Object? b) {
  if (identical(a, b)) {
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) {
      return false;
    }
    for (final key in a.keys) {
      final value = a[key];
      if ((value == null && !b.containsKey(key)) ||
          !_sameDrawValue(value, b[key])) {
        return false;
      }
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) {
      return false;
    }
    if (a is List<num> && b is List<num>) {
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) {
          return false;
        }
      }
      return true;
    }
    for (var i = 0; i < a.length; i++) {
      if (!_sameDrawValue(a[i], b[i])) {
        return false;
      }
    }
    return true;
  }
  return a == b;
}

const _knownDrawOps = <String>{
  'clear',
  'save',
  'restore',
  'translate',
  'rotate',
  'scale',
  'skew',
  'transform',
  'clipRect',
  'clipRRect',
  'clipPath',
  'saveLayer',
  'drawRect',
  'drawRRect',
  'drawOval',
  'drawLine',
  'drawPath',
  'drawText',
  'drawVideo',
  'drawImage',
  'drawShader',
  'nextShaderInput',
  'endShaderInputs',
  'drawMesh',
  'drawParticles',
  'drawVertices',
  'drawAtlas',
};

class ComposeAudioPlan {
  const ComposeAudioPlan({
    required this.events,
    this.limiterDrive = 1.0,
    this.limiterCeiling = 0.96,
    this.crossfadeCut,
  });

  final List<Map<String, dynamic>> events;
  final double limiterDrive;
  final double limiterCeiling;
  final Map<String, dynamic>? crossfadeCut;

  bool get isEmpty => events.isEmpty;

  factory ComposeAudioPlan.fromJson(Object? raw) {
    if (raw == null) {
      return const ComposeAudioPlan(events: []);
    }
    if (raw is! Map) {
      throw const ComposeException(
        'invalid_script',
        'Audio plan must be an object.',
      );
    }
    final rawEvents = raw['events'];
    if (rawEvents is! List) {
      throw const ComposeException(
        'invalid_script',
        'Audio plan events must be an array.',
      );
    }
    if (rawEvents.length > composeMaxAudioEvents) {
      throw const ComposeException(
        'resource_limit',
        'Audio plan exceeded maximum $composeMaxAudioEvents events.',
      );
    }
    final events = <Map<String, dynamic>>[];
    for (var i = 0; i < rawEvents.length; i++) {
      final item = rawEvents[i];
      if (item is! Map) {
        throw ComposeException(
          'invalid_script',
          'Audio event[$i] must be an object.',
        );
      }
      final event = Map<String, dynamic>.from(item);
      final kind = event['kind'];
      if (kind is! String || !_knownAudioEvents.contains(kind)) {
        throw ComposeException(
          'invalid_script',
          'Audio event[$i] has unsupported kind "$kind".',
        );
      }
      _validateFinite(event, 'audio.events[$i]');
      events.add(event);
    }
    final limiter = raw['limiter'];
    var drive = 1.0;
    var ceiling = 0.96;
    if (limiter is Map) {
      drive = _optDouble(limiter['drive'], 1.0).clamp(0.1, 10.0);
      ceiling = _optDouble(limiter['ceiling'], 0.96).clamp(0.1, 1.0);
    }
    final cut = raw['crossfadeCut'];
    Map<String, dynamic>? parsedCut;
    if (cut is Map) {
      parsedCut = Map<String, dynamic>.from(cut);
      _validateFinite(parsedCut, 'audio.crossfadeCut');
    }
    return ComposeAudioPlan(
      events: List.unmodifiable(events),
      limiterDrive: drive,
      limiterCeiling: ceiling,
      crossfadeCut: parsedCut,
    );
  }
}

const _knownAudioEvents = <String>{
  'clip',
  'tap',
  'sweep',
  'subImpact',
  'sparkle',
  'pcm',
};

int _reqInt(Object? value, String path) {
  if (value is int) {
    return value;
  }
  if (value is double && value.isFinite && value == value.roundToDouble()) {
    return value.round();
  }
  throw ComposeException('invalid_script', '$path must be an integer.');
}

double _optDouble(Object? value, double fallback) {
  if (value is num && value.isFinite) {
    return value.toDouble();
  }
  return fallback;
}

// Build field paths only for invalid values, including non-finite CSS channels.
String? _invalidPath(Object? value) {
  if (value is num) {
    return value.isFinite ? null : '';
  }
  if (value is List<int>) {
    // 整数天然有限，颜色数量与顶点索引范围由各绘制指令校验。
    return null;
  }
  if (value is List) {
    for (var i = 0; i < value.length; i++) {
      final issue = _invalidPath(value[i]);
      if (issue != null) {
        return '[$i]$issue';
      }
    }
  } else if (value is Map) {
    for (final key in value.keys) {
      final item = value[key];
      if (item is String &&
          (key == 'color' || key.toString().endsWith('Color')) &&
          _invalidChannel(item)) {
        return '.$key';
      }
      if (key == 'colors' && item is List && item is! List<num>) {
        for (var i = 0; i < item.length; i++) {
          if (item[i] is String && _invalidChannel(item[i] as String)) {
            return '.colors[$i]';
          }
        }
      }
      final issue = _invalidPath(item);
      if (issue != null) {
        return '.$key$issue';
      }
    }
  }
  return null;
}

bool _invalidChannel(String value) {
  final color = value.trim();
  if (!color.startsWith('rgb(') && !color.startsWith('rgba(')) {
    return false;
  }
  if (!color.endsWith(')')) {
    return true;
  }
  final parts = color
      .substring(color.indexOf('(') + 1, color.length - 1)
      .split(',');
  return parts.length != (color.startsWith('rgba') ? 4 : 3) ||
      parts.any((v) => double.tryParse(v)?.isFinite != true);
}

void _validateFinite(Object? value, String path) {
  final issue = _invalidPath(value);
  if (issue != null) {
    throw ComposeException(
      'invalid_script',
      '$path$issue contains a non-finite number or invalid color.',
      details: {'field': '$path$issue'},
    );
  }
}

void _validateDrawing(Map<String, dynamic> op, int frame, int index) {
  final kind = op['op'];
  Never fail(String field, String reason) {
    throw ComposeException(
      'invalid_script',
      'Frame $frame op[$index] $kind.$field: $reason.',
      details: {'frame': frame, 'op_index': index, 'op': kind, 'field': field},
    );
  }

  final issue = _invalidPath(op);
  if (issue != null) {
    fail(
      issue.startsWith('.') ? issue.substring(1) : issue,
      'invalid color or non-finite number',
    );
  }
  for (final field in const ['gradient', 'strokeGradient']) {
    final gradient = op[field];
    if (gradient == null) {
      continue;
    }
    if (gradient is! Map) {
      fail(field, 'expected a gradient object');
    }
    final colors = gradient['colors'];
    if (colors is! List || colors.length < 2) {
      fail('$field.colors', 'expected at least two colors');
    }
    final stops = gradient['stops'];
    if (stops == null) {
      continue;
    }
    if (stops is! List || stops.length != colors.length) {
      fail('$field.stops', 'expected one stop per color');
    }
    num previous = 0;
    for (var i = 0; i < stops.length; i++) {
      final stop = stops[i];
      if (stop is! num || stop < previous || stop > 1) {
        fail('$field.stops[$i]', 'expected nondecreasing values in 0..1');
      }
      previous = stop;
    }
  }

  List numbers(String key) {
    final values = op[key];
    if (values is! List ||
        (values is! List<num> && values.any((v) => v is! num))) {
      fail(key, 'expected a numeric array');
    }
    return values;
  }

  void colors(int count) {
    final raw = op['colors'];
    if (raw != null && (raw is! List || raw.length != count)) {
      fail('colors', 'expected $count colors');
    }
  }

  switch (kind) {
    case 'drawParticles':
      final shape = op['kind'] ?? 'circle';
      if (shape != 'circle' && shape != 'line' && shape != 'rect') {
        fail('kind', 'expected circle, line or rect');
      }
      final items = op['items'];
      if (items is! Float32List) {
        fail('items', 'expected a flat Float32Array');
      }
      final base = shape == 'circle' ? 3 : 4;
      final stride = op['stride'];
      if (stride is! int || (stride != base && stride != base + 4)) {
        fail('stride', 'expected $base or ${base + 4}');
      }
      if (items.length % stride != 0 || items.length ~/ stride > 4096) {
        fail('items', 'expected up to 4096 complete particle records');
      }
    case 'drawAtlas':
      if (op['source'] is! String || (op['source'] as String).isEmpty) {
        fail('source', 'expected an image source');
      }
      final rects = numbers('rects');
      if (rects.length % 4 != 0 || rects.length > 4096 * 4) {
        fail('rects', 'expected up to 4096 rectangles');
      }
      if (numbers('transforms').length != rects.length) {
        fail('transforms', 'expected one transform per rectangle');
      }
      colors(rects.length ~/ 4);
    case 'drawVertices':
      final positions = numbers('positions');
      final count = positions.length ~/ 2;
      if (positions.length.isOdd || count < 3 || count > 65536) {
        fail('positions', 'expected 3..65536 XY pairs');
      }
      colors(count);
      if (op['indices'] != null) {
        final indices = numbers('indices');
        if (indices.isNotEmpty && indices.length < 3) {
          fail('indices', 'expected at least three indices');
        }
        for (var i = 0; i < indices.length; i++) {
          final value = indices[i] as num;
          if (value < 0 || value >= count || value != value.truncate()) {
            fail('indices[$i]', 'expected an integer in 0..${count - 1}');
          }
        }
      }
  }
}

/// 抽取指定帧集合中所有 `drawVideo` / `drawImage` 依赖的源采样点（去重并排序）。
Map<String, List<double>> collectFrameMediaRequests(
  Iterable<ComposeFramePlan> frames,
) {
  final bySource = <String, Set<double>>{};
  for (final frame in frames) {
    for (final op in frame.ops) {
      final kind = op['op'];
      if (kind != 'drawVideo' && kind != 'drawImage' && kind != 'drawAtlas') {
        continue;
      }
      final source = op['source'];
      if (source is! String || source.isEmpty) {
        continue;
      }
      final timeSec = kind != 'drawVideo'
          ? 0.0
          : ((op['timeSec'] as num?)?.toDouble() ?? 0.0);
      bySource
          .putIfAbsent(source, () => <double>{})
          .add(math.max(0.0, timeSec));
    }
  }
  return {
    for (final entry in bySource.entries)
      entry.key: entry.value.toList()..sort(),
  };
}
