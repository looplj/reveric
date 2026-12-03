// 职责: 表达本地 MCP 服务的监听状态、实际端口与活跃会话数。
// 关联文件:
//   lib/shared/services/mcp_server/server_service.dart
enum McpServerStatus { stopped, starting, running, error }

class McpServerRuntimeState {
  const McpServerRuntimeState({
    this.status = McpServerStatus.stopped,
    this.boundPort,
    this.activeSessionCount = 0,
    this.lanAddresses = const [],
    this.errorMessage,
  });

  final McpServerStatus status;
  final int? boundPort;
  final int activeSessionCount;
  final List<String> lanAddresses;
  final String? errorMessage;

  String? get endpointUrl =>
      boundPort == null ? null : 'http://127.0.0.1:$boundPort/mcp';

  List<String> get lanEndpointUrls => [
    if (boundPort case final port?)
      for (final address in lanAddresses) 'http://$address:$port/mcp',
  ];
}
