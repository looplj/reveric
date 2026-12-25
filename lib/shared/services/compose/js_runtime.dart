// 职责: 在受控 fjs QuickJS 沙箱内加载合成脚本、读取配置并按批求值帧 DrawList 与音频计划。
// 关联文件:
//   lib/shared/services/compose/prelude.dart
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/javascript.dart
//   third/fjs/lib/fjs.dart

import 'dart:async';
import 'dart:convert';

import 'package:fjs/fjs.dart';

import '../javascript.dart';
import 'draw_list.dart';
import 'prelude.dart';

class ComposeRuntimeLimits {
  const ComposeRuntimeLimits({
    this.heapBytes = 64 * 1024 * 1024,
    this.stackBytes = 1024 * 1024,
    this.loadTimeout = const Duration(seconds: 15),
    this.batchTimeout = const Duration(seconds: 30),
  });

  final int heapBytes;
  final int stackBytes;
  final Duration loadTimeout;
  final Duration batchTimeout;
}

/// 持有单个已加载合成脚本的 QuickJS 会话，可跨多个分块高效复用，无需每块重新编译脚本。
class ComposeJsSession {
  ComposeJsSession._(this._engine, this.config, this._limits);

  final JsEngine _engine;
  final ComposeConfig config;
  final ComposeRuntimeLimits _limits;
  bool _closed = false;

  static Future<ComposeJsSession> open(
    String source, {
    ComposeRuntimeLimits limits = const ComposeRuntimeLimits(),
  }) async {
    final bytes = utf8.encode(source).length;
    if (bytes == 0 || bytes > composeMaxSourceBytes) {
      throw const ComposeException(
        'invalid_script',
        'Compose script must be 1..$composeMaxSourceBytes bytes.',
      );
    }
    await initializeJavascript();
    final engine = await JsEngine.create(
      builtins: JsBuiltinOptions.none(),
      runtimeOptions: JsEngineRuntimeOptions(
        memoryLimit: BigInt.from(limits.heapBytes),
        maxStackSize: BigInt.from(limits.stackBytes),
      ),
    );
    try {
      await engine.initWithoutBridge();
      await _evalWithTimeout(
        engine,
        composeJsPrelude,
        limits.loadTimeout,
        stage: 'prelude',
      );
      await _evalWithTimeout(
        engine,
        source,
        limits.loadTimeout,
        stage: 'load',
      );
      final configRaw = await _evalWithTimeout(
        engine,
        'globalThis.__compose_get_config()',
        limits.loadTimeout,
        stage: 'config',
      );
      if (configRaw is! JsValue_String) {
        throw const ComposeException(
          'invalid_script',
          'compose() config could not be serialized.',
        );
      }
      final config = ComposeConfig.fromJson(jsonDecode(configRaw.field0));
      return ComposeJsSession._(engine, config, limits);
    } catch (_) {
      await _safeClose(engine);
      rethrow;
    }
  }

  /// 批量求值一组帧号对应的 DrawList，避免逐帧 FFI 开销。
  Future<List<ComposeFramePlan>> evaluateFrames(List<int> frames) async {
    if (_closed) {
      throw const ComposeException('cancelled', 'Compose JS session is closed.');
    }
    if (frames.isEmpty) {
      return const [];
    }
    for (final frame in frames) {
      if (frame < 0 || frame >= config.durationFrames) {
        throw ComposeException(
          'invalid_argument',
          'Frame $frame is outside 0..${config.durationFrames - 1}.',
        );
      }
    }
    final arg = jsonEncode(jsonEncode(frames));
    final raw = await _evalWithTimeout(
      _engine,
      'globalThis.__compose_render_frames($arg)',
      _limits.batchTimeout,
      stage: 'renderFrame',
    );
    if (raw is! JsValue_String) {
      throw const ComposeException(
        'script_error',
        'renderFrame batch did not return a JSON string.',
      );
    }
    final decoded = jsonDecode(raw.field0);
    if (decoded is! List || decoded.length != frames.length) {
      throw const ComposeException(
        'script_error',
        'renderFrame batch returned an unexpected frame count.',
      );
    }
    return [
      for (var i = 0; i < decoded.length; i++)
        ComposeFramePlan.fromJson(
          frames[i],
          (decoded[i] as Map)['ops'],
        ),
    ];
  }

  /// 求值音频编排计划。
  Future<ComposeAudioPlan> evaluateAudio() async {
    if (_closed) {
      throw const ComposeException('cancelled', 'Compose JS session is closed.');
    }
    final raw = await _evalWithTimeout(
      _engine,
      'globalThis.__compose_render_audio()',
      _limits.batchTimeout,
      stage: 'renderAudio',
    );
    if (raw is! JsValue_String) {
      throw const ComposeException(
        'script_error',
        'renderAudio did not return a JSON string.',
      );
    }
    return ComposeAudioPlan.fromJson(jsonDecode(raw.field0));
  }

  Future<void> close() async {
    if (_closed) {
      return;
    }
    _closed = true;
    await _safeClose(_engine);
  }

  static Future<JsValue> _evalWithTimeout(
    JsEngine engine,
    String code,
    Duration timeout, {
    required String stage,
  }) async {
    Timer? timer;
    var timedOut = false;
    try {
      timer = Timer(timeout, () {
        timedOut = true;
        unawaited(_safeClose(engine));
      });
      return await engine.eval(source: JsCode.code(code));
    } on JsError catch (error) {
      if (timedOut) {
        throw ComposeException(
          'timeout',
          'Compose script timed out during $stage (${timeout.inSeconds}s limit).',
        );
      }
      final code = switch (error) {
        JsError_MemoryLimit() => 'memory_limit',
        JsError_StackOverflow() => 'stack_overflow',
        JsError_Cancelled() => 'cancelled',
        _ => 'script_error',
      };
      throw ComposeException(
        code,
        'Compose script failed during $stage: $error',
      );
    } on FormatException catch (error) {
      throw ComposeException(
        'invalid_script',
        'Compose script returned invalid JSON during $stage: ${error.message}',
      );
    } finally {
      timer?.cancel();
    }
  }

  static Future<void> _safeClose(JsEngine engine) async {
    try {
      await engine.close();
    } catch (_) {
      // Closing an already-cancelled engine is expected during timeout/cancel.
    }
  }
}
