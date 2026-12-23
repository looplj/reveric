// 职责: 桌面远程访问设置共用的卡片、行、分区标题和说明文字。
// 关联文件:
//   lib/desktop/widgets/settings/settings_remote_section.dart
//   lib/desktop/features/remote_access/paired_devices.dart
//   lib/desktop/features/remote_access/connections.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'package:material_ui/material_ui.dart';

import '../../../shared/theme/theme.dart';

class RemoteCard extends StatelessWidget {
  const RemoteCard({super.key, required this.children, this.highlight = false});

  final List<Widget> children;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(RevericRadius.x2l),
        border: Border.all(
          color: highlight ? colors.accent : colors.borderInput,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index > 0)
              Divider(
                height: RevericSizes.dividerThickness,
                color: colors.borderSubtle,
              ),
            child,
          ],
        ],
      ),
    );
  }
}

class RemoteRow extends StatelessWidget {
  const RemoteRow({
    super.key,
    required this.title,
    this.leading,
    this.subtitle,
    this.subtitleIcon,
    this.trailing,
    this.dim = false,
  });

  final String title;
  final Widget? leading;
  final String? subtitle;
  final String? subtitleIcon;
  final Widget? trailing;

  /// 远程访问关闭时，已配对设备只淡化图标和名称，操作仍可用。
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final muted = typo.uiSmall.copyWith(color: colors.textMuted);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.x2l,
        vertical: RevericSpacing.xl,
      ),
      child: Row(
        spacing: RevericSpacing.lg,
        children: [
          if (leading case final leading?)
            Opacity(opacity: dim ? .55 : 1, child: leading),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Opacity(
                  opacity: dim ? .55 : 1,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiMedium.copyWith(color: colors.textPrimary),
                  ),
                ),
                if (subtitle case final subtitle?)
                  Row(
                    spacing: RevericSpacing.xxs,
                    children: [
                      if (subtitleIcon case final icon?)
                        RevericIcon(icon, size: 12, color: colors.textMuted),
                      Flexible(child: Text(subtitle, style: muted)),
                    ],
                  ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class RemoteSectionTitle extends StatelessWidget {
  const RemoteSectionTitle({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 32),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: typo.uiSmallSemibold.copyWith(color: colors.textSecondary),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class RemoteNote extends StatelessWidget {
  const RemoteNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Text(text, style: typo.uiSmall.copyWith(color: colors.textSubtle));
  }
}
