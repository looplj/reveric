// 职责: 定义剪辑工作区宿主接口并提供作品持久化宿主与画廊只读沙箱宿主实现。
// 关联文件:
//   lib/shared/widgets/editing/region.dart
//   lib/shared/services/editing/service.dart
//   lib/shared/services/editing/session.dart
//   lib/shared/services/editing/sessions.dart
//   lib/shared/services/production/canvas_service.dart
// 遵循的 Rules:
//   .agents/rules/error-handling.md

import '../../providers/storyboard.dart';
import 'dart:io';

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter/widgets.dart';

import '../../services/production/asset_queries.dart';
import '../../providers/production_media.dart';
import '../../models/work_ref.dart';
import '../../database/app_database.dart' show AssetRow;
import '../../database/novel_content_database.dart'
    show
        canvasKindProduction,
        canvasNodeRefTypeEditing,
        canvasNodeTypeEditing,
        notDeletedSentinel;
import '../../services/editing/render_service.dart';
import '../../services/editing/service.dart';
import '../../services/editing/session.dart';
import '../../services/editing/sessions.dart';
import '../../services/production/canvas_service.dart';
import '../../services/production/ffmpeg_runner.dart';
import '../../services/screenplay_queries.dart';

typedef EditingSpec = ({String? ratio, String? resolution});
typedef EditingDelivery = ({String? path});
typedef EditingDeliver =
    Future<EditingDelivery?> Function(
      BuildContext context,
      File file,
      String name,
      String? srt,
    );
typedef EditingPanelPresenter =
    Future<void> Function(
      BuildContext context,
      Listenable listenable,
      ({String title, Widget body}) Function(BuildContext context) builder,
    );

/// 系统文件交互和工作区外壳由平台提供。
abstract class EditingPlatform {
  const EditingPlatform();

  Future<AssetRow?> pickImportMedia(
    EditingService projects,
    MediaCancellation cancellation,
  );

  /// 交付成功返回结果，用户关闭系统面板时返回 null。
  Future<EditingDelivery?> deliverExport(
    BuildContext context,
    File file,
    String name,
    String? srt,
  );

  Widget toolbar({
    required Widget leading,
    required List<Widget> trailing,
    required double leadingInset,
    required double trailingInset,
    required double? barHeight,
  });

  Future<void> presentExport(BuildContext context, WidgetBuilder body);

  EditingPanelPresenter? get presentPanel => null;
}

/// 剪辑工作区宿主接口：隔离作品持久化/全局 Provider 与画廊只读沙箱两类运行环境。
abstract class EditingWorkspaceHost {
  EditingPlatform get platform;
  bool get readOnly;

  /// 若需向工作区面包屑上报当前子页，返回内容库路径；独立页面（如画廊）返回 null。
  String? get subpageDatabasePath;

  /// 仅可写作品模式使用（导入采用片段、素材面板、导出命名）。
  String? get novelId;
  String? get databasePath;
  String? get episodeId;

  EditingService get projects;
  EditingRenderService get renderer;

  Future<AssetRow?> pickImportMedia(MediaCancellation cancellation) async {
    if (readOnly) {
      throw StateError('The editing workspace is read-only.');
    }
    return platform.pickImportMedia(projects, cancellation);
  }

  Future<EditingDelivery?> deliverExport(
    BuildContext context,
    File file,
    String name,
    String? srt,
  ) async {
    if (readOnly) {
      throw StateError('The editing workspace is read-only.');
    }
    return platform.deliverExport(context, file, name, srt);
  }

  EditingSession acquireSession(String editingId);
  void releaseSession(EditingSession session);

  /// 打开剪辑前的访问校验。
  Future<void> verifyAccess(String editingId);

  /// 源资产流（随资产变更刷新片段名称与路径）。
  Stream<List<AssetRow>> watchSources();

  /// 画面规格流（比例与分辨率）。
  Stream<EditingSpec?> watchSpec();

  /// 释放宿主自建的本地资源。
  Future<void> dispose();
}

/// 作品/剧本/画布工作区的可写剪辑宿主，包装现有 Riverpod 提供的持久化服务与会话缓存。
class WorkEditingHost extends EditingWorkspaceHost {
  WorkEditingHost({
    required this.platform,
    required this.novelId,
    required this.databasePath,
    required this.episodeId,
    required this.projects,
    required this.renderer,
    required this.sessions,
    required this.sources,
    required this.screenplay,
  });

  @override
  final EditingPlatform platform;
  final EditingSessions sessions;
  final LocalWorkAssets sources;
  final Future<ScreenplayQueries> screenplay;

  @override
  bool get readOnly => false;

  @override
  String? get subpageDatabasePath => databasePath;

  @override
  final String novelId;

  @override
  final String databasePath;

  @override
  final String? episodeId;

  @override
  final EditingService projects;

  @override
  final EditingRenderService renderer;

  @override
  EditingSession acquireSession(String editingId) =>
      sessions.get(projects, editingId);

  @override
  void releaseSession(EditingSession session) => sessions.prune();

  @override
  Future<void> verifyAccess(String editingId) async {
    if (episodeId == null) {
      await projects.canvasForEditing(editingId);
    }
  }

  @override
  Stream<List<AssetRow>> watchSources() => sources.watchAll();

  @override
  Stream<EditingSpec?> watchSpec() async* {
    final queries = await screenplay;
    yield* queries
        .watchRoot(localWorkRef(novelId))
        .map(
          (row) => row == null
              ? null
              : (ratio: row.ratio, resolution: row.resolution),
        );
  }

  @override
  Future<void> dispose() async {}
}

/// 画廊只读沙箱剪辑宿主：直接消费解包缓存的 `ProductionCanvasService`，退出即释放、不写库。
class GalleryEditingHost extends EditingWorkspaceHost {
  GalleryEditingHost(
    this.canvas, {
    required this.platform,
    EditingService? projects,
    this._renderer,
  }) : projects =
           projects ??
           EditingService(canvas.db, canvas.library, novelId: canvas.novelId);

  @override
  final EditingPlatform platform;
  final ProductionCanvasService canvas;

  @override
  bool get readOnly => true;

  @override
  String? get subpageDatabasePath => null;

  @override
  String? get novelId => null;

  @override
  String? get databasePath => null;

  @override
  String? get episodeId => null;

  @override
  final EditingService projects;

  EditingRenderService? _renderer;

  @override
  EditingRenderService get renderer =>
      _renderer ??= EditingRenderService(projects, FfmpegRunner());

  @override
  EditingSession acquireSession(String editingId) =>
      EditingSession(projects, editingId, readOnly: true);

  @override
  void releaseSession(EditingSession session) => session.dispose();

  @override
  Future<void> verifyAccess(String editingId) async {
    await projects.read(editingId);
    final node =
        await (canvas.db.select(canvas.db.canvasNodes)..where(
              (t) =>
                  t.type.equals(canvasNodeTypeEditing) &
                  t.refType.equals(canvasNodeRefTypeEditing) &
                  t.refId.equals(editingId) &
                  t.deletedAt.equals(notDeletedSentinel),
            ))
            .getSingleOrNull();
    final row = node == null
        ? null
        : await canvas.db.canvasDao.getCanvasById(node.canvasId);
    if (row == null || row.kind != canvasKindProduction) {
      throw StateError('Editing canvas node is missing');
    }
  }

  @override
  Stream<List<AssetRow>> watchSources() => canvas.workAssets.watchAll();

  @override
  Stream<EditingSpec?> watchSpec() => canvas.clipQueries
      .watchSettings(canvas.clipWork)
      .map(
        (row) =>
            row == null ? null : (ratio: row.ratio, resolution: row.resolution),
      );

  @override
  Future<void> dispose() async {
    final active = _renderer;
    _renderer = null;
    if (active != null) {
      await active.dispose();
    }
  }
}
