// 职责: 将采样值应用到 GLB 演员、道具、照明与景深，按机位切换道具细节。
// 关联文件:
//   lib/shared/models/director/document.dart
//   lib/shared/models/director/sampling.dart
//   lib/shared/services/director/renderer.dart
//   lib/shared/services/director/actor_models.dart
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as v;

import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/prop_catalog.dart';
import 'package:reveric/shared/services/director/actor_models.dart';
import 'package:reveric/shared/services/director/camera.dart';
import 'package:reveric/shared/models/director/sampling.dart';
import 'atmosphere.dart';
import 'scenery.dart';

v.Vector3 vec(List a) => v.Vector3(
  (a[0] as num).toDouble(),
  (a[1] as num).toDouble(),
  (a[2] as num).toDouble(),
);
v.Quaternion quat(List a) => v.Quaternion(
  (a[0] as num).toDouble(),
  (a[1] as num).toDouble(),
  (a[2] as num).toDouble(),
  (a[3] as num).toDouble(),
);

class SceneBuilder {
  static final _layouts = Expando<String>();
  static String layoutOf(DirectorDocument document) =>
      _layouts[document] ??= _layout(document);
  static bool _hasRoutes(Json? world) =>
      world != null &&
      world['crowd'] == true &&
      (world['items'] as List).any(
        (item) => item['kind'] == 'route' && item['visible'] != false,
      );

  static String? _walkerObstacles(DirectorDocument document) {
    if (!_hasRoutes(document.world)) {
      return null;
    }
    return jsonEncode([
      for (final item in document.objects)
        if (item['kind'] == 'prop')
          [
            item['id'],
            item['position'],
            item['rotation'],
            item['scale'],
            item['visible'],
          ],
    ]);
  }

  static String _layout(DirectorDocument document) => jsonEncode([
    document.world,
    for (final item in document.objects) [item['id'], item['geometry_key']],
  ]);

  late FrameSample sample;
  final Scene scene = Scene();
  Atmosphere? _atmosphere;
  Scenery? _scenery;
  PassersBy? _walkers;
  String? _walkerKey;
  Object? _applied;
  bool get hasWorld => _atmosphere != null;
  final Map<String, (String, double)> _colors = {};
  final _localLights = <Node>[];
  String? _localLightKey;
  late final v.Vector3 _keyColor;
  final Map<MeshPrimitive, Material> _original = {};
  final _levels = <(Node, Node, Node, v.Vector3)>[];
  final Map<String, Node> roots = {};
  final Map<String, ActorRig> actors = {};
  final Map<Node, String> owners = {};
  final Map<String, MeshGeometry> _geometry = {};
  SceneBuilder(
    DirectorDocument document, {
    bool showGround = true,
    Map<String, Node> props = const {},
  }) {
    scene.environmentIntensity = (document.lighting['ambient_intensity'] as num)
        .toDouble();
    scene.directionalLight = DirectionalLight(
      direction: normalizedDirection(document.lighting['key_direction']),
      intensity: (document.lighting['key_intensity'] as num).toDouble(),
    );
    scene.antiAliasingMode = AntiAliasingMode.msaa;
    final world = document.world;
    final objects = document.objects;
    if (world != null) {
      _atmosphere = Atmosphere(scene, world);
      _scenery = Scenery(world);
      _walkers = PassersBy(scene, world, objects);
      _walkerKey = _walkerObstacles(document);
    }
    _keyColor = scene.directionalLight!.color.clone();
    if (world == null ? showGround : world['ground'] == 'solid') {
      final size = (world?['terrain']['size'] as num?)?.toDouble() ?? 20.0;
      final ground = Node(name: 'ground');
      _box(
        ground,
        'ground',
        [size, 0.02, size],
        [0, -0.01, 0],
        world?['ground_color'] ?? '#DDDDDD',
      );
      scene.add(ground);
    }
    for (final o in objects) {
      final root = Node(name: o['id']);
      roots[o['id']] = root;
      scene.add(root);
      if (o['kind'] == 'actor') {
        final rig = ActorModels.instantiate(
          o['geometry_key'],
          _material(o['color']),
        );
        actors[o['id']] = rig;
        root.add(rig.model);
      } else {
        final key = o['geometry_key'];
        final model = props[key];
        if (model == null) {
          throw StateError('prop_not_loaded:$key');
        }
        final prop = model.clone();
        root.add(prop);
        final preset = propByGeometry(key);
        final distant = props['$key.lod'];
        if (distant != null && preset != null) {
          final low = distant.clone()..visible = false;
          root.add(low);
          _levels.add((root, prop, low, vec(preset.size)));
        }
        if (world != null ||
            preset?.hasOriginalColors == true ||
            o['local_size_m'] != null) {
          for (final node in root.meshNodes) {
            for (final p in node.mesh!.primitives) {
              _original[p] = p.material;
            }
          }
        }
      }
      void register(Node n) {
        owners[n] = o['id'];
        for (final c in n.children) {
          register(c);
        }
      }

      register(root);
    }
  }

  // 仅当局部灯配置改变时挂卸组件，调整灯位不重建布景、角色和 GLB。
  void _syncLights(List lights) {
    final key = jsonEncode(lights);
    if (_localLightKey == key) {
      return;
    }
    for (final node in _localLights) {
      scene.remove(node);
    }
    _localLights.clear();
    for (final light in lights) {
      final node = Node()..position = vec(light['position']);
      final color = linearColor(light['color']);
      final intensity = (light['intensity'] as num).toDouble();
      final range = (light['range'] as num).toDouble();
      if (light['kind'] == 'spot') {
        final angle = (light['angle'] as num) * math.pi / 180;
        node.addComponent(
          SpotLightComponent(
            SpotLight(
              color: color,
              intensity: intensity,
              range: range,
              direction: vec(light['direction']),
              innerConeAngle: angle * .75,
              outerConeAngle: angle,
            ),
          ),
        );
      } else {
        node.addComponent(
          PointLightComponent(
            PointLight(color: color, intensity: intensity, range: range),
          ),
        );
      }
      scene.add(node);
      _localLights.add(node);
    }
    _localLightKey = key;
  }

  PhysicallyBasedMaterial _material(String color) {
    final c = int.parse(color.substring(1), radix: 16);
    return PhysicallyBasedMaterial()
      ..baseColorFactor = v.Vector4(
        ((c >> 16) & 255) / 255,
        ((c >> 8) & 255) / 255,
        (c & 255) / 255,
        1,
      )
      ..metallicFactor = 0
      ..roughnessFactor = 0.85;
  }

  Node _box(
    Node parent,
    String key,
    List<double> size,
    List<double> position,
    String color,
  ) {
    final geometry = _geometry.putIfAbsent(
      key,
      () => _rightHandGeometry(CuboidGeometry(vec(size))),
    );
    final node = Node(mesh: Mesh(geometry, _material(color)))
      ..position = vec(position);
    parent.add(node);
    return node;
  }

  DirectorCamera apply(
    DirectorDocument document,
    num frame,
    String cameraId, {
    DirectorCamera? editor,
  }) {
    final plan = animationPlan(document);
    sample = plan.sample(frame);
    if (_applied != document.animationIdentity) {
      _syncLights(sample.lighting['lights'] ?? const []);
    }
    for (final o in sample.objects) {
      if (_applied == document.animationIdentity &&
          plan.stationaryProp(o['id'])) {
        continue;
      }
      final root = roots[o['id']]!;
      root.position = vec(o['position']);
      root.rotation = quat(o['rotation']);
      root.scale = vec(o['scale']);
      root.visible = o['visible'];
      final String color = o['color'];
      final strength = (o['emissive_strength'] as num?)?.toDouble() ?? 0.0;
      final appearance = (color, strength);
      if (_colors[o['id']] != appearance) {
        _colors[o['id']] = appearance;
        final emission = strength > 0 ? linearColor(color) : null;
        for (final node in root.meshNodes) {
          for (final primitive in node.mesh!.primitives) {
            // 白色道具保留 GLB 各部件材质，显式改色仍支持恢复原材质。
            final original = _original[primitive];
            if (original != null &&
                color.toUpperCase() == '#FFFFFF' &&
                emission == null) {
              primitive.material = original;
              continue;
            }
            // 克隆的 GLB 共享原始材质。只给当前实例替换材质，避免点亮同款道具。
            final material = _material(color)
              ..vertexColorWeight = o['kind'] == 'prop' ? 0 : 1
              ..doubleSided = primitive.material.doubleSided;
            if (emission != null) {
              material
                ..emissiveFactor = v.Vector4(
                  emission.x,
                  emission.y,
                  emission.z,
                  1,
                )
                ..emissiveStrength = strength;
            }
            primitive.material = material;
          }
        }
      }
      final pose = sample.joints[o['id']];
      if (pose != null) {
        actors[o['id']]?.pose(
          pose,
          rootOffset: (o['pose']['root_offset_y'] as num).toDouble(),
        );
      }
    }
    scene.environmentIntensity = (sample.lighting['ambient_intensity'] as num)
        .toDouble();
    scene.directionalLight!
      ..color = (linearColor(sample.lighting['key_color'])..multiply(_keyColor))
      ..castsShadow = document.keyShadows
      ..direction = normalizedDirection(sample.lighting['key_direction'])
      ..intensity = (sample.lighting['key_intensity'] as num).toDouble();
    final c = sample.cameras[cameraId]!;
    scene.depthOfField
      ..enabled = editor == null && (c['aperture_fstop'] as num) > 0
      ..focusDistance = (c['focus_distance_m'] as num).toDouble()
      ..fStop = math.max(0.1, (c['aperture_fstop'] as num).toDouble())
      ..focalLength = (c['focal_length_mm'] as num) / 1000
      ..sensorHeight = (c['sensor_height_mm'] as num) / 1000;
    final camera =
        editor ??
        (DirectorCamera(
          position: vec(c['position']),
          target: vec(c['target']),
          fovRadiansY:
              2 * math.atan(c['sensor_height_mm'] / (2 * c['focal_length_mm'])),
          fovNear: (c['near'] as num).toDouble(),
          fovFar: (c['far'] as num).toDouble(),
        )..up = vec(c['up']));
    // 用投影尺寸而非固定米数决定细节。编辑、监看、导出使用各自的机位，
    // 时间轴跳转不依赖前一帧的选择。两份网格共用父节点和选中身份。
    if (_levels.isNotEmpty) {
      final threshold = .12 * 2 * math.tan(camera.fovRadiansY / 2);
      for (final (root, high, low, size) in _levels) {
        final scale = root.scale;
        final extent = math.max(
          size.x * scale.x,
          math.max(size.y * scale.y, size.z * scale.z),
        );
        final distant =
            extent < threshold * root.position.distanceTo(camera.position);
        high.visible = !distant;
        low.visible = distant;
      }
    }
    _scenery?.apply(scene, camera);
    if (_walkers != null && document.world != null) {
      final nextWalkerKey = _walkerObstacles(document);
      if (nextWalkerKey != _walkerKey) {
        _walkers!.dispose(scene);
        _walkers = PassersBy(scene, document.world!, document.objects);
        _walkerKey = nextWalkerKey;
      }
    }
    _walkers?.apply(frame / document.fps);
    _atmosphere?.apply(scene, camera.position, frame / document.fps);
    _applied = document.animationIdentity;
    scene.update(0);
    return camera;
  }

  void dispose() {
    scene.removeAll();
    scene.views.clear();
    scene.dispose();
    roots.clear();
    actors.clear();
    owners.clear();
    _geometry.clear();
    _colors.clear();
    _localLights.clear();
    _original.clear();
    _levels.clear();
    _atmosphere = null;
    _scenery = null;
    _walkers = null;
    _walkerKey = null;
    _applied = null;
  }
}

// The engine chooses triangle winding from model transforms after binding a
// material. Reverse each primitive's index winding to pair it with the
// document's right-handed camera; retain the outward normals unchanged.
MeshGeometry _rightHandGeometry(MeshGeometry source) {
  final data = source.extractMeshData();
  final indices = List<int>.from(data.indices!);
  for (var i = 0; i < indices.length; i += 3) {
    final t = indices[i + 1];
    indices[i + 1] = indices[i + 2];
    indices[i + 2] = t;
  }
  return MeshGeometry.fromArrays(
    positions: data.positions,
    normals: data.normals,
    texCoords: data.texCoords,
    indices: indices,
  );
}

v.Vector3 normalizedDirection(List values) {
  final maxComponent = values
      .map((e) => (e as num).abs().toDouble())
      .reduce(math.max);
  return (v.Vector3(
    (values[0] as num) / maxComponent,
    (values[1] as num) / maxComponent,
    (values[2] as num) / maxComponent,
  )..normalize());
}
