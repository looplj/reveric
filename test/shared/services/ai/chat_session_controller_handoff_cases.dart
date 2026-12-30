// 职责: 验证引用接力的首次发送、来源隔离及失败重试使用同一目标会话。
// 关联文件:
//   lib/shared/services/ai/chat_session_controller.dart
//   lib/shared/services/ai/handoff_service.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:reveric/shared/agent/tool_approval.dart';
import 'package:reveric/shared/database/daos/todo_dao.dart';
import 'package:reveric/shared/models/ask_user_models.dart';
import 'package:reveric/shared/models/tool_permission.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/remote_access_providers.dart';
import 'package:reveric/shared/providers/session_media.dart';
import 'package:reveric/shared/services/remote_access/media.dart';
import 'package:reveric/shared/services/remote_access/client.dart';
import 'package:reveric/shared/services/remote_access/host.dart';
import 'package:reveric/shared/services/remote_access/pairing.dart';
import 'package:reveric/shared/services/remote_access/routes.dart';
import 'package:reveric/shared/services/remote_access/session_codec.dart'
    show encodeRuntime, decodeRuntime;
import 'package:reveric/shared/heuristic/chat_next_action.dart';
import 'package:reveric/shared/services/remote_access/rpc.dart';
import 'package:reveric/shared/services/remote_access/subscriptions.dart';
import 'package:reveric/shared/providers/session_access.dart';
import 'package:reveric/shared/providers/workspace_capabilities.dart';
import 'package:reveric/shared/providers/todo_providers.dart';
import 'package:reveric/shared/services/ai/chat_attachments.dart';
import 'package:reveric/shared/services/ai/chat_panel_commands.dart'
    show ChatPanelBinding;
import 'package:reveric/shared/services/ai/prompt_template.dart';
import 'package:reveric/shared/services/ai/session_queries.dart';
import 'package:reveric/shared/services/ai/session_commands.dart'
    show DecisionOutcome, SessionCommands;
import 'package:reveric/shared/agent/agent.dart';
import 'package:reveric/shared/agent/fake_agent.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/models/ai_chat_models.dart';
import 'package:reveric/shared/models/novel_agent_skill.dart';
import 'package:reveric/shared/models/novel_workspace.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/ai_session_mode.dart';
import 'package:reveric/shared/models/subagent.dart';
import 'package:reveric/shared/providers/ai_mode_processing.dart';
import 'package:reveric/shared/providers/ai_providers.dart';
import 'package:reveric/shared/providers/novel_agent_skill_providers.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/subagent_providers.dart';
import 'package:reveric/shared/providers/trace_providers.dart';
import 'package:reveric/shared/services/agent_skill_file_store.dart';
import 'package:reveric/shared/services/agent_skill_transfer.dart';
import 'package:reveric/shared/services/ai/chat_prompt_builder.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/ai/chat_session_controller.dart';
import 'package:reveric/shared/services/ai/handoff_service.dart';
import 'package:drift/drift.dart' show Value;
import 'package:reveric/shared/services/ai/prompts/ai_prompt_service.dart';
import 'package:reveric/shared/services/ai/trace_reporter_service.dart';
import 'package:reveric/shared/services/anonymous_outbox_service.dart';
import 'package:reveric/shared/services/device_id_service.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

import '../../../helpers/novel_fixture.dart';
import '../../../helpers/novel_write_fixture.dart';
import '../../../helpers/todo_fixture.dart';

class _Loopback extends HttpOverrides {}

class _Paired extends RemoteAccess {
  _Paired(this.connection);
  final RemoteConnection connection;

  @override
  RemoteState build() =>
      RemoteState(clients: {'desktop': connection}, online: const {'desktop'});
}

Future<void> _withPhone(
  ProviderContainer desktop,
  Future<void> Function(ProviderContainer) run,
) async {
  final router = RemoteRouter();
  registerRemoteRoutes(router, desktop);
  final credentials = RemoteSettings('desktop', hostEnabled: true).withPeer(
    const PairedDevice('phone', 'Phone', 'token', platform: 'android'),
  );
  final host = RemoteHost(
    router: router,
    settings: () => credentials,
    name: () => 'Desktop',
    authorize: (_) async => fail('already paired'),
    seen: (_, _, _) {},
    changed: () {},
  );
  await host.start(address: InternetAddress.loopbackIPv4);
  final connection = RemoteConnection(
    'phone',
    PairedDevice(
      'desktop',
      'Desktop',
      'token',
      platform: 'macos',
      addresses: [Uri.parse('ws://127.0.0.1:${host.port}/remote')],
    ),
    () {},
    name: 'Phone',
  );
  final phone = ProviderContainer(
    overrides: [remoteAccessProvider.overrideWith(() => _Paired(connection))],
  );
  try {
    await HttpOverrides.runWithHttpOverrides(connection.connect, _Loopback());
    expect(connection.online, isTrue);
    await run(phone);
    expect(phone.read(appDatabaseProvider.exists), isFalse);
  } finally {
    phone.dispose();
    connection.close();
    await host.stop();
  }
}

class _EmptyGlobalSubAgents extends GlobalSubAgents {
  @override
  Future<List<SubAgent>> build() async => const [];
}

Future<void> _seedMaterializationWork(
  AppDatabase db,
  String id,
  String path,
) async {
  final now = DateTime(2026);
  await db
      .into(db.novels)
      .insert(
        Novel(
          id: id,
          title: 'Test Novel',
          authorName: '',
          description: '',
          status: 'draft',
          type: 'original',
          contentKind: 'novel',
          contentDatabasePath: path,
          wordCount: 0,
          category: '',
          tags: const [],
          draft: false,
          createdAt: now,
          updatedAt: now,
          deletedAt: notDeletedSentinel,
        ),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const novelId = 'novel_materialization';
  const signal = '__handoff_draft__controller_continuation';
  late AppDatabase appDb;
  late ProviderContainer container;
  late AiSettings settings;
  late String databasePath;
  late DefaultChatComposerStore store;
  late _ObservedSkillStore skillStore;
  late String activeId;
  late FakeProviderClient client;
  late Agent agent;
  late String composer;
  late List<String> adopted;
  late List<String> warnings;
  var rejectAdoption = false;
  setUp(() async {
    final tempDir = await Directory.systemTemp.createTemp(
      'reveric_chat_materialization_test_',
    );
    appDb = AppDatabase.forTest(NativeDatabase.memory());
    databasePath = '${tempDir.path}/content.sqlite';
    await _seedMaterializationWork(appDb, novelId, databasePath);
    final traceHttpClient = http.Client();
    final traceOutbox = AnonymousOutboxService(
      database: appDb,
      httpClient: traceHttpClient,
      getBaseUrl: () => null,
      getEnabled: () => false,
      autoFlush: false,
    );
    skillStore = _ObservedSkillStore(() async => tempDir);
    await skillStore.migrateLegacy(appDb);
    settings = AiSettings(
      providers: [_materializationProvider],
      defaultChatModelId:
          '${_materializationProvider.id}::$_materializationModel',
    );
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(appDb),
        appSettingsDatabaseProvider.overrideWithValue(appDb),
        todoDaoProvider.overrideWith((ref) => TodoDao(appDb)),
        agentSkillAppDatabaseProvider.overrideWithValue(appDb),
        agentSkillFileStoreProvider.overrideWithValue(skillStore),
        novelWriteServiceProvider.overrideWithValue(
          buildNovelWriteService(appDb),
        ),

        // fake provider 是自定义 provider，Pro 门禁会在 AiClient.initialize 兜底拦下。
        aiSettingsProvider.overrideWith((ref) => settings),
        imageGenerationCallbackProvider.overrideWith((ref, workId) => null),
        imageEditCallbackProvider.overrideWith((ref, workId) => null),
        globalSubAgentsProvider.overrideWith(_EmptyGlobalSubAgents.new),
        traceReporterServiceProvider.overrideWithValue(
          TraceReporterService(
            deviceIdService: _MaterializationDeviceIdService(),
            outbox: traceOutbox,
          ),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      traceOutbox.dispose();
      traceHttpClient.close();
      await appDb.close();
      await tempDir.delete(recursive: true);
    });

    activeId = signal;
    adopted = [];
    warnings = [];
    rejectAdoption = false;
    composer = 'Work on the next scene';
    client = FakeProviderClient(
      responses: const [FakeProviderClientResponse.text('done')],
    );
    agent = FakeAgent.create(
      client: client,
      toolManager: FakeAgentToolDispatcher(),
    );
    await appDb.aiChatSessionDao.upsert(
      id: 'source',
      novelId: novelId,
      title: 'Old topic',
    );
    final content = container.read(novelContentDatabaseProvider(databasePath));
    await content.aiChatMessageDao.upsertSessionMessages(
      messages: [
        AiChatMessagesCompanion.insert(
          id: 'old-message',
          sessionId: 'source',
          role: 'user',
          content: const Value('SECRET OLD HISTORY'),
        ),
      ],
    );
    final source = await loadSessionContinuationSource(
      database: appDb,
      contentDatabase: content,
      workId: novelId,
      sessionId: 'source',
    );
    store = DefaultChatComposerStore()
      ..pendingHandoff = buildSessionContinuation(
        source: source!,
        initialText: composer,
      );
    container
        .read(aiChatSessionProvider(signal).notifier)
        .startNewSession(
          sessionId: signal,
          providerId: _materializationProvider.id,
          model: _materializationModel,
          sessionMode: AiSessionMode.chat,
          agentSlug: 'orchestrator',
        );
  });

  ChatSessionController controller({ProviderContainer? scope}) =>
      ChatSessionController(
        container: scope ?? container,
        scope: ChatScope(
          activeSessionId: activeId,
          novel: buildTestNovel(id: novelId, databasePath: databasePath),
          databasePath: databasePath,
        ),
        host: ChatHost(
          clearComposer: () => composer = '',
          focusComposer: () {},
          openModelSelector: () {},
          resetScroll: () {},
          isMounted: () => true,
          restoreComposerText: (text) => composer = text,
          onComposerWarning: warnings.add,
          onActiveSessionIdChanged: (id) async {
            if (rejectAdoption) {
              throw StateError('adoption failed');
            }
            activeId = id!;
            adopted.add(id);
            container
                .read(aiModeProcessingTrackerProvider.notifier)
                .setForegroundSession(
                  mode: AiSessionMode.chat,
                  sessionId: id,
                  foreground: true,
                );
            container.read(aiChatRuntimeProvider(id).notifier).agent = agent;
          },
        ),
        store: store,
        promptBuilder: ChatPromptBuilder(),
        availableSubAgents: const [],
        aiPromptService: AiPromptService(),
        promptContext: AiSessionContext(
          databasePath: databasePath,
          novelName: 'Test Novel',
        ),
      );
  final target = (work: localWorkRef(novelId), sessionId: 'source');

  const remoteWork = (workId: novelId, source: (sourceId: 'desktop'));
  test(
    'paired phone sends once, sees the live turn and controls the desktop queue',
    () async {
      await PromptTemplateService.loadAll();
      await container
          .read(appSettingsProvider.notifier)
          .setAiAgentNextActionSuggestions(false);
      final release = Completer<void>();
      final body = Completer<String>();
      var calls = 0;
      http.Client mock() => MockClient((request) async {
        if (!request.url.path.endsWith('/responses')) {
          return http.Response('{"data":[]}', 200);
        }
        calls++;
        body.complete(request.body);
        await release.future;
        return http.Response(
          'event: response.output_text.delta\n'
          'data: {"type":"response.output_text.delta","sequence_number":1,'
          '"item_id":"message_1","output_index":0,"content_index":0,"delta":"Desktop reply"}\n\n'
          'event: response.completed\n'
          'data: {"type":"response.completed","sequence_number":2,'
          '"response":{"id":"response_1","object":"response","status":"completed","output":[]}}\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      });
      try {
        await http
            .runWithClient(
              () => _withPhone(container, (phone) async {
                final models = await watchValue(
                  phone,
                  sessionModelsProvider(remoteWork.source),
                ).firstWhere((m) => m.options.isNotEmpty);
                expect(models.defaultSelection?.model, _materializationModel);
                final commands = phone.read(
                  sessionCommandsProvider(remoteWork),
                );
                final input = await SessionInput.freeze(
                  originId: 'phone',
                  draft: ChatDraft('Phone first', {}),
                  model: models.defaultSelection,
                  handoff: store.pendingHandoff,
                );
                const draft = (work: remoteWork, sessionId: signal);
                final started =
                    await commands.submit(draft, input) as SubmitStarted;
                expect(
                  (await commands.submit(draft, input) as SubmitStarted).turnId,
                  started.turnId,
                );
                expect(await body.future, contains('Phone first'));
                final current = (
                  work: remoteWork,
                  sessionId: started.sessionId,
                );
                final history = await watchProvider(
                  phone,
                  sessionHistoryProvider(remoteWork),
                ).first;
                expect(
                  history.map((row) => row.id),
                  contains(started.sessionId),
                );
                final transcript = StreamIterator(
                  watchProvider(phone, sessionTranscriptProvider(current)),
                );
                try {
                  expect(await transcript.moveNext(), isTrue);
                  expect(
                    transcript.current.messages.map((m) => m.id),
                    contains(started.turnId),
                  );
                  final queued =
                      await commands.submit(
                            current,
                            await SessionInput.freeze(
                              originId: 'other',
                              draft: ChatDraft('Follow up', {}),
                            ),
                          )
                          as SubmitQueued;
                  final runtime = await watchProvider(
                    phone,
                    sessionRuntimeProvider(current),
                  ).first;
                  expect(runtime.queued?.inputId, queued.inputId);
                  expect(runtime.phase, SessionPhase.running);
                  expect(
                    (await commands.clearQueue(current))?.originId,
                    'other',
                  );
                  final done = container
                      .read(aiChatRuntimeProvider(started.sessionId).notifier)
                      .waitForActiveRequests();
                  release.complete();
                  await done;
                  while (await transcript.moveNext()) {
                    final last = transcript.current.messages.last;
                    if (last.role == AiMessageRole.assistant &&
                        !last.isStreaming &&
                        last.effectiveText.isNotEmpty) {
                      break;
                    }
                  }
                  expect(
                    transcript.current.messages.last.effectiveText,
                    'Desktop reply',
                  );
                  expect(calls, 1);
                  expect(
                    phone.read(aiChatSessionProvider(started.sessionId).exists),
                    isFalse,
                  );
                } finally {
                  await transcript.cancel();
                }
              }),
              mock,
            )
            .timeout(const Duration(seconds: 30));
      } finally {
        if (!release.isCompleted) {
          release.complete();
        }
      }
    },
  );

  test('older runtime frames without suggestions still decode', () {
    final frame = encodeRuntime(
      const SessionRuntimeSnapshot(phase: SessionPhase.idle),
    );
    expect(frame.containsKey('nextActions'), isFalse);
    expect(decodeRuntime(target, frame).nextActions, isNull);
  });

  test(
    'paired phone receives one host-generated set of actions and consumes locally',
    () async {
      await PromptTemplateService.loadAll();
      await container.read(appSettingsProvider.future);
      expect(container.read(aiAgentNextActionSuggestionsProvider), isTrue);
      final release = Completer<void>();
      final bodies = <String>[];
      http.Client mock() => MockClient((request) async {
        if (!request.url.path.endsWith('/responses')) {
          return http.Response('{"data":[]}', 200);
        }
        bodies.add(request.body);
        final index = bodies.length;
        await release.future;
        final text = index == 1
            ? 'Desktop reply'
            : jsonEncode({
                'suggestions': [
                  {'kind': 'work', 'label': 'Open', 'work_id': 'other'},
                  {
                    'kind': 'prompt',
                    'label': 'Continue',
                    'prompt': 'Next chapter',
                  },
                  {
                    'kind': 'prompt',
                    'label': 'Review',
                    'prompt': 'Check dates',
                  },
                ],
              });
        return http.Response(
          'event: response.output_text.delta\n'
          'data: {"type":"response.output_text.delta","sequence_number":1,'
          '"item_id":"message_$index","output_index":0,"content_index":0,"delta":${jsonEncode(text)}}\n\n'
          'event: response.completed\n'
          'data: {"type":"response.completed","sequence_number":2,'
          '"response":{"id":"response_$index","object":"response","status":"completed","output":[]}}\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      });
      try {
        await http
            .runWithClient(
              () => _withPhone(container, (phone) async {
                final models = await watchValue(
                  phone,
                  sessionModelsProvider(remoteWork.source),
                ).firstWhere((m) => m.options.isNotEmpty);
                final input = await SessionInput.freeze(
                  originId: 'phone',
                  draft: ChatDraft('Phone question', {}),
                  model: models.defaultSelection,
                  handoff: store.pendingHandoff,
                );
                final commands = phone.read(
                  sessionCommandsProvider(remoteWork),
                );
                final started =
                    await commands.submit((
                          work: remoteWork,
                          sessionId: signal,
                        ), input)
                        as SubmitStarted;
                final current = (
                  work: remoteWork,
                  sessionId: started.sessionId,
                );
                final remote = sessionRuntimeProvider(current);
                final prompt = remotePromptProvider(current);
                final subscription = phone.listen(prompt, (_, _) {});
                final host = aiChatRuntimeProvider(started.sessionId);
                try {
                  expect(
                    (await phone.read(remote.future)).phase,
                    SessionPhase.running,
                  );
                  release.complete();
                  final snapshot = await watchProvider(
                    phone,
                    remote,
                  ).firstWhere((s) => s.nextActions != null && !s.isEditing);
                  final actions = snapshot.nextActions!;
                  expect(actions.prompt, 'Next chapter');
                  expect(actions.buttons.map((a) => a.label), [
                    'Open',
                    'Review',
                  ]);
                  expect(
                    (actions.buttons.first.target as WorkActionTarget).workId,
                    'other',
                  );
                  expect(
                    (actions.buttons.last.target as PromptActionTarget).prompt,
                    'Check dates',
                  );
                  expect(bodies, hasLength(2));
                  expect(bodies.last, contains('Desktop reply'));
                  expect(bodies.last, contains('下一步建议'));
                  final offered = subscription.read()!;
                  expect(phone.read(prompt.notifier).consume(offered), isTrue);
                  expect(subscription.read(), isNull);
                  expect(container.read(host).promptPrediction, 'Next chapter');
                  final runtime = container.read(host.notifier);
                  expect(
                    runtime.consumePromptPrediction(
                      actions.requestId,
                      'Next chapter',
                    ),
                    isTrue,
                  );
                  await container
                      .read(sessionTodosProvider(started.sessionId).notifier)
                      .saveTodos([createTodo(content: 'Review')]);
                  final refreshed = await watchProvider(
                    phone,
                    remote,
                  ).firstWhere((s) => s.todos.isNotEmpty);
                  expect(refreshed.nextActions?.prompt, 'Next chapter');
                  expect(subscription.read(), isNull);
                  final next = runtime.startRequest();
                  try {
                    final busy = await watchProvider(
                      phone,
                      remote,
                    ).firstWhere((s) => s.isRequestInFlight);
                    expect(busy.nextActions, isNull);
                    expect(
                      phone.read(prompt.notifier).consume(offered),
                      isFalse,
                    );
                  } finally {
                    runtime.markRequestIdle(next, notifyOnComplete: false);
                  }
                  expect(phone.read(host.exists), isFalse);
                } finally {
                  subscription.close();
                }
              }),
              mock,
            )
            .timeout(const Duration(seconds: 30));
      } finally {
        if (!release.isCompleted) {
          release.complete();
        }
      }
    },
  );

  test(
    'phone sends image and audio bytes with their draft position and display name',
    () async {
      final endpoint = _RecordingSessionCommands();
      final desktop = ProviderContainer.test(
        overrides: [
          sessionCommandsProvider(target.work).overrideWithValue(endpoint),
        ],
      );
      final image = Uint8List(300000)..last = 31;
      final input = await SessionInput.freeze(
        originId: 'phone',
        draft: ChatDraft('See \ue000 here\ue001', {
          '\ue001': ChatDraftAttachment(
            NamedChatFile.data(
              Uint8List.fromList([10, 20, 30]),
              name: 'voice.wav',
            ),
          ),
          '\ue000': ChatDraftAttachment(
            NamedChatFile.data(image, name: '场景.png'),
            imageNumber: 2,
          ),
        }),
      );
      await _withPhone(desktop, (phone) async {
        final commands = phone.read(sessionCommandsProvider(remoteWork));
        expect(
          await commands.submit((work: remoteWork, sessionId: 'source'), input),
          isA<SubmitQueued>(),
        );
        expect(endpoint.target, target);
        final draft = endpoint.input.draft;
        expect(draft.text, input.draft.text);
        final file = draft.attachments['\ue000']!;
        expect(file.name, '场景.png');
        expect(file.imageNumber, 2);
        final audio = draft.attachments['\ue001']!;
        expect(audio.name, 'voice.wav');
        expect(await audio.readBytes(), [10, 20, 30]);
        expect(await file.readBytes(), orderedEquals(image));
      });
    },
  );

  test(
    'long histories keep media out of JSON and read images by block ID',
    () async {
      final lease = container.listen(
        aiChatSessionProvider('source'),
        (_, _) {},
      );
      addTearDown(lease.close);
      final bytes = Uint8List(256 * 1024 + 1)..last = 7;
      final rows = [
        for (var i = 0; i < 65; i++)
          AiMessage.user(id: 'u$i', content: 'Line $i'),
        AiMessage.assistant(
          id: 'photo',
          content: '',
          blocks: [
            AiImageBlock(
              id: 'pic',
              prompt: 'scene',
              imageBase64: base64Encode(bytes),
            ),
          ],
        ),
      ];
      final notifier = container.read(aiChatSessionProvider('source').notifier);
      notifier.loadSession(
        sessionId: 'source',
        title: 'Conversation',
        messages: rows,
      );
      await _withPhone(container, (phone) async {
        const current = (work: remoteWork, sessionId: 'source');
        final history = StreamIterator(
          watchProvider(phone, sessionTranscriptProvider(current)),
        );
        try {
          expect(await history.moveNext(), isTrue);
          final messages = history.current.messages;
          expect(messages, hasLength(rows.length));
          final image = messages.last.blocks.single as AiImageBlock;
          expect(image.imageBase64, isNull);
          final media = phone.read(sessionMediaProvider(current))!;
          final provider =
              media.generatedImage(image, published: false) as RemoteImage;
          expect(
            await provider.client.read(provider.name, provider.args),
            orderedEquals(bytes),
          );
          notifier.replaceMessages(rows.take(62).toList());
          expect(await history.moveNext(), isTrue);
          expect(history.current.messages.last.id, 'u61');
          expect(history.current.messages.first, same(messages.first));
        } finally {
          await history.cancel();
        }
      });
    },
  );

  test(
    'opening a remote audio attachment resolves its host block and releases the stream',
    () async {
      final root = File(databasePath).parent;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => root.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await RevericPaths.initialize();
      const clip = AiAttachmentBlock(
        id: 'sound',
        name: 'speech.wav',
        path: 'file_workspaces/$novelId/sessions/source/recording.wav',
        mimeType: 'audio/wav',
      );
      final recording = File('${root.path}/${clip.path}');
      await recording.parent.create(recursive: true);
      await recording.writeAsBytes([1, 2, 3, 4]);
      final lease = container.listen(
        aiChatSessionProvider('source'),
        (_, _) {},
      );
      addTearDown(lease.close);
      container
          .read(aiChatSessionProvider('source').notifier)
          .loadSession(
            sessionId: 'source',
            title: 'Conversation',
            messages: [
              AiMessage.user(id: 'voice', content: '', blocks: const [clip]),
            ],
          );
      await _withPhone(container, (phone) async {
        const current = (work: remoteWork, sessionId: 'source');
        final media = phone.read(sessionMediaProvider(current))!;
        final player = await media.audio(clip.withPath(clip.id));
        final uri = Uri.parse(player.dataSource);
        final http = HttpOverrides.runWithHttpOverrides(
          () => HttpClient(),
          _Loopback(),
        );
        addTearDown(() => http.close(force: true));
        try {
          final response = await (await http.getUrl(uri)).close();
          expect(response.headers.contentType?.mimeType, 'audio/wav');
          expect((await response.toList()).expand((b) => b), [1, 2, 3, 4]);
        } finally {
          await player.dispose();
        }
        await expectLater(
          Socket.connect(uri.host, uri.port),
          throwsA(isA<SocketException>()),
        );
      });
    },
  );

  test(
    'remote questions, approvals and todos retain the phone source and resolve on the host',
    () async {
      await appDb.todoDao.saveTodos('source', [createTodo(content: 'Outline')]);
      final runtime = container.read(aiChatRuntimeProvider('source').notifier);
      final run = runtime.startRequest();
      final pending = runtime.registerAskUser(
        const AskUserRequest(
          callId: 'ask',
          questions: [AskUserQuestion(id: 'q', question: 'Keep?')],
        ),
      );
      final outcome = container
          .read(aiToolApprovalControllerProvider)
          .request(
            AiToolApprovalRequest(
              ownerSessionId: 'source',
              approvalId: 'approval',
              callId: 'tool',
              toolName: 'Read',
              action: 'files.read',
              permissionContext: const ToolPermissionContext(workId: novelId),
              targetPath: 'test',
              arguments: const {},
              saveRule: (_, _) async => fail('one time'),
            ),
          );
      try {
        await _withPhone(container, (phone) async {
          const current = (work: remoteWork, sessionId: 'source');
          final snapshot = await watchProvider(
            phone,
            sessionRuntimeProvider(current),
          ).first;
          expect(snapshot.todos.single.content, 'Outline');
          expect(snapshot.approvals.single.ref.session, current);
          expect(snapshot.questions.single.ref.session, current);
          final commands = phone.read(sessionCommandsProvider(remoteWork));
          expect(
            await commands.approve(snapshot.approvals.single.ref, allow: false),
            DecisionOutcome.applied,
          );
          expect(await outcome, ToolApprovalOutcome.denied);
          expect(
            await commands.answer(snapshot.questions.single.ref, const [
              AskUserAnswer(questionId: 'q', answer: 'Yes'),
            ]),
            DecisionOutcome.applied,
          );
          expect((await pending.future).answers?.single.answer, 'Yes');
          await commands.stop(current);
          expect(
            runtime.lastCancellationSource,
            AiChatCancelSource.stopButton.code,
          );
        });
      } finally {
        runtime.markRequestIdle(run, notifyOnComplete: false);
      }
    },
  );

  test('only the last runtime viewer leaving cancels the prediction', () async {
    await container.read(appSettingsProvider.future);
    final queries = container.read(sessionQueriesProvider(target.work));
    final first = StreamIterator(queries.watchRuntime(target));
    final second = StreamIterator(queries.watchRuntime(target));
    addTearDown(first.cancel);
    addTearDown(second.cancel);
    expect(await first.moveNext(), isTrue);
    expect(await second.moveNext(), isTrue);
    final provider = aiChatRuntimeProvider(target.sessionId);
    final runtime = container.read(provider.notifier);
    final run = runtime.startRequest();
    final response = Completer<List<ChatNextAction>>();
    var cancelled = false;
    final pending = runtime.suggestNextActions(run, (token) {
      token.onCancel(() => cancelled = true);
      return response.future;
    });
    await first.cancel();
    expect(cancelled, isFalse);
    await second.cancel();
    expect(cancelled, isTrue);
    response.complete(const [
      ChatNextAction(
        id: '1',
        label: 'Late',
        target: PromptActionTarget('Late'),
      ),
    ]);
    await pending;
    expect(container.read(provider).nextActions, isEmpty);
    runtime.markRequestIdle(run, notifyOnComplete: false);
  });

  test(
    'runtime includes saved todos and publishes edits without a turn',
    () async {
      final todo = createTodo(content: 'Outline');
      await appDb.todoDao.saveTodos(target.sessionId, [todo]);
      final queries = container.read(sessionQueriesProvider(target.work));
      final snapshots = StreamIterator(queries.watchRuntime(target));
      addTearDown(snapshots.cancel);
      expect(await snapshots.moveNext(), isTrue);
      expect(snapshots.current.todos.single.content, 'Outline');

      await container
          .read(sessionTodosProvider(target.sessionId).notifier)
          .updateTodo(todo.copyWith(content: 'Chapter'));
      expect(await snapshots.moveNext(), isTrue);
      expect(snapshots.current.todos.single.content, 'Chapter');
    },
  );

  test('headless rollback restores the saved user prompt', () async {
    await PromptTemplateService.loadAll();
    final commands = container.read(sessionCommandsProvider(target.work));
    expect(
      await commands.rollbackTurn(target, 'old-message'),
      'SECRET OLD HISTORY',
    );
  });

  test(
    'unsupported audio on the default model fails before session creation or reading the source',
    () async {
      container
          .read(aiChatSessionProvider(signal).notifier)
          .startNewSession(sessionId: signal);
      final outcome = await controller().send(
        'listen\ue000',
        draft: ChatDraft('listen\ue000', {
          '\ue000': ChatDraftAttachment(
            NamedChatFile.path('$databasePath.missing', name: 'line.wav'),
          ),
        }),
      );
      expect((outcome as SubmitRejected).code, 'audio_unsupported');
      expect(warnings, [LocaleKeys.aiAudioInputUnsupported]);
      expect(adopted, isEmpty);
      expect(composer, 'Work on the next scene');
      expect(store.pendingHandoff!.sourceSessionId, 'source');
    },
  );

  test(
    'a text-only default rejects images before creating a session',
    () async {
      settings = AiSettings(
        providers: [
          _materializationProvider.copyWith(models: ['deepseek-chat']),
        ],
      );
      container.invalidate(aiSettingsProvider);
      container
          .read(aiChatSessionProvider(signal).notifier)
          .startNewSession(sessionId: signal);
      final outcome = await controller().send(
        'see\ue000',
        draft: ChatDraft('see\ue000', {
          '\ue000': ChatDraftAttachment(
            NamedChatFile.path('$databasePath.missing', name: 'image.png'),
          ),
        }),
      );
      expect((outcome as SubmitRejected).code, 'image_unsupported');
      expect(adopted, isEmpty);
      expect(composer, 'Work on the next scene');
    },
  );

  test(
    'frozen session input survives loss of file access and draft edits',
    () async {
      final file = File('$databasePath.md');
      await file.writeAsString('original');
      final references = <AiContextReference>[
        const AiContextReference.file(
          itemId: 'file',
          label: 'test',
          content: 'original',
        ),
      ];
      final input = await SessionInput.freeze(
        originId: 'client',
        draft: ChatDraft('\ue000', {
          '\ue000': ChatDraftAttachment(
            NamedChatFile.path(file.path, name: 'file.md'),
          ),
        }),
        references: references,
      );
      references.clear();
      await file.writeAsString('changed');
      expect(input.references.single.itemId, 'file');
      expect(
        await input.draft.attachments.values.single.file.readAsString(),
        'original',
      );
    },
  );

  test(
    'model choice and submit use the same source without touching a local session of the same ID',
    () async {
      activeId = target.sessionId;
      const source = (sourceId: 'computer');
      const work = (source: source, workId: novelId);
      final commands = _RecordingSessionCommands();
      final provider = _materializationProvider.copyWith(
        models: ['gpt-5', 'existing'],
      );
      final remote = ProviderContainer.test(
        overrides: [
          workspaceCapabilitiesProvider(source).overrideWithValue(
            const WorkspaceCapabilities(
              canReadModels: true,
              canSelectModel: true,
            ),
          ),
          aiModelDirectoryProvider(source, AiModelKind.chat).overrideWithValue(
            AiModelDirectory.fromSettings(
              AiSettings(
                providers: [provider],
                defaultChatModelId: '${provider.id}::gpt-5',
                defaultChatReasoningEffort: 'high',
              ),
              AiModelKind.chat,
            ),
          ),
          sessionCommandsProvider(work).overrideWithValue(commands),
        ],
      );
      final models = remote.read(sessionModelsProvider(source));
      final current = models.displayed(
        providerId: provider.id,
        model: 'existing',
        reasoningEffort: null,
        pending: null,
      );
      expect(current?.model, 'existing');
      final selected = models.displayed(
        providerId: null,
        model: null,
        reasoningEffort: null,
        pending: null,
      )!;
      expect(selected.model, 'gpt-5');
      expect(selected.reasoningEffort, 'high');
      final panel = remote.read(
        chatPanelCommandsProvider((work: work, sessionId: target.sessionId)),
      );
      final receipt = await panel.send(
        (host: controller().host, store: store, workspace: emptyChatWorkspace),
        ChatDraft(composer, const {}),
        model: selected,
      );
      expect(receipt, isA<SubmitQueued>());
      expect(commands.target, (work: work, sessionId: target.sessionId));
      expect(commands.input.model, same(selected));
      expect(commands.input.draft.text, 'Work on the next scene');
      expect(composer, isEmpty);
      expect(
        remote.read(aiChatRuntimeProvider(target.sessionId).exists),
        isFalse,
      );
      expect(remote.read(aiSettingsProvider.exists), isFalse);
    },
  );

  test(
    'revoked model selection keeps the draft and session unchanged',
    () async {
      final scoped = ProviderContainer.test(
        overrides: [
          workspaceCapabilitiesProvider(
            localSource,
          ).overrideWithValue(const WorkspaceCapabilities(canReadModels: true)),
          aiSettingsProvider.overrideWithValue(
            AiSettings(providers: [_materializationProvider]),
          ),
        ],
      );
      final receipt = await controller(scope: scoped).send(
        composer,
        pendingModelSelection: PendingChatModelSelection(
          providerId: _materializationProvider.id,
          model: 'different-model',
        ),
      );
      expect(receipt, isA<SubmitRejected>());
      expect(composer, 'Work on the next scene');
      expect(adopted, isEmpty);
      expect(scoped.read(aiChatSessionProvider(activeId)).model, isNull);
    },
  );

  test(
    'queued attachment fallback preserves bound model when model selection is revoked',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'reveric_chat_queued_fallback_',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(channel, (call) async => root.path);
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await root.delete(recursive: true);
      });
      await RevericPaths.initialize();

      activeId = 'bound-session';
      store.pendingHandoff = null;
      await appDb.aiChatSessionDao.upsert(
        id: activeId,
        novelId: novelId,
        title: 'Bound session',
        provider: _materializationProvider.id,
        model: _materializationModel,
        agentSlug: 'orchestrator',
      );
      final restricted = ProviderContainer.test(
        overrides: [
          appDatabaseProvider.overrideWithValue(appDb),
          appSettingsDatabaseProvider.overrideWithValue(appDb),
          todoDaoProvider.overrideWith((ref) => TodoDao(appDb)),
          agentSkillAppDatabaseProvider.overrideWithValue(appDb),
          agentSkillFileStoreProvider.overrideWithValue(skillStore),
          novelWriteServiceProvider.overrideWithValue(
            buildNovelWriteService(appDb),
          ),
          aiSettingsProvider.overrideWith((ref) => settings),
          imageGenerationCallbackProvider.overrideWith((ref, workId) => null),
          imageEditCallbackProvider.overrideWith((ref, workId) => null),
          globalSubAgentsProvider.overrideWith(_EmptyGlobalSubAgents.new),
          traceReporterServiceProvider.overrideWithValue(
            container.read(traceReporterServiceProvider),
          ),
          workspaceCapabilitiesProvider(
            localSource,
          ).overrideWithValue(const WorkspaceCapabilities(canReadModels: true)),
        ],
      );
      expect(
        restricted.read(sessionModelsProvider(localSource)).canSelect,
        isFalse,
      );
      final sessionSub = restricted.listen(
        aiChatSessionProvider(activeId),
        (_, _) {},
      );
      addTearDown(sessionSub.close);
      restricted
          .read(aiChatSessionProvider(activeId).notifier)
          .startNewSession(
            sessionId: activeId,
            providerId: _materializationProvider.id,
            model: _materializationModel,
            sessionMode: AiSessionMode.chat,
            agentSlug: 'orchestrator',
          );

      final firstTurnStarted = Completer<void>();
      final finishFirstTurn = Completer<void>();
      var turnCount = 0;
      final delayedClient = FakeProviderClient(
        responder: (_) async {
          turnCount++;
          if (turnCount == 1) {
            firstTurnStarted.complete();
            await finishFirstTurn.future;
            return const FakeProviderClientResponse.text('first done');
          }
          return const FakeProviderClientResponse.text('second done');
        },
      );
      final runtime = restricted.read(aiChatRuntimeProvider(activeId).notifier);
      runtime.agent = FakeAgent.create(
        client: delayedClient,
        toolManager: FakeAgentToolDispatcher(),
      );

      final firstSend = controller(scope: restricted).send('First turn');
      await firstTurnStarted.future.timeout(const Duration(seconds: 5));
      expect(runtime.hasActiveRequest, isTrue);

      final attachmentReading = Completer<void>();
      final releaseAttachment = Completer<void>();
      final attachment = _DelayedChatFile(
        Uint8List.fromList(utf8.encode('queued attachment body')),
        name: 'note.txt',
        onReadStart: attachmentReading,
        releaseRead: releaseAttachment,
      );
      composer = 'Follow up';
      final secondSend = controller(scope: restricted).send(
        'Follow up \ue000',
        draft: ChatDraft('Follow up \ue000', {
          '\ue000': ChatDraftAttachment(attachment),
        }),
      );
      await attachmentReading.future.timeout(const Duration(seconds: 5));

      finishFirstTurn.complete();
      expect(
        await firstSend.timeout(const Duration(seconds: 5)),
        isA<SubmitStarted>(),
      );
      expect(runtime.hasActiveRequest, isFalse);

      releaseAttachment.complete();
      final outcome = await secondSend.timeout(const Duration(seconds: 5));
      expect(outcome, isA<SubmitStarted>());
      expect(composer, isEmpty);
      expect(warnings, isEmpty);
      expect(turnCount, 2);
    },
  );

  test(
    'a removed model does not replace an existing session or consume the draft',
    () async {
      final result = await controller().send(
        composer,
        pendingModelSelection: PendingChatModelSelection(
          providerId: _materializationProvider.id,
          model: 'removed',
        ),
      );
      expect((result as SubmitRejected).code, 'model_unavailable');
      expect(composer, 'Work on the next scene');
      expect(adopted, isEmpty);
      expect(
        container.read(aiChatSessionProvider(activeId)).model,
        _materializationModel,
      );
    },
  );

  test('a session with a removed model keeps its draft and binding', () async {
    activeId = target.sessionId;
    container
        .read(aiChatSessionProvider(activeId).notifier)
        .startNewSession(
          sessionId: activeId,
          providerId: _materializationProvider.id,
          model: 'removed',
        );
    final result = await controller().send(composer);
    expect((result as SubmitRejected).code, 'model_unavailable');
    expect(composer, 'Work on the next scene');
    expect(store.pendingHandoff?.sourceSessionId, 'source');
    expect(container.read(aiChatSessionProvider(activeId)).model, 'removed');
  });

  test(
    'panel adopts first send and restores queued drafts on clear and stop',
    () async {
      await PromptTemplateService.loadAll();
      final work = target.work;
      container.listen(novelProvider(work), (_, _) {});
      await container.read(novelProvider(work).future);
      final started = Completer<void>();
      final reply = Completer<void>();
      client = FakeProviderClient(
        responder: (request) async {
          started.complete();
          await reply.future;
          return const FakeProviderClientResponse.text('done');
        },
      );
      agent = FakeAgent.create(
        client: client,
        toolManager: FakeAgentToolDispatcher(),
      );
      ChatPanelBinding binding() => (
        host: controller().host,
        store: store,
        workspace: (
          section: NovelWorkspaceSection.chapters,
          chapterId: 'chapter_1',
          chapterTitle: 'Chapter 1',
          seasonId: null,
          episodeId: null,
          hasMultipleSeasons: false,
          embedded: true,
        ),
      );
      final draft = (work: work, sessionId: signal);
      container.listen(chatPanelSessionProvider(draft), (_, _) {});
      final commands = container.read(chatPanelCommandsProvider(draft));
      commands.initializeDraft(store.pendingHandoff);
      commands.activate(binding().workspace);
      expect(
        container.read(aiSessionContextNotifierProvider).chapterId,
        'chapter_1',
      );
      final first = commands.send(binding(), ChatDraft(composer, const {}));
      try {
        await started.future.timeout(const Duration(seconds: 8));
        expect(adopted, [activeId]);
        expect(activeId, isNot(signal));
        expect(composer, isEmpty);
        expect(store.pendingHandoff, isNull);
        final current = (work: work, sessionId: activeId);
        final active = container.listen(
          chatPanelCommandsProvider(current),
          (_, _) {},
        );
        final runtime = container.listen(
          aiChatRuntimeProvider(activeId),
          (_, _) {},
        );
        for (final action in ['clear', 'stop']) {
          composer = 'queued for $action';
          final queued = await active.read().send(
            binding(),
            ChatDraft(composer, const {}),
          );
          expect(queued, isA<SubmitQueued>());
          expect(runtime.read().queuedMessage?.sessionId, activeId);
          expect(composer, isEmpty);
          if (action == 'clear') {
            await active.read().clearQueue();
            expect(runtime.read().isRequestInFlight, isTrue);
          } else {
            await active.read().stop();
            expect(runtime.read().isRequestInFlight, isFalse);
          }
          expect(composer, 'queued for $action');
          expect(runtime.read().queuedMessage, isNull);
        }
      } finally {
        reply.complete();
        expect(await first, isA<SubmitStarted>());
      }
    },
  );

  test(
    'source panel submits a draft, adopts its ID and restores its own queued input',
    () async {
      const work = (source: (sourceId: 'pc'), workId: novelId);
      final endpoint = _RecordingSessionCommands();
      final phone = ProviderContainer.test(
        overrides: [sessionCommandsProvider(work).overrideWithValue(endpoint)],
      );
      const workspace = (
        section: NovelWorkspaceSection.screenplay_script,
        chapterId: null,
        chapterTitle: null,
        seasonId: 'season',
        episodeId: 'episode',
        hasMultipleSeasons: true,
        embedded: true,
      );
      final panel = (
        host: ChatHost(
          isMounted: () => true,
          clearComposer: () => composer = '',
          focusComposer: () {},
          resetScroll: () {},
          openModelSelector: () {},
          onActiveSessionIdChanged: (id) async => activeId = id!,
          onComposerWarning: warnings.add,
          restoreComposerText: (text) => composer = text,
        ),
        store: store,
        workspace: workspace,
      );
      final first = phone.read(
        chatPanelCommandsProvider((work: work, sessionId: signal)),
      );
      final model = PendingChatModelSelection(
        providerId: 'pc-model',
        model: 'model',
      );
      final broken = await first.send(
        panel,
        ChatDraft('\ue000', {
          '\ue000': ChatDraftAttachment(
            NamedChatFile.path('$databasePath.missing', name: 'missing.txt'),
          ),
        }),
      );
      expect(broken, isA<SubmitRejected>());
      expect(warnings, [LocaleKeys.aiAttachmentReadFailed]);
      for (final (code, warning) in const [
        ('session_unavailable', LocaleKeys.aiChatSessionUnavailable),
        ('model_switch_in_flight', LocaleKeys.aiChatModelSwitchInFlight),
        ('empty_input', LocaleKeys.aiChatEmptyInput),
        ('session_mutation', LocaleKeys.aiChatSessionUpdating),
      ]) {
        endpoint.receipt = SubmitRejected(code);
        await first.send(panel, ChatDraft(composer, const {}), model: model);
        expect(warnings.last, warning);
      }
      expect(composer, 'Work on the next scene');
      expect(store.pendingHandoff?.sourceSessionId, 'source');
      expect(activeId, signal);
      endpoint.receipt = const SubmitStarted('turn', sessionId: 'created');
      await first.send(panel, ChatDraft(composer, const {}), model: model);
      expect(endpoint.target, (work: work, sessionId: signal));
      expect(endpoint.input.workspace, workspace);
      expect(endpoint.input.model, same(model));
      expect(endpoint.input.handoff?.sourceSessionId, 'source');
      expect(activeId, 'created');
      expect(composer, isEmpty);
      endpoint.receipt = const SubmitQueued('queued');
      final active = phone.read(
        chatPanelCommandsProvider((work: work, sessionId: activeId)),
      );
      composer = 'next';
      await active.send(panel, ChatDraft(composer, const {}));
      expect(endpoint.target.sessionId, activeId);
      expect(composer, isEmpty);
      await active.clearQueue(panel);
      expect(composer, 'next');
      expect(phone.read(aiChatRuntimeProvider(activeId).exists), isFalse);
      expect(phone.read(aiChatSessionProvider(activeId).exists), isFalse);
      expect(phone.read(appDatabaseProvider.exists), isFalse);
    },
  );

  test(
    'cold first send preserves the active desktop chat and runs the queued turn immediately',
    () async {
      await PromptTemplateService.loadAll();
      final db = container.read(novelContentDatabaseProvider(databasePath));
      await db.novelStateDao.setActiveChatSessionId('source');
      await db.novelStateDao.upsert(
        key: 'novel_onboarding',
        status: 'eligible',
      );
      await container.read(appSettingsProvider.notifier).setUsername('Ada');
      expect(container.read(aiAgentNextActionSuggestionsProvider), isTrue);
      final chapter = await NovelContentService(
        db,
      ).createChapter(siblingOrder: 0, title: 'The gate');
      final workspace = (
        section: NovelWorkspaceSection.chapters,
        chapterId: chapter,
        chapterTitle: 'The gate',
        seasonId: null,
        episodeId: null,
        hasMultipleSeasons: false,
        embedded: false,
      );
      final commands = container.read(sessionCommandsProvider(target.work));
      final firstBody = Completer<String>();
      final secondBody = Completer<String>();
      var modelRequests = 0;
      final release = Completer<void>();
      final finish = Completer<void>();
      http.Client clientFactory() => MockClient((request) async {
        if (!request.url.path.endsWith('/responses')) {
          return http.Response('{"data":[]}', 200);
        }
        modelRequests++;
        if (!firstBody.isCompleted) {
          firstBody.complete(request.body);
          await release.future;
        } else {
          secondBody.complete(request.body);
          await finish.future;
        }
        return http.Response(
          'event: response.output_text.delta\n'
          'data: {"type":"response.output_text.delta","sequence_number":1,'
          '"item_id":"message_1","output_index":0,"content_index":0,"delta":"Reply"}\n\n'
          'event: response.completed\n'
          'data: {"type":"response.completed","sequence_number":2,'
          '"response":{"id":"response_1","object":"response","status":"completed","output":[]}}\n\n',
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      });
      try {
        await http
            .runWithClient(() async {
              final input = await SessionInput.freeze(
                originId: 'phone',
                draft: ChatDraft('Phone first', const {}),
                handoff: store.pendingHandoff,
                model: PendingChatModelSelection(
                  providerId: _materializationProvider.id,
                  model: _materializationModel,
                ),
                workspace: workspace,
              );
              final receipt = await commands.submit((
                work: target.work,
                sessionId: signal,
              ), input);
              expect(receipt, isA<SubmitStarted>());
              final id = (receipt as SubmitStarted).sessionId;
              expect(id, isNot(anyOf('source', signal)));
              final body = await firstBody.future.timeout(
                const Duration(seconds: 8),
              );
              expect(body, contains('Phone first'));
              expect(body, contains('Ada 的创意总监'));
              expect(body, contains('## 初始化设置'));
              expect(body, contains('/chapters/$chapter'));
              expect(body, contains('source'));
              expect(await db.novelStateDao.getActiveChatSessionId(), 'source');
              final row = await appDb.aiChatSessionDao.getById(id);
              expect(row?.title, 'Phone first');
              expect(row?.model, _materializationModel);
              final current = (work: target.work, sessionId: id);
              final next = await SessionInput.freeze(
                originId: 'phone',
                draft: ChatDraft('Phone next', const {}),
                workspace: workspace,
              );
              final queued =
                  await commands.submit(current, next) as SubmitQueued;
              final runtime = container.read(
                aiChatRuntimeProvider(id).notifier,
              );
              final now = commands.sendQueuedNow(current, workspace);
              await now.timeout(const Duration(seconds: 8));
              expect(
                runtime.lastCancellationSource,
                AiChatCancelSource.sendQueuedMessageNow.code,
              );
              release.complete();
              final nextBody = await secondBody.future.timeout(
                const Duration(seconds: 8),
              );
              expect(nextBody, contains('Phone next'));
              expect(nextBody, contains('/chapters/$chapter'));
              final done = runtime.waitForActiveRequests();
              finish.complete();
              await done.timeout(const Duration(seconds: 8));
              expect(modelRequests, 2, reason: '无人订阅时，排队接力不再发起建议请求');
              final messages = await db.aiChatMessageDao.getBySession(id);
              expect(
                messages.where((row) => row.id == receipt.turnId),
                hasLength(1),
              );
              expect(
                messages.where((row) => row.id == queued.inputId),
                hasLength(1),
              );
              expect(await db.novelStateDao.getActiveChatSessionId(), 'source');
            }, clientFactory)
            .timeout(const Duration(seconds: 25));
      } finally {
        if (!release.isCompleted) {
          release.complete();
        }
        if (!finish.isCompleted) {
          finish.complete();
        }
      }
    },
  );

  test('cold submit without a watcher returns before the model replies', () async {
    await PromptTemplateService.loadAll();
    await appDb.aiChatSessionDao.upsert(
      id: 'source',
      novelId: novelId,
      title: 'No page',
      model: _materializationModel,
      provider: _materializationProvider.id,
      agentSlug: 'orchestrator',
    );
    final input = await SessionInput.freeze(
      originId: 'client',
      draft: ChatDraft('Continue', {}),
    );
    final commands = container.read(sessionCommandsProvider(target.work));
    final body = Completer<String>();
    final reply = Completer<void>();
    http.Client clientFactory() => MockClient((request) async {
      if (!request.url.path.endsWith('/responses')) {
        return http.Response('{"data":[]}', 200);
      }
      if (!body.isCompleted) {
        body.complete(request.body);
      }
      await reply.future;
      return http.Response(
        'event: response.output_text.delta\n'
        'data: {"type":"response.output_text.delta","sequence_number":1,'
        '"item_id":"message_1","output_index":0,"content_index":0,"delta":"Reply"}\n\n'
        'event: response.completed\n'
        'data: {"type":"response.completed","sequence_number":2,'
        '"response":{"id":"response_1","object":"response","status":"completed","output":[]}}\n\n',
        200,
        headers: {'content-type': 'text/event-stream'},
      );
    });
    try {
      final results = await http
          .runWithClient(
            () => Future.wait([
              commands.submit(target, input),
              commands.submit(target, input),
              commands.submit(target, input),
            ]),
            clientFactory,
          )
          .timeout(const Duration(seconds: 10));
      final receipt = results.first;
      expect(receipt, isA<SubmitStarted>());
      final queued = results[1] as SubmitQueued;
      expect(results.last, isA<SubmitQueueFull>());
      expect(
        await body.future.timeout(const Duration(seconds: 10)),
        contains('Continue'),
      );
      final runtime = container.read(
        aiChatRuntimeProvider(target.sessionId).notifier,
      );
      final complete = runtime.waitForActiveRequests();
      final queries = container.read(sessionQueriesProvider(target.work));
      expect(
        (await queries.watchRuntime(target).first).phase,
        SessionPhase.running,
      );
      await container.pump();
      expect(runtime.hasActiveRequest, isTrue);
      settings = settings.setDefaultOptionId(
        AiModelKind.chat,
        '${_materializationProvider.id}::different-model',
      );
      container.invalidate(aiSettingsProvider);
      expect(
        container
            .read(sessionModelsProvider(localSource))
            .defaultSelection
            ?.model,
        'different-model',
      );
      final snapshot = await queries.watchRuntime(target).first;
      expect(snapshot.queued?.inputId, queued.inputId);
      expect(snapshot.queued?.originId, 'client');
      expect(snapshot.queued?.model?.model, _materializationModel);
      expect(snapshot.queued?.model?.providerId, _materializationProvider.id);
      expect((await commands.clearQueue(target))?.inputId, queued.inputId);
      expect(await commands.clearQueue(target), isNull);
      reply.complete();
      await complete.timeout(const Duration(seconds: 10));
      final stored = await container
          .read(novelContentDatabaseProvider(databasePath))
          .aiChatMessageDao
          .getBySession(target.sessionId);
      expect(
        stored.where((m) => m.id == (receipt as SubmitStarted).turnId),
        hasLength(1),
      );
      expect(
        stored.any((message) => message.content.contains('Reply')),
        isTrue,
      );
      await container.pump();
      expect(
        container.read(aiChatRuntimeProvider(target.sessionId).exists),
        isFalse,
      );
    } finally {
      if (!reply.isCompleted) {
        reply.complete();
      }
    }
  });

  test(
    'panel subscriptions use the complete work identity and release the observer',
    () async {
      final remote = (
        work: (source: (sourceId: 'another'), workId: novelId),
        sessionId: target.sessionId,
      );
      final proxy = _SessionProjection();
      final scoped = ProviderContainer.test(
        overrides: [
          sessionQueriesProvider(remote.work).overrideWithValue(proxy),
        ],
      );
      final view = chatPanelRuntimeProvider(remote);
      final first = scoped.listen(view, (_, _) {});
      final other = scoped.listen(view, (_, _) {});
      expect(
        (await scoped.read(sessionRuntimeProvider(remote).future)).phase,
        SessionPhase.running,
      );
      expect(first.read().requireValue.phase, SessionPhase.running);
      expect(proxy.requests, [remote]);
      first.close();
      await scoped.pump();
      expect(proxy.closed, isFalse);
      other.close();
      await scoped.pump();
      await scoped.pump();
      expect(proxy.closed, isTrue);
    },
  );

  test(
    'questions and approvals are visible, scoped, and decided only once',
    () async {
      final commands = container.read(sessionCommandsProvider(target.work));
      final queries = container.read(sessionQueriesProvider(target.work));
      final wrong = (work: localWorkRef('wrong'), sessionId: target.sessionId);
      final input = await SessionInput.freeze(
        originId: 'client',
        draft: ChatDraft('Continue', {}),
      );
      expect(await commands.submit(wrong, input), isA<SubmitRejected>());
      await expectLater(queries.watchRuntime(wrong).first, throwsStateError);
      final session = container.listen(
        aiChatSessionProvider(target.sessionId),
        (_, _) {},
      );
      addTearDown(session.close);
      final runtime = container.read(
        aiChatRuntimeProvider(target.sessionId).notifier,
      );
      final run = runtime.startRequest();
      final pending = runtime.registerAskUser(
        const AskUserRequest(
          callId: 'ask',
          questions: [AskUserQuestion(id: 'q', question: 'Keep this?')],
        ),
      );
      final broker = container.read(aiToolApprovalControllerProvider);
      final decision = broker.request(
        AiToolApprovalRequest(
          ownerSessionId: target.sessionId,
          approvalId: 'approval',
          callId: 'tool',
          toolName: 'Read',
          action: 'files.read',
          permissionContext: const ToolPermissionContext(workId: novelId),
          targetPath: 'test',
          arguments: const {},
          saveRule: (_, _) async => fail('no permission rule'),
        ),
      );
      final snapshot = await queries.watchRuntime(target).first;
      final question = snapshot.questions.single.ref;
      final approval = snapshot.approvals.single.ref;
      expect(question.instanceId, pending.instanceId);
      expect(snapshot.questions.single.blockId, pending.blockId);
      final changes = queries
          .watchRuntime(target)
          .firstWhere((s) => s.questions.isEmpty && s.approvals.isEmpty);
      expect(
        await commands.approve((
          session: wrong,
          approvalId: 'approval',
        ), allow: true),
        DecisionOutcome.not_found,
      );
      expect(
        await commands.approve(approval, allow: false),
        DecisionOutcome.applied,
      );
      expect(
        await commands.approve(approval, allow: true),
        DecisionOutcome.already_resolved,
      );
      expect(await decision, ToolApprovalOutcome.denied);
      const answers = [AskUserAnswer(questionId: 'q', answer: 'Yes')];
      expect(
        await commands.answer((
          session: target,
          runId: run,
          instanceId: 'stale',
          callId: 'ask',
        ), answers),
        DecisionOutcome.not_found,
      );
      expect(pending.isCompleted, isFalse);
      await expectLater(
        commands.answer(question, const []),
        throwsArgumentError,
      );
      expect(pending.isCompleted, isFalse);
      expect(await commands.answer(question, answers), DecisionOutcome.applied);
      expect(
        await commands.answer(question, answers),
        DecisionOutcome.already_resolved,
      );
      expect((await pending.future).answers?.single.answer, 'Yes');
      await changes.timeout(const Duration(seconds: 5));
      final next = runtime.registerAskUser(pending.request);
      final nextQuestion =
          (await queries.watchRuntime(target).first).questions.single.ref;
      expect(
        await commands.cancelQuestion(question),
        DecisionOutcome.already_resolved,
      );
      expect(next.isCompleted, isFalse);
      expect(
        await commands.cancelQuestion(nextQuestion),
        DecisionOutcome.applied,
      );
      expect((await next.future).cancelled, isTrue);
      expect((await next.future).resolution, isNull);
      expect(await commands.stop(target), isNull);
      expect(
        (await queries.watchRuntime(target).first).phase,
        SessionPhase.cancelling,
      );
      runtime.markRequestIdle(run, notifyOnComplete: false);
      expect(
        (await queries.watchRuntime(target).first).phase,
        SessionPhase.idle,
      );
    },
  );

  test(
    'draft is read only; source-only first send creates an independent top-level chat',
    () async {
      expect(
        (await appDb.aiChatSessionDao.listForTools(
          workId: novelId,
        )).map((s) => s.id),
        ['source'],
      );
      final sourceBefore = await container
          .read(novelContentDatabaseProvider(databasePath))
          .aiChatMessageDao
          .getBySession('source');
      composer = '';
      await controller().send(composer);
      expect(adopted, hasLength(1));
      final target = await appDb.aiChatSessionDao.getById(activeId);
      expect(target!.parentId, isNull);
      expect(target.mode, 'chat');
      expect(target.reasoningEffort, 'none');
      expect(store.pendingHandoff, isNull);
      final inputs = client.capturedStreamRequests
          .expand((r) => r.messages)
          .map((m) => m.content)
          .join('\n');
      expect(inputs, contains(sessionContinuationInstruction));
      expect(inputs, contains('session_id="source"'));
      expect(inputs, isNot(contains('SECRET OLD HISTORY')));
      expect(inputs, isNot(contains('## Summary')));
      final sourceAfter = await container
          .read(novelContentDatabaseProvider(databasePath))
          .aiChatMessageDao
          .getBySession('source');
      expect(sourceAfter, sourceBefore);
      final saved = await container
          .read(novelContentDatabaseProvider(databasePath))
          .aiChatMessageDao
          .getBySession(activeId);
      expect(saved.any((m) => m.content.contains('ai-session:source')), true);
    },
  );
  test(
    'slash selection injects the current local skill root and instructions',
    () async {
      final notifier = container.read(installedAgentSkillsProvider.notifier);
      final entry = await notifier.install(
        const InstallSkillInput(
          sourceKind: AgentSkillSourceKind.novelLocal,
          name: 'chapter-notes',
          description: 'Notes',
          prompt: 'old instructions',
        ),
      );
      store.attachedReferences = [
        AiContextReference(
          kind: AiContextReferenceKind.skill,
          section: NovelWorkspaceSection.overview,
          itemId: entry.id,
          label: entry.name,
        ),
      ];
      await File('${entry.skillRoot}/SKILL.md').writeAsString(
        '---\nname: chapter-notes\ndescription: Notes\n---\nUse current disk instructions',
      );
      skillStore.fullReads = 0;
      await controller().send(composer);
      final input = client.capturedStreamRequests
          .expand((r) => r.messages)
          .map((m) => m.content)
          .join('\n');
      expect(input, contains('<skill_root>${entry.skillRoot}</skill_root>'));
      expect(input, contains('Use current disk instructions'));
      expect(
        skillStore.fullReads,
        0,
        reason: 'slash loads only its selected package',
      );
      expect(skillStore.packagesRead, [entry.id]);
    },
  );

  test('a selected skill loads the package from an overwrite import', () async {
    final notifier = container.read(installedAgentSkillsProvider.notifier);
    final original = await notifier.install(
      const InstallSkillInput(
        sourceKind: AgentSkillSourceKind.novelLocal,
        name: 'chapter-notes',
        description: 'Notes',
        prompt: 'Old package instructions',
      ),
    );
    store.attachedReferences = [
      AiContextReference(
        kind: AiContextReferenceKind.skill,
        section: NovelWorkspaceSection.overview,
        itemId: original.id,
        label: original.name,
      ),
    ];
    const transfer = AgentSkillTransferService();
    final candidate = transfer.parseSelectedMarkdown(
      content:
          '---\nname: chapter-notes\ndescription: Notes\n---\nImported replacement instructions',
      fileName: 'SKILL.md',
      existing: [original],
    );
    final result = await transfer.importCandidates(
      candidates: [candidate],
      notifier: notifier,
      existing: [original],
    );
    expect(result.imported, 1);
    final current = (await notifier.readCurrent()).single;

    await controller().send(composer);
    final input = client.capturedStreamRequests
        .expand((r) => r.messages)
        .map((m) => m.content)
        .join('\n');
    expect(input, contains('Imported replacement instructions'));
    expect(input, contains('<skill_root>${current.skillRoot}</skill_root>'));
    expect(current.id, original.id);
  });

  test(
    'failed adoption retains draft and retry adopts the already materialized B',
    () async {
      rejectAdoption = true;
      final rejected = await controller().send(composer);
      expect((rejected as SubmitRejected).code, 'session_open_failed');
      expect(warnings, [LocaleKeys.aiChatSessionOpenFailed]);
      expect(composer, 'Work on the next scene');
      expect(store.pendingHandoff!.sourceSessionId, 'source');
      expect(
        await appDb.aiChatSessionDao.listForTools(workId: novelId),
        hasLength(2),
      );
      rejectAdoption = false;
      await controller().send(composer);
      expect(adopted, hasLength(1));
      expect(
        await appDb.aiChatSessionDao.listForTools(workId: novelId),
        hasLength(2),
      );
      expect(store.pendingHandoff, isNull);
    },
  );
  test(
    'failed chat creation reports the failed operation and keeps the draft',
    () async {
      await appDb.customStatement("""
      CREATE TRIGGER reject_chat_create BEFORE INSERT ON ai_chat_sessions
      BEGIN SELECT RAISE(ABORT, 'test chat create failure'); END
      """);

      await controller().send(composer);

      expect(warnings, [LocaleKeys.aiChatSessionCreateFailed]);
      expect(composer, 'Work on the next scene');
      expect(adopted, isEmpty);
    },
  );

  test(
    'failed model change reports the save error and keeps the old model and draft',
    () async {
      await controller().send(composer);
      expect(
        (await appDb.aiChatSessionDao.getById(activeId))?.model,
        _materializationModel,
      );
      warnings.clear();
      composer = 'Try a different model';
      await appDb.customStatement("""
      CREATE TRIGGER reject_model_change BEFORE UPDATE OF model ON ai_chat_sessions
      BEGIN SELECT RAISE(ABORT, 'test model update failure'); END
      """);

      await controller().send(
        composer,
        pendingModelSelection: PendingChatModelSelection(
          providerId: _materializationProvider.id,
          model: 'different-model',
          reasoningEffort: null,
        ),
      );

      expect(warnings, [LocaleKeys.aiChatModelSwitchSaveFailed]);
      expect(composer, 'Try a different model');
      expect(
        (await appDb.aiChatSessionDao.getById(activeId))?.model,
        _materializationModel,
      );
    },
  );
  test(
    'failed model turn restores input and source; retry stays in B',
    () async {
      client = FakeProviderClient(
        responder: (_) => throw StateError('fake request failure'),
      );
      agent = FakeAgent.create(
        client: client,
        toolManager: FakeAgentToolDispatcher(),
      );
      final accepted = await controller().send(composer);
      expect(accepted, isA<SubmitStarted>());
      final targetId = activeId;
      expect(composer, 'Work on the next scene');
      expect(store.pendingHandoff!.sourceSessionId, 'source');
      expect(adopted, hasLength(1));
      store.sendGuardUntil = null;
      agent = FakeAgent.create(
        client: FakeProviderClient(),
        toolManager: FakeAgentToolDispatcher(),
      );
      container.read(aiChatRuntimeProvider(activeId).notifier).agent = agent;
      await controller().send(composer);
      expect(activeId, targetId);
      expect(adopted, hasLength(1));
      expect(
        await appDb.aiChatSessionDao.listForTools(workId: novelId),
        hasLength(2),
      );
      expect(store.pendingHandoff, isNull);
    },
  );

  for (final detached in [false, true]) {
    test(
      'disposing the ${detached ? 'detached scope' : 'root container'} during a send completes the request',
      () async {
        await controller().send(composer);
        store.sendGuardUntil = null;
        final requestStarted = Completer<void>();
        final response = Completer<FakeProviderClientResponse>();
        agent = FakeAgent.create(
          client: FakeProviderClient(
            responder: (_) {
              requestStarted.complete();
              return response.future;
            },
          ),
          toolManager: FakeAgentToolDispatcher(),
        );
        final runtime = container.read(
          aiChatRuntimeProvider(activeId).notifier,
        );
        runtime.agent = agent;
        final sendScope = detached
            ? ProviderContainer(parent: container)
            : container;
        addTearDown(sendScope.dispose);
        final sending = controller(scope: sendScope).send('Continue');
        await requestStarted.future.timeout(const Duration(seconds: 5));
        final completed = runtime.waitForActiveRequests();
        expect(runtime.hasActiveRequest, isTrue);

        sendScope.dispose();
        response.complete(
          const FakeProviderClientResponse.text('late response'),
        );

        await sending;
        await completed.timeout(const Duration(seconds: 5));
        expect(runtime.hasActiveRequest, isFalse);
      },
    );
  }
}

class _RecordingSessionCommands implements SessionCommands {
  late SessionRef target;
  late SessionInput input;
  SubmitOutcome receipt = const SubmitQueued('queued');

  @override
  Future<SessionQueuedInput?> clearQueue(SessionRef target) async =>
      SessionQueuedInput.fromMessage(
        QueuedChatMessage(
          text: input.draft.text,
          agentText: input.draft.text,
          inputId: 'queued',
          originId: input.originId,
          references: input.references,
        ),
      );

  @override
  Future<SubmitOutcome> submit(SessionRef target, SessionInput input) async {
    this.target = target;
    this.input = input;
    return receipt;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SessionProjection implements SessionQueries {
  final requests = <SessionRef>[];
  bool closed = false;

  @override
  Stream<SessionRuntimeSnapshot> watchRuntime(SessionRef target) {
    requests.add(target);
    final stream = StreamController<SessionRuntimeSnapshot>(
      onCancel: () => closed = true,
    );
    stream.add(const SessionRuntimeSnapshot(phase: SessionPhase.running));
    return stream.stream;
  }
}

class _ObservedSkillStore extends AgentSkillFileStore {
  _ObservedSkillStore(super.supportDirectory);

  int fullReads = 0;
  final packagesRead = <String>[];

  @override
  Future<List<NovelAgentSkillModel>> readCurrent() {
    fullReads++;
    return super.readCurrent();
  }

  @override
  Future<NovelAgentSkillModel> readPackage(NovelAgentSkillModel installed) {
    packagesRead.add(installed.id);
    return super.readPackage(installed);
  }
}

const _materializationModel = 'fake-chat';

final _materializationProvider = AiProvider(
  musicModels: const [],
  asrModels: const [],
  audioModels: const [],
  videoModels: const [],
  id: 'fake_provider_materialization',
  name: 'Fake Provider',
  builtin: false,
  type: 'openai',
  enabled: true,
  apiKey: 'test-api-key',
  baseUrl: 'https://example.invalid/v1',
  models: const [_materializationModel, 'different-model'],
  imageModels: const [],
  embeddingModels: const [],
  temperature: 0.7,
  maxTurns: 8,
  proxyUrl: '',
  proxyUsername: '',
  proxyPassword: '',
  updatedAt: DateTime(2026, 1, 1),
  deletedAt: notDeletedSentinel,
);

class _MaterializationDeviceIdService extends DeviceIdService {
  @override
  Future<String> getOrCreate() async => 'materialization-device';
}

class _DelayedChatFile extends NamedChatFile {
  _DelayedChatFile(
    super.bytes, {
    required super.name,
    required this.onReadStart,
    required this.releaseRead,
  }) : super.data();

  final Completer<void> onReadStart;
  final Completer<void> releaseRead;

  @override
  Future<Uint8List> readAsBytes() async {
    if (!onReadStart.isCompleted) {
      onReadStart.complete();
    }
    await releaseRead.future;
    return super.readAsBytes();
  }
}
