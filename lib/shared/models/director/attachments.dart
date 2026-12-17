// 职责: 按人偶体型和道具原点展开骨骼挂载预设，并识别尚未微调的挂载。
// 关联文件:
//   lib/shared/models/director/rig.dart
//   lib/shared/models/director/schema.dart
//   lib/shared/services/director/batch_commands.dart
//   lib/shared/widgets/director/inspector/attachment.dart
import 'dart:math' as math;

import 'animation_math.dart';
import 'document.dart';
import 'prop_catalog.dart';
import 'rig.dart';

const _mounts = {
  'right_hand': 'rightHand',
  'left_hand': 'leftHand',
  'back': 'chest',
  'left_shoulder': 'chest',
  'right_shoulder': 'chest',
  'left_waist': 'hips',
  'right_waist': 'hips',
  'head_top': 'head',
  'left_forearm': 'leftLowerArm',
  'right_forearm': 'rightLowerArm',
  'left_wing': 'chest',
  'right_wing': 'chest',
};

final attachmentPresetIds = List<String>.unmodifiable(_mounts.keys);

Json attachmentPresetInfo(String id, {required bool details}) => {
  'id': id,
  'bone': _mounts[id]!,
  if (details)
    'placement': switch (id) {
      'right_hand' ||
      'left_hand' => 'Palm grip. +Y blades point along hand-local +Z.',
      'back' => 'Upper back, centered vertically with +Z facing backward.',
      'left_shoulder' ||
      'right_shoulder' => 'Above the shoulder, follows the torso.',
      'left_waist' || 'right_waist' => 'Belt, +Z faces outward.',
      'head_top' => 'Base on crown, follows head rotation.',
      'left_forearm' || 'right_forearm' => 'Outer forearm, +Z faces outward.',
      'left_wing' || 'right_wing' =>
        'Upper back, bottom edge at root. +Y extends out, swept back 35 degrees and raised 12 degrees.',
      _ => invalid('preset', 'unknown_value'),
    },
};

/// 人偶朝 +Z，左侧为 +X。偏移依据两套 GLB 的中立姿势和胸背、腰、头顶轮廓标定。
/// 挂点随人偶缩放，道具尺寸不随人偶变化，故将外形留量折回骨骼局部米。
Json resolveAttachmentPreset(
  String preset, {
  required Json actor,
  required Json prop,
}) {
  final bone = _mounts[preset];
  if (bone == null) {
    invalid('preset', 'unknown_value');
  }
  final female = actor['geometry_key'] == 'actor.female.v1';
  final side = preset.startsWith('left_') ? 1.0 : -1.0;
  final model = propByGeometry(prop['geometry_key']);
  final size = model?.size ?? (prop['local_size_m'] as List).cast<num>();
  final scale = (prop['scale'] as List).cast<num>();
  final body = (actor['scale'][0] as num).toDouble();
  final inset = -(model?.minimum[2] ?? -size[2] * .5) * scale[2] / body;
  final bottom = -(model?.minimum[1] ?? 0.0) * scale[1] / body;
  final center = bottom - size[1] * scale[1] * .5 / body;
  final back = female ? .14 : .17;
  final List<double> offset;
  final List<double> rotation;
  switch (preset) {
    case 'left_hand' || 'right_hand':
      offset = [0, .08, 0];
      rotation = model?.direction.startsWith('+Y shaft/blade') == true
          ? eulerQuaternion([math.pi / 2, 0, 0])
          : [0, 0, 1, 0];
    case 'back':
      offset = [0, .13 + center, -back - inset];
      rotation = [0, 1, 0, 0];
    case 'left_shoulder' || 'right_shoulder':
      offset = [
        side * (female ? .15 : .2),
        (female ? .31 : .36) + bottom,
        -.04,
      ];
      rotation = [0, 0, 0, 1];
    case 'left_waist' || 'right_waist':
      offset = [side * ((female ? .18 : .16) + inset), .06 + center, .02];
      rotation = yawQuaternion(side * math.pi / 2);
    case 'head_top':
      offset = [0, (female ? .217 : .211) + bottom, .01];
      rotation = [0, 0, 0, 1];
    case 'left_forearm' || 'right_forearm':
      // 小臂局部 +Y 指向手腕、+X 朝演员右侧。
      offset = [-side * (.055 + inset), .12 - center, 0];
      rotation = eulerQuaternion([0, -side * math.pi / 2, math.pi]);
    case 'left_wing' || 'right_wing':
      const deg = math.pi / 180;
      offset = [side * (female ? .09 : .12), .16, -back - inset];
      rotation = eulerQuaternion([0, side * 35 * deg, -side * 78 * deg]);
    default:
      invalid('preset', 'unknown_value');
  }
  return {'bone': bone, 'offset': offset, 'rotation': rotation};
}

/// 预设只展开一次。工程保存骨骼、偏移和旋转，手调后不继续标记为原预设。
String? matchingAttachmentPreset(
  Json link, {
  required Json actor,
  required Json prop,
}) {
  final offset = rigVector(link['offset']);
  final rotation = rigQuaternion(link['rotation']);
  for (final entry in _mounts.entries) {
    if (link['bone'] != entry.value) {
      continue;
    }
    final data = resolveAttachmentPreset(entry.key, actor: actor, prop: prop);
    if (offset.distanceTo(rigVector(data['offset'])) > 1e-6) {
      continue;
    }
    // 单位四元数 q 与 -q 表示同一旋转。
    final q = rigQuaternion(data['rotation']);
    final dot =
        rotation.x * q.x +
        rotation.y * q.y +
        rotation.z * q.z +
        rotation.w * q.w;
    if ((dot.abs() - 1).abs() < 1e-10) {
      return entry.key;
    }
  }
  return null;
}
