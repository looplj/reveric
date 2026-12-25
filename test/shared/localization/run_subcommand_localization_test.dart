// 职责: 验证 Run 各子命令在中英文中展示明确动作，并区分附件目录与正文读取。
// 关联文件:
//   lib/shared/widgets/ai/tools/tool_card_descriptor.dart
//   lib/shared/services/ai/tools_run.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
//   assets/translations/en/tool.json
//   assets/translations/zh-CN/tool.json
// 遵循的 Rules:
//   .agents/rules/testing.md
//   .agents/rules/i18n.md

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/localization/merging_asset_loader.dart';
import 'package:reveric/shared/models/ai_message_block.dart';
import 'package:reveric/shared/widgets/ai/tools/tool_card_descriptor.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:reveric/shared/localization/app_localization.dart';

const _commands = <String, List<String>>{
  'settings': ['open'],
  'ui': ['render'],
  'debug': ['log'],
  'files': ['list', 'read-text', 'grep', 'remove'],
  'assets': ['list', 'read'],
  'images': ['inspect', 'view'],
  'audios': ['metadata', 'inspect', 'visualize', 'listen'],
  'videos': ['metadata', 'inspect', 'visualize', 'watch', 'frames'],
  'stagings': [
    'model-spec',
    'import-texture',
    'model-list',
    'model-read',
    'model-build',
    'render',
    'schema',
    'presets',
    'sample',
    'inspect',
    'frames',
    'create',
    'duplicate',
  ],
  'editing': [
    'list',
    'read',
    'create',
    'duplicate',
    'apply',
    'undo',
    'redo',
    'preview',
    'export',
    'cleanup',
    'frames',
    'inspect_audio',
    'visualize_audio',
    'listen_audio',
  ],
  'compose': [
    'spec',
    'list',
    'read',
    'write',
    'patch',
    'validate',
    'frames',
    'preview',
    'export',
  ],
  'ffmpeg': ['capabilities', 'probe', 'execute'],
  'agent-skills': [
    'list',
    'read',
    'create',
    'update',
    'delete',
    'search',
    'get',
    'install',
    'reference-list',
    'reference-get',
    'reference-create',
    'reference-update',
    'reference-move',
    'reference-delete',
  ],
  'themes': ['list', 'read', 'create', 'update', 'apply', 'delete'],
  'agent-rules': ['list', 'read', 'create', 'update', 'delete'],
  'subagents': ['list', 'read', 'create', 'update', 'delete'],
  'sessions': ['list', 'read', 'search', 'get'],
  'novel': ['add-to-library'],
  'maps': ['draft'],
  'notify': ['progress', 'question', 'complete', 'error'],
  'characters': ['generate-avatar', 'generate-photo'],
  'items': ['generate-photo'],
};

AiToolCallBlock _run(
  String command,
  String? subcommand, {
  Map<String, dynamic> options = const {},
  Map<String, dynamic>? result,
}) => AiToolCallBlock(
  id: 'block',
  callId: 'call',
  toolName: 'Run',
  arguments: {
    'command': command,
    'subcommand': ?subcommand,
    'options': options,
  },
  status: AiToolCallStatus.success,
  result: result,
);

void main() {
  setUp(() => rootBundle.clear());
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
  });

  testWidgets(
    'all supported Run operations have distinct localized titles in both languages',
    (tester) async {
      late BuildContext localizedContext;
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
          path: 'assets/translations',
          assetLoader: const MergingAssetLoader(),
          fallbackLocale: const Locale('zh', 'CN'),
          startLocale: const Locale('zh', 'CN'),
          saveLocale: false,
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.revericLocalizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: Builder(
                builder: (context) {
                  localizedContext = context;
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final locale in [const Locale('zh', 'CN'), const Locale('en')]) {
        await localizedContext.setLocale(locale);
        await tester.pumpAndSettle();
        final context = localizedContext;
        for (final entry in _commands.entries) {
          final namespaceTitle = localizedToolCallTitle(
            context,
            _run(entry.key, null),
          );
          final titles = <String>{};
          for (final subcommand in entry.value) {
            final block = _run(entry.key, subcommand);
            final title = localizedToolCallTitle(context, block);
            expect(title, isNotEmpty);
            expect(title, isNot(contains('tool.')));
            expect(
              title,
              isNot(namespaceTitle),
              reason: '${entry.key} $subcommand must name the operation',
            );
            expect(toolActionVerb(context, block), title);
            expect(
              titles.add(title),
              isTrue,
              reason: '${entry.key} $subcommand must remain distinguishable',
            );
          }
        }
        for (final action in [
          ('settings', 'open', '打开', 'Open'),
          ('files', 'read-text', '读取文本', 'Read text'),
          ('files', 'grep', '搜索文本', 'Search text'),
          ('images', 'view', '查看图片', 'View image'),
          ('videos', 'metadata', '读取视频元数据', 'Read video metadata'),
          ('audios', 'metadata', '读取音频元数据', 'Read audio metadata'),
          ('videos', 'watch', '查看连续帧', 'View consecutive frames'),
        ]) {
          final expected = locale.languageCode == 'zh' ? action.$3 : action.$4;
          expect(
            localizedRunCommandAction(context, action.$1, action.$2),
            expected,
          );
          for (final status in [
            AiToolCallStatus.running,
            AiToolCallStatus.success,
          ]) {
            final block = _run(action.$1, action.$2).copyWith(status: status);
            expect(localizedToolCallTitle(context, block), expected);
            expect(toolActionVerb(context, block), expected);
          }
          final restored = AiToolCallBlock(
            id: 'restored',
            callId: 'restored',
            toolName: 'Run',
            arguments: const {},
            status: AiToolCallStatus.success,
            result: {'command': '${action.$1} ${action.$2}'},
          );
          expect(localizedToolCallTitle(context, restored), expected);
        }

        for (final command in ['images', 'audios', 'videos']) {
          final file = _run(command, 'inspect', options: {'path': '媒体/样例'});
          expect(toolRowTarget(context, file, null), '媒体/样例');
          final asset = _run(
            command,
            'inspect',
            options: {'asset_id': 'media-1'},
          );
          expect(toolRowTarget(context, asset, null), 'media-1');
          final named = asset.copyWith(result: {'name': '片尾'});
          expect(toolRowTarget(context, named, null), '片尾');
        }

        for (final (section, zh, en) in [
          ('general', '通用', 'General'),
          ('appearance', '外观', 'Appearance'),
          ('editor', '编辑器', 'Editor'),
          ('reading', '阅读', 'Reading'),
          ('ai_agents', 'AI 助手', 'AI Assistant'),
          ('providers', '模型配置', 'Models'),
          ('usage', 'AI 用量', 'AI Usage'),
          ('mcp', 'MCP', 'MCP'),
          ('plugins', '插件', 'Plugins'),
          ('backup', '备份', 'Backup'),
          ('about', '关于', 'About'),
          ('im', 'IM 连接', 'IM Connection'),
          ('storage', '存储', 'Storage'),
        ]) {
          final block = _run('settings', 'open', options: {'section': section});
          final verb = locale.languageCode == 'zh' ? '打开' : 'Open';
          final target = locale.languageCode == 'zh' ? zh : en;
          expect(localizedToolCallTitle(context, block), verb);
          expect(toolRowTarget(context, block, null), target);
          expect(toolHeaderSubtitle(context, block, null), '$verb $target');
        }
        expect(
          toolRowTarget(context, _run('help', 'settings'), null),
          locale.languageCode == 'zh' ? '设置' : 'Settings',
        );

        for (final operation in _commands['themes']!) {
          final block = _run('themes', operation);
          expect(toolRowTarget(context, block, null), isNull);
          expect(
            toolHeaderSubtitle(context, block, null),
            localizedToolCallTitle(context, block),
          );
        }
        final themeRead = _run(
          'themes',
          'read',
          options: {'id': 'builtin:classic'},
          result: {'name': 'classic'},
        );
        expect(
          localizedToolCallTitle(context, themeRead),
          locale.languageCode == 'zh' ? '读取主题' : 'Reading theme',
        );
        expect(toolRowTarget(context, themeRead, null), 'classic');
        expect(
          toolRowTarget(
            context,
            _run('themes', 'apply', options: {'id': 'custom-id'}),
            null,
          ),
          'custom-id',
        );
        expect(
          toolRowTarget(
            context,
            _run('themes', 'create', options: {'name': '暮色'}),
            null,
          ),
          '暮色',
        );
        expect(
          toolRowTarget(context, _run('help', 'themes'), null),
          locale.languageCode == 'zh' ? '界面主题' : 'App themes',
        );
        final listed = _run(
          'agent-skills',
          'reference-list',
          options: {'name': '系统管理'},
        );
        final read = _run(
          'agent-skills',
          'reference-get',
          options: {'name': '系统管理', 'path': 'references/subagents.md'},
        );
        final moved = _run(
          'agent-skills',
          'reference-move',
          options: {
            'name': '技能',
            'path': 'references/old.md',
            'new_path': 'references/new.md',
          },
        );
        expect(
          localizedToolCallTitle(context, listed),
          locale.languageCode == 'zh' ? '列出附件' : 'Listing references',
        );
        expect(
          localizedToolCallTitle(context, read),
          locale.languageCode == 'zh' ? '读取附件' : 'Reading reference',
        );
        expect(toolRowTarget(context, listed, null), '系统管理');
        expect(toolRowTarget(context, read, null), 'references/subagents.md');
        expect(
          toolRowTarget(context, moved, null),
          'references/old.md → references/new.md',
        );
        expect(
          toolHeaderSubtitle(context, read, null),
          contains('references/subagents.md'),
        );
        expect(
          localizedToolCallTitle(context, _run('--help', null)),
          localizedToolCallTitle(context, _run('help', null)),
        );
        expect(
          localizedToolCallTitle(context, _run('sessions', '--help')),
          localizedToolCallTitle(context, _run('help', null)),
        );
        // 旧记录只有结果中的命令名，也应还原到子命令标题。
        final persisted = AiToolCallBlock(
          id: 'persisted',
          callId: 'persisted',
          toolName: 'Run',
          arguments: const {},
          status: AiToolCallStatus.success,
          result: const {'command': 'agent-skills reference-get'},
        );
        expect(
          localizedToolCallTitle(context, persisted),
          localizedToolCallTitle(context, read),
        );
        expect(
          localizedToolCallTitle(context, _run('unknown', 'action')),
          locale.languageCode == 'zh' ? '运行命令' : 'Run',
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    timeout: const Timeout(Duration(seconds: 40)),
  );
}
