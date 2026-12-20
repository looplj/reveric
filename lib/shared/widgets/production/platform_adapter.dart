// 职责: 为共享制片画布定义平台文件、媒体预览、模型选择以及弹层接缝。
// 关联文件:
//   lib/shared/hooks/use_ai_mode_model_selection.dart
//   lib/shared/services/production/library_service.dart
//   lib/shared/components/reveric_context_menu.dart

import 'dart:io';

import 'package:cross_file/cross_file.dart';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import '../../components/reveric_context_menu.dart';
import '../../components/reveric_dialog.dart';
import '../../database/app_database.dart' show AssetRow;
import '../../hooks/use_ai_mode_model_selection.dart';
import '../../models/work_ref.dart';
import '../../services/production/library_service.dart';
import '../../services/production/canvas_service.dart';
import '../../../third/flow/vyuh_node_flow.dart' as flow;
import '../editing/host.dart';

typedef AddVideoFrameToChat =
    Future<void> Function(String caption, XFile image);

typedef ProductionPickedMedia = ({File file, String name});

abstract class ProductionPlatformAdapter {
  const ProductionPlatformAdapter();

  static ProductionPlatformAdapter? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ProductionPlatformScope>()
      ?.adapter;

  static ProductionPlatformAdapter of(BuildContext context) =>
      maybeOf(context) ??
      (throw StateError('ProductionPlatformScope is required'));

  bool get touch;
  bool get nativeCanvasInput;
  EditingPlatform get editingPlatform;

  Widget wrapCanvasInput({
    required ProductionCanvasService service,
    required String canvasId,
    required flow.NodeFlowController<String, String> controller,
    required ValueListenable<double?>? progress,
    required Widget child,
  }) => child;

  Future<void> withClipboardImages({
    required ProductionCanvasService service,
    required String imageName,
    required Future<void> Function(List<Future<AssetRow?> Function()>) use,
  }) async => throw UnsupportedError('Native image clipboard is unavailable');

  Future<void> copyImage(File file, {required String name}) async =>
      throw UnsupportedError('Native image clipboard is unavailable');

  /// 选择器的临时副本仅在 [use] 回调内有效。
  Future<T> withPickedMedia<T>({
    required List<String> extensions,
    required Future<T> Function(List<ProductionPickedMedia>) use,
    String? label,
    bool multiple = false,
  });

  Future<bool> deliverFile(
    String path, {
    required String name,
    required String mimeType,
  });

  Future<void> openProviderSettings(BuildContext context);

  Widget modelSelector(AiModeModelSelection models);

  Future<void> previewAsset(
    BuildContext context, {
    required AssetRef asset,
    required WorkRef work,
    AddVideoFrameToChat? onAddFrameToChat,
  });

  /// 仅用于尚未登记为资产的媒体（例如剪辑渲染的临时文件）。
  Future<void> previewMedia(
    BuildContext context, {
    required String path,
    required String type,
    required String name,
    required MediaPathResolver resolver,
    AddVideoFrameToChat? onAddFrameToChat,
    bool autoplay = false,
    bool temporary = false,
  });

  Future<T?> showPanel<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    bool wide = false,
    bool barrierDismissible = true,
    bool useRootNavigator = true,
  });

  Future<void> showMenu({
    required BuildContext context,
    required Offset position,
    required List<RevericMenuEntry> entries,
    double minWidth = 180,
    double maxWidth = 300,
    Alignment anchor = Alignment.topLeft,
    ValueChanged<Route<void>>? onRouteCreated,
  });

  WidgetBuilder scopePanel(WidgetBuilder builder) =>
      (_) => ProductionPlatformScope(
        adapter: this,
        child: Builder(builder: builder),
      );
}

ProductionPlatformAdapter productionPlatform(BuildContext context) =>
    ProductionPlatformAdapter.of(context);

Future<T?> showProductionPanel<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool wide = false,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
}) {
  final adapter = ProductionPlatformAdapter.maybeOf(context);
  return adapter == null
      ? showRevericDialog<T>(
          context: context,
          builder: builder,
          barrierDismissible: barrierDismissible,
          useRootNavigator: useRootNavigator,
        )
      : adapter.showPanel<T>(
          context,
          builder: builder,
          wide: wide,
          barrierDismissible: barrierDismissible,
          useRootNavigator: useRootNavigator,
        );
}

Future<void> showProductionMenu({
  required BuildContext context,
  required Offset position,
  required List<RevericMenuEntry> entries,
  double minWidth = 180,
  double maxWidth = 300,
  Alignment anchor = Alignment.topLeft,
  ValueChanged<Route<void>>? onRouteCreated,
}) {
  final adapter = ProductionPlatformAdapter.maybeOf(context);
  final showMenu = adapter?.showMenu ?? showRevericContextMenu;
  return showMenu(
    context: context,
    position: position,
    entries: entries,
    minWidth: minWidth,
    maxWidth: maxWidth,
    anchor: anchor,
    onRouteCreated: onRouteCreated,
  );
}

class ProductionPlatformScope extends InheritedWidget {
  const ProductionPlatformScope({
    super.key,
    required this.adapter,
    required super.child,
  });

  final ProductionPlatformAdapter adapter;

  @override
  bool updateShouldNotify(ProductionPlatformScope oldWidget) =>
      oldWidget.adapter != adapter;
}
