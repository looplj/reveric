// 职责: 预览和复制本地 MCP 服务的连接地址与各客户端配置。
// 关联文件:
//   lib/shared/widgets/settings/mcp/server_section.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/flutter-workarounds.md
import 'dart:convert';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_icon_button.dart';
import '../../../components/reveric_segmented_control.dart';
import '../../../components/reveric_select.dart';
import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../models/mcp_server/config.dart';
import '../../../theme/theme.dart';

String _withApiKey(String address, String apiKey) {
  final uri = Uri.parse(address);
  return uri
      .replace(
        queryParameters: {
          ...uri.queryParameters,
          McpServerAuthorization.apiKeyQueryParameter: apiKey,
        },
      )
      .toString();
}

enum _Client {
  codex('Codex', 'TOML', LocaleKeys.settingsMcpServerCodexGuide),
  claudeCode(
    'Claude Code',
    'JSON',
    LocaleKeys.settingsMcpServerClaudeCodeGuide,
  ),
  cursor('Cursor', 'JSON', LocaleKeys.settingsMcpServerCursorGuide),
  genericJson('JSON', 'JSON', LocaleKeys.settingsMcpServerJsonGuide);

  const _Client(this.label, this.format, this.guideKey);

  final String label;
  final String format;
  final String guideKey;

  String configuration(String endpoint, String? apiKey) {
    if (this == codex) {
      return '[mcp_servers.reveric]\nurl = "$endpoint"\n'
          '${apiKey == null ? '' : 'http_headers = { Authorization = "Bearer $apiKey" }\n'}';
    }
    final includeType = this == claudeCode || this == genericJson;
    final useHeader = apiKey != null && this != genericJson;
    return const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'reveric': {
          if (includeType) 'type': 'http',
          'url': apiKey != null && !useHeader
              ? _withApiKey(endpoint, apiKey)
              : endpoint,
          if (useHeader) 'headers': {'Authorization': 'Bearer $apiKey'},
        },
      },
    });
  }
}

class McpClientConfiguration extends HookWidget {
  const McpClientConfiguration({
    super.key,
    required this.endpoint,
    required this.onCopy,
    this.lanEndpoints = const [],
    this.apiKey,
  });

  final String endpoint;
  final ValueChanged<String> onCopy;
  final List<String> lanEndpoints;
  final String? apiKey;

  @override
  Widget build(BuildContext context) {
    final selected = useState(_Client.codex);
    final selectedLanEndpoint = useState<String?>(null);
    final client = selected.value;
    final selectedLan = selectedLanEndpoint.value;
    final address = switch (selectedLan) {
      null => endpoint,
      final url when lanEndpoints.contains(url) => url,
      _ => lanEndpoints.firstOrNull ?? endpoint,
    };
    final apiKey = this.apiKey;
    final previewAddress = apiKey == null
        ? address
        : _withApiKey(address, 'YOUR_API_KEY');
    final configuration = client.configuration(
      address,
      apiKey == null ? null : 'YOUR_API_KEY',
    );
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final codeStyle = typo.mono.copyWith(color: colors.textPrimary);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.t(LocaleKeys.settingsMcpServerClientConfiguration),
          style: typo.uiSemibold.copyWith(color: colors.textPrimary),
        ),
        const SizedBox(height: RevericSpacing.sm),
        if (lanEndpoints.isNotEmpty) ...[
          RevericSelect<String>(
            value: address,
            items: [
              RevericSelectItem(
                value: endpoint,
                label: context.t(LocaleKeys.settingsMcpServerLocalTarget),
              ),
              for (final url in lanEndpoints)
                RevericSelectItem(
                  value: url,
                  label: context.t(
                    LocaleKeys.settingsMcpServerLanTarget,
                    namedArgs: {'address': Uri.parse(url).host},
                  ),
                ),
            ],
            onChanged: (value) {
              selectedLanEndpoint.value = value == endpoint ? null : value;
            },
          ),
          const SizedBox(height: RevericSpacing.sm),
        ],
        Container(
          padding: const EdgeInsetsDirectional.fromSTEB(
            RevericSpacing.md,
            RevericSpacing.xxs,
            RevericSpacing.xxs,
            RevericSpacing.xxs,
          ),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(RevericRadius.large),
          ),
          child: Row(
            children: [
              // 地址随端口更新。见 .agents/rules/flutter-workarounds.md
              // 和 https://github.com/flutter/flutter/issues/196761。
              Expanded(
                child: SelectionArea(
                  child: Text(previewAddress, style: codeStyle),
                ),
              ),
              RevericIconButton(
                icon: RevericIcons.copy,
                tooltip: context.t(
                  apiKey == null
                      ? LocaleKeys.settingsMcpServerCopyUrl
                      : LocaleKeys.settingsMcpServerCopyAuthenticatedUrl,
                ),
                onPressed: () => onCopy(
                  apiKey == null ? address : _withApiKey(address, apiKey),
                ),
              ),
            ],
          ),
        ),
        if (apiKey != null) ...[
          const SizedBox(height: RevericSpacing.xs),
          Text(
            context.t(LocaleKeys.settingsMcpServerApiKeyPreviewHint),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
        ],
        const SizedBox(height: RevericSpacing.lg),
        RevericSegmentedControl<_Client>(
          segments: [
            for (final client in _Client.values)
              RevericSegment(value: client, label: client.label),
          ],
          selected: client,
          onChanged: (client) => selected.value = client,
        ),
        const SizedBox(height: RevericSpacing.sm),
        Text(
          context.t(client.guideKey),
          style: typo.uiSmall.copyWith(color: colors.textSecondary),
        ),
        const SizedBox(height: RevericSpacing.md),
        Container(
          padding: const EdgeInsets.all(RevericSpacing.md),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(RevericRadius.large),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: RevericSpacing.sm,
                runSpacing: RevericSpacing.xs,
                children: [
                  Text(
                    client.format,
                    style: typo.uiSmall.copyWith(color: colors.textMuted),
                  ),
                  RevericButton.secondary(
                    icon: RevericIcons.copy,
                    label: context.t(
                      LocaleKeys.settingsMcpServerCopyConfiguration,
                    ),
                    size: RevericButtonSize.compact,
                    onPressed: () =>
                        onCopy(client.configuration(address, apiKey)),
                  ),
                ],
              ),
              const SizedBox(height: RevericSpacing.sm),
              // 切换客户端时保留静态文本语义。见 .agents/rules/flutter-workarounds.md
              // 和 https://github.com/flutter/flutter/issues/196761。
              SelectionArea(child: Text(configuration, style: codeStyle)),
            ],
          ),
        ),
      ],
    );
  }
}
