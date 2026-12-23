// 职责: 在桌面远程访问设置中列出已配对的手机，支持添加设备和确认后撤销访问。
// 关联文件:
//   lib/desktop/widgets/settings/settings_remote_section.dart
//   lib/desktop/features/remote_access/layout.dart
//   lib/shared/widgets/remote/remote_labels.dart
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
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
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/remote_access_providers.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/remote/remote_labels.dart';
import 'layout.dart';

/// [onAdd] 为空表示远程访问已关闭：列表淡化，不能添加设备。
class RemotePairedDevices extends HookConsumerWidget {
  const RemotePairedDevices({super.key, required this.onAdd});

  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final remote = ref.watch(remoteAccessProvider);
    final access = ref.read(remoteAccessProvider.notifier);
    final revoking = useState<String?>(null);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final enabled = onAdd != null;
    final title = context.t(LocaleKeys.settingsRemotePairedDevices);

    if (remote.peers.isEmpty) {
      if (!enabled) {
        return const SizedBox.shrink();
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: RevericSpacing.md,
        children: [
          RemoteSectionTitle(title: title),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: RevericSpacing.x2l,
              vertical: RevericSpacing.x4l,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(RevericRadius.x2l),
              border: Border.all(color: colors.borderInput),
            ),
            child: RevericPlaceholder.empty(
              icon: RevericIcons.device_mobile,
              title: context.t(LocaleKeys.settingsRemoteEmpty),
              description: context.t(LocaleKeys.settingsRemoteEmptyHint),
              action: RevericButton.primary(
                label: context.t(LocaleKeys.settingsRemoteAddDevice),
                icon: RevericIcons.qr_code,
                size: RevericButtonSize.compact,
                onPressed: onAdd,
              ),
            ),
          ),
        ],
      );
    }

    Future<void> revoke(String id) async {
      try {
        await access.remove(id);
        revoking.value = null;
      } catch (_) {
        if (context.mounted) {
          showRemoteUpdateFailed(context);
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: RevericSpacing.md,
      children: [
        RemoteSectionTitle(
          title: title,
          trailing: enabled
              ? RevericButton.secondary(
                  label: context.t(LocaleKeys.settingsRemoteAddDevice),
                  icon: RevericIcons.add,
                  size: RevericButtonSize.compact,
                  onPressed: onAdd,
                )
              : null,
        ),
        RemoteCard(
          children: [
            for (final peer in remote.peers.values)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  RemoteRow(
                    dim: !enabled,
                    leading: RemoteDeviceIcon(
                      icon: remoteDeviceIcon(peer.platform),
                      dot: remote.online.contains(peer.id)
                          ? colors.success
                          : null,
                    ),
                    title: peer.name,
                    subtitle: remote.online.contains(peer.id)
                        ? '${remotePlatformName(peer.platform)} · '
                              '${context.t(LocaleKeys.settingsRemoteConnected)}'
                        : remoteLastSeen(context, peer),
                    trailing: revoking.value == peer.id
                        ? null
                        : RevericButton.text(
                            label: context.t(LocaleKeys.settingsRemoteRevoke),
                            size: RevericButtonSize.compact,
                            onPressed: () => revoking.value = peer.id,
                          ),
                  ),
                  if (revoking.value == peer.id)
                    Container(
                      margin: const EdgeInsets.fromLTRB(
                        RevericSpacing.x2l,
                        0,
                        RevericSpacing.x2l,
                        RevericSpacing.xl,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: RevericSpacing.lg,
                        vertical: RevericSpacing.md,
                      ),
                      decoration: BoxDecoration(
                        color: colors.deletionBg,
                        borderRadius: BorderRadius.circular(
                          RevericRadius.large,
                        ),
                      ),
                      child: Row(
                        spacing: RevericSpacing.sm,
                        children: [
                          Expanded(
                            child: Text(
                              context.t(
                                remote.online.contains(peer.id)
                                    ? LocaleKeys.settingsRemoteRevokeHintOnline
                                    : LocaleKeys.settingsRemoteRevokeHint,
                                namedArgs: {'name': peer.name},
                              ),
                              style: typo.uiSmall.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          ),
                          RevericButton.text(
                            label: context.t(LocaleKeys.commonCancel),
                            size: RevericButtonSize.compact,
                            onPressed: () => revoking.value = null,
                          ),
                          RevericButton.danger(
                            label: context.t(
                              LocaleKeys.settingsRemoteRevokeAccess,
                            ),
                            size: RevericButtonSize.compact,
                            onPressed: () => revoke(peer.id),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ),
        if (!enabled) RemoteNote(context.t(LocaleKeys.settingsRemoteOffNote)),
      ],
    );
  }
}
