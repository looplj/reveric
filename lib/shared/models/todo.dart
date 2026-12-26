// 职责: Todo 模型导出与扩展方法
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/models/todo_models.dart

import '../database/app_database.dart';

export '../database/app_database.dart' show Todo, Todos, TodosCompanion;

extension TodoX on Todo {
  bool get isPending => status == 'pending';

  bool get isInProgress => status == 'in_progress';

  bool get isCompleted => status == 'completed';

  bool get isCancelled => status == 'cancelled';
}
