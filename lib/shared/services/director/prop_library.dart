// 职责: 导入系统选择或程序生成的静态 GLB，并按内容摘要在本机私有目录保存和复用。
// 关联文件:
//   lib/shared/models/director/local_prop.dart
//   lib/shared/services/director/prop_glb.dart
//   lib/shared/services/director/prop_models.dart
//   lib/shared/widgets/director/panels/local_props.dart
//   android/app/src/main/kotlin/ai/reveric/MainActivity.kt
// 遵循的 Rules: .agents/rules/file-access.md
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:flutter_scene/scene.dart' show Scene;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../logger/app_logger.dart';
import '../../models/director/local_prop.dart';
import '../../utils/storage_paths.dart';
import 'prop_glb.dart';

export '../../models/director/local_prop.dart';

final _log = AppLogger.forModule('DirectorPropLibrary');

String _key(Uint8List bytes) => 'prop.local.${sha256.convert(bytes)}.v1';

class LocalPropUnavailable implements Exception {
  final String geometry;
  final bool sizeMismatch;
  final bool missingLight;
  final String? objectId;

  const LocalPropUnavailable(
    this.geometry, {
    this.sizeMismatch = false,
    this.missingLight = false,
    this.objectId,
  });
}

class LocalPropMismatch implements Exception {
  const LocalPropMismatch();
}

void _failure(String stage, Object error, StackTrace stack) {
  // 系统选择器和文件系统异常可能携带完整路径或 URI，只保留技术错误码。
  final code = switch (error) {
    FileSystemException e => e.osError?.errorCode,
    PlatformException e => e.code,
    _ => null,
  };
  _log.error(
    'GLB platform=${Platform.operatingSystem} stage=$stage status=failed code=$code',
    error: error.runtimeType,
    stackTrace: stack,
  );
}

class DirectorPropLibrary {
  // Agent 可在素材面板已打开时创建道具，只刷新清单，不重建现有视口。
  static final generatedRevision = ValueNotifier(0);

  static Directory _root(Directory? support) => Directory(
    p.join(support?.path ?? RevericPaths.supportRoot, 'director_props'),
  );

  static Future<LocalProp?> pickAndImport() => PropImportOrchestrator().run();

  static Future<LocalProp?> pickAndRestore(String geometry) =>
      PropImportOrchestrator().run(expectedGeometry: geometry);

  static Future<LocalProp> _metadata(File entry) async {
    final digest = p.basenameWithoutExtension(entry.path);
    if (await entry.length() > 4096) {
      throw const FormatException('Invalid local prop metadata');
    }
    final data = jsonDecode(await entry.readAsString()) as Map;
    final size = data['size'];
    if (!LocalProp.validSize(size)) {
      throw const FormatException('Invalid local prop dimensions');
    }
    return LocalProp(
      geometry: 'prop.local.$digest.v1',
      name: data['name'] as String,
      size: [for (final n in size as List) (n as num).toDouble()],
    );
  }

  static Future<List<LocalProp>> list({Directory? support}) async {
    try {
      final dir = _root(support);
      final props = <LocalProp>[];
      await RevericPaths.requireNoLinks(dir, dir.path);
      await dir.create(recursive: true);
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is! File || p.extension(entry.path) != '.json') {
          continue;
        }
        props.add(await _metadata(entry));
      }
      props.sort((a, b) => a.name.compareTo(b.name));
      return props;
    } catch (error, stack) {
      _failure('list', error, stack);
      rethrow;
    }
  }

  static Future<Uint8List> _read(Directory dir, String geometry) async {
    if (!LocalProp.matches(geometry)) {
      throw const FormatException('Invalid GLB key');
    }
    final file = File(p.join(dir.path, '${geometry.split('.')[2]}.glb'));
    await RevericPaths.requireNoLinks(dir, file.path);
    if (await file.length() > maxLocalGlbBytes) {
      throw const FormatException('GLB too large');
    }
    final bytes = await file.readAsBytes();
    if (await compute(_key, bytes) != geometry) {
      throw const FormatException('Local GLB content mismatch');
    }
    return bytes;
  }

  /// 写入工程前核对同一份 GLB 和导入时量得的尺寸，不创建 GPU 对象。
  static Future<void> verify(
    String geometry,
    List<num> expectedSize, {
    int requiredLights = 0,
    Directory? support,
  }) async {
    try {
      final dir = _root(support);
      final bytes = await _read(dir, geometry);
      if (requiredLights > 0 &&
          await compute(propLightCount, bytes) < requiredLights) {
        throw LocalPropUnavailable(geometry, missingLight: true);
      }
      final metadata = File(p.join(dir.path, '${geometry.split('.')[2]}.json'));
      await RevericPaths.requireNoLinks(dir, metadata.path);
      final prop = await _metadata(metadata);
      if (!LocalProp.sameSize(prop.size, expectedSize)) {
        throw LocalPropUnavailable(geometry, sizeMismatch: true);
      }
    } catch (error, stack) {
      _failure('verify', error, stack);
      if (error is LocalPropUnavailable) {
        rethrow;
      }
      Error.throwWithStackTrace(LocalPropUnavailable(geometry), stack);
    }
  }

  static Future<DecodedProp> load(String geometry, {Directory? support}) async {
    try {
      return await decodePropGlb(
        await _read(_root(support), geometry),
        local: true,
      );
    } catch (error, stack) {
      _failure('load', error, stack);
      Error.throwWithStackTrace(LocalPropUnavailable(geometry), stack);
    }
  }
}

class PropImportOrchestrator {
  static const _channel = MethodChannel('ai.reveric.director/storage');

  static Future<XFile?> _pick() {
    if (Platform.isAndroid) {
      return pickAndroidGlb();
    }
    return openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: 'GLB',
          // iOS 选择器只识别 UTI。导入前仍校验 GLB 扩展名和文件内容。
          uniformTypeIdentifiers: Platform.isIOS ? const ['public.data'] : null,
          extensions: Platform.isLinux
              ? const ['glb', 'glB', 'gLb', 'gLB', 'Glb', 'GlB', 'GLb', 'GLB']
              : const ['glb'],
        ),
      ],
    );
  }

  static bool _validName(String name) =>
      !name.startsWith('.') &&
      p.extension(name).toLowerCase() == '.glb' &&
      !name.contains(RegExp(r'[/\\\x00-\x1f]'));

  /// 只读本次请求对应的 App 缓存文件，系统 DISPLAY_NAME 与缓存路径互相独立。
  static Future<XFile?> pickAndroidGlb({Directory? temporary}) async {
    final token = const Uuid().v4();
    final base = temporary ?? await getTemporaryDirectory();
    final file = File(p.join(base.path, 'reveric_glb_$token.tmp'));
    try {
      final data = await _channel.invokeMapMethod<String, Object?>('pickGlb', {
        'token': token,
        'maxBytes': maxLocalGlbBytes,
      });
      if (data == null) {
        return null;
      }
      final name = data['name'];
      final length = data['bytes'];
      if (name is! String ||
          !_validName(name) ||
          length is! int ||
          length <= 0 ||
          length > maxLocalGlbBytes) {
        throw const FormatException('Invalid GLB selection');
      }
      await RevericPaths.requireNoLinks(base, file.path);
      if (await file.length() != length) {
        throw const FileSystemException('GLB cache size mismatch');
      }
      final bytes = await file.readAsBytes();
      if (bytes.length != length) {
        throw const FileSystemException('Incomplete GLB cache copy');
      }
      _log.info(
        'GLB platform=android stage=copy source=content count=1 bytes=$length',
      );
      // cross_file 的 IO 实现从 path 读取展示名。内容来自内存，不打开这个名称。
      return XFile.fromData(bytes, path: name);
    } on PlatformException catch (error, stack) {
      if (error.code == 'glb_invalid' || error.code == 'glb_too_large') {
        _failure('copy', error, stack);
        Error.throwWithStackTrace(
          const FormatException('Invalid GLB selection'),
          stack,
        );
      }
      rethrow;
    } finally {
      if (await file.exists()) {
        await file.delete();
        _log.info('GLB platform=android stage=cleanup count=1');
      }
    }
  }

  Future<LocalProp?> run({
    Future<XFile?> Function() pick = _pick,
    String? expectedGeometry,
    Directory? support,
  }) async {
    final platform = Platform.operatingSystem;
    var stage = 'pick';
    final String name;
    final Uint8List bytes;
    _log.info('GLB platform=$platform stage=pick status=start');
    try {
      final source = await pick();
      if (source == null) {
        _log.info('GLB platform=$platform stage=pick status=cancelled count=0');
        return null;
      }
      stage = 'read';
      _log.info('GLB platform=$platform stage=read count=1');
      final filename = source.name;
      if (!_validName(filename) || await source.length() > maxLocalGlbBytes) {
        throw const FormatException('Invalid GLB selection');
      }
      name = String.fromCharCodes(
        p.basenameWithoutExtension(filename).trim().runes.take(40),
      ).trim();
      bytes = await source.readAsBytes();
    } catch (error, stack) {
      _failure(stage, error, stack);
      rethrow;
    }
    return _importBytes(
      bytes,
      name,
      support: support,
      expectedGeometry: expectedGeometry,
    );
  }

  /// Agent 建模时导演台可能尚未打开，先初始化解码所需的 GPU 资源。
  Future<LocalProp> importGenerated(
    Uint8List bytes,
    String name, {
    Directory? support,
  }) async {
    await Scene.initializeStaticResources();
    return _importBytes(bytes, name, support: support, generated: true);
  }

  Future<LocalProp> _importBytes(
    Uint8List bytes,
    String name, {
    Directory? support,
    String? expectedGeometry,
    bool generated = false,
  }) async {
    final platform = Platform.operatingSystem;
    var stage = 'decode';
    try {
      _log.info('GLB platform=$platform stage=decode bytes=${bytes.length}');
      if (bytes.length > maxLocalGlbBytes) {
        throw const FormatException('GLB too large');
      }
      final geometry = await compute(_key, bytes);
      if (expectedGeometry != null && expectedGeometry != geometry) {
        throw const LocalPropMismatch();
      }
      final decoded = await decodePropGlb(bytes, local: true);
      final prop = LocalProp(
        geometry: geometry,
        name: name,
        size: decoded.size,
      );
      stage = 'store';
      final dir = DirectorPropLibrary._root(support);
      final digest = geometry.split('.')[2];
      await RevericPaths.requireNoLinks(dir, dir.path);
      await dir.create(recursive: true);
      // 不用另一作品中的建模名称覆盖已有的全局道具名。
      if (generated) {
        final metadata = File(p.join(dir.path, '$digest.json'));
        await RevericPaths.requireNoLinks(dir, metadata.path);
        if (await metadata.exists()) {
          name = (await DirectorPropLibrary._metadata(metadata)).name;
        }
      }
      // 清单最后发布。相同内容重复导入只产生一个条目，也能修复缺失的副本。
      await _publish(dir, '$digest.glb', bytes);
      await _publish(
        dir,
        '$digest.json',
        utf8.encode(jsonEncode({'name': name, 'size': prop.size})),
      );
      if (generated && support == null) {
        DirectorPropLibrary.generatedRevision.value++;
      }
      _log.info('GLB platform=$platform stage=store status=success count=1');
      return prop;
    } catch (error, stack) {
      _failure(stage, error, stack);
      if (stage == 'decode' &&
          error is! FormatException &&
          error is! LocalPropMismatch) {
        Error.throwWithStackTrace(
          const FormatException('Invalid GLB model'),
          stack,
        );
      }
      rethrow;
    }
  }

  Future<void> _publish(Directory root, String name, List<int> bytes) async {
    final target = p.join(root.path, name);
    await RevericPaths.requireNoLinks(root, target);
    final pending = File('$target.${const Uuid().v4()}.pending');
    try {
      await pending.writeAsBytes(bytes, flush: true);
      await pending.rename(target);
    } finally {
      if (await pending.exists()) {
        await pending.delete();
      }
    }
  }
}
