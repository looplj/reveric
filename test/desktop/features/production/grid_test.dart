// 职责: 验证制作列表发起分镜生成、隔离重复点击并显示任务状态。
// 关联文件:
//   lib/shared/widgets/production/grid.dart
//   lib/shared/widgets/production/grid_generate_button.dart
//   lib/desktop/features/production/region.dart
//   lib/shared/services/ai/video/task_service.dart

import 'package:reveric/shared/models/work_ref.dart';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/shared/widgets/production/board.dart';
import 'package:reveric/shared/widgets/production/edit_session.dart';
import 'package:reveric/shared/widgets/production/grid.dart';
import 'package:reveric/shared/widgets/production/history_region.dart';
import 'package:reveric/desktop/features/production/region.dart';
import 'package:reveric/shared/components/reveric_button.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/production_view.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/providers/video_tasks.dart';
import 'package:reveric/shared/services/ai/video/reference_storage_service.dart';
import 'package:reveric/shared/services/ai/video/task_service.dart';
import 'package:reveric/shared/services/object_storage/service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/utils/storage_paths.dart';

import '../../director/harness.dart';

class _ListVideoTasks extends VideoTaskService {
  _ListVideoTasks(AppDatabase database, Directory directory)
    : super(
        database: database,
        rootDirectory: directory,
        references: ReferenceStorageService(
          database: database,
          storage: ObjectStorageService(database: database),
          probe: (_, {cancellation}) => throw StateError('Unexpected probe'),
        ),
        probeResult: (_) => throw StateError('Unexpected result download'),
      );

  @override
  Future<void> submit(
    String id, {
    bool acknowledgeReferenceUpload = false,
  }) async {
    await database.generationTaskDao.transition(
      id,
      {GenerationTaskStatus.prepared},
      const GenerationTasksCompanion(
        status: Value(GenerationTaskStatus.running),
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    await initializeDirectorTest();
    temp = await Directory.systemTemp.createTemp('reveric-grid-test-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, (_) async => temp.path);
    await RevericPaths.initialize();
  });
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProvider, null);
    await temp.delete(recursive: true);
  });
  setUp(() => rootBundle.clear());

  testWidgets('list generates the saved segment and stays in the list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(920, 704);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppDatabase.forTest(NativeDatabase.memory());
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    final jobs = _ListVideoTasks(app, temp);
    try {
      final screenplay = ScreenplayService(db);
      final episodeId = (await screenplay.createInitialStructure()).episodeId;
      final sceneId = await screenplay.createScene(
        screenplayId: (await db.screenplayDao.getRoot())!.id,
        episodeId: episodeId,
        title: 'Departures',
      );
      const novelId = 'list-generation';
      const modelId = 'doubao-seedance-2-0-260128';
      await app.novelDao.create(
        id: novelId,
        title: 'List generation',
        description: '',
        contentKind: contentKindScreenplay,
        contentDatabasePath: db.filePath,
      );
      await app
          .into(app.aiProviders)
          .insert(
            AiProvidersCompanion.insert(
              id: 'video',
              name: 'Video provider',
              type: 'doubao',
              enabled: const Value(true),
              apiKey: const Value('test'),
              videoModels: const Value([modelId]),
            ),
          );
      final shots = StoryboardService(db, contentKind: contentKindScreenplay);
      final nodes = <CanvasNode>[];
      for (final title in ['Night train', 'Morning ferry']) {
        final clip = await shots.create(
          sceneId,
          values: {
            'title': title,
            'prompt': '$title moves through fog.',
            'provider_id': 'video',
            'model_id': modelId,
            'duration_ms': 5000,
          },
        );
        nodes.add(await shots.ensureClipNode(clip.id));
      }
      final novel = (await app.novelDao.get(novelId))!;
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(app),
          appSettingsDatabaseProvider.overrideWithValue(app),
          novelContentDatabaseProvider(db.filePath).overrideWithValue(db),
          videoTaskServiceProvider.overrideWith((_) async => jobs),
        ],
      );
      try {
        container
            .read(productionViewProvider(localWorkRef(novelId)).notifier)
            .set(ProductionViewMode.canvas);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: directorTestApp(
              ProductionHistoryRegion(
                novel: novel,
                episodeId: episodeId,
                child: ProductionCanvasRegion(
                  novel: novel,
                  episodeId: episodeId,
                  registerFlush: (_) {},
                  sceneActions: ProductionSceneActions(
                    openDirector: (_, {canvas}) async {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('List'));
        await tester.pumpAndSettle();
        final grid = find.byType(ProductionNodeGrid);
        await tester.tap(
          find.descendant(
            of: grid,
            matching: find.widgetWithText(FilterChip, 'Segment 2'),
          ),
        );
        await tester.pumpAndSettle();

        Finder card(CanvasNode node) =>
            find.byKey(ValueKey('production-grid-${node.id}'));
        Finder generate(CanvasNode node) => find.descendant(
          of: card(node),
          matching: find.widgetWithText(RevericButton, 'Generate'),
        );
        await tester.tap(generate(nodes.first));
        // The second tap arrives before the button has rebuilt.
        await tester.tap(generate(nodes.first));
        await tester.pumpAndSettle();

        expect(grid, findsOneWidget);
        expect(find.byType(ProductionBoard), findsNothing);
        expect(
          find.descendant(
            of: card(nodes.first),
            matching: find.text('Generating'),
          ),
          findsOneWidget,
        );
        expect(
          tester.widget<RevericButton>(generate(nodes.first)).onPressed,
          isNull,
        );
        expect(
          tester.widget<RevericButton>(generate(nodes.last)).onPressed,
          isNotNull,
        );
        final task = (await app.select(app.generationTasks).get()).single;
        expect(task.sourceId, nodes.first.clipId);
        expect(
          task.videoRequest.originalPrompt,
          'Night train moves through fog.',
        );
        expect(task.videoRequest.modelId, modelId);
        expect(task.draft, isFalse);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        container.dispose();
        await tester.pumpAndSettle();
      }
    } finally {
      await jobs.shutdown();
      await db.close();
      await app.close();
    }
  });
}
