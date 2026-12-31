// 职责: 桌面端创作首页 — 一句话输入选择小说/短剧/图像/视频直接开创作，下方展示最近作品快捷入口。
// 关联文件:
//   lib/desktop/pages/home.dart
//   lib/desktop/widgets/desktop_window_frame.dart
//   lib/shared/services/home_quick_create.dart
//   lib/shared/widgets/home/mode_switcher.dart
//   lib/shared/widgets/home/start_composer.dart
//   lib/shared/widgets/home/recent_work_card.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/home.json
//   assets/translations/zh-CN/home.json
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/design-system.md
//   .agents/rules/desktop-window-frame.md
//   .agents/rules/icons.md
//   .agents/rules/i18n.md

import 'dart:math' as math;

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/content_kind.dart';
import '../../../shared/models/novel.dart';
import '../../../shared/services/home_quick_create.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/annual_report/entry.dart';
import '../../../shared/widgets/home/mode_switcher.dart';
import '../../../shared/widgets/home/recent_work_card.dart';
import '../../../shared/widgets/home/start_composer.dart';
import '../ai/model/mode_model_selector.dart';
import '../desktop_window_frame.dart';

const double _heroMaxWidth = 760;
const double _recentMaxWidth = 960;
const int _desktopRecentLimit = 6;

class HomeStartPanel extends HookConsumerWidget {
  const HomeStartPanel({
    super.key,
    required this.novelsAsync,
    required this.onStartCreate,
    required this.onOpenNovel,
    required this.onOpenLibrary,
    required this.onOpenModelSettings,
    this.pickAttachments,
  });

  final AsyncValue<List<Novel>> novelsAsync;
  final HomeStartSubmitCallback onStartCreate;
  final ValueSetter<Novel> onOpenNovel;
  final ValueSetter<String> onOpenLibrary;
  final VoidCallback onOpenModelSettings;
  final HomeAttachmentPickerCallback? pickAttachments;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = useState(HomeCreationMode.novel);
    final works = novelsAsync.maybeWhen(
      data: (list) => list.active.sortedForShelf(LibrarySortOrder.updated),
      orElse: () => const <Novel>[],
    );
    final recentWorks = works.take(_desktopRecentLimit).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final hasRecent = recentWorks.isNotEmpty;
        final topSpacer = hasRecent
            ? math.max(RevericSpacing.x4l, constraints.maxHeight * 0.12)
            : math.max(RevericSpacing.x5l, constraints.maxHeight * 0.22);

        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            RevericSpacing.x6l,
            DesktopWindowFrame.titleBarHeight + RevericSpacing.lg,
            RevericSpacing.x6l,
            RevericSpacing.x6l,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: math.max(
                0,
                constraints.maxHeight -
                    DesktopWindowFrame.titleBarHeight -
                    RevericSpacing.x6l -
                    RevericSpacing.lg,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                SizedBox(height: topSpacer),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: _heroMaxWidth),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      _HeroHeader(
                        mode: mode.value,
                        onModeChanged: (next) => mode.value = next,
                      ),
                      const SizedBox(height: RevericSpacing.x3l),
                      HomeStartComposer(
                        mode: mode.value,
                        onSubmit: onStartCreate,
                        onOpenModelSettings: onOpenModelSettings,
                        modelSelectorBuilder: (models, maxWidth) =>
                            AiModeModelSelector(
                              models: models,
                              compactMaxWidth: maxWidth,
                            ),
                        desktop: true,
                        pickAttachments: pickAttachments,
                      ),
                      const AnnualReportEntry(seasonal: true),
                    ],
                  ),
                ),
                if (hasRecent) ...[
                  const SizedBox(height: RevericSpacing.x6l),
                  ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: _recentMaxWidth,
                    ),
                    child: _DesktopRecentWorksSection(
                      recentWorks: recentWorks,
                      allWorks: works,
                      onOpenNovel: onOpenNovel,
                      onOpenLibrary: onOpenLibrary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HeroHeader extends StatelessWidget {
  const _HeroHeader({required this.mode, required this.onModeChanged});

  final HomeCreationMode mode;
  final ValueChanged<HomeCreationMode> onModeChanged;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final prefix = context.t(LocaleKeys.homeStartHeadlinePrefix);
    final suffix = context.t(LocaleKeys.homeStartHeadlineSuffix);

    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: RevericSpacing.lg,
      runSpacing: RevericSpacing.md,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            RevericIcon(
              RevericIcons.auto_awesome,
              size: 26,
              color: colors.accentAmber,
            ),
            const SizedBox(width: RevericSpacing.sm),
            Text(
              prefix,
              style: typo.heading2.copyWith(
                color: colors.textPrimary,
                fontSize: 28,
              ),
            ),
          ],
        ),
        HomeModeSwitcher(mode: mode, onChanged: onModeChanged),
        if (suffix.isNotEmpty)
          Text(
            suffix,
            style: typo.heading2.copyWith(
              color: colors.textPrimary,
              fontSize: 28,
            ),
          ),
      ],
    );
  }
}

class _DesktopRecentWorksSection extends StatelessWidget {
  const _DesktopRecentWorksSection({
    required this.recentWorks,
    required this.allWorks,
    required this.onOpenNovel,
    required this.onOpenLibrary,
  });

  final List<Novel> recentWorks;
  final List<Novel> allWorks;
  final ValueSetter<Novel> onOpenNovel;
  final ValueSetter<String> onOpenLibrary;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final novelCount = allWorks
        .where((w) => w.contentKind == contentKindNovel)
        .length;
    final screenplayCount = allWorks
        .where((w) => w.contentKind == contentKindScreenplay)
        .length;
    final canvasCount = allWorks
        .where((w) => w.contentKind == contentKindCanvas)
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              context.t(LocaleKeys.homeRecentWorks),
              style: typo.uiSemibold.copyWith(color: colors.textSecondary),
            ),
            const Spacer(),
            Wrap(
              spacing: RevericSpacing.md,
              children: [
                if (novelCount > 0)
                  _LibraryQuickLink(
                    label:
                        '${context.t(LocaleKeys.libraryContentKindNovel)} ($novelCount)',
                    onTap: () => onOpenLibrary(contentKindNovel),
                  ),
                if (screenplayCount > 0)
                  _LibraryQuickLink(
                    label:
                        '${context.t(LocaleKeys.libraryContentKindScreenplay)} ($screenplayCount)',
                    onTap: () => onOpenLibrary(contentKindScreenplay),
                  ),
                if (canvasCount > 0)
                  _LibraryQuickLink(
                    label:
                        '${context.t(LocaleKeys.libraryContentKindCanvas)} ($canvasCount)',
                    onTap: () => onOpenLibrary(contentKindCanvas),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: RevericSpacing.lg),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 820
                ? 3
                : constraints.maxWidth >= 520
                ? 2
                : 1;
            const gap = RevericSpacing.lg;
            final cardWidth =
                (constraints.maxWidth - gap * (columns - 1)) / columns;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final work in recentWorks)
                  SizedBox(
                    width: cardWidth,
                    child: HomeRecentWorkCard(
                      work: work,
                      onTap: () => onOpenNovel(work),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _LibraryQuickLink extends StatelessWidget {
  const _LibraryQuickLink({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(RevericRadius.small),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.xs,
            vertical: RevericSpacing.xxs,
          ),
          child: Text(
            label,
            style: typo.uiSmall.copyWith(color: colors.textMuted),
          ),
        ),
      ),
    );
  }
}
