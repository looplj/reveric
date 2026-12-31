// 职责: 在独立测试目录验证 Run stagings 通过内置 Bob 建模、回传预览、入场和修订。
// 关联文件:
//   lib/shared/services/ai/stagings_run_command_handler.dart
//   lib/shared/services/director/model_build_orchestrator.dart
//   lib/shared/services/director/renderer.dart
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/services/ai/codemode/orchestrator.dart';
import 'package:reveric/shared/services/ai/codemode/scheduler.dart';
import 'package:reveric/shared/services/ai/tools.dart';
import 'package:reveric/shared/services/ai/tool_operations.dart';
import 'package:reveric/shared/services/ai/media/production.dart';
import 'package:reveric/shared/services/ai/files/session_files.dart';
import 'package:reveric/shared/services/director/bob_runner.dart';
import 'package:reveric/shared/services/director/prop_library.dart';
import 'package:reveric/shared/services/novel_content.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/working_overlay.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import '../test/helpers/novel_write_fixture.dart';

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final Directory root;
  @override
  Future<String?> getApplicationSupportPath() async => root.path;
  @override
  Future<String?> getTemporaryPath() async => root.path;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  if (!const BobRunner().supported) {
    return;
  }
  testWidgets('Run stagings keeps placed model after a source revision', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('director_tool_');
      final paths = PathProviderPlatform.instance;
      PathProviderPlatform.instance = _Paths(dir);
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final content = NovelContentService(db);
      final overlay = WorkingOverlayService(
        db,
        content,
        novelWriteService: buildNovelWriteService(app),
        readNovel: app.novelDao.get,
      );
      final ops = ToolOperationManager(
        ownerSessionId: 'session',
        registry: ToolOperationRegistry(),
        gate: () => throw StateError('Unexpected approval'),
        onChanged: (_) {},
        onRecord: (_) {},
      );
      final tools = AiToolManager(
        content,
        workingOverlayService: overlay,
        operationHost: ToolOperationHost(ops),
        sessionId: 'session',
        workId: 'testwork',
        contentKind: 'screenplay',
        supportsImageInput: true,
      )..registerAllTools();
      Future<Map<String, dynamic>> run(
        String op, [
        Map<String, dynamic> options = const {},
      ]) async {
        final data = await tools.executeTool(
          name: 'Run',
          input: {'command': 'stagings', 'subcommand': op, 'options': options},
          context: ToolExecutionContext(
            sessionId: 'session',
            sourceTurnId: 'turn',
          ),
        );
        expect(data['ok'], true, reason: jsonEncode(data));
        return data;
      }

      try {
        await RevericPaths.initialize();
        expect(RevericPaths.supportRoot, dir.path);
        await ScreenplayService(db).createInitialStructure();
        expect(
          (await run('model-spec', {'topic': 'sculta'}))['spec'],
          contains('gear('),
        );
        final drop = await run('model-spec', {'topic': 'drop'});
        expect(drop['engine_version'], BobRunner.version);
        expect(drop['spec'], contains('drop('));
        expect(drop['spec'], isNot(contains('gear(')));
        const source =
            'wheel = gear(24,module=0.06,h=0.15,bore=0.18) | mat("brass")\n';
        final before = DirectorPropLibrary.generatedRevision.value;
        final model = await run('model-build', {
          'name': '黄铜齿轮',
          'source': source,
        });
        expect(DirectorPropLibrary.generatedRevision.value, before + 1);
        final files = SessionFiles(novelId: 'testwork');
        final preview = await files.resolve(model['snapshot_path'] as String);
        expect((await preview.readAsBytes()).take(8), [
          137,
          80,
          78,
          71,
          13,
          10,
          26,
          10,
        ]);
        expect((await run('model-list'))['entries'], hasLength(1));
        final id = (await run('create', {'title': '齿轮'}))['id'];
        await run('apply', {
          'staging_id': id,
          'edits': [
            {
              'op': 'create',
              'collection': 'objects',
              'data': {
                'kind': 'prop',
                'name': model['name'],
                'geometry_key': model['geometry_key'],
                'local_size_m': model['local_size_m'],
                'position': [0, 0, 0],
                'rotation': [0, 0, 0, 1],
                'scale': [1, 1, 1],
                'color': '#FFFFFF',
                'pose': 'none',
                'visible': true,
              },
            },
          ],
        });
        final edited = await run('model-build', {
          'name': '新齿轮',
          'source': source.replaceFirst('24', '28'),
          'model_id': model['model_id'],
          'expected_revision': 1,
          'preview': false,
        });
        expect(edited['revision'], 2);
        expect(edited['geometry_key'], isNot(model['geometry_key']));
        expect(
          (await run('model-read', {
            'model_id': model['model_id'],
            'revision': 1,
          }))['source'],
          source,
        );
        final scene = await run('read', {'staging_id': id, 'view': 'full'});
        expect(
          scene['document']['objects'].single['geometry_key'],
          model['geometry_key'],
        );
        final frames = await run('frames', {
          'staging_id': id,
          'frames': [0],
        });
        final image = await files.resolve(frames['snapshot_path'] as String);
        expect(await image.length(), greaterThan(500));
        // 与直接调用共用同一个视觉会话，脚本默认不生成图片，显式请求只返回路径。
        final scheduler = CodemodeScheduler(maxActive: 1);
        try {
          final batch = await CodemodeOrchestrator().execute(
            input: {
              'code': '''
const src = `shaft = cyl(0.4,3,z0=0) | mat("steel")
bands = join([torus(0.42,0.03) | move(0,0,z) for z in (1,2)]) | mat("neon", emissive=(0.35,0.8,1.0), emission=2.0)`;
const build = options => tools.Run({command:'stagings', subcommand:'model-build', options});
const first = await build({name:'Pillar', source:src});
const second = await build({name:'Ring', source:'ring = torus(1,0.1)',preview:true});
return {first,second};
''',
            },
            context: ToolExecutionContext(
              sessionId: 'session',
              sourceSessionId: 'session',
              sourceTurnId: 'batch',
            ),
            parentToolCallId: 'batch-build',
            tools: tools,
            runTool: (call, ctx) => tools.executeTool(
              name: call.toolName,
              input: call.arguments,
              callId: call.callId,
              context: ctx,
            ),
            onRecord: (_) {},
            scheduler: scheduler,
            isAllowed: () => true,
            allowedToolNames: tools.allToolNames,
          );
          expect(batch['ok'], isTrue, reason: jsonEncode(batch));
          expect(batch['completed_operations'], hasLength(2));
          final first = batch['return_value']['first'] as Map;
          final second = batch['return_value']['second'] as Map;
          expect(first['diagnostics']['parts']['bands']['material'], 'neon');
          expect(first['geometry_key'], startsWith('prop.local.'));
          expect(first.containsKey('file_path'), isFalse);
          expect(second.containsKey('content'), isFalse);
          expect(second.containsKey('content_format'), isFalse);
          expect(second['file_path'], startsWith('sessions/session/'));
          expect(
            await (await files.resolve(
              second['snapshot_path'] as String,
            )).length(),
            greaterThan(500),
          );
          expect((await run('model-list'))['entries'], hasLength(3));
        } finally {
          scheduler.dispose();
        }
        // 即使从动画复制了帧数，导入的静态道具也应在地面上，而非悬在初始高度。
        const falling = '''
render(frames=20, fps=10)
brick = box(0.2) | move(0,0,1)
drop("brick")
''';
        final brick = await run('model-build', {
          'name': '落地砖块',
          'source': falling,
          'preview': false,
        });
        expect(brick['geometry_key'], startsWith('prop.local.'));
        final bounds = brick['diagnostics']['parts']['brick']['bbox_min'];
        expect(bounds[2], closeTo(0, .01));
        expect(
          (await run('model-read', {'model_id': brick['model_id']}))['source'],
          falling,
        );
      } finally {
        tools.dispose();
        ops.dispose();
        await db.close();
        await app.close();
        PathProviderPlatform.instance = paths;
        await dir.delete(recursive: true);
      }
    });
  }, timeout: const Timeout(Duration(seconds: 150)));
}
