// 职责: 按作品身份装配可替换的导演场景、预览和输出入口。
// 关联文件:
//   lib/shared/services/screenplay/staging_edit.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/widgets/screenplay/director_host.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/work_ref.dart';
import '../services/director/file_output.dart';
import '../services/production/canvas_service.dart';
import '../services/production/staging_export_orchestrator.dart';
import '../services/screenplay/staging_edit.dart';
import 'novel_providers.dart';

final directorScenesProvider = FutureProvider.autoDispose
    .family<DirectorScenes, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final content = await ref.watch(resolvedWorkContentProvider(work).future);
      return content.directorScenes;
    });

final directorPreviewsProvider = Provider.autoDispose
    .family<
      DirectorPreviews,
      ({StagingRef target, ProductionCanvasService? canvas})
    >(
      (ref, key) =>
          LocalDirectorPreviews(key.target, root: key.canvas?.library.root),
    );

final directorOutputsProvider = Provider.autoDispose
    .family<DirectorOutputs, ProductionCanvasService>(
      (ref, canvas) => LocalDirectorOutputs(canvas),
    );

final galleryDirectorPosterProvider = Provider.autoDispose
    .family<
      DirectorPoster,
      ({ProductionCanvasService canvas, String stagingId})
    >(
      (ref, key) =>
          GalleryDirectorPoster(key.canvas.library.root, key.stagingId),
    );
