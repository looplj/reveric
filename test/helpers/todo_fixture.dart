// 职责: 为待办、聊天与上下文测试构造独立的待办记录。
// 关联文件:
//   lib/shared/models/todo.dart

import 'package:reveric/shared/models/todo.dart';

int _todoSequence = 0;

Todo createTodo({
  required String content,
  String status = 'pending',
  String priority = 'medium',
  String sessionId = '',
}) {
  final now = DateTime.now();
  return Todo(
    id: 'todo_${now.millisecondsSinceEpoch}_${++_todoSequence}',
    content: content,
    status: status,
    priority: priority,
    sessionId: sessionId,
    sortOrder: 0,
    createdAt: now,
    updatedAt: now,
  );
}
