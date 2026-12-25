// 职责: 验证并加载静态 GLB，按实际场景变换测量本机道具并将底面居中。
// 关联文件:
//   lib/shared/services/director/prop_models.dart
//   lib/shared/services/director/prop_library.dart
//   lib/shared/models/director/local_prop.dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as v;

import '../../models/director/local_prop.dart';
import 'model_lights.dart';

const maxLocalGlbBytes = 32 * 1024 * 1024;

typedef DecodedProp = ({Node model, List<double> size});

Future<DecodedProp> decodePropGlb(Uint8List bytes, {bool local = false}) async {
  final gltf = _validate(bytes, local);
  final model = await Node.fromGlbBytes(
    bytes,
    maxTextureSize: 2048,
    // 导入器对损坏纹理默认使用占位色，不能把不完整的用户模型写入素材库；
    // 忽略可选 glTF 扩展声明提醒，仅拦截真正缺失或损坏的资源。
    onWarning: local
        ? (warning) {
            if (warning.message.startsWith('glTF uses ')) {
              return;
            }
            throw const FormatException('Unsupported GLB resource');
          }
        : null,
  );
  if (gltf['asset']?['generator'] == 'bob' &&
      gltf['extensions']?['KHR_lights_punctual'] != null) {
    for (final light in ModelLight.collect(model)) {
      light.restoreBobIntensity();
    }
  }
  if (!local) {
    return (model: model, size: const <double>[]);
  }

  final low = v.Vector3.all(double.infinity);
  final high = v.Vector3.all(double.negativeInfinity);
  final point = v.Vector3.zero();
  for (final node in model.meshNodes) {
    final transform = node.globalTransform;
    for (final primitive in node.mesh!.primitives) {
      final geometry = primitive.geometry;
      if (geometry is! UnskinnedGeometry || !geometry.isReadable) {
        throw StateError('unsupported_prop_geometry');
      }
      final mesh = geometry.extractMeshData();
      final indices = mesh.indices;
      final count = indices?.length ?? mesh.vertexCount;
      if (count == 0 || count % 3 != 0) {
        throw StateError('unsupported_prop_geometry');
      }
      // 未引用的顶点不计入工程尺寸。同一网格挂在不同节点时仍要分别应用各自的变换。
      final measured = indices == null ? null : Uint8List(mesh.vertexCount);
      for (var i = 0; i < count; i++) {
        final index = indices?[i] ?? i;
        if (measured != null) {
          if (measured[index] != 0) {
            continue;
          }
          measured[index] = 1;
        }
        final offset = index * 3;
        point.setValues(
          mesh.positions[offset],
          mesh.positions[offset + 1],
          mesh.positions[offset + 2],
        );
        transform.transform3(point);
        if (point.isNaN || point.isInfinite) {
          throw const FormatException('Invalid GLB vertex');
        }
        v.Vector3.min(low, point, low);
        v.Vector3.max(high, point, high);
      }
    }
  }
  final extent = high - low;
  final size = [extent.x, extent.y, extent.z];
  if (!LocalProp.validSize(size)) {
    throw const FormatException('Empty or oversized GLB scene');
  }
  model.localTransform = v.Matrix4.translationValues(
    -(low.x + high.x) / 2,
    -low.y,
    -(low.z + high.z) / 2,
  );
  return (model: model, size: size);
}

void validatePropGlb(Uint8List bytes, {bool local = false}) {
  _validate(bytes, local);
}

// 校验存档引用时无需初始化 GPU。只计入默认场景中实际挂载的灯光节点，
// 多个节点引用同一灯光定义时，各自仍有独立的实例参数。
int propLightCount(Uint8List bytes) {
  final gltf = _header(bytes);
  final lights = gltf['extensions']?['KHR_lights_punctual']?['lights'] as List?;
  if (lights == null) {
    return 0;
  }
  final nodes = gltf['nodes'] as List;
  final scene = gltf['scenes'][gltf['scene'] ?? 0];
  final pending = List<int>.from(scene['nodes']);
  final visited = <int>{};
  var count = 0;
  while (pending.isNotEmpty) {
    final index = pending.removeLast();
    if (!visited.add(index) || visited.length > LocalProp.maxNodes) {
      throw const FormatException('Invalid GLB hierarchy');
    }
    final node = nodes[index];
    final id = node['extensions']?['KHR_lights_punctual']?['light'];
    if (id is int &&
        id >= 0 &&
        id < lights.length &&
        const {'point', 'spot', 'directional'}.contains(lights[id]['type'])) {
      count++;
    }
    pending.addAll((node['children'] as List? ?? const []).cast<int>());
  }
  return count;
}

Map<String, dynamic> _validate(Uint8List bytes, bool local) {
  final gltf = _header(bytes);
  if (local) {
    _checkBudget(gltf, bytes);
  }
  return gltf;
}

Map<String, dynamic> _header(Uint8List bytes) {
  if (bytes.length < 20 || bytes.length > maxLocalGlbBytes) {
    throw const FormatException('Invalid GLB');
  }
  final header = ByteData.sublistView(bytes);
  if (header.getUint32(0, Endian.little) != 0x46546c67 ||
      header.getUint32(4, Endian.little) != 2 ||
      header.getUint32(8, Endian.little) != bytes.length ||
      header.getUint32(16, Endian.little) != 0x4e4f534a) {
    throw const FormatException('Invalid GLB header');
  }
  final length = header.getUint32(12, Endian.little);
  if (length > 4 * 1024 * 1024 || 20 + length > bytes.length) {
    throw const FormatException('Invalid GLB JSON');
  }
  final gltf =
      jsonDecode(utf8.decode(Uint8List.sublistView(bytes, 20, 20 + length)))
          as Map<String, dynamic>;
  for (final entry in [
    ...?gltf['buffers'] as List?,
    ...?gltf['images'] as List?,
  ]) {
    if (entry['uri'] != null) {
      throw const FormatException('Use embedded GLB buffers and textures');
    }
  }
  if ((gltf['skins'] as List?)?.isNotEmpty == true ||
      (gltf['animations'] as List?)?.isNotEmpty == true) {
    throw const FormatException('Props must use static geometry');
  }
  if ((gltf['meshes'] as List?)?.isNotEmpty != true) {
    throw const FormatException('Prop requires a mesh');
  }
  return gltf;
}

/// 在导入器解包、分配纹理和创建父子关系之前约束实际工作量。
void _checkBudget(Map<String, dynamic> gltf, Uint8List bytes) {
  final nodes = gltf['nodes'] as List;
  final meshes = gltf['meshes'] as List;
  final accessors = gltf['accessors'] as List;
  final buffers = gltf['buffers'] as List;
  final scenes = gltf['scenes'] as List;
  final scene = scenes[gltf['scene'] ?? 0] as Map;
  final roots = scene['nodes'] as List;
  if (gltf['asset']?['version'] != '2.0' ||
      roots.isEmpty ||
      roots.length > nodes.length ||
      roots.toSet().length != roots.length) {
    throw const FormatException('Invalid GLB scene');
  }
  if (nodes.length > LocalProp.maxNodes ||
      meshes.length > 512 ||
      buffers.length != 1 ||
      (buffers.single['byteLength'] as int) > maxLocalGlbBytes ||
      (gltf['textures'] as List? ?? []).length > 8) {
    throw const FormatException('GLB capacity exceeded');
  }
  if ((gltf['images'] as List? ?? []).length > 8 ||
      (gltf['materials'] as List? ?? []).length > 512 ||
      (gltf['bufferViews'] as List).any((v) => v['extensions'] != null)) {
    throw const FormatException('Unsupported GLB resources');
  }
  final images = gltf['images'] as List? ?? const [];
  for (final image in images) {
    if (image['bufferView'] is! int ||
        !const [
          'image/png',
          'image/jpeg',
          'image/webp',
        ].contains(image['mimeType'])) {
      throw const FormatException('Use embedded PNG, JPEG or WebP textures');
    }
  }
  final data = ByteData.sublistView(bytes);
  final chunk = 20 + data.getUint32(12, Endian.little);
  final length = buffers.single['byteLength'] as int;
  if (chunk + 8 > bytes.length ||
      data.getUint32(chunk + 4, Endian.little) != 0x004e4942 ||
      data.getUint32(chunk, Endian.little) != bytes.length - chunk - 8 ||
      length <= 0 ||
      length > bytes.length - chunk - 8) {
    throw const FormatException('Invalid GLB binary chunk');
  }
  final views = gltf['bufferViews'] as List;
  for (final view in views) {
    final offset = (view['byteOffset'] ?? 0) as int;
    final size = view['byteLength'] as int;
    if (view['buffer'] != 0 ||
        offset < 0 ||
        size <= 0 ||
        offset > length - size) {
      throw const FormatException('GLB view outside binary chunk');
    }
  }
  for (final accessor in accessors) {
    final count = accessor['count'] as int;
    if (count <= 0 || count > 1500000 || accessor['sparse'] != null) {
      throw const FormatException('Invalid GLB accessor');
    }
    final index = accessor['bufferView'];
    if (index is! int || index < 0 || index >= views.length) {
      throw const FormatException('Missing GLB buffer view');
    }
    final view = views[index];
    final itemBytes = switch (accessor['componentType']) {
      5120 || 5121 => 1,
      5122 || 5123 => 2,
      5125 || 5126 => 4,
      _ => throw const FormatException('Unsupported GLB component type'),
    };
    final components = switch (accessor['type']) {
      'SCALAR' => 1,
      'VEC2' => 2,
      'VEC3' => 3,
      'VEC4' => 4,
      _ => throw const FormatException('Unexpected GLB accessor type'),
    };
    final width = itemBytes * components;
    final stride = (view['byteStride'] ?? width) as int;
    final offset = (accessor['byteOffset'] ?? 0) as int;
    if (stride < width ||
        stride > 252 ||
        stride % itemBytes != 0 ||
        offset < 0 ||
        offset % itemBytes != 0 ||
        (view['byteOffset'] ?? 0) % itemBytes != 0 ||
        offset > (view['byteLength'] as int) - width - (count - 1) * stride) {
      throw const FormatException('GLB accessor outside buffer view');
    }
  }
  Map accessor(Object? index) {
    if (index is! int || index < 0 || index >= accessors.length) {
      throw const FormatException('Invalid GLB accessor reference');
    }
    return accessors[index] as Map;
  }

  // 单个 mesh 可被多个节点复用，解包和逐实例测量都要纳入预算。
  final costs = <int>[];
  var remaining = 2000000;
  for (final mesh in meshes) {
    var cost = 0;
    for (final p in mesh['primitives'] as List) {
      if ((p['mode'] ?? 4) != 4 ||
          p['targets'] != null ||
          p['extensions']?['KHR_draco_mesh_compression'] != null) {
        throw const FormatException('Use static uncompressed triangles');
      }
      final attributes = p['attributes'] as Map;
      final position = accessor(attributes['POSITION']);
      final vertices = position['count'] as int;
      if (position['type'] != 'VEC3' ||
          attributes.length > 16 ||
          attributes.values.any((id) => accessor(id)['count'] != vertices)) {
        throw const FormatException('Invalid GLB attributes');
      }
      final indexAccessor = p['indices'] == null
          ? null
          : accessor(p['indices']);
      final indices = (indexAccessor?['count'] as int?) ?? vertices;
      if (indices % 3 != 0) {
        throw const FormatException('Incomplete GLB triangles');
      }
      // 先限制扫描量，防止多个图元反复引用同一大段索引。
      cost += vertices + indices + 512;
      if (cost > remaining) {
        throw const FormatException('GLB mesh budget exceeded');
      }
      if (indexAccessor != null) {
        final view = views[indexAccessor['bufferView']];
        if (indexAccessor['type'] != 'SCALAR' ||
            indexAccessor['normalized'] == true ||
            view['byteStride'] != null) {
          throw const FormatException('Expected packed unsigned GLB indices');
        }
        final start =
            chunk +
            8 +
            (view['byteOffset'] as int? ?? 0) +
            (indexAccessor['byteOffset'] as int? ?? 0);
        final type = indexAccessor['componentType'];
        for (var i = 0; i < indices; i++) {
          final index = switch (type) {
            5121 => data.getUint8(start + i),
            5123 => data.getUint16(start + i * 2, Endian.little),
            5125 => data.getUint32(start + i * 4, Endian.little),
            _ => throw const FormatException('Expected unsigned GLB indices'),
          };
          if (index >= vertices) {
            throw const FormatException('GLB index outside vertex range');
          }
        }
      } else if (vertices > 65536 && attributes.containsKey('NORMAL')) {
        // flutter_scene 的非索引 + 自带法线分支生成 16 位顺序索引，超出后会回绕。
        throw const FormatException(
          'Large GLB primitives need explicit indices',
        );
      }
    }
    costs.add(cost);
    remaining -= cost;
  }
  final parents = <int, int>{};
  for (final (i, node) in nodes.indexed) {
    if (node['skin'] != null ||
        node['extensions']?['KHR_node_visibility']?['visible'] == false ||
        node['extensions']?['EXT_mesh_gpu_instancing'] != null) {
      throw const FormatException('Use static GLB nodes');
    }
    if (node['mesh'] case final int index) {
      remaining -= costs[index];
    }
    for (final child in node['children'] as List? ?? const []) {
      if (child is! int ||
          child < 0 ||
          child >= nodes.length ||
          parents.containsKey(child)) {
        throw const FormatException('Invalid GLB hierarchy');
      }
      parents[child] = i;
    }
    if (remaining < 0) {
      throw const FormatException('GLB mesh budget exceeded');
    }
  }
  for (final root in roots) {
    if (root is! int ||
        root < 0 ||
        root >= nodes.length ||
        parents.containsKey(root)) {
      throw const FormatException('Invalid GLB scene root');
    }
  }
  for (final child in parents.keys) {
    int? index = child;
    for (var depth = 0; index != null; depth++) {
      if (depth > 64) {
        throw const FormatException('Deep or cyclic GLB hierarchy');
      }
      index = parents[index];
    }
  }
}
