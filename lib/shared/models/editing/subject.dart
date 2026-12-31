// 职责: 保存原视频对应的蒙版及渲染结果，供离线预览和画布打包。
// 关联文件:
//   lib/shared/services/tracking/effect.dart
//   lib/shared/services/editing/timeline_evaluator.dart
class EditingSubject {
  const EditingSubject(this.trackId, this.effect, this.maskId, this.visualId);
  final String trackId, effect, maskId;
  final String? visualId;
  static const effects = {
    'mask',
    'cutout',
    'blur',
    'mosaic',
    'outline',
    'follow',
  };
  Map<String, dynamic> toJson() => {
    'track_id': trackId,
    'effect': effect,
    'asset_id': maskId,
    if (visualId != null) 'visual': {'asset_id': visualId},
  };
  factory EditingSubject.fromJson(Map<String, dynamic> data) {
    if (data case {
      'track_id': final String trackId,
      'effect': final String effect,
      'asset_id': final String maskId,
    }) {
      final visualId = switch (data['visual']) {
        null => null,
        {'asset_id': final String id} => id,
        _ => throw const FormatException('Invalid subject visual'),
      };
      final result = EditingSubject(trackId, effect, maskId, visualId);
      if (result.maskId.isEmpty ||
          result.trackId.isEmpty ||
          !effects.contains(result.effect) ||
          (result.visualId == null) !=
              (result.effect == 'cutout' || result.effect == 'mask') ||
          result.visualId == '') {
        throw const FormatException('Invalid subject effect');
      }
      return result;
    }
    throw const FormatException('Invalid subject effect');
  }
}
