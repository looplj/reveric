// 职责: 预览并捕获奖状式年度海报，附官网二维码；仅在明确勾选后绘制代表作名称。
// 关联文件:
//   lib/shared/models/annual_report.dart
//   lib/shared/services/annual_card_orchestrator.dart
//   lib/shared/widgets/annual_report/pages.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../components/reveric_button.dart';
import '../../components/reveric_checkbox.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../logger/app_logger.dart';
import '../../models/annual_report.dart';
import '../../services/annual_card_orchestrator.dart';
import '../../theme/theme.dart';
import 'illustration.dart';
import 'pages.dart';

final _log = AppLogger.forModule('AnnualCard');

/// 导出图片上二维码指向的官网。
const _website = 'https://reveric.app';

/// 返回、选项和保存能排进一行所需的最小宽度。
const _inlineActionsWidth = 440.0;

/// 海报按 360×600 排版，导出时放大 3 倍为 1080×1800。
const _posterSize = Size(
  RevericSizes.annualPosterWidth,
  RevericSizes.annualPosterHeight,
);

class AnnualCard extends HookWidget {
  const AnnualCard({super.key, required this.report, this.work, this.onBack});
  final AnnualReport report;
  final ReportWork? work;
  final VoidCallback? onBack;
  @override
  Widget build(BuildContext context) {
    final visible = useState(false);
    final busy = useState(false);
    final message = useState<String?>(null);
    final boundary = useMemoized(() => GlobalKey());
    final colors = RevericTheme.colorsOf(context);
    final type = RevericTheme.typographyOf(context);
    final r = report;
    final share = AnnualCardOrchestrator.usesShareSheet;
    Future<void> save() async {
      if (busy.value) {
        return;
      }
      busy.value = true;
      message.value = null;
      try {
        await WidgetsBinding.instance.endOfFrame;
        if (!context.mounted) {
          return;
        }
        final target =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await target.toImage(pixelRatio: 3);
        final ByteData? data;
        try {
          data = await image.toByteData(format: ui.ImageByteFormat.png);
        } finally {
          image.dispose();
        }
        if (data == null) {
          throw StateError('Could not encode report card');
        }
        if (!context.mounted) {
          return;
        }
        final saved = await AnnualCardOrchestrator().export(
          data.buffer.asUint8List(),
          r.year,
          shareOrigin: Rect.fromPoints(
            target.localToGlobal(Offset.zero),
            target.localToGlobal(target.size.bottomRight(Offset.zero)),
          ),
        );
        if (context.mounted && saved && !share) {
          message.value = LocaleKeys.commonSaved;
        }
      } catch (error, stack) {
        _log.error(
          'export platform=${Platform.operatingSystem} resource=png failed',
          error: error,
          stackTrace: stack,
        );
        if (context.mounted) {
          message.value = LocaleKeys.commonSaveFailed;
        }
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    void toggle() {
      visible.value = !visible.value;
      message.value = null;
    }

    final poster = _Poster(report: r, featured: visible.value ? work : null);
    return Padding(
      padding: const EdgeInsets.all(RevericSpacing.lg),
      child: Column(
        spacing: RevericSpacing.sm,
        children: [
          // 预览按可用高度整体缩放，桌面弹窗里也能完整显示。
          Expanded(
            child: FittedBox(
              child: RepaintBoundary(
                key: boundary,
                child: MediaQuery.withNoTextScaling(child: poster),
              ),
            ),
          ),
          // 宽屏时返回、选项、主操作排成一行，把高度留给海报预览；
          // 窄屏时选项单独一行，返回与保存并排在下方。
          SizedBox(
            width: double.infinity,
            child: LayoutBuilder(
              builder: (context, box) {
                final back = onBack == null
                    ? null
                    : RevericButton.text(
                        label: context.t(LocaleKeys.commonBack),
                        icon: RevericIcons.arrow_back,
                        onPressed: onBack,
                      );
                final option = work == null
                    ? null
                    : InkWell(
                        borderRadius: BorderRadius.circular(
                          RevericRadius.button,
                        ),
                        onTap: busy.value ? null : toggle,
                        child: Padding(
                          padding: const EdgeInsetsDirectional.only(
                            end: RevericSpacing.sm,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              RevericCheckbox(
                                value: visible.value,
                                semanticLabel: context.t(
                                  LocaleKeys.homeAnnualShowTitle,
                                ),
                                onChanged: busy.value ? null : (_) => toggle(),
                              ),
                              Flexible(
                                child: Text(
                                  context.t(LocaleKeys.homeAnnualShowTitle),
                                  style: type.ui.copyWith(
                                    color: colors.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                final primary = RevericButton.primary(
                  label: context.t(
                    share
                        ? LocaleKeys.homeAnnualShare
                        : LocaleKeys.homeAnnualSave,
                  ),
                  icon: share
                      ? RevericIcons.share_outlined
                      : RevericIcons.download,
                  loading: busy.value,
                  onPressed: save,
                );
                final actions = Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: RevericSpacing.x2l,
                  runSpacing: RevericSpacing.xs,
                  children: [?back, primary],
                );
                if (option == null || box.maxWidth < _inlineActionsWidth) {
                  return Column(
                    spacing: RevericSpacing.xs,
                    children: [?option, actions],
                  );
                }
                return Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: RevericSpacing.x2l,
                  runSpacing: RevericSpacing.xs,
                  children: [?back, option, primary],
                );
              },
            ),
          ),
          if (message.value != null)
            Text(
              context.t(message.value!),
              style: type.ui.copyWith(color: colors.textPrimary),
            ),
        ],
      ),
    );
  }
}

/// 只接收明确勾选的作品；海报固定使用品牌浅色，保证二维码在深色模式下也可扫描。
class _Poster extends StatelessWidget {
  const _Poster({required this.report, this.featured});
  final AnnualReport report;
  final ReportWork? featured;

  @override
  Widget build(BuildContext context) {
    const theme = RevericThemeData.reveric;
    final colors = theme.colors;
    final type = theme.typography;
    final number = NumberFormat.decimalPattern(
      Localizations.localeOf(context).languageCode,
    );
    final badge = reportBadge(report);
    final stats = [
      if (report.words > 0) (LocaleKeys.homeAnnualCardWords, report.words),
      if (report.writingDays > 0)
        (LocaleKeys.homeAnnualCardDays, report.writingDays),
      if (report.chapters > 0)
        (LocaleKeys.homeAnnualCardChapters, report.chapters),
      if (report.characters > 0)
        (LocaleKeys.homeAnnualCardCharacters, report.characters),
      if (report.requests > 0)
        (LocaleKeys.homeAnnualCardRequests, report.requests),
      if (report.works.isNotEmpty)
        (LocaleKeys.homeAnnualCardWorks, report.works.length),
      if (report.conversations > 0)
        (LocaleKeys.homeAnnualCardChats, report.conversations),
    ];
    Widget line(String text, TextStyle style) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(text, style: style, maxLines: 1),
    );
    final label = type.ui.copyWith(color: colors.textSecondary);
    final value = type.uiSemibold.copyWith(color: colors.textPrimary);
    return RevericTheme(
      data: theme,
      child: Container(
        width: _posterSize.width,
        height: _posterSize.height,
        padding: const EdgeInsets.all(RevericSpacing.x5l),
        color: colors.surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  'Reveric',
                  style: type.heading2.copyWith(color: colors.textPrimary),
                ),
                const SizedBox(width: RevericSpacing.lg),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: line(
                      context.t(
                        LocaleKeys.homeAnnualEntry,
                        namedArgs: {'year': '${report.year}'},
                      ),
                      value,
                    ),
                  ),
                ),
              ],
            ),
            const Spacer(),
            const SizedBox(
              height: RevericSizes.annualCoverWidth * .7,
              child: AnnualBookArt(),
            ),
            const SizedBox(height: RevericSpacing.sm),
            line(context.t(LocaleKeys.homeAnnualCertGrant), label),
            const SizedBox(height: RevericSpacing.xs),
            line(
              context.t(badge),
              type.display.copyWith(fontSize: 40, color: colors.textPrimary),
            ),
            const SizedBox(height: RevericSpacing.sm),
            line(
              context.t(reportCitation(badge)),
              type.uiMedium.copyWith(color: colors.textSecondary),
            ),
            const Spacer(),
            for (final (key, count) in stats.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: RevericSpacing.xxs,
                ),
                child: Row(
                  children: [
                    Expanded(child: Text(context.t(key), style: label)),
                    Text(number.format(count), style: value),
                  ],
                ),
              ),
            if (report.missing > 0)
              line(
                context.t(
                  LocaleKeys.homeAnnualPartial,
                  namedArgs: {'n': '${report.missing}'},
                ),
                type.uiTiny.copyWith(color: colors.error),
              ),
            const Spacer(),
            Divider(color: colors.border, height: RevericSpacing.x4l),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: RevericSpacing.xxs,
                    children: [
                      if (featured != null)
                        Text(
                          context.t(
                            LocaleKeys.homeAnnualCertWork,
                            namedArgs: {'title': featured!.title},
                          ),
                          style: value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      line(context.t(LocaleKeys.homeAnnualCertIssuer), label),
                      line(
                        context.t(LocaleKeys.homeAnnualScan),
                        type.uiTiny.copyWith(color: colors.textSecondary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: RevericSpacing.sm),
                QrImageView(
                  data: _website,
                  size: RevericSizes.annualPosterWidth / 5,
                  padding: const EdgeInsets.all(RevericSpacing.sm),
                  backgroundColor: colors.surface,
                  eyeStyle: QrEyeStyle(
                    eyeShape: QrEyeShape.square,
                    color: colors.textPrimary,
                  ),
                  dataModuleStyle: QrDataModuleStyle(
                    dataModuleShape: QrDataModuleShape.square,
                    color: colors.textPrimary,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
