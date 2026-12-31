// 职责: 验证剪辑 Agent 写入的脚本引用、参数动画、画面嵌套和跨作品迁移。
// 关联文件:
//   lib/shared/services/editing/compose_bridge.dart
//   lib/shared/services/editing/compose_sources.dart
//   lib/shared/services/editing/script_package.dart
//   lib/shared/services/editing/agent_commands.dart
//   lib/shared/services/editing/timeline_evaluator.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/services/editing/session.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/services/ai/media/audio.dart';
import 'package:reveric/shared/services/compose/draw_list.dart';
import 'package:reveric/shared/services/compose/js_runtime.dart';
import 'package:reveric/shared/services/compose/library.dart';
import 'package:reveric/shared/services/compose/render_orchestrator.dart';
import 'package:reveric/shared/services/editing/agent_commands.dart';
import 'package:reveric/shared/services/editing/compose_sources.dart';
import 'package:reveric/shared/services/editing/compose_bridge.dart';
import 'package:reveric/shared/services/editing/script_package.dart';
import 'package:reveric/shared/services/editing/service.dart';
import 'package:reveric/shared/services/editing/timeline_evaluator.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import '../../../helpers/fjs_library.dart';

class _Projects extends Fake implements EditingService {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initFjsForTest);
  late Directory dir;
  late ComposeLibrary library;
  late NovelContentDatabase db;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('editing_scripts_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => dir.path);
    await RevericPaths.initialize(fileWorkspaceParent: dir.path);
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    addTearDown(db.close);
    library = ComposeLibrary('board', db);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await dir.delete(recursive: true);
  });

  Future<String> publish(
    String role,
    String body, {
    String? id,
    String extra = '',
    String declarations = '',
  }) async {
    final source =
        """
    $declarations
    compose({config:{width:320,height:180,fps:48,durationFrames:48,role:'$role',
      params:{amount:{type:'number',min:0,max:1,default:0.4}},$extra},
      renderFrame(c){$body}});
    """;
    final v = await ComposeRenderOrchestrator().validate(source);
    final record = await library.publish(
      composeId: id,
      expectedRevision: id == null ? null : 1,
      name: role,
      source: source,
      config: v.config,
      diagnostics: v.diagnostics,
    );
    return record['compose_id'] as String;
  }

  test(
    'Agent clip, two effects, parameter keys, custom transition and revision pinning',
    () async {
      final clip = await publish(
        'clip',
        "c.fillRect([0,0,20,20],'#ff0000',{opacity:c.params.amount});",
      );
      final effect = await publish(
        'effect',
        "c.drawInput('input',{opacity:c.params.amount});c.fillRect([0,0,5,5],'#00ff00');",
      );
      final transition = await publish(
        'transition',
        "c.drawInput('from');c.drawInput('to',{opacity:c.progress});",
      );
      final scripts = EditingScripts(library);
      final agent = EditingAgentCommands(
        (_) => throw StateError('Unexpected import'),
        readScript: scripts.read,
      );
      Map<String, dynamic> ref(String id) => {
        'compose_id': id,
        'revision': 'latest',
      };
      final result = await agent.apply(EditingDocument.empty('16:9'), 'Board', [
        for (final (i, id) in ['a', 'b'].indexed)
          {
            'op': 'add_compose',
            'id': id,
            'index': i,
            'track_id': 'V1',
            'compose': ref(clip),
          },
        {
          'op': 'update_clip',
          'clip_id': 'a',
          'fields': {
            'effects': [
              {
                ...ref(effect),
                'keyframes': {
                  'amount': [
                    {'frame': 0, 'value': 0},
                    {'frame': 20, 'value': 1},
                  ],
                },
              },
            ],
          },
        },
        {
          'op': 'set_effect',
          'id': 'range',
          'start_frame': 0,
          'duration_frames': 48,
          'compose': ref(effect),
        },
        {
          'op': 'set_transition',
          'id': 'cross',
          'track_id': 'V1',
          'from_clip_id': 'a',
          'to_clip_id': 'b',
          'time_mode': 'freeze',
          'type': 'compose',
          'duration_frames': 6,
          'compose': ref(transition),
          'easing': 'smooth',
        },
      ]);
      final draft = EditingDocument.fromJson(
        jsonDecode(jsonEncode(result.document.toJson()))
            as Map<String, dynamic>,
      );
      final doc = await draft.pinned(() => library);
      expect(doc.scripts.every((v) => v.$1.revision == 1), isTrue);
      expect(doc.totalFrames, 48);
      await publish('clip', "c.clear('#fff');", id: clip);
      expect((await draft.pinned(() => library)).scripts.first.$1.revision, 2);
      final bridge = await EditingComposeBridge.open(
        doc,
        _Projects(),
        FfmpegRunner(),
        dir,
        MediaCancellation(),
        {},
        scripts: EditingScripts(library),
      );
      try {
        final timeline = EditingTimelineEvaluator(
          doc,
          bridge,
          (_) async => throw StateError('no media'),
        );
        final plan = await timeline.evaluate(10, (_, _) => true);
        expect(plan.ops.where((op) => op['color'] == '#ff0000'), hasLength(1));
        expect(plan.ops.where((op) => op['color'] == '#00ff00'), hasLength(2));
        expect(plan.ops.any((op) => op['opacity'] == .5), isTrue);
        final seam = await timeline.evaluate(22, (_, _) => true);
        expect(seam.ops.where((op) => op['color'] == '#ff0000'), hasLength(2));
        expect(
          seam.ops.any(
            (op) =>
                op['opacity'] is num &&
                ((op['opacity'] as num) - .104).abs() < .000001,
          ),
          isTrue,
        );
        expect(seam.ops.where((op) => op.containsKey('editingInput')), isEmpty);
      } finally {
        await bridge.dispose();
      }
      await expectLater(
        scripts.resolve(
          EditingComposeRef(
            composeId: effect,
            revision: 1,
            params: const {'amount': 2},
          ),
          'effect',
        ),
        throwsA(isA<ComposeException>()),
      );
      await expectLater(
        EditingScripts(
          ComposeLibrary('other', db),
        ).resolve(doc.scripts.first.$1, 'clip'),
        throwsA(isA<ComposeException>()),
      );
    },
  );

  test(
    'dual-input transition expands a clip effect and keeps the exact eased clock',
    () async {
      final app = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(app.close);
      final projects = EditingService(
        db,
        MediaLibraryService(app, MediaService(FfmpegRunner()), dir),
        novelId: 'board',
      );
      await app.assetDao.insertAsset(
        AssetsCompanion.insert(
          id: 'mask',
          type: 'image',
          purpose: 'general',
          novelId: const Value('board'),
          path: const Value('file_workspaces/board/mask.png'),
          content: const Value(ImageAssetContent(mimeType: 'image/png')),
        ),
      );
      final effect = await publish(
        'effect',
        "c.drawShader(fx,{inputs:{base:d=>d.drawInput('input'),mask:d=>d.drawImage('matte')}});",
        extra: "sources:{matte:{asset_id:'mask'}}",
        declarations: """
          const fx=gpu.fragment({name:'matte',inputs:['base','mask'],
            fragment:'vec4 mainImage(vec2 uv){return sampleBase(uv)*sampleMask(uv).r;}'});
        """,
      );
      final transition = await publish(
        'transition',
        "c.drawShader(fx,{inputs:{to:d=>d.drawInput('to'),from:d=>d.drawInput('from')}});",
        declarations: """
          const fx=gpu.fragment({name:'fade',inputs:['from','to'],
            fragment:'vec4 mainImage(vec2 uv){return mix(sampleFrom(uv),sampleTo(uv),progress);}'});
        """,
      );
      final doc = EditingDocument.empty('16:9', fps: 24).copyWith(
        clips: [
          for (final (i, id) in ['left', 'right'].indexed)
            EditingClip(
              id: id,
              trackId: 'V1',
              startFrame: 24 * i,
              durationFrames: 24,
              content: EditingVideoContent(
                source: EditingSource(
                  assetId: id,
                  mediaType: 'image',
                  durationUs: 0,
                ),
              ),
              effects: [
                if (i == 0) EditingComposeRef(composeId: effect, revision: 1),
              ],
            ),
        ],
        transitions: [
          EditingTransition(
            id: 'join',
            trackId: 'V1',
            fromClipId: 'left',
            toClipId: 'right',
            type: 'compose',
            timeMode: 'freeze',
            durationFrames: 6,
            easing: 'smooth',
            compose: EditingComposeRef(composeId: transition, revision: 1),
          ),
        ],
      )..validate();
      final sources = <String, File>{};
      final bridge = await EditingComposeBridge.open(
        doc,
        projects,
        FfmpegRunner(),
        dir,
        MediaCancellation(),
        sources,
      );
      addTearDown(bridge.dispose);
      final timeline = EditingTimelineEvaluator(
        doc,
        bridge,
        (_) async => (320, 180),
      );
      // 第 22 帧位于转场的 1/5 处，缓动后为 .104，舍入到脚本帧会变成 5/47。
      final plan = await timeline.evaluate(22, (_, _) => true);
      final shaders = plan.ops.where((op) => op['op'] == 'drawShader');
      expect(shaders.map((op) => plan.programs[op['program'] as int].name), [
        'fade',
        'matte',
      ]);
      expect(shaders.first['values'][2], closeTo(.104, 1e-10));
      expect(plan.ops.any((op) => op.containsKey('editingInput')), isFalse);
      final mask = '$effect.1/matte';
      expect(sources.keys, [mask]);
      expect(collectFrameMediaRequests([plan]).keys, ['left', mask, 'right']);
      expect(
        [
          for (final op in plan.ops)
            if (const {
              'drawShader',
              'drawImage',
              'nextShaderInput',
              'endShaderInputs',
            }.contains(op['op']))
              op['source'] ?? op['op'],
        ],
        [
          'drawShader',
          'drawShader',
          'left',
          'nextShaderInput',
          mask,
          'endShaderInputs',
          'nextShaderInput',
          'right',
          'endShaderInputs',
        ],
      );
    },
    skip: Platform.isAndroid || Platform.isIOS,
  );

  test('missing script_config fails even with executable source', () async {
    final id = await publish('clip', "c.fillRect([0,0,2,2],'#fff');");
    await db.customStatement(
      "UPDATE video_compositions SET diagnostics = '{}' WHERE id = ?",
      [id],
    );
    await expectLater(
      EditingScripts(
        library,
      ).read(EditingComposeRef(composeId: id, revision: 1)),
      throwsA(
        isA<ComposeException>().having(
          (e) => e.message,
          'message',
          contains('script_config'),
        ),
      ),
    );
  });

  test(
    'missing script assets follow clip and range bindings across edits and undo',
    () async {
      final app = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(app.close);
      final projects = EditingService(
        db,
        MediaLibraryService(app, MediaService(FfmpegRunner()), dir),
        novelId: 'board',
      );
      final id = await publish(
        'effect',
        "c.drawInput('input');",
        extra: "sources:{photo:{asset_id:'missing'}}",
      );
      final fx = EditingComposeRef(composeId: id, revision: 1);
      final doc = EditingDocument.empty('16:9').copyWith(
        clips: [
          EditingClip(
            id: 'title',
            trackId: 'T1',
            startFrame: 0,
            durationFrames: 24,
            content: const EditingTextContent(text: 'title'),
            effects: [fx],
          ),
        ],
        effects: [
          EditingRangeEffect(
            id: 'range',
            startFrame: 0,
            durationFrames: 20,
            compose: fx,
          ),
        ],
      );
      await db.editingDao.create('cut', 'test', doc);
      final session = EditingSession(projects, 'cut');
      addTearDown(session.dispose);
      await session.load();
      expect(session.sourceProblem!.affects(doc.clips.single), isTrue);
      session.commit(doc.copyWith(ratio: '9:16'));
      expect(session.sourceProblem, isNotNull);
      final rangeOnly = doc.copyWith(
        clips: [doc.clips.single.copyWith(effects: const [])],
      );
      session.commit(rangeOnly);
      expect(session.sourceProblem, isNotNull);
      expect(session.sourceProblem!.affects(rangeOnly.clips.single), isFalse);
      session.commit(rangeOnly.copyWith(effects: const []));
      expect(session.sourceProblem, isNull);
      session.undo();
      expect(session.sourceProblem, isNotNull);
      await session.flush();
    },
  );

  test(
    'spring split and trim clamp clip and effect boundaries to the declared range',
    () async {
      final clip = await publish('clip', "c.fillRect([0,0,2,2],'#fff');");
      final fx = await publish('effect', "c.drawInput('input');");
      final scripts = EditingScripts(library);
      final agent = EditingAgentCommands(
        (_) => throw StateError('media'),
        readScript: scripts.read,
      );
      Map<String, dynamic> ref(String id) => {
        'compose_id': id,
        'revision': 1,
        'keyframes': {
          'amount': [
            {'frame': 0, 'value': 0, 'easing': 'spring'},
            {'frame': 20, 'value': 1},
          ],
        },
      };
      final added = await agent.apply(EditingDocument.empty('16:9'), 'test', [
        {
          'op': 'add_compose',
          'id': 'clip',
          'track_id': 'V1',
          'index': 0,
          'compose': ref(clip),
        },
        {
          'op': 'update_clip',
          'clip_id': 'clip',
          'fields': {
            'effects': [ref(fx)],
          },
        },
      ]);
      for (final op in [
        {'op': 'split_clip', 'clip_id': 'clip', 'frame': 5},
        {
          'op': 'trim_clip',
          'clip_id': 'clip',
          'start_frame': 5,
          'end_frame': 22,
        },
      ]) {
        final cut = await agent.apply(added.document, 'test', [op]);
        for (final (binding, role) in cut.document.scripts) {
          await scripts.resolve(binding, role);
        }
        final last = cut.document.mainClips.last;
        expect(last.effects.single.paramsAt(0)['amount'], 1);
        expect(
          (last.content as EditingVideoContent).compose!.paramsAt(0)['amount'],
          1,
        );
      }
    },
  );

  test(
    'portable script gets a new ID and resolves its remapped media without touching the source work',
    () async {
      final clip = await publish(
        'clip',
        "c.drawImage('photo');",
        extra: "sources:{photo:{asset_id:'old_media'}}",
      );
      final scripts = EditingScripts(library);
      final agent = EditingAgentCommands(
        (_) => throw StateError('no import'),
        readScript: scripts.read,
      );
      final result = await agent.apply(EditingDocument.empty('16:9'), 'Board', [
        {
          'op': 'add_compose',
          'id': 'a',
          'index': 0,
          'track_id': 'V1',
          'compose': {'compose_id': clip, 'revision': 'latest'},
        },
      ]);
      final portable = <String, Object?>{
        'node': {...result.document.toJson(), 'format': 'editing'},
      };
      await packEditingScripts(library, portable);
      final raw =
          jsonDecode(jsonEncode(portable['node'])) as Map<String, dynamic>;
      raw['scripts']['$clip.1']['config']['sources']['photo']['asset_id'] =
          'new_media';
      final restored = await EditingScriptImporter(
        ComposeLibrary('new', db),
      ).restore({...raw, 'format': 'reveric.editing'});
      final ref = restored.scripts.single.$1;
      expect(ref.composeId, isNot(clip));
      expect(restored.mainClips.single.media!.source.assetId, ref.composeId);
      final item = await EditingScripts(ComposeLibrary('new', db)).read(ref);
      final repacked = <String, Object?>{
        'node': {...restored.toJson(), 'format': 'editing'},
      };
      await packEditingScripts(ComposeLibrary('new', db), repacked);
      final again = await EditingScriptImporter(ComposeLibrary('third', db))
          .restore({
            ...(repacked['node'] as Map<String, dynamic>),
            'format': 'reveric.editing',
          });
      final second = await EditingScripts(
        ComposeLibrary('third', db),
      ).read(again.scripts.single.$1);
      expect(second.source, item.source);
      final patch = await ComposeLibrary('new', db).preparePatch(
        ref.composeId,
        1,
        [
          {
            'old_text': "c.drawImage('photo');",
            'new_text': "c.drawImage('photo'); // edit\n",
          },
        ],
      );
      final patched = await ComposeRenderOrchestrator(
        assetBindings: patch.assetBindings,
      ).validate(patch.source);
      expect(patched.config.sources['photo']!.assetId, 'new_media');
      for (final name in ['amount', 'unknown']) {
        raw['clips'][0]['content']['compose']['keyframes'] = {
          name: [
            {'frame': 0, 'value': 2},
          ],
        };
        await expectLater(
          EditingScriptImporter(
            ComposeLibrary('invalid', db),
          ).restore({...raw, 'format': 'reveric.editing'}),
          throwsA(isA<ComposeException>()),
        );
      }
      expect(
        item.source,
        (await scripts.read(result.document.scripts.single.$1)).source,
      );
      final session = await ComposeJsSession.open(
        item.source,
        assetBindings: item.assetBindings,
      );
      try {
        expect(session.config.sources['photo']!.assetId, 'new_media');
        expect(
          (await scripts.read(result.document.scripts.single.$1)).assets.single,
          'old_media',
        );
      } finally {
        await session.close();
      }
    },
  );

  test('beat markers use the requested project clock and timeline origin', () {
    final data = ByteData(24000 * 4);
    for (var i = 12000 * 4; i < 12240 * 4; i += 2) {
      data.setInt16(i, 20000, Endian.little);
    }
    final peak = editingBeatMarkers(data.buffer.asUint8List(), 60, 60).single;
    expect(peak['frame'], 90);
    expect(peak['time_ms'], 1500);
  });
}
