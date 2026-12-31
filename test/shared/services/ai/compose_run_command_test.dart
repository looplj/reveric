// 职责: 通过 Run 验证动效脚本增量发布、逐帧校验、诊断与预览时间边界。
// 关联文件:
//   lib/shared/services/ai/compose_run_command_handler.dart
//   lib/shared/services/ai/tools_run.dart
//   lib/shared/services/compose/library.dart
//   lib/shared/services/compose/render_orchestrator.dart

import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:reveric/shared/database/novel_content_database.dart'
    show NovelContentDatabase;
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../../helpers/fjs_library.dart';
import 'package:image/image.dart' as img;
import 'package:reveric/shared/agent/tool_approval.dart';
import 'package:reveric/shared/models/tool_permission.dart';
import 'package:reveric/shared/services/ai/media/production.dart';
import 'package:reveric/shared/services/ai/tool_operations.dart';
import 'package:reveric/shared/services/ai/tools.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/working_overlay.dart';
import '../../../helpers/novel_write_fixture.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/tool_permission_gate.dart';
import 'package:reveric/shared/services/tool_permissions.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

class _ReadRules implements ToolPermissionService {
  bool allow = false;
  final actions = <String>[];

  @override
  Future<EffectiveToolPermission> resolve(
    String action,
    ToolPermissionContext context,
  ) async {
    actions.add(action);
    return EffectiveToolPermission(
      allow ? ToolPermissionDecision.allow : ToolPermissionDecision.deny,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _script = '''
compose({
  config: { width: 320, height: 320, fps: 24, durationFrames: 24 },
  renderFrame(ctx, frame) {
    ctx.clear('#000');
    if (frame === 12) { ctx.drawText('中间', {x: 0, y: 0}); }
  }
});
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await initFjsForTest();
  });

  late AiToolManager tools;
  late _ReadRules rules;
  late ToolOperationManager operations;
  setUp(() async {
    final root = await Directory.systemTemp.createTemp('compose-commands-');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await root.delete(recursive: true);
    });
    await RevericPaths.initialize();
    final registry = ToolOperationRegistry();
    addTearDown(registry.dispose);
    final approvals = AiToolApprovalController();
    addTearDown(approvals.dispose);
    rules = _ReadRules();
    operations = ToolOperationManager(
      ownerSessionId: 'session',
      registry: registry,
      gate: () => ToolPermissionGate(rules, approvals, enabled: true),
      onChanged: (_) {},
      onRecord: (_) {},
    );
    addTearDown(operations.dispose);
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    final app = AppDatabase.forTest(NativeDatabase.memory());
    addTearDown(db.close);
    addTearDown(app.close);
    final content = NovelContentService(db);
    tools = AiToolManager(
      content,
      workingOverlayService: WorkingOverlayService(
        db,
        content,
        novelWriteService: buildNovelWriteService(app),
        readNovel: app.novelDao.get,
      ),
      workId: 'work',
      sessionId: 'session',
      operationHost: ToolOperationHost(operations),
    )..registerAllTools();
    addTearDown(tools.dispose);
  });

  Future<Map<String, dynamic>> run(
    String action,
    Map<String, dynamic> options, {
    bool nested = false,
  }) async {
    final result = await tools.executeTool(
      name: 'Run',
      callId: 'call-$action',
      context: ToolExecutionContext(
        sessionId: 'session',
        sourceTurnId: 'turn',
        parentToolCallId: nested ? 'codemode' : null,
      ),
      input: {'command': 'compose', 'subcommand': action, 'options': options},
    );
    expect(jsonEncode(result), isNotEmpty);
    return result;
  }

  Future<String> save() async {
    final first = await run('write', {'name': '片头', 'source': _script});
    expect(first['ok'], isTrue, reason: first.toString());
    return first['compose_id'] as String;
  }

  test(
    'patch matches a single snapshot, retains old revision and rejects stale writes',
    () async {
      final id = await save();
      final patch = {
        'compose_id': id,
        'expected_revision': 1,
        'edits': [
          {'old_text': '中间', 'new_text': '#000'},
          {'old_text': '#000', 'new_text': '#FFF'},
        ],
      };
      final result = await run('patch', patch, nested: true);
      expect(result['revision'], 2);
      expect(result['name'], '片头');
      expect(result['diagnostics']['validated_frames'], [0, 6, 12, 17, 23]);
      final expected = _script
          .replaceFirst('#000', '#FFF')
          .replaceFirst('中间', '#000');
      expect((await run('read', {'id': id}))['source'], expected);
      expect((await run('read', {'id': id, 'revision': 1}))['source'], _script);
      expect((await run('patch', patch))['error_code'], 'conflict');
      final report = await run('validate', {
        'id': id,
        'all_frames': true,
      }, nested: true);
      expect(report['revision'], 2);
      expect(report['diagnostics']['validated_frame_count'], 24);
      expect(report['diagnostics']['max_frame_ops'], 2);
    },
  );

  test('validate and write return the GLSL stage and user line', () async {
    for (final action in ['validate', 'write']) {
      final result = await run(action, {
        if (action == 'write') 'name': 'test shader',
        'source':
            r"""gpu.fragment({name:'glass', fragment:'vec4 mainImage(vec2 uv){\nreturn vec4(missing);}' });""" +
            _script,
      });
      expect(
        result['error_code'],
        'invalid_argument',
        reason: result.toString(),
      );
      expect(result['details']['compose_code'], 'shader_compile_error');
      expect(result['details']['shader'], 'glass');
      expect(result['details']['stage'], 'fragment');
      expect(result['details']['line'], 2);
    }
    expect((await run('list', {}))['entries'], isEmpty);
  });

  test('failed replacements and invalid scripts publish nothing', () async {
    final id = await save();
    for (final (old, reason) in [
      ('missing', 'not_found'),
      ('320', 'ambiguous'),
      ('间', 'overlap'),
    ]) {
      final failed = await run('patch', {
        'id': id,
        'expected_revision': 1,
        'edits': [
          {'old_text': '中间', 'new_text': '修改'},
          {'old_text': old, 'new_text': ''},
        ],
      });
      expect(failed['ok'], isFalse);
      expect(failed['details']['edit_index'], 1);
      expect(failed['details']['reason'], reason);
    }
    final invalid = await run('patch', {
      'id': id,
      'expected_revision': 1,
      'edits': [
        {'old_text': 'width: 320', 'new_text': 'width: 321'},
      ],
    });
    expect(invalid['details']['compose_code'], 'invalid_script');
    final unchanged = await run('read', {'id': id});
    expect(unchanged['revision'], 1);
    expect(unchanged['source'], _script);
  });

  test(
    'patch counts UTF-8 bytes and reports the original edit index',
    () async {
      final id = await save();
      final comment = '中' * (composeMaxSourceBytes ~/ 3);
      final failed = await run('patch', {
        'id': id,
        'expected_revision': 1,
        'edits': [
          {'old_text': '中间', 'new_text': '片头'},
          {'old_text': 'compose({', 'new_text': '/*$comment*/compose({'},
        ],
      });
      expect(failed['error_code'], 'resource_exhausted');
      expect(failed['details']['compose_code'], 'resource_limit');
      expect(failed['details']['edit_index'], 1);
      expect((await run('read', {'id': id}))['revision'], 1);
    },
  );

  test('patch counts the unchanged tail and allows an exact fit', () async {
    final id = await save();
    final free = composeMaxSourceBytes - utf8.encode(_script).length;
    const marker = 'compose({';
    Future<Map<String, dynamic>> insert(int bytes, {bool shrink = false}) =>
        run('patch', {
          'id': id,
          'expected_revision': 1,
          'edits': [
            {
              'old_text': marker,
              'new_text': marker.padLeft(bytes + marker.length),
            },
            if (shrink) {'old_text': '中间', 'new_text': ''},
          ],
        });
    final failed = await insert(free + 1);
    expect(failed['details']['compose_code'], 'resource_limit');
    expect(failed['details']['edit_index'], 0);
    final reclaimed = utf8.encode('中间').length;
    final over = await insert(free + reclaimed + 1, shrink: true);
    expect(over['details']['compose_code'], 'resource_limit');
    expect(over['details']['edit_index'], 0);
    final saved = await insert(free + reclaimed, shrink: true);
    expect(saved['revision'], 2);
  });

  test('patch charges growth in request order after reductions', () async {
    final id = await save();
    final free = composeMaxSourceBytes - utf8.encode(_script).length;
    final padding = ' ' * (free + 1);
    const marker = 'compose({';
    final failed = await run('patch', {
      'id': id,
      'expected_revision': 1,
      'edits': [
        {'old_text': '#000', 'new_text': '#000$padding'},
        {'old_text': marker, 'new_text': '中文$marker'},
        {'old_text': '中间', 'new_text': ''},
      ],
    });
    expect(failed['details']['compose_code'], 'resource_limit');
    expect(failed['details']['edit_index'], 1);
    expect((await run('read', {'id': id}))['revision'], 1);
  });

  test(
    'validation samples distinct quarter points and respects explicit frames',
    () async {
      for (final (duration, expected) in [
        (1, [0]),
        (2, [0, 1]),
        (3, [0, 1, 2]),
        (4, [0, 1, 2, 3]),
        (5, [0, 1, 2, 3, 4]),
        (24, [0, 6, 12, 17, 23]),
        (101, [0, 25, 50, 75, 100]),
      ]) {
        final result = await run('validate', {
          'source': _script.replaceFirst(
            'durationFrames: 24',
            'durationFrames: $duration',
          ),
        });
        expect(result['diagnostics']['validated_frames'], expected);
        expect(result['diagnostics']['validated_frame_count'], expected.length);
      }
      final report = await run('validate', {
        'source': _script,
        'frames': [18, 3, 18],
      });
      expect(report['diagnostics']['validated_frames'], [18, 3, 18]);
    },
  );

  test('default sampling catches a middle frame before publishing', () async {
    final source = _script.replaceFirst(
      "ctx.drawText('中间', {x: 0, y: 0})",
      "ctx.drawVideo('missing', 0, {dstRect:[0,0,100,100]})",
    );
    final endpoints = await run('validate', {
      'source': source,
      'frames': [0, 23],
    });
    expect(endpoints['ok'], isTrue);
    final failedWrite = await run('write', {'name': '中间帧', 'source': source});
    expect(failedWrite['details']['frame'], 12);
    for (final selection in [
      <String, dynamic>{},
      {
        'frames': [12],
      },
      {'all_frames': true},
    ]) {
      final failed = await run('validate', {'source': source, ...selection});
      expect(failed['ok'], isFalse);
      expect(failed['details']['frame'], 12);
      expect(failed['details']['field'], 'source');
    }
    expect((await run('list', {}))['total'], 0);
  });

  test(
    'metadata honors the desktop file gate and mobile workspace boundary',
    () async {
      final png = img.encodePng(img.Image(width: 8, height: 6));
      final outside = await File(
        '${RevericPaths.supportRoot}/外部.png',
      ).writeAsBytes(png);
      const relative = 'sessions/session/内部.png';
      final inside = File('${RevericPaths.fileWorkspaceRoot}/work/$relative');
      await inside.parent.create(recursive: true);
      await inside.writeAsBytes(png);
      Future<Map<String, dynamic>> probe(String path) => run('validate', {
        'source':
            '''
        compose({
          config: {width:320,height:320,fps:24,durationFrames:8,
            sources:{img: {path: ${jsonEncode(path)}}}},
          renderFrame(ctx) {
            if (ctx.source('img').width !== 8) { throw Error('Incorrect size'); }
          }
        });
      ''',
      });
      expect((await probe(outside.path))['error_code'], 'permission_denied');
      expect(rules.actions, ['files.read']);
      rules.allow = true;
      expect((await probe(outside.path))['ok'], isTrue);
      rules.actions.clear();
      tools.operationHost = ToolOperationHost(
        operations,
        restrictFfmpegToWork: true,
      );
      expect((await probe(outside.path))['error_code'], 'permission_denied');
      expect((await probe(relative))['ok'], isTrue);
      expect((await probe('../outside.png'))['error_code'], 'invalid_argument');
      expect(rules.actions, isEmpty);
    },
  );

  test(
    'compose only exposes exact frames and preview for visual review',
    () async {
      for (final action in ['inspect', 'visualize']) {
        final result = await run(action, {'source': _script});
        expect(result['exit_code'], 127);
      }
      final unsupported = await run('frames', {
        'compose_id': await save(),
        'frames': [0],
      });
      expect(unsupported['error_code'], 'unsupported');
      expect(unsupported['hint'], contains('compose validate'));
      expect(unsupported['hint'], isNot(contains('compose inspect')));
    },
  );

  test('only export accepts a supported video codec', () async {
    final id = await save();
    for (final (action, codec) in [
      ('export', 'av1'),
      ('export', 264),
      ('preview', 'hevc'),
    ]) {
      final result = await run(action, {
        'compose_id': id,
        'video_codec': codec,
      });
      expect(
        result['error_code'],
        'invalid_argument',
        reason: result.toString(),
      );
      expect(result, isNot(contains('run_id')));
    }
  });

  test(
    'invalid ranges and conflicting selectors fail before rendering',
    () async {
      final id = await save();
      for (final options in [
        {'start_sec': -1},
        {'end_sec': 1.5},
        {'start_sec': 0.7, 'end_sec': 0.7},
        {'end_sec': '1'},
      ]) {
        final failed = await run('preview', {'id': id, ...options});
        expect(failed['error_code'], 'invalid_argument');
        expect(failed, isNot(contains('run_id')));
      }
      for (final options in [
        {
          'frames': [0],
          'all_frames': true,
        },
        {
          'frames': [24],
        },
        {'frames': []},
        {'source': _script},
      ]) {
        final failed = await run('validate', {'id': id, ...options});
        expect(failed['error_code'], 'invalid_argument');
      }
    },
  );
}
