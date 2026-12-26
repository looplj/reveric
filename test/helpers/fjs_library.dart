// 职责: 统一解析并初始化本地 FJS 原生运行时动态库，供插件与 Compose 测试复用。
// 关联文件:
//   third/fjs/tool/build_runtime.sh
//   .agents/rules/testing.md

import 'dart:io';

import 'package:fjs/fjs.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

bool _fjsInitialized = false;

/// 查找当前宿主机可用的原生 FJS 动态库路径。
///
/// 优先使用环境变量 `FJS_PROBE_LIBRARY`；未设置时按当前平台与架构回退到
/// `third/fjs/build/` 等本地构建产物路径，找不到返回 `null`。
String? findNativeFjsLibrary() {
  final env = Platform.environment['FJS_PROBE_LIBRARY'];
  if (env != null && env.isNotEmpty && File(env).existsSync()) {
    return File(env).absolute.path;
  }
  for (final candidate in _hostCandidates()) {
    if (File(candidate).existsSync()) {
      return File(candidate).absolute.path;
    }
  }
  return null;
}

/// 返回可用的 FJS 动态库绝对路径；本地未构建且未设置环境变量时抛出明确指引。
String requireNativeFjsLibrary() {
  final path = findNativeFjsLibrary();
  if (path != null) {
    return path;
  }
  throw StateError(
    'Native FJS library not found. Run `bash third/fjs/tool/build_runtime.sh` '
    'or set FJS_PROBE_LIBRARY to the built libfjs library.',
  );
}

/// 幂等初始化 [LibFjs]，供所有依赖原生 FJS 运行时的测试在 `setUpAll` 中调用。
Future<void> initFjsForTest() async {
  if (_fjsInitialized) {
    return;
  }
  await LibFjs.init(
    externalLibrary: ExternalLibrary.open(requireNativeFjsLibrary()),
  );
  _fjsInitialized = true;
}

List<String> _hostCandidates() {
  if (Platform.isMacOS) {
    final isArm = Platform.version.toLowerCase().contains('arm64');
    return isArm
        ? const [
            'third/fjs/build/darwin-xcframework/rust/aarch64-apple-darwin/release/libfjs.dylib',
            'third/fjs/build/darwin-xcframework/rust/x86_64-apple-darwin/release/libfjs.dylib',
            'third/fjs/rust/target/release/libfjs.dylib',
          ]
        : const [
            'third/fjs/build/darwin-xcframework/rust/x86_64-apple-darwin/release/libfjs.dylib',
            'third/fjs/build/darwin-xcframework/rust/aarch64-apple-darwin/release/libfjs.dylib',
            'third/fjs/rust/target/release/libfjs.dylib',
          ];
  }
  if (Platform.isLinux) {
    return const [
      'third/fjs/rust/target/release/libfjs.so',
      'third/fjs/build/linux/release/libfjs.so',
    ];
  }
  if (Platform.isWindows) {
    return const [
      'third/fjs/rust/target/release/fjs.dll',
      'third/fjs/build/windows/release/fjs.dll',
    ];
  }
  return const [];
}
