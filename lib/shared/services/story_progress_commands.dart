// 职责: 校验故事进度写入的来源与作品，区分整份写入与基于当前版本的编辑。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/providers/story_progress_providers.dart

import '../database/novel_content_database.dart';
import '../models/optional.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';

abstract interface class StoryProgressCommands {
  /// 编年史者整份写入。内容未变时返回 false，不产生额外历史版本。
  Future<bool> write(WorkRef work, {required String content});

  /// 人工编辑或 Agent 精确替换。首次从空状态编辑时 expectedId 为 null。
  Future<void> edit(
    WorkRef work, {
    required String? expectedId,
    required String content,
  });
}

final class LocalStoryProgressCommands implements StoryProgressCommands {
  const LocalStoryProgressCommands(this._content);

  final NovelContentService _content;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _content.novelId) {
      throw StateError('story_progress.work_mismatch');
    }
  }

  @override
  Future<bool> write(WorkRef work, {required String content}) {
    _check(work);
    if (content.trim().isEmpty) {
      throw ArgumentError('story_progress.empty_content');
    }
    return _content.writeCurrentStateSnapshot(content: content);
  }

  @override
  Future<void> edit(
    WorkRef work, {
    required String? expectedId,
    required String content,
  }) {
    _check(work);
    return _content.writeCurrentStateSnapshot(
      content: content,
      createdBy: novelStateSnapshotCreatedByUser,
      expectedId: Optional.present(expectedId),
    );
  }
}
