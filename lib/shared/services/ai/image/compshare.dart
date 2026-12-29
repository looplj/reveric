// 职责: 将优云智算图片生成请求、素材 ID 和异步结果映射到共用任务协议。
// 关联文件:
//   lib/shared/services/ai/image/client.dart
//   lib/shared/services/ai/compshare_http.dart
//   lib/shared/models/image/channels.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';

import '../../../localization/locale_keys.dart';
import '../../../models/ai_provider.dart';
import '../../../utils/ai_error.dart';
import '../compshare_http.dart';
import '../image.dart';
import '../media_diagnostics.dart';
import 'client.dart';

class CompShareImageClient extends ImageClient {
  CompShareImageClient(super.config);

  @override
  Future<ProviderSubmitResult> submit(
    SubmitImageInput request,
    ImageOutputContext outputs,
  ) async {
    final caps = validatedChannel(request)?.capabilities;
    if (caps == null ||
        request.prompt.trim().isEmpty ||
        request.prompt.runes.length > 7000) {
      throw invalidImageParameter();
    }
    var ratio = request.aspectRatio;
    var resolution = request.resolution;
    final size = request.size ?? request.nativeDefaults.size;
    if (size != null && size != 'auto' && !caps.resolutions.contains(size)) {
      final matches = [
        for (final tier in caps.sizes.entries)
          for (final entry in tier.value.entries)
            if (entry.value == size) (entry.key, tier.key),
      ];
      if (matches.isEmpty) {
        throw invalidImageParameter();
      }
      final (dimensionRatio, dimensionTier) = matches.single;
      if ((ratio != null && ratio != 'auto' && ratio != dimensionRatio) ||
          (resolution != null &&
              resolution != 'auto' &&
              resolution != dimensionTier)) {
        throw invalidImageParameter();
      }
      ratio = dimensionRatio;
      resolution = dimensionTier;
    } else if (size != null && caps.resolutions.contains(size)) {
      if (resolution != null && resolution != 'auto' && resolution != size) {
        throw invalidImageParameter();
      }
      resolution = size;
    }
    ratio = ratio == null || ratio == 'auto' ? '1:1' : ratio;
    resolution = resolution == null || resolution == 'auto' ? '1K' : resolution;
    if (!caps.ratios.contains(ratio) ||
        !caps.resolutions.contains(resolution)) {
      throw invalidImageParameter();
    }
    final references = <Map<String, String>>[];
    for (final reference in request.references) {
      final source = reference.source;
      if (source is! ImageUploadedReference || source.ref.trim().isEmpty) {
        throw const ProviderFailure(
          code: 'invalid_request',
          message: 'CompShare requires a registered image reference',
        );
      }
      references.add({'asset_id': source.ref});
    }
    final result = await _request(
      '/image/v1/tasks',
      idempotencyKey: outputs.inputScope.taskId,
      body: {
        'model': request.model,
        'prompt': request.prompt,
        'aspect_ratio': ratio,
        'resolution': resolution,
        if (references.isNotEmpty) 'reference_images': references,
      },
    );
    final id = result['task_id'];
    if (id is! String || id.trim().isEmpty) {
      throw const ProviderFailure(
        code: 'submission_unknown',
        message: 'CompShare returned no image task ID',
      );
    }
    return ProviderSubmitted(id);
  }

  @override
  Future<ProviderQueryResult> query(
    ProviderQueryInput input,
    ImageOutputContext outputs,
  ) async {
    final data = await _request(
      '/image/v1/tasks/${Uri.encodeComponent(input.remoteTaskId)}',
    );
    final task = data['task'];
    if (task is! Map || task['task_id'] != input.remoteTaskId) {
      return const ProviderUnknown(
        'CompShare returned a mismatched image task',
      );
    }
    switch (task['status']) {
      case 'moderating' || 'prompt_queued' || 'queued':
        return ProviderPending(queued: true);
      case 'prompt_optimizing' || 'generating' || 'running':
        return ProviderPending();
      case 'succeeded':
        final value = task['output_url'];
        final url = value is String ? Uri.tryParse(value) : null;
        if (url == null ||
            url.scheme != 'https' ||
            url.host.isEmpty ||
            url.userInfo.isNotEmpty ||
            url.hasFragment) {
          return const ProviderUnknown('CompShare returned no valid image URL');
        }
        return ProviderSucceeded([ProviderUrlOutput(value as String)]);
      case 'failed' || 'blocked':
        final message = tryReadProviderMessage(task);
        final code = task['status'] == 'blocked'
            ? 'moderation'
            : 'upstream_failed';
        return ProviderFailed(
          ProviderFailure(
            code: code,
            message:
                message ??
                (task['status'] == 'blocked'
                    ? imageErrorMessage(AiImageErrorCode.moderation)
                    : tr(LocaleKeys.aiImageGenerationFailed)),
            detail: providerErrorDetail(
              task['error_code']?.toString(),
              message,
              config.effectiveApiKey,
            ),
          ),
        );
      case 'cancelled':
        return const ProviderStopped(cancelled: true);
      default:
        return const ProviderUnknown('Unknown CompShare image task status');
    }
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    Map<String, Object?>? body,
    String? idempotencyKey,
  }) async {
    final apiKey = requireApiKey();
    final uri = Uri.parse(config.effectiveBaseUrl).resolve(path);
    final client = newImageHttpClient();
    try {
      final response = await sendCompShareMedia(
        client,
        compShareJsonRequest(
          body == null ? 'GET' : 'POST',
          uri,
          apiKey,
          data: body,
          idempotencyKey: idempotencyKey,
        ),
      );
      final text = utf8.decode(response.bodyBytes);
      throwForImageHttpFailure(
        retryAfter: response.headers['retry-after'],
        uri: uri,
        statusCode: response.statusCode,
        data: text,
        providerId: config.id,
      );
      final data = jsonDecode(text) as Map<String, dynamic>;
      if ((data['RetCode'] is int && data['RetCode'] != 0) ||
          data['error'] != null) {
        final message = tryReadProviderMessage(data);
        final code = message == '积分不足'
            ? AiImageErrorCode.credit
            : classifyAiImageError(message);
        throw AiImageSubmissionException(
          message ?? tr(LocaleKeys.aiImageGenerationFailed),
          failureCode: 'rejected',
          code: code,
          debugMessage: providerErrorDetail(
            data['RetCode']?.toString(),
            message,
            apiKey,
          ),
        );
      }
      return data;
    } finally {
      client.close();
    }
  }
}
