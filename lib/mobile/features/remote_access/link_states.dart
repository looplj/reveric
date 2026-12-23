// 职责: 移动端浏览电脑作品时的连接状态：书架重连提示条、连不上时的说明页和聊天页断开提示。
// 关联文件:
//   lib/mobile/pages/library_page.dart
//   lib/mobile/pages/novel_chat_page.dart
//   lib/mobile/features/remote_access/common.dart
//   lib/mobile/providers/tab_providers.dart
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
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
import '../../../shared/services/remote_access/pairing.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/novel/library_shelf_labels.dart';
import '../../../shared/widgets/remote/remote_labels.dart';
import '../../providers/tab_providers.dart';
import 'common.dart';
import 'pair_page.dart';

class MobileRemoteStrip extends StatelessWidget {
  const MobileRemoteStrip({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(
        RevericSpacing.x3l,
        0,
        RevericSpacing.x3l,
        RevericSpacing.md,
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.lg,
        vertical: RevericSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: colors.warningText.withValues(alpha: .1),
        borderRadius: BorderRadius.circular(RevericRadius.large),
      ),
      child: Row(
        spacing: RevericSpacing.sm,
        children: [
          RemoteStatusDot(color: colors.warningText),
          Expanded(
            child: Text(
              context.t(LocaleKeys.settingsRemoteReconnecting),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typo.uiSmall.copyWith(color: colors.warningText),
            ),
          ),
        ],
      ),
    );
  }
}

/// 连不上、被电脑断开或访问被撤销时代替书架，说明原因并给出下一步。
class MobileRemoteOffline extends ConsumerWidget {
  const MobileRemoteOffline({
    super.key,
    required this.peer,
    required this.link,
  });

  final PairedDevice peer;
  final RemoteLink link;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final access = ref.read(remoteAccessProvider.notifier);
    final name = {'name': peer.name};
    final seen = peer.lastSeenAt;
    final back = RevericButton.secondary(
      label: context.t(LocaleKeys.settingsRemoteBackLocal),
      onPressed: () =>
          ref.read(mobileWorksSourceProvider.notifier).set(localSource),
    );
    final next = link == RemoteLink.denied
        ? RevericButton.primary(
            label: context.t(LocaleKeys.settingsRemoteRescan),
            icon: RevericIcons.scan,
            onPressed: () => showMobileRemotePairPage(context),
          )
        : RevericButton.primary(
            label: context.t(LocaleKeys.commonRetry),
            icon: RevericIcons.arrows_clockwise,
            onPressed: () => access.reconnect(peer.id),
          );
    final (title, description) = switch (link) {
      RemoteLink.denied => (
        context.t(LocaleKeys.settingsRemoteRevokedTitle, namedArgs: name),
        context.t(LocaleKeys.settingsRemoteRevokedBody),
      ),
      RemoteLink.disconnected => (
        context.t(LocaleKeys.settingsRemoteDisconnectedTitle, namedArgs: name),
        context.t(LocaleKeys.settingsRemoteDisconnectedBody),
      ),
      _ => (
        context.t(LocaleKeys.settingsRemoteUnreachableTitle, namedArgs: name),
        seen == null
            ? context.t(LocaleKeys.settingsRemoteOfflineRetrying)
            : context.t(
                LocaleKeys.settingsRemoteOfflineLast,
                namedArgs: {'time': formatHomeNovelUpdatedAt(context, seen)},
              ),
      ),
    };
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.x4l,
        0,
        RevericSpacing.x4l,
        RevericSpacing.x4l,
      ),
      child: RemoteNotice(
        icon: link == RemoteLink.denied
            ? RevericIcons.lock_simple
            : RevericIcons.wifi_slash,
        tone: colors.textSubtle,
        title: title,
        description: description,
        children: [
          if (link == RemoteLink.offline) ...[
            const SizedBox(height: RevericSpacing.x3l),
            RemoteInfoList(
              items: [
                for (final (icon, key) in const [
                  (
                    RevericIcons.wifi_slash,
                    LocaleKeys.settingsRemoteReasonNetwork,
                  ),
                  (RevericIcons.clock, LocaleKeys.settingsRemoteReasonAsleep),
                  (
                    RevericIcons.lock_simple,
                    LocaleKeys.settingsRemoteReasonDisabled,
                  ),
                  (
                    RevericIcons.shield_check,
                    LocaleKeys.settingsRemoteReasonBlocked,
                  ),
                ])
                  (
                    leading: remoteInfoIcon(icon, colors.textMuted),
                    text: context.t(key),
                  ),
              ],
            ),
          ],
          const SizedBox(height: RevericSpacing.x3l),
          Row(
            spacing: RevericSpacing.md,
            children: [
              Expanded(child: back),
              Expanded(child: next),
            ],
          ),
        ],
      ),
    );
  }
}

/// 聊天页在电脑断开时提示任务仍在电脑上运行；被电脑主动断开时提供重试。
class MobileRemoteChatBanner extends ConsumerWidget {
  const MobileRemoteChatBanner({super.key, required this.sourceId});

  final String sourceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final link = ref.watch(
      remoteAccessProvider.select((s) => s.links[sourceId]),
    );
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final message = switch (link) {
      RemoteLink.denied => LocaleKeys.settingsRemoteLinkDenied,
      RemoteLink.connecting ||
      RemoteLink.offline => LocaleKeys.settingsRemoteChatReconnecting,
      _ => LocaleKeys.settingsRemoteChatDisconnected,
    };
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.x2l,
        vertical: RevericSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.warningText.withValues(alpha: .1),
        border: Border(bottom: BorderSide(color: colors.borderSubtle)),
      ),
      child: Row(
        spacing: RevericSpacing.sm,
        children: [
          RemoteStatusDot(color: colors.warningText),
          Expanded(
            child: Text(
              context.t(message),
              style: typo.uiSmall.copyWith(color: colors.warningText),
            ),
          ),
          if (link == RemoteLink.disconnected)
            RevericButton.text(
              label: context.t(LocaleKeys.commonRetry),
              size: RevericButtonSize.compact,
              onPressed: () =>
                  ref.read(remoteAccessProvider.notifier).reconnect(sourceId),
            ),
        ],
      ),
    );
  }
}
