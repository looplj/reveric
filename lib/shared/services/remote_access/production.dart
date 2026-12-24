// 职责: 按作品与剧集订阅制作画布、分镜和生成结果，仅返回展示所需的数据。
// 关联文件:
//   lib/shared/providers/production_canvas.dart
//   lib/shared/providers/storyboard.dart
//   lib/shared/providers/remote_production.dart
//   lib/shared/services/remote_access/routes.dart
//   lib/shared/services/remote_access/reading.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../database/novel_content_database.dart';
import '../../models/work_ref.dart';
import '../../providers/remote_production.dart';
import '../../providers/production_canvas.dart';
import '../../providers/screenplay_providers.dart';
import '../../providers/storyboard.dart';
import '../production/canvas_service.dart';
import 'reading.dart';
import 'rpc.dart';
import 'subscriptions.dart';

ProductionClipRow _clip(Params v) => ProductionClipRow.fromJson({
  ...v,
  'inputs': (v['inputs'] as List)
      .cast<Params>()
      .map(ProductionInput.fromJson)
      .toList(),
});

final remoteCanvasSnapshot = RemoteMethod<ProductionCanvasSnapshot>(
  'production.canvas',
  (snapshot) => {
    'canvas': snapshot.canvas.toJson(),
    'nodes': [for (final n in snapshot.nodes) n.toJson()],
    'clips': [for (final c in snapshot.clips.values) c.toJson()],
    'edges': [
      for (final edge in snapshot.edges)
        {
          'id': edge.id,
          'source': edge.sourceNodeId,
          'target': edge.targetNodeId,
          'type': edge.type,
          'role': ?edge.role,
          'input': ?edge.inputId,
          'index': ?edge.middleFrameIndex,
        },
    ],
  },
  (data) {
    final v = data as Params;
    return (
      canvas: CanvasEntry.fromJson(v['canvas']),
      nodes: (v['nodes'] as List)
          .cast<Params>()
          .map(CanvasNode.fromJson)
          .toList(),
      clips: {
        for (final c in (v['clips'] as List).cast<Params>())
          c['id'] as String: _clip(c),
      },
      edges: [
        for (final e in (v['edges'] as List).cast<Params>())
          ProductionConnection(
            id: e['id'],
            sourceNodeId: e['source'],
            targetNodeId: e['target'],
            type: e['type'],
            role: e['role'],
            inputId: e['input'],
            middleFrameIndex: e['index'],
          ),
      ],
    );
  },
);

final remoteShots = RemoteMethod<List<ProductionClipRow>>(
  'production.shots',
  (rows) => [for (final row in rows) row.toJson()],
  (v) => (v as List).cast<Params>().map(_clip).toList(),
);

final remoteClipFeedback = RemoteMethod<ClipTaskFeedback?>(
  'production.feedback',
  (task) => task == null
      ? null
      : {
          'id': task.id,
          'status': task.status,
          'errorCode': ?task.errorCode,
          'resultReady': task.resultReady,
          'createdAt': task.createdAt.millisecondsSinceEpoch,
          'hasRemoteTask': task.hasRemoteTask,
          'hasLocalFile': task.hasLocalFile,
          'pendingAudioPrediction': task.pendingAudioPrediction,
          'adoptedDraft': task.adoptedDraft,
          'completingDraft': task.completingDraft,
        },
  (data) {
    if (data == null) {
      return null;
    }
    final v = data as Params;
    return (
      id: v['id'] as String,
      status: v['status'] as String,
      errorCode: v['errorCode'] as String?,
      error: null,
      resultReady: v['resultReady'] as bool,
      createdAt: DateTime.fromMillisecondsSinceEpoch(v['createdAt']),
      hasRemoteTask: v['hasRemoteTask'] as bool,
      hasLocalFile: v['hasLocalFile'] as bool,
      pendingAudioPrediction: v['pendingAudioPrediction'] as bool,
      adoptedDraft: v['adoptedDraft'] as bool,
      completingDraft: v['completingDraft'] as bool,
    );
  },
);

final remoteClipResults = RemoteMethod<List<String>>(
  'production.results',
  (v) => v,
  (v) => (v as List).cast<String>(),
);

final remoteCanvasId = RemoteMethod<String?>(
  'production.canvasId',
  (v) => v,
  (v) => v as String?,
);
final remoteEpisodeId = RemoteMethod<String?>(
  'production.episodeId',
  (v) => v,
  (v) => v as String?,
);

void registerProductionRoutes(
  RemoteRouter router,
  ProviderContainer container,
) {
  WorkRef work(Params a) => localWorkRef(a['workId']);
  router.stream(
    remoteCanvasSnapshot,
    (a) => watchProvider(
      container,
      productionCanvasSnapshotProvider((
        work: work(a),
        canvasId: a['canvasId'] as String,
      )),
    ),
  );
  router.stream(
    remoteCanvasId,
    (a) => watchProvider(
      container,
      productionEpisodeCanvasProvider((
        work: work(a),
        episodeId: a['episodeId'] as String,
      )),
    ),
  );
  router.stream(
    remoteEpisodeId,
    (a) => watchProvider(
      container,
      productionCanvasEpisodeProvider((
        work: work(a),
        canvasId: a['canvasId'] as String,
      )),
    ),
  );
  router.stream(
    remoteShots,
    (a) => watchProvider(
      container,
      storyboardShotsProvider((
        work: work(a),
        episodeId: a['episodeId'] as String,
      )),
    ),
  );
  router.stream(
    remoteSceneHeaders,
    (a) => watchProvider(
      container,
      screenplayScenesProvider(work(a), a['episodeId']),
    ),
  );
  router.stream(
    remoteClipFeedback,
    (a) => watchProvider(
      container,
      productionClipTaskFeedbackProvider((
        work: work(a),
        clipId: a['clipId'] as String,
        adoptedAssetId: a['adoptedAssetId'] as String?,
      )),
    ),
  );
  router.stream(
    remoteClipResults,
    (a) => watchProvider(
      container,
      productionClipResultsProvider((
        work: work(a),
        clipId: a['clipId'] as String,
      )),
    ),
  );
}
