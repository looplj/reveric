// 职责: 展示正文场次头与情绪，并连接场次属性弹窗。
// 关联文件:
//   lib/shared/widgets/screenplay/scene_properties.dart
//   lib/shared/widgets/screenplay/document_rows.dart
//   lib/shared/models/screenplay_document.dart
//   lib/shared/widgets/screenplay/director_shell.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md
//   .agents/rules/i18n.md

import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'scene_properties.dart';
import 'emotion_badges.dart';
import 'labels.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/screenplay_element.dart';
import '../../theme/theme.dart';
import 'document_rows.dart';
import 'element_layout.dart';
import 'text_styles.dart';

class ScreenplayDocumentHeading extends HookWidget {
  const ScreenplayDocumentHeading({
    super.key,
    required this.actions,
    required this.element,
  });
  final ScreenplayDocumentActions actions;
  final ScreenplayElement element;
  @override
  Widget build(BuildContext context) {
    final c = actions.session.controller;
    final number = actions.session.sceneNumber(element.sceneId!);
    final emotion =
        c.screenplay!.scenes[element.sceneId]!.emotion ?? const <String>[];
    final cast = c.screenplay!.scenes[element.sceneId]!.cast
        .map(
          (id) =>
              c.characterNames[id] ??
              context.t(LocaleKeys.screenplayDeletedCharacter),
        )
        .toList();
    Future<void> edit() => showSceneProperties(
      context,
      novelId: actions.novelId,
      sceneId: element.sceneId!,
      episodeId: element.episodeId!,
      mobile: actions.mobile,
      session: actions.session,
    );

    actions.session.headingEditors[element.id!] = () => unawaited(edit());
    return ScreenplayHeadingLine(
      heading: (
        number: number,
        location: c.locationNames[element.locationId],
        hasLocation: element.locationId != null,
        interiorExterior: element.interiorExterior,
        time: element.timeLabel ?? '',
        emotion: emotion,
        cast: cast,
      ),
      mobile: actions.mobile,
      first: actions.session.indices[element.id] == 0,
      onTap: edit,
    );
  }
}

/// 编辑器和远程只读正文共用标题、场景信息和角色行。
class ScreenplayHeadingLine extends StatelessWidget {
  const ScreenplayHeadingLine({
    super.key,
    required this.heading,
    required this.mobile,
    required this.first,
    required this.onTap,
  });

  final ({
    int number,
    String? location,
    bool hasLocation,
    String? interiorExterior,
    String time,
    List<String> emotion,
    List<String> cast,
  })
  heading;
  final bool mobile, first;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final number = heading.number;
    final time = heading.time;
    final emotion = heading.emotion;
    final cast = heading.cast;
    final missing = heading.hasLocation && heading.location == null;
    final styles = ScreenplayTextStyles.of(context);
    final location =
        heading.location ??
        context.t(
          missing
              ? LocaleKeys.screenplayDeletedLocation
              : LocaleKeys.screenplayUntitledScene,
        );
    final condition = screenplayInteriorExteriorLabel(
      context,
      heading.interiorExterior,
    );
    final title = Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '$number、', style: styles.sceneNumber),
          TextSpan(
            text: location,
            style: missing
                ? styles.sceneHeading.copyWith(
                    color: RevericTheme.colorsOf(context).warningText,
                  )
                : null,
          ),
          if (time.isNotEmpty || condition.isNotEmpty) ...[
            const TextSpan(text: '  '),
            TextSpan(text: time),
            if (time.isNotEmpty && condition.isNotEmpty)
              TextSpan(text: ' / ', style: styles.sceneSeparator),
            TextSpan(text: condition),
          ],
        ],
      ),
      style: styles.sceneHeading,
    );
    return Padding(
      padding: EdgeInsets.only(top: first ? 0 : 40),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: onTap,
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: Row(
                children: [
                  // 场次排序收在左栏场次列表里，正文只留与其它元素对齐的沟槽。
                  const SizedBox(width: ScreenplayElementLayout.gutter),
                  Expanded(
                    child: Tooltip(
                      message: missing
                          ? context.t(LocaleKeys.screenplayMissingReferenceHint)
                          : '',
                      child: title,
                    ),
                  ),
                  if (emotion.isNotEmpty) ...[
                    const SizedBox(width: RevericSpacing.sm),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: mobile ? 100 : 180),
                      child: SelectionContainer.disabled(
                        child: SceneEmotionBadges(
                          emotion: emotion,
                          max: mobile ? 1 : 2,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (cast.isNotEmpty) ...[
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(
                left: ScreenplayElementLayout.gutter,
              ),
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: context.t(LocaleKeys.screenplayCastLine)),
                    TextSpan(text: cast.join('、'), style: styles.castNames),
                  ],
                ),
                style: styles.cast,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
