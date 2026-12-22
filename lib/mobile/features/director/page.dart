// 职责: 在移动端全屏承载作品的 3D 导演台并注入触屏导出界面。
// 关联文件:
//   lib/mobile/features/production/workspace_page.dart
//   lib/shared/widgets/screenplay/director_host.dart
//   lib/shared/components/landscape_scope.dart
//   lib/mobile/widgets/sheet.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../shared/components/landscape_scope.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/screenplay/director_export.dart';
import '../../../shared/widgets/screenplay/director_host.dart';
import '../../../shared/models/work_ref.dart';
import '../../widgets/sheet.dart';
import 'export.dart';

class MobileDirectorPage extends StatelessWidget {
  const MobileDirectorPage({
    super.key,
    required this.canvas,
    required this.stagingId,
  });

  final ScreenplayDirectorCanvas canvas;
  final String stagingId;

  @override
  Widget build(BuildContext context) {
    return LandscapeScope(
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        backgroundColor: RevericTheme.colorsOf(context).canvas,
        body: SafeArea(
          top: false,
          child: ScreenplayDirectorHost(
            target: (
              work: localWorkRef(canvas.service.novelId),
              stagingId: stagingId,
            ),
            canvas: canvas,
            exportPresentation: const MobileDirectorExport(),
            onClose: () => Navigator.of(context).pop(),
            presentPanel: showMobileDirectorPanel,
          ),
        ),
      ),
    );
  }
}

void showMobileDirectorPanel(
  BuildContext context,
  String title,
  WidgetBuilder builder,
) {
  unawaited(
    showMobileSheet<void>(
      context: context,
      builder: (sheet) => MobileSheetScaffold(
        header: MobileSheetHeader.closable(
          title: title,
          onClose: () => Navigator.of(sheet).maybePop(),
        ),
        expand: true,
        child: Builder(builder: builder),
      ),
    ),
  );
}
