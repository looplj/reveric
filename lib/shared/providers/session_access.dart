// 职责: 按作品与会话身份装配会话命令、历史消息与运行态订阅。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/ai/session_commands.dart
//   lib/shared/services/ai/session_queries.dart
//   lib/shared/services/ai/session_history_queries.dart
//   lib/shared/providers/novel_providers.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../database/app_database.dart' show AiChatSession;
import '../models/agent_rule.dart';
import '../models/ai_chat_models.dart';
import '../models/ai_provider.dart';
import '../models/ai_session_mode.dart';
import '../models/ai_chat_session_id.dart';
import '../models/work_ref.dart';
import '../models/todo.dart';
import 'todo_providers.dart';
import '../services/ai/chat_panel_commands.dart';
import '../services/ai/session_commands.dart';
import '../services/ai/session_queries.dart';
import '../services/ai/session_history_queries.dart';
import '../services/ai/session_history_actions.dart';
import '../services/ai/tools.dart' show CrossWorkResolver;
import '../services/remote_access/history.dart';
import '../services/remote_access/session.dart';
import 'remote_access_providers.dart';
import 'agent_rule_providers.dart';
import 'ai_providers.dart' show AiChatSessionState, aiChatSessionProvider;
import 'novel_providers.dart';
import 'settings_providers.dart';
import 'workspace_capabilities.dart';

/// 同一来源的选择器共享目录，尚未发送的选择由各自面板持有。
final sessionModelsProvider = Provider.autoDispose
    .family<SessionModels, SourceRef>((ref, source) {
      final access = ref.watch(workspaceCapabilitiesProvider(source));
      final directory = access.canReadModels
          ? ref.watch(aiModelDirectoryProvider(source, AiModelKind.chat))
          : null;
      return SessionModels(
        directory,
        canSelect: access.canSelectModel && access.online && directory != null,
      );
    });

final class SessionModels {
  const SessionModels(this.directory, {required this.canSelect});

  final AiModelDirectory? directory;
  final bool canSelect;
  List<AiModelOption> get options => directory?.options ?? const [];

  PendingChatModelSelection choice(AiModelOption option, {String? effort}) =>
      PendingChatModelSelection(
        providerId: option.providerId,
        model: option.model,
        reasoningEffort: directory?.reasoningEffortFor(
          option,
          persistedEffort: effort,
        ),
      );

  /// 已绑定的选项即使失效也要保留，不能在展示时冒充另一个可用模型。
  PendingChatModelSelection? displayed({
    required String? providerId,
    required String? model,
    required String? reasoningEffort,
    required PendingChatModelSelection? pending,
  }) {
    if (pending != null) {
      return pending;
    }
    if (providerId != null && model != null) {
      return PendingChatModelSelection(
        providerId: providerId,
        model: model,
        reasoningEffort: reasoningEffort,
      );
    }
    return defaultSelection;
  }

  PendingChatModelSelection? get defaultSelection {
    final option = directory?.resolvedOption;
    return option == null ? null : choice(option);
  }
}

final _sessionOwnerProvider = Provider.autoDispose
    .family<SessionOwnerLookup, WorkRef>((ref, work) {
      if (work.source != localSource) {
        throw StateError('workspace.source_unavailable');
      }
      final database = ref.watch(appDatabaseProvider);
      return (target, {bool allowDraft = false}) async {
        if (target.work != work || target.sessionId.isEmpty) {
          return null;
        }
        AiChatSession? session;
        if (!allowDraft || !isTemporaryAiChatSessionId(target.sessionId)) {
          session = await database.aiChatSessionDao.getById(
            target.sessionId,
            novelId: work.workId,
          );
          if (session == null ||
              session.parentId != null ||
              session.mode != AiSessionMode.chat.value) {
            return null;
          }
        }
        final novel = await database.novelDao.get(work.workId);
        return novel == null ? null : (novel: novel, session: session);
      };
    });

// 仅保留尚未接收的回执，避免只用 read 的提交方在异步加载期间丢失顺序。
final _admissionsProvider = Provider(
  (ref) => <SessionRef, Future<SubmitOutcome>>{},
);

final sessionCommandsProvider = Provider.autoDispose
    .family<SessionCommands, WorkRef>((ref, work) {
      if (work.source != localSource) {
        return RemoteSessionCommands(
          ref.watch(remoteClientProvider(work.source)),
        );
      }
      return LocalSessionCommands(
        ref.container,
        ref.watch(_sessionOwnerProvider(work)),
        CrossWorkResolver(appDatabase: ref.watch(appDatabaseProvider)),
        ref.watch(_admissionsProvider),
      );
    });

final sessionQueriesProvider = Provider.autoDispose
    .family<SessionQueries, WorkRef>((ref, work) {
      if (work.source != localSource) {
        return RemoteSessionQueries(
          ref.watch(remoteClientProvider(work.source)),
        );
      }
      return LocalSessionQueries(
        ref.container,
        ref.watch(_sessionOwnerProvider(work)),
      );
    });

final sessionRuntimeProvider = StreamProvider.autoDispose
    .family<SessionRuntimeSnapshot, SessionRef>((ref, target) {
      return ref
          .watch(sessionQueriesProvider(target.work))
          .watchRuntime(target);
    });

/// 未发送的新草稿尚无持久化会话，直到接收真实 ID 才建立订阅。
final chatPanelRuntimeProvider = Provider.autoDispose
    .family<
      AsyncValue<SessionRuntimeSnapshot>,
      ({WorkRef work, String? sessionId})
    >((ref, target) {
      final id = target.sessionId;
      if (id == null || id.isEmpty || isTemporaryAiChatSessionId(id)) {
        return const AsyncData(
          SessionRuntimeSnapshot(phase: SessionPhase.idle),
        );
      }
      return ref.watch(
        sessionRuntimeProvider((work: target.work, sessionId: id)),
      );
    });

typedef RemotePrompt = ({int requestId, String text});

/// 远程输入框单独记录本机已采纳的提示。待办等无关更新不能让同一条提示重新出现。
final remotePromptProvider = NotifierProvider.autoDispose
    .family<RemotePromptNotifier, RemotePrompt?, SessionRef>(
      RemotePromptNotifier.new,
    );

final class RemotePromptNotifier extends Notifier<RemotePrompt?> {
  RemotePromptNotifier(this.target);

  final SessionRef target;

  @override
  RemotePrompt? build() {
    return ref.watch(
      chatPanelRuntimeProvider(target).select((snapshot) {
        final runtime = snapshot.asData?.value;
        final actions = runtime?.nextActions;
        final text = actions?.prompt;
        if (runtime == null ||
            actions == null ||
            text == null ||
            runtime.isEditing ||
            runtime.queued != null ||
            runtime.isPreparingQueuedMessage ||
            runtime.questions.isNotEmpty ||
            runtime.approvals.isNotEmpty) {
          return null;
        }
        return (requestId: actions.requestId, text: text);
      }),
    );
  }

  bool consume(RemotePrompt offered) {
    if (!ref.mounted || state != offered) {
      return false;
    }
    state = null;
    return true;
  }
}

final sessionHistoryQueriesProvider = Provider.autoDispose
    .family<SessionHistoryQueries, SourceRef>((ref, source) {
      if (source != localSource) {
        return RemoteSessionHistoryQueries(
          ref.watch(remoteClientProvider(source)),
        );
      }
      return LocalSessionHistoryQueries(
        ref.container,
        ref.watch(appDatabaseProvider),
      );
    });

final sessionHistoryProvider = StreamProvider.autoDispose
    .family<List<AiChatSession>, WorkRef>((ref, work) {
      return ref
          .watch(sessionHistoryQueriesProvider(work.source))
          .watchSessions(work);
    });

final sessionTranscriptProvider = StreamProvider.autoDispose
    .family<AiChatSessionState, SessionRef>((ref, target) {
      return ref
          .watch(sessionHistoryQueriesProvider(target.work.source))
          .watchTranscript(target);
    });

/// 草稿尚未创建持久化会话，只有本机编辑态。真实会话按完整身份共享订阅。
final chatPanelSessionProvider = Provider.autoDispose
    .family<AiChatSessionState?, SessionRef>((ref, target) {
      if (isTemporaryAiChatSessionId(target.sessionId)) {
        // 远端首发前只有面板内的草稿，没有可以向执行端订阅的会话。
        if (target.work.source != localSource) {
          return AiChatSessionState(
            sessionId: target.sessionId,
            isLoaded: true,
          );
        }
        return ref.watch(aiChatSessionProvider(target.sessionId));
      }
      return ref.watch(sessionTranscriptProvider(target)).value;
    });

/// 作品面板已经持有作品订阅；复用该快照及规则流，不为每次发送重新查库。
final chatPanelCommandsProvider = Provider.autoDispose
    .family<ChatPanelCommands, SessionRef>((ref, target) {
      final work = target.work;
      if (work.source != localSource) {
        return RemoteChatPanelCommands(ref.container, target);
      }
      final novel = ref.watch(novelProvider(work)).value;
      final path = novel?.contentDatabasePath;
      if (novel == null || path == null || path.isEmpty) {
        throw StateError('workspace.work_unavailable');
      }
      final rules =
          ref.watch(agentRulesStreamProvider(path)).asData?.value ??
          const <AgentRule>[];
      final count = ref
          .watch(
            novelChatSessionCountProvider(
              novelId: work.workId,
              databasePath: path,
            ),
          )
          .asData
          ?.value;
      final username = ref.watch(
        appSettingsProvider.select(
          (settings) => settings.asData?.value.username,
        ),
      );
      return LocalChatPanelCommands(
        ref.container,
        target,
        novel,
        AiSessionContext(
          userRules: rules.formatForPrompt(),
          username: username ?? '',
          novelChatSessionCount: count,
        ),
      );
    });

final sessionHistoryActionsProvider = Provider.autoDispose
    .family<SessionHistoryActions, WorkRef>((ref, work) {
      if (work.source != localSource) {
        return RemoteSessionHistoryActions(
          ref.container,
          work,
          ref.watch(remoteClientProvider(work.source)),
        );
      }
      return LocalSessionHistoryActions(ref.container, work);
    });

/// 本机沿用已有的待办流，其他来源从会话运行态读取同一份快照。
final chatPanelTodosProvider = Provider.autoDispose
    .family<AsyncValue<List<Todo>>, SessionRef>((ref, target) {
      if (target.work.source == localSource) {
        return ref.watch(sessionTodosProvider(target.sessionId));
      }
      return ref
          .watch(chatPanelRuntimeProvider(target))
          .whenData((value) => value.todos);
    });
