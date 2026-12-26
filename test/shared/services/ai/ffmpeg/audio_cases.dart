// 职责: 验证音频片段提取、声谱与电平时间对齐、附件大小和取消边界。
// 关联文件:
//   lib/shared/services/ai/ffmpeg/command.dart
//   lib/shared/services/ai/media/audio.dart
//   lib/shared/services/production/audio_chart.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/services/ai/ffmpeg/command.dart';
import 'package:reveric/shared/services/ai/files/session_files.dart';
import 'package:reveric/shared/services/ai/media/audio.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';

class _PcmRunner extends FfmpegRunner {
  bool cancel = false;
  late File output;
  late List<String> args;
  Uint8List pcm = Uint8List(96000);

  @override
  Future<String> execute(
    List<String> args, {
    required bool probe,
    required MediaCancellation cancellation,
  }) async {
    this.args = args;
    output = File(args.last);
    await output.writeAsBytes(pcm);
    if (cancel) {
      await cancellation.cancel();
    }
    return '';
  }
}

void main() {
  late SessionFiles files;
  late FfmpegCommand command;
  late File source;
  late _PcmRunner runner;
  setUp(() async {
    final root = await Directory.systemTemp.createTemp('reveric-audio-test-');
    addTearDown(() => root.delete(recursive: true));
    files = SessionFiles(root: root.path, novelId: 'work');
    source = await File(
      '${root.path}/file_workspaces/work/test.mp4',
    ).create(recursive: true);
    runner = _PcmRunner();
    command = FfmpegCommand(files, runner);
  });
  Future<Map<String, dynamic>> run(bool listen, {int ms = 1000}) =>
      command.audioContent(
        'chat',
        'test.mp4',
        {'start_ms': 1000, 'end_ms': 1000 + ms},
        MediaCancellation(),
        listen: listen,
      );

  test(
    'listen returns a replayable stereo WAV scoped to the requested interval',
    () async {
      runner.pcm[34] = 29;
      final result = await run(true);
      expect(
        runner.args,
        containsAll([
          '-ss',
          '1000ms',
          '-map',
          '0:a:0',
          '-protocol_whitelist',
          'file',
        ]),
      );
      expect(jsonEncode(result), isNot(contains(source.parent.path)));
      final part = result['attachments'].single;
      expect(part['duration_ms'], 1000);
      expect(part['mime_type'], 'audio/wav');
      final audio = await files.resolve(part['file_path']);
      final bytes = await audio.readAsBytes();
      expect(ascii.decode(bytes.sublist(0, 4)), 'RIFF');
      expect(ByteData.sublistView(bytes).getUint32(24, Endian.little), 24000);
      expect(bytes.sublist(44), runner.pcm);
      final attachment = await prepareAudioAttachment(source, runner: runner);
      expect(attachment.bytes, bytes);
      expect(attachment.durationMs, 1000);
      expect(await runner.output.exists(), isFalse);
    },
  );

  test(
    'view separates frequency bands in time even with opposite channel phases',
    () async {
      final samples = Int16List.sublistView(runner.pcm);
      for (var i = 0; i < 24000; i++) {
        final hz = i < 12000 ? 375 : 3000;
        final v = (28000 * math.sin(2 * math.pi * i * hz / 24000)).round();
        samples[2 * i] = v;
        samples[2 * i + 1] = -v;
      }
      final result = await run(false);
      final part = result['attachments'].single;
      expect(part['mime_type'], 'image/jpeg');
      final file = await files.resolve(part['file_path']);
      final chart = img.decodeJpg(await file.readAsBytes())!;
      // Around each logarithmic center, the bright band belongs only to
      // the corresponding half of the recording.
      num strength(int x, int hz) {
        final y = 266 + (256 * math.log(12000 / hz) / math.log(500)).round();
        return [
          for (int i = y - 2; i <= y + 2; i++) chart.getPixel(x, i).r,
        ].reduce(math.max);
      }

      expect(strength(450, 375), greaterThan(strength(1150, 375) + 100));
      expect(strength(1150, 3000), greaterThan(strength(450, 3000) + 100));
    },
  );

  test(
    'rejects partial intervals, oversized audio and cancellation without snapshots',
    () async {
      await expectLater(run(true, ms: 60001), throwsFormatException);
      await expectLater(run(false, ms: 600001), throwsFormatException);
      await expectLater(run(true, ms: 1001), throwsFormatException);
      runner.pcm = Uint8List(96000 * 60 + 4);
      await expectLater(
        prepareAudioAttachment(source, runner: runner),
        throwsA(isA<AudioTooLongException>()),
      );
      expect(await runner.output.exists(), isFalse);
      runner.cancel = true;
      await expectLater(run(true), throwsA(isA<MediaException>()));
      expect(await runner.output.exists(), isFalse);
      expect(
        await Directory('${files.root}/${files.sessionsPath}').exists(),
        isFalse,
      );
      expect(await source.exists(), isTrue);
    },
  );
}
