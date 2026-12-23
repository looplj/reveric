// 职责: 在作品所属来源执行会话历史操作，区分面板激活和只读订阅。
// 关联文件:
//   lib/shared/providers/session_access.dart
//   lib/shared/services/ai/session_persistence.dart
//   lib/shared/services/ai/handoff_service.dart
//   lib/mobile/widgets/chat_session_binding.dart

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/app_database.dart' show AiChatSession;
import '../../logger/app_logger.dart';
import '../../models/ai_session_mode.dart';
import '../../models/work_ref.dart';
import '../../providers/ai_providers.dart'
    show aiChatRuntimeProvider, aiChatSessionProvider;
import '../../providers/async_read.dart';
import '../../providers/chat_continue_offer_provider.dart';
import '../../providers/novel_providers.dart';
import 'handoff_service.dart';
import 'session_persistence.dart';

final _log = AppLogger.forModule('SessionHistory');

typedef ChatContinuation = ({AiChatSession? source, bool busy});

abstract interface class SessionHistoryActions {
  Future<String?> preferredId();
  Future<bool> exists(String id);
  void Function() bind(String id, {required bool activate});
  Future<void> delete(String id);
  Future<String> fork(
    String id, {
    required String through,
    required String titleSuffix,
  });
  Future<AiChatSession?> resolveReference(String id);
  Future<({bool hasMessages, bool busy})> continuationStatus(String id);
  Future<ChatContinuation> continuation(String id);
  Future<void> offerContinuation(String id, String title);
}

final class LocalSessionHistoryActions implements SessionHistoryActions {
  const LocalSessionHistoryActions(this._container, this._work);

  final ProviderContainer _container;
  final WorkRef _work;

  // 面板已订阅时与页面共用一个作品快照。模式切换等独立入口只在解析时持有订阅。
  Future<String?> _path() async {
    final novel = await _container.readFuture(novelProvider(_work).future);
    return novel?.contentDatabasePath;
  }

  AiSessionPersistenceService _service(String? path) => _container.read(
    aiSessionPersistenceServiceProvider(
      novelId: _work.workId,
      databasePath: path,
    ),
  );

  @override
  Future<String?> preferredId() async =>
      (await _service(await _path()).getPreferredSession())?.id;

  @override
  Future<bool> exists(String id) async =>
      await _service(null).getSession(id) != null;

  @override
  Future<void> delete(String id) async =>
      _service(await _path()).deleteSession(id);

  @override
  Future<String> fork(
    String id, {
    required String through,
    required String titleSuffix,
  }) async {
    final path = await _path();
    if (path == null || path.isEmpty) {
      throw StateError('workspace.work_unavailable');
    }
    return _service(path).forkSession(
      sourceSessionId: id,
      cutAtSourceId: through,
      titleSuffix: titleSuffix,
      novelDatabase: _container.read(novelContentDatabaseProvider(path)),
    );
  }

  @override
  Future<AiChatSession?> resolveReference(String id) async {
    final source = await _container
        .read(appDatabaseProvider)
        .aiChatSessionDao
        .getById(id);
    if (source == null || source.novelId == _work.workId) {
      return source;
    }
    if (source.mode != AiSessionMode.chat.value) {
      return null;
    }
    final novel = await _container
        .read(novelQueriesProvider(_work.source))
        .getWork((source: _work.source, workId: source.novelId));
    return novel?.contentDatabasePath?.isNotEmpty == true ? source : null;
  }

  bool _busy(String id) {
    final state = _container.read(aiChatRuntimeProvider(id));
    return state.isRequestInFlight || state.isSessionMutationInFlight;
  }

  @override
  Future<({bool hasMessages, bool busy})> continuationStatus(String id) async {
    final path = await _path();
    if (path == null || path.isEmpty) {
      return (hasMessages: false, busy: false);
    }
    final saved = await _container
        .read(novelContentDatabaseProvider(path))
        .aiChatMessageDao
        .hasSavedMessages(id);
    return (hasMessages: saved, busy: saved && _busy(id));
  }

  @override
  Future<ChatContinuation> continuation(String id) async {
    if (_busy(id)) {
      return (source: null, busy: true);
    }
    final path = await _path();
    if (path == null || path.isEmpty) {
      return (source: null, busy: false);
    }
    final source = await loadSessionContinuationSource(
      database: _container.read(appDatabaseProvider),
      contentDatabase: _container.read(novelContentDatabaseProvider(path)),
      workId: _work.workId,
      sessionId: id,
    );
    return (source: source, busy: _busy(id));
  }

  @override
  Future<void> offerContinuation(String id, String title) {
    // 在路由被替换前交由跨页 notifier 接管。
    final novel = _container.read(novelProvider(_work)).requireValue;
    return _container
        .read(chatContinueOfferProvider.notifier)
        .offerAfterNewSession(
          novelId: _work.workId,
          sourceSessionId: id,
          sourceTitle: title,
          databasePath: novel?.contentDatabasePath,
        );
  }

  @override
  void Function() bind(String id, {required bool activate}) {
    final novel = _container.read(novelProvider(_work)).requireValue;
    final persistence = _service(novel?.contentDatabasePath);
    var cancelled = false;
    Future<void> remember() async {
      try {
        await persistence.activateSession(id, isCurrent: () => !cancelled);
      } catch (error, stackTrace) {
        _log.error(
          '[DB] table=novel_states operation=UPDATE_ACTIVE_SESSION sessionId=$id',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }

    if (activate) {
      unawaited(remember());
    }
    Future<void> persistTitle(String title) async {
      try {
        await persistence.updateTitle(id: id, title: title);
      } catch (error, stackTrace) {
        _log.error(
          '[DB] table=ai_chat_sessions operation=UPDATE_TITLE sessionId=$id',
          error: error,
          stackTrace: stackTrace,
        );
      }
    }

    final subscription = _container.listen(
      aiChatSessionProvider(id).select((state) => state.title.trim()),
      (previous, title) {
        if (title.isNotEmpty && title != previous) {
          unawaited(persistTitle(title));
        }
      },
      fireImmediately: true,
    );
    return () {
      cancelled = true;
      subscription.close();
    };
  }
}
