// 职责: 注册外部 MCP 工具白名单，转换现有工具的参数、结果与错误。
// 关联文件:
//   lib/shared/services/ai/tools.dart
//   lib/shared/services/mcp_server/server_service.dart
import 'dart:convert';

import 'package:mcp_dart/mcp_dart.dart' as sdk;
import 'package:uuid/uuid.dart';

import '../../logger/app_logger.dart';
import '../../models/agent_skill.dart';
import '../ai/run_command_parser.dart' show normalizeRunHelp;
import '../ai/tool_error_normalize.dart';
import '../ai/tools.dart';
import 'run.dart';
import 'run_result.dart';

class McpToolBridge {
  McpToolBridge(this._tools, this._run, {required this._availableSkills});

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
    runToolName,
  };
  static const _globalCommands = {
    'providers',
    'settings',
    'agent-skills',
    'subagents',
    'themes',
  };
  static const _workCommands = {
    'assets',
    'images',
    'audios',
    'videos',
    'stagings',
    'styles',
    'operations',
    'files',
    'ffmpeg',
    'production',
    'editing',
    'characters',
    'items',
    'agent-rules',
    'sessions',
    'maps',
  };
  static final _log = AppLogger.forModule('McpServer');

  final AiToolManager _tools;
  final McpRun _run;
  late final _commands = {
    for (final entry in _tools.runCommandActions.entries)
      if (_workCommands.contains(entry.key) ||
          _globalCommands.contains(entry.key))
        entry.key: [
          for (final action in entry.value)
            if (entry.key != 'files' || action != 'remove') action,
        ],
  };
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
      'Run takes a top-level work_id for work commands. Call Run(command: "help") for actions. '
      'Media generation and transcription run without approval and may incur charges. '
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
        inputSchema: sdk.JsonObject.fromJson(
          tool.name == runToolName
              ? {
                  ...tool.inputSchema,
                  'properties': {
                    ...tool.inputSchema['properties'] as Map<String, dynamic>,
                    'work_id': {'type': 'string', 'minLength': 1},
                  },
                }
              : tool.inputSchema,
        ),
        outputSchema: switch (tool.outputSchema) {
          final schema? => sdk.JsonObject.fromJson(schema),
          null => null,
        },
        annotations: switch (tool.name) {
          runToolName => const sdk.ToolAnnotations(
            readOnlyHint: false,
            destructiveHint: true,
            idempotentHint: false,
            openWorldHint: true,
          ),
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
      if (name == runToolName) {
        return await _invokeRun(input, callId, cancellation.token);
      }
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

  Future<sdk.CallToolResult> _invokeRun(
    Map<String, dynamic> input,
    String callId,
    AgentCancellationToken cancellation,
  ) async {
    final (command, action) = normalizeRunHelp(
      (input['command'] as String).trim(),
      (input['subcommand'] as String? ?? '').trim(),
    );
    final options = input['options'] as Map<String, dynamic>? ?? const {};
    final help = command == 'help' || command == '--help';
    final target = help ? action : command;
    if (help && target.isEmpty) {
      return _result({
        'ok': true,
        'exit_code': 0,
        'content': [
          'Use help with subcommand=<group> for command details.',
          'Global commands:',
          for (final key in _globalCommands)
            '  $key: ${_commands[key]!.join(', ')}',
          'Work commands (top-level work_id required):',
          for (final key in _workCommands)
            '  $key: ${_commands[key]!.join(', ')}',
          'File inputs accept work-relative paths or absolute paths on the server. Outputs stay in the work.',
          'Use operations with the same work_id and run_id across MCP connections until Reveric exits.',
          'Generation and transcription may incur charges.',
        ].join('\n'),
      });
    }
    final actions = _commands[target];
    if (actions == null) {
      return _failure('unsupported', 'Unknown MCP Run command. Use Run help.');
    }
    if (!help &&
        action.isNotEmpty &&
        action != '--help' &&
        !actions.contains(action)) {
      return _failure(
        'permission_denied',
        'Action not exposed over MCP. Use Run help.',
      );
    }
    if (command == 'operations' && options.containsKey('task_id')) {
      return _failure('permission_denied', 'Use a run_id from this work.');
    }
    final workId = (input['work_id'] as String?)?.trim();
    if (!help &&
        _workCommands.contains(command) &&
        (workId == null || workId.isEmpty)) {
      return _failure(
        'work_id_required',
        'Specify a top-level work_id from Read /works.',
      );
    }
    if (options.containsKey('work_id') && options['work_id'] != workId) {
      return _failure(
        'invalid_argument',
        'options.work_id must match the top-level work_id.',
      );
    }
    final result = await _run.execute(
      {'command': command, 'subcommand': action, 'options': options},
      workId: workId,
      callId: callId,
      cancellation: cancellation,
    );
    if (help && result['ok'] == true) {
      return _result({
        ...result,
        'content': '$target: ${actions.join(', ')}\n${result['content']}',
      });
    }
    return mcpRunResult(result);
  }

  sdk.CallToolResult _failure(String code, String message) =>
      _result({'ok': false, 'error_code': code, 'error': message});

  sdk.CallToolResult _result(Map<String, dynamic> result) => sdk.CallToolResult(
    structuredContent: result,
    content: [sdk.TextContent(text: jsonEncode(result))],
    isError: !toolResultIsSuccess(result),
  );
}
