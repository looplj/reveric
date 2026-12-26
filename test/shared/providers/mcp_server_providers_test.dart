// 职责: 验证应用容器的 MCP 服务启停、Run 依赖绑定与作品删除协调。
// 关联文件:
//   lib/shared/providers/mcp_server_providers.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/services/mcp_server/run_bindings.dart
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart' as sdk;
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart'
    show locationTypeWorld;
import 'package:reveric/shared/models/mcp_server/config.dart';
import 'package:reveric/shared/models/mcp_server/runtime_state.dart';
import 'package:reveric/shared/models/novel_agent_skill.dart';
import 'package:reveric/shared/providers/map_agent_providers.dart';
import 'package:reveric/shared/providers/mcp_server_providers.dart';
import 'package:reveric/shared/providers/novel_agent_skill_providers.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/workspace_navigation_provider.dart';
import 'package:reveric/shared/services/agent_skill_file_store.dart';
import 'package:reveric/shared/services/ai/tools.dart'
    show CrossWorkAccessException;
import 'package:reveric/shared/utils/storage_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'persists nested authorization and retains the key across toggles',
    () async {
      final database = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: [appSettingsDatabaseProvider.overrideWithValue(database)],
      );
      addTearDown(container.dispose);
      final dao = database.appSettingsDao;
      await dao.set(
        key: McpServerSettings.key,
        value: '{"enabled":true,"port":19530,"allowLanAccess":true}',
      );

      final write = container.read(mcpServerSettingsWriterProvider);
      await write(authorizationEnabled: true);
      final raw = (await dao.get(McpServerSettings.key))!;
      final initial = McpServerSettings.decode(raw);
      final apiKey = initial.authorization.apiKey!;
      expect(apiKey, matches(r'^rv_mcp_[A-Za-z0-9]{32}$'));
      expect(jsonDecode(raw), {
        'enabled': true,
        'port': 19530,
        'allowLanAccess': true,
        'authorization': {'enabled': true, 'type': 'api_key', 'apiKey': apiKey},
      });

      await write(authorizationEnabled: false);
      final disabled = McpServerSettings.decode(
        await dao.get(McpServerSettings.key),
      );
      expect(disabled.authorization.enabled, isFalse);
      expect(disabled.authorization.apiKey, apiKey);
      await write(authorizationEnabled: true);
      final reenabled = McpServerSettings.decode(
        await dao.get(McpServerSettings.key),
      );
      expect(reenabled.authorization.enabled, isTrue);
      expect(reenabled.authorization.apiKey, apiKey);

      await Future.wait([write(resetApiKey: true), write(port: 19531)]);
      final rotated = McpServerSettings.decode(
        await dao.get(McpServerSettings.key),
      );
      expect(rotated.authorization.enabled, isTrue);
      expect(rotated.authorization.apiKey, isNot(apiKey));
      expect(rotated.port, 19531);
      expect(rotated.allowLanAccess, isTrue);
    },
  );

  test('desktop listener serves global and work-scoped Run commands', () async {
    final database = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        appSettingsDatabaseProvider.overrideWithValue(database),
      ],
    );
    addTearDown(container.dispose);
    final temporary = await Directory.systemTemp.createTemp(
      'reveric_mcp_settings_',
    );
    addTearDown(() => temporary.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => temporary.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await RevericPaths.initialize();
    await AgentSkillFileStore(() async => temporary).migrateLegacy(database);

    final service = container.read(mcpServerServiceProvider)!;
    addTearDown(service.close);
    final write = container.read(mcpServerSettingsWriterProvider);
    final settingsSubscription = container.listen(
      mcpServerSettingsProvider,
      (_, _) {},
    );
    addTearDown(settingsSubscription.close);
    expect(
      (await container.read(mcpServerSettingsProvider.future)).enabled,
      isFalse,
    );
    expect(() => write(port: 1023), throwsRangeError);
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();

    final running = service.states.firstWhere(
      (state) => state.status == McpServerStatus.running,
    );
    await Future.wait([write(port: port), write(enabled: true)]);
    expect(
      (await running.timeout(const Duration(seconds: 10))).boundPort,
      port,
    );
    expect(
      await database.appSettingsDao.get('mcp_server_settings'),
      contains('"enabled":true'),
    );

    final previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousHttpOverrides);
    final client = sdk.McpClient(
      const sdk.Implementation(name: 'skill-fixture', version: '1.0.0'),
    );
    addTearDown(client.close);
    await client.connect(
      sdk.StreamableHttpClientTransport(Uri.parse(service.state.endpointUrl!)),
    );
    const skillName = '故事连续性维护';
    Future<sdk.CallToolResult> callSkill([String? path]) => client.callTool(
      sdk.CallToolRequest(
        name: 'AgentSkill',
        arguments: {'name': skillName, 'path': ?path},
      ),
    );
    final skill = await callSkill();
    expect(skill.isError, isFalse);
    expect(
      skill.structuredContent?['content'],
      contains('references/novel.md'),
    );
    expect(skill.structuredContent?['content'], isNot(contains('# 小说事实提取')));
    final attachment = await callSkill('references/novel.md');
    expect(attachment.isError, isFalse);
    expect(attachment.structuredContent?['content'], startsWith('# 小说事实提取'));
    expect(
      (await callSkill(
        'references/absent.md',
      )).structuredContent?['error_code'],
      'not_found',
    );
    expect(
      (await callSkill(
        'references/../SKILL.md',
      )).structuredContent?['error_code'],
      'invalid_argument',
    );
    final installed = container.read(installedAgentSkillsProvider.notifier);
    final override = await installed.install(
      const InstallSkillInput(
        sourceKind: AgentSkillSourceKind.novelLocal,
        name: skillName,
        description: 'Fixture override for the bundled skill',
        prompt: 'Fixture instructions',
      ),
    );
    await installed.toggleEnabled(override.id);
    expect((await callSkill()).isError, isTrue);
    expect((await callSkill('references/novel.md')).isError, isTrue);
    Future<Map<String, dynamic>> run(
      String command,
      String action, {
      String? workId,
      Map<String, dynamic>? options,
    }) async {
      final result = await client.callTool(
        sdk.CallToolRequest(
          name: 'Run',
          arguments: {
            'command': command,
            'subcommand': action,
            'work_id': ?workId,
            'options': ?options,
          },
        ),
      );
      expect(result.isError, isFalse, reason: '${result.structuredContent}');
      return result.structuredContent!;
    }

    final skills = await run('agent-skills', 'list');
    expect(
      skills['entries'],
      contains(
        allOf(containsPair('id', override.id), containsPair('enabled', false)),
      ),
    );

    final workId = await container
        .read(novelWriteServiceProvider)
        .createNovel(title: 'Map draft', description: '');
    final lease = await service.workAccess.acquire(workId);
    final String worldId;
    try {
      worldId = await lease.service.locationsService.createLocation(
        name: 'Atlas',
        type: locationTypeWorld,
      );
    } finally {
      await lease.release();
    }
    final sessions = await run('sessions', 'list', workId: workId);
    expect(sessions['data'], containsPair('work_id', workId));
    final map = await run(
      'maps',
      'draft',
      workId: workId,
      options: {'location': worldId, 'prompt': 'Forest'},
    );
    expect(map['world_id'], worldId);
    expect(
      container
          .read(
            mapDesignDraftProvider(
              work: localWorkRef(workId),
              worldId: worldId,
            ),
          )
          ?.prompt,
      'Forest',
    );
    expect(container.read(workspaceNavigationProvider), isNull);
    await client.close();

    final stopped = service.states.firstWhere(
      (state) => state.status == McpServerStatus.stopped,
    );
    await write(enabled: false);
    await stopped.timeout(const Duration(seconds: 10));
    expect(service.state.endpointUrl, isNull);
  });

  test(
    'novel deletion drains its MCP lease before closing its database',
    () async {
      final database = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(database.close);
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          appSettingsDatabaseProvider.overrideWithValue(database),
        ],
      );
      addTearDown(container.dispose);
      final temporary = await Directory.systemTemp.createTemp(
        'reveric_mcp_delete_work_',
      );
      addTearDown(() => temporary.delete(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => temporary.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await RevericPaths.initialize();

      final access = container.read(mcpServerServiceProvider)!.workAccess;
      final novelWriteService = container.read(novelWriteServiceProvider);
      final workId = await novelWriteService.createNovel(
        title: 'A temporary work',
        description: '',
      );
      final borrow = await access.acquire(workId);
      final pending = novelWriteService.deleteNovel(workId);
      try {
        await expectLater(
          // Release an unexpected second lease so a regression fails without
          // leaving deletion waiting for a lease that the test no longer owns.
          access.acquire(workId).then((lease) => lease.release()),
          throwsA(
            isA<CrossWorkAccessException>().having(
              (error) => error.errorCode,
              'errorCode',
              'work_unavailable',
            ),
          ),
        );
        expect(await database.novelDao.get(workId), isNotNull);
      } finally {
        await borrow.release();
        expect(await pending, isTrue);
      }
      expect(await database.novelDao.get(workId), isNull);
      expect(await database.novelDao.getDeleted(workId), isNotNull);
    },
  );
}
