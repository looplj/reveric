// 职责: 验证手机横屏导演台的舞台手势、时间轴和抽屉中的角色添加与属性编辑。
// 关联文件:
//   lib/shared/widgets/director/workspace.dart
//   lib/mobile/features/director/page.dart
//   lib/mobile/widgets/sheet.dart

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/mobile/features/director/page.dart';
import 'package:reveric/mobile/widgets/sheet.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/director/session.dart';
import 'package:reveric/shared/widgets/director/header.dart';
import 'package:reveric/shared/widgets/director/timeline.dart';
import 'package:reveric/shared/widgets/director/workspace.dart';

import '../../../desktop/director/harness.dart';

const _stage = ValueKey('test-stage');
const _openInspector = ValueKey('director-open-inspector');

DirectorSession _session() => DirectorSession(
  DirectorDocument.parse(
    File('test/fixtures/director/scene.director.json').readAsStringSync(),
  ),
);

Widget _app(DirectorSession session, {GestureDragUpdateCallback? onPanUpdate}) {
  DirectorHeader header(Widget viewMode, [VoidCallback? onInspect]) =>
      DirectorHeader(
        session: session,
        onBack: () {},
        center: viewMode,
        onInspect: onInspect,
      );

  return directorTestApp(
    Material(
      child: DirectorWorkspace(
        session: session,
        header: header,
        landscapeHeader: header,
        presentPanel: showMobileDirectorPanel,
        viewportBuilder: (_, _) => GestureDetector(
          key: _stage,
          behavior: HitTestBehavior.opaque,
          onPanUpdate: onPanUpdate,
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(initializeDirectorTest);
  setUp(() => rootBundle.clear());

  for (final size in [
    const Size(800, 380),
    const Size(640, 320),
    const Size(568, 320),
    const Size(1024, 420),
  ]) {
    testWidgets(
      'landscape stage and timeline stay operable at $size',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = 1.25;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        final session = _session();
        addTearDown(session.dispose);
        var stagePans = 0;
        await tester.pumpWidget(_app(session, onPanUpdate: (_) => stagePans++));
        await tester.pumpAndSettle();

        final stage = find.byKey(_stage);
        final expandedHeight = tester.getSize(stage).height;
        final mode = find.byKey(const ValueKey('director-view-mode'));
        expect(tester.getSize(mode).height, greaterThanOrEqualTo(44));
        expect(tester.getTopLeft(stage).dx, 56);
        expect(tester.getTopRight(stage).dx, size.width);
        expect(expandedHeight, greaterThan(size.height / 2 - 10));
        expect(
          tester.getSize(find.byType(DirectorTimeline)).height,
          lessThanOrEqualTo(size.height * .35 + 1),
        );
        expect(
          find.byKey(const ValueKey('director-timeline-zoom')).hitTestable(),
          findsOneWidget,
        );
        expect(
          find.ancestor(
            of: stage,
            matching: find.byType(SingleChildScrollView),
          ),
          findsNothing,
        );
        await tester.drag(stage, const Offset(0, -40));
        expect(stagePans, greaterThan(0));

        await tester.tap(find.byKey(const ValueKey('director-show-timeline')));
        await tester.pumpAndSettle();
        expect(tester.getSize(stage).height, greaterThan(expandedHeight));

        final objects = find.byKey(const ValueKey('director-tab:objects'));
        await tester.tap(objects);
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsNothing);
        final panel = find.byType(MobileSheetScaffold);
        expect(tester.getTopLeft(panel).dx, 0);
        expect(tester.getTopRight(panel).dx, lessThan(size.width / 2));
        expect(stage, findsOneWidget);

        final camera = session.history.document.activeCameras.last;
        final cameraRow = find.byKey(
          ValueKey('director-object:${camera['id']}'),
        );
        await tester.ensureVisible(cameraRow);
        await tester.tap(cameraRow);
        await tester.pumpAndSettle();
        expect(session.selected, camera['id']);
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  testWidgets(
    'add a temporary actor from the landscape drawer with the keyboard open',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(568, 320);
      addTearDown(tester.view.reset);
      final session = DirectorSession(DirectorDocument.blank('Scene'));
      addTearDown(session.dispose);
      await tester.pumpWidget(_app(session));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('director-tab:actors')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add temporary actor'));
      await tester.pumpAndSettle();
      tester.view.viewInsets = const FakeViewPadding(bottom: 140);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('director-actor-name')),
        'Extra',
      );
      await tester.pumpAndSettle();
      final add = find.text('Add');
      await tester.ensureVisible(add);
      await tester.pumpAndSettle();
      expect(add.hitTestable(), findsOneWidget);
      await tester.tap(add);
      await tester.pumpAndSettle();
      final actor = session.history.document.objects.single;
      expect(actor['name'], 'Extra');
      expect(actor['geometry_key'], 'actor.male.v1');
      expect(session.selected, actor['id']);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('combine setting, scene type and search when changing sets', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(568, 320);
    addTearDown(tester.view.reset);
    final session = _session();
    addTearDown(session.dispose);
    await tester.pumpWidget(_app(session));
    await tester.pumpAndSettle();
    Finder byKey(String key) => find.byKey(ValueKey('director-$key'));
    Future<void> tap(String key) async {
      final f = byKey(key);
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> chooseSetting(String label, double delta) async {
      await tap('location-setting');
      final option = find.descendant(
        of: find.byType(ListView).last,
        matching: find.text(label),
      );
      await tester.scrollUntilVisible(
        option,
        delta,
        scrollable: find.descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(option);
      await tester.pumpAndSettle();
    }

    final original = session.history.document.objects;
    await tap('tab:world');
    expect(session.history.document.world, isNull);
    expect(byKey('world:blank'), findsOneWidget);
    expect(byKey('world-ground'), findsNothing);
    expect(byKey('world-hour'), findsNothing);
    expect(byKey('world-weather'), findsNothing);
    await tap('locations-next');
    expect(byKey('world:ancient_street'), findsNothing);
    await chooseSetting('Streets & transit', 120);
    expect(byKey('world:dock_ambush'), findsOneWidget);
    await tap('locations:romance');
    expect(byKey('world:dock_ambush'), findsNothing);
    expect(byKey('world:cafe'), findsNothing);
    await tap('world:last_bus');
    expect(session.history.document.world!['weather'], 'rain');
    expect(byKey('world-hour'), findsOneWidget);
    expect(byKey('world-weather'), findsOneWidget);
    expect(
      session.history.document.objects.any(
        (o) => o['geometry_key'] == 'prop.transit_city_bus.v1',
      ),
      isTrue,
    );
    await tap('locations:action');
    expect(byKey('world:last_bus'), findsNothing);
    await chooseSetting('Camps & martial arts', -120);
    expect(byKey('world:army_camp'), findsOneWidget);
    final field = find.descendant(
      of: byKey('location-search'),
      matching: find.byType(EditableText),
    );
    await tester.ensureVisible(field);
    await tester.enterText(field, 'bamboo');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(byKey('world:army_camp'), findsNothing);
    await tap('world:bamboo_duel');
    await tester.tap(find.text('Apply').last);
    await tester.pumpAndSettle();
    final objects = session.history.document.objects;
    expect(objects.take(original.length), original);
    expect(
      objects.any((o) => o['geometry_key'] == 'prop.transit_city_bus.v1'),
      isFalse,
    );
    expect(
      objects.any((o) => o['geometry_key'] == 'prop.nature_bamboo.v1'),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'world brush returns from the side sheet and releases the stage',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(568, 320);
      addTearDown(tester.view.reset);
      final session = _session();
      addTearDown(session.dispose);
      var pans = 0;
      await tester.pumpWidget(_app(session, onPanUpdate: (_) => pans++));
      await tester.pumpAndSettle();
      Future<void> tap(String key) async {
        final f = find.byKey(ValueKey('director-$key'));
        await tester.ensureVisible(f);
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      await tap('tab:world');
      await tap('world:canal_town');
      final items = session.history.document.world!['items'] as List;
      expect(items.any((item) => item['kind'] == 'water'), isTrue);
      final document = session.history.document;
      await tap('world-overview');
      expect(find.byType(MobileSheetScaffold), findsNothing);
      expect(session.history.document, same(document));
      await tap('tab:world');
      await tester.tap(find.text('Place'));
      await tester.pumpAndSettle();
      await tap('brush:tree');
      expect(find.byType(MobileSheetScaffold), findsNothing);
      final surface = find.byKey(const ValueKey('director-brush-surface'));
      await tester.tap(surface);
      await tester.pumpAndSettle();
      expect(session.history.document.world!['items'].last['kind'], 'tree');
      expect(
        session.history.document.world!['items'],
        hasLength(items.length + 1),
      );
      await tap('brush-done');
      expect(surface, findsNothing);
      await tester.drag(find.byKey(_stage), const Offset(20, -40));
      expect(pans, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'asset library adds a previewed model and closes the sheet for a brush',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(568, 320);
      addTearDown(tester.view.reset);
      final session = _session();
      addTearDown(session.dispose);
      await tester.pumpWidget(_app(session));
      await tester.pumpAndSettle();

      Future<void> tap(String key) async {
        final widget = find.byKey(ValueKey('director-$key'));
        await tester.ensureVisible(widget);
        await tester.tap(widget);
        await tester.pumpAndSettle();
      }

      await tap('tab:props');
      final field = find.byKey(const ValueKey('director-prop-search'));
      await tester.enterText(field, '笔记本电脑');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tap('prop:prop.daily_laptop.v1');
      expect(
        session.history.document.objects.last['geometry_key'],
        'prop.daily_laptop.v1',
      );
      await tester.enterText(field, '');
      await tester.pumpAndSettle();
      await tap('prop-group:brush');
      await tap('prop-brush:house');
      expect(find.byType(MobileSheetScaffold), findsNothing);
      expect(session.brush, 'house');
      expect(
        find.byKey(const ValueKey('director-brush-surface')),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
    timeout: const Timeout(Duration(seconds: 45)),
  );

  testWidgets(
    'inspector keeps invalid input and commits a valid edit on close',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 380);
      addTearDown(tester.view.reset);
      final session = _session();
      addTearDown(session.dispose);
      final cameraId =
          session.history.document.activeCameras.last['id'] as String;
      session.select(cameraId);

      await tester.pumpWidget(_app(session));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_openInspector));
      await tester.pumpAndSettle();

      final focalLength = find.byKey(
        const ValueKey('director-field:focal_length_mm'),
      );
      await tester.ensureVisible(focalLength);
      await tester.enterText(focalLength, 'bad');
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(760, 30));
      await tester.pumpAndSettle();
      expect(focalLength, findsOneWidget);
      expect(session.hasPendingInput, isTrue);

      await tester.enterText(focalLength, '42');
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(760, 30));
      await tester.pumpAndSettle();
      expect(focalLength, findsNothing);
      expect(session.hasPendingInput, isFalse);
      expect(session.history.document.camera(cameraId)!['focal_length_mm'], 42);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}
