// 职责: AI Provider 初始化器 — 根据 AiProvider 配置创建 ProviderClient，支持请求追踪头
// 关联文件:
//   lib/shared/app_config.dart
//   lib/shared/services/ai/chat.dart
//   lib/shared/agent/client.dart
//   lib/shared/agent/client/openai_client.dart
//   lib/shared/agent/client/openai_responses_client.dart
//   lib/shared/agent/client/anthropic_client.dart
//   lib/shared/agent/client/gemini_client.dart
//   lib/shared/agent/client/trace_headers_http_client.dart
//   lib/shared/models/ai_provider.dart

import 'dart:convert';

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:http/http.dart' as http;

import '../../logger/app_logger.dart';
import '../../models/ai_provider.dart';
import '../../models/models_catalog.dart' show useThinkingField;
import '../../agent/client.dart';
import '../../agent/client/openai_client.dart';
import '../../agent/client/openai_responses_client.dart';
import '../../agent/client/codex_client.dart';
import '../../agent/client/anthropic_client.dart';
import '../../agent/client/gemini_client.dart';
import '../../agent/client/trace_headers_http_client.dart'
    show TraceHeadersProvider;
import 'gateway_chat.dart';
import '../debug/debug_ai_provider.dart';
import '../debug/debug_provider_client.dart';

final _log = AppLogger.forModule('AiProviderInitializer');

class AiProviderInitializer {
  AiProviderInitializer({
    required this._config,
    required this._chatModel,
    http.Client? httpClient,
    this._traceHeadersProvider,
    this._cacheKeyUserId,
  }) : _httpClient = httpClient,
       _ownsHttpClient = httpClient == null;

  final AiProvider _config;
  final String _chatModel;
  final TraceHeadersProvider? _traceHeadersProvider;
  final String? _cacheKeyUserId;

  final bool _ownsHttpClient;
  http.Client? _httpClient;

  ProviderClient? _client;
  Future<ProviderClient>? _initializing;
  int _generation = 0;

  bool get isInitialized => _client != null;

  bool get _logChatResponses =>
      _config.type == AiProviderType.mimo.name ||
      _config.type == AiProviderType.modelgo.name;

  Future<ProviderClient> initialize() {
    final client = _client;
    if (client != null) {
      return Future.value(client);
    }
    return _initializing ??= _initialize(_generation);
  }

  Future<ProviderClient> _initialize(int generation) async {
    try {
      if (_ownsHttpClient) {
        _httpClient = _config.createProxyClient();
        if (_logChatResponses) {
          _httpClient ??= http.Client();
        }
      }
      var client = await _createClient();
      if (generation != _generation) {
        client.cancel();
        throw StateError('AI provider initialization was disposed');
      }
      if (kDebugMode) {
        final scenario = debugAiProviderScenarioForId(_config.id);
        if (scenario != null) {
          client = DebugInjectedProviderClient(
            inner: client,
            scenario: scenario,
          );
        }
      }
      _client = RetryDecorator(inner: client, maxRetries: 2);
      return _client!;
    } finally {
      if (generation == _generation) {
        _initializing = null;
      }
    }
  }

  void dispose() {
    _generation++;
    _initializing = null;
    _client?.cancel();
    _client = null;
    if (_ownsHttpClient) {
      _httpClient?.close();
    }
    _httpClient = null;
  }

  /// 为流式请求创建专用 http.Client。
  ///
  /// 复刻 [_config] 的代理配置：流式取消需要单独关闭本次请求的 client，不能复用
  /// 共享 client（会误杀其他在飞请求），但必须与共享 client 走同一代理，否则配了
  /// 代理的用户流式请求会绕过代理直连。
  http.Client _createStreamHttpClient() {
    final client = _config.createProxyClient() ?? http.Client();
    return _logChatResponses ? _ChatResponseLoggingClient(client) : client;
  }

  Future<ProviderClient> _createClient() async {
    final transport = _logChatResponses
        ? _ChatResponseLoggingClient(_httpClient!)
        : _httpClient;
    if (_config.gatewayChatProtocol(_chatModel) case final protocol?) {
      return createGatewayChatClient(
        _config,
        protocol: protocol,
        cacheKeyUserId: _cacheKeyUserId,
        model: _chatModel,
        httpClient: transport,
        streamClientFactory: _createStreamHttpClient,
        traceHeadersProvider: _traceHeadersProvider,
      );
    }
    switch (_config.typeEnum) {
      case AiProviderType.comfyui:
        throw UnsupportedError('ComfyUI only supports media generation');
      case AiProviderType.purefox_media:
        throw UnsupportedError(
          'PureFox Media is configured for image and video generation only',
        );
      case AiProviderType.moss:
        throw UnsupportedError('MOSS supports image and audio generation only');
      case AiProviderType.bach:
        throw UnsupportedError('Bach supports video generation only');
      case AiProviderType.sand_ai:
        throw UnsupportedError('Sand AI supports video generation only');
      case AiProviderType.metaso:
        throw UnsupportedError('METASO supports video generation only');
      case AiProviderType.compshare:
        throw UnsupportedError(
          'UCloud CompShare is configured for media generation only',
        );
      case AiProviderType.codex:
        return CodexClient(
          model: _chatModel,
          sessionIdProvider: () =>
              _traceHeadersProvider?.call()['x-session-id'],
          httpClient: _httpClient,
          streamHttpClientFactory: _createStreamHttpClient,
        );
      case AiProviderType.openai:
        return OpenAIResponsesClient(
          apiKey: _config.effectiveApiKey,
          baseUrl: _config.effectiveBaseUrl,
          model: _chatModel,
          httpClient: _httpClient,
          streamHttpClientFactory: _createStreamHttpClient,
          traceHeadersProvider: _traceHeadersProvider,
        );
      case AiProviderType.openrouter:
      case AiProviderType.mimo:
      case AiProviderType.atlascloud:
      case AiProviderType.agnes:
      case AiProviderType.purefox:
      case AiProviderType.openai_compatible:
      case AiProviderType.xai:
      case AiProviderType.deepseek:
      case AiProviderType.moonshot:
      case AiProviderType.zhipu:
      case AiProviderType.doubao:
      case AiProviderType.volcengine:
      case AiProviderType.qwen:
      case AiProviderType.qwen_token_plan:
        return OpenAiClient(
          apiKey: _config.effectiveApiKey,
          baseUrl: _config.effectiveBaseUrl,
          model: _chatModel,
          httpClient: transport,
          streamClientFactory: _createStreamHttpClient,
          traceHeadersProvider: _traceHeadersProvider,
          useOpenRouter: _config.typeEnum == AiProviderType.openrouter,
          useMaxCompletionTokens: _config.typeEnum == AiProviderType.mimo,
          useThinkingField: useThinkingField(_chatModel),
          useEnableThinkingField:
              _config.typeEnum == AiProviderType.qwen ||
              _config.typeEnum == AiProviderType.qwen_token_plan,
        );
      case AiProviderType.trustedrouter:
        // 推理强度统一走 reasoning_effort，不使用各厂商的私有开关字段。
        return OpenAiClient(
          apiKey: _config.effectiveApiKey,
          baseUrl: _config.effectiveBaseUrl,
          model: _chatModel,
          httpClient: transport,
          streamClientFactory: _createStreamHttpClient,
          traceHeadersProvider: _traceHeadersProvider,
          defaultHeaders: trustedRouterHeaders,
        );
      case AiProviderType.martllm:
        // 聚合平台统一走 reasoning_effort，不发送各厂商私有的 thinking 等开关字段。
        return OpenAiClient(
          apiKey: _config.effectiveApiKey,
          baseUrl: _config.effectiveBaseUrl,
          model: _chatModel,
          httpClient: transport,
          streamClientFactory: _createStreamHttpClient,
          traceHeadersProvider: _traceHeadersProvider,
        );
      case AiProviderType.minimax:
        return AnthropicClient(
          apiKey: _config.effectiveApiKey,
          baseUrl: minimaxAnthropicBaseUrl(_config.effectiveBaseUrl),
          model: _chatModel,
          httpClient: _httpClient,
          streamHttpClientFactory: _createStreamHttpClient,
          traceHeadersProvider: _traceHeadersProvider,
        );
      case AiProviderType.anthropic:
        return AnthropicClient(
          apiKey: _config.effectiveApiKey,
          baseUrl: _config.effectiveBaseUrl,
          model: _chatModel,
          httpClient: _httpClient,
          streamHttpClientFactory: _createStreamHttpClient,
          traceHeadersProvider: _traceHeadersProvider,
          cacheKeyUserId: _cacheKeyUserId,
        );
      case AiProviderType.gemini:
        return GeminiClient(
          apiKey: _config.effectiveApiKey,
          baseUrl: _config.effectiveBaseUrl,
          model: _chatModel,
          httpClient: _httpClient,
          streamHttpClientFactory: _createStreamHttpClient,
          traceHeadersProvider: _traceHeadersProvider,
        );
      default:
        throw UnsupportedError('Unsupported provider type: ${_config.type}');
    }
  }
}

class _ChatResponseLoggingClient extends http.BaseClient {
  _ChatResponseLoggingClient(this.inner);

  final http.Client inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await inner.send(request);
    if (!_log.isDebugEnabled) {
      return response;
    }
    final stream = response.stream
        .transform(utf8.decoder)
        .map((body) {
          if (_log.isDebugEnabled) {
            _log.debug(
              '${request.method} ${request.url} status=${response.statusCode} body=$body',
            );
          }
          return body;
        })
        .transform(utf8.encoder);
    return http.StreamedResponse(
      stream,
      response.statusCode,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() => inner.close();
}

String geminiGatewayBaseUrl(String baseUrl) {
  final trimmed = baseUrl.trim();
  return trimmed.endsWith('/v1')
      ? trimmed.substring(0, trimmed.length - 3)
      : trimmed;
}
