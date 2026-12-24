// 职责: 以本机剧本的标题、排版与助手栏展示只读整集文档，并根据场次 ID 定位。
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
import '../../../shared/widgets/screenplay/document_heading.dart';
import '../../../shared/widgets/screenplay/document_toolbar.dart';
import '../../../shared/widgets/screenplay/typography_scope.dart';
import '../../../shared/widgets/screenplay/loading.dart';
import '../../../shared/widgets/screenplay/readonly_element.dart';
import '../../../shared/widgets/screenplay/text_styles.dart';
import 'assistant_bar.dart';
import 'scene_card.dart';
import 'support.dart';

class MobileReadonlyScript extends HookConsumerWidget {
  const MobileReadonlyScript({
    super.key,
    required this.target,
    required this.sceneId,
    required this.onOpenAssistant,
  });

  final EpisodeRef target;
  final String? sceneId;
  final VoidCallback onOpenAssistant;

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
    final elements = useMemoized(
      () => rows?.expand((row) => row.elements).toList(),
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
    final index = sceneId == null
        ? 0
        : rows.indexWhere((row) => row.scene.id == sceneId);
    if (index < 0) {
      return Center(
        child: RevericPlaceholder.error(
          title: context.t(LocaleKeys.commonLoadFailed),
        ),
      );
    }

    Widget sceneAt(BuildContext context, int i) {
      final row = rows[i];
      final scene = row.scene;
      final styles = ScreenplayTextStyles.of(context);
      final castIds = row.elements
          .map((e) => e.characterId)
          .whereType<String>()
          .toSet();
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: RevericSizes.screenplayPageMaxWidth,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ScreenplayHeadingLine(
                  heading: (
                    number: scene.sceneNumber,
                    location: locations[scene.locationId],
                    hasLocation: scene.locationId != null,
                    interiorExterior: scene.interiorExterior,
                    time: scene.timeLabel,
                    emotion: scene.emotion,
                    cast: [
                      for (final id in castIds)
                        names[id] ??
                            context.t(LocaleKeys.screenplayDeletedCharacter),
                    ],
                  ),
                  mobile: true,
                  first: i == 0,
                  onTap: () => showReadonlySceneProperties(
                    context,
                    work,
                    scene,
                    locations,
                  ),
                ),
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
                    accent: RevericTheme.colorsOf(context).accent,
                  ),
              ],
            ),
          ),
        ),
      );
    }

    // 以目标场次为滚动原点，两侧按需构建。长剧本无需先排版前面所有场次。
    const center = ValueKey('screenplay-selected-scene');
    return Column(
      children: [
        const ScreenplayDocumentToolbar(mobile: true),
        Expanded(
          child: ScreenplayTypographyScope(
            child: CustomScrollView(
              center: center,
              slivers: [
                if (index > 0)
                  SliverList.builder(
                    itemCount: index,
                    itemBuilder: (context, i) =>
                        sceneAt(context, index - i - 1),
                  ),
                SliverPadding(
                  key: center,
                  padding: const EdgeInsets.symmetric(
                    vertical: RevericSpacing.lg,
                  ),
                  sliver: SliverList.builder(
                    itemCount: rows.length - index,
                    itemBuilder: (context, i) => sceneAt(context, index + i),
                  ),
                ),
              ],
            ),
          ),
        ),
        MobileScreenplayAssistantBar(
          session: null,
          readOnlyElements: elements,
          onOpenAssistant: onOpenAssistant,
        ),
      ],
    );
  }
}
