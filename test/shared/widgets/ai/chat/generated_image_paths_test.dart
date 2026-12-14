// 职责: 验证聊天会话图片的显示、预览与隔离，以及生成图片按资产 ID 应用为头像或照片。
// 关联文件:
//   lib/shared/widgets/ai/chat/inline_image.dart
//   lib/shared/widgets/ai/chat/chat_message_view.dart
//   lib/shared/widgets/ai/tools/character_image_tool_card.dart
//   lib/shared/services/image_library_service.dart
//   lib/shared/utils/storage_paths.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/workspace.json
//   assets/translations/zh-CN/workspace.json
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/database/app_database.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/ai_chat_models.dart';
import 'package:reveric/shared/models/asset_purpose.dart';
import 'package:reveric/shared/providers/ai_providers.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/image_library_service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/utils/storage_paths.dart';
import 'package:reveric/shared/widgets/ai/chat/chat_message_view.dart';
import 'package:reveric/shared/widgets/ai/chat/ui_message.dart';
import 'package:reveric/shared/widgets/ai/tools/character_image_tool_card.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const relative = 'file_workspaces/work/images/generated.png';
  late Directory root;
  late File source;
  late AppDatabase database;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() async {
    rootBundle.clear();
    root = await Directory.systemTemp.createTemp('generated-image-paths-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => root.path);
    await RevericPaths.initialize();
    source = File(p.join(root.path, relative));
    await source.parent.create(recursive: true);
    await source.writeAsBytes(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
    );
    database = AppDatabase.forTest(NativeDatabase.memory());
  });
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await database.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  Widget markdown(String content, {bool readOnly = false}) => _wrap(
    ChatMessageView(
      novelId: 'work',
      activeSessionId: 'ai_session_current',
      readOnly: readOnly,
      message: UIMessage(
        id: 'reply',
        role: AiMessageRole.assistant,
        type: AiMessageType.text,
        content: content,
        blocks: [AiTextBlock(id: 'text', text: content)],
        isStreaming: false,
        isStreamingTail: false,
        sourceIds: const ['reply'],
      ),
    ),
  );

  Future<void> waitForImages(
    WidgetTester tester,
    Finder finder,
    int count,
  ) async {
    // 文件系统 IO 由真实事件循环完成，pumpAndSettle 只能等待渲染帧。
    for (var i = 0; i < 100 && finder.evaluate().length < count; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(finder, findsNWidgets(count));
  }

  testWidgets(
    'assistant Markdown displays a session frame from the configured workspace',
    (tester) async {
      const path = 'sessions/ai_session_current/file_frame.png';
      final workspace = Directory(p.join(root.path, 'custom'));
      final frame = File(p.join(workspace.path, 'file_workspaces/work', path));
      frame.parent.createSync(recursive: true);
      source.copySync(frame.path);
      await tester.runAsync(
        () => RevericPaths.initialize(fileWorkspaceParent: workspace.path),
      );
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      final image = FileImage(File(frame.resolveSymbolicLinksSync()));
      await tester.runAsync(
        () => precacheImage(image, tester.element(find.byType(SizedBox).first)),
      );
      const remote = NetworkImage('https://example.com/remote.png');
      final bitmap = (await tester.runAsync(() => createTestImage()))!;
      imageCache.putIfAbsent(
        remote,
        () => OneFrameImageStreamCompleter(
          Future.value(ImageInfo(image: bitmap)),
        ),
      );
      const content =
          '第 35 秒\n\n![接缝检查]($path)\n\n![对照](https://example.com/remote.png)';
      await tester.pumpWidget(markdown(content));
      await tester.pumpAndSettle();
      await waitForImages(tester, find.image(image), 1);
      expect(find.image(remote), findsOneWidget);
      expect(
        tester
            .widget<RawImage>(
              find.descendant(
                of: find.image(image),
                matching: find.byType(RawImage),
              ),
            )
            .image,
        isNotNull,
      );
      await tester.tap(find.image(image));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.image(image), findsNWidgets(2));
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsNothing);
      await tester.pumpWidget(markdown(content, readOnly: true));
      await tester.pumpAndSettle();
      expect(find.image(image), findsNothing);
      expect(find.image(remote), findsNothing);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.android,
    }),
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'assistant Markdown rejects other sessions, traversal and missing images',
    (tester) async {
      final other = File(
        p.join(root.path, 'file_workspaces/work/sessions/other/frame.png'),
      );
      other.parent.createSync(recursive: true);
      source.copySync(other.path);
      await tester.pumpWidget(
        markdown(
          '![](file_workspaces/other/sessions/ai_session_current/frame.png)\n\n'
          '![](file:///tmp/frame.png)\n\n'
          '![](sessions/other/frame.png)\n\n'
          '![](sessions/ai_session_current/../other/frame.png)\n\n'
          '![](sessions/ai_session_current/missing.jpg)',
        ),
      );
      await tester.pumpAndSettle();
      await waitForImages(tester, find.text('File unavailable'), 5);
      expect(
        find.image(FileImage(File(other.resolveSymbolicLinksSync()))),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.android,
    TargetPlatform.iOS,
  ]) {
    testWidgets(
      '$platform renders stored image paths and applies registered assets',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        expect(File(relative).existsSync(), isFalse);
        // Start file decoding outside FakeAsync before Image can cache its future.
        await tester.pumpWidget(const MaterialApp(home: SizedBox()));
        await tester.runAsync(
          () => precacheImage(
            FileImage(source),
            tester.element(find.byType(SizedBox).first),
          ).timeout(const Duration(seconds: 10)),
        );
        final library = buildImageLibraryService(database);
        for (final (stored, tool, expectedCharacterId, expectedItemId, purpose)
            in [
              (
                relative,
                'GenerateAvatar',
                'character',
                null,
                AssetPurpose.avatar,
              ),
              (
                source.path,
                'GeneratePhoto',
                'character',
                null,
                AssetPurpose.photo,
              ),
              (relative, 'GeneratePhoto', null, 'item', AssetPurpose.photo),
            ]) {
          final registered = (await tester.runAsync(
            () => library.importFile(
              source.path,
              novelId: 'work',
              purpose: purpose,
            ),
          ))!;
          final assetCount = (await tester.runAsync(
            () => database.select(database.assets).get(),
          ))!.length;
          late Completer<AssetRow> applied;
          String? callbackAssetId;
          Future<void> apply(String assetId) async {
            callbackAssetId = assetId;
            try {
              applied.complete(
                (await database.imageAssetDao.getAsset(assetId))!,
              );
            } catch (error, stack) {
              applied.completeError(error, stack);
            }
          }

          final block = AiImageBlock(
            id: 'image',
            prompt: 'portrait',
            toolName: tool,
            localFilePath: stored,
            assetId: registered.id,
            characterId: expectedCharacterId,
            itemId: expectedItemId,
            status: AiImageStatus.success,
          );
          await tester.pumpWidget(
            _wrap(
              ChatMessageView(
                message: UIMessage(
                  id: 'message',
                  role: AiMessageRole.assistant,
                  type: AiMessageType.text,
                  content: '',
                  blocks: [block],
                  isStreaming: false,
                  isStreamingTail: false,
                  sourceIds: const ['message'],
                ),
                activeSessionId: null,
                onSetAsAvatar: (path, id) async {
                  expect(id, expectedCharacterId);
                  await apply(path);
                },
                onAddPhoto: (path, {characterId, itemId}) async {
                  expect(characterId, expectedCharacterId);
                  expect(itemId, expectedItemId);
                  await apply(path);
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
          final card = find.byType(AiCharacterImageToolCard);
          final images = tester
              .widgetList<Image>(
                find.descendant(of: card, matching: find.byType(Image)),
              )
              .where((image) => image.image is FileImage)
              .toList();
          expect(images, hasLength(1));
          expect((images.single.image as FileImage).file.path, source.path);
          await tester.pump();
          expect(
            tester
                .widgetList<RawImage>(
                  find.descendant(of: card, matching: find.byType(RawImage)),
                )
                .any((image) => image.image != null),
            isTrue,
          );
          final action = find.descendant(
            of: card,
            matching: find.byType(OutlinedButton),
          );
          expect(action, findsOneWidget);
          final asset = await tester.runAsync(() async {
            applied = Completer<AssetRow>();
            await tester.tap(action);
            return applied.future.timeout(const Duration(seconds: 10));
          });
          await tester.pumpAndSettle();
          expect(callbackAssetId, registered.id);
          expect(asset!.id, registered.id);
          expect(
            (await tester.runAsync(
              () => database.select(database.assets).get(),
            ))!.length,
            assetCount,
          );
          expect(asset.novelId, 'work');
          expect(block.localFilePath, stored);
          expect(tester.takeException(), isNull);
        }
        for (final missingPath in [
          'file_workspaces/work/images/missing.png',
          '/old-container/$relative',
        ]) {
          await tester.pumpWidget(
            _wrap(
              ChatMessageView(
                message: UIMessage(
                  id: 'missing',
                  role: AiMessageRole.assistant,
                  type: AiMessageType.text,
                  content: '',
                  blocks: [
                    AiImageBlock(
                      id: 'image',
                      prompt: 'missing',
                      toolName: 'GenerateAvatar',
                      localFilePath: missingPath,
                      characterId: 'character',
                      status: AiImageStatus.success,
                    ),
                  ],
                  isStreaming: false,
                  isStreamingTail: false,
                  sourceIds: ['missing'],
                ),
                activeSessionId: null,
                onSetAsAvatar: (_, _) async =>
                    fail('Missing image must not be applied'),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.byType(OutlinedButton), findsNothing);
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
}

Widget _wrap(Widget child) => ProviderScope(
  overrides: [
    aiAgentAvatarPathProvider.overrideWithValue(''),
    isImageGenerationConfiguredProvider.overrideWithValue(true),
  ],
  child: EasyLocalization(
    supportedLocales: const [Locale('en')],
    path: 'assets/translations',
    assetLoader: const MergingAssetLoader(),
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
          child: Scaffold(
            body: TickerMode(
              enabled: false,
              child: SingleChildScrollView(child: child),
            ),
          ),
        ),
      ),
    ),
  ),
);
