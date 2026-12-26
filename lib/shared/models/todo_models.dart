// 职责: Todo 枚举与工具 I/O 类型
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/models/todo.dart
//   lib/shared/services/ai/tools_todo.dart

import '../database/app_database.dart';

/// Todo 任务状态
enum TodoStatus { pending, inProgress, completed, cancelled }

/// Todo 优先级
enum TodoPriority { high, medium, low }

/// TodoWrite 工具输入参数
class TodoWriteInput {
  final List<Todo> todos;

  const TodoWriteInput({required this.todos});
}

/// TodoWrite 工具输出结果
class TodoWriteResult {
  final bool ok;
  final List<Todo> todos;
  final String? error;

  const TodoWriteResult({required this.ok, this.todos = const [], this.error});
}
