// 职责: 在受控 fjs QuickJS 沙箱内加载合成脚本、读取配置并按批求值帧 DrawList 与音频计划。
// 关联文件:
//   lib/shared/services/compose/prelude.dart
//   lib/shared/services/compose/draw_list.dart
//   lib/shared/services/javascript.dart
//   third/fjs/lib/fjs.dart

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fjs/fjs.dart';

import '../javascript.dart';
import 'draw_list.dart';
import 'prelude.dart';
import 'shader_compiler.dart';
import 'text_layout.dart';

class ComposeRuntimeLimits {
  const ComposeRuntimeLimits({
    this._heapBytes,
    this.stackBytes = 1024 * 1024,
    this.loadTimeout = const Duration(seconds: 15),
    this.batchTimeout = const Duration(seconds: 30),
  });

  final int? _heapBytes;
  int get heapBytes =>
      _heapBytes ??
      ((Platform.isAndroid || Platform.isIOS ? 64 : 128) * 1024 * 1024);

  // Keep space for the scene, temporary JS objects, and the next frame.
  int get _batchBytes => heapBytes ~/ 16;
  final int stackBytes;
  final Duration loadTimeout;
  final Duration batchTimeout;
}

/// 持有单个已加载合成脚本的 QuickJS 会话，可跨多个分块高效复用，无需每块重新编译脚本。
class ComposeJsSession {
  ComposeJsSession._(this._engine, this.config, this._limits, this.programs);

  final List<ComposeProgram> programs;

  final JsEngine _engine;
  final ComposeConfig config;
  final ComposeRuntimeLimits _limits;
  bool _closed = false;

  /// Only called for declared keys requested by ctx.source().
  Future<Map<String, dynamic>> Function(String key)? sourceMetadataLoader;

  Future<Map<String, dynamic>> Function(String key)? beatLoader;

  static Future<ComposeJsSession> open(
    String source, {
    ComposeRuntimeLimits limits = const ComposeRuntimeLimits(),
    Map<String, String> assetBindings = const {},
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
        limits: limits,
      );
      await _evalWithTimeout(
        engine,
        source,
        limits.loadTimeout,
        stage: 'load',
        limits: limits,
      );
      if (assetBindings.isNotEmpty) {
        final slots = [
          for (final entry in assetBindings.entries) [entry.key, entry.value],
        ];
        await _evalWithTimeout(
          engine,
          'globalThis.__compose_bind_assets(${jsonEncode(slots)})',
          limits.loadTimeout,
          stage: 'bind_assets',
          limits: limits,
        );
      }
      final configRaw = await _evalWithTimeout(
        engine,
        'globalThis.__compose_get_config()',
        limits.loadTimeout,
        stage: 'config',
        limits: limits,
      );
      if (configRaw is JsValue_Array) {
        final packet = _unpack(configRaw, 'programs');
        final config = ComposeConfig.fromJson(packet['config']);
        final programs = await compileComposeShaders(packet['programs']);
        return ComposeJsSession._(engine, config, limits, programs);
      }
      if (configRaw is! JsValue_String) {
        throw const ComposeException(
          'invalid_script',
          'compose() config could not be serialized.',
        );
      }
      final config = ComposeConfig.fromJson(jsonDecode(configRaw.field0));
      return ComposeJsSession._(engine, config, limits, const []);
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

  Future<List<ComposeFramePlan>> evaluateFrames(List<int> frames) async {
    final plans = <ComposeFramePlan>[];
    await for (final batch in frameBatches(frames)) {
      plans.addAll(batch);
    }
    return plans;
  }

  /// 按实际传输量提前结束当前批次。只请求尚未交付的帧，保留重复帧和原顺序。
  Stream<List<ComposeFramePlan>> frameBatches(
    List<int> frames, {
    int maxFrames = 48,
  }) async* {
    _checkOpen();
    if (maxFrames < 1) {
      throw ArgumentError.value(maxFrames, 'maxFrames');
    }
    for (final frame in frames) {
      if (frame < 0 || frame >= config.durationFrames) {
        throw ComposeException(
          'invalid_argument',
          'Frame $frame is outside 0..${config.durationFrames - 1}.',
        );
      }
    }
    for (var start = 0; start < frames.length;) {
      final end = math.min(start + maxFrames, frames.length);
      final plans = await _evaluateBatch(frames.sublist(start, end));
      start += plans.length;
      yield plans;
    }
  }

  Future<ComposeFramePlan> timelineFrame(
    int frame,
    Map<String, dynamic> params, {
    double? progress,
  }) async {
    if (frame < 0 || frame >= config.durationFrames) {
      throw ComposeException(
        'invalid_argument',
        'Invalid script frame $frame.',
      );
    }
    return (await _evaluateBatch(
      [frame],
      {'params': params, 'progress': ?progress},
    )).single;
  }

  Future<List<ComposeFramePlan>> _evaluateBatch(
    List<int> frames, [
    Map<String, dynamic>? binding,
  ]) async {
    var command =
        'globalThis.__compose_render_frames(${jsonEncode(frames)},null,${_limits._batchBytes},${jsonEncode(binding)})';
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
        limits: _limits,
        frames: frames,
      );
      _checkOpen();
      if (raw is JsValue_String) {
        final decoded = _decodeObject(raw.field0);
        final frame = decoded['frame'];
        if (decoded.containsKey('error')) {
          throw _scriptFailure(decoded, 'renderFrame', frames);
        }
        final args = decoded['args'];
        final Map<String, dynamic> answer;
        try {
          if ((decoded['request'] == 'source' ||
                  decoded['request'] == 'beat') &&
              args is String &&
              config.sources.containsKey(args)) {
            if (--remainingProbes < 0) {
              throw const ComposeException(
                'resource_limit',
                'Too many source requests in one batch.',
              );
            }
            final load = decoded['request'] == 'beat'
                ? beatLoader
                : sourceMetadataLoader;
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
      if (raw is! JsValue_Array ||
          raw.field0.isEmpty ||
          raw.field0.length > frames.length) {
        throw const ComposeException('script_error', 'Unexpected frame count.');
      }
      final plans = <ComposeFramePlan>[];
      for (final (i, packet) in raw.field0.indexed) {
        final entry = _unpack(packet, 'ops');
        if (entry['frame'] != frames[i]) {
          throw ComposeException(
            'invalid_script',
            'Missing frame ${frames[i]}.',
          );
        }
        plans.add(
          ComposeFramePlan.fromJson(
            frames[i],
            entry['ops'],
            programs: programs,
          ),
        );
      }
      return plans;
    }
  }

  static Map<String, dynamic> _decodeObject(String json) {
    try {
      final decoded = jsonDecode(json);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } on FormatException catch (error) {
      throw ComposeException(
        'invalid_script',
        'Invalid compose JSON: ${error.message}',
      );
    }
    throw const ComposeException(
      'invalid_script',
      'Expected a compose object.',
    );
  }

  static Map<String, dynamic> _unpack(JsValue packet, String fieldName) {
    if (packet is! JsValue_Array ||
        packet.field0.isEmpty ||
        packet.field0.first is! JsValue_String) {
      throw const ComposeException('script_error', 'Invalid compose payload.');
    }
    final values = packet.field0;
    final entry = _decodeObject((values.first as JsValue_String).field0);
    final ops = entry[fieldName];
    var nextBuffer = 1;
    if (values.length > 1 && ops is List) {
      for (final op in ops.whereType<Map>()) {
        for (final key in op.keys) {
          final field = op[key];
          if (field is Map && field.containsKey('bufferIndex')) {
            if (field['bufferIndex'] != nextBuffer ||
                nextBuffer >= values.length ||
                values[nextBuffer] is! JsValue_Bytes) {
              throw const ComposeException(
                'invalid_script',
                'Invalid compose buffer index.',
              );
            }
            final data = (values[nextBuffer++] as JsValue_Bytes).field0;
            op[key] = _typedView(data, field['type']);
          }
        }
      }
    }
    if (nextBuffer != values.length) {
      throw const ComposeException(
        'invalid_script',
        'Unreferenced compose buffers.',
      );
    }
    return entry;
  }

  ComposeException _scriptFailure(
    Map<String, dynamic> error,
    String stage,
    List<int>? frames,
  ) {
    final message = error['error'];
    final location = frames == null ? 'Audio' : 'Frame ${error['frame']}';
    final code = switch (error['code']) {
      'resource_limit' => 'resource_limit',
      'memory_limit' => 'memory_limit',
      _ => 'invalid_script',
    };
    return ComposeException(
      code,
      '$location: $message',
      details: {
        ...error,
        'stage': stage,
        'heap_limit_bytes': _limits.heapBytes,
        if (frames != null) ...{
          'batch_size': frames.length,
          'batch_first_frame': frames.first,
        },
      },
    );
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
  Future<ComposeAudioPlan> evaluateAudio({Map<String, dynamic>? params}) async {
    _checkOpen();
    final raw = await _evalWithTimeout(
      _engine,
      'globalThis.__compose_render_audio(${jsonEncode(params)})',
      _limits.batchTimeout,
      stage: 'renderAudio',
      limits: _limits,
    );
    if (raw is JsValue_String) {
      throw _scriptFailure(_decodeObject(raw.field0), 'renderAudio', null);
    }
    return ComposeAudioPlan.fromJson(_unpack(raw, 'events'));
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
    required ComposeRuntimeLimits limits,
    List<int>? frames,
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
        details: {
          'stage': stage,
          'heap_limit_bytes': limits.heapBytes,
          if (frames != null) ...{
            'batch_first_frame': frames.first,
            'batch_size': frames.length,
            if (frames.length == 1) 'frame': frames.first,
          },
        },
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
