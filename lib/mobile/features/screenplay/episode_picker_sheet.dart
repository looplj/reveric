// 职责: 移动端分集选择 Sheet — 选择、新增、移动或确认删除当前季分集，并提供低频季管理入口。
// 关联文件:
//   lib/mobile/features/screenplay/editor_page.dart
//   lib/mobile/features/screenplay/episode_move_sheet.dart
//   lib/mobile/features/screenplay/season_manage_sheet.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/providers/screenplay_workspace_state_provider.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/zh-CN/common.json
//   assets/translations/en/common.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../shared/components/reveric_select.dart';
import '../../../shared/database/app_database.dart';
import '../../../shared/database/novel_content_database.dart'
    show ScreenplayEpisodeRow, ScreenplaySeasonRow;
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/providers/screenplay_workspace_state_provider.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import 'episode_move_sheet.dart';
import 'season_manage_sheet.dart';
import 'support.dart';

Future<void> showMobileScreenplayEpisodePicker(
  BuildContext context, {
  required Novel novel,
  required MobileScreenplaySelection selection,
  required String screenplayId,
  required Future<bool> Function() onFlush,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => FractionallySizedBox(
      heightFactor: 0.75,
      child: _EpisodePickerSheet(
        novel: novel,
        selection: selection,
        screenplayId: screenplayId,
        onFlush: onFlush,
      ),
    ),
  );
}

class _EpisodePickerSheet extends HookConsumerWidget {
  const _EpisodePickerSheet({
    required this.novel,
    required this.selection,
    required this.screenplayId,
    required this.onFlush,
  });

  final Novel novel;
  final MobileScreenplaySelection selection;
  final String screenplayId;
  final Future<bool> Function() onFlush;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = selection.work;
    final canEdit = selection.canEdit;
    final stateProvider = screenplayWorkspaceStateControllerProvider(work);
    final workspace = canEdit ? ref.watch(stateProvider) : selection.state;
    final selectedSeason = useState(workspace.seasonId);
    final seasonId = canEdit ? workspace.seasonId : selectedSeason.value;
    final seasons =
        ref.watch(screenplaySeasonsProvider(work, screenplayId)).value ??
        const <ScreenplaySeasonRow>[];
    final season = seasons.where((row) => row.id == seasonId).firstOrNull;
    final episodes =
        ref
            .watch(screenplayEpisodesOfScreenplayProvider(work, screenplayId))
            .value
            ?.where((row) => row.seasonId == seasonId)
            .toList() ??
        const <ScreenplayEpisodeRow>[];

    Future<void> select(ScreenplayEpisodeRow episode) async {
      if (!await onFlush() || !context.mounted) {
        return;
      }
      selection.select(episode);
      Navigator.of(context).pop();
    }

    Future<void> addEpisode() async {
      if (season == null || !await onFlush() || !context.mounted) {
        return;
      }
      final commands = await ref.read(screenplayCommandsProvider(work).future);
      final id = await commands.createEpisode((
        work: work,
        seasonId: season.id,
      ));
      if (!context.mounted) {
        return;
      }
      ref
          .read(stateProvider.notifier)
          .update(workspace.copyWith(episodeId: id, clearSceneId: true));
      if (context.mounted) {
        Navigator.of(context).pop();
      }
    }

    Future<void> addSeason() async {
      if (!await onFlush() || !context.mounted) {
        return;
      }
      final commands = await ref.read(screenplayCommandsProvider(work).future);
      final created = await commands.createSeason((
        work: work,
        screenplayId: screenplayId,
      ));
      if (!context.mounted) {
        return;
      }
      ref
          .read(stateProvider.notifier)
          .update(
            workspace.copyWith(
              seasonId: created.seasonId,
              episodeId: created.episodeId,
              clearSceneId: true,
            ),
          );
      if (context.mounted) {
        Navigator.of(context).pop();
      }
    }

    Future<bool> confirmDelete(ScreenplayEpisodeRow episode) async {
      if (episodes.length == 1 || !await onFlush() || !context.mounted) {
        return false;
      }
      return showConfirmDialog(
        context,
        title: context.t(LocaleKeys.commonDelete),
        message: context.t(LocaleKeys.screenplayConfirmDelete),
        variant: ConfirmDialogVariant.warning,
      );
    }

    return Column(
      children: [
        MobileScreenplaySectionHeader(
          title: context.t(LocaleKeys.screenplayEpisodes),
          subtitle: !canEdit || season == null
              ? null
              : mobileSeasonLabel(context, season),
          trailing: !canEdit
              ? null
              : IconButton(
                  onPressed: addEpisode,
                  icon: const RevericIcon(RevericIcons.add, size: 20),
                ),
        ),
        // 季管理里整行点击就是切季，所以这里不再先弹一层「选择季」。
        // 先关掉本层再开管理层 —— 两层 bottom sheet 叠着，上面那层的标题
        // 会压住下面那层的标题。
        if (!canEdit && seasons.length > 1)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
            child: RevericSelect<String>(
              value: season?.id,
              items: [
                for (final row in seasons)
                  RevericSelectItem(
                    value: row.id,
                    label: mobileSeasonLabel(context, row),
                  ),
              ],
              onChanged: (id) => selectedSeason.value = id,
            ),
          )
        else if (canEdit && seasons.length > 1)
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              showMobileScreenplaySeasonManager(
                context,
                novel: novel,
                screenplayId: screenplayId,
                onFlush: onFlush,
              );
            },
            child: Text(context.t(LocaleKeys.screenplayManageSeasons)),
          )
        // 单季不显示季层，规划集数从「本季设置」直接进表单。
        else if (canEdit && season != null)
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              showMobileScreenplaySeasonManager(
                context,
                novel: novel,
                screenplayId: screenplayId,
                onFlush: onFlush,
                editSeasonId: season.id,
              );
            },
            child: Text(context.t(LocaleKeys.screenplayEditSeason)),
          ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.md),
            itemCount: episodes.length,
            itemBuilder: (context, index) {
              final episode = episodes[index];
              final tile = ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.md,
                ),
                minTileHeight: 52,
                selected: episode.id == workspace.episodeId,
                title: Text(mobileEpisodeLabel(context, episode)),
                trailing: canEdit && seasons.length > 1
                    ? IconButton(
                        tooltip: context.t(LocaleKeys.screenplayEpisodeMove),
                        onPressed: episodes.length == 1
                            ? null
                            : () => unawaited(
                                showMobileScreenplayEpisodeMoveSheet(
                                  context,
                                  novel: novel,
                                  episode: episode,
                                  seasons: seasons,
                                  sourceEpisodes: episodes,
                                  onFlush: onFlush,
                                ),
                              ),
                        icon: const RevericIcon(
                          RevericIcons.shuffle_outlined,
                          size: 18,
                        ),
                      )
                    : null,
                onTap: () => unawaited(select(episode)),
              );
              if (!canEdit) {
                return tile;
              }
              return Dismissible(
                key: ValueKey(episode.id),
                direction: episodes.length > 1
                    ? DismissDirection.endToStart
                    : DismissDirection.none,
                confirmDismiss: (_) => confirmDelete(episode),
                onDismissed: (_) async {
                  final commands = await ref.read(
                    screenplayCommandsProvider(work).future,
                  );
                  await commands.deleteEpisode((
                    work: work,
                    episodeId: episode.id,
                  ));
                  if (context.mounted) {
                    await ref.read(stateProvider.notifier).reconcile();
                  }
                },
                background: _DeleteBackground(
                  label: context.t(LocaleKeys.commonDelete),
                ),
                child: tile,
              );
            },
          ),
        ),
        if (canEdit)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(RevericSpacing.lg),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: addSeason,
                  icon: const RevericIcon(RevericIcons.add, size: 18),
                  label: Text(context.t(LocaleKeys.screenplayAddSeason)),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _DeleteBackground extends StatelessWidget {
  const _DeleteBackground({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Container(
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.x2l),
      color: colors.deletionBg,
      child: Text(label, style: TextStyle(color: colors.error)),
    );
  }
}
