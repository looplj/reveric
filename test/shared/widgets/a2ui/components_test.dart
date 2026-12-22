// 职责: 验证 A2UI 组件目录在桌面与移动端的渲染、双向绑定、IME 组词、checks 禁用、action 刷新与列表构建契约。
// 关联文件:
//   lib/shared/widgets/a2ui/surface_view.dart
//   lib/shared/widgets/a2ui/session.dart
//   lib/shared/widgets/a2ui/components/text_field.dart
//   lib/shared/widgets/a2ui/components/button.dart
//   lib/shared/widgets/a2ui/preview/samples.dart
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/text-input-ime.md

import 'dart:async';

import 'package:a2ui_agent/a2ui_agent.dart' show ExpressParser;
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:reveric/shared/components/reveric_button.dart';
import 'package:reveric/shared/components/reveric_checkbox.dart';
import 'package:reveric/shared/components/reveric_filter_chip.dart';
import 'package:reveric/shared/components/reveric_switch.dart';
import 'package:reveric/shared/components/reveric_text_field.dart';
import 'package:reveric/shared/database/novel_content_database.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/novel_workspace.dart';
import 'package:reveric/shared/models/production/asset_content.dart';
import 'package:reveric/shared/models/production/library_asset.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/character_providers.dart';
import 'package:reveric/shared/providers/production_canvas.dart';
import 'package:reveric/shared/providers/production_media.dart';
import 'package:reveric/shared/providers/storyboard.dart';
import 'package:reveric/shared/providers/workspace_navigation_provider.dart';
import 'package:reveric/shared/widgets/a2ui/chat_catalog.dart';
import 'package:reveric/shared/widgets/a2ui/chat_surface.dart';
import 'package:reveric/shared/widgets/a2ui/components/chart.dart';
import 'package:reveric/shared/widgets/a2ui/components/heatmap.dart';
import 'package:reveric/shared/widgets/a2ui/components/stat.dart';
import 'package:reveric/shared/widgets/a2ui/components/timeline.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/a2ui/preview/samples.dart';
import 'package:reveric/shared/widgets/a2ui/session.dart';
import 'package:reveric/shared/widgets/a2ui/surface_view.dart';
import 'package:reveric/shared/widgets/app_background.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

Widget _wrap(Widget child, {bool boundedHeight = true}) {
  return EasyLocalization(
    supportedLocales: const [Locale('en')],
    path: 'assets/translations',
    assetLoader: const MergingAssetLoader(),
    fallbackLocale: const Locale('en'),
    startLocale: const Locale('en'),
    child: Builder(
      builder: (context) {
        return ProviderScope(
          overrides: [appBackgroundActiveProvider.overrideWithValue(false)],
          child: MaterialApp(
            localizationsDelegates: context.revericLocalizationDelegates,
            supportedLocales: context.supportedLocales,
            locale: context.locale,
            theme: RevericThemeData.reveric.toThemeData(),
            home: RevericTheme(
              data: RevericThemeData.reveric,
              child: Scaffold(
                body: boundedHeight
                    ? SizedBox(width: 900, height: 700, child: child)
                    : SingleChildScrollView(
                        child: SizedBox(width: 900, child: child),
                      ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

A2uiSurfaceSession _session(A2uiSample sample, {A2uiActionHandler? onAction}) =>
    A2uiSurfaceSession.load(
      surfaceId: 'test-${sample.id}',
      messages: sample.messages,
      onAction: onAction,
    );

/// 渲染界面；测试结束时先拆树再释放会话（会话必须晚于界面释放）。
Future<A2uiSurfaceSession> _pump(
  WidgetTester tester,
  A2uiSample sample, {
  A2uiActionHandler? onAction,
  bool boundedHeight = true,
}) async {
  final session = _session(sample, onAction: onAction);
  addTearDown(session.dispose);
  addTearDown(() => tester.pumpWidget(const SizedBox.shrink()));
  await tester.pumpWidget(
    _wrap(A2uiSurfaceView(session: session), boundedHeight: boundedHeight),
  );
  await tester.pumpAndSettle();
  return session;
}

Finder _field(String label) => find.descendant(
  of: find.widgetWithText(RevericTextField, label),
  matching: find.byType(TextField),
);

Finder _button(String label) => find.widgetWithText(RevericButton, label);

Map<String, Object?> _form(A2uiSurfaceSession session) =>
    (session.dataSnapshot()! as Map)['form'] as Map<String, Object?>;

void main() {
  setUp(() => rootBundle.clear());

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  A2uiSurfaceSession chat(List<Map<String, Object?>> components) {
    final session = A2uiSurfaceSession.load(
      catalog: chatA2uiCatalog,
      surfaceId: 'chat',
      messages: {
        'version': a2uiProtocolVersion,
        'createSurface': {'components': components},
      },
    );
    addTearDown(session.dispose);
    return session;
  }

  test('charts reject invalid series before rendering', () {
    final data = <String, Object?>{
      'kind': 'pie',
      'title': 'Words',
      'labels': ['A'],
      'values': [10],
    };
    for (final invalid in <Map<String, Object?>>[
      {'kind': 'scatter'},
      {'title': ' '},
      {'labels': null},
      {
        'labels': [''],
      },
      {
        'labels': ['A', 'B'],
      },
      {'values': []},
      {
        'values': [0],
      },
      {
        'values': [-1],
      },
      {
        'values': ['1'],
      },
      {
        'values': [double.nan],
      },
      {
        'values': [double.infinity],
      },
      {'labels': List.filled(9, 'A'), 'values': List.filled(9, 1)},
      {
        'kind': 'line',
        'labels': List.filled(13, 'A'),
        'values': List.filled(13, 1),
      },
    ]) {
      expect(
        () => validateChatChart({...data, ...invalid}),
        throwsFormatException,
        reason: '$invalid',
      );
    }
    validateChatChart({
      ...data,
      'kind': 'line',
      'values': [0],
    });
    validateChatChart({
      ...data,
      'kind': 'bar',
      'values': [-10],
    });
    validateChatChart({
      'kind': 'hbar',
      'title': 'Shots',
      'labels': ['A', 'B'],
      'values': [4, 8],
      'target': 6,
    });
    validateChatChart({
      'kind': 'radar',
      'title': 'Profile',
      'labels': ['A', 'B', 'C'],
      'series': [
        {
          'name': 'Lead',
          'values': [80, 90, 70],
        },
      ],
      'target': 100,
    });
    validateChatChart({
      'kind': 'stacked_bar',
      'title': 'Mix',
      'labels': ['Ep1', 'Ep2'],
      'series': [
        {
          'name': 'Done',
          'values': [4, 2],
        },
        {
          'name': 'Todo',
          'values': [2, 5],
        },
      ],
    });
    validateChatStat({
      'label': 'Completion',
      'value': '8 / 12',
      'detail': '4 remaining',
      'progress': 67,
      'tone': 'positive',
    });
    validateChatTimeline({
      'title': 'Foreshadowing',
      'labels': ['Jade', 'Letter'],
      'starts': [1, 5],
      'ends': [12, 5],
      'unit': 'ch',
      'statuses': ['done', 'active'],
    });
    validateChatHeatmap({
      'title': 'Presence',
      'rows': ['Lin', 'Shen'],
      'columns': ['C1', 'C2', 'C3'],
      'values': [
        [2, 0, 3],
        [1, 4, 2],
      ],
      'unit': 'scenes',
    });
    expect(
      () => validateChatChart({
        'kind': 'stacked_bar',
        'title': 'Negative stack',
        'labels': ['A'],
        'series': [
          {
            'name': 'S1',
            'values': [-1],
          },
          {
            'name': 'S2',
            'values': [2],
          },
        ],
      }),
      throwsFormatException,
    );
    expect(
      () => validateChatStat({'label': 'Bad', 'value': '1', 'progress': -5}),
      throwsFormatException,
    );
    expect(
      () => validateChatTimeline({
        'title': 'Bad',
        'labels': ['A'],
        'starts': [5],
        'ends': [3],
      }),
      throwsFormatException,
    );
    expect(
      () => validateChatHeatmap({
        'title': 'Bad',
        'rows': ['R1'],
        'columns': ['C1'],
        'values': [
          [double.nan],
        ],
      }),
      throwsFormatException,
    );
  });

  testWidgets(
    'expanded chart kinds, Stat, Timeline and Heatmap render and interact across narrow and wide layouts',
    (tester) async {
      final surface = chat([
        {
          'id': 'root',
          'component': 'Column',
          'children': [
            'stats',
            'hbar',
            'radar',
            'stacked',
            'multiline',
            'timeline',
            'heatmap',
          ],
        },
        {
          'id': 'stats',
          'component': 'Row',
          'children': ['s1', 's2'],
        },
        {
          'id': 's1',
          'component': 'Stat',
          'label': 'Word count',
          'value': '31,240',
          'detail': 'Avg 2,628',
          'progress': 65,
          'tone': 'positive',
        },
        {
          'id': 's2',
          'component': 'Stat',
          'label': 'Open clues',
          'value': '3',
          'tone': 'warning',
        },
        {
          'id': 'hbar',
          'component': 'Chart',
          'kind': 'hbar',
          'title': 'Shot durations',
          'labels': ['Rain chase long label', 'Close-up'],
          'values': [8, 4],
          'unit': 's',
          'target': 6,
        },
        {
          'id': 'radar',
          'component': 'Chart',
          'kind': 'radar',
          'title': 'Character traits',
          'labels': ['Power', 'Wit', 'Charm', 'Arc'],
          'unit': 'pt',
          'target': 100,
          'series': [
            {
              'name': 'Lin',
              'values': [82, 90, 74, 92],
            },
            {
              'name': 'Shen',
              'values': [70, 95, 88, 86],
            },
          ],
        },
        {
          'id': 'stacked',
          'component': 'Chart',
          'kind': 'stacked_bar',
          'title': 'Scene mix',
          'labels': ['Act 1', 'Act 2'],
          'unit': 'scenes',
          'series': [
            {
              'name': 'Lead',
              'values': [4, 5],
            },
            {
              'name': 'Rival',
              'values': [2, 3],
            },
          ],
        },
        {
          'id': 'multiline',
          'component': 'Chart',
          'kind': 'line',
          'title': 'Tension curves',
          'labels': ['Ch1', 'Ch2', 'Ch3'],
          'target': 7,
          'series': [
            {
              'name': 'Main',
              'values': [5, 7, 9],
            },
            {
              'name': 'Sub',
              'values': [3, 6, 4],
            },
          ],
        },
        {
          'id': 'timeline',
          'component': 'Timeline',
          'title': 'Clue spans',
          'labels': ['Jade pendant', 'Secret note'],
          'starts': [1, 5],
          'ends': [12, 5],
          'unit': 'ch',
          'statuses': ['done', 'active'],
        },
        {
          'id': 'heatmap',
          'component': 'Heatmap',
          'title': 'Character presence',
          'rows': ['Lin', 'Shen'],
          'columns': ['C1', 'C2', 'C3', 'C4', 'C5', 'C6'],
          'values': [
            [3, 2, 0, 4, 1, 2],
            [1, 3, 2, 0, 2, 1],
          ],
          'unit': 'scenes',
        },
      ]);
      expect(surface.error.value, isNull);

      for (final (width, theme) in [
        (180.0, RevericThemeData.reveric),
        (580.0, RevericThemeData.revericDark),
      ]) {
        await tester.pumpWidget(
          _wrap(
            Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: RevericTheme(
                  data: theme,
                  child: ChatA2uiSurface(
                    session: surface,
                    work: localWorkRef('book'),
                  ),
                ),
              ),
            ),
            boundedHeight: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final text in [
          'Word count',
          '31,240',
          'Shot durations',
          'Rain chase long label',
          'Character traits',
          'Scene mix',
          'Tension curves',
          'Clue spans',
          '1–12 ch',
          '5 ch',
          'Character presence',
        ]) {
          expect(find.text(text), findsOneWidget, reason: '$width $text');
        }
        // Tap a series chip and a timeline row to verify interactive state.
        await tester.ensureVisible(find.text('Jade pendant'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Jade pendant'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Express and JSON charts keep exact values, labels and units on narrow and wide layouts',
    (tester) async {
      final parser = ExpressParser([chatA2uiCatalog]);
      final messages = parser.compile(
        'root = Chart("line", "Visits", ["Dec"], [0], "views")',
      );
      final line = A2uiSurfaceSession.load(
        surfaceId: 'visits',
        catalog: chatA2uiCatalog,
        messages: [for (final m in messages) m.toJson()],
      );
      addTearDown(line.dispose);
      expect(line.error.value, isNull);
      final bar = chat([
        {
          'id': 'root',
          'component': 'Chart',
          'kind': 'bar',
          'title': 'Delta',
          'labels': ['One long label that wraps on mobile', 'B'],
          'values': [-0.125, 40.25],
          'unit': 'ms',
        },
      ]);
      final pie = chat([
        {
          'id': 'root',
          'component': 'Chart',
          'kind': 'pie',
          'title': 'Shares',
          'labels': ['A', 'B', 'C'],
          'values': [2, 1, 0],
        },
      ]);
      for (final (width, theme) in [
        (180.0, RevericThemeData.reveric),
        (580.0, RevericThemeData.revericDark),
      ]) {
        await tester.pumpWidget(
          _wrap(
            Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: RevericTheme(
                  data: theme,
                  child: Column(
                    children: [
                      for (final session in [line, bar, pie])
                        ChatA2uiSurface(
                          session: session,
                          work: localWorkRef('book'),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            boundedHeight: false,
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final text in [
          'Visits',
          'Dec',
          '0 views',
          'Delta',
          'One long label that wraps on mobile',
          '-0.125 ms',
          '40.25 ms',
          'Shares',
          'C',
          '0',
          '67%',
          '33%',
        ]) {
          expect(find.text(text), findsOneWidget);
        }
        await tester.ensureVisible(find.text('A'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('A'));
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('A'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  test(
    'chat surfaces exclude interactive plugin components and forged IDs',
    () {
      expect(chatA2uiCatalog.functions, isEmpty);
      for (final widget in [
        {'component': 'ChapterCard', 'chapterId': 'chapter'},
        {'component': 'OutlineCard', 'outlineId': 'outline'},
        {'component': 'LoreCard', 'loreId': 'lore'},
        {'component': 'ForeshadowingCard', 'foreshadowingId': 'hint'},
        {'component': 'MediaCard', 'assetId': 'asset'},
        {'component': 'CanvasCard', 'canvasId': 'a'},
      ]) {
        expect(
          chat([
            {'id': 'root', ...widget},
          ]).error.value,
          isNull,
          reason: widget.toString(),
        );
      }
      for (final widget in [
        {
          'component': 'Button',
          'child': 'root',
          'action': {
            'event': {'name': 'save'},
          },
        },
        {'component': 'CharacterCard', 'characterId': ' '},
        {
          'component': 'CharacterCard',
          'characterId': 'character',
          'workId': 'other',
        },
        {'component': 'CanvasNodeCard', 'nodeId': 'node'},
      ]) {
        final session = chat([
          {'id': 'root', ...widget},
        ]);
        expect(session.error.value, isNotNull, reason: widget.toString());
      }
    },
  );

  testWidgets(
    'chat shows work data and opens only the tapped role, never a production node from another canvas',
    (tester) async {
      final work = localWorkRef('book');
      final now = DateTime(2026);
      final session = chat([
        {
          'id': 'root',
          'component': 'Column',
          'children': ['text', 'role', 'node', 'missing'],
        },
        {
          'id': 'text',
          'component': 'Text',
          'text': '[sample](https://invalid.example)',
        },
        {'id': 'role', 'component': 'CharacterCard', 'characterId': 'c'},
        {
          'id': 'node',
          'component': 'CanvasNodeCard',
          'canvasId': 'a',
          'nodeId': 'n',
        },
        {
          'id': 'missing',
          'component': 'CanvasNodeCard',
          'canvasId': 'a',
          'nodeId': 'wrong',
        },
      ]);
      expect(session.error.value, isNull);
      final requests = <WorkspaceNavigationRequest>[];
      final role = CharacterProfile(
        id: 'c',
        name: 'Ava',
        role: characterRoleProtagonist,
        gender: '',
        aliases: [],
        tags: [],
        biography: 'A lost pilot',
        appearance: '',
        description: '',
        currentState: '',
        identity: '',
        age: '',
        motivation: '',
        arc: '',
        personality: '',
        behaviorTags: [],
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      );
      final node = CanvasNode(
        id: 'n',
        canvasId: 'a',
        type: canvasNodeTypeText,
        title: 'Scene',
        content: 'At dawn',
        x: 0,
        y: 0,
        zIndex: 0,
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      );
      await tester.pumpWidget(
        _wrap(
          ProviderScope(
            overrides: [
              characterProfilesProvider(
                work,
              ).overrideWith((ref) => Stream.value([role])),
              productionCanvasSnapshotProvider((
                work: work,
                canvasId: 'a',
              )).overrideWith(
                (ref) => Stream.value((
                  canvas: CanvasEntry(
                    id: 'a',
                    name: 'Episode',
                    description: '',
                    kind: canvasKindProduction,
                    sortOrder: 0,
                    createdAt: now,
                    updatedAt: now,
                    deletedAt: notDeletedSentinel,
                  ),
                  nodes: [
                    node,
                    node.copyWith(
                      id: 'wrong',
                      canvasId: 'other',
                      content: 'Private',
                    ),
                  ],
                  edges: [],
                  clips: {},
                )),
              ),
            ],
            child: SizedBox(
              width: 240,
              child: ChatA2uiSurface(
                work: work,
                session: session,
                onOpenResource: requests.add,
              ),
            ),
          ),
          boundedHeight: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('A lost pilot'), findsOneWidget);
      expect(find.text('[sample](https://invalid.example)'), findsOneWidget);
      expect(find.text('At dawn'), findsOneWidget);
      expect(find.text('Private'), findsNothing);
      expect(requests, isEmpty);
      await tester.tap(find.text('At dawn'));
      await tester.pump();
      expect(requests, isEmpty);
      await tester.tap(find.text('Ava'));
      expect(requests.single.work, work);
      expect(requests.single.section, NovelWorkspaceSection.characters);
      expect(requests.single.itemId, 'c');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'canvas node, canvas and media cards hide internal canvas names, show status/specs and open canvas or media',
    (tester) async {
      final work = localWorkRef('book');
      final now = DateTime(2026);
      final session = chat([
        {
          'id': 'root',
          'component': 'Column',
          'children': ['pair', 'canvas', 'media'],
        },
        {
          'id': 'pair',
          'component': 'Row',
          'children': ['imgNode', 'textNode'],
        },
        {
          'id': 'imgNode',
          'component': 'CanvasNodeCard',
          'canvasId': 'c1',
          'nodeId': 'nImg',
        },
        {
          'id': 'textNode',
          'component': 'CanvasNodeCard',
          'canvasId': 'c1',
          'nodeId': 'nText',
        },
        {'id': 'canvas', 'component': 'CanvasCard', 'canvasId': 'c1'},
        {'id': 'media', 'component': 'MediaCard', 'assetId': 'a1'},
      ]);
      expect(session.error.value, isNull);

      final openedCanvases = <({String canvasId, String? nodeId})>[];
      final openedMedia = <String>[];
      final clip = ProductionClipRow(
        id: 'clip1',
        episodeId: '',
        kind: 'image',
        title: 'Little Duck',
        prompt:
            'A fluffy yellow duck standing in the center of a clean soft blue background with warm natural light from the left side.',
        inputs: const [],
        errorDismissed: false,
        referenceMode: 'reference',
        ratio: '16:9',
        resolution: '2K',
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      );
      final imgNode = CanvasNode(
        id: 'nImg',
        canvasId: 'c1',
        type: canvasNodeTypeImage,
        title: 'Little Duck',
        content: '',
        refType: canvasNodeRefTypeProductionClip,
        refId: 'clip1',
        x: 0,
        y: 0,
        zIndex: 0,
        sortOrder: 0,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      );
      final textNode = CanvasNode(
        id: 'nText',
        canvasId: 'c1',
        type: canvasNodeTypeText,
        title: 'Note',
        content: 'Keep natural light soft.',
        x: 100,
        y: 0,
        zIndex: 1,
        sortOrder: 1,
        createdAt: now,
        updatedAt: now,
        deletedAt: notDeletedSentinel,
      );
      final asset = LibraryAsset(
        resource: (asset: localAssetRef('a1'), version: 'v1'),
        novelId: 'book',
        name: 'Duck Poster',
        type: 'image',
        purpose: 'reference',
        content: const ImageAssetContent(
          mimeType: 'image/png',
          width: 1280,
          height: 720,
        ),
        favorite: false,
        inLibrary: true,
        createdAt: now,
      );

      await tester.pumpWidget(
        _wrap(
          ProviderScope(
            overrides: [
              productionCanvasSnapshotProvider((
                work: work,
                canvasId: 'c1',
              )).overrideWith(
                (ref) => Stream.value((
                  canvas: CanvasEntry(
                    id: 'c1',
                    name: canvasKindProduction,
                    description: 'Main board',
                    kind: canvasKindProduction,
                    sortOrder: 0,
                    createdAt: now,
                    updatedAt: now,
                    deletedAt: notDeletedSentinel,
                  ),
                  nodes: [imgNode, textNode],
                  edges: [],
                  clips: {'clip1': clip},
                )),
              ),
              productionClipTaskFeedbackProvider((
                work: work,
                clipId: 'clip1',
                adoptedAssetId: null,
              )).overrideWith((ref) => Stream.value(null)),
              libraryAssetProvider((
                source: localSource,
                assetId: 'a1',
              )).overrideWith((ref) => Stream.value(asset)),
            ],
            child: SizedBox(
              width: 420,
              child: ChatA2uiSurface(
                work: work,
                session: session,
                onOpenCanvas: (canvasId, {nodeId}) =>
                    openedCanvases.add((canvasId: canvasId, nodeId: nodeId)),
                onOpenMedia: openedMedia.add,
              ),
            ),
          ),
          boundedHeight: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      // 内部默认画布名 `production` 不得暴露到卡片文案。
      expect(find.textContaining('production'), findsNothing);
      expect(find.text('16:9 · 2K'), findsOneWidget);
      expect(find.text('Not generated'), findsOneWidget);
      expect(find.text('PNG'), findsOneWidget);
      expect(find.text('View in canvas'), findsNWidgets(3));

      await tester.ensureVisible(find.text('View in canvas').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('View in canvas').first);
      await tester.pump();
      expect(openedCanvases.last, (canvasId: 'c1', nodeId: 'nImg'));

      await tester.ensureVisible(find.text('View in canvas').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('View in canvas').last);
      await tester.pump();
      expect(openedCanvases.last, (canvasId: 'c1', nodeId: null));

      await tester.ensureVisible(find.text('Preview'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Preview'));
      await tester.pump();
      expect(openedMedia, ['a1']);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.android,
  ]) {
    testWidgets('every sample renders without layout errors ($platform)', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      try {
        for (final sample in [
          galleryA2uiSample,
          characterOrganizerA2uiSample,
          longListA2uiSample,
        ]) {
          final session = _session(sample);
          await tester.pumpWidget(_wrap(A2uiSurfaceView(session: session)));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: sample.id);
          expect(find.byType(A2uiSurface), findsOneWidget, reason: sample.id);
          await tester.pumpWidget(const SizedBox.shrink());
          session.dispose();
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  testWidgets('legacy accessibility labels still identify icon buttons', (
    tester,
  ) async {
    await _pump(tester, galleryA2uiSample);
    expect(find.byTooltip('更多'), findsOneWidget);
  });

  testWidgets('typing writes the bound data and refreshes bound text', (
    tester,
  ) async {
    final session = await _pump(tester, galleryA2uiSample);

    await tester.enterText(_field('人物名称'), '林');
    await tester.pump();

    expect(_form(session)['name'], '林');
    expect(find.text('实时预览：林'), findsOneWidget);
  });

  testWidgets('IME composing text is written only after commit', (
    tester,
  ) async {
    final session = await _pump(tester, galleryA2uiSample);
    await tester.showKeyboard(_field('人物名称'));

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'lin',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 0, end: 3),
      ),
    );
    await tester.pump();

    expect(_form(session)['name'], '');
    expect(tester.widget<TextField>(_field('人物名称')).controller!.text, 'lin');

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '林',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump();

    expect(_form(session)['name'], '林');
    expect(tester.testTextInput.hasAnyClients, isTrue);
  });

  testWidgets('data changed by an action is shown in the field', (
    tester,
  ) async {
    final session = await _pump(tester, galleryA2uiSample);

    session.applyDataUpdates(const [
      A2uiDataUpdate(path: '/form/name', value: '沈'),
    ]);
    await tester.pump();

    expect(tester.widget<TextField>(_field('人物名称')).controller!.text, '沈');
  });

  testWidgets('checks disable the button until they pass', (tester) async {
    final events = <A2uiActionEvent>[];
    final gate = Completer<List<A2uiDataUpdate>>();
    final session = await _pump(
      tester,
      galleryA2uiSample,
      onAction: (event) {
        events.add(event);
        return gate.future;
      },
    );

    expect(tester.widget<RevericButton>(_button('提交')).onPressed, isNull);

    await tester.enterText(_field('人物名称'), '林');
    session.applyDataUpdates(const [
      A2uiDataUpdate(path: '/form/genre', value: ['scifi']),
    ]);
    await tester.pump();

    expect(tester.widget<RevericButton>(_button('提交')).onPressed, isNotNull);

    await tester.ensureVisible(_button('提交'));
    await tester.tap(_button('提交'));
    await tester.pump();

    expect(events.single.name, 'submit');
    expect((events.single.context['form'] as Map)['name'], '林');
    expect(tester.widget<RevericButton>(_button('提交')).loading, isTrue);

    gate.complete(const [A2uiDataUpdate(path: '/status', value: '已提交')]);
    await tester.pump();
    await tester.pump();

    expect(tester.widget<RevericButton>(_button('提交')).loading, isFalse);
    expect(find.text('已提交'), findsOneWidget);
  });

  testWidgets('field errors show the rule message after the user edits', (
    tester,
  ) async {
    await _pump(tester, galleryA2uiSample);

    expect(find.text('请填写人物名称'), findsNothing);

    await tester.enterText(_field('人物名称'), '林');
    await tester.pump();
    await tester.enterText(_field('人物名称'), '');
    await tester.pump();

    expect(find.text('请填写人物名称'), findsOneWidget);
    expect(find.text('This field is required.'), findsNothing);
  });

  testWidgets('a rule without a message shows the localized fallback', (
    tester,
  ) async {
    await _pump(
      tester,
      A2uiSample(
        id: 'no_message',
        title: 'no message',
        messages: [
          {
            'version': a2uiProtocolVersion,
            'createSurface': {
              'surfaceId': 's',
              'dataModel': {'name': 'x'},
              'components': [
                {
                  'id': 'root',
                  'component': 'TextField',
                  'label': 'Name',
                  'value': {'@path': '/name'},
                  'checks': [
                    {
                      'condition': {
                        '@call': 'required',
                        'args': {
                          'value': {'@path': '/name'},
                        },
                      },
                    },
                  ],
                },
              ],
            },
          },
        ],
      ),
    );

    await tester.enterText(_field('Name'), '');
    await tester.pump();

    expect(find.text('Invalid value'), findsOneWidget);
  });

  testWidgets('choice, check box and switch write their values', (
    tester,
  ) async {
    final session = await _pump(tester, galleryA2uiSample);

    await tester.ensureVisible(find.widgetWithText(RevericFilterChip, '群像'));
    await tester.tap(find.widgetWithText(RevericFilterChip, '群像'));
    await tester.pump();
    await tester.tap(find.widgetWithText(RevericFilterChip, '悬疑'));
    await tester.pump();
    expect(_form(session)['tags'], ['群像']);

    await tester.ensureVisible(find.text('冷峻'));
    await tester.tap(find.text('冷峻'));
    await tester.pump();
    expect(_form(session)['moods'], ['cold']);

    await tester.ensureVisible(find.text('我已确认人物设定不与已有角色冲突'));
    await tester.tap(find.text('我已确认人物设定不与已有角色冲突'));
    await tester.pump();
    expect(_form(session)['agree'], isTrue);
    expect(
      tester.widget<RevericCheckbox>(find.byType(RevericCheckbox).last).value,
      isTrue,
    );

    await tester.ensureVisible(find.byType(RevericSwitch));
    await tester.tap(find.byType(RevericSwitch));
    await tester.pump();
    expect(_form(session)['notify'], isFalse);
  });

  testWidgets('single choice opens the select menu and writes a list', (
    tester,
  ) async {
    final session = await _pump(tester, galleryA2uiSample);

    await tester.ensureVisible(find.text('Choose…'));
    await tester.tap(find.text('Choose…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('科幻').last);
    await tester.pumpAndSettle();

    expect(_form(session)['genre'], ['scifi']);
  });

  testWidgets('template lists follow data returned by an action', (
    tester,
  ) async {
    await _pump(
      tester,
      characterOrganizerA2uiSample,
      onAction: characterOrganizerA2uiSample.respond,
    );

    expect(find.text('第 6 章登场。'), findsOneWidget);
    expect(find.text('第 8 章登场。'), findsNothing);
    // 模板内 formatString 的相对路径按当前条目解析。
    expect(
      find.textContaining('人物 1 · 主角', findRichText: true),
      findsOneWidget,
    );

    await tester.tap(_button('刷新'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(find.text('已刷新：共 8 个人物'), findsOneWidget);
    expect(find.text('第 8 章登场。', skipOffstage: false), findsOneWidget);
  });

  testWidgets('a List root builds only the visible rows', (tester) async {
    await _pump(tester, longListA2uiSample);

    expect(find.text('人物 1'), findsOneWidget);
    expect(find.text('人物 300', skipOffstage: false), findsNothing);
  });

  testWidgets('surfaces lay out by content height when height is unbounded', (
    tester,
  ) async {
    await _pump(tester, longListA2uiSample, boundedHeight: false);

    expect(tester.takeException(), isNull);
    expect(find.text('人物 300', skipOffstage: false), findsOneWidget);
  });

  testWidgets('a row of buttons wraps instead of overflowing', (tester) async {
    final sample = A2uiSample(
      id: 'buttons',
      title: 'buttons',
      messages: [
        {
          'version': a2uiProtocolVersion,
          'createSurface': {
            'surfaceId': 'test-buttons',
            'components': [
              {
                'id': 'root',
                'component': 'Row',
                'children': [for (var i = 0; i < 12; i++) 'b$i'],
              },
              for (var i = 0; i < 12; i++) ...[
                {
                  'id': 'b$i',
                  'component': 'Button',
                  'child': 'b${i}_label',
                  'action': {
                    'event': {'name': 'tap'},
                  },
                },
                {'id': 'b${i}_label', 'component': 'Text', 'text': '操作按钮 $i'},
              ],
            ],
          },
        },
      ],
    );
    await _pump(tester, sample);

    expect(tester.takeException(), isNull);
    expect(find.byType(Wrap), findsOneWidget);
    final first = tester.getTopLeft(_button('操作按钮 0'));
    final last = tester.getTopLeft(_button('操作按钮 11'));
    expect(last.dy, greaterThan(first.dy));
  });

  testWidgets('an invalid surface shows a local error', (tester) async {
    await _pump(tester, invalidA2uiSample);

    expect(find.text("This view can't be shown"), findsOneWidget);
  });
}
