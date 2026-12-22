// 职责: 将制作节点持久视角接到共享查看器与节点级会话。
// 关联文件:
//   lib/shared/widgets/production/node_card.dart
//   lib/shared/providers/production_panorama.dart
//   lib/shared/widgets/production/panorama/viewer.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../../database/app_database.dart' show AssetRow;
import '../../../models/work_ref.dart';
import '../../../database/novel_content_database.dart';
import '../../../models/production/panorama.dart';
import '../../../providers/production_panorama.dart';
import '../../../services/production/canvas_service.dart';
import '../../../services/production/panorama_service.dart';
import '../panorama/viewer.dart';

class ProductionPanoramaNode extends HookConsumerWidget {
  const ProductionPanoramaNode({
    super.key,
    required this.service,
    required this.node,
    required this.asset,
    required this.selected,
    this.readOnly = false,
  });
  final ProductionCanvasService service;
  final CanvasNode node;
  final AssetRow asset;
  final bool selected;
  final bool readOnly;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = useMemoized(
      () => panoramaTarget(localWorkRef(service.novelId), node, asset),
      [service, node.id, node.canvasId, node.clipId, asset],
    );
    final key = (service: service, target: target, readOnly: readOnly);
    final controller = ref.watch(productionPanoramaProvider(key));
    final access = ref.watch(productionPanoramaServiceProvider(service));
    final persisted = PanoramaView.fromStyle(node.style)!;
    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          controller.restore(persisted);
        }
      });
      return null;
    }, [controller, persisted]);
    return PanoramaViewer(
      load: useMemoized(
        () =>
            () => access.texture(target),
        [access, target],
      ),
      controller: controller,
      interactive: selected,
    );
  }
}
