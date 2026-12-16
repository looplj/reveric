// 职责: 定义按来源与作品身份发起的作品用户操作契约，并提供只接受本机来源的实现。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/models/optional.dart
//   lib/shared/models/novel_cover_input.dart
//   lib/shared/services/novel_write.dart
//   lib/shared/providers/novel_providers.dart

import '../models/content_kind.dart';
import '../models/novel_cover_input.dart';
import '../models/optional.dart';
import '../models/work_ref.dart';
import 'novel_write.dart';

/// 只收用户或外部入口发起的作品操作；字数、编辑时间等内部记账仍直接走 [NovelWriteService]。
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

  /// 首页快速创建短剧剧本；书架上已有同名作品时自动追加序号。
  Future<String> createQuickStartScreenplay({required String defaultTitle});

  /// [defaultTitle] 由界面本地化；书架上已有同名作品时自动追加序号。
  Future<String> createCanvas({required String defaultTitle});

  Future<void> clearNovelDraft(WorkRef work);

  Future<void> deleteNovel(WorkRef work);

  Future<void> updateNovelStatus({
    required WorkRef work,
    required String status,
  });

  /// 按字段部分更新；未提供的字段保持当前值，`cover` 为 `present(null)` 时移除封面。
  Future<void> updateNovel({
    required WorkRef work,
    Optional<String> title = const Optional.absent(),
    Optional<String> description = const Optional.absent(),
    Optional<String> authorName = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<List<String>> tags = const Optional.absent(),
    Optional<String> type = const Optional.absent(),
    Optional<String?> sourceNovelId = const Optional.absent(),
    Optional<NovelCoverInput?> cover = const Optional.absent(),
  });
}

final class LocalNovelCommands implements NovelCommands {
  const LocalNovelCommands(
    this._novelWriteService, {
    this.source = localSource,
  });

  final NovelWriteService _novelWriteService;
  final SourceRef source;

  void _check(WorkRef work) {
    if (work.source != source) {
      throw StateError('novel.source_mismatch');
    }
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
  Future<String> createQuickStartScreenplay({required String defaultTitle}) {
    return _novelWriteService.createQuickStartScreenplay(
      defaultTitle: defaultTitle,
    );
  }

  @override
  Future<String> createCanvas({required String defaultTitle}) {
    return _novelWriteService.createCanvas(defaultTitle: defaultTitle);
  }

  @override
  Future<void> clearNovelDraft(WorkRef work) {
    _check(work);
    return _novelWriteService.clearNovelDraft(work.workId);
  }

  @override
  Future<void> deleteNovel(WorkRef work) async {
    _check(work);
    if (!await _novelWriteService.deleteNovel(work.workId)) {
      throw StateError('workspace.work_unavailable');
    }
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
    Optional<String> title = const Optional.absent(),
    Optional<String> description = const Optional.absent(),
    Optional<String> authorName = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<List<String>> tags = const Optional.absent(),
    Optional<String> type = const Optional.absent(),
    Optional<String?> sourceNovelId = const Optional.absent(),
    Optional<NovelCoverInput?> cover = const Optional.absent(),
  }) {
    _check(work);
    return _novelWriteService.updateNovel(
      novelId: work.workId,
      title: title,
      description: description,
      authorName: authorName,
      category: category,
      tags: tags,
      type: type,
      sourceNovelId: sourceNovelId,
      cover: cover,
    );
  }
}
