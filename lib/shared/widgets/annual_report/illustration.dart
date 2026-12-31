// 职责: 把作品名、角色、伏笔与对话标题排成书衣、人物签与信笺。
// 关联文件:
//   lib/shared/models/annual_report.dart
//   lib/shared/widgets/annual_report/charts.dart
//   lib/shared/widgets/annual_report/pages.dart
//   lib/shared/localization/usage_label.dart
//   lib/shared/widgets/media_asset_image.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../localization/usage_label.dart';
import '../../models/annual_report.dart';
import '../../theme/theme.dart';
import '../media_asset_image.dart';
import 'charts.dart';
import 'pages.dart';

class ReportIllustration extends StatelessWidget {
  const ReportIllustration({
    super.key,
    required this.report,
    required this.page,
    required this.work,
    required this.bookWidth,
  });
  final AnnualReport report;
  final ReportPage page;
  final ReportWork? work;
  final double bookWidth;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final type = RevericTheme.typographyOf(context);
    final sources = <String, int>{};
    if (page.part == ReportPart.usage) {
      for (final e in report.sources.entries) {
        final label = usageSourceLabel(context, e.key);
        sources[label] = (sources[label] ?? 0) + e.value;
      }
    }
    final ink = type.heading2.copyWith(color: colors.textPrimary);
    return Center(
      child: switch (page.part) {
        ReportPart.cover || ReportPart.end || ReportPart.badge => SizedBox(
          width: bookWidth * 1.35,
          child: const AnnualBookArt(),
        ),
        ReportPart.calendar => WritingCalendar(report: report),
        ReportPart.peak => MonthlyChapters(months: report.months),
        ReportPart.opening || ReportPart.feature => Transform.rotate(
          angle: .06,
          child: _Book(
            work: page.part == ReportPart.opening ? report.firstWork! : work!,
            width: bookWidth,
          ),
        ),
        ReportPart.shelf => LayoutBuilder(
          builder: (context, constraints) {
            final books = report.works.where((w) => w.created).take(7).toList();
            final columns = math.min(4, books.length);
            final width = math.min(
              bookWidth,
              (constraints.maxWidth - (columns - 1) * RevericSpacing.sm) /
                  columns,
            );
            return Wrap(
              alignment: WrapAlignment.center,
              spacing: RevericSpacing.sm,
              runSpacing: RevericSpacing.lg,
              children: [
                for (final (i, w) in books.indexed)
                  _Book(work: w, width: width, index: i),
              ],
            );
          },
        ),
        ReportPart.world => ClipRRect(
          borderRadius: BorderRadius.circular(RevericRadius.medium),
          child: Image.asset(
            'assets/images/map.webp',
            height: bookWidth * 1.4,
            fit: BoxFit.cover,
          ),
        ),
        ReportPart.people => Wrap(
          alignment: WrapAlignment.center,
          spacing: RevericSpacing.sm,
          runSpacing: RevericSpacing.lg,
          children: [
            for (final (i, name) in report.names.indexed)
              Container(
                padding: const EdgeInsets.all(RevericSpacing.x2l),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(RevericRadius.capsule),
                  color: i == 0 ? colors.accent : colors.surface,
                  border: Border.all(color: revericCardBorder(colors)),
                ),
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: ink.copyWith(
                    color: i == 0 ? colors.onAccent : colors.textPrimary,
                  ),
                ),
              ),
          ],
        ),
        ReportPart.partner => ReportRanking(
          totals: report.models,
          total: report.requests,
        ),
        ReportPart.usage when report.tokens > 0 => ReportRanking(
          totals: sources,
          total: report.tokens,
        ),
        ReportPart.chat ||
        ReportPart.clue ||
        ReportPart.volume => Transform.rotate(
          angle: -.04,
          child: Container(
            width: bookWidth * 1.4,
            padding: const EdgeInsets.all(RevericSpacing.x4l),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(RevericRadius.card),
              border: Border.all(color: revericCardBorder(colors)),
              boxShadow: revericCardShadows(colors),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                RevericIcon(
                  page.part == ReportPart.chat
                      ? RevericIcons.chat_outlined
                      : RevericIcons.book_open,
                  color: colors.accent,
                ),
                const SizedBox(height: RevericSpacing.lg),
                Text(
                  switch (page.part) {
                    ReportPart.chat =>
                      report.longestChat!.title.trim().isEmpty
                          ? context.t(LocaleKeys.commonUntitled)
                          : report.longestChat!.title,
                    ReportPart.clue => report.threadWork ?? page.label,
                    _ =>
                      report.firstWork!.chapterTitles.isEmpty
                          ? report.firstWork!.title
                          : report.firstWork!.chapterTitles.join('\n'),
                  },
                  style: ink,
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
                const Divider(),
                Text(
                  page.part == ReportPart.volume ? page.note : page.label,
                  style: type.uiSmall.copyWith(color: colors.textSecondary),
                ),
              ],
            ),
          ),
        ),
        _ => const SizedBox.shrink(),
      },
    );
  }
}

class _Book extends StatelessWidget {
  const _Book({required this.work, required this.width, this.index = 0});
  final ReportWork work;
  final double width;
  final int index;
  @override
  Widget build(BuildContext context) {
    const art = [
      'solitary_boat',
      'distant_mountains',
      'plum_blossom',
      'magnificent',
      'withered_tree',
      'starry_sky',
      'bg',
    ];
    final colors = RevericTheme.colorsOf(context);
    final type = RevericTheme.typographyOf(context);
    final title = work.title.isEmpty
        ? context.t(LocaleKeys.commonUntitled)
        : work.title;
    final vertical = RegExp(r'^[\u3400-\u9fff]{1,6}$').hasMatch(title);
    final small = width < RevericSizes.annualCoverWidth;
    final jacket = Container(
      alignment: Alignment.topLeft,
      padding: EdgeInsets.all(small ? RevericSpacing.xs : RevericSpacing.x3l),
      decoration: BoxDecoration(
        border: Border.all(color: colors.border),
        image: DecorationImage(
          image: AssetImage('assets/images/background/${art[index]}.webp'),
          alignment: const Alignment(.54, 0),
          fit: BoxFit.cover,
        ),
      ),
      child: Container(
        color: colors.surface,
        padding: const EdgeInsets.all(RevericSpacing.xxs),
        child: Text(
          vertical ? title.split('').join('\n') : title,
          overflow: TextOverflow.ellipsis,
          maxLines: 6,
          style: (small ? type.uiTiny : type.heading2).copyWith(
            height: 1.25,
            color: colors.textPrimary,
          ),
        ),
      ),
    );
    final assetId = work.coverAssetId;
    return Tooltip(
      message: title,
      child: SizedBox(
        width: width,
        height: width * 1.4,
        child: assetId == null || assetId.isEmpty
            ? jacket
            : MediaAssetImage(
                assetId: assetId,
                fit: BoxFit.contain,
                cacheWidth: small ? 384 : 768,
                placeholder: jacket,
              ),
      ),
    );
  }
}

/// 首页、报告和分享卡共用的翻页插图，按当前主题生成墨色和高光。
class AnnualBookArt extends StatelessWidget {
  const AnnualBookArt({super.key});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: AspectRatio(
        aspectRatio: 1.32,
        child: CustomPaint(
          painter: _BookPainter(RevericTheme.colorsOf(context)),
        ),
      ),
    );
  }
}

class _BookPainter extends CustomPainter {
  const _BookPainter(this.colors);
  final RevericColors colors;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 320, size.height / 240);
    final paint = Paint()..color = colors.accentAmber;
    canvas.drawCircle(const Offset(193, 64), 48, paint);
    // 书脊固定，向两侧展开的纸页逐渐从墨色过渡到玉白。
    final small = size.width <= RevericSizes.touchTargetSize;
    final count = small ? 4 : 12;
    for (final side in [-1.0, 1.0]) {
      canvas.save();
      canvas.translate(160, 0);
      canvas.scale(side, 1);
      for (var i = 0; i <= count; i++) {
        final t = i / count;
        final x = 156 - t * (side > 0 ? 79 : 94);
        final y = 135 - t * (side > 0 ? 65 : 108);
        final page = Path()
          ..moveTo(0, 217)
          ..cubicTo(34, 190 - 96 * t, x - 22, y + 4, x, y)
          ..lineTo(x - 18, y + 51)
          ..quadraticBezierTo(48, 189 - 52 * t, 0, 217)
          ..close();
        paint
          ..style = PaintingStyle.fill
          ..color = Color.lerp(colors.textPrimary, colors.selected, t)!;
        canvas.drawPath(page, paint);
        paint
          ..style = PaintingStyle.stroke
          ..strokeWidth = small ? 3 : 1
          ..color = colors.textPrimary;
        canvas.drawPath(page, paint);
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_BookPainter old) => colors != old.colors;
}
