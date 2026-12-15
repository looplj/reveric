// 职责: 验证 MCP 的后台任务、作品借用、作品隔离与关闭顺序。
// 关联文件:
//   lib/shared/services/mcp_server/run.dart
//   lib/shared/services/mcp_server/run_bindings.dart
//   lib/shared/services/mcp_server/work_access.dart
//   lib/shared/services/ai/tool_operations.dart
import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/tool_permission.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/services/ai/media/production.dart';
import 'package:reveric/shared/services/ai/tool_operations.dart';
import 'package:reveric/shared/services/ai/tools.dart';
import 'package:reveric/shared/services/mcp_server/run.dart';
import 'package:reveric/shared/services/mcp_server/run_bindings.dart';
import 'package:reveric/shared/services/mcp_server/work_access.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

import '../../../helpers/novel_write_fixture.dart';

// 仅替换媒体执行，沿用 Run 的解析、任务状态、数据库连接和取消链路。
class _Bindings extends McpRunBindings {
  _Bindings(super.container, super.access);

  final started = Completer<void>();
  final cancelled = Completer<void>();
  final finish = Completer<void>();
  bool readDuringCleanup = false;

  @override
  Future<ProductionToolHost> production(CrossWorkLease lease) async =>
      _Production(lease, this);
}

class _Production implements ProductionToolHost {
  _Production(this.lease, this.bindings);

  final CrossWorkLease lease;
  final _Bindings bindings;

  @override
  Future<Map<String, dynamic>> run(
    RunCommandSpec spec,
    Map<String, dynamic> options,
    ToolExecutionContext context,
    ToolOperationManager operations,
    String callId,
  ) => operations.start(
    context: context,
    callId: callId,
    workId: lease.workId,
    kind: spec.operation,
    targetPath: '/clips/test',
    toolName: runToolName,
    background: true,
    verifyTarget: () async {},
    execute: (operation) async {
      operation.report(progress: {'stage': 'generating'});
      operation.cancellation.onCancel(bindings.cancelled.complete);
      bindings.started.complete();
      await bindings.finish.future;
      await lease.service.database.customSelect('SELECT 1').getSingle();
      bindings.readDuringCleanup = true;
      operation.checkCancelled();
      return {'ok': true, 'asset_id': 'generated'};
    },
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late McpRun run;
  late McpWorkAccess access;
  late _Bindings bindings;
  late String work;
  late String otherWork;
  late String path;
  var sequence = 0;
  const submission = {
    'command': 'production',
    'subcommand': 'generate-image',
    'options': {'clip_id': 'test'},
  };

  setUp(() async {
    final root = await Directory.systemTemp.createTemp('reveric_mcp_run_');
    addTearDown(() => root.delete(recursive: true));
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await RevericPaths.initialize();
    final app = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(app.close);
    final container = ProviderContainer(
      overrides: [appDatabaseProvider.overrideWithValue(app)],
    );
    addTearDown(container.dispose);
    final writer = buildNovelWriteService(app);
    work = await writer.createNovel(title: 'Work', description: '');
    otherWork = await writer.createNovel(title: 'Other', description: '');
    path = (await app.novelDao.get(work))!.contentDatabasePath!;
    access = McpWorkAccess(
      database: app,
      novelWriteService: writer,
      mediaLibrary: () => throw UnimplementedError(),
    );
    bindings = _Bindings(container, access);
    run = McpRun(access, bindings);
    addTearDown(() async {
      if (!bindings.finish.isCompleted) {
        bindings.finish.complete();
      }
      await run.close();
    });
  });

  Future<Map<String, dynamic>> call(
    Map<String, dynamic> input, {
    String? workId,
    AgentCancellationToken? token,
  }) => run.execute(
    input,
    workId: workId ?? work,
    callId: 'call_${++sequence}',
    cancellation: token ?? AgentCancellationController().token,
  );

  Map<String, dynamic> operation(String action, String id) => {
    'command': 'operations',
    'subcommand': action,
    'options': {'run_id': id},
  };

  test('only the target work can inspect or cancel a run', () async {
    final receipt = await call(submission);
    expect(receipt['background'], true, reason: '$receipt');
    final id = receipt['run_id'] as String;
    await bindings.started.future;
    final read = operation('read', id);
    expect((await call(read))['progress'], {'stage': 'generating'});
    for (final input in [read, operation('cancel', id)]) {
      expect((await call(input, workId: otherWork))['error_code'], 'not_found');
    }
    await access.whileWorkClosed(otherWork, () async {});
    expect(bindings.cancelled.isCompleted, false);
    bindings.finish.complete();
    final done = await call(operation('wait', id));
    expect(done['status'], 'completed', reason: '$done');
    expect(done['result'], containsPair('asset_id', 'generated'));
    expect(bindings.readDuringCleanup, true);
  });

  test('explicit cancellation can be awaited on a later call', () async {
    final id = (await call(submission))['run_id'] as String;
    await bindings.started.future;
    expect((await call(operation('cancel', id)))['accepted'], true);
    await bindings.cancelled.future;
    bindings.finish.complete();
    expect((await call(operation('wait', id)))['status'], 'cancelled');
  });

  for (final scope in ['application', 'work']) {
    test(
      'closing the $scope cancels and drains before releasing the work',
      () async {
        await call(submission);
        await bindings.started.future;
        expect(NovelContentDatabase.isCachedForTesting(path), true);
        var drained = false;
        final pending = switch (scope) {
          'application' => run.close(),
          _ => access.whileWorkClosed(work, () async {
            expect(NovelContentDatabase.isCachedForTesting(path), false);
          }),
        };
        final closing = pending.then((_) => drained = true);
        await bindings.cancelled.future;
        expect(drained, false);
        expect((await call({'command': 'help'}))['ok'], false);
        bindings.finish.complete();
        await closing;
        expect(bindings.readDuringCleanup, true);
        expect(NovelContentDatabase.isCachedForTesting(path), false);
      },
    );
  }

  test(
    'cancelling an individual request leaves the background run available',
    () async {
      final request = AgentCancellationController();
      final receipt = await call(submission, token: request.token);
      final id = receipt['run_id'] as String;
      request.cancel();
      await bindings.started.future;
      final waiter = AgentCancellationController();
      final waiting = call(operation('wait', id), token: waiter.token);
      waiter.cancel();
      expect((await waiting)['cancelled'], isTrue);
      expect(bindings.cancelled.isCompleted, isFalse);
      bindings.finish.complete();
      final done = await call(operation('wait', id));
      expect(done['status'], 'completed');
      final read = await call(operation('read', id));
      expect(read['result'], done['result']);
    },
  );
}
