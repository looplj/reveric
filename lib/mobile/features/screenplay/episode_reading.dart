// 职责: 用同一份分集数据展示只读剧本正文或场次列表与详情。
// 关联文件:
//   lib/mobile/features/screenplay/editor_page.dart
//   lib/shared/providers/screenplay_scene_providers.dart
//   lib/shared/widgets/screenplay/readonly_element.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md
//   .agents/rules/design-system.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/maps_providers.dart';
import '../../../shared/providers/novel_providers.dart';
import '../../../shared/providers/screenplay_providers.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/screenplay/labels.dart';
import '../../../shared/widgets/screenplay/loading.dart';
import '../../../shared/widgets/screenplay/readonly_element.dart';
import '../../../shared/widgets/screenplay/text_styles.dart';
import '../../widgets/section_scaffold.dart';
import '../../widgets/sheet.dart';
import 'scene_card.dart';
import 'support.dart';

class EpisodeReading extends HookConsumerWidget {
  const EpisodeReading({super.key, required this.target, required this.scenes});
  final EpisodeRef target;
  final bool scenes;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final work = target.work;
    final preview = ref.watch(
      screenplayEpisodeScriptPreviewProvider(work, target.episodeId),
    );
    final rows = preview.value;
    final (needsCast, needsPlaces) = useMemoized(
      () => (
        rows?.any(
              (row) =>
                  row.elements.any((element) => element.characterId != null),
            ) ??
            false,
        rows?.any((row) => row.scene.locationId != null) ?? false,
      ),
      [rows],
    );
    final cast = needsCast ? ref.watch(characterProfilesProvider(work)) : null;
    final places = needsPlaces ? ref.watch(locationsProvider(work)) : null;
    for (final result in [preview, ?cast, ?places]) {
      if (result.hasError && !result.hasValue) {
        return Center(
          child: RevericPlaceholder.error(
            title: context.t(LocaleKeys.commonLoadFailed),
          ),
        );
      }
      if (!result.hasValue) {
        return const ScreenplayLoading();
      }
    }
    if (rows == null || rows.isEmpty) {
      return MobileScreenplayEmpty(
        icon: RevericIcons.description_outlined,
        label: context.t(LocaleKeys.screenplayNoScenes),
      );
    }
    final names = {
      if (cast != null)
        for (final profile in cast.requireValue) profile.id: profile.name,
    };
    final locations = {
      if (places != null)
        for (final place in places.requireValue) place.id: place.name,
    };
    final styles = ScreenplayTextStyles.of(context);
    final accent = RevericTheme.colorsOf(context).accent;

    return ListView.separated(
      key: ValueKey((target, scenes)),
      padding: mobileSectionListPadding,
      itemCount: rows.length,
      separatorBuilder: (_, _) =>
          SizedBox(height: scenes ? RevericSpacing.md : RevericSpacing.x4l),
      itemBuilder: (context, index) {
        final row = rows[index];
        final scene = row.scene;
        final heading = [
          mobileSceneLabel(context, scene),
          if (scene.title.isNotEmpty) scene.title,
          if (scene.title.isEmpty ||
              scene.locationId != null ||
              scene.timeLabel.isNotEmpty ||
              scene.interiorExterior != null)
            screenplaySceneHeading(context, scene, locationNames: locations),
        ].join(' · ');
        Widget body() => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (row.elements.isEmpty)
              Text(
                context.t(LocaleKeys.screenplayNoScriptYet),
                style: styles.placeholder,
              ),
            for (final element in row.elements)
              ScreenplayReadonlyElement(
                element: element,
                characterNames: names,
                styles: styles,
                accent: accent,
              ),
          ],
        );
        final header = Text(heading, style: styles.sceneHeading);
        if (!scenes) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [header, body()],
          );
        }
        return MobileScreenplaySceneCard(
          scene: scene,
          names: locations,
          onTap: () => showMobileSheet<void>(
            context: context,
            builder: (context) => MobileSheetScaffold(
              header: MobileSheetHeader.closable(
                title: heading,
                onClose: () => Navigator.of(context).pop(),
              ),
              child: SingleChildScrollView(
                padding: mobileSectionListPadding,
                child: body(),
              ),
            ),
          ),
        );
      },
    );
  }
}
