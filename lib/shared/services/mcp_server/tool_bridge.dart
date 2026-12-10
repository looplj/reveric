// 职责: 注册外部 MCP 工具白名单，转换现有工具的参数、结果与错误。
// 关联文件:
//   lib/shared/services/ai/tools.dart
//   lib/shared/services/mcp_server/server_service.dart
import 'dart:convert';

import 'package:mcp_dart/mcp_dart.dart' as sdk;
import 'package:uuid/uuid.dart';

import '../../logger/app_logger.dart';
import '../../models/agent_skill.dart';
import '../ai/tool_error_normalize.dart';
import '../ai/tools.dart';

class McpToolBridge {
  McpToolBridge(this._tools, {required this._availableSkills});

  static const toolNames = {
    'Read',
    'Glob',
    'Grep',
    'GraphSearch',
    'Create',
    'Write',
    'Edit',
    'Replace',
    'Remove',
    skillToolName,
  };
  static final _log = AppLogger.forModule('McpServer');

  final AiToolManager _tools;
  final List<AgentSkillSummary> Function() _availableSkills;
  final _calls = <Future<sdk.CallToolResult>>{};
  bool _accepting = true;

  String get instructions {
    final out = StringBuffer(
      'Global multi-work mode: call Read(path: "/works") to list works and get a work_id, '
      'or Create(path: "/works", ...) to create one. '
      'Prefix every relative path example in tool descriptions (e.g. chapters, lore) '
      'with /works/{work_id}/... (including Glob/Grep/Replace path, pattern, or glob). '
      'Each call targets one work_id (no wildcards in work_id); pass work_id to GraphSearch. '
      'Read(path: "/_schema") returns resource and operation contracts. '
      'Call AgentSkill(name: "...") when a skill below matches the task.\n',
    );
    final skills = _availableSkills();
    if (skills.isEmpty) {
      return out.toString();
    }
    out.writeln('<available_agent_skills>');
    const escape = HtmlEscape(HtmlEscapeMode.element);
    for (final skill in skills) {
      final summary = skill.whenToUse.isEmpty
          ? skill.description
          : skill.whenToUse;
      out.writeln(
        '<skill><name>${escape.convert(skill.name)}</name>'
        '<when_to_use>${escape.convert(summary)}</when_to_use></skill>',
      );
    }
    out.write('</available_agent_skills>');
    return out.toString();
  }

  void register(
    sdk.McpServer server,
    String sessionId, {
    required String sessionLabel,
  }) {
    for (final tool in _tools.allToolDefs()) {
      if (!toolNames.contains(tool.name)) {
        continue;
      }
      server.registerTool(
        tool.name,
        description: tool.description,
        inputSchema: sdk.JsonObject.fromJson(tool.inputSchema),
        outputSchema: switch (tool.outputSchema) {
          final schema? => sdk.JsonObject.fromJson(schema),
          null => null,
        },
        annotations: switch (tool.name) {
          'Read' ||
          'Glob' ||
          'Grep' ||
          'GraphSearch' ||
          skillToolName => const sdk.ToolAnnotations(
            readOnlyHint: true,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false,
          ),
          'Create' || 'Edit' || 'Replace' => const sdk.ToolAnnotations(
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: false,
            openWorldHint: false,
          ),
          'Write' => const sdk.ToolAnnotations(
            readOnlyHint: false,
            destructiveHint: false,
            idempotentHint: true,
            openWorldHint: false,
          ),
          'Remove' => const sdk.ToolAnnotations(
            readOnlyHint: false,
            destructiveHint: true,
            idempotentHint: true,
            openWorldHint: false,
          ),
          _ => throw StateError('Missing MCP annotations for ${tool.name}'),
        },
        callback: (input, extra) async {
          if (!_accepting) {
            return _logOutcome(
              tool.name,
              sessionLabel,
              _failure('unavailable', 'The MCP server is stopping.'),
            );
          }
          final call = _invoke(tool.name, input, sessionId, extra);
          _calls.add(call);
          try {
            return _logOutcome(tool.name, sessionLabel, await call);
          } finally {
            _calls.remove(call);
          }
        },
      );
    }
  }

  sdk.CallToolResult _logOutcome(
    String name,
    String sessionLabel,
    sdk.CallToolResult result,
  ) {
    _log.info(
      'Tool call tool=$name ok=${!result.isError} '
      'errorCode=${result.structuredContent?['error_code'] ?? 'none'} '
      'session=$sessionLabel',
    );
    return result;
  }

  void stopAccepting() => _accepting = false;

  Future<void> drain() async {
    await Future.wait(_calls.toList(growable: false));
  }

  Future<sdk.CallToolResult> _invoke(
    String name,
    Map<String, dynamic> input,
    String sessionId,
    sdk.RequestHandlerExtra extra,
  ) async {
    final callId = const Uuid().v4();
    // Each call commits only its own changes, including concurrent calls from
    // one transport session and stateless requests that reuse a request ID.
    final sourceSessionId =
        'mcp_${sessionId.isEmpty ? 'stateless' : sessionId}_$callId';
    final cancellation = AgentCancellationController();
    if (extra.signal.aborted) {
      cancellation.cancel();
    }
    final subscription = extra.signal.onAbort.listen(
      (_) => cancellation.cancel(),
    );
    try {
      final result = await _tools.executeTool(
        name: name,
        input: input,
        callId: callId,
        context: ToolExecutionContext(
          sourceSessionId: sourceSessionId,
          sourceTurnId: callId,
          cancellationToken: cancellation.token,
        ),
      );
      return _result(result);
    } catch (error, stackTrace) {
      _log.error(
        'MCP tool failed tool=$name callId=$callId',
        error: error,
        stackTrace: stackTrace,
      );
      return _failure(
        'internal',
        'The MCP tool could not complete the request.',
      );
    } finally {
      await subscription.cancel();
    }
  }

  sdk.CallToolResult _failure(String code, String message) =>
      _result({'ok': false, 'error_code': code, 'error': message});

  sdk.CallToolResult _result(Map<String, dynamic> result) => sdk.CallToolResult(
    structuredContent: result,
    content: [sdk.TextContent(text: jsonEncode(result))],
    isError: !toolResultIsSuccess(result),
  );
}
