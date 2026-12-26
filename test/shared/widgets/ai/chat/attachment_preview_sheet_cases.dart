// 职责: 验证移动端聊天文本与音频附件在底部弹层预览，桌面或图片预览仍保留原弹窗。
// 关联文件:
//   lib/shared/widgets/ai/chat/attachment_body.dart
//   lib/shared/providers/session_media.dart
//   lib/shared/widgets/production/playback_controls.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/en/common.json
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/i18n.md
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/widgets/sheet.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/models/ai_message_block.dart';
import 'package:reveric/shared/providers/session_media.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/ai/chat/attachment_body.dart';
import 'package:reveric/shared/widgets/production/playback_controls.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../../../../helpers/test_asset_loader.dart';

class _FakeMedia extends Fake implements SessionMedia {
  _FakeMedia(this.preview, this.audioPlayer);

  final SessionTextPreview preview;
  final _FakeAudioPlayer audioPlayer;

  @override
  Future<SessionTextPreview> text(AiAttachmentBlock block) async => preview;

  @override
  Future<VideoPlayerController> audio(AiAttachmentBlock block) async =>
      audioPlayer;
}

class _FakeAudioPlayer extends VideoPlayerController {
  _FakeAudioPlayer() : super.file(File('unused.mp3')) {
    value = const VideoPlayerValue(
      duration: Duration(seconds: 5),
      isInitialized: true,
    );
  }

  bool initialized = false;
  bool disposed = false;

  @override
  Future<void> initialize() async {
    initialized = true;
  }

  @override
  Future<void> play() async {
    value = value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
    value = value.copyWith(isPlaying: false);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await super.dispose();
  }
}

const _textBlocks = [
  AiTextBlock(id: 'text', text: 'Attachments'),
  AiAttachmentBlock(
    id: 'notes',
    name: 'notes.txt',
    path: 'notes.txt',
    mimeType: 'text/plain',
  ),
  AiAttachmentBlock(
    id: 'audio',
    name: 'audio.mp3',
    path: 'audio.mp3',
    mimeType: 'audio/mpeg',
  ),
];

Widget _wrap(Widget child, {required TargetPlatform platform}) {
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
        theme: RevericThemeData.reveric.toThemeData(platform: platform),
        builder: (_, routeChild) =>
            RevericTheme(data: RevericThemeData.reveric, child: routeChild!),
        home: Scaffold(body: child),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => rootBundle.clear());

  for (final size in [const Size(390, 844), const Size(844, 390)]) {
    testWidgets('mobile text attachment previews in a sheet at $size', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final longText = List.generate(
        60,
        (index) => 'line $index from desktop',
      ).join('\n');
      final media = _FakeMedia((
        text: longText,
        truncated: true,
      ), _FakeAudioPlayer());
      await tester.pumpWidget(
        _wrap(
          ChatAttachmentBody(blocks: _textBlocks, media: media),
          platform: TargetPlatform.android,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('[notes.txt]'));
      await tester.pumpAndSettle();

      expect(find.byType(MobileSheetScaffold), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      if (size.height >= size.width) {
        expect(find.byType(BottomSheet), findsOneWidget);
      } else {
        expect(find.byType(BottomSheet), findsNothing);
      }
      expect(find.text('notes.txt'), findsOneWidget);
      expect(
        find.textContaining('line 0 from desktop', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.text(tr(LocaleKeys.aiAttachmentPreviewTruncated)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(MobileSheetScaffold), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }

  testWidgets(
    'mobile audio attachment previews in a sheet and disposes player',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final player = _FakeAudioPlayer();
      final media = _FakeMedia((text: '', truncated: false), player);
      await tester.pumpWidget(
        _wrap(
          ChatAttachmentBody(blocks: _textBlocks, media: media),
          platform: TargetPlatform.android,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('[audio.mp3]'));
      await tester.pumpAndSettle();

      expect(find.byType(MobileSheetScaffold), findsOneWidget);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(PlaybackControls), findsOneWidget);
      expect(find.text('audio.mp3'), findsOneWidget);
      expect(player.initialized, isTrue);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(MobileSheetScaffold), findsNothing);
      expect(player.disposed, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
