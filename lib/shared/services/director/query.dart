// 职责: 按需读取导演台场景文案，对冻结导演快照执行有界采样。
// 关联文件:
//   lib/shared/models/director/document.dart
//   lib/shared/models/director/sampling.dart
//   lib/shared/services/ai/stagings_run_command_handler.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;

import '../../models/director/document.dart';
import '../../models/director/sampling.dart';
import '../production/contact_sheet.dart' show contactSheetPositions;

// Agent 查询固定返回中文名称和提示，不随当前界面语言切换。
Future<({Json zh, Json en})> loadLocationLabels() async {
  Future<Json> read(String locale) => rootBundle.loadStructuredData<Json>(
    'assets/translations/$locale/director.json',
    (source) async => jsonDecode(source) as Json,
  );
  return (zh: await read('zh-CN'), en: await read('en'));
}

Json _diagnostic(DocumentError error, int frame) {
  final path = error.path;
  final match = RegExp(
    r'frame\[[^\]]+\]\.(?:cameras\.)?([0-9a-fA-F-]{36})\.(.+)',
  ).firstMatch(path);
  return {
    'frame': frame,
    'path': path,
    'reason': error.reason,
    if (match != null) 'target_id': match.group(1),
    if (match != null) 'property': match.group(2),
  };
}

// 数值采样与帧图共用帧数上限，导演台允许读取可编辑终点。
List<int> directorFrameNumbers(DirectorDocument document, Object? frames) =>
    contactSheetPositions(frames, 'frames', end: document.durationFrames + 1);

Json sampleDirector(DirectorDocument document, Object? frames) {
  final positions = directorFrameNumbers(document, frames);
  return {
    'samples': [for (final frame in positions) _sample(document, frame)],
  };
}

Json _sample(DirectorDocument document, int frame) {
  try {
    final sample = sampleDocument(document, frame);
    return {
      'frame': frame,
      'objects': sample.objects,
      'cameras': sample.cameras.values.toList(),
      'effective_camera_id': sample.cameraId,
      'effective_camera': sample.cameras[sample.cameraId],
      'lighting': sample.lighting,
      'diagnostics': <Json>[],
    };
  } on DocumentError catch (error) {
    return {
      'frame': frame,
      'diagnostics': [_diagnostic(error, frame)],
    };
  }
}
