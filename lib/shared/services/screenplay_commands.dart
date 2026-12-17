// 职责: 在根、季、集的写入入口校验作品和来源，复用剧本服务的编号和删除规则。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/screenplay_service.dart
//   lib/shared/providers/screenplay_providers.dart

import '../database/novel_content_database.dart' show ScreenplayRow;
import '../models/optional.dart';
import '../models/screenplay.dart';
import '../models/work_ref.dart';
import 'screenplay_service.dart';

abstract interface class ScreenplayCommands {
  Future<ScreenplayRow> updateSettings(
    WorkRef work, {
    Optional<String> ratio = const Optional.absent(),
    Optional<String> resolution = const Optional.absent(),
  });
  Future<CreatedSeason> createInitialStructure(
    WorkRef work, {
    int? plannedEpisodeCount,
  });
  Future<CreatedSeason> createSeason(
    ScreenplayRef target, {
    String title = '',
    int? plannedEpisodeCount,
  });
  Future<void> updateSeason(
    SeasonRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<int?> plannedEpisodeCount = const Optional.absent(),
  });
  Future<void> moveSeason(SeasonRef target, int seasonNumber);
  Future<void> deleteSeason(SeasonRef target);
  Future<String> createEpisode(SeasonRef target, {String title = ''});
  Future<void> updateEpisode(
    EpisodeRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<int> episodeNumber = const Optional.absent(),
    Optional<String> targetSeasonId = const Optional.absent(),
  });
  Future<void> deleteEpisode(EpisodeRef target);
}

final class LocalScreenplayCommands implements ScreenplayCommands {
  const LocalScreenplayCommands(this._service);

  final ScreenplayService _service;

  void _check(WorkRef work) {
    if (work.source != localSource) {
      throw StateError('workspace.read_only');
    }
    if (work.workId != _service.novelId) {
      throw StateError('screenplay.work_mismatch');
    }
  }

  @override
  Future<ScreenplayRow> updateSettings(
    WorkRef work, {
    Optional<String> ratio = const Optional.absent(),
    Optional<String> resolution = const Optional.absent(),
  }) {
    _check(work);
    return _service.updateSettings(ratio: ratio, resolution: resolution);
  }

  @override
  Future<CreatedSeason> createInitialStructure(
    WorkRef work, {
    int? plannedEpisodeCount,
  }) {
    _check(work);
    return _service.createInitialStructure(
      plannedEpisodeCount: plannedEpisodeCount,
    );
  }

  @override
  Future<CreatedSeason> createSeason(
    ScreenplayRef target, {
    String title = '',
    int? plannedEpisodeCount,
  }) {
    _check(target.work);
    return _service.createSeason(
      screenplayId: target.screenplayId,
      title: title,
      plannedEpisodeCount: plannedEpisodeCount,
    );
  }

  @override
  Future<void> updateSeason(
    SeasonRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<int?> plannedEpisodeCount = const Optional.absent(),
  }) {
    _check(target.work);
    return _service.updateSeason(
      seasonId: target.seasonId,
      title: title,
      plannedEpisodeCount: plannedEpisodeCount,
    );
  }

  @override
  Future<void> moveSeason(SeasonRef target, int seasonNumber) {
    _check(target.work);
    return _service.moveSeason(target.seasonId, seasonNumber);
  }

  @override
  Future<void> deleteSeason(SeasonRef target) {
    _check(target.work);
    return _service.deleteSeason(target.seasonId);
  }

  @override
  Future<String> createEpisode(SeasonRef target, {String title = ''}) {
    _check(target.work);
    return _service.createEpisode(seasonId: target.seasonId, title: title);
  }

  @override
  Future<void> updateEpisode(
    EpisodeRef target, {
    Optional<String> title = const Optional.absent(),
    Optional<int> episodeNumber = const Optional.absent(),
    Optional<String> targetSeasonId = const Optional.absent(),
  }) {
    _check(target.work);
    return _service.updateEpisode(
      episodeId: target.episodeId,
      title: title,
      episodeNumber: episodeNumber,
      targetSeasonId: targetSeasonId,
    );
  }

  @override
  Future<void> deleteEpisode(EpisodeRef target) {
    _check(target.work);
    return _service.deleteEpisode(target.episodeId);
  }
}
