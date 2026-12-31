// 职责: 用同一份章节日历展示每日热力图、月份柱图和可查看数值的用量占比。
// 关联文件:
//   lib/shared/models/annual_report.dart
//   lib/shared/widgets/annual_report/pages.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md

import 'dart:math';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/annual_report.dart';
import '../../theme/theme.dart';
import 'pages.dart';

class WritingCalendar extends HookWidget {
  const WritingCalendar({super.key, required this.report});
  final AnnualReport report;

  @override
  Widget build(BuildContext context) {
    final days = report.days;
    final first = DateTime.utc(report.year);
    final offset = first.weekday - 1;
    final weeks = ((days.length + offset) / 7).ceil();
    final selected = useState(report.peak.difference(first).inDays);
    final colors = RevericTheme.colorsOf(context);
    final type = RevericTheme.typographyOf(context);
    return LayoutBuilder(
      builder: (context, size) {
        final cell = size.maxWidth / weeks;
        void select(Offset local) {
          final index =
              (local.dx / cell).floor() * 7 +
              (local.dy / cell).floor() -
              offset;
          if (index >= 0 && index < days.length) {
            selected.value = index;
          }
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                for (int m = 1; m <= 12; m++)
                  Expanded(
                    child: Text(
                      '$m',
                      style: type.uiTiny.copyWith(color: colors.textSecondary),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: RevericSpacing.sm),
            MouseRegion(
              onHover: (e) => select(e.localPosition),
              child: GestureDetector(
                onTapUp: (e) => select(e.localPosition),
                child: CustomPaint(
                  size: Size(size.maxWidth, cell * 7),
                  painter: _CalendarPainter(
                    days,
                    offset,
                    cell,
                    colors,
                    selected.value,
                  ),
                ),
              ),
            ),
            const SizedBox(height: RevericSpacing.lg),
            Text(
              context.t(
                LocaleKeys.homeAnnualDayCount,
                namedArgs: {
                  'date': reportDate(
                    context,
                    first.add(Duration(days: selected.value)),
                  ),
                  'n': '${days[selected.value]}',
                },
              ),
              style: type.uiSemibold.copyWith(color: colors.accent),
            ),
          ],
        );
      },
    );
  }
}

class _CalendarPainter extends CustomPainter {
  const _CalendarPainter(
    this.days,
    this.offset,
    this.cell,
    this.colors,
    this.selected,
  );
  final List<int> days;
  final int offset, selected;
  final double cell;
  final RevericColors colors;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    final peak = days.reduce(max);
    for (final (i, n) in days.indexed) {
      final k = i + offset;
      final box = Rect.fromLTWH(
        k ~/ 7 * cell,
        k % 7 * cell,
        cell,
        cell,
      ).deflate(cell * .08);
      paint.color = n == 0
          ? colors.border
          : Color.lerp(
              colors.surface,
              colors.accent,
              .3 + .7 * sqrt(n / peak),
            )!;
      canvas.drawRect(box, paint);
      if (i == selected) {
        canvas.drawRect(
          box,
          Paint()
            ..color = colors.textPrimary
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_CalendarPainter old) =>
      old.days != days ||
      old.selected != selected ||
      old.colors != colors ||
      old.cell != cell;
}

class MonthlyChapters extends StatelessWidget {
  const MonthlyChapters({super.key, required this.months});
  final List<int> months;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final type = RevericTheme.typographyOf(context);
    final peak = months.reduce(max);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final (i, n) in months.indexed)
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    '$n',
                    style: type.uiSmallSemibold.copyWith(
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                Container(
                  height: RevericSpacing.x6l * 3 * n / peak,
                  margin: const EdgeInsets.all(RevericSpacing.xxs),
                  color: n == peak
                      ? colors.accentAmber
                      : colors.accent.withValues(alpha: .4),
                ),
                Text(
                  '${i + 1}',
                  style: type.uiTiny.copyWith(color: colors.textSecondary),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class ReportRanking extends StatelessWidget {
  const ReportRanking({super.key, required this.totals, required this.total});
  final Map<String, int> totals;
  final int total;
  @override
  Widget build(BuildContext context) {
    final type = RevericTheme.typographyOf(context);
    final colors = RevericTheme.colorsOf(context);
    final entries = totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final rows = entries.take(4).toList();
    final rest = total - rows.fold<int>(0, (n, e) => n + e.value);
    if (rest > 0) {
      rows.add(MapEntry(context.t(LocaleKeys.settingsUsageSourceOther), rest));
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final e in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: RevericSpacing.sm),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        e.key,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: type.uiSemibold.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    Text(
                      '${(e.value * 100 / total).toStringAsFixed(1)}%',
                      style: type.bodySmall.copyWith(color: colors.textPrimary),
                    ),
                  ],
                ),
                const SizedBox(height: RevericSpacing.xxs),
                LinearProgressIndicator(
                  value: e.value / total,
                  color: colors.accentAmber,
                  backgroundColor: colors.border,
                  minHeight: RevericSpacing.xs,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
