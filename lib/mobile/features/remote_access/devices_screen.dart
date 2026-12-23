// 职责: 移动端设置中的远程访问页：列出已配对的电脑及其连接状态，切换、移除配对，修改本机名称并进入扫码连接。
// 关联文件:
//   lib/mobile/pages/settings_page.dart
//   lib/mobile/features/remote_access/pair_page.dart
//   lib/mobile/features/remote_access/common.dart
//   lib/mobile/providers/tab_providers.dart
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'package:easy_localization/easy_localization.dart' show DateFormat;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/remote_access_providers.dart';
import '../../../shared/services/remote_access/client.dart';
import '../../../shared/services/remote_access/pairing.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/remote/remote_labels.dart';
import '../../providers/tab_providers.dart';
import '../../widgets/detail_scaffold.dart';
import '../../widgets/sheet.dart';
import 'common.dart';
import 'pair_page.dart';

class MobileRemoteDevices extends ConsumerWidget {
  const MobileRemoteDevices({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final startup = ref.watch(remoteStartupProvider);
    final remote = ref.watch(remoteAccessProvider);
    final current = ref.watch(mobileWorksSourceProvider);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    if (startup.hasError) {
      return Center(
        child: RevericPlaceholder.error(
          title: context.t(LocaleKeys.settingsRemoteUpdateFailed),
          action: RevericButton.secondary(
            label: context.t(LocaleKeys.commonRetry),
            onPressed: () => ref.invalidate(remoteStartupProvider),
          ),
        ),
      );
    }
    return ListView(
      padding: mobileDetailBodyPadding,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: RevericSpacing.x3l),
          child: Text(
            context.t(LocaleKeys.settingsRemoteMobileIntro),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
        ),
        if (remote.peers.isNotEmpty) ...[
          MobileDetailSectionLabel(
            text: context.t(LocaleKeys.settingsRemotePairedComputers),
          ),
          MobileDetailFieldList(
            children: [
              for (final peer in remote.peers.values)
                _PeerRow(
                  peer: peer,
                  link: remote.links[peer.id] ?? RemoteLink.offline,
                  activeAddress: remote.activeAddresses[peer.id],
                  current: current.sourceId == peer.id,
                ),
            ],
          ),
          const SizedBox(height: RevericSpacing.lg),
        ],
        RevericButton.secondary(
          label: context.t(LocaleKeys.settingsRemoteConnectComputer),
          icon: RevericIcons.scan,
          onPressed: startup.hasValue
              ? () => showMobileRemotePairPage(context)
              : null,
        ),
        const SizedBox(height: RevericSpacing.x4l),
        MobileDetailSectionLabel(
          text: context.t(LocaleKeys.settingsRemoteThisPhone),
        ),
        MobileDetailFieldList(
          children: [
            MobileDetailNavRow(
              icon: RevericIcons.device_mobile,
              label: context.t(LocaleKeys.settingsRemoteDeviceName),
              value: remote.name,
              onTap: () => renameRemoteDevice(context, ref),
            ),
          ],
        ),
        const SizedBox(height: RevericSpacing.lg),
        Text(
          context.t(LocaleKeys.settingsRemoteMobileFooter),
          style: typo.uiSmall.copyWith(color: colors.textSubtle),
        ),
      ],
    );
  }
}

class _PeerRow extends ConsumerWidget {
  const _PeerRow({
    required this.peer,
    required this.link,
    this.activeAddress,
    required this.current,
  });

  final PairedDevice peer;
  final RemoteLink link;
  final Uri? activeAddress;
  final bool current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return InkWell(
      onTap: () => _showPeerActions(context, ref, peer, current: current),
      child: Padding(
        padding: const EdgeInsets.all(RevericSpacing.lg),
        child: Row(
          spacing: RevericSpacing.lg,
          children: [
            RemoteDeviceIcon(icon: remoteDeviceIcon(peer.platform), size: 36),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  Text(
                    peer.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiMedium.copyWith(color: colors.textPrimary),
                  ),
                  Row(
                    spacing: RevericSpacing.xs,
                    children: [
                      RemoteStatusDot(
                        color: remoteLinkColor(colors, link),
                        size: 6,
                      ),
                      Flexible(
                        child: Text(
                          remotePeerStatus(
                            context,
                            peer,
                            link,
                            activeAddress: activeAddress,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: typo.uiSmall.copyWith(color: colors.textMuted),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (current)
              Container(
                height: 20,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: colors.selected,
                  borderRadius: BorderRadius.circular(RevericRadius.pill),
                ),
                child: Text(
                  context.t(LocaleKeys.settingsRemoteCurrent),
                  style: typo.uiTinySemibold.copyWith(color: colors.accentWarm),
                ),
              ),
            RevericIcon(
              RevericIcons.chevron_right,
              size: 18,
              color: colors.textSubtle,
            ),
          ],
        ),
      ),
    );
  }
}

enum _PeerAction { open, remove }

Future<void> _showPeerActions(
  BuildContext context,
  WidgetRef ref,
  PairedDevice peer, {
  required bool current,
}) async {
  final paired = peer.pairedAt;
  final platform = remotePlatformName(peer.platform);
  final action = await showMobileSheet<_PeerAction>(
    context: context,
    builder: (sheetContext) => MobileSheetScaffold(
      showHeaderDivider: false,
      header: MobileSheetHeader(
        leading: RemoteDeviceIcon(
          icon: remoteDeviceIcon(peer.platform),
          size: 36,
        ),
        title: peer.name,
        subtitle: paired == null
            ? platform
            : sheetContext.t(
                LocaleKeys.settingsRemotePairedOn,
                namedArgs: {
                  'platform': platform,
                  'date': DateFormat.yMd().format(paired),
                },
              ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          RevericSpacing.lg,
          RevericSpacing.sm,
          RevericSpacing.lg,
          0,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: RevericSpacing.md,
          children: [
            RevericButton.primary(
              label: sheetContext.t(
                current
                    ? LocaleKeys.settingsRemoteViewWorks
                    : LocaleKeys.settingsRemoteSwitchTo,
              ),
              onPressed: () => Navigator.of(sheetContext).pop(_PeerAction.open),
            ),
            RevericButton.secondary(
              label: sheetContext.t(LocaleKeys.settingsRemoteRemovePairing),
              onPressed: () =>
                  Navigator.of(sheetContext).pop(_PeerAction.remove),
            ),
          ],
        ),
      ),
    ),
  );
  if (!context.mounted) {
    return;
  }
  switch (action) {
    case _PeerAction.open:
      openRemoteWorks(context, ref, peer.id);
    case _PeerAction.remove:
      final confirmed = await showConfirmDialog(
        context,
        title: context.t(
          LocaleKeys.settingsRemoteRemoveTitle,
          namedArgs: {'name': peer.name},
        ),
        message: context.t(LocaleKeys.settingsRemoteRemoveBody),
        confirmLabel: context.t(LocaleKeys.commonRemove),
        variant: ConfirmDialogVariant.error,
      );
      if (!confirmed || !context.mounted) {
        return;
      }
      try {
        await ref.read(remoteAccessProvider.notifier).remove(peer.id);
      } catch (_) {
        if (context.mounted) {
          showRemoteUpdateFailed(context);
        }
      }
    case null:
      break;
  }
}
