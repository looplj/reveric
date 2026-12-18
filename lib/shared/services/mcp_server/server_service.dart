// 职责: 管理桌面本地 MCP 监听、请求鉴权、会话计数、配置切换与调用收尾。
// 关联文件:
//   lib/shared/models/mcp_server/config.dart
//   lib/shared/models/mcp_server/runtime_state.dart
//   lib/shared/services/mcp_server/tool_bridge.dart
import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:mcp_dart/mcp_dart.dart' as sdk;

import '../../logger/app_logger.dart';
import '../../models/agent_skill.dart';
import '../../models/mcp_server/config.dart';
import '../../models/mcp_server/runtime_state.dart';
import '../ai/tools.dart';
import '../novel_write.dart';
import 'run.dart';
import 'run_bindings.dart';
import 'tool_bridge.dart';
import 'work_access.dart';

class McpServerService {
  McpServerService({
    required this.workAccess,
    required McpRunBindings runBindings,
    required NovelWriteService novelWriteService,
    required SkillLoaderCallback skillLoader,
    required List<AgentSkillSummary> Function() availableSkills,
    Future<List<String>> Function()? readLanAddresses,
    this._lanRefreshInterval = const Duration(seconds: 5),
  }) : _readLanAddresses = readLanAddresses ?? _listLanAddresses,
       _run = McpRun(workAccess, runBindings) {
    _tools =
        AiToolManager(
            null,
            allowCrossWorkMutation: true,
            crossWorkAccess: workAccess,
            crossWorkProductionBuilder: runBindings.production,
            skillLoader: skillLoader,
            skillNamesProvider: () =>
                availableSkills().map((skill) => skill.name).toList(),
          )
          ..workCreationService = novelWriteService
          ..registerAllTools();
    _availableSkills = availableSkills;
  }

  static final _log = AppLogger.forModule('McpServer');
  static final _bearer = RegExp(
    r'^Bearer +([a-zA-Z0-9_-]+)$',
    caseSensitive: false,
  );

  final McpWorkAccess workAccess;
  // 监听器可随配置重建，只有服务容器销毁时才释放作品的任务。
  final McpRun _run;
  late final AiToolManager _tools;
  late final List<AgentSkillSummary> Function() _availableSkills;
  final Future<List<String>> Function() _readLanAddresses;
  final Duration _lanRefreshInterval;
  final _changes = StreamController<McpServerRuntimeState>.broadcast();
  final _sessions = <String>{};
  int _sessionSequence = 0;
  Future<void> _transition = Future.value();
  Future<void>? _closing;
  sdk.StreamableMcpServer? _server;
  McpServerAuthorization _authorization = const McpServerAuthorization();
  McpToolBridge? _bridge;
  Timer? _lanRefresh;
  List<String> _lanAddresses = const [];
  McpServerRuntimeState _state = const McpServerRuntimeState();

  McpServerRuntimeState get state => _state;
  Stream<McpServerRuntimeState> get states => Stream.multi((listener) {
    final subscription = _changes.stream.listen(
      listener.addSync,
      onDone: listener.closeSync,
    );
    listener.onCancel = subscription.cancel;
    listener.addSync(_state);
  });

  Future<void> configure(McpServerSettings settings) {
    if (_closing != null) {
      return _closing!;
    }
    _transition = _transition.then((_) async {
      if (_closing != null) {
        return;
      }
      try {
        await _apply(settings);
      } catch (error, stackTrace) {
        _log.error(
          'Local MCP server configuration failed',
          error: error,
          stackTrace: stackTrace,
        );
        _publish(
          McpServerRuntimeState(
            status: McpServerStatus.error,
            errorMessage: error is SocketException
                ? error.osError?.message ?? error.message
                : null,
          ),
        );
      }
    });
    return _transition;
  }

  Future<void> _apply(McpServerSettings settings) async {
    final host = settings.allowLanAccess ? '0.0.0.0' : '127.0.0.1';
    if (settings.enabled &&
        _server?.host == host &&
        _server?.port == settings.port) {
      final previous = _authorization;
      final next = settings.authorization;
      _authorization = next;
      final revoked =
          next.enabled &&
          (!previous.enabled ||
              previous.type != next.type ||
              previous.apiKey != next.apiKey);
      if (revoked) {
        await _server?.closeSessions();
      }
      return;
    }

    await _stop();
    if (!settings.enabled) {
      _publish(const McpServerRuntimeState());
      return;
    }
    _publish(const McpServerRuntimeState(status: McpServerStatus.starting));
    if (!McpServerSettings.isValidPort(settings.port)) {
      throw ArgumentError.value(settings.port, 'port');
    }

    const localHosts = {'localhost', '127.0.0.1'};
    final bridge = McpToolBridge(
      _tools,
      _run,
      availableSkills: _availableSkills,
    );
    // Windows 图形应用可能没有有效的 stderr，服务诊断统一走 AppLogger。
    sdk.silenceMcpLogs();
    final server = sdk.StreamableMcpServer(
      host: host,
      port: settings.port,
      path: '/mcp',
      protocol: sdk.McpProtocol.stable,
      enableJsonResponse: true,
      authenticator: (request) => _authenticate(request as HttpRequest),
      enableDnsRebindingProtection: !settings.allowLanAccess,
      allowedHosts: settings.allowLanAccess ? null : localHosts,
      allowedOrigins: settings.allowLanAccess
          ? null
          : {for (final host in localHosts) 'http://$host:${settings.port}'},
      serverFactory: (sessionId) => _createSessionServer(sessionId, bridge),
    );
    _authorization = settings.authorization;
    await server.start();
    _bridge = bridge;
    _server = server;
    _publishRunning();
    if (settings.allowLanAccess && _closing == null) {
      unawaited(_refreshLanAddresses(server));
    }
  }

  bool _authenticate(HttpRequest request) {
    final authorization = _authorization;
    if (!authorization.enabled) {
      return true;
    }
    return switch (authorization.type) {
      McpServerAuthorizationType.api_key => _matchesApiKey(
        request,
        authorization.apiKey,
      ),
    };
  }

  bool _matchesApiKey(HttpRequest request, String? apiKey) {
    if (apiKey == null || apiKey.isEmpty) {
      return false;
    }
    final headers = request.headers[HttpHeaders.authorizationHeader];
    final String? suppliedKey;
    if (headers != null) {
      suppliedKey = headers.length == 1
          ? _bearer.firstMatch(headers.single)?.group(1)
          : null;
    } else {
      try {
        final keys = request
            .uri
            .queryParametersAll[McpServerAuthorization.apiKeyQueryParameter];
        suppliedKey = keys != null && keys.length == 1 ? keys.single : null;
      } on FormatException {
        return false;
      }
    }
    if (suppliedKey == null || suppliedKey.length != apiKey.length) {
      return false;
    }
    var difference = 0;
    for (var index = 0; index < apiKey.length; index++) {
      difference |= suppliedKey.codeUnitAt(index) ^ apiKey.codeUnitAt(index);
    }
    return difference == 0;
  }

  static Future<List<String>> _listLanAddresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    final addresses = {
      for (final interface in interfaces)
        for (final address in interface.addresses) address.address,
    };
    return addresses.toList()..sort();
  }

  Future<void> _refreshLanAddresses(sdk.StreamableMcpServer server) async {
    try {
      final addresses = await _readLanAddresses();
      if (_closing == null &&
          identical(_server, server) &&
          !const ListEquality<String>().equals(_lanAddresses, addresses)) {
        _lanAddresses = List.unmodifiable(addresses);
        _publishRunning();
      }
    } catch (error, stackTrace) {
      _log.error(
        'Local MCP network address discovery failed',
        error: error,
        stackTrace: stackTrace,
      );
    } finally {
      if (_closing == null && identical(_server, server)) {
        _lanRefresh = Timer(
          _lanRefreshInterval,
          () => unawaited(_refreshLanAddresses(server)),
        );
      }
    }
  }

  sdk.McpServer _createSessionServer(String sessionId, McpToolBridge bridge) {
    final server = sdk.McpServer(
      const sdk.Implementation(name: 'reveric', version: '1.0.0'),
      options: sdk.McpServerOptions(
        protocol: sdk.McpProtocol.stable,
        instructions: bridge.instructions,
      ),
    );
    final sessionLabel = sessionId.isEmpty
        ? 'stateless'
        : '${++_sessionSequence}';
    bridge.register(server, sessionId, sessionLabel: sessionLabel);
    if (sessionId.isNotEmpty) {
      _sessions.add(sessionId);
      _log.info(
        'Session opened session=$sessionLabel activeSessions=${_sessions.length}',
      );
      server.server.onclose = () {
        if (_sessions.remove(sessionId)) {
          _log.info(
            'Session closed session=$sessionLabel activeSessions=${_sessions.length}',
          );
          _publishRunning();
        }
      };
      _publishRunning();
    }
    return server;
  }

  void _publishRunning() {
    final server = _server;
    if (server != null) {
      _publish(
        McpServerRuntimeState(
          status: McpServerStatus.running,
          boundPort: server.boundPort,
          activeSessionCount: _sessions.length,
          lanAddresses: _lanAddresses,
        ),
      );
    }
  }

  void _publish(McpServerRuntimeState state) {
    _state = state;
    _changes.add(state);
  }

  Future<void> _stop() async {
    _lanRefresh?.cancel();
    _lanRefresh = null;
    _lanAddresses = const [];
    final server = _server;
    final bridge = _bridge;
    final sessionsAtStop = _sessions.length;
    _server = null;
    _bridge = null;
    bridge?.stopAccepting();
    try {
      await server?.stop();
    } finally {
      await bridge?.drain();
      _sessions.clear();
      _authorization = const McpServerAuthorization();
    }
    if (server != null) {
      _log.info(
        'Server stopped sessionsAtStop=$sessionsAtStop activeSessions=0',
      );
    }
  }

  Future<void> close() {
    _lanRefresh?.cancel();
    _bridge?.stopAccepting();
    return _closing ??= _transition.then((_) async {
      try {
        await Future.wait([_stop(), _run.close()]);
      } finally {
        _tools.dispose();
        _publish(const McpServerRuntimeState());
        unawaited(_changes.close());
      }
    });
  }
}
