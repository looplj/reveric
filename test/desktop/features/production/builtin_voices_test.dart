// 职责: 验证桌面内置音色的完整列表、取消和选择返回全局共享内置资产路径。
// 关联文件:
//   lib/desktop/features/production/builtin_voices.dart
//   lib/desktop/features/production/asset_picker.dart
//   lib/shared/services/production/builtin_voice_orchestrator.dart
import 'dart:io';
import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/desktop/features/production/builtin_voices.dart';
import 'package:reveric/shared/database/app_database.dart' as app;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/production/builtin_voices.dart';
import 'package:reveric/shared/services/production/canvas_service.dart';
import 'package:reveric/shared/services/production/ffmpeg_runner.dart';
import 'package:reveric/shared/services/production/library_service.dart';
import 'package:reveric/shared/services/production/media_service.dart';
import 'package:reveric/shared/services/storyboard/service.dart';
import '../../director/harness.dart';

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(initializeDirectorTest);
  testWidgets(
    'built-in voice selection returns the shared bundled asset while cancel stays empty',
    (tester) async {
      final root = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('builtin-picker-'),
      ))!;
      final appDb = app.AppDatabase.forTest(NativeDatabase.memory());
      final db = NovelContentDatabase.forTest(NativeDatabase.memory());
      final service = ProductionCanvasService(
        StoryboardService(db),
        MediaLibraryService(appDb, MediaService(FfmpegRunner()), root),
        'work',
      );
      app.AssetRow? selected;
      try {
        await tester.runAsync(() => appDb.customSelect('SELECT 1').get());
        await tester.pumpWidget(
          directorTestApp(
            Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  selected = await pickProductionBuiltinVoice(context, service);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(find.text('Built-in voices'), findsOneWidget);
        expect(find.text('Warm female'), findsOneWidget);
        expect(find.text('Weathered elder'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('builtin-voice-clear-boy')),
          findsOneWidget,
        );
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(selected, isNull);
        expect(
          await tester.runAsync(() => appDb.select(appDb.assets).get()),
          isEmpty,
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Warm female'));
        await tester.pump();
        expect(
          await tester.runAsync(() => appDb.select(appDb.assets).get()),
          isEmpty,
        );
        await tester.runAsync(() => tester.tap(find.text('Confirm')));
        for (var i = 0; i < 30 && selected == null; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          await tester.pump();
        }
        expect(selected, isNotNull);
        await tester.pumpAndSettle();
        expect(selected!.id, productionBuiltinVoices.first.assetId);
        expect(selected!.source, 'bundled');
        expect(selected!.type, 'audio');
        expect(selected!.novelId, isNull);
        expect(selected!.inLibrary, isTrue);
        expect(selected!.isProtectedBuiltin, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await appDb.close();
        await db.close();
        await tester.runAsync(() => root.delete(recursive: true));
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
    }),
  );
}
