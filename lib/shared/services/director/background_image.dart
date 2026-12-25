// 职责: 按内容摘要导入、校验和读取导演台本机背景图与道具贴图。
// 关联文件:
//   lib/shared/models/director/background_image.dart
//   lib/shared/services/director/renderer.dart
//   lib/shared/widgets/director/panels/background_image.dart
// 遵循的 Rules: .agents/rules/file-access.md
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../logger/app_logger.dart';
import '../../models/director/background_image.dart';
import '../../utils/storage_paths.dart';

final _log = AppLogger.forModule('DirectorBackground');
const _maxBytes = 32 * 1024 * 1024;
String _digest(Uint8List bytes) => sha256.convert(bytes).toString();

Future<ui.Image> _decode(Uint8List bytes) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final w = descriptor.width, h = descriptor.height;
      if (w * h > 64000000 || w < 1 || h < 1) {
        throw const FormatException('Invalid background image size');
      }
      final codec = await descriptor.instantiateCodec(
        targetWidth: w >= h && w > 2560 ? 2560 : null,
        targetHeight: h > w && h > 2560 ? 2560 : null,
      );
      try {
        if (codec.frameCount != 1) {
          throw const FormatException('Static backgrounds only');
        }
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

class BackgroundImageOrchestrator {
  BackgroundImageOrchestrator({Directory? support})
    : _root = Directory(
        p.join(
          support?.path ?? RevericPaths.supportRoot,
          'director_backgrounds',
        ),
      );

  final Directory _root;
  // 同一张图在本机补回后，已打开的预览也要重新加载。
  static final revision = ValueNotifier(0);

  static Future<XFile?> _pick() => openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'PNG, JPEG, WebP',
        extensions: ['png', 'jpg', 'jpeg', 'webp'],
        mimeTypes: ['image/png', 'image/jpeg', 'image/webp'],
        uniformTypeIdentifiers: [
          'public.png',
          'public.jpeg',
          'org.webmproject.webp',
        ],
      ),
    ],
  );

  Future<String?> importImage({Future<XFile?> Function() pick = _pick}) async {
    final platform = Platform.operatingSystem;
    var stage = 'pick';
    _log.info('background platform=$platform stage=pick start');
    try {
      final source = await pick();
      _log.info(
        'background platform=$platform stage=pick count=${source == null ? 0 : 1}',
      );
      if (source == null) {
        return null;
      }
      stage = 'read';
      final length = await source.length();
      if (length <= 0 || length > _maxBytes) {
        throw const FormatException('Invalid background size');
      }
      final bytes = await source.readAsBytes();
      if (bytes.length != length) {
        throw const FileSystemException('Incomplete image');
      }
      _log.info('background platform=$platform stage=read bytes=$length');
      stage = 'decode';
      (await _decode(bytes)).dispose();
      final key = await compute(_digest, bytes);
      stage = 'store';
      final dest = File(p.join(_root.path, key));
      await RevericPaths.requireNoLinks(_root, dest.path);
      await _root.create(recursive: true);
      final temp = File('${dest.path}.${const Uuid().v4()}.pending');
      try {
        await temp.writeAsBytes(bytes, flush: true);
        await temp.rename(dest.path);
      } finally {
        if (await temp.exists()) {
          await temp.delete();
        }
      }
      revision.value++;
      _log.info('background platform=$platform stage=store success count=1');
      return key;
    } catch (error, stack) {
      _log.error(
        'background platform=$platform stage=$stage failed',
        error: error.runtimeType,
        stackTrace: stack,
      );
      rethrow;
    }
  }

  /// 只接收宿主已验证归属和路径的本地图片素材。
  Future<String> importTexture(File asset) async {
    final key = await importImage(pick: () async => XFile(asset.path));
    if (key == null) {
      throw StateError('Texture import returned no digest');
    }
    return key;
  }

  Future<void> verify(String key) async {
    await _read(key);
  }

  Future<ui.Image> load(String key) async => _decode(await _read(key));

  Future<Uint8List> _read(String key) async {
    validateBackgroundImage(key, 'world.background_image');
    final file = File(p.join(_root.path, key));
    try {
      await RevericPaths.requireNoLinks(_root, file.path);
      if (await file.length() > _maxBytes) {
        throw const FormatException('Background too large');
      }
      final bytes = await file.readAsBytes();
      if (await compute(_digest, bytes) != key) {
        throw const FormatException('Background digest mismatch');
      }
      return bytes;
    } catch (error, stack) {
      _log.error(
        'background platform=${Platform.operatingSystem} stage=load failed',
        error: error.runtimeType,
        stackTrace: stack,
      );
      rethrow;
    }
  }
}
