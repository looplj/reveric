// 职责: 将本地 MCP 调用限定到目标作品，绑定内容服务与变更历史，并等待借用释放。
// 关联文件:
//   lib/shared/services/ai/tools_cross_work.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/services/novel_write.dart
//   lib/shared/services/working_overlay.dart
import 'dart:async';

import '../../database/app_database.dart';
import '../../database/novel_content_database.dart';
import '../../localization/locale_keys.dart';
import '../../models/optional.dart';
import '../ai/tools.dart';
import '../image_library_service.dart';
import '../novel_write.dart';
import '../novel_content.dart';
import '../production/canvas_service.dart';
import '../production/library_service.dart';
import '../storyboard/service.dart';
import '../working_overlay.dart';

class McpWorkAccess implements CrossWorkAccess {
  McpWorkAccess({
    required this._database,
    required this._novelWriteService,
    required this._mediaLibrary,
    this._imageLibrary,
  }) {
    _resolver = CrossWorkResolver(
      appDatabase: _database,
      leaseBuilder: _createLease,
    );
  }

  final AppDatabase _database;
  final NovelWriteService _novelWriteService;
  final MediaLibraryService Function() _mediaLibrary;
  final ImageLibraryService? _imageLibrary;
  late final CrossWorkResolver _resolver;
  final _borrows = <String, Set<Completer<void>>>{};
  final _paused = <String, int>{};
  final _onClosing = <Future<void> Function(String)>{};

  void Function() onWorkClosing(Future<void> Function(String) callback) {
    _onClosing.add(callback);
    return () => _onClosing.remove(callback);
  }

  @override
  String? get currentWorkId => null;

  @override
  Future<List<CrossWorkDescriptor>> listWorks() => _resolver.listWorks();

  @override
  Future<CrossWorkLease> acquire(String workId) async {
    if (_paused.containsKey(workId)) {
      throw const CrossWorkAccessException(
        'work_unavailable',
        'The work is closing.',
      );
    }
    final borrow = Completer<void>();
    final active = _borrows.putIfAbsent(workId, () => {});
    active.add(borrow);
    void releaseBorrow() {
      active.remove(borrow);
      if (active.isEmpty) {
        _borrows.remove(workId);
      }
      borrow.complete();
    }

    try {
      final lease = await _resolver.acquire(workId);
      return CrossWorkLease(
        work: lease.work,
        service: lease.service,
        workingOverlay: lease.workingOverlay,
        novelWriter: lease.novelWriter,
        createLocationCallback: lease.createLocationCallback,
        commitAiChanges: lease.commitAiChanges,
        productionStyleServiceBuilder: lease.productionStyleServiceBuilder,
        release: () async {
          try {
            await lease.release();
          } finally {
            releaseBorrow();
          }
        },
      );
    } catch (_) {
      releaseBorrow();
      rethrow;
    }
  }

  Future<T> whileWorkClosed<T>(
    String workId,
    Future<T> Function() action,
  ) async {
    _paused.update(workId, (count) => count + 1, ifAbsent: () => 1);
    try {
      await Future.wait([
        for (final close in _onClosing.toList()) close(workId),
        for (final borrow in _borrows[workId] ?? <Completer<void>>{})
          borrow.future,
      ]);
      return await action();
    } finally {
      final remaining = _paused[workId]! - 1;
      if (remaining == 0) {
        _paused.remove(workId);
      } else {
        _paused[workId] = remaining;
      }
    }
  }

  CrossWorkLease _createLease(
    CrossWorkDescriptor work,
    NovelContentDatabase database,
  ) {
    final service = NovelContentService(
      database,
      novelWriteService: _novelWriteService,
      imageLibraryService: _imageLibrary,
    ).forNovel(work.workId);
    final overlay = WorkingOverlayService(
      database,
      service,
      novelWriteService: _novelWriteService,
      readNovel: _database.novelDao.get,
    ).forNovel(work.workId);
    return CrossWorkLease(
      work: work,
      service: service,
      workingOverlay: overlay,
      novelWriter: (fields) => _novelWriteService.updateNovelMetadata(
        novelId: work.workId,
        title: Optional.ofNullable(fields['title'] as String?),
        authorName: Optional.ofNullable(fields['author_name'] as String?),
        description: Optional.ofNullable(fields['description'] as String?),
        category: Optional.ofNullable(fields['category'] as String?),
        tags: Optional.ofNullable(fields['tags'] as List<String>?),
        status: Optional.ofNullable(fields['status'] as String?),
        draft: Optional.ofNullable(fields['draft'] as bool?),
      ),
      createLocationCallback: ({required name, description, type, parentId}) =>
          service.locationsService.createLocation(
            name: name,
            description: description ?? '',
            type: type ?? locationTypeGeneric,
            parentId: parentId,
          ),
      productionStyleServiceBuilder: () async => ProductionCanvasService(
        StoryboardService(database, contentKind: work.contentKind),
        _mediaLibrary(),
        work.workId,
      ),
      commitAiChanges: (sessionId) async {
        await overlay.commitActiveAiChangesForSession(
          sessionId,
          message: LocaleKeys.historyCommitMessageAutoCommitAiChanges,
        );
      },
      release: database.close,
    );
  }
}
