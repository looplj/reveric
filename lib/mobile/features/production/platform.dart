// 职责: 为制片画布接入移动文件选择、系统分享和自适应弹层。
// 关联文件:
//   lib/shared/widgets/production/platform_adapter.dart
//   lib/mobile/widgets/sheet.dart
//   lib/mobile/widgets/production_media_preview.dart
//   lib/mobile/services/production_media_import.dart
//   lib/mobile/services/share_production_media.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/file-access.md

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../shared/components/reveric_context_menu.dart';
import '../../../shared/hooks/use_ai_mode_model_selection.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/services/production/library_service.dart';
import '../../../shared/services/production/media_file.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/production/platform_adapter.dart';
import '../../../shared/widgets/editing/host.dart';
import '../editing/host.dart';
import '../../pages/ai_providers_settings_page.dart';
import '../../services/production_media_import.dart';
import '../../services/share_production_media.dart';
import '../../widgets/model_selector.dart';
import '../../widgets/production_media_preview.dart';
import '../../widgets/sheet.dart';

class MobileProductionPlatformAdapter extends ProductionPlatformAdapter {
  const MobileProductionPlatformAdapter();

  @override
  bool get touch => true;

  @override
  bool get nativeCanvasInput => false;

  @override
  EditingPlatform get editingPlatform => const MobileEditingPlatform();

  @override
  Future<T> withPickedMedia<T>({
    required List<String> extensions,
    required Future<T> Function(List<ProductionPickedMedia>) use,
    String? label,
    bool multiple = false,
  }) => withMobileProductionMedia(
    extensions: extensions,
    use: use,
    label: label,
    multiple: multiple,
  );

  @override
  Future<bool> deliverFile(
    String path, {
    required String name,
    required String mimeType,
  }) async {
    final staging = await (await getTemporaryDirectory()).createTemp(
      'reveric_production_share_',
    );
    try {
      final sanitized = mobileProductionShareName(name);
      final file = await File(path).copy(p.join(staging.path, sanitized));
      final result = await shareMobileProductionMedia(
        file.path,
        name: sanitized,
        mimeType: mimeType,
      );
      return result.status == ShareResultStatus.success;
    } finally {
      await staging.delete(recursive: true);
    }
  }

  @override
  Future<void> openProviderSettings(BuildContext context) =>
      openMobileAiProvidersSettingsPage(context);

  @override
  Widget modelSelector(AiModeModelSelection models) => Builder(
    builder: (context) => MobileModelSelector.pill(
      models: models.availableModels,
      selectedId: models.displayed?.id,
      selectedEffort: models.selectedEffort,
      onSelectModel: models.select,
      onSelectEffort: models.selectWithEffort,
      onEmpty: () => openProviderSettings(context),
    ),
  );

  @override
  Future<void> previewAsset(
    BuildContext context, {
    required AssetRef asset,
    required WorkRef work,
    AddVideoFrameToChat? onAddFrameToChat,
  }) async {
    final container = ProviderScope.containerOf(context, listen: false);
    final route = MaterialPageRoute<void>(
      builder: (_) => UncontrolledProviderScope(
        container: container,
        child: MobileAssetPreviewPage(asset: asset, work: work),
      ),
    );
    await Navigator.of(context).push(route);
    await route.completed;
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
  }) async {
    final absolute = temporary ? path : resolver.resolvePath(path);
    final format = productionMediaFormat(path);
    final route = MaterialPageRoute<void>(
      builder: (_) => MobileProductionMediaPage(
        source: (
          path: absolute,
          type: type,
          startAt: Duration.zero,
          origin: temporary ? PreviewOrigin.temporary : PreviewOrigin.file,
        ),
        autoplay: autoplay,
        shareFile: format == null || temporary
            ? null
            : (name: name, mimeType: format.$2),
      ),
    );
    await Navigator.of(context).push(route);
    await route.completed;
  }

  @override
  Future<T?> showPanel<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    bool wide = false,
    bool barrierDismissible = true,
    bool useRootNavigator = true,
  }) => showMobileSheet<T>(
    context: context,
    builder: scopePanel(builder),
    wide: wide,
    isDismissible: barrierDismissible,
    enableDrag: barrierDismissible,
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
  }) => showMobileSheet<void>(
    context: context,
    showDragHandle: true,
    builder: scopePanel(
      (sheet) => ListView(
        shrinkWrap: true,
        children: [
          for (final entry in entries)
            switch (entry) {
              RevericMenuDivider() => const Divider(),
              RevericMenuItem() => ListTile(
                leading:
                    entry.leading ??
                    (entry.icon == null
                        ? null
                        : RevericIcon(entry.icon!, color: entry.iconColor)),
                title: Text(
                  entry.label,
                  style: TextStyle(color: entry.labelColor),
                ),
                subtitle: entry.description == null
                    ? null
                    : Text(entry.description!),
                trailing: entry.trailing,
                enabled: entry.enabled && entry.onTap != null,
                onTap: !entry.enabled || entry.onTap == null
                    ? null
                    : () {
                        Navigator.of(sheet).pop();
                        entry.onTap!();
                      },
              ),
            },
        ],
      ),
    ),
  );
}
