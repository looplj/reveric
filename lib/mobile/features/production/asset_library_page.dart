// 职责: 分页浏览当前作品和共享资产，按类型筛选并打开预览。
// 关联文件:
//   lib/mobile/features/screenplay/editor_page.dart
//   lib/mobile/widgets/production_media_preview.dart
//   lib/shared/widgets/production/asset_picker_grid.dart
//   lib/shared/widgets/production/asset_thumbnail.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/production/library_asset.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/production/asset_picker_grid.dart';
import '../../../shared/widgets/production/asset_thumbnail.dart';
import '../../widgets/production_media_preview.dart';
import '../../widgets/section_chips.dart';

/// 可内嵌到剧本分区页或独立页面中的资产库网格与类型筛选视图。
class MobileAssetLibraryView extends HookWidget {
  const MobileAssetLibraryView({super.key, required this.work});
  final WorkRef work;
  static const _types = <String?, String>{
    null: LocaleKeys.assetLibraryFilterAll,
    'image': LocaleKeys.mediaImages,
    'video': LocaleKeys.mediaVideos,
    'audio': LocaleKeys.mediaAudio,
  };

  @override
  Widget build(BuildContext context) {
    final selected = useState(0);
    final filter = AssetQueryFilter(
      novelId: work.workId,
      includeShared: true,
      type: _types.keys.elementAt(selected.value),
    );
    final typo = RevericTheme.typographyOf(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MobileSectionChips(
          labels: [for (final key in _types.values) context.t(key)],
          selectedIndex: selected.value,
          onSelect: (index) => selected.value = index,
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(RevericSpacing.lg),
            child: AssetPickerGrid(
              key: ValueKey((work, filter)),
              source: work.source,
              filter: filter,
              adaptiveColumns: true,
              itemBuilder: (asset) => InkWell(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        MobileAssetPreviewPage(asset: asset.ref, work: work),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          RevericRadius.small,
                        ),
                        child: AssetLibraryThumbnail(asset: asset),
                      ),
                    ),
                    const SizedBox(height: RevericSpacing.sm),
                    Text(
                      asset.name.isNotEmpty
                          ? asset.name
                          : switch (_types[asset.type]) {
                              final key? => context.t(key),
                              null => asset.type,
                            },
                      style: typo.uiSmall,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class MobileAssetLibraryPage extends StatelessWidget {
  const MobileAssetLibraryPage({super.key, required this.work});
  final WorkRef work;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                RevericIconButton(
                  icon: RevericIcons.arrow_back,
                  tooltip: context.t(LocaleKeys.commonBack),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                Expanded(
                  child: Text(
                    context.t(LocaleKeys.assetLibraryTitle),
                    style: typo.heading2,
                  ),
                ),
              ],
            ),
            Expanded(child: MobileAssetLibraryView(work: work)),
          ],
        ),
      ),
    );
  }
}
