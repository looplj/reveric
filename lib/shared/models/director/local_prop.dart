// 职责: 定义本机 GLB 道具的内容身份和底面居中尺寸约束。
// 关联文件:
//   lib/shared/models/director/document.dart
//   lib/shared/services/director/prop_library.dart
//   lib/shared/services/director/navigation.dart

typedef ModelLightInfo = ({
  String kind,
  String name,
  String color,
  double intensity,
});

class LocalProp {
  static const maxNodes = 1024;
  static const geometryPattern = r'^prop\.local\.[0-9a-f]{64}\.v1$';
  static final _key = RegExp(geometryPattern);
  static bool matches(Object? value) => value is String && _key.hasMatch(value);

  static bool validSize(Object? size) =>
      size is List &&
      size.length == 3 &&
      size.every((v) => v is num && v.isFinite && v >= 0 && v <= 1000) &&
      size.where((v) => v > 0).length >= 2;

  static bool sameSize(List<num> measured, List<num> expected) {
    if (!validSize(expected)) {
      return false;
    }
    for (var i = 0; i < 3; i++) {
      if ((measured[i] - expected[i]).abs() > 1e-4) {
        return false;
      }
    }
    return true;
  }

  final String geometry;
  final String name;
  final List<double> size;

  LocalProp({
    required this.geometry,
    required this.name,
    required List<double> size,
  }) : size = List.unmodifiable(size) {
    if (!matches(geometry) ||
        !validSize(size) ||
        name.isEmpty ||
        name.trim() != name ||
        name.runes.length > 40) {
      throw const FormatException('Invalid local prop');
    }
  }
}
