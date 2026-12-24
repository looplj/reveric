// 职责: 查看只读制作节点的文字、提示词和结果，进入对应预览或返回聊天引用。
// 关联文件:
//   lib/mobile/features/production/snapshot_binding.dart
//   lib/mobile/features/editing/remote_page.dart
//   lib/mobile/features/director/remote_page.dart
//   lib/mobile/widgets/production_media_preview.dart
//   lib/shared/providers/remote_production.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/storyboard/prompt.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/models/production/library_asset.dart';
import '../../../shared/providers/remote_production.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/production/asset_thumbnail.dart';
import '../../widgets/production_media_preview.dart';
import '../../widgets/sheet.dart';
import '../director/remote_page.dart';
import '../editing/remote_page.dart';

void openProductionDirectorPreview(
  BuildContext context,
  WorkRef work,
  CanvasNode node,
) {
  final stagingId = node.stagingId;
  if (stagingId != null) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RemoteDirectorPage(
          target: (work: work, stagingId: stagingId),
          canvasId: node.canvasId,
        ),
      ),
    );
  }
}

void openProductionEditingPreview(
  BuildContext context,
  WorkRef work,
  CanvasNode node,
) {
  final editingId = node.editingId;
  if (editingId != null) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => RemoteEditingPage(
          target: (work: work, editingId: editingId),
          canvasId: node.canvasId,
        ),
      ),
    );
  }
}

String productionNodeDetailTitle(
  BuildContext context,
  CanvasNode? node,
  ProductionClipRow? clip,
) {
  final label = (clip?.title ?? node?.title ?? '').trim();
  if (label.isNotEmpty) {
    return label;
  }
  return context.t(switch (node?.type ?? clip?.kind) {
    canvasNodeTypeImage => LocaleKeys.productionImage,
    canvasNodeTypeVideo => LocaleKeys.productionVideoTag,
    canvasNodeTypeAudio => LocaleKeys.mediaAudio,
    canvasNodeTypeText => LocaleKeys.productionText,
    canvasNodeTypeEditing => LocaleKeys.editingTitle,
    canvasNodeTypeStaging => LocaleKeys.directorTitle,
    canvasNodeTypeGroup => LocaleKeys.productionGroupFree,
    _ => LocaleKeys.commonUntitled,
  });
}

class ProductionNodeDetailSheet extends ConsumerWidget {
  const ProductionNodeDetailSheet({
    super.key,
    required this.work,
    required this.node,
    required this.clip,
    required this.title,
  });
  final WorkRef work;
  final CanvasNode? node;
  final ProductionClipRow? clip;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final item = node;
    final shot = clip;
    final text = shot == null
        ? item?.content ?? ''
        : StoryboardPrompt.parse(shot.prompt).plainText;
    final results = shot == null
        ? null
        : ref.watch(
            productionClipResultsProvider((work: work, clipId: shot.id)),
          );
    final assets = <String>{
      ?item?.mediaAssetId,
      ?shot?.adoptedAssetId,
      ...?results?.value,
    };
    final catalog = assets.isEmpty
        ? null
        : ref.watch(productionAssetsProvider(work));
    return MobileSheetScaffold(
      header: MobileSheetHeader.closable(
        title: title,
        onClose: () => Navigator.pop(context),
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(RevericSpacing.x2l),
        children: [
          if (text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: RevericSpacing.lg),
              child: SelectableText(text, style: typo.body),
            ),
          if (results?.hasError == true || catalog?.hasError == true)
            Text(
              context.t(LocaleKeys.commonLoadFailed),
              style: typo.ui.copyWith(color: colors.error),
            ),
          if (catalog?.value case final items?) ...[
            Text(
              context.t(LocaleKeys.productionResultsTitle),
              style: typo.uiSemibold,
            ),
            for (final id in assets)
              if (items[id] case final item?)
                _Result(
                  item: item,
                  selected: id == shot?.adoptedAssetId,
                  work: work,
                )
              else
                Text(context.t(LocaleKeys.productionFileMissing)),
          ],
        ],
      ),
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({
    required this.item,
    required this.selected,
    required this.work,
  });
  final LibraryAsset item;
  final bool selected;
  final WorkRef work;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => MobileAssetPreviewPage(asset: item.ref, work: work),
        ),
      ),
      child: Row(
        spacing: RevericSpacing.lg,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(RevericRadius.large),
            child: SizedBox.square(
              dimension: RevericSizes.touchTargetSize,
              child: AssetLibraryThumbnail(asset: item),
            ),
          ),
          Expanded(
            child: Text(
              item.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (selected)
            Text(
              context.t(LocaleKeys.productionSelected),
              style: RevericTheme.typographyOf(context).uiSmall,
            ),
          const RevericIcon(RevericIcons.chevron_right),
        ],
      ),
    );
  }
}
