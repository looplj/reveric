// 职责: 在桌面设置中开启远程访问、设置本机名称，并组合当前连接、配对请求、配对二维码、已配对设备和连接方式。
// 关联文件:
//   lib/desktop/widgets/settings/settings_dialog.dart
//   lib/desktop/features/remote_access/paired_devices.dart
//   lib/desktop/features/remote_access/pairing_panel.dart
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/widgets/remote/remote_labels.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/components/reveric_switch.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/providers/remote_access_providers.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/remote/remote_labels.dart';
import '../../../shared/widgets/settings/settings_section_widgets.dart';
import '../../features/remote_access/connections.dart';
import '../../features/remote_access/layout.dart';
import '../../features/remote_access/paired_devices.dart';
import '../../features/remote_access/pairing_panel.dart';
import '../../features/remote_access/request_card.dart';

final _log = AppLogger.forModule('RemoteSettings');

class DesktopRemoteSection extends HookConsumerWidget {
  const DesktopRemoteSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final startup = ref.watch(remoteStartupProvider);
    final remote = ref.watch(remoteAccessProvider);
    final access = ref.read(remoteAccessProvider.notifier);
    final busy = useState(false);
    final pairing = useState(false);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    // 确认或拒绝配对请求后回到设备列表。
    ref.listen(remoteAccessProvider.select((s) => s.pending != null), (
      was,
      now,
    ) {
      if (was == true && !now) {
        pairing.value = false;
      }
    });

    if (startup.hasError) {
      return Padding(
        padding: const EdgeInsets.all(RevericSpacing.x4l),
        child: RevericPlaceholder.error(
          title: context.t(LocaleKeys.settingsRemoteUpdateFailed),
          action: RevericButton.secondary(
            label: context.t(LocaleKeys.commonRetry),
            onPressed: () => ref.invalidate(remoteStartupProvider),
          ),
        ),
      );
    }

    Future<void> toggle(bool enabled) async {
      busy.value = true;
      pairing.value = false;
      try {
        await access.enable(enabled);
      } catch (error, stack) {
        _log.error('Host toggle failed', error: error, stackTrace: stack);
        if (context.mounted) {
          showRemoteUpdateFailed(context);
        }
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    void add() {
      pairing.value = true;
      access.refreshInvitation();
    }

    final enabled = remote.hostEnabled;
    final addresses = remote.addresses.map((uri) => uri.host).join(', ');
    return SingleChildScrollView(
      padding: const EdgeInsets.all(RevericSpacing.x4l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: RevericSpacing.x2l,
        children: [
          SettingsSection(
            titleKey: LocaleKeys.settingsRemoteAccess,
            descriptionKey: LocaleKeys.settingsRemoteDesc,
            child: RemoteCard(
              children: [
                RemoteRow(
                  title: context.t(LocaleKeys.settingsRemoteEnable),
                  subtitle: context.t(
                    enabled
                        ? LocaleKeys.settingsRemoteEnabledHint
                        : LocaleKeys.settingsRemoteDisabledHint,
                  ),
                  trailing: RevericSwitch(
                    value: enabled,
                    onChanged: busy.value || !startup.hasValue ? null : toggle,
                  ),
                ),
                if (enabled)
                  RemoteRow(
                    title: context.t(LocaleKeys.settingsRemoteDeviceName),
                    subtitle: context.t(
                      LocaleKeys.settingsRemoteDeviceNameHint,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: RevericSpacing.sm,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 200),
                          child: Text(
                            remote.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: typo.ui.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                        ),
                        RevericButton.text(
                          label: context.t(LocaleKeys.commonRename),
                          size: RevericButtonSize.compact,
                          onPressed: () => renameRemoteDevice(context, ref),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (remote.writeFailed)
            Text(
              context.t(LocaleKeys.settingsRemoteUpdateFailed),
              style: typo.uiSmall.copyWith(color: colors.error),
            ),
          if (remote.online.isNotEmpty) const RemoteConnections(),
          if (remote.pending case final request?)
            RemoteRequestCard(name: request.name, platform: request.platform)
          else if (enabled && pairing.value)
            RemotePairingPanel(onCancel: () => pairing.value = false)
          else
            RemotePairedDevices(onAdd: enabled ? add : null),
          if (enabled)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: RevericSpacing.md,
              children: [
                RemoteSectionTitle(
                  title: context.t(LocaleKeys.settingsRemoteMethod),
                ),
                RemoteCard(
                  children: [
                    RemoteRow(
                      title: context.t(LocaleKeys.settingsRemoteLan),
                      subtitle: context.t(LocaleKeys.settingsRemoteLanHint),
                      trailing: addresses.isEmpty
                          ? RevericButton.text(
                              label: context.t(LocaleKeys.commonRetry),
                              size: RevericButtonSize.compact,
                              onPressed: access.refreshAddresses,
                            )
                          : ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 220),
                              child: Text(
                                context.t(
                                  LocaleKeys.settingsRemoteLocalAddresses,
                                  namedArgs: {'addresses': addresses},
                                ),
                                textAlign: TextAlign.end,
                                style: typo.uiSmall.copyWith(
                                  color: colors.textMuted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
                if (addresses.isEmpty)
                  RemoteNote(context.t(LocaleKeys.settingsRemoteNoNetwork)),
              ],
            ),
        ],
      ),
    );
  }
}
