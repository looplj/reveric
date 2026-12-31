// 职责: 组合剪辑页（顶栏、预览、属性／素材、可拖高度的时间线），管理当前集工程的加载、首次导入与离开保护。
// 关联文件:
//   lib/shared/widgets/editing/controller.dart
//   lib/shared/services/editing/session.dart
//   lib/shared/widgets/editing/preview.dart
//   lib/shared/widgets/editing/timeline.dart
//   lib/shared/widgets/editing/export_dialog.dart
//   lib/shared/widgets/production/canvas_overlay.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
//   assets/translations/en/production.json
//   assets/translations/zh-CN/production.json
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/desktop-window-frame.md
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../components/reveric_badge.dart';
import '../../components/reveric_button.dart';
import '../../components/reveric_icon_button.dart';
import '../../components/reveric_placeholder.dart';
import '../../components/reveric_segmented_control.dart';
import '../../components/reveric_surfaces.dart';
import '../../providers/screenplay_providers.dart';
import '../../providers/production_media.dart';
import '../../models/work_ref.dart';
import '../../database/novel_content_database.dart' show VideoEditingRow;
import '../../hooks/use_production_subpage.dart';
import '../production/canvas_overlay.dart';
import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/editing/document.dart';
import '../../models/production/settings.dart';
import '../../providers/editing.dart';
import '../../services/editing/service.dart';
import '../../theme/theme.dart';
import 'assets.dart';
import 'controller.dart';
import 'export_dialog.dart';
import 'host.dart';
import 'inspector.dart';
import 'nested_timeline.dart';
import 'preview.dart';
import '../../services/editing/session.dart';
import 'support.dart';
import 'timeline.dart';

class EditingRegion extends HookWidget {
  const EditingRegion({
    super.key,
    required WorkRef this.work,
    this.episodeId,
    this.initial,
    required this.editingId,
    required this.onClose,
    required ValueChanged<Future<void> Function()?> this.registerFlush,
    required EditingPlatform this.platform,
  }) : host = null;

  const EditingRegion.hosted({
    super.key,
    required EditingWorkspaceHost this.host,
    required this.editingId,
    required this.onClose,
    this.registerFlush,
  }) : work = null,
       episodeId = null,
       initial = null,
       platform = null;

  final EditingWorkspaceHost? host;
  final EditingPlatform? platform;
  final WorkRef? work;
  final String? episodeId;
  final VideoEditingRow? initial;
  final String editingId;
  final VoidCallback onClose;
  final ValueChanged<Future<void> Function()?>? registerFlush;

  @override
  Widget build(BuildContext context) {
    final stack = useValueNotifier(<(String, String?)>[], [
      work,
      editingId,
      episodeId,
    ]);
    final path = useValueListenable(stack);
    if (host case final external?) {
      return _EditingWorkspace(
        host: external,
        editingId: editingId,
        onClose: onClose,
        registerFlush: registerFlush,
      );
    }
    final (id, episode) = path.lastOrNull ?? (editingId, episodeId);
    return NestedTimelineScope(
      enter: (child, owner) {
        if (child == editingId || path.any((e) => e.$1 == child)) {
          throw const EditingConflict();
        }
        stack.value = [...path, (child, owner)];
      },
      child: _WorkEditingRegion(
        key: ValueKey((work, id)),
        work: work!,
        episodeId: episode,
        initial: path.isEmpty ? initial : null,
        editingId: id,
        onClose: path.isEmpty
            ? onClose
            : () => stack.value = path.sublist(0, path.length - 1),
        registerFlush: registerFlush!,
        platform: platform!,
      ),
    );
  }
}

class _WorkEditingRegion extends HookConsumerWidget {
  const _WorkEditingRegion({
    super.key,
    required this.work,
    required this.episodeId,
    required this.initial,
    required this.editingId,
    required this.onClose,
    required this.registerFlush,
    required this.platform,
  });

  final WorkRef work;
  final String? episodeId;
  final VideoEditingRow? initial;
  final String editingId;
  final VoidCallback onClose;
  final ValueChanged<Future<void> Function()?> registerFlush;
  final EditingPlatform platform;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final projects = ref.watch(editingProjectsProvider(work));
    final renderer = ref.watch(
      editingRendererProvider((work: work, editingId: editingId)),
    );
    final sessions = ref.watch(editingSessionsProvider);
    final screenplay = ref.watch(screenplayQueriesProvider(work).future);
    final host = useMemoized(
      () => projects.hasValue && renderer.hasValue
          ? WorkEditingHost(
              platform: platform,
              episodeId: episodeId,
              projects: projects.requireValue,
              renderer: renderer.requireValue,
              sessions: sessions,
              screenplay: screenplay,
            )
          : null,
      [
        episodeId,
        projects.value,
        renderer.value,
        sessions,
        screenplay,
        platform,
      ],
    );
    if (host == null) {
      if (projects.hasError || renderer.hasError) {
        return Center(
          child: RevericPlaceholder.error(
            title: context.t(LocaleKeys.commonLoadFailed),
            action: RevericButton.secondary(
              label: context.t(LocaleKeys.commonBack),
              onPressed: onClose,
            ),
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }
    return _EditingWorkspace(
      host: host,
      editingId: editingId,
      initial: initial,
      onClose: onClose,
      registerFlush: registerFlush,
    );
  }
}

class _EditingWorkspace extends HookConsumerWidget {
  const _EditingWorkspace({
    this.initial,
    required this.host,
    required this.editingId,
    required this.onClose,
    required this.registerFlush,
  });

  final VideoEditingRow? initial;
  final EditingWorkspaceHost host;
  final String editingId;
  final VoidCallback onClose;
  final ValueChanged<Future<void> Function()?>? registerFlush;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = useMemoized(() => host.acquireSession(editingId), [
      host,
      editingId,
    ]);
    final controller = useMemoized(() => EditingController(session), [
      host,
      session,
    ]);
    final presentPanel = host.platform.presentPanel;
    final touch = presentPanel != null;
    final register = useRef(registerFlush)..value = registerFlush;
    // 在 useListenable 之前注册清理，确保卸载时按逆序先摘除监听再释放 controller/session。
    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          register.value?.call(session.flush);
        }
      });
      return () {
        register.value?.call(null);
        controller.dispose();
        host.releaseSession(session);
      };
    }, [host, session, controller]);
    useListenable(session);
    useListenable(controller);
    final work = host.projects.work;
    final assets = ref.watch(mediaAssetsProvider(work)).value ?? const [];
    controller.sources = useMemoized(
      () => {
        for (final asset in assets)
          if (asset.visibleIn(work)) asset.id: asset,
      },
      [assets, work],
    );
    final settings = useStream(useMemoized(host.watchSpec, [host])).data;
    final ratio = settings?.ratio;
    final loadAttempt = useState(0);
    final load = useFuture(
      useMemoized(() async {
        await host.verifyAccess(editingId);
        await session.load(loadAttempt.value == 0 ? initial : null);
      }, [host, session, editingId, initial, loadAttempt.value]),
    );
    final timelineHeight = useState(368.0);
    final doc = session.document;
    // 空时间线没有可看的属性，可写模式打开时直接落在素材页。
    useEffect(() {
      if (!host.readOnly && doc != null && doc.clips.isEmpty) {
        controller.showAssets(true);
      }
      return null;
    }, [host.readOnly, controller, doc != null]);
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final title = session.title;
    final spec = [
      ?(doc?.ratio ?? ratio),
      if (settings?.resolution case final value?)
        ProductionSettings.resolutionLabel(value),
      '${doc?.fps ?? editingFps} fps',
    ].join(' · ');

    Future<void> openPanel({required bool assets}) async {
      controller.showAssets(assets);
      await presentPanel!(
        context,
        Listenable.merge([controller, session]),
        (sheet) => (
          title: sheet.t(
            controller.assets
                ? LocaleKeys.editingAssets
                : LocaleKeys.editingProperties,
          ),
          body: controller.assets
              ? EditingAssets(controller: controller, host: host, touch: true)
              : EditingInspector(
                  controller: controller,
                  title: title,
                  spec: spec,
                ),
        ),
      );
    }

    Future<void> close() async {
      await session.flush();
      if (context.mounted) {
        onClose();
      }
    }

    final overlay = CanvasWorkOverlayScope.maybeOf(context);
    final overlayRef = useRef(overlay)..value = overlay;
    final closeRef = useRef(close)..value = close;
    final editingGeneration = overlay?.editingGeneration ?? -1;
    useEffect(() {
      final token = editingGeneration;
      final bus = overlayRef.value;
      if (bus == null || token < 0) {
        return null;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        bus.setEditingLeave(token, () => closeRef.value());
      });
      return null;
    }, [editingGeneration]);

    Future<void> export() async {
      if (host.readOnly) {
        return;
      }
      await session.flush();
      final episodeId = host.episodeId;
      if (!context.mounted) {
        return;
      }
      final container = ProviderScope.containerOf(context, listen: false);
      late final work = session.projects.work;
      late final queries = container.read(
        screenplayQueriesProvider(work).future,
      );
      final episode = episodeId == null
          ? null
          : await (await queries).getEpisode((
              work: work,
              episodeId: episodeId,
            ));
      if (episodeId != null && episode == null) {
        throw StateError('The episode no longer exists.');
      }
      if (!context.mounted) {
        return;
      }
      await showEditingExport(
        context,
        platform: host.platform,
        deliverExport: host.deliverExport,
        renderer: host.renderer,
        document: session.document!,
        title: episode == null
            ? session.title
            : editingEpisodeExportName(
                context,
                episode.episodeNumber,
                episode.title,
              ),
      );
    }

    KeyEventResult onKey(FocusNode _, KeyEvent event) {
      if (doc == null || event is KeyUpEvent) {
        return KeyEventResult.ignored;
      }
      // 焦点在输入框里时不拦截。
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused != null &&
          (focused.widget is EditableText ||
              focused.findAncestorWidgetOfExactType<EditableText>() != null)) {
        return KeyEventResult.ignored;
      }
      final key = event.logicalKey;
      final keyboard = HardwareKeyboard.instance;
      final command = keyboard.isMetaPressed || keyboard.isControlPressed;
      final step = key == LogicalKeyboardKey.arrowLeft
          ? -1
          : key == LogicalKeyboardKey.arrowRight
          ? 1
          : 0;
      if (event is KeyRepeatEvent && step == 0) {
        return KeyEventResult.ignored;
      }
      if (key == LogicalKeyboardKey.space) {
        controller.togglePlay?.call();
      } else if (step != 0) {
        controller.seek(controller.playhead.value + step);
      } else if (host.readOnly) {
        return KeyEventResult.ignored;
      } else if (command && key == LogicalKeyboardKey.keyZ) {
        keyboard.isShiftPressed ? session.redo() : session.undo();
      } else if (key == LogicalKeyboardKey.keyS && !command) {
        controller.split(context);
      } else if (key == LogicalKeyboardKey.backspace ||
          key == LogicalKeyboardKey.delete) {
        controller.remove(context);
      } else {
        return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }

    final saveLabel = context.t(
      session.error != null
          ? LocaleKeys.editingSaveBlocked
          : session.saving
          ? LocaleKeys.commonSaving
          : LocaleKeys.editingSaved,
    );
    Widget wrap(Widget child) => touch
        ? ColoredBox(color: colors.surface, child: child)
        : RevericChrome(fallback: colors.surface, child: child);
    return wrap(
      Focus(
        autofocus: true,
        onKeyEvent: onKey,
        child: Column(
          children: [
            if (host.subpageWork case final target?)
              _SubpageReporter(
                work: target,
                label: '${context.t(LocaleKeys.editingTitle)} · $title',
              ),
            KeyedSubtree(
              key: overlay?.editingChromeKey,
              child: host.platform.toolbar(
                leadingInset: overlay?.leadingInset ?? 0,
                trailingInset: overlay?.trailingInset ?? 0,
                barHeight: overlay == null || overlay.captionExtent == 0
                    ? null
                    : overlay.captionExtent,
                leading: touch
                    ? Row(
                        children: [
                          RevericIconButton(
                            icon: RevericIcons.arrow_back,
                            tooltip: context.t(LocaleKeys.commonBack),
                            onPressed: () => editingRun(context, close),
                          ),
                          Expanded(
                            child: Text(
                              title.trim().isEmpty
                                  ? context.t(LocaleKeys.editingTitle)
                                  : title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: typo.uiSmallSemibold,
                            ),
                          ),
                        ],
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          RevericIconButton(
                            icon: RevericIcons.arrow_back,
                            tooltip: context.t(
                              LocaleKeys.productionBackToCanvas,
                            ),
                            onPressed: () => editingRun(context, close),
                          ),
                          if (host.readOnly) ...[
                            const SizedBox(width: RevericSpacing.sm),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 280),
                              child: Text(
                                title.trim().isEmpty
                                    ? context.t(LocaleKeys.editingTitle)
                                    : title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: typo.uiSmallSemibold.copyWith(
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: RevericSpacing.sm),
                            RevericBadge(
                              label: context.t(LocaleKeys.commonReadOnly),
                              color: colors.textMuted,
                            ),
                          ] else ...[
                            _BarDivider(color: colors.borderSubtle),
                            _PanelToggleButton(
                              icon: RevericIcons.folder_outlined,
                              tooltip: context.t(LocaleKeys.editingAssets),
                              active: controller.mediaPanelOpen,
                              onPressed: controller.toggleMediaPanel,
                            ),
                            _BarDivider(color: colors.borderSubtle),
                            RevericIconButton(
                              icon: RevericIcons.undo,
                              tooltip: context.t(LocaleKeys.editingUndo),
                              onPressed: session.canUndo ? session.undo : null,
                            ),
                            RevericIconButton(
                              icon: RevericIcons.redo,
                              tooltip: context.t(LocaleKeys.editingRedo),
                              onPressed: session.canRedo ? session.redo : null,
                            ),
                            const SizedBox(width: RevericSpacing.sm),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: RevericSpacing.sm,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: session.error != null
                                    ? colors.warningBg
                                    : colors.surfaceDim.withValues(alpha: .7),
                                borderRadius: BorderRadius.circular(
                                  RevericRadius.capsule,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  RevericIcon(
                                    session.error != null
                                        ? RevericIcons.warning_circle
                                        : RevericIcons.check,
                                    size: 11,
                                    color: session.error != null
                                        ? colors.warningText
                                        : colors.textMuted,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    saveLabel,
                                    style: typo.uiTiny.copyWith(
                                      color: session.error != null
                                          ? colors.warningText
                                          : colors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                trailing: touch
                    ? [
                        if (!host.readOnly && doc != null && doc.clips.isEmpty)
                          RevericIconButton(
                            icon: RevericIcons.download_simple,
                            tooltip: context.t(LocaleKeys.editingImportAdopted),
                            onPressed: controller.importing
                                ? null
                                : () => editingRun(
                                    context,
                                    () => controller.importAdopted(
                                      context,
                                      host.episodeId,
                                    ),
                                  ),
                          ),
                        if (!host.readOnly)
                          RevericIconButton(
                            key: const ValueKey('editing-open-assets'),
                            icon: RevericIcons.folder_outlined,
                            tooltip: context.t(LocaleKeys.editingAssets),
                            onPressed: doc == null
                                ? null
                                : () => openPanel(assets: true),
                          ),
                        RevericIconButton(
                          key: const ValueKey('editing-open-properties'),
                          icon: RevericIcons.tune,
                          tooltip: context.t(LocaleKeys.editingProperties),
                          onPressed: doc == null
                              ? null
                              : () => openPanel(assets: false),
                        ),
                        if (!host.readOnly)
                          RevericIconButton(
                            key: const ValueKey('editing-open-export'),
                            icon: RevericIcons.share_outlined,
                            tooltip: context.t(LocaleKeys.commonExport),
                            onPressed: doc == null || doc.totalFrames == 0
                                ? null
                                : () => editingRun(context, export),
                          ),
                      ]
                    : [
                        if (!host.readOnly && doc != null && doc.clips.isEmpty)
                          RevericButton.text(
                            label: context.t(LocaleKeys.editingImportAdopted),
                            size: RevericButtonSize.compact,
                            onPressed: controller.importing
                                ? null
                                : () => editingRun(
                                    context,
                                    () => controller.importAdopted(
                                      context,
                                      host.episodeId,
                                    ),
                                  ),
                          ),
                        Flexible(
                          child: Tooltip(
                            message: context.t(LocaleKeys.editingSpecHint),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: RevericSpacing.md,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surfaceContainerHigh,
                                border: Border.all(color: colors.borderSubtle),
                                borderRadius: BorderRadius.circular(
                                  RevericRadius.capsule,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  RevericIcon(
                                    RevericIcons.frame_corners,
                                    size: 12,
                                    color: colors.textMuted,
                                  ),
                                  const SizedBox(width: 5),
                                  Flexible(
                                    child: Text(
                                      spec,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: typo.uiTinySemibold.copyWith(
                                        color: colors.textSecondary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        _PanelToggleButton(
                          icon: RevericIcons.tune,
                          tooltip: context.t(LocaleKeys.editingProperties),
                          active: controller.inspectorPanelOpen,
                          onPressed: controller.toggleInspectorPanel,
                        ),
                        if (!host.readOnly) ...[
                          Container(
                            width: 1,
                            height: 18,
                            color: colors.borderSubtle,
                          ),
                          RevericButton.primary(
                            icon: RevericIcons.download_simple,
                            label: context.t(LocaleKeys.commonExport),
                            size: RevericButtonSize.compact,
                            onPressed: doc == null || doc.totalFrames == 0
                                ? null
                                : () => editingRun(context, export),
                          ),
                        ],
                      ],
              ),
            ),
            if (session.sourceProblem != null ||
                (!host.readOnly && session.error != null))
              _Banner(session: session, controller: controller, touch: touch),
            Expanded(
              child: load.hasError
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            context.t(
                              load.error is EditingSourceProblem
                                  ? LocaleKeys.editingSourceMissing
                                  : LocaleKeys.commonLoadFailed,
                            ),
                          ),
                          if (touch)
                            RevericButton.secondary(
                              label: context.t(LocaleKeys.commonRetry),
                              onPressed: () => loadAttempt.value++,
                            ),
                        ],
                      ),
                    )
                  : doc == null
                  ? const Center(child: CircularProgressIndicator())
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        if (touch) {
                          return Column(
                            children: [
                              Expanded(
                                flex: 45,
                                child: EditingPreview(
                                  controller: controller,
                                  renderer: host.renderer,
                                  touch: true,
                                ),
                              ),
                              Expanded(
                                flex: 55,
                                child: EditingTimeline(
                                  controller: controller,
                                  presentPanel: presentPanel,
                                ),
                              ),
                            ],
                          );
                        }
                        final height = timelineHeight.value.clamp(
                          220.0,
                          (constraints.maxHeight - 240).clamp(
                            220.0,
                            double.infinity,
                          ),
                        );
                        final wide =
                            !host.readOnly && constraints.maxWidth >= 960;
                        return Column(
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  if (wide && controller.mediaPanelOpen)
                                    _MediaPanel(
                                      controller: controller,
                                      host: host,
                                    ),
                                  Expanded(
                                    child: EditingPreview(
                                      controller: controller,
                                      renderer: host.renderer,
                                    ),
                                  ),
                                  if (host.readOnly) ...[
                                    if (controller.inspectorPanelOpen)
                                      _InspectorPanel(
                                        controller: controller,
                                        title: title,
                                        spec: spec,
                                      ),
                                  ] else if (wide) ...[
                                    if (controller.inspectorPanelOpen)
                                      _InspectorPanel(
                                        controller: controller,
                                        title: title,
                                        spec: spec,
                                      ),
                                  ] else if (controller.inspectorPanelOpen)
                                    _Side(
                                      controller: controller,
                                      host: host,
                                      title: title,
                                      spec: spec,
                                    ),
                                ],
                              ),
                            ),
                            _TimelineSplitter(
                              onDragDelta: (dy) =>
                                  timelineHeight.value = (height - dy).clamp(
                                    220.0,
                                    (constraints.maxHeight - 240).clamp(
                                      220.0,
                                      double.infinity,
                                    ),
                                  ),
                            ),
                            SizedBox(
                              height: height,
                              child: EditingTimeline(controller: controller),
                            ),
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SubpageReporter extends HookConsumerWidget {
  const _SubpageReporter({required this.work, required this.label});

  final WorkRef work;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    useProductionSubpage(ref, work, label);
    return const SizedBox.shrink();
  }
}

/// 顶栏竖向分割线。
class _BarDivider extends StatelessWidget {
  const _BarDivider({required this.color});
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 16,
    margin: const EdgeInsets.symmetric(horizontal: RevericSpacing.xs),
    color: color,
  );
}

/// 顶栏侧板展开/收起按钮。
class _PanelToggleButton extends StatelessWidget {
  const _PanelToggleButton({
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.onPressed,
  });
  final String icon;
  final String tooltip;
  final bool active;
  final VoidCallback onPressed;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? colors.selected : Colors.transparent,
        borderRadius: BorderRadius.circular(RevericRadius.iconButton),
        child: InkWell(
          borderRadius: BorderRadius.circular(RevericRadius.iconButton),
          onTap: onPressed,
          child: SizedBox.square(
            dimension: RevericSizes.iconButtonSize,
            child: Center(
              child: RevericIcon(
                icon,
                size: 17,
                color: active ? colors.textPrimary : colors.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 宽屏左栏：独立素材库面板。
class _MediaPanel extends StatelessWidget {
  const _MediaPanel({required this.controller, required this.host});
  final EditingController controller;
  final EditingWorkspaceHost host;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      width: 256,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(right: BorderSide(color: colors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: colors.borderSubtle)),
            ),
            child: Row(
              children: [
                RevericIcon(
                  RevericIcons.folder_outlined,
                  size: 13,
                  color: colors.textMuted,
                ),
                const SizedBox(width: RevericSpacing.xs),
                Text(
                  context.t(LocaleKeys.editingAssets),
                  style: typo.uiSmallSemibold.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: EditingAssets(controller: controller, host: host),
          ),
        ],
      ),
    );
  }
}

/// 宽屏与只读模式右栏：独立属性检查器面板。
class _InspectorPanel extends StatelessWidget {
  const _InspectorPanel({
    required this.controller,
    required this.title,
    required this.spec,
  });
  final EditingController controller;
  final String title, spec;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    return Container(
      width: 276,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(left: BorderSide(color: colors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: RevericSpacing.lg),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: colors.borderSubtle)),
            ),
            child: Row(
              children: [
                RevericIcon(
                  RevericIcons.tune,
                  size: 13,
                  color: colors.textMuted,
                ),
                const SizedBox(width: RevericSpacing.xs),
                Text(
                  context.t(LocaleKeys.editingProperties),
                  style: typo.uiSmallSemibold.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: EditingInspector(
              controller: controller,
              title: title,
              spec: spec,
            ),
          ),
        ],
      ),
    );
  }
}

/// 预览区与时间线之间的拖拽分割条。
class _TimelineSplitter extends HookWidget {
  const _TimelineSplitter({required this.onDragDelta});
  final ValueChanged<double> onDragDelta;
  @override
  Widget build(BuildContext context) {
    final hovered = useState(false);
    final colors = RevericTheme.colorsOf(context);
    return MouseRegion(
      cursor: SystemMouseCursors.resizeUpDown,
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (d) => onDragDelta(d.delta.dy),
        child: Tooltip(
          message: context.t(LocaleKeys.editingResizeTimeline),
          waitDuration: const Duration(seconds: 1),
          child: Container(
            height: 7,
            decoration: BoxDecoration(
              color: hovered.value ? colors.hover : colors.surfaceContainer,
              border: Border(
                top: BorderSide(color: colors.border),
                bottom: BorderSide(color: colors.borderSubtle),
              ),
            ),
            child: Center(
              child: Container(
                width: 32,
                height: 3,
                decoration: BoxDecoration(
                  color: hovered.value ? colors.textMuted : colors.borderInput,
                  borderRadius: BorderRadius.circular(RevericRadius.capsule),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 窄屏桌面右栏：「属性 / 素材」切换。
class _Side extends StatelessWidget {
  const _Side({
    required this.controller,
    required this.host,
    required this.title,
    required this.spec,
  });
  final EditingController controller;
  final EditingWorkspaceHost host;
  final String title, spec;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    return Container(
      width: 276,
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(left: BorderSide(color: colors.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              RevericSpacing.lg,
              RevericSpacing.sm,
              RevericSpacing.lg,
              RevericSpacing.sm,
            ),
            child: RevericSegmentedControl<bool>(
              selected: controller.assets,
              height: 30,
              segments: [
                RevericSegment(
                  value: false,
                  label: context.t(LocaleKeys.editingProperties),
                ),
                RevericSegment(
                  value: true,
                  label: context.t(LocaleKeys.editingAssets),
                ),
              ],
              onChanged: controller.showAssets,
            ),
          ),
          Expanded(
            child: controller.assets
                ? EditingAssets(controller: controller, host: host)
                : EditingInspector(
                    controller: controller,
                    title: title,
                    spec: spec,
                  ),
          ),
        ],
      ),
    );
  }
}

/// 素材失效或保存失败时的提示条。
class _Banner extends StatelessWidget {
  const _Banner({
    required this.session,
    required this.controller,
    required this.touch,
  });
  final EditingSession session;
  final EditingController controller;
  final bool touch;
  @override
  Widget build(BuildContext context) {
    final colors = RevericTheme.colorsOf(context);
    final typo = RevericTheme.typographyOf(context);
    final problem = session.sourceProblem;
    final broken = problem == null
        ? const <EditingClip>[]
        : session.document?.clips.where(problem.affects).toList() ??
              const <EditingClip>[];
    final icon = RevericIcon(
      RevericIcons.warning_circle,
      size: 14,
      color: colors.warningText,
    );
    final text = Text(
      context.t(
        session.error is EditingConflict
            ? LocaleKeys.editingConflict
            : session.error != null
            ? LocaleKeys.editingSaveBlocked
            : LocaleKeys.editingSourceMissing,
      ),
      maxLines: touch ? 1 : null,
      overflow: touch ? TextOverflow.ellipsis : null,
      style: typo.uiSmall.copyWith(color: colors.warningText),
    );
    final actions = [
      if (session.error != null) ...[
        RevericButton.text(
          label: context.t(LocaleKeys.commonRetry),
          size: RevericButtonSize.compact,
          onPressed: () => editingRun(context, session.flush),
        ),
        RevericButton.text(
          label: context.t(LocaleKeys.editingReload),
          size: RevericButtonSize.compact,
          onPressed: () => editingRun(context, session.reload),
        ),
      ] else
        for (final c in broken)
          RevericButton.text(
            label: editingClipLabel(controller, c),
            labelMaxLines: touch ? 1 : null,
            size: RevericButtonSize.compact,
            onPressed: () => session.select(c.id),
          ),
    ];
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: RevericSpacing.lg,
        vertical: RevericSpacing.xs,
      ),
      color: colors.warningBg,
      child: touch
          ? SizedBox(
              height: RevericSizes.touchTargetSize,
              child: Row(
                spacing: RevericSpacing.sm,
                children: [
                  icon,
                  Flexible(child: text),
                  if (actions.isNotEmpty)
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) =>
                            SingleChildScrollView(
                              key: const ValueKey('editing-warning-actions'),
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                spacing: RevericSpacing.sm,
                                children: [
                                  for (final action in actions)
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: constraints.maxWidth,
                                      ),
                                      child: action,
                                    ),
                                ],
                              ),
                            ),
                      ),
                    ),
                ],
              ),
            )
          : Wrap(
              spacing: RevericSpacing.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [icon, text, ...actions],
            ),
    );
  }
}
