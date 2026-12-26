// 职责: 校验素材库的搜索与放置、首笔布景撤销和本机 GLB 恢复。
// 关联文件:
//   lib/shared/widgets/director/panels/props.dart
//   lib/shared/services/director/session.dart
//   lib/shared/widgets/director/prop_content.dart
//   lib/shared/widgets/director/inspector/attachment.dart
//   test/desktop/director/harness.dart
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_scene/scene.dart' show Node;
import 'package:material_ui/material_ui.dart';
import 'package:reveric/shared/components/reveric_select.dart';
import 'package:reveric/shared/models/director/attachments.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/prop_catalog.dart';
import 'package:reveric/shared/services/director/session.dart';
import 'package:reveric/shared/services/director/prop_library.dart';
import 'package:reveric/shared/services/director/prop_models.dart';
import 'package:reveric/shared/widgets/director/panels/local_props.dart';
import 'package:reveric/shared/widgets/director/panels/common.dart';
import 'package:reveric/shared/widgets/director/panels/props.dart';
import 'package:reveric/shared/widgets/director/prop_content.dart';
import 'package:reveric/shared/widgets/director/inspector.dart';

import 'harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeDirectorTest);
  setUp(() => rootBundle.clear());

  testWidgets(
    'mount presets, manual offsets and release edit the same segment',
    (tester) async {
      final session = DirectorSession(DirectorDocument.blank('Scene'));
      addTearDown(session.dispose);
      session.history.addObject('actor.male.v1', 'Knight');
      session.history.addObject('prop.sword.v1', 'Sword');
      final id = session.history.document.objects.last['id'] as String;
      session.select(id);
      session.seek(6);
      await tester.pumpWidget(
        directorTestApp(
          SizedBox(
            width: 248,
            height: 314,
            child: Inspector(session: session, onAlignToView: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('director-attachment-actor')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Knight').hitTestable().first);
      await tester.pumpAndSettle();
      Json segment() => session.history.document.attachmentsFor(id).single;
      expect(segment()['start_frame'], 6);
      expect(segment()['bone'], 'rightHand');
      final preset = find.byKey(const ValueKey('director-attachment-preset'));
      RevericSelect<String> dropdown() => tester.widget(preset);
      expect(dropdown().value, 'right_hand');
      expect(dropdown().items.map((i) => i.value), attachmentPresetIds);
      expect(dropdown().items.map((i) => i.label), contains('Right wing root'));
      session.seek(12);
      await tester.pumpAndSettle();
      await tester.ensureVisible(preset);
      await tester.tap(preset);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Back').hitTestable().first);
      await tester.pumpAndSettle();
      expect(dropdown().value, 'back');
      expect(segment()['bone'], 'chest');
      expect(segment()['start_frame'], 6);
      expect(segment().containsKey('preset'), isFalse);
      final offset = find.byKey(
        const ValueKey('director-field:attachment-offset:0'),
      );
      await tester.ensureVisible(offset);
      await tester.enterText(offset, '0.32');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(segment()['offset'][0], .32);
      expect(dropdown().value, isNull);
      expect(
        find.descendant(of: preset, matching: find.text('Custom')),
        findsOneWidget,
      );
      session.history.undo();
      await tester.pumpAndSettle();
      expect(dropdown().value, 'back');
      session.seek(22);
      await tester.pumpAndSettle();
      final release = find.byKey(const ValueKey('director-attachment-release'));
      await tester.ensureVisible(release);
      await tester.pumpAndSettle();
      await tester.tap(release);
      await tester.pumpAndSettle();
      expect(segment()['end_frame'], 22);
      expect(release, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }),
    timeout: const Timeout(Duration(seconds: 45)),
  );

  Future<DirectorSession> open(
    WidgetTester tester,
    TargetPlatform platform,
  ) async {
    final session = DirectorSession(DirectorDocument.blank('Scene'));
    addTearDown(session.dispose);
    await tester.pumpWidget(
      directorTestApp(
        SizedBox(
          width: platform == TargetPlatform.windows ? 199 : 306,
          height: 316,
          child: ListenableBuilder(
            listenable: session,
            builder: (context, _) => DirectorPropsPanel(session: session),
          ),
        ),
        platform: platform,
      ),
    );
    await tester.pumpAndSettle();
    return session;
  }

  final search = find.byKey(const ValueKey('director-prop-search'));
  final cube = find.byKey(const ValueKey('director-prop:prop.cube.v1'));
  Future<void> searchFor(WidgetTester tester, String text) async {
    await tester.enterText(search, text);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'built-in catalog filters in both languages and adds the selected model',
    (tester) async {
      final session = await open(tester, TargetPlatform.windows);
      expect(
        find.byType(PresetCard).evaluate().length,
        lessThan(propPresets.length ~/ 3),
      );
      expect(cube, findsOneWidget);
      await tester.enterText(search, '笔记本电脑');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(cube, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(cube, findsNothing);
      final laptop = propPresets.singleWhere((p) => p.name == 'daily_laptop');
      final card = find.byKey(ValueKey('director-prop:${laptop.geometry}'));
      String imageName() {
        final preview = tester.widget<Image>(
          find.descendant(of: card, matching: find.byType(Image)),
        );
        return (preview.image as AssetImage).assetName;
      }

      expect(imageName(), laptop.thumbnail);
      await tester.tap(find.byKey(const ValueKey('director-prop-angle')));
      await tester.pumpAndSettle();
      expect(imageName(), laptop.alternateThumbnail);
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(
        session.history.document.objects.single['geometry_key'],
        laptop.geometry,
      );

      await searchFor(tester, 'Basic shapes');
      expect(cube, findsOneWidget);
      await searchFor(tester, '翼板');
      final wing = find.byKey(
        const ValueKey('director-prop:prop.trapezoid.v1'),
      );
      await tester.tap(wing);
      await tester.pumpAndSettle();
      final shape = session.history.document.objects.last;
      expect(shape['geometry_key'], 'prop.trapezoid.v1');
      expect(shape['name'], startsWith('Trapezoid plate'));
      await searchFor(tester, '电脑 NOTEBOOK');
      expect(card, findsOneWidget);
      await searchFor(tester, '厚盾 | 科幻 栈桥');
      expect(
        find.byKey(const ValueKey('director-prop:prop.shield.v1')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('director-prop:prop.fantasy_gantry.v1')),
        findsOneWidget,
      );
      await searchFor(tester, '反应卢');
      expect(
        find.byKey(const ValueKey('director-prop:prop.fantasy_power_core.v1')),
        findsOneWidget,
      );
      await tester.enterText(search, '');
      await tester.pump();
      expect(cube, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('director-prop-group')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scene brush').hitTestable().first);
      await tester.pumpAndSettle();
      expect(cube, findsNothing);
      expect(
        find.byKey(const ValueKey('director-prop-brush:house')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'mobile category selects a brush and the first stroke undoes as one edit',
    (tester) async {
      final session = await open(tester, defaultTargetPlatform);
      final category = find.byKey(const ValueKey('director-prop-group:brush'));
      await tester.ensureVisible(category);
      await tester.tap(category);
      await tester.pumpAndSettle();
      await searchFor(tester, 'Pine');
      final pine = find.byKey(const ValueKey('director-prop-brush:tree'));
      await tester.ensureVisible(pine);
      await tester.tap(pine);
      await tester.pumpAndSettle();
      expect(session.brush, 'tree');
      expect(session.history.document.world, isNull);
      session.commitStroke([
        [1, 2],
      ]);
      await tester.pumpAndSettle();
      expect(
        (session.history.document.world!['items'] as List).single['kind'],
        'tree',
      );
      session.history.undo();
      await tester.pumpAndSettle();
      expect(session.history.document.world, isNull);
      expect(session.brush, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'local models survive a failed refresh and can be reused',
    (tester) async {
      final session = DirectorSession(DirectorDocument.blank('Scene'));
      addTearDown(session.dispose);
      final item = LocalProp(
        geometry: 'prop.local.${'b' * 64}.v1',
        name: 'Display stand',
        size: [1, 2, 1],
      );
      var attempts = 0;
      var refreshFailed = false;
      var checks = 0;
      await tester.pumpWidget(
        directorTestApp(
          CustomScrollView(
            slivers: [
              LocalPropsPanel(
                query: '',
                session: session,
                load: () async {
                  if (refreshFailed) {
                    throw const FormatException('Invalid manifest');
                  }
                  return [item];
                },
                verify: (geometry, size) async {
                  checks++;
                  expect(geometry, item.geometry);
                  expect(size, item.size);
                },
                pick: () async {
                  attempts++;
                  if (attempts == 1) {
                    return null;
                  }
                  refreshFailed = true;
                  return item;
                },
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final importButton = find.byKey(const ValueKey('director-prop-import'));
      await tester.tap(importButton);
      await tester.pumpAndSettle();
      expect(session.history.document.objects, isEmpty);
      await tester.tap(importButton);
      await tester.pumpAndSettle();
      expect(
        session.history.document.objects.single['geometry_key'],
        item.geometry,
      );
      expect(find.text('Could not load local models.'), findsOneWidget);
      final card = find.byKey(ValueKey('director-prop:${item.geometry}'));
      await tester.tap(card);
      await tester.pumpAndSettle();
      final objects = session.history.document.objects;
      expect(checks, 1);
      expect(objects, hasLength(2));
      expect(objects.first['id'], isNot(objects.last['id']));
      expect(objects.last['local_size_m'], item.size);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'restoring a missing GLB refreshes the views without editing its instances',
    (tester) async {
      final prop = LocalProp(
        geometry: 'prop.local.${'a' * 64}.v1',
        name: 'Library chair',
        size: [1, 2, 1],
      );
      var writes = 0;
      final session = DirectorSession(
        DirectorDocument.blank('Scene'),
        onChanged: (_) => writes++,
      );
      addTearDown(session.dispose);
      final history = session.history;
      history.addLocalProp(prop);
      history.addLocalProp(prop);
      history.execute((j) => j['objects'][0]['position'] = [2, 1, -3]);
      history.markSaved(history.document);
      final before = history.document;
      final undoCount = history.undoCount;
      writes = 0;
      final requests = <String>[];
      var available = false;
      var loads = 0;
      var catalogReads = 0;
      Future<Map<String, Node>> load(DirectorDocument document) async {
        loads++;
        if (!available) {
          throw LocalPropUnavailable(prop.geometry);
        }
        return {};
      }

      Future<LocalProp?> pick(String geometry) async {
        requests.add(geometry);
        if (requests.length == 1) {
          return null;
        }
        if (requests.length == 2) {
          throw const LocalPropMismatch();
        }
        available = true;
        return prop;
      }

      await tester.pumpWidget(
        directorTestApp(
          Row(
            children: [
              for (final preview in [false, true])
                Expanded(
                  child: DirectorPropContent(
                    session: session,
                    preview: preview,
                    load: load,
                    restore: pick,
                    builder: (_) => SizedBox(key: ValueKey('loaded-$preview')),
                  ),
                ),
              Expanded(
                child: CustomScrollView(
                  slivers: [
                    LocalPropsPanel(
                      session: session,
                      query: '',
                      load: () async {
                        catalogReads++;
                        return available ? [prop] : [];
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final restore = find.byKey(const ValueKey('director-restore-local-prop'));
      expect(restore, findsOneWidget);
      expect(find.textContaining('Library chair'), findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        await tester.ensureVisible(restore);
        await tester.tap(restore);
        await tester.pumpAndSettle();
        expect(restore, findsOneWidget);
        expect(loads, 2);
      }
      expect(find.textContaining('does not match'), findsOneWidget);
      await tester.tap(restore);
      await tester.pumpAndSettle();
      expect(requests, List.filled(3, prop.geometry));
      expect(restore, findsNothing);
      expect(find.byKey(const ValueKey('loaded-false')), findsOneWidget);
      expect(find.byKey(const ValueKey('loaded-true')), findsOneWidget);
      expect(
        find.byKey(ValueKey('director-prop:${prop.geometry}')),
        findsOneWidget,
      );
      expect(loads, 4);
      expect(catalogReads, 2);
      DirectorPropLibrary.generatedRevision.value++;
      await tester.pumpAndSettle();
      expect(catalogReads, 3);
      expect(loads, 4);
      expect(history.document, same(before));
      expect(history.undoCount, undoCount);
      expect(history.dirty, isFalse);
      expect(writes, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'size diagnostics identify the bad instance of a shared model',
    (tester) async {
      final prop = LocalProp(
        geometry: 'prop.local.${'b' * 64}.v1',
        name: 'Library chair',
        size: [1, 2, 1],
      );
      final session = DirectorSession(DirectorDocument.blank('Scene'));
      addTearDown(session.dispose);
      session.history.addLocalProp(prop);
      session.history.addLocalProp(prop);
      session.history.execute((json) {
        json['objects'][1]['name'] = 'Kitchen chair';
        json['objects'][1]['local_size_m'] = [1, 3, 1];
      });
      final checked = <String>[];
      await tester.pumpWidget(
        directorTestApp(
          DirectorPropContent(
            session: session,
            preview: false,
            load: (document) async {
              for (final object in document.objects) {
                checked.add(object['id'] as String);
                PropModels.validateLocalSize(object, prop.size);
              }
              return {};
            },
            builder: (_) => const SizedBox.shrink(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('director-restore-local-prop')),
        findsNothing,
      );
      expect(find.textContaining('dimensions'), findsOneWidget);
      final instances = session.history.document.objects;
      expect(checked, [instances.first['id'], instances.last['id']]);
      expect(
        () => PropModels.validateLocalSize(instances.last, prop.size),
        throwsA(
          isA<LocalPropUnavailable>().having(
            (error) => error.objectId,
            'objectId',
            instances.last['id'],
          ),
        ),
      );
      expect(find.textContaining('Kitchen chair'), findsOneWidget);
      expect(find.textContaining('Library chair'), findsNothing);
      // 替换对象而保持模型和尺寸不变，旧错误不能继续引用被替换的 ID。
      session.history.execute((json) {
        json['objects'][1]['id'] = '01234567-1234-4123-8123-123456789abc';
        json['objects'][1]['name'] = 'Dining chair';
      });
      await tester.pumpAndSettle();
      expect(checked, hasLength(4));
      expect(find.textContaining('Dining chair'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'a listed model with missing bytes never enters the document',
    (tester) async {
      final prop = LocalProp(
        geometry: 'prop.local.${'c' * 64}.v1',
        name: 'Atrium',
        size: [7, 3, 6],
      );
      var writes = 0;
      final session = DirectorSession(
        DirectorDocument.blank('Scene'),
        onChanged: (_) => writes++,
      );
      addTearDown(session.dispose);
      final original = session.history.document;
      var available = false;
      await tester.pumpWidget(
        directorTestApp(
          CustomScrollView(
            slivers: [
              LocalPropsPanel(
                session: session,
                query: '',
                load: () async => [prop],
                verify: (geometry, size) async {
                  expect(geometry, prop.geometry);
                  expect(size, prop.size);
                  if (!available) {
                    throw LocalPropUnavailable(geometry);
                  }
                },
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final card = find.byKey(ValueKey('director-prop:${prop.geometry}'));
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.textContaining('local model is missing'), findsOneWidget);
      expect(session.history.document, same(original));
      expect(session.history.undoCount, 0);
      expect(session.history.dirty, isFalse);
      expect(writes, 0);
      available = true;
      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(find.textContaining('local model is missing'), findsNothing);
      expect(
        session.history.document.objects.single['geometry_key'],
        prop.geometry,
      );
      expect(writes, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    timeout: const Timeout(Duration(seconds: 45)),
  );
}
