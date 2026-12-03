// 职责: 自动升级模块 barrel — 统一导出所有更新相关类型
// 关联文件:
//   lib/shared/services/update/models.dart
//   lib/shared/services/update/update_source.dart
//   lib/shared/services/update/update_service.dart
//   lib/shared/services/update/sources/github_releases_source.dart
//   lib/shared/services/update/sources/r2_update_source.dart
export 'update/models.dart';
export 'update/release_changelogs.dart';
export 'update/update_source.dart';
export 'update/update_service.dart';
export 'update/sources/custom_api_source.dart';
export 'update/sources/github_releases_source.dart';
export 'update/sources/r2_update_source.dart';
