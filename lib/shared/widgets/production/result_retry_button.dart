// 职责: 在节点历史中展示单次结果重试的进度，阻止重复点击。
// 关联文件:
//   lib/shared/widgets/production/history.dart
//   lib/shared/widgets/production/image_history.dart
//   lib/shared/widgets/production/audio_history.dart
//   lib/shared/components/reveric_button.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';

class ProductionResultRetryButton extends HookWidget {
  const ProductionResultRetryButton({
    super.key,
    required this.label,
    required this.onRetry,
  });

  final String label;
  final Future<void> Function()? onRetry;

  @override
  Widget build(BuildContext context) {
    final loading = useState(false);
    final retry = onRetry;
    Future<void> run() async {
      if (retry == null || loading.value) {
        return;
      }
      loading.value = true;
      try {
        await retry();
      } finally {
        if (context.mounted) {
          loading.value = false;
        }
      }
    }

    return RevericButton.secondary(
      label: label,
      size: RevericButtonSize.compact,
      loading: loading.value,
      onPressed: retry == null ? null : run,
    );
  }
}
