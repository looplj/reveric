// 职责: 定义编辑作品时替换封面的两种来源：本地文件或已登记的图片资产。
// 关联文件:
//   lib/shared/services/novel_commands.dart
//   lib/shared/services/novel_write.dart
//   lib/shared/models/optional.dart

/// 替换封面的来源；更新作品时 `cover` 为 `Optional.present(null)` 表示移除封面。
sealed class NovelCoverInput {
  const NovelCoverInput();
}

/// 用户选择的本地图片文件，写入前导入图片库。
final class NovelCoverFile extends NovelCoverInput {
  const NovelCoverFile(this.sourcePath);

  final String sourcePath;
}

/// 已登记的图片资产，例如封面工作室的生成结果。
final class NovelCoverAsset extends NovelCoverInput {
  const NovelCoverAsset(this.assetId);

  final String assetId;
}
