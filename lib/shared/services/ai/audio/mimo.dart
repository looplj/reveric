// 职责: 编解码小米 MiMo 语音合成请求、参考音频与生成结果。
// 关联文件:
//   lib/shared/models/audio/speech.dart
//   lib/shared/providers/production_audio.dart
//   lib/shared/services/ai/audio/client.dart
import 'dart:convert';
import 'dart:typed_data';

import '../../../models/audio/exception.dart';
import '../../../models/audio/request.dart';
import '../../../models/audio/speech.dart';
import 'client.dart';

class MimoAudioClient extends AudioClient {
  MimoAudioClient(super.client, super.apiKey, {required String baseUrl})
    : requestUrl = Uri.parse('$baseUrl/chat/completions'),
      super(providerType: 'mimo');

  @override
  final Uri requestUrl;

  @override
  AudioRequestDefaults get unlistedModelDefaults =>
      const AudioRequestDefaults(responseFormat: ConfigValue('wav'));

  @override
  Map<String, String> get headers => {'Authorization': 'Bearer $apiKey'};

  @override
  Map<String, dynamic> encode(
    AudioRequest request, {
    List<Uint8List> references = const [],
  }) {
    final parameters = request.parameters;
    final format = parameters.responseFormat;
    final instructions = parameters.instructions?.trim();
    final modelId = request.modelId;
    if (!mimoSpeechModels.containsKey(modelId) ||
        !{'wav', 'mp3'}.contains(format) ||
        parameters.sampleRate != null ||
        parameters.bitrate != null) {
      throw const AudioException('invalid_config');
    }

    String? voice;
    if (modelId == mimoVoiceCloneModel) {
      if (references.length != 1 ||
          request.references.length != 1 ||
          references.single.isEmpty) {
        throw const AudioException('invalid_reference');
      }
      final bytes = references.single;
      if (bytes.length > mimoVoiceSampleMaxBytes) {
        throw const AudioException('audio_reference_size');
      }
      final mimeType = switch (request.references.single.mimeType) {
        'audio/wav' || 'audio/x-wav' => 'audio/wav',
        'audio/mpeg' || 'audio/mp3' => 'audio/mpeg',
        _ => throw const AudioException('audio_reference_format'),
      };
      voice = 'data:$mimeType;base64,${base64Encode(bytes)}';
    } else {
      if (references.isNotEmpty) {
        throw const AudioException('invalid_reference');
      }
      if (modelId == mimoSpeechModel) {
        voice = parameters.voice?.trim();
      }
    }
    return {
      'model': modelId,
      'messages': [
        if (instructions != null && instructions.isNotEmpty)
          {'role': 'user', 'content': instructions},
        {'role': 'assistant', 'content': request.prompt},
      ],
      'audio': {'format': format, 'voice': ?voice},
      'stream': false,
    };
  }

  @override
  AudioGenerationResult decodeResult(Map<String, dynamic> json) {
    if (json case {
      'choices': [
        {
          'finish_reason': 'stop',
          'message': {'audio': {'data': final String data}},
        },
        ...,
      ],
    } when data.isNotEmpty) {
      try {
        return AudioGenerationResult(base64Decode(data));
      } on FormatException {
        throw const AudioException('invalid_result');
      }
    }
    throw const AudioException('invalid_result');
  }
}
