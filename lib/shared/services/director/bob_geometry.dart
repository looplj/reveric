// 职责: 按导演台已采样的可见节点、网格和材质输出 Bob 离线渲染几何。
// 关联文件:
//   lib/shared/services/director/scene_builder.dart
//   lib/shared/services/director/bob_skin.dart
//   lib/shared/services/director/prop_material.dart
//   test/shared/director/bob_geometry_test.dart
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_scene/scene.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:vector_math/vector_math.dart' as v;

import 'bob_runner.dart';
import 'bob_skin.dart';
import 'prop_material.dart';

const _tooLarge = BobException(
  'resource_exhausted',
  'Offline scene exceeds the geometry or texture budget.',
);
const _invalid = BobException(
  'unsupported',
  'Invalid or unsupported offline mesh.',
);

void _check(bool Function() cancelled) {
  if (cancelled()) {
    throw const BobException('cancelled', 'Offline geometry export cancelled.');
  }
}

// 不把 Node、材质或 GPU 资源送入 isolate。限制每批快照大小，避免大型布景一次复制多份。
typedef _Part = ({
  MeshData mesh,
  v.Matrix4 transform,
  int uvSet,
  TextureTransform uvTransform,
  int id,
  String directory,
});

/// 一个冻结场景只回读一次相同贴图。几何逐帧重写，以反映机位、姿态和可见性。
class BobGeometryWriter {
  BobGeometryWriter(this.directory, this.cancelled);
  final Directory directory;
  final bool Function() cancelled;
  late final _textures = _Textures(directory, cancelled);

  Future<String> write(Node root, {required v.Matrix4 worldToBob}) async {
    final source = StringBuffer();
    final batch = <_Part>[];
    var parts = 0, total = 0, pending = 0;
    Future<void> flush() async {
      if (batch.isNotEmpty) {
        _check(cancelled);
        await compute(_writeParts, batch);
        batch.clear();
        pending = 0;
      }
    }

    // 遍历当前节点树，包含已选 LOD、地形、行人及地面。仅遍历对象表会漏掉布景。
    final stack = [root];
    while (stack.isNotEmpty) {
      _check(cancelled);
      final node = stack.removeLast();
      if (!node.visible) {
        continue;
      }
      stack.addAll(node.children.reversed);
      for (final primitive
          in node.mesh?.primitives ?? const <MeshPrimitive>[]) {
        if (!primitive.visible) {
          continue;
        }
        final geometry = primitive.geometry;
        final MeshData mesh;
        final transform = worldToBob.clone();
        if (geometry is SkinnedGeometry) {
          final skin = node.skin;
          if (skin == null) {
            throw _invalid;
          }
          mesh = bakeBobSkin(geometry, skin);
        } else {
          if (!geometry.isReadable) {
            throw _invalid;
          }
          mesh = geometry.extractMeshData();
          transform.multiply(node.globalTransform);
        }
        final count = mesh.indices?.length ?? mesh.vertexCount;
        if (count == 0) {
          continue;
        }
        if (mesh.triangleCount == 0 || count % 3 != 0) {
          throw _invalid;
        }
        final cost = mesh.vertexCount + count;
        total += cost;
        pending += cost;
        if (parts >= 8192 || total > 16000000) {
          throw _tooLarge;
        }
        final material = primitive.material;
        if (material is! PhysicallyBasedMaterial &&
            material is! UnlitMaterial) {
          throw const BobException(
            'unsupported',
            'Unsupported offline material.',
          );
        }
        final surface = material is PhysicallyBasedMaterial
            ? material
            : copyPropMaterial(material);
        final maps = await _textures.material(surface, mesh.colors);
        final id = parts++;
        // 文件名和变量都由本次遍历生成，不采用 GLB 名称、用户路径或对象 ID。
        source.writeln('g$id = load("g$id.obj") | ${maps.pipe}');
        batch.add((
          mesh: mesh,
          transform: transform,
          uvSet: maps.set,
          uvTransform: maps.uv,
          id: id,
          directory: directory.path,
        ));
        if (pending >= 160000 || batch.length >= 96) {
          await flush();
        }
      }
    }
    await flush();
    _check(cancelled);
    return source.toString();
  }
}

String _number(double n) {
  if (!n.isFinite) {
    throw _invalid;
  }
  return n == 0 ? '0' : n.toString();
}

void _writeParts(List<_Part> parts) {
  for (final part in parts) {
    final mesh = part.mesh;
    final uv = part.uvSet == 1 ? mesh.texCoords1 : mesh.texCoords;
    if (part.uvSet >= 0 && uv == null) {
      throw const BobException('unsupported', 'Missing texture coordinates.');
    }
    final matrix = part.transform;
    final determinant = matrix.determinant();
    if (!determinant.isFinite || determinant == 0) {
      throw _invalid;
    }
    // 导入的 glTF 和导演台原生三角形均为逆时针，镜像变换后需反转绕序。
    final reversed = determinant < 0;
    final normals = mesh.normals;
    final normalMatrix = v.Matrix3.zero()..copyNormalMatrix(matrix);
    final point = v.Vector3.zero();
    final t = part.uvTransform;
    final cos = math.cos(t.rotation), sin = math.sin(t.rotation);
    final buffer = StringBuffer();
    final file = File(
      p.join(part.directory, 'g${part.id}.obj'),
    ).openSync(mode: FileMode.write);
    void drain() {
      file.writeStringSync(buffer.toString());
      buffer.clear();
    }

    try {
      for (var i = 0; i < mesh.vertexCount; i++) {
        final j = i * 3, xyz = mesh.positions;
        point.setValues(xyz[j], xyz[j + 1], xyz[j + 2]);
        matrix.transform3(point);
        buffer.writeln(
          'v ${_number(point.x)} ${_number(point.y)} ${_number(point.z)}',
        );
        if (normals != null) {
          point.setValues(normals[j], normals[j + 1], normals[j + 2]);
          normalMatrix.transform(point).normalize();
          buffer.writeln(
            'vn ${_number(point.x)} ${_number(point.y)} ${_number(point.z)}',
          );
        }
        if (uv != null) {
          final (u, v) = transformBobUv(
            uv[i * 2],
            uv[i * 2 + 1],
            t,
            cos: cos,
            sin: sin,
          );
          // glTF 的纹理原点在左上，OBJ 从左下开始。
          buffer.writeln('vt ${_number(u)} ${_number(1 - v)}');
        }
        if (buffer.length >= 65536) {
          drain();
        }
      }
      String index(int offset) {
        final n = (mesh.indices?[offset] ?? offset) + 1;
        if (n <= 0 || n > mesh.vertexCount) {
          throw _invalid;
        }
        if (normals == null) {
          return uv == null ? '$n' : '$n/$n';
        }
        return uv == null ? '$n//$n' : '$n/$n/$n';
      }

      for (var i = 0; i < mesh.triangleCount * 3; i += 3) {
        buffer.writeln(
          'f ${index(i)} ${index(i + (reversed ? 2 : 1))} ${index(i + (reversed ? 1 : 2))}',
        );
        if (buffer.length >= 65536) {
          drain();
        }
      }
      drain();
    } finally {
      file.closeSync();
    }
  }
}

String _rgb(v.Vector4 color) {
  String channel(double value) {
    if (!value.isFinite) {
      throw _invalid;
    }
    final c = value.clamp(0.0, 1.0);
    return _number(
      c <= .0031308 ? 12.92 * c : 1.055 * math.pow(c, 1 / 2.4) - .055,
    );
  }

  return '(${channel(color.x)},${channel(color.y)},${channel(color.z)})';
}

class _Textures {
  _Textures(this.directory, this.cancelled);
  final Directory directory;
  final bool Function() cancelled;
  final _files = <(TextureSource, double?), (String, double)>{};
  int _pixels = 0;

  Future<(String, double)> _write(
    TextureSource source, {
    double? roughness,
  }) async {
    final key = (source, roughness);
    final cached = _files[key];
    if (cached != null) {
      return cached;
    }
    _check(cancelled);
    final gpu = source.sampledTexture;
    if (gpu == null) {
      throw const BobException(
        'unsupported',
        'Offline texture is unavailable.',
      );
    }
    final count = gpu.width * gpu.height;
    _pixels += count;
    if (count > 16777216 || _pixels > 67108864 || _files.length >= 512) {
      throw _tooLarge;
    }
    final image = gpu.asHostImage() as ui.Image;
    try {
      // 上传时保留了非预乘 RGBA，直接读取原始通道可避免 PNG 导出时重复反预乘。
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bytes == null) {
        throw const BobException(
          'unsupported',
          'Offline texture readback failed.',
        );
      }
      _check(cancelled);
      final name = 't${_files.length}.png';
      final (png, metallic) = await compute(encodeBobMap, (
        width: image.width,
        height: image.height,
        bytes: Uint8List.sublistView(bytes),
        roughness: roughness,
      ));
      _check(cancelled);
      await File(p.join(directory.path, name)).writeAsBytes(png);
      return _files[key] = (name, metallic);
    } finally {
      image.dispose();
    }
  }

  Future<({int set, TextureTransform uv, String pipe})> material(
    PhysicallyBasedMaterial m,
    Float32List? colors,
  ) async {
    final base = m.baseColorFactor.clone();
    // OBJ 不支持 glTF 的 COLOR_0。只有同色顶点能无损合并到材质因子。
    if (colors != null && m.vertexColorWeight != 0) {
      final channels = m.alphaMode == AlphaMode.opaque ? 3 : 4;
      for (var i = 4; i < colors.length; i += 4) {
        for (var c = 0; c < channels; c++) {
          if (colors[i + c] != colors[c]) {
            throw const BobException(
              'unsupported',
              'Offline rendering requires uniform vertex colors per primitive.',
            );
          }
        }
      }
      for (var c = 0; c < channels; c++) {
        base[c] *= 1 + (colors[c] - 1) * m.vertexColorWeight;
      }
    }
    final args = <String>[
      'color=${_rgb(base)}',
      'roughness=${_number(m.roughnessFactor)}',
      'round=0',
    ];
    if (m.alphaMode != AlphaMode.opaque) {
      args.add('alpha=${_number(base.a)}');
    }
    final e = m.emissiveFactor;
    if (e.x != 0 || e.y != 0 || e.z != 0) {
      args.add('emissive=${_rgb(e)},emission=${_number(m.emissiveStrength)}');
    }
    if (m.transmission > 0) {
      args.add('transmission=${_number(m.transmission)},ior=${_number(m.ior)}');
    }
    if (m.clearcoat > 0) {
      args.add('clearcoat=${_number(m.clearcoat)}');
    }
    var set = -1;
    var uv = TextureTransform();
    void mapping(int channel, TextureTransform transform) {
      // OBJ 每个面角只有一套 UV，不能把法线图错误地套到另一组坐标。
      if (channel < 0 ||
          channel > 1 ||
          (set >= 0 &&
              (set != channel ||
                  uv.scale != transform.scale ||
                  uv.offset != transform.offset ||
                  uv.rotation != transform.rotation))) {
        throw const BobException(
          'unsupported',
          'Offline texture maps require a shared UV set and transform.',
        );
      }
      set = channel;
      uv = transform;
    }

    if (m.baseColorTexture case final texture?) {
      mapping(m.baseColorTextureTexCoord, m.baseColorTextureTransform);
      args.add('texture="${(await _write(texture)).$1}"');
    }
    if (m.normalTexture case final texture?) {
      mapping(m.normalTextureTexCoord, m.normalTextureTransform);
      args.add(
        'normal_tex="${(await _write(texture)).$1}",bump=${_number(m.normalScale)}',
      );
    }
    var metal = m.metallicFactor;
    if (m.metallicRoughnessTexture case final texture?) {
      mapping(
        m.metallicRoughnessTextureTexCoord,
        m.metallicRoughnessTextureTransform,
      );
      final (name, mean) = await _write(texture, roughness: m.roughnessFactor);
      args.add('rough_tex="$name"');
      metal *= mean;
    }
    args.add('metallic=${_number(metal)}');
    return (set: set, uv: uv, pipe: 'mat("pbr",${args.join(',')})');
  }
}

@visibleForTesting
(double, double) transformBobUv(
  double u,
  double v,
  TextureTransform t, {
  double? cos,
  double? sin,
}) {
  final c = cos ?? math.cos(t.rotation);
  final s = sin ?? math.sin(t.rotation);
  final x = u * t.scale.x;
  final y = v * t.scale.y;
  // 与 glTF KHR_texture_transform 及 scene3d ApplyMaterialUvTransform 一致。
  return (x * c + y * s + t.offset.x, -x * s + y * c + t.offset.y);
}

@visibleForTesting
(Uint8List, double) encodeBobMap(
  ({int width, int height, Uint8List bytes, double? roughness}) data,
) {
  final pixels = data.bytes;
  var metal = 1.0;
  if (data.roughness case final factor?) {
    // glTF G 为粗糙度、B 为金属度。Bob 只有标量金属度，按贴图均值调制。
    var sum = 0;
    for (var i = 0; i < pixels.length; i += 4) {
      sum += pixels[i + 2];
      final rough = (pixels[i + 1] * factor).round().clamp(0, 255);
      pixels[i] = pixels[i + 1] = pixels[i + 2] = rough;
      pixels[i + 3] = 255;
    }
    metal = sum / (data.width * data.height * 255);
  }
  final image = img.Image.fromBytes(
    width: data.width,
    height: data.height,
    bytes: pixels.buffer,
    bytesOffset: pixels.offsetInBytes,
    numChannels: 4,
  );
  return (img.encodePng(image, level: 2), metal);
}
