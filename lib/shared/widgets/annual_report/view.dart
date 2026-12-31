// 职责: 按所选年份读取报告快照，处理关闭、重试和空态。
// 关联文件:
//   lib/shared/database/queries/annual_report.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/widgets/annual_report/story.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md

import 'dart:math';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../components/reveric_button.dart';
import '../../components/reveric_icon_button.dart';
import '../../components/reveric_placeholder.dart';
import '../../components/reveric_select.dart';
import '../../database/queries/annual_report.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../providers/novel_providers.dart';
import '../../providers/usage_query_providers.dart';
import '../../theme/theme.dart';
import 'story.dart';

class AnnualReportView extends HookConsumerWidget {
  const AnnualReportView({super.key, required this.initialYear});
  final int initialYear;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final year = useState(initialYear);
    final retry = useState(0);
    final db = ref.watch(appDatabaseProvider);
    final current = max(DateTime.now().year, initialYear);
    final usage = ref.watch(usageServiceProvider);
    final query = useMemoized(() => AnnualReportQuery(year.value), [
      year.value,
      retry.value,
      db,
      usage,
    ]);
    final active = useRef(query)..value = query;
    final future = useMemoized(
      () => query.read(
        db,
        usage,
        cancelled: () => !context.mounted || active.value != query,
      ),
      [query, db, usage, active],
    );
    final state = useFuture(future, preserveState: false);
    final report = state.data;
    final colors = RevericTheme.colorsOf(context);
    final type = RevericTheme.typographyOf(context);
    void reload() {
      retry.value++;
    }

    final start = min(
      current - 1,
      min(year.value, report?.firstYear ?? current),
    );
    final header = Row(
      children: [
        Image.asset(
          'assets/logo/reveric_mark_128.png',
          width: RevericSizes.touchTargetSize,
          color: colors.textPrimary,
          excludeFromSemantics: true,
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, space) {
              final stacked = space.maxWidth < 220;
              final brand = Text(
                'Reveric',
                style: type.uiSemibold.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.bold,
                  height: 1.3,
                ),
              );
              final title = Text(
                context.t(LocaleKeys.homeAnnualTitle),
                style: (stacked ? type.uiSmall : type.ui).copyWith(
                  color: colors.textSecondary,
                  letterSpacing: stacked ? 0 : 1,
                ),
              );
              return FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: stacked
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [brand, title],
                      )
                    : Row(
                        children: [
                          brand,
                          SizedBox(
                            height: RevericSpacing.x2l,
                            child: VerticalDivider(
                              width: RevericSpacing.x4l,
                              color: colors.borderInput,
                            ),
                          ),
                          title,
                        ],
                      ),
              );
            },
          ),
        ),
        SizedBox(
          width: RevericSizes.settingsNumberFieldWidth,
          child: RevericSelect<int>(
            value: year.value,
            compact: true,
            alignEnd: true,
            height: RevericSizes.touchTargetSize,
            textStyle: type.uiSemibold,
            enabled: report != null,
            items: [
              for (var y = current; y >= start; y--)
                RevericSelectItem(value: y, label: '$y'),
            ],
            onChanged: (y) => year.value = y,
          ),
        ),
        const SizedBox(width: RevericSpacing.sm),
        RevericIconButton(
          icon: RevericIcons.close,
          tooltip: context.t(LocaleKeys.commonClose),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ],
    );
    final retryButton = RevericButton.secondary(
      label: context.t(LocaleKeys.commonRetry),
      onPressed: reload,
    );
    if (report == null || report.isEmpty) {
      final failed = state.hasError || (report?.missing ?? 0) > 0;
      return LayoutBuilder(
        builder: (context, constraints) => Padding(
          padding: ReportStory.insets(constraints.maxWidth),
          child: Column(
            children: [
              header,
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    child: failed
                        ? RevericPlaceholder.error(
                            title: context.t(LocaleKeys.homeAnnualFailed),
                            action: retryButton,
                          )
                        : report == null
                        ? const CircularProgressIndicator()
                        : RevericPlaceholder.empty(
                            icon: RevericIcons.book_open,
                            title: context.t(LocaleKeys.homeAnnualEmpty),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ReportStory(
      key: ValueKey(year.value),
      report: report,
      header: header,
      onRetry: reload,
    );
  }
}
