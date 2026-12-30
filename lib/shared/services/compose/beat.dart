// 职责: 从已授权音轨按 10ms 提取起音、能量与三频段包络。
// 关联文件:
//   lib/shared/services/compose/render_orchestrator.dart
//   lib/shared/services/production/audio_inspection.dart
//   lib/shared/services/compose/prelude.dart

import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import '../production/audio_inspection.dart';
import '../production/ffmpeg_runner.dart';
import 'draw_list.dart';

Future<Map<String, dynamic>> loadComposeBeat(
  File file,
  FfmpegRunner runner,
  MediaCancellation token,
  double duration,
) async {
  final dir = await Directory.systemTemp.createTemp('reveric_beat_');
  try {
    final pcm = File('${dir.path}/mono.f32');
    await runner.execute(
      [
        '-y',
        '-i',
        file.path,
        '-map',
        '0:a:0',
        '-t',
        duration.toStringAsFixed(6),
        '-ac',
        '1',
        '-ar',
        '12000',
        '-f',
        'f32le',
        pcm.path,
      ],
      probe: false,
      cancellation: token,
    );
    final bytes = await pcm.readAsBytes();
    return await Isolate.run(() => composeBeatEnvelope(bytes));
  } finally {
    await dir.delete(recursive: true);
  }
}

Map<String, dynamic> composeBeatEnvelope(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length % 4 != 0) {
    throw const ComposeException(
      'invalid_media',
      'Expected complete audio samples.',
    );
  }
  final pcm = ByteData.sublistView(bytes);
  const hop = 120;
  final samples = bytes.length ~/ 4;
  final energy = Float64List((samples + hop - 1) ~/ hop);
  final bands = <List<int>>[];
  var low = 0.0, midLow = 0.0, previous = 0.0;
  final a = 1 - math.exp(-2 * math.pi * 200 / 12000);
  final b = 1 - math.exp(-2 * math.pi * 2000 / 12000);
  for (var i = 0; i < energy.length; i++) {
    final start = i * hop;
    final n = math.min(hop, samples - start);
    double sum = 0, bass = 0, mid = 0, high = 0;
    for (var j = start; j < start + n; j++) {
      final x = pcm.getFloat32(j * 4, Endian.little);
      if (!x.isFinite) {
        throw const ComposeException(
          'invalid_media',
          'Non-finite audio sample.',
        );
      }
      low += a * (x - low);
      midLow += b * (x - midLow);
      sum += x * x;
      bass += low * low;
      mid += (midLow - low) * (midLow - low);
      high += (x - midLow) * (x - midLow);
    }
    energy[i] = math.sqrt(sum / n);
    int pack(double v) => (v.clamp(0, 1) * 1000).round();
    bands.add([
      pack(energy[i]),
      pack(math.sqrt(bass / n)),
      pack(math.sqrt(mid / n)),
      pack(math.sqrt(high / n)),
      pack(energy[i] - previous),
    ]);
    previous = energy[i];
  }
  return {'bands': bands, 'peaks': InspectionAudio.onsetPeaks(energy)};
}
