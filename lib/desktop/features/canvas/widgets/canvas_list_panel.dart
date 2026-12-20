// 职责: 画布列表面板 — 展示当前小说的所有画布，支持新建/重命名/删除，点击打开工作区画布
// 关联文件:
//   lib/shared/components/reveric_dialog.dart
//   lib/shared/components/reveric_button.dart
//   lib/shared/widgets/confirm_dialog.dart
//   lib/shared/providers/canvas_providers.dart
//   lib/shared/services/canvas_service.dart
//   lib/shared/database/novel_content_database.dart
//   lib/shared/models/novel_workspace.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/canvas.json
//   assets/translations/zh-CN/canvas.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/form.md
//   .agents/rules/design-system.md
//   .agents/rules/icons.md
//   .agents/rules/error-handling.md
//   .agents/rules/i18n.md

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../../../shared/components/reveric_context_menu.dart';
import '../../../../shared/form/form.dart';
import '../../../../shared/logger/app_logger.dart';
import '../../../../shared/components/reveric_placeholder.dart';
import '../../../../shared/database/novel_content_database.dart';
import '../../../../shared/localization/app_localization.dart';
import '../../../../shared/localization/locale_keys.dart';
import '../../../../shared/models/work_ref.dart';
import '../../../../shared/providers/canvas_providers.dart';
import '../../../../shared/services/canvas_service.dart';
import '../../../../shared/theme/theme.dart';
import '../../../../shared/widgets/confirm_dialog.dart';
import '../../../../shared/components/reveric_dialog.dart';
import '../../../../shared/components/reveric_button.dart';

final _log = AppLogger.forModule('CanvasList');

enum _CanvasField<T> implements FieldSchema {
  name<String>(),
  description<String>();

  const _CanvasField();
  @override
  List<Validator<dynamic>>? get validators => null;
}

/// 画布名写入失败时的输入框提示文案。
///
/// 画布名是 AI 路径 `/canvas/{name}` 的键，重名和特殊字符（? /）都会被 service
/// 拒绝；这些失败是用户改个名字就能解决的，走输入框内联报错而不是全局 toast。
String _canvasNameErrorText(
  BuildContext context,
  CanvasServiceException error,
) {
  return switch (error.errorCode) {
    'duplicate_name' => context.t(LocaleKeys.canvasNameDuplicate),
    'invalid_name' => context.t(LocaleKeys.commonNameHasPathChar),
    _ => context.t(LocaleKeys.commonSaveFailed),
  };
}

/// 画布列表面板：嵌入左侧栏 Middle Column，与 chapters/characters 列表同级。
///
/// - 新建画布：弹窗输入名称 → `CanvasCommands.createCanvas` → onOpenCanvas 打开工作区画布。
/// - 点击画布：通过 onOpenCanvas 打开工作区画布。
/// - 右键菜单：重命名 / 删除(软删)。
class CanvasListPanel extends ConsumerWidget {
  const CanvasListPanel({
    super.key,
    required this.work,
    required this.onOpenCanvas,
    this.selectedCanvasId,
  });

  final WorkRef work;

  /// 打开普通画布 —— 由宿主切工作区 selection，把画布渲染进主内容区。
  final ValueChanged<String> onOpenCanvas;

  /// 当前在主内容区打开的画布 id，用于列表高亮。
  final String? selectedCanvasId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canvasesAsync = ref.watch(canvasesProvider(work));

    return canvasesAsync.when(
      data: (canvases) => _CanvasListContent(
        canvases: canvases,
        work: work,
        onOpenCanvas: onOpenCanvas,
        selectedCanvasId: selectedCanvasId,
        ref: ref,
      ),
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => Center(
        child: RevericPlaceholder.error(
          title: context.t(LocaleKeys.commonLoadFailed),
          compact: true,
        ),
      ),
    );
  }
}

class _CanvasListContent extends StatelessWidget {
  const _CanvasListContent({
    required this.canvases,
    required this.work,
    required this.onOpenCanvas,
    required this.selectedCanvasId,
    required this.ref,
  });

  final List<CanvasEntry> canvases;
  final WorkRef work;
  final ValueChanged<String> onOpenCanvas;
  final String? selectedCanvasId;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.only(top: RevericSpacing.sm),
      children: [
        _buildHeader(context),
        ...canvases.map((canvas) => _buildCanvasItem(context, canvas)),
        if (canvases.isEmpty) _buildEmptyHint(context),
      ],
    );
  }

  Widget _buildHeader(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.only(
        left: RevericSpacing.x2l,
        right: RevericSpacing.sm,
        top: RevericSpacing.xs,
        bottom: RevericSpacing.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              context.t(LocaleKeys.canvasTitle),
              style: typo.uiSmallSemibold.copyWith(color: colors.textSecondary),
            ),
          ),
          Text(
            '${canvases.length}',
            style: typo.uiTiny.copyWith(color: colors.textSubtle),
          ),
          const SizedBox(width: RevericSpacing.xs),
          InkWell(
            onTap: () => _showMetadataDialog(context),
            borderRadius: BorderRadius.circular(RevericRadius.small),
            child: Padding(
              padding: const EdgeInsets.all(RevericSpacing.xs),
              child: RevericIcon(
                RevericIcons.add,
                size: 16,
                color: colors.textSubtle,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCanvasItem(BuildContext context, CanvasEntry canvas) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);

    final isSelected = canvas.id == selectedCanvasId;
    final child = Material(
      color: isSelected ? colors.selected : Colors.transparent,
      child: InkWell(
        onTap: () => onOpenCanvas(canvas.id),
        hoverColor: colors.hover,
        child: Padding(
          padding: const EdgeInsets.only(
            left: RevericSpacing.x2l,
            right: RevericSpacing.x2l,
            top: RevericSpacing.xs,
            bottom: RevericSpacing.xs,
          ),
          child: Row(
            children: [
              RevericIcon(
                RevericIcons.frame_corners,
                size: 16,
                color: colors.textSubtle,
              ),
              const SizedBox(width: RevericSpacing.sm),
              Expanded(
                child: Text(
                  canvas.name.isEmpty
                      ? context.t(LocaleKeys.canvasTitle)
                      : canvas.name,
                  style: typo.ui.copyWith(
                    color: isSelected
                        ? colors.textPrimary
                        : colors.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return GestureDetector(
      onSecondaryTapDown: (details) =>
          _showContextMenu(context, details, canvas),
      child: child,
    );
  }

  Widget _buildEmptyHint(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.x2l,
        vertical: RevericSpacing.lg,
      ),
      child: Text(
        context.t(LocaleKeys.canvasEmptyHint),
        style: typo.uiSmall.copyWith(color: colors.textMuted),
      ),
    );
  }

  Future<void> _showMetadataDialog(
    BuildContext context, [
    CanvasEntry? canvas,
  ]) async {
    final created = await showRevericDialog<String>(
      context: context,
      builder: (_) => HookBuilder(
        builder: (dialog) {
          final form = useForm<_CanvasField>(
            initialValues: {
              _CanvasField.name: canvas?.name ?? '',
              _CanvasField.description: canvas?.description ?? '',
            },
          );
          final saving = useState(false);
          Future<void> save() async {
            if (saving.value || !form.validate()) {
              return;
            }
            if (!context.mounted) {
              Navigator.of(dialog).pop();
              return;
            }
            final name = form.getValue<String>(_CanvasField.name)!.trim();
            final rawDescription = form.getValue<String>(
              _CanvasField.description,
            )!;
            final description = rawDescription.trim();
            final descriptionChanged =
                canvas != null &&
                rawDescription != canvas.description &&
                description != canvas.description;
            if (name.isEmpty) {
              form.setError(
                _CanvasField.name,
                dialog.t(LocaleKeys.canvasNameRequired),
              );
              return;
            }
            saving.value = true;
            try {
              final commands = await ref.read(
                canvasCommandsProvider(work).future,
              );
              String? id;
              if (canvas == null) {
                id = await commands.createCanvas(
                  work,
                  name: name,
                  description: description,
                );
              } else if (name != canvas.name || descriptionChanged) {
                await commands.updateMetadata(
                  (work: work, canvasId: canvas.id),
                  name: name != canvas.name ? name : null,
                  description: descriptionChanged ? description : null,
                );
              }
              if (dialog.mounted && ModalRoute.of(dialog)?.isCurrent == true) {
                Navigator.of(dialog).pop(id);
              }
            } catch (error, stackTrace) {
              _log.error(
                'Save canvas metadata failed id=${canvas?.id}',
                error: error,
                stackTrace: stackTrace,
              );
              if (dialog.mounted) {
                saving.value = false;
                form.setError(
                  _CanvasField.name,
                  error is CanvasServiceException
                      ? _canvasNameErrorText(dialog, error)
                      : dialog.t(LocaleKeys.commonSaveFailed),
                );
              }
            }
          }

          return RevericDialog.panel(
            title: Text(
              dialog.t(
                canvas == null
                    ? LocaleKeys.commonCreate
                    : LocaleKeys.canvasRenameCanvas,
              ),
            ),
            width: 400 + RevericSpacing.x4l * 2,
            content: HookedForm<_CanvasField>(
              form: form,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    HookedTextFormField<_CanvasField>(
                      fieldHook: _CanvasField.name,
                      autofocus: true,
                      enabled: !saving.value,
                      label: dialog.t(LocaleKeys.canvasNameHint),
                    ),
                    const SizedBox(height: RevericSpacing.lg),
                    HookedTextFormField<_CanvasField>(
                      fieldHook: _CanvasField.description,
                      enabled: !saving.value,
                      label: dialog.t(LocaleKeys.canvasDescriptionHint),
                      multiline: true,
                      minLines: 3,
                      maxLines: 3,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              RevericButton.secondary(
                label: dialog.t(LocaleKeys.commonCancel),
                onPressed: saving.value
                    ? null
                    : () => Navigator.of(dialog).pop(),
              ),
              RevericButton.primary(
                label: dialog.t(
                  canvas == null
                      ? LocaleKeys.commonCreate
                      : LocaleKeys.commonSave,
                ),
                loading: saving.value,
                onPressed: save,
              ),
            ],
          );
        },
      ),
    );
    if (context.mounted && created != null) {
      onOpenCanvas(created);
    }
  }

  Future<void> _showContextMenu(
    BuildContext context,
    TapDownDetails details,
    CanvasEntry canvas,
  ) async {
    final colors = RevericTheme.colorsOf(context);
    await showRevericContextMenu(
      context: context,
      position: details.globalPosition,
      entries: [
        RevericMenuItem(
          icon: RevericIcons.edit_outlined,
          iconColor: colors.accent,
          label: context.t(LocaleKeys.canvasRenameCanvas),
          onTap: () {
            if (context.mounted) {
              _showMetadataDialog(context, canvas);
            }
          },
        ),
        RevericMenuItem(
          icon: RevericIcons.delete_outline,
          iconColor: colors.deletionBorder,
          labelColor: colors.deletionBorder,
          label: context.t(LocaleKeys.commonDelete),
          onTap: () async {
            if (!context.mounted) {
              return;
            }
            final confirmed = await showConfirmDialog(
              context,
              title: context.t(LocaleKeys.commonDelete),
              message: context.t(LocaleKeys.canvasDeleteConfirm),
              confirmLabel: context.t(LocaleKeys.commonDelete),
              variant: ConfirmDialogVariant.warning,
            );
            if (!confirmed) {
              return;
            }
            if (!context.mounted) {
              return;
            }
            try {
              final commands = await ref.read(
                canvasCommandsProvider(work).future,
              );
              await commands.softDeleteCanvas((
                work: work,
                canvasId: canvas.id,
              ));
            } catch (error, stackTrace) {
              _log.error(
                'Delete canvas failed id=${canvas.id}',
                error: error,
                stackTrace: stackTrace,
              );
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(context.t(LocaleKeys.commonDeleteFailed)),
                  ),
                );
              }
            }
          },
        ),
      ],
    );
  }
}
