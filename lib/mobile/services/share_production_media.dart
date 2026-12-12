// 职责: 使用系统分享面板向其他 App 交接应用内的制片媒体。
// 关联文件:
//   lib/mobile/features/editing/page.dart
//   lib/mobile/widgets/production_media_preview.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md

import 'dart:ui';

import 'package:share_plus/share_plus.dart';

String mobileProductionShareName(String name) {
  final safe = name.replaceAll(RegExp(r'[/\\\x00-\x1f]'), '_').trim();
  return safe.isEmpty || safe == '.' || safe == '..' ? 'reveric' : safe;
}

Future<ShareResult> shareMobileProductionMedia(
  String path, {
  required String name,
  required String mimeType,
  List<({String path, String name, String mimeType})> companions = const [],
}) {
  final files = [(path: path, name: name, mimeType: mimeType), ...companions];
  return SharePlus.instance.share(
    ShareParams(
      files: [
        for (final file in files) XFile(file.path, mimeType: file.mimeType),
      ],
      fileNameOverrides: [
        for (final file in files) mobileProductionShareName(file.name),
      ],
      sharePositionOrigin: const Rect.fromLTWH(0, 0, 1, 1),
    ),
  );
}
