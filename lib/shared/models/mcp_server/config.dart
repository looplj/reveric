// 职责: 定义本地 MCP 服务的持久化设置与端口范围。
// 关联文件:
//   lib/shared/services/mcp_server/server_service.dart
import 'dart:convert';

import '../../logger/app_logger.dart';

class McpServerSettings {
  const McpServerSettings({
    this.enabled = false,
    this.port = defaultPort,
    this.allowLanAccess = false,
  });

  static const key = 'mcp_server_settings';
  static const defaultPort = 19527;
  static const minimumPort = 1024;
  static const maximumPort = 65535;

  final bool enabled;
  final int port;
  final bool allowLanAccess;

  static bool isValidPort(int? port) =>
      port != null && port >= minimumPort && port <= maximumPort;

  String encode() => jsonEncode({
    'enabled': enabled,
    'port': port,
    'allowLanAccess': allowLanAccess,
  });

  factory McpServerSettings.decode(String? raw) {
    if (raw == null) {
      return const McpServerSettings();
    }
    try {
      final json = jsonDecode(raw);
      if (json is Map<String, dynamic>) {
        final enabled = json['enabled'];
        final port = json['port'];
        final allowLanAccess = json['allowLanAccess'] ?? false;
        if (enabled is bool &&
            port is int &&
            isValidPort(port) &&
            allowLanAccess is bool) {
          return McpServerSettings(
            enabled: enabled,
            port: port,
            allowLanAccess: allowLanAccess,
          );
        }
      }
    } on FormatException {
      // Do not include the stored value in log output.
    }
    AppLogger.forModule(
      'McpServer',
    ).warning('Invalid local MCP server settings. The server is disabled.');
    return const McpServerSettings();
  }
}
