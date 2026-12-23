// 职责: 在桌面远程访问设置中展示手机的配对请求、访问范围，并由用户允许或拒绝。
// 关联文件:
//   lib/desktop/widgets/settings/settings_remote_section.dart
//   lib/shared/widgets/remote/remote_labels.dart
//   lib/shared/providers/remote_access_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/remote_access_providers.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/remote/remote_labels.dart';

class RemoteRequestCard extends ConsumerWidget {
  const RemoteRequestCard({
    super.key,
    required this.name,
    required this.platform,
  });

  final String name;
  final String platform;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.read(remoteAccessProvider.notifier);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    Widget scope(String key, {bool allowed = true}) => Row(
      spacing: RevericSpacing.sm,
      children: [
        RevericIcon(
          allowed ? RevericIcons.check : RevericIcons.block_outlined,
          size: 14,
          color: allowed ? colors.additionBorder : colors.textSubtle,
        ),
        Expanded(
          child: Text(
            context.t(key),
            style: typo.uiSmall.copyWith(
              color: allowed ? colors.textSecondary : colors.textMuted,
            ),
          ),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.x3l,
        vertical: RevericSpacing.x2l,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.x2l),
        border: Border.all(color: colors.accent),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: RevericSpacing.xl,
        children: [
          Row(
            spacing: RevericSpacing.lg,
            children: [
              RemoteDeviceIcon(icon: remoteDeviceIcon(platform)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      context.t(
                        LocaleKeys.settingsRemoteRequestTitle,
                        namedArgs: {
                          'name': name,
                          'platform': remotePlatformName(platform),
                        },
                      ),
                      style: typo.uiSemibold.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                    Text(
                      context.t(LocaleKeys.settingsRemoteRequestHint),
                      style: typo.uiSmall.copyWith(color: colors.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Column(
            spacing: RevericSpacing.sm,
            children: [
              scope(LocaleKeys.settingsRemoteScopeWorks),
              scope(LocaleKeys.settingsRemoteScopeChat),
              scope(LocaleKeys.settingsRemoteScopeNoEdit, allowed: false),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            spacing: RevericSpacing.sm,
            children: [
              RevericButton.secondary(
                label: context.t(LocaleKeys.settingsRemoteReject),
                size: RevericButtonSize.compact,
                onPressed: () => access.decide(false),
              ),
              RevericButton.primary(
                label: context.t(LocaleKeys.settingsRemoteApprove),
                size: RevericButtonSize.compact,
                onPressed: () => access.decide(true),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
