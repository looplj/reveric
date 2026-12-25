// 职责: 编辑道具实例的局部旋转中心、材质覆盖值和本机贴图。
// 关联文件:
//   lib/shared/widgets/director/inspector/object.dart
//   lib/shared/widgets/director/inspector/controls.dart
//   lib/shared/models/director/prop_catalog.dart
//   lib/shared/services/director/background_image.dart
//   lib/shared/services/director/session.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/director.json
//   assets/translations/zh-CN/director.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules: .agents/rules/hooks.md、.agents/rules/file-access.md、.agents/rules/form.md
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_button.dart';
import '../../../models/director/document.dart';
import '../../../models/director/prop_catalog.dart';
import '../../../services/director/background_image.dart';
import '../../../services/director/session.dart';
import '../../../theme/theme.dart';
import '../strings.dart';
import 'controls.dart';

List<double> _center(Json prop) {
  final preset = propByGeometry(prop['geometry_key']);
  if (preset == null) {
    return [0, (prop['local_size_m'][1] as num) / 2, 0];
  }
  return [for (var i = 0; i < 3; i++) preset.minimum[i] + preset.size[i] / 2];
}

class PropSettings extends HookWidget {
  const PropSettings({
    super.key,
    required this.session,
    required this.prop,
    this.pickTexture,
  });

  final DirectorSession session;
  final Json prop;
  final Future<String?> Function()? pickTexture;

  @override
  Widget build(BuildContext context) {
    final busy = useState<String?>(null);
    final history = session.history;
    final id = prop['id'];
    final material = prop['material'] as Json? ?? const <String, dynamic>{};
    final pivot = [
      for (final v in prop['pivot_m'] ?? const [0, 0, 0]) (v as num).toDouble(),
    ];
    final enabled = !session.readOnly && !session.playing && busy.value == null;
    final canAct = enabled && !session.hasPendingInput;

    // 静态属性随工程撤销，不随时间轴的自动关键帧模式新增轨道。
    void edit(void Function(Json item) change) => history.execute((json) {
      final items = (json['objects'] as List).cast<Json>();
      change(items.firstWhere((item) => item['id'] == id));
    });

    void setPivot(List<double> value) => edit((item) {
      if (value.every((v) => v == 0)) {
        item.remove('pivot_m');
      } else {
        item['pivot_m'] = value;
      }
    });

    void changeMaterial(String key, Object? value) => edit((item) {
      final fields = item['material'] as Json? ?? <String, dynamic>{};
      if (value == null) {
        fields.remove(key);
      } else {
        fields[key] = value;
      }
      if (fields.isEmpty) {
        item.remove('material');
      } else {
        item['material'] = fields;
      }
    });

    bool commitFactor(String key, String text) {
      final value = double.tryParse(text);
      if (text.isNotEmpty &&
          (value == null || !value.isFinite || value < 0 || value > 1)) {
        return false;
      }
      return commitEdit(session, () => changeMaterial(key, value));
    }

    Future<void> choose(String key) async {
      if (busy.value != null || !canAct) {
        return;
      }
      busy.value = key;
      final docId = history.document.id;
      try {
        final digest =
            await (pickTexture?.call() ??
                BackgroundImageOrchestrator().importImage());
        if (!context.mounted || digest == null) {
          return;
        }
        // 选图期间可能发生切换或 Agent 写入。仅合并目标未改变的那一个贴图槽。
        final current = history.document.objects
            .where((o) => o['id'] == id)
            .firstOrNull;
        if (history.document.id != docId ||
            session.selected != id ||
            current == null ||
            current['geometry_key'] != prop['geometry_key'] ||
            current['material']?[key] != material[key] ||
            session.playing ||
            session.hasPendingInput) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr(context, 'texture_target_changed'))),
          );
          return;
        }
        await session.attempt(() => changeMaterial(key, digest));
      } catch (_) {
        // 导入器已记录文件诊断；提示中不暴露系统路径或底层异常。
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr(context, 'texture_import_failed'))),
          );
        }
      } finally {
        if (context.mounted) {
          busy.value = null;
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(tr(context, 'pivot_m')),
        XyzInput(
          session: session,
          fieldKey: 'pivot_m',
          values: pivot,
          enabled: List.filled(3, enabled),
          onCommit: (axis, v) => setPivot([...pivot]..[axis] = v),
        ),
        if (!session.readOnly)
          Wrap(
            spacing: RevericSpacing.xs,
            children: [
              for (final key in ['pivot_origin', 'pivot_center'])
                RevericButton.text(
                  key: ValueKey('director-$key'),
                  label: tr(context, key),
                  size: RevericButtonSize.compact,
                  onPressed: canAct
                      ? () => session.attempt(
                          () => setPivot(
                            key == 'pivot_origin' ? [0, 0, 0] : _center(prop),
                          ),
                        )
                      : null,
                ),
            ],
          ),
        SectionTitle(tr(context, 'material')),
        Text(
          tr(context, 'material_range'),
          style: RevericTheme.typographyOf(
            context,
          ).uiTiny.copyWith(color: RevericTheme.colorsOf(context).textMuted),
        ),
        const SizedBox(height: RevericSpacing.sm),
        Row(
          children: [
            for (final key in ['metallic', 'roughness']) ...[
              if (key == 'roughness') const SizedBox(width: RevericSpacing.sm),
              Expanded(
                child: LabeledField(
                  label: tr(context, key),
                  child: CommitField(
                    session: session,
                    fieldKey: ValueKey('director-field:material.$key'),
                    value: material[key]?.toString() ?? '',
                    enabled: enabled,
                    onCommit: (text) => commitFactor(key, text),
                  ),
                ),
              ),
            ],
          ],
        ),
        for (final key in materialMapKeys)
          LabeledField(
            label: tr(context, key),
            child: Wrap(
              spacing: RevericSpacing.xs,
              children: [
                RevericButton.secondary(
                  key: ValueKey('director-texture:$key'),
                  label: tr(
                    context,
                    material[key] == null ? 'choose' : 'replace_short',
                  ),
                  size: RevericButtonSize.compact,
                  loading: busy.value == key,
                  onPressed: canAct ? () => choose(key) : null,
                ),
                if (material[key] != null && !session.readOnly)
                  RevericButton.text(
                    key: ValueKey('director-clear:$key'),
                    label: tr(context, 'clear'),
                    size: RevericButtonSize.compact,
                    onPressed: canAct
                        ? () => session.attempt(() => changeMaterial(key, null))
                        : null,
                  ),
              ],
            ),
          ),
        if (!session.readOnly && material.isNotEmpty)
          RevericButton.text(
            key: const ValueKey('director-reset-material'),
            label: tr(context, 'reset'),
            size: RevericButtonSize.compact,
            onPressed: canAct
                ? () => session.attempt(
                    () => edit((item) => item.remove('material')),
                  )
                : null,
          ),
      ],
    );
  }
}
