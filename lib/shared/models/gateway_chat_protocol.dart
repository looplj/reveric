// 职责: 为多协议网关选择聊天协议，统一模型家族偏好和可用接口的优先级。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/models/modelgo.dart
//   lib/shared/services/ai/gateway_chat.dart

enum GatewayChatProtocol {
  responses,
  anthropic,
  gemini,
  openai;

  static GatewayChatProtocol forModel(String model) {
    final name = model.toLowerCase().split('/').last;
    return name.startsWith('claude-')
        ? GatewayChatProtocol.anthropic
        : name.startsWith('gemini-')
        ? GatewayChatProtocol.gemini
        : name.startsWith('gpt-')
        ? GatewayChatProtocol.responses
        : GatewayChatProtocol.openai;
  }

  /// 有协议声明时，优先使用模型原生接口，其次选择网关实际提供的接口。
  static GatewayChatProtocol? select(
    String model,
    Set<GatewayChatProtocol> offered,
  ) {
    final preferred = forModel(model);
    if (offered.contains(preferred)) {
      return preferred;
    }
    return const [
      openai,
      responses,
      anthropic,
      gemini,
    ].where(offered.contains).firstOrNull;
  }
}
