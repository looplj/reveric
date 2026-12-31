// 职责: 在宽屏并排展示叙述与插图，窄屏切为可纵向滚动的单列。
// 关联文件:
//   lib/shared/widgets/annual_report/illustration.dart
//   lib/shared/widgets/annual_report/pages.dart
//   lib/shared/models/annual_report.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../models/annual_report.dart';
import '../../theme/theme.dart';
import 'illustration.dart';
import 'pages.dart';

class ReportSlide extends StatelessWidget {
  const ReportSlide({
    super.key,
    required this.report,
    required this.page,
    required this.work,
    this.controls,
  });
  final ReportPage page;
  final AnnualReport report;
  final ReportWork? work;
  final Widget? controls;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typography = RevericTheme.typographyOf(context);
    final calendar = page.part == ReportPart.calendar;
    final cover = page.part == ReportPart.cover;
    return LayoutBuilder(
      builder: (context, size) {
        final narrow = size.maxWidth < 680;
        final side = narrow ? RevericSpacing.x2l : RevericSpacing.x6l;
        final hero = cover || page.part == ReportPart.end;
        final heading = typography.display.copyWith(color: colors.textPrimary);
        final body = typography.body.copyWith(color: colors.textSecondary);
        // 单列保持原尺寸。并排时同时考虑可用高度，避免宽而矮的窗口截断书衣。
        final bookWidth = narrow
            ? RevericSizes.annualCoverWidth
            : math
                  .min(size.maxWidth * .30, size.maxHeight * .52)
                  .clamp(
                    RevericSizes.annualCoverWidth,
                    RevericSizes.annualCoverMaxWidth,
                  );
        final art = ReportIllustration(
          report: report,
          page: page,
          work: work,
          bookWidth: bookWidth,
        );
        final copy = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: calendar
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          children: [
            if (cover)
              Text(
                '${report.year}',
                style: typography.heading2.copyWith(
                  color: colors.textSecondary,
                ),
              )
            else
              Text(
                page.label,
                style: typography.uiSemibold.copyWith(
                  color: colors.textSecondary,
                  letterSpacing: 2,
                ),
              ),
            const SizedBox(height: RevericSpacing.x2l),
            Semantics(
              header: true,
              liveRegion: true,
              child: Text(
                page.title,
                style: heading.copyWith(
                  fontSize: hero ? (narrow ? 32 : 44) : (narrow ? 28 : 36),
                ),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (calendar)
              Padding(
                padding: const EdgeInsets.only(top: RevericSpacing.x4l),
                child: art,
              ),
            if (page.body.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: RevericSpacing.x2l),
                child: Text(
                  page.body,
                  style: body.copyWith(fontSize: narrow ? 18 : 21),
                  textAlign: calendar ? TextAlign.center : TextAlign.start,
                ),
              ),
            if (page.note.isNotEmpty && page.part != ReportPart.volume)
              Padding(
                padding: const EdgeInsets.only(top: RevericSpacing.lg),
                child: Text(
                  page.note,
                  style: typography.ui.copyWith(color: colors.textSecondary),
                  textAlign: calendar ? TextAlign.center : TextAlign.start,
                ),
              ),
            if (controls != null)
              Padding(
                padding: const EdgeInsets.only(top: RevericSpacing.x4l),
                child: controls!,
              ),
          ],
        );
        final content = calendar
            ? copy
            : narrow
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  copy,
                  const SizedBox(height: RevericSpacing.x4l),
                  art,
                ],
              )
            : Row(
                children: [
                  Expanded(child: copy),
                  const SizedBox(width: RevericSpacing.x4l),
                  Expanded(child: art),
                ],
              );
        return SingleChildScrollView(
          primary: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: size.maxHeight),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: side,
                vertical: RevericSpacing.x2l,
              ),
              child: Align(
                alignment: Alignment.center,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: RevericSizes.annualReportWidth,
                  ),
                  child: content,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
