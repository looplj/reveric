// 职责: 按作品与会话身份装配本机会话命令、查询和可共享的运行态订阅。
// 关联文件:
//   lib/shared/models/work_ref.dart
//   lib/shared/services/ai/session_commands.dart
//   lib/shared/services/ai/session_queries.dart
//   lib/shared/providers/novel_providers.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/ai_provider.dart';
import '../models/ai_session_mode.dart';
import '../models/ai_chat_session_id.dart';
import '../models/work_ref.dart';
import '../services/ai/session_commands.dart';
import '../services/ai/session_queries.dart';
import '../services/ai/tools.dart' show CrossWorkResolver;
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
      return (target) async {
        if (target.work != work || target.sessionId.isEmpty) {
          return null;
        }
        final session = await database.aiChatSessionDao.getById(
          target.sessionId,
          novelId: work.workId,
        );
        if (session == null ||
            session.parentId != null ||
            session.mode != AiSessionMode.chat.value) {
          return null;
        }
        return database.novelDao.get(work.workId);
      };
    });

// 仅保留尚未接收的回执，避免只用 read 的提交方在异步加载期间丢失顺序。
final _admissionsProvider = Provider(
  (ref) => <SessionRef, Future<SubmitOutcome>>{},
);

final sessionCommandsProvider = Provider.autoDispose
    .family<SessionCommands, WorkRef>((ref, work) {
      return LocalSessionCommands(
        ref.container,
        ref.watch(_sessionOwnerProvider(work)),
        CrossWorkResolver(appDatabase: ref.watch(appDatabaseProvider)),
        ref.watch(_admissionsProvider),
      );
    });

final sessionQueriesProvider = Provider.autoDispose
    .family<SessionQueries, WorkRef>((ref, work) {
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
