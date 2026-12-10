// 职责: 定义按来源与作品身份发起的作品用户操作契约，并提供只接受本机来源的实现。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/novel_write.dart
//   lib/shared/services/novel_queries.dart
//   lib/shared/providers/novel_providers.dart

import '../database/app_database.dart' show Novel;
import '../models/content_kind.dart';
import '../models/work_ref.dart';
import 'novel_write.dart';
import 'novel_queries.dart';

/// 只收用户发起的作品操作；字数、编辑时间等内部记账仍直接走 [NovelWriteService]。
abstract interface class NovelCommands {
  Future<String> createNovel({
    required String title,
    required String description,
    String? authorName,
    String? coverSourcePath,
    List<String>? tags,
    String? category,
    String? type,
    String contentKind = contentKindNovel,
    String? sourceNovelId,
    int? plannedEpisodeCount,
    bool setNovelOnboardingEligible = true,
    bool draft = false,
  });

  Future<String> createQuickStartNovel({required String untitledTitle});

  Future<void> clearNovelDraft(WorkRef work);

  Future<void> deleteNovel(WorkRef work);

  Future<void> updateNovelStatus({
    required WorkRef work,
    required String status,
  });

  Future<void> updateNovel({
    required WorkRef work,
    required String title,
    required String description,
    String? authorName,
    String? coverSourcePath,
    String? coverAssetId,
    required bool removeCover,
    List<String>? tags,
    String? category,
    String? type,
    bool updateSourceNovel = false,
    String? sourceNovelId,
  });
}

final class LocalNovelCommands implements NovelCommands {
  const LocalNovelCommands(
    this._novelWriteService,
    this._queries, {
    this.source = localSource,
  });

  final NovelWriteService _novelWriteService;
  final NovelQueries _queries;
  final SourceRef source;

  void _check(WorkRef work) {
    if (work.source != source) {
      throw StateError('novel.source_mismatch');
    }
  }

  /// 删除和编辑要基于库里的当前记录，而不是页面手里可能过期的副本。
  Future<Novel> _resolve(WorkRef work) async {
    _check(work);
    final novel = await _queries.getWork(work);
    if (novel == null) {
      throw StateError('workspace.work_unavailable');
    }
    return novel;
  }

  @override
  Future<String> createNovel({
    required String title,
    required String description,
    String? authorName,
    String? coverSourcePath,
    List<String>? tags,
    String? category,
    String? type,
    String contentKind = contentKindNovel,
    String? sourceNovelId,
    int? plannedEpisodeCount,
    bool setNovelOnboardingEligible = true,
    bool draft = false,
  }) {
    return _novelWriteService.createNovel(
      title: title,
      description: description,
      authorName: authorName,
      coverSourcePath: coverSourcePath,
      tags: tags,
      category: category,
      type: type,
      contentKind: contentKind,
      sourceNovelId: sourceNovelId,
      plannedEpisodeCount: plannedEpisodeCount,
      setNovelOnboardingEligible: setNovelOnboardingEligible,
      draft: draft,
    );
  }

  @override
  Future<String> createQuickStartNovel({required String untitledTitle}) {
    return _novelWriteService.createQuickStartNovel(
      untitledTitle: untitledTitle,
    );
  }

  @override
  Future<void> clearNovelDraft(WorkRef work) {
    _check(work);
    return _novelWriteService.clearNovelDraft(work.workId);
  }

  @override
  Future<void> deleteNovel(WorkRef work) async {
    await _novelWriteService.deleteNovel(await _resolve(work));
  }

  @override
  Future<void> updateNovelStatus({
    required WorkRef work,
    required String status,
  }) {
    _check(work);
    return _novelWriteService.updateNovelStatus(
      novelId: work.workId,
      status: status,
    );
  }

  @override
  Future<void> updateNovel({
    required WorkRef work,
    required String title,
    required String description,
    String? authorName,
    String? coverSourcePath,
    String? coverAssetId,
    required bool removeCover,
    List<String>? tags,
    String? category,
    String? type,
    bool updateSourceNovel = false,
    String? sourceNovelId,
  }) async {
    await _novelWriteService.updateNovel(
      novel: await _resolve(work),
      title: title,
      description: description,
      authorName: authorName,
      coverSourcePath: coverSourcePath,
      coverAssetId: coverAssetId,
      removeCover: removeCover,
      tags: tags,
      category: category,
      type: type,
      updateSourceNovel: updateSourceNovel,
      sourceNovelId: sourceNovelId,
    );
  }
}
