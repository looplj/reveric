// 职责: 验证画布作品的真实页面入口、空起点、节点创建和桌面标题布局。
// 关联文件:
//   lib/desktop/features/production/canvas_work.dart
//   lib/desktop/features/production/region.dart
//   lib/shared/widgets/editing/canvas_shell.dart
import 'dart:io';
// Use file_selector's locked platform test interface.
// ignore: depend_on_referenced_packages
import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';
import 'package:image/image.dart' as img;
import 'package:reveric/shared/agent/message.dart' show ImageBlock, TextBlock;
import 'package:reveric/shared/models/ai_chat_models.dart'
    show AiMessage, AiSuggestNextActionBlock;
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:reveric/desktop/pages/workspace_editor_page.dart';
import 'package:reveric/shared/widgets/production/support.dart';
import 'package:reveric/shared/services/ai/chat_attachments.dart';
import 'package:reveric/shared/widgets/production/editing_node.dart';
import 'package:reveric/shared/widgets/production/spec_panel.dart';
import 'package:reveric/shared/widgets/production/style_button.dart';
import 'package:reveric/desktop/widgets/desktop_window_frame.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/desktop/features/production/canvas_work.dart';
import 'package:reveric/shared/widgets/production/text_composer.dart';
import 'package:reveric/shared/components/reveric_dialog.dart';
import 'package:reveric/shared/components/reveric_select.dart';
import 'package:reveric/shared/widgets/production/node_title.dart';
import 'package:reveric/shared/widgets/md/reveric_markdown_editor.dart';
import 'package:reveric/desktop/widgets/ai/chat/panel.dart';
import 'package:reveric/desktop/widgets/ai/chat/composer.dart';
import 'package:reveric/shared/widgets/ai/chat/attachment_input.dart';
import 'package:reveric/shared/widgets/ai/chat/composer_controller.dart';
import 'package:reveric/shared/providers/ai_providers.dart';
import 'package:reveric/shared/services/ai/prompt_template.dart';
import 'package:reveric/shared/services/ai/chat_prompt_builder.dart';
import 'package:reveric/shared/widgets/production/canvas_empty.dart';
import 'package:reveric/shared/widgets/production/board.dart';
import 'package:reveric/shared/widgets/production/history_region.dart';
import 'package:reveric/shared/widgets/production/node_card.dart';
import 'package:reveric/shared/widgets/production/prompt_field.dart';
import 'package:reveric/shared/widgets/editing/region.dart';
import 'package:reveric/shared/widgets/editing/preview.dart';
import 'package:reveric/shared/services/editing/render_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/widgets/editing/export_dialog.dart';
import 'package:reveric/shared/components/reveric_button.dart';
import 'package:reveric/shared/models/editing/document.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/editing.dart';
import 'package:reveric/shared/widgets/director/header.dart';
import 'package:reveric/shared/widgets/screenplay/director_workspace.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/screenplay_service.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import '../../director/harness.dart';

class _FrameRenderer extends EditingRenderService {
  _FrameRenderer(super.projects, super.runner);

  final captures = <int>[];

  @override
  Future<Uint8List> frameAt(
    EditingDocument document,
    int frame, {
    required MediaCancellation cancellation,
    String resolution = '720p',
  }) async {
    captures.add(frame);
    return img.encodePng(img.Image(width: 16, height: 9));
  }
}

class _MediaPicker extends FileSelectorPlatform {
  int calls = 0;
  List<XFile> files = [];

  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    calls++;
    return files;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUpAll(() async {
    await initializeDirectorTest();
    await PromptTemplateService.loadAll();
    temp = await Directory.systemTemp.createTemp('reveric-canvas-page-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => temp.path,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => false,
        );
    await RevericPaths.initialize();
  });
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
    await temp.delete(recursive: true);
  });
  setUp(() => rootBundle.clear());
  testWidgets('canvas shows progress while importing readable files', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppDatabase.forTest(NativeDatabase.memory());
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    await ScreenplayService(db).createCanvasStructure();
    await app.novelDao.create(
      id: 'batch-import',
      title: 'Batch import',
      description: '',
      contentKind: contentKindCanvas,
      contentDatabasePath: db.filePath,
    );
    final picker = _MediaPicker();
    final original = FileSelectorPlatform.instance;
    FileSelectorPlatform.instance = picker;
    addTearDown(() => FileSelectorPlatform.instance = original);
    final first = File('${temp.path}/第一张.png')
      ..writeAsBytesSync(img.encodePng(img.Image(width: 32, height: 18)));
    final second = File('${temp.path}/第二张.png')
      ..writeAsBytesSync(img.encodePng(img.Image(width: 18, height: 32)));
    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(app),
            appSettingsDatabaseProvider.overrideWithValue(app),
            novelContentDatabaseProvider(db.filePath).overrideWithValue(db),
          ],
          child: directorTestApp(
            const WorkspaceEditorPage(novelId: 'batch-import'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final import = find.byKey(const ValueKey('canvas-import-media'));
      final progress = find.descendant(
        of: find.byType(ProductionBoard),
        matching: find.byType(LinearProgressIndicator),
      );
      final importPosition = tester.getTopLeft(import);
      await tester.tap(import);
      await tester.pumpAndSettle();
      expect(picker.calls, 1);
      expect(progress, findsNothing);
      expect(await db.select(db.canvasNodes).get(), isEmpty);

      picker.files = [
        XFile(first.path),
        XFile('${temp.path}/missing.png'),
        XFile(second.path),
      ];
      await tester.tap(import);
      await tester.pump();
      expect(progress, findsOneWidget);
      expect(tester.getTopLeft(import), importPosition);
      // 导入经过真实文件 IO，等待进度条消失和节点挂载，避免按固定帧数推断完成。
      final importing = Stopwatch()..start();
      while ((import.evaluate().isNotEmpty || progress.evaluate().isNotEmpty) &&
          importing.elapsed < const Duration(seconds: 5)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(picker.calls, 2);
      expect(progress, findsNothing);
      expect(find.byType(CanvasEmptyStart), findsNothing);
      final ordered = [...await db.select(db.canvasNodes).get()]
        ..sort((a, b) => a.x.compareTo(b.x));
      expect(ordered.map((node) => node.title), ['第一张.png', '第二张.png']);
      expect(ordered.first.y, ordered.last.y);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await db.close();
      await app.close();
    }
  });

  testWidgets('switching to a custom video keeps audio visible and editable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppDatabase.forTest(NativeDatabase.memory());
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    try {
      await ScreenplayService(db).createCanvasStructure();
      await app.novelDao.create(
        id: 'audio-choice',
        title: 'Audio choice',
        description: '',
        contentKind: contentKindCanvas,
        contentDatabasePath: db.filePath,
      );
      await app
          .into(app.aiProviders)
          .insert(
            AiProvidersCompanion.insert(
              id: 'video',
              name: 'Video',
              type: 'qwen',
              enabled: const Value(true),
              apiKey: const Value('test-only'),
              videoModels: const Value(['wan3.0-video', 'custom-video']),
            ),
          );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(app),
            appSettingsDatabaseProvider.overrideWithValue(app),
            novelContentDatabaseProvider(db.filePath).overrideWithValue(db),
          ],
          child: directorTestApp(
            const WorkspaceEditorPage(novelId: 'audio-choice'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('canvas-write-prompt')));
      await tester.pumpAndSettle();
      final picker = find.byType(RevericSelect<(String, String)>);
      Future<void> selectModel(String model) async {
        final select = tester.widget<RevericSelect<(String, String)>>(picker);
        expect(
          select.items.map((item) => item.value),
          contains(('video', model)),
        );
        select.onChanged(('video', model));
        await tester.pumpAndSettle();
      }

      final pill = find.byType(ProductionSpecPill);
      await selectModel('wan3.0-video');
      expect(tester.widget<ProductionSpecPill>(pill).audio, true);
      tester.widget<ProductionSpecPill>(pill).onAudio!(false);
      await tester.pumpAndSettle();
      await selectModel('custom-video');
      expect(tester.widget<ProductionSpecPill>(pill).audio, false);
      await tester.tap(pill);
      await tester.pumpAndSettle();
      for (final (label, expected) in [
        ('Audio on', true),
        ('Audio off', false),
        ('Default', null),
      ]) {
        await tester.tap(
          find.descendant(
            of: find.byType(ProductionSpecPanel),
            matching: find.text(label),
          ),
        );
        await tester.pump(const Duration(milliseconds: 650));
        await tester.pumpAndSettle();
        expect(tester.widget<ProductionSpecPill>(pill).audio, expected);
        final clip = await db.select(db.productionClips).getSingle();
        expect(clip.modelId, 'custom-video');
        expect(clip.generateAudio, expected);
      }
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await db.close();
      await app.close();
    }
  });

  testWidgets('empty canvas opens without episodes and adds editable video', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppDatabase.forTest(NativeDatabase.memory());
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    await ScreenplayService(db).createCanvasStructure();
    await app.novelDao.create(
      id: 'canvas',
      title: 'Canvas work',
      description: '',
      contentKind: contentKindCanvas,
      contentDatabasePath: db.filePath,
    );
    final novel = (await app.novelDao.get('canvas'))!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(app),
          appSettingsDatabaseProvider.overrideWithValue(app),
          novelContentDatabaseProvider(db.filePath).overrideWithValue(db),
        ],
        child: directorTestApp(WorkspaceEditorPage(novelId: novel.id)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CanvasEmptyStart), findsOneWidget);
    expect(find.byType(ProductionBoard), findsOneWidget);
    expect(find.text('Canvas work'), findsOneWidget);
    expect(find.byTooltip('Edit video'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('canvas-write-prompt')));
    await tester.pumpAndSettle();
    expect(find.byType(CanvasEmptyStart), findsNothing);
    expect(find.byType(ProductionPromptField), findsOneWidget);
    final clips = await db.select(db.productionClips).get();
    expect(clips, hasLength(1));
    expect(clips.single.episodeId, '');
    expect(FocusManager.instance.primaryFocus?.hasFocus, true);
    expect(await db.select(db.screenplayEpisodes).get(), isEmpty);
    expect(tester.takeException(), isNull);
    final boardElement = tester.element(find.byType(ProductionBoard));
    final prompt = List.filled(40, 'Saved before editing').join('\n');
    await tester.enterText(
      find.descendant(
        of: find.byType(ProductionPromptField),
        matching: find.byType(TextField),
      ),
      prompt,
    );
    await tester.tap(find.text('View prompt'));
    await tester.pumpAndSettle();
    final dialog = find.byType(RevericDialog);
    final viewport = find.descendant(
      of: dialog,
      matching: find.byType(SingleChildScrollView),
    );
    expect(tester.getSize(viewport).width, greaterThan(700));
    expect(tester.getSize(viewport).height, lessThanOrEqualTo(360));
    final text = find.descendant(
      of: dialog,
      matching: find.byType(SelectableText),
    );
    final before = tester.getTopLeft(text).dy;
    await tester.drag(viewport, const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(text).dy, lessThan(before));
    expect(tester.widget<SelectableText>(text).data, prompt);
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.tap(find.descendant(of: dialog, matching: find.text('Copy')));
    await tester.pumpAndSettle();
    expect(copied, prompt);
    await tester.tap(find.descendant(of: dialog, matching: find.text('Close')));
    await tester.pumpAndSettle();
    expect(find.byType(ProductionPromptField), findsOneWidget);
    expect(await app.select(app.generationTasks).get(), isEmpty);
    await tester.tap(find.byTooltip('Add node'));
    await tester.pumpAndSettle();
    expect(find.text('Character'), findsOneWidget);
    expect(find.text('Text'), findsOneWidget);
    await tester.tap(find.text('Text'));
    await tester.pumpAndSettle();
    expect(
      (await db.select(db.canvasNodes).get()).where(
        (node) => node.type == canvasNodeTypeText,
      ),
      hasLength(1),
    );
    await tester.tap(find.byTooltip('Add node'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editing').last);
    await tester.pumpAndSettle();
    expect((await db.select(db.productionClips).get()).single.prompt, prompt);
    expect(await db.editingDao.list(), hasLength(1));
    await tester.tap(find.byType(ProductionEditingNode));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byType(ProductionEditingNode));
    await tester.pumpAndSettle();
    expect(find.byType(EditingRegion), findsOneWidget);
    expect(find.byKey(const ValueKey('canvas-work-title-label')), findsNothing);
    expect(find.byType(ProductionScreenplayStyle), findsNothing);
    await tester.tap(find.byTooltip('Back to canvas'));
    await tester.pumpAndSettle();
    expect(find.byType(EditingRegion), findsNothing);
    expect(
      find.byKey(const ValueKey('canvas-work-title-label')),
      findsOneWidget,
    );
    expect(tester.element(find.byType(ProductionBoard)), same(boardElement));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await db.close();
    await app.close();
  });
  testWidgets(
    'adds a removable editing project reference and the playhead image to chat',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      await ScreenplayService(db).createCanvasStructure();
      await app.novelDao.create(
        id: 'canvas',
        title: 'Canvas work',
        description: '',
        contentKind: contentKindCanvas,
        contentDatabasePath: db.filePath,
      );
      await app
          .into(app.aiProviders)
          .insert(
            AiProvidersCompanion.insert(
              id: 'test',
              name: 'Test',
              type: 'openai',
              enabled: const Value(true),
              apiKey: const Value('test-only'),
              baseUrl: const Value('http://127.0.0.1:9'),
              models: const Value(['test-model']),
            ),
          );
      final work = localWorkRef('canvas');
      late _FrameRenderer renderer;
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              editingRendererProvider.overrideWith((ref, target) async {
                renderer = _FrameRenderer(
                  await ref.watch(localEditingServiceProvider(work).future),
                  FfmpegRunner(),
                );
                return renderer;
              }),
              appDatabaseProvider.overrideWithValue(app),
              appSettingsDatabaseProvider.overrideWithValue(app),
              novelContentDatabaseProvider(db.filePath).overrideWithValue(db),
            ],
            child: directorTestApp(
              const WorkspaceEditorPage(novelId: 'canvas'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add node'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Editing').last);
        await tester.pumpAndSettle();
        final node = (await db.select(db.canvasNodes).get()).single;
        await tester.tap(find.byType(ProductionEditingNode));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tap(find.byType(ProductionEditingNode));
        await tester.pumpAndSettle();
        final preview = tester.widget<EditingPreview>(
          find.byType(EditingPreview),
        );
        final add = find.widgetWithText(RevericButton, 'Add to chat');
        expect(tester.widget<RevericButton>(add).onPressed, isNull);
        final session = preview.controller.session..title = 'Flight';
        session.commit(
          session.document!.copyWith(
            clips: const [
              EditingClip(
                id: 'title',
                trackId: 'T1',
                startFrame: 0,
                durationFrames: 740,
                content: EditingTextContent(text: 'Title'),
              ),
            ],
          ),
        );
        preview.controller.seek(727);
        await tester.pumpAndSettle();
        expect(find.byType(AiChatPanel), findsNothing);
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(renderer.captures, [727]);
        final state = tester
            .widget<ChatComposer>(find.byType(ChatComposer))
            .state;
        final reference = state.attachedReferences.value.single;
        final chip = find.descendant(
          of: find.byType(ChatComposer),
          matching: find.text('Editing · ${session.title}'),
        );
        expect(chip.hitTestable(), findsOneWidget);
        expect(reference.itemId, session.editingId);
        expect(reference.itemId, isNot(node.id));
        final draft = state.composerController.snapshot();
        expect(draft.text, '00:30.07 ${draft.attachments.keys.single}');
        expect(draft.attachments.values.single.name, 'timeline_F727.png');
        final message = ChatPromptBuilder().buildAgentTextWithReferences(
          draft.text,
          state.attachedReferences.value,
        );
        expect(message, contains('"editing_id":"${session.editingId}"'));
        expect(message, isNot(contains(node.id)));
        final blocks = (await tester.runAsync(() async {
          final prepared = await ChatAttachmentOrchestrator().prepare(
            'editing-chat',
            ChatDraft(message, draft.attachments),
            novelId: 'canvas',
            root: temp.path,
          );
          return hydrateChatBlocks(prepared, root: temp.path, strict: true);
        }))!;
        expect(blocks.whereType<ImageBlock>(), hasLength(1));
        expect(
          blocks.whereType<TextBlock>().first.text,
          contains('"editing_id":"${session.editingId}"'),
        );
        final panel = tester.widget<AiChatPanel>(find.byType(AiChatPanel));
        final container = ProviderScope.containerOf(
          tester.element(find.byType(AiChatPanel)),
        );
        container
            .read(aiChatSessionProvider(panel.activeSessionId).notifier)
            .replaceMessages([
              AiMessage.user(id: 'u', content: '检查剪辑'),
              AiMessage.assistant(id: 'a', content: '正在等待反馈'),
            ]);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: find.byType(AiChatPanel),
            matching: find.byTooltip('Minimize to bubble'),
          ),
        );
        await tester.pumpAndSettle();
        preview.controller.seek(733);
        await tester.pumpAndSettle();
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(chip.hitTestable(), findsOneWidget);
        expect(state.attachedReferences.value.single.itemId, session.editingId);
        final combined = state.composerController.snapshot();
        expect(combined.attachments, hasLength(2));
        expect(combined.text, startsWith('${draft.text}\n\n00:30.13 '));
        await tester.tap(
          find.descendant(
            of: find.byType(ChatComposer),
            matching: find.byTooltip('Remove'),
          ),
        );
        await tester.pumpAndSettle();
        expect(chip, findsNothing);
        expect(state.attachedReferences.value, isEmpty);
        expect(state.composerController.text, combined.text);
        expect(find.byType(EditingPreview), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await db.close();
        await app.close();
      }
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'adds the selected node to the current chat as a tool reference',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      await ScreenplayService(db).createCanvasStructure();
      await app.novelDao.create(
        id: 'canvas',
        title: 'Canvas work',
        description: '',
        contentKind: contentKindCanvas,
        contentDatabasePath: db.filePath,
      );
      await app
          .into(app.aiProviders)
          .insert(
            AiProvidersCompanion.insert(
              id: 'test',
              name: 'Test',
              type: 'openai',
              enabled: const Value(true),
              apiKey: const Value('test-only'),
              baseUrl: const Value('http://127.0.0.1:9'),
              models: const Value(['test-model']),
            ),
          );
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(app),
              appSettingsDatabaseProvider.overrideWithValue(app),
              novelContentDatabaseProvider(db.filePath).overrideWithValue(db),
            ],
            child: directorTestApp(
              const WorkspaceEditorPage(novelId: 'canvas'),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Add node'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Text'));
        await tester.pumpAndSettle();
        final node = (await db.select(db.canvasNodes).get()).single;
        expect(find.byType(AiChatPanel), findsNothing);
        final addToChat = find.byTooltip('Add to chat');
        await tester.tap(addToChat);
        await tester.pumpAndSettle();
        final panel = tester.widget<AiChatPanel>(find.byType(AiChatPanel));
        final composer = tester.widget<ChatComposer>(find.byType(ChatComposer));
        final reference = composer.state.attachedReferences.value.single;
        expect(reference.itemId, node.id);
        expect(reference.path, '/production/canvas/nodes/${node.id}');
        final chip = find.descendant(
          of: find.byType(ChatComposer),
          matching: find.text(reference.label),
        );
        expect(chip, findsOneWidget);

        const instruction = 'Rewrite the last paragraph';
        final controller = composer.state.composerController;
        controller.value = const TextEditingValue(
          text: instruction,
          selection: TextSelection.collapsed(offset: 7),
        );
        await tester.pump();
        await tester.tapAt(
          tester.getCenter(find.byType(ProductionNodeCard)),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add to chat'));
        await tester.pumpAndSettle();
        expect(controller.text, instruction);
        expect(controller.selection.baseOffset, 7);
        expect(composer.state.attachedReferences.value, [reference]);
        expect(
          ChatPromptBuilder().buildAgentTextWithReferences(
            controller.text,
            composer.state.attachedReferences.value,
          ),
          allOf(
            contains("path='/production/canvas/nodes/${node.id}'"),
            endsWith(instruction),
          ),
        );
        final container = ProviderScope.containerOf(
          tester.element(find.byType(AiChatPanel)),
        );
        expect(
          container.read(aiChatSessionProvider(panel.activeSessionId)).messages,
          isEmpty,
        );
        await tester.tap(
          find.descendant(
            of: find.byType(ChatComposer),
            matching: find.byTooltip('Remove'),
          ),
        );
        await tester.pumpAndSettle();
        expect(chip, findsNothing);
        expect(controller.text, instruction);

        final board = tester.element(find.byType(ProductionBoard));
        final service = ProductionHistoryScope.of(board).service;
        final addFrame = ProductionFrameChatScope.forNode(
          board,
          service,
          node.id,
        )!;
        final image = NamedChatFile.data(Uint8List(1), name: 'existing.png');
        controller.insertFiles(List.filled(chatImageMaxCount, image));
        final fullDraft = controller.value;
        const caption = '00:01.000 · Approx. frame 31';
        final frame = NamedChatFile.data(Uint8List(1), name: 'video_frame.png');
        final rejected = expectLater(
          addFrame(caption, frame),
          throwsA(
            isA<ChatAttachmentException>().having(
              (error) => error.reason,
              'reason',
              ChatAttachmentFailure.too_many_images,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await rejected;
        expect(controller.value, fullDraft);
        expect(controller.snapshot().attachments, hasLength(chatImageMaxCount));
        expect(composer.state.attachedReferences.value, isEmpty);

        controller.text = fullDraft.text.replaceFirst(
          controller.snapshot().attachments.keys.first,
          '',
        );
        final before = controller.text;
        final added = addFrame(caption, frame);
        await tester.pumpAndSettle();
        await added;
        expect(controller.text, startsWith('$before\n\n$caption '));
        final attachments = controller.snapshot().attachments.values;
        expect(attachments, hasLength(chatImageMaxCount));
        expect(attachments.last.file, same(frame));
        expect(attachments.last.imageNumber, 5);
        final frameReference = composer.state.attachedReferences.value.single;
        expect(frameReference.itemId, node.id);
        expect(frameReference.path, reference.path);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await db.close();
          await app.close();
        });
      }
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets('text node composer sends the request to chat on submit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = AppDatabase.forTest(NativeDatabase.memory());
    // Configure a local test endpoint so the real composer is available; never submit.
    await app
        .into(app.aiProviders)
        .insert(
          AiProvidersCompanion.insert(
            id: 'test',
            name: 'Test',
            type: 'openai',
            enabled: const Value(true),
            apiKey: const Value('test-only'),
            baseUrl: const Value('http://127.0.0.1:9'),
            models: const Value(['test-model']),
          ),
        );
    final db = NovelContentDatabase.forTest(NativeDatabase.memory());
    await ScreenplayService(db).createCanvasStructure();
    await app.novelDao.create(
      id: 'canvas',
      title: 'Canvas',
      description: '',
      contentKind: contentKindCanvas,
      contentDatabasePath: db.filePath,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(app),
          appSettingsDatabaseProvider.overrideWithValue(app),
          novelContentDatabaseProvider(db.filePath).overrideWithValue(db),
        ],
        child: directorTestApp(const WorkspaceEditorPage(novelId: 'canvas')),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add node'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Text'));
    await tester.pumpAndSettle();
    final node = (await db.select(db.canvasNodes).get()).singleWhere(
      (node) => node.type == canvasNodeTypeText,
    );
    expect(find.text('Write it yourself'), findsOneWidget);
    expect(find.byType(AiChatPanel), findsNothing);
    // 起点只填进节点下方的输入框，不打开聊天。
    await tester.tap(find.text('Draft a storyboard script'));
    await tester.pumpAndSettle();
    expect(find.byType(AiChatPanel), findsNothing);
    final input = find.descendant(
      of: find.byType(ProductionTextComposer),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(input).controller!.text, contains('分镜脚本'));
    // 输入框自带模型选择，默认落在可用的聊天模型上。
    expect(
      find.descendant(
        of: find.byType(ProductionTextComposer),
        matching: find.text('test-model'),
      ),
      findsOneWidget,
    );
    await tester.enterText(input, '写一份分镜脚本。故事梗概是：门口交接钥匙');
    await tester.pump();
    await tester.tap(
      find.descendant(
        of: find.byType(ProductionTextComposer),
        matching: find.byTooltip('Send'),
      ),
    );
    await tester.pump();
    // 发送后才打开聊天；面板首帧拿到的是带节点 id、用选中模型新开对话并直接提交的草稿。
    final draft = tester
        .widget<AiChatPanel>(find.byType(AiChatPanel))
        .handoffDraft!;
    expect(draft.autoSend, isTrue);
    expect(draft.providerId, 'test');
    expect(draft.model, 'test-model');
    expect(draft.initialText, contains(node.id));
    expect(draft.initialText, contains('门口交接钥匙'));
    // 测试环境不会真正发出请求，只把发送流程推进完。
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    await tester.tap(find.text('Write it yourself'));
    await tester.pump(kDoubleTapTimeout);
    await tester.pumpAndSettle();
    expect(find.text('Write it yourself'), findsNothing);
    // 编辑时标题在卡片外原位输入：点它不会被画布当成点空白而退出编辑。
    final titleInput = find.descendant(
      of: find.byType(ProductionNodeTitleField),
      matching: find.byType(TextField),
    );
    await tester.tap(titleInput);
    await tester.pumpAndSettle();
    expect(find.byType(RevericMarkdownEditor), findsOneWidget);
    await tester.enterText(titleInput, 'Scene notes');
    // 焦点离开标题和正文即保存。
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pumpAndSettle();
    expect(find.byType(RevericMarkdownEditor), findsNothing);
    expect(
      (await db.select(db.canvasNodes).get())
          .singleWhere((row) => row.id == node.id)
          .title,
      'Scene notes',
    );
    // 非编辑态点卡片外的标题直接进入编辑，焦点落在标题上。
    await tester.tap(find.byType(ProductionNodeTitleField));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(titleInput).focusNode!.hasFocus, isTrue);
    tester
            .widget<RevericMarkdownEditor>(find.byType(RevericMarkdownEditor))
            .controller
            .text =
        'Shared look';
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pumpAndSettle();
    // 工具条的「查看」在弹窗里放大正文。
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(RevericDialog),
        matching: find.byType(RevericMarkdownEditor),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    // 未选中的节点：点卡片外的标题即选中并进入标题编辑。
    await tester.tap(find.byTooltip('Add node'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Text').last);
    await tester.pumpAndSettle();
    // 新节点落在同一位置并被选中；挪开它，露出第一个节点的标题。
    await (db.update(db.canvasNodes)
          ..where((row) => row.id.isNotValue(node.id)))
        .write(CanvasNodesCompanion(x: Value(node.x + 600)));
    await tester.pumpAndSettle();
    expect(find.byType(RevericMarkdownEditor), findsNothing);
    await tester.tap(find.byKey(ValueKey('node-title/${node.id}')));
    await tester.pumpAndSettle();
    expect(find.byType(RevericMarkdownEditor), findsOneWidget);
    final renamed = tester.widget<TextField>(titleInput);
    expect(renamed.controller!.text, 'Scene notes');
    expect(renamed.focusNode!.hasFocus, isTrue);
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pumpAndSettle();
    // 其他节点同样在卡片外标题原位改名，写到标题的来源（这里是片段）。
    await tester.tap(find.byTooltip('Add node'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Images').last);
    await tester.pumpAndSettle();
    final image = (await db.select(db.canvasNodes).get()).singleWhere(
      (row) => row.type == canvasNodeTypeImage,
    );
    await tester.tap(find.byType(ProductionNodeTitleField));
    await tester.pumpAndSettle();
    await tester.enterText(titleInput, 'Poster');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(titleInput, findsNothing);
    expect(
      (await (db.select(
        db.productionClips,
      )..where((row) => row.id.equals(image.clipId!))).getSingle()).title,
      'Poster',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await db.close();
    await app.close();
  });
  testWidgets(
    'upload script fills an editable attachment draft without starting a model request',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final script = File('${temp.path}/script.md');
      script.writeAsStringSync('两人在门口交接钥匙。');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/file_selector'),
            (call) async => [script.path],
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/file_selector'),
              null,
            ),
      );
      final app = AppDatabase.forTest(NativeDatabase.memory());
      // Configure a local test endpoint so the real composer is available; never submit.
      await app
          .into(app.aiProviders)
          .insert(
            AiProvidersCompanion.insert(
              id: 'test',
              name: 'Test',
              type: 'openai',
              enabled: const Value(true),
              apiKey: const Value('test-only'),
              baseUrl: const Value('http://127.0.0.1:9'),
              models: const Value(['test-model']),
            ),
          );

      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      await ScreenplayService(db).createCanvasStructure();
      await app.novelDao.create(
        id: 'canvas',
        title: 'Canvas',
        description: '',
        contentKind: contentKindCanvas,
        contentDatabasePath: db.filePath,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(app),
            appSettingsDatabaseProvider.overrideWithValue(app),
            novelContentDatabaseProvider(db.filePath).overrideWithValue(db),
          ],
          child: directorTestApp(const WorkspaceEditorPage(novelId: 'canvas')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AiChatPanel), findsNothing);
      await tester.tap(find.byKey(const ValueKey('canvas-upload-script')));
      await tester.pumpAndSettle();
      final panel = tester.widget<AiChatPanel>(find.byType(AiChatPanel));
      final controller =
          tester
                  .widget<ChatAttachmentInput>(find.byType(ChatAttachmentInput))
                  .controller
              as ChatComposerController;
      expect(controller.snapshot().attachments.values.single.name, 'script.md');
      expect(controller.text, contains('暂不生成媒体'));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(CanvasWorkPage)),
      );
      expect(
        container
            .read(aiChatRuntimeProvider(panel.activeSessionId))
            .isRequestInFlight,
        false,
      );
      expect(
        container.read(aiChatSessionProvider(panel.activeSessionId)).messages,
        isEmpty,
      );
      final input = find.byWidgetPredicate(
        (widget) => widget is TextField && widget.controller == controller,
      );
      await tester.enterText(input, '${controller.text} 请先核对顺序。');
      expect(controller.snapshot().attachments, hasLength(1));
      expect(controller.text, contains('请先核对顺序'));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await db.close();
      await app.close();
    },
  );

  testWidgets(
    'canvas chat opens a new work with an editable continuation draft',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = AppDatabase.forTest(NativeDatabase.memory());
      // Configure a local test endpoint so the real composer is available; never submit.
      await app
          .into(app.aiProviders)
          .insert(
            AiProvidersCompanion.insert(
              id: 'test',
              name: 'Test',
              type: 'openai',
              enabled: const Value(true),
              apiKey: const Value('test-only'),
              baseUrl: const Value('http://127.0.0.1:9'),
              models: const Value(['test-model']),
            ),
          );

      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      await ScreenplayService(db).createCanvasStructure();
      await app.novelDao.create(
        id: 'canvas',
        title: 'Canvas',
        description: '',
        contentKind: contentKindCanvas,
        contentDatabasePath: db.filePath,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(app),
            appSettingsDatabaseProvider.overrideWithValue(app),
            novelContentDatabaseProvider(db.filePath).overrideWithValue(db),
          ],
          child: directorTestApp(
            const WorkspaceEditorPage(novelId: 'canvas', openChatOnEntry: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final panel = tester.widget<AiChatPanel>(find.byType(AiChatPanel));
      final container = ProviderScope.containerOf(
        tester.element(find.byType(CanvasWorkPage)),
      );
      container
          .read(aiChatSessionProvider(panel.activeSessionId).notifier)
          .replaceMessages([
            AiMessage.user(id: 'u', content: '检查分镜'),
            AiMessage.assistant(
              id: 'a',
              content: '检查完毕。',
              blocks: const [
                AiSuggestNextActionBlock(
                  id: 'suggest',
                  callId: 'call',
                  suggestions: [
                    {
                      'id': 'step',
                      'kind': 'prompt',
                      'label': '核对接缝',
                      'prompt': '检查上下段首尾帧',
                    },
                    {
                      'id': 'jump',
                      'kind': 'feature',
                      'feature': 'ai_council',
                      'label': '前往圆桌',
                    },
                    {
                      'id': 'work',
                      'kind': 'work',
                      'work_id': 'new_canvas',
                      'label': '在新作品中继续',
                      'prompt': '根据原作写第一集',
                    },
                  ],
                ),
              ],
            ),
          ]);
      await tester.pumpAndSettle();
      expect(find.text('前往圆桌'), findsNothing);
      await tester.tap(find.text('核对接缝'));
      await tester.pump();
      final controller = tester
          .widget<ChatAttachmentInput>(find.byType(ChatAttachmentInput))
          .controller;
      expect(controller.text, '检查上下段首尾帧');
      expect(
        container.read(aiChatSessionProvider(panel.activeSessionId)).messages,
        hasLength(2),
      );
      await app.novelDao.create(
        id: 'new_canvas',
        title: 'New canvas',
        description: '',
        contentKind: contentKindCanvas,
        contentDatabasePath: db.filePath,
      );
      await tester.tap(find.text('在新作品中继续'));
      await tester.pumpAndSettle();
      final newPanel = tester.widget<AiChatPanel>(find.byType(AiChatPanel));
      expect(newPanel.novelId, 'new_canvas');
      expect(
        tester
            .widget<ChatAttachmentInput>(find.byType(ChatAttachmentInput))
            .controller
            .text,
        '根据原作写第一集',
      );
      expect(
        container
            .read(aiChatSessionProvider(newPanel.activeSessionId))
            .messages,
        isEmpty,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await db.close();
        await app.close();
      });
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    testWidgets(
      '$platform editing and director keep window-safe return/export controls',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final app = AppDatabase.forTest(NativeDatabase.memory());
        final db = NovelContentDatabase.forTest(NativeDatabase.memory());
        await ScreenplayService(db).createCanvasStructure();
        await app.novelDao.create(
          id: 'canvas',
          title: 'Window-safe work',
          description: '',
          contentKind: contentKindCanvas,
          contentDatabasePath: db.filePath,
        );
        final novel = (await app.novelDao.get('canvas'))!;
        final blocked = platform == TargetPlatform.windows
            ? Rect.fromLTWH(
                1280 - DesktopWindowFrame.trailingInset,
                0,
                DesktopWindowFrame.trailingInset,
                DesktopWindowFrame.titleBarHeight,
              )
            : const Rect.fromLTWH(
                0,
                0,
                DesktopWindowFrame.macosTrafficLightWidth,
                DesktopWindowFrame.titleBarHeight,
              );
        void safe(Finder control) {
          expect(tester.getRect(control).overlaps(blocked), false);
        }

        try {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(app),
                appSettingsDatabaseProvider.overrideWithValue(app),
                novelContentDatabaseProvider(db.filePath).overrideWithValue(db),
              ],
              child: directorTestApp(
                CanvasWorkPage(
                  novel: novel,
                  directorViewportBuilder: (_, _) => const SizedBox.expand(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Add node'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Editing').last);
          await tester.pumpAndSettle();
          await tester.tap(find.byType(ProductionEditingNode));
          await tester.pump(const Duration(milliseconds: 100));
          await tester.tap(find.byType(ProductionEditingNode));
          await tester.pumpAndSettle();
          final region = tester.widget<EditingRegion>(
            find.byType(EditingRegion),
          );
          final container = ProviderScope.containerOf(
            tester.element(find.byType(CanvasWorkPage)),
          );
          final session = container
              .read(editingSessionsProvider)
              .get(
                container
                    .read(editingProjectsProvider(localWorkRef(novel.id)))
                    .requireValue,
                region.editingId,
              );
          session.commit(
            session.document!.copyWith(
              clips: const [
                EditingClip(
                  id: 'text',
                  trackId: 'T1',
                  startFrame: 0,
                  durationFrames: 24,
                  content: EditingTextContent(text: 'Title'),
                ),
              ],
            ),
          );
          await tester.pumpAndSettle();
          final editingBack = find.descendant(
            of: find.byType(EditingRegion),
            matching: find.byTooltip('Back to canvas'),
          );
          final editingExport = find.descendant(
            of: find.byType(EditingRegion),
            matching: find.widgetWithText(RevericButton, 'Export'),
          );
          safe(editingBack);
          safe(editingExport);
          expect(
            find.byKey(const ValueKey('canvas-work-title-label')),
            findsNothing,
          );
          expect(find.byType(ProductionScreenplayStyle), findsNothing);
          await tester.tap(editingExport);
          await tester.pumpAndSettle();
          expect(find.byType(EditingExportDialog), findsOneWidget);
          await tester.tap(find.text('Cancel'));
          await tester.pumpAndSettle();
          // Return to an empty timeline so this chrome test does not request a poster render.
          session.undo();
          await tester.pumpAndSettle();
          await tester.tap(editingBack);
          await tester.pumpAndSettle();
          expect(find.byType(EditingRegion), findsNothing);
          await tester.tap(find.byTooltip('Add node'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('3D Director').last);
          // The viewport avoids GPU initialization, but the director still
          // loads its document and opens its preview directory asynchronously.
          final director = find.byType(ScreenplayDirectorWorkspace);
          final waitingForDirector = Stopwatch()..start();
          while (director.evaluate().isEmpty &&
              waitingForDirector.elapsed < const Duration(seconds: 5)) {
            await tester.runAsync(
              () async =>
                  Future<void>.delayed(const Duration(milliseconds: 20)),
            );
            await tester.pump();
          }
          await tester.pumpAndSettle();
          expect(director, findsOneWidget);
          final directorBack = find.descendant(
            of: find.byType(DirectorHeader),
            matching: find.byTooltip('Back'),
          );
          final directorExport = find.byKey(const ValueKey('director-export'));
          safe(directorBack);
          safe(directorExport);
          expect(
            find.byKey(const ValueKey('canvas-work-title-label')),
            findsNothing,
          );
          expect(find.byType(ProductionScreenplayStyle), findsNothing);
          await tester.tap(directorExport);
          await tester.pumpAndSettle();
          expect(find.text('Screenshot'), findsOneWidget);
          expect(find.text('Video'), findsOneWidget);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          await tester.tap(directorBack);
          await tester.pumpAndSettle();
          expect(find.byType(DirectorHeader), findsNothing);
          expect(
            find.byKey(const ValueKey('canvas-work-title-label')),
            findsOneWidget,
          );
          expect(find.byType(ProductionBoard), findsOneWidget);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await db.close();
          await app.close();
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  }

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    for (final width in [640.0, 1280.0]) {
      testWidgets(
        '$platform canvas header at width $width keeps title baseline and commits rename',
        (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          tester.view.physicalSize = Size(width, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final app = AppDatabase.forTest(NativeDatabase.memory());
          final db = NovelContentDatabase.forTest(NativeDatabase.memory());
          await ScreenplayService(db).createCanvasStructure();
          await app.novelDao.create(
            id: 'canvas',
            title: 'Canvas title',
            description: '',
            contentKind: contentKindCanvas,
            contentDatabasePath: db.filePath,
          );
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                appDatabaseProvider.overrideWithValue(app),
                appSettingsDatabaseProvider.overrideWithValue(app),
                novelContentDatabaseProvider(db.filePath).overrideWithValue(db),
              ],
              child: directorTestApp(
                const WorkspaceEditorPage(novelId: 'canvas'),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(CanvasWorkPage), findsOneWidget);
          final title = tester.getRect(
            find.byKey(const ValueKey('canvas-work-title-label')),
          );
          expect(
            title.center.dy,
            closeTo(DesktopWindowFrame.titleBarHeight / 2, 1),
          );
          final titleCenter = DesktopWindowFrame.titleBarHeight / 2;
          final specs = tester.getRect(find.byType(ProductionSpecChip));
          final style = tester.getRect(find.byType(ProductionScreenplayStyle));
          expect(specs.center.dy, closeTo(titleCenter, 1));
          expect(style.center.dy, closeTo(titleCenter, 1));
          if (platform != TargetPlatform.macOS) {
            final captionButtons = Rect.fromLTWH(
              width - DesktopWindowFrame.windowsCaptionButtonsWidth,
              0,
              DesktopWindowFrame.windowsCaptionButtonsWidth,
              DesktopWindowFrame.titleBarHeight,
            );
            expect(specs.overlaps(captionButtons), isFalse);
            expect(style.overlaps(captionButtons), isFalse);
            expect(specs.right, lessThanOrEqualTo(captionButtons.left));
          }
          await tester.tap(find.byType(ProductionSpecChip));
          await tester.pumpAndSettle();
          for (final label in ['9:16', '1080P']) {
            await tester.tap(
              find.descendant(
                of: find.byType(ProductionSpecPanel),
                matching: find.text(label),
              ),
            );
            await tester.pumpAndSettle();
          }
          final defaults = (await db.screenplayDao.getRoot())!;
          expect((defaults.ratio, defaults.resolution), ('9:16', '1080p'));
          await tester.tapAt(specs.center);
          await tester.pumpAndSettle();
          expect(find.byType(ProductionSpecPanel), findsNothing);
          final chip = find.byType(ProductionSpecChip);
          for (final label in ['9:16', '1080P']) {
            expect(
              find.descendant(of: chip, matching: find.textContaining(label)),
              findsOneWidget,
            );
          }
          expect(tester.getRect(chip).right, lessThanOrEqualTo(specs.right));
          expect(
            find.byType(ProductionScreenplayStyle).hitTestable(),
            findsOneWidget,
          );
          await app.novelDao.create(
            id: 'taken',
            title: 'Taken',
            description: '',
          );
          await tester.tap(find.byTooltip('Rename'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('canvas-work-title')),
            'Taken',
          );
          await tester.tap(find.byTooltip('Save'));
          await tester.pumpAndSettle();
          expect((await app.novelDao.get('canvas'))!.title, 'Canvas title');
          expect(
            find.byKey(const ValueKey('canvas-work-title')),
            findsOneWidget,
          );
          expect(tester.takeException(), isNull);
          await tester.tap(find.byKey(const ValueKey('canvas-work-title')));
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(
              text: '画布新标题',
              selection: TextSelection.collapsed(offset: 5),
              composing: TextRange(start: 0, end: 5),
            ),
          );
          await tester.pump();
          expect(FocusManager.instance.primaryFocus?.hasFocus, true);
          tester.testTextInput.updateEditingValue(
            const TextEditingValue(
              text: '画布新标题',
              selection: TextSelection.collapsed(offset: 5),
            ),
          );
          await tester.pump();
          expect(FocusManager.instance.primaryFocus?.hasFocus, true);
          await tester.tap(find.byTooltip('Save'));
          await tester.pumpAndSettle();
          expect((await app.novelDao.get('canvas'))!.title, '画布新标题');
          expect(find.text('画布新标题'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
          await db.close();
          await app.close();
          debugDefaultTargetPlatformOverride = null;
        },
      );
    }
  }
}
