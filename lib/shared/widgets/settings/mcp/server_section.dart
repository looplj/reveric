// 职责: 编辑桌面 MCP 服务设置，展示监听状态并复制外部客户端配置。
// 关联文件:
//   lib/desktop/widgets/agent_management/mcp_page.dart
//   lib/shared/providers/mcp_server_providers.dart
//   lib/shared/widgets/settings/mcp/client_configuration.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_switch.dart';
import '../../../components/reveric_text_field.dart';
import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../logger/app_logger.dart';
import '../../../models/mcp_server/config.dart';
import '../../../models/mcp_server/runtime_state.dart';
import '../../../providers/mcp_server_providers.dart';
import '../../../theme/theme.dart';
import '../../confirm_dialog.dart';
import '../settings_section_widgets.dart';
import 'client_configuration.dart';
import 'notice.dart';

final _log = AppLogger.forModule('McpServer');

String _maskApiKey(String apiKey) {
  if (apiKey.length <= 8) {
    return '••••';
  }
  const prefix = 'rv_mcp_';
  final tail = apiKey.substring(apiKey.length - 4);
  if (apiKey.startsWith(prefix) && apiKey.length > prefix.length + 4) {
    return '$prefix••••$tail';
  }
  return '••••$tail';
}

class McpServerSection extends ConsumerWidget {
  const McpServerSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(mcpServerSettingsProvider);
    return SettingsSection(
      titleKey: LocaleKeys.settingsMcpServerTitle,
      descriptionKey: LocaleKeys.settingsMcpServerDescription,
      child: SettingsCard(
        padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
        children: [
          settings.when(
            data: (value) => _ServerControls(settings: value),
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: RevericSpacing.lg),
              child: LinearProgressIndicator(),
            ),
            error: (_, _) => Padding(
              padding: const EdgeInsets.symmetric(vertical: RevericSpacing.lg),
              child: Text(context.t(LocaleKeys.commonLoadFailed)),
            ),
          ),
        ],
      ),
    );
  }
}

class _ServerControls extends HookConsumerWidget {
  const _ServerControls({required this.settings});

  final McpServerSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saving = useState(false);
    final error = useState<String?>(null);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final runtime =
        ref.watch(mcpServerRuntimeStateProvider).value ??
        const McpServerRuntimeState();
    final authorization = settings.authorization;
    final activeApiKey = authorization.enabled ? authorization.apiKey : null;

    Future<bool> save({
      bool? enabled,
      bool? allowLanAccess,
      int? port,
      bool? authorizationEnabled,
      bool? resetApiKey,
    }) async {
      if (saving.value) {
        return false;
      }
      saving.value = true;
      error.value = null;
      try {
        await ref.read(mcpServerSettingsWriterProvider)(
          enabled: enabled,
          allowLanAccess: allowLanAccess,
          port: port,
          authorizationEnabled: authorizationEnabled,
          resetApiKey: resetApiKey,
        );
        return true;
      } catch (_) {
        if (context.mounted) {
          error.value = LocaleKeys.commonSaveFailed;
        }
        return false;
      } finally {
        if (context.mounted) {
          saving.value = false;
        }
      }
    }

    Future<void> confirmResetApiKey() async {
      if (saving.value) {
        return;
      }
      final confirmed = await showConfirmDialog(
        context,
        title: context.t(LocaleKeys.settingsMcpServerResetApiKey),
        message: context.t(LocaleKeys.settingsMcpServerResetApiKeyConfirm),
        confirmLabel: context.t(LocaleKeys.settingsMcpServerResetApiKey),
        variant: ConfirmDialogVariant.warning,
      );
      if (!confirmed || !context.mounted) {
        return;
      }
      final saved = await save(resetApiKey: true);
      if (saved && context.mounted) {
        ScaffoldMessenger.maybeOf(context)
          ?..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              content: Text(context.t(LocaleKeys.settingsMcpServerApiKeyReset)),
            ),
          );
      }
    }

    Future<void> copy(String text) async {
      var messageKey = LocaleKeys.commonCopied;
      try {
        await Clipboard.setData(ClipboardData(text: text));
      } catch (error, stackTrace) {
        messageKey = LocaleKeys.commonCopyFailed;
        _log.error(
          'Local MCP clipboard copy failed',
          error: error.runtimeType,
          stackTrace: stackTrace,
        );
      }
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)
          ?..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(context.t(messageKey))));
      }
    }

    final statusText = switch (runtime.status) {
      McpServerStatus.stopped => context.t(LocaleKeys.settingsMcpServerStopped),
      McpServerStatus.starting => context.t(
        LocaleKeys.settingsMcpServerStarting,
      ),
      McpServerStatus.running => [
        context.t(LocaleKeys.settingsMcpServerRunning),
        context.t(
          LocaleKeys.settingsMcpServerConnections,
          namedArgs: {'count': '${runtime.activeSessionCount}'},
        ),
      ].join(' · '),
      McpServerStatus.error => context.t(
        LocaleKeys.settingsMcpServerStartFailed,
      ),
    };
    final dotColor = switch (runtime.status) {
      McpServerStatus.stopped => colors.textSubtle,
      McpServerStatus.starting => colors.accentAmber,
      McpServerStatus.running => colors.additionBorder,
      McpServerStatus.error => colors.error,
    };
    final endpoint = runtime.status == McpServerStatus.running
        ? runtime.endpointUrl
        : null;
    final errorDetails = runtime.status == McpServerStatus.error
        ? runtime.errorMessage
        : null;

    final lanNotices = <Widget>[
      if (settings.allowLanAccess && !authorization.enabled)
        McpNotice(
          message: context.t(
            LocaleKeys.settingsMcpServerLanUnauthenticatedWarning,
          ),
        ),
      if (settings.allowLanAccess &&
          runtime.status == McpServerStatus.running &&
          runtime.lanAddresses.isEmpty)
        McpNotice(
          message: context.t(LocaleKeys.settingsMcpServerLanUnavailable),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SwitchRow(
          label: context.t(LocaleKeys.settingsMcpServerEnabled),
          description: statusText,
          descriptionColor: runtime.status == McpServerStatus.error
              ? colors.warningText
              : null,
          leading: Container(
            width: RevericSizes.statusDotSize,
            height: RevericSizes.statusDotSize,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          value: settings.enabled,
          onChanged: saving.value ? null : (value) => save(enabled: value),
          below: errorDetails == null ? null : McpNotice(message: errorDetails),
        ),
        const SettingsRowDivider(),
        _SwitchRow(
          label: context.t(LocaleKeys.settingsMcpServerLan),
          description: context.t(
            authorization.enabled || settings.allowLanAccess
                ? LocaleKeys.settingsMcpServerAuthenticatedLanDescription
                : LocaleKeys.settingsMcpServerLanDescription,
          ),
          below: switch (lanNotices) {
            [] => null,
            [final single] => single,
            _ => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (index, notice) in lanNotices.indexed) ...[
                  if (index > 0) const SizedBox(height: RevericSpacing.sm),
                  notice,
                ],
              ],
            ),
          },
          value: settings.allowLanAccess,
          onChanged: saving.value
              ? null
              : (value) => save(allowLanAccess: value),
        ),
        const SettingsRowDivider(),
        _SwitchRow(
          label: context.t(LocaleKeys.settingsMcpServerRequireApiKey),
          description: context.t(LocaleKeys.settingsMcpServerApiKeyDescription),
          value: authorization.enabled,
          onChanged: saving.value
              ? null
              : (value) => save(authorizationEnabled: value),
          below: activeApiKey == null
              ? null
              : Container(
                  padding: const EdgeInsets.all(RevericSpacing.md),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(RevericRadius.large),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: RevericSpacing.sm,
                    runSpacing: RevericSpacing.sm,
                    children: [
                      Text(
                        _maskApiKey(activeApiKey),
                        style: typo.mono.copyWith(color: colors.textSecondary),
                      ),
                      Wrap(
                        spacing: RevericSpacing.sm,
                        runSpacing: RevericSpacing.sm,
                        children: [
                          RevericButton.secondary(
                            icon: RevericIcons.copy,
                            label: context.t(
                              LocaleKeys.settingsMcpServerCopyApiKey,
                            ),
                            size: RevericButtonSize.compact,
                            onPressed: saving.value
                                ? null
                                : () => copy(activeApiKey),
                          ),
                          RevericButton.secondary(
                            icon: RevericIcons.arrow_counter_clockwise,
                            label: context.t(
                              LocaleKeys.settingsMcpServerResetApiKey,
                            ),
                            size: RevericButtonSize.compact,
                            onPressed: saving.value ? null : confirmResetApiKey,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
        ),
        const SettingsRowDivider(),
        _PortSetting(
          key: ValueKey(settings.port),
          initialPort: settings.port,
          enabled: !saving.value,
          onSave: (port) => save(port: port),
        ),
        if (error.value case final errorKey?)
          Padding(
            padding: const EdgeInsets.only(bottom: RevericSpacing.lg),
            child: McpNotice(message: context.t(errorKey)),
          ),
        if (endpoint != null) ...[
          const SettingsRowDivider(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: RevericSpacing.lg),
            child: McpClientConfiguration(
              endpoint: endpoint,
              lanEndpoints: runtime.lanEndpointUrls,
              apiKey: activeApiKey,
              onCopy: copy,
            ),
          ),
        ],
      ],
    );
  }
}

/// 标签 + 说明在左、开关贴右的设置行；[below] 挂在整行下方。
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.label,
    required this.description,
    required this.value,
    required this.onChanged,
    this.descriptionColor,
    this.leading,
    this.below,
  });

  final String label;
  final String description;
  final Color? descriptionColor;
  final Widget? leading;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final leading = this.leading;
    final below = this.below;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (leading != null) ...[
                          leading,
                          const SizedBox(width: RevericSpacing.sm),
                        ],
                        Flexible(
                          child: Text(
                            label,
                            style: typo.uiSemibold.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: RevericSpacing.xxs),
                    Text(
                      description,
                      style: typo.uiSmall.copyWith(
                        color: descriptionColor ?? colors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: RevericSpacing.x2l),
              RevericSwitch(value: value, onChanged: onChanged),
            ],
          ),
          if (below != null) ...[
            const SizedBox(height: RevericSpacing.md),
            below,
          ],
        ],
      ),
    );
  }
}

class _PortSetting extends HookWidget {
  const _PortSetting({
    super.key,
    required this.initialPort,
    required this.enabled,
    required this.onSave,
  });

  final int initialPort;
  final bool enabled;
  final Future<void> Function(int) onSave;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final controller = useTextEditingController(text: '$initialPort');
    final showError = useState(false);
    final dirty = useState(false);
    Future<void> submit() async {
      if (!enabled || !dirty.value) {
        return;
      }
      final port = int.tryParse(controller.text);
      if (!McpServerSettings.isValidPort(port)) {
        showError.value = true;
        return;
      }
      await onSave(port!);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.lg),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.t(LocaleKeys.settingsMcpServerPort),
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
                if (showError.value) ...[
                  const SizedBox(height: RevericSpacing.xxs),
                  Text(
                    context.t(LocaleKeys.settingsMcpServerPortRange),
                    style: typo.uiSmall.copyWith(color: colors.error),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: RevericSpacing.x2l),
          SizedBox(
            width: RevericSizes.settingsNumberFieldWidth,
            child: RevericTextField(
              controller: controller,
              enabled: enabled,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (text) {
                dirty.value = int.tryParse(text) != initialPort;
                showError.value = false;
              },
              onSubmitted: (_) => submit(),
            ),
          ),
          const SizedBox(width: RevericSpacing.sm),
          RevericButton.secondary(
            label: context.t(LocaleKeys.commonSave),
            onPressed: enabled && dirty.value ? submit : null,
          ),
        ],
      ),
    );
  }
}
