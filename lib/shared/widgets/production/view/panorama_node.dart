// 职责: 将制作节点持久视角接到共享查看器与节点级会话。
// 关联文件:
//   lib/shared/widgets/production/node_card.dart
//   lib/shared/widgets/production/board_source.dart
//   lib/shared/providers/production_panorama.dart
//   lib/shared/widgets/production/panorama/viewer.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../../database/app_database.dart' show AssetRow;
import '../../../database/novel_content_database.dart';
import '../../../models/production/panorama.dart';
import '../board_source.dart';
import '../panorama/viewer.dart';

class ProductionPanoramaNode extends HookConsumerWidget {
  const ProductionPanoramaNode({
    super.key,
    required this.source,
    required this.node,
    required this.localAsset,
    required this.assetId,
    required this.selected,
  });
  final ProductionBoardSource source;
  final CanvasNode node;
  final AssetRow? localAsset;
  final String assetId;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final persisted = PanoramaView.fromStyle(node.style)!;
    final (:controller, :load) = source.usePanorama(
      ref,
      node,
      assetId,
      localAsset,
    );
    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          controller.restore(persisted);
        }
      });
      return null;
    }, [controller, persisted]);
    return PanoramaViewer(
      load: load,
      controller: controller,
      interactive: selected,
    );
  }
}
