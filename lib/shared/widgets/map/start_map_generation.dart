// 职责: 为还没有 Map 记录的地点落库并出图 — 待生成地图点「开始制作」时的唯一入口。
// 关联文件:
//   lib/shared/providers/map_studio_controller.dart
//   lib/shared/providers/maps_providers.dart
//   lib/shared/widgets/map/location_types.dart
//   lib/desktop/features/map/map_studio_page.dart
//   lib/mobile/features/map/studio_page.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../models/work_ref.dart';
import '../../database/novel_content_database.dart';
import '../../providers/map_studio_controller.dart';
import '../../providers/maps_providers.dart';
import '../../services/generate_map_orchestrator.dart';
import 'location_types.dart';

/// 进入待生成状态本身不会写库；只有作者明确点击生成时，才创建 [owner]
/// 唯一对应的 Map 记录，再按 [request] 出图。
Future<void> startMapGenerationForLocation(
  WidgetRef ref, {
  required WorkRef work,
  required Location owner,
  required MapGenerationRequest request,
}) async {
  // Map 插入会使待生成工作台卸载，余下流程必须独立于原 WidgetRef。
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final commands = await container.read(mapCommandsProvider(work).future);
  final mapId = await commands.getOrCreateMapForLocation(
    (work: work, locationId: owner.id),
    name: owner.name,
    type: mapTypeForOwner(owner),
  );
  final provider = mapStudioControllerProvider((work: work, mapId: mapId));
  await container
      .read(provider.notifier)
      .generate(request, sourceMapName: owner.name);
}
