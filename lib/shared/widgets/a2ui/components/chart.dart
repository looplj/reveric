// 职责: 校验只读统计序列并绘制柱状图、横向条形图、堆叠柱图、折线图、环形图与雷达图，支持多序列、目标参考线与交互高亮。
// 关联文件:
//   lib/shared/widgets/a2ui/chat_catalog.dart
//   lib/shared/widgets/a2ui/chat_protocol.dart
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

const _kinds = ['bar', 'hbar', 'stacked_bar', 'line', 'pie', 'radar'];
const _maxPoints = 12;
const _maxSlices = 8;
const _minRadarAxes = 3;
const _maxRadarAxes = 8;
const _maxSeries = 5;
const _labelSchema = {'type': 'string', 'pattern': r'\S', 'maxLength': 80};
const _cardRadius = BorderRadius.all(Radius.circular(RevericRadius.x2l));
const _tabularFeatures = [FontFeature.tabularFigures()];

class _ChartSeries {
  const _ChartSeries({required this.name, required this.values});

  final String name;
  final List<num> values;
}

final chatChartComponent = A2uiComponent(
  name: 'Chart',
  schema: Schema.fromMap({
    'type': 'object',
    'properties': {
      'component': {'const': 'Chart'},
      'kind': {'type': 'string', 'enum': _kinds},
      'title': _labelSchema,
      'labels': {
        'type': 'array',
        'items': _labelSchema,
        'minItems': 1,
        'maxItems': _maxPoints,
      },
      'values': {
        'type': 'array',
        'items': {'type': 'number'},
        'minItems': 1,
        'maxItems': _maxPoints,
      },
      'unit': _labelSchema,
      'target': {'type': 'number'},
      'series': {
        'type': 'array',
        'minItems': 1,
        'maxItems': _maxSeries,
        'items': {
          'type': 'object',
          'properties': {
            'name': _labelSchema,
            'values': {
              'type': 'array',
              'items': {'type': 'number'},
              'minItems': 1,
              'maxItems': _maxPoints,
            },
          },
          'required': ['name', 'values'],
          'additionalProperties': false,
        },
      },
    },
    'required': ['component', 'kind', 'title', 'labels'],
    'additionalProperties': false,
  }),
  builder: (context, node, props, buildChild) {
    try {
      validateChatChart(props);
    } on FormatException {
      return Text(context.t(LocaleKeys.a2uiComponentUnavailable));
    }
    final kind = props.string('kind')!;
    final title = props.string('title')!;
    final labels = props.list('labels').cast<String>();
    final unit = props.string('unit') ?? '';
    final rawTarget = props['target'];
    final target = rawTarget is num ? rawTarget.toDouble() : null;
    final series = _extractSeries(props);
    return _Chart(
      kind: kind,
      title: title,
      labels: labels,
      series: series,
      unit: unit,
      target: target,
    );
  },
);

List<_ChartSeries> _extractSeries(Map<String, Object?> component) {
  final rawSeries = component['series'];
  if (rawSeries is List) {
    return [
      for (final item in rawSeries)
        _ChartSeries(
          name: ((item as Map)['name'] as String).trim(),
          values: (item['values'] as List).cast<num>(),
        ),
    ];
  }
  return [
    _ChartSeries(name: '', values: (component['values'] as List).cast<num>()),
  ];
}

/// Express 和 JSON 共用。校验类型、标签长度、单/多序列互斥、有限数值及各图特有约束。
void validateChatChart(Map<String, Object?> component) {
  final kind = component['kind'];
  final labels = component['labels'];
  final hasValues = component.containsKey('values');
  final hasSeries = component.containsKey('series');

  bool blank(Object? text) =>
      text is! String || text.trim().isEmpty || text.length > 80;

  if (!_kinds.contains(kind) ||
      blank(component['title']) ||
      (component.containsKey('unit') && blank(component['unit']))) {
    throw const FormatException(
      'Chart requires kind (bar, hbar, stacked_bar, line, pie, radar) and a nonempty title. Omit unit if unused.',
    );
  }
  if (hasValues == hasSeries) {
    throw const FormatException(
      'Chart requires exactly one of values (single series) or series (multi-series).',
    );
  }

  final minItems = kind == 'radar' ? _minRadarAxes : 1;
  final maxItems = switch (kind) {
    'pie' => _maxSlices,
    'radar' => _maxRadarAxes,
    _ => _maxPoints,
  };
  if (labels is! List ||
      labels.length < minItems ||
      labels.length > maxItems ||
      labels.any(blank)) {
    throw FormatException(
      'Chart "$kind" needs $minItems–$maxItems nonempty labels.',
    );
  }

  num? target;
  if (component.containsKey('target')) {
    final rawTarget = component['target'];
    if (kind == 'pie') {
      throw const FormatException('Pie chart does not support target.');
    }
    if (rawTarget is! num || !rawTarget.isFinite) {
      throw const FormatException('Chart target must be a finite number.');
    }
    if (kind == 'radar' && rawTarget <= 0) {
      throw const FormatException('Radar chart target must be positive.');
    }
    target = rawTarget;
  }

  bool validValues(Object? list) =>
      list is List &&
      list.length == labels.length &&
      list.every((v) => v is num && v.isFinite);

  final allValues = <num>[];
  if (hasValues) {
    if (kind == 'stacked_bar') {
      throw const FormatException(
        'stacked_bar requires series with 2–$_maxSeries entries.',
      );
    }
    final values = component['values'];
    if (!validValues(values)) {
      throw FormatException(
        'Chart values must be finite numbers matching labels length (${labels.length}).',
      );
    }
    allValues.addAll((values as List).cast<num>());
  } else {
    if (kind == 'pie') {
      throw const FormatException(
        'Pie chart only supports single-series values.',
      );
    }
    final series = component['series'];
    final minSeries = kind == 'stacked_bar' ? 2 : 1;
    if (series is! List ||
        series.length < minSeries ||
        series.length > _maxSeries) {
      throw FormatException(
        'Chart "$kind" series requires $minSeries–$_maxSeries entries.',
      );
    }
    for (final entry in series) {
      if (entry is! Map<String, Object?> ||
          entry.length != 2 ||
          blank(entry['name']) ||
          !validValues(entry['values'])) {
        throw FormatException(
          'Each Chart series needs a nonempty name and ${labels.length} finite values.',
        );
      }
      allValues.addAll((entry['values'] as List).cast<num>());
    }
  }

  if (kind == 'pie') {
    if (allValues.any((v) => v < 0) || !allValues.any((v) => v > 0)) {
      throw const FormatException(
        'Pie values must be nonnegative with at least one positive value.',
      );
    }
  } else if (kind == 'stacked_bar') {
    if (allValues.any((v) => v < 0)) {
      throw const FormatException('stacked_bar values must be nonnegative.');
    }
  } else if (kind == 'radar') {
    if (allValues.any((v) => v < 0) ||
        (!allValues.any((v) => v > 0) && (target == null || target <= 0))) {
      throw const FormatException(
        'Radar values must be nonnegative with a positive value or target.',
      );
    }
  }
}

/// 供同目录下其他可视化组件共用的主题派生调色板。
List<Color> buildChartPalette(RevericColors colors, {required bool multi}) {
  if (!multi) {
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

/// 供同目录可视化组件共用的紧凑数值格式（k / M 缩写）。
String formatChartCompactNumber(double value) {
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

/// 供同目录可视化组件共用的完整数值文本（去掉 `.0` 尾缀）。
String formatChartExactNumber(num value) {
  if (value is int) {
    return value.toString();
  }
  final d = value.toDouble();
  if (d == d.truncateToDouble() && d.abs() < 1e15) {
    return d.truncate().toString();
  }
  return value.toString();
}

class _Chart extends HookWidget {
  const _Chart({
    required this.kind,
    required this.title,
    required this.labels,
    required this.series,
    required this.unit,
    required this.target,
  });

  final String kind;
  final String title;
  final List<String> labels;
  final List<_ChartSeries> series;
  final String unit;
  final double? target;

  @override
  Widget build(BuildContext context) {
    final activeIndex = useState<int?>(null);
    final activeSeries = useState<int?>(null);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final pie = kind == 'pie';
    final hbar = kind == 'hbar';
    final radar = kind == 'radar';
    final stacked = kind == 'stacked_bar';
    final multiSeries = series.length > 1;
    final palette = buildChartPalette(colors, multi: pie || multiSeries);
    final total = pie
        ? series.first.values.fold<double>(
            0,
            (sum, value) => sum + value.toDouble(),
          )
        : 0.0;
    final totalLabel = context.t(LocaleKeys.a2uiChartTotal);
    final targetLabel = context.t(LocaleKeys.a2uiChartTarget);
    final icon = switch (kind) {
      'line' => RevericIcons.timeline_outlined,
      'pie' => RevericIcons.aperture,
      'radar' => RevericIcons.crosshair_simple,
      'stacked_bar' => RevericIcons.stack,
      _ => RevericIcons.bar_chart_outlined,
    };

    void toggleIndex(int? index) {
      if (index == null) {
        activeIndex.value = null;
        return;
      }
      activeIndex.value = activeIndex.value == index ? null : index;
    }

    void toggleSeries(int index) {
      activeSeries.value = activeSeries.value == index ? null : index;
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
                _HeaderPill(text: unit, maxWidth: 72),
              ],
            ],
          ),
          if (multiSeries || target != null) ...[
            const SizedBox(height: RevericSpacing.sm),
            Wrap(
              spacing: RevericSpacing.xs,
              runSpacing: RevericSpacing.xxs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (multiSeries)
                  for (var s = 0; s < series.length; s++)
                    _SeriesChip(
                      name: series[s].name,
                      color: palette[s % palette.length],
                      selected: activeSeries.value == s,
                      dimmed:
                          activeSeries.value != null && activeSeries.value != s,
                      onTap: () => toggleSeries(s),
                    ),
                if (target != null)
                  _HeaderPill(
                    text: [
                      targetLabel,
                      formatChartCompactNumber(target!),
                      if (unit.isNotEmpty) unit,
                    ].join(' '),
                    accent: true,
                  ),
              ],
            ),
          ],
          const SizedBox(height: RevericSpacing.md),
          if (hbar)
            _HorizontalBarBody(
              labels: labels,
              series: series,
              palette: palette,
              unit: unit,
              target: target,
              activeIndex: activeIndex.value,
              activeSeries: activeSeries.value,
              onToggleIndex: toggleIndex,
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth.isFinite
                    ? constraints.maxWidth
                    : 260.0;
                final height = pie
                    ? math.min(164.0, math.max(128.0, width * 0.56))
                    : radar
                    ? math.min(220.0, math.max(168.0, width * 0.68))
                    : math.min(176.0, math.max(120.0, width * 0.48));
                return SizedBox(
                  height: height,
                  child: ExcludeSemantics(
                    child: MouseRegion(
                      onHover: (event) {
                        final hit = _hitTestPlot(
                          kind: kind,
                          labelsCount: labels.length,
                          values: series.first.values,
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
                            labelsCount: labels.length,
                            values: series.first.values,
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
                            series: series,
                            unit: unit,
                            target: target,
                            totalLabel: totalLabel,
                            targetLabel: targetLabel,
                            palette: palette,
                            surfaceColor: colors.surface,
                            trackColor: colors.surfaceContainer,
                            gridColor: colors.borderSubtle,
                            axisColor: colors.borderInput,
                            targetColor: colors.warningText,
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
                            activeSeries: activeSeries.value,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          if (!hbar) ...[
            const SizedBox(height: RevericSpacing.md),
            Divider(height: 1, thickness: 1, color: colors.borderSubtle),
            const SizedBox(height: RevericSpacing.xs),
            for (var i = 0; i < labels.length; i++)
              if (multiSeries)
                _MultiSeriesLegendRow(
                  index: i,
                  label: labels[i],
                  series: series,
                  palette: palette,
                  unit: unit,
                  showTotal: stacked,
                  selected: activeIndex.value == i,
                  dimmed: activeIndex.value != null && activeIndex.value != i,
                  activeSeries: activeSeries.value,
                  onTap: () => toggleIndex(i),
                )
              else
                _ChartLegendRow(
                  index: i,
                  pie: pie,
                  color: pie ? palette[i % palette.length] : colors.accentAmber,
                  label: labels[i],
                  valueText: [
                    series.first.values[i].toString(),
                    if (unit.isNotEmpty) unit,
                  ].join(' '),
                  percentText: pie && total > 0
                      ? _formatPercent(
                          series.first.values[i].toDouble() / total,
                        )
                      : null,
                  selected: activeIndex.value == i,
                  dimmed: activeIndex.value != null && activeIndex.value != i,
                  onTap: () => toggleIndex(i),
                ),
          ],
        ],
      ),
    );
  }
}

class _HeaderPill extends StatelessWidget {
  const _HeaderPill({required this.text, this.accent = false, this.maxWidth});

  final String text;
  final bool accent;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final child = Container(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.xs,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: accent
            ? colors.warningText.withValues(alpha: 0.12)
            : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(RevericRadius.small),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: typo.uiTiny.copyWith(
          color: accent ? colors.warningText : colors.textMuted,
          fontFeatures: _tabularFeatures,
        ),
      ),
    );
    if (maxWidth == null) {
      return child;
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth!),
      child: child,
    );
  }
}

class _SeriesChip extends StatelessWidget {
  const _SeriesChip({
    required this.name,
    required this.color,
    required this.selected,
    required this.dimmed,
    required this.onTap,
  });

  final String name;
  final Color color;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Material(
      color: selected ? colors.selected : colors.surfaceContainer,
      borderRadius: BorderRadius.circular(RevericRadius.capsule),
      child: InkWell(
        borderRadius: BorderRadius.circular(RevericRadius.capsule),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.sm,
            vertical: 3,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: dimmed ? color.withValues(alpha: 0.35) : color,
                  shape: BoxShape.circle,
                ),
                child: const SizedBox.square(dimension: 7),
              ),
              const SizedBox(width: RevericSpacing.xxs + 2),
              Text(
                name,
                style: typo.uiTiny.copyWith(
                  color: dimmed ? colors.textMuted : colors.textPrimary,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HorizontalBarBody extends StatelessWidget {
  const _HorizontalBarBody({
    required this.labels,
    required this.series,
    required this.palette,
    required this.unit,
    required this.target,
    required this.activeIndex,
    required this.activeSeries,
    required this.onToggleIndex,
  });

  final List<String> labels;
  final List<_ChartSeries> series;
  final List<Color> palette;
  final String unit;
  final double? target;
  final int? activeIndex;
  final int? activeSeries;
  final ValueChanged<int?> onToggleIndex;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final allValues = <double>[
      for (final s in series) ...s.values.map((v) => v.toDouble()),
      ?target,
    ];
    final minVal = math.min(0.0, allValues.reduce(math.min));
    final maxVal = math.max(0.0, allValues.reduce(math.max));
    final span = maxVal - minVal;

    double ratioOf(double value) {
      if (span == 0) {
        return 0.0;
      }
      return ((value - minVal) / span).clamp(0.0, 1.0);
    }

    final zeroFrac = ratioOf(0.0);
    final targetFrac = target == null ? null : ratioOf(target!);
    final multi = series.length > 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < labels.length; i++) ...[
          if (i > 0) const SizedBox(height: RevericSpacing.xs),
          Material(
            color: activeIndex == i ? colors.selected : Colors.transparent,
            borderRadius: BorderRadius.circular(RevericRadius.medium),
            child: InkWell(
              borderRadius: BorderRadius.circular(RevericRadius.medium),
              onTap: () => onToggleIndex(i),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.xs,
                  vertical: RevericSpacing.xs,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            labels[i],
                            style: typo.uiSmall.copyWith(
                              color: activeIndex == i
                                  ? colors.textPrimary
                                  : activeIndex != null
                                  ? colors.textMuted
                                  : colors.textSecondary,
                              fontWeight: activeIndex == i
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                              height: 1.3,
                            ),
                          ),
                        ),
                        if (!multi) ...[
                          const SizedBox(width: RevericSpacing.sm),
                          Text(
                            [
                              series.first.values[i].toString(),
                              if (unit.isNotEmpty) unit,
                            ].join(' '),
                            style: typo.uiSmallSemibold.copyWith(
                              color: activeIndex != null && activeIndex != i
                                  ? colors.textMuted
                                  : colors.textPrimary,
                              fontFeatures: _tabularFeatures,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: RevericSpacing.xxs + 2),
                    for (var s = 0; s < series.length; s++) ...[
                      if (s > 0) const SizedBox(height: RevericSpacing.xxs),
                      Row(
                        children: [
                          Expanded(
                            child: _HorizontalTrackBar(
                              zeroFrac: zeroFrac,
                              valueFrac: ratioOf(series[s].values[i].toDouble()),
                              targetFrac: targetFrac,
                              color: palette[s % palette.length],
                              dimmed:
                                  (activeIndex != null && activeIndex != i) ||
                                  (activeSeries != null && activeSeries != s),
                              height: multi ? 8 : 10,
                            ),
                          ),
                          if (multi) ...[
                            const SizedBox(width: RevericSpacing.sm),
                            Text(
                              [
                                series[s].values[i].toString(),
                                if (unit.isNotEmpty) unit,
                              ].join(' '),
                              style: typo.uiTinySemibold.copyWith(
                                color:
                                    (activeIndex != null && activeIndex != i) ||
                                        (activeSeries != null &&
                                            activeSeries != s)
                                    ? colors.textMuted
                                    : colors.textPrimary,
                                fontFeatures: _tabularFeatures,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _HorizontalTrackBar extends StatelessWidget {
  const _HorizontalTrackBar({
    required this.zeroFrac,
    required this.valueFrac,
    required this.targetFrac,
    required this.color,
    required this.dimmed,
    required this.height,
  });

  final double zeroFrac;
  final double valueFrac;
  final double? targetFrac;
  final Color color;
  final bool dimmed;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 120.0;
        final leftFrac = math.min(zeroFrac, valueFrac);
        final rightFrac = math.max(zeroFrac, valueFrac);
        final leftPx = leftFrac * width;
        final barWidth = (rightFrac - leftFrac) * width;
        final effectiveWidth = barWidth == 0 ? 0.0 : math.max(3.0, barWidth);
        return SizedBox(
          height: height,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(height / 2),
                  ),
                ),
              ),
              if (effectiveWidth > 0)
                Positioned(
                  left: leftPx,
                  top: 0,
                  bottom: 0,
                  width: math.min(effectiveWidth, width - leftPx),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: dimmed ? color.withValues(alpha: 0.32) : color,
                      borderRadius: BorderRadius.circular(height / 2),
                    ),
                  ),
                ),
              if (zeroFrac > 0 && zeroFrac < 1)
                Positioned(
                  left: zeroFrac * width - 0.5,
                  top: -1,
                  bottom: -1,
                  width: 1,
                  child: ColoredBox(color: colors.borderInput),
                ),
              if (targetFrac != null)
                Positioned(
                  left: (targetFrac! * width - 1).clamp(0.0, width - 2),
                  top: -2,
                  bottom: -2,
                  width: 2,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.warningText,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _MultiSeriesLegendRow extends StatelessWidget {
  const _MultiSeriesLegendRow({
    required this.index,
    required this.label,
    required this.series,
    required this.palette,
    required this.unit,
    required this.showTotal,
    required this.selected,
    required this.dimmed,
    required this.activeSeries,
    required this.onTap,
  });

  final int index;
  final String label;
  final List<_ChartSeries> series;
  final List<Color> palette;
  final String unit;
  final bool showTotal;
  final bool selected;
  final bool dimmed;
  final int? activeSeries;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final sum = showTotal
        ? series.fold<num>(0, (acc, s) => acc + s.values[index])
        : null;

    return Material(
      color: selected ? colors.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(RevericRadius.medium),
      child: InkWell(
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.xs,
            vertical: RevericSpacing.xxs + 2,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 18,
                    child: Text(
                      '${index + 1}',
                      style: typo.uiTinySemibold.copyWith(
                        color: selected ? colors.accentAmber : colors.textMuted,
                        fontFeatures: _tabularFeatures,
                      ),
                    ),
                  ),
                  const SizedBox(width: RevericSpacing.xs),
                  Expanded(
                    child: Text(
                      label,
                      style: typo.uiSmall.copyWith(
                        color: selected
                            ? colors.textPrimary
                            : dimmed
                            ? colors.textMuted
                            : colors.textSecondary,
                        height: 1.3,
                      ),
                    ),
                  ),
                  if (sum != null) ...[
                    const SizedBox(width: RevericSpacing.sm),
                    Text(
                      [
                        formatChartExactNumber(sum),
                        if (unit.isNotEmpty) unit,
                      ].join(' '),
                      style: typo.uiTinySemibold.copyWith(
                        color: dimmed ? colors.textMuted : colors.textSecondary,
                        fontFeatures: _tabularFeatures,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: RevericSpacing.xxs),
              Padding(
                padding: const EdgeInsets.only(left: 18 + RevericSpacing.xs),
                child: Wrap(
                  spacing: RevericSpacing.md,
                  runSpacing: RevericSpacing.xxs,
                  children: [
                    for (var s = 0; s < series.length; s++)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              color:
                                  dimmed ||
                                      (activeSeries != null &&
                                          activeSeries != s)
                                  ? palette[s % palette.length].withValues(
                                      alpha: 0.35,
                                    )
                                  : palette[s % palette.length],
                              shape: BoxShape.circle,
                            ),
                            child: const SizedBox.square(dimension: 6),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            [
                              series[s].values[index].toString(),
                              if (unit.isNotEmpty) unit,
                            ].join(' '),
                            style: typo.uiTinySemibold.copyWith(
                              color:
                                  dimmed ||
                                      (activeSeries != null &&
                                          activeSeries != s)
                                  ? colors.textMuted
                                  : colors.textPrimary,
                              fontFeatures: _tabularFeatures,
                            ),
                          ),
                        ],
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

int? _hitTestPlot({
  required String kind,
  required int labelsCount,
  required List<num> values,
  required Size size,
  required Offset position,
}) {
  if (size.isEmpty || labelsCount == 0) {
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

  if (kind == 'radar') {
    final center = size.center(Offset.zero);
    final radius = _radarRadius(size);
    final dx = position.dx - center.dx;
    final dy = position.dy - center.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist > radius + 24) {
      return null;
    }
    var angle = math.atan2(dy, dx) + math.pi / 2;
    if (angle < 0) {
      angle += 2 * math.pi;
    }
    final sector = 2 * math.pi / labelsCount;
    return ((angle + sector / 2) ~/ sector) % labelsCount;
  }

  final leftGutter = _yAxisGutter(size.width);
  const bottomGutter = 20.0;
  final plotWidth = size.width - leftGutter;
  if (plotWidth <= 0 ||
      position.dx < leftGutter ||
      position.dy > size.height - bottomGutter) {
    return null;
  }
  final step = plotWidth / labelsCount;
  final index = ((position.dx - leftGutter) / step).floor();
  if (index < 0 || index >= labelsCount) {
    return null;
  }
  return index;
}

double _yAxisGutter(double width) => width >= 220 ? 38.0 : 0.0;

double _radarRadius(Size size) {
  final verticalLimit = size.height / 2 - 22;
  final horizontalLimit = size.width / 2 - (size.width >= 260 ? 52 : 28);
  return math.max(18.0, math.min(verticalLimit, horizontalLimit));
}

class _Plot extends CustomPainter {
  const _Plot({
    required this.kind,
    required this.labels,
    required this.series,
    required this.unit,
    required this.target,
    required this.totalLabel,
    required this.targetLabel,
    required this.palette,
    required this.surfaceColor,
    required this.trackColor,
    required this.gridColor,
    required this.axisColor,
    required this.targetColor,
    required this.primaryTextColor,
    required this.mutedTextColor,
    required this.axisStyle,
    required this.centerValueStyle,
    required this.centerLabelStyle,
    required this.activeIndex,
    required this.activeSeries,
  });

  final String kind;
  final List<String> labels;
  final List<_ChartSeries> series;
  final String unit;
  final double? target;
  final String totalLabel;
  final String targetLabel;
  final List<Color> palette;
  final Color surfaceColor;
  final Color trackColor;
  final Color gridColor;
  final Color axisColor;
  final Color targetColor;
  final Color primaryTextColor;
  final Color mutedTextColor;
  final TextStyle axisStyle;
  final TextStyle centerValueStyle;
  final TextStyle centerLabelStyle;
  final int? activeIndex;
  final int? activeSeries;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || labels.isEmpty || series.isEmpty) {
      return;
    }
    if (kind == 'pie') {
      _paintDonut(canvas, size, series.first.values);
      return;
    }
    if (kind == 'radar') {
      _paintRadar(canvas, size);
      return;
    }
    _paintCartesian(canvas, size);
  }

  void _paintDonut(Canvas canvas, Size size, List<num> values) {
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

    final rawTotal = values.fold<double>(0, (sum, v) => sum + v.toDouble());
    final String primaryText;
    final String secondaryText;
    if (activeIndex != null && activeIndex! < values.length) {
      final ratio = scaled[activeIndex!] / scaledTotal;
      primaryText = _formatPercent(ratio);
      secondaryText = formatChartCompactNumber(values[activeIndex!].toDouble());
    } else {
      primaryText = formatChartCompactNumber(rawTotal);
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

  void _paintRadar(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = _radarRadius(size);
    final count = labels.length;
    final maxData = series
        .expand((s) => s.values)
        .map((v) => v.toDouble())
        .reduce(math.max);
    final ceiling = target != null ? math.max(target!, maxData) : maxData;
    if (ceiling <= 0) {
      return;
    }

    Offset vertex(int index, double scale) {
      final angle = -math.pi / 2 + 2 * math.pi * index / count;
      return Offset(
        center.dx + math.cos(angle) * radius * scale,
        center.dy + math.sin(angle) * radius * scale,
      );
    }

    final gridPaint = Paint()
      ..color = gridColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    // 4 层同心多边形网格。
    for (final ring in const [0.25, 0.5, 0.75, 1.0]) {
      final path = Path();
      for (var i = 0; i < count; i++) {
        final p = vertex(i, ring);
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      path.close();
      canvas.drawPath(path, gridPaint);
    }

    // 轴线辐射。
    for (var i = 0; i < count; i++) {
      final isActive = activeIndex == i;
      canvas.drawLine(
        center,
        vertex(i, 1.0),
        Paint()
          ..color = isActive ? axisColor : gridColor
          ..strokeWidth = isActive ? 1.5 : 1,
      );
    }

    // 目标基准多边形（若设置了 target 且低于 ceiling，绘制虚线参考圈）。
    if (target != null && target! < ceiling) {
      final tScale = (target! / ceiling).clamp(0.0, 1.0);
      final targetPaint = Paint()
        ..color = targetColor.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2;
      for (var i = 0; i < count; i++) {
        _drawDashedLine(
          canvas,
          vertex(i, tScale),
          vertex((i + 1) % count, tScale),
          targetPaint,
        );
      }
    }

    // 绘制各序列多边形。
    for (var s = 0; s < series.length; s++) {
      final color = palette[s % palette.length];
      final seriesDimmed = activeSeries != null && activeSeries != s;
      final points = [
        for (var i = 0; i < count; i++)
          vertex(i, (series[s].values[i].toDouble() / ceiling).clamp(0.0, 1.0)),
      ];
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (var i = 1; i < points.length; i++) {
        path.lineTo(points[i].dx, points[i].dy);
      }
      path.close();

      canvas.drawPath(
        path,
        Paint()
          ..color = color.withValues(alpha: seriesDimmed ? 0.05 : 0.18)
          ..style = PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = seriesDimmed ? color.withValues(alpha: 0.3) : color
          ..style = PaintingStyle.stroke
          ..strokeWidth = activeSeries == s ? 2.4 : 1.8
          ..strokeJoin = StrokeJoin.round,
      );

      for (var i = 0; i < points.length; i++) {
        final isActive = activeIndex == i && !seriesDimmed;
        final dotRadius = isActive ? 4.2 : 2.8;
        canvas.drawCircle(
          points[i],
          dotRadius,
          Paint()..color = surfaceColor,
        );
        canvas.drawCircle(
          points[i],
          dotRadius,
          Paint()
            ..color = seriesDimmed ? color.withValues(alpha: 0.35) : color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8,
        );
      }
    }

    // 顶点标签。
    final showText = size.width >= 230;
    for (var i = 0; i < count; i++) {
      final angle = -math.pi / 2 + 2 * math.pi * i / count;
      final cosA = math.cos(angle);
      final sinA = math.sin(angle);
      final anchor = Offset(
        center.dx + cosA * (radius + 10),
        center.dy + sinA * (radius + 10),
      );
      final isActive = activeIndex == i;
      final labelText = showText ? labels[i] : '${i + 1}';
      final maxLabelWidth = showText
          ? math.max(24.0, math.min(64.0, size.width * 0.24))
          : 20.0;
      final tp = TextPainter(
        text: TextSpan(
          text: labelText,
          style: axisStyle.copyWith(
            color: isActive ? primaryTextColor : mutedTextColor,
            fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: maxLabelWidth);

      double dx;
      if (cosA.abs() < 0.2) {
        dx = anchor.dx - tp.width / 2;
      } else if (cosA > 0) {
        dx = anchor.dx;
      } else {
        dx = anchor.dx - tp.width;
      }
      double dy;
      if (sinA < -0.5) {
        dy = anchor.dy - tp.height;
      } else if (sinA > 0.5) {
        dy = anchor.dy;
      } else {
        dy = anchor.dy - tp.height / 2;
      }
      dx = dx.clamp(0.0, math.max(0.0, size.width - tp.width));
      dy = dy.clamp(0.0, math.max(0.0, size.height - tp.height));
      tp.paint(canvas, Offset(dx, dy));
    }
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

    final stacked = kind == 'stacked_bar';
    final sampleValues = <double>[
      if (stacked)
        for (var i = 0; i < labels.length; i++)
          series.fold<double>(0, (acc, s) => acc + s.values[i].toDouble())
      else
        for (final s in series) ...s.values.map((v) => v.toDouble()),
      ?target,
    ];

    final rawMin = math.min(0.0, sampleValues.reduce(math.min));
    final rawMax = math.max(0.0, sampleValues.reduce(math.max));
    final span = rawMax - rawMin;

    double yOf(double raw) {
      if (span == 0) {
        return plotTop + plotHeight / 2;
      }
      return plotTop + (rawMax - raw) / span * plotHeight;
    }

    final zeroY = yOf(0);
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;

    final tickFractions = span == 0 ? const [0.5] : const [0.0, 0.5, 1.0];
    for (final t in tickFractions) {
      final y = plotTop + t * plotHeight;
      canvas.drawLine(Offset(plotLeft, y), Offset(size.width, y), gridPaint);
      if (leftGutter > 0) {
        final rawValue = rawMax - t * span;
        final tp = TextPainter(
          text: TextSpan(
            text: formatChartCompactNumber(rawValue),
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

    canvas.drawLine(
      Offset(plotLeft, zeroY),
      Offset(size.width, zeroY),
      Paint()
        ..color = axisColor
        ..strokeWidth = RevericSizes.dividerThickness,
    );

    final step = plotWidth / labels.length;
    final allNonNegative = rawMin >= 0;

    if (kind == 'bar') {
      final groupWidth = math.min(
        series.length == 1 ? 28.0 : 38.0,
        math.max(6.0, step * (series.length == 1 ? 0.52 : 0.72)),
      );
      final gap = series.length > 1 ? 2.0 : 0.0;
      final barWidth = math.max(
        2.0,
        (groupWidth - gap * (series.length - 1)) / series.length,
      );
      for (var i = 0; i < labels.length; i++) {
        final groupLeft = plotLeft + (i + 0.5) * step - groupWidth / 2;
        final catActive = activeIndex == i;
        final catDimmed = activeIndex != null && !catActive;
        for (var s = 0; s < series.length; s++) {
          final color = palette[s % palette.length];
          final isDimmed =
              catDimmed || (activeSeries != null && activeSeries != s);
          final x = groupLeft + s * (barWidth + gap);
          if (series.length == 1 && allNonNegative) {
            final trackRect = RRect.fromRectAndCorners(
              Rect.fromLTRB(x, plotTop, x + barWidth, zeroY),
              topLeft: const Radius.circular(4),
              topRight: const Radius.circular(4),
            );
            canvas.drawRRect(trackRect, Paint()..color = trackColor);
          }
          final val = series[s].values[i].toDouble();
          final py = yOf(val);
          final top = math.min(py, zeroY);
          final bottom = math.max(py, zeroY);
          final height = math.max(bottom - top, val == 0 ? 0.0 : 2.0);
          if (height > 0) {
            final positive = val >= 0;
            final radius = Radius.circular(math.min(4.0, barWidth / 2));
            final rrect = RRect.fromRectAndCorners(
              Rect.fromLTWH(x, top, barWidth, height),
              topLeft: positive ? radius : Radius.zero,
              topRight: positive ? radius : Radius.zero,
              bottomLeft: positive ? Radius.zero : radius,
              bottomRight: positive ? Radius.zero : radius,
            );
            canvas.drawRRect(
              rrect,
              Paint()..color = isDimmed ? color.withValues(alpha: 0.32) : color,
            );
          }
        }
      }
    } else if (stacked) {
      final barWidth = math.min(28.0, math.max(5.0, step * 0.54));
      for (var i = 0; i < labels.length; i++) {
        final cx = plotLeft + (i + 0.5) * step;
        final catDimmed = activeIndex != null && activeIndex != i;
        final trackRect = RRect.fromRectAndCorners(
          Rect.fromLTRB(cx - barWidth / 2, plotTop, cx + barWidth / 2, zeroY),
          topLeft: const Radius.circular(4),
          topRight: const Radius.circular(4),
        );
        canvas.drawRRect(trackRect, Paint()..color = trackColor);

        var cumulative = 0.0;
        var lastPositiveSeries = -1;
        for (var s = 0; s < series.length; s++) {
          if (series[s].values[i].toDouble() > 0) {
            lastPositiveSeries = s;
          }
        }
        for (var s = 0; s < series.length; s++) {
          final val = series[s].values[i].toDouble();
          if (val <= 0) {
            continue;
          }
          final next = cumulative + val;
          final segTop = yOf(next);
          final segBottom = yOf(cumulative);
          final segHeight = math.max(1.5, segBottom - segTop);
          final color = palette[s % palette.length];
          final isDimmed =
              catDimmed || (activeSeries != null && activeSeries != s);
          final isTopSegment = s == lastPositiveSeries;
          final radius = isTopSegment
              ? Radius.circular(math.min(4.0, barWidth / 2))
              : Radius.zero;
          final rrect = RRect.fromRectAndCorners(
            Rect.fromLTWH(
              cx - barWidth / 2,
              segBottom - segHeight,
              barWidth,
              segHeight,
            ),
            topLeft: radius,
            topRight: radius,
          );
          canvas.drawRRect(
            rrect,
            Paint()..color = isDimmed ? color.withValues(alpha: 0.32) : color,
          );
          cumulative = next;
        }
      }
    } else {
      // Single-series or multi-series line chart.
      if (activeIndex != null && activeIndex! < labels.length) {
        final ax = plotLeft + (activeIndex! + 0.5) * step;
        canvas.drawLine(
          Offset(ax, plotTop),
          Offset(ax, plotTop + plotHeight),
          Paint()
            ..color = axisColor
            ..strokeWidth = 1,
        );
      }

      for (var s = 0; s < series.length; s++) {
        final color = palette[s % palette.length];
        final seriesDimmed = activeSeries != null && activeSeries != s;
        final offsets = [
          for (var i = 0; i < labels.length; i++)
            Offset(
              plotLeft + (i + 0.5) * step,
              yOf(series[s].values[i].toDouble()),
            ),
        ];

        if (offsets.length >= 2) {
          if (series.length == 1) {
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
                    color.withValues(alpha: 0.22),
                    color.withValues(alpha: 0.0),
                  ],
                ).createShader(
                  Rect.fromLTWH(plotLeft, plotTop, plotWidth, plotHeight),
                ),
            );
          }

          final linePath = Path()..moveTo(offsets.first.dx, offsets.first.dy);
          for (var i = 1; i < offsets.length; i++) {
            linePath.lineTo(offsets[i].dx, offsets[i].dy);
          }
          canvas.drawPath(
            linePath,
            Paint()
              ..color = seriesDimmed ? color.withValues(alpha: 0.28) : color
              ..style = PaintingStyle.stroke
              ..strokeWidth = activeSeries == s ? 2.4 : 2.0
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round,
          );
        }

        for (var i = 0; i < offsets.length; i++) {
          final point = offsets[i];
          final isActive = activeIndex == i && !seriesDimmed;
          final isDimmed =
              seriesDimmed || (activeIndex != null && activeIndex != i);
          final radius = isActive ? 4.4 : 3.0;
          if (isActive) {
            canvas.drawCircle(
              point,
              radius + 3.2,
              Paint()..color = color.withValues(alpha: 0.16),
            );
          }
          canvas.drawCircle(point, radius, Paint()..color = surfaceColor);
          canvas.drawCircle(
            point,
            radius,
            Paint()
              ..color = isDimmed ? color.withValues(alpha: 0.35) : color
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.0,
          );
        }
      }
    }

    // 目标参考虚线。
    if (target != null) {
      final ty = yOf(target!);
      _drawDashedLine(
        canvas,
        Offset(plotLeft, ty),
        Offset(size.width, ty),
        Paint()
          ..color = targetColor.withValues(alpha: 0.85)
          ..strokeWidth = 1.4,
      );
    }

    // X 轴标签。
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

  void _drawDashedLine(Canvas canvas, Offset start, Offset end, Paint paint) {
    final dx = end.dx - start.dx;
    final dy = end.dy - start.dy;
    final length = math.sqrt(dx * dx + dy * dy);
    if (length <= 0) {
      return;
    }
    const dash = 4.5;
    const gap = 3.5;
    final ux = dx / length;
    final uy = dy / length;
    var dist = 0.0;
    while (dist < length) {
      final segEnd = math.min(length, dist + dash);
      canvas.drawLine(
        Offset(start.dx + ux * dist, start.dy + uy * dist),
        Offset(start.dx + ux * segEnd, start.dy + uy * segEnd),
        paint,
      );
      dist += dash + gap;
    }
  }

  @override
  bool shouldRepaint(_Plot oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.activeIndex != activeIndex ||
      oldDelegate.activeSeries != activeSeries ||
      oldDelegate.target != target ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.axisColor != axisColor ||
      oldDelegate.targetColor != targetColor ||
      oldDelegate.primaryTextColor != primaryTextColor ||
      oldDelegate.mutedTextColor != mutedTextColor ||
      oldDelegate.totalLabel != totalLabel ||
      oldDelegate.targetLabel != targetLabel ||
      !listEquals(oldDelegate.labels, labels) ||
      !_seriesEquals(oldDelegate.series, series) ||
      !listEquals(oldDelegate.palette, palette);

  bool _seriesEquals(List<_ChartSeries> a, List<_ChartSeries> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i].name != b[i].name || !listEquals(a[i].values, b[i].values)) {
        return false;
      }
    }
    return true;
  }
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

String _trimZero(double value) {
  final formatted = value.toStringAsFixed(1);
  return formatted.endsWith('.0')
      ? formatted.substring(0, formatted.length - 2)
      : formatted;
}
