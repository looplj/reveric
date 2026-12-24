// 职责: 组合继续写作卡、故事简介与按季分组的分集入口。
// 关联文件:
//   lib/mobile/features/screenplay/editor_page.dart
//   lib/mobile/features/screenplay/overview_cards.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/zh-CN/common.json
//   assets/translations/en/common.json
//   lib/shared/models/novel_type.dart
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/state-management.md

import 'dart:async';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/database/novel_content_database.dart'
    show ScreenplayEpisodeRow, ScreenplaySeasonRow;
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/novel_type.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/providers/work_resume.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/providers/screenplay_workspace_state_provider.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import 'episode_card.dart';
import 'overview_cards.dart';
import 'support.dart';

class MobileScreenplayOverview extends ConsumerWidget {
  const MobileScreenplayOverview({
    super.key,
    required this.novel,
    required this.screenplayId,
    required this.selection,
    required this.seasons,
    required this.episodes,
  });
  final Novel novel;
  final String? screenplayId;
  final MobileScreenplaySelection selection;
  final List<ScreenplaySeasonRow> seasons;
  final List<ScreenplayEpisodeRow> episodes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = selection.work;
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final source = novel.sourceNovelId == null
        ? null
        : ref
              .watch(
                novelProvider((
                  source: work.source,
                  workId: novel.sourceNovelId!,
                )),
              )
              .value;
    final id = screenplayId;
    final overview = id == null
        ? null
        : ref.watch(screenplayOverviewProvider(work, id));
    final episodesBySeason = groupBy(episodes, (episode) => episode.seasonId);
    // 与书架共用当前设备的继续写作落点，远程概览不下载整集正文。
    final resume = episodes.isEmpty
        ? null
        : ref.watch(screenplayResumeProvider(work)).value;
    final current =
        episodes
            .where(
              (row) =>
                  row.id == (resume?.episodeId ?? selection.state.episodeId),
            )
            .firstOrNull ??
        episodes.firstOrNull;

    Future<void> deleteEpisode(ScreenplayEpisodeRow episode) async {
      final confirmed = await showConfirmDialog(
        context,
        title: context.t(LocaleKeys.commonDelete),
        message: context.t(LocaleKeys.screenplayConfirmDelete),
        variant: ConfirmDialogVariant.warning,
      );
      if (!confirmed || !context.mounted) {
        return;
      }
      final commands = await ref.read(screenplayCommandsProvider(work).future);
      await commands.deleteEpisode((work: work, episodeId: episode.id));
      if (!context.mounted) {
        return;
      }
      await ref
          .read(screenplayWorkspaceStateControllerProvider(work).notifier)
          .reconcile();
    }

    return ListView(
      key: const PageStorageKey('screenplay-overview'),
      padding: const EdgeInsets.all(RevericSpacing.x2l),
      children: [
        if (current != null) ...[
          MobileScreenplayContinueCard(
            episode: current,
            scene: resume?.scene,
            quote: resume?.excerpt,
            onOpen: () =>
                selection.openScript(current, sceneId: resume?.scene?.id),
          ),
          const SizedBox(height: RevericSpacing.md),
        ],
        MobileScreenplayIntroCard(
          novel: novel,
          source: work.source,
          overview: overview,
          chips: [
            _sourceRelationshipLabel(context, novel: novel, source: source),
            if (seasons.length > 1)
              context.t(
                LocaleKeys.screenplaySeasonCount,
                namedArgs: {'count': '${seasons.length}'},
              ),
            context.t(
              LocaleKeys.screenplayEpisodeCount,
              namedArgs: {'count': '${episodes.length}'},
            ),
          ],
        ),
        const SizedBox(height: RevericSpacing.x2l),
        if (seasons.length <= 1)
          Padding(
            padding: const EdgeInsets.only(bottom: RevericSpacing.md),
            child: Text(
              context.t(LocaleKeys.screenplayEpisodes),
              style: typo.uiSemibold,
            ),
          ),
        for (final season in seasons) ...[
          if (seasons.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: RevericSpacing.md),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      mobileSeasonLabel(context, season),
                      style: typo.uiSemibold,
                    ),
                  ),
                  Text(
                    '${episodesBySeason[season.id]?.length ?? 0}${season.plannedEpisodeCount == null ? '' : '/${season.plannedEpisodeCount}'}',
                    style: typo.uiSmall.copyWith(color: colors.textMuted),
                  ),
                ],
              ),
            ),
          for (final episode
              in episodesBySeason[season.id] ?? const <ScreenplayEpisodeRow>[])
            Padding(
              padding: const EdgeInsets.only(bottom: RevericSpacing.md),
              child: MobileScreenplayEpisodeCard(
                work: work,
                episode: episode,
                isCurrent: episode.id == current?.id,
                showStoryboardProgress: selection.canEdit,
                onTap: () => selection.select(episode, openScript: true),
                onDelete:
                    selection.canEdit &&
                        (episodesBySeason[season.id]?.length ?? 0) > 1
                    ? () => unawaited(deleteEpisode(episode))
                    : null,
              ),
            ),
        ],
      ],
    );
  }
}

String _sourceRelationshipLabel(
  BuildContext context, {
  required Novel novel,
  required Novel? source,
}) {
  if (novel.sourceNovelId == null) {
    return switch (novel.type) {
      novelTypeAdaptation => context.t(LocaleKeys.libraryNovelTypeAdaptation),
      novelTypeSequel => context.t(LocaleKeys.libraryNovelTypeSequel),
      novelTypeFanfic => context.t(LocaleKeys.libraryNovelTypeFanfic),
      novelTypeDerivative => context.t(LocaleKeys.libraryNovelTypeDerivative),
      _ => context.t(LocaleKeys.screenplayOriginal),
    };
  }
  if (source == null) {
    return context.t(LocaleKeys.screenplaySourceUnavailable);
  }
  final args = {'title': source.title};
  return switch (novel.type) {
    novelTypeAdaptation => context.t(
      LocaleKeys.screenplayAdaptedFrom,
      namedArgs: args,
    ),
    novelTypeSequel => context.t(
      LocaleKeys.screenplaySequelTo,
      namedArgs: args,
    ),
    novelTypeFanfic => context.t(
      LocaleKeys.screenplayFanficOf,
      namedArgs: args,
    ),
    novelTypeDerivative => context.t(
      LocaleKeys.screenplayDerivedFrom,
      namedArgs: args,
    ),
    _ => context.t(LocaleKeys.screenplaySourceFrom, namedArgs: args),
  };
}
