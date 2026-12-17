// 职责: 验证导演台的分区操作、双视角隔离及中英文窄屏布局。
// 关联文件:
//   lib/shared/widgets/director/workspace.dart
//   lib/shared/widgets/director/stage.dart
//   test/desktop/director/harness.dart
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/models/director/aspect_ratio.dart';
import 'package:reveric/shared/components/reveric_segmented_control.dart';
import 'package:reveric/shared/widgets/director/stage.dart';
import 'package:reveric/shared/widgets/director/timeline.dart';
import 'package:reveric/shared/services/director/session.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/director/grid.dart';
import 'package:reveric/shared/models/director/sampling.dart';
import 'package:reveric/shared/widgets/director/overlay.dart';
import 'package:reveric/shared/widgets/director/viewport.dart';
import 'package:reveric/shared/widgets/director/workspace.dart';
import 'harness.dart';
import 'package:reveric/shared/widgets/director/header.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await initializeDirectorTest();
    if (Platform.environment['DIRECTOR_SCREENSHOT_DIR'] != null) {
      for (final family in ['Ahem', 'Roboto']) {
        final loader = FontLoader(family)
          ..addFont(rootBundle.load('assets/fonts/LXGWWenKai-Regular.ttf'));
        await loader.load();
      }
    }
  });
  setUp(() => rootBundle.clear());

  testWidgets(
    'desktop director switches to the three columns at 900dp',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(899, 700);
      addTearDown(tester.view.reset);
      final session = DirectorSession(
        DirectorDocument.blank('Scene', camera: 'Camera'),
      );
      addTearDown(session.dispose);
      final inspector = find.byKey(const ValueKey('director-inspector'));
      await tester.pumpWidget(
        directorTestApp(
          Material(
            child: DirectorWorkspace(
              session: session,
              viewportBuilder: (_, _) => const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(inspector.hitTestable(), findsNothing);

      tester.view.physicalSize = const Size(900, 700);
      await tester.pumpAndSettle();
      expect(inspector.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets('stage inspector edits both light types and prop emission', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1040, 760);
    addTearDown(tester.view.reset);
    final session = DirectorSession(DirectorDocument.blank('Studio'));
    addTearDown(session.dispose);
    await tester.pumpWidget(
      directorTestApp(
        Material(
          child: DirectorWorkspace(
            session: session,
            viewportBuilder: (_, _) => const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> tap(String key) async {
      final target = find.byKey(ValueKey(key));
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Future<void> enter(String key, String value) async {
      final target = find.byKey(ValueKey('director-field:$key'));
      await tester.ensureVisible(target);
      await tester.enterText(target, value);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
    }

    List lights() => session.history.document.lighting['lights'];
    await tap('director-add-light:point');
    await enter('light:0:color', '#cc0000');
    await tap('director-add-light:spot');
    await enter('light:1:angle', '25');
    expect(lights().first['color'], '#CC0000');
    expect(lights().last['angle'], 25);
    await tap('director-remove-light');
    expect(lights().single['kind'], 'point');
    session.history.addObject('prop.cube.v1', 'Emitter');
    session.select(session.history.document.objects.single['id']);
    await tester.pumpAndSettle();
    await enter('emissive_strength', '3');
    expect(session.history.document.objects.single['emissive_strength'], 3);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final locale in [const Locale('en'), const Locale('zh', 'CN')]) {
    for (final size in [
      const Size(1440, 900),
      const Size(1024, 768),
      const Size(375, 812),
      const Size(320, 640),
    ]) {
      testWidgets('director regions remain usable at $locale $size', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        final document = DirectorDocument.parse(
          File('test/fixtures/director/scene.director.json').readAsStringSync(),
        );
        final session = DirectorSession(document);
        final boundary = GlobalKey();
        ViewState? mainView, previewView;
        await tester.pumpWidget(
          directorTestApp(
            RepaintBoundary(
              key: boundary,
              child: Material(
                color: RevericThemeData.reveric.colors.canvas,
                child: DirectorWorkspace(
                  session: session,
                  header: (viewMode) => DirectorHeader(
                    session: session,
                    onBack: () {},
                    center: viewMode,
                  ),
                  viewportBuilder: (session, view) {
                    // The GPU scene is excluded; this renders real workspace chrome and the real editor grid.
                    if (mainView == null || identical(mainView, view)) {
                      mainView = view;
                    } else {
                      previewView = view;
                    }
                    final colors = RevericThemeData.reveric.colors;
                    return LayoutBuilder(
                      builder: (context, c) => Stack(
                        fit: StackFit.expand,
                        children: [
                          CustomPaint(
                            painter: DirectorGridPainter(
                              view.camera(),
                              colors.border,
                            ),
                          ),
                          if (!view.output)
                            ClipRect(
                              child: CustomPaint(
                                painter: StageOverlayPainter(
                                  StageOverlay(
                                    document: session.history.document,
                                    sample: sampleDocument(
                                      session.history.document,
                                      session.frame.value,
                                    ),
                                    camera: view.camera(),
                                    size: c.biggest,
                                    selected: session.selected,
                                    frame: session.frame.value,
                                  ),
                                  colors,
                                  RevericThemeData.reveric.typography.uiTiny,
                                  24,
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
            locale: locale,
            platform: size.width == 320 ? TargetPlatform.android : null,
          ),
        );
        await tester.pumpAndSettle();
        expect(mainView!.output, isFalse);
        expect(tester.takeException(), isNull);
        final zh = locale.languageCode == 'zh';
        if (size.width >= 900) {
          expect(
            find.byKey(const ValueKey('director-camera-preview')),
            findsOneWidget,
          );
          expect(previewView!.output, isTrue);
          final mode = find.byKey(const ValueKey('director-view-mode'));
          await tester.tap(mode);
          await tester.pumpAndSettle();
          await tester.tap(
            find
                .descendant(
                  of: mode,
                  matching: find.text(document.activeCameras.first['name']),
                )
                .last,
          );
          await tester.pumpAndSettle();
          expect(mainView!.output, isTrue);
          expect(session.viewCameraId, document.activeCameras.first['id']);
          expect(
            find.byKey(const ValueKey('director-camera-preview')),
            findsNothing,
          );
          await tester.tap(mode);
          await tester.pumpAndSettle();
          await tester.tap(
            find
                .descendant(
                  of: mode,
                  matching: find.text(zh ? '导演视角' : 'Director view'),
                )
                .last,
          );
          await tester.pumpAndSettle();
          expect(mainView!.output, isFalse);
          expect(previewView!.output, isTrue);
        } else {
          await tester.tap(find.text(zh ? '对象' : 'Objects').first);
          await tester.pumpAndSettle();
        }
        await tester.tap(
          find.byKey(
            ValueKey('director-object:${document.objects.first['id']}'),
          ),
        );
        await tester.pumpAndSettle();
        expect(session.selected, document.objects.first['id']);
        expect(
          find.byKey(const ValueKey('director-tab:actions')),
          findsNothing,
        );
        await tester.tap(find.byKey(const ValueKey('director-tab:props')));
        await tester.pumpAndSettle();
        final objectCount = session.history.document.objects.length;
        final cube = find.byKey(const ValueKey('director-prop:prop.cube.v1'));
        await tester.ensureVisible(cube);
        await tester.tap(cube);
        await tester.pumpAndSettle();
        expect(session.history.document.objects, hasLength(objectCount + 1));
        expect(
          session.history.document.objects.last['geometry_key'],
          'prop.cube.v1',
        );
        session.setPanel('actions');
        await tester.pumpAndSettle();
        expect(
          find.byKey(
            ValueKey('director-object:${document.objects.first['id']}'),
          ),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('director-action:stand')),
          findsNothing,
        );
        expect(
          find.text(zh ? '从动作库添加' : 'Add from library', skipOffstage: false),
          findsNothing,
        );
        await tester.tap(find.byKey(const ValueKey('director-tab:cameras')));
        await tester.pumpAndSettle();
        final preset = find.byKey(
          const ValueKey('director-camera-preset:front_medium'),
        );
        for (final index in [1, 2]) {
          await tester.ensureVisible(preset);
          await tester.tap(preset);
          await tester.pumpAndSettle();
          expect(
            session.history.document.activeCameras.last['name'],
            zh ? '正面中景_$index' : 'Front medium $index',
          );
        }
        expect(tester.takeException(), isNull);

        expect(find.byKey(const ValueKey('director-tab:aspect')), findsNothing);
        final aspectButton = find.byKey(
          const ValueKey('director-aspect-button'),
        );
        Future<void> pickAspect(DirectorAspectRatio aspect) async {
          await tester.tap(aspectButton);
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(ValueKey('director-aspect:${aspect.label}')),
          );
          await tester.pumpAndSettle();
        }

        for (final aspect in DirectorAspectRatio.values.skip(1)) {
          await pickAspect(aspect);
          expect(session.history.document.aspectRatio, aspect);
          // 选完收起弹层，顶栏按钮显示当前比例。
          expect(
            find.byKey(ValueKey('director-aspect:${aspect.label}')),
            findsNothing,
          );
          // 窄顶栏只留图标，比例写在提示里。
          expect(
            size.width < 720
                ? find.byTooltip('${zh ? '画幅' : 'Aspect'} · ${aspect.label}')
                : find.descendant(
                    of: aspectButton,
                    matching: find.text(aspect.label),
                  ),
            findsOneWidget,
          );
        }
        await pickAspect(DirectorAspectRatio.adaptive);
        final viewportSize = tester.getSize(
          find.byType(DirectorStage, skipOffstage: false),
        );
        expect((
          session.history.document.width,
          session.history.document.height,
        ), adaptiveOutputSize(viewportSize.width, viewportSize.height));
        final undoCount = session.history.undoCount;
        tester.view.physicalSize = Size(size.width, size.height + 80);
        await tester.pumpAndSettle();
        final resized = tester.getSize(
          find.byType(DirectorStage, skipOffstage: false),
        );
        expect((
          session.history.document.width,
          session.history.document.height,
        ), adaptiveOutputSize(resized.width, resized.height));
        expect(session.history.undoCount, undoCount);
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        if (size.width < 900) {
          await tester.tap(
            find.descendant(
              of: find.byType(RevericSegmentedControl<int>),
              matching: find.text(zh ? '导演视角' : 'Director view'),
            ),
          );
          await tester.pumpAndSettle();
        }
        final beforeUndo = session.history.document.businessContent;
        await tester.tap(find.byKey(const ValueKey('director-undo')));
        await tester.pumpAndSettle();
        expect(session.history.canRedo, true);
        await tester.tap(find.byKey(const ValueKey('director-redo')));
        await tester.pumpAndSettle();
        expect(session.history.document.businessContent, beforeUndo);

        final outputDir = Platform.environment['DIRECTOR_SCREENSHOT_DIR'];
        if (outputDir != null) {
          if (size.width < 900) {
            await tester.tap(
              find.descendant(
                of: find.byType(RevericSegmentedControl<int>),
                matching: find.text(zh ? '导演视角' : 'Director view'),
              ),
            );
            await tester.pumpAndSettle();
          }
          await tester.runAsync(() async {
            final image =
                await (boundary.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage();
            final bytes = await image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await Directory(outputDir).create(recursive: true);
            await File(
              '$outputDir/${locale.toLanguageTag()}-${size.width.toInt()}.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
        final sampledBeforeRemoval = sampleDocument(
          session.history.document,
          session.frame.value,
        );
        session.history.execute((json) {
          for (final camera in json['cameras']) {
            if (camera['orientation_mode'] == 'look_at') {
              camera['camera_target'] = {
                'type': 'point',
                'position':
                    sampledBeforeRemoval.cameras[camera['id']]!['target'],
              };
            }
          }
        });
        for (final object in session.history.document.objects) {
          session.history.remove(object['id']);
        }
        await tester.pumpAndSettle();
        expect(session.history.document.objects, isEmpty);
        expect(find.byType(DirectorTimeline), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('director-undo')));
        await tester.pumpAndSettle();
        expect(session.history.document.objects, isNotEmpty);

        await tester.pumpWidget(const SizedBox.shrink());
        session.dispose();
        await tester.pumpAndSettle();
      });
    }
  }

  testWidgets('sets, brushes and prop search preserve manual staging', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    final original = DirectorDocument.parse(
      File('test/fixtures/director/motion.director.json').readAsStringSync(),
    );
    final session = DirectorSession(original);
    ViewState? editor;
    var stageDrags = 0;
    addTearDown(session.dispose);
    await tester.pumpWidget(
      directorTestApp(
        Material(
          child: DirectorWorkspace(
            session: session,
            viewportBuilder: (_, view) {
              editor ??= view;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (_) => stageDrags++,
                child: const SizedBox.expand(),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Finder byKey(String key) => find.byKey(ValueKey('director-$key'));
    Future<void> tap(String key) async {
      final target = byKey(key);
      await tester.ensureVisible(target);
      await tester.pumpAndSettle();
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    expect(byKey('brush-surface'), findsNothing);
    await tap('tab:world');
    final locationField = find.descendant(
      of: byKey('location-search'),
      matching: find.byType(EditableText),
    );
    await tester.enterText(locationField, '教室');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(byKey('world:classroom'), findsOneWidget);
    expect(byKey('world:ancient_street'), findsNothing);
    await tester.enterText(locationField, 'Windward Inn');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(byKey('world:inn_hall'), findsOneWidget);
    expect(byKey('world:inn_room'), findsOneWidget);
    await tester.enterText(locationField, '');
    await tester.pump();
    await tap('world:ancient_street');
    expect(session.history.document.world!.containsKey('template'), isFalse);
    final setItems = session.history.document.world!['items'] as List;
    expect(setItems, isNotEmpty);
    final set = session.history.document;
    final undo = session.history.undoCount;
    editor!.update(() => editor!.output = true);
    await tester.pumpAndSettle();
    await tap('world-street_view');
    expect(editor!.output, isFalse);
    expect(editor!.eye.y, lessThan(3));
    await tap('world-overview');
    expect(editor!.eye.y, greaterThan(20));
    expect(session.history.document, same(set));
    expect(session.history.undoCount, undo);
    await tap('world-shuffle');
    expect(session.history.document.world!['seed'], 8);
    await tap('world-crowd');
    expect(session.history.document.world!['crowd'], isFalse);
    await tap('world-hour');
    expect(session.history.document.world!['hour'], 12.0);
    await tap('world-weather');
    await tester.tap(find.text('Rain').last);
    await tester.pumpAndSettle();
    expect(session.history.document.world!['weather'], 'rain');
    await tap('world-ground');
    await tester.tap(find.text('No ground').last);
    await tester.pumpAndSettle();
    await tap('world-background');
    await tester.tap(find.text('Gradient').last);
    await tester.pumpAndSettle();
    expect(byKey('world-gradient_top'), findsOneWidget);
    await tap('world-sunlight');
    expect(session.history.document.world!['ground'], 'none');
    expect(session.history.document.world!['background'], 'gradient');
    expect(session.history.document.world!['sunlight'], isFalse);
    expect(session.history.document.world!['items'], setItems);
    await tester.ensureVisible(find.text('Place'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Place'));
    await tester.pumpAndSettle();
    await tap('brush:wall');
    final surface = byKey('brush-surface');
    final before = session.history.undoCount;
    final cancelled = await tester.startGesture(tester.getCenter(surface));
    await cancelled.cancel();
    await tester.pump();
    expect(session.history.undoCount, before);
    await tester.drag(surface, const Offset(-65, 0));
    await tester.pumpAndSettle();
    expect(session.history.undoCount, before + 1);
    final stroke = session.history.document.world!['items'].last;
    expect(stroke['kind'], 'wall');
    expect(stroke['points'].length, greaterThan(1));
    await tap('undo');
    expect(session.history.document.world!['items'], setItems);
    await tap('redo');
    final actor = original.objects.first;
    final lanes = find.descendant(
      of: find.byType(DirectorTimeline),
      matching: find.byType(ListView),
    );
    await tester.drag(lanes.first, const Offset(0, -110));
    await tester.pumpAndSettle();
    await tap("lane-label:${actor['id']}:${actor['name']}");
    expect(surface, findsNothing);
    expect(session.selected, actor['id']);
    final beforeDrag = session.history.document;
    await tester.drag(find.byType(DirectorStage), const Offset(35, 0));
    await tester.pumpAndSettle();
    expect(stageDrags, greaterThan(0));
    expect(session.history.document, same(beforeDrag));
    await tester.ensureVisible(find.text('Set'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set'));
    await tester.pumpAndSettle();
    await tap('world:temple');
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(session.history.document.world!['items'].last, stroke);
    await tap('world:temple');
    await tester.tap(find.text('Apply').last);
    await tester.pumpAndSettle();
    final temple = session.history.document.world!;
    expect(temple['hour'], 12.0);
    expect(temple['weather'], 'rain');
    expect(temple['crowd'], isFalse);
    expect(temple['seed'], 8);
    expect((temple['items'] as List).any((e) => e['kind'] == 'pagoda'), isTrue);
    await tap('world-clear');
    await tester.tap(find.text('Apply').last);
    await tester.pumpAndSettle();
    expect(session.history.document.world, isNull);
    expect(byKey('world-hour'), findsNothing);
    expect(byKey('world-weather'), findsNothing);
    expect(session.history.document.objects, original.objects);
    expect(session.history.document.cameras, original.cameras);
    expect(session.history.document.tracks, original.tracks);
    await tap('undo');
    expect(session.history.document.world, temple);
    expect(byKey('world-hour'), findsOneWidget);
    await tap('tab:props');
    final field = find.descendant(
      of: byKey('prop-search'),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'chair');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(byKey('prop:prop.chair.v1'), findsOneWidget);
    expect(byKey('prop:prop.cube.v1'), findsNothing);
    await tester.enterText(field, '');
    await tester.pump();
    expect(byKey('prop:prop.cube.v1'), findsOneWidget);
    session.history.execute((j) {
      while (j['cameras'].length < 8) {
        j['cameras'].add(
          DirectorDocument.newCamera('Camera', [1, 2, 3], [0, 1, 0], 35),
        );
      }
    });
    await tester.pumpAndSettle();
    await tap('tab:cameras');
    await tap('camera-preset:current');
    expect(session.history.document.cameras, hasLength(9));
    expect(session.history.document.cameras.last['position'], [
      editor!.eye.x,
      editor!.eye.y,
      editor!.eye.z,
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'empty terrain supports editing independent items, groups and redrawn routes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.reset);
      final session = DirectorSession(DirectorDocument.blank('Layout'));
      addTearDown(session.dispose);
      await tester.pumpWidget(
        directorTestApp(
          Material(
            child: DirectorWorkspace(
              session: session,
              viewportBuilder: (_, _) => const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder key(String id) => find.byKey(ValueKey('director-$id'));
      Future<void> tap(String id) async {
        final f = id.startsWith('@')
            ? find.text(id.substring(1)).last
            : key(id);
        await tester.ensureVisible(f);
        await tester.pumpAndSettle();
        await tester.tap(f);
        await tester.pumpAndSettle();
      }

      Future<void> edit(String field, String value) async {
        final input = key('scenery:$field');
        await tester.ensureVisible(input);
        await tester.enterText(input, value);
        await tester.pump();
      }

      List items() => session.history.document.world!['items'];
      final blank = session.history.document;
      await tap('tab:world');
      expect(session.history.document, same(blank));
      expect(session.history.undoCount, 0);
      expect(blank.world, isNull);
      for (final field in ['ground', 'background', 'hour', 'weather']) {
        expect(key('world-$field'), findsNothing);
      }
      await tap('world:blank');
      expect(session.history.document.world, newWorld());
      expect(session.history.undoCount, 1);
      await tap('undo');
      expect(session.history.document.world, isNull);
      expect(key('world-hour'), findsNothing);
      await tap('redo');
      await tap('world-hour');
      final custom = session.history.document.world!;
      expect(custom, {...newWorld(), 'hour': 12.0});
      await tap('world:night_market');
      await tap('@Cancel');
      expect(session.history.document.world, custom);
      await tap('terrain');
      await edit('size', '280');
      await edit('relief', '0');
      await tap('scenery-apply');
      expect(session.history.document.world!['terrain'], {
        'size': 280,
        'relief': 0,
      });
      await tap('world:ancient_street');
      expect(session.history.document.world!['terrain'], {
        'size': 280,
        'relief': 0,
      });
      await tap('world:blank');
      await tap('@Apply');
      expect(items(), isEmpty);
      expect(session.history.document.world!['terrain'], {
        'size': 280,
        'relief': 0,
      });
      await tap('world-overview');
      await tap('@Place');
      await tap('brush:shop');
      final surface = key('brush-surface');
      await tester.tap(surface);
      await tester.pumpAndSettle();
      final shop = items().single;
      await tap('brush-done');
      await tap('@Items');
      await tap('scenery-edit');
      await edit('x', '17');
      await edit('z', '-9');
      await edit('yaw', '90');
      await edit('scale', '1.5');
      await edit('group', 'Port');
      await edit('color', '#FF7744');
      await tap('scenery-apply');
      expect(items().single['id'], shop['id']);
      expect(items().single['yaw'], 90);
      expect(items().single['scale'], 1.5);
      expect(items().single['color'], '#FF7744');
      await tap('scenery-group');
      await tap('@Port');
      await tap('group-move');
      await edit('dx', '-2');
      await edit('dz', '4');
      await tap('scenery-apply');
      expect(items().single['points'], [
        [15, -5],
      ]);
      await tap('scenery-visible');
      expect(items().single['visible'], false);
      await tap('scenery-remove');
      await tap('@Delete');
      expect(items(), isEmpty);
      await tap('undo');
      expect(items().single['id'], shop['id']);
      await tap('@Place');
      await tap('row-mode');
      await tap('brush:tree');
      await tester.drag(surface, const Offset(-140, 0));
      await tester.pumpAndSettle();
      expect(items().length, greaterThan(2));
      expect(items().map((e) => e['id']).toSet(), hasLength(items().length));
      await tap('brush-done');
      await tap('brush:route');
      await tester.drag(surface, const Offset(80, 0));
      await tester.pumpAndSettle();
      final route = items().last;
      expect(route['kind'], 'route');
      await tap('brush-done');
      await tap('@Items');
      await tap('scenery-redraw');
      await tester.drag(surface, const Offset(-88, 0));
      await tester.pumpAndSettle();
      expect(items().last['id'], route['id']);
      expect(items().last['points'], isNot(route['points']));
      expect(surface, findsNothing);
      await tap('undo');
      expect(items().last, route);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('playback previews the cut sequence in the main viewport', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    final document = DirectorDocument.parse(
      File('test/fixtures/director/scene.director.json').readAsStringSync(),
    );
    final session = DirectorSession(document);
    addTearDown(session.dispose);
    ViewState? mainView;
    await tester.pumpWidget(
      directorTestApp(
        Material(
          child: DirectorWorkspace(
            session: session,
            viewportBuilder: (session, view) {
              mainView ??= view;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final camera = document.activeCameras.last['id'] as String;
    session.select(camera);
    await tester.pump();
    expect(session.cameraMode, 'fixed');
    expect(mainView!.output, isFalse);

    await tester.tap(find.byKey(const ValueKey('director-play')));
    await tester.pump();
    expect(session.playing, isTrue);
    expect(mainView!.output, isTrue);
    expect(session.cameraMode, 'sequence');
    expect(find.byKey(const ValueKey('director-camera-preview')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('director-play')));
    await tester.pump();
    expect(session.playing, isFalse);
    expect(mainView!.output, isFalse);
    expect(session.viewCameraId, camera);
    expect(session.cameraMode, 'fixed');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'brush mode supports live orbit/zoom, floating bar, focus item and pending input lock',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.reset);
      final session = DirectorSession(DirectorDocument.blank('BrushUX'));
      addTearDown(session.dispose);
      ViewState? editor;
      await tester.pumpWidget(
        directorTestApp(
          Material(
            child: DirectorWorkspace(
              session: session,
              viewportBuilder: (_, view) {
                editor ??= view;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Finder key(String id) => find.byKey(ValueKey('director-$id'));

      // 1. Dock brush shortcut opens World -> Place and shows floating status bar.
      await tester.tap(key('tool:brush'));
      await tester.pumpAndSettle();
      expect(session.panel, 'world');
      expect(session.brush, isNotNull);
      expect(key('brush-status'), findsOneWidget);
      final surface = key('brush-surface');
      expect(surface, findsOneWidget);

      // 2. Right-drag orbits and wheel zooms without leaving brush mode.
      final eyeBeforeOrbit = editor!.eye.clone();
      final rightDrag = await tester.startGesture(
        tester.getCenter(surface),
        buttons: kSecondaryMouseButton,
      );
      await rightDrag.moveBy(const Offset(40, -15));
      await rightDrag.up();
      await tester.pump();
      expect(editor!.eye, isNot(eyeBeforeOrbit));
      expect(session.brush, isNotNull);

      final distanceBeforeZoom = (editor!.eye - editor!.target).length;
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: tester.getCenter(surface),
          scrollDelta: const Offset(0, 120),
        ),
      );
      await tester.pump();
      expect(
        (editor!.eye - editor!.target).length,
        greaterThan(distanceBeforeZoom),
      );

      // 3. Painting on a blank stage creates world + item, and fovFar scales up.
      await tester.tap(surface);
      await tester.pumpAndSettle();
      expect(session.history.document.world, isNotNull);
      expect(session.history.document.world!['items'], hasLength(1));
      expect(
        editor!
            .camera(minFar: directorEditorMinFar(session.history.document))
            .fovFar,
        greaterThan(200),
      );

      // 4. Focus item moves editor target to the placed item.
      await tester.tap(key('brush-done'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Items'));
      await tester.pumpAndSettle();
      final item = session.history.document.world!['items'].single;
      final itemPoint = (item['points'] as List).first;
      await tester.tap(key('scenery-focus'));
      await tester.pumpAndSettle();
      expect(editor!.target.x, closeTo((itemPoint[0] as num).toDouble(), .001));
      expect(editor!.target.z, closeTo((itemPoint[1] as num).toDouble(), .001));

      // 5. Pending input disables scenery mutations and terrain edit.
      session.hasPendingInput = true;
      session.refresh();
      await tester.pumpAndSettle();
      await tester.tap(key('scenery-edit'));
      await tester.pumpAndSettle();
      expect(key('scenery-apply'), findsNothing);
      await tester.tap(find.text('Set'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(key('terrain'));
      await tester.tap(key('terrain'));
      await tester.pumpAndSettle();
      expect(key('scenery-apply'), findsNothing);

      // 6. Adding a camera in a large world extends camera['far'] > 200.
      session.hasPendingInput = false;
      session.refresh();
      await tester.pumpAndSettle();
      await tester.tap(key('tab:cameras'));
      await tester.pumpAndSettle();
      await tester.tap(key('camera-preset:current'));
      await tester.pumpAndSettle();
      expect(session.history.document.cameras.last['far'], greaterThan(200));

      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}
