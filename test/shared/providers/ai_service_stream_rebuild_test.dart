// 职责: 验证 AI 客户端沿用聊天选模，流式消息合帧通知不触发重建。
// 关联文件:
//   lib/shared/providers/ai_providers.dart
//   lib/shared/services/ai/chat.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/testing.md

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/agent_profile.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/ai_session_mode.dart';
import 'package:reveric/shared/providers/ai_providers.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/settings_providers.dart';

// 回归背景：aiService / aiServiceAsync 曾整体 watch aiChatSessionProvider 只为
// 读取 trace 头字段；AiChatSession 在 streaming 期间按 100ms 窗口合帧通知，
// 每次通知都触发 AiClient / AiToolManager 重建（一轮长 agent 任务实测 2026 次）。
// 这里锁定契约：streaming delta 只改变 messages，不得触发 service 重建。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sessionId = 'ai_session_stream_rebuild_test';
  const fakeModel = 'fake-chat';

  final fakeProvider = AiProvider(
    asrModels: const [],
    audioModels: const [],
    videoModels: const [],
    id: 'fake_provider',
    name: 'Fake Provider',
    builtin: false,
    type: 'openai',
    enabled: true,
    apiKey: 'test-api-key',
    baseUrl: 'https://example.invalid/v1',
    models: [fakeModel],
    imageModels: [],
    embeddingModels: [],
    temperature: 0.7,
    maxTurns: 8,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: DateTime(2026, 1, 1),
    deletedAt: notDeletedSentinel,
  );

  late AppDatabase appDb;
  late ProviderContainer container;

  setUp(() {
    appDb = AppDatabase.forTest(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(appDb),
        imageGenerationCallbackProvider.overrideWith((ref, workId) => null),
        aiSettingsProvider.overrideWithValue(
          AiSettings(
            providers: [
              fakeProvider,
              fakeProvider.copyWith(
                id: 'default_provider',
                models: ['custom-chat'],
              ),
            ],
            defaultChatModelId: 'default_provider::custom-chat',
            defaultChatReasoningEffort: 'high',
          ),
        ),
      ],
    );
    container
        .read(aiChatSessionProvider(sessionId).notifier)
        .startNewSession(
          sessionId: sessionId,
          title: 'Stream rebuild test',
          providerId: fakeProvider.id,
          model: fakeModel,
          reasoningEffort: 'low',
          sessionMode: AiSessionMode.chat,
          agentSlug: builtinAgentSlugOrchestrator,
        );
  });

  tearDown(() async {
    container.dispose();
    await appDb.close();
  });

  Future<void> driveStreamingDeltas() async {
    final notifier = container.read(aiChatSessionProvider(sessionId).notifier);
    notifier.startStreamingMessage();
    for (var i = 0; i < 5; i++) {
      notifier.appendTextDelta('chunk-$i ');
      // 超过 100ms 合帧窗口，确保每个窗口的 trailing-edge 通知都真实发出。
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    notifier.endStreamingMessage();
  }

  test(
    'the name assistant uses the default chat selection without a bound session',
    () async {
      final client = await container.read(aiServiceAsyncProvider(null).future);
      expect(client?.providerId, 'default_provider');
      expect(client?.chatModel, 'custom-chat');
      expect(client?.agentConfig.reasoningEffort, 'high');
    },
  );

  test('streaming deltas do not rebuild aiServiceProvider', () async {
    var emissions = 0;
    final sub = container.listen(aiServiceProvider(sessionId), (_, _) {
      emissions++;
    });
    addTearDown(sub.close);
    final client = container.read(aiServiceProvider(sessionId));
    expect(client?.providerId, fakeProvider.id);
    expect(client?.chatModel, fakeModel);
    expect(client?.agentConfig.reasoningEffort, 'low');
    final baseline = emissions;

    await driveStreamingDeltas();

    expect(emissions, baseline);
  });

  test('streaming deltas do not rebuild aiServiceAsyncProvider', () async {
    var emissions = 0;
    final sub = container.listen(aiServiceAsyncProvider(sessionId), (_, _) {
      emissions++;
    });
    addTearDown(sub.close);
    final client = await container.read(
      aiServiceAsyncProvider(sessionId).future,
    );
    expect(client?.providerId, fakeProvider.id);
    expect(client?.chatModel, fakeModel);
    expect(client?.agentConfig.reasoningEffort, 'low');
    final baseline = emissions;

    await driveStreamingDeltas();

    expect(emissions, baseline);
  });
}
