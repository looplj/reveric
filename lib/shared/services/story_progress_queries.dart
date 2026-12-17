// 职责: 按作品查询和订阅当前故事状态与概览所需的规则计数。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/novel_content.dart
//   lib/shared/providers/story_progress_providers.dart

import '../database/novel_content_database.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';

abstract interface class StoryProgressQueries {
  Future<NovelStateSnapshot?> getCurrent(WorkRef work);
  Stream<NovelStateSnapshot?> watchCurrent(WorkRef work);
  Stream<int> watchAgentRuleCount(WorkRef work);
}

final class LocalStoryProgressQueries implements StoryProgressQueries {
  const LocalStoryProgressQueries(this._content);

  final NovelContentService _content;

  void _check(WorkRef work) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('story_progress.work_mismatch');
    }
  }

  @override
  Future<NovelStateSnapshot?> getCurrent(WorkRef work) {
    _check(work);
    return _content.getCurrentStateSnapshot();
  }

  @override
  Stream<NovelStateSnapshot?> watchCurrent(WorkRef work) {
    _check(work);
    return _content.watchCurrentStateSnapshot();
  }

  @override
  Stream<int> watchAgentRuleCount(WorkRef work) {
    _check(work);
    return _content.watchAgentRules().map((rules) => rules.length).distinct();
  }
}
