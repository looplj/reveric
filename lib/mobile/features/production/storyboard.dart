// 职责: 按当前剧集的场次展示分镜，从分镜定位画布节点或返回剧本原文。
// 关联文件:
//   lib/mobile/features/production/workspace_page.dart
//   lib/shared/widgets/production/region.dart
//   lib/shared/providers/storyboard.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/database/app_database.dart' show Novel;
import '../../../shared/database/novel_content_database.dart'
    show ProductionClipRow;
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/screenplay.dart';
import '../../../shared/models/storyboard/prompt.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/providers/storyboard.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/production/support.dart';
import '../../../shared/widgets/screenplay/labels.dart';

class MobileProductionStoryboard extends HookConsumerWidget {
  const MobileProductionStoryboard({
    super.key,
    required this.novel,
    required this.episodeId,
    required this.focusedClipId,
    required this.onProduce,
    required this.onSource,
  });

  final Novel novel;
  final String episodeId;
  final String? focusedClipId;
  final ValueChanged<String> onProduce;
  final Future<void> Function(String sceneId)? onSource;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scenes = ref.watch(
      screenplayScenesProvider(localWorkRef(novel.id), episodeId),
    );
    final shots = ref.watch(
      storyboardShotsProvider((
        work: localWorkRef(novel.id),
        episodeId: episodeId,
      )),
    );
    final controller = useScrollController(keepScrollOffset: false);
    final byId = {
      for (final scene in scenes.value ?? const <ScreenplaySceneSummary>[])
        scene.id: scene,
    };
    final groups = <String, List<ProductionClipRow>>{
      for (final id in byId.keys) id: [],
    };
    for (final shot in shots.value ?? const <ProductionClipRow>[]) {
      groups.putIfAbsent(shot.sceneId!, () => []).add(shot);
    }
    final rows = [
      for (final group in groups.entries) ...[
        (scene: byId[group.key], clip: null, number: group.value.length),
        for (final (i, clip) in group.value.indexed)
          (scene: byId[group.key], clip: clip, number: i + 1),
      ],
    ];
    final extent =
        MediaQuery.textScalerOf(context).scale(RevericSizes.touchTargetSize) +
        RevericSpacing.x4l;
    final ready = scenes.hasValue && shots.hasValue;
    // 只在进入分镜时定位，后续任务更新不抢走用户的滚动位置。
    useEffect(() {
      if (!ready || focusedClipId == null) {
        return null;
      }
      final index = rows.indexWhere((row) => row.clip?.id == focusedClipId);
      if (index < 0) {
        return null;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (controller.hasClients) {
          controller.jumpTo(
            (index * extent).clamp(0.0, controller.position.maxScrollExtent),
          );
        }
      });
      return null;
    }, [ready, focusedClipId, novel.id, episodeId]);

    if (!ready) {
      return scenes.hasError || shots.hasError
          ? Center(
              child: RevericPlaceholder.error(
                title: context.t(LocaleKeys.storyboardError),
              ),
            )
          : const Center(child: CircularProgressIndicator());
    }
    if (rows.isEmpty) {
      return Center(
        child: RevericPlaceholder.empty(
          icon: RevericIcons.film_slate,
          title: context.t(LocaleKeys.storyboardNoScenes),
        ),
      );
    }
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return ListView.builder(
      controller: controller,
      padding: const EdgeInsets.fromLTRB(
        RevericSpacing.lg,
        RevericSpacing.xs,
        RevericSpacing.lg,
        RevericSizes.touchTargetSize,
      ),
      itemExtent: extent,
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final (:scene, :clip, :number) = rows[index];
        if (clip == null) {
          final title = scene == null
              ? context.t(LocaleKeys.storyboardSourceMissing)
              : [
                  screenplaySceneLabel(context, scene),
                  scene.title.trim(),
                  scene.timeLabel.trim(),
                ].where((part) => part.isNotEmpty).join(' · ');
          return Row(
            children: [
              Expanded(
                child: Text(
                  number == 0
                      ? '$title · ${context.t(LocaleKeys.productionSceneEmpty)}'
                      : title,
                  style: typo.uiSemibold,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (scene != null && onSource != null)
                RevericIconButton(
                  icon: RevericIcons.file_text,
                  tooltip: context.t(LocaleKeys.storyboardSource),
                  onPressed: () =>
                      productionRun(context, () => onSource!(scene.id)),
                ),
            ],
          );
        }
        final focused = focusedClipId == clip.id;
        final label = '${scene?.sceneNumber ?? '?'}.$number';
        final prompt = StoryboardPrompt.parse(clip.prompt).plainText;
        final duration = clip.durationMs;
        return Material(
          color: focused ? colors.surfaceContainerHigh : colors.surface,
          child: InkWell(
            onTap: () => onProduce(clip.id),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: RevericSpacing.lg,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '$label  ${clip.title.isEmpty ? context.t(LocaleKeys.commonUntitled) : clip.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: typo.uiSemibold.copyWith(
                            color: focused ? colors.accent : colors.textPrimary,
                          ),
                        ),
                        if (prompt.isNotEmpty)
                          Text(
                            prompt,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: typo.uiSmall.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (duration != null)
                    Text(
                      context.t(
                        LocaleKeys.productionSeconds,
                        namedArgs: {
                          'seconds': '${duration / 1000}'.replaceFirst(
                            RegExp(r'\.0$'),
                            '',
                          ),
                        },
                      ),
                      style: typo.uiSmall,
                    ),
                  if (clip.adoptedAssetId != null)
                    Tooltip(
                      message: context.t(LocaleKeys.productionSelected),
                      child: RevericIcon(
                        RevericIcons.check_circle,
                        color: colors.accent,
                      ),
                    ),
                  const SizedBox(width: RevericSpacing.md),
                  const RevericIcon(RevericIcons.chevron_right),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
