// 职责: 控制分屏导航、目录、自动播放与代表作选择，离开前台时停止播放。
// 关联文件:
//   lib/shared/widgets/annual_report/pages.dart
//   lib/shared/widgets/annual_report/slide.dart
//   lib/shared/widgets/annual_report/card.dart
//   lib/shared/models/annual_report.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md

import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../components/reveric_button.dart';
import '../../components/reveric_icon_button.dart';
import '../../components/reveric_select.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/annual_report.dart';
import '../../theme/theme.dart';
import 'card.dart';
import 'pages.dart';
import 'slide.dart';

enum _Panel { pages, contents, card }

class ReportStory extends HookWidget {
  const ReportStory({
    super.key,
    required this.report,
    required this.header,
    required this.onRetry,
  });
  final AnnualReport report;
  final Widget header;
  final VoidCallback onRetry;

  static EdgeInsets insets(double width) => EdgeInsets.symmetric(
    horizontal: width < 680 ? RevericSpacing.sm : RevericSpacing.x4l,
    vertical: RevericSpacing.sm,
  );

  @override
  Widget build(BuildContext context) {
    final index = useState(0);
    final panel = useState(_Panel.pages);
    final playing = useState(false);
    final drag = useRef(0.0);
    final chosen = useState(report.works.firstOrNull);
    final pages = reportPages(context, report, chosen.value);
    final at = index.value;
    final last = pages.length - 1;
    final slide = pages[at];
    final colors = RevericTheme.colorsOf(context);
    final type = RevericTheme.typographyOf(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final phase = useAppLifecycleState();
    void go(int n) {
      index.value = n.clamp(0, last);
      if (n >= last) {
        playing.value = false;
      }
      panel.value = _Panel.pages;
    }

    void toggle() {
      if (at == last) {
        go(0);
      }
      playing.value = !playing.value;
    }

    void show(_Panel p) {
      playing.value = false;
      panel.value = p;
    }

    useEffect(() {
      if (!playing.value ||
          (phase != null && phase != AppLifecycleState.resumed)) {
        return null;
      }
      final timer = Timer(const Duration(seconds: 9), () => go(at + 1));
      return timer.cancel;
    }, [at, playing.value, phase, last]);
    final inStory = panel.value == _Panel.pages;
    final content = switch (panel.value) {
      _Panel.contents => ListView(
        padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.x4l),
        children: [
          for (final (i, item) in pages.indexed)
            ListTile(
              selected: i == at,
              leading: Text('${i + 1}'.padLeft(2, '0')),
              title: Text(item.label),
              onTap: () => go(i),
            ),
        ],
      ),
      _Panel.card => AnnualCard(
        report: report,
        work: chosen.value,
        onBack: () => show(_Panel.pages),
      ),
      _Panel.pages => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => drag.value = 0,
        onHorizontalDragUpdate: (d) => drag.value += d.delta.dx,
        onHorizontalDragEnd: (d) {
          final speed = d.primaryVelocity ?? 0;
          if (speed.abs() > 80 || drag.value.abs() > 48) {
            go(at + ((speed.abs() > 80 ? speed : drag.value) < 0 ? 1 : -1));
          }
        },
        child: AnimatedSwitcher(
          duration: reduce ? Duration.zero : const Duration(milliseconds: 260),
          child: ReportSlide(
            key: ValueKey(slide.part),
            page: slide,
            report: report,
            work: chosen.value,
            controls: switch (slide.part) {
              ReportPart.cover => RevericButton.primary(
                label: context.t(LocaleKeys.homeAnnualOpen),
                onPressed: () => go(1),
                icon: RevericIcons.arrow_forward,
              ),
              ReportPart.feature when report.works.length > 1 =>
                RevericSelect<String>(
                  label: context.t(LocaleKeys.homeAnnualChoose),
                  value: chosen.value!.id,
                  items: [
                    for (final w in report.works)
                      RevericSelectItem(value: w.id, label: w.title),
                  ],
                  onChanged: (id) {
                    playing.value = false;
                    chosen.value = report.works.firstWhere((w) => w.id == id);
                  },
                ),
              ReportPart.end => Wrap(
                spacing: RevericSpacing.sm,
                runSpacing: RevericSpacing.sm,
                children: [
                  RevericButton.primary(
                    label: context.t(LocaleKeys.homeAnnualCard),
                    icon: RevericIcons.download_simple,
                    onPressed: () => show(_Panel.card),
                  ),
                  RevericButton.text(
                    label: context.t(LocaleKeys.homeAnnualReplay),
                    icon: RevericIcons.arrow_counter_clockwise,
                    onPressed: () => go(0),
                  ),
                ],
              ),
              _ => null,
            },
          ),
        ),
      ),
    };
    return CallbackShortcuts(
      bindings: {
        if (inStory) ...{
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => go(at - 1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
              go(at + 1),
          const SingleActivator(LogicalKeyboardKey.space): toggle,
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (inStory) {
            Navigator.of(context).maybePop();
          } else {
            show(_Panel.pages);
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: PopScope(
          canPop: inStory,
          onPopInvokedWithResult: (popped, result) {
            if (!popped && !inStory) {
              show(_Panel.pages);
            }
          },
          child: LayoutBuilder(
            builder: (context, size) {
              return Padding(
                padding: insets(size.maxWidth),
                child: Column(
                  children: [
                    header,
                    if (report.missing > 0)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              context.t(
                                LocaleKeys.homeAnnualPartial,
                                namedArgs: {'n': '${report.missing}'},
                              ),
                              style: type.uiSmall.copyWith(color: colors.error),
                            ),
                          ),
                          RevericButton.text(
                            label: context.t(LocaleKeys.commonRetry),
                            onPressed: onRetry,
                          ),
                        ],
                      ),
                    Expanded(child: content),
                    if (panel.value == _Panel.contents)
                      RevericButton.text(
                        label: context.t(LocaleKeys.commonBack),
                        icon: RevericIcons.arrow_back,
                        onPressed: () => show(_Panel.pages),
                      )
                    else if (inStory)
                      Row(
                        children: [
                          RevericIconButton(
                            icon: RevericIcons.list_alt_outlined,
                            tooltip: context.t(LocaleKeys.homeAnnualContents),
                            onPressed: () => show(_Panel.contents),
                          ),
                          RevericIconButton(
                            icon: playing.value
                                ? RevericIcons.pause
                                : RevericIcons.play_arrow,
                            tooltip: context.t(
                              playing.value
                                  ? LocaleKeys.homeAnnualPause
                                  : LocaleKeys.homeAnnualPlay,
                            ),
                            onPressed: toggle,
                          ),
                          Expanded(
                            child: Row(
                              children: [
                                for (var i = 0; i < pages.length; i++)
                                  Expanded(
                                    child: Semantics(
                                      label: pages[i].label,
                                      button: true,
                                      selected: i == at,
                                      child: InkWell(
                                        onTap: () => go(i),
                                        child: SizedBox(
                                          height: RevericSizes.touchTargetSize,
                                          child: Center(
                                            child: Container(
                                              height: RevericSpacing.xxs,
                                              margin:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 1,
                                                  ),
                                              color: i <= at
                                                  ? colors.accentAmber
                                                  : colors.textPrimary
                                                        .withValues(alpha: .22),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          RevericIconButton(
                            icon: RevericIcons.arrow_back,
                            tooltip: context.t(LocaleKeys.homeAnnualPrev),
                            onPressed: at == 0 ? null : () => go(at - 1),
                          ),
                          Text(
                            '${at + 1} / ${pages.length}',
                            style: type.uiSmallSemibold.copyWith(
                              color: colors.textPrimary,
                            ),
                          ),
                          RevericIconButton(
                            icon: at == last
                                ? RevericIcons.arrow_counter_clockwise
                                : RevericIcons.arrow_forward,
                            tooltip: context.t(
                              at == last
                                  ? LocaleKeys.homeAnnualReplay
                                  : LocaleKeys.homeAnnualNext,
                            ),
                            onPressed: () => go(at == last ? 0 : at + 1),
                          ),
                        ],
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
