// 职责: 把剪辑画面作为脚本输入，复用 Compose 转场、绘制计划与音频混合。
// 关联文件:
//   lib/shared/services/editing/render_service.dart
//   lib/shared/services/editing/compose_sources.dart
//   lib/shared/services/compose/js_runtime.dart
//   lib/shared/services/compose/motion.dart
//   lib/shared/services/compose/audio_mixer.dart

import 'package:collection/collection.dart';
import 'dart:io';
import 'dart:math' as math;

import '../../models/editing/document.dart';
import '../compose/audio_mixer.dart';
import '../compose/beat.dart';
import '../compose/draw_list.dart';
import '../compose/frame_decoder.dart';
import '../compose/js_runtime.dart';
import '../production/ffmpeg_runner.dart';
import 'compose_sources.dart';
import 'service.dart';

typedef EditingDrawOps = List<Map<String, dynamic>>;
typedef _Instance = ({
  ComposeJsSession session,
  int offset,
  Map<String, File> files,
  String key,
});

class EditingComposeBridge {
  EditingComposeBridge._(
    this._fps,
    this._runner,
    this._temp,
    this._token,
    this._sources,
  );
  final int _fps;
  final FfmpegRunner _runner;
  final Directory _temp;
  final MediaCancellation _token;
  final Map<String, File> _sources;
  final _instances = <(String, int?), _Instance>{};
  final _definitions = <(String, int?), (EditingScript, Map<String, File>)>{};
  final _programOffsets = <String, int>{};
  final _audio = <String, Future<File?>>{};
  final programs = <ComposeProgram>[];
  final _probes = <String, ComposeFrameDecoder>{};
  ComposeJsSession? _builtin;

  static Future<EditingComposeBridge> open(
    EditingDocument doc,
    EditingService projects,
    FfmpegRunner runner,
    Directory temp,
    MediaCancellation token,
    Map<String, File> sources, {
    EditingScripts? scripts,
  }) async {
    final bridge = EditingComposeBridge._(
      doc.fps,
      runner,
      temp,
      token,
      sources,
    );
    try {
      late final registry = scripts ?? EditingScripts(projects.composeLibrary);
      final files = <String, File>{};
      for (final (ref, role) in doc.scripts) {
        if (!ref.enabled) {
          continue;
        }
        final script = await registry.read(ref);
        script.validate(ref, role);
        final key = (ref.composeId, ref.revision);
        if (bridge._definitions.containsKey(key)) {
          continue;
        }
        final specFiles = <String, File>{};
        for (final entry in script.config.sources.entries) {
          final id = entry.value.assetId!;
          final file = files[id] ??= File(
            projects.library.resolvePath(await projects.sourcePath(id)),
          );
          specFiles[entry.key] = file;
          sources['${script.key}/${entry.key}'] = file;
        }
        bridge._definitions[key] = (script, specFiles);
      }
      return bridge;
    } catch (_) {
      await bridge.dispose();
      rethrow;
    }
  }

  // 一条长时间线可能含有大量不相交的脚本。只在命中时启动 QuickJS，
  // 淘汰空闲虚拟机后保留程序下标，已生成的帧计划仍能找到自己的 shader。
  Future<_Instance> _activate(EditingComposeRef ref) async {
    final key = (ref.composeId, ref.revision);
    final hit = _instances.remove(key);
    if (hit != null) {
      _instances[key] = hit;
      return hit;
    }
    final limit = Platform.isAndroid || Platform.isIOS ? 4 : 8;
    if (_instances.length >= limit) {
      final unused = _instances.remove(_instances.keys.first)!;
      await unused.session.close();
      await _probes.remove(unused.key)?.dispose();
    }
    final (script, files) = _definitions[key]!;
    final js = await ComposeJsSession.open(
      script.source,
      assetBindings: script.assetBindings,
    );
    if (!const DeepCollectionEquality().equals(
      js.config.toJson(),
      script.config.toJson(),
    )) {
      await js.close();
      throw ComposeException(
        'invalid_script',
        'Configuration changed while loading ${script.key}.',
      );
    }
    final offset = _programOffsets.putIfAbsent(script.key, () {
      final start = programs.length;
      programs.addAll(js.programs);
      return start;
    });
    final instance = _instances[key] = (
      session: js,
      offset: offset,
      files: files,
      key: script.key,
    );
    final probe = ComposeFrameDecoder(
      runner: _runner,
      sources: files,
      tempDir: _temp,
    );
    _probes[script.key] = probe;
    js.sourceMetadataLoader = (k) => probe.sourceMetadata(k, _token);
    js.beatLoader = (k) => loadComposeBeat(
      files[k]!,
      _runner,
      _token,
      script.config.durationSeconds,
    );
    return instance;
  }

  Future<File?> audio(EditingClip clip) async {
    final ref = (clip.content as EditingVideoContent).compose!;
    if (!ref.enabled) {
      return null;
    }
    return _audio.putIfAbsent(clip.id, () async {
      final instance = await _activate(ref);
      final config = instance.session.config;
      final plan = await instance.session.evaluateAudio(
        params: config.parameters.resolve(ref.params),
      );
      if (plan.isEmpty) {
        return null;
      }
      return ComposeAudioMixer(
        runner: _runner,
        sources: instance.files,
        tempDir: await _temp.createTemp('script-'),
      ).render(plan, durationSec: config.durationSeconds, cancellation: _token);
    });
  }

  Future<EditingDrawOps> draw(
    int localFrame,
    (int, int) size, {
    EditingComposeRef? script,
    EditingTransition? transition,
    EditingDrawOps? input,
    EditingDrawOps? from,
    EditingDrawOps? to,
    double? progress,
    int? sourceUs,
  }) async {
    final join = transition != null;
    final _Instance instance;
    final Map<String, dynamic> params;
    final int frame;
    if (transition != null && transition.type != 'compose') {
      final session = _builtin ??= await ComposeJsSession.open('''
compose({config:{role:'transition',width:${size.$1},height:${size.$2},fps:$_fps,durationFrames:$composeMaxDurationFrames},
renderFrame(ctx){std.transition(ctx,{...ctx.params,progress:ctx.progress,
from:c=>c.drawInput('from'),to:c=>c.drawInput('to')});}});
''');
      instance = (
        session: session,
        offset: 0,
        files: const <String, File>{},
        key: 'builtin',
      );
      params = {
        'type': transition.type,
        'direction': ?transition.direction,
        'easing': transition.easing,
        'params': transition.params,
        'effects': transition.effects,
        'focus': ?transition.focus,
      };
      frame = localFrame.clamp(0, composeMaxDurationFrames - 1);
    } else {
      final ref = transition?.compose ?? script!;
      if (!ref.enabled) {
        if (join) {
          return progress! < .5 ? from! : to!;
        }
        return input ?? [];
      }
      instance = await _activate(ref);
      final config = instance.session.config;
      if (join) {
        progress = EditingKeyframe.ease(
          transition.easing,
          progress!,
        ).clamp(0, 1);
      }
      // 倍速片段直接按源时间映射到脚本帧。入点与倍速的微秒舍入
      // 合计最多 3 微秒，避免 48fps 的 20833µs 被误判为第 0 帧。
      final sample = sourceUs == null
          ? localFrame * config.fps ~/ _fps
          : (sourceUs + 3) * config.fps ~/ 1000000;
      frame = join
          ? (progress! * (config.durationFrames - 1)).round()
          : sample.clamp(0, config.durationFrames - 1);
      final values = ref.paramsAt(localFrame);
      params = config.parameters.resolve({
        ...values,
        for (final key in ref.keyframes.keys)
          key: config.parameters.clampNumber(key, values[key] as num),
      });
    }
    final plan = await instance.session.timelineFrame(
      frame,
      params,
      progress: progress,
    );
    final config = instance.session.config;
    final w = config.width, h = config.height;
    final sx = size.$1 / w, sy = size.$2 / h;
    final fit = math.min(sx, sy);
    final clip = input == null && !join;
    final ops = <_Op>[
      {'op': 'saveLayer'},
      if (clip)
        {
          'op': 'translate',
          'dx': (size.$1 - w * fit) / 2,
          'dy': (size.$2 - h * fit) / 2,
        },
      {'op': 'scale', 'sx': clip ? fit : sx, 'sy': clip ? fit : sy},
      {
        'op': 'clipRect',
        'rect': [0, 0, w, h],
      },
    ];
    var depth = 0;
    for (final op in plan.ops) {
      final kind = op['op'];
      if (kind == 'save' || kind == 'saveLayer') {
        depth++;
      }
      if (kind == 'restore' && --depth < 0) {
        throw const ComposeException(
          'invalid_script',
          'Unbalanced restore in timeline script.',
        );
      }
      if (kind == 'save' && op.containsKey('editingInput')) {
        final children = switch (op['editingInput']) {
          'input' => input,
          'from' => from,
          'to' => to,
          _ => null,
        };
        if (children == null) {
          throw const ComposeException(
            'invalid_script',
            'Missing input for timeline script.',
          );
        }
        if (ops.length + children.length > 32768) {
          throw const ComposeException(
            'resource_limit',
            'Expanded timeline input is too large.',
          );
        }
        ops.addAll([
          {'op': 'save'},
          {'op': 'scale', 'sx': 1 / sx, 'sy': 1 / sy},
          ...children,
        ]);
        continue;
      }
      final mapped = _remap(op, instance);
      ops.add(mapped);
    }
    if (depth != 0) {
      throw const ComposeException(
        'invalid_script',
        'Unbalanced save in timeline script.',
      );
    }
    ops.add({'op': 'restore'});
    return ops;
  }

  _Op _remap(_Op op, _Instance instance) {
    final mapped = {...op}
      ..remove('textureKey')
      ..remove('groupLength');
    if (op.containsKey('source')) {
      final key = '${instance.key}/${op['source']}';
      if (!_sources.containsKey(key)) {
        throw ComposeException(
          'source_missing',
          'Undeclared script source: $key',
        );
      }
      mapped['source'] = key;
    }
    if (op['program'] case final int id) {
      mapped['program'] = id + instance.offset;
    }
    if (op['effects'] case final List effects) {
      mapped['effects'] = [
        for (final fx in effects)
          if (fx is Map && fx['type'] == 'custom')
            {...fx, 'program': (fx['program'] as int) + instance.offset}
          else
            fx,
      ];
    }
    return mapped;
  }

  Future<void> dispose() async {
    await Future.wait([
      for (final decoder in _probes.values) decoder.dispose(),
      for (final instance in _instances.values) instance.session.close(),
      if (_builtin != null) _builtin!.close(),
    ]);
  }
}

typedef _Op = Map<String, dynamic>;
