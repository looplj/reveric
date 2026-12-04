// 职责: 每秒更新生成中的已用时间，并为历史提供相同的耗时文案格式。
// 关联文件:
//   lib/desktop/features/production/task_status.dart
//   lib/desktop/features/production/history.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/performance.md
import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/theme/theme.dart';

String productionElapsedLabel(BuildContext context, Duration elapsed) {
  final duration = elapsed.isNegative ? Duration.zero : elapsed;
  return context.t(
    LocaleKeys.productionGenerationElapsed,
    namedArgs: {
      'hours': '${duration.inHours}',
      'minutes': '${duration.inMinutes % Duration.minutesPerHour}',
      'seconds': '${duration.inSeconds % Duration.secondsPerMinute}',
    },
  );
}

class ProductionElapsedTime extends HookWidget {
  const ProductionElapsedTime({super.key, required this.startedAt});

  final DateTime startedAt;

  @override
  Widget build(BuildContext context) {
    final now = useState(DateTime.now());
    useEffect(() {
      final timer = Timer.periodic(const Duration(seconds: 1), (_) {
        now.value = DateTime.now();
      });
      return timer.cancel;
    }, [now]);

    return Text(
      productionElapsedLabel(context, now.value.difference(startedAt)),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: RevericTheme.typographyOf(context).uiTiny.copyWith(
        color: RevericTheme.colorsOf(context).textSecondary,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}
