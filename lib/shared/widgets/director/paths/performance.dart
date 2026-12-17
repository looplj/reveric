// 职责: 将走跑目的地或姿势应用于演员的时间轴选区。
// 关联文件:
//   lib/shared/widgets/director/paths/panel.dart
//   lib/shared/services/director/performance.dart
//   lib/shared/services/director/session.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/form.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_select.dart';
import '../../../form/form.dart';
import '../../../models/director/presets.dart';
import '../../../models/director/properties.dart';
import '../../../models/director/sampling.dart';
import '../../../services/director/performance.dart';
import '../../../services/director/session.dart';
import '../../../theme/theme.dart';
import '../strings.dart';

enum _Destination<T> implements FieldSchema {
  x<String>(),
  z<String>();

  const _Destination();
  @override
  List<Validator<T>>? get validators => null;
}

class ActorPerformance extends HookWidget {
  const ActorPerformance({
    super.key,
    required this.session,
    required this.actorId,
  });
  final DirectorSession session;
  final String actorId;

  @override
  Widget build(BuildContext context) {
    final action = useState('walk');
    final (start, end) = session.range;
    final moving = action.value == 'walk' || action.value == 'run';
    final document = session.history.document;
    final form = useForm<_Destination>(
      keys: [actorId, document.id, document.revision, start, end, moving],
      listen: false,
    );
    final enabled =
        !session.playing && !session.readOnly && !session.hasPendingInput;
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final help = typo.uiTiny.copyWith(color: colors.textMuted);
    String? coordinate(String? raw) {
      final n = double.tryParse(raw ?? '');
      if (n == null || !n.isFinite || n.abs() > objectPositionLimit) {
        return tr(context, 'invalid');
      }
      return null;
    }

    void submit() {
      if (moving && !form.validate()) {
        return;
      }
      session.attempt(() {
        List<double>? destination;
        if (moving) {
          final actor = animationPlan(document).object(actorId, start);
          destination = [
            double.parse(form.getValue<String>(_Destination.x)!),
            (actor['position'][1] as num).toDouble(),
            double.parse(form.getValue<String>(_Destination.z)!),
          ];
        }
        performActor(
          session.history,
          actorId: actorId,
          action: action.value,
          start: start,
          end: end,
          destination: destination,
        );
      });
    }

    return Container(
      margin: const EdgeInsets.only(bottom: RevericSpacing.sm),
      padding: const EdgeInsets.all(RevericSpacing.sm),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(color: colors.borderSubtle),
        borderRadius: BorderRadius.circular(RevericRadius.large),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: RevericSpacing.sm,
            runSpacing: RevericSpacing.xxs,
            children: [
              Text(tr(context, 'performance'), style: typo.uiSmallSemibold),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: RevericSpacing.xs,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: colors.selected,
                  borderRadius: BorderRadius.circular(RevericRadius.small),
                ),
                child: Text(
                  trArgs(context, 'performance_range', {
                    'start': '$start',
                    'end': '$end',
                  }),
                  style: typo.uiTiny.copyWith(color: colors.accentWarm),
                ),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.sm),
          RevericSelect<String>(
            key: const ValueKey('director-performance-action'),
            value: action.value,
            enabled: enabled,
            height: RevericSizes.fieldHeightSm,
            items: [
              for (final preset in [
                'walk',
                'run',
                ...poseIds.where((v) => v != 'walk' && v != 'run'),
              ])
                RevericSelectItem(
                  value: preset,
                  label: tr(context, 'pose_$preset'),
                ),
            ],
            onChanged: (v) => action.value = v,
          ),
          if (moving) ...[
            const SizedBox(height: RevericSpacing.sm),
            HookedForm(
              form: form,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final axis in _Destination.values) ...[
                    if (axis == _Destination.z)
                      const SizedBox(width: RevericSpacing.xs),
                    Expanded(
                      child: HookedTextFormField<_Destination>(
                        fieldKey: ValueKey('director-destination:${axis.name}'),
                        fieldHook: axis,
                        label: tr(context, 'destination_${axis.name}'),
                        keyboardType: const TextInputType.numberWithOptions(
                          signed: true,
                          decimal: true,
                        ),
                        enabled: enabled,
                        validator: coordinate,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: RevericSpacing.sm),
          Text(tr(context, 'performance_hint'), style: help),
          const SizedBox(height: RevericSpacing.sm),
          RevericButton.secondary(
            key: const ValueKey('director-performance-apply'),
            icon: RevericIcons.directions_run_rounded,
            label: tr(context, 'performance_apply'),
            size: RevericButtonSize.compact,
            onPressed: enabled ? submit : null,
          ),
        ],
      ),
    );
  }
}
