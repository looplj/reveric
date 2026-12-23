// 职责: 有手机连接这台电脑时，在首页侧栏标题栏显示连接状态，并从弹出卡片中断开或打开远程访问设置。
// 关联文件:
//   lib/desktop/pages/home.dart
//   lib/desktop/widgets/settings/settings_dialog.dart
//   lib/shared/widgets/remote/remote_labels.dart
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/desktop-window-frame.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/remote_access_providers.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/remote/remote_labels.dart';
import '../../widgets/settings/settings_dialog.dart';

class RemoteTitlebarChip extends HookConsumerWidget {
  const RemoteTitlebarChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    useRemoteTick(const Duration(minutes: 1));
    final popover = useMemoized(OverlayPortalController.new);
    final link = useMemoized(LayerLink.new);
    final remote = ref.watch(remoteAccessProvider);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    // 多台手机同时连接时显示最近连上的一台。
    final connected =
        [
          for (final id in remote.online)
            if (remote.peers[id] case final peer?)
              (peer: peer, since: remote.since[id]),
        ]..sort(
          (a, b) => (b.since ?? DateTime(0)).compareTo(a.since ?? DateTime(0)),
        );
    if (connected.isEmpty) {
      return const SizedBox.shrink();
    }
    final (:peer, :since) = connected.first;

    Widget pair(String label, Widget value) => Row(
      spacing: RevericSpacing.md,
      children: [
        Expanded(
          child: Text(
            label,
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
        ),
        value,
      ],
    );
    final valueStyle = typo.uiSmall.copyWith(color: colors.textSecondary);

    return OverlayPortal(
      controller: popover,
      overlayChildBuilder: (_) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: popover.hide,
            ),
          ),
          CompositedTransformFollower(
            link: link,
            targetAnchor: Alignment.bottomLeft,
            offset: const Offset(0, RevericSpacing.xs),
            child: Align(
              alignment: Alignment.topLeft,
              child: Container(
                width: 280,
                padding: const EdgeInsets.all(RevericSpacing.xl),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(RevericRadius.xl),
                  border: Border.all(color: colors.borderInput),
                  boxShadow: revericCardShadows(colors),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: RevericSpacing.md,
                  children: [
                    Text(
                      context.t(
                        LocaleKeys.settingsRemoteChipTitle,
                        namedArgs: {'name': peer.name},
                      ),
                      style: typo.uiSemibold.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                    Column(
                      spacing: RevericSpacing.xs,
                      children: [
                        pair(
                          context.t(LocaleKeys.settingsRemoteMethod),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: RevericSpacing.xxs,
                            children: [
                              RevericIcon(
                                RevericIcons.wifi_high,
                                size: 12,
                                color: colors.textSecondary,
                              ),
                              Text(
                                context.t(LocaleKeys.settingsRemoteLan),
                                style: valueStyle,
                              ),
                            ],
                          ),
                        ),
                        if (since != null)
                          pair(
                            context.t(LocaleKeys.settingsRemoteConnected),
                            Text(
                              remoteDuration(context, since),
                              style: valueStyle,
                            ),
                          ),
                      ],
                    ),
                    Text(
                      context.t(LocaleKeys.settingsRemoteChipNote),
                      style: typo.uiTiny.copyWith(color: colors.textSubtle),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      spacing: RevericSpacing.xs,
                      children: [
                        RevericButton.text(
                          label: context.t(LocaleKeys.settingsRemoteSettings),
                          size: RevericButtonSize.compact,
                          onPressed: () {
                            popover.hide();
                            showSettingsSectionDialog(context, 'remote');
                          },
                        ),
                        RevericButton.secondary(
                          label: context.t(LocaleKeys.settingsRemoteDisconnect),
                          size: RevericButtonSize.compact,
                          onPressed: () {
                            popover.hide();
                            ref
                                .read(remoteAccessProvider.notifier)
                                .disconnect(peer.id);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      child: CompositedTransformTarget(
        link: link,
        child: Tooltip(
          message: context.t(LocaleKeys.settingsRemoteAccess),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: popover.toggle,
              borderRadius: BorderRadius.circular(RevericRadius.pill),
              hoverColor: colors.hover,
              child: Container(
                height: 24,
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.md,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(RevericRadius.pill),
                  border: Border.all(color: colors.borderSubtle),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: RevericSpacing.xs,
                  children: [
                    RemoteStatusDot(color: colors.success),
                    RevericIcon(
                      RevericIcons.device_mobile,
                      size: 13,
                      color: colors.textSecondary,
                    ),
                    Flexible(
                      child: Text(
                        context.t(
                          LocaleKeys.settingsRemoteChip,
                          namedArgs: {'name': peer.name},
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: typo.uiTinySemibold.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
