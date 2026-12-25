// 职责: 统一的 AI 模型选择器 — compact（chat composer）与 field（表单）两种形态共用同一下拉菜单。
// 关联文件:
//   lib/shared/models/ai_provider.dart
//   lib/shared/models/provider_brand.dart
//   lib/shared/components/reveric_search_field.dart
//   lib/shared/widgets/ai/reasoning_effort_bars.dart
//   lib/shared/widgets/settings/provider_logo.dart
//   assets/translations/en/ai.json
//   assets/translations/zh-CN/ai.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   lib/desktop/widgets/ai/chat/composer.dart
//   lib/desktop/widgets/agent_management/subagent_edit_panel.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/settings.json
//   assets/translations/zh-CN/settings.json
// 遵循的 Rules:
//   .agents/rules/icons.md
//   .agents/rules/design-system.md
//   .agents/rules/search-debounce.md
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../../shared/components/reveric_search_field.dart';
import '../../../../shared/models/ai_provider.dart';
import '../../../../shared/models/provider_brand.dart';
import '../../../../shared/theme/theme.dart';
import '../../../../shared/localization/app_localization.dart';
import '../../../../shared/localization/locale_keys.dart';
import '../../../../shared/widgets/ai/reasoning_effort_bars.dart';
import '../../../../shared/widgets/ai/provider_model_icon.dart';
import '../../../../shared/widgets/settings/provider_logo.dart';
import '../../agent_management/ai_providers_page.dart';

/// 模型选择回调类型
typedef SelectModelCallback = void Function(AiModelOption option);

/// 模型 + effort 选择回调（用于菜单右侧的推理强度栏）
typedef SelectModelWithEffortCallback =
    void Function(AiModelOption option, String effort);

enum _ModelSelectorVariant { compact, field }

/// 菜单高度估算 — 与 [_ModelMenuContent] 布局保持一致，供定位时限高 / 翻转。
///
/// [effortCount] 为右侧推理强度栏需要容纳的档位数（无该栏时为 0），
/// 模型很少时面板仍要高到能放下全部档位。
double _estimateModelMenuHeight({
  required int modelCount,
  required bool hasUnset,
  required bool showAddModel,
  int effortCount = 0,
}) {
  const maxVisibleItems = 8;
  const itemHeight = 56.0;
  const footerHeight = 45.0;

  // ListView 上下 padding（RevericSpacing.xs）。
  const listPadding = RevericSpacing.xs * 2;
  final rowCount = modelCount + (hasUnset ? 1 : 0);
  final listHeight = rowCount > maxVisibleItems
      ? maxVisibleItems * itemHeight
      : rowCount * itemHeight;
  final effortHeight = effortCount * _effortRowHeight;
  return _modelMenuSearchHeight +
      math.max(listHeight, effortHeight) +
      listPadding +
      (showAddModel ? footerHeight : 0);
}

/// 菜单顶部搜索框占用的高度（含上方留白）；右侧推理强度栏标题与之等高。
const _modelMenuSearchHeight = RevericSizes.fieldHeightSm + RevericSpacing.sm;

/// 模型列表的基准宽度（compact 形态固定值）；窗口放不下时只压窄模型列。
const _modelColumnWidth = 320.0;

/// 右侧推理强度栏宽度。只放档位标题和说明，不放模型名。
const _effortColumnWidth = 180.0;

/// 左侧服务商栏宽度（候选模型来自两个及以上服务商时出现）。
const _providerRailWidth = 56.0;

/// 服务商栏里的品牌 logo 边长。小于 36 的点击区，选中底色留得出来。
const _providerRailLogoSize = 28.0;

/// 推理强度栏单个档位的最小行高，长标签换行时由列表容纳。
const _effortRowHeight = 52.0;

/// 统一模型选择器。
///
/// - [ModelSelector.compact]：chat composer 用的紧凑触发器（模型名 + 箭头），
///   下拉菜单向上弹出；回调返回选中的 [AiModelOption]。
/// - [ModelSelector.field]：表单用的整宽边框触发器（provider 图标 + 模型名 +
///   provider 名），下拉菜单向下弹出；回调返回选中项 id（`null` 表示未设置）。
///
/// 两种形态共用同一套下拉菜单 [_ModelMenuContent]（provider 图标 / 模型名 /
/// provider 显示名 / 选中态对勾 / 可选「未设置」项 / 可选「添加模型」页脚）。
/// 模型行 / 触发器上展示的 effort：选中项优先用会话值，否则回落到模型默认档位。
String? _displayEffortFor({
  required AiModelOption option,
  required bool selected,
  required String? selectedEffort,
}) {
  if (option.reasoningEfforts == null || option.reasoningEfforts!.isEmpty) {
    return null;
  }
  if (selected && selectedEffort != null) {
    return selectedEffort;
  }
  return defaultEffortFor(option);
}

class ModelSelector extends StatefulWidget {
  /// 紧凑形态（chat composer）。
  const ModelSelector.compact({
    super.key,
    required this.modelName,
    required this.resolvedId,
    required this.availableModels,
    required this._onSelect,
    this.colors,
    this.typo,
    this.disabledModelIds = const {},

    this.autoOpenTrigger,
    this.onMenuVisibilityChanged,
    this.selectedEffort,
    this.compactMaxWidth,
    this._onSelectWithEffort,
    this.showAddModel = true,
  }) : _variant = _ModelSelectorVariant.compact,
       _onChanged = null,
       selectedId = resolvedId,
       unsetLabel = null,
       placeholder = null,
       emptyMessage = null,
       enabled = true,
       dense = false;

  /// 字段形态（表单）。[onChanged] 收到 `null` 表示选择了「未设置」项。
  ///
  /// 传入 [onSelectWithEffort] 时，菜单右侧出现推理强度栏，闭合态触发器
  /// 也展示当前 [selectedEffort] 药丸（与 compact 形态一致）。
  const ModelSelector.field({
    super.key,
    required this.availableModels,
    required this.selectedId,
    required this._onChanged,
    this.unsetLabel,
    this.placeholder,
    this.emptyMessage,
    this.enabled = true,
    this.dense = false,
    this.disabledModelIds = const {},

    this.showAddModel = false,
    this.selectedEffort,
    this._onSelectWithEffort,
  }) : _variant = _ModelSelectorVariant.field,
       _onSelect = null,
       colors = null,
       typo = null,
       modelName = '',
       compactMaxWidth = null,
       resolvedId = selectedId ?? '',
       autoOpenTrigger = null,
       onMenuVisibilityChanged = null;

  final _ModelSelectorVariant _variant;

  /// compact 形态由调用方传入主题色（composer 中已就近持有）；field 形态从
  /// context 解析。
  final RevericColors? colors;
  final RevericTypography? typo;

  /// compact 形态：闭合态显示的模型名。
  final String modelName;

  /// compact 形态：触发器可使用的最大宽度；为空时保持内容本征宽度。
  final double? compactMaxWidth;

  /// compact 形态：当前模型 resolved id。
  final String resolvedId;

  /// compact 形态：当前选中模型的 reasoning effort（推理模型才有）。
  final String? selectedEffort;

  /// field 形态：当前选中 option id（`null` 表示未设置）。
  final String? selectedId;

  /// 候选模型列表（由调用方按需过滤）。
  final List<AiModelOption> availableModels;

  /// 当前不可选择的模型 id。
  final Set<String> disabledModelIds;

  /// field 形态：非空时菜单首项为「未设置」项，且未选中时闭合态显示此文案。
  final String? unsetLabel;

  /// field 形态：未选中且无 [unsetLabel] 时的斜体占位文案。
  final String? placeholder;

  /// field 形态：候选为空且非空时显示的提示文案。
  final String? emptyMessage;

  /// field 形态：是否允许编辑。`false` 时禁用并隐藏展开箭头。
  final bool enabled;

  /// field 形态：紧凑布局（更小内边距）。
  final bool dense;

  /// 是否在菜单底部显示「添加模型」页脚（点击打开设置）。
  final bool showAddModel;

  /// compact 形态：外部增量触发自动打开菜单。
  final ValueNotifier<int>? autoOpenTrigger;

  /// compact 形态：菜单打开/关闭回调。
  final ValueChanged<bool>? onMenuVisibilityChanged;

  final SelectModelCallback? _onSelect;
  final SelectModelWithEffortCallback? _onSelectWithEffort;
  final ValueChanged<String?>? _onChanged;

  /// 把选择结果分发到对应形态的回调。`null` 表示「未设置」（仅 field 形态）。
  void _emit(AiModelOption? option) {
    if (_variant == _ModelSelectorVariant.compact) {
      if (option != null) {
        _onSelect!(option);
      }
    } else {
      _onChanged!(option?.id);
    }
  }

  @override
  State<ModelSelector> createState() => _ModelSelectorState();
}

class _ModelSelectorState extends State<ModelSelector> {
  OverlayEntry? _menuEntry;
  bool _openedByAuto = false;

  bool get _isCompact => widget._variant == _ModelSelectorVariant.compact;

  @override
  void initState() {
    super.initState();
    widget.autoOpenTrigger?.addListener(_onAutoOpenTrigger);
  }

  @override
  void didUpdateWidget(covariant ModelSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.autoOpenTrigger != widget.autoOpenTrigger) {
      oldWidget.autoOpenTrigger?.removeListener(_onAutoOpenTrigger);
      widget.autoOpenTrigger?.addListener(_onAutoOpenTrigger);
    }
  }

  @override
  void dispose() {
    widget.autoOpenTrigger?.removeListener(_onAutoOpenTrigger);
    _hideMenu(notify: false);
    super.dispose();
  }

  void _onAutoOpenTrigger() {
    if (_menuEntry != null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _menuEntry != null) {
        return;
      }
      _showMenu(openedByAuto: true);
    });
  }

  RevericColors _colorsOf(BuildContext context) =>
      widget.colors ?? RevericTheme.colorsOf(context);
  RevericTypography _typoOf(BuildContext context) =>
      widget.typo ?? RevericTheme.typographyOf(context);

  @override
  Widget build(BuildContext context) {
    final colors = _colorsOf(context);
    final typo = _typoOf(context);

    if (_isCompact) {
      return _buildCompactTrigger(context, colors, typo);
    }
    return _buildFieldTrigger(context, colors, typo);
  }

  /// 触发器上的 effort 药丸 — 纯展示当前档位，切换在模型菜单右侧的
  /// 推理强度栏中进行；无推理档位或缺少回调时返回 null。compact 与
  /// field 形态共用。
  Widget? _currentEffortPill({required RevericColors colors}) {
    if (widget._onSelectWithEffort == null) {
      return null;
    }
    final currentOption = widget.availableModels
        .where((opt) => opt.id == widget.resolvedId)
        .firstOrNull;
    final effort = currentOption == null
        ? null
        : _displayEffortFor(
            option: currentOption,
            selected: true,
            selectedEffort: widget.selectedEffort,
          );
    if (effort == null) {
      return null;
    }
    return _EffortPill(effort: effort, colors: colors);
  }

  // ---- compact trigger（chat composer）----------------------------------
  Widget _buildCompactTrigger(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    final modelName = Text(
      widget.modelName,
      style: typo.uiSmall.copyWith(color: colors.textPrimary),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    // 与制片输入栏的参数下拉同一套触发器：前置模型图标 + 模型名 + 小箭头。
    final trigger = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        RevericIcon(RevericIcons.auto_awesome, size: 15, color: colors.accent),
        const SizedBox(width: RevericSpacing.sm),
        if (widget.compactMaxWidth == null)
          modelName
        else
          Flexible(child: modelName),
        if (_currentEffortPill(colors: colors) case final effortPill?) ...[
          const SizedBox(width: 4),
          effortPill,
        ],
        const SizedBox(width: RevericSpacing.xxs),
        RevericIcon(
          RevericIcons.expand_more,
          size: 11,
          color: colors.textSubtle,
        ),
      ],
    );
    return TapRegion(
      groupId: this,
      child: GestureDetector(
        onTap: _toggleMenu,
        child: widget.compactMaxWidth == null
            ? trigger
            : ConstrainedBox(
                constraints: BoxConstraints(maxWidth: widget.compactMaxWidth!),
                child: trigger,
              ),
      ),
    );
  }

  // ---- field trigger（表单）---------------------------------------------
  Widget _buildFieldTrigger(
    BuildContext context,
    RevericColors colors,
    RevericTypography typo,
  ) {
    // 与 RevericSelect 触发器保持一致的固定高度（默认 36 / dense 32），
    // 避免在表单里与 RevericSelect 并排时高度不一致。
    final triggerHeight = widget.dense
        ? RevericSizes.fieldHeightSm
        : RevericSizes.fieldHeight;

    if (widget.availableModels.isEmpty && widget.emptyMessage != null) {
      return Container(
        constraints: BoxConstraints(minHeight: triggerHeight),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(RevericRadius.large),
          border: Border.all(color: colors.borderInput),
        ),
        child: Text(
          widget.emptyMessage!,
          style: typo.ui.copyWith(color: colors.textMuted),
        ),
      );
    }

    final selectedOption = widget.selectedId == null
        ? null
        : widget.availableModels
              .where((opt) => opt.id == widget.selectedId)
              .firstOrNull;

    return TapRegion(
      groupId: this,
      child: GestureDetector(
        onTap: widget.enabled ? _toggleMenu : null,
        child: Container(
          height: triggerHeight,
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(RevericRadius.large),
            border: Border.all(color: colors.borderInput),
          ),
          padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
          child: Row(
            children: [
              Expanded(
                child: selectedOption != null
                    ? LayoutBuilder(
                        builder: (context, constraints) {
                          final maxProviderWidth = (constraints.maxWidth * 0.35)
                              .clamp(0.0, double.infinity);
                          return Row(
                            children: [
                              RevericIcon(
                                providerModelIcon(selectedOption.providerId),
                                size: 16,
                                color: widget.enabled
                                    ? colors.textSecondary
                                    : colors.textMuted,
                              ),
                              const SizedBox(width: RevericSpacing.sm),
                              Flexible(
                                child: Text(
                                  selectedOption.displayModelName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: typo.ui.copyWith(
                                    color: widget.enabled
                                        ? colors.textPrimary
                                        : colors.textMuted,
                                  ),
                                ),
                              ),
                              if (selectedOption
                                  .providerDisplayName
                                  .isNotEmpty) ...[
                                const SizedBox(width: RevericSpacing.sm),
                                ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxWidth: maxProviderWidth,
                                  ),
                                  child: Text(
                                    selectedOption.providerDisplayName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: typo.uiSmall.copyWith(
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                      )
                    : Text(
                        widget.unsetLabel ?? widget.placeholder ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: typo.ui.copyWith(
                          color: colors.textSubtle,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
              ),
              if (_currentEffortPill(colors: colors)
                  case final effortPill?) ...[
                const SizedBox(width: RevericSpacing.sm),
                effortPill,
              ],
              if (widget.enabled) ...[
                const SizedBox(width: RevericSpacing.sm),
                RevericIcon(
                  RevericIcons.expand_more,
                  size: 18,
                  color: colors.textMuted,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ---- overlay menu ------------------------------------------------------
  void _toggleMenu() {
    if (_menuEntry == null) {
      _showMenu();
    } else {
      _hideMenu();
    }
  }

  void _showMenu({bool openedByAuto = false}) {
    if (_menuEntry != null) {
      return;
    }
    final renderBox = context.findRenderObject() as RenderBox?;
    final overlayState = Overlay.of(context, rootOverlay: true);
    final overlayBox = overlayState.context.findRenderObject() as RenderBox?;
    if (renderBox == null || overlayBox == null) {
      return;
    }

    final colors = _colorsOf(context);
    final typo = _typoOf(context);
    final btnPos = renderBox.localToGlobal(Offset.zero, ancestor: overlayBox);
    final btnRight = btnPos.dx + renderBox.size.width;
    final btnBottom = btnPos.dy + renderBox.size.height;
    _openedByAuto = openedByAuto;

    // 调用方接管 effort 时菜单右侧加一栏推理强度：点模型只切换选中项、菜单
    // 保持打开，点档位才提交并关闭。
    final showEffortColumn = widget._onSelectWithEffort != null;
    final effortColumnWidth = showEffortColumn ? _effortColumnWidth : 0.0;
    final showProviderRail =
        widget.availableModels
            .map((option) => option.providerId)
            .toSet()
            .length >
        1;
    // 两侧附加栏宽度固定，窗口放不下时只压窄模型列。
    final sideColumnsWidth =
        effortColumnWidth + (showProviderRail ? _providerRailWidth : 0.0);
    final maxEffortCount = showEffortColumn
        ? widget.availableModels.fold<int>(
            0,
            (count, option) =>
                math.max(count, option.reasoningEfforts?.length ?? 0),
          )
        : 0;

    final desiredMenuHeight = _estimateModelMenuHeight(
      modelCount: widget.availableModels.length,
      hasUnset: widget.unsetLabel != null,
      showAddModel: widget.showAddModel,
      effortCount: maxEffortCount,
    );

    _ModelMenuContent buildMenuContent({double? maxHeight}) {
      return _ModelMenuContent(
        colors: colors,
        typo: typo,
        resolvedId: widget.resolvedId,
        availableModels: widget.availableModels,
        disabledModelIds: widget.disabledModelIds,

        unsetLabel: widget.unsetLabel,
        showAddModel: widget.showAddModel,
        selectedEffort: widget.selectedEffort,
        maxHeight: maxHeight,
        effortCount: maxEffortCount,
        showProviderRail: showProviderRail,
        // 自动弹出时输入焦点还在聊天输入框，不抢。
        autofocusSearch: !_openedByAuto,
        onSelect: (option) {
          if (!showEffortColumn) {
            _hideMenu();
          }
          widget._emit(option);
        },
        onSelectWithEffort: widget._onSelectWithEffort == null
            ? null
            : (option, effort) {
                _hideMenu();
                widget._onSelectWithEffort!(option, effort);
              },

        onAddModel: () {
          _hideMenu();
          showAiProviderSettingsDialog(context);
        },
      );
    }

    _menuEntry = OverlayEntry(
      builder: (menuContext) {
        final gap = RevericSpacing.xs;
        final margin = RevericSpacing.sm;
        final overlayWidth = overlayBox.size.width;
        // compact：向上弹出、右对齐，宽度不足时向左扩展、只压窄模型列；
        // 空间不足时限高避免溢出裁切。
        if (_isCompact) {
          final desiredWidth = _modelColumnWidth + sideColumnsWidth;
          final panelLeft = math.max(margin, btnRight - desiredWidth);
          final spaceAbove = math.max(0.0, btnPos.dy - gap - margin);
          final maxHeight = math.min(desiredMenuHeight, spaceAbove);
          return Positioned(
            left: panelLeft,
            width: btnRight - panelLeft,
            bottom: overlayBox.size.height - btnPos.dy + gap,
            child: TapRegion(
              groupId: this,
              consumeOutsideTaps: !_openedByAuto,
              onTapOutside: (_) => _hideMenu(),
              child: buildMenuContent(maxHeight: maxHeight),
            ),
          );
        }
        // field：优先向下，下方不够则向上；模型列宽度跟随触发器（不窄于 280），
        // 加上推理强度栏后右侧放不下时整体左移。
        final menuWidth = math.min(
          math.max(renderBox.size.width, 280.0) + sideColumnsWidth,
          overlayWidth - margin * 2,
        );
        final panelLeft = math.max(
          margin,
          math.min(btnPos.dx, overlayWidth - margin - menuWidth),
        );
        final spaceBelow = math.max(
          0.0,
          overlayBox.size.height - btnBottom - gap - margin,
        );
        final spaceAbove = math.max(0.0, btnPos.dy - gap - margin);
        // 下方能放下，或下方空间不少于上方时向下；否则向上，避免贴底裁切。
        final openDown =
            spaceBelow >= desiredMenuHeight || spaceBelow >= spaceAbove;
        final maxHeight = math.min(
          desiredMenuHeight,
          openDown ? spaceBelow : spaceAbove,
        );
        return Positioned(
          left: panelLeft,
          width: menuWidth,
          top: openDown ? btnBottom + gap : null,
          bottom: openDown ? null : overlayBox.size.height - btnPos.dy + gap,
          child: TapRegion(
            groupId: this,
            consumeOutsideTaps: true,
            onTapOutside: (_) => _hideMenu(),
            child: buildMenuContent(maxHeight: maxHeight),
          ),
        );
      },
    );
    overlayState.insert(_menuEntry!);
    if (mounted) {
      setState(() {});
    }
    widget.onMenuVisibilityChanged?.call(true);
  }

  void _hideMenu({bool notify = true}) {
    final entry = _menuEntry;
    if (entry == null) {
      return;
    }
    _menuEntry = null;
    _openedByAuto = false;
    entry.remove();
    if (notify && mounted) {
      setState(() {});
    }
    if (notify) {
      widget.onMenuVisibilityChanged?.call(false);
    }
  }
}

class _ModelMenuContent extends StatefulWidget {
  const _ModelMenuContent({
    required this.colors,
    required this.typo,
    required this.resolvedId,
    required this.availableModels,
    required this.disabledModelIds,

    required this.onSelect,

    required this.onAddModel,
    this.unsetLabel,
    this.showAddModel = true,
    this.selectedEffort,
    this.onSelectWithEffort,
    this.effortCount = 0,
    this.showProviderRail = false,
    this.maxHeight,
    this.autofocusSearch = true,
  });

  /// 打开菜单时是否把焦点放进搜索框。
  final bool autofocusSearch;

  final RevericColors colors;
  final RevericTypography typo;
  final String resolvedId;
  final List<AiModelOption> availableModels;
  final Set<String> disabledModelIds;

  /// 选中模型（`null` 为「未设置」项）。有推理强度栏（传入
  /// [onSelectWithEffort]）时菜单不关闭，由本菜单就地更新选中项；
  /// 再点当前项不回调，避免调用方把档位重置成默认值。
  final ValueChanged<AiModelOption?> onSelect;

  final VoidCallback onAddModel;
  final String? unsetLabel;
  final bool showAddModel;

  /// 打开菜单时会话已选的 effort（推理模型才有）。
  final String? selectedEffort;

  /// 在推理强度栏选择档位后的回调。
  final void Function(AiModelOption, String)? onSelectWithEffort;

  /// 候选模型中最多的档位数，用于估算推理强度栏所需高度。
  final int effortCount;

  /// 是否在模型列表左侧显示服务商栏，按服务商筛选模型。
  final bool showProviderRail;

  /// Overlay 可用高度上限；为空则按内容估算高度。
  final double? maxHeight;

  @override
  State<_ModelMenuContent> createState() => _ModelMenuContentState();
}

class _ModelMenuContentState extends State<_ModelMenuContent> {
  /// 已 debounce、trim 并转小写的搜索词。
  String _query = '';

  /// 菜单内的当前选中项；有推理强度栏时点模型只更新它，菜单保持打开。
  late String _selectedId = widget.resolvedId;

  /// 当前选中项的会话 effort；切换模型后为 null，回落到新模型默认档位。
  late String? _selectedEffort = widget.selectedEffort;

  /// 服务商栏筛选的 provider id；null 表示全部。
  String? _providerFilter;

  bool _matches(AiModelOption option) =>
      _query.isEmpty ||
      option.displayModelName.toLowerCase().contains(_query) ||
      option.model.toLowerCase().contains(_query) ||
      option.providerDisplayName.toLowerCase().contains(_query);

  void _select(AiModelOption? option) {
    final id = option?.id ?? '';
    if (widget.onSelectWithEffort != null) {
      // 再点当前模型不是切换。onSelect 会让调用方把档位重置成默认值，
      // 右栏的勾选却留在原来的档位。
      if (id == _selectedId) {
        return;
      }
      setState(() {
        _selectedId = id;
        _selectedEffort = null;
      });
    }
    widget.onSelect(option);
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    final typo = widget.typo;
    final selectedId = _selectedId;
    final unsetLabel = widget.unsetLabel;
    final showAddModel = widget.showAddModel;
    final maxHeight = widget.maxHeight;
    final providerFilter = _providerFilter;
    final availableModels = widget.availableModels
        .where(
          (option) =>
              (providerFilter == null || option.providerId == providerFilter) &&
              _matches(option),
        )
        .toList();
    const itemHeight = 56.0;
    const footerHeight = 45.0;
    // 搜索或按服务商筛选时只留匹配的模型，「未设置」项不参与。
    final hasUnset =
        unsetLabel != null && _query.isEmpty && providerFilter == null;
    final selectedIsUnset = hasUnset && selectedId.isEmpty;

    // 高度按完整列表估算，搜索过滤时面板不跳动。
    final desiredHeight = _estimateModelMenuHeight(
      modelCount: widget.availableModels.length,
      hasUnset: unsetLabel != null,
      showAddModel: showAddModel,
      effortCount: widget.effortCount,
    );
    final height = maxHeight == null
        ? desiredHeight
        : math.min(desiredHeight, maxHeight);

    final modelColumn = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            RevericSpacing.sm,
            RevericSpacing.sm,
            RevericSpacing.sm,
            0,
          ),
          child: RevericDebouncedSearchField(
            hint: context.t(LocaleKeys.commonSearch),
            autofocus: widget.autofocusSearch,
            height: RevericSizes.fieldHeightSm,
            onDebouncedChanged: (query) {
              if (mounted) {
                setState(() => _query = query);
              }
            },
          ),
        ),
        Expanded(
          child: ListView(
            primary: false,
            padding: const EdgeInsets.symmetric(vertical: RevericSpacing.xs),
            children: [
              if (hasUnset)
                SizedBox(
                  height: itemHeight,
                  child: _UnsetRow(
                    colors: colors,
                    typo: typo,
                    label: unsetLabel,
                    selected: selectedIsUnset,
                    onTap: () => _select(null),
                  ),
                ),
              for (final option in availableModels)
                SizedBox(
                  height: itemHeight,
                  child: _ModelRow(
                    colors: colors,
                    typo: typo,
                    option: option,
                    selected: option.id == selectedId,
                    disabled: widget.disabledModelIds.contains(option.id),

                    onTap: () => _select(option),
                  ),
                ),
            ],
          ),
        ),
      ],
    );

    final selectedOption = widget.availableModels
        .where((option) => option.id == selectedId)
        .firstOrNull;
    // 服务商筛选和搜索只改可见列表。当前模型不在里面时右栏改回提示，
    // 点档位不能提交这个被藏起来的模型。
    final selectedIsVisible = availableModels.any(
      (option) => option.id == selectedId,
    );
    final effortOption = selectedIsVisible ? selectedOption : null;
    final onSelectWithEffort = widget.onSelectWithEffort;

    return Material(
      color: colors.canvas,
      borderRadius: BorderRadius.circular(RevericRadius.large),
      clipBehavior: Clip.antiAlias,
      elevation: 8,
      shadowColor: Colors.black54,
      child: SizedBox(
        height: height,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.showProviderRail) ...[
                    SizedBox(
                      width: _providerRailWidth - 1,
                      child: _ProviderRail(
                        colors: colors,
                        typo: typo,
                        availableModels: widget.availableModels,
                        selectedProviderId: providerFilter,
                        onSelect: (providerId) =>
                            setState(() => _providerFilter = providerId),
                      ),
                    ),
                    VerticalDivider(width: 1, color: colors.border),
                  ],
                  Expanded(child: modelColumn),
                  if (onSelectWithEffort != null) ...[
                    VerticalDivider(width: 1, color: colors.border),
                    SizedBox(
                      width: _effortColumnWidth - 1,
                      child: _EffortColumn(
                        colors: colors,
                        typo: typo,
                        option: effortOption,
                        effort: effortOption == null
                            ? null
                            : _displayEffortFor(
                                option: effortOption,
                                selected: true,
                                selectedEffort: _selectedEffort,
                              ),
                        onSelect: (effort) =>
                            onSelectWithEffort(effortOption!, effort),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (showAddModel) ...[
              Divider(height: 1, color: colors.border),
              InkWell(
                onTap: widget.onAddModel,
                child: SizedBox(
                  height: footerHeight - 1,
                  child: Center(
                    child: Text(
                      context.t(LocaleKeys.aiAddModel),
                      style: typo.ui.copyWith(color: colors.textMuted),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _UnsetRow extends StatelessWidget {
  const _UnsetRow({
    required this.colors,
    required this.typo,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final RevericColors colors;
  final RevericTypography typo;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
        child: Row(
          children: [
            RevericIcon(
              RevericIcons.block_rounded,
              size: 18,
              color: selected ? colors.accent : colors.textSecondary,
            ),
            const SizedBox(width: RevericSpacing.md),
            Expanded(
              child: Text(
                label,
                style: typo.ui.copyWith(
                  color: selected ? colors.accent : colors.textPrimary,
                ),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
              ),
            ),
            if (selected)
              RevericIcon(
                RevericIcons.check_rounded,
                size: 18,
                color: colors.accent,
              ),
          ],
        ),
      ),
    );
  }
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({
    required this.colors,
    required this.typo,
    required this.option,
    required this.selected,
    required this.disabled,

    required this.onTap,
  });

  final RevericColors colors;
  final RevericTypography typo;
  final AiModelOption option;
  final bool selected;
  final bool disabled;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: disabled ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
        child: Row(
          children: [
            RevericIcon(
              providerModelIcon(option.providerId),
              size: 18,
              color: disabled
                  ? colors.textSubtle
                  : selected
                  ? colors.accent
                  : colors.textMuted,
            ),
            const SizedBox(width: RevericSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    option.displayModelName,
                    style: typo.ui.copyWith(
                      color: disabled
                          ? colors.textSubtle
                          : selected
                          ? colors.accent
                          : colors.textPrimary,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                  Text(
                    option.providerDisplayName,
                    style: typo.uiTiny.copyWith(
                      color: disabled ? colors.textSubtle : colors.textMuted,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ],
              ),
            ),
            if (selected)
              Padding(
                padding: const EdgeInsets.only(left: RevericSpacing.sm),
                child: RevericIcon(
                  RevericIcons.check_rounded,
                  size: 18,
                  color: colors.accent,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ---- effort widgets (shared between trigger + menu) --------------------------

/// effort 药丸 — 紧凑触发器上显示当前选中的 effort 级别。
class _EffortPill extends StatelessWidget {
  const _EffortPill({required this.effort, required this.colors});
  final String effort;
  final RevericColors colors;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 1, 6, 1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: colors.accentWarm.withValues(alpha: 0.14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          RevericIcon(
            RevericIcons.lightning,
            size: 11,
            color: colors.accentWarm,
          ),
          const SizedBox(width: 3),
          Text(
            reasoningEffortLabelOf(context, effort),
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              height: 1.4,
              color: colors.accentWarm,
            ),
          ),
        ],
      ),
    );
  }
}

/// 模型菜单左侧的服务商栏 — 首项「全部」，其后每个服务商一项，点击筛选模型列表。
///
/// 有品牌素材的渠道展示 logo，悬停 tooltip 显示名称。没有素材的渠道
/// （插件、未收录类型）仍用名称前两个字区分。
class _ProviderRail extends StatelessWidget {
  const _ProviderRail({
    required this.colors,
    required this.typo,
    required this.availableModels,
    required this.selectedProviderId,
    required this.onSelect,
  });

  final RevericColors colors;
  final RevericTypography typo;
  final List<AiModelOption> availableModels;

  /// 当前筛选的 provider id；null 表示全部。
  final String? selectedProviderId;

  final ValueChanged<String?> onSelect;

  /// 有品牌素材时展示 logo；否则用名称前两个字，避免未收录渠道挤成同一个字母。
  Widget _providerMark(AiModelOption option) {
    final type = option.providerType ?? option.providerId;
    if (providerLogoAsset(type) != null) {
      return ProviderLogo(type: type, size: _providerRailLogoSize);
    }
    return Text(
      option.providerDisplayName.characters.take(2).toString(),
      maxLines: 1,
    );
  }

  @override
  Widget build(BuildContext context) {
    // 按候选列表中首次出现的顺序列出服务商。
    final providers = <String, AiModelOption>{};
    for (final option in availableModels) {
      providers.putIfAbsent(option.providerId, () => option);
    }

    Widget item({
      required String tooltip,
      required bool selected,
      required VoidCallback onTap,
      required Widget child,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: RevericSpacing.xxs),
        child: Center(
          child: Tooltip(
            message: tooltip,
            waitDuration: const Duration(milliseconds: 400),
            child: Material(
              color: selected
                  ? colors.surfaceContainerHigh
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(RevericRadius.medium),
              child: InkWell(
                borderRadius: BorderRadius.circular(RevericRadius.medium),
                onTap: onTap,
                child: SizedBox.square(
                  dimension: 36,
                  child: Center(
                    child: IconTheme.merge(
                      data: IconThemeData(
                        size: 18,
                        color: selected ? colors.textPrimary : colors.textMuted,
                      ),
                      child: DefaultTextStyle.merge(
                        style: typo.uiTinySemibold.copyWith(
                          color: selected
                              ? colors.textPrimary
                              : colors.textMuted,
                        ),
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return ListView(
      primary: false,
      padding: const EdgeInsets.symmetric(vertical: RevericSpacing.sm),
      children: [
        item(
          tooltip: context.t(LocaleKeys.commonFilterAll),
          selected: selectedProviderId == null,
          onTap: () => onSelect(null),
          child: const RevericIcon(RevericIcons.category_outlined),
        ),
        for (final option in providers.values)
          item(
            tooltip: option.providerDisplayName,
            selected: selectedProviderId == option.providerId,
            onTap: () => onSelect(option.providerId),
            child: _providerMark(option),
          ),
      ],
    );
  }
}

/// 模型菜单右侧的推理强度栏 — 跟随菜单内选中的模型，点档位即提交。
///
/// 选中项不支持推理档位（含「未设置」）时只显示提示，栏位不收起，
/// 避免切换模型时面板宽度跳动。
class _EffortColumn extends StatelessWidget {
  const _EffortColumn({
    required this.colors,
    required this.typo,
    required this.option,
    required this.effort,
    required this.onSelect,
  });

  final RevericColors colors;
  final RevericTypography typo;

  /// 菜单内当前选中的模型；「未设置」时为 null。
  final AiModelOption? option;

  /// [option] 当前展示的档位；不支持推理档位时为 null。
  final String? effort;

  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final efforts = option?.reasoningEfforts;
    final selectedEffort = effort;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: _modelMenuSearchHeight,
          padding: const EdgeInsets.fromLTRB(
            RevericSpacing.lg,
            RevericSpacing.sm,
            RevericSpacing.lg,
            0,
          ),
          alignment: Alignment.centerLeft,
          child: Text(
            context.t(LocaleKeys.aiReasoningEffort),
            style: typo.uiSmall.copyWith(color: colors.textMuted),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        Expanded(
          child: efforts == null || efforts.isEmpty || selectedEffort == null
              ? Padding(
                  padding: const EdgeInsets.all(RevericSpacing.lg),
                  child: Text(
                    context.t(LocaleKeys.aiReasoningEffortUnavailable),
                    style: typo.uiSmall.copyWith(color: colors.textSubtle),
                  ),
                )
              : ListView(
                  primary: false,
                  padding: const EdgeInsets.symmetric(
                    vertical: RevericSpacing.xs,
                  ),
                  children: [
                    for (final item in efforts)
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: _effortRowHeight,
                        ),
                        child: InkWell(
                          onTap: () => onSelect(item),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: RevericSpacing.lg,
                            ),
                            child: Row(
                              children: [
                                ReasoningEffortBars(
                                  total: efforts.length,
                                  level: efforts.indexOf(item),
                                ),
                                const SizedBox(width: RevericSpacing.md),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        reasoningEffortLabelOf(context, item),
                                        style: typo.ui.copyWith(
                                          color: item == selectedEffort
                                              ? colors.accent
                                              : colors.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        reasoningEffortHintOf(context, item),
                                        style: typo.uiTiny.copyWith(
                                          color: colors.textMuted,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                if (item == selectedEffort)
                                  RevericIcon(
                                    RevericIcons.check_rounded,
                                    size: 16,
                                    color: colors.accent,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// 模型不可用统一提示 — 展示在输入框/模型选择器上方，
/// 替代在模型选择菜单里逐个模型展示禁用原因。
class ModelsUnavailableNotice extends StatelessWidget {
  /// 创建 ModelsUnavailableNotice
  const ModelsUnavailableNotice({
    super.key,
    required this.reason,
    required this.colors,
    required this.typo,
  });

  /// 禁用原因文案
  final String reason;

  /// 主题颜色
  final RevericColors colors;

  /// 字体样式
  final RevericTypography typo;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.md,
        vertical: RevericSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.warningText.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(RevericRadius.medium),
        border: Border.all(color: colors.warningText.withValues(alpha: 0.18)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RevericIcon(
            RevericIcons.block_rounded,
            size: 14,
            color: colors.warningText,
          ),
          const SizedBox(width: RevericSpacing.xs),
          Expanded(
            child: Text(
              reason,
              style: typo.uiTiny.copyWith(color: colors.textMuted),
            ),
          ),
        ],
      ),
    );
  }
}
