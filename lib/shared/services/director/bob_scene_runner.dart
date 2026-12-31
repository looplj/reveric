// 职责: 在独享临时目录中执行自包含 Bob 场景，校验单帧或连续动画 PNG 并返回诊断。
// 关联文件:
//   lib/shared/services/director/bob_runner.dart
//   lib/shared/services/production/director_output_orchestrator.dart
//   test/shared/director/bob_scene_runner_cases.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/error-handling.md
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../logger/app_logger.dart';
import 'bob_runner.dart';

final _log = AppLogger.forModule('BobSceneRunner');

typedef BobSceneSettings = ({
  int width,
  int height,
  int fps,
  int frames,
  int samples,
  bool fast,
  bool transparent,
});

class BobSceneRunner {
  const BobSceneRunner({
    this.runner = const BobRunner(timeout: Duration(minutes: 15)),
  });

  final BobRunner runner;

  static void validate({
    required String source,
    required BobSceneSettings settings,
  }) {
    final (:width, :height, :fps, :frames, :samples, :transparent, fast: _) =
        settings;
    if (width < 64 || width > 4096 || height < 64 || height > 4096) {
      throw const BobException(
        'invalid_argument',
        'Bob width and height must each be between 64 and 4096.',
      );
    }
    if (fps < 1 ||
        fps > 60 ||
        frames < 1 ||
        frames > 900 ||
        samples < 1 ||
        samples > 64) {
      throw const BobException(
        'invalid_argument',
        'Expected fps 1–60, frames 1–900 and samples 1–64.',
      );
    }
    if (frames > 1 && (transparent || width.isOdd || height.isOdd)) {
      throw const BobException(
        'invalid_argument',
        'Bob video requires even dimensions and transparent=false.',
      );
    }
    if (width * height * frames > 640000000) {
      throw const BobException(
        'invalid_argument',
        'Bob width × height × frames exceeds 640 million pixels.',
      );
    }
    // 尺寸、采样、帧数和帧率由 CLI 强制覆盖。其余宿主选项禁止脚本改写。
    BobRunner.validateSource(
      source,
      forbiddenNames: {
        'threads', 'fast', 'transparent',
        // 光追会把雾色写入整个透明背景；额外追加 world() 又会改变默认布光。
        if (transparent) 'fog',
      },
    );
  }

  /// 调用方持有新建的空目录，完成编码或任意阶段失败后由调用方统一清理。
  Future<Map<String, dynamic>> render(
    Directory directory, {
    required String source,
    required BobSceneSettings settings,
    required Future<void> cancelled,
  }) async {
    validate(source: source, settings: settings);
    var stopped = false;
    cancelled.then((_) => stopped = true);
    void checkpoint() {
      if (stopped) {
        throw const BobException('cancelled', 'Bob scene render cancelled.');
      }
    }

    try {
      if (await FileSystemEntity.type(directory.path, followLinks: false) !=
              FileSystemEntityType.directory ||
          !await directory.list(followLinks: false).isEmpty) {
        throw const BobException('bob_failed', 'Expected a new Bob workspace.');
      }
      checkpoint();
      final script = File(p.join(directory.path, 'scene.pipe'));
      await script.create(exclusive: true);
      // CLI 的 --frames 只管输出帧数。drop() 的静帧落点仍取决于脚本的
      // render(frames=...)，所以在末尾同步采样参数，保留场景已有的布光与材质。
      await script.writeAsString(
        '$source\nrender(frames=${settings.frames},fps=${settings.fps},'
        'transparent=${settings.transparent})\n',
      );
      checkpoint();
      final result = await runner.run(
        [
          'eval',
          '--json',
          '--scene',
          '--size',
          '${settings.width}x${settings.height}',
          '--spp',
          '${settings.samples}',
          '--fps',
          '${settings.fps}',
          '--frames',
          '${settings.frames}',
          if (settings.fast) '--fast',
          '--render',
          'frame.png',
          'scene.pipe',
        ],
        directory: directory,
        cancelled: cancelled,
      );
      checkpoint();
      final report = BobRunner.parseReport(result);
      final written = report['written'];
      if (written is! List || written.length != settings.frames) {
        throw const BobException('bob_failed', 'Incorrect Bob frame count.');
      }
      for (var i = 0; i < settings.frames; i++) {
        final name = settings.frames == 1
            ? 'frame.png'
            : 'frame_${i.toString().padLeft(4, '0')}.png';
        if (written[i] != name) {
          throw BobException('bob_failed', 'Expected Bob output $name.');
        }
        await _verifyPng(directory, name, settings);
        checkpoint();
      }
      return {
        'engine': 'bob',
        'engine_version': BobRunner.version,
        for (final key in ['elapsed_ms', 'warnings', 'log', 'render'])
          if (report.containsKey(key)) key: report[key],
        if (result.err.isNotEmpty) 'stderr': result.err,
      };
    } on FileSystemException catch (error, stack) {
      _log.error(
        'scene platform=${Platform.operatingSystem} workspace failed '
        'frames=${settings.frames} code=${error.osError?.errorCode}',
        error: error.runtimeType,
        stackTrace: stack,
      );
      throw BobException(
        'bob_failed',
        'Bob workspace: ${error.message} (${error.osError?.errorCode}).',
      );
    }
  }

  // 每帧只检查 IHDR、IEND 和文件边界；完整像素由后续媒体探测或编码读取。
  static Future<void> _verifyPng(
    Directory directory,
    String name,
    BobSceneSettings settings,
  ) async {
    final file = File(p.join(directory.path, name));
    final invalid = BobException('bob_failed', 'Invalid Bob PNG: $name.');
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw invalid;
    }
    final handle = await file.open();
    try {
      final size = await handle.length();
      if (size < 57 || size > 80 * 1024 * 1024) {
        throw invalid;
      }
      final header = ByteData.sublistView(await handle.read(33));
      if (header.lengthInBytes != 33 ||
          header.getUint32(0) != 0x89504e47 ||
          header.getUint32(4) != 0x0d0a1a0a ||
          header.getUint32(8) != 13 ||
          header.getUint32(12) != 0x49484452 ||
          header.getUint32(16) != settings.width ||
          header.getUint32(20) != settings.height ||
          header.getUint8(24) != 8 ||
          header.getUint8(25) != (settings.transparent ? 6 : 2)) {
        throw invalid;
      }
      await handle.setPosition(size - 12);
      final end = ByteData.sublistView(await handle.read(12));
      if (end.lengthInBytes != 12 ||
          end.getUint32(0) != 0 ||
          end.getUint32(4) != 0x49454e44 ||
          end.getUint32(8) != 0xae426082) {
        throw invalid;
      }
    } finally {
      await handle.close();
    }
  }
}
