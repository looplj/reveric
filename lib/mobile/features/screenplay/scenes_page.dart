// 职责: 移动端场次页 — 用信息卡而非宽表完成建场、排场、场景标题编辑和确认删除。
// 关联文件:
//   lib/shared/widgets/screenplay/scene_properties.dart
//   lib/mobile/features/screenplay/script_page.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/services/screenplay_service.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/zh-CN/common.json
//   assets/translations/en/common.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/database/app_database.dart';
import '../../../shared/database/novel_content_database.dart' show Location;
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/screenplay.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/maps_providers.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/providers/screenplay_workspace_state_provider.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/models/screenplay_workspace_state.dart';
import '../../../shared/widgets/screenplay/chips.dart';
import '../../../shared/widgets/screenplay/labels.dart';
import 'support.dart';
import '../../../shared/widgets/screenplay/scene_properties.dart';
import '../../../shared/widgets/screenplay/emotion_badges.dart';

class MobileScreenplayScenesPage extends ConsumerWidget {
  const MobileScreenplayScenesPage({super.key, required this.novel});

  final Novel novel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = novel.contentDatabasePath!;
    final work = localWorkRef(novel.id);
    final provider = screenplayWorkspaceStateControllerProvider(work);
    final workspace = ref.watch(provider);
    final episodeId = workspace.episodeId;
    final scenes = episodeId == null
        ? const <ScreenplaySceneSummary>[]
        : ref.watch(screenplayScenesProvider(work, episodeId)).value ??
              const <ScreenplaySceneSummary>[];
    final writer = screenplaySceneCommandsProvider(work).future;

    Future<void> add() async {
      if (episodeId == null) {
        return;
      }
      final queries = await ref.read(screenplayQueriesProvider(work).future);
      final episode = await queries.getEpisode((
        work: work,
        episodeId: episodeId,
      ));
      if (episode == null || !context.mounted) {
        return;
      }
      final commands = await ref.read(writer);
      final id = await commands.createScene((
        work: work,
        episodeId: episodeId,
      ), screenplayId: episode.screenplayId);
      if (!context.mounted || ref.read(provider).episodeId != episodeId) {
        return;
      }
      ref
          .read(provider.notifier)
          .update(ref.read(provider).copyWith(sceneId: id));
    }

    void open(ScreenplaySceneSummary scene) {
      ref
          .read(provider.notifier)
          .update(
            workspace.copyWith(
              sceneId: scene.id,
              section: ScreenplayWorkspaceSection.script,
            ),
          );
    }

    final locations =
        ref.watch(locationsProvider(path)).value ?? const <Location>[];
    final names = {
      for (final location in locations) location.id: location.name,
    };

    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    final appearances = episodeId == null
        ? const <ScreenplayAppearanceMatrixRow>[]
        : ref
                  .watch(screenplayAppearanceMatrixProvider(work, episodeId))
                  .value ??
              const <ScreenplayAppearanceMatrixRow>[];
    Future<void> actions(ScreenplaySceneSummary scene, int index) async {
      final action = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (context) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(bottom: RevericSpacing.x5l),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  title: Text(context.t(LocaleKeys.screenplayEditScript)),
                  onTap: () => Navigator.pop(context, 'script'),
                ),
                ListTile(
                  enabled: index > 0,
                  title: Text(context.t(LocaleKeys.screenplayMoveUp)),
                  onTap: () => Navigator.pop(context, 'up'),
                ),
                ListTile(
                  enabled: index + 1 < scenes.length,
                  title: Text(context.t(LocaleKeys.screenplayMoveDown)),
                  onTap: () => Navigator.pop(context, 'down'),
                ),
              ],
            ),
          ),
        ),
      );
      if (!context.mounted) {
        return;
      }
      if (action == 'script') {
        open(scene);
      }
      final target = (work: work, sceneId: scene.id);
      if (action == 'up' && index > 0) {
        final commands = await ref.read(writer);
        await commands.moveSceneBefore(target, scenes[index - 1].id);
      }
      if (action == 'down' && index + 1 < scenes.length) {
        final commands = await ref.read(writer);
        await commands.moveSceneAfter(target, scenes[index + 1].id);
      }
    }

    return ListView(
      key: PageStorageKey('scenes-$episodeId'),
      padding: const EdgeInsets.all(RevericSpacing.x2l),
      children: [
        if (scenes.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: RevericSpacing.x4l),
            child: MobileScreenplayEmpty(
              icon: RevericIcons.category_outlined,
              label: context.t(LocaleKeys.screenplayNoScenes),
            ),
          ),
        for (var index = 0; index < scenes.length; index++)
          Padding(
            padding: const EdgeInsets.only(bottom: RevericSpacing.md),
            child: Dismissible(
              key: ValueKey(scenes[index].id),
              direction: DismissDirection.endToStart,
              confirmDismiss: (_) => showConfirmDialog(
                context,
                title: context.t(LocaleKeys.commonDelete),
                message: context.t(LocaleKeys.screenplayConfirmDelete),
                variant: ConfirmDialogVariant.warning,
              ),
              onDismissed: (_) async {
                final commands = await ref.read(writer);
                await commands.deleteScene((
                  work: work,
                  sceneId: scenes[index].id,
                ));
                if (context.mounted) {
                  await ref.read(provider.notifier).reconcile();
                }
              },
              background: Container(color: colors.deletionBg),
              child: MobileScreenplayCard(
                onTap: () => showMobileScreenplaySceneSheet(
                  context,
                  novel: novel,
                  scene: scenes[index],
                ),
                onLongPress: () => actions(scenes[index], index),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${scenes[index].sceneNumber}、${screenplaySceneTitle(context, scenes[index], locationNames: names)}',
                            style: typo.body.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Flexible(
                          child: SceneEmotionBadges(
                            emotion: scenes[index].emotion,
                          ),
                        ),
                        const RevericIcon(RevericIcons.chevron_right, size: 18),
                      ],
                    ),
                    Text(
                      screenplaySceneHeading(
                        context,
                        scenes[index],
                        locationNames: names,
                      ),
                      style: typo.uiTiny.copyWith(color: colors.textMuted),
                    ),
                    if (scenes[index].synopsis.isNotEmpty) ...[
                      const SizedBox(height: RevericSpacing.sm),
                      Text(
                        scenes[index].synopsis,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: typo.bodySmall.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: RevericSpacing.sm),
                    Wrap(
                      spacing: RevericSpacing.xs,
                      runSpacing: RevericSpacing.xs,
                      children: [
                        ScreenplayStageBadge(stage: scenes[index].stage),
                        ScreenplayPagesText(
                          pageEighths: scenes[index].pageEighths,
                        ),
                        ScreenplayChip(
                          label: context.t(
                            LocaleKeys.screenplayPeopleUnit,
                            namedArgs: {
                              'count':
                                  '${appearances.where((a) => a.sceneId == scenes[index].id).firstOrNull?.characterIds.length ?? 0}',
                            },
                          ),
                          icon: RevericIcons.person,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        OutlinedButton.icon(
          onPressed: episodeId == null ? null : add,
          icon: const RevericIcon(RevericIcons.add, size: 18),
          label: Text(
            context.t(LocaleKeys.screenplayAddScene),
            style: typo.uiSemibold,
          ),
        ),
      ],
    );
  }
}

Future<void> showMobileScreenplaySceneSheet(
  BuildContext context, {
  required Novel novel,
  required ScreenplaySceneSummary scene,
}) => showSceneProperties(
  context,
  novelId: novel.id,
  databasePath: novel.contentDatabasePath!,
  episodeId: scene.episodeId,
  sceneId: scene.id,
  mobile: true,
);
