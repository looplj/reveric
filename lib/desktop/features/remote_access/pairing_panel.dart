// 职责: 在桌面远程访问设置中显示配对二维码、手动输入用的 IP 与配对码、步骤和有效期，过期后可刷新。
// 关联文件:
//   lib/desktop/widgets/settings/settings_remote_section.dart
//   lib/shared/widgets/remote/remote_labels.dart
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/remote_access_providers.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/remote/remote_labels.dart';

class RemotePairingPanel extends HookConsumerWidget {
  const RemotePairingPanel({super.key, required this.onCancel});

  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    useRemoteTick(const Duration(seconds: 1));
    final remote = ref.watch(remoteAccessProvider);
    final access = ref.read(remoteAccessProvider.notifier);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    // 二维码在深色主题下也保持浅底深色模块，保证手机能识别。
    const paper = RevericColors.reveric;
    final cancel = RevericButton.text(
      label: context.t(LocaleKeys.commonCancel),
      size: RevericButtonSize.compact,
      onPressed: onCancel,
    );
    final refresh = access.refreshInvitation;

    final Widget body;
    if (remote.invitation case final invite?) {
      final left = remote.invitationExpiresAt!.difference(DateTime.now());
      final expired = left <= Duration.zero;
      final countdown =
          '${left.inMinutes}:${(left.inSeconds % 60).toString().padLeft(2, '0')}';
      body = Row(
        spacing: RevericSpacing.x3l,
        children: [
          Container(
            padding: const EdgeInsets.all(RevericSpacing.lg),
            decoration: BoxDecoration(
              color: paper.canvas,
              borderRadius: BorderRadius.circular(RevericRadius.large),
              border: Border.all(color: colors.borderSubtle),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Opacity(
                  opacity: expired ? .12 : 1,
                  child: QrImageView(
                    data: invite.encode(),
                    size: 148,
                    padding: EdgeInsets.zero,
                    eyeStyle: QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: paper.textPrimary,
                    ),
                    dataModuleStyle: QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: paper.textPrimary,
                    ),
                  ),
                ),
                if (expired)
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: RevericSpacing.sm,
                    children: [
                      Text(
                        context.t(LocaleKeys.settingsRemoteCodeExpired),
                        style: typo.uiSmallSemibold.copyWith(
                          color: paper.textSecondary,
                        ),
                      ),
                      RevericButton.secondary(
                        label: context.t(LocaleKeys.commonRefresh),
                        icon: RevericIcons.arrows_clockwise,
                        size: RevericButtonSize.compact,
                        onPressed: refresh,
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.t(LocaleKeys.settingsRemotePairTitle),
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
                const SizedBox(height: RevericSpacing.md),
                for (final (index, key) in const [
                  LocaleKeys.settingsRemotePairStepOpen,
                  LocaleKeys.settingsRemotePairStepDevice,
                  LocaleKeys.settingsRemotePairStepConfirm,
                ].indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
                    child: RemoteStep(number: index + 1, text: context.t(key)),
                  ),
                const SizedBox(height: RevericSpacing.xs),
                Text(
                  context.t(LocaleKeys.settingsRemotePairManual),
                  style: typo.uiSmall.copyWith(color: colors.textMuted),
                ),
                const SizedBox(height: RevericSpacing.xs),
                Opacity(
                  opacity: expired ? .4 : 1,
                  child: Wrap(
                    spacing: RevericSpacing.x3l,
                    runSpacing: RevericSpacing.xs,
                    children: [
                      _ManualValue(
                        label: context.t(LocaleKeys.settingsRemoteManualIp),
                        value: invite.addresses
                            .map((uri) => uri.host)
                            .join(' / '),
                      ),
                      _ManualValue(
                        label: context.t(LocaleKeys.settingsRemoteManualCode),
                        value:
                            '${invite.code.substring(0, 3)} ${invite.code.substring(3)}',
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: RevericSpacing.md),
                Row(
                  spacing: RevericSpacing.xs,
                  children: [
                    RevericIcon(
                      RevericIcons.clock,
                      size: 13,
                      color: colors.textMuted,
                    ),
                    Text(
                      expired
                          ? context.t(LocaleKeys.settingsRemoteCodeExpired)
                          : context.t(
                              LocaleKeys.settingsRemoteExpiresIn,
                              namedArgs: {'time': countdown},
                            ),
                      style: typo.uiSmall.copyWith(
                        color: colors.textMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    RevericButton.text(
                      label: context.t(LocaleKeys.commonRefresh),
                      size: RevericButtonSize.compact,
                      onPressed: refresh,
                    ),
                  ],
                ),
                cancel,
              ],
            ),
          ),
        ],
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: RevericSpacing.md,
        children: [
          Text(
            context.t(LocaleKeys.settingsRemoteNoNetwork),
            style: typo.ui.copyWith(color: colors.textSecondary),
          ),
          Row(
            spacing: RevericSpacing.sm,
            children: [
              RevericButton.secondary(
                label: context.t(LocaleKeys.commonRetry),
                size: RevericButtonSize.compact,
                onPressed: refresh,
              ),
              cancel,
            ],
          ),
        ],
      );
    }
    return Container(
      padding: const EdgeInsets.all(RevericSpacing.x3l),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.x2l),
        border: Border.all(color: colors.borderInput),
      ),
      child: body,
    );
  }
}

class _ManualValue extends StatelessWidget {
  const _ManualValue({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: RevericSpacing.sm,
      children: [
        Text(label, style: typo.uiSmall.copyWith(color: colors.textMuted)),
        Flexible(
          child: SelectableText(
            value,
            style: typo.uiSemibold.copyWith(
              color: colors.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

/// 带序号圆点的操作步骤。
class RemoteStep extends StatelessWidget {
  const RemoteStep({super.key, required this.number, required this.text});

  final int number;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: RevericSpacing.sm,
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.selected,
            shape: BoxShape.circle,
          ),
          child: Text(
            '$number',
            style: typo.uiTinySemibold.copyWith(color: colors.accentWarm),
          ),
        ),
        Expanded(
          child: Text(
            text,
            style: typo.uiSmall.copyWith(color: colors.textSecondary),
          ),
        ),
      ],
    );
  }
}
