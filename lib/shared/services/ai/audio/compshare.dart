// 职责: 将优云智算 IndexTTS 请求、参考音频和异步任务回执接入制片音频流程。
// 关联文件:
//   lib/shared/services/ai/audio/client.dart
//   lib/shared/services/ai/compshare_http.dart
//   lib/shared/services/ai/uploads/compshare.dart
//   lib/shared/models/audio/catalog.dart
import 'dart:convert';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../../../models/audio/exception.dart';
import '../../../models/audio/request.dart';
import '../../../models/video/task_result.dart';
import '../../../utils/ai_error.dart';
import '../compshare_http.dart';
import '../media_diagnostics.dart';
import '../uploads/compshare.dart';
import 'client.dart';

class CompShareAudioClient extends AudioClient {
  CompShareAudioClient(super.client, super.apiKey, {required this.endpoint})
    : super(providerType: 'compshare');

  final Uri endpoint;

  @override
  Uri get requestUrl => endpoint.resolve('/audio/v1/speech/jobs');

  @override
  Map<String, String> get headers => {'Authorization': 'Bearer $apiKey'};

  @override
  bool isSuccessfulStatus(int status) => status >= 200 && status < 300;

  @override
  AudioRequestDefaults get unlistedModelDefaults =>
      const AudioRequestDefaults(responseFormat: ConfigValue('wav'));

  @override
  Map<String, dynamic> encode(
    AudioRequest request, {
    List<Uint8List> references = const [],
  }) {
    if (!{'indextts2', 'indextts2.5'}.contains(request.modelId) ||
        request.parameters.responseFormat != 'wav' ||
        request.parameters.sampleRate != null ||
        request.parameters.bitrate != null) {
      throw const AudioException('invalid_config');
    }
    if (!RegExp(r'[\p{L}\p{Nd}]', unicode: true).hasMatch(request.prompt)) {
      throw const AudioException('audio_prompt_length');
    }
    if (references.length != request.references.length) {
      throw const AudioException('invalid_reference');
    }
    return {
      // 省略 model 时优云智算使用 IndexTTS 2.5。
      if (request.modelId == 'indextts2') 'model': 'indextts2',
      'text': request.prompt,
      'language':
          RegExp(r'\p{Script=Han}', unicode: true).hasMatch(request.prompt)
          ? 'ZH'
          : 'EN',
    };
  }

  @override
  Future<AudioGenerationResult> generate(
    AudioRequest request, {
    List<Uint8List> references = const [],
    Future<void>? abortTrigger,
  }) async {
    if (apiKey.trim().isEmpty) {
      throw const AudioException('invalid_config');
    }
    final resolved = resolveAudioRequest(providerType, request);
    final body = encode(resolved, references: references);
    final voice = references.isEmpty
        ? await _voice(resolved.parameters.voice!, abortTrigger)
        : await _uploadReference(
            resolved.references.single,
            references.single,
            abortTrigger,
          );
    return executeRequest(
      'POST',
      requestUrl,
      body: {...body, 'voice': voice},
      audioRequest: resolved,
      abortTrigger: abortTrigger,
      extraHeaders: {'Idempotency-Key': const Uuid().v4()},
    );
  }

  Future<Map<String, String>> _voice(
    String selection,
    Future<void>? abortTrigger,
  ) async {
    final response = await sendCompShareMedia(
      client,
      compShareJsonRequest(
        'GET',
        endpoint.resolve('/audio/v1/voices?kind=preset'),
        apiKey,
        abortTrigger: abortTrigger,
      ),
    );
    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (!isSuccessfulStatus(response.statusCode) ||
        data is! Map ||
        data['error'] != null ||
        data['items'] is! List) {
      throw AudioException(
        response.statusCode == 401 || response.statusCode == 403
            ? 'authentication'
            : 'unavailable',
        statusCode: response.statusCode,
        providerMessage: data is Map ? tryReadProviderMessage(data) : null,
      );
    }
    final presets = [
      for (final item in data['items'] as List)
        if (item is Map)
          if (item['voice_id'] case final String id when id.trim().isNotEmpty)
            id,
    ];
    if (selection == 'auto') {
      if (presets.isEmpty) {
        throw const AudioException('audio_voice_required');
      }
      return {'source': 'preset', 'voice_id': presets.first};
    }
    return {
      'source': presets.contains(selection) ? 'preset' : 'custom',
      'voice_id': selection,
    };
  }

  Future<Map<String, String>> _uploadReference(
    AudioReference reference,
    Uint8List bytes,
    Future<void>? abortTrigger,
  ) async {
    final duration = reference.durationMs;
    if (duration == null || duration < 500 || duration > 30000) {
      throw const AudioException('audio_reference_duration');
    }
    if (bytes.length != reference.bytes) {
      throw const AudioException('audio_reference_size');
    }
    try {
      final id = await CompShareReferenceUploadOrchestrator().audio(
        client: client,
        baseUrl: endpoint,
        apiKey: apiKey,
        mimeType: reference.mimeType,
        durationMs: duration,
        bytes: bytes,
        abortTrigger: abortTrigger,
      );
      return {'source': 'asset', 'asset_id': id};
    } on VideoException catch (error) {
      throw AudioException(
        error.code == VideoErrorCode.authentication
            ? 'authentication'
            : 'invalid_reference',
        statusCode: error.statusCode,
        detail: error.detail,
      );
    }
  }

  Future<AudioGenerationResult> query(
    String id, {
    Future<void>? abortTrigger,
  }) async {
    final result = await executeRequest(
      'GET',
      requestUrl.replace(pathSegments: [...requestUrl.pathSegments, id]),
      abortTrigger: abortTrigger,
    );
    if (result.providerTaskId != id) {
      throw const AudioException('unavailable');
    }
    return result;
  }

  @override
  AudioGenerationResult decodeResult(Map<String, dynamic> json) {
    if ((json['RetCode'] is int && json['RetCode'] != 0) ||
        json['error'] != null) {
      final message = providerMessage(json);
      throw AudioException(
        'rejected',
        providerMessage: message,
        detail: providerErrorDetail(
          json['RetCode']?.toString(),
          message,
          apiKey,
        ),
      );
    }
    final task = json['task'];
    final data = task is Map ? task : json;
    final id = data['task_id'];
    if (id is! String || id.trim().isEmpty) {
      throw const FormatException('Missing CompShare audio task ID');
    }
    // 创建响应只有任务 ID 和计费字段，状态以查询为准。
    if (task == null) {
      return AudioGenerationResult.pending(id);
    }
    switch (data['status']) {
      case 'queued' || 'running' || 'generating':
        return AudioGenerationResult.pending(id);
      case 'succeeded':
        final output = data['output_url'];
        final url = output is String ? Uri.tryParse(output) : null;
        if (url == null ||
            url.scheme != 'https' ||
            url.host.isEmpty ||
            url.userInfo.isNotEmpty ||
            url.hasFragment) {
          throw const FormatException('Invalid CompShare audio output URL');
        }
        return AudioGenerationResult(
          Uint8List(0),
          url: url,
          providerTaskId: id,
          mimeType: 'audio/wav',
        );
      case 'failed' || 'blocked' || 'cancelled':
        final message = tryReadProviderMessage(data);
        throw AudioException(
          'rejected',
          providerMessage: message,
          detail: providerErrorDetail(
            data['error_code']?.toString(),
            message,
            apiKey,
          ),
        );
      default:
        throw const FormatException('Unknown CompShare audio task status');
    }
  }
}
