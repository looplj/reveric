// 职责: 验证本地 MCP 服务的 HTTP 契约、作品写入历史与关闭边界。
// 关联文件:
//   lib/shared/services/mcp_server/server_service.dart
//   lib/shared/services/mcp_server/work_access.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart' as sdk;
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/agent_skill.dart';
import 'package:reveric/shared/models/agent_skill_reference.dart';
import 'package:reveric/shared/models/mcp_server/config.dart';
import 'package:reveric/shared/models/mcp_server/runtime_state.dart';
import 'package:reveric/shared/services/mcp_server/server_service.dart';
import "package:reveric/shared/services/ai/tools.dart"
    show CrossWorkAccessException, SkillLoaderCallback;
import 'package:reveric/shared/services/mcp_server/work_access.dart';
import 'package:reveric/shared/services/novel_write.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/working_overlay.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import '../../../helpers/novel_write_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  late AppDatabase app;
  late NovelWriteService novelWriteService;
  late McpWorkAccess workAccess;
  late McpServerService server;
  late HttpClient http;
  late SkillLoaderCallback loadSkill;

  setUp(() async {
    final previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousHttpOverrides);
    temporary = await Directory.systemTemp.createTemp('reveric_mcp_server_');
    addTearDown(() => temporary.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => temporary.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await RevericPaths.initialize();

    app = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(app.close);
    novelWriteService = buildNovelWriteService(app);
    workAccess = McpWorkAccess(
      database: app,
      novelWriteService: novelWriteService,
      mediaLibrary: () =>
          MediaLibraryService(app, MediaService(FfmpegRunner()), temporary),
    );
    loadSkill = (name) async => name == 'continuity'
        ? const AgentSkillLoadResult(
            instructions: 'Check the timeline.',
            references: [
              AgentSkillReferenceFile(
                path: 'references/timeline.md',
                content: 'Track character ages.',
              ),
            ],
          )
        : null;
    server = McpServerService(
      workAccess: workAccess,
      novelWriteService: novelWriteService,
      skillLoader: (name) => loadSkill(name),
      availableSkills: () => const [
        AgentSkillSummary(
          name: 'continuity',
          description: 'Check the timeline.',
        ),
      ],
    );
    addTearDown(server.close);
    http = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => http.close(force: true));
  });

  Future<Uri> start({
    bool allowLanAccess = false,
    McpServerAuthorization authorization = const McpServerAuthorization(),
  }) async {
    final port = await _freePort();
    await server.configure(
      McpServerSettings(
        enabled: true,
        port: port,
        allowLanAccess: allowLanAccess,
        authorization: authorization,
      ),
    );
    expect(
      server.state.status,
      McpServerStatus.running,
      reason: server.state.errorMessage,
    );
    return Uri.parse(server.state.endpointUrl!);
  }

  test('settings decode with loopback defaults and reject malformed data', () {
    for (final raw in [
      null,
      'invalid JSON',
      '{"enabled":true,"port":19527,"allowLanAccess":7}',
      '{"enabled":true,"port":1023}',
      '{"enabled":true,"port":65536}',
      '{"enabled":true,"port":19527,"authorization":{"enabled":true,"type":"api_key"}}',
      '{"enabled":true,"port":19527,"authorization":{"enabled":true,"type":"unknown","apiKey":"key"}}',
    ]) {
      final settings = McpServerSettings.decode(raw);
      expect(settings.enabled, isFalse);
      expect(settings.port, 19527);
      expect(settings.allowLanAccess, isFalse);
    }
    final settings = McpServerSettings.decode('{"enabled":true,"port":19530}');
    expect(settings.enabled, isTrue);
    expect(settings.port, 19530);
    expect(settings.allowLanAccess, isFalse);
    expect(settings.authorization.enabled, isFalse);
    expect(
      McpServerSettings.decode(settings.encode()).encode(),
      settings.encode(),
    );
  });

  test(
    'checks API keys on every request and closes sessions on revocation',
    () async {
      const initialKey = 'rv_mcp_first_key';
      const nextKey = 'rv_mcp_other_key';
      final url = await start(
        authorization: const McpServerAuthorization(
          enabled: true,
          apiKey: initialKey,
        ),
      );
      final anonymous = _Connection(http, url);
      final queryUrl = url.replace(queryParameters: {'api_key': initialKey});
      final query = _Connection(http, queryUrl);
      final header = _Connection(
        http,
        url.replace(queryParameters: {'api_key': 'ignored'}),
        requestHeaders: {'Authorization': 'Bearer $initialKey'},
      );
      await query.initialize();
      await header.initialize();
      final sseRequest = await http.getUrl(url);
      sseRequest.headers.set('Accept', 'text/event-stream');
      sseRequest.headers.set('Authorization', 'Bearer $initialKey');
      sseRequest.headers.set('MCP-Protocol-Version', _Connection._protocol);
      sseRequest.headers.set('MCP-Session-Id', header._sessionId!);
      final sseResponseFuture = sseRequest.close();

      expect(
        (await query.call('Read', {'path': '/works'}))['entries'],
        isEmpty,
      );
      expect(
        (await header.call('Read', {'path': '/works'}))['entries'],
        isEmpty,
      );

      expect(
        (await anonymous.request('POST')).statusCode,
        HttpStatus.forbidden,
      );
      expect(
        (await query.request(
          'POST',
          headers: {'Authorization': 'Bearer $nextKey'},
        )).statusCode,
        HttpStatus.forbidden,
      );
      final duplicateQuery = _Connection(
        http,
        url.replace(
          queryParameters: {
            'api_key': [initialKey, initialKey],
          },
        ),
      );
      expect(
        (await duplicateQuery.request('POST')).statusCode,
        HttpStatus.forbidden,
      );

      // Re-applying unchanged settings keeps active sessions intact.
      await server.configure(
        McpServerSettings(
          enabled: true,
          port: url.port,
          authorization: const McpServerAuthorization(
            enabled: true,
            apiKey: initialKey,
          ),
        ),
      );
      expect(server.state.activeSessionCount, 2);

      // Rotating the API key closes active sessions and open SSE streams.
      await server.configure(
        McpServerSettings(
          enabled: true,
          port: url.port,
          authorization: const McpServerAuthorization(
            enabled: true,
            apiKey: nextKey,
          ),
        ),
      );
      final sseResponse = await sseResponseFuture.timeout(
        const Duration(seconds: 5),
      );
      expect(sseResponse.statusCode, HttpStatus.ok);
      await sseResponse.drain<void>().timeout(const Duration(seconds: 5));
      expect(server.state.activeSessionCount, 0);
      expect((await query.request('POST')).statusCode, HttpStatus.forbidden);
      expect((await header.request('POST')).statusCode, HttpStatus.forbidden);
      final rotatedClient = _Connection(
        http,
        url,
        requestHeaders: {'Authorization': 'Bearer $nextKey'},
      );
      expect(
        (await rotatedClient.initialize())['serverInfo'],
        containsPair('name', 'reveric'),
      );
      expect(server.state.activeSessionCount, 1);

      // Disabling auth preserves authenticated sessions, while revoked sessions
      // remain closed and cannot be resumed with their old session ID.
      await server.configure(
        McpServerSettings(
          enabled: true,
          port: url.port,
          authorization: const McpServerAuthorization(apiKey: nextKey),
        ),
      );
      expect(server.state.activeSessionCount, 1);
      final revokedResume = await query.request(
        'POST',
        body: {
          'jsonrpc': '2.0',
          'id': 99,
          'method': 'tools/list',
          'params': const <String, Object?>{},
        },
      );
      expect(revokedResume.statusCode, HttpStatus.notFound);
      await anonymous.initialize();
      expect(server.state.activeSessionCount, 2);

      // Enabling auth closes existing unauthenticated sessions.
      await server.configure(
        McpServerSettings(
          enabled: true,
          port: url.port,
          authorization: const McpServerAuthorization(
            enabled: true,
            apiKey: nextKey,
          ),
        ),
      );
      expect(server.state.activeSessionCount, 0);
      expect(
        (await anonymous.request('POST')).statusCode,
        HttpStatus.forbidden,
      );
    },
  );

  test('initialize, list annotated tools and call tools', () async {
    final connection = _Connection(http, await start());
    await connection.initialize();
    expect(server.state.activeSessionCount, 1);
    final listing = await connection.rpc('tools/list');
    final tools = (listing['tools'] as List).cast<Map<String, dynamic>>();
    const readOnly = {
      'readOnlyHint': true,
      'destructiveHint': false,
      'idempotentHint': true,
      'openWorldHint': false,
    };
    const write = {
      'readOnlyHint': false,
      'destructiveHint': false,
      'idempotentHint': false,
      'openWorldHint': false,
    };
    expect(
      {for (final tool in tools) tool['name']: tool['annotations']},
      {
        for (final name in [
          'Read',
          'Glob',
          'Grep',
          'GraphSearch',
          'AgentSkill',
        ])
          name: readOnly,
        for (final name in ['Create', 'Edit', 'Replace']) name: write,
        'Write': {...write, 'idempotentHint': true},
        'Remove': {...write, 'destructiveHint': true, 'idempotentHint': true},
      },
    );
    expect(
      (await connection.call('Read', {'path': '/works'}))['entries'],
      isEmpty,
    );
    expect((await connection.call('Read', {'path': '/_schema'}))['ok'], isTrue);
    final skillResult = await connection.call('AgentSkill', {
      'name': 'continuity',
    });
    expect(skillResult['content'], contains('Check the timeline.'));
    expect(skillResult['content'], isNot(contains('references/timeline.md')));
    expect(
      (await connection.call('AgentSkill', {
        'name': 'continuity',
        'path': 'references/timeline.md',
      }))['content'],
      'Track character ages.',
    );
    expect(
      (await connection.call('Read', {
        'path': 'chapters',
      }, isError: true))['error_code'],
      'work_id_required',
    );
    final response = await connection.request('DELETE');
    expect(response.statusCode, HttpStatus.ok);
    expect(server.state.activeSessionCount, 0);
  });

  test(
    'work writes share the open database and isolate each history commit',
    () async {
      final connection = _Connection(http, await start());
      await connection.initialize();
      final work = await connection.call('Create', {
        'path': '/works',
        'fields': {'title': 'MCP test work', 'content_kind': 'novel'},
      });
      final workId = work['id'] as String;
      final workPath = work['path'] as String;
      final novel = (await app.novelDao.get(workId))!;
      final openDatabase = NovelContentDatabase(novel.contentDatabasePath!);
      addTearDown(openDatabase.close);
      final content = NovelContentService(openDatabase).forNovel(workId);
      final overlay = WorkingOverlayService(
        openDatabase,
        content,
        novelWriteService: novelWriteService,
        readNovel: app.novelDao.get,
      ).forNovel(workId);

      final borrowed = await workAccess.acquire(workId);
      expect(borrowed.service.database, same(openDatabase));
      await borrowed.release();

      final ids = <String>[];
      for (final name in ['First chapter', 'Second chapter']) {
        final id = await content.createChapter(
          siblingOrder: ids.length + 1,
          title: name,
        );
        ids.add(id);
        await content.updateChapterContent(
          chapterId: id,
          title: name,
          outline: '',
          content: 'Before editing.',
        );
      }
      final results = await Future.wait([
        for (final id in ids)
          connection.call('Edit', {
            'path': '$workPath/chapters/$id/content',
            'old_text': 'Before editing.',
            'new_text': 'After editing.',
          }),
      ]);
      expect(results.map((result) => result['work_id']), everyElement(workId));
      final editCommits = (await overlay.getChangeCommits())
          .where((commit) => commit.source == 'ai')
          .toList();
      expect(editCommits, hasLength(2));
      for (final commit in editCommits) {
        expect(
          await overlay.getChangeCommitItemsForCommit(commit.id),
          hasLength(1),
        );
        await overlay.rollbackCommit(commitId: commit.id);
      }
      final chapterPath = '$workPath/chapters/${ids.first}';
      expect(
        (await content.getChapterById(ids.first))?.content,
        'Before editing.',
      );
      expect(
        (await connection.call('Read', {
          'path': '$chapterPath/content',
        }))['value'],
        'Before editing.',
      );
      await connection.call('Write', {
        'path': workPath,
        'fields': {'title': 'Renamed work'},
      });
      expect((await app.novelDao.get(workId))?.title, 'Renamed work');
      final removed = await connection.call('Remove', {'path': chapterPath});
      expect(removed['removed'], isTrue);
      expect(await content.getChapterById(ids.first), isNull);
      final stored = await (openDatabase.select(
        openDatabase.chapters,
      )..where((row) => row.id.equals(ids.first))).getSingleOrNull();
      expect(stored, isNull);
      expect(await content.getChapterById(ids.last), isNotNull);
    },
  );

  test(
    'canvas writes use the target database and retain media permissions',
    () async {
      final connection = _Connection(http, await start());
      await connection.initialize();
      final work = await connection.call('Create', {
        'path': '/works',
        'fields': {'title': 'MCP test canvas', 'content_kind': 'canvas'},
      });
      final novel = (await app.novelDao.get(work['id'] as String))!;
      final openDatabase = NovelContentDatabase(novel.contentDatabasePath!);
      addTearDown(openDatabase.close);
      final nodesPath = '${work['path']}/production/canvas/nodes';

      final text = await connection.call('Create', {
        'path': nodesPath,
        'fields': {'type': 'text', 'title': 'Notes', 'content': 'Before'},
      });
      final editing = await connection.call('Create', {
        'path': nodesPath,
        'fields': {'type': 'editing', 'title': 'Sequence'},
      });
      final textId = text['id'] as String;
      final editingId = editing['id'] as String;
      expect(
        (await openDatabase.canvasDao.getNodeById(editingId))?.editingId,
        isNotEmpty,
      );

      final contentPath = '$nodesPath/$textId/content';
      await connection.call('Edit', {
        'path': contentPath,
        'old_text': 'Before',
        'new_text': 'After editing',
      });
      expect(
        (await openDatabase.canvasDao.getNodeById(textId))?.content,
        'After editing',
      );
      await connection.call('Write', {
        'path': contentPath,
        'value': 'After writing',
      });
      expect(
        (await connection.call('Read', {'path': contentPath}))['value'],
        'After writing',
      );
      final media = await connection.call('Create', {
        'path': nodesPath,
        'fields': {'type': 'media', 'path': 'private.mp4'},
      }, isError: true);
      expect(media['error_code'], 'unavailable');
    },
  );

  test(
    'stable SDK clients connect and call without a legacy session',
    () async {
      final client = sdk.McpClient(
        const sdk.Implementation(name: 'sdk-fixture', version: '1.0.0'),
      );
      addTearDown(client.close);
      await client.connect(sdk.StreamableHttpClientTransport(await start()));
      expect(server.state.activeSessionCount, 0);
      final listing = await client.listTools();
      expect(listing.tools.map((tool) => tool.name), contains('Read'));
      final read = await client.callTool(
        sdk.CallToolRequest(name: 'Read', arguments: {'path': '/works'}),
      );
      expect(read.isError, isFalse);
      expect(read.structuredContent?['entries'], isEmpty);
    },
  );

  test(
    'reports occupied ports, validates Host and Origin and clears sessions on rebind',
    () async {
      final occupied = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(occupied.close);
      await server.configure(
        McpServerSettings(enabled: true, port: occupied.port),
      );
      expect(server.state.status, McpServerStatus.error);
      expect(server.state.errorMessage, isNotEmpty);

      final connection = _Connection(http, await start());
      await connection.initialize();
      final blockedHost = await connection.request(
        'POST',
        headers: {'Host': 'unrelated.invalid:${connection.url.port}'},
      );
      expect(blockedHost.statusCode, HttpStatus.forbidden);
      final blockedOrigin = await connection.request(
        'POST',
        headers: {'Origin': 'https://unrelated.invalid'},
      );
      expect(blockedOrigin.statusCode, HttpStatus.forbidden);
      final blockedPort = await connection.request(
        'POST',
        headers: {'Origin': 'http://127.0.0.1:${connection.url.port + 1}'},
      );
      expect(blockedPort.statusCode, HttpStatus.forbidden);

      final ipv4 = await NetworkInterface.list(type: InternetAddressType.IPv4);
      final address = ipv4
          .expand((interface) => interface.addresses)
          .firstOrNull;
      await server.configure(
        McpServerSettings(
          enabled: true,
          port: connection.url.port,
          allowLanAccess: true,
        ),
      );
      expect(server.state.status, McpServerStatus.running);
      expect(server.state.activeSessionCount, 0);
      if (address != null) {
        final lan = _Connection(
          http,
          connection.url.replace(host: address.address),
        );
        await lan.initialize();
        expect(server.state.activeSessionCount, 1);
      }
      await server.configure(
        McpServerSettings(enabled: true, port: connection.url.port),
      );
      expect(server.state.activeSessionCount, 0);
      if (address != null) {
        final lan = _Connection(
          http,
          connection.url.replace(host: address.address),
        );
        await expectLater(lan.request('POST'), throwsA(isA<SocketException>()));
      }
      await server.configure(const McpServerSettings());
      expect(server.state.status, McpServerStatus.stopped);
    },
  );

  test('reconfiguration waits for already accepted requests', () async {
    final connection = _Connection(http, await start());
    await connection.initialize();
    final entered = Completer<void>();
    final release = Completer<void>();
    loadSkill = (_) async {
      entered.complete();
      await release.future;
      return null;
    };
    final request = connection.call('AgentSkill', {'name': 'continuity'});
    final completed = request.then<void>((_) {}, onError: (Object _) {});
    await entered.future.timeout(const Duration(seconds: 5));
    var stopped = false;
    final stop = server
        .configure(const McpServerSettings())
        .then((_) => stopped = true);
    await Future<void>.delayed(Duration.zero);
    expect(stopped, isFalse);
    release.complete();
    await stop;
    await completed;
    expect(server.state.status, McpServerStatus.stopped);
  });

  test('LAN access accepts a hostname and origin from the client', () async {
    final url = await start(allowLanAccess: true);
    final connection = _Connection(http, url);
    final response = await connection.request(
      'OPTIONS',
      headers: {
        'Host': 'reveric.local:${url.port}',
        'Origin': 'http://client.local',
      },
    );
    expect(response.statusCode, HttpStatus.ok);
  });

  test('LAN addresses refresh without closing existing sessions', () async {
    var addresses = ['192.0.2.10'];
    final lanServer = McpServerService(
      workAccess: workAccess,
      novelWriteService: novelWriteService,
      skillLoader: (name) => loadSkill(name),
      availableSkills: () => const [],
      readLanAddresses: () async => addresses,
      lanRefreshInterval: const Duration(milliseconds: 20),
    );
    addTearDown(lanServer.close);
    final port = await _freePort();
    await lanServer.configure(
      McpServerSettings(enabled: true, port: port, allowLanAccess: true),
    );
    final initial = await lanServer.states
        .firstWhere((state) => state.lanAddresses.contains('192.0.2.10'))
        .timeout(const Duration(seconds: 2));
    expect(initial.lanEndpointUrls, ['http://192.0.2.10:$port/mcp']);
    final client = _Connection(http, Uri.parse(initial.endpointUrl!));
    await client.initialize();

    addresses = ['192.0.2.11', '198.51.100.20'];
    final refreshed = await lanServer.states
        .firstWhere((state) => state.lanAddresses.contains('192.0.2.11'))
        .timeout(const Duration(seconds: 2));
    expect(refreshed.lanEndpointUrls, [
      'http://192.0.2.11:$port/mcp',
      'http://198.51.100.20:$port/mcp',
    ]);
    expect(refreshed.activeSessionCount, 1);
    expect((await client.call('Read', {'path': '/works'}))['entries'], isEmpty);

    await lanServer.configure(McpServerSettings(enabled: true, port: port));
    expect(lanServer.state.lanEndpointUrls, isEmpty);
    expect(lanServer.state.activeSessionCount, 0);
  });

  test(
    'work closure waits for borrows and rejects new ones until complete',
    () async {
      final id = await novelWriteService.createNovel(
        title: 'Closing work',
        description: '',
      );
      final novel = (await app.novelDao.get(id))!;
      final lease = await workAccess.acquire(id);
      final closing = Completer<void>();
      final canFinish = Completer<void>();
      final pending = workAccess.whileWorkClosed(id, () async {
        closing.complete();
        await canFinish.future;
      });
      final blocked = throwsA(isA<CrossWorkAccessException>());
      await expectLater(workAccess.acquire(id), blocked);
      expect(closing.isCompleted, isFalse);
      await lease.release();
      await closing.future;
      expect(
        NovelContentDatabase.isCachedForTesting(novel.contentDatabasePath!),
        isFalse,
      );
      await expectLater(workAccess.acquire(id), blocked);
      canFinish.complete();
      await pending;
      await (await workAccess.acquire(id)).release();
    },
  );
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

class _Connection {
  _Connection(this.http, this.url, {this.requestHeaders = const {}});

  final HttpClient http;
  final Uri url;
  final Map<String, String> requestHeaders;
  int _requestId = 0;
  String? _sessionId;

  static const _protocol = '2025-11-25';

  Future<Map<String, dynamic>> initialize() => rpc('initialize', {
    'protocolVersion': _protocol,
    'capabilities': <String, dynamic>{},
    'clientInfo': {'name': 'reveric-test', 'version': '1.0.0'},
  });

  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> args, {
    bool isError = false,
  }) async {
    final result = await rpc('tools/call', {'name': name, 'arguments': args});
    expect(result['isError'] ?? false, isError, reason: '$name: $result');
    return result['structuredContent'] as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> rpc(
    String method, [
    Map<String, dynamic>? params,
  ]) async {
    final response = await request(
      'POST',
      body: {
        'jsonrpc': '2.0',
        'id': ++_requestId,
        'method': method,
        'params': ?params,
      },
    );
    final raw = await utf8.decoder.bind(response).join();
    expect(response.statusCode, HttpStatus.ok, reason: raw);
    _sessionId ??= response.headers.value('mcp-session-id');
    if (method == 'initialize') {
      expect(_sessionId, isNotEmpty);
      final initialized = await request(
        'POST',
        body: {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
      );
      expect(initialized.statusCode, HttpStatus.accepted);
      await initialized.drain<void>();
    }
    final payload = jsonDecode(raw) as Map<String, dynamic>;
    expect(payload['error'], isNull, reason: raw);
    return payload['result'] as Map<String, dynamic>;
  }

  Future<HttpClientResponse> request(
    String method, {
    Map<String, dynamic>? body,
    Map<String, String> headers = const {},
  }) async {
    final request = await http.openUrl(method, url);
    request.headers.set(
      HttpHeaders.acceptHeader,
      'application/json, text/event-stream',
    );
    request.headers.set('MCP-Protocol-Version', _protocol);
    if (_sessionId case final session?) {
      request.headers.set('MCP-Session-Id', session);
    }
    for (final entry in {...requestHeaders, ...headers}.entries) {
      request.headers.set(entry.key, entry.value);
    }
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    if (body == null) {
      await response.drain<void>();
    }
    return response;
  }
}
