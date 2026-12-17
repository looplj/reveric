// 职责: 按作品身份读取剧本根、季集、工作区目录和统计。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/database/novel_content_daos/screenplay_dao.dart

import '../database/novel_content_database.dart';
import '../database/novel_content_daos/screenplay_dao.dart';
import '../models/screenplay.dart';
import '../models/work_ref.dart';
import 'novel_content.dart';

abstract interface class ScreenplayQueries {
  Future<ScreenplayRow?> getRoot(WorkRef work);
  Stream<ScreenplayRow?> watchRoot(WorkRef work);
  Future<ScreenplaySeasonRow?> getSeason(SeasonRef target);
  Future<List<ScreenplaySeasonRow>> getSeasons(ScreenplayRef target);
  Stream<List<ScreenplaySeasonRow>> watchSeasons(ScreenplayRef target);
  Future<ScreenplayEpisodeRow?> getEpisode(EpisodeRef target);
  Stream<ScreenplayEpisodeRow?> watchEpisode(EpisodeRef target);
  Future<List<ScreenplayEpisodeRow>> getEpisodes(SeasonRef target);
  Stream<List<ScreenplayEpisodeRow>> watchEpisodes(SeasonRef target);
  Future<List<ScreenplayEpisodeRow>> getEpisodesOfScreenplay(
    ScreenplayRef target,
  );
  Stream<List<ScreenplayEpisodeRow>> watchEpisodesOfScreenplay(
    ScreenplayRef target,
  );
  Future<ScreenplayOverview> getOverview(
    ScreenplayRef target, {
    String? seasonId,
  });
  Stream<ScreenplayOverview> watchOverview(
    ScreenplayRef target, {
    String? seasonId,
  });
  Future<({int seasonCount, int episodeCount})> getCounts(ScreenplayRef target);
  Stream<({int seasonCount, int episodeCount})> watchCounts(
    ScreenplayRef target,
  );
  Future<ScreenplayWorkspaceIndex> getWorkspaceIndex(WorkRef work);
  Future<({String seasonId, String episodeId})?> getSceneLocation(
    WorkRef work,
    String sceneId,
  );
}

final class LocalScreenplayQueries implements ScreenplayQueries {
  const LocalScreenplayQueries(this._content);

  final NovelContentService _content;

  ScreenplayDao _dao(WorkRef work) {
    if (work.source != localSource || work.workId != _content.novelId) {
      throw StateError('screenplay.work_mismatch');
    }
    return _content.database.screenplayDao;
  }

  @override
  Future<ScreenplayRow?> getRoot(WorkRef work) => _dao(work).getRoot();

  @override
  Stream<ScreenplayRow?> watchRoot(WorkRef work) => _dao(work).watchRoot();

  @override
  Future<ScreenplaySeasonRow?> getSeason(SeasonRef target) =>
      _dao(target.work).getSeason(target.seasonId);

  @override
  Future<List<ScreenplaySeasonRow>> getSeasons(ScreenplayRef target) =>
      _dao(target.work).getSeasons(target.screenplayId);

  @override
  Stream<List<ScreenplaySeasonRow>> watchSeasons(ScreenplayRef target) =>
      _dao(target.work).watchSeasons(target.screenplayId);

  @override
  Future<ScreenplayEpisodeRow?> getEpisode(EpisodeRef target) =>
      _dao(target.work).getEpisode(target.episodeId);

  @override
  Stream<ScreenplayEpisodeRow?> watchEpisode(EpisodeRef target) =>
      _dao(target.work).watchEpisode(target.episodeId);

  @override
  Future<List<ScreenplayEpisodeRow>> getEpisodes(SeasonRef target) =>
      _dao(target.work).getEpisodes(target.seasonId);

  @override
  Stream<List<ScreenplayEpisodeRow>> watchEpisodes(SeasonRef target) =>
      _dao(target.work).watchEpisodes(target.seasonId);

  @override
  Future<List<ScreenplayEpisodeRow>> getEpisodesOfScreenplay(
    ScreenplayRef target,
  ) => _dao(target.work).getEpisodesOfScreenplay(target.screenplayId);

  @override
  Stream<List<ScreenplayEpisodeRow>> watchEpisodesOfScreenplay(
    ScreenplayRef target,
  ) => _dao(target.work).watchEpisodesOfScreenplay(target.screenplayId);

  @override
  Future<ScreenplayOverview> getOverview(
    ScreenplayRef target, {
    String? seasonId,
  }) => _dao(target.work).getOverview(target.screenplayId, seasonId: seasonId);

  @override
  Stream<ScreenplayOverview> watchOverview(
    ScreenplayRef target, {
    String? seasonId,
  }) =>
      _dao(target.work).watchOverview(target.screenplayId, seasonId: seasonId);

  @override
  Future<({int seasonCount, int episodeCount})> getCounts(
    ScreenplayRef target,
  ) => _dao(target.work).getCounts(target.screenplayId);

  @override
  Stream<({int seasonCount, int episodeCount})> watchCounts(
    ScreenplayRef target,
  ) => _dao(target.work).watchCounts(target.screenplayId);

  @override
  Future<ScreenplayWorkspaceIndex> getWorkspaceIndex(WorkRef work) =>
      _dao(work).getWorkspaceIndex();

  @override
  Future<({String seasonId, String episodeId})?> getSceneLocation(
    WorkRef work,
    String sceneId,
  ) => _dao(work).getSceneLocation(sceneId);
}
