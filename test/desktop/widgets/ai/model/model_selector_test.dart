// 职责: 测试统一 ModelSelector 的 compact / field 两种形态：闭合态展示、菜单展开、选中与未设置回调、左侧服务商筛选、右侧推理强度栏选择
// 关联文件:
//   lib/desktop/widgets/ai/model/model_selector.dart
//   lib/shared/models/ai_provider.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/desktop/widgets/ai/model/model_selector.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/ai_provider.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/settings/provider_logo.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

const _models = [
  AiModelOption(
    providerId: 'custom',
    providerDisplayName: 'Custom',
    model: 'mimo-v2.5',
    modelDisplayName: 'MiMo V2.5',
    kind: AiModelKind.chat,
  ),
  AiModelOption(
    providerId: 'deepseek',
    providerDisplayName: 'DeepSeek',
    model: 'deepseek-chat',
    kind: AiModelKind.chat,
  ),
];

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  setUp(rootBundle.clear);

  testWidgets(
    'compact: shows configured display name and selecting fires onSelect',
    (tester) async {
      AiModelOption? picked;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ModelSelector.compact(
              colors: RevericTheme.colorsOf(context),
              typo: RevericTheme.typographyOf(context),
              modelName: 'MiMo V2.5',
              resolvedId: 'custom::mimo-v2.5',
              availableModels: _models,
              showAddModel: false,
              onSelect: (option) => picked = option,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('MiMo V2.5'), findsOneWidget);
      expect(find.text('mimo-v2.5'), findsNothing);

      await tester.tap(find.text('MiMo V2.5'));
      await tester.pumpAndSettle();

      // 菜单出现：另一 provider 名只在菜单里出现，足以证明菜单已展开。
      expect(find.text('DeepSeek'), findsOneWidget);
      await tester.tap(find.text('deepseek-chat'));
      await tester.pumpAndSettle();

      expect(picked?.id, 'deepseek::deepseek-chat');
    },
  );

  testWidgets(
    'compact: picking a model keeps the menu open for the effort column',
    (tester) async {
      const reasoner = AiModelOption(
        providerId: 'deepseek',
        providerDisplayName: 'DeepSeek',
        model: 'deepseek-reasoner',
        kind: AiModelKind.chat,
        reasoningEfforts: ['low', 'medium', 'high'],
      );
      AiModelOption? picked;
      (AiModelOption, String)? pickedEffort;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ModelSelector.compact(
              colors: RevericTheme.colorsOf(context),
              typo: RevericTheme.typographyOf(context),
              modelName: 'MiMo V2.5',
              resolvedId: 'custom::mimo-v2.5',
              availableModels: [_models.first, reasoner],
              showAddModel: false,
              onSelect: (option) => picked = option,
              onSelectWithEffort: (option, effort) =>
                  pickedEffort = (option, effort),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('MiMo V2.5'));
      await tester.pumpAndSettle();
      // 当前模型不支持推理档位：右栏只有提示，没有档位可点。
      // 右栏标题不重复模型名：触发器和模型行各一处。
      expect(find.text('Low'), findsNothing);
      expect(find.text('MiMo V2.5'), findsNWidgets(2));

      await tester.tap(find.text('deepseek-reasoner'));
      await tester.pumpAndSettle();

      // 选中模型立即回调，但菜单不关，右栏换成该模型的档位。
      // 模型名只留在列表行，右栏不再重复。
      expect(picked?.id, reasoner.id);
      expect(find.text('deepseek-reasoner'), findsOneWidget);
      expect(find.text('Low'), findsOneWidget);
      expect(find.text('High'), findsOneWidget);

      await tester.tap(find.text('High'));
      await tester.pumpAndSettle();

      expect(pickedEffort?.$1.id, reasoner.id);
      expect(pickedEffort?.$2, 'high');
      expect(find.text('deepseek-reasoner'), findsNothing);
    },
  );

  testWidgets('compact: tapping the current model keeps its effort', (
    tester,
  ) async {
    const reasoner = AiModelOption(
      providerId: 'deepseek',
      providerDisplayName: 'DeepSeek',
      model: 'deepseek-reasoner',
      kind: AiModelKind.chat,
      reasoningEfforts: ['low', 'medium', 'high'],
    );
    var effort = 'high';
    var selectCount = 0;
    await tester.pumpWidget(
      _wrap(
        StatefulBuilder(
          builder: (context, setState) => ModelSelector.compact(
            colors: RevericTheme.colorsOf(context),
            typo: RevericTheme.typographyOf(context),
            modelName: reasoner.model,
            resolvedId: reasoner.id,
            availableModels: [reasoner],
            showAddModel: false,
            selectedEffort: effort,
            onSelect: (option) {
              selectCount++;
              setState(() => effort = option.defaultReasoningEffort!);
            },
            onSelectWithEffort: (option, next) => setState(() => effort = next),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('deepseek-reasoner'));
    await tester.pumpAndSettle();
    // 模型名在触发器和菜单行各一处，点行而不是再点触发器。
    await tester.tap(find.text('deepseek-reasoner').last);
    await tester.pumpAndSettle();

    expect(selectCount, 0);
    expect(effort, 'high');
    expect(
      find.descendant(
        of: find.byType(ModelSelector),
        matching: find.text('High'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ModelSelector),
        matching: find.text('Medium'),
      ),
      findsNothing,
    );
    expect(find.text('Low'), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(InkWell, 'High'),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is RevericIcon &&
              widget.assetPath == RevericIcons.check_rounded,
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('compact: provider rail filters the model list', (tester) async {
    await tester.pumpWidget(
      _wrap(
        Builder(
          builder: (context) => ModelSelector.compact(
            colors: RevericTheme.colorsOf(context),
            typo: RevericTheme.typographyOf(context),
            modelName: 'MiMo V2.5',
            resolvedId: 'custom::mimo-v2.5',
            availableModels: _models,
            showAddModel: false,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('MiMo V2.5'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('DeepSeek'));
    await tester.pumpAndSettle();
    expect(find.text('deepseek-chat'), findsOneWidget);
    // 闭合态触发器也显示 MiMo V2.5，菜单里的那行被筛掉后只剩一处。
    expect(find.text('MiMo V2.5'), findsOneWidget);

    await tester.tap(find.byTooltip('All'));
    await tester.pumpAndSettle();
    expect(find.text('MiMo V2.5'), findsNWidgets(2));
  });

  testWidgets(
    'compact: effort column hides when the selected model is filtered out',
    (tester) async {
      const reasoner = AiModelOption(
        providerId: 'deepseek',
        providerDisplayName: 'DeepSeek',
        model: 'deepseek-reasoner',
        kind: AiModelKind.chat,
        reasoningEfforts: ['low', 'medium', 'high'],
      );
      (AiModelOption, String)? pickedEffort;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ModelSelector.compact(
              colors: RevericTheme.colorsOf(context),
              typo: RevericTheme.typographyOf(context),
              modelName: reasoner.model,
              resolvedId: reasoner.id,
              availableModels: [_models.first, reasoner],
              showAddModel: false,
              selectedEffort: 'high',
              onSelect: (_) {},
              onSelectWithEffort: (option, effort) =>
                  pickedEffort = (option, effort),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(reasoner.model));
      await tester.pumpAndSettle();
      expect(find.text('Low'), findsOneWidget);
      // 触发器药丸和右栏各一处。
      expect(find.text('High'), findsNWidgets(2));

      await tester.tap(find.byTooltip('Custom'));
      await tester.pumpAndSettle();

      expect(find.text('Low'), findsNothing);
      expect(find.text('High'), findsOneWidget);
      expect(
        find.text('Select a reasoning model to adjust its effort here.'),
        findsOneWidget,
      );
      expect(find.text('MiMo V2.5'), findsOneWidget);
      expect(pickedEffort, isNull);

      await tester.tap(find.byTooltip('All'));
      await tester.pumpAndSettle();
      expect(find.text('Low'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'mimo');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();

      expect(find.text('Low'), findsNothing);
      expect(
        find.text('Select a reasoning model to adjust its effort here.'),
        findsOneWidget,
      );
      expect(pickedEffort, isNull);
      expect(find.text(reasoner.model), findsOneWidget);
    },
  );

  testWidgets(
    'compact: provider rail shows brand logos and names on hover',
    (tester) async {
      const models = [
        AiModelOption(
          providerId: 'prv88abcd',
          providerType: 'api88',
          providerDisplayName: '88API',
          model: 'gemini-3.8-flash',
          kind: AiModelKind.chat,
        ),
        AiModelOption(
          providerId: 'prv91abcd',
          providerType: 'token91',
          providerDisplayName: '91Token',
          model: 'claude-opus',
          kind: AiModelKind.chat,
        ),
        AiModelOption(
          providerId: 'prvcustom1',
          providerType: 'relay',
          providerDisplayName: 'Arcadia',
          model: 'custom-model',
          kind: AiModelKind.chat,
        ),
      ];
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ModelSelector.compact(
              colors: RevericTheme.colorsOf(context),
              typo: RevericTheme.typographyOf(context),
              modelName: 'gemini-3.8-flash',
              resolvedId: models.first.id,
              availableModels: models,
              showAddModel: false,
              onSelect: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('gemini-3.8-flash'));
      await tester.pumpAndSettle();

      final logos = tester
          .widgetList<ProviderLogo>(find.byType(ProviderLogo))
          .toList();
      expect(logos.map((logo) => logo.type), ['api88', 'token91']);
      expect(
        logos.every((logo) => logo.size < RevericSizes.iconButtonSize),
        isTrue,
      );
      // 有 logo 的渠道不再用名称前两个字占位。
      expect(find.text('88'), findsNothing);
      expect(find.text('91'), findsNothing);
      // 未收录类型仍用名称前两个字，悬停看全名。
      expect(find.text('Ar'), findsOneWidget);
      expect(find.byTooltip('Arcadia'), findsOneWidget);

      await tester.tap(find.byTooltip('91Token'));
      await tester.pumpAndSettle();
      expect(find.text('claude-opus'), findsOneWidget);
      expect(find.text('custom-model'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  // 配置提供展示名时优先使用；缺失或空白时展示模型 ID。
  test('model display name is used whenever the channel provides one', () {
    const custom = AiModelOption(
      providerId: 'custom',
      providerDisplayName: 'Custom',
      model: 'deepseek-v4-flash',
      modelDisplayName: 'DeepSeek V4 Flash',
      kind: AiModelKind.chat,
    );
    const namedProvider = AiModelOption(
      providerId: 'deepseek',
      providerDisplayName: 'DeepSeek',
      model: 'deepseek-v4-flash',
      modelDisplayName: 'DeepSeek V4 Flash',
      kind: AiModelKind.chat,
    );
    const withoutDisplayName = AiModelOption(
      providerId: 'deepseek',
      providerDisplayName: 'DeepSeek',
      model: 'deepseek-v4-flash',
      kind: AiModelKind.chat,
    );
    const blankDisplayName = AiModelOption(
      providerId: 'deepseek',
      providerDisplayName: 'DeepSeek',
      model: 'deepseek-v4-flash',
      modelDisplayName: '   ',
      kind: AiModelKind.chat,
    );

    expect(custom.displayModelName, 'DeepSeek V4 Flash');
    expect(namedProvider.displayModelName, 'DeepSeek V4 Flash');
    expect(withoutDisplayName.displayModelName, 'deepseek-v4-flash');
    expect(blankDisplayName.displayModelName, 'deepseek-v4-flash');
  });

  testWidgets('field: placeholder when unset, picks a model and an unset row', (
    tester,
  ) async {
    String? changedTo = 'sentinel';
    await tester.pumpWidget(
      _wrap(
        ModelSelector.field(
          availableModels: _models,
          selectedId: null,
          unsetLabel: '跟随上层',
          onChanged: (id) => changedTo = id,
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 未选中闭合态显示 unset 文案。
    expect(find.text('跟随上层'), findsOneWidget);

    await tester.tap(find.text('跟随上层'));
    await tester.pumpAndSettle();

    // 选一个真实模型 -> onChanged 拿到它的 id。
    await tester.tap(find.text('deepseek-chat'));
    await tester.pumpAndSettle();
    expect(changedTo, 'deepseek::deepseek-chat');

    // 重新打开并选「未设置」项 -> onChanged 拿到 null。
    await tester.tap(find.byType(ModelSelector));
    await tester.pumpAndSettle();
    await tester.tap(find.text('跟随上层').last);
    await tester.pumpAndSettle();
    expect(changedTo, isNull);
  });

  testWidgets('field: menu list does not use primary scroll controller', (
    tester,
  ) async {
    final models = List.generate(
      12,
      (index) => AiModelOption(
        providerId: 'provider-$index',
        providerDisplayName: 'Provider $index',
        model: 'model-$index',
        kind: AiModelKind.chat,
      ),
    );

    await tester.pumpWidget(
      _app(
        home: RevericTheme(
          data: RevericThemeData.reveric,
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: 420,
                height: 360,
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      const SizedBox(height: 260),
                      ModelSelector.field(
                        availableModels: models,
                        selectedId: models.first.id,
                        showAddModel: false,
                        onChanged: (_) {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(ModelSelector));
    await tester.pumpAndSettle();

    final menuList = tester.widget<ListView>(find.byType(ListView).last);
    expect(menuList.primary, isFalse);
  });

  testWidgets(
    'field: near bottom of viewport opens upward so models stay on screen',
    (tester) async {
      // 模拟 start_dialog：模型字段贴在可视区底部，向下展开会被窗口裁切。
      final models = List.generate(
        6,
        (index) => AiModelOption(
          providerId: 'provider-$index',
          providerDisplayName: 'Provider $index',
          model: 'model-$index',
          kind: AiModelKind.chat,
        ),
      );

      await tester.binding.setSurfaceSize(const Size(800, 500));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _app(
          home: RevericTheme(
            data: RevericThemeData.reveric,
            child: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 24),
                  child: SizedBox(
                    width: 360,
                    child: ModelSelector.field(
                      availableModels: models,
                      selectedId: models.first.id,
                      showAddModel: false,
                      onChanged: (_) {},
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final triggerTop = tester.getTopLeft(find.byType(ModelSelector)).dy;

      await tester.tap(find.byType(ModelSelector));
      await tester.pumpAndSettle();

      // 菜单应翻转到触发器上方：最后一项完全可见且位于触发器之上。
      final lastModel = find.text('model-5');
      expect(lastModel, findsOneWidget);
      final lastRect = tester.getRect(lastModel);
      expect(lastRect.bottom, lessThan(triggerTop));
      expect(lastRect.top, greaterThanOrEqualTo(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('field: empty message when no models', (tester) async {
    await tester.pumpWidget(
      _wrap(
        ModelSelector.field(
          availableModels: const [],
          selectedId: null,
          emptyMessage: '暂无可用模型',
          onChanged: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无可用模型'), findsOneWidget);
  });
}

Widget _wrap(Widget child) {
  return _app(
    home: RevericTheme(
      data: RevericThemeData.reveric,
      child: Scaffold(
        body: Center(child: SizedBox(width: 360, child: child)),
      ),
    ),
  );
}

/// 菜单里的搜索框、页脚和 effort 标签都走 i18n，需要真实 EasyLocalization 环境。
Widget _app({required Widget home}) => EasyLocalization(
  supportedLocales: const [Locale('en'), Locale('zh', 'CN')],
  path: 'assets/translations',
  assetLoader: const MergingAssetLoader(),
  startLocale: const Locale('en'),
  fallbackLocale: const Locale('en'),
  saveLocale: false,
  child: Builder(
    builder: (context) => MaterialApp(
      localizationsDelegates: context.revericLocalizationDelegates,
      supportedLocales: context.supportedLocales,
      locale: context.locale,
      theme: RevericThemeData.reveric.toThemeData(),
      // 与应用一致：主题包在 Navigator 之上，overlay 菜单里也能取到。
      builder: (context, child) =>
          RevericTheme(data: RevericThemeData.reveric, child: child!),
      home: home,
    ),
  ),
);
