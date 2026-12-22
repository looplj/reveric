// 职责: 显示文本提示词输入的两行摘要，仅提供排序与断开操作。
// 关联文件:
//   lib/shared/widgets/production/input_preview.dart
//   lib/shared/services/production/canvas_service.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
import 'history_region.dart';
import '../../models/work_ref.dart';
import 'platform_adapter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import '../../components/reveric_context_menu.dart';
import '../../database/novel_content_database.dart' show CanvasNode;
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../services/production/canvas_service.dart';
import '../../theme/theme.dart';

class ProductionTextInputTile extends HookWidget {
  const ProductionTextInputTile({
    super.key,
    required this.service,
    required this.input,
    this.canvasId,
    required this.onMove,
    required this.onRemove,
    this.readOnly = false,
    this.onPreview,
  });
  final ProductionCanvasService service;
  final ProductionInput input;
  final String? canvasId;
  final ValueChanged<int>? onMove;
  final VoidCallback? onRemove;
  final bool readOnly;
  final ValueChanged<CanvasNode>? onPreview;
  @override
  Widget build(BuildContext context) {
    final queries = ProductionHistoryScope.queriesFor(context, service);
    final node = useStream(
      useMemoized(
        () => queries.watchText(localWorkRef(service.novelId), input.refId),
        [queries, service, input.refId],
      ),
      preserveState: false,
    );
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final data = canvasId == null || node.data?.canvasId == canvasId
        ? node.data
        : null;
    return Tooltip(
      message: data?.title ?? input.refId,
      child: Material(
        color: colors.surfaceDim,
        borderRadius: BorderRadius.circular(RevericRadius.xl),
        child: InkWell(
          borderRadius: BorderRadius.circular(RevericRadius.xl),
          onTap: readOnly
              ? (data == null || onPreview == null
                    ? null
                    : () => onPreview!(data))
              : () {
                  final box = context.findRenderObject()! as RenderBox;
                  showProductionMenu(
                    context: context,
                    position: box.localToGlobal(Offset.zero),
                    entries: [
                      RevericMenuItem(
                        icon: RevericIcons.arrow_upward_rounded,
                        label: context.t(LocaleKeys.storyboardUp),
                        enabled: onMove != null,
                        onTap: () => onMove?.call(-1),
                      ),
                      RevericMenuItem(
                        icon: RevericIcons.arrow_downward_rounded,
                        label: context.t(LocaleKeys.storyboardDown),
                        enabled: onMove != null,
                        onTap: () => onMove?.call(1),
                      ),
                      if (onRemove != null)
                        RevericMenuItem(
                          icon: RevericIcons.link_off,
                          label: context.t(LocaleKeys.productionUnlink),
                          onTap: onRemove!,
                        ),
                    ],
                  );
                },
          child: SizedBox(
            width: RevericSizes.productionTextInputWidth,
            height: RevericSizes.productionInputTileSize,
            child: Padding(
              padding: const EdgeInsets.all(RevericSpacing.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.t(LocaleKeys.productionText),
                    style: typo.uiTiny.copyWith(color: colors.textMuted),
                  ),
                  Expanded(
                    child: Text(
                      node.hasError ||
                              node.connectionState == ConnectionState.active &&
                                  node.data == null
                          ? context.t(
                              LocaleKeys.productionGenerateReferenceMissing,
                            )
                          : node.data?.content ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: typo.uiSmall.copyWith(color: colors.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
