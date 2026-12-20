// 职责: 按作品读取提交历史，校验版本恢复和对话回滚的归属。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/working_overlay.dart
//   lib/shared/services/ai/session_persistence.dart

import '../database/novel_content_database.dart';
import '../models/ai_chat_models.dart';
import '../models/work_ref.dart';
import 'ai/session_persistence.dart';
import 'working_overlay.dart';

abstract interface class ChangeHistoryQueries {
  Stream<List<ChangeCommit>> watchCommits(WorkRef work, {int? limit});
  Future<List<ChangeCommitItem>> commitItems(
    WorkRef work, {
    required String commitId,
    String? resourceId,
  });
  Future<List<ChangeCommitItem>> resourceHistory(
    WorkRef work, {
    required String resourceId,
    int? limit,
  });
  Future<List<ChangeCommitItem>> pathHistory(
    WorkRef work, {
    required String resourcePath,
    int? limit,
  });
}

abstract interface class ChangeHistoryCommands {
  Future<RestoreResourceResult> rollbackCommit(
    WorkRef work, {
    required String commitId,
    String? resourceId,
  });
  Future<RestoreResourceResult> restoreResourceToCommit(
    WorkRef work, {
    required String commitId,
    required String resourceId,
  });
  Future<TurnRollbackResult> rollbackTurns(
    SessionRef target, {
    required List<String> turnIds,
    required List<AiMessage> retainedMessages,
  });
}

final class LocalChangeHistoryQueries implements ChangeHistoryQueries {
  const LocalChangeHistoryQueries(this._overlay);

  final WorkingOverlayService _overlay;

  WorkingOverlayService _checked(WorkRef work) {
    if (work.source != localSource || work.workId != _overlay.novelId) {
      throw StateError('history.work_mismatch');
    }
    return _overlay;
  }

  @override
  Stream<List<ChangeCommit>> watchCommits(WorkRef work, {int? limit}) =>
      _checked(work).watchChangeCommits(limit: limit);

  @override
  Future<List<ChangeCommitItem>> commitItems(
    WorkRef work, {
    required String commitId,
    String? resourceId,
  }) {
    final overlay = _checked(work);
    return resourceId == null
        ? overlay.getChangeCommitItemsForCommit(commitId)
        : overlay.getChangeCommitItemsForCommitAndResourceId(
            commitId,
            resourceId,
          );
  }

  @override
  Future<List<ChangeCommitItem>> resourceHistory(
    WorkRef work, {
    required String resourceId,
    int? limit,
  }) => _checked(
    work,
  ).getChangeCommitItemsForResourceId(resourceId, limit: limit);

  @override
  Future<List<ChangeCommitItem>> pathHistory(
    WorkRef work, {
    required String resourcePath,
    int? limit,
  }) => _checked(
    work,
  ).getChangeCommitItemsForResource(resourcePath, limit: limit);
}

final class LocalChangeHistoryCommands implements ChangeHistoryCommands {
  const LocalChangeHistoryCommands(
    this._overlay,
    this._persistence,
    this._database,
  );

  final WorkingOverlayService _overlay;
  final AiSessionPersistenceService _persistence;
  final NovelContentDatabase _database;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _overlay.novelId) {
      throw StateError('history.work_mismatch');
    }
  }

  @override
  Future<RestoreResourceResult> rollbackCommit(
    WorkRef work, {
    required String commitId,
    String? resourceId,
  }) {
    _check(work);
    if (resourceId != null && resourceId.trim().isEmpty) {
      throw ArgumentError.value(resourceId, 'resourceId');
    }
    return _overlay.rollbackCommit(commitId: commitId, resourceId: resourceId);
  }

  @override
  Future<RestoreResourceResult> restoreResourceToCommit(
    WorkRef work, {
    required String commitId,
    required String resourceId,
  }) {
    _check(work);
    return _overlay.restoreResourceToCommit(
      commitId: commitId,
      resourceId: resourceId,
    );
  }

  @override
  Future<TurnRollbackResult> rollbackTurns(
    SessionRef target, {
    required List<String> turnIds,
    required List<AiMessage> retainedMessages,
  }) async {
    _check(target.work);
    // 先在应用库核对会话，再进入内容库的回滚事务，避免跨库反向等待。
    final session = await _persistence.getSession(target.sessionId);
    if (session == null || session.novelId != target.work.workId) {
      throw StateError('history.session_unavailable');
    }
    final result = await _overlay.rollbackTurns(
      turnIds: turnIds,
      sessionId: target.sessionId,
    );
    await _persistence.saveMessages(
      sessionId: target.sessionId,
      messages: retainedMessages,
      novelDatabase: _database,
    );
    return result;
  }
}
