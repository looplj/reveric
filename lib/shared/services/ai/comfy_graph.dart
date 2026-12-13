// 职责: 从可执行图、App Mode 和连线识别可绑定的参数，校验后将任务值填入工作流副本。
// 关联文件:
//   lib/shared/services/ai/comfy_canvas.dart
//   lib/shared/models/comfy_workflow.dart
//   lib/shared/widgets/settings/comfy_models.dart
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import '../../models/comfy_workflow.dart';
import 'comfy_canvas.dart';

class ComfyGraph {
  ComfyGraph(ComfyJson raw, ComfyJson info) {
    final canvas = ComfyCanvas(info)..read(raw);
    nodes = canvas.graph;
    _info = info;
    final extra = raw['extra'] as Map?;
    final app = extra?['linearMode'] == false
        ? null
        : extra?['linearData'] ?? extra?['appMode'];
    final selected = <String>[];
    final picked = <String>[];
    if (app is Map) {
      for (final o in app['outputs'] as List? ?? []) {
        selected.add((o is Map ? o['id'] ?? o['nodeId'] : o).toString());
      }
      for (final pair in app['inputs'] as List? ?? []) {
        if (pair is List && pair.length >= 2) {
          final parts = pair.first.toString().split(':');
          picked.add(
            '${parts.length >= 3 ? Uri.decodeComponent(parts[1]) : pair.first}.${pair[1]}',
          );
        }
      }
    }
    final ids = nodes.keys.toList()
      ..sort((a, b) {
        final x = int.tryParse(a), y = int.tryParse(b);
        return x != null && y != null ? x.compareTo(y) : a.compareTo(b);
      });
    final outputs = <String, bool>{};
    for (final id in ids) {
      final type = _type(id);
      if (RegExp(
        r'SaveVideo|VideoCombine|VideoOutput|SaveWEBM',
        caseSensitive: false,
      ).hasMatch(type)) {
        outputs[id] = true;
      } else if (RegExp(
        'SaveImage|PreviewImage|ImageSave|SaveAnimated',
        caseSensitive: false,
      ).hasMatch(type)) {
        outputs[id] = false;
      }
    }
    final candidates = selected.isEmpty
        ? outputs.keys
        : selected.where(outputs.containsKey);
    if (candidates.isEmpty) {
      throw const FormatException('No supported image or video output');
    }
    final output = candidates.firstWhere(
      (id) => outputs[id]!,
      orElse: () => candidates.firstWhere(
        (id) => !_type(id).startsWith('Preview'),
        orElse: () => candidates.first,
      ),
    );
    final video = outputs[output]!;
    for (final id in outputs.keys) {
      if (outputs[id] == video) {
        _add('output', id, id);
      }
    }
    final active = _upstream([output]);
    final positive = <String>{}, negative = <String>{};
    for (final id in active) {
      for (final e in _inputs(id).entries) {
        if (e.value is! List || e.value.length != 2 || e.value.last is! int) {
          continue;
        }
        if (e.key == 'negative') {
          negative.addAll(
            _upstream([e.value.first.toString()], condition: 'negative'),
          );
        }
        if ({'positive', 'guider', 'conditioning'}.contains(e.key)) {
          positive.addAll(
            _upstream([e.value.first.toString()], condition: 'positive'),
          );
        }
      }
    }

    final automatic = {'output': output};
    final seeds = <String, List<int>>{};
    final switches = <String, bool>{};
    final text = <String>[], media = <String, String>{};
    final sizes = <String>[];
    double? fps;
    int frameStep = 1;
    for (final id in ids) {
      final type = _type(id);
      final inputs = _inputs(id);
      final live = active.contains(id);
      final title = _title(id);
      final tag = RegExp(
        r'\(input:\s*(\w+)\s*\)|\$(\w+)\.',
        caseSensitive: false,
      ).firstMatch(title);
      final role = (tag?.group(1) ?? tag?.group(2))?.toLowerCase();
      for (final e in inputs.entries) {
        final key = e.key;
        final path = '$id.$key';
        final v = e.value;
        final exposed = picked.isEmpty || picked.contains(path);
        if (v is String) {
          if ({
                'text',
                'prompt',
                'string',
                'positive',
                'positive_prompt',
                'text_g',
                'text_l',
                'caption',
                'value',
                'user_prompt',
                'instruction',
              }.contains(key) ||
              role == 'prompt' ||
              picked.contains(path) &&
                  !{
                    'image',
                    'audio',
                    'video',
                    'path',
                    'ratio',
                    'aspect_ratio',
                  }.contains(key)) {
            _add('prompt', path, id);
            if (live &&
                exposed &&
                (role == 'prompt' ||
                    positive.contains(id) ||
                    !negative.contains(id)) &&
                !RegExp(
                  'negative|反向|负面',
                  caseSensitive: false,
                ).hasMatch(title)) {
              text.add(path);
            }
          }
          if ({'image', 'video', 'audio'}.contains(key) ||
              RegExp(
                    'Load(Image|Video|Audio)',
                    caseSensitive: false,
                  ).hasMatch(type) &&
                  key == 'path') {
            final kind = key == 'path'
                ? (type.toLowerCase().contains('video')
                      ? 'video'
                      : type.toLowerCase().contains('audio')
                      ? 'audio'
                      : 'image')
                : key;
            _add(kind, path, id);
            if (live && exposed) {
              media[path] = kind;
            }
          }
          if ({'ratio', 'aspect_ratio'}.contains(key)) {
            _add('ratio', path, id);
            if (live && exposed) {
              automatic.putIfAbsent('ratio', () => path);
            }
          }
        }
        if (live && video && v is bool) {
          switches[path] = v;
          _add('switch', path, id);
          if (exposed &&
              {'generate_audio', 'enable_audio', 'with_audio'}.contains(key)) {
            automatic.putIfAbsent('audio', () => path);
          }
          if (exposed && {'prompt_extend', 'expand_prompt'}.contains(key)) {
            automatic.putIfAbsent('promptExtend', () => path);
          }
        }
        if (!live || v is! num) {
          continue;
        }
        if (key == 'seed' || key.endsWith('.seed') || key.endsWith('_seed')) {
          if (canvas.fixed.contains(path) ||
              inputs['control_after_generate'] == 'fixed') {
            continue;
          }
          final desc =
              info[type]?['input']?['required']?[key] ??
              info[type]?['input']?['optional']?[key];
          final opts = desc is List && desc.length > 1 && desc[1] is Map
              ? desc[1] as Map
              : const {};
          final lower = max(0, (opts['min'] as num?)?.toInt() ?? 0);
          final upper = ((opts['max'] as num?) ?? 0xffffffffffff)
              .clamp(lower, 0x7fffffffffffffff)
              .toInt();
          seeds[path] = [lower, upper];
          continue;
        }
        _add('number', path, id);
        if (exposed && key == 'value') {
          if (role == 'width' ||
              role == 'height' ||
              video && role == 'duration') {
            automatic.putIfAbsent(role!, () => path);
          }
          if (role == 'fps' && v > 0) {
            fps = v.toDouble();
          }
        }
        if (key == 'width' &&
            inputs['height'] is num &&
            exposed &&
            RegExp(
              'Latent|ImageToVideo|Video|Resolution|Size|Dimensions',
              caseSensitive: false,
            ).hasMatch(type)) {
          sizes.add(id);
        }
        if (video) {
          if ({'fps', 'frame_rate'}.contains(key) && v > 0) {
            fps ??= v.toDouble();
          }
          if (exposed &&
              {'duration', 'seconds', 'video_duration'}.contains(key)) {
            automatic.putIfAbsent('duration', () => path);
          }
          if (exposed &&
              {'frames', 'num_frames', 'length'}.contains(key) &&
              RegExp(
                'Video|Wan|LTX|Hunyuan|Mochi|Latent',
                caseSensitive: false,
              ).hasMatch(type)) {
            automatic.putIfAbsent('frames', () => path);
            if (RegExp(
              'Wan|LTX|Hunyuan|Mochi',
              caseSensitive: false,
            ).hasMatch(type)) {
              frameStep = 4;
            }
          }
        }
      }
    }
    if (automatic.containsKey('duration')) {
      automatic.remove('frames');
    }
    if (sizes.isNotEmpty) {
      final id = sizes.firstWhere(
        (id) => picked.contains('$id.width'),
        orElse: () => sizes.first,
      );
      automatic['width'] = '$id.width';
      automatic['height'] = '$id.height';
    }
    for (final p in [
      ...picked,
      ...text.where(
        (p) => RegExp(
          r'\(input:prompt\)|\$prompt\.|正向|positive prompt',
          caseSensitive: false,
        ).hasMatch(_title(p.split('.').first)),
      ),
      ...text.where((p) => positive.contains(p.split('.').first)),
      ...text,
    ]) {
      if (text.contains(p)) {
        automatic['prompt'] = p;
        break;
      }
    }
    final order = <String>{...picked.where(media.containsKey), ...media.keys};
    final counts = <String, int>{};
    for (final p in order) {
      final kind = media[p]!;
      final title = _title(p.split('.').first);
      String role = 'reference_$kind';
      if (video && kind == 'image') {
        if (RegExp(
          'last.?frame|end.?frame|尾帧',
          caseSensitive: false,
        ).hasMatch(title)) {
          role = 'last_frame';
        } else if (RegExp(
              'first.?frame|start.?frame|首帧',
              caseSensitive: false,
            ).hasMatch(title) ||
            _feeds(p.split('.').first, {'start_image', 'first_frame'})) {
          role = 'first_frame';
        } else if (_feeds(p.split('.').first, {'end_image', 'last_frame'})) {
          role = 'last_frame';
        }
        if ((counts[role] ?? 0) > 0) {
          role = 'reference_image';
        }
      }
      final index = counts[role] ?? 0;
      automatic['$role.$index'] = p;
      counts[role] = index + 1;
    }
    final hash = sha256
        .convert(
          utf8.encode(
            jsonEncode([nodes, app, automatic, seeds, canvas.fixed.toList()]),
          ),
        )
        .toString();
    inferred = ComfyWorkflow(
      hash: hash,
      video: video,
      automatic: automatic,
      seeds: seeds,
      switches: switches,
      fps: fps,
      frameStep: frameStep,
    );
  }

  late final ComfyJson _info;
  late final Map<String, ComfyJson> nodes;
  late final ComfyWorkflow inferred;
  final choices = <String, Map<String, String>>{};
  String _type(String id) => nodes[id]!['class_type'] as String;
  String _title(String id) =>
      nodes[id]!['_meta']?['title'] as String? ?? _type(id);
  ComfyJson _inputs(String id) => nodes[id]!['inputs'] as ComfyJson;
  void _add(String kind, String path, String id) {
    (choices[kind] ??= {})[path] = '${_title(id)} · #$path';
  }

  // 同一节点可分别输出正负条件（如 WanImageToVideo），不能把整棵共享子图判为负向。
  Set<String> _upstream(Iterable<String> roots, {String? condition}) {
    final seen = <String>{};
    final pending = roots.toList();
    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (!nodes.containsKey(id) || !seen.add(id)) {
        continue;
      }
      final inputs = _inputs(id);
      if (condition == 'negative' && _type(id) == 'ConditioningZeroOut') {
        continue;
      }
      final upstream = condition != null && inputs.containsKey(condition)
          ? [inputs[condition]]
          : inputs.values;
      for (final v in upstream) {
        if (v is List && v.length == 2 && v.last is int) {
          pending.add(v.first.toString());
        }
      }
    }
    return seen;
  }

  bool _feeds(String id, Set<String> keys) => nodes.keys.any(
    (node) => _inputs(node).entries.any(
      (e) =>
          keys.contains(e.key) &&
          e.value is List &&
          e.value.first.toString() == id,
    ),
  );

  Map<String, Map<String, String>> get fields {
    final numbers = choices['number'] ?? {};
    final images = choices['image'] ?? {};
    return {
      'output': choices['output']!,
      'prompt': ?choices['prompt'],
      'ratio': ?choices['ratio'],
      'audio': ?choices['switch'],
      'promptExtend': ?choices['switch'],
      if (numbers.isNotEmpty) ...{
        'width': numbers,
        'height': numbers,
        if (inferred.video) ...{'duration': numbers, 'frames': numbers},
      },
      if (inferred.video && images.isNotEmpty) ...{
        'first_frame.0': images,
        'last_frame.0': images,
      },
      for (final kind in [
        'image',
        if (inferred.video) ...['video', 'audio'],
      ])
        for (var i = 0; i < (choices[kind]?.length ?? 0); i++)
          'reference_$kind.$i': choices[kind]!,
      if (inferred.video)
        for (var i = 0; i < images.length; i++) 'middle_frame.$i': images,
    };
  }

  bool accepts(ComfyWorkflow w) {
    final available = fields;
    return w.valid &&
        w.hash == inferred.hash &&
        w.video == inferred.video &&
        w.bindings.entries.every(
          (e) => available[e.key]?.containsKey(e.value) == true,
        );
  }

  void set(String path, Object value) {
    final dot = path.indexOf('.');
    final inputs = _inputs(path.substring(0, dot));
    final name = path.substring(dot + 1);
    final old = inputs[name];
    if (old is List || old == null || (old is num) != (value is num)) {
      throw FormatException('Invalid binding $path');
    }
    inputs[name] = value;
  }

  void apply(
    ComfyWorkflow w,
    Map<String, int> seeds, {
    required String prompt,
    String? ratio,
    String? resolution,
    String? size,
    int? seconds,
    bool? audio,
    bool? promptExtend,
  }) {
    if (!accepts(w)) {
      throw const FormatException('Workflow changed');
    }
    final b = w.bindings;
    void write(String key, Object value) {
      if (b[key] case final path?) {
        set(path, value);
      }
    }

    write('prompt', prompt);
    if (audio != null) {
      write('audio', audio);
    }
    if (promptExtend != null) {
      write('promptExtend', promptExtend);
    }
    for (final seed in seeds.entries) {
      set(seed.key, seed.value);
    }
    if (seconds != null) {
      write('duration', seconds);
      if (b.containsKey('frames')) {
        final frames = seconds * w.fps!;
        write(
          'frames',
          w.frameStep == 1
              ? frames.round()
              : max(1, (frames / w.frameStep).round()) * w.frameStep + 1,
        );
      }
    }
    final explicit = ratio != null && !{'adaptive', 'auto'}.contains(ratio);
    if (explicit) {
      final target = b['ratio'];
      if (target != null) {
        final id = target.split('.').first;
        final name = target.substring(id.length + 1);
        final definition = _info[_type(id)]?['input'];
        final field =
            definition?['required']?[name] ?? definition?['optional']?[name];
        final options = field is List && field.isNotEmpty ? field.first : null;
        final labels = options is List
            ? options.whereType<String>()
            : <String>[_inputs(id)[name] as String];
        final label = labels
            .where((v) => v == ratio || v.startsWith('$ratio '))
            .firstOrNull;
        if (label == null && options is List) {
          throw const FormatException('Unsupported workflow ratio');
        }
        write('ratio', label ?? ratio);
      }
    }
    if (!w.sized) {
      return;
    }
    final pixels = RegExp(r'^(\d+)x(\d+)$').firstMatch(size ?? '');
    if (pixels != null) {
      write('width', int.parse(pixels[1]!));
      write('height', int.parse(pixels[2]!));
      return;
    }
    final tier = RegExp(r'^(\d+)([Kkp])$').firstMatch(resolution ?? '');
    if (!explicit && tier == null) {
      return;
    }
    num read(String key) {
      final p = b[key]!.split('.');
      return _inputs(p.first)[p.skip(1).join('.')] as num;
    }

    final parts = explicit
        ? ratio.split(':').map(double.parse).toList()
        : [read('width'), read('height')];
    final factor = tier == null
        ? sqrt(read('width') * read('height') / (parts.first * parts.last))
        : double.parse(tier[1]!) *
              (tier[2] == 'p'
                  ? 1 / min(parts.first, parts.last)
                  : 1024 / max(parts.first, parts.last));
    int aligned(num x) => max(1, (x * factor / 16).round()) * 16;
    write('width', aligned(parts.first));
    write('height', aligned(parts.last));
  }
}
