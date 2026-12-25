// 职责: 独立应用背景、雾、自然采光和按帧求值的降雨。
// 关联文件:
//   lib/shared/models/director/document.dart
//   lib/shared/services/director/scene_builder.dart
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as v;

v.Vector3 linearColor(String hex) {
  final color = int.parse(hex.substring(1), radix: 16);
  double channel(int shift) {
    final c = ((color >> shift) & 255) / 255;
    return c <= .04045
        ? c / 12.92
        : math.pow((c + .055) / 1.055, 2.4).toDouble();
  }

  return v.Vector3(channel(16), channel(8), channel(0));
}

String srgbHex(v.Vector3 linear) {
  String channel(double value) {
    final c = value.clamp(0.0, 1.0);
    final srgb = c <= .0031308
        ? c * 12.92
        : 1.055 * math.pow(c, 1 / 2.4) - .055;
    return (srgb * 255).round().toRadixString(16).padLeft(2, '0');
  }

  return '#${channel(linear.x)}${channel(linear.y)}${channel(linear.z)}';
}

class Atmosphere {
  final _sky = GradientSkySource();
  GradientSkySource get sky => _sky;
  final List<Node> _rain = [];
  final bool _sunlight;
  final double _angle;
  late final double _ambient;
  late final double _key;

  Atmosphere(
    Scene scene,
    Map<String, dynamic> world, {
    bool retainCpuData = false,
  }) : _sunlight = world['sunlight'],
       _angle = ((world['hour'] as num) - 12) * math.pi / 12 {
    final clear = world['weather'] == 'clear';
    final rain = world['weather'] == 'rain';
    final height = math.cos(_angle);
    final daylight = ((height + .12) / .48).clamp(0.0, 1.0);
    final sunset = clear ? math.max(0.0, 1 - height.abs() * 3) : 0.0;
    final horizon = v.Vector3(0.018, 0.031, 0.083)
        .lerp(
          clear ? v.Vector3(.82, .93, 1.0) : v.Vector3(.48, .54, .62),
          daylight,
        )
        .lerp(v.Vector3(1.0, .41, .18), sunset);
    if (world['background'] == 'sky') {
      _sky
        ..horizonColor = horizon
        ..zenithColor = (v.Vector3(.002, .005, .024).lerp(
          clear ? v.Vector3(.10, .33, .80) : v.Vector3(.13, .19, .30),
          daylight,
        ))
        ..groundColor = horizon * .60
        ..sunDirection = v.Vector3(math.sin(_angle), height, 0)
        ..sunColor = clear
            ? v.Vector3(3, 2.7, 2.2) * daylight
            : v.Vector3.zero();
      scene.skybox = Skybox(_sky);
    } else if (world['background'] == 'gradient') {
      final top = linearColor(world['gradient_top']);
      final bottom = linearColor(world['gradient_bottom']);
      _sky
        ..zenithColor = top
        ..horizonColor = (top + bottom) * .5
        ..groundColor = bottom
        ..sunColor = v.Vector3.zero();
      scene.skybox = Skybox(_sky);
    }
    if (world['fog'] == 'auto') {
      scene.fog
        ..enabled = true
        ..color = horizon
        ..start = rain ? 3 : 16
        ..density = rain
            ? .021
            : clear
            ? .003
            : .010;
    } else if (world['fog'] == 'custom') {
      scene.fog
        ..enabled = true
        ..color = linearColor(world['fog_color'])
        ..density = (world['fog_density'] as num).toDouble();
    }
    if (_sunlight) {
      _ambient = .24 + daylight * (rain ? .40 : .78);
      _key = .75 + daylight * (clear ? 2.12 : .11);
      scene.directionalLight = DirectionalLight(
        color: v.Vector3(.33, .49, 1)
            .lerp(v.Vector3(1, .94, .83), daylight)
            .lerp(v.Vector3(1, .52, .25), sunset),
        castsShadow: true,
        shadowCascadeCount: 2,
        shadowMaxDistance: 55,
        shadowSoftness: clear ? .08 : .18,
      );
    }
    if (rain) {
      final drops = _rainMesh(world['seed'], retainCpuData);
      // 上下相邻两块使用同一份网格，按时间在世界坐标平移。
      for (var i = 0; i < 2; i++) {
        final node = Node(mesh: drops)
          ..shadowCastingMode = ShadowCastingMode.off
          ..raycastable = false;
        scene.add(node);
        _rain.add(node);
      }
    }
  }

  void apply(Scene scene, v.Vector3 eye, double seconds) {
    if (_sunlight) {
      final light = scene.directionalLight!;
      scene.environmentIntensity *= _ambient;
      light.intensity *= _key;
      // 保留用户主光方向和关键帧，随时刻绕竖轴移动太阳。
      light.direction = v.Matrix3.rotationY(
        _angle,
      ).transformed(light.direction);
      _sky.sunDirection = -light.direction;
    }
    if (_rain.isNotEmpty) {
      final y = ((eye.y + 10 * seconds) % 24);
      for (var i = 0; i < _rain.length; i++) {
        _rain[i].position = v.Vector3(eye.x, eye.y - y + 24 * i, eye.z);
      }
    }
  }

  Mesh _rainMesh(int seed, bool retainCpuData) {
    final random = math.Random(seed);
    final positions = <double>[];
    final indices = <int>[];
    for (var i = 0; i < 4400; i++) {
      final x = random.nextDouble() * 32 - 16;
      final y = random.nextDouble() * 24 - 12;
      final z = random.nextDouble() * 32 - 16;
      final length = .09 + random.nextDouble() * .17;
      final a = random.nextDouble() * math.pi;
      final dx = math.cos(a) * .012;
      final dz = math.sin(a) * .012;
      final n = positions.length ~/ 3;
      positions.addAll([x, y, z, x + dx, y, z + dz, x + .018, y - length, z]);
      indices.addAll([n, n + 1, n + 2]);
    }
    return Mesh(
      MeshGeometry.fromArrays(
        positions: Float32List.fromList(positions),
        indices: indices,
        retainCpuData: retainCpuData,
      ),
      UnlitMaterial()
        ..baseColorFactor = v.Vector4(.76, .87, 1, .49)
        ..alphaMode = AlphaMode.blend
        ..doubleSided = true,
    );
  }
}
