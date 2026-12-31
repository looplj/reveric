// 职责: 验证首页四种创作模式快速创建、按模式文件上传与画布导入编排、桌面与移动首页交互及缺失模型引导。
// 关联文件:
//   lib/shared/services/home_quick_create.dart
//   lib/shared/services/home_attachment_picker.dart
//   lib/shared/widgets/home/mode_switcher.dart
//   lib/shared/widgets/home/start_composer.dart
//   lib/desktop/widgets/home/start_panel.dart
//   lib/mobile/pages/home_page.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/i18n.md

import 'dart:convert';

import 'package:cross_file/cross_file.dart';
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/desktop/widgets/home/start_panel.dart';
import 'package:reveric/mobile/pages/home_page.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import '../../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/models/content_kind.dart';
import 'package:reveric/shared/models/content_status.dart';
import 'package:reveric/shared/models/novel_cover_input.dart';
import 'package:reveric/shared/models/novel_type.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/anonymous_reporting_providers.dart';
import 'package:reveric/shared/providers/device_id_providers.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/anonymous_outbox_service.dart';
import 'package:reveric/shared/services/device_id_service.dart';
import 'package:reveric/shared/services/home_attachment_picker.dart';
import 'package:reveric/shared/services/home_quick_create.dart';
import 'package:reveric/shared/services/novel_commands.dart';
import 'package:reveric/shared/services/novel_import.dart'
    show novelDistillationKickoffPrompt;
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/annual_report/entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  group('HomeQuickCreateOrchestrator', () {
    test(
      'dispatches novel, short drama, image and video modes with matching work kinds and uploads',
      () async {
        final commands = _FakeNovelCommands();
        final importedMediaCalls = <List<HomeStartAttachment>>[];
        final orchestrator = HomeQuickCreateOrchestrator(
          commands,
          importCanvasMedia: ({required novelId, required mediaFiles}) async {
            importedMediaCalls.add(mediaFiles);
          },
        );

        // 1) 小说：支持仅上传文本开书。
        final textAttachment = HomeStartAttachment(
          file: XFile.fromData(
            Uint8List.fromList(utf8.encode('第一章 设定草稿')),
            name: 'outline.txt',
          ),
          name: 'outline.txt',
          kind: HomeUploadKind.text,
        );
        final novel = await orchestrator.create(
          mode: HomeCreationMode.novel,
          idea: '',
          attachments: [textAttachment],
          untitledNovelTitle: 'Untitled Novel',
          defaultScreenplayTitle: 'Untitled Screenplay',
          defaultCanvasTitle: 'Untitled Canvas',
          kickoffTitle: 'Novel',
        );
        expect(novel.novelId, 'novel_1');
        expect(novel.contentKind, contentKindNovel);
        expect(novel.kickoffPrompt, isNull);
        expect(novel.handoff, isNotNull);
        expect(novel.handoff!.autoSend, isTrue);
        expect(novel.handoff!.files.map((f) => f.name), ['outline.txt']);
        expect(novel.handoff!.content, contains('创作向导'));
        expect(commands.calls.last, 'createQuickStartNovel:Untitled Novel');

        // 1b) 蒸馏小说提示词不包一层「创作向导」，原样透传给写作风格蒸馏流程，且保留所选模型。
        final distill = await orchestrator.create(
          mode: HomeCreationMode.novel,
          idea: novelDistillationKickoffPrompt.trim(),
          attachments: [textAttachment],
          model: _modelOption(AiModelKind.chat),
          reasoningEffort: 'high',
          untitledNovelTitle: 'Untitled Novel',
          defaultScreenplayTitle: 'Untitled Screenplay',
          defaultCanvasTitle: 'Untitled Canvas',
          kickoffTitle: 'Novel',
        );
        expect(distill.handoff, isNotNull);
        expect(distill.handoff!.content, contains('writing-dna-skill'));
        expect(distill.handoff!.content, isNot(contains('创作向导')));
        expect(distill.handoff!.providerId, 'p1');
        expect(distill.handoff!.model, 'model-chat');
        expect(distill.handoff!.reasoningEffort, 'high');

        // 2) 短剧：纯文字灵感走 kickoffPrompt；带文本附件走 handoff。
        final drama = await orchestrator.create(
          mode: HomeCreationMode.short_drama,
          idea: '霸总闪婚反转',
          untitledNovelTitle: 'Untitled Novel',
          defaultScreenplayTitle: 'Untitled Screenplay',
          defaultCanvasTitle: 'Untitled Canvas',
          kickoffTitle: 'Short Drama',
        );
        expect(drama.novelId, 'screenplay_1');
        expect(drama.contentKind, contentKindScreenplay);
        expect(drama.kickoffPrompt, contains('短剧剧本'));
        expect(drama.kickoffPrompt, contains('霸总闪婚反转'));
        expect(drama.kickoffPrompt, isNot(contains('全部由 AI 自己决定')));
        expect(drama.handoff, isNull);

        // 3) 图像：创建画布、把图片放到画布，不重复附带到对话 files。
        final imageAttachment = HomeStartAttachment(
          file: XFile.fromData(Uint8List.fromList([1, 2, 3]), name: 'ref.png'),
          name: 'ref.png',
          kind: HomeUploadKind.image,
        );
        final imageWork = await orchestrator.create(
          mode: HomeCreationMode.image,
          idea: '国风剑客立绘',
          attachments: [imageAttachment],
          untitledNovelTitle: 'Untitled Novel',
          defaultScreenplayTitle: 'Untitled Screenplay',
          defaultCanvasTitle: 'Untitled Canvas',
          kickoffTitle: 'Image',
        );
        expect(imageWork.novelId, 'canvas_1');
        expect(imageWork.contentKind, contentKindCanvas);
        expect(imageWork.handoff, isNotNull);
        expect(imageWork.handoff!.autoSend, isTrue);
        expect(imageWork.handoff!.files, isEmpty);
        expect(imageWork.handoff!.content, startsWith('生成图像：国风剑客立绘'));
        expect(imageWork.handoff!.content, contains('查看画布上已有内容'));
        expect(imageWork.handoff!.content, isNot(contains('暂不盲目发起')));
        expect(importedMediaCalls.last.map((e) => e.name), ['ref.png']);

        // 4) 视频：创建画布，图片与视频都放画布节点，对话 files 仅带文本附件。
        final videoAttachment = HomeStartAttachment(
          file: XFile.fromData(Uint8List.fromList([4, 5, 6]), name: 'clip.mp4'),
          name: 'clip.mp4',
          kind: HomeUploadKind.video,
        );
        final videoWork = await orchestrator.create(
          mode: HomeCreationMode.video,
          idea: '赛博雨夜追逐',
          attachments: [textAttachment, imageAttachment, videoAttachment],
          untitledNovelTitle: 'Untitled Novel',
          defaultScreenplayTitle: 'Untitled Screenplay',
          defaultCanvasTitle: 'Untitled Canvas',
          kickoffTitle: 'Video',
        );
        expect(videoWork.novelId, 'canvas_1');
        expect(videoWork.contentKind, contentKindCanvas);
        expect(videoWork.handoff, isNotNull);
        expect(videoWork.handoff!.autoSend, isTrue);
        expect(videoWork.handoff!.files.map((f) => f.name), ['outline.txt']);
        expect(videoWork.handoff!.content, contains('查看画布上已有内容'));
        expect(importedMediaCalls.last.map((e) => e.name), [
          'ref.png',
          'clip.mp4',
        ]);
      },
    );

    test('rolls back newly created canvas when media import fails', () async {
      final commands = _FakeNovelCommands();
      final orchestrator = HomeQuickCreateOrchestrator(
        commands,
        importCanvasMedia: ({required novelId, required mediaFiles}) async {
          throw StateError('corrupt video');
        },
      );
      final videoAttachment = HomeStartAttachment(
        file: XFile.fromData(Uint8List.fromList([1]), name: 'bad.mp4'),
        name: 'bad.mp4',
        kind: HomeUploadKind.video,
      );
      await expectLater(
        orchestrator.create(
          mode: HomeCreationMode.video,
          idea: '',
          attachments: [videoAttachment],
          untitledNovelTitle: 'Untitled',
          defaultScreenplayTitle: 'Untitled Screenplay',
          defaultCanvasTitle: 'Untitled Canvas',
          kickoffTitle: 'Video',
        ),
        throwsStateError,
      );
      expect(commands.calls, [
        'createCanvas:Untitled Canvas',
        'deleteNovel:canvas_1',
      ]);
    });

    test('rejects blank ideas without attachments', () async {
      final orchestrator = HomeQuickCreateOrchestrator(_FakeNovelCommands());
      await expectLater(
        orchestrator.create(
          mode: HomeCreationMode.novel,
          idea: '   \n ',
          untitledNovelTitle: 'Untitled',
          defaultScreenplayTitle: 'Untitled Screenplay',
          defaultCanvasTitle: 'Untitled Canvas',
          kickoffTitle: 'Novel',
        ),
        throwsArgumentError,
      );
    });

    test('defines expected allowed upload kinds and type groups per mode', () {
      expect(HomeCreationMode.novel.allowedUploadKinds, [HomeUploadKind.text]);
      expect(HomeCreationMode.short_drama.allowedUploadKinds, [
        HomeUploadKind.text,
      ]);
      expect(HomeCreationMode.image.allowedUploadKinds, [HomeUploadKind.image]);
      expect(HomeCreationMode.video.allowedUploadKinds, [
        HomeUploadKind.image,
        HomeUploadKind.text,
        HomeUploadKind.video,
      ]);

      final imageGroup = homeUploadTypeGroupForMode(
        HomeCreationMode.image,
        label: 'Image',
      );
      expect(
        imageGroup.extensions,
        containsAll(['png', 'jpg', 'jpeg', 'webp']),
      );
      expect(imageGroup.extensions, isNot(contains('txt')));
      expect(imageGroup.extensions, isNot(contains('mp4')));

      final videoGroup = homeUploadTypeGroupForMode(
        HomeCreationMode.video,
        label: 'Files',
      );
      expect(
        videoGroup.extensions,
        containsAll(['png', 'txt', 'md', 'mp4', 'mov']),
      );
    });
  });

  testWidgets(
    'desktop HomeStartPanel handles all 4 modes, mode-scoped uploads, missing model hints and recent works',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);
      HomeCreationMode? submittedMode;
      String? submittedIdea;
      List<HomeStartAttachment> submittedAttachments = const [];
      Novel? openedWork;
      String? openedLibrary;
      var modelConfigClicks = 0;
      final outbox = _HomeClickOutbox();

      final recent = [
        _work(id: 'n1', title: 'Starlight Chronicle', kind: contentKindNovel),
        _work(id: 's1', title: 'Midnight Twist', kind: contentKindScreenplay),
        _work(id: 'c1', title: 'Neon Rain Cut', kind: contentKindCanvas),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appSettingsDatabaseProvider.overrideWithValue(db),
            anonymousReportingConsentProvider.overrideWith(
              _EnabledReportingConsent.new,
            ),
            deviceIdServiceProvider.overrideWith((_) => _TestDeviceIdService()),
            anonymousOutboxServiceProvider.overrideWithValue(outbox),
            availableAiModelsProvider.overrideWithValue(const []),
            defaultAiModelOptionIdProvider(
              AiModelKind.chat,
            ).overrideWithValue(null),
            availableAiModelOptionsByKindProvider(
              AiModelKind.chat,
            ).overrideWithValue(const []),
            availableAiModelOptionsByKindProvider(
              AiModelKind.image,
            ).overrideWithValue(const []),
            availableAiModelOptionsByKindProvider(
              AiModelKind.video,
            ).overrideWithValue(const []),
          ],
          child: _wrap(
            HomeStartPanel(
              novelsAsync: AsyncData(recent),
              onStartCreate:
                  (mode, idea, attachments, {model, reasoningEffort}) async {
                    submittedMode = mode;
                    submittedIdea = idea;
                    submittedAttachments = attachments;
                    return true;
                  },
              onOpenNovel: (work) => openedWork = work,
              onOpenLibrary: (kind) => openedLibrary = kind,
              onOpenModelSettings: () => modelConfigClicks++,
              pickAttachments:
                  ({
                    required mode,
                    required existing,
                    required pickerLabel,
                  }) async {
                    return switch (mode) {
                      HomeCreationMode.image => HomeAttachmentPickResult(
                        accepted: [
                          HomeStartAttachment(
                            file: XFile.fromData(
                              Uint8List.fromList([1, 2]),
                              name: 'poster.png',
                            ),
                            name: 'poster.png',
                            kind: HomeUploadKind.image,
                          ),
                        ],
                      ),
                      _ => HomeAttachmentPickResult(
                        accepted: [
                          HomeStartAttachment(
                            file: XFile.fromData(
                              Uint8List.fromList(utf8.encode('draft')),
                              name: 'story.txt',
                            ),
                            name: 'story.txt',
                            kind: HomeUploadKind.text,
                          ),
                        ],
                      ),
                    };
                  },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 小说模式只提醒缺少聊天模型，且可跳转模型配置；不再展示 Enter 发送提示；蒸馏小说胶囊复用已有蒸馏提示词。
      expect(find.text('Enter to start'), findsNothing);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('home_missing_model_hint')))
            .data,
        'Not configured: chat model',
      );
      expect(
        find.byKey(const ValueKey('home_go_model_config')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('home_go_model_config')));
      await tester.pump();
      expect(modelConfigClicks, 1);
      expect(find.text('Distill Novel'), findsOneWidget);
      await tester.tap(find.text('Distill Novel'));
      await tester.pumpAndSettle();
      expect(outbox.eventTypes, isEmpty);
      expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('home_start_input')))
            .controller!
            .text,
        novelDistillationKickoffPrompt.trim(),
      );
      await tester.enterText(
        find.byKey(const ValueKey('home_start_input')),
        '',
      );
      await tester.pump();

      // 切换到图像模式：提醒缺聊天和图像模型，上传图片后切到视频保留图片，切到小说自动清理。
      await tester.tap(find.byKey(const ValueKey('home_mode_image')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('home_missing_model_hint')))
            .data,
        'Not configured: chat model, image model',
      );
      await tester.tap(find.byKey(const ValueKey('home_start_upload')));
      await tester.pumpAndSettle();
      expect(find.text('poster.png'), findsOneWidget);
      expect(outbox.eventTypes, isEmpty);

      // 切到视频：兼容图片保留；允许不输文字直接提交附件。
      await tester.tap(find.byKey(const ValueKey('home_mode_video')));
      await tester.pumpAndSettle();
      expect(find.text('poster.png'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('home_start_submit')));
      await tester.pumpAndSettle();
      expect(outbox.eventTypes, contains('home_start_submit_video'));
      expect(submittedMode, HomeCreationMode.video);
      expect(submittedIdea, isEmpty);
      expect(submittedAttachments.map((a) => a.name), ['poster.png']);
      // 提交成功后附件清空。
      expect(find.text('poster.png'), findsNothing);

      // 切回图像再上传图片，再切到小说应自动移除不兼容图片。
      await tester.tap(find.byKey(const ValueKey('home_mode_image')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home_start_upload')));
      await tester.pumpAndSettle();
      expect(find.text('poster.png'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('home_mode_novel')));
      await tester.pumpAndSettle();
      expect(find.text('poster.png'), findsNothing);

      // 切换到短剧：提醒三类模型，点击灵感胶囊填充再提交。
      await tester.tap(find.byKey(const ValueKey('home_mode_short_drama')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('home_missing_model_hint')))
            .data,
        'Not configured: chat model, image model, video model',
      );
      expect(find.text('Rebirth revenge'), findsOneWidget);
      await tester.tap(find.text('Rebirth revenge'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('home_start_submit')));
      await tester.pumpAndSettle();
      expect(outbox.eventTypes, [
        'home_start_submit_video',
        'home_start_submit_short_drama',
      ]);
      expect(submittedMode, HomeCreationMode.short_drama);
      expect(submittedIdea, isNotEmpty);

      // 最近作品点击与库快捷跳转。
      await tester.tap(find.text('Midnight Twist'));
      await tester.pump();
      expect(openedWork?.id, 's1');
      await tester.tap(find.text('Canvas (1)'));
      await tester.pump();
      expect(openedLibrary, contentKindCanvas);
      expect(outbox.eventTypes, [
        'home_start_submit_video',
        'home_start_submit_short_drama',
      ]);

      expect(tester.takeException(), isNull);
      expect(
        tester
            .widget<AnnualReportEntry>(find.byType(AnnualReportEntry))
            .seasonal,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  testWidgets(
    'mobile HomePage renders all 4 modes, upload button and mode-specific missing models',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final db = AppDatabase.forTest(NativeDatabase.memory());
      addTearDown(db.close);

      final recent = [
        _work(id: 'n1', title: 'Mobile Novel', kind: contentKindNovel),
      ];
      final outbox = _HomeClickOutbox();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appSettingsDatabaseProvider.overrideWithValue(db),
            anonymousReportingConsentProvider.overrideWith(
              _EnabledReportingConsent.new,
            ),
            deviceIdServiceProvider.overrideWith((_) => _TestDeviceIdService()),
            anonymousOutboxServiceProvider.overrideWithValue(outbox),
            availableAiModelsProvider.overrideWithValue([
              _modelOption(AiModelKind.chat),
            ]),
            defaultAiModelOptionIdProvider(
              AiModelKind.chat,
            ).overrideWithValue('p1::model-chat'),
            availableAiModelOptionsByKindProvider(
              AiModelKind.chat,
            ).overrideWithValue([_modelOption(AiModelKind.chat)]),
            availableAiModelOptionsByKindProvider(
              AiModelKind.image,
            ).overrideWithValue([_modelOption(AiModelKind.image)]),
            availableAiModelOptionsByKindProvider(
              AiModelKind.video,
            ).overrideWithValue(const []),
            novelsProvider(
              localSource,
            ).overrideWith((ref) => Stream.value(recent)),
          ],
          child: _wrap(const MobileHomePage()),
        ),
      );
      await tester.pumpAndSettle();

      // 小说模式已配聊天模型时不显示未配置提示，展示上传文本与发送左侧的模型选择。
      expect(find.byKey(const ValueKey('home_go_model_config')), findsNothing);
      expect(find.byKey(const ValueKey('home_start_upload')), findsOneWidget);
      expect(find.text('model-chat'), findsOneWidget);
      expect(find.text('Mobile Novel'), findsOneWidget);

      // 切到图像模式：聊天与图像模型都已配，不提示缺视频模型。
      await tester.tap(find.byKey(const ValueKey('home_mode_image')));
      await tester.pumpAndSettle();
      expect(outbox.eventTypes, isEmpty);
      expect(find.byKey(const ValueKey('home_go_model_config')), findsNothing);
      expect(find.text('Wuxia character'), findsOneWidget);

      // 切到短剧与视频模式后，只提醒缺失的视频模型。
      await tester.tap(find.byKey(const ValueKey('home_mode_short_drama')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('home_missing_model_hint')))
            .data,
        'Not configured: video model',
      );

      await tester.tap(find.byKey(const ValueKey('home_mode_video')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('home_missing_model_hint')))
            .data,
        'Not configured: video model',
      );
      expect(find.text('Neon rain chase'), findsOneWidget);
      expect(tester.takeException(), isNull);
      expect(
        tester
            .widget<AnnualReportEntry>(find.byType(AnnualReportEntry))
            .seasonal,
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );
}

AiModelOption _modelOption(AiModelKind kind) {
  return AiModelOption(
    providerId: 'p1',
    providerDisplayName: 'Provider',
    model: 'model-${kind.name}',
    kind: kind,
  );
}

Widget _wrap(Widget child) {
  return EasyLocalization(
    supportedLocales: const [Locale('en')],
    path: 'assets/translations',
    assetLoader: const TestMergingAssetLoader(),
    fallbackLocale: const Locale('en'),
    startLocale: const Locale('en'),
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
}

Novel _work({required String id, required String title, required String kind}) {
  final now = DateTime(2026, 12, 16, 12);
  return Novel(
    id: id,
    title: title,
    authorName: '',
    description: '',
    status: contentStatusInProgress,
    type: novelTypeOriginal,
    contentKind: kind,
    wordCount: 0,
    draft: false,
    category: '',
    tags: const [],
    createdAt: now,
    updatedAt: now,
    deletedAt: notDeletedSentinel,
  );
}

class _EnabledReportingConsent extends AnonymousReportingConsent {
  @override
  Future<bool> build() async => true;
}

class _HomeClickOutbox extends Fake implements AnonymousOutboxService {
  final eventTypes = <String>[];

  @override
  bool get canEnqueue => true;

  @override
  Future<void> enqueue(AnonymousOutboxEventInput input) async {
    eventTypes.add(input.payload['event_type'] as String);
  }
}

class _TestDeviceIdService extends DeviceIdService {
  @override
  Future<String> getOrCreate() async => 'anonymous-test-device';
}

final class _FakeNovelCommands implements NovelCommands {
  final List<String> calls = [];

  @override
  Future<String> createQuickStartNovel({required String untitledTitle}) async {
    calls.add('createQuickStartNovel:$untitledTitle');
    return 'novel_1';
  }

  @override
  Future<String> createQuickStartScreenplay({
    required String defaultTitle,
  }) async {
    calls.add('createQuickStartScreenplay:$defaultTitle');
    return 'screenplay_1';
  }

  @override
  Future<String> createCanvas({required String defaultTitle}) async {
    calls.add('createCanvas:$defaultTitle');
    return 'canvas_1';
  }

  @override
  Future<String> createNovel({
    required String title,
    required String description,
    String? authorName,
    String? coverSourcePath,
    List<String>? tags,
    String? category,
    String? type,
    String contentKind = contentKindNovel,
    String? sourceNovelId,
    int? plannedEpisodeCount,
    bool setNovelOnboardingEligible = true,
    bool draft = false,
  }) async => 'work_1';

  @override
  Future<void> clearNovelDraft(WorkRef work) async {}

  @override
  Future<void> deleteNovel(WorkRef work) async {
    calls.add('deleteNovel:${work.workId}');
  }

  @override
  Future<void> updateNovel({
    required WorkRef work,
    Optional<String> title = const Optional.absent(),
    Optional<String> description = const Optional.absent(),
    Optional<String> authorName = const Optional.absent(),
    Optional<String> category = const Optional.absent(),
    Optional<List<String>> tags = const Optional.absent(),
    Optional<String> type = const Optional.absent(),
    Optional<String?> sourceNovelId = const Optional.absent(),
    Optional<NovelCoverInput?> cover = const Optional.absent(),
  }) async {}

  @override
  Future<void> updateNovelStatus({
    required WorkRef work,
    required String status,
  }) async {}
}
