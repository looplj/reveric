// 职责: 在触屏画布同一行排布宿主标题、作品设置和剧集分镜切换，给长标题和风格名分配剩余宽度。
// 关联文件:
//   lib/shared/widgets/production/region.dart
//   lib/shared/widgets/production/work_settings.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/icons.md

import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_icon_button.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../services/production/canvas_service.dart';
import '../../theme/theme.dart';
import '../canvas/glass.dart';
import 'work_settings.dart';

class ProductionTouchToolbar extends StatelessWidget {
  const ProductionTouchToolbar({
    super.key,
    required this.leading,
    required this.service,
    required this.storyboard,
    required this.showSwitch,
    required this.onSwitch,
  });

  final Widget? leading;
  final ProductionCanvasService service;
  final bool storyboard;
  final bool showSwitch;
  final VoidCallback? onSwitch;

  @override
  Widget build(BuildContext context) {
    final icon = storyboard ? RevericIcons.flow_arrow : RevericIcons.film_slate;
    final label = context.t(
      storyboard ? LocaleKeys.productionCanvas : LocaleKeys.storyboardBoard,
    );
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        spacing: RevericSpacing.sm,
        children: [
          Expanded(
            child: Align(alignment: Alignment.centerLeft, child: leading),
          ),
          Flexible(
            child: Align(
              alignment: Alignment.centerRight,
              child: CanvasGlass(
                child: ProductionWorkSettings(service: service),
              ),
            ),
          ),
          if (showSwitch)
            CanvasGlass(
              child: constraints.maxWidth < 600
                  ? RevericIconButton(
                      icon: icon,
                      tooltip: label,
                      onPressed: onSwitch,
                    )
                  : RevericButton.text(
                      icon: icon,
                      label: label,
                      onPressed: onSwitch,
                    ),
            ),
        ],
      ),
    );
  }
}
