// 职责: 为官方 A2UI 节点渲染器提供加载中与不可用的占位组件。
// 关联文件:
//   lib/shared/widgets/a2ui/surface_view.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/a2ui.json
//   assets/translations/zh-CN/a2ui.json
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_spinner.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../theme/theme.dart';

final a2uiNodeFallbacks = A2uiFallbacks(
  pending: (_, _) => const _PendingIndicator(),
  error: (_, _) => const _UnavailableComponent(),
);

/// 节点或界面尚未就绪时的小尺寸占位。
class _PendingIndicator extends StatelessWidget {
  const _PendingIndicator();

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Align(
      alignment: AlignmentDirectional.centerStart,
      widthFactor: 1,
      heightFactor: 1,
      child: Padding(
        padding: const EdgeInsets.all(RevericSpacing.xxs),
        child: SizedBox.square(
          dimension: 16,
          child: RevericSpinner(color: colors.textMuted),
        ),
      ),
    );
  }
}

class _UnavailableComponent extends StatelessWidget {
  const _UnavailableComponent();

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Text(
      context.t(LocaleKeys.a2uiComponentUnavailable),
      style: typo.uiSmall.copyWith(color: colors.error),
    );
  }
}
