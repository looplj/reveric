// 职责: 为作品对话提供无动作、无函数的只读 A2UI 目录，业务卡片只接受资源 ID。
// 关联文件:
//   lib/shared/widgets/a2ui/catalog.dart
//   lib/shared/widgets/a2ui/chat_surface.dart
//   lib/shared/widgets/a2ui/components/work_card.dart

import 'package:a2ui_core/a2ui_core.dart';
import 'package:json_schema_builder/json_schema_builder.dart' show Schema;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'catalog.dart';
import 'component.dart';
import 'components/chart.dart';
import 'components/heatmap.dart';
import 'components/stat.dart';
import 'components/timeline.dart';
import 'components/work_card.dart';

final A2uiCatalog chatA2uiCatalog = A2uiCatalog(
  id: 'reveric-chat-v1',
  protocolVersion: A2uiProtocolVersion.v1_0,
  components: [
    for (final name in const ['Column', 'Card', 'Gap', 'Divider', 'Icon'])
      revericA2uiCatalog.components[name]!,
    A2uiComponent(
      name: 'Row',
      schema: revericA2uiCatalog.components['Row']!.schema,
      // 宽屏或常规手机双列并排，极窄宽度自动回落为单列，避免业务卡撑满整行或溢出。
      builder: (context, node, props, buildChild) {
        final children = props.children('children');
        if (children.isEmpty) {
          return const SizedBox.shrink();
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            const spacing = RevericSpacing.sm;
            final maxWidth = constraints.maxWidth;
            final widgets = children.map(buildChild).toList();
            if (!maxWidth.isFinite || widgets.length == 1 || maxWidth < 340) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < widgets.length; i++) ...[
                    if (i > 0) const SizedBox(height: spacing),
                    widgets[i],
                  ],
                ],
              );
            }
            final columns = maxWidth >= 560 && widgets.length >= 3 ? 3 : 2;
            final tileWidth = (maxWidth - spacing * (columns - 1)) / columns;
            return Wrap(
              spacing: spacing,
              runSpacing: spacing,
              children: [
                for (final widget in widgets)
                  SizedBox(width: tileWidth, child: widget),
              ],
            );
          },
        );
      },
    ),
    A2uiComponent(
      name: 'Text',
      schema: revericA2uiCatalog.components['Text']!.schema,
      // 插件 Text 自动识别 Markdown，聊天卡片不得借此加载图片或打开链接。
      builder: (context, node, props, buildChild) {
        final colors = RevericTheme.colorsOf(context);
        final typo = RevericTheme.typographyOf(context);
        final variant = props.string('variant');
        return Text(
          props.string('text') ?? '',
          style: switch (variant) {
            'caption' => typo.uiSmall.copyWith(color: colors.textMuted),
            'h1' ||
            'h2' ||
            'h3' => typo.uiSemibold.copyWith(color: colors.textPrimary),
            _ => typo.ui.copyWith(color: colors.textPrimary),
          },
        );
      },
    ),
    chatChartComponent,
    chatStatComponent,
    chatTimelineComponent,
    chatHeatmapComponent,
    for (final kind in ChatResourceKind.values) _resourceComponent(kind),
  ],
);

A2uiComponent _resourceComponent(ChatResourceKind kind) {
  final fields = [
    if (kind == ChatResourceKind.canvas_node) 'canvasId',
    kind.field,
  ];
  return A2uiComponent(
    name: kind.component,
    schema: Schema.fromMap({
      'type': 'object',
      'properties': {
        'component': {'const': kind.component},
        for (final field in fields)
          field: {
            'type': 'string',
            'pattern': r'^\S+$',
            'minLength': 1,
            'maxLength': 256,
          },
      },
      'required': ['component', ...fields],
      'additionalProperties': false,
    }),
    builder: (context, node, props, buildChild) => WorkCard(
      kind: kind,
      id: props.string(kind.field)!,
      canvasId: kind == ChatResourceKind.canvas_node
          ? props.string('canvasId')!
          : null,
    ),
  );
}
