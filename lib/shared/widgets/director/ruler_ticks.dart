// 职责: 按像素密度选择时间轴刻度，只构建当前能看到的刻度与时间标签。
// 关联文件:
//   lib/shared/widgets/director/timeline.dart
//   lib/shared/widgets/director/timeline_bar.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'strings.dart';

class RulerTicks extends StatelessWidget {
  const RulerTicks({
    super.key,
    required this.controller,
    required this.available,
    required this.scale,
    required this.fps,
  });

  final ScrollController controller;
  final double available, scale;
  final int fps;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final style = RevericTheme.typographyOf(
      context,
    ).uiTiny.copyWith(color: colors.textMuted);
    final suffix = tr(context, 'seconds_unit');
    final gap =
        TextPainter.computeWidth(
          text: TextSpan(text: '0000$suffix', style: style),
          textScaler: MediaQuery.textScalerOf(context),
          textDirection: Directionality.of(context),
        ) +
        RevericSpacing.sm;
    final seconds = const [
      1,
      2,
      5,
      10,
      15,
      30,
      60,
      120,
      300,
      600,
      900,
      1800,
    ].firstWhere((step) => step * fps * scale >= gap, orElse: () => 1800);
    final major = seconds * fps;
    final minor = [1, fps ~/ 4, fps ~/ 2, fps, major ~/ 5, major ~/ 2, major]
        .firstWhere(
          (step) => major % step == 0 && step * scale >= RevericSpacing.sm,
          orElse: () => major,
        );
    return IgnorePointer(
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final offset = controller.hasClients
              ? math.max(0.0, controller.offset)
              : 0.0;
          final first = (offset / (scale * major)).floor() * major;
          final end = (offset + available) / scale;
          return Stack(
            children: [
              for (var frame = first; frame <= end; frame += minor)
                Positioned(
                  left: frame * scale,
                  top: frame % major == 0
                      ? RevericSpacing.md
                      : RevericSpacing.x2l,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.only(left: RevericSpacing.xxs),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: colors.borderSubtle),
                      ),
                    ),
                    child: frame % major == 0
                        ? Text(
                            '${frame ~/ fps}$suffix',
                            maxLines: 1,
                            style: style,
                          )
                        : null,
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
