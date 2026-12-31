// 职责: AI 聊天消息数据访问对象 — 封装所有 AI 聊天消息相关的数据库操作
// 关联文件:
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/ai/session_persistence.dart
//   lib/shared/services/ai/tools_run.dart

import 'dart:convert';

import 'package:drift/drift.dart';

import '../message_upsert.dart';
import '../novel_content_database.dart';
import '../../logger/app_logger.dart';
import '../../models/ai_chat_models.dart';

part 'ai_chat_message_dao.drift.dart';

@DriftAccessor(tables: [AiChatMessages])
class AiChatMessageDao extends DatabaseAccessor<NovelContentDatabase>
    with _$AiChatMessageDaoMixin {
  AiChatMessageDao(super.db);

  // 只弱引用活跃会话的已提交快照。消息按 copyWith 更新，换序或换对象都要重新比较。
  // 即使快照失效或消息由编解码重建，SQL 仍会逐字段核对。
  final _saved = <String, List<WeakReference<AiMessage>>>{};

  Future<bool> hasSavedMessages(String sessionId) async {
    final query = selectOnly(aiChatMessages)
      ..addColumns([aiChatMessages.id])
      ..where(aiChatMessages.sessionId.equals(sessionId))
      ..limit(1);
    return (await query.get()).isNotEmpty;
  }

  Future<AiChatMessage?> getInSession(String sessionId, String id) {
    return (select(aiChatMessages)
          ..where((t) => t.sessionId.equals(sessionId) & t.id.equals(id)))
        .getSingleOrNull();
  }

  /// Stable keyset batches; the caller projects and filters saved blocks.
  Future<List<AiChatMessage>> scanForTools({
    String? sessionId,
    AiChatMessage? after,
    bool descending = false,
  }) {
    final query = select(aiChatMessages);
    if (sessionId != null) {
      query.where((t) => t.sessionId.equals(sessionId));
    }
    if (after != null) {
      query.where((t) {
        final idAfter = descending
            ? t.id.isSmallerThanValue(after.id)
            : t.id.isBiggerThanValue(after.id);
        final dateAfter = descending
            ? t.createdAt.isSmallerThanValue(after.createdAt)
            : t.createdAt.isBiggerThanValue(after.createdAt);
        var condition =
            dateAfter | (t.createdAt.equals(after.createdAt) & idAfter);
        if (sessionId != null) {
          final sequenceAfter = descending
              ? t.sequence.isSmallerThanValue(after.sequence)
              : t.sequence.isBiggerThanValue(after.sequence);
          condition =
              sequenceAfter | (t.sequence.equals(after.sequence) & condition);
        }
        return condition;
      });
    }
    final mode = descending ? OrderingMode.desc : OrderingMode.asc;
    query
      ..orderBy([
        if (sessionId != null)
          (t) => OrderingTerm(expression: t.sequence, mode: mode),
        (t) => OrderingTerm(expression: t.createdAt, mode: mode),
        (t) => OrderingTerm(expression: t.id, mode: mode),
      ])
      ..limit(200);
    return query.get();
  }

  Future<DateTime?> lastActivityForSessions(List<String> ids) async {
    final latest = aiChatMessages.createdAt.max();
    final query = selectOnly(aiChatMessages)
      ..addColumns([latest])
      ..where(aiChatMessages.sessionId.isIn(ids));
    return (await query.getSingle()).read(latest);
  }

  Future<int> deleteCleanupSessions(List<String> ids) async {
    for (final id in ids) {
      _saved.remove(id);
    }
    try {
      return await (delete(
        aiChatMessages,
      )..where((t) => t.sessionId.isIn(ids))).go();
    } catch (error, stackTrace) {
      AppLogger.forModule('DB').error(
        '[DB] table=ai_chat_messages op=DELETE_EXPIRED_SESSIONS ids=$ids',
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  Future<List<AiChatMessage>> getBySession(String sessionId) {
    return (select(aiChatMessages)
          ..where((table) => table.sessionId.equals(sessionId))
          ..orderBy([
            (table) => OrderingTerm(expression: table.sequence),
            (table) => OrderingTerm(expression: table.createdAt),
          ]))
        .get();
  }

  Stream<List<AiChatMessage>> watchBySession(String sessionId) {
    return (select(aiChatMessages)
          ..where((table) => table.sessionId.equals(sessionId))
          ..orderBy([
            (table) => OrderingTerm(expression: table.sequence),
            (table) => OrderingTerm(expression: table.createdAt),
          ]))
        .watch();
  }

  /// 只反序列化可能包含此调用的消息。调用方在事务内复核 block 的实际身份。
  Future<List<AiChatMessage>> toolCallCandidates(
    String sessionId,
    String callId,
  ) {
    return (select(aiChatMessages)..where(
          (t) =>
              t.sessionId.equals(sessionId) &
              FunctionCallExpression<int>('instr', [
                t.blocks,
                Variable.withString(jsonEncode(callId)),
              ]).isBiggerThanValue(0),
        ))
        .get();
  }

  Future<void> saveSnapshot({
    required String sessionId,
    required List<AiMessage> messages,
    required bool sync,
  }) async {
    // 先取走上次基线，并发保存不能跳过前一个尚未提交的更新。
    final previous = _saved.remove(sessionId);
    final next = <WeakReference<AiMessage>>[];
    final changes = <AiChatMessagesCompanion>[];
    for (final (i, msg) in messages.indexed) {
      if (previous != null &&
          i < previous.length &&
          identical(previous[i].target, msg)) {
        next.add(previous[i]);
        continue;
      }
      next.add(WeakReference(msg));
      changes.add(
        AiChatMessagesCompanion.insert(
          id: msg.id,
          sessionId: sessionId,
          role: msg.role.name,
          type: Value(msg.type.name),
          content: Value(msg.content),
          blocks: Value(msg.blocks.isEmpty ? null : msg.blocks),
          metadata: Value(msg.metadata),
          inputTokens: Value(msg.usage?.inputTokens ?? 0),
          outputTokens: Value(msg.usage?.outputTokens ?? 0),
          cacheReadTokens: Value(msg.usage?.cacheReadTokens ?? 0),
          cacheWriteTokens: Value(msg.usage?.cacheWriteTokens ?? 0),
          reasoningTokens: Value(msg.usage?.reasoningTokens ?? 0),
          sequence: Value(i),
          createdAt: Value(msg.timestamp),
        ),
      );
    }
    // 外层事务仍可回滚，不能用其结果跳过后续保存。
    final pending = <WeakReference<AiMessage>>[];
    if (!attachedDatabase.isInTransaction && next.isNotEmpty) {
      // 新会话只清理消息已全部释放的快照。空列表代表写入中，不能淘汰。
      if (previous == null) {
        _saved.removeWhere(
          (_, refs) =>
              refs.isNotEmpty && refs.every((ref) => ref.target == null),
        );
      }
      _saved[sessionId] = pending;
    }
    var saved = false;
    try {
      await _writeMessages(
        changes,
        syncSessionId: sync ? sessionId : null,
        keepIds: sync ? messages.map((m) => m.id).toList() : const [],
      );
      saved = true;
    } finally {
      if (identical(_saved[sessionId], pending)) {
        if (saved) {
          _saved[sessionId] = next;
        } else {
          _saved.remove(sessionId);
        }
      }
    }
  }

  Future<void> replace({
    required String sessionId,
    required List<AiChatMessagesCompanion> messages,
  }) async {
    await syncSession(sessionId: sessionId, messages: messages);
  }

  Future<void> upsertSessionMessages({
    required List<AiChatMessagesCompanion> messages,
  }) async {
    for (final row in messages) {
      _saved.remove(row.sessionId.value);
    }
    await _writeMessages(messages);
  }

  Future<void> syncSession({
    required String sessionId,
    required List<AiChatMessagesCompanion> messages,
  }) async {
    _saved.remove(sessionId);
    await _writeMessages(
      messages,
      syncSessionId: sessionId,
      keepIds: messages.map((message) => message.id.value).toList(),
    );
  }

  Future<void> _writeMessages(
    List<AiChatMessagesCompanion> messages, {
    String? syncSessionId,
    List<String> keepIds = const [],
  }) async {
    if (messages.isEmpty && syncSessionId == null) {
      return;
    }
    // Drift 在开启批次事务前构造 SQL 和参数，消息序列化不占用写连接。
    await batch((batch) {
      if (messages.isNotEmpty) {
        upsertChangedMessages(batch, aiChatMessages, messages);
      }
      if (syncSessionId != null) {
        batch.deleteWhere(aiChatMessages, (table) {
          final session = table.sessionId.equals(syncSessionId);
          return keepIds.isEmpty
              ? session
              : session & table.id.isNotIn(keepIds);
        });
      }
    });
  }

  Future<void> deleteBySession(String sessionId) async {
    _saved.remove(sessionId);
    await (delete(
      aiChatMessages,
    )..where((table) => table.sessionId.equals(sessionId))).go();
  }

  /// 获取所有消息（用于 Usage 统计）
  Future<List<AiChatMessage>> getAllMessages() {
    return select(aiChatMessages).get();
  }

  /// 按消息 id 取完整内容。
  Future<AiChatMessage?> getById(String id) {
    return (select(
      aiChatMessages,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// 在 [sessionId] 范围内对 [query] 做 LIKE 检索。
  ///
  /// [roles] 非空时按角色过滤（如 `['user', 'assistant']`）。
  /// [excludeToolResult] 为 true 时排除 `type='tool_result'` 的消息（默认 true）。
  /// [limit] 默认 20。
  /// LIKE 过滤与 limit 在 SQL 层完成（遵循 db-query-aggregation 规则）。
  Future<List<AiChatMessage>> searchInSession(
    String sessionId,
    String query, {
    List<String>? roles,
    bool excludeToolResult = true,
    int limit = 20,
  }) {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return Future.value(const <AiChatMessage>[]);
    }
    final pattern = '%$trimmed%';
    final stmt = select(aiChatMessages)
      ..where((t) => t.sessionId.equals(sessionId) & t.content.like(pattern));
    if (roles != null && roles.isNotEmpty) {
      stmt.where((t) => t.role.isIn(roles));
    }
    if (excludeToolResult) {
      stmt.where((t) => t.type.isNotIn(const ['tool_result']));
    }
    stmt
      ..orderBy([
        (t) => OrderingTerm(expression: t.sequence),
        (t) => OrderingTerm(expression: t.createdAt),
      ])
      ..limit(limit);
    return stmt.get();
  }
}
