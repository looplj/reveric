// 职责: 在只读和可编辑的剧本场次列表中展示同一张场次信息卡。
// 关联文件:
//   lib/mobile/features/screenplay/scenes_page.dart
//   lib/mobile/features/screenplay/episode_reading.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/screenplay.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/remote_reading.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/screenplay/chips.dart';
import '../../../shared/widgets/screenplay/emotion_badges.dart';
import '../../../shared/widgets/screenplay/labels.dart';
import '../../../shared/widgets/screenplay/scene_properties_form.dart';
import '../../../shared/widgets/screenplay/loading.dart';
import '../../widgets/sheet.dart';
import 'support.dart';

class MobileScreenplaySceneCard extends StatelessWidget {
  const MobileScreenplaySceneCard({
    super.key,
    required this.scene,
    required this.names,
    required this.onTap,
    this.characterCount,
    this.onLongPress,
  });

  final ScreenplaySceneSummary scene;
  final Map<String, String> names;
  final int? characterCount;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return MobileScreenplayCard(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${scene.sceneNumber}、${screenplaySceneTitle(context, scene, locationNames: names)}',
                  style: typo.body.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              Flexible(child: SceneEmotionBadges(emotion: scene.emotion)),
              const RevericIcon(RevericIcons.chevron_right, size: 18),
            ],
          ),
          Text(
            screenplaySceneHeading(context, scene, locationNames: names),
            style: typo.uiTiny.copyWith(color: colors.textMuted),
          ),
          if (scene.synopsis.isNotEmpty) ...[
            const SizedBox(height: RevericSpacing.sm),
            Text(
              scene.synopsis,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: typo.bodySmall.copyWith(color: colors.textSecondary),
            ),
          ],
          const SizedBox(height: RevericSpacing.sm),
          Wrap(
            spacing: RevericSpacing.xs,
            runSpacing: RevericSpacing.xs,
            children: [
              ScreenplayStageBadge(stage: scene.stage),
              ScreenplayPagesText(pageEighths: scene.pageEighths),
              if (characterCount != null)
                ScreenplayChip(
                  label: context.t(
                    LocaleKeys.screenplayPeopleUnit,
                    namedArgs: {'count': '$characterCount'},
                  ),
                  icon: RevericIcons.person,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 属性入口与本机一致，远程只展示已同步的场次信息。
Future<void> showReadonlySceneProperties(
  BuildContext context,
  WorkRef work,
  ScreenplaySceneSummary scene,
  Map<String, String> locations, {
  VoidCallback? onOpenScript,
}) async {
  final open = await showMobileSheet<bool>(
    context: context,
    builder: (_) => Consumer(
      builder: (context, ref, _) {
        final details = ref.watch(
          remoteSceneDetailsProvider((work: work, sceneId: scene.id)),
        );
        final extra = details.value;
        if (details.hasError ||
            (details.hasValue && extra?.episodeId != scene.episodeId)) {
          return MobileSheetScaffold(
            header: MobileSheetHeader.closable(
              title: context.t(LocaleKeys.screenplaySceneProperties),
              onClose: () => Navigator.of(context).pop(),
            ),
            child: Padding(
              padding: const EdgeInsets.all(RevericSpacing.x2l),
              child: Text(context.t(LocaleKeys.commonLoadFailed)),
            ),
          );
        }
        if (extra == null) {
          return const ScreenplayLoading();
        }
        return ScenePropertiesForm.readOnly(
          sceneId: scene.id,
          snapshot: (
            scene: scene,
            events: extra.events,
            cast: extra.cast,
            locations: locations,
          ),
          onOpenScript: onOpenScript == null
              ? null
              : () => Navigator.of(context).pop(true),
        );
      },
    ),
  );
  if (open == true && context.mounted) {
    onOpenScript?.call();
  }
}
