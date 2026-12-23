// 职责: 移动端远程访问共用的电脑连接状态文字、居中提示和图标说明列表。
// 关联文件:
//   lib/mobile/features/remote_access/devices_screen.dart
//   lib/mobile/features/remote_access/pair_page.dart
//   lib/mobile/features/remote_access/link_states.dart
//   lib/shared/widgets/remote/remote_labels.dart
//   lib/mobile/widgets/detail_scaffold.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'package:material_ui/material_ui.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/services/remote_access/client.dart';
import '../../../shared/services/remote_access/pairing.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/novel/library_shelf_labels.dart';
import '../../../shared/widgets/remote/remote_labels.dart';
import '../../widgets/detail_scaffold.dart';

/// 已配对电脑的一行状态：可直连时显示当前地址，离线时显示最近连接时间。
String remotePeerStatus(
  BuildContext context,
  PairedDevice peer,
  RemoteLink link, {
  Uri? activeAddress,
}) {
  final seen = peer.lastSeenAt;
  final address =
      activeAddress ?? (peer.addresses.isEmpty ? null : peer.addresses.first);
  return switch (link) {
    RemoteLink.online when address != null => context.t(
      LocaleKeys.settingsRemoteLanAvailable,
      namedArgs: {'address': address.host},
    ),
    RemoteLink.offline when seen != null => context.t(
      LocaleKeys.settingsRemoteOfflineSince,
      namedArgs: {'time': formatHomeNovelUpdatedAt(context, seen)},
    ),
    _ =>
      '${remoteLinkLabel(context, link)} · ${remotePlatformName(peer.platform)}',
  };
}

/// 居中的状态提示：着色图标方块、标题、说明，下方接操作。
class RemoteNotice extends StatelessWidget {
  const RemoteNotice({
    super.key,
    required this.icon,
    required this.tone,
    required this.title,
    this.description,
    this.children = const [],
  });

  final String icon;
  final Color tone;
  final String title;
  final String? description;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: RevericSpacing.x5l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tone.withValues(alpha: .12),
                borderRadius: BorderRadius.circular(RevericRadius.x2l),
              ),
              child: RevericIcon(icon, size: 26, color: tone),
            ),
          ),
          const SizedBox(height: RevericSpacing.md),
          Text(
            title,
            textAlign: TextAlign.center,
            style: typo.heading2.copyWith(color: colors.textPrimary),
          ),
          if (description case final description?) ...[
            const SizedBox(height: RevericSpacing.xs),
            Text(
              description,
              textAlign: TextAlign.center,
              style: typo.ui.copyWith(color: colors.textMuted),
            ),
          ],
          ...children,
        ],
      ),
    );
  }
}

/// 只读的图标 + 文字列表，用于访问范围、步骤和连不上的原因。
class RemoteInfoList extends StatelessWidget {
  const RemoteInfoList({super.key, required this.items});

  final List<({Widget leading, String text})> items;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return MobileDetailFieldList(
      children: [
        for (final item in items)
          Padding(
            padding: const EdgeInsets.all(RevericSpacing.lg),
            child: Row(
              spacing: RevericSpacing.lg,
              children: [
                item.leading,
                Expanded(
                  child: Text(
                    item.text,
                    style: typo.ui.copyWith(color: colors.textSecondary),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 列表行左侧的图标。
Widget remoteInfoIcon(String icon, Color color) =>
    RevericIcon(icon, size: 17, color: color);
