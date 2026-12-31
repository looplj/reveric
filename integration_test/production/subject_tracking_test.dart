// 职责: 在桌面应用内以打包的 FFmpegKit、推理程序和 SAM 模型验证六种视频处理。
// 关联文件:
//   lib/shared/services/tracking/orchestrator.dart
//   lib/shared/services/tracking/effect.dart
//   lib/shared/services/tracking/models.dart
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path/path.dart' as p;
import 'package:reveric/shared/models/editing/subject.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/tracking/effect.dart';
import 'package:reveric/shared/services/tracking/models.dart';
import 'package:reveric/shared/services/tracking/orchestrator.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'packaged tracking produces a reusable mask with aligned audio',
    (tester) async {
      await tester.runAsync(() async {
        final root = await Directory.systemTemp.createTemp('reveric_sam_');
        final runner = FfmpegRunner();
        final token = MediaCancellation();
        const models = String.fromEnvironment('SAM_TEST_DIR');
        try {
          if (models.isNotEmpty) {
            final folder = await Directory(
              p.join(root.path, samRevision),
            ).create();
            for (final name in [
              'constants.json',
              'vision_encoder.onnx',
              'mask_decoder.onnx',
              'memory_attention.onnx',
              'memory_encoder.onnx',
              'pointer_tpos.onnx',
            ]) {
              await File(p.join(models, name)).copy(p.join(folder.path, name));
            }
          }
          final input = p.join(root.path, 'movie.mp4');
          await runner.execute(
            [
              '-v',
              'error',
              '-f',
              'lavfi',
              '-i',
              'color=blue:s=320x180:r=25:d=0.16,drawbox=x=100:y=36:w=120:h=108:c=red:t=fill',
              '-f',
              'lavfi',
              '-i',
              'sine=frequency=500:duration=0.16',
              '-c:v',
              'libx264',
              '-c:a',
              'aac',
              input,
            ],
            probe: false,
            cancellation: token,
          );
          final track = await TrackingOrchestrator.forTest(null, root).run(
            input: input,
            ffmpeg: runner,
            token: token,
            keys: [
              {
                'frame': 1,
                'box': [.31, .2, .69, .8],
              },
            ],
          );
          expect(track.timestampsUs, [0, 40000, 80000, 120000]);
          expect(track.boxes[1], isNotNull);
          for (final effect in EditingSubject.effects) {
            final result = await renderSubject(
              input,
              track,
              effect,
              token,
              runner,
            );
            try {
              expect(result.info.frameCount, 4, reason: effect);
              expect(result.info.hasAudio, isTrue, reason: effect);
            } finally {
              await result.dispose();
            }
          }
        } finally {
          await root.delete(recursive: true);
        }
      });
    },
    skip: !TrackingOrchestrator.supported,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
