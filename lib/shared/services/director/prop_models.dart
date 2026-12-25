// 职责: 合并内置与本机 GLB 的模板加载请求，供视口、预览和导出克隆。
// 关联文件:
//   lib/shared/services/director/scene_builder.dart
//   lib/shared/services/director/prop_glb.dart
//   lib/shared/services/director/prop_library.dart
//   lib/shared/models/director/document.dart
import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart';

import '../../models/director/document.dart';
import '../../models/director/presets.dart';
import 'background_image.dart';
import 'prop_material.dart';
import 'prop_glb.dart';
import 'prop_library.dart';

export 'prop_material.dart' show PropMaterials, PropTextureUnavailable;
export 'prop_glb.dart' show validatePropGlb;
export 'prop_library.dart' show LocalPropUnavailable;

class PropModels {
  static const _maxBundledCache = 64;
  static final _bundledCache = <String, Node>{};
  static final _bundledLoading = <String, Future<Node>>{};
  static final _loading = <String, Future<DecodedProp>>{};
  static final _recent = <String, WeakReference<Node>>{};
  static final _variants = <String, WeakReference<Node>>{};
  static final _dimensions = Expando<List<double>>();

  static Node? _getBundled(String path) {
    final cached = _bundledCache.remove(path);
    if (cached != null) {
      _bundledCache[path] = cached;
    }
    return cached;
  }

  static void _putBundled(String path, Node model) {
    _bundledCache.remove(path);
    _bundledCache[path] = model;
    while (_bundledCache.length > _maxBundledCache) {
      _bundledCache.remove(_bundledCache.keys.first);
    }
  }

  static Future<Node> _loadBundled(String path) {
    final cached = _getBundled(path);
    if (cached != null) {
      return Future.value(cached);
    }
    return _bundledLoading.putIfAbsent(
      path,
      () => rootBundle
          .load(path)
          .then(
            (data) => decodePropGlb(
              data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            ),
          )
          .then((value) {
            _putBundled(path, value.model);
            return value.model;
          })
          .whenComplete(() {
            _bundledLoading.remove(path);
          }),
    );
  }

  // 本机素材数量和复杂度不定。只在使用中的视口之间共享模板，不永久持有 GPU 资源。
  static Future<Node> _loadLocal(String key) async {
    final existing = _recent[key]?.target;
    if (existing != null) {
      return existing;
    }
    final decoded = await _loading.putIfAbsent(
      key,
      () => DirectorPropLibrary.load(key).whenComplete(() {
        _loading.remove(key);
      }),
    );
    _dimensions[decoded.model] = decoded.size;
    _recent.removeWhere((_, ref) => ref.target == null);
    _recent[key] = WeakReference(decoded.model);
    return decoded.model;
  }

  /// 同一个模型的尺寸只测量一次，但每个引用它的对象都要单独核对。
  static void validateLocalSize(Json object, List<num> measured) {
    final expected = (object['local_size_m'] as List).cast<num>();
    if (!LocalProp.sameSize(measured, expected)) {
      throw LocalPropUnavailable(
        object['geometry_key'] as String,
        sizeMismatch: true,
        objectId: object['id'] as String,
      );
    }
  }

  /// 全部道具模板已在内存中且尺寸一致时同步返回，避免增删道具触发加载闪烁或视口重建。
  static Map<String, Node>? tryCached(DirectorDocument document) {
    final objects = document.objects;
    final models = <String, Node>{};
    final touchedPaths = <String>[];
    for (final object in objects) {
      if (object['kind'] != 'prop') {
        continue;
      }
      final geometry = object['geometry_key'] as String;
      if (object['local_size_m'] is List) {
        final model = models[geometry] ?? _recent[geometry]?.target;
        if (model == null) {
          return null;
        }
        final measured = _dimensions[model];
        final expected = (object['local_size_m'] as List).cast<num>();
        if (measured == null || !LocalProp.sameSize(measured, expected)) {
          return null;
        }
        models[geometry] = model;
        continue;
      }
      if (!models.containsKey(geometry)) {
        final prop = propByGeometry(geometry)!;
        final model = _bundledCache[prop.asset];
        if (model == null) {
          return null;
        }
        models[geometry] = model;
        touchedPaths.add(prop.asset);
        if (prop.lodTriangles > 0) {
          final lodPath = '${prop.asset}.lod';
          final lod = _bundledCache[lodPath];
          if (lod == null) {
            return null;
          }
          models['$geometry.lod'] = lod;
          touchedPaths.add(lodPath);
        }
      }
    }
    for (final object in objects) {
      final geometry = object['geometry_key'];
      final key = PropMaterials.key(object);
      if (key == geometry || models.containsKey(key)) {
        continue;
      }
      for (final suffix in [
        '',
        if (models.containsKey('$geometry.lod')) '.lod',
      ]) {
        final variant = _variants['$key$suffix']?.target;
        if (variant == null) {
          return null;
        }
        models['$key$suffix'] = variant;
      }
    }
    for (final path in touchedPaths) {
      _getBundled(path);
    }
    return models;
  }

  static Future<Map<String, Node>> load(
    DirectorDocument document, {
    BackgroundImageOrchestrator? images,
  }) async {
    final objects = document.objects;
    final models = <String, Node>{};
    for (final object in objects) {
      if (object['kind'] != 'prop') {
        continue;
      }
      final geometry = object['geometry_key'] as String;
      if (object['local_size_m'] is List) {
        final model = models[geometry] ??= await _loadLocal(geometry);
        validateLocalSize(object, _dimensions[model]!);
        continue;
      }
      if (!models.containsKey(geometry)) {
        final prop = propByGeometry(geometry)!;
        models[geometry] = await _loadBundled(prop.asset);
        if (prop.lodTriangles > 0) {
          models['$geometry.lod'] = await _loadBundled('${prop.asset}.lod');
        }
      }
    }
    // 原模板始终以 geometry_key 保存，独立的贴图版本只随使用它的视口存活。
    _variants.removeWhere((_, ref) => ref.target == null);
    for (final object in objects) {
      final geometry = object['geometry_key'];
      final key = PropMaterials.key(object);
      if (key == geometry || models.containsKey(key)) {
        continue;
      }
      for (final suffix in [
        '',
        if (models.containsKey('$geometry.lod')) '.lod',
      ]) {
        final slot = '$key$suffix';
        final cached = images == null ? _variants[slot]?.target : null;
        final variant =
            cached ??
            await PropMaterials.textured(
              models['$geometry$suffix']!,
              object,
              images,
            );
        models[slot] = variant;
        if (images == null) {
          _variants[slot] = WeakReference(variant);
        }
      }
    }
    return models;
  }
}
