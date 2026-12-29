// 职责: 验证制作节点的生成状态和失败提醒，以及历史中的总耗时。
// 关联文件:
//   lib/shared/widgets/production/task_status.dart
//   lib/shared/widgets/production/history.dart
//   lib/shared/services/storyboard/service.dart
//   lib/shared/services/production/image_service.dart
import 'dart:async';
import 'dart:io';

import 'package:reveric/shared/models/generation/task.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:reveric/shared/widgets/production/history.dart';
import 'package:reveric/shared/widgets/production/task_status.dart';
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import '../../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/models/production/image_request.dart';
import 'package:reveric/shared/models/video/request.dart';
import 'package:reveric/shared/models/video/task_result.dart';
import 'package:reveric/shared/models/audio/request.dart';
import 'package:reveric/shared/providers/video_tasks.dart';
import 'package:reveric/shared/services/ai/video/task_service.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/production/result_service.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/storyboard.dart';

class _VideoTasks extends Fake implements VideoTaskService {
  _VideoTasks(this.database);

  @override
  final app.AppDatabase database;
  final requests = <String>[];
  final result = Completer<void>();

  @override
  Future<void> resumeAfterConfigurationFixed(String id) {
    requests.add(id);
    return result.future;
  }
}

Widget wrap(Widget child, {Locale locale = const Locale('en')}) =>
    EasyLocalization(
      key: ValueKey(locale),
      supportedLocales: [locale],
      path: 'assets/translations',
      assetLoader: const TestMergingAssetLoader(),
      startLocale: locale,
      fallbackLocale: locale,
      child: Builder(
        builder: (context) => MaterialApp(
          localizationsDelegates: context.revericLocalizationDelegates,
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          theme: RevericThemeData.reveric.toThemeData(),
          home: RevericTheme(
            data: RevericThemeData.reveric,
            child: Scaffold(body: child),
          ),
        ),
      ),
    );

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  testWidgets(
    'adopted sample stays marked while its final generates and follows result switching',
    (tester) async {
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final appDb = app.AppDatabase.forTest(NativeDatabase.memory());
      final shots = StoryboardService(db);
      final episode = (await ScreenplayService(
        db,
      ).createInitialStructure()).episodeId;
      final clip = await shots.createVideo(episode);
      Future<void> adopt(String assetId) =>
          (db.update(
            db.productionClips,
          )..where((t) => t.id.equals(clip.id))).write(
            ProductionClipsCompanion(
              adoptedAssetId: Value(assetId),
              lastAppliedGenerationTaskId: const Value('hd'),
            ),
          );
      await adopt('draft-asset');
      final startedAt = DateTime.now().subtract(const Duration(hours: 2));
      for (final id in ['draft', 'hd']) {
        await appDb
            .into(appDb.generationTasks)
            .insert(
              app.GenerationTasksCompanion.insert(
                id: id,
                novelId: 'work',
                sourceType: 'production_clip',
                sourceId: clip.id,
                providerId: 'p',
                providerType: 'atlascloud',
                modelId: 'bytedance/seedance-2.5',
                kind: GenerationKind.video,
                status: id == 'draft'
                    ? GenerationTaskStatus.completed
                    : GenerationTaskStatus.running,
                draft: Value(id == 'draft'),
                draftTaskId: Value(id == 'hd' ? 'draft' : null),
                resultAssetId: Value(id == 'draft' ? 'draft-asset' : null),
                createdAt: Value(startedAt),
                requestJson: VideoGenerationRequest(
                  VideoRequest(
                    modelId: 'bytedance/seedance-2.5',
                    prompt: 'bird',
                    mode: VideoMode.text,
                    resolution: id == 'draft' ? '480p' : '1080p',
                    ratio: '16:9',
                  ),
                ),
              ),
            );
      }
      await tester.pumpWidget(
        wrap(
          Column(
            children: [
              for (final floating in [false, true])
                ProductionTaskStatus(
                  access: ClipTaskAccess.local(
                    localWorkRef('work'),
                    shots,
                    appDb,
                  ),
                  clipId: clip.id,
                  floating: floating,
                ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Sample'), findsNWidgets(2));
      expect(find.text('Final in progress'), findsNWidgets(2));
      await (appDb.update(
        appDb.generationTasks,
      )..where((t) => t.id.equals('hd'))).write(
        app.GenerationTasksCompanion(
          status: const Value(GenerationTaskStatus.completed),
          resultAssetId: const Value('hd-asset'),
          completedAt: Value(
            startedAt.add(const Duration(hours: 1, minutes: 2, seconds: 7)),
          ),
        ),
      );
      await adopt('hd-asset');
      await tester.pumpAndSettle();
      expect(find.text('Sample'), findsNothing);
      expect(find.text('Final in progress'), findsNothing);
      expect(find.textContaining('Elapsed '), findsNothing);
      await adopt('draft-asset');
      await tester.pumpAndSettle();
      expect(find.text('Sample'), findsNWidgets(2));
      await adopt('imported-asset');
      await tester.pumpAndSettle();
      expect(find.text('Sample'), findsNothing);
      expect(tester.takeException(), isNull);

      final node = await shots.ensureClipNode(clip.id);
      final service = ProductionCanvasService(
        shots,
        MediaLibraryService(
          appDb,
          MediaService(FfmpegRunner()),
          Directory.systemTemp,
        ),
        'work',
      );
      await tester.pumpWidget(
        wrap(
          ProviderScope(
            child: ProductionHistory(
              service: service,
              node: node,
              onUpload: () {},
              onPick: () {},
              onAdopted: () {},
            ),
          ),
          locale: const Locale('zh', 'CN'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(ProductionResultRow), findsNWidgets(2));
      expect(find.textContaining('耗时 '), findsOneWidget);
      expect(find.text('耗时 1 时 2 分 7 秒'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('耗时 1 时 2 分 7 秒'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await appDb.close();
      await db.close();
    },
  );

  for (final request in [
    VideoGenerationRequest(
      const VideoRequest(
        modelId: 'm',
        prompt: 'prompt',
        mode: VideoMode.text,
        resolution: '720p',
        ratio: '9:16',
      ),
    ),
    ImageGenerationRequest(
      ProductionImageRequest(
        providerId: 'p',
        modelId: 'm',
        originalPrompt: 'prompt',
        prompt: 'prompt',
        ratio: '1:1',
        resolution: '1K',
        size: null,
      ),
    ),
    AudioGenerationRequest(
      AudioRequest(
        providerId: 'p',
        modelId: 'm',
        originalPrompt: 'prompt',
        prompt: 'prompt',
      ),
    ),
  ]) {
    final kind = request.kind;
    testWidgets('the canvas times ${kind.name} generation through saving', (
      tester,
    ) async {
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final appDb = app.AppDatabase.forTest(NativeDatabase.memory());
      final shots = StoryboardService(db);
      final episode = (await ScreenplayService(
        db,
      ).createInitialStructure()).episodeId;
      final clip = switch (kind) {
        GenerationKind.image => await shots.createImage(episode),
        GenerationKind.audio => await shots.createAudio(episode),
        _ => await shots.createVideo(episode),
      };
      final startedAt = DateTime.now().subtract(const Duration(minutes: 2));
      await appDb
          .into(appDb.generationTasks)
          .insert(
            app.GenerationTasksCompanion.insert(
              id: 'task',
              novelId: 'work',
              sourceType: 'production_clip',
              sourceId: clip.id,
              providerId: 'p',
              providerType: 'doubao',
              modelId: request.modelId,
              kind: kind,
              status: GenerationTaskStatus.prepared,
              createdAt: Value(startedAt),
              requestJson: request,
            ),
          );
      await tester.pumpWidget(
        wrap(
          Column(
            children: [
              for (final floating in [false, true])
                ProductionTaskStatus(
                  access: ClipTaskAccess.local(
                    localWorkRef('work'),
                    shots,
                    appDb,
                  ),
                  clipId: clip.id,
                  floating: floating,
                ),
            ],
          ),
        ),
      );
      final elapsed = find.textContaining(RegExp(r'^Elapsed 0 h \d+ m \d+ s$'));
      for (final status in [
        if (kind == GenerationKind.video) ...[
          GenerationTaskStatus.uploading,
          GenerationTaskStatus.submitting,
        ],
        GenerationTaskStatus.running,
        GenerationTaskStatus.saving,
      ]) {
        await (appDb.update(appDb.generationTasks)
              ..where((t) => t.id.equals('task')))
            .write(app.GenerationTasksCompanion(status: Value(status)));
        await tester.pumpAndSettle();
        expect(find.text('Generating'), findsNWidgets(2), reason: status.name);
        expect(elapsed, findsOneWidget, reason: status.name);
      }
      if (kind == GenerationKind.video) {
        final previousElapsed = tester.widget<Text>(elapsed).data;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(seconds: 1)),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(tester.widget<Text>(elapsed).data, isNot(previousElapsed));
      }
      await (appDb.update(
        appDb.generationTasks,
      )..where((t) => t.id.equals('task'))).write(
        app.GenerationTasksCompanion(
          status: const Value(GenerationTaskStatus.completed),
          completedAt: Value(
            startedAt.add(const Duration(minutes: 2, seconds: 7)),
          ),
          resultAssetId: const Value('result'),
        ),
      );
      await (db.update(
        db.productionClips,
      )..where((t) => t.id.equals(clip.id))).write(
        const ProductionClipsCompanion(
          adoptedAssetId: Value('result'),
          lastAppliedGenerationTaskId: Value('task'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Elapsed '), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await appDb.close();
      await db.close();
    });
  }

  for (final kind in ['image', 'video']) {
    testWidgets(
      '$kind error dismissal survives revisiting and background updates',
      (tester) async {
        final db = NovelContentDatabase.forTest(NativeDatabase.memory());
        final appDb = app.AppDatabase.forTest(NativeDatabase.memory());
        final service = StoryboardService(db);
        final episode = (await ScreenplayService(
          db,
        ).createInitialStructure()).episodeId;
        final clip = kind == 'image'
            ? await service.createImage(episode)
            : await service.createVideo(episode);
        await db
            .update(db.productionClips)
            .write(
              const ProductionClipsCompanion(
                adoptedAssetId: Value('adopted-result'),
              ),
            );
        if (kind == 'image') {
          await appDb
              .into(appDb.generationTasks)
              .insert(
                app.GenerationTasksCompanion.insert(
                  id: 'task',
                  status: GenerationTaskStatus.values.byName('failed'),
                  errorCode: const Value('generation_failed'),
                  kind: GenerationKind.image,
                  novelId: 'work',
                  sourceType: 'production_clip',
                  sourceId: clip.id,
                  requestJson: ImageGenerationRequest(
                    ProductionImageRequest(
                      providerId: 'p',
                      modelId: 'm',
                      originalPrompt: 'prompt',
                      prompt: 'prompt',
                      ratio: '1:1',
                      resolution: '1K',
                      size: null,
                    ),
                  ),
                  providerId: 'p',
                  providerType: 'openai',
                  modelId: 'm',
                ),
              );
        } else {
          await appDb
              .into(appDb.generationTasks)
              .insert(
                app.GenerationTasksCompanion.insert(
                  id: 'task',
                  novelId: 'work',
                  sourceType: 'production_clip',
                  sourceId: clip.id,
                  providerId: 'p',
                  providerType: 'doubao',
                  modelId: 'm',
                  status: GenerationTaskStatus.failed,
                  errorCode: const Value('rejected'),
                  requestJson: VideoGenerationRequest(
                    const VideoRequest(
                      modelId: 'm',
                      prompt: 'prompt',
                      mode: VideoMode.text,
                      resolution: '720p',
                      ratio: '9:16',
                    ),
                    inputs: [],
                  ),
                  kind: GenerationKind.video,
                ),
              );
        }
        Widget feedback() => wrap(
          Column(
            children: [
              for (final compact in [false, true])
                ProductionTaskStatus(
                  access: ClipTaskAccess.local(
                    localWorkRef('work'),
                    service,
                    appDb,
                  ),
                  clipId: clip.id,
                  compact: compact,
                ),
            ],
          ),
        );
        await tester.pumpWidget(feedback());
        await tester.pumpAndSettle();
        expect(find.text('Adopted'), findsNWidgets(2));
        expect(find.text('Generation failed'), findsNWidgets(2));
        await tester.tap(
          find.byTooltip('Dismiss · this run stays in Results').first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Generation failed'), findsNothing);
        expect((await service.getShot(clip.id))!.errorDismissed, isTrue);
        expect(
          (await service.getShot(clip.id))!.adoptedAssetId,
          'adopted-result',
        );
        // Replaying the same failure only changes the task, not its dismissed feedback.
        if (kind == 'image') {
          await appDb
              .update(appDb.generationTasks)
              .write(
                app.GenerationTasksCompanion(updatedAt: Value(DateTime.now())),
              );
          expect(
            (await appDb.select(appDb.generationTasks).getSingle()).status.name,
            'failed',
          );
        } else {
          await appDb.generationTaskDao.transition(
            'task',
            {GenerationTaskStatus.failed},
            const app.GenerationTasksCompanion(
              status: Value(GenerationTaskStatus.failed),
            ),
          );
          expect(
            (await appDb.generationTaskDao.getById('task'))!.status,
            GenerationTaskStatus.failed,
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        rootBundle.clear();
        await tester.pumpWidget(feedback());
        await tester.pumpAndSettle();
        expect(find.text('Generation failed'), findsNothing);
        expect(find.text('Adopted'), findsNWidgets(2));
        // The explicit retry path resets the flag before executing the same task again.
        await service.setErrorDismissed(clip.id, false);
        await tester.pumpAndSettle();
        expect(find.text('Generation failed'), findsNWidgets(2));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await db.close();
        await appDb.close();
      },
    );
  }

  // 生成失败打开「结果」看原因；结果已生成只差保存时只重新保存，不重新提交。
  for (final (kind, status, errorCode, label, action) in [
    (
      'audio',
      'action_required',
      'unavailable',
      'Could not fetch result',
      'See why',
    ),
    (
      'audio',
      'action_required',
      'result_save_failed',
      'Could not save result',
      'Save again',
    ),
    ('image', 'failed', 'generation_failed', 'Generation failed', 'See why'),
    (
      'image',
      'action_required',
      'local_wait_cancelled',
      'Waiting stopped',
      'Fetch again',
    ),
    (
      'image',
      'action_required',
      'result_save_failed',
      'Could not save result',
      'Save again',
    ),
    ('video', 'failed', 'rejected', 'Generation failed', 'See why'),
    (
      'video',
      'action_required',
      'local_wait_cancelled',
      'Waiting stopped',
      'Fetch again',
    ),
    (
      'video',
      'action_required',
      'provider_configuration_changed',
      'Provider settings changed',
      'See why',
    ),
    (
      'video',
      'action_required',
      'authentication',
      'Provider unavailable',
      'See why',
    ),
    (
      'video',
      'reconciliation_required',
      'upstream_unknown',
      'Status unconfirmed',
      'See why',
    ),
    (
      'video',
      'action_required',
      'asset_registration_failed',
      'Could not save result',
      'Save again',
    ),
    ('video', 'saving', 'download_failed', 'Download failed', 'Download again'),
  ]) {
    testWidgets('$kind $status offers "$action"', (tester) async {
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final appDb = app.AppDatabase.forTest(NativeDatabase.memory());
      final service = StoryboardService(db);
      final episode = (await ScreenplayService(
        db,
      ).createInitialStructure()).episodeId;
      final clip = switch (kind) {
        'audio' => await service.createAudio(episode),
        'image' => await service.createImage(episode),
        _ => await service.createVideo(episode),
      };
      if (kind == 'audio') {
        await appDb
            .into(appDb.generationTasks)
            .insert(
              app.GenerationTasksCompanion.insert(
                id: 'task',
                kind: GenerationKind.audio,
                novelId: 'work',
                sourceType: 'production_clip',
                sourceId: clip.id,
                providerId: 'p',
                providerType: 'atlascloud',
                modelId: 'bytedance/seed-audio-1.0',
                providerTaskId: const Value('prediction'),
                status: GenerationTaskStatus.action_required,
                errorCode: Value(errorCode),
                outputUrl: Value(
                  errorCode == 'result_save_failed'
                      ? 'https://cdn.example/audio.wav'
                      : null,
                ),
                requestJson: AudioGenerationRequest(
                  AudioRequest(
                    providerId: 'p',
                    modelId: 'bytedance/seed-audio-1.0',
                    prompt: 'Hello',
                    originalPrompt: 'Hello',
                  ),
                ),
              ),
            );
      } else if (kind == 'image') {
        await appDb
            .into(appDb.generationTasks)
            .insert(
              app.GenerationTasksCompanion.insert(
                id: 'task',
                status: GenerationTaskStatus.values.byName(status),
                errorCode: Value(errorCode),
                kind: GenerationKind.image,
                novelId: 'work',
                sourceType: 'production_clip',
                sourceId: clip.id,
                requestJson: ImageGenerationRequest(
                  ProductionImageRequest(
                    providerId: 'p',
                    modelId: 'm',
                    originalPrompt: 'prompt',
                    prompt: 'prompt',
                    ratio: '1:1',
                    resolution: '1K',
                    size: null,
                  ),
                ),
                providerId: 'p',
                providerType: 'openai',
                modelId: 'm',
              ),
            );
      } else {
        await appDb
            .into(appDb.generationTasks)
            .insert(
              app.GenerationTasksCompanion.insert(
                id: 'task',
                novelId: 'work',
                sourceType: 'production_clip',
                sourceId: clip.id,
                providerId: 'p',
                providerType: 'doubao',
                modelId: 'm',
                status: GenerationTaskStatus.values.byName(status),
                errorCode: Value(errorCode),
                requestJson: VideoGenerationRequest(
                  const VideoRequest(
                    modelId: 'm',
                    prompt: 'prompt',
                    mode: VideoMode.text,
                    resolution: '720p',
                    ratio: '9:16',
                  ),
                  inputs: [],
                ),
                kind: GenerationKind.video,
              ),
            );
      }
      final opened = <String>[];
      final retried = <ProductionSaveRetry>[];
      await tester.pumpWidget(
        wrap(
          ProductionTaskStatus(
            access: ClipTaskAccess.local(localWorkRef('work'), service, appDb),
            clipId: clip.id,
            compact: true,
            actions: ProductionTaskActions(
              openResults: (id) async => opened.add(id),
              retrySave: (task) async => retried.add(task),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      if (action == 'See why') {
        expect(opened, [clip.id]);
        expect(retried, isEmpty);
      } else {
        expect(opened, isEmpty);
        expect(retried, [(taskId: 'task', clipId: clip.id)]);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await db.close();
      await appDb.close();
    });
  }

  testWidgets(
    'video history explains stopped wait and restores Fetch again after failure',
    (tester) async {
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final appDb = app.AppDatabase.forTest(NativeDatabase.memory());
      final shots = StoryboardService(db);
      final episode = (await ScreenplayService(
        db,
      ).createInitialStructure()).episodeId;
      final canvasService = ProductionCanvasService(
        shots,
        MediaLibraryService(
          appDb,
          MediaService(FfmpegRunner()),
          Directory.systemTemp,
        ),
        'work',
      );
      final clip = await shots.createVideo(episode);
      final node = await shots.ensureClipNode(clip.id);
      await appDb
          .into(appDb.generationTasks)
          .insert(
            app.GenerationTasksCompanion.insert(
              id: 'stopped-video',
              kind: GenerationKind.video,
              novelId: 'work',
              sourceType: 'production_clip',
              sourceId: node.clipId!,
              providerId: 'p',
              providerType: 'doubao',
              modelId: 'm',
              providerTaskId: const Value('remote-1'),
              status: GenerationTaskStatus.action_required,
              errorCode: const Value('local_wait_cancelled'),
              requestJson: VideoGenerationRequest(
                const VideoRequest(
                  modelId: 'm',
                  prompt: 'prompt',
                  mode: VideoMode.text,
                  resolution: '720p',
                  ratio: '9:16',
                ),
                inputs: [],
              ),
            ),
          );
      final jobs = _VideoTasks(appDb);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoTaskServiceProvider.overrideWith((_) async => jobs),
            productionResultServiceProvider.overrideWithValue(
              ProductionResultService(appDb, (_) async => canvasService),
            ),
          ],
          child: wrap(
            ProductionHistory(
              service: canvasService,
              node: node,
              onUpload: () {},
              onPick: () {},
              onAdopted: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Waiting stopped'), findsOneWidget);
      expect(
        find.text(
          'Stopped waiting. The provider may still be processing. You can fetch the result later.',
        ),
        findsOneWidget,
      );
      expect(find.text('Fetch again'), findsOneWidget);
      expect(find.textContaining('Action required'), findsNothing);
      expect(find.text('Retry'), findsNothing);
      final button = find.widgetWithText(OutlinedButton, 'Fetch again');
      final bounds = tester.getRect(button);
      await tester.tap(button);
      await tester.pump();
      expect(tester.getRect(button), bounds);
      expect(tester.widget<OutlinedButton>(button).enabled, isFalse);
      expect(
        find.descendant(
          of: button,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      await tester.tap(button);
      await tester.pump();
      expect(jobs.requests, ['stopped-video']);
      jobs.result.completeError(
        const VideoException(
          VideoErrorCode.unavailable,
          providerMessage: 'Offline',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Offline'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.widget<OutlinedButton>(button).enabled, isTrue);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await db.close();
      await appDb.close();
    },
  );
}
