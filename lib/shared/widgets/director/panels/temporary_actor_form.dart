// 职责: 在角色面板内编辑仅随当前布景保存的角色名称与人偶模型。
// 关联文件:
//   lib/shared/widgets/director/panels/actors.dart
//   lib/shared/models/director/actor_catalog.dart
//   lib/shared/form/form.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/form.md
//   .agents/rules/design-system.md

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_segmented_control.dart';
import '../../../form/form.dart';
import '../../../models/director/actor_catalog.dart';
import '../../../theme/theme.dart';
import '../strings.dart';
import 'common.dart';

enum _ActorField<T> implements FieldSchema {
  name<String>(),
  body<DirectorActorBody>();

  const _ActorField();

  @override
  List<Validator<dynamic>>? get validators => null;
}

class TemporaryActorForm extends HookWidget {
  const TemporaryActorForm({
    super.key,
    required this.onAdd,
    required this.onCancel,
  });

  final void Function(String name, DirectorActorBody body) onAdd;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final form = useForm<_ActorField>(
      initialValues: const {
        _ActorField.name: '',
        _ActorField.body: DirectorActorBody.male,
      },
    );

    void submit() {
      if (form.validate()) {
        onAdd(
          form.getValue<String>(_ActorField.name)!.trim(),
          form.getValue<DirectorActorBody>(_ActorField.body)!,
        );
      }
    }

    return HookedForm<_ActorField>(
      form: form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PanelTitle(tr(context, 'add_temporary_actor')),
          Text(
            tr(context, 'temporary_actor_hint'),
            style: RevericTheme.typographyOf(
              context,
            ).uiTiny.copyWith(color: RevericTheme.colorsOf(context).textMuted),
          ),
          const SizedBox(height: RevericSpacing.md),
          HookedTextFormField<_ActorField>(
            key: const ValueKey('director-actor-name'),
            fieldHook: _ActorField.name,
            label: tr(context, 'name'),
            autofocus: true,
            validator: (value) {
              final name = value?.trim() ?? '';
              return name.isEmpty || name.runes.length > 40
                  ? tr(context, 'actor_name_length')
                  : null;
            },
          ),
          const SizedBox(height: RevericSpacing.md),
          HookedFormField<_ActorField, DirectorActorBody>(
            fieldHook: _ActorField.body,
            builder: (body, onChanged, _) => RevericSegmentedControl(
              selected: body!,
              onChanged: onChanged!,
              segments: [
                RevericSegment(
                  value: DirectorActorBody.male,
                  label: tr(context, 'default_actor_male'),
                ),
                RevericSegment(
                  value: DirectorActorBody.female,
                  label: tr(context, 'default_actor_female'),
                ),
              ],
            ),
          ),
          const SizedBox(height: RevericSpacing.lg),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: RevericSpacing.sm,
            runSpacing: RevericSpacing.sm,
            children: [
              RevericButton.text(
                label: tr(context, 'cancel'),
                onPressed: onCancel,
              ),
              RevericButton.primary(
                label: tr(context, 'add'),
                onPressed: submit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
