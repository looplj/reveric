// 职责: 通过本地 MCP 客户端验证制片音视频任务的提交、等待、素材登记和结果采用。
// 关联文件:
//   lib/shared/providers/mcp_server_providers.dart
//   lib/shared/services/mcp_server/run_bindings.dart
//   lib/shared/services/ai/media/production.dart
//   lib/shared/services/ai/video/task_service.dart
//   lib/shared/services/production/audio_service.dart
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mcp_dart/mcp_dart.dart' as sdk;
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/audio/result.dart';
import 'package:reveric/shared/models/mcp_server/runtime_state.dart';
import 'package:reveric/shared/models/production/media.dart';
import 'package:reveric/shared/providers/mcp_server_providers.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/production_audio.dart';
import 'package:reveric/shared/providers/production_images.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/video_tasks.dart';
import 'package:reveric/shared/services/agent_skill_file_store.dart';
import 'package:reveric/shared/services/ai/assets/certification.dart';
import 'package:reveric/shared/services/ai/video/task_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/image_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

// 音视频用例无需初始化生图依赖和匿名上报。
class _UnusedImages implements ImageTaskService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Media extends MediaService {
  _Media() : super(FfmpegRunner());

  @override
  Future<MediaInfo> probe(
    String path, {
    MediaCancellation? cancellation,
  }) async {
    final video = path.endsWith('.mp4');
    return MediaInfo(
      duration: const Duration(seconds: 5),
      hasAudio: true,
      hasVideo: video,
      width: video ? 1280 : null,
      height: video ? 720 : null,
      frameRate: video ? 24 : null,
      audioCodec: video ? 'aac' : 'mp3',
      formatName: video ? 'mp4' : 'mp3',
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('MCP generates and applies audio and video to saved clips', () async {
    final previousHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousHttp);
    final root = await Directory.systemTemp.createTemp('reveric_mcp_av_');
    addTearDown(() => root.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await RevericPaths.initialize();
    final database = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(database.close);
    await AgentSkillFileStore(() async => root).migrateLegacy(database);
    const videoModel = 'bytedance/seedance-2.5';
    const audioModel = 'seed-audio-1.0';
    final prompts = <String>[];
    final media = _Media();
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        appSettingsDatabaseProvider.overrideWithValue(database),
        mediaServiceProvider.overrideWithValue(media),
        imageTaskServiceProvider.overrideWithValue(_UnusedImages()),
        providerAssetServiceProvider.overrideWith((ref) {
          final assets = ProviderAssetService(
            database: database,
            references: ref.watch(referenceStorageServiceProvider),
            probe: media.probe,
          );
          ref.onDispose(assets.dispose);
          return assets;
        }),
        productionAudioInvokeProvider.overrideWithValue((
          provider,
          request,
          references,
          abort,
        ) async {
          prompts.add(request.prompt);
          return AudioGenerationResult(
            Uint8List.fromList([1, 2, 3, 4]),
            mimeType: 'audio/mpeg',
          );
        }),
        videoTaskServiceProvider.overrideWith((ref) async {
          final results = ref.watch(productionResultServiceProvider);
          final service = VideoTaskService(
            database: database,
            rootDirectory: Directory(RevericPaths.fileWorkspaceParent),
            references: ref.watch(referenceStorageServiceProvider),
            beforeCreate: results.beforeCreate,
            beforeSubmit: results.beforeSubmit,
            recoverSources: results.recover,
            probeResult: media.probe,
            providerTransport: (_) => MockClient((request) async {
              final submitted = request.method == 'POST';
              if (submitted) {
                prompts.add(jsonDecode(request.body)['prompt'] as String);
              }
              return http.Response(
                jsonEncode({
                  'code': 200,
                  'data': submitted
                      ? {'id': 'remote-task'}
                      : {
                          'status': 'completed',
                          'outputs': ['https://result.test/clip.mp4'],
                        },
                }),
                200,
              );
            }),
            downloadTransport: (_) =>
                MockClient((_) async => http.Response.bytes([5, 6, 7, 8], 200)),
          );
          ref.onDispose(service.dispose);
          return service;
        }),
      ],
    );
    addTearDown(container.dispose);
    for (final video in [false, true]) {
      final id = video ? 'video' : 'audio';
      await database
          .into(database.aiProviders)
          .insert(
            AiProvidersCompanion.insert(
              id: id,
              name: id,
              type: video ? 'atlascloud' : 'doubao_audio',
              enabled: const Value(true),
              apiKey: const Value('test-key'),
              audioModels: Value(video ? [] : [audioModel]),
              videoModels: Value(video ? [videoModel] : []),
            ),
          );
    }

    final server = container.read(mcpServerServiceProvider)!;
    addTearDown(server.close);
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final running = server.states.firstWhere(
      (s) => s.status == McpServerStatus.running,
    );
    await container.read(mcpServerSettingsWriterProvider)(
      enabled: true,
      port: port,
    );
    final endpoint = (await running.timeout(
      const Duration(seconds: 5),
    )).endpointUrl!;
    final client = sdk.McpClient(
      const sdk.Implementation(name: 'media-test', version: '1.0.0'),
      options: const sdk.McpClientOptions(protocolVersion: '2025-11-25'),
    );
    addTearDown(client.close);
    await client.connect(
      sdk.StreamableHttpClientTransport(Uri.parse(endpoint)),
    );

    Future<Map<String, dynamic>> call(
      String name,
      Map<String, dynamic> args,
    ) async {
      final result = await client
          .callTool(sdk.CallToolRequest(name: name, arguments: args))
          .timeout(const Duration(seconds: 15));
      expect(
        result.isError,
        isFalse,
        reason: '$name: ${result.structuredContent}',
      );
      return result.structuredContent!;
    }

    final work = await call('Create', {
      'path': '/works',
      'fields': {'title': 'Production', 'content_kind': 'canvas'},
    });
    final path = '${work['path']}/production/clips';
    for (final kind in ['audio', 'video']) {
      final clip = await call('Create', {
        'path': path,
        'fields': {
          'kind': kind,
          'title': kind,
          'provider_id': kind,
          'model_id': kind == 'video' ? videoModel : audioModel,
          'prompt': 'Test $kind',
          if (kind == 'video') ...{
            'ratio': '16:9',
            'resolution': '720p',
            'duration_ms': 5000,
          },
        },
      });
      final receipt = await call('Run', {
        'command': 'production',
        'subcommand': 'generate-$kind',
        'work_id': work['id'],
        'options': {'clip_id': clip['id']},
      });
      expect(receipt['background'], isTrue);
      expect(receipt['run_id'], isNotEmpty);
      if (kind == 'video') {
        // 由测试触发第一次查询，避免等待真实上游轮询周期。
        final task = await database.generationTaskDao
            .watchSource(
              novelId: work['id'] as String,
              sourceType: 'production_clip',
              sourceId: clip['id'] as String,
            )
            .expand((rows) => rows)
            .firstWhere(
              (task) =>
                  task.status == GenerationTaskStatus.running ||
                  task.status.isTerminal,
            )
            .timeout(const Duration(seconds: 5));
        if (!task.status.isTerminal) {
          final video = await container.read(videoTaskServiceProvider.future);
          await video.submit(task.id);
          await video.refresh(task.id);
        }
      }
      final done = await call('Run', {
        'command': 'operations',
        'subcommand': 'wait',
        'work_id': work['id'],
        'options': {'run_id': receipt['run_id'], 'timeout_ms': 12000},
      });
      expect(done['status'], 'completed', reason: '$done');
      final result = done['result'] as Map;
      expect(result['kind'], kind);
      expect(result['result_applied'], isTrue);
      final asset = await database.assetDao.getAsset(
        result['result_asset_id'] as String,
      );
      expect(asset?.novelId, work['id']);
      expect(asset?.type, kind);
      final history = await call('Read', {
        'path': '$path/${clip['id']}/generations',
      });
      expect(
        history['entries'],
        contains(containsPair('result_asset_id', asset!.id)),
      );
    }
    expect(prompts, ['Test audio', 'Test video']);
  });
}
