// 职责: 在百炼北京业务空间提交 HappyShrimp 音乐任务并查询同一首曲目的 MP3。
// 关联文件:
//   lib/shared/services/ai/audio/client.dart
//   lib/shared/providers/production_audio.dart
//   lib/shared/models/audio/music.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
import 'dart:typed_data';

import '../../../localization/locale_keys.dart';
import '../../../models/audio/exception.dart';
import '../../../models/audio/music.dart';
import '../../../models/audio/request.dart';
import '../media_diagnostics.dart';
import 'client.dart';

// https://help.aliyun.com/zh/model-studio/happyshrimp-music-generation-api-reference
class HappyShrimpClient extends AudioClient {
  HappyShrimpClient(super.client, super.apiKey, {required String baseUrl})
    : workspace = Uri.parse(baseUrl.trim()),
      super(providerType: 'qwen') {
    if (!isHappyShrimpWorkspace(workspace)) {
      throw const AudioException(
        'invalid_config',
        messageKey: LocaleKeys.providerMusicWorkspace,
      );
    }
  }

  final Uri workspace;
  @override
  Uri get requestUrl => workspace.resolve(
    '/api/v1/services/aigc/music-generation/music-synthesis',
  );
  @override
  Map<String, String> get headers => {'Authorization': 'Bearer $apiKey'};
  @override
  Map<String, String> get submitHeaders => const {
    'X-DashScope-Async': 'enable',
  };
  @override
  bool isSuccessfulStatus(int status) => status == 200 || status == 202;

  @override
  Map<String, dynamic> encode(
    AudioRequest request, {
    List<Uint8List> references = const [],
  }) {
    final lyrics = request.parameters.lyrics;
    return {
      'model': request.modelId,
      'input': {
        'prompt': MusicModel.happyshrimp.prompt(request.prompt, lyrics),
        'lyrics': ?lyrics,
      },
    };
  }

  Future<AudioGenerationResult> query(String id, {Future<void>? abortTrigger}) {
    if (id.trim().isEmpty) {
      throw const AudioException('invalid_config');
    }
    return executeRequest(
      'GET',
      workspace.resolve('/api/v1/tasks/${Uri.encodeComponent(id)}'),
      abortTrigger: abortTrigger,
    );
  }

  @override
  AudioGenerationResult decodeResult(Map<String, dynamic> json) {
    final output = json['output'] as Map?;
    final id = output?['task_id'];
    if (json['code'] != null ||
        const {
          'FAILED',
          'CANCELED',
          'UNKNOWN',
        }.contains(output?['task_status'])) {
      final message = (output?['message'] ?? json['message']) as String?;
      throw AudioException(
        'rejected',
        providerMessage: message,
        detail: providerErrorDetail(
          (output?['code'] ?? json['code'] ?? output?['task_status'])
              ?.toString(),
          message,
          apiKey,
        ),
      );
    }
    if (id is! String || id.trim().isEmpty) {
      throw const FormatException('Missing HappyShrimp task ID');
    }
    switch (output?['task_status']) {
      case 'PENDING':
      case 'RUNNING':
        return AudioGenerationResult.pending(id);
      case 'SUCCEEDED':
        final url = Uri.tryParse(output!['audio_url'] as String? ?? '');
        if (url == null ||
            url.scheme != 'https' ||
            url.host.isEmpty ||
            url.userInfo.isNotEmpty ||
            url.hasFragment) {
          throw const FormatException('Invalid HappyShrimp audio URL');
        }
        return AudioGenerationResult(
          Uint8List(0),
          url: url,
          providerTaskId: id,
          mimeType: 'audio/mpeg',
        );
      default:
        throw const FormatException('Unknown HappyShrimp task status');
    }
  }
}
