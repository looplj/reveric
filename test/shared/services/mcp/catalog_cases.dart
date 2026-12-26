// 职责: 验证 MCP 目录身份、发现结果契约、中文检索和摘要隔离。
// 关联文件:
//   lib/shared/services/ai/tool_catalog.dart
//   lib/shared/models/mcp/tool_descriptor.dart
//   lib/shared/services/ai/mcp/run_command_handler.dart
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart' as sdk;
import 'package:reveric/shared/models/mcp/config.dart';
import 'package:reveric/shared/models/mcp/tool_descriptor.dart';
import 'package:reveric/shared/services/ai/tool_catalog.dart';
import 'package:reveric/shared/services/ai/mcp/run_command_handler.dart';
import 'package:reveric/shared/services/mcp/runtime.dart';
import 'runtime_cases.dart' show FakeConnection;

void main() {
  test(
    'both describe entrances declare the actual MCP result envelope',
    () async {
      final runtime = McpRuntime(connect: (_) async => _SearchConnection());
      addTearDown(runtime.close);
      await runtime.configure(
        McpSettings([
          McpServerConfig(
            name: 'notes',
            enabled: true,
            connection: McpHttpConfig(url: 'https://example.test'),
          ),
        ]),
      );
      await runtime.ensureReady('notes');
      final catalog = AgentToolCatalog(runtime: runtime, builtins: () => []);
      final handler = McpRunCommandHandler(catalog);
      catalog.declarationErrors['mcp__notes__search'] = 'unsupported schema';
      final definition = await catalog.describeTool('mcp__notes__search');
      final described = await handler.execute('describe', {
        'name': 'mcp__notes__search',
      }, null);
      expect(definition['declaration_error'], 'unsupported schema');
      expect(definition['input_schema']['properties'], contains('searchTerm'));
      expect(definition['annotations'], {'readOnlyHint': true});
      expect(
        described,
        containsPair('input_schema', definition['input_schema']),
      );
      expect(described['output_schema'], definition['output_schema']);
      expect(described.keys, isNot(anyElement(matches('[A-Z]'))));
      final schema = definition['output_schema'] as Map<String, dynamic>;
      final properties = schema['properties'] as Map;
      expect(properties, contains('structuredContent'));
      expect(properties, isNot(contains('results')));
      final result = await handler.execute('call', {
        'name': 'mcp__notes__search',
        'arguments': <String, dynamic>{},
      }, null);
      sdk.JsonSchema.fromJson(schema).validate(result);
      expect(result['content'], '{"results":["found"]}');
      expect(
        () => sdk.JsonSchema.fromJson(schema).validate({
          ...result,
          'content': [
            {'type': 'text', 'text': 'old'},
          ],
        }),
        throwsA(anything),
      );
      expect((result['structuredContent'] as Map)['results'], ['found']);
      // The advertised payload schema must reject a malformed payload too.
      expect(
        () => sdk.JsonSchema.fromJson(schema).validate({
          ...result,
          'structuredContent': {'results': 42},
        }),
        throwsA(anything),
      );
      expect(
        runtime.tools['mcp__notes__search']!.definition['outputSchema'],
        _searchOutputSchema,
      );
    },
  );

  test(
    'tools without output schemas still declare content and optional data',
    () {
      final definition = McpToolDescriptor(
        server: 'notes',
        name: 'plain',
        definition: {'name': 'plain', 'inputSchema': <String, dynamic>{}},
      ).toJson(full: true);
      final schema = definition['output_schema'] as Map<String, dynamic>;
      final properties = schema['properties'] as Map;
      expect(properties['content']['type'], 'string');
      expect(properties['attachments']['type'], 'array');
      expect(properties, contains('structuredContent'));
      expect(schema['required'], isNot(contains('structuredContent')));
    },
  );

  test(
    'schema nesting relocates references without rewriting literal data',
    () {
      const literal = {r'$ref': '#/literal'};
      final descriptor = McpToolDescriptor(
        server: 'notes',
        name: 'search',
        definition: {
          'name': 'search',
          'inputSchema': <String, dynamic>{},
          'outputSchema': {
            'type': 'object',
            'properties': {
              'child': {r'$ref': '#'},
              r'$ref': {'type': 'string', 'default': '#/literal'},
              'data': {
                'const': literal,
                'examples': [literal],
              },
              'external': {r'$ref': 'https://example.test/schema'},
              'scoped': {r'$id': 'https://example.test/scoped', r'$ref': '#'},
            },
          },
        },
      );
      final nested =
          (descriptor.outputSchema['properties'] as Map)['structuredContent']
              as Map;
      final fields = nested['properties'] as Map;
      expect(fields['child'], {r'$ref': '#/properties/structuredContent'});
      expect(fields[r'$ref'], {'type': 'string', 'default': '#/literal'});
      expect(fields['data'], {
        'const': literal,
        'examples': [literal],
      });
      expect(fields['external'], {r'$ref': 'https://example.test/schema'});
      expect(fields['scoped'], {
        r'$id': 'https://example.test/scoped',
        r'$ref': '#',
      });
    },
  );

  test(
    'verified descriptions survive disconnect and foreground transitions',
    () async {
      final connections = <FakeConnection>[];
      final runtime = McpRuntime(
        connect: (_) async {
          final connection = FakeConnection();
          connections.add(connection);
          return connection;
        },
      );
      addTearDown(runtime.close);
      final config = McpServerConfig(
        name: 'notes',
        enabled: true,
        connection: McpHttpConfig(url: 'https://example.test'),
      );
      await runtime.configure(McpSettings([config]));
      await runtime.ensureReady('notes');
      final catalog = AgentToolCatalog(runtime: runtime, builtins: () => []);
      final prompt = catalog.summaryPrompt();
      connections.last.onClosed?.call();
      expect(catalog.summaryPrompt(), prompt);
      await runtime.ensureReady('notes');
      expect(catalog.summaryPrompt(), prompt);
      await runtime.suspend();
      expect(catalog.summaryPrompt(), prompt);
      await runtime.resume();
      expect(catalog.summaryPrompt(), prompt);
      await runtime.ensureReady('notes');
      expect(catalog.summaryPrompt(), prompt);
      await runtime.configure(
        McpSettings([
          config.copyWith(connection: McpHttpConfig(url: 'https://new.test')),
        ]),
      );
      expect(catalog.summaryPrompt(), isNot(prompt));
    },
  );
  test(
    'tool discovery pages preserve order and expose snake_case metadata',
    () async {
      final names = [
        for (var i = 0; i < 80; i++) 'search_${i.toString().padLeft(2, '0')}',
      ];
      final runtime = McpRuntime(connect: (_) async => _ToolsConnection(names));
      addTearDown(runtime.close);
      await runtime.configure(
        McpSettings([
          McpServerConfig(
            name: 'notes',
            enabled: true,
            connection: McpHttpConfig(url: 'https://example.test'),
          ),
        ]),
      );
      final catalog = AgentToolCatalog(runtime: runtime, builtins: () => []);
      catalog.declarationErrors['mcp__notes__search_00'] = 'unsupported schema';
      final first = await catalog.listTools(mcpServer: 'notes');
      expect(first['truncated'], isTrue);
      expect(
        (first['tools'] as List).first['declaration_error'],
        'unsupported schema',
      );
      final handler = McpRunCommandHandler(catalog);
      final found = <String>[];
      var page = await handler.execute('list', {'server': 'notes'}, null);
      expect(page['entries'], first['tools']);
      while (true) {
        expect(page['complete'], isTrue);
        expect(page['pending_servers'], isEmpty);
        expect(page['failed_servers'], isEmpty);
        expect(page.keys, isNot(anyElement(matches('[A-Z]'))));
        expect(page, isNot(contains('tools')));
        final items = page['entries'] as List;
        expect(items, isNotEmpty);
        found.addAll(items.map((t) => t['name'] as String));
        if (page['truncated'] != true) {
          expect(page.containsKey('next_cursor'), isFalse);
          break;
        }
        expect(page['next_cursor'], found.length.toString());
        page = await handler.execute('list', {
          'server': 'notes',
          'cursor': page['next_cursor'],
        }, null);
      }
      expect(found, [for (final name in names) 'mcp__notes__$name']);
      final search = await catalog.searchTool(
        'search',
        source: 'mcp',
        limit: 1,
      );
      expect(search['truncated'], isTrue);
      expect(search.containsKey('next_cursor'), isFalse);
      expect(jsonDecode(jsonEncode(search)), search);
    },
  );

  test('names are sanitized and only hashed when too long', () {
    final valid = RegExp(r'^[a-zA-Z0-9_]+$');
    expect(mcpToolName('notes', 'search'), 'mcp__notes__search');
    expect(mcpToolName('my-notes', 'get-issue'), 'mcp__my_notes__get_issue');
    final long = mcpToolName('a' * 100, 'b' * 100);
    expect(long.length, 64);
    expect(valid.hasMatch(long), true);
    expect(valid.hasMatch(mcpToolName('资料', '搜索')), true);
  });
  test('tools whose sanitized names collide all get distinct hashes', () async {
    final tools = {
      'notes': ['a-b', 'a_b', 'search'],
      'a': ['b__c'],
      'a__b': ['c'],
    };
    final runtime = McpRuntime(
      connect: (config) async => _ToolsConnection(tools[config.name]!),
    );
    addTearDown(runtime.close);
    await runtime.configure(
      McpSettings([
        for (final name in tools.keys)
          McpServerConfig(
            name: name,
            enabled: true,
            connection: McpHttpConfig(url: 'https://example.test/$name'),
          ),
      ]),
    );
    await runtime.startEnabled();
    final names = runtime.tools.keys.toSet();
    expect(names, hasLength(5));
    expect(names, contains('mcp__notes__search'));
    expect(names, isNot(contains('mcp__notes__a_b')));
    expect(names, isNot(contains('mcp__a__b__c')));
    expect(names.where((n) => n.startsWith('mcp__notes__a_b_')), hasLength(2));
    expect(names.where((n) => n.startsWith('mcp__a__b__c_')), hasLength(2));
    for (final entry in runtime.tools.entries) {
      expect(entry.value.name, entry.key);
    }
  });
  test(
    'partial directory is explicit and only configured summaries enter prompt',
    () async {
      final runtime = McpRuntime(connect: (_) async => FakeConnection());
      addTearDown(runtime.close);
      await runtime.configure(
        McpSettings([
          McpServerConfig(
            name: 'notes',
            enabled: true,
            description: '搜索笔记',
            connection: McpHttpConfig(
              url: 'https://example.test',
              bearerToken: 'private-token',
            ),
          ),
          McpServerConfig(
            name: 'slow',
            enabled: true,
            connection: McpHttpConfig(url: 'https://example.test'),
          ),
        ]),
      );
      await runtime.ensureReady('notes');
      final catalog = AgentToolCatalog(runtime: runtime, builtins: () => []);
      final before = catalog.summaryPrompt();
      final found = await catalog.searchTool('笔记');
      expect(found['complete'], false);
      expect((found['tools'] as List).single['name'], 'mcp__notes__search');
      expect(found['pending_servers'], [
        {'name': 'slow', 'status': 'disconnected'},
      ]);
      expect(catalog.summaryPrompt(), before);
      expect(before, isNot(contains('private-token')));
      expect(before, isNot(contains('https://')));
      await expectLater(catalog.listTools(mcpServer: ''), throwsArgumentError);
      await expectLater(
        catalog.searchTool('notes', source: 'builtin', mcpServer: 'notes'),
        throwsArgumentError,
      );
    },
  );
}

const _searchOutputSchema = <String, dynamic>{
  'type': 'object',
  r'$defs': {
    'hit': {'type': 'string'},
  },
  'properties': {
    'results': {
      'type': 'array',
      'items': {r'$ref': r'#/$defs/hit'},
    },
  },
  'required': ['results'],
};

class _SearchConnection extends FakeConnection {
  @override
  Future<List<Map<String, dynamic>>> listTools() async => [
    {
      'name': 'search',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'searchTerm': {'type': 'string'},
        },
      },
      'annotations': {'readOnlyHint': true},
      'outputSchema': _searchOutputSchema,
    },
  ];

  @override
  Future<Map<String, dynamic>> callTool(
    String name,
    Map<String, dynamic> arguments, {
    sdk.AbortSignal? signal,
    void Function(sdk.Progress)? onProgress,
  }) async => {
    'content': [
      {'type': 'text', 'text': '{"results":["found"]}'},
    ],
    'structuredContent': {
      'results': ['found'],
    },
  };
}

class _ToolsConnection extends FakeConnection {
  _ToolsConnection(this.names);
  final List<String> names;
  @override
  Future<List<Map<String, dynamic>>> listTools() async => [
    for (final name in names)
      {
        'name': name,
        'inputSchema': {'type': 'object'},
      },
  ];
}
