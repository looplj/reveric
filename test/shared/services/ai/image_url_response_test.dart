// 职责: 验证 OpenAI 兼容生图从 URL 拉字节落盘，下载失败不回退 b64。
// 关联文件:
//   lib/shared/services/ai/image.dart
//   lib/shared/models/ai_provider.dart
// 遵循的 Rules:
//   .agents/rules/testing.md

import 'dart:convert';
import 'dart:io';
import 'package:reveric/shared/utils/storage_paths.dart';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/models/image/channels.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/services/ai/image.dart';

const _pngBytes = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory supportDir;
  late HttpServer server;
  late String baseUrl;
  String? requestedResponseFormat;
  Map<String, dynamic>? requestedBody;
  String? requestedEditBody;
  String? generationError;
  int imageStatus = 200;

  setUp(() async {
    HttpOverrides.global = null;
    supportDir = await Directory.systemTemp.createTemp('reveric_image_url_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async =>
              {
                'getApplicationSupportDirectory',
                'getTemporaryDirectory',
              }.contains(call.method)
              ? supportDir.path
              : null,
        );

    await RevericPaths.initialize();
    requestedResponseFormat = null;
    requestedBody = null;
    requestedEditBody = null;
    generationError = null;
    imageStatus = 200;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    baseUrl = 'http://127.0.0.1:${server.port}/v1';
    HttpOverrides.global = _FixtureHttpOverrides(server.port);
    server.listen((request) async {
      expect(request.connectionInfo!.remoteAddress.isLoopback, isTrue);
      expect(request.headers.host, '127.0.0.1');
      if (request.method == 'POST' &&
          {
            '/v1/images/generations',
            '/v1/images/edits',
          }.contains(request.uri.path)) {
        final raw = await const Utf8Decoder(
          allowMalformed: true,
        ).bind(request).join();
        if (request.uri.path == '/v1/images/edits') {
          requestedEditBody = raw;
        } else {
          final body = jsonDecode(raw) as Map<String, dynamic>;
          requestedBody = body;
          requestedResponseFormat = body['response_format'] as String?;
        }
        if (generationError case final message?) {
          request.response
            ..statusCode = 400
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'error': {'code': '1214', 'message': message},
              }),
            );
          await request.response.close();
          return;
        }
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'created': 1,
              'data': [
                {
                  'url': 'http://127.0.0.1:${server.port}/generated.png',
                  'revised_prompt': 'cover',
                },
              ],
            }),
          );
        await request.response.close();
        return;
      }
      if (request.method == 'GET' &&
          {'/generated.png', '/image.png'}.contains(request.uri.path)) {
        final status = request.uri.path == '/generated.png' ? imageStatus : 200;
        if (request.uri.path == '/image.png') {
          expect(
            request.headers.value(HttpHeaders.authorizationHeader),
            isNull,
          );
        }
        request.response.statusCode = status;
        if (status == 200) {
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add(_pngBytes);
        }
        await request.response.close();
        return;
      }
      request.response.statusCode = 404;
      await request.response.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    if (await supportDir.exists()) {
      await supportDir.delete(recursive: true);
    }
  });

  test(
    'unlisted compatible models omit default parameters and send explicit values',
    () async {
      const model = 'cogview-3-flash';
      final provider = _openAiCompatibleProvider(
        baseUrl,
      ).copyWith(imageModels: [model]);
      final service = AiImageGenerationService(provider, model: model);

      await service.generateImage('a cover');
      expect(requestedBody, {'model': model, 'prompt': 'a cover'});

      await service.generateImage(
        'a cover',
        quality: 'standard',
        size: '864x1152',
      );
      expect(requestedBody, {
        'model': model,
        'prompt': 'a cover',
        'quality': 'standard',
        'size': '864x1152',
      });
    },
  );

  test('registered models keep the OpenAI image request defaults', () async {
    const model = 'image-advance';
    final service = AiImageGenerationService(
      _openAiCompatibleProvider(baseUrl),
      model: model,
    );

    await service.generateImage(
      'a cover',
      quality: 'medium',
      size: '1536x2048',
    );
    expect(requestedBody, {
      'model': model,
      'prompt': 'a cover',
      'output_format': 'png',
      'n': 1,
      'quality': 'medium',
      'size': '1536x2048',
    });
  });

  test(
    'unlisted compatible models preserve defaults and custom parameters in edits',
    () async {
      const model = 'compatible-image';
      final service = AiImageGenerationService(
        _openAiCompatibleProvider(baseUrl).copyWith(imageModels: [model]),
        model: model,
      );
      final reference = 'data:image/png;base64,${base64Encode(_pngBytes)}';
      await service.editImages('a cover', imageData: [reference]);
      expect(requestedEditBody, contains('name="image[]"'));
      for (final field in ['size', 'quality', 'n', 'output_format']) {
        expect(requestedEditBody, isNot(contains('name="$field"')));
      }

      await service.editImages(
        'a cover',
        imageData: [reference],
        quality: 'hd',
        size: '864x1152',
      );
      expect(requestedEditBody, contains('name="quality"\r\n\r\nhd'));
      expect(requestedEditBody, contains('name="size"\r\n\r\n864x1152'));
    },
  );

  test('a provider quality error keeps its readable message', () async {
    const model = 'cogview-3-flash';
    generationError = '不支持当前quality值';
    final service = AiImageGenerationService(
      _openAiCompatibleProvider(baseUrl).copyWith(imageModels: [model]),
      model: model,
    );
    await expectLater(
      service.generateImage('a cover', quality: 'medium'),
      throwsA(
        isA<AiImageGenerationException>()
            .having(
              (exception) => exception.code,
              'code',
              AiImageErrorCode.param,
            )
            .having(
              (exception) => exception.userMessage,
              'message',
              generationError,
            ),
      ),
    );
  });

  for (final model in imageModelsForProvider('agnes')) {
    test('$model generates and edits through Agnes JSON generations', () async {
      final configured = _openAiCompatibleProvider(
        baseUrl,
      ).copyWith(type: 'agnes', baseUrl: baseUrl);
      expect(
        Uri.parse(configured.effectiveBaseUrl).host,
        configured.type == 'agnes' ? 'apihub.agnes-ai.com' : '127.0.0.1',
      );
      final service = AiImageGenerationService(configured, model: model);
      final modern = model != 'agnes-image-2.0-flash';
      final result = await service.generateImage(
        'a cover',
        size: modern ? '2624x1472' : '1024x768',
        quality: 'high',
      );
      expect(result.localFilePath, isNotNull);
      expect(requestedBody, {
        'model': model,
        'prompt': 'a cover',
        'size': modern ? '2K' : '1024x768',
        if (modern) 'ratio': '16:9',
        'extra_body': {'response_format': 'b64_json'},
      });
      final inputs = [
        'data:image/png;base64,${base64Encode(_pngBytes)}',
        'https://reference.example/image.png',
      ];
      await service.editImages('combine', imageData: inputs);
      expect(requestedBody, {
        'model': model,
        'prompt': 'combine',
        'size': modern ? '1K' : '1024x1024',
        if (modern) 'ratio': '1:1',
        'extra_body': {
          'response_format': 'b64_json',
          'image': [inputs.first, inputs.first],
        },
      });
    });
  }

  for (final type in ['openai_compatible', 'agnes', 'modelgo', 'tokendance']) {
    test('$type requests and image downloads use the provider proxy', () async {
      final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxy.close(force: true));
      final calls = <(String, String, String?, String?, String?)>[];
      proxy.listen((request) async {
        calls.add((
          request.method,
          request.uri.path,
          request.headers.value(HttpHeaders.authorizationHeader),
          request.headers.value(HttpHeaders.proxyAuthorizationHeader),
          request.headers.value('X-App-URL'),
        ));
        await request.drain<void>();
        if (request.method == 'POST') {
          request.response.headers.contentType = ContentType.json;
          request.response.write(
            jsonEncode({
              'data': [
                {'url': 'http://results.invalid/generated.png'},
              ],
            }),
          );
        } else {
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add(_pngBytes);
        }
        await request.response.close();
      });
      final configured = _openAiCompatibleProvider(baseUrl).copyWith(
        type: type,
        baseUrl: baseUrl,
        proxyUrl: 'http://127.0.0.1:${proxy.port}',
        proxyUsername: 'user',
        proxyPassword: 'secret',
      );
      expect(Uri.parse(configured.effectiveBaseUrl).host, switch (type) {
        'agnes' => 'apihub.agnes-ai.com',
        'modelgo' => 'api.modelgo.ai',
        'tokendance' => 'tokendance.space',
        _ => '127.0.0.1',
      });
      final service = AiImageGenerationService(
        configured,
        model: switch (type) {
          'agnes' => 'agnes-image-2.0-flash',
          'modelgo' => 'gpt-image-2',
          'tokendance' => 'minimax-h3-image',
          _ => 'image-advance',
        },
      );
      final generated = await service.generateImage('cover');
      expect(File(generated.localFilePath!).readAsBytesSync(), _pngBytes);
      final prefix = type == 'tokendance' ? '/gateway/v1' : '/v1';
      expect(calls.map((c) => (c.$1, c.$2)), [
        ('POST', '$prefix/images/generations'),
        ('GET', '/generated.png'),
      ]);
      final edited = await service.editImages(
        'edit',
        imageData: ['http://127.0.0.1:${server.port}/reference.png'],
      );
      expect(File(edited.localFilePath!).readAsBytesSync(), _pngBytes);
      expect(calls.skip(2).map((c) => (c.$1, c.$2)), [
        ('GET', '/reference.png'),
        (
          'POST',
          type == 'agnes' ? '/v1/images/generations' : '$prefix/images/edits',
        ),
        ('GET', '/generated.png'),
      ]);
      for (final call in calls) {
        expect(call.$3, call.$1 == 'POST' ? 'Bearer test-api-key' : null);
        expect(
          call.$5,
          type == 'tokendance' && call.$1 == 'POST'
              ? 'https://tokendance.space/apps/01MAYY79E73V1CXCD20Y1J8QVJ'
              : null,
        );
        expect(call.$4, 'Basic ${base64Encode(utf8.encode('user:secret'))}');
      }
      await generated.disposeTemporary();
      await edited.disposeTemporary();
    });
  }

  test('saves COS url bytes to disk without keeping b64', () async {
    final service = AiImageGenerationService(
      _openAiCompatibleProvider(baseUrl),
      model: 'image-advance',
    );

    final result = await service.generateImage('a cover');

    expect(requestedResponseFormat, isNull);
    expect(result.imageBase64, isNull);
    expect(result.imageUrl, 'http://127.0.0.1:${server.port}/generated.png');
    expect(result.localFilePath, isNotNull);
    expect(File(result.localFilePath!).readAsBytesSync(), _pngBytes);
    expect(
      File(result.localFilePath!).parent.path,
      '${supportDir.path}/file_workspaces',
    );
    expect(result.localFilePath, endsWith('.png.part'));
    await result.disposeTemporary();
    expect(File(result.localFilePath!).existsSync(), false);
    expect(result.mimeSubtype, 'png');
  });

  test('fails loud when the image url cannot be downloaded', () async {
    imageStatus = 403;
    final service = AiImageGenerationService(
      _openAiCompatibleProvider(baseUrl),
      model: 'image-advance',
    );

    await expectLater(
      service.generateImage('a cover'),
      throwsA(
        isA<AiImageFetchException>()
            .having(
              (error) => error.userMessage,
              'userMessage',
              '图片下载失败，请稍后重试。',
            )
            .having(
              (error) => error.url,
              'url',
              'http://127.0.0.1:${server.port}/generated.png',
            ),
      ),
    );
  });
}

AiProvider _openAiCompatibleProvider(String baseUrl) {
  return AiProvider(
    musicModels: const [],
    asrModels: const [],
    audioModels: const [],
    videoModels: const [],
    id: 'openai_compat',
    name: 'OpenAI Compatible',
    builtin: false,
    type: 'openai_compatible',
    enabled: true,
    apiKey: 'test-api-key',
    baseUrl: baseUrl,
    models: const [],
    imageModels: const ['image-advance'],
    embeddingModels: const [],
    temperature: 0.7,
    maxTurns: 8,
    proxyUrl: '',
    proxyUsername: '',
    proxyPassword: '',
    updatedAt: DateTime(2026, 1, 1),
    deletedAt: notDeletedSentinel,
  );
}

class _FixtureHttpOverrides extends HttpOverrides {
  _FixtureHttpOverrides(this.port);
  final int port;
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FixtureHttpClient(super.createHttpClient(context), port);
}

class _FixtureHttpClient implements HttpClient {
  _FixtureHttpClient(this.inner, this.port) {
    inner.findProxy = (_) => 'DIRECT';
  }
  final HttpClient inner;
  final int port;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    if (!{
      '127.0.0.1',
      'apihub.agnes-ai.com',
      'api.modelgo.ai',
      'tokendance.space',
      'results.invalid',
      'reference.example',
    }.contains(url.host)) {
      throw StateError('Unexpected test network target: $url');
    }
    final target = url.replace(scheme: 'http', host: '127.0.0.1', port: port);
    expect(target.host, '127.0.0.1');
    return inner.openUrl(method, target);
  }

  @override
  set findProxy(String Function(Uri)? value) {
    inner.findProxy = value;
  }

  @override
  Duration? get connectionTimeout => inner.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) {
    inner.connectionTimeout = value;
  }

  @override
  set idleTimeout(Duration value) {
    inner.idleTimeout = value;
  }

  @override
  set autoUncompress(bool value) {
    inner.autoUncompress = value;
  }

  @override
  void close({bool force = false}) {
    inner.close(force: force);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
