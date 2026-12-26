// 职责: 验证移动地点编辑失败时保留草稿并拦截退出，成功后冲刷并返回。
// 关联文件:
//   lib/mobile/pages/location_editor_page.dart
//   lib/shared/services/maps_service.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/map_editor.json
//   assets/translations/zh-CN/map_editor.json
// 遵循的 Rules:
//   .agents/rules/testing.md
import 'dart:async';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/mobile/pages/location_editor_page.dart';
import 'package:reveric/mobile/pages/location_editor_save.dart';
import 'package:reveric/shared/database/app_database.dart' show AppDatabase;
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/models/optional.dart';
import 'package:reveric/shared/models/work_ref.dart';
import '../../helpers/test_asset_loader.dart';
import 'package:reveric/shared/providers/maps_providers.dart';
import 'package:reveric/shared/providers/novel_providers.dart';
import 'package:reveric/shared/providers/settings_providers.dart';
import 'package:reveric/shared/services/maps_service.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/md/reveric_markdown_editor.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

const _path = 'mobile-location-edit-test';
void main() {
  late AppDatabase app;
  late NovelContentDatabase db;
  late LocationsService service;
  late String id;
  final nav = GlobalKey<NavigatorState>();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() async {
    rootBundle.clear();
    db = NovelContentDatabase.forTest(NativeDatabase.memory());
    app = AppDatabase.forTest(NativeDatabase.memory());
    await app.novelDao.create(
      id: 'work',
      title: 'Map',
      description: '',
      contentDatabasePath: _path,
    );
    service = LocationsService(db);
    await service.createLocation(name: 'Taken', type: locationTypeWorld);
    id = await service.createLocation(
      name: 'Draft',
      description: 'Original',
      type: locationTypeWorld,
    );
  });
  tearDown(() async {
    await db.close();
    await app.close();
  });

  const computer = (source: (sourceId: 'pc'), workId: 'work');
  Future<void> mount(
    WidgetTester tester, {
    Stream<List<Location>>? remote,
  }) async {
    await tester.binding.setSurfaceSize(const Size(600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          if (remote != null)
            locationsProvider(computer).overrideWith((_) => remote),
          novelContentDatabaseProvider(_path).overrideWithValue(db),
          appDatabaseProvider.overrideWithValue(app),
          appSettingsDatabaseProvider.overrideWithValue(app),
          editorFontFamilyProvider.overrideWithValue('Georgia'),
          editorFontSizeProvider.overrideWithValue(16),
          editorLetterSpacingProvider.overrideWithValue(0),
          editorLineHeightProvider.overrideWithValue(1.8),
        ],
        child: EasyLocalization(
          supportedLocales: const [Locale('en')],
          path: 'assets/translations',
          assetLoader: const TestMergingAssetLoader(),
          fallbackLocale: const Locale('en'),
          startLocale: const Locale('en'),
          child: Builder(
            builder: (context) => MaterialApp(
              navigatorKey: nav,
              localizationsDelegates: context.revericLocalizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              theme: RevericThemeData.reveric.toThemeData(),
              builder: (_, child) =>
                  RevericTheme(data: RevericThemeData.reveric, child: child!),
              home: const Scaffold(body: Text('Home')),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => MobileLocationEditorPage(
          source: remote == null ? localSource : computer.source,
          novelId: 'work',
          locationId: id,
        ),
      ),
    );
    if (remote == null) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  Finder nameField() => find.descendant(
    of: find.byKey(const ValueKey('mobile_location_name_field')),
    matching: find.byType(TextField),
  );

  test(
    'flush saves the latest draft after an older pending rename fails',
    () async {
      final container = ProviderContainer.test(
        overrides: [
          appDatabaseProvider.overrideWithValue(app),
          novelContentDatabaseProvider(_path).overrideWithValue(db),
        ],
      );
      final work = localWorkRef('work');
      final writer = await container.read(mapCommandsProvider(work).future);
      final saver = LocationEditorSaveController(
        commands: () async => writer,
        target: (work: work, locationId: id),
        initialValues: (
          name: 'Draft',
          description: 'Original',
          type: locationTypeWorld,
          parentId: null,
        ),
        savedAt: null,
      );
      addTearDown(saver.dispose);
      final entered = Completer<void>();
      final release = Completer<void>();
      final heldTransaction = db.transaction(() async {
        entered.complete();
        await release.future;
      });
      await entered.future;
      saver.update((
        name: 'Taken',
        description: 'Older draft',
        type: locationTypeWorld,
        parentId: null,
      ));
      final saving = saver.flush();
      saver.update((
        name: 'Latest',
        description: 'Latest draft',
        type: locationTypeWorld,
        parentId: null,
      ));
      release.complete();
      await heldTransaction;
      expect(await saving, isTrue);
      final saved = (await service.getLocationById(id))!;
      expect(saved.name, 'Latest');
      expect(saved.description, 'Latest draft');
      expect(saver.isDirty, isFalse);
      expect(saver.failure, isNull);
    },
  );

  testWidgets(
    'remote location can go back during loading and after removal',
    (tester) async {
      final updates = StreamController<List<Location>>.broadcast();
      addTearDown(updates.close);
      await mount(tester, remote: updates.stream);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(BackButton), findsOneWidget);
      final original = (await service.getLocationById(id))!;
      updates.add([original]);
      await tester.pumpAndSettle();
      final name = tester.widget<TextField>(nameField()).controller!;
      final description = tester
          .widget<RevericMarkdownEditor>(find.byType(RevericMarkdownEditor))
          .controller;
      updates.add([
        original.copyWith(
          name: 'Updated',
          description: 'From desktop',
          type: locationTypeRegion,
          updatedAt: original.updatedAt.add(const Duration(seconds: 1)),
        ),
      ]);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(nameField()).controller, same(name));
      expect(name.text, 'Updated');
      expect(description.text, 'From desktop');
      updates.add([]);
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect((await service.getLocationById(id))!.name, 'Draft');
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets(
    'external description survives a rename during composition',
    (tester) async {
      await mount(tester);
      final field = nameField();
      await tester.showKeyboard(field);
      final controller = tester.widget<TextField>(field).controller!;
      const composing = TextEditingValue(
        text: 'hai',
        composing: TextRange(start: 0, end: 3),
        selection: TextSelection.collapsed(offset: 3),
      );
      controller.value = composing;
      await service.updateLocation(
        id: id,
        description: const Optional.present('External'),
        type: const Optional.present(locationTypeRegion),
      );
      await tester.pumpAndSettle();
      expect(controller.value, composing);
      final description = tester
          .widget<RevericMarkdownEditor>(find.byType(RevericMarkdownEditor))
          .controller;
      expect(description.text, 'External');
      controller.text = '海港';
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();
      final stored = (await service.getLocationById(id))!;
      expect(stored.name, '海港');
      expect(stored.description, 'External');
      expect(stored.type, locationTypeRegion);
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );

  testWidgets('duplicate draft blocks header and system back until corrected', (
    tester,
  ) async {
    await mount(tester);
    await tester.enterText(nameField(), 'Taken');
    tester
            .widget<RevericMarkdownEditor>(find.byType(RevericMarkdownEditor))
            .controller
            .text =
        'Unsaved description';
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(
      find.text('A location with this name already exists.'),
      findsOneWidget,
    );
    expect((await service.getLocationById(id))!.description, 'Original');
    await tester.tap(find.byKey(const ValueKey('mobile_location_back_button')));
    await tester.pumpAndSettle();
    expect(find.byType(MobileLocationEditorPage), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(MobileLocationEditorPage), findsOneWidget);
    expect(tester.widget<TextField>(nameField()).controller!.text, 'Taken');
    await tester.enterText(nameField(), 'Unique');
    await tester.tap(find.byKey(const ValueKey('mobile_location_back_button')));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    final saved = (await service.getLocationById(id))!;
    expect(saved.name, 'Unique');
    expect(saved.description, 'Unsaved description');
    expect(tester.takeException(), isNull);
  });
}
