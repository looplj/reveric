// 职责: 按作品与剧集读取分集大纲中的场次、节拍和节拍详情。
// 关联文件:
//   lib/shared/database/novel_content_daos/screenplay_dao.dart
//   lib/shared/providers/screenplay_outline_providers.dart
//   lib/shared/services/screenplay_queries.dart

import '../database/novel_content_database.dart';
import '../database/novel_content_daos/screenplay_dao.dart';
import '../models/screenplay.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';

/// 大纲正文是剧集记录的一部分，编辑器与目录共用剧集查询。
abstract interface class ScreenplayOutlineQueries {
  Stream<List<ScreenplayOutlineEntry>> watchOutline(EpisodeRef target);
  Stream<List<ScreenplayBeatSummary>> watchBeats(EpisodeRef target);
  Future<ScreenplayBeatRow?> getBeat(BeatRef target);
}

final class LocalScreenplayOutlineQueries implements ScreenplayOutlineQueries {
  const LocalScreenplayOutlineQueries(this._content);

  final NovelContentService _content;

  ScreenplayDao _dao(WorkRef work) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('screenplay.work_mismatch');
    }
    return _content.database.screenplayDao;
  }

  @override
  Stream<List<ScreenplayOutlineEntry>> watchOutline(EpisodeRef target) =>
      _dao(target.work).watchOutline(target.episodeId);

  @override
  Stream<List<ScreenplayBeatSummary>> watchBeats(EpisodeRef target) =>
      _dao(target.work).watchBeats(target.episodeId);

  @override
  Future<ScreenplayBeatRow?> getBeat(BeatRef target) =>
      _dao(target.work).getBeat(target.beatId);
}
