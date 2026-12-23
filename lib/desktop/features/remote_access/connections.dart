// 职责: 在桌面远程访问设置中列出正在连接的手机，显示连接时长并允许断开。
// 关联文件:
//   lib/desktop/widgets/settings/settings_remote_section.dart
//   lib/desktop/features/remote_access/layout.dart
//   lib/shared/widgets/remote/remote_labels.dart
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/remote_access_providers.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/remote/remote_labels.dart';
import 'layout.dart';

class RemoteConnections extends HookConsumerWidget {
  const RemoteConnections({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    useRemoteTick(const Duration(minutes: 1));
    final remote = ref.watch(remoteAccessProvider);
    final access = ref.read(remoteAccessProvider.notifier);
    final colors = RevericTheme.colorsOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: RevericSpacing.md,
      children: [
        RemoteSectionTitle(
          title: context.t(LocaleKeys.settingsRemoteConnections),
        ),
        RemoteCard(
          children: [
            for (final id in remote.online)
              if (remote.peers[id] case final peer?)
                RemoteRow(
                  leading: RemoteDeviceIcon(
                    icon: remoteDeviceIcon(peer.platform),
                    dot: colors.success,
                  ),
                  title: peer.name,
                  subtitleIcon: RevericIcons.wifi_high,
                  subtitle: switch (remote.since[id]) {
                    final since? => context.t(
                      LocaleKeys.settingsRemoteConnectedFor,
                      namedArgs: {'duration': remoteDuration(context, since)},
                    ),
                    null => context.t(LocaleKeys.settingsRemoteLan),
                  },
                  trailing: RevericButton.secondary(
                    label: context.t(LocaleKeys.settingsRemoteDisconnect),
                    size: RevericButtonSize.compact,
                    onPressed: () => access.disconnect(id),
                  ),
                ),
          ],
        ),
        RemoteNote(context.t(LocaleKeys.settingsRemoteDisconnectNote)),
      ],
    );
  }
}
