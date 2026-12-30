// 职责: 按平台初始化桌面播放运行库与共享 FFmpeg 库，并统一播放与编码的日志回调归属。
// 关联文件:
//   lib/shared/services/production/playback_service.dart
//   lib/shared/services/production/ffmpeg_runner.dart
//   third/fvp/lib/src/global.dart
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit_config.dart';
import 'package:ffmpeg_kit_flutter_new/log_redirection_strategy.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:path/path.dart' as p;

Future<void>? _initialization;

final _ffmpegAbi = {
  'avutil': 60,
  'swresample': 6,
  'swscale': 9,
  'avcodec': 62,
  'avformat': 62,
  'avfilter': 11,
  if (Platform.isWindows) 'avdevice': 62,
};

// 在 MDK 的读帧线程启动前检查打开媒体和解码所需的入口。
const _windowsPlaybackSymbols = {
  'avutil': ['av_log_set_callback'],
  'avformat': [
    'av_demuxer_iterate',
    'avformat_open_input',
    'avformat_find_stream_info',
    'av_read_frame',
    'avformat_close_input',
  ],
  'avcodec': [
    'avcodec_find_decoder',
    'avcodec_open2',
    'avcodec_send_packet',
    'avcodec_receive_frame',
  ],
};

Future<void> initializeMediaRuntime() => _initialization ??= _initialize();

Future<void> _initialize() async {
  if (Platform.isAndroid || Platform.isIOS) {
    await _startFfmpegKit();
    return;
  }
  if (Platform.isLinux) {
    await _initializeLinux();
    return;
  }
  if (!Platform.isMacOS && !Platform.isWindows) {
    throw UnsupportedError(
      'Unsupported media runtime: ${Platform.operatingSystem}',
    );
  }
  final directory = p.dirname(Platform.resolvedExecutable);
  final libraries = _openFfmpegAbi((name, version) {
    if (Platform.isMacOS) {
      return p.normalize(
        p.join(directory, '..', 'Frameworks', 'lib$name.framework', 'lib$name'),
      );
    }
    return p.join(directory, '$name-$version.dll');
  });
  if (Platform.isWindows) {
    _clearWindowsFfmpegEnvironment(libraries.keys);
  }
  await fvp.registerWith(
    options: <String, dynamic>{
      'platforms': <String>['macos', 'windows'],
      'global': libraries,
    },
  );
  await _startFfmpegKit();
  // av_log has one callback inside each loaded FFmpeg. MDK binds the copy it
  // opens; FFmpegKit must own the copy it encodes with so FFprobe JSON and
  // session logs are retained.
  if (Platform.isWindows) {
    // The Windows 8.1.2 wrapper joins its callback thread on disable. Rebind
    // through its public API; the callback function is not exported by the DLL.
    await FFmpegKitConfig.disableRedirection();
    await FFmpegKitConfig.enableRedirection();
    return;
  }
  _bindLogCallback(
    p.normalize(
      p.join(directory, '..', 'Frameworks', 'ffmpegkit.framework', 'ffmpegkit'),
    ),
    libraries['avutil']! as String,
  );
}

/// Linux 播放用 FVP 的 MDK，探测和软编用随包 FFmpegKit。
/// 可选的 NVENC / VAAPI 由 linux/ffmpeg/hardware_encoder.c 隔离在系统 FFmpeg 进程。
Future<void> _initializeLinux() async {
  final directory = p.dirname(Platform.resolvedExecutable);
  final runtime = <String>['libmdk.so.0', 'libffmpeg.so.9', 'libc++.so.1'];
  for (final name in runtime) {
    final path = p.join(directory, 'lib', name);
    // 缺少运行库时要在建播放器前失败，而不是让 dlopen 抛出不可读的错误。
    if (!File(path).existsSync()) {
      throw StateError('Missing Linux playback runtime: $path');
    }
  }
  final libraries = _openFfmpegAbi(
    (name, version) => p.join(directory, 'lib', 'lib$name.so.$version'),
  );
  await fvp.registerWith(
    options: <String, dynamic>{
      'platforms': <String>['linux'],
    },
  );
  await _startFfmpegKit();
  // Linux 的 libffmpegkit 导出了和 macOS 相同的回调符号。MDK 用的是另一份
  // libffmpeg.so.9，这里只把 FFmpegKit 那份 avutil 的日志回调交回去。
  _bindLogCallback(
    p.join(directory, 'lib', 'libffmpegkit.so'),
    libraries['avutil']! as String,
  );
}

Map<String, Object> _openFfmpegAbi(
  String Function(String name, int version) pathFor,
) {
  final libraries = <String, Object>{};
  for (final entry in _ffmpegAbi.entries) {
    final name = entry.key;
    final path = pathFor(name, entry.value);
    // Fail before creating a player if packaging or ABI does not match FFmpegKit.
    final library = DynamicLibrary.open(path);
    final version = library.lookupFunction<Uint32 Function(), int Function()>(
      '${name}_version',
    )();
    if (version >> 16 != entry.value) {
      throw StateError('Unexpected FFmpeg ABI for $name: ${version >> 16}');
    }
    if (Platform.isWindows) {
      for (final symbol in _windowsPlaybackSymbols[name] ?? const <String>[]) {
        if (!library.providesSymbol(symbol)) {
          throw StateError('Missing Windows FFmpeg symbol: $name.$symbol');
        }
      }
      // MDK 通过 LoadLibraryA 重开 UTF-8 路径时可能丢失中文字符，随后按名
      // 搜索到其他程序的 ffmpeg.dll。直接复用上述已验证的应用内模块。
      libraries[name] = library;
    } else {
      libraries[name] = path;
    }
  }
  return libraries;
}

void _clearWindowsFfmpegEnvironment(Iterable<String> libraries) {
  final setEnvironmentVariable = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Utf16>),
        int Function(Pointer<Utf16>, Pointer<Utf16>)
      >('SetEnvironmentVariableW');
  final wputenvS = DynamicLibrary.open('ucrtbase.dll')
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Utf16>),
        int Function(Pointer<Utf16>, Pointer<Utf16>)
      >('_wputenv_s');
  final variables = <String>[
    'FFMPEG',
    'LIBFFMPEG',
    for (final name in libraries) ...[
      name.toUpperCase(),
      'LIB${name.toUpperCase()}',
    ],
  ];
  using((arena) {
    final empty = ''.toNativeUtf16(allocator: arena);
    for (final variable in variables) {
      final name = variable.toNativeUtf16(allocator: arena);
      // MDK 在读取指针句柄前先查这些环境变量。清空 UCRT 与 Win32 环境块，
      // 避免外部 FFMPEG 环境变量把 LoadLibraryA 引向其他二进制。
      wputenvS(name, empty);
      setEnvironmentVariable(name, nullptr);
    }
  });
}

Future<void> _startFfmpegKit() async {
  await FFmpegKitConfig.init();
  // Session results are read from the native history, which keeps 10 sessions
  // by default and evicts in creation order; an editing render plus a burst of
  // probes exceeds that. The native hard limit rejects 1000 or more.
  await FFmpegKitConfig.setSessionHistorySize(500);
  // Sessions keep their logs for probe output and failure details; without a
  // callback the plugin would otherwise print every av_log line to the console.
  FFmpegKitConfig.setLogRedirectionStrategy(
    LogRedirectionStrategy.neverPrintLogs,
  );
}

void _bindLogCallback(String kitPath, String avutilPath) {
  // Apple and Linux disable does not join the consumer, so keep that thread
  // running and point av_log at the exported callback.
  final callback = DynamicLibrary.open(
    kitPath,
  ).lookup<Void>('ffmpegkit_log_callback_function');
  DynamicLibrary.open(
    avutilPath,
  ).lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
    'av_log_set_callback',
  )(callback);
}
