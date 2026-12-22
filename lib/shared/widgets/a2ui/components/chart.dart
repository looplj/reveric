// 职责: 校验只读统计序列并绘制柱状图、折线图或环形图，支持悬停点击联动与完整数值图例。
// 关联文件:
//   lib/shared/widgets/a2ui/chat_catalog.dart
//   lib/shared/widgets/a2ui/component.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/a2ui.json
//   assets/translations/zh-CN/a2ui.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md
//   .agents/rules/icons.md
//   .agents/rules/performance.md

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:json_schema_builder/json_schema_builder.dart' show Schema;
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_surfaces.dart';
import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../theme/theme.dart';
import '../component.dart';

const _kinds = ['bar', 'line', 'pie'];
const _maxPoints = 12;
const _maxSlices = 8;
const _label = {'type': 'string', 'pattern': r'\S', 'maxLength': 80};
const _cardRadius = BorderRadius.all(Radius.circular(RevericRadius.x2l));
const _tabularFeatures = [FontFeature.tabularFigures()];

final chatChartComponent = A2uiComponent(
  name: 'Chart',
  schema: Schema.fromMap({
    'type': 'object',
    'properties': {
      'component': {'const': 'Chart'},
      'kind': {'type': 'string', 'enum': _kinds},
      'title': _label,
      'labels': {
        'type': 'array',
        'items': _label,
        'minItems': 1,
        'maxItems': _maxPoints,
      },
      'values': {
        'type': 'array',
        'items': {'type': 'number'},
        'minItems': 1,
        'maxItems': _maxPoints,
      },
      'unit': _label,
    },
    'required': ['component', 'kind', 'title', 'labels', 'values'],
    'additionalProperties': false,
  }),
  builder: (context, node, props, buildChild) {
    try {
      validateChatChart(props);
    } on FormatException {
      return Text(context.t(LocaleKeys.a2uiComponentUnavailable));
    }
    return _Chart(
      kind: props.string('kind')!,
      title: props.string('title')!,
      labels: props.list('labels').cast<String>(),
      values: props.list('values').cast<num>(),
      unit: props.string('unit') ?? '',
    );
  },
);

/// Express 和 JSON 共用。长度相等、数值有限和饼图总量不能仅用组件 Schema 约束。
void validateChatChart(Map<String, Object?> component) {
  final kind = component['kind'];
  final labels = component['labels'];
  final values = component['values'];
  bool blank(Object? text) => text is! String || text.trim().isEmpty;
  if (!_kinds.contains(kind) ||
      blank(component['title']) ||
      (component.containsKey('unit') && blank(component['unit']))) {
    throw const FormatException(
      'Chart requires bar, line or pie and a nonempty title. Omit unit if unused.',
    );
  }
  final limit = kind == 'pie' ? _maxSlices : _maxPoints;
  if (labels is! List ||
      values is! List ||
      labels.length != values.length ||
      labels.isEmpty ||
      labels.length > limit ||
      labels.any(blank) ||
      values.any((v) => v is! num || !v.isFinite)) {
    throw FormatException(
      'Chart needs 1–$limit nonempty labels and the same number of finite values.',
    );
  }
  if (kind == 'pie' &&
      (values.cast<num>().any((v) => v < 0) ||
          !values.cast<num>().any((v) => v > 0))) {
    throw const FormatException(
      'Pie values must be nonnegative with at least one positive value.',
    );
  }
}

class _Chart extends HookWidget {
  const _Chart({
    required this.kind,
    required this.title,
    required this.labels,
    required this.values,
    required this.unit,
  });

  final String kind;
  final String title;
  final List<String> labels;
  final List<num> values;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final activeIndex = useState<int?>(null);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final pie = kind == 'pie';
    final palette = _buildPalette(colors, pie: pie);
    final total = pie
        ? values.fold<double>(0, (sum, value) => sum + value.toDouble())
        : 0.0;
    final totalLabel = context.t(LocaleKeys.a2uiChartTotal);
    final icon = switch (kind) {
      'line' => RevericIcons.timeline_outlined,
      'pie' => RevericIcons.aperture,
      _ => RevericIcons.bar_chart_outlined,
    };

    void toggleIndex(int? index) {
      if (index == null) {
        activeIndex.value = null;
        return;
      }
      activeIndex.value = activeIndex.value == index ? null : index;
    }

    return RevericElevatedCard(
      fallback: colors.surface,
      borderRadius: _cardRadius,
      borderColor: colors.borderSubtle,
      padding: const EdgeInsets.all(RevericSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              RevericIcon(icon, size: 14, color: colors.textMuted),
              const SizedBox(width: RevericSpacing.xs),
              Expanded(
                child: Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSemibold.copyWith(color: colors.textPrimary),
                ),
              ),
              if (unit.isNotEmpty) ...[
                const SizedBox(width: RevericSpacing.xs),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 72),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: RevericSpacing.xs,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceContainer,
                      borderRadius: BorderRadius.circular(RevericRadius.small),
                    ),
                    child: Text(
                      unit,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: typo.uiTiny.copyWith(color: colors.textMuted),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: RevericSpacing.md),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : 260.0;
              final height = pie
                  ? math.min(164.0, math.max(128.0, width * 0.56))
                  : math.min(168.0, math.max(116.0, width * 0.48));
              return SizedBox(
                height: height,
                child: ExcludeSemantics(
                  child: MouseRegion(
                    onHover: (event) {
                      final hit = _hitTestPlot(
                        kind: kind,
                        values: values,
                        size: Size(width, height),
                        position: event.localPosition,
                      );
                      if (hit != activeIndex.value) {
                        activeIndex.value = hit;
                      }
                    },
                    onExit: (_) {
                      if (activeIndex.value != null) {
                        activeIndex.value = null;
                      }
                    },
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (details) {
                        final hit = _hitTestPlot(
                          kind: kind,
                          values: values,
                          size: Size(width, height),
                          position: details.localPosition,
                        );
                        toggleIndex(hit);
                      },
                      child: CustomPaint(
                        size: Size(width, height),
                        painter: _Plot(
                          kind: kind,
                          labels: labels,
                          values: values,
                          unit: unit,
                          totalLabel: totalLabel,
                          palette: palette,
                          surfaceColor: colors.surface,
                          trackColor: colors.surfaceContainer,
                          gridColor: colors.borderSubtle,
                          axisColor: colors.borderInput,
                          primaryTextColor: colors.textPrimary,
                          mutedTextColor: colors.textMuted,
                          axisStyle: typo.uiTiny.copyWith(
                            color: colors.textMuted,
                            fontFeatures: _tabularFeatures,
                          ),
                          centerValueStyle: typo.uiSemibold.copyWith(
                            color: colors.textPrimary,
                            fontFeatures: _tabularFeatures,
                          ),
                          centerLabelStyle: typo.uiTiny.copyWith(
                            color: colors.textMuted,
                          ),
                          activeIndex: activeIndex.value,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: RevericSpacing.md),
          Divider(height: 1, thickness: 1, color: colors.borderSubtle),
          const SizedBox(height: RevericSpacing.xs),
          for (var i = 0; i < labels.length; i++)
            _ChartLegendRow(
              index: i,
              pie: pie,
              color: pie ? palette[i % palette.length] : colors.accentAmber,
              label: labels[i],
              valueText: [
                values[i].toString(),
                if (unit.isNotEmpty) unit,
              ].join(' '),
              percentText: pie && total > 0
                  ? _formatPercent(values[i].toDouble() / total)
                  : null,
              selected: activeIndex.value == i,
              dimmed: activeIndex.value != null && activeIndex.value != i,
              onTap: () => toggleIndex(i),
            ),
        ],
      ),
    );
  }
}

class _ChartLegendRow extends StatelessWidget {
  const _ChartLegendRow({
    required this.index,
    required this.pie,
    required this.color,
    required this.label,
    required this.valueText,
    required this.percentText,
    required this.selected,
    required this.dimmed,
    required this.onTap,
  });

  final int index;
  final bool pie;
  final Color color;
  final String label;
  final String valueText;
  final String? percentText;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final labelColor = selected
        ? colors.textPrimary
        : dimmed
        ? colors.textMuted
        : colors.textSecondary;
    final valueColor = dimmed ? colors.textMuted : colors.textPrimary;

    return Material(
      color: selected ? colors.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(RevericRadius.medium),
      child: InkWell(
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.xs,
            vertical: RevericSpacing.xxs + 1,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (pie)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: dimmed ? color.withValues(alpha: 0.4) : color,
                      shape: BoxShape.circle,
                    ),
                    child: const SizedBox.square(dimension: 8),
                  ),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: SizedBox(
                    width: 18,
                    child: Text(
                      '${index + 1}',
                      style: typo.uiTinySemibold.copyWith(
                        color: selected ? colors.accentAmber : colors.textMuted,
                        fontFeatures: _tabularFeatures,
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: RevericSpacing.xs),
              Expanded(
                child: Text(
                  label,
                  style: typo.uiSmall.copyWith(color: labelColor, height: 1.35),
                ),
              ),
              const SizedBox(width: RevericSpacing.sm),
              Flexible(
                fit: FlexFit.loose,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: RevericSpacing.xs,
                  children: [
                    Text(
                      valueText,
                      textAlign: TextAlign.end,
                      style: typo.uiSmallSemibold.copyWith(
                        color: valueColor,
                        fontFeatures: _tabularFeatures,
                      ),
                    ),
                    if (percentText != null)
                      Text(
                        percentText!,
                        style: typo.uiTiny.copyWith(
                          color: colors.textMuted,
                          fontFeatures: _tabularFeatures,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

List<Color> _buildPalette(RevericColors colors, {required bool pie}) {
  if (!pie) {
    return [colors.accentAmber];
  }
  final blendTarget = colors.isDark ? colors.textPrimary : colors.surface;
  final blendRatio = colors.isDark ? 0.16 : 0.06;
  return [
    colors.accentAmber,
    Color.lerp(RevericColors.avatarTones[1], blendTarget, blendRatio)!,
    Color.lerp(RevericColors.avatarTones[2], blendTarget, blendRatio)!,
    Color.lerp(RevericColors.avatarTones[3], blendTarget, blendRatio)!,
    Color.lerp(RevericColors.avatarTones[4], blendTarget, blendRatio)!,
    Color.lerp(RevericColors.avatarTones[0], blendTarget, blendRatio)!,
    colors.warningText,
    colors.accentWarm,
  ];
}

int? _hitTestPlot({
  required String kind,
  required List<num> values,
  required Size size,
  required Offset position,
}) {
  if (size.isEmpty || values.isEmpty) {
    return null;
  }
  if (kind == 'pie') {
    final center = size.center(Offset.zero);
    final outerRadius = math.max(0.0, size.shortestSide / 2 - 6);
    final innerRadius = outerRadius * 0.56;
    final dx = position.dx - center.dx;
    final dy = position.dy - center.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist < innerRadius || dist > outerRadius + 6) {
      return null;
    }
    var angle = math.atan2(dy, dx) + math.pi / 2;
    if (angle < 0) {
      angle += 2 * math.pi;
    }
    final total = values.fold<double>(0, (sum, v) => sum + v.toDouble());
    if (total <= 0) {
      return null;
    }
    var start = 0.0;
    for (var i = 0; i < values.length; i++) {
      final value = values[i].toDouble();
      if (value <= 0) {
        continue;
      }
      final sweep = value / total * 2 * math.pi;
      if (angle >= start && angle <= start + sweep) {
        return i;
      }
      start += sweep;
    }
    return null;
  }

  final leftGutter = _yAxisGutter(size.width);
  const bottomGutter = 20.0;
  final plotWidth = size.width - leftGutter;
  if (plotWidth <= 0 ||
      position.dx < leftGutter ||
      position.dy > size.height - bottomGutter) {
    return null;
  }
  final step = plotWidth / values.length;
  final index = ((position.dx - leftGutter) / step).floor();
  if (index < 0 || index >= values.length) {
    return null;
  }
  return index;
}

double _yAxisGutter(double width) => width >= 220 ? 38.0 : 0.0;

class _Plot extends CustomPainter {
  const _Plot({
    required this.kind,
    required this.labels,
    required this.values,
    required this.unit,
    required this.totalLabel,
    required this.palette,
    required this.surfaceColor,
    required this.trackColor,
    required this.gridColor,
    required this.axisColor,
    required this.primaryTextColor,
    required this.mutedTextColor,
    required this.axisStyle,
    required this.centerValueStyle,
    required this.centerLabelStyle,
    required this.activeIndex,
  });

  final String kind;
  final List<String> labels;
  final List<num> values;
  final String unit;
  final String totalLabel;
  final List<Color> palette;
  final Color surfaceColor;
  final Color trackColor;
  final Color gridColor;
  final Color axisColor;
  final Color primaryTextColor;
  final Color mutedTextColor;
  final TextStyle axisStyle;
  final TextStyle centerValueStyle;
  final TextStyle centerLabelStyle;
  final int? activeIndex;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || values.isEmpty) {
      return;
    }
    if (kind == 'pie') {
      _paintDonut(canvas, size);
      return;
    }
    _paintCartesian(canvas, size);
  }

  void _paintDonut(Canvas canvas, Size size) {
    // 先按最大量级归一化，避免极大数值求和溢出。
    final magnitude = values.map((v) => v.toDouble().abs()).reduce(math.max);
    final scaled = [
      for (final value in values) magnitude == 0 ? 0.0 : value / magnitude,
    ];
    final scaledTotal = scaled.reduce((a, b) => a + b);
    if (scaledTotal <= 0) {
      return;
    }

    final center = size.center(Offset.zero);
    final baseRadius = math.max(8.0, size.shortestSide / 2 - 6);
    final innerRadius = baseRadius * 0.58;
    final strokeWidth = baseRadius - innerRadius;
    final midRadius = innerRadius + strokeWidth / 2;
    final positiveCount = scaled.where((v) => v > 0).length;

    var start = -math.pi / 2;
    for (var i = 0; i < scaled.length; i++) {
      final value = scaled[i];
      if (value <= 0) {
        continue;
      }
      final sweep = value / scaledTotal * 2 * math.pi;
      final isActive = activeIndex == i;
      final isDimmed = activeIndex != null && !isActive;
      final sliceColor = palette[i % palette.length];
      final radius = isActive ? midRadius + 3 : midRadius;
      final paint = Paint()
        ..color = isDimmed ? sliceColor.withValues(alpha: 0.35) : sliceColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = isActive ? strokeWidth + 3 : strokeWidth
        ..strokeCap = StrokeCap.butt;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        start,
        sweep,
        false,
        paint,
      );

      if (positiveCount > 1) {
        final dividerPaint = Paint()
          ..color = surfaceColor
          ..strokeWidth = 1.6;
        final edgeStart = Offset(
          center.dx + math.cos(start) * (innerRadius - 2),
          center.dy + math.sin(start) * (innerRadius - 2),
        );
        final edgeEnd = Offset(
          center.dx + math.cos(start) * (baseRadius + 5),
          center.dy + math.sin(start) * (baseRadius + 5),
        );
        canvas.drawLine(edgeStart, edgeEnd, dividerPaint);
      }

      start += sweep;
    }

    // 环形中心汇总读数：选中时显示该项占比与值，默认显示总量。
    final rawTotal = values.fold<double>(0, (sum, v) => sum + v.toDouble());
    final String primaryText;
    final String secondaryText;
    if (activeIndex != null && activeIndex! < values.length) {
      final ratio = scaled[activeIndex!] / scaledTotal;
      primaryText = _formatPercent(ratio);
      secondaryText = _formatCompactNumber(values[activeIndex!].toDouble());
    } else {
      primaryText = _formatCompactNumber(rawTotal);
      secondaryText = totalLabel;
    }

    final maxCenterWidth = innerRadius * 1.72;
    if (maxCenterWidth < 28) {
      return;
    }
    final valuePainter = TextPainter(
      text: TextSpan(text: primaryText, style: centerValueStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxCenterWidth);
    final labelPainter = TextPainter(
      text: TextSpan(text: secondaryText, style: centerLabelStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxCenterWidth);

    final totalHeight = valuePainter.height + 2 + labelPainter.height;
    final top = center.dy - totalHeight / 2;
    valuePainter.paint(
      canvas,
      Offset(center.dx - valuePainter.width / 2, top),
    );
    labelPainter.paint(
      canvas,
      Offset(
        center.dx - labelPainter.width / 2,
        top + valuePainter.height + 2,
      ),
    );
  }

  void _paintCartesian(Canvas canvas, Size size) {
    final leftGutter = _yAxisGutter(size.width);
    const topPadding = 10.0;
    const bottomGutter = 20.0;
    final plotLeft = leftGutter;
    final plotTop = topPadding;
    final plotWidth = size.width - plotLeft;
    final plotHeight = size.height - plotTop - bottomGutter;
    if (plotWidth <= 4 || plotHeight <= 8) {
      return;
    }

    final magnitude = values.map((v) => v.toDouble().abs()).reduce(math.max);
    final points = [
      for (final value in values) magnitude == 0 ? 0.0 : value / magnitude,
    ];
    final minScaled = math.min(0.0, points.reduce(math.min));
    final maxScaled = math.max(0.0, points.reduce(math.max));
    final rawMin = math.min(0.0, values.map((v) => v.toDouble()).reduce(math.min));
    final rawMax = math.max(0.0, values.map((v) => v.toDouble()).reduce(math.max));

    double yOf(double scaled) {
      if (maxScaled == minScaled) {
        return plotTop + plotHeight / 2;
      }
      return plotTop +
          (maxScaled - scaled) / (maxScaled - minScaled) * plotHeight;
    }

    final zeroY = yOf(0);
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;

    // 水平参考线与左侧 Y 轴刻度。
    final tickFractions = maxScaled == minScaled
        ? const [0.5]
        : const [0.0, 0.5, 1.0];
    for (final t in tickFractions) {
      final y = plotTop + t * plotHeight;
      canvas.drawLine(Offset(plotLeft, y), Offset(size.width, y), gridPaint);
      if (leftGutter > 0) {
        final rawValue = rawMax - t * (rawMax - rawMin);
        final tp = TextPainter(
          text: TextSpan(
            text: _formatCompactNumber(rawValue),
            style: axisStyle,
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: leftGutter - 6);
        tp.paint(
          canvas,
          Offset(leftGutter - 6 - tp.width, y - tp.height / 2),
        );
      }
    }

    // 零基准线。
    canvas.drawLine(
      Offset(plotLeft, zeroY),
      Offset(size.width, zeroY),
      Paint()
        ..color = axisColor
        ..strokeWidth = RevericSizes.dividerThickness,
    );

    final step = plotWidth / values.length;
    final primary = palette.first;
    final allNonNegative = minScaled >= 0;

    if (kind == 'bar') {
      final barWidth = math.min(28.0, math.max(4.0, step * 0.52));
      for (var i = 0; i < points.length; i++) {
        final cx = plotLeft + (i + 0.5) * step;
        final isActive = activeIndex == i;
        final isDimmed = activeIndex != null && !isActive;

        if (allNonNegative) {
          final trackRect = RRect.fromRectAndCorners(
            Rect.fromLTRB(
              cx - barWidth / 2,
              plotTop,
              cx + barWidth / 2,
              zeroY,
            ),
            topLeft: const Radius.circular(4),
            topRight: const Radius.circular(4),
          );
          canvas.drawRRect(trackRect, Paint()..color = trackColor);
        }

        final py = yOf(points[i]);
        final top = math.min(py, zeroY);
        final bottom = math.max(py, zeroY);
        final height = math.max(bottom - top, points[i] == 0 ? 0.0 : 2.0);
        if (height > 0) {
          final positive = points[i] >= 0;
          final radius = Radius.circular(math.min(4.0, barWidth / 2));
          final rect = Rect.fromLTWH(cx - barWidth / 2, top, barWidth, height);
          final rrect = RRect.fromRectAndCorners(
            rect,
            topLeft: positive ? radius : Radius.zero,
            topRight: positive ? radius : Radius.zero,
            bottomLeft: positive ? Radius.zero : radius,
            bottomRight: positive ? Radius.zero : radius,
          );
          canvas.drawRRect(
            rrect,
            Paint()
              ..color = isDimmed ? primary.withValues(alpha: 0.35) : primary,
          );
        }
      }
    } else {
      final offsets = [
        for (var i = 0; i < points.length; i++)
          Offset(plotLeft + (i + 0.5) * step, yOf(points[i])),
      ];

      if (offsets.length >= 2) {
        final areaPath = Path()
          ..moveTo(offsets.first.dx, zeroY)
          ..lineTo(offsets.first.dx, offsets.first.dy);
        for (var i = 1; i < offsets.length; i++) {
          areaPath.lineTo(offsets[i].dx, offsets[i].dy);
        }
        areaPath
          ..lineTo(offsets.last.dx, zeroY)
          ..close();

        canvas.drawPath(
          areaPath,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                primary.withValues(alpha: 0.22),
                primary.withValues(alpha: 0.0),
              ],
            ).createShader(Rect.fromLTWH(plotLeft, plotTop, plotWidth, plotHeight)),
        );

        final linePath = Path()..moveTo(offsets.first.dx, offsets.first.dy);
        for (var i = 1; i < offsets.length; i++) {
          linePath.lineTo(offsets[i].dx, offsets[i].dy);
        }
        canvas.drawPath(
          linePath,
          Paint()
            ..color = primary
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
      }

      if (activeIndex != null && activeIndex! < offsets.length) {
        final active = offsets[activeIndex!];
        canvas.drawLine(
          Offset(active.dx, plotTop),
          Offset(active.dx, plotTop + plotHeight),
          Paint()
            ..color = primary.withValues(alpha: 0.35)
            ..strokeWidth = 1,
        );
      }

      for (var i = 0; i < offsets.length; i++) {
        final point = offsets[i];
        final isActive = activeIndex == i;
        final isDimmed = activeIndex != null && !isActive;
        final radius = isActive ? 4.5 : 3.2;
        if (isActive) {
          canvas.drawCircle(
            point,
            radius + 3.5,
            Paint()..color = primary.withValues(alpha: 0.16),
          );
        }
        canvas.drawCircle(point, radius, Paint()..color = surfaceColor);
        canvas.drawCircle(
          point,
          radius,
          Paint()
            ..color = isDimmed ? primary.withValues(alpha: 0.4) : primary
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );
      }
    }

    // X 轴标签：项数适中且宽度充足时直接显示标签，过密时退回序号。
    final showDirectLabels = labels.length <= 6 && step >= 34;
    for (var i = 0; i < labels.length; i++) {
      final cx = plotLeft + (i + 0.5) * step;
      final isActive = activeIndex == i;
      final text = showDirectLabels ? labels[i] : '${i + 1}';
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: axisStyle.copyWith(
            color: isActive ? primaryTextColor : mutedTextColor,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(12.0, step - 4));
      tp.paint(
        canvas,
        Offset(cx - tp.width / 2, plotTop + plotHeight + 4),
      );
    }
  }

  @override
  bool shouldRepaint(_Plot oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.activeIndex != activeIndex ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.axisColor != axisColor ||
      oldDelegate.primaryTextColor != primaryTextColor ||
      oldDelegate.mutedTextColor != mutedTextColor ||
      oldDelegate.totalLabel != totalLabel ||
      !listEquals(oldDelegate.labels, labels) ||
      !listEquals(oldDelegate.values, values) ||
      !listEquals(oldDelegate.palette, palette);
}

String _formatPercent(double ratio) {
  final pct = ratio * 100;
  if (pct == 0) {
    return '0%';
  }
  if (pct < 1) {
    return '${pct.toStringAsFixed(1)}%';
  }
  return '${pct.round()}%';
}

String _formatCompactNumber(double value) {
  final abs = value.abs();
  if (abs == 0) {
    return '0';
  }
  if (abs >= 1000000) {
    return '${_trimZero(value / 1000000)}M';
  }
  if (abs >= 1000) {
    return '${_trimZero(value / 1000)}k';
  }
  if (abs >= 10 || value == value.roundToDouble()) {
    return value.round().toString();
  }
  return _trimZero(value);
}

String _trimZero(double value) {
  final formatted = value.toStringAsFixed(1);
  return formatted.endsWith('.0')
      ? formatted.substring(0, formatted.length - 2)
      : formatted;
}
