// 职责: 异步提交 APIBar 图片生成和编辑请求，找回任务回执并查询结果。
// 关联文件:
//   lib/shared/services/ai/image.dart
//   lib/shared/services/ai/image/client.dart
//   lib/shared/services/ai/uploads/apibar.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart' as http;

import '../../../localization/locale_keys.dart';
import '../../../models/ai_provider.dart';
import '../image.dart' show AiImageSubmissionException;
import 'client.dart';

class ApiBarImageClient extends ImageClient {
  ApiBarImageClient(super.config);

  // 新任务先等 20 秒；从已有 ID 恢复时直接查询。
  int? _pollCount;

  @override
  Duration? get retryAfter => switch (_pollCount) {
    null => null,
    0 => const Duration(seconds: 20),
    1 || 2 => const Duration(seconds: 10),
    _ => const Duration(seconds: 5),
  };

  @override
  Future<ProviderSubmitted> submit(
    SubmitImageInput request,
    ImageOutputContext outputs,
  ) async {
    validatedChannel(request);
    final images = <Map<String, String>>[];
    for (final reference in request.references) {
      final source = reference.source;
      if (source is! ImageUploadedReference) {
        throw invalidImageParameter();
      }
      images.add({'image_url': source.ref});
    }
    final operation = images.isEmpty ? 'generations' : 'edits';
    final body = {
      'model': request.model,
      'prompt': request.prompt,
      'n': 1,
      'response_format': 'url',
      'size': ?(request.size ?? request.nativeDefaults.size),
      'quality': ?request.quality,
      'complexity': ?request.complexity,
      if (images.isNotEmpty) 'images': images,
    };
    final key = outputs.inputScope.taskId;
    final Map<String, dynamic> data;
    try {
      data = await _request(
        'images/$operation',
        body: body,
        idempotencyKey: key,
      );
    } catch (error) {
      final uncertain = switch (error) {
        http.ClientException() ||
        SocketException() ||
        TimeoutException() ||
        AiImageSubmissionException(failureCode: 'submission_unknown') => true,
        _ => false,
      };
      if (!uncertain) {
        rethrow;
      }
      // POST 可能已产生费用。只用原幂等键查回执，不重新提交。
      final receipt = await _lookup(key, request.model);
      if (receipt == null) {
        rethrow;
      }
      return receipt;
    }
    final id = data['task_id'];
    if (!const {
          'submitting',
          'in_progress',
          'completed',
          'failed',
        }.contains(data['status']) ||
        id is! String ||
        id.trim().isEmpty) {
      throw const FormatException('Missing APIBar image task receipt');
    }
    _pollCount = 0;
    return ProviderSubmitted(id);
  }

  Future<ProviderSubmitted?> _lookup(String key, String model) async {
    try {
      final data = await _request('tasks/lookup', idempotencyKey: key);
      final id = data['task_id'];
      if (data['type'] == 'image' &&
          data['model'] == model &&
          id is String &&
          id.trim().isNotEmpty) {
        _pollCount = data['status'] == 'in_progress' ? 0 : null;
        return ProviderSubmitted(id);
      }
    } on Exception catch (error) {
      if (error is AiImageSubmissionException && error.statusCode == 404) {
        rethrow;
      }
      writeImageLog('APIBar image receipt lookup failed: ${error.runtimeType}');
    }
    return null;
  }

  @override
  Future<ProviderQueryResult> query(
    ProviderQueryInput input,
    ImageOutputContext outputs,
  ) async {
    final data = await _request(
      'tasks/${Uri.encodeComponent(input.remoteTaskId)}',
    );
    if (data['task_id'] != input.remoteTaskId) {
      return const ProviderUnknown('Mismatched APIBar image task');
    }
    _pollCount = (_pollCount ?? 0) + 1;
    if (data['status'] == 'completed') {
      // 轮询只取下载地址，图片由独立的下载流程获取。
      if (data['data'] case [final Map<String, dynamic> image, ...]) {
        final url = image['url'];
        if (url is String &&
            (url.startsWith('https://') || url.startsWith('http://'))) {
          return outputs.nativeImages([
            {'url': url, 'revised_prompt': image['revised_prompt']},
          ]);
        }
      }
      return const ProviderUnknown('Missing APIBar image download URL');
    }
    return switch (data['status']) {
      'submitting' || 'in_progress' => ProviderPending(),
      'failed' => ProviderFailed(
        ProviderFailure(
          code: 'upstream_failed',
          message: tr(LocaleKeys.aiImageGenerationFailed),
        ),
      ),
      _ => const ProviderUnknown('Unknown APIBar image task status'),
    };
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    Map<String, dynamic>? body,
    String? idempotencyKey,
  }) async {
    final uri = Uri.parse('${config.effectiveImageBaseUrl}/$path');
    final client = newImageHttpClient();
    try {
      final request = http.Request(body == null ? 'GET' : 'POST', uri)
        ..followRedirects = false
        ..headers.addAll({
          'Authorization': 'Bearer ${requireApiKey()}',
          'Idempotency-Key': ?idempotencyKey,
        });
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.bodyBytes = utf8.encode(jsonEncode(body));
        writeImageLog(
          '[IMGDBG] http_request_start method=POST uri=${safeImageUriForLog(uri)} '
          'provider=${config.id} model=${body['model']}',
        );
      }
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(const Duration(seconds: 30));
      final text = response.body;
      // 成功回执可能包含签名地址，不把正文传给会记录响应的错误处理器。
      final code = response.statusCode;
      if (code < 200 || code >= 300) {
        throwForImageHttpFailure(
          uri: uri,
          statusCode: code,
          data: text,
          providerId: config.id,
        );
      }
      if (body != null && code != 202 && code != 200) {
        throw const FormatException('Expected an APIBar image task receipt');
      }
      final data = jsonDecode(text);
      if (data is! Map<String, dynamic>) {
        throw const FormatException('Invalid APIBar image task response');
      }
      return data;
    } finally {
      client.close();
    }
  }
}
