// 职责: 限定本机导演背景图的内容标识，禁止工程传入路径。
// 关联文件:
//   lib/shared/models/director/document.dart
//   lib/shared/services/director/background_image.dart
import 'document.dart';

void validateBackgroundImage(Object? value, String path) {
  if (value is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) {
    invalid(path, 'invalid_background_image');
  }
}
