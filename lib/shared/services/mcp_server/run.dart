// 职责: 在应用内按作品管理 MCP 操作，持有执行资源直到后台任务结束。
// 关联文件:
//   lib/shared/services/mcp_server/tool_bridge.dart
//   lib/shared/services/mcp_server/run_bindings.dart
//   lib/shared/services/mcp_server/work_access.dart
//   lib/shared/services/ai/tool_operations.dart
import 'dart:async';

import '../../logger/app_logger.dart';
import '../../utils/random_id.dart';
import '../ai/tool_operations.dart';
import '../ai/tools.dart';
import 'run_bindings.dart';
import 'work_access.dart';

final _log = AppLogger.forModule('McpServer');

class McpRun {
  McpRun(this._workAccess, this._bindings) {
    _unsubscribe = _workAccess.onWorkClosing(_closeWork);
  }

  final McpWorkAccess _workAccess;
  final McpRunBindings _bindings;
  late final void Function() _unsubscribe;
  // null 仅供全局命令使用。作品的操作记录在客户端重连或监听器重启后仍可访问。
  final _owners = <String?, _Owner>{};
  bool _closed = false;

  Future<Map<String, dynamic>> execute(
    Map<String, dynamic> input, {
    required String? workId,
    required String callId,
    required AgentCancellationToken cancellation,
  }) async {
    if (_closed || _owners[workId]?.closing == true) {
      return {
        'ok': false,
        'error_code': 'unavailable',
        'error': 'The application or work is closing.',
      };
    }
    final owner = _owners.putIfAbsent(workId, () => _Owner(_bindings));
    final controller = AgentCancellationController();
    final unlink = cancellation.onCancel(controller.cancel);
    final released = Completer<void>();
    owner.calls[released] = controller;
    CrossWorkLease? lease;
    AiToolManager? tools;

    Future<void> release() async {
      try {
        tools?.dispose();
        await lease?.release();
      } finally {
        owner.calls.remove(released);
        released.complete();
      }
    }

    try {
      if (workId != null) {
        lease = await _workAccess.acquire(workId);
      }
      if (controller.token.isCancellationRequested) {
        return {'ok': false, 'cancelled': true, 'error_code': 'cancelled'};
      }
      tools = _bindings.build(lease, owner.operations);
      final localId = owner.operations.ownerSessionId;
      return await tools.executeTool(
        name: runToolName,
        input: input,
        callId: callId,
        context: ToolExecutionContext(
          sessionId: localId,
          sourceSessionId: localId,
          sourceTurnId: callId,
          cancellationToken: controller.token,
        ),
      );
    } on CrossWorkAccessException catch (error) {
      return {
        'ok': false,
        'error_code': error.errorCode,
        'error': error.message,
      };
    } finally {
      unlink();
      // 客户端按 run_id 主动读取结果，跳过聊天会话的完成提醒和附件预载。
      owner.operations.revokeCompletions({callId});
      final pending = owner.operations.pendingTurn(callId);
      if (pending == null) {
        await release();
        if (workId != null &&
            lease == null &&
            owner.calls.isEmpty &&
            owner.operations.registry.records.isEmpty &&
            identical(_owners[workId], owner)) {
          await _closeWork(workId);
        }
      } else {
        unawaited(
          pending.whenComplete(release).catchError((
            Object error,
            StackTrace stack,
          ) {
            _log.error(
              'Run resource release failed callId=$callId',
              error: error,
              stackTrace: stack,
            );
          }),
        );
      }
    }
  }

  Future<void> close() async {
    _closed = true;
    _unsubscribe();
    await Future.wait(_owners.keys.toList().map(_closeWork));
  }

  Future<void> _closeWork(String? workId) async {
    final owner = _owners[workId];
    if (owner == null) {
      return;
    }
    await owner.close();
    if (identical(_owners[workId], owner)) {
      _owners.remove(workId);
    }
  }
}

class _Owner {
  _Owner(McpRunBindings bindings)
    : operations = ToolOperationManager(
        // 为同一作品的 MCP 调用提供稳定的内部身份，独立于传输连接和应用内聊天。
        ownerSessionId: buildRandomId('mcp'),
        registry: ToolOperationRegistry(),
        gate: () => bindings.gate,
        onChanged: (_) {},
        onRecord: (_) {},
      );

  final ToolOperationManager operations;
  final calls = <Completer<void>, AgentCancellationController>{};
  Future<void>? _closing;
  bool get closing => _closing != null;

  Future<void> close() => _closing ??= _stop();

  Future<void> _stop() async {
    operations.beginSessionMutation();
    for (final controller in calls.values.toList()) {
      controller.cancel();
    }
    await operations.stopTurns({
      for (final run in operations.state.runs) run.sourceTurnId,
    });
    await Future.wait([for (final call in calls.keys) call.future]);
    operations.dispose();
    operations.registry.dispose();
  }
}
