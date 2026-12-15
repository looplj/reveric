// 职责: 将本地 MCP 的持久化设置、技能与桌面服务生命周期接入应用容器。
// 关联文件:
//   lib/shared/services/mcp_server/server_service.dart
//   lib/shared/services/mcp_server/run_bindings.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/providers/novel_agent_skill_providers.dart
//   lib/shared/providers/settings_providers.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../logger/app_logger.dart';
import '../models/agent_skill.dart';
import '../models/mcp_server/config.dart';
import '../models/mcp_server/runtime_state.dart';
import '../services/bundled_control_skills.dart';
import '../services/mcp_server/run_bindings.dart';
import '../services/mcp_server/server_service.dart';
import '../services/mcp_server/work_access.dart';
import '../utils/random_id.dart';
import 'novel_agent_skill_providers.dart';
import 'novel_providers.dart';
import 'production_media.dart' show mediaLibraryServiceProvider;
import 'settings_providers.dart';

final _log = AppLogger.forModule('McpServer');

final mcpServerSettingsProvider = StreamProvider<McpServerSettings>((ref) {
  return ref
      .watch(appSettingsDatabaseProvider)
      .appSettingsDao
      .watch(McpServerSettings.key)
      .map(McpServerSettings.decode);
});

typedef McpServerSettingsWriter =
    Future<void> Function({
      bool? enabled,
      bool? allowLanAccess,
      int? port,
      bool? authorizationEnabled,
      bool? resetApiKey,
    });

final mcpServerSettingsWriterProvider = Provider<McpServerSettingsWriter>((
  ref,
) {
  final database = ref.watch(appSettingsDatabaseProvider);
  final dao = database.appSettingsDao;
  return ({
    enabled,
    allowLanAccess,
    port,
    authorizationEnabled,
    resetApiKey,
  }) async {
    if (port != null && !McpServerSettings.isValidPort(port)) {
      throw RangeError.range(
        port,
        McpServerSettings.minimumPort,
        McpServerSettings.maximumPort,
      );
    }
    String? apiKey;
    try {
      await database.transaction(() async {
        final previous = McpServerSettings.decode(
          await dao.get(McpServerSettings.key),
        );
        final current = previous.authorization;
        final requireKey = authorizationEnabled ?? current.enabled;
        apiKey = current.apiKey;
        if (resetApiKey == true || (requireKey && apiKey == null)) {
          apiKey = buildRandomId('rv_mcp', length: 32);
        }
        final settings = McpServerSettings(
          enabled: enabled ?? previous.enabled,
          port: port ?? previous.port,
          allowLanAccess: allowLanAccess ?? previous.allowLanAccess,
          authorization: McpServerAuthorization(
            enabled: requireKey,
            type: current.type,
            apiKey: apiKey,
          ),
        );
        await dao.set(key: McpServerSettings.key, value: settings.encode());
      });
    } catch (error, stackTrace) {
      final credential = apiKey;
      _log.error(
        '[DB] UPSERT app_settings key=${McpServerSettings.key} failed',
        error: credential == null
            ? error
            : error.toString().replaceAll(credential, '[redacted]'),
        stackTrace: stackTrace,
      );
      rethrow;
    }
  };
});

final _mcpBundledSkillsProvider = FutureProvider<List<BundledControlSkill>>(
  (ref) => const BundledControlSkillsLoader().loadAll(rootBundle),
);

// 服务跟随应用容器，设置页关闭后继续监听。
final mcpServerServiceProvider = Provider<McpServerService?>((ref) {
  if (!Platform.isMacOS && !Platform.isWindows && !Platform.isLinux) {
    return null;
  }
  final dao = ref.watch(appSettingsDatabaseProvider).appSettingsDao;
  final novelWriteService = ref.watch(novelWriteServiceProvider);
  final container = ref.container;
  final workAccess = McpWorkAccess(
    database: ref.watch(appDatabaseProvider),
    novelWriteService: novelWriteService,
    imageLibrary: ref.watch(imageLibraryServiceProvider),
    mediaLibrary: () => container.read(mediaLibraryServiceProvider),
  );
  final service = McpServerService(
    workAccess: workAccess,
    runBindings: McpRunBindings(container, workAccess),
    novelWriteService: novelWriteService,
    skillLoader: (name) async {
      final installed = await container
          .read(installedAgentSkillsProvider.notifier)
          .readPackageByName(name, forExecution: true);
      if (installed != null) {
        if (!installed.isExecutable) {
          return null;
        }
        return AgentSkillLoadResult(
          instructions: installed.prompt,
          references: installed.references,
        );
      }
      final fallback = (await container.read(
        _mcpBundledSkillsProvider.future,
      )).where((skill) => skill.callName == name).firstOrNull;
      if (fallback == null) {
        return null;
      }
      return AgentSkillLoadResult(
        instructions: fallback.prompt,
        references: fallback.references,
      );
    },
    availableSkills: () {
      final installed = ref.read(installedAgentSkillsProvider).value ?? [];
      final installedNames = installed.map((skill) => skill.name).toSet();
      final bundled = ref.read(_mcpBundledSkillsProvider).value ?? [];
      return [
        for (final skill in installed)
          if (skill.isExecutable)
            AgentSkillSummary(
              name: skill.name,
              description: skill.description,
              whenToUse: skill.whenToUse,
            ),
        for (final skill in bundled)
          if (!installedNames.contains(skill.callName))
            AgentSkillSummary(
              name: skill.callName,
              description: skill.description,
              whenToUse: skill.whenToUse,
            ),
      ];
    },
  );
  final settings = dao
      .watch(McpServerSettings.key)
      .map(McpServerSettings.decode)
      .listen(
        (settings) {
          if (settings.enabled) {
            // 开启监听时预热技能摘要。技能载入失败不影响作品工具。
            ref.read(_mcpBundledSkillsProvider);
            ref.read(installedAgentSkillsProvider);
          }
          unawaited(service.configure(settings));
        },
        onError: (Object error, StackTrace stackTrace) {
          _log.error(
            'Local MCP settings unavailable',
            error: error,
            stackTrace: stackTrace,
          );
        },
      );
  ref.onDispose(() {
    unawaited(settings.cancel());
    unawaited(
      service.close().catchError((Object error, StackTrace stackTrace) {
        _log.error(
          'Local MCP shutdown failed',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
  });
  return service;
});

final mcpServerRuntimeStateProvider =
    StreamProvider.autoDispose<McpServerRuntimeState>((ref) {
      final service = ref.watch(mcpServerServiceProvider);
      return service?.states ?? Stream.value(const McpServerRuntimeState());
    });
