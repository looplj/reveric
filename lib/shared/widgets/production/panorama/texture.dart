// 职责: 按素材版本和受控文件路径共享原尺寸全景纹理，在最后一个租约释放时销毁图像。
// 关联文件:
//   lib/shared/widgets/production/panorama/viewer.dart
//   lib/shared/widgets/production/panorama/capture.dart
import 'dart:ui' as ui;
import '../../../models/work_ref.dart';

typedef _TextureKey = (String, AssetResourceRef?);

class PanoramaTexture {
  PanoramaTexture._(this._key, this.image);
  final _TextureKey _key;
  String get path => _key.$1;
  final ui.Image image;
  bool _released = false;
  void dispose() {
    if (!_released) {
      _released = true;
      PanoramaTextures._release(_key);
    }
  }
}

class _Entry {
  _Entry(this.image);
  final Future<ui.Image> image;
  int references = 0;
}

class PanoramaTextures {
  static final _entries = <_TextureKey, _Entry>{};
  static int get activePaths => _entries.length;
  static Future<PanoramaTexture> acquire(
    String path, {
    AssetResourceRef? resource,
  }) async {
    final key = (path, resource);
    final entry = _entries.putIfAbsent(key, () => _Entry(_decode(path)));
    entry.references++;
    try {
      return PanoramaTexture._(key, await entry.image);
    } catch (_) {
      _release(key);
      rethrow;
    }
  }

  static void _release(_TextureKey key) {
    final entry = _entries[key];
    if (entry == null) {
      return;
    }
    if (--entry.references == 0) {
      _entries.remove(key);
      entry.image.then(
        (image) => image.dispose(),
        onError: (Object _, StackTrace _) {},
      );
    }
  }

  static Future<ui.Image> _decode(String path) async {
    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        final codec = await descriptor.instantiateCodec();
        try {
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
}

class PanoramaShader {
  static Future<ui.FragmentProgram>? _program;
  static Future<ui.FragmentProgram> program() =>
      _program ??= ui.FragmentProgram.fromAsset('shaders/equirect_view.frag');
}
