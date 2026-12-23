// 职责: 移动端作品页顶部的设备切换按钮和切换设备面板，在本机与已配对的电脑之间切换浏览来源。
// 关联文件:
//   lib/mobile/pages/library_page.dart
//   lib/mobile/providers/tab_providers.dart
//   lib/mobile/features/remote_access/pair_page.dart
//   lib/mobile/pages/settings_page.dart
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/mobile.json
//   assets/translations/zh-CN/mobile.json
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/remote_access_providers.dart';
import '../../../shared/services/remote_access/client.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/remote/remote_labels.dart';
import '../../pages/settings_page.dart';
import '../../providers/tab_providers.dart';
import '../../widgets/sheet.dart';
import 'common.dart';
import 'pair_page.dart';

class MobileDevicePill extends ConsumerWidget {
  const MobileDevicePill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = ref.watch(mobileWorksSourceProvider);
    final peer = ref.watch(
      remoteAccessProvider.select((s) => s.peers[source.sourceId]),
    );
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final foreground = peer == null ? colors.textSecondary : colors.accentWarm;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 220),
      child: Material(
        key: const ValueKey('mobile_works_source'),
        color: peer == null
            ? colors.surface
            : colors.accent.withValues(alpha: .1),
        shape: StadiumBorder(
          side: BorderSide(
            color: peer == null
                ? colors.borderSubtle
                : colors.accent.withValues(alpha: .35),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showMobileDeviceSheet(context),
          child: Container(
            height: 26,
            padding: const EdgeInsets.only(
              left: RevericSpacing.sm,
              right: RevericSpacing.xs,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: RevericSpacing.xxs,
              children: [
                RevericIcon(
                  peer == null
                      ? RevericIcons.device_mobile
                      : remoteDeviceIcon(peer.platform),
                  size: 14,
                  color: foreground,
                ),
                Flexible(
                  child: Text(
                    peer?.name ?? context.t(LocaleKeys.mobileThisDevice),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiSmallSemibold.copyWith(color: foreground),
                  ),
                ),
                RevericIcon(
                  RevericIcons.caret_down,
                  size: 13,
                  color: foreground,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _DeviceAction { manage, pair }

Future<void> showMobileDeviceSheet(BuildContext context) async {
  final action = await showMobileSheet<_DeviceAction>(
    context: context,
    builder: (_) => const _DeviceSheet(),
  );
  if (!context.mounted) {
    return;
  }
  switch (action) {
    case _DeviceAction.manage:
      await showMobileSettingsPage(context, 'remote');
    case _DeviceAction.pair:
      await showMobileRemotePairPage(context);
    case null:
      break;
  }
}

class _DeviceSheet extends ConsumerWidget {
  const _DeviceSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final remote = ref.watch(remoteAccessProvider);
    final current = ref.watch(mobileWorksSourceProvider);
    final colors = RevericTheme.colorsOf(context);
    void pick(SourceRef source) {
      ref.read(mobileWorksSourceProvider.notifier).set(source);
      Navigator.of(context).pop();
    }

    return MobileSheetScaffold(
      showHeaderDivider: false,
      header: MobileSheetHeader(
        title: context.t(LocaleKeys.settingsRemoteSwitchDevice),
        subtitle: context.t(LocaleKeys.settingsRemoteSwitchHint),
        actions: [
          RevericButton.text(
            label: context.t(LocaleKeys.settingsRemoteManage),
            size: RevericButtonSize.compact,
            onPressed: () => Navigator.of(context).pop(_DeviceAction.manage),
          ),
        ],
      ),
      footer: RevericButton.secondary(
        label: context.t(LocaleKeys.settingsRemoteConnectComputer),
        icon: RevericIcons.scan,
        onPressed: () => Navigator.of(context).pop(_DeviceAction.pair),
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(
          horizontal: RevericSpacing.sm,
          vertical: RevericSpacing.sm,
        ),
        children: [
          _DeviceOption(
            icon: RevericIcons.device_mobile,
            name: context.t(LocaleKeys.mobileThisDevice),
            subtitle: context.t(
              LocaleKeys.settingsRemoteLocalWorks,
              namedArgs: {'name': remote.name},
            ),
            selected: current == localSource,
            onTap: () => pick(localSource),
          ),
          for (final peer in remote.peers.values)
            _DeviceOption(
              icon: remoteDeviceIcon(peer.platform),
              name: peer.name,
              subtitle: remotePeerStatus(
                context,
                peer,
                remote.links[peer.id] ?? RemoteLink.offline,
                activeAddress: remote.activeAddresses[peer.id],
              ),
              dot: remoteLinkColor(
                colors,
                remote.links[peer.id] ?? RemoteLink.offline,
              ),
              selected: current.sourceId == peer.id,
              onTap: () => pick((sourceId: peer.id)),
            ),
        ],
      ),
    );
  }
}

/// [dot] 只有电脑有：表示连接状态，同时带「只读」标记。
class _DeviceOption extends StatelessWidget {
  const _DeviceOption({
    required this.icon,
    required this.name,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.dot,
  });

  final String icon;
  final String name;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final Color? dot;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Material(
      color: selected ? colors.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(RevericRadius.large),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(RevericRadius.large),
        child: Padding(
          padding: const EdgeInsets.all(RevericSpacing.md),
          child: Row(
            spacing: RevericSpacing.lg,
            children: [
              RemoteDeviceIcon(
                icon: icon,
                size: 38,
                dot: dot,
                ring: selected ? colors.selected : colors.surface,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Row(
                      spacing: RevericSpacing.xs,
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: typo.uiSemibold.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                        if (dot != null)
                          Container(
                            height: 18,
                            padding: const EdgeInsets.symmetric(
                              horizontal: RevericSpacing.xs,
                            ),
                            decoration: ShapeDecoration(
                              shape: StadiumBorder(
                                side: BorderSide(color: colors.borderSubtle),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 3,
                              children: [
                                RevericIcon(
                                  RevericIcons.lock_simple,
                                  size: 10,
                                  color: colors.textMuted,
                                ),
                                Text(
                                  context.t(LocaleKeys.settingsRemoteReadOnly),
                                  style: typo.uiTinySemibold.copyWith(
                                    color: colors.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: typo.uiSmall.copyWith(color: colors.textMuted),
                    ),
                  ],
                ),
              ),
              if (selected)
                RevericIcon(RevericIcons.check, size: 18, color: colors.accent),
            ],
          ),
        ),
      ),
    );
  }
}
