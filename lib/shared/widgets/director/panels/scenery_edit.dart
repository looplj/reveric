// 职责: 整体提交地形、分组位移和单个布景物体属性，路径绕首点变换。
// 关联文件:
//   lib/shared/widgets/director/panels/world.dart
//   lib/shared/widgets/director/panels/items.dart
//   lib/shared/models/director/layout.dart
//   lib/shared/services/director/session.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/form.md
import 'dart:math' as math;

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_dialog.dart';
import '../../../form/form.dart';
import '../../../models/director/document.dart';
import '../../../services/director/session.dart';
import '../../../theme/theme.dart';
import '../strings.dart';

enum _Field<T> implements FieldSchema {
  x<String>('world_x'),
  z<String>('world_z'),
  yaw<String>('world_yaw'),
  scale<String>('scale'),
  angle<String>('world_path_angle'),
  factor<String>('world_path_scale'),
  width<String>('world_width'),
  count<String>('world_count'),
  group<String>('world_group'),
  color<String>('world_color'),
  dx<String>('world_dx'),
  dz<String>('world_dz'),
  size<String>('world_size'),
  relief<String>('world_relief');

  const _Field(this.label);
  final String label;
  bool get numeric => this != group && this != color;
  @override
  List<Validator<T>>? get validators => null;
}

void editTerrain(
  BuildContext context,
  DirectorSession session,
  Json terrain, {
  bool solid = false,
}) {
  _edit(
    context,
    session,
    tr(context, solid ? 'world_ground' : 'world_terrain'),
    {
      _Field.size: terrain['size'],
      if (!solid) _Field.relief: terrain['relief'],
    },
    (world, value) {
      world['terrain'] = {
        'size': value[_Field.size],
        'relief': solid ? terrain['relief'] : value[_Field.relief],
      };
    },
  );
}

void moveScenery(BuildContext context, DirectorSession session, String group) {
  _edit(
    context,
    session,
    tr(context, 'world_group_move'),
    {_Field.dx: 0, _Field.dz: 0},
    (world, value) {
      world['items'] = moveWorldGroup(
        world['items'],
        group,
        value[_Field.dx],
        value[_Field.dz],
      );
    },
  );
}

void editScenery(BuildContext context, DirectorSession session, Json item) {
  final kind = item['kind'] as String;
  final point = worldPointKinds.contains(kind);
  final points = worldPoints(item['points'], 'points');
  final pivot = points.first;
  _edit(
    context,
    session,
    tr(context, 'brush_$kind'),
    {
      _Field.x: pivot[0],
      _Field.z: pivot[1],
      if (point) ...{
        _Field.yaw: item['yaw'] ?? 0,
        _Field.scale: item['scale'] ?? 1,
      } else ...{
        if (points.length > 1) ...{_Field.angle: 0, _Field.factor: 1},
        if (kind == 'route')
          _Field.count: item['count'] ?? worldRouteCount
        else
          _Field.width: item['width'] ?? worldWidths[kind]!,
      },
      if (kind != 'route') _Field.color: item['color'] ?? '',
      _Field.group: item['group'] ?? '',
    },
    (world, value) {
      final target =
          (world['items'] as List).firstWhere((e) => e['id'] == item['id'])
              as Json;
      final angle = (value[_Field.angle] ?? 0) * math.pi / 180;
      final factor = value[_Field.factor] ?? 1;
      final u = math.cos(angle) * factor, v = math.sin(angle) * factor;
      if (pivot[0] != value[_Field.x] ||
          pivot[1] != value[_Field.z] ||
          angle != 0 ||
          factor != 1) {
        target['points'] = [
          for (final p in points)
            [
              value[_Field.x] + u * (p[0] - pivot[0]) + v * (p[1] - pivot[1]),
              value[_Field.z] - v * (p[0] - pivot[0]) + u * (p[1] - pivot[1]),
            ],
        ];
      }
      for (final key in [
        _Field.group,
        _Field.color,
        _Field.yaw,
        _Field.scale,
        _Field.width,
        _Field.count,
      ]) {
        if (!value.containsKey(key)) {
          continue;
        }
        if (value[key] == '') {
          target.remove(key.name);
        } else {
          target[key.name] = value[key];
        }
      }
    },
  );
}

void _edit(
  BuildContext context,
  DirectorSession session,
  String title,
  Map<_Field, Object> initial,
  void Function(Json, Map<_Field, dynamic>) change,
) {
  final original = session.history.document;
  session.pause();
  showRevericDialog<void>(
    context: context,
    builder: (_) => HookBuilder(
      builder: (context) {
        final error = useState<String?>(null);
        final form = useForm<_Field>(
          initialValues: {
            for (final e in initial.entries) e.key: e.value.toString(),
          },
          listen: false,
        );
        dynamic parse(_Field field, String raw) {
          if (field == _Field.group) {
            return raw.runes.length <= 80 ? raw : null;
          }
          if (field == _Field.color) {
            return raw.isEmpty || RegExp(r'^#[a-fA-F0-9]{6}$').hasMatch(raw)
                ? raw
                : null;
          }
          if (field == _Field.count) {
            final n = int.tryParse(raw);
            return n != null && n > 0 ? n : null;
          }
          final n = double.tryParse(raw);
          if (n == null || !n.isFinite || field == _Field.factor && n <= 0) {
            return null;
          }
          return n;
        }

        void commit() {
          if (!form.validate()) {
            return;
          }
          if (session.history.document != original) {
            error.value = tr(context, 'operation_failed');
            return;
          }
          final values = {
            for (final key in initial.keys)
              key: parse(key, form.getValue<String>(key)?.trim() ?? ''),
          };
          session.attempt(() {
            try {
              session.history.execute(
                (j) => change(j['world'] ??= newStudioWorld(), values),
              );
              Navigator.of(context).pop();
            } on DocumentError catch (e) {
              error.value = tr(context, e.reason);
            }
          });
        }

        Widget fieldWidget(_Field key) => HookedTextFormField<_Field>(
          fieldHook: key,
          fieldKey: ValueKey('director-scenery:${key.name}'),
          label: tr(context, key.label),
          keyboardType: key.numeric
              ? const TextInputType.numberWithOptions(
                  signed: true,
                  decimal: true,
                )
              : TextInputType.text,
          validator: (raw) =>
              parse(key, raw?.trim() ?? '') == null ? tr(context, 'invalid') : null,
        );

        final keys = initial.keys.toList();
        const pairs = <(_Field, _Field)>[
          (_Field.x, _Field.z),
          (_Field.yaw, _Field.scale),
          (_Field.angle, _Field.factor),
          (_Field.dx, _Field.dz),
          (_Field.size, _Field.relief),
        ];
        final rows = <Widget>[];
        for (var i = 0; i < keys.length; i++) {
          final current = keys[i];
          final next = i + 1 < keys.length ? keys[i + 1] : null;
          final paired =
              next != null &&
              pairs.any((pair) => pair.$1 == current && pair.$2 == next);
          if (paired) {
            rows.add(
              Padding(
                padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: fieldWidget(current)),
                    const SizedBox(width: RevericSpacing.sm),
                    Expanded(child: fieldWidget(next)),
                  ],
                ),
              ),
            );
            i++;
          } else {
            rows.add(
              Padding(
                padding: const EdgeInsets.only(bottom: RevericSpacing.sm),
                child: fieldWidget(current),
              ),
            );
          }
        }

        return RevericDialog(
          title: title,
          content: SingleChildScrollView(
            child: HookedForm(
              form: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ...rows,
                  if (error.value != null)
                    Text(
                      error.value!,
                      style: RevericTheme.typographyOf(context).uiSmall
                          .copyWith(color: RevericTheme.colorsOf(context).error),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            RevericButton.secondary(
              label: tr(context, 'cancel'),
              onPressed: () => Navigator.of(context).pop(),
            ),
            RevericButton.primary(
              key: const ValueKey('director-scenery-apply'),
              label: tr(context, 'apply'),
              onPressed: commit,
            ),
          ],
        );
      },
    ),
  );
}
