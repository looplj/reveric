// 职责: 按当前任务状态控制制作列表卡片的生成按钮。
// 关联文件:
//   lib/desktop/features/production/grid.dart
//   lib/shared/database/daos/generation_task_dao.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_button.dart';
import '../../../shared/database/daos/generation_task_dao.dart';
import '../../../shared/database/novel_content_database.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/services/production/canvas_service.dart';

class ProductionGridGenerateButton extends HookWidget {
  const ProductionGridGenerateButton({
    super.key,
    required this.service,
    required this.clip,
    required this.submitting,
    required this.onPressed,
  });

  final ProductionCanvasService service;
  final ProductionClipRow clip;
  final ValueListenable<Set<String>> submitting;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final active = useStream(
      useMemoized(
        () => service.library.database.generationTaskDao
            .watchSource(
              novelId: service.novelId,
              sourceType: canvasNodeRefTypeProductionClip,
              sourceId: clip.id,
            )
            .map((tasks) => tasks.any(GenerationTaskDao.blocksSource))
            .distinct(),
        [service, clip.id],
      ),
      preserveState: false,
    );
    final preparing = useListenableSelector(
      submitting,
      () => submitting.value.contains(clip.id),
    );
    final blocked = switch (active.data) {
      _ when active.hasError => LocaleKeys.productionFailed,
      null => LocaleKeys.productionGenerateChecking,
      true => LocaleKeys.productionGenerateBusy,
      false when preparing => LocaleKeys.productionGenerateBusy,
      false
          when (clip.providerId?.isEmpty ?? true) ||
              (clip.modelId?.isEmpty ?? true) =>
        LocaleKeys.productionGenerateModelRequired,
      false => null,
    };
    final button = RevericButton.secondary(
      label: context.t(LocaleKeys.productionGenerate),
      size: RevericButtonSize.compact,
      onPressed: blocked == null ? onPressed : null,
    );
    return blocked == null
        ? button
        : Tooltip(message: context.t(blocked), child: button);
  }
}
