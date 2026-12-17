// 职责: 在当前帧挂载或松开道具，并调整骨骼局部变换。
// 关联文件:
//   lib/shared/widgets/director/inspector/object.dart
//   lib/shared/widgets/director/inspector/controls.dart
//   lib/shared/services/director/commands.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/assets.json
//   assets/translations/zh-CN/assets.json
// 遵循的 Rules: .agents/rules/hooks.md
import 'dart:math' as math;

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_select.dart';
import '../../../models/director/document.dart';
import '../../../models/director/prop_catalog.dart';
import '../../../models/director/sampling.dart';
import '../../../services/director/session.dart';
import '../strings.dart';
import 'controls.dart';

class AttachmentInspector extends HookWidget {
  const AttachmentInspector({
    super.key,
    required this.session,
    required this.prop,
    required this.link,
  });

  final DirectorSession session;
  final Json prop;
  final Json? link;

  @override
  Widget build(BuildContext context) {
    final history = session.history;
    final document = history.visible;
    final actors = useMemoized(
      () => [
        for (final o in document.objects)
          if (o['kind'] == 'actor')
            RevericSelectItem<String>(value: o['id'], label: o['name']),
      ],
      [document],
    );
    if (actors.isEmpty) {
      return const SizedBox.shrink();
    }
    final id = prop['id'] as String;
    final current = link;
    final frame = session.frame.value;
    final enabled = !session.readOnly && !session.playing;
    final segments = (prop['attachments'] as List?) ?? const [];
    final next = segments.where((a) => a['start_frame'] > frame).firstOrNull;
    final rotation = current == null
        ? <double>[]
        : quaternionEuler(current['rotation']);

    void update(Json fields) =>
        history.attachProp(id, {...?current, ...fields});
    void select(String actor) {
      if (current != null) {
        update({'actor_id': actor});
        return;
      }
      // 手骨的 +Y 轴沿腕部指向手指，掌心在腕前，长柄武器朝手背前方。
      final model = propByGeometry(prop['geometry_key']);
      final blade = model?.direction.startsWith('+Y shaft/blade') == true;
      update({
        'actor_id': actor,
        'bone': 'rightHand',
        'start_frame': frame,
        if (next != null) 'end_frame': next['start_frame'],
        'offset': [0, 0.08, 0],
        'rotation': blade ? eulerQuaternion([math.pi / 2, 0, 0]) : [0, 0, 1, 0],
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(tr(context, 'attachment')),
        RevericSelect<String>(
          key: const ValueKey('director-attachment-actor'),
          value: current?['actor_id'],
          placeholder: tr(context, 'attachment_pick'),
          enabled: enabled,
          items: actors,
          onChanged: (actor) => session.attempt(() => select(actor)),
        ),
        if (current != null) ...[
          LabeledField(
            label: tr(context, 'bone'),
            child: RevericSelect<String>(
              key: const ValueKey('director-attachment-bone'),
              value: current['bone'],
              enabled: enabled,
              items: [
                for (final bone in humanoidBones)
                  RevericSelectItem(
                    value: bone,
                    label: tr(context, 'bone_$bone'),
                  ),
              ],
              onChanged: (bone) =>
                  session.attempt(() => update({'bone': bone})),
            ),
          ),
          LabeledField(
            label: tr(context, 'offset'),
            child: XyzInput(
              session: session,
              fieldKey: 'attachment-offset',
              enabled: List.filled(3, enabled),
              values: [
                for (final v in current['offset']) (v as num).toDouble(),
              ],
              onCommit: (axis, value) => update({
                'offset': [...current['offset'] as List]..[axis] = value,
              }),
            ),
          ),
          LabeledField(
            label: tr(context, 'rotation'),
            child: XyzInput(
              session: session,
              fieldKey: 'attachment-rotation',
              unit: '°',
              enabled: List.filled(3, enabled),
              values: [for (final angle in rotation) angle * 180 / math.pi],
              onCommit: (axis, value) => update({
                'rotation': eulerQuaternion(
                  [...rotation]..[axis] = value * math.pi / 180,
                ),
              }),
            ),
          ),
          if (!session.readOnly)
            RevericButton.secondary(
              key: const ValueKey('director-attachment-release'),
              label: tr(
                context,
                current['start_frame'] == frame
                    ? 'attachment_remove'
                    : 'attachment_release',
              ),
              size: RevericButtonSize.compact,
              onPressed: enabled
                  ? () => session.attempt(() => history.detachProp(id, frame))
                  : null,
            ),
        ],
        if (segments.isNotEmpty)
          Wrap(
            children: [
              for (final segment in segments)
                RevericButton.text(
                  size: RevericButtonSize.compact,
                  label:
                      "F${segment['start_frame']}–${segment['end_frame'] == null ? document.durationFrames : segment['end_frame'] - 1}",
                  onPressed: () => session.seek(segment['start_frame']),
                ),
            ],
          ),
      ],
    );
  }
}
