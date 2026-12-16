// 职责: 首页最近作品卡片 — 跨桌面与移动端复用，展示封面/类型图标、标题、类型与草稿徽标及更新时间。
// 关联文件:
//   lib/shared/database/app_database.dart
//   lib/shared/components/reveric_surfaces.dart
//   lib/shared/widgets/media_asset_image.dart
//   lib/shared/widgets/novel/library_shelf_labels.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md

import 'package:material_ui/material_ui.dart';

import '../../components/reveric_badge.dart';
import '../../components/reveric_surfaces.dart';
import '../../database/app_database.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/content_kind.dart';
import '../../theme/theme.dart';
import '../media_asset_image.dart';
import '../novel/library_shelf_labels.dart';

/// 首页「最近作品」单张卡片，兼容小说、剧本与画布三种类型。
class HomeRecentWorkCard extends StatelessWidget {
  const HomeRecentWorkCard({
    super.key,
    required this.work,
    required this.onTap,
  });

  final Novel work;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final kindLabel = switch (work.contentKind) {
      contentKindScreenplay => context.t(
        LocaleKeys.libraryContentKindScreenplay,
      ),
      contentKindCanvas => context.t(LocaleKeys.libraryContentKindCanvas),
      _ => context.t(LocaleKeys.libraryContentKindNovel),
    };
    final kindIcon = switch (work.contentKind) {
      contentKindScreenplay => RevericIcons.film_slate,
      contentKindCanvas => RevericIcons.flow_arrow,
      _ => RevericIcons.menu_book_rounded,
    };

    return RevericElevatedInkWell(
      fallback: colors.surface,
      onTap: onTap,
      borderRadius: BorderRadius.circular(RevericRadius.card),
      padding: const EdgeInsets.all(RevericSpacing.lg),
      child: Row(
        children: [
          _WorkThumb(work: work, icon: kindIcon),
          const SizedBox(width: RevericSpacing.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  work.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
                const SizedBox(height: RevericSpacing.xs),
                Row(
                  children: [
                    RevericBadge(label: kindLabel, color: colors.textMuted),
                    if (work.draft) ...[
                      const SizedBox(width: RevericSpacing.xs),
                      RevericBadge(
                        label: context.t(LocaleKeys.homeFilterDraft),
                        color: colors.accentAmber,
                      ),
                    ],
                    const SizedBox(width: RevericSpacing.sm),
                    Expanded(
                      child: Text(
                        formatHomeNovelUpdatedAt(context, work.updatedAt),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: typo.uiTiny.copyWith(color: colors.textSubtle),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: RevericSpacing.xs),
          RevericIcon(
            RevericIcons.keyboard_arrow_right,
            size: 16,
            color: colors.textSubtle,
          ),
        ],
      ),
    );
  }
}

class _WorkThumb extends StatelessWidget {
  const _WorkThumb({required this.work, required this.icon});

  final Novel work;
  final String icon;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final coverAssetId = work.coverAssetId;

    return ClipRRect(
      borderRadius: BorderRadius.circular(RevericRadius.medium),
      child: Container(
        width: 44,
        height: 44,
        color: colors.surfaceDim,
        child: coverAssetId != null && coverAssetId.isNotEmpty
            ? MediaAssetImage(
                assetId: coverAssetId,
                fit: BoxFit.cover,
                width: 44,
                height: 44,
                placeholder: Center(
                  child: RevericIcon(icon, size: 20, color: colors.textMuted),
                ),
              )
            : Center(
                child: RevericIcon(icon, size: 20, color: colors.textMuted),
              ),
      ),
    );
  }
}
