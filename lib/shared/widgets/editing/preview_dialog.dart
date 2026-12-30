// 职责: 在画布上只读播放剪辑快照，并允许拖动播放头和截取当前合成帧。
// 关联文件:
//   lib/shared/widgets/production/editing_node.dart
//   lib/shared/widgets/editing/preview.dart
//   lib/shared/widgets/editing/controller.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../components/reveric_icon_button.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../services/editing/render_service.dart';
import '../../theme/theme.dart';
import '../production/platform_adapter.dart';
import 'controller.dart';
import 'preview.dart';

class EditingPreviewDialog extends StatelessWidget {
  const EditingPreviewDialog({
    super.key,
    required this.controller,
    required this.renderer,
    required this.touch,
    this.onAddFrame,
  });
  final EditingController controller;
  final EditingRenderer renderer;
  final bool touch;
  final AddVideoFrameToChat? onAddFrame;

  @override
  Widget build(BuildContext context) {
    final title = controller.session.title;
    final content = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () =>
            controller.togglePlay?.call(),
      },
      child: Focus(
        autofocus: true,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.only(
                left: RevericSpacing.lg,
                right: RevericSpacing.sm,
                top: RevericSpacing.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title.isEmpty
                          ? context.t(LocaleKeys.commonPreview)
                          : title,
                      style: RevericTheme.typographyOf(context).uiSemibold,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  RevericIconButton(
                    icon: RevericIcons.close,
                    tooltip: context.t(LocaleKeys.commonClose),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Expanded(
              child: EditingPreview(
                controller: controller,
                renderer: renderer,
                touch: touch,
                autoplay: true,
                onAddFrame: onAddFrame,
              ),
            ),
            ValueListenableBuilder<int>(
              valueListenable: controller.playhead,
              builder: (_, frame, _) => Slider(
                value: frame.toDouble(),
                max: controller.doc.totalFrames.toDouble(),
                onChanged: (value) => controller.seek(value.round()),
              ),
            ),
          ],
        ),
      ),
    );
    if (touch) {
      return Dialog.fullscreen(child: SafeArea(child: content));
    }
    return Dialog(
      child: SizedBox(
        width: RevericSizes.mediaPreviewMaxWidth,
        height: RevericSizes.mediaPreviewMaxHeight,
        child: content,
      ),
    );
  }
}
