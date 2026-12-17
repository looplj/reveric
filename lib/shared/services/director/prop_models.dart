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
import 'prop_glb.dart';
import 'prop_library.dart';

export 'prop_glb.dart' show validatePropGlb;
export 'prop_library.dart' show LocalPropUnavailable;

class PropModels {
  static final _bundled = <String, Future<Node>>{};
  static final _loading = <String, Future<DecodedProp>>{};
  static final _recent = <String, WeakReference<Node>>{};
  static final _dimensions = Expando<List<double>>();

  static Future<Node> _loadBundled(String path) => _bundled.putIfAbsent(
    path,
    () => rootBundle
        .load(path)
        .then(
          (data) => decodePropGlb(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          ),
        )
        .then((value) => value.model)
        .catchError((Object error, StackTrace stack) {
          _bundled.remove(path);
          Error.throwWithStackTrace(error, stack);
        }),
  );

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

  static Future<Map<String, Node>> load(DirectorDocument document) async {
    final models = <String, Node>{};
    for (final object in document.objects) {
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
    return models;
  }
}
