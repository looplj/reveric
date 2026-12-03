// 职责: 验证本地 MCP 配置预览与剪贴板内容跟随客户端和监听状态。
// 关联文件:
//   lib/shared/widgets/settings/mcp/server_section.dart
//   lib/shared/widgets/settings/mcp/client_configuration.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reveric/shared/components/reveric_segmented_control.dart';
import 'package:reveric/shared/localization/app_localization.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/mcp_server/config.dart';
import 'package:reveric/shared/models/mcp_server/runtime_state.dart';
import 'package:reveric/shared/providers/mcp_server_providers.dart';
import 'package:reveric/shared/theme/theme.dart';
import 'package:reveric/shared/widgets/settings/mcp/server_section.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });
  setUp(() => rootBundle.clear());

  testWidgets(
    'previews and copies the selected client configuration for the bound port',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final runtime = StreamController<McpServerRuntimeState>.broadcast();
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      String? clipboard;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = call.arguments['text'] as String;
          }
          return null;
        },
      );

      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              mcpServerSettingsProvider.overrideWith(
                (_) => Stream.value(const McpServerSettings(enabled: true)),
              ),
              mcpServerRuntimeStateProvider.overrideWith((_) => runtime.stream),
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
                  home: const RevericTheme(
                    data: RevericThemeData.reveric,
                    child: Scaffold(
                      body: SingleChildScrollView(
                        padding: EdgeInsets.all(RevericSpacing.x4l),
                        child: McpServerSection(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        runtime.add(
          const McpServerRuntimeState(status: McpServerStatus.starting),
        );
        await tester.pumpAndSettle();
        expect(find.text('Starting server…'), findsOneWidget);
        expect(find.text('Copy configuration'), findsNothing);

        const url = 'http://127.0.0.1:8652/mcp';
        runtime.add(
          const McpServerRuntimeState(
            status: McpServerStatus.running,
            boundPort: 8652,
          ),
        );
        await tester.pumpAndSettle();
        expect(
          tester
              .getSemantics(find.text(url))
              .getSemanticsData()
              .flagsCollection
              .isTextField,
          isFalse,
        );
        await tester.tap(find.byTooltip('Copy URL'));
        await tester.pump();
        expect(clipboard, url);

        final clientSelector = find.byWidgetPredicate(
          (widget) => widget is RevericSegmentedControl,
        );
        for (final (client, guide, includeType) in [
          ('Codex', '~/.codex/config.toml', false),
          ('Claude Code', '.mcp.json', true),
          ('Cursor', '~/.cursor/mcp.json', false),
          ('JSON', 'clients that accept mcpServers JSON', true),
        ]) {
          await tester.tap(
            find.descendant(of: clientSelector, matching: find.text(client)),
          );
          await tester.pumpAndSettle();
          expect(find.textContaining(guide), findsOneWidget);
          final copyConfig = find.text('Copy configuration');
          await tester.ensureVisible(copyConfig);
          await tester.tap(copyConfig);
          await tester.pump();

          final expected = client == 'Codex'
              ? '[mcp_servers.reveric]\nurl = "$url"\n'
              : const JsonEncoder.withIndent('  ').convert({
                  'mcpServers': {
                    'reveric': {if (includeType) 'type': 'http', 'url': url},
                  },
                });
          final preview = find.text(expected);
          expect(preview, findsOneWidget);
          expect(
            tester
                .getSemantics(preview)
                .getSemanticsData()
                .flagsCollection
                .isTextField,
            isFalse,
          );
          expect(clipboard, expected);
        }

        runtime.add(
          const McpServerRuntimeState(
            status: McpServerStatus.running,
            boundPort: 8652,
            lanAddresses: ['192.0.2.10'],
          ),
        );
        await tester.pumpAndSettle();
        final addressSelector = find.text('This device');
        await tester.ensureVisible(addressSelector);
        await tester.tap(addressSelector);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Local network (192.0.2.10)'));
        await tester.pumpAndSettle();
        const lanUrl = 'http://192.0.2.10:8652/mcp';
        expect(find.text(lanUrl), findsOneWidget);
        await tester.tap(find.byTooltip('Copy URL').hitTestable());
        await tester.pump();
        expect(clipboard, lanUrl);
        final copyLanConfig = find.text('Copy configuration');
        await tester.ensureVisible(copyLanConfig);
        await tester.tap(copyLanConfig);
        await tester.pump();
        expect(jsonDecode(clipboard!), {
          'mcpServers': {
            'reveric': {'type': 'http', 'url': lanUrl},
          },
        });

        runtime.add(const McpServerRuntimeState());
        await tester.pumpAndSettle();
        expect(find.text('Server off'), findsOneWidget);
        expect(find.text(url), findsNothing);
        expect(find.text('Copy configuration'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await runtime.close();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      }
    },
    variant: TargetPlatformVariant({TargetPlatform.macOS}),
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
