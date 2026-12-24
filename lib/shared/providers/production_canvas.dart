// 职责: 按作品装配制作画布服务、查询与命令，并为画廊保留其独立的只读数据来源。
// 关联文件:
//   lib/shared/providers/storyboard.dart
//   lib/shared/services/production/canvas_queries.dart
//   lib/shared/services/production/canvas_commands.dart
//   lib/shared/widgets/production/history_region.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/work_ref.dart';
import '../services/remote_access/production.dart';
import 'remote_access_providers.dart';
import '../services/working_overlay.dart';
import '../services/production/canvas_commands.dart';
import '../services/production/canvas_history.dart';
import '../services/production/canvas_queries.dart';
import '../services/production/canvas_service.dart';
import 'production_media.dart';
import 'storyboard.dart';

/// 只在本机制作会话内装配。查询和命令从同一作品的片段服务取得内容库。
final productionCanvasServiceProvider = FutureProvider.autoDispose
    .family<ProductionCanvasService, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        final library = ref.watch(mediaLibraryServiceProvider);
        final shots = await ref.watch(storyboardServiceProvider(work).future);
        return ProductionCanvasService(shots, library, work.workId);
      } finally {
        lease.close();
      }
    });

final productionCanvasQueriesProvider = FutureProvider.autoDispose
    .family<ProductionCanvasQueries, WorkRef>((ref, work) async {
      final lease = ref.keepAlive();
      try {
        final shots = await ref.watch(storyboardServiceProvider(work).future);
        return LocalProductionCanvasQueries(work, shots);
      } finally {
        lease.close();
      }
    });

final productionCanvasCommandsProvider = FutureProvider.autoDispose
    .family<ProductionCanvasCommands, CanvasRef>((ref, target) async {
      if (target.work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        final service = await ref.watch(
          productionCanvasServiceProvider(target.work).future,
        );
        return LocalProductionCanvasCommands(service, target);
      } finally {
        lease.close();
      }
    });

final productionCanvasSnapshotProvider = StreamProvider.autoDispose
    .family<ProductionCanvasSnapshot, CanvasRef>((ref, target) async* {
      if (target.work.source != localSource) {
        final client = ref.watch(
          remoteAccessProvider.select(
            (s) => s.clients[target.work.source.sourceId],
          ),
        );
        if (client != null) {
          yield* client.watch(remoteCanvasSnapshot, {
            'workId': target.work.workId,
            'canvasId': target.canvasId,
          });
          return;
        }
      }
      final queries = await ref.watch(
        productionCanvasQueriesProvider(target.work).future,
      );
      yield* queries.watchSnapshot(target);
    });

/// 一次性定位请求：从对话卡片打开制作画布时选中并平移到指定节点。
typedef ProductionCanvasFocusRequest = ({
  WorkRef work,
  String canvasId,
  String nodeId,
  int seq,
});

class ProductionCanvasFocusNotifier
    extends Notifier<ProductionCanvasFocusRequest?> {
  int _seq = 0;

  @override
  ProductionCanvasFocusRequest? build() => null;

  void request({
    required WorkRef work,
    required String canvasId,
    required String nodeId,
  }) {
    _seq += 1;
    state = (work: work, canvasId: canvasId, nodeId: nodeId, seq: _seq);
  }

  void clear(ProductionCanvasFocusRequest target) {
    if (state == target) {
      state = null;
    }
  }
}

final productionCanvasFocusProvider =
    NotifierProvider<
      ProductionCanvasFocusNotifier,
      ProductionCanvasFocusRequest?
    >(ProductionCanvasFocusNotifier.new);

/// 已绑定内容库的本机会话和画廊沙箱不能按路径反查作品。
extension ProductionCanvasAccess on ProductionCanvasService {
  CanvasRef canvasRef(String id) => (work: localWorkRef(novelId), canvasId: id);

  ProductionCanvasQueries get canvasQueries =>
      LocalProductionCanvasQueries(localWorkRef(novelId), shots);

  ProductionConnectionCommands connectionsFor(
    CanvasRef target,
    WorkingOverlayService overlay, {
    CanvasHistory? history,
  }) => LocalProductionConnectionCommands(
    this,
    target,
    overlay,
    history: history,
  );

  ProductionCanvasCommands commandsFor(String id, {CanvasHistory? history}) =>
      LocalProductionCanvasCommands(this, canvasRef(id), history: history);
}
