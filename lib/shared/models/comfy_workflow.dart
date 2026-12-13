// 职责: 保存远端工作流的参数绑定、能力和任务级种子，不保存工作流内容。
// 关联文件:
//   lib/shared/models/ai_provider_config.dart
//   lib/shared/models/provider_model.dart
//   lib/shared/services/ai/comfy_graph.dart
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'image/config.dart';
import 'video/config.dart';
import 'video/request.dart';

/// 输入地址为 nodeId.field，媒体键为 role.index。空覆盖值表示保留原值。
class ComfyWorkflow {
  const ComfyWorkflow({
    required this.hash,
    required this.video,
    required this.automatic,
    this.overrides = const {},
    this.seeds = const {},
    this.switches = const {},
    this.seedMode = 'random',
    this.fixedSeed,
    this.fps,
    this.frameStep = 1,
  });
  final String hash, seedMode;
  final bool video;
  final int? fixedSeed;
  final double? fps;
  final int frameStep;
  final Map<String, String> automatic, overrides;
  final Map<String, bool> switches;
  // 可随机化的数字控件及服务器声明的闭区间。固定控件不参与自动随机。
  final Map<String, List<int>> seeds;

  Map<String, String> get bindings =>
      {...automatic, ...overrides}..removeWhere((_, v) => v.isEmpty);
  ComfyWorkflow configure(
    Map<String, String> changes, {
    String? mode,
    int? seed,
    double? frameRate,
  }) => ComfyWorkflow(
    hash: hash,
    video: video,
    automatic: automatic,
    overrides: Map.unmodifiable(changes),
    seeds: seeds,
    switches: switches,
    seedMode: mode ?? seedMode,
    fixedSeed: seed ?? fixedSeed,
    fps: frameRate ?? fps,
    frameStep: frameStep,
  );
  Map<String, dynamic> toJson() => {
    'hash': hash,
    'video': video,
    'auto': automatic,
    'overrides': overrides,
    'seeds': seeds,
    'switches': switches,
    'mode': seedMode,
    'fixed': ?fixedSeed,
    'fps': ?fps,
    'step': frameStep,
  };
  factory ComfyWorkflow.fromJson(Map<String, dynamic> json) => ComfyWorkflow(
    hash: json['hash'] as String,
    video: json['video'] as bool,
    automatic: Map<String, String>.from(json['auto'] as Map),
    overrides: Map<String, String>.from(json['overrides'] as Map),
    seeds: (json['seeds'] as Map<String, dynamic>).map(
      (k, v) => MapEntry(k, List<int>.from(v as List)),
    ),
    switches: Map<String, bool>.from(json['switches'] as Map? ?? {}),
    seedMode: json['mode'] as String,
    fixedSeed: json['fixed'] as int?,
    fps: (json['fps'] as num?)?.toDouble(),
    frameStep: json['step'] as int,
  );

  bool get valid {
    final b = bindings;
    if (!b.containsKey('output') ||
        b.containsKey('width') != b.containsKey('height') ||
        (b.containsKey('frames') && (fps ?? 0) <= 0) ||
        (b.containsKey('duration') && b.containsKey('frames'))) {
      return false;
    }
    final inputs = Map.of(b)..remove('output');
    if (inputs.values.toSet().length != inputs.length) {
      return false;
    }
    for (final role in VideoInputRole.values) {
      final count = slots(role);
      for (var i = 0; i < count; i++) {
        if (!b.containsKey('${role.name}.$i')) {
          return false;
        }
      }
    }
    return seedMode != 'fixed' ||
        (fixedSeed != null &&
            seeds.values.every(
              (r) => fixedSeed! >= r.first && fixedSeed! <= r.last,
            ));
  }

  int slots(VideoInputRole role) =>
      bindings.keys.where((k) => k.startsWith('${role.name}.')).length;
  bool get sized => bindings.containsKey('width');
  ImageModelCapabilities get imageCapabilities => ImageModelCapabilities(
    ratios: sized || bindings.containsKey('ratio')
        ? const {
            'auto',
            '1:1',
            '16:9',
            '9:16',
            '4:3',
            '3:4',
            '3:2',
            '2:3',
            '21:9',
          }
        : const {'auto'},
    resolutions: sized ? const {'auto', '1K', '2K', '4K'} : const {'auto'},
    maxReferences: slots(VideoInputRole.reference_image),
  );

  VideoModelCapabilities get videoCapabilities {
    final frames = {
      for (final role in VideoInputRole.values)
        if (role.kind == VideoMediaKind.image &&
            role != VideoInputRole.reference_image &&
            slots(role) > 0)
          role,
    };
    final counts = {
      for (final kind in VideoMediaKind.values)
        kind: VideoInputRole.values
            .where((role) => role.kind == kind)
            .fold<int>(0, (n, r) => n + slots(r)),
    };
    final count = counts.values.fold<int>(0, (a, b) => a + b);
    return VideoModelCapabilities(
      ratios: sized || bindings.containsKey('ratio')
          ? videoRatios
          : const {'adaptive'},
      supportsAdaptiveTextRatio: true,
      resolutions: sized ? const {'480p', '720p', '1080p'} : const {'auto'},
      durations:
          bindings.containsKey('duration') || bindings.containsKey('frames')
          ? {for (int i = 1; i <= 30; i++) i}
          : const {5},
      frameRoles: frames,
      maxMiddleFrames: slots(VideoInputRole.middle_frame),
      supportsLastFrameOnly: frames.contains(VideoInputRole.last_frame),
      modes: [
        VideoMode.text,
        if (frames.contains(VideoInputRole.first_frame)) VideoMode.first_frame,
        if (frames.contains(VideoInputRole.last_frame) ||
            frames.contains(VideoInputRole.middle_frame))
          VideoMode.first_last_frame,
        if (slots(VideoInputRole.reference_image) +
                slots(VideoInputRole.reference_audio) +
                slots(VideoInputRole.reference_video) >
            0)
          VideoMode.reference,
      ],
      references: {
        for (final e in counts.entries)
          if (e.value > 0) e.key: VideoReferenceLimits(maxCount: e.value),
      },
      maxReferences: count,
    );
  }

  VideoRequestDefaults get videoDefaults => VideoRequestDefaults(
    audio: ConfigValue(switches[bindings['audio']]),
    promptExtend: ConfigValue(switches[bindings['promptExtend']]),
  );
  Map<String, dynamic> get defaults => {
    if (video) ...videoDefaults.toJson(),
    'comfyui': toJson(),
  };

  // 由已分配的随机任务 ID 和控件地址生成独立种子，同一任务重复创建可通过快照一致性检查。
  Map<String, int> seedValues(String taskId) {
    if (seedMode == 'original') {
      return {};
    }
    return {
      for (final e in seeds.entries)
        e.key: seedMode == 'fixed'
            ? fixedSeed!
            : e.value.first +
                  int.parse(
                        sha256
                            .convert(utf8.encode('$taskId:${e.key}'))
                            .toString()
                            .substring(0, 12),
                        radix: 16,
                      ) %
                      (min(e.value.last - e.value.first, 0xffffffffffff) + 1),
    };
  }
}

Map<String, dynamic>? freezeComfyDefaults(
  Map<String, dynamic>? defaults,
  String taskId,
) {
  if (defaults?['comfyui'] case final Map<String, dynamic> json) {
    return {
      ...defaults!,
      'comfySeeds': ComfyWorkflow.fromJson(json).seedValues(taskId),
    };
  }
  return defaults;
}
