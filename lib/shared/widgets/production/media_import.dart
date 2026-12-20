// 职责: 导入画布素材并以一次画布历史操作放置节点。
// 关联文件:
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/services/production/canvas_history.dart

import '../../providers/production_canvas.dart';
import 'dart:io';
import 'dart:ui';
import 'package:path/path.dart' as p;

import '../../database/app_database.dart' show AssetRow;
import '../../database/novel_content_database.dart';
import '../../models/asset_purpose.dart';
import '../../services/production/canvas_service.dart';
import '../../services/production/canvas_history.dart';
import '../../services/production/derived_placement.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../theme/theme.dart' show RevericSpacing;

class ProductionCanvasMediaImport {
  Future<AssetRow> importMedia(
    File file, {
    required ProductionCanvasService service,
    String? name,
  }) => service.library.importFile(
    file,
    name: name ?? p.basename(file.path),
    novelId: service.novelId,
    purpose: AssetPurpose.production_upload,
    cancellation: MediaCancellation(),
  );

  Future<List<CanvasNode>> placeMedia({
    required List<AssetRow> assets,
    required ProductionCanvasService service,
    required String canvasId,
    required Offset? center,
    required CanvasHistory history,
  }) => withCanvasHistory(
    history,
    service.shots,
    'importMedia',
    const [],
    () async {
      final nodes = <CanvasNode>[];
      final commands = service.commandsFor(canvasId);
      final positions = <String, Offset>{};
      Offset? right;
      for (final asset in assets) {
        final node = await commands.addMedia(asset.id);
        nodes.add(node);
        if (center != null) {
          final size = productionNodeSize(
            node,
            mediaType: asset.type,
            aspect: productionMediaAspect(asset.content),
          );
          final position =
              right ?? center - Offset(size.width / 2, size.height / 2);
          positions[node.id] = position;
          right = position + Offset(size.width + RevericSpacing.x2l, 0);
        }
      }
      if (positions.isNotEmpty) {
        await commands.applyLayout(positions);
      }
      return nodes;
    },
  );
}
