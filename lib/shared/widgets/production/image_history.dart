// 职责: 节点工具条「结果」弹层的图片版：列出每次生成的状态与结果，可切换采用、重试或取消。
// 关联文件:
//   lib/shared/providers/production_images.dart
//   lib/shared/widgets/production/history.dart
//   lib/shared/widgets/production/node_bar.dart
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
import '../../components/reveric_button.dart';
import '../../database/novel_content_database.dart';
import '../../database/app_database.dart'
    show GenerationTask, GenerationTaskRequest;
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../providers/production_images.dart';
import '../../services/production/canvas_service.dart';
import '../../services/production/inputs.dart';
import '../../services/production/image_generation.dart';
import 'history.dart';
import 'image_candidates.dart';
import 'result_retry_button.dart';
import 'support.dart';

class ProductionImageHistory extends HookConsumerWidget {
  const ProductionImageHistory({
    super.key,
    required this.service,
    required this.node,
    required this.path,
    required this.onUpload,
    required this.onPick,
    required this.onAdopted,
  });
  final ProductionCanvasService service;
  final CanvasNode node;
  final String path;
  final VoidCallback onUpload;
  final VoidCallback onPick;
  final VoidCallback onAdopted;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final commands = service.imageGenerationCommands(
      ref.watch(imageTaskServiceProvider),
    );
    final runs = useStream(
      useMemoized(
        () => service.imageGenerationQueries.watchSource(node.clipId!),
        [service, node.clipId],
      ),
      preserveState: false,
    );
    final selected = useProductionAdopted(service, node.clipId!);
    final list = runs.data ?? const <GenerationTask>[];
    return ProductionResultsShell(
      count: list.length,
      image: true,
      failed: runs.hasError,
      picked:
          list.any(
            (r) =>
                canAdoptProductionTask(r) &&
                r.resultAssetIds.contains(selected),
          )
          ? null
          : selected,
      service: service,
      onUpload: onUpload,
      onPick: onPick,
      rows: [
        for (var i = 0; i < list.length; i++)
          Builder(
            key: ValueKey(list[i].id),
            builder: (context) {
              final run = list[i];
              final inUse =
                  canAdoptProductionTask(run) &&
                  run.resultAssetIds.contains(selected);
              final failed = [
                'failed',
                'cancelled',
                'action_required',
              ].contains(run.status.name);
              final refetch = run.status.name == 'action_required'
                  ? productionImageRefetch(run.errorCode)
                  : null;
              final row = ProductionResultRow(
                service: service,
                task: run,
                failed: failed,
                run: list.length - i,
                status: refetch != null ? run.errorCode! : run.status.name,
                tone: failed
                    ? ProductionResultTone.error
                    : run.status.name == 'completed'
                    ? ProductionResultTone.done
                    : ProductionResultTone.running,
                meta: [
                  productionResultTime(run.createdAt),
                  run.modelId,
                ].join(' · '),
                error: run.errorCode == 'interrupted'
                    ? context.t(LocaleKeys.productionImageInterrupted)
                    : refetch != null
                    ? context.t(refetch.error)
                    : run.errorMessage,
                inUse: inUse,
                actions: [
                  if (canAdoptProductionTask(run) &&
                      !inUse &&
                      run.resultAssetIds.length == 1)
                    RevericButton.secondary(
                      label: context.t(LocaleKeys.productionResultsSwitch),
                      size: RevericButtonSize.compact,
                      onPressed: () => productionRun(context, () async {
                        await commands.adopt(service.inputTarget(node), run.id);
                        onAdopted();
                      }),
                    ),
                  if (run.status.name == 'action_required')
                    ProductionResultRetryButton(
                      label: context.t(
                        refetch?.action ?? LocaleKeys.commonRetry,
                      ),
                      onRetry: () => productionRun(
                        context,
                        () => commands.retrySaveOutput(node.clipId!, run.id),
                      ),
                    ),
                  if ([
                    'prepared',
                    'running',
                    'saving',
                    'action_required',
                  ].contains(run.status.name))
                    RevericButton.text(
                      label: context.t(LocaleKeys.commonCancel),
                      size: RevericButtonSize.compact,
                      onPressed: () => productionRun(
                        context,
                        () => commands.cancel(node.clipId!, run.id),
                      ),
                    ),
                ],
              );
              if (run.resultAssetIds.length <= 1) {
                return row;
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  row,
                  ProductionImageCandidates(
                    service: service,
                    task: run,
                    selected: selected,
                    onAdopt: (assetId) async {
                      await commands.adopt(
                        service.inputTarget(node),
                        run.id,
                        assetId: assetId,
                      );
                      onAdopted();
                    },
                  ),
                ],
              );
            },
          ),
      ],
    );
  }
}
