// 职责: 校验并渲染只读热力矩阵（角色×章节出场密度、线索×集次覆盖等），支持悬停点击联动读数。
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
import 'chart.dart' show formatChartCompactNumber, formatChartExactNumber;

const _maxRows = 10;
const _maxColumns = 12;
const _labelSchema = {'type': 'string', 'pattern': r'\S', 'maxLength': 80};
const _cardRadius = BorderRadius.all(Radius.circular(RevericRadius.x2l));
const _tabularFeatures = [FontFeature.tabularFigures()];

final chatHeatmapComponent = A2uiComponent(
  name: 'Heatmap',
  schema: Schema.fromMap({
    'type': 'object',
    'properties': {
      'component': {'const': 'Heatmap'},
      'title': _labelSchema,
      'rows': {
        'type': 'array',
        'items': _labelSchema,
        'minItems': 1,
        'maxItems': _maxRows,
      },
      'columns': {
        'type': 'array',
        'items': _labelSchema,
        'minItems': 1,
        'maxItems': _maxColumns,
      },
      'values': {
        'type': 'array',
        'minItems': 1,
        'maxItems': _maxRows,
        'items': {
          'type': 'array',
          'minItems': 1,
          'maxItems': _maxColumns,
          'items': {'type': 'number'},
        },
      },
      'unit': _labelSchema,
    },
    'required': ['component', 'title', 'rows', 'columns', 'values'],
    'additionalProperties': false,
  }),
  builder: (context, node, props, buildChild) {
    try {
      validateChatHeatmap(props);
    } on FormatException {
      return Text(context.t(LocaleKeys.a2uiComponentUnavailable));
    }
    final rawValues = props.list('values');
    return _HeatmapView(
      title: props.string('title')!,
      rows: props.list('rows').cast<String>(),
      columns: props.list('columns').cast<String>(),
      values: [for (final row in rawValues) (row as List).cast<num>()],
      unit: props.string('unit') ?? '',
    );
  },
);

/// Express 和 JSON 共用。校验 1–10 行 × 1–12 列的有限二维数值矩阵。
void validateChatHeatmap(Map<String, Object?> component) {
  bool blank(Object? text) =>
      text is! String || text.trim().isEmpty || text.length > 80;

  final rows = component['rows'];
  final columns = component['columns'];
  final values = component['values'];

  if (blank(component['title']) ||
      (component.containsKey('unit') && blank(component['unit']))) {
    throw const FormatException(
      'Heatmap requires a nonempty title. Omit unit if unused.',
    );
  }
  if (rows is! List ||
      rows.isEmpty ||
      rows.length > _maxRows ||
      rows.any(blank)) {
    throw const FormatException('Heatmap needs 1–$_maxRows nonempty rows.');
  }
  if (columns is! List ||
      columns.isEmpty ||
      columns.length > _maxColumns ||
      columns.any(blank)) {
    throw const FormatException(
      'Heatmap needs 1–$_maxColumns nonempty columns.',
    );
  }
  if (values is! List || values.length != rows.length) {
    throw const FormatException(
      'Heatmap values must have one row array per row label.',
    );
  }
  for (final row in values) {
    if (row is! List ||
        row.length != columns.length ||
        row.any((v) => v is! num || !v.isFinite)) {
      throw const FormatException(
        'Each Heatmap row must contain finite numbers matching columns length.',
      );
    }
  }
}

class _HeatmapView extends HookWidget {
  const _HeatmapView({
    required this.title,
    required this.rows,
    required this.columns,
    required this.values,
    required this.unit,
  });

  final String title;
  final List<String> rows;
  final List<String> columns;
  final List<List<num>> values;
  final String unit;

  @override
  Widget build(BuildContext context) {
    final activeCell = useState<({int row, int col})?>(null);
    final scrollController = useScrollController();
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    final flat = [
      for (final row in values)
        for (final v in row) v.toDouble(),
    ];
    final minVal = flat.reduce(math.min);
    final maxVal = flat.reduce(math.max);
    final span = maxVal - minVal;

    double intensityOf(double value) {
      if (span == 0) {
        return value > 0 ? 0.65 : 0.0;
      }
      return ((value - minVal) / span).clamp(0.0, 1.0);
    }

    Color cellColor(double value) {
      final t = intensityOf(value);
      if (t <= 0) {
        return colors.surfaceContainer;
      }
      return Color.lerp(
        colors.surfaceContainer,
        colors.accentAmber,
        0.18 + t * 0.82,
      )!;
    }

    Color cellTextColor(double value) {
      final t = intensityOf(value);
      if (t >= 0.62) {
        return colors.onAccent;
      }
      return t <= 0 ? colors.textMuted : colors.textPrimary;
    }

    void toggleCell(int r, int c) {
      final current = activeCell.value;
      if (current != null && current.row == r && current.col == c) {
        activeCell.value = null;
      } else {
        activeCell.value = (row: r, col: c);
      }
    }

    final selected = activeCell.value;
    final selectedValue = selected == null
        ? null
        : values[selected.row][selected.col];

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
                RevericIcons.space_dashboard_outlined,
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
          LayoutBuilder(
            builder: (context, constraints) {
              final maxWidth = constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : 300.0;
              final labelWidth = math.min(
                92.0,
                math.max(56.0, maxWidth * 0.26),
              );
              const cellGap = 4.0;
              const minCellWidth = 28.0;
              final availableForCols = maxWidth - labelWidth - RevericSpacing.sm;
              final idealCellWidth =
                  (availableForCols - cellGap * (columns.length - 1)) /
                  columns.length;
              final cellWidth = math.max(minCellWidth, idealCellWidth);
              const cellHeight = 26.0;
              final gridWidth =
                  labelWidth +
                  RevericSpacing.sm +
                  columns.length * cellWidth +
                  math.max(0, columns.length - 1) * cellGap;
              final needsScroll = gridWidth > maxWidth + 0.5;

              final matrix = SizedBox(
                width: math.max(maxWidth, gridWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 列头。
                    Row(
                      children: [
                        SizedBox(width: labelWidth + RevericSpacing.sm),
                        for (var c = 0; c < columns.length; c++) ...[
                          if (c > 0) const SizedBox(width: cellGap),
                          SizedBox(
                            width: cellWidth,
                            child: Text(
                              columns[c],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: typo.uiTiny.copyWith(
                                color: selected?.col == c
                                    ? colors.textPrimary
                                    : colors.textMuted,
                                fontWeight: selected?.col == c
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: RevericSpacing.xs),
                    // 数据行。
                    for (var r = 0; r < rows.length; r++) ...[
                      if (r > 0) const SizedBox(height: cellGap),
                      Row(
                        children: [
                          SizedBox(
                            width: labelWidth,
                            child: Text(
                              rows[r],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: typo.uiSmall.copyWith(
                                color: selected?.row == r
                                    ? colors.textPrimary
                                    : colors.textSecondary,
                                fontWeight: selected?.row == r
                                    ? FontWeight.w600
                                    : FontWeight.w400,
                              ),
                            ),
                          ),
                          const SizedBox(width: RevericSpacing.sm),
                          for (var c = 0; c < columns.length; c++) ...[
                            if (c > 0) const SizedBox(width: cellGap),
                            _HeatmapCell(
                              width: cellWidth,
                              height: cellHeight,
                              color: cellColor(values[r][c].toDouble()),
                              textColor: cellTextColor(values[r][c].toDouble()),
                              text: cellWidth >= 26
                                  ? formatChartCompactNumber(
                                      values[r][c].toDouble(),
                                    )
                                  : '',
                              selected:
                                  selected?.row == r && selected?.col == c,
                              dimmed:
                                  selected != null &&
                                  selected.row != r &&
                                  selected.col != c,
                              onTap: () => toggleCell(r, c),
                              onHover: (hovering) {
                                if (hovering) {
                                  activeCell.value = (row: r, col: c);
                                } else if (activeCell.value?.row == r &&
                                    activeCell.value?.col == c) {
                                  activeCell.value = null;
                                }
                              },
                            ),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              );

              if (!needsScroll) {
                return matrix;
              }
              return Scrollbar(
                controller: scrollController,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: scrollController,
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
                  child: matrix,
                ),
              );
            },
          ),
          const SizedBox(height: RevericSpacing.sm),
          Divider(height: 1, thickness: 1, color: colors.borderSubtle),
          const SizedBox(height: RevericSpacing.xs),
          // 底部读数或色阶图例。
          if (selected != null && selectedValue != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${rows[selected.row]} · ${columns[selected.col]}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: typo.uiSmall.copyWith(color: colors.textSecondary),
                  ),
                ),
                const SizedBox(width: RevericSpacing.sm),
                Text(
                  [
                    formatChartExactNumber(selectedValue),
                    if (unit.isNotEmpty) unit,
                  ].join(' '),
                  style: typo.uiSmallSemibold.copyWith(
                    color: colors.textPrimary,
                    fontFeatures: _tabularFeatures,
                  ),
                ),
              ],
            )
          else
            Row(
              children: [
                Text(
                  formatChartCompactNumber(minVal),
                  style: typo.uiTiny.copyWith(
                    color: colors.textMuted,
                    fontFeatures: _tabularFeatures,
                  ),
                ),
                const SizedBox(width: RevericSpacing.xs),
                for (final step in const [0.0, 0.25, 0.5, 0.75, 1.0]) ...[
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: step == 0
                          ? colors.surfaceContainer
                          : Color.lerp(
                              colors.surfaceContainer,
                              colors.accentAmber,
                              0.18 + step * 0.82,
                            ),
                      borderRadius: BorderRadius.circular(3),
                    ),
                    child: const SizedBox(width: 14, height: 8),
                  ),
                  const SizedBox(width: 2),
                ],
                const SizedBox(width: RevericSpacing.xxs),
                Text(
                  formatChartCompactNumber(maxVal),
                  style: typo.uiTiny.copyWith(
                    color: colors.textMuted,
                    fontFeatures: _tabularFeatures,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _HeatmapCell extends StatelessWidget {
  const _HeatmapCell({
    required this.width,
    required this.height,
    required this.color,
    required this.textColor,
    required this.text,
    required this.selected,
    required this.dimmed,
    required this.onTap,
    required this.onHover,
  });

  final double width;
  final double height;
  final Color color;
  final Color textColor;
  final String text;
  final bool selected;
  final bool dimmed;
  final VoidCallback onTap;
  final ValueChanged<bool> onHover;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return MouseRegion(
      onEnter: (_) => onHover(true),
      onExit: (_) => onHover(false),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: width,
          height: height,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: dimmed ? color.withValues(alpha: 0.4) : color,
            borderRadius: BorderRadius.circular(RevericRadius.small),
            border: selected
                ? Border.all(color: colors.textPrimary, width: 1.5)
                : null,
          ),
          child: text.isEmpty
              ? null
              : Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: typo.uiTiny.copyWith(
                    color: dimmed
                        ? textColor.withValues(alpha: 0.45)
                        : textColor,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    fontFeatures: _tabularFeatures,
                  ),
                ),
        ),
      ),
    );
  }
}
