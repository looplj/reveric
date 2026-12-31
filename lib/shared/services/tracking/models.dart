// 职责: 按固定版本和摘要安装 SAM 2.1 Tiny 推理图与记忆位置常量。
// 关联文件:
//   lib/shared/services/tracking/orchestrator.dart
//   lib/shared/services/depth/model_service.dart
//   third/depth-native/tracking.cpp
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../depth/model.dart';
import '../depth/model_service.dart';
import '../production/ffmpeg_runner.dart';

const samRevision = '66673b5db39371b7dd7847f4d3bc0d4f4179b79e';
const _base =
    'https://huggingface.co/diffusionstudio/sam2.1-tiny-video-onnx-fp16/resolve/$samRevision/';
const _models = {
  'constants.json': (
    9781,
    '67583810f4b80b762285377a5cc1066bbe19cdf8ef7fc87ff6aa78fc79830ef2',
  ),
  'mask_decoder.onnx': (
    8898805,
    '6bc158b0d028777ca2e25203ece0f27429c436de39a5c7fe301b3858d6059789',
  ),
  'memory_attention.onnx': (
    13029470,
    '67c4e4da01bc7f501b88294bb19a8200362915ece04e9d7e367a437658f342c9',
  ),
  'memory_encoder.onnx': (
    2807753,
    '8b2bb6810444cee684ef938b7464c5645653f236014f5497c3db3654818cc7ce',
  ),
  'pointer_tpos.onnx': (
    34228,
    '3ab5bfce40ed01208301b2d8f596b9c9f7f493dcd7e09ef01ec22e5be3694bd7',
  ),
  'vision_encoder.onnx': (
    58385353,
    '24e9ccf5994be5c8dd93ebe771a4cc4f8bb122d0524555ac3ba4e7141710b133',
  ),
};

// 与深度模型共享下载校验、空间检查、取消和原子安装，保留各张图的文件名。
class _GraphDownload extends DepthModelService {
  _GraphDownload(super.directory, super.manifest);
  @override
  File get file => File(p.join(directory.path, manifest.version));
}

Future<List<double>> installTrackingModels(
  Directory directory,
  MediaCancellation token,
  void Function(double) progress,
) async {
  final total = _models.values.fold<int>(0, (sum, entry) => sum + entry.$1);
  var done = 0;
  for (final MapEntry(key: name, value: (bytes, hash)) in _models.entries) {
    final manifest = DepthModelManifest(
      version: name,
      source: '$_base${name.endsWith('.onnx') ? 'onnx/' : ''}$name',
      bytes: bytes,
      sha256: hash,
    );
    await _GraphDownload(directory, manifest).prepare(token, (stage, fraction) {
      if (stage == DepthStage.downloading && fraction != null) {
        progress((done + bytes * fraction) / total);
      }
    });
    done += bytes;
    progress(done / total);
  }
  final constants =
      jsonDecode(
            await File(p.join(directory.path, 'constants.json')).readAsString(),
          )
          as Map;
  return (constants['memory_temporal_positional_encoding'] as List)
      .cast<List>()
      .expand((row) => row.cast<num>())
      .map((v) => v.toDouble())
      .toList();
}
