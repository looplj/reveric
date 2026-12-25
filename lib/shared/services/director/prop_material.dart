// 职责: 加载道具颜色与法线纹理，为缺少 UV 的静态网格补充盒式投影并隔离材质实例。
// 关联文件:
//   lib/shared/services/director/prop_models.dart
//   lib/shared/services/director/background_image.dart
//   lib/shared/services/director/scene_builder.dart
//   lib/shared/widgets/director/prop_content.dart
// 遵循的 Rules: .agents/rules/file-access.md, .agents/rules/performance.md
import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as v;

import '../../logger/app_logger.dart';
import '../../models/director/document.dart';
import 'background_image.dart';

final _log = AppLogger.forModule('DirectorMaterial');

class PropTextureUnavailable implements Exception {
  const PropTextureUnavailable(this.objectId);
  final String objectId;
}

TextureTransform _copyTransform(TextureTransform t) => TextureTransform(
  offset: t.offset.clone(),
  scale: t.scale.clone(),
  rotation: t.rotation,
);

// Node.clone 共享材质。保留 glTF 的金属粗糙度、法线、自发光、遮蔽和透明参数，
// 仅在实例有覆盖项时创建独立材质。
PhysicallyBasedMaterial copyPropMaterial(Material source) {
  final copy =
      PhysicallyBasedMaterial(
          definition: source is PhysicallyBasedMaterial
              ? source.definition
              : null,
        )
        ..doubleSided = source.doubleSided
        ..name = source.name
        ..shadowTransmissionColor = source.shadowTransmissionColor?.clone()
        ..blendState = source.blendState
        ..depthBias = source.depthBias
        ..depthLayer = source.depthLayer
        ..renderOrder = source.renderOrder
        ..blending = source.blending
        ..receivesContactShadows = source.receivesContactShadows
        ..receiveScreenSpaceReflections = source.receiveScreenSpaceReflections;
  if (source is PhysicallyBasedMaterial) {
    // 共享纹理和环境资源，向量和 UV 变换由实例独立持有。逐帧绘制缓存由引擎填充。
    copy
      ..environment = source.environment
      ..vertexColorWeight = source.vertexColorWeight
      ..specularAntiAliasingVariance = source.specularAntiAliasingVariance
      ..specularAntiAliasingThreshold = source.specularAntiAliasingThreshold
      ..baseColorTexture = source.baseColorTexture
      ..baseColorTextureTransform = _copyTransform(
        source.baseColorTextureTransform,
      )
      ..baseColorTextureTexCoord = source.baseColorTextureTexCoord
      ..baseColorFactor = source.baseColorFactor.clone()
      ..metallicRoughnessTexture = source.metallicRoughnessTexture
      ..metallicRoughnessTextureTransform = _copyTransform(
        source.metallicRoughnessTextureTransform,
      )
      ..metallicRoughnessTextureTexCoord =
          source.metallicRoughnessTextureTexCoord
      ..metallicFactor = source.metallicFactor
      ..roughnessFactor = source.roughnessFactor
      ..normalTexture = source.normalTexture
      ..normalTextureTransform = _copyTransform(source.normalTextureTransform)
      ..normalTextureTexCoord = source.normalTextureTexCoord
      ..normalScale = source.normalScale
      ..parallaxScale = source.parallaxScale
      ..parallaxMaxSteps = source.parallaxMaxSteps
      ..parallaxShadowStrength = source.parallaxShadowStrength
      ..parallaxSilhouette = source.parallaxSilhouette
      ..emissiveTexture = source.emissiveTexture
      ..emissiveFactor = source.emissiveFactor.clone()
      ..emissiveStrength = source.emissiveStrength
      ..emissiveTextureTransform = _copyTransform(
        source.emissiveTextureTransform,
      )
      ..emissiveTextureTexCoord = source.emissiveTextureTexCoord
      ..occlusionTexture = source.occlusionTexture
      ..occlusionTextureTransform = _copyTransform(
        source.occlusionTextureTransform,
      )
      ..occlusionTextureTexCoord = source.occlusionTextureTexCoord
      ..occlusionStrength = source.occlusionStrength
      ..lightmapTexture = source.lightmapTexture
      ..lightmapTextureTransform = _copyTransform(
        source.lightmapTextureTransform,
      )
      ..lightmapTextureTexCoord = source.lightmapTextureTexCoord
      ..lightmapIntensity = source.lightmapIntensity
      ..lightmapRgbm = source.lightmapRgbm
      ..alphaMode = source.alphaMode
      ..alphaCutoff = source.alphaCutoff
      ..specularTexture = source.specularTexture
      ..specularTextureTransform = _copyTransform(
        source.specularTextureTransform,
      )
      ..specularTextureTexCoord = source.specularTextureTexCoord
      ..specular = source.specular
      ..specularColorTexture = source.specularColorTexture
      ..specularColorTextureTransform = _copyTransform(
        source.specularColorTextureTransform,
      )
      ..specularColorTextureTexCoord = source.specularColorTextureTexCoord
      ..specularColor = source.specularColor.clone()
      ..ior = source.ior
      ..clearcoatTexture = source.clearcoatTexture
      ..clearcoatTextureTransform = _copyTransform(
        source.clearcoatTextureTransform,
      )
      ..clearcoatTextureTexCoord = source.clearcoatTextureTexCoord
      ..clearcoat = source.clearcoat
      ..clearcoatRoughnessTexture = source.clearcoatRoughnessTexture
      ..clearcoatRoughnessTextureTransform = _copyTransform(
        source.clearcoatRoughnessTextureTransform,
      )
      ..clearcoatRoughnessTextureTexCoord =
          source.clearcoatRoughnessTextureTexCoord
      ..clearcoatRoughness = source.clearcoatRoughness
      ..clearcoatNormalTexture = source.clearcoatNormalTexture
      ..clearcoatNormalTextureTransform = _copyTransform(
        source.clearcoatNormalTextureTransform,
      )
      ..clearcoatNormalTextureTexCoord = source.clearcoatNormalTextureTexCoord
      ..clearcoatNormalScale = source.clearcoatNormalScale.clone()
      ..sheenColorTexture = source.sheenColorTexture
      ..sheenColorTextureTransform = _copyTransform(
        source.sheenColorTextureTransform,
      )
      ..sheenColorTextureTexCoord = source.sheenColorTextureTexCoord
      ..sheenColor = source.sheenColor.clone()
      ..sheenRoughnessTexture = source.sheenRoughnessTexture
      ..sheenRoughnessTextureTransform = _copyTransform(
        source.sheenRoughnessTextureTransform,
      )
      ..sheenRoughnessTextureTexCoord = source.sheenRoughnessTextureTexCoord
      ..sheenRoughness = source.sheenRoughness
      ..transmissionTexture = source.transmissionTexture
      ..transmissionTextureTransform = _copyTransform(
        source.transmissionTextureTransform,
      )
      ..transmissionTextureTexCoord = source.transmissionTextureTexCoord
      ..transmission = source.transmission
      ..diffuseTransmissionTexture = source.diffuseTransmissionTexture
      ..diffuseTransmissionTextureTransform = _copyTransform(
        source.diffuseTransmissionTextureTransform,
      )
      ..diffuseTransmissionTextureTexCoord =
          source.diffuseTransmissionTextureTexCoord
      ..diffuseTransmission = source.diffuseTransmission
      ..diffuseTransmissionColorTexture = source.diffuseTransmissionColorTexture
      ..diffuseTransmissionColorTextureTransform = _copyTransform(
        source.diffuseTransmissionColorTextureTransform,
      )
      ..diffuseTransmissionColorTextureTexCoord =
          source.diffuseTransmissionColorTextureTexCoord
      ..diffuseTransmissionColor = source.diffuseTransmissionColor.clone()
      ..thicknessTexture = source.thicknessTexture
      ..thicknessTextureTransform = _copyTransform(
        source.thicknessTextureTransform,
      )
      ..thicknessTextureTexCoord = source.thicknessTextureTexCoord
      ..thickness = source.thickness
      ..attenuationDistance = source.attenuationDistance
      ..attenuationColor = source.attenuationColor.clone()
      ..dispersion = source.dispersion
      ..iridescenceTexture = source.iridescenceTexture
      ..iridescenceTextureTransform = _copyTransform(
        source.iridescenceTextureTransform,
      )
      ..iridescenceTextureTexCoord = source.iridescenceTextureTexCoord
      ..iridescence = source.iridescence
      ..iridescenceIor = source.iridescenceIor
      ..iridescenceThicknessTexture = source.iridescenceThicknessTexture
      ..iridescenceThicknessTextureTransform = _copyTransform(
        source.iridescenceThicknessTextureTransform,
      )
      ..iridescenceThicknessTextureTexCoord =
          source.iridescenceThicknessTextureTexCoord
      ..iridescenceThicknessMinimum = source.iridescenceThicknessMinimum
      ..iridescenceThicknessMaximum = source.iridescenceThicknessMaximum
      ..anisotropyTexture = source.anisotropyTexture
      ..anisotropyTextureTransform = _copyTransform(
        source.anisotropyTextureTransform,
      )
      ..anisotropyTextureTexCoord = source.anisotropyTextureTexCoord
      ..anisotropy = source.anisotropy
      ..anisotropyRotation = source.anisotropyRotation;
  } else if (source is UnlitMaterial) {
    copy
      ..baseColorFactor = source.baseColorFactor.clone()
      ..baseColorTexture = source.baseColorTexture
      ..baseColorTextureTexCoord = source.baseColorTextureTexCoord
      ..baseColorTextureTransform = _copyTransform(
        source.baseColorTextureTransform,
      )
      ..vertexColorWeight = source.vertexColorWeight
      ..alphaMode = source.alphaMode
      ..alphaCutoff = source.alphaCutoff
      ..metallicFactor = 0;
  }
  return copy;
}

/// 按三角形主法向投影，拆开跨投影面的共享顶点，保留原始平滑法线和第二套 UV。
MeshData? _project(MeshData mesh) {
  final original = mesh.texCoords;
  if (original != null && original.length >= 2) {
    for (var i = 2; i < original.length; i += 2) {
      if (original[i] != original[0] || original[i + 1] != original[1]) {
        return null;
      }
    }
  }
  final flat = mesh.unweld(keepVertexNormals: true);
  final xyz = flat.positions;
  final uv = Float32List(flat.vertexCount * 2);
  final low = List.filled(3, double.infinity);
  final high = List.filled(3, double.negativeInfinity);
  for (var i = 0; i < xyz.length; i++) {
    final axis = i % 3;
    if (xyz[i] < low[axis]) {
      low[axis] = xyz[i];
    }
    if (xyz[i] > high[axis]) {
      high[axis] = xyz[i];
    }
  }
  double value(int i, int axis) {
    final size = high[axis] - low[axis];
    return size == 0 ? 0 : (xyz[i + axis] - low[axis]) / size;
  }

  for (var i = 0; i < xyz.length; i += 9) {
    final ax = xyz[i + 3] - xyz[i],
        ay = xyz[i + 4] - xyz[i + 1],
        az = xyz[i + 5] - xyz[i + 2];
    final bx = xyz[i + 6] - xyz[i],
        by = xyz[i + 7] - xyz[i + 1],
        bz = xyz[i + 8] - xyz[i + 2];
    final x = ay * bz - az * by, y = az * bx - ax * bz, z = ax * by - ay * bx;
    final side = x.abs() > z.abs() && x.abs() > y.abs();
    final top = !side && y.abs() > z.abs();
    for (var j = i; j < i + 9; j += 3) {
      final u = value(j, side ? 2 : 0);
      final v = value(j, top ? 2 : 1);
      final index = j ~/ 3 * 2;
      uv[index] = (side ? x > 0 : !top && z < 0) ? 1 - u : u;
      uv[index + 1] = top && y > 0 ? v : 1 - v;
    }
  }
  return MeshData(
    positions: xyz,
    vertexCount: flat.vertexCount,
    normals: flat.normals,
    colors: flat.colors,
    texCoords: uv,
    texCoords1: flat.texCoords1,
  );
}

class PropMaterials {
  static final _textures =
      <(String, TextureContent), WeakReference<Texture2D>>{};
  static final _loading = <(String, TextureContent), Future<Texture2D>>{};
  static final _projected = Expando<WeakReference<Geometry>>();
  static final _projecting = <Geometry, Future<Geometry>>{};

  static String key(Json object) {
    final geometry = object['geometry_key'] as String;
    final material = object['material'];
    final base = material?['base_color_map'], normal = material?['normal_map'];
    if (base == null && normal == null) {
      return geometry;
    }
    return '$geometry:$base:$normal';
  }

  static Future<Texture2D> _load(
    String digest,
    TextureContent content,
    BackgroundImageOrchestrator? images,
  ) async {
    Future<Texture2D> upload() async {
      final image = await (images ?? BackgroundImageOrchestrator()).load(
        digest,
      );
      try {
        return await Texture2D.fromImage(image, content: content);
      } finally {
        image.dispose();
      }
    }

    if (images != null) {
      return upload();
    }
    final slot = (digest, content);
    final cached = _textures[slot]?.target;
    if (cached != null) {
      return cached;
    }
    return _loading.putIfAbsent(
      slot,
      () => upload()
          .then((tex) {
            _textures.removeWhere((_, ref) => ref.target == null);
            _textures[slot] = WeakReference(tex);
            return tex;
          })
          .whenComplete(() {
            _loading.remove(slot);
          }),
    );
  }

  static Future<Geometry> _mappedGeometry(Geometry original) async {
    final cached = _projected[original]?.target;
    if (cached != null) {
      return cached;
    }
    return _projecting.putIfAbsent(
      original,
      () =>
          Future<Geometry>.sync(() async {
            final data = original.extractMeshData();
            final mapped = data.vertexCount > 4096
                ? await compute(_project, data)
                : _project(data);
            final result = mapped == null
                ? original
                : MeshGeometry.fromMeshData(mapped);
            _projected[original] = WeakReference(result);
            return result;
          }).whenComplete(() {
            _projecting.remove(original);
          }),
    );
  }

  static Future<Node> textured(
    Node original,
    Json object,
    BackgroundImageOrchestrator? images,
  ) async {
    final material = object['material'] as Map;
    try {
      final base = material['base_color_map'] as String?;
      final normal = material['normal_map'] as String?;
      final color = base == null
          ? null
          : await _load(base, TextureContent.color, images);
      final surface = normal == null
          ? null
          : await _load(normal, TextureContent.normal, images);
      final instance = original.clone();
      for (final node in instance.meshNodes) {
        for (final p in node.mesh!.primitives) {
          p.geometry = await _mappedGeometry(p.geometry);
          final copy = copyPropMaterial(p.material);
          if (color != null) {
            copy
              ..baseColorTexture = color
              ..baseColorTextureTexCoord = 0
              ..baseColorTextureTransform = TextureTransform()
              ..baseColorFactor = v.Vector4.all(1)
              ..vertexColorWeight = 0;
          }
          if (surface != null) {
            copy
              ..normalTexture = surface
              ..normalTextureTexCoord = 0
              ..normalTextureTransform = TextureTransform()
              ..normalScale = 1;
          }
          p.material = copy;
        }
      }
      return instance;
    } catch (error, stack) {
      _log.error(
        'prop texture load failed',
        error: error.runtimeType,
        stackTrace: stack,
      );
      Error.throwWithStackTrace(PropTextureUnavailable(object['id']), stack);
    }
  }
}
