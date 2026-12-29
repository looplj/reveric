// 职责: 按选定的聊天协议装配网关客户端，保留代理、流式取消、追踪头和缓存标识。
// 关联文件:
//   lib/shared/models/gateway_chat_protocol.dart
//   lib/shared/services/ai/provider_initializer.dart
//   lib/shared/services/ai/new_api.dart
import 'package:http/http.dart' as http;
import '../../agent/client.dart';
import '../../agent/client/openai_client.dart';
import '../../agent/client/openai_responses_client.dart';
import '../../agent/client/anthropic_client.dart';
import '../../agent/client/gemini_client.dart';
import '../../agent/client/trace_headers_http_client.dart';
import '../../models/ai_provider.dart';
import '../../models/gateway_chat_protocol.dart';
import '../../models/tokendance.dart';
import '../../models/models_catalog.dart' show useThinkingField;

ProviderClient createGatewayChatClient(
  AiProvider config, {
  required GatewayChatProtocol protocol,
  required String model,
  http.Client? httpClient,
  http.Client Function()? streamClientFactory,
  TraceHeadersProvider? traceHeadersProvider,
  String? cacheKeyUserId,
}) {
  final root = config.effectiveBaseUrl.replaceFirst(RegExp(r'/v1$'), '');
  final headers = tokenDanceAppHeaders(config.type);
  return switch (protocol) {
    GatewayChatProtocol.responses => OpenAIResponsesClient(
      apiKey: config.effectiveApiKey,
      defaultHeaders: headers,
      baseUrl: config.effectiveBaseUrl,
      model: model,
      httpClient: httpClient,
      streamHttpClientFactory: streamClientFactory,
      traceHeadersProvider: traceHeadersProvider,
    ),
    GatewayChatProtocol.anthropic => AnthropicClient(
      apiKey: config.effectiveApiKey,
      defaultHeaders: headers,
      baseUrl: root,
      model: model,
      httpClient: httpClient,
      streamHttpClientFactory: streamClientFactory,
      traceHeadersProvider: traceHeadersProvider,
      cacheKeyUserId: cacheKeyUserId,
    ),
    GatewayChatProtocol.gemini => GeminiClient(
      apiKey: config.effectiveApiKey,
      defaultHeaders: headers,
      baseUrl: root,
      model: model,
      httpClient: httpClient,
      authAsHeader: true,
      streamHttpClientFactory: streamClientFactory,
      traceHeadersProvider: traceHeadersProvider,
    ),
    GatewayChatProtocol.openai => OpenAiClient(
      apiKey: config.effectiveApiKey,
      defaultHeaders: headers,
      baseUrl: config.effectiveBaseUrl,
      model: model,
      httpClient: httpClient,
      streamClientFactory: streamClientFactory,
      traceHeadersProvider: traceHeadersProvider,
      useThinkingField: useThinkingField(model),
    ),
  };
}
