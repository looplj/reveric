// 职责: 展示可生成图片节点铺满卡片的采用结果。
// 关联文件:
//   lib/shared/widgets/production/node_card.dart
//   lib/shared/widgets/production/board_source.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import '../../database/novel_content_database.dart';
import '../../database/app_database.dart' show GenerationTaskRequest;
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/production/subject.dart';
import '../../services/production/image_generation.dart';
import '../../theme/theme.dart';
import 'board_source.dart';
import 'node_card.dart';

class ProductionImageNode extends HookWidget {
  const ProductionImageNode({
    super.key,
    required this.source,
    required this.node,
    required this.clip,
    this.selected = false,
  });
  final ProductionBoardSource source;
  final CanvasNode node;
  final ProductionClipRow? clip;
  final bool selected;
  @override
  Widget build(BuildContext context) {
    final clip = this.clip;
    final service = source.service;
    final runs = useStream(
      useMemoized(
        () => service?.imageGenerationQueries.watchSource(node.clipId!),
        [service, node.clipId],
      ),
      preserveState: false,
    ).data;
    final adopted = clip?.adoptedAssetId;
    // 采用的图不是这个节点生成的，就是上传或从资产库选来的。
    final uploaded =
        clip?.hasSubject != true &&
        adopted != null &&
        runs != null &&
        !runs.any((r) => r.resultAssetIds.contains(adopted));
    final candidates =
        runs
            ?.where((r) => r.resultAssetIds.contains(adopted))
            .firstOrNull
            ?.resultAssetIds
            .length ??
        0;
    return ProductionAdoptedFrame(
      source: source,
      assetId: adopted,
      node: node,
      borderRadius: 0,
      playing: selected,
      well: true,
      badge: uploaded && !source.readOnly
          ? context.t(LocaleKeys.commonImport)
          : candidates > 1
          ? context.t(
              LocaleKeys.productionImageCandidates,
              namedArgs: {'count': '$candidates'},
            )
          : null,
      emptyIcon: clip?.characterId != null
          ? RevericIcons.person
          : clip?.locationId != null
          ? RevericIcons.location_on
          : clip?.itemId != null
          ? RevericIcons.inventory_2
          : RevericIcons.image,
    );
  }
}
