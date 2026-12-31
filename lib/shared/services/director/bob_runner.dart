// 职责: 在独立临时目录中调用内置 Bob，校验建模脚本并收集 GLB、预览、静帧和诊断。
// 关联文件:
//   scripts/director/embed_bob.py
//   lib/shared/services/director/prop_glb.dart
//   test/shared/director/bob_runner_cases.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/error-handling.md
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../logger/app_logger.dart';
import 'prop_glb.dart';

final _log = AppLogger.forModule('BobRunner');

class BobException implements Exception {
  const BobException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => '$code: $message';
}

class BobBuild {
  const BobBuild({
    required this.glb,
    required this.preview,
    required this.diagnostics,
  });
  final Uint8List glb;
  final Uint8List? preview;
  final Map<String, dynamic> diagnostics;
}

class BobRunner {
  const BobRunner({
    this.executable,
    this.timeout = const Duration(seconds: 45),
  });

  static const maxSourceBytes = 256 * 1024;
  static const version = '1.4';
  static int _activeBuilds = 0;
  final String? executable;
  final Duration timeout;

  bool get supported =>
      Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  String get _binary {
    final base = p.dirname(Platform.resolvedExecutable);
    return executable ??
        p.normalize(
          p.join(
            Platform.isMacOS ? p.join(base, '..', 'Resources') : base,
            'bob',
            Platform.isWindows ? 'bob.exe' : 'bob',
          ),
        );
  }

  Future<String> spec(String topic) async {
    if (!RegExp(r'^[a-zA-Z_][a-zA-Z_0-9]{0,63}$').hasMatch(topic)) {
      throw const BobException(
        'invalid_argument',
        'Expected a Bob topic or a single function name without parentheses.',
      );
    }
    final result = await run(['spec', if (topic != 'core') topic]);
    if (result.exit != 0 && result.err.contains('no spec topic')) {
      throw BobException('invalid_argument', result.err);
    }
    if (result.exit != 0 || result.out.isEmpty) {
      throw BobException(
        'bob_failed',
        'Bob spec failed (${result.exit}): ${result.err}',
      );
    }
    // Bob 在没有整词命中时也会返回子串匹配，避免把相近函数当作正确语法。
    if (topic != 'core' && !RegExp('\\b$topic\\b').hasMatch(result.out)) {
      throw BobException('invalid_argument', 'Unknown Bob spec topic: $topic.');
    }
    return result.out;
  }

  static void validateSource(
    String source, {
    Set<String> forbiddenNames = const {},
  }) {
    if (source.length > maxSourceBytes ||
        utf8.encode(source).length > maxSourceBytes ||
        source.trim().isEmpty) {
      throw const BobException(
        'invalid_argument',
        'Bob source must be nonempty and at most 256 KiB.',
      );
    }
    _checkTokens(source, forbiddenNames);
  }

  static Map<String, dynamic> parseReport(
    ({int exit, String out, String err}) result,
  ) {
    final dynamic report;
    try {
      report = jsonDecode(result.out);
    } on FormatException {
      throw BobException(
        'bob_failed',
        'Invalid Bob response (exit ${result.exit}): ${result.err} '
            '${result.out.substring(0, result.out.length.clamp(0, 512))}',
      );
    }
    if (report is! Map<String, dynamic>) {
      throw const BobException('bob_failed', 'Invalid Bob diagnostic object.');
    }
    if (report['ok'] != true || result.exit != 0) {
      throw BobException(
        'bob_failed',
        'Bob exit ${result.exit}: ${report['error'] ?? result.out} ${result.err}',
      );
    }
    return report;
  }

  Future<BobBuild> build(
    String source, {
    bool preview = true,
    Future<void>? cancelled,
  }) async {
    validateSource(source);
    if (_activeBuilds >= 2) {
      throw const BobException(
        'busy',
        'Wait for a running Bob build to finish.',
      );
    }
    _activeBuilds++;
    var cancelledEarly = false;
    cancelled?.whenComplete(() {
      cancelledEarly = true;
    });
    Directory? dir;
    try {
      if (cancelled != null) {
        await Future<void>.microtask(() {});
        if (cancelledEarly) {
          throw const BobException('cancelled', 'Bob operation cancelled.');
        }
      }
      dir = await Directory.systemTemp.createTemp('reveric_bob_');
      if (cancelledEarly) {
        throw const BobException('cancelled', 'Bob operation cancelled.');
      }
      // Bob 在应用 --frames 之前执行 drop()。同时覆盖脚本中的帧数，
      // 让从动画脚本建模时导出的也是落地姿态，原始版本源码仍保持不变。
      final script = source.contains('drop') && source.contains('frames')
          ? '$source\nrender(frames=1)\n'
          : source;
      await File(p.join(dir.path, 'model.pipe')).writeAsString(script);
      final result = await run(
        [
          'eval',
          '--json',
          '--full',
          '--scene',
          '--frames',
          '1',
          '--out',
          'model.glb',
          if (preview) ...['--preview', '--render', 'preview.png'],
          'model.pipe',
        ],
        directory: dir,
        cancelled: cancelled,
      );
      final report = parseReport(result);
      if (report['parts'] is! Map || (report['parts'] as Map).isEmpty) {
        throw const BobException(
          'invalid_argument',
          'No exported parts. Assign a solid to a public name.',
        );
      }
      return BobBuild(
        glb: await _output(dir, 'model.glb', maxLocalGlbBytes),
        preview: preview
            ? await _output(dir, 'preview.png', 2 * 1024 * 1024)
            : null,
        diagnostics: {
          'engine': 'bob',
          'engine_version': version,
          for (final k in ['parts', 'warnings', 'elapsed_ms', 'eval_ms', 'log'])
            if (report.containsKey(k)) k: report[k],
          if (result.err.isNotEmpty) 'stderr': result.err,
        },
      );
    } on FileSystemException catch (e, st) {
      _log.error(
        'build platform=${Platform.operatingSystem} temporary files failed code=${e.osError?.errorCode}',
        error: e.runtimeType,
        stackTrace: st,
      );
      throw BobException(
        'bob_failed',
        'Bob workspace: ${e.message} (${e.osError?.errorCode})',
      );
    } finally {
      _activeBuilds--;
      if (dir != null) {
        try {
          if (await dir.exists()) {
            await dir.delete(recursive: true);
          }
        } catch (e, st) {
          _log.error(
            'build platform=${Platform.operatingSystem} cleanup failed',
            error: e.runtimeType,
            stackTrace: st,
          );
        }
      }
    }
  }

  /// 只执行宿主在独立目录中写好的场景。建模工具的用户源码仍须经过 build 校验。
  Future<Uint8List> renderStill(
    Directory directory, {
    required int width,
    required int height,
    required Future<void> cancelled,
    bool fast = false,
  }) async {
    final result = await run(
      [
        'eval',
        '-q',
        '--scene',
        if (fast) '--fast',
        '--render',
        'frame.png',
        'scene.pipe',
      ],
      directory: directory,
      cancelled: cancelled,
    );
    if (result.exit != 0) {
      throw BobException(
        'bob_failed',
        'Bob render exited ${result.exit}: ${result.err}',
      );
    }
    final bytes = await _output(directory, 'frame.png', 80 * 1024 * 1024);
    final data = ByteData.sublistView(bytes);
    if (bytes.length < 33 ||
        data.getUint32(0) != 0x89504e47 ||
        data.getUint32(4) != 0x0d0a1a0a ||
        data.getUint32(12) != 0x49484452 ||
        data.getUint32(16) != width ||
        data.getUint32(20) != height) {
      throw const BobException(
        'bob_failed',
        'Unexpected Bob PNG dimensions or format.',
      );
    }
    return bytes;
  }

  static Future<Uint8List> _output(
    Directory dir,
    String name,
    int limit,
  ) async {
    final path = p.join(dir.path, name);
    final file = File(path);
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw BobException('bob_failed', 'Missing Bob output $name.');
    }
    final length = await file.length();
    if (length == 0 || length > limit) {
      throw BobException(
        'bob_failed',
        'Invalid $name size $length (maximum $limit).',
      );
    }
    return file.readAsBytes();
  }

  /// 仅供宿主构造 CLI 参数。用户源码写入工作目录前必须经过 validateSource。
  Future<({int exit, String out, String err})> run(
    List<String> args, {
    Directory? directory,
    Future<void>? cancelled,
  }) async {
    var cancelledEarly = false;
    cancelled?.whenComplete(() {
      cancelledEarly = true;
    });
    if (!supported || !await File(_binary).exists()) {
      throw BobException(
        'unavailable',
        'Bob $version unavailable on ${Platform.operatingSystem}.',
      );
    }
    if (cancelledEarly) {
      throw const BobException('cancelled', 'Bob operation cancelled.');
    }
    final Process process;
    try {
      process = await Process.start(
        _binary,
        args,
        workingDirectory: directory?.path,
      );
    } on ProcessException catch (e, st) {
      _log.error(
        'Bob start platform=${Platform.operatingSystem} failed code=${e.errorCode}',
        error: e.runtimeType,
        stackTrace: st,
      );
      throw BobException(
        'unavailable',
        'Bob launch failed: ${e.message} (${e.errorCode}).',
      );
    }
    BobException? failure;
    void stop(BobException error) {
      if (failure == null) {
        failure = error;
        process.kill(ProcessSignal.sigkill);
      }
    }

    Future<String> read(Stream<List<int>> stream, int limit) async {
      final buffer = BytesBuilder(copy: false);
      await for (final bytes in stream) {
        if (buffer.length + bytes.length > limit) {
          stop(
            const BobException(
              'bob_failed',
              'Bob exceeded the diagnostic budget.',
            ),
          );
        } else if (failure == null) {
          buffer.add(bytes);
        }
      }
      return utf8.decode(buffer.takeBytes(), allowMalformed: true).trim();
    }

    final streams = Future.wait([
      read(process.stdout, 512 * 1024),
      read(process.stderr, 16 * 1024),
    ]);
    final timer = Timer(
      timeout,
      () => stop(
        const BobException(
          'timeout',
          'Bob timed out. Reduce model complexity.',
        ),
      ),
    );
    var exited = false;
    try {
      await process.stdin.close();
      final exit = await Future.any<int?>([
        process.exitCode,
        if (cancelled != null) cancelled.then<int?>((_) => null),
      ]);
      if (exit == null) {
        stop(const BobException('cancelled', 'Bob operation cancelled.'));
        await process.exitCode;
      }
      exited = true;
      final [out, err] = await streams;
      if (failure case final error?) {
        throw error;
      }
      return (exit: exit!, out: out, err: err);
    } finally {
      timer.cancel();
      if (!exited) {
        process.kill(ProcessSignal.sigkill);
        await process.exitCode;
      }
    }
  }
}

// 与固定版本 Bob 的词法一致：引号内无转义，# 注释到换行。
// 数字含指数，后面可以紧跟下一个命名参数，不能把指数与参数拼成同一个标识符。
final _tokens = RegExp(
  r'''#[^\n]*|"[^"]*"|'[^']*'|[0-9.]+(?:[eE][+-]?[0-9]+)?|[a-zA-Z_][a-zA-Z_0-9]*|\S''',
);
final _externalFiles = const {'load', 'import', 'texture', 'hdri'};

void _checkTokens(String source, Set<String> forbiddenNames) {
  for (final m in _tokens.allMatches(source)) {
    final token = m[0]!;
    if (token.startsWith('#')) {
      continue;
    }
    if (token == '"' || token == "'") {
      throw const BobException('invalid_argument', 'Unterminated string.');
    }
    if (forbiddenNames.contains(token)) {
      throw BobException(
        'invalid_argument',
        'This Bob setting is controlled by the host: $token.',
      );
    }
    if (_externalFiles.contains(token) || token.endsWith('_tex')) {
      throw BobException(
        'invalid_argument',
        'External files are disabled in Bob scripts: $token.',
      );
    }
  }
}
