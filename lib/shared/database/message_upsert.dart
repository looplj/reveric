// 职责: 仅在消息字段变化时更新原行，保留未变消息的行身份。
// 关联文件:
//   lib/shared/database/novel_content_daos/ai_chat_message_dao.dart
//   lib/shared/database/daos/assistant_session_dao.dart

import 'package:drift/drift.dart';

void upsertChangedMessages<T extends Table, D>(
  Batch batch,
  TableInfo<T, D> table,
  Iterable<Insertable<D>> messages,
) {
  final incoming = table.createAlias('excluded').columnsByName;
  final updates = RawValuesInsertable<D>({
    for (final column in table.$columns)
      if (!table.$primaryKey.contains(column))
        column.$name: incoming[column.$name]!,
  });
  // IS NOT 同时比较可空的 blocks 和 metadata，包括清空已有值。
  final changed = Expression.or([
    for (final name in updates.toColumns(true).keys)
      table.columnsByName[name]!.isNotExp(incoming[name]!),
  ]);
  batch.insertAll(
    table,
    messages.map((message) => RawValuesInsertable<D>(message.toColumns(true))),
    onConflict: DoUpdate.withExcluded(
      (_, _) => updates,
      where: (_, _) => changed,
    ),
  );
}
