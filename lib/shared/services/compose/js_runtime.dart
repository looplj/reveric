// 职责: 在受控 fjs QuickJS 沙箱内加载合成脚本、读取配置并按批求值帧 DrawList 与音频计划。
// 关联文件:
//   lib/shared/services/compose/prelude.dart
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/javascript.dart
//   third/fjs/lib/fjs.dart

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:fjs/fjs.dart';

import '../javascript.dart';
import 'draw_list.dart';
import 'prelude.dart';
import 'text_layout.dart';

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

  /// Only called for declared keys requested by ctx.source().
  Future<Map<String, dynamic>> Function(String key)? sourceMetadataLoader;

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
      await _evalWithTimeout(engine, source, limits.loadTimeout, stage: 'load');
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

  void _checkOpen() {
    if (_closed) {
      throw const ComposeException(
        'cancelled',
        'Compose JS session is closed.',
      );
    }
  }

  /// 批量求值一组帧号对应的 DrawList，避免逐帧 FFI 开销。
  Future<List<ComposeFramePlan>> evaluateFrames(List<int> frames) async {
    _checkOpen();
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
    var command = 'globalThis.__compose_render_frames(${jsonEncode(frames)})';
    final watch = Stopwatch()..start();
    // 分别限制两种宿主调用，素材探测不占用排版额度。
    var remainingProbes = 64 * frames.length;
    var remainingLayouts = 64 * frames.length;
    while (true) {
      _checkOpen();
      final remaining = _limits.batchTimeout - watch.elapsed;
      if (remaining <= Duration.zero) {
        throw const ComposeException(
          'timeout',
          'Compose frame planning timed out.',
        );
      }
      final raw = await _evalWithTimeout(
        _engine,
        command,
        remaining,
        stage: 'renderFrame',
      );
      _checkOpen();
      final values = raw is JsValue_Array ? raw.field0 : [raw];
      if (values.isEmpty || values.first is! JsValue_String) {
        throw const ComposeException(
          'script_error',
          'Invalid frame batch response.',
        );
      }
      final Object? decoded;
      try {
        decoded = jsonDecode((values.first as JsValue_String).field0);
      } on FormatException {
        throw const ComposeException(
          'invalid_script',
          'Invalid frame batch JSON.',
        );
      }
      if (decoded is Map<String, dynamic>) {
        final frame = decoded['frame'];
        if (decoded.containsKey('error')) {
          throw ComposeException(
            decoded['code'] == 'resource_limit'
                ? 'resource_limit'
                : 'invalid_script',
            'Frame $frame: ${decoded['error']}',
            details: {'stage': 'renderFrame', ...decoded},
          );
        }
        final args = decoded['args'];
        final Map<String, dynamic> answer;
        try {
          if (decoded['request'] == 'source' &&
              args is String &&
              config.sources.containsKey(args)) {
            if (--remainingProbes < 0) {
              throw const ComposeException(
                'resource_limit',
                'Too many source requests in one batch.',
              );
            }
            final load = sourceMetadataLoader;
            if (load == null) {
              throw ComposeException(
                'source_missing',
                'Cannot resolve source "$args".',
              );
            }
            // Native media probes have their own cancellation and IO budget.
            watch.stop();
            answer = await load(args);
            watch.start();
          } else if (decoded['request'] == 'layout' &&
              args is List &&
              args.length == 2 &&
              args[0] is String &&
              args[1] is Map<String, dynamic>) {
            if (--remainingLayouts < 0) {
              throw const ComposeException(
                'resource_limit',
                'Too many layout requests in one batch.',
              );
            }
            answer = measureComposeText(
              args[0] as String,
              args[1] as Map<String, dynamic>,
            );
          } else {
            throw const ComposeException(
              'invalid_script',
              'Invalid compose measurement request.',
            );
          }
        } on ComposeException catch (e) {
          throw ComposeException(
            e.code,
            'Frame $frame: ${e.message}',
            details: {
              'frame': frame,
              'stage': decoded['request'],
              ...?e.details,
            },
          );
        }
        command =
            'globalThis.__compose_render_frames(null,${jsonEncode(answer)})';
        continue;
      }
      if (decoded is! List || decoded.length != frames.length) {
        throw const ComposeException('script_error', 'Unexpected frame count.');
      }
      final plans = <ComposeFramePlan>[];
      var nextBuffer = 1;
      for (var i = 0; i < decoded.length; i++) {
        final entry = decoded[i];
        if (entry is! Map || entry['frame'] != frames[i]) {
          throw ComposeException(
            'invalid_script',
            'Missing frame ${frames[i]}.',
          );
        }
        final ops = entry['ops'];
        if (values.length > 1 && ops is List) {
          for (final op in ops.whereType<Map>()) {
            for (final key in op.keys) {
              final field = op[key];
              if (field is Map && field.containsKey('bufferIndex')) {
                if (field['bufferIndex'] != nextBuffer - 1 ||
                    nextBuffer >= values.length ||
                    values[nextBuffer] is! JsValue_Bytes) {
                  throw const ComposeException(
                    'invalid_script',
                    'Invalid drawing buffer index.',
                  );
                }
                final data = (values[nextBuffer++] as JsValue_Bytes).field0;
                op[key] = _typedView(data, field['type']);
              }
            }
          }
        }
        plans.add(ComposeFramePlan.fromJson(frames[i], ops));
      }
      if (nextBuffer != values.length) {
        throw const ComposeException(
          'invalid_script',
          'Unreferenced drawing buffers.',
        );
      }
      return plans;
    }
  }

  static List<num> _typedView(Uint8List bytes, Object? type) {
    final size = switch (type) {
      'u16' => 2,
      'f32' || 'u32' => 4,
      'f64' => 8,
      _ => throw const ComposeException(
        'invalid_script',
        'Unknown drawing buffer type.',
      ),
    };
    if (bytes.length % size != 0) {
      throw const ComposeException(
        'invalid_script',
        'Invalid drawing buffer length.',
      );
    }
    final data = bytes.offsetInBytes % size == 0
        ? bytes
        : Uint8List.fromList(bytes);
    return switch (type) {
      'u16' => Uint16List.sublistView(data),
      'u32' => Uint32List.sublistView(data),
      'f32' => Float32List.sublistView(data),
      _ => Float64List.sublistView(data),
    };
  }

  /// 求值音频编排计划。
  Future<ComposeAudioPlan> evaluateAudio() async {
    _checkOpen();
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
    final decoded = jsonDecode(raw.field0);
    if (decoded is Map<String, dynamic> && decoded.containsKey('error')) {
      throw ComposeException(
        'invalid_script',
        'Audio: ${decoded['error']}',
        details: {'stage': 'renderAudio', ...decoded},
      );
    }
    return ComposeAudioPlan.fromJson(decoded);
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
