// 职责: 按作品恢复、修复并串行持久化剧本工作区选择。
// 关联文件:
//   lib/shared/models/screenplay_workspace_state.dart
//   lib/shared/database/daos/app_state_dao.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/providers/novel_providers.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/json.md

import 'dart:async';
import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../logger/app_logger.dart';
import '../models/screenplay.dart';
import '../models/screenplay_workspace_state.dart';
import '../models/work_ref.dart';
import 'novel_providers.dart';
import 'screenplay_providers.dart';

part 'screenplay_workspace_state_provider.g.dart';

const String screenplayWorkspaceAppStateKeyPrefix = 'screenplay_workspace:';

String screenplayWorkspaceAppStateKey(String workId) {
  return '$screenplayWorkspaceAppStateKeyPrefix$workId';
}

final _log = AppLogger.forModule('ScreenplayWorkspaceState');

@riverpod
class ScreenplayWorkspaceStateController
    extends _$ScreenplayWorkspaceStateController {
  late Future<void> _restoreFuture;
  Future<void> _writeChain = Future<void>.value();
  ScreenplayWorkspaceState? _pendingState;

  @override
  ScreenplayWorkspaceState build(WorkRef work) {
    _writeChain = Future<void>.value();
    _pendingState = null;
    final lease = ref.keepAlive();
    _restoreFuture = Future<void>(() async {
      try {
        await _restore();
      } finally {
        lease.close();
      }
    });
    return ScreenplayWorkspaceState.initial();
  }

  // 设备导航偏好保留原有本机键，同 ID 的其他来源不能复用它。
  String get _stateKey => work.source == localSource
      ? screenplayWorkspaceAppStateKey(work.workId)
      : 'screenplay_workspace_source:${jsonEncode([work.source.sourceId, work.workId])}';

  Future<void> get ready => _restoreFuture;

  Future<void> flush() => _writeChain;

  /// 按稳定场次 ID 重新读取父级，跨集移动后仍打开当前正文。
  Future<void> openSceneScript(String sceneId) async {
    final lease = ref.keepAlive();
    try {
      await ready;
      final queries = await ref.read(screenplayQueriesProvider(work).future);
      final target = await queries.getSceneLocation(work, sceneId);
      if (target == null) {
        throw const ScreenplayServiceException(
          'scene_not_found',
          'Scene or its parent is no longer available.',
        );
      }
      update(
        state.copyWith(
          section: ScreenplayWorkspaceSection.script,
          seasonId: target.seasonId,
          episodeId: target.episodeId,
          sceneId: sceneId,
        ),
      );
    } finally {
      lease.close();
    }
  }

  /// 从改动记录按集 ID 打开大纲，同时切换所属季并清除上一集的场次选择。
  Future<void> openEpisodeOutline(String episodeId) async {
    final lease = ref.keepAlive();
    try {
      // 等恢复完成再导航，避免启动时的旧快照把显式选择覆盖回去。
      await ready;
      final queries = await ref.read(screenplayQueriesProvider(work).future);
      final episode = await queries.getEpisode((
        work: work,
        episodeId: episodeId,
      ));
      if (episode == null) {
        throw StateError('Episode $episodeId was not found.');
      }
      update(
        state.copyWith(
          section: ScreenplayWorkspaceSection.outline,
          seasonId: episode.seasonId,
          episodeId: episode.id,
          clearSceneId: true,
        ),
      );
    } finally {
      lease.close();
    }
  }

  void update(ScreenplayWorkspaceState next) {
    if (!state.isHydrated) {
      _pendingState = next;
      state = next;
      return;
    }
    if (state == next) {
      return;
    }
    state = next.copyWith(isHydrated: true);
    _enqueuePersist();
  }

  Future<void> reconcile({int? preferredSeasonIndex}) async {
    final lease = ref.keepAlive();
    try {
      final before = state;
      final repaired = await _reconcileState(
        before,
        preferredSeasonIndex: preferredSeasonIndex,
      );
      if (!ref.mounted || state != before) {
        return;
      }
      if (!_sameSelection(state, repaired) || !state.isHydrated) {
        state = repaired;
        _enqueuePersist();
      }
    } finally {
      lease.close();
    }
  }

  Future<void> _restore() async {
    final key = _stateKey;
    ScreenplayWorkspaceState restored;
    try {
      final raw = await ref.read(appDatabaseProvider).appStateDao.get(key);
      restored = raw == null || raw.trim().isEmpty
          ? ScreenplayWorkspaceState.initial()
          : ScreenplayWorkspaceState.fromJson(
              Map<String, dynamic>.from(jsonDecode(raw) as Map),
            );
    } catch (error, stackTrace) {
      _log.error(
        '[DB] table=app_states operation=SELECT id=$key failed',
        error: error,
        stackTrace: stackTrace,
      );
      restored = ScreenplayWorkspaceState.initial();
    }
    // 恢复期间收到的显式选择优先，旧目录查询不得把它覆盖。
    ScreenplayWorkspaceState? pending;
    do {
      pending = _pendingState;
      restored = await _reconcileState(pending ?? restored);
    } while (ref.mounted && pending != _pendingState);
    if (!ref.mounted) {
      return;
    }
    _pendingState = null;
    state = restored;
    _enqueuePersist();
  }

  Future<ScreenplayWorkspaceState> _reconcileState(
    ScreenplayWorkspaceState candidate, {
    int? preferredSeasonIndex,
  }) async {
    final queries = await ref.read(screenplayQueriesProvider(work).future);
    final index = await queries.getWorkspaceIndex(work);
    return reconcileScreenplayWorkspaceState(
      state: candidate,
      seasonIds: index.seasonIds,
      episodeIdsBySeason: index.episodeIdsBySeason,
      sceneIdsByEpisode: index.sceneIdsByEpisode,
      preferredSeasonIndex: preferredSeasonIndex,
    );
  }

  void _enqueuePersist() {
    final snapshot = state;
    final key = _stateKey;
    final lease = ref.keepAlive();
    _writeChain = _writeChain.then((_) async {
      try {
        await ref
            .read(appDatabaseProvider)
            .appStateDao
            .set(key: key, value: jsonEncode(snapshot.toJson()));
      } catch (error, stackTrace) {
        _log.error(
          '[DB] table=app_states operation=UPSERT id=$key failed',
          error: error,
          stackTrace: stackTrace,
        );
      } finally {
        lease.close();
      }
    });
    unawaited(_writeChain);
  }
}

bool _sameSelection(
  ScreenplayWorkspaceState left,
  ScreenplayWorkspaceState right,
) {
  return left.section == right.section &&
      left.seasonId == right.seasonId &&
      left.episodeId == right.episodeId &&
      left.sceneId == right.sceneId;
}
