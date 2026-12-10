// 职责: 定义本地 MCP 服务的持久化设置、端口范围与鉴权配置。
// 关联文件:
//   lib/shared/services/mcp_server/server_service.dart
import 'dart:convert';

import '../../logger/app_logger.dart';

enum McpServerAuthorizationType { api_key }

class McpServerAuthorization {
  const McpServerAuthorization({
    this.enabled = false,
    this.type = McpServerAuthorizationType.api_key,
    this.apiKey,
  });

  static const apiKeyQueryParameter = 'api_key';
  static final _apiKeyPattern = RegExp(r'^[a-zA-Z0-9_-]+$');

  final bool enabled;
  final McpServerAuthorizationType type;
  final String? apiKey;

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'type': type.name,
    'apiKey': ?apiKey,
  };

  factory McpServerAuthorization.fromJson(Object? value) {
    if (value is Map<String, dynamic> &&
        value['type'] == McpServerAuthorizationType.api_key.name) {
      final enabled = value['enabled'];
      final apiKey = value['apiKey'];
      if (enabled is bool &&
          apiKey is String &&
          _apiKeyPattern.hasMatch(apiKey)) {
        return McpServerAuthorization(enabled: enabled, apiKey: apiKey);
      }
      if (enabled == false && apiKey == null) {
        return const McpServerAuthorization();
      }
    }
    throw const FormatException('Invalid local MCP authorization settings.');
  }
}

class McpServerSettings {
  const McpServerSettings({
    this.enabled = false,
    this.port = defaultPort,
    this.allowLanAccess = false,
    this.authorization = const McpServerAuthorization(),
  });

  static const key = 'mcp_server_settings';
  static const defaultPort = 19527;
  static const minimumPort = 1024;
  static const maximumPort = 65535;

  final bool enabled;
  final int port;
  final bool allowLanAccess;
  final McpServerAuthorization authorization;

  static bool isValidPort(int? port) =>
      port != null && port >= minimumPort && port <= maximumPort;

  String encode() => jsonEncode({
    'enabled': enabled,
    'port': port,
    'allowLanAccess': allowLanAccess,
    'authorization': authorization.toJson(),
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
            authorization: json.containsKey('authorization')
                ? McpServerAuthorization.fromJson(json['authorization'])
                : const McpServerAuthorization(),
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
