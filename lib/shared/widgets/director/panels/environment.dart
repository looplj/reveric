// 职责: 在共享布景面板独立设置地面、背景、雾和自然采光。
// 关联文件:
//   lib/shared/widgets/director/panels/world.dart
//   lib/shared/models/director/document.dart
//   lib/shared/services/director/atmosphere.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
// 遵循的 Rules: .agents/rules/hooks.md
import 'dart:math' as math;

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../components/reveric_checkbox.dart';
import '../../../components/reveric_color_picker_dialog.dart';
import '../../../components/reveric_select.dart';
import '../../../models/director/document.dart';
import '../../../services/director/session.dart';
import '../../../theme/theme.dart';
import '../strings.dart';
import 'background_image.dart';
import 'common.dart';
import 'scenery_edit.dart';

class EnvironmentPanel extends StatelessWidget {
  const EnvironmentPanel({
    super.key,
    required this.session,
    required this.settings,
  });

  final DirectorSession session;
  final Json settings;

  @override
  Widget build(BuildContext context) {
    final document = session.history.document;
    final enabled = !session.readOnly && !session.hasPendingInput;
    final typo = RevericTheme.typographyOf(context);
    void change(Json patch) {
      if (session.history.document != document || session.hasPendingInput) {
        return;
      }
      session.attempt(
        () => session.history.execute((j) {
          final Json target = j['world'] ??= newStudioWorld();
          target.addAll(patch);
        }),
      );
    }

    Future<void> chooseImage() async {
      final hash = await pickBackgroundImage(context);
      if (hash != null && context.mounted) {
        change({'background': 'image', 'background_image': hash});
      }
    }

    Widget select(String field, List<String> values) => RevericSelect<String>(
      key: ValueKey('director-world-$field'),
      label: tr(context, 'world_$field'),
      value: settings[field],
      items: [
        for (final value in values)
          RevericSelectItem(
            value: value,
            label: tr(context, 'world_${field}_$value'),
          ),
      ],
      height: RevericSizes.fieldHeightSm,
      enabled: enabled,
      onChanged: (value) {
        if (field == 'background' &&
            value == 'image' &&
            settings['background_image'] == null) {
          chooseImage();
        } else if (value != settings[field]) {
          change({field: value});
        }
      },
    );

    Widget color(String key) {
      final output = key == 'background_color';
      final String hex = output ? document.background : settings[key];
      return PanelRow(
        key: ValueKey('director-world-$key'),
        title: tr(context, 'world_$key'),
        selected: false,
        color: hex,
        trailing: hex,
        onTap: !enabled
            ? null
            : () async {
                final value = await showRevericColorPickerDialog(
                  context: context,
                  initialColor: hexColor(hex),
                  enableAlpha: false,
                );
                if (value == null ||
                    !context.mounted ||
                    session.history.document != document) {
                  return;
                }
                final rgb = (value.toARGB32() & 0xffffff)
                    .toRadixString(16)
                    .padLeft(6, '0');
                final next = '#${rgb.toUpperCase()}';
                if (hex.toUpperCase() == next) {
                  return;
                }
                if (output) {
                  session.attempt(
                    () => session.history.execute((j) {
                      j['world'] ??= newStudioWorld();
                      j['output']['background'] = next;
                    }),
                  );
                } else {
                  change({key: next});
                }
              },
      );
    }

    final solid = settings['ground'] == 'solid';
    final Json terrain = settings['terrain'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        select('ground', worldGrounds),
        if (solid) color('ground_color'),
        if (settings['ground'] != 'none')
          PanelRow(
            key: const ValueKey('director-terrain'),
            title: tr(context, solid ? 'world_size' : 'world_terrain'),
            icon: RevericIcons.terrain,
            subtitle: solid
                ? "${terrain['size']} m"
                : "${terrain['size']} m · ${tr(context, 'world_relief')} ${terrain['relief']}",
            selected: false,
            onTap: enabled
                ? () => editTerrain(context, session, terrain, solid: solid)
                : null,
          ),
        const SizedBox(height: RevericSpacing.sm),
        select('background', worldBackgrounds),
        if (settings['background'] == 'solid') color('background_color'),
        if (settings['background'] == 'gradient') ...[
          color('gradient_top'),
          color('gradient_bottom'),
        ],
        if (settings['background'] == 'image') ...[
          const SizedBox(height: RevericSpacing.sm),
          RevericButton.secondary(
            key: const ValueKey('director-world-image-replace'),
            label: tr(context, 'world_change_image'),
            size: RevericButtonSize.compact,
            onPressed: enabled ? chooseImage : null,
          ),
        ],
        const SizedBox(height: RevericSpacing.sm),
        select('fog', worldFogModes),
        if (settings['fog'] == 'custom') ...[
          color('fog_color'),
          _FogDensity(
            density: (settings['fog_density'] as num).toDouble(),
            onCommit: enabled ? (v) => change({'fog_density': v}) : null,
          ),
        ],
        MergeSemantics(
          child: Row(
            children: [
              Expanded(
                child: Text(tr(context, 'world_sunlight'), style: typo.uiSmall),
              ),
              RevericCheckbox(
                key: const ValueKey('director-world-sunlight'),
                value: settings['sunlight'],
                onChanged: enabled
                    ? (value) => change({'sunlight': value})
                    : null,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// 低密度区间需要更精细的调节。拖动只更新读数，松手时提交一条撤销记录。
class _FogDensity extends HookWidget {
  const _FogDensity({required this.density, required this.onCommit});
  final double density;
  final ValueChanged<double>? onCommit;

  @override
  Widget build(BuildContext context) {
    final draft = useState<double?>(null);
    final value = draft.value ?? math.sqrt(density);
    final style = RevericTheme.typographyOf(context).uiSmall;
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(tr(context, 'world_fog_density'), style: style),
            ),
            Text((value * value).toStringAsFixed(4), style: style),
          ],
        ),
        Slider(
          key: const ValueKey('director-world-fog-density'),
          value: value,
          onChanged: onCommit == null ? null : (v) => draft.value = v,
          onChangeEnd: (v) {
            draft.value = null;
            onCommit?.call(v * v);
          },
        ),
      ],
    );
  }
}
