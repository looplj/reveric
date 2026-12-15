// 职责: 为本地 MCP 按作品装配 Run 命令依赖及任务管理器。
// 关联文件:
//   lib/shared/providers/mcp_server_providers.dart
//   lib/shared/services/mcp_server/run.dart
//   lib/shared/services/mcp_server/work_access.dart
//   lib/shared/services/ai/run_callbacks.dart
//   lib/shared/services/ai/tools.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../models/content_kind.dart';
import '../../providers/ai_providers.dart';
import '../../providers/async_read.dart';
import '../../providers/novel_providers.dart';
import '../../providers/settings_navigation.dart';
import '../../providers/settings_providers.dart';
import '../../providers/tool_permissions.dart';
import '../ai/agent_skills_run_command_handler.dart';
import '../ai/media/production.dart';
import '../ai/run_callbacks.dart';
import '../ai/sessions/run_command_handler.dart';
import '../ai/subagents_run_command_handler.dart';
import '../ai/tool_operations.dart';
import '../ai/tools.dart';
import '../tool_permission_gate.dart';
import 'work_access.dart';

class McpRunBindings {
  const McpRunBindings(this._container, this._workAccess);

  final ProviderContainer _container;
  final McpWorkAccess _workAccess;

  ToolPermissionGate get gate => ToolPermissionGate.mcp(
    _container.read(toolPermissionServiceProvider),
    _container.read(aiToolApprovalControllerProvider),
  );

  Future<ProductionToolHost> production(CrossWorkLease lease) async =>
      _container.productionToolHost(
        await lease.productionStyleServiceBuilder!(),
      );

  AiToolManager build(CrossWorkLease? lease, ToolOperationManager operations) {
    final work = lease?.work;
    final owner = operations.ownerSessionId;
    final tools = AiToolManager(
      lease?.service,
      workingOverlayService: lease?.workingOverlay,
      novelReader: lease?.novelReader,
      workId: work?.workId,
      contentKind: work?.contentKind ?? contentKindNovel,
      sessionId: owner,
      sourceSessionId: owner,
      supportsImageInput: true,
      supportsAudioInput: true,
      providerReader: () async => (await _container.readFuture(
        appSettingsProvider.future,
      )).aiSettings.providers,
      agentSkillsCommandCallback: (command) => AgentSkillsRunCommandHandler(
        container: _container,
        contentKind: work?.contentKind,
      ).run(command),
      themesCommandCallback: (command) => _container
          .read(appSettingsNotifierProvider.notifier)
          .runThemeCommand(command),
      subagentsCommandCallback: (command) =>
          SubagentsRunCommandHandler(container: _container).run(command),
      // MCP 会话不是保存到作品的聊天，不把其本地标识用作默认聊天 ID。
      sessionsCommandCallback:
          (action, options, {currentSessionId, sourceSessionId}) =>
              SessionsRunCommandHandler(
                database: _container.read(appDatabaseProvider),
                access: _workAccess,
                workId: work?.workId,
              ).run(action, options),
      imageGenerationCallback: work == null
          ? null
          : _container.runImageGeneration(work.workId),
      imageEditCallback: work == null
          ? null
          : _container.runImageEdit(work.workId),
      productionStyleServiceBuilder: lease?.productionStyleServiceBuilder,
      operationHost: ToolOperationHost(
        operations,
        externalAssetAccess: true,
        production: lease == null ? null : () => production(lease),
        openSettings: (section) =>
            _container.read(settingsNavigationProvider).open(section),
      ),
    )..registerAllTools();
    if (lease != null) {
      tools.mapDraftCommandCallback = (draft) async {
        // 制图师以作品登记的原始路径匹配草稿，lease 的路径已转为绝对路径。
        final novel = await _container
            .read(appDatabaseProvider)
            .novelDao
            .get(lease.workId);
        return _container.submitRunMapDraft(
          novel?.contentDatabasePath,
          draft,
          locationsService: lease.service.locationsService,
          navigate: false,
        );
      };
    }
    return tools;
  }
}
