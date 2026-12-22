// 职责: 渲染只读关键指标卡（数值、说明、可选进度条与语义色调），适配单卡与 Row 多列并排。
// 关联文件:
//   lib/shared/widgets/a2ui/chat_catalog.dart
//   lib/shared/widgets/a2ui/chat_protocol.dart
//   lib/shared/widgets/a2ui/component.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/a2ui.json
//   assets/translations/zh-CN/a2ui.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/performance.md

import 'package:json_schema_builder/json_schema_builder.dart' show Schema;
import 'package:material_ui/material_ui.dart';

import '../../../components/reveric_surfaces.dart';
import '../../../localization/app_localization.dart';
import '../../../localization/locale_keys.dart';
import '../../../theme/theme.dart';
import '../component.dart';

const _tones = ['neutral', 'positive', 'warning', 'danger'];
const _labelSchema = {'type': 'string', 'pattern': r'\S', 'maxLength': 80};
const _valueSchema = {'type': 'string', 'pattern': r'\S', 'maxLength': 40};
const _cardRadius = BorderRadius.all(Radius.circular(RevericRadius.x2l));
const _tabularFeatures = [FontFeature.tabularFigures()];

final chatStatComponent = A2uiComponent(
  name: 'Stat',
  schema: Schema.fromMap({
    'type': 'object',
    'properties': {
      'component': {'const': 'Stat'},
      'label': _labelSchema,
      'value': _valueSchema,
      'detail': _labelSchema,
      'progress': {'type': 'number', 'minimum': 0, 'maximum': 100},
      'tone': {'type': 'string', 'enum': _tones},
    },
    'required': ['component', 'label', 'value'],
    'additionalProperties': false,
  }),
  builder: (context, node, props, buildChild) {
    try {
      validateChatStat(props);
    } on FormatException {
      return Text(context.t(LocaleKeys.a2uiComponentUnavailable));
    }
    final rawProgress = props['progress'];
    return _StatCard(
      label: props.string('label')!,
      value: props.string('value')!,
      detail: props.string('detail'),
      progress: rawProgress is num ? rawProgress.toDouble() : null,
      tone: props.string('tone') ?? 'neutral',
    );
  },
);

/// Express 和 JSON 共用。校验标题、主值、可选说明、0–100 进度与语义色调。
void validateChatStat(Map<String, Object?> component) {
  bool blank(Object? text, int max) =>
      text is! String || text.trim().isEmpty || text.length > max;

  if (blank(component['label'], 80) || blank(component['value'], 40)) {
    throw const FormatException('Stat requires nonempty label and value.');
  }
  if (component.containsKey('detail') && blank(component['detail'], 80)) {
    throw const FormatException(
      'Stat detail must be nonempty (1–80 chars). Omit if unused.',
    );
  }
  if (component.containsKey('progress')) {
    final progress = component['progress'];
    if (progress is! num || !progress.isFinite || progress < 0 || progress > 100) {
      throw const FormatException('Stat progress must be between 0 and 100.');
    }
  }
  if (component.containsKey('tone')) {
    final tone = component['tone'];
    if (tone is! String || !_tones.contains(tone)) {
      throw const FormatException(
        'Stat tone must be neutral, positive, warning or danger.',
      );
    }
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.detail,
    required this.progress,
    required this.tone,
  });

  final String label;
  final String value;
  final String? detail;
  final double? progress;
  final String tone;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final accent = switch (tone) {
      'positive' => colors.success,
      'warning' => colors.warningText,
      'danger' => colors.error,
      _ => colors.accentAmber,
    };

    return RevericElevatedCard(
      fallback: colors.surface,
      borderRadius: _cardRadius,
      borderColor: colors.borderSubtle,
      padding: const EdgeInsets.all(RevericSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: accent,
                  shape: BoxShape.circle,
                ),
                child: const SizedBox.square(dimension: 6),
              ),
              const SizedBox(width: RevericSpacing.xs),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: typo.uiSmall.copyWith(color: colors.textMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: RevericSpacing.xs),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: typo.heading2.copyWith(
              color: tone == 'neutral' ? colors.textPrimary : accent,
              fontFeatures: _tabularFeatures,
            ),
          ),
          if (detail != null) ...[
            const SizedBox(height: RevericSpacing.xxs),
            Text(
              detail!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: typo.uiTiny.copyWith(color: colors.textMuted, height: 1.3),
            ),
          ],
          if (progress != null) ...[
            const SizedBox(height: RevericSpacing.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(RevericRadius.capsule),
              child: SizedBox(
                height: 6,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ColoredBox(color: colors.surfaceContainer),
                    ),
                    FractionallySizedBox(
                      widthFactor: (progress! / 100).clamp(0.0, 1.0),
                      heightFactor: 1,
                      child: ColoredBox(color: accent),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
