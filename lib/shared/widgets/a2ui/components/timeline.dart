// 职责: 校验并渲染只读区间时间轴（伏笔跨度、角色活跃区间、分镜时间带），支持状态着色与悬停点击高亮。
// 关联文件:
//   lib/shared/widgets/a2ui/chat_catalog.dart
//   lib/shared/widgets/a2ui/chat_protocol.dart
//   lib/shared/widgets/a2ui/components/chart.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/a2ui.json
//   assets/translations/zh-CN/a2ui.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md
//   .agents/rules/icons.md
//   .agents/rules/performance.md

import 'dart:math' as math;

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:json_schema_builder/json_schema_builder.dart' show Schema;
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_surfaces.dart';
import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../theme/theme.dart';
import '../component.dart';
import 'chart.dart'
    show buildChartPalette, formatChartCompactNumber, formatChartExactNumber;

const _maxItems = 12;
const _statuses = ['done', 'active', 'warning', 'pending'];
const _labelSchema = {'type': 'string', 'pattern': r'\S', 'maxLength': 80};
const _cardRadius = BorderRadius.all(Radius.circular(RevericRadius.x2l));
const _tabularFeatures = [FontFeature.tabularFigures()];

final chatTimelineComponent = A2uiComponent(
  name: 'Timeline',
  schema: Schema.fromMap({
    'type': 'object',
    'properties': {
      'component': {'const': 'Timeline'},
      'title': _labelSchema,
      'labels': {
        'type': 'array',
        'items': _labelSchema,
        'minItems': 1,
        'maxItems': _maxItems,
      },
      'starts': {
        'type': 'array',
        'items': {'type': 'number'},
        'minItems': 1,
        'maxItems': _maxItems,
      },
      'ends': {
        'type': 'array',
        'items': {'type': 'number'},
        'minItems': 1,
        'maxItems': _maxItems,
      },
      'unit': _labelSchema,
      'statuses': {
        'type': 'array',
        'items': {'type': 'string', 'enum': _statuses},
        'minItems': 1,
        'maxItems': _maxItems,
      },
    },
    'required': ['component', 'title', 'labels', 'starts', 'ends'],
    'additionalProperties': false,
  }),
  builder: (context, node, props, buildChild) {
    try {
      validateChatTimeline(props);
    } on FormatException {
      return Text(context.t(LocaleKeys.a2uiComponentUnavailable));
    }
    final rawStatuses = props['statuses'];
    return _TimelineView(
      title: props.string('title')!,
      labels: props.list('labels').cast<String>(),
      starts: props.list('starts').cast<num>(),
      ends: props.list('ends').cast<num>(),
      unit: props.string('unit') ?? '',
      statuses: rawStatuses is List ? rawStatuses.cast<String>() : null,
    );
  },
);

/// Express 和 JSON 共用。校验 1–12 项区间：起止为有限数值且每项 end >= start。
void validateChatTimeline(Map<String, Object?> component) {
  bool blank(Object? text) =>
      text is! String || text.trim().isEmpty || text.length > 80;

  final labels = component['labels'];
  final starts = component['starts'];
  final ends = component['ends'];

  if (blank(component['title']) ||
      (component.containsKey('unit') && blank(component['unit']))) {
    throw const FormatException(
      'Timeline requires a nonempty title. Omit unit if unused.',
    );
  }
  if (labels is! List ||
      starts is! List ||
      ends is! List ||
      labels.isEmpty ||
      labels.length > _maxItems ||
      starts.length != labels.length ||
      ends.length != labels.length ||
      labels.any(blank)) {
    throw const FormatException(
      'Timeline needs 1–$_maxItems nonempty labels and matching starts/ends arrays.',
    );
  }
  for (var i = 0; i < labels.length; i++) {
    final s = starts[i];
    final e = ends[i];
    if (s is! num || !s.isFinite || e is! num || !e.isFinite || e < s) {
      throw const FormatException(
        'Timeline starts and ends must be finite numbers with end >= start.',
      );
    }
  }
  if (component.containsKey('statuses')) {
    final statuses = component['statuses'];
    if (statuses is! List ||
        statuses.length != labels.length ||
        statuses.any((s) => s is! String || !_statuses.contains(s))) {
      throw const FormatException(
        'Timeline statuses must match labels length using done, active, warning or pending.',
      );
    }
  }
}

class _TimelineView extends HookWidget {
  const _TimelineView({
    required this.title,
    required this.labels,
    required this.starts,
    required this.ends,
    required this.unit,
    required this.statuses,
  });

  final String title;
  final List<String> labels;
  final List<num> starts;
  final List<num> ends;
  final String unit;
  final List<String>? statuses;

  @override
  Widget build(BuildContext context) {
    final activeIndex = useState<int?>(null);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final palette = buildChartPalette(colors, multi: true);

    final minStart = starts.map((v) => v.toDouble()).reduce(math.min);
    final maxEnd = ends.map((v) => v.toDouble()).reduce(math.max);
    final span = maxEnd - minStart;
    final midVal = minStart + span / 2;

    Color colorFor(int index) {
      final status = statuses?[index];
      if (status != null) {
        return switch (status) {
          'done' => colors.success,
          'warning' => colors.warningText,
          'pending' => colors.textMuted,
          _ => colors.accentAmber,
        };
      }
      return palette[index % palette.length];
    }

    String rangeText(int index) {
      final s = formatChartExactNumber(starts[index]);
      final e = formatChartExactNumber(ends[index]);
      final base = s == e ? s : '$s–$e';
      return unit.isEmpty ? base : '$base $unit';
    }

    void toggleIndex(int index) {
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
              RevericIcon(
                RevericIcons.alt_route_outlined,
                size: 14,
                color: colors.textMuted,
              ),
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
          // 顶部刻度尺。
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.xs),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatChartCompactNumber(minStart),
                  style: typo.uiTiny.copyWith(
                    color: colors.textMuted,
                    fontFeatures: _tabularFeatures,
                  ),
                ),
                if (span > 0)
                  Text(
                    formatChartCompactNumber(midVal),
                    style: typo.uiTiny.copyWith(
                      color: colors.textMuted,
                      fontFeatures: _tabularFeatures,
                    ),
                  ),
                Text(
                  formatChartCompactNumber(maxEnd),
                  style: typo.uiTiny.copyWith(
                    color: colors.textMuted,
                    fontFeatures: _tabularFeatures,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: RevericSpacing.xs),
          Divider(height: 1, thickness: 1, color: colors.borderSubtle),
          const SizedBox(height: RevericSpacing.xs),
          for (var i = 0; i < labels.length; i++) ...[
            if (i > 0) const SizedBox(height: RevericSpacing.xxs),
            _TimelineRow(
              label: labels[i],
              rangeText: rangeText(i),
              startFrac: span == 0 ? 0.5 : (starts[i].toDouble() - minStart) / span,
              endFrac: span == 0 ? 0.5 : (ends[i].toDouble() - minStart) / span,
              color: colorFor(i),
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

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({
    required this.label,
    required this.rangeText,
    required this.startFrac,
    required this.endFrac,
    required this.color,
    required this.selected,
    required this.dimmed,
    required this.onTap,
  });

  final String label;
  final String rangeText;
  final double startFrac;
  final double endFrac;
  final Color color;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final effectiveColor = dimmed ? color.withValues(alpha: 0.32) : color;

    return Material(
      color: selected ? colors.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(RevericRadius.medium),
      child: InkWell(
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        onTap: onTap,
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
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: effectiveColor,
                        shape: BoxShape.circle,
                      ),
                      child: const SizedBox.square(dimension: 7),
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
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                        height: 1.3,
                      ),
                    ),
                  ),
                  const SizedBox(width: RevericSpacing.sm),
                  Text(
                    rangeText,
                    style: typo.uiTinySemibold.copyWith(
                      color: dimmed ? colors.textMuted : colors.textPrimary,
                      fontFeatures: _tabularFeatures,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: RevericSpacing.xxs + 2),
              LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth.isFinite
                      ? constraints.maxWidth
                      : 140.0;
                  final isPoint = (endFrac - startFrac).abs() < 1e-9;
                  const barHeight = 8.0;
                  final leftPx =
                      (isPoint
                              ? (startFrac * width - barHeight / 2).clamp(
                                  0.0,
                                  math.max(0.0, width - barHeight),
                                )
                              : (startFrac * width).clamp(0.0, width))
                          .toDouble();
                  final rawWidth = (endFrac - startFrac) * width;
                  final barWidth = isPoint
                      ? barHeight
                      : math.min(math.max(6.0, rawWidth), width - leftPx);

                  return SizedBox(
                    height: barHeight,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: colors.surfaceContainer,
                              borderRadius: BorderRadius.circular(barHeight / 2),
                            ),
                          ),
                        ),
                        Positioned(
                          left: leftPx,
                          top: 0,
                          bottom: 0,
                          width: barWidth,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: effectiveColor,
                              borderRadius: BorderRadius.circular(barHeight / 2),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
