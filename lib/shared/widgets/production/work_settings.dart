// 职责: 在独立画布和剧集制作顶栏统一提供作品默认风格、画幅与分辨率。
// 关联文件:
//   lib/shared/widgets/production/style_button.dart
//   lib/shared/widgets/production/spec_panel.dart
//   lib/shared/widgets/production/region.dart
//   lib/desktop/features/production/canvas_work_header.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'package:material_ui/material_ui.dart';

import '../../providers/storyboard.dart';
import '../../services/production/canvas_service.dart';
import '../../theme/theme.dart';
import 'platform_adapter.dart';
import 'spec_panel.dart';
import 'style_button.dart';

class ProductionWorkSettings extends StatelessWidget {
  const ProductionWorkSettings({super.key, required this.service});

  final ProductionCanvasService service;

  @override
  Widget build(BuildContext context) {
    final touch = ProductionPlatformAdapter.maybeOf(context)?.touch == true;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 风格名可以省略，比例和分辨率要同时可读。窄窗口与触屏共用两行规格。
        final compact =
            touch ||
            constraints.maxWidth < MediaQuery.textScalerOf(context).scale(300);
        final dividerMargin = compact ? RevericSpacing.xxs : RevericSpacing.sm;
        final spec = ProductionSpecChip(
          work: service.clipWork,
          compact: compact,
        );
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: ProductionScreenplayStyle(service: service)),
            Container(
              width: RevericSizes.dividerThickness,
              height: RevericSpacing.x2l,
              margin: EdgeInsets.symmetric(horizontal: dividerMargin),
              color: RevericTheme.colorsOf(context).borderSubtle,
            ),
            // 放大文字时给风格按钮保留至少一半可用空间。
            if (touch)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth:
                      (constraints.maxWidth - RevericSizes.dividerThickness) /
                          2 -
                      dividerMargin,
                ),
                child: spec,
              )
            else
              spec,
          ],
        );
      },
    );
  }
}
