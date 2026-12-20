// 职责: 为制片画布接入既有桌面文件面板、弹窗、上下文菜单及提供商设置。
// 关联文件:
//   lib/shared/widgets/production/platform_adapter.dart
//   lib/desktop/features/asset/media_preview.dart
//   lib/desktop/widgets/agent_management/ai_providers_page.dart
//   lib/desktop/widgets/ai/model/mode_model_selector.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:super_clipboard/super_clipboard.dart' as clip;

import '../../../shared/components/reveric_context_menu.dart';
import '../../../shared/components/reveric_dialog.dart';
import '../../../shared/database/app_database.dart' show AssetRow;
import '../../../shared/hooks/use_ai_mode_model_selection.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/services/production/library_service.dart';
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/utils/export_save_location.dart';
import '../../../shared/utils/image_clipboard.dart';
import '../../../shared/widgets/editing/host.dart';
import '../../../shared/widgets/production/platform_adapter.dart';
import '../../../third/flow/vyuh_node_flow.dart' as flow;
import '../../widgets/agent_management/ai_providers_page.dart';
import '../../widgets/ai/model/mode_model_selector.dart';
import '../asset/media_preview.dart';
import '../editing/platform.dart';
import 'drop_orchestrator.dart';
import 'drop_region.dart';

const desktopProductionPlatform = DesktopProductionPlatform();

class DesktopProductionPlatform extends ProductionPlatformAdapter {
  const DesktopProductionPlatform();

  @override
  bool get touch => false;

  @override
  bool get nativeCanvasInput => true;

  @override
  EditingPlatform get editingPlatform => const DesktopEditingPlatform();

  @override
  Widget wrapCanvasInput({
    required ProductionCanvasService service,
    required String canvasId,
    required flow.NodeFlowController<String, String> controller,
    required ValueListenable<double?>? progress,
    required Widget child,
  }) => ProductionDropRegion(
    service: service,
    canvasId: canvasId,
    controller: controller,
    importProgress: progress,
    child: child,
  );

  @override
  Future<void> withClipboardImages({
    required ProductionCanvasService service,
    required String imageName,
    required Future<void> Function(List<Future<AssetRow?> Function()>) use,
  }) async {
    final clipboard = clip.SystemClipboard.instance;
    if (clipboard == null) {
      throw UnsupportedError('Image clipboard is unavailable');
    }
    final data = await clipboard.read();
    final importer = ProductionDropOrchestrator();
    await use([
      for (final item in data.items)
        () => importer.pasteImage(
          reader: item,
          service: service,
          imageName: imageName,
        ),
    ]);
  }

  @override
  Future<void> copyImage(File file, {required String name}) =>
      copyImageToClipboard(file, name: name);

  @override
  Future<T> withPickedMedia<T>({
    required List<String> extensions,
    required Future<T> Function(List<ProductionPickedMedia>) use,
    String? label,
    bool multiple = false,
  }) async {
    final groups = [XTypeGroup(label: label, extensions: extensions)];
    final List<XFile> files;
    if (multiple) {
      files = await openFiles(acceptedTypeGroups: groups);
    } else {
      final file = await openFile(acceptedTypeGroups: groups);
      files = [?file];
    }
    return use([
      for (final file in files) (file: File(file.path), name: file.name),
    ]);
  }

  @override
  Future<bool> deliverFile(
    String path, {
    required String name,
    required String mimeType,
  }) async {
    final location = await getExportSaveLocation(suggestedName: name);
    if (location == null) {
      return false;
    }
    await XFile(path).saveTo(location.path);
    return true;
  }

  @override
  Future<void> openProviderSettings(BuildContext context) =>
      showAiProviderSettingsDialog(context);

  @override
  Widget modelSelector(AiModeModelSelection models) =>
      AiModeModelSelector(models: models);

  @override
  Future<void> previewAsset(
    BuildContext context, {
    required AssetRef asset,
    required WorkRef work,
    AddVideoFrameToChat? onAddFrameToChat,
  }) async {
    final container = ProviderScope.containerOf(context, listen: false);
    // 对话框挂在根 Navigator，显式保留打开它的画廊沙箱或作品来源。
    await showDialog<void>(
      context: context,
      builder: (_) => UncontrolledProviderScope(
        container: container,
        child: AssetPreviewDialog(
          asset: asset,
          work: work,
          autoplayVideo: true,
          onAddFrameToChat: onAddFrameToChat,
        ),
      ),
    );
  }

  @override
  Future<void> previewMedia(
    BuildContext context, {
    required String path,
    required String type,
    required String name,
    required MediaPathResolver resolver,
    AddVideoFrameToChat? onAddFrameToChat,
    bool autoplay = false,
    bool temporary = false,
  }) => showDialog<void>(
    context: context,
    builder: (_) => MediaPreviewDialog.file(
      path: path,
      type: type,
      name: name,
      autoplay: autoplay,
      temporary: temporary,
      pathResolver: resolver,
      onAddFrameToChat: onAddFrameToChat,
    ),
  );

  @override
  Future<T?> showPanel<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    bool wide = false,
    bool barrierDismissible = true,
    bool useRootNavigator = true,
  }) => showRevericDialog<T>(
    context: context,
    builder: scopePanel(builder),
    barrierDismissible: barrierDismissible,
    useRootNavigator: useRootNavigator,
  );

  @override
  Future<void> showMenu({
    required BuildContext context,
    required Offset position,
    required List<RevericMenuEntry> entries,
    double minWidth = 180,
    double maxWidth = 300,
    Alignment anchor = Alignment.topLeft,
    ValueChanged<Route<void>>? onRouteCreated,
  }) => showRevericContextMenu(
    context: context,
    position: position,
    entries: entries,
    minWidth: minWidth,
    maxWidth: maxWidth,
    anchor: anchor,
    onRouteCreated: onRouteCreated,
  );
}
