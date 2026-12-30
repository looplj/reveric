// 职责: 组织只读剪辑和导演台预览画面、逐帧定位及详情区域。
// 关联文件:
//   lib/mobile/features/director/remote_page.dart
//   lib/mobile/features/editing/remote_page.dart
//   lib/shared/services/remote_access/media.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/landscape_scope.dart';
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/models/editing/document.dart' show editingFps;
import '../../../shared/widgets/editing/support.dart';
import '../../widgets/workspace_header.dart';

class RemotePreviewScaffold extends StatelessWidget {
  const RemotePreviewScaffold({
    super.key,
    required this.title,
    required this.child,
  });
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => LandscapeScope(
    child: Scaffold(
      backgroundColor: RevericTheme.colorsOf(context).canvas,
      body: SafeArea(
        child: Column(
          children: [
            MobileWorkspaceHeader(
              title: title,
              subtitle: context.t(LocaleKeys.commonReadOnly),
              onBack: () => Navigator.of(context).maybePop(),
            ),
            Expanded(child: child),
          ],
        ),
      ),
    ),
  );
}

class RemoteFramePreview extends StatelessWidget {
  const RemoteFramePreview({
    super.key,
    required this.image,
    required this.frame,
    required this.onSeek,
    required this.details,
    this.onPlay,
    this.fps = editingFps,
  });
  final ImageProvider image;
  final int fps;
  final ({int current, int last}) frame;
  final ValueChanged<int> onSeek;
  final Widget details;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return LayoutBuilder(
      builder: (context, size) {
        final wide = size.maxWidth > size.maxHeight;
        return Flex(
          direction: wide ? Axis.horizontal : Axis.vertical,
          children: [
            Expanded(
              flex: wide ? 3 : 1,
              child: Column(
                children: [
                  Expanded(
                    child: ColoredBox(
                      color: editingViewportColor(colors),
                      child: SizedBox.expand(
                        child: InteractiveViewer(
                          key: ValueKey(image),
                          child: Image(
                            image: image,
                            fit: BoxFit.contain,
                            frameBuilder: (context, child, index, sync) =>
                                index == null
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : child,
                            errorBuilder: (_, _, _) => Center(
                              child: SingleChildScrollView(
                                child: RevericPlaceholder.error(
                                  compact: true,
                                  title: context.t(
                                    LocaleKeys.mediaPreviewFailed,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  _Scrubber(
                    frame: frame,
                    fps: fps,
                    onSeek: onSeek,
                    onPlay: onPlay,
                  ),
                ],
              ),
            ),
            Expanded(flex: wide ? 2 : 1, child: details),
          ],
        );
      },
    );
  }
}

class _Scrubber extends HookWidget {
  const _Scrubber({
    required this.frame,
    required this.onSeek,
    required this.onPlay,
    required this.fps,
  });
  final int fps;
  final ({int current, int last}) frame;
  final ValueChanged<int> onSeek;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    // 拖动期间只更新本机时间码，松手后才请求电脑合成一帧。
    final drag = useState<int?>(null);
    final current = (drag.value ?? frame.current).clamp(0, frame.last);
    return Row(
      children: [
        if (onPlay != null)
          RevericIconButton(
            icon: RevericIcons.play_arrow,
            tooltip: context.t(LocaleKeys.commonPlay),
            onPressed: onPlay,
          ),
        RevericIconButton(
          icon: RevericIcons.caret_left,
          tooltip: context.t(LocaleKeys.productionPreviousFrame),
          onPressed: current > 0 ? () => onSeek(current - 1) : null,
        ),
        Expanded(
          child: Slider(
            value: current.toDouble(),
            max: frame.last > 0 ? frame.last.toDouble() : 1,
            onChanged: frame.last == 0
                ? null
                : (value) => drag.value = value.round(),
            onChangeEnd: (value) {
              drag.value = null;
              onSeek(value.round());
            },
          ),
        ),
        RevericIconButton(
          icon: RevericIcons.caret_right,
          tooltip: context.t(LocaleKeys.productionNextFrame),
          onPressed: current < frame.last ? () => onSeek(current + 1) : null,
        ),
        Padding(
          padding: const EdgeInsets.only(right: RevericSpacing.md),
          child: Text(
            editingTimecode(current, fps),
            style: RevericTheme.typographyOf(context).uiSmall,
          ),
        ),
      ],
    );
  }
}
