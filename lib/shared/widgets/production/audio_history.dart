// 职责: 节点工具条「结果」弹层的音频版：列出每次生成的状态与结果，可切换采用、重试或取消。
// 关联文件:
//   lib/shared/providers/production_audio.dart
//   lib/shared/widgets/production/history.dart
//   lib/shared/widgets/production/node_bar.dart
//   lib/shared/database/daos/generation_task_dao.dart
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
import '../../database/app_database.dart' show GenerationTask;
import '../../database/daos/generation_task_dao.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../providers/production_audio.dart';
import '../../services/production/canvas_service.dart';
import '../../services/production/audio_generation.dart';
import '../../services/production/inputs.dart';
import 'history.dart';
import 'result_retry_button.dart';
import 'support.dart';

class ProductionAudioHistory extends HookConsumerWidget {
  const ProductionAudioHistory({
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
    final jobs = ref.watch(audioTaskServiceProvider);
    final runs = useStream(
      useMemoized(() => service.audioQueries.watchSource(node.clipId!), [
        service,
        node.clipId,
      ]),
      preserveState: false,
    );
    final selected = useProductionAdopted(service, node.clipId!);
    final list = runs.data ?? const <GenerationTask>[];
    return ProductionResultsShell(
      count: list.length,
      image: false,
      failed: runs.hasError,
      picked:
          list.any(
            (r) => canAdoptProductionTask(r) && r.resultAssetId == selected,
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
              final result = run.resultAssetId;
              final inUse = canAdoptProductionTask(run) && result == selected;
              final failed = [
                'failed',
                'cancelled',
                'action_required',
              ].contains(run.status.name);
              final pendingPrediction =
                  run.providerTaskId != null &&
                  run.outputUrl == null &&
                  run.outputHash == null;
              return ProductionResultRow(
                service: service,
                task: run,
                failed: failed,
                run: list.length - i,
                status: run.status.name == 'action_required'
                    ? (pendingPrediction
                          ? 'result_fetch_failed'
                          : LocaleKeys.productionResultSaveFailed)
                    : run.status.name,
                tone: failed
                    ? ProductionResultTone.error
                    : run.status.name == 'completed'
                    ? ProductionResultTone.done
                    : ProductionResultTone.running,
                meta: [
                  productionResultTime(run.createdAt),
                  run.modelId,
                ].join(' · '),
                error:
                    {
                      'interrupted',
                      'audio_submission_unknown',
                    }.contains(run.errorCode)
                    ? context.t(LocaleKeys.productionAudioInterrupted)
                    : run.errorCode == 'audio_output_unavailable'
                    ? context.t(LocaleKeys.productionAudioOutputUnavailable)
                    : run.errorMessage,
                inUse: inUse,
                actions: [
                  if (canAdoptProductionTask(run) && !inUse)
                    RevericButton.secondary(
                      label: context.t(LocaleKeys.productionResultsSwitch),
                      size: RevericButtonSize.compact,
                      onPressed: () => productionRun(context, () async {
                        await service
                            .audioCommands(jobs)
                            .adopt(service.inputTarget(node), run.id);
                        onAdopted();
                      }),
                    ),
                  if (run.status.name == 'action_required')
                    ProductionResultRetryButton(
                      label: context.t(
                        pendingPrediction
                            ? LocaleKeys.productionRetryFetch
                            : LocaleKeys.productionRetrySave,
                      ),
                      onRetry: () => productionRun(
                        context,
                        () => service
                            .audioCommands(jobs)
                            .retrySaveOutput(node.clipId!, run.id),
                      ),
                    ),
                  if (GenerationTaskDao.canRequestCancellation(run))
                    RevericButton.text(
                      label: context.t(LocaleKeys.commonCancel),
                      size: RevericButtonSize.compact,
                      onPressed: () => productionRun(
                        context,
                        () => service
                            .audioCommands(jobs)
                            .cancel(node.clipId!, run.id),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }
}
