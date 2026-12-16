// 职责: 首页创作形态切换器 — 在小说、短剧（剧本）、图像（画布）与视频（画布）四种入口间切换。
// 关联文件:
//   lib/shared/services/home_quick_create.dart
//   lib/shared/theme/theme.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md

import 'package:material_ui/material_ui.dart';

import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../services/home_quick_create.dart';
import '../../theme/theme.dart';

String homeCreationModeLabel(BuildContext context, HomeCreationMode mode) {
  return switch (mode) {
    HomeCreationMode.novel => context.t(LocaleKeys.homeModeNovel),
    HomeCreationMode.short_drama => context.t(LocaleKeys.homeModeShortDrama),
    HomeCreationMode.image => context.t(LocaleKeys.homeModeImage),
    HomeCreationMode.video => context.t(LocaleKeys.homeModeVideo),
  };
}

String homeCreationModeIcon(HomeCreationMode mode) {
  return switch (mode) {
    HomeCreationMode.novel => RevericIcons.menu_book_rounded,
    HomeCreationMode.short_drama => RevericIcons.film_slate,
    HomeCreationMode.image => RevericIcons.image_outlined,
    HomeCreationMode.video => RevericIcons.video_camera,
  };
}

/// 首页 Hero 里的紧凑分段切换器：小说 / 短剧 / 图像 / 视频。
class HomeModeSwitcher extends StatelessWidget {
  const HomeModeSwitcher({
    super.key,
    required this.mode,
    required this.onChanged,
    this.compact = false,
    this.expand = false,
  });

  final HomeCreationMode mode;
  final ValueChanged<HomeCreationMode> onChanged;
  final bool compact;

  /// 窄屏（移动端）撑满可用宽度，三项等分并允许文字省略，避免英文或小屏溢出。
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    final pills = [
      for (final item in HomeCreationMode.values)
        _ModePill(
          mode: item,
          label: homeCreationModeLabel(context, item),
          icon: homeCreationModeIcon(item),
          selected: item == mode,
          compact: compact,
          expand: expand,
          colors: colors,
          typo: typo,
          onTap: () {
            if (item != mode) {
              onChanged(item);
            }
          },
        ),
    ];

    final row = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      children: [
        for (final pill in pills)
          if (expand) Expanded(child: pill) else pill,
      ],
    );

    return Container(
      padding: const EdgeInsets.all(RevericSpacing.xxs),
      decoration: BoxDecoration(
        color: colors.surfaceDim,
        borderRadius: BorderRadius.circular(RevericRadius.capsule),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: expand ? row : FittedBox(fit: BoxFit.scaleDown, child: row),
    );
  }
}

class _ModePill extends StatelessWidget {
  const _ModePill({
    required this.mode,
    required this.label,
    required this.icon,
    required this.selected,
    required this.compact,
    required this.expand,
    required this.colors,
    required this.typo,
    required this.onTap,
  });

  final HomeCreationMode mode;
  final String label;
  final String icon;
  final bool selected;
  final bool compact;
  final bool expand;
  final RevericColors colors;
  final RevericTypography typo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? colors.onAccent : colors.textSecondary;
    return Semantics(
      selected: selected,
      button: true,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('home_mode_${mode.name}'),
          onTap: onTap,
          borderRadius: BorderRadius.circular(RevericRadius.capsule),
          hoverColor: selected ? null : colors.hover,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            padding: EdgeInsets.symmetric(
              horizontal: compact ? RevericSpacing.sm : RevericSpacing.xl,
              vertical: compact ? RevericSpacing.xs : RevericSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: selected ? colors.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(RevericRadius.capsule),
            ),
            child: Row(
              mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                RevericIcon(icon, size: compact ? 14 : 16, color: fg),
                const SizedBox(width: RevericSpacing.xs),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: (selected ? typo.uiSemibold : typo.ui).copyWith(
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
