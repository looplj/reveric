// 职责: 传输普通会话历史、实时消息增量、分叉和延续操作，保持桌面首选会话不变。
// 关联文件:
//   lib/shared/services/ai/session_history_queries.dart
//   lib/shared/services/ai/session_history_actions.dart
//   lib/shared/providers/session_access.dart
//   lib/shared/services/remote_access/session_codec.dart

import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/app_database.dart' show AiChatSession;
import '../../logger/app_logger.dart';
import '../../models/ai_chat_models.dart';
import '../../models/ai_chat_session_id.dart';
import '../../models/work_ref.dart';
import '../../providers/ai_providers.dart' show AiChatSessionState;
import '../../providers/chat_continue_offer_provider.dart';
import '../../providers/session_access.dart';
import '../ai/session_history_actions.dart';
import '../ai/session_history_queries.dart';
import 'rpc.dart';
import 'session_codec.dart';

final _log = AppLogger.forModule('RemoteHistory');
final _sessions = RemoteMethod<List<AiChatSession>>(
  'session.history',
  (rows) => rows.map((s) => s.toJson()).toList(),
  (rows) => (rows as List).cast<Params>().map(AiChatSession.fromJson).toList(),
);
final _transcript = RemoteMethod<Params>(
  'session.transcript',
  (v) => v,
  (v) => v as Params,
);
final _preferred = RemoteMethod<String?>(
  'session.preferred',
  (v) => v,
  (v) => v as String?,
);
final _exists = RemoteMethod<bool>(
  'session.exists',
  (v) => v,
  (v) => v as bool,
);
final _fork = RemoteMethod<String>(
  'session.fork',
  (v) => v,
  (v) => v as String,
);
final _resolve = RemoteMethod<AiChatSession?>(
  'session.reference',
  (v) => v?.toJson(),
  (v) => v == null ? null : AiChatSession.fromJson(v as Params),
);
final _continuation = RemoteMethod<ChatContinuation>(
  'session.continuation',
  (v) => {'source': _resolve.encode(v.source), 'busy': v.busy},
  (v) => (
    source: _resolve.decode((v as Params)['source']),
    busy: v['busy'] as bool,
  ),
);
final _status = RemoteMethod<({bool hasMessages, bool busy})>(
  'session.continuationStatus',
  (v) => {'hasMessages': v.hasMessages, 'busy': v.busy},
  (v) => (
    hasMessages: (v as Params)['hasMessages'] as bool,
    busy: v['busy'] as bool,
  ),
);

void registerHistory(RemoteRouter router, ProviderContainer container) {
  SessionHistoryQueries queries() =>
      container.read(sessionHistoryQueriesProvider(localSource));
  SessionHistoryActions actions(Params a) =>
      container.read(sessionHistoryActionsProvider(localWorkRef(a['workId'])));
  router.stream(
    _sessions,
    (a) => a.containsKey('limit')
        ? queries().watchRecentSessions(limit: a['limit'])
        : queries().watchSessions(localWorkRef(a['workId'])),
  );
  router.stream(_transcript, (a) {
    // 每次订阅（包括重连）独立起算。流式输出只替换变动的尾部。
    var previous = const <AiMessage>[];
    return queries().watchTranscript(localSession(a)).expand((state) {
      final next = state.messages;
      var start = 0;
      while (start < previous.length &&
          start < next.length &&
          identical(previous[start], next[start])) {
        start++;
      }
      previous = next;
      return _pages(state, start);
    });
  });
  router.handle(_preferred, (a) => actions(a).preferredId());
  router.handle(_exists, (a) => actions(a).exists(a['sessionId']));
  router.handle(_resolve, (a) => actions(a).resolveReference(a['sessionId']));
  router.handle(_status, (a) => actions(a).continuationStatus(a['sessionId']));
  router.handle(_continuation, (a) => actions(a).continuation(a['sessionId']));
  router.handle(
    _fork,
    (a) => actions(
      a,
    ).fork(a['sessionId'], through: a['through'], titleSuffix: a['suffix']),
  );
}

Iterable<Params> _pages(AiChatSessionState state, int start) sync* {
  final messages = state.messages;
  do {
    final end = min(start + 32, messages.length);
    yield {
      'start': start,
      'messages': [
        for (var i = start; i < end; i++) encodeMessage(messages[i]),
      ],
      'last': end == messages.length,
      'title': state.title,
      'provider': state.providerId,
      'model': state.model,
      'effort': state.reasoningEffort,
      'agent': state.agentSlug,
      'loaded': state.isLoaded,
      'compacting': state.isCompactingContext,
      'waiting': state.isWaitingForResponse,
      'retry': state.retryProgress,
    };
    start = end;
  } while (start < messages.length);
}

final class RemoteSessionHistoryQueries implements SessionHistoryQueries {
  const RemoteSessionHistoryQueries(this.client);
  final RemoteClient client;

  @override
  Stream<List<AiChatSession>> watchSessions(WorkRef work) =>
      client.watch(_sessions, {'workId': work.workId});
  @override
  Stream<List<AiChatSession>> watchRecentSessions({required int limit}) =>
      client.watch(_sessions, {'limit': limit});

  @override
  Stream<AiChatSessionState> watchTranscript(SessionRef target) {
    final messages = <AiMessage>[];
    return client
        .watch(_transcript, sessionArgs(target))
        .where((page) {
          messages.length = page['start'];
          messages.addAll(
            (page['messages'] as List).cast<Params>().map(AiMessage.fromJson),
          );
          return page['last'] as bool;
        })
        .map(
          (v) => AiChatSessionState(
            sessionId: target.sessionId,
            messages: List.unmodifiable(messages),
            title: v['title'],
            providerId: v['provider'],
            model: v['model'],
            reasoningEffort: v['effort'],
            agentSlug: v['agent'],
            isLoaded: v['loaded'],
            isCompactingContext: v['compacting'],
            isWaitingForResponse: v['waiting'],
            retryProgress: v['retry'],
          ),
        );
  }
}

final class RemoteSessionHistoryActions implements SessionHistoryActions {
  const RemoteSessionHistoryActions(this.container, this.work, this.client);
  final ProviderContainer container;
  final WorkRef work;
  final RemoteClient client;
  Params _args(String id) => {'workId': work.workId, 'sessionId': id};

  @override
  Future<String?> preferredId() =>
      client.call(_preferred, {'workId': work.workId});
  @override
  Future<bool> exists(String id) => client.call(_exists, _args(id));
  @override
  Future<AiChatSession?> resolveReference(String id) =>
      client.call(_resolve, _args(id));
  @override
  Future<ChatContinuation> continuation(String id) =>
      client.call(_continuation, _args(id));
  @override
  Future<({bool hasMessages, bool busy})> continuationStatus(String id) =>
      client.call(_status, _args(id));
  @override
  Future<String> fork(
    String id, {
    required String through,
    required String titleSuffix,
  }) => client.call(_fork, {
    ..._args(id),
    'through': through,
    'suffix': titleSuffix,
  });

  @override
  Future<void> offerContinuation(String id, String title) async {
    if (isTemporaryAiChatSessionId(id)) {
      return;
    }
    try {
      if ((await continuationStatus(id)).hasMessages) {
        container
            .read(chatContinueOfferProvider.notifier)
            .offer(
              ChatContinueOffer(
                novelId: work.workId,
                source: work.source,
                sourceSessionId: id,
                title: title,
              ),
            );
      }
    } catch (error, stack) {
      _log.error(
        'Failed to check continuation',
        error: error,
        stackTrace: stack,
      );
    }
  }

  // 手机只订阅消息，既不激活也不覆盖电脑正在查看的会话。
  @override
  void Function() bind(String id, {required bool activate}) => () {};
  @override
  Future<void> delete(String id) => throw UnsupportedError('session.delete');
}
