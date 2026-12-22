// 职责: 保存图片草稿后直接提交生成，并管理圆形生成 / 取消键的状态。
// 关联文件:
//   lib/shared/providers/production_images.dart
//   lib/shared/services/production/image_generation.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../services/production/image_service.dart';
import '../../services/production/inputs.dart';
import '../../services/storyboard/service.dart';
import '../../database/novel_content_database.dart';
import '../../database/daos/generation_task_dao.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../providers/production_images.dart';
import '../../services/production/canvas_service.dart';
import '../../services/production/image_generation.dart';
import '../../theme/theme.dart';
import 'popover.dart';
import 'support.dart';

Future<void> submitProductionImage(
  BuildContext context,
  ProductionCanvasService service,
  ImageTaskService jobs,
  CanvasNode node,
) async {
  final preview = await service.imageGenerationQueries.preview(node.id);
  if (!context.mounted) {
    return;
  }
  if (preview.target != service.inputTarget(node)) {
    throw const StoryboardException('source_missing');
  }
  await service.imageGenerationCommands(jobs).submit(preview);
}

class ProductionImageSubmit extends HookConsumerWidget {
  const ProductionImageSubmit({
    super.key,
    required this.service,
    required this.node,
    required this.path,
    required this.save,
    required this.blockedReason,
  });
  final ProductionCanvasService service;
  final CanvasNode node;
  final String path;
  final Future<bool> Function() save;
  final String? blockedReason;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(imageTaskServiceProvider);
    final runs = useStream(
      useMemoized(
        () => service.imageGenerationQueries.watchSource(node.clipId!),
        [service, node.clipId],
      ),
      preserveState: false,
    );
    final active = runs.data?.where(GenerationTaskDao.blocksSource).firstOrNull;
    final preparing = useState(false);
    if (active != null) {
      return ProductionSendButton(
        icon: RevericIcons.stop_rounded,
        tooltip: context.t(LocaleKeys.commonCancel),
        onPressed: () => productionRun(
          context,
          () => service
              .imageGenerationCommands(jobs)
              .cancel(node.clipId!, active.id),
        ),
      );
    }
    final blocked = preparing.value
        ? context.t(LocaleKeys.productionGenerateBusy)
        : !runs.hasData
        ? context.t(
            runs.hasError
                ? LocaleKeys.productionFailed
                : LocaleKeys.productionGenerateChecking,
          )
        : blockedReason;
    return ProductionSendButton(
      icon: runs.data?.isNotEmpty ?? false
          ? RevericIcons.arrow_clockwise
          : RevericIcons.arrow_upward_rounded,
      tooltip: blocked ?? context.t(LocaleKeys.productionGenerate),
      onPressed: blocked != null
          ? null
          : () => productionRun(context, () async {
              preparing.value = true;
              try {
                if (!await save() || !context.mounted) {
                  return;
                }
                await submitProductionImage(context, service, jobs, node);
              } finally {
                if (context.mounted) {
                  preparing.value = false;
                }
              }
            }),
    );
  }
}
