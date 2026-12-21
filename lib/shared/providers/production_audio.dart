// 职责: 装配第三方音频提交、预测查询和应用启动恢复入口。
// 关联文件:
//   lib/shared/services/production/audio_service.dart
//   lib/shared/services/ai/audio/client.dart
//   lib/shared/providers/production_media.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../models/ai_provider.dart';
import '../models/audio/channels.dart';
import '../models/audio/speech.dart';
import '../services/ai/audio/client.dart';
import '../services/ai/audio/doubao_tts.dart';
import '../services/ai/audio/seed.dart';
import '../services/ai/audio/moss.dart';
import '../services/ai/audio/mimo.dart';
import '../services/ai/audio/compshare.dart';
import '../services/ai/audio/minimax.dart';
import '../services/ai/audio/new_api.dart';
import '../services/ai/audio/openrouter.dart';
import '../services/ai/new_api.dart';
import '../services/ai/audio/qwen.dart';
import '../services/ai/audio/atlascloud.dart';
import '../models/audio/exception.dart';
import '../services/production/audio_service.dart';
import '../services/production/audio_generate_orchestrator.dart';
import 'novel_providers.dart';
import 'production_media.dart';
import 'video_tasks.dart';

final productionAudioInvokeProvider = Provider<ProductionAudioInvoke>(
  (ref) => (provider, request, references, abortTrigger) async {
    final httpClient = provider.createProxyClient() ?? http.Client();
    try {
      final type = provider.type;
      final apiKey = provider.effectiveApiKey;
      final AudioClient client = switch (aiProviderTypeConfigFor(
        type,
      )?.audioProtocol) {
        AudioProtocol.moss_audio => MossAudioClient(httpClient, apiKey),
        AudioProtocol.mimo_tts => MimoAudioClient(
          httpClient,
          apiKey,
          baseUrl: provider.effectiveBaseUrl,
        ),
        AudioProtocol.compshare_tts => CompShareAudioClient(
          httpClient,
          apiKey,
          endpoint: Uri.parse(provider.effectiveBaseUrl),
        ),
        AudioProtocol.openai_speech => NewApiAudioClient(
          httpClient,
          apiKey,
          providerType: type,
          endpoint: Uri.parse(provider.effectiveBaseUrl),
        ),
        AudioProtocol.new_api_speech => NewApiClient(
          provider,
        ).audio(httpClient, request.modelId),
        AudioProtocol.openrouter_speech => OpenRouterAudioClient(
          httpClient,
          apiKey,
          providerType: type,
        ),
        AudioProtocol.seed_audio
            when doubaoTtsVoices.containsKey(request.modelId) =>
          DoubaoTtsClient(
            httpClient,
            apiKey,
            providerType: type,
            resourceId: request.modelId,
          ),
        AudioProtocol.seed_audio => SeedAudioClient(
          httpClient,
          apiKey,
          providerType: type,
        ),
        AudioProtocol.minimax_music => MinimaxAudioClient(
          httpClient,
          apiKey,
          providerType: type,
          endpoint: Uri.parse(provider.effectiveBaseUrl),
        ),
        AudioProtocol.qwen_tts => QwenAudioClient(
          httpClient,
          apiKey,
          providerType: type,
          endpoint: qwenAudioEndpoint(
            provider.effectiveBaseUrl,
            modelId: request.modelId,
          ),
        ),
        AudioProtocol.atlascloud_audio => AtlasCloudAudioClient(
          httpClient,
          apiKey,
        ),
        null => throw const AudioException('invalid_config'),
      };
      return await client.generate(
        request,
        references: references,
        abortTrigger: abortTrigger,
      );
    } finally {
      httpClient.close();
    }
  },
);

final productionAudioQueryProvider = Provider<ProductionAudioQuery>(
  (ref) => (provider, predictionId, abortTrigger) async {
    final transport = provider.createProxyClient() ?? http.Client();
    try {
      final apiKey = provider.effectiveApiKey;
      return await switch (provider.type) {
        'atlascloud' => AtlasCloudAudioClient(
          transport,
          apiKey,
        ).query(predictionId, abortTrigger: abortTrigger),
        'compshare' => CompShareAudioClient(
          transport,
          apiKey,
          endpoint: Uri.parse(provider.effectiveBaseUrl),
        ).query(predictionId, abortTrigger: abortTrigger),
        _ => throw const AudioException('invalid_config'),
      };
    } finally {
      transport.close();
    }
  },
);

final audioTaskServiceProvider = Provider<AudioTaskService>((ref) {
  final results = ref.watch(productionResultServiceProvider);
  final service = AudioTaskService(
    database: ref.watch(appDatabaseProvider),
    library: ref.watch(mediaLibraryServiceProvider),
    invoke: ref.watch(productionAudioInvokeProvider),
    query: ref.watch(productionAudioQueryProvider),
    download: (provider, url) => downloadAudioOutput(url, provider: provider),
    beforeCreate: results.beforeCreate,
    beforeSubmit: results.beforeSubmit,
    recoverSources: results.recover,
  );
  ref.onDispose(service.dispose);
  return service;
});
final audioTaskRecoveryProvider = FutureProvider<void>(
  (ref) => ref.watch(audioTaskServiceProvider).recover(),
);
