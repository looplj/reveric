// 职责: 添加供应商时按预设平台、通用接口、插件分组，并按模型能力筛选。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/widgets/settings/ai_providers_section.dart
//   lib/shared/widgets/settings/provider_config_panel.dart
//   lib/shared/components/reveric_filter_chip.dart
//   lib/mobile/widgets/sheet.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/provider.json
//   assets/translations/zh-CN/provider.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md
//   .agents/rules/i18n.md

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../mobile/widgets/sheet.dart';
import '../../components/reveric_filter_chip.dart';
import '../../components/reveric_placeholder.dart';
import '../../components/reveric_segmented_control.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/ai_provider.dart';
import '../../models/transcription/catalog.dart';
import '../../theme/theme.dart';
import 'ai_providers_section.dart' show localizedProviderTypeName;
import 'provider_logo.dart';

enum _ProviderGroup { presets, protocols, plugins }

_ProviderGroup _groupFor(String type) {
  if (type.startsWith('plugin:')) {
    return _ProviderGroup.plugins;
  }
  return aiProviderTypeConfigs[type]!.fixedBaseUrl
      ? _ProviderGroup.presets
      : _ProviderGroup.protocols;
}

const _pickerKinds = [
  AiModelKind.chat,
  AiModelKind.image,
  AiModelKind.video,
  AiModelKind.audio,
  AiModelKind.music,
  AiModelKind.asr,
];

/// Codex 依赖桌面登录，移动端不提供。
List<String> providerTypePickerTypes() {
  final mobile =
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  final types = [
    for (final type in customAiProviderTypes)
      if (!mobile || type != 'codex') type,
  ];
  const trailingPlatforms = [
    'moss',
    'atlascloud',
    'sand_ai',
    'agnes',
    'openrouter',
    'aiapi_network',
  ];
  const firstTrailingRank = 2;
  final compatibleRank = firstTrailingRank + trailingPlatforms.length;
  bool fixed(String type) => aiProviderTypeConfigs[type]?.fixedBaseUrl ?? false;
  int rank(String type) {
    final trailingIndex = trailingPlatforms.indexOf(type);
    if (trailingIndex >= 0) {
      return firstTrailingRank + trailingIndex;
    }
    return fixed(type)
        ? (type == 'codex' ? 1 : 0)
        : (type == 'openai_compatible' ? compatibleRank : compatibleRank + 1);
  }

  return [
    for (var r = 0; r <= compatibleRank + 1; r++)
      for (final type in types)
        if (rank(type) == r) type,
  ];
}

String providerKindLabel(BuildContext context, AiModelKind kind) =>
    context.t(switch (kind) {
      AiModelKind.chat => LocaleKeys.providerKindChat,
      AiModelKind.image => LocaleKeys.providerKindImage,
      AiModelKind.video => LocaleKeys.providerKindVideo,
      AiModelKind.audio => LocaleKeys.providerKindAudio,
      AiModelKind.music => LocaleKeys.providerKindMusic,
      AiModelKind.asr => LocaleKeys.providerKindAsr,
    });

/// 类型的可选能力。
List<AiModelKind> providerTypePickerKinds(String type) {
  final kinds = aiProviderTypeConfigs[type]?.supportedModelKinds ?? const {};
  return [
    for (final kind in _pickerKinds)
      if (kinds.contains(kind) ||
          (kind == AiModelKind.asr && supportsAsrForProvider(type)))
        kind,
  ];
}

/// 桌面 popover 面板：固定宽度的浮层卡片。
class ProviderTypePickerPanel extends StatelessWidget {
  const ProviderTypePickerPanel({
    super.key,
    required this.onPick,
    this.selected,
  });

  final ValueChanged<String> onPick;
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: RevericSizes.providerTypePickerWidth,
        constraints: const BoxConstraints(
          maxHeight: RevericSizes.providerTypePickerMaxHeight,
        ),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(RevericRadius.card),
          border: Border.all(color: revericCardBorder(colors)),
          boxShadow: revericCardShadows(colors),
        ),
        child: ProviderTypePicker(
          onPick: onPick,
          selected: selected,
          showHeader: true,
        ),
      ),
    );
  }
}

/// 移动端底部弹层；返回选中的类型，取消返回 null。
Future<String?> showProviderTypeSheet(
  BuildContext context, {
  String? selected,
}) {
  return showMobileSheet<String>(
    context: context,
    builder: (sheetContext) => MobileSheetScaffold(
      expand: true,
      header: MobileSheetHeader.closable(
        title: sheetContext.t(LocaleKeys.providerTypePickerTitle),
        onClose: () => Navigator.of(sheetContext).pop(),
      ),
      child: ProviderTypePicker(
        selected: selected,
        showHeader: false,
        onPick: (type) => Navigator.of(sheetContext).pop(type),
      ),
    ),
  );
}

/// 能力筛选 + 类型列表；桌面面板和移动弹层共用。
class ProviderTypePicker extends HookWidget {
  const ProviderTypePicker({
    super.key,
    required this.onPick,
    required this.showHeader,
    this.selected,
  });

  final ValueChanged<String> onPick;
  final bool showHeader;
  final String? selected;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final filter = useState<AiModelKind?>(null);
    final group = useState(
      selected == null ? _ProviderGroup.presets : _groupFor(selected!),
    );
    final segmentTypes = [
      for (final type in providerTypePickerTypes())
        if (_groupFor(type) == group.value) type,
    ];
    int countOf(AiModelKind kind) => segmentTypes
        .where((type) => providerTypePickerKinds(type).contains(kind))
        .length;
    // 切换分段后，若原能力在新分段下无结果，回落到「全部」而不是展示空列表。
    final kind = filter.value;
    final activeFilter = kind != null && countOf(kind) > 0 ? kind : null;
    final types = [
      for (final type in segmentTypes)
        if (activeFilter == null ||
            providerTypePickerKinds(type).contains(activeFilter))
          type,
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeader)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              RevericSpacing.md,
              RevericSpacing.md,
              RevericSpacing.md,
              RevericSpacing.xxs,
            ),
            child: Text(
              context.t(LocaleKeys.providerTypePickerTitle),
              style: typo.uiSmallSemibold.copyWith(color: colors.textPrimary),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            RevericSpacing.md,
            RevericSpacing.sm,
            RevericSpacing.md,
            RevericSpacing.xxs,
          ),
          child: RevericSegmentedControl<_ProviderGroup>(
            selected: group.value,
            onChanged: (value) => group.value = value,
            segments: [
              RevericSegment(
                value: _ProviderGroup.presets,
                label: context.t(LocaleKeys.providerTypePresets),
              ),
              RevericSegment(
                value: _ProviderGroup.protocols,
                label: context.t(LocaleKeys.providerTypeProtocols),
              ),
              RevericSegment(
                value: _ProviderGroup.plugins,
                label: context.t(LocaleKeys.providerTypePlugins),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.md,
            vertical: RevericSpacing.sm,
          ),
          child: Wrap(
            spacing: RevericSpacing.xxs,
            runSpacing: RevericSpacing.xxs,
            children: [
              RevericFilterChip(
                label: context.t(LocaleKeys.commonFilterAll),
                selected: activeFilter == null,
                onTap: () => filter.value = null,
              ),
              for (final kind in _pickerKinds)
                RevericFilterChip(
                  label: providerKindLabel(context, kind),
                  selected: activeFilter == kind,
                  onTap: countOf(kind) == 0 ? null : () => filter.value = kind,
                ),
            ],
          ),
        ),
        Divider(
          height: RevericSizes.dividerThickness,
          color: colors.borderSubtle,
        ),
        Flexible(
          child: types.isEmpty && group.value == _ProviderGroup.plugins
              ? SingleChildScrollView(
                  child: RevericPlaceholder.empty(
                    icon: RevericIcons.stack,
                    compact: true,
                    description: context.t(LocaleKeys.providerTypePluginsEmpty),
                  ),
                )
              : ListView.builder(
                  key: ValueKey((group.value, activeFilter)),
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(RevericSpacing.xs),
                  itemCount: types.length,
                  itemBuilder: (context, i) => _TypeRow(
                    type: types[i],
                    highlight: activeFilter,
                    selected: types[i] == selected,
                    onTap: () => onPick(types[i]),
                  ),
                ),
        ),
      ],
    );
  }
}

class _TypeRow extends StatelessWidget {
  const _TypeRow({
    required this.type,
    required this.highlight,
    required this.selected,
    required this.onTap,
  });

  final String type;
  final AiModelKind? highlight;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final noteKey = switch (type) {
      'openai_compatible' => LocaleKeys.providerTypeNoteOpenaiCompatible,
      'minimax' => LocaleKeys.providerTypeNoteMinimax,
      'doubao' => LocaleKeys.providerTypeNoteDoubao,
      _ => null,
    };

    return Material(
      color: selected ? colors.selected : Colors.transparent,
      borderRadius: BorderRadius.circular(RevericRadius.medium),
      child: InkWell(
        onTap: onTap,
        hoverColor: colors.hover,
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: RevericSpacing.md,
            vertical: RevericSpacing.sm,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ProviderLogo(type: type),
              const SizedBox(width: RevericSpacing.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      localizedProviderTypeName(context, type),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: typo.uiSmall.copyWith(
                        fontWeight: FontWeight.w500,
                        color: colors.textPrimary,
                      ),
                    ),
                    if (noteKey != null) ...[
                      const SizedBox(height: RevericSpacing.xxs),
                      Text(
                        context.t(noteKey),
                        style: typo.uiTiny.copyWith(color: colors.textMuted),
                      ),
                    ],
                    const SizedBox(height: RevericSpacing.xs),
                    ProviderKindTags(
                      kinds: providerTypePickerKinds(type),
                      highlight: highlight,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 能力标签行；[highlight] 对应当前筛选的能力。
class ProviderKindTags extends StatelessWidget {
  const ProviderKindTags({super.key, required this.kinds, this.highlight});

  final List<AiModelKind> kinds;
  final AiModelKind? highlight;

  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Wrap(
      spacing: RevericSpacing.xxs,
      runSpacing: RevericSpacing.xxs,
      children: [
        for (final kind in kinds)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.xs),
            decoration: BoxDecoration(
              color: kind == highlight
                  ? colors.accentAmber.withValues(alpha: 0.15)
                  : colors.surfaceContainer,
              borderRadius: BorderRadius.circular(RevericRadius.small),
            ),
            child: Text(
              providerKindLabel(context, kind),
              style: typo.uiTiny.copyWith(
                color: kind == highlight
                    ? colors.accentAmber
                    : colors.textMuted,
              ),
            ),
          ),
      ],
    );
  }
}
