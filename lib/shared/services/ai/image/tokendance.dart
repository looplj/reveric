// 职责: 处理 TokenDance 混元同步生图和可灵异步生图。
// 关联文件:
//   lib/shared/services/ai/image.dart
//   lib/shared/services/ai/image/client.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';

import '../../../localization/locale_keys.dart';
import '../../../models/ai_provider.dart';
import '../../../models/tokendance.dart';
import '../image.dart' show invalidImageOutputs;
import 'client.dart';

class TokenDanceHyImageClient extends ImageClient {
  TokenDanceHyImageClient(super.config);

  @override
  Future<ProviderSucceeded> submit(
    SubmitImageInput request,
    ImageOutputContext outputs,
  ) async {
    validatedChannel(request);
    final data = await postImageJson(
      Uri.parse('${config.effectiveBaseUrl}/wand/hunyuan-image/v35-generation'),
      {
        'model': request.model,
        'size': ?request.size,
        'messages': [
          {
            'role': 'user',
            'content': [
              {'type': 'text', 'text': request.prompt},
              for (final ref in request.references)
                {
                  'type': 'image_url',
                  'image_url': {
                    'url': await imageInputAsUrlOrDataUri(ref, outputs),
                  },
                },
            ],
          },
        ],
      },
    );
    final image = data['choices']?[0]?['delta']?['image'];
    if (image is! Map<String, dynamic>) {
      throw invalidImageOutputs('Missing HY image');
    }
    return outputs.nativeImages([image]);
  }
}

class TokenDanceKlingImageClient extends ImageClient {
  TokenDanceKlingImageClient(super.config, {required this.longImage});
  final bool longImage;
  Uri get _endpoint => Uri.parse(config.effectiveBaseUrl).resolve(
    'kling/v2/${longImage ? 'long-image-generation' : 'image-generation'}',
  );

  @override
  Future<ProviderSubmitted> submit(
    SubmitImageInput request,
    ImageOutputContext outputs,
  ) async {
    validatedChannel(request);
    final refs = request.references;
    final data = await postImageJson(_endpoint, {
      'model_name': request.model,
      'contents': [
        {'type': 'prompt', 'text': request.prompt},
        for (final (index, ref) in refs.indexed)
          {
            'type': 'refer_image',
            'id': 'ref${index + 1}',
            'url': await imageInputAsUrlOrDataUri(ref, outputs),
          },
      ],
      'settings': {
        if (longImage)
          'skill': refs.isEmpty ? 'webpage' : 'ecommerce'
        else
          'n': 1,
        if (request.resolution != null && request.resolution != 'auto')
          'resolution': request.resolution!.toLowerCase(),
      },
    });
    return ProviderSubmitted(data['data']['id'] as String);
  }

  @override
  Future<ProviderQueryResult> query(
    ProviderQueryInput input,
    ImageOutputContext outputs,
  ) async {
    final uri = Uri.parse(
      '$_endpoint/${Uri.encodeComponent(input.remoteTaskId)}',
    );
    final client = newImageHttpClient();
    try {
      final response = await client
          .get(
            uri,
            headers: {
              'Authorization': 'Bearer ${requireApiKey()}',
              ...?tokenDanceAppHeaders(config.type),
            },
          )
          .timeout(const Duration(seconds: 30));
      throwForImageHttpFailure(
        retryAfter: response.headers['retry-after'],
        uri: uri,
        statusCode: response.statusCode,
        data: response.body,
        providerId: config.id,
      );
      final task = jsonDecode(response.body)['data'][0] as Map;
      return switch (task['status']) {
        'queued' ||
        'pending' ||
        'submitted' ||
        'running' ||
        'processing' => ProviderPending(),
        'succeeded' => await outputs.nativeImages(
          (task['outputs'] as List).cast<Map<String, dynamic>>(),
        ),
        'failed' => ProviderFailed(
          ProviderFailure(
            code: 'upstream_failed',
            message: tr(LocaleKeys.aiImageGenerationFailed),
          ),
        ),
        'cancelled' || 'canceled' => const ProviderStopped(cancelled: true),
        'expired' => const ProviderStopped(),
        _ => const ProviderUnknown('Unknown Kling image status'),
      };
    } finally {
      client.close();
    }
  }
}
