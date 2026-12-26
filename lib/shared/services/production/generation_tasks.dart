// 职责: 按来源和作品隔离制作片段的生成任务查询与订阅。
// 关联文件:
//   lib/shared/database/daos/generation_task_dao.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/ai/media/production.dart
//   lib/shared/providers/storyboard.dart

import 'package:drift/drift.dart' hide Column;
import '../../database/app_database.dart';
import '../../database/daos/generation_task_dao.dart';
import '../../models/work_ref.dart';
import 'canvas_service.dart';

abstract interface class ProductionGenerationTasks {
  Stream<List<GenerationTask>> watchSource(String clipId);
  Stream<int> count(String clipId, {bool activeOnly = false});
  Future<GenerationTask?> get(
    String taskId, {
    String? clipId,
    GenerationKind? kind,
  });
  Stream<GenerationTask?> watchTask(String taskId, {required String clipId});
}

final class LocalProductionGenerationTasks
    implements ProductionGenerationTasks {
  LocalProductionGenerationTasks(this._database, this._work) {
    if (_work.source != localSource) {
      throw StateError('workspace.source_unavailable');
    }
  }

  final AppDatabase _database;
  final WorkRef _work;

  GenerationTask? _owned(
    GenerationTask? task,
    String? clipId,
    GenerationKind? kind,
  ) {
    if (task == null ||
        task.novelId != _work.workId ||
        task.sourceType != 'production_clip' ||
        (clipId != null && task.sourceId != clipId) ||
        (kind != null && task.kind != kind)) {
      return null;
    }
    return task;
  }

  @override
  Future<GenerationTask?> get(
    String taskId, {
    String? clipId,
    GenerationKind? kind,
  }) async =>
      _owned(await _database.generationTaskDao.getById(taskId), clipId, kind);

  @override
  Stream<GenerationTask?> watchTask(String taskId, {required String clipId}) =>
      _database.generationTaskDao
          .watchTask(taskId)
          .map((task) => _owned(task, clipId, null));

  @override
  Stream<int> count(String clipId, {bool activeOnly = false}) {
    GenerationTaskDao.validateSource(_work.workId, 'production_clip', clipId);
    final tasks = _database.generationTasks;
    final count = tasks.id.count();
    final query = _database.selectOnly(tasks)
      ..addColumns([count])
      ..where(
        tasks.novelId.equals(_work.workId) &
            tasks.sourceType.equals('production_clip') &
            tasks.sourceId.equals(clipId) &
            tasks.deletedAt.equals(notDeletedSentinel),
      );
    if (activeOnly) {
      query.where(tasks.status.isInValues(GenerationTaskDao.blockingStatuses));
    }
    return query.watchSingle().map((row) => row.read(count)!).distinct();
  }

  @override
  Stream<List<GenerationTask>> watchSource(String clipId) =>
      _database.generationTaskDao.watchSource(
        novelId: _work.workId,
        sourceType: 'production_clip',
        sourceId: clipId,
        skipInvalid: true,
      );
}

extension ProductionGenerationAccess on ProductionCanvasService {
  ProductionGenerationTasks get generationTasks =>
      LocalProductionGenerationTasks(library.database, localWorkRef(novelId));
}
