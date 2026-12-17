// 职责: 在切镜预览与主画面播放时同步显示当前镜头的对白。
// 关联文件:
//   lib/shared/widgets/director/camera_preview.dart
//   lib/shared/widgets/director/stage.dart
//   lib/shared/services/director/session.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
import 'package:material_ui/material_ui.dart';

import '../../services/director/session.dart';
import '../../theme/theme.dart';

class DirectorCaption extends StatelessWidget {
  const DirectorCaption({
    super.key,
    required this.session,
    this.compact = false,
  });
  final DirectorSession session;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: Listenable.merge([session.frame, session.history]),
        builder: (context, _) {
          final caption = session.history.document.captionAt(
            session.frame.value,
          );
          if (caption == null) {
            return const SizedBox.shrink();
          }
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh.withValues(alpha: 0.92),
                  border: Border.all(color: colors.borderSubtle),
                  borderRadius: BorderRadius.circular(
                    compact ? RevericRadius.small : RevericRadius.medium,
                  ),
                ),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: compact ? RevericSpacing.xs : RevericSpacing.md,
                    vertical: RevericSpacing.xs,
                  ),
                  child: Text(
                    caption,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: (compact ? typo.uiTiny : typo.ui).copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
