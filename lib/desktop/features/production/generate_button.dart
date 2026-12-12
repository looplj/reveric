// 职责: 视频节点发送键负责生成视频或样片，等待上游结果时允许确认停止等待。
// 关联文件:
//   lib/desktop/features/production/composer.dart
//   lib/desktop/features/production/spec_panel.dart
//   lib/desktop/features/production/popover.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json

import 'package:material_ui/material_ui.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import 'popover.dart';
import 'support.dart';

class ProductionGenerateButton extends StatelessWidget {
  const ProductionGenerateButton({
    super.key,
    required this.onGenerate,
    required this.blocked,
    required this.draft,
    required this.repeat,
    this.onStopWaiting,
  });
  final VoidCallback onGenerate;
  final Future<bool> Function()? onStopWaiting;
  final String? blocked;

  /// 这次提交出样片；样片在「比例 · 分辨率」里选择。
  final bool draft;
  final bool repeat;

  @override
  Widget build(BuildContext context) {
    final stop = onStopWaiting;
    if (stop != null) {
      final label = context.t(LocaleKeys.productionStopWaiting);
      return ProductionSendButton(
        icon: RevericIcons.stop_rounded,
        tooltip: label,
        onPressed: () async {
          final confirmed = await showConfirmDialog(
            context,
            title: context.t(LocaleKeys.productionStopWaitingTitle),
            message: context.t(LocaleKeys.productionStopWaitingMessage),
            confirmLabel: label,
            cancelLabel: context.t(LocaleKeys.productionKeepWaiting),
          );
          if (!confirmed || !context.mounted) {
            return;
          }
          await productionRun(context, () async {
            final stopped = await stop();
            if (!stopped && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(context.t(LocaleKeys.productionWaitEnded)),
                ),
              );
            }
          });
        },
      );
    }
    return ProductionSendButton(
      icon: repeat
          ? RevericIcons.arrow_clockwise
          : RevericIcons.arrow_upward_rounded,
      tooltip:
          blocked ??
          context.t(
            draft
                ? LocaleKeys.productionGenerateDraft
                : LocaleKeys.productionGenerate,
          ),
      onPressed: blocked == null ? onGenerate : null,
    );
  }
}
