// 职责: 按静态 GLB 的节点顺序识别灯光，并为道具实例隔离亮度和颜色。
// 关联文件:
//   lib/shared/services/director/prop_glb.dart
//   lib/shared/services/director/scene_builder.dart
//   lib/shared/services/director/bob_renderer.dart
//   lib/shared/models/director/local_prop.dart
import 'package:flutter_scene/scene.dart';
import 'package:vector_math/vector_math.dart' as v;

import '../../models/director/document.dart';
import '../../models/director/local_prop.dart';
import 'atmosphere.dart';

class ModelLight {
  ModelLight._(this.component, String kind, this._color, this._intensity)
    : info = (
        kind: kind,
        name: component.node.name,
        color: srgbHex(_color),
        intensity: _intensity,
      );

  final Component component;
  final ModelLightInfo info;
  final v.Vector3 _color;
  final double _intensity;
  (String?, double?) _applied = (null, null);

  bool get visible {
    for (Node? node = component.node; node != null; node = node.parent) {
      if (!node.visible) {
        return false;
      }
    }
    return true;
  }

  // glTF 的一盏灯可挂在不同节点，名字也可重复。以固定内容的场景树前序编号。
  static List<ModelLight> collect(Node root) {
    final result = <ModelLight>[];
    void visit(Node node) {
      for (final component in node.getComponents<Component>()) {
        switch (component) {
          case PointLightComponent(:final light):
            result.add(
              ModelLight._(component, 'point', light.color, light.intensity),
            );
          case SpotLightComponent(:final light):
            result.add(
              ModelLight._(component, 'spot', light.color, light.intensity),
            );
          case DirectionalLightComponent(:final light):
            result.add(
              ModelLight._(
                component,
                'directional',
                light.color,
                light.intensity,
              ),
            );
        }
      }
      for (final child in node.children) {
        visit(child);
      }
    }

    visit(root);
    return result;
  }

  // Bob 1.3 写进 GLB 的是线性辐射强度。只对 Bob 来源撤销 scene3d 导入
  // KHR_lights_punctual 时的光度换算，普通 glTF 保留导入器的单位转换。
  void restoreBobIntensity() {
    final luminance = _color.x * .2126 + _color.y * .7152 + _color.z * .0722;
    _replace(_color, _intensity * 683 * luminance);
  }

  void apply(Json? override) {
    final hex = override?['color'] as String?;
    final intensity = (override?['intensity'] as num?)?.toDouble();
    if (_applied == (hex, intensity)) {
      return;
    }
    _replace(hex == null ? _color : linearColor(hex), intensity ?? _intensity);
    _applied = (hex, intensity);
  }

  // Node.clone 共享灯对象。只替换当前节点上的灯，保留导入器提供的光锥、范围和方向。
  void _replace(v.Vector3 color, double intensity) {
    switch (component) {
      case PointLightComponent c:
        c.light = PointLight(
          color: color.clone(),
          intensity: intensity,
          range: c.light.range,
        );
      case SpotLightComponent c:
        final light = c.light;
        c.light = SpotLight(
          color: color.clone(),
          intensity: intensity,
          range: light.range,
          direction: light.direction.clone(),
          innerConeAngle: light.innerConeAngle,
          outerConeAngle: light.outerConeAngle,
          castsShadow: light.castsShadow,
        );
      case DirectionalLightComponent c:
        c.light = DirectionalLight(
          color: color.clone(),
          intensity: intensity,
          castsShadow: c.light.castsShadow,
        );
    }
  }
}
