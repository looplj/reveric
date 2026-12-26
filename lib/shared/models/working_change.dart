// 职责: WorkingChange 模型导出与扩展方法
// 关联文件:
//   lib/shared/database/novel_content_database.dart

import '../database/novel_content_database.dart';

export '../database/novel_content_database.dart'
    show WorkingChange, WorkingChanges, WorkingChangesCompanion;

extension WorkingChangeX on WorkingChange {
  bool get isActive => status == 'active';

  bool get isCommitted => status == 'committed';
}
