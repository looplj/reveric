// 职责: 在同一移动路由组合制片画布、导演台与剪辑，仅在导演台与剪辑期间启用横屏，管理返回保存、引用回传与独立任务对话。
// 关联文件:
//   lib/mobile/features/production/canvas_page.dart
//   lib/mobile/features/production/platform.dart
//   lib/shared/widgets/production/history_region.dart
//   lib/shared/widgets/screenplay/director_shell.dart
//   lib/shared/widgets/editing/canvas_shell.dart
//   lib/mobile/pages/novel_chat_page.dart
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md

import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../shared/components/landscape_scope.dart';
import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/database/app_database.dart' show Novel;
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/ai_provider.dart';
import '../../../shared/models/content_kind.dart';
import '../../../shared/models/novel_workspace.dart';
import '../../../shared/models/queued_chat_message.dart';
import '../../../shared/models/screenplay_workspace_state.dart';
import '../../../shared/providers/production_canvas.dart';
import '../../../shared/providers/production_view.dart';
import '../../../shared/providers/remote_production.dart';
import '../../../shared/providers/workspace_capabilities.dart';
import '../../../shared/providers/screenplay_workspace_state_provider.dart';
import '../../../shared/providers/settings_providers.dart';
import '../../../shared/services/ai/chat_attachments.dart';
import '../../../shared/services/director/session.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/director/viewport.dart';
import '../../../shared/widgets/editing/canvas_shell.dart';
import '../../../shared/widgets/novel_open_boundary.dart';
import '../../../shared/widgets/production/canvas_overlay.dart';
import '../../../shared/widgets/production/edit_session.dart';
import '../../../shared/widgets/production/history_region.dart';
import '../../../shared/widgets/production/platform_adapter.dart';
import '../../../shared/widgets/production/region.dart';
import '../../../shared/widgets/production/scene_recognition.dart';
import '../../../shared/widgets/production/support.dart';
import '../../../shared/widgets/production/text_node.dart';
import '../../../shared/widgets/production/touch_toolbar.dart';
import '../../../shared/widgets/screenplay/director_shell.dart';
import '../../pages/novel_chat_page.dart';
import '../director/export.dart';
import '../director/page.dart' show showMobileDirectorPanel;
import '../editing/host.dart';
import 'platform.dart';
import 'snapshot_binding.dart';
import 'storyboard.dart';
import '../screenplay/editor_page.dart';
import 'workspace_header.dart';

class MobileProductionWorkspacePage extends ConsumerWidget {
  const MobileProductionWorkspacePage.canvas({
    super.key,
    required this.novel,
    this.source = localSource,
    this.canvasId,
    this.nodeId,
    this.onAttachReference,
    this.directorViewportBuilder,
    this.seasonId,
    this.hasMultipleSeasons = false,
  }) : episodeId = '',
       onReturnToScene = null;

  const MobileProductionWorkspacePage.episode({
    super.key,
    required this.novel,
    required this.episodeId,
    this.onReturnToScene,
    this.canvasId,
    this.nodeId,
    this.source = localSource,
    this.onAttachReference,
    this.seasonId,
    this.hasMultipleSeasons = false,
    this.directorViewportBuilder,
  }) : assert(episodeId != '');

  final Novel novel;
  final SourceRef source;
  WorkRef get work => (source: source, workId: novel.id);
  final String? canvasId, nodeId;
  final String episodeId;
  final ValueChanged<String>? onReturnToScene;
  final String? seasonId;
  final bool hasMultipleSeasons;

  /// 从作品聊天打开画布时，返回后将节点引用带回原草稿。
  final ValueChanged<AiContextReference>? onAttachReference;

  @visibleForTesting
  final Widget Function(DirectorSession, ViewState)? directorViewportBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canEdit = ref.watch(
      workspaceCapabilitiesProvider(source).select((access) => access.canEdit),
    );
    final path = novel.contentDatabasePath;
    if (canEdit && (path == null || path.isEmpty)) {
      return Scaffold(
        appBar: AppBar(title: Text(novel.title)),
        body: Center(
          child: RevericPlaceholder.error(
            title: context.t(LocaleKeys.libraryWorkspaceLoadFailed),
          ),
        ),
      );
    }

    final body = Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: RevericTheme.colorsOf(context).canvas,
      body: SafeArea(
        top: false,
        bottom: false,
        child: ProductionPlatformScope(
          adapter: const MobileProductionPlatformAdapter(),
          child: Consumer(
            builder: (context, ref, _) => _workspace(context, ref, canEdit),
          ),
        ),
      ),
    );
    return canEdit ? NovelOpenBoundary(novelId: novel.id, child: body) : body;
  }

  Widget _header(VoidCallback onBack, {bool canRename = false}) =>
      MobileProductionWorkspaceHeader(
        title: novel.title,
        work: work,
        canRename: canRename,
        onBack: onBack,
      );

  Widget _workspace(BuildContext context, WidgetRef ref, bool canEdit) {
    // 聊天卡片只有画布 ID；独立画布没有所属剧集，已从剧集进入时也无需反查。
    final canvas = canvasId;
    final link =
        canvas != null &&
            episodeId.isEmpty &&
            novel.contentKind == contentKindScreenplay
        ? ref.watch(
            productionCanvasEpisodeProvider((work: work, canvasId: canvas)),
          )
        : AsyncData<String?>(episodeId);
    final episode = link.value;
    if (episode == null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: link.isLoading
                ? const CircularProgressIndicator()
                : RevericPlaceholder.error(
                    title: context.t(LocaleKeys.commonLoadFailed),
                  ),
          ),
          ProductionTouchToolbar(
            leading: _header(() => Navigator.of(context).pop()),
            storyboard: false,
            showSwitch: false,
            onSwitch: null,
          ),
        ],
      );
    }
    return canEdit
        ? HookConsumer(
            builder: (context, ref, _) => _editor(context, ref, episode),
          )
        : _canvas(context, episode);
  }

  Widget _canvas(
    BuildContext context,
    String episodeId, {
    ({
      ScreenplayDirectorOpen openDirector,
      ValueChanged<Future<void> Function()?> registerFlush,
      Future<void> Function({String? sceneId, VoidCallback? afterPop}) close,
    })?
    edit,
  }) {
    void close({VoidCallback? afterPop}) {
      if (edit == null) {
        Navigator.of(context).pop();
        afterPop?.call();
      } else {
        unawaited(productionRun(context, () => edit.close(afterPop: afterPop)));
      }
    }

    void attachReference(AiContextReference reference) {
      if (onAttachReference case final attach?) {
        close(afterPop: () => attach(reference));
      } else {
        unawaited(_referenceChat(context, reference, episodeId));
      }
    }

    final leading = _header(
      close,
      canRename: edit != null && episodeId.isEmpty,
    );
    if (edit == null) {
      return ProductionSnapshotBinding(
        episode: (work: work, episodeId: episodeId),
        canvasId: canvasId,
        nodeId: nodeId,
        leading: leading,
        onAttach: attachReference,
        onSource: (sceneId) async {
          if (onReturnToScene case final select?) {
            close(afterPop: () => select(sceneId));
          } else {
            await openRemoteScreenplay(
              context,
              work,
              episodeId: episodeId,
              sceneId: sceneId,
            );
          }
        },
      );
    }
    return ProductionTextAsk(
      ask: (prompt, {model, effort}) => _openTaskChat(
        context,
        episodeId,
        PendingChatHandoff(
          label: '',
          content: prompt,
          initialText: prompt,
          providerId: model?.providerId,
          model: model?.model,
          reasoningEffort: effort,
          autoSend: true,
        ),
      ),
      child: ProductionCanvasRegion(
        platform: const MobileProductionPlatformAdapter(),
        novel: novel,
        episodeId: episodeId,
        touchLeading: leading,
        registerFlush: edit.registerFlush,
        sceneActions: ProductionSceneActions(
          openDirector: edit.openDirector,
          openSource: episodeId.isEmpty
              ? null
              : (id) => edit.close(sceneId: id),
          attachReference: attachReference,
        ),
        storyboardBuilder: episodeId.isEmpty
            ? null
            : ({
                required novel,
                required editSession,
                required focusedClipId,
                required sceneActions,
                required taskActions,
                required onProduce,
              }) => MobileProductionStoryboard(
                work: work,
                episodeId: episodeId,
                focusedClipId: focusedClipId,
                onProduce: (clip) => onProduce(clip.id),
                onSource: sceneActions.openSource,
              ),
      ),
    );
  }

  Future<void> _referenceChat(
    BuildContext context,
    AiContextReference reference,
    String episode,
  ) => _openTaskChat(
    context,
    episode,
    PendingChatHandoff(
      label: reference.label,
      content: '',
      references: [reference],
    ),
  );

  Future<void> _openTaskChat(
    BuildContext context,
    String episode,
    PendingChatHandoff request,
  ) => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => ScaffoldMessenger(
        child: MobileNovelChatPage(
          work: work,
          currentSeasonId: seasonId,
          currentEpisodeId: episode.isEmpty ? null : episode,
          hasMultipleSeasons: hasMultipleSeasons,
          workspaceSection: NovelWorkspaceSection.storyboard,
          handoff: request,
        ),
      ),
    ),
  );

  Widget _editor(BuildContext context, WidgetRef ref, String episodeId) {
    final overlay = useMemoized(
      () => CanvasWorkOverlayBus(handlesRoutePop: true),
    );
    useEffect(() => overlay.dispose, [overlay]);
    final register = useRef<Future<void> Function()?>(null);
    final leaving = useRef(false);
    final allowPop = useState(false);
    final recognitionModel = episodeId.isEmpty
        ? null
        : ref.watch(aiSettingsProvider.select(_recognitionModel));

    Future<void> back({String? sceneId, VoidCallback? afterPop}) async {
      if (leaving.value || allowPop.value) {
        return;
      }
      leaving.value = true;
      try {
        if (overlay.returnsToCanvas) {
          await overlay.popToCanvas();
          return;
        }
        await register.value?.call();
        if (!context.mounted) {
          return;
        }
        if (sceneId != null) {
          final state = screenplayWorkspaceStateControllerProvider(work);
          final controller = ref.read(state.notifier);
          controller.update(
            ref
                .read(state)
                .copyWith(
                  episodeId: episodeId,
                  seasonId: seasonId,
                  sceneId: sceneId,
                  section: ScreenplayWorkspaceSection.script,
                ),
          );
          await controller.flush();
        }
        if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
        allowPop.value = true;
        await WidgetsBinding.instance.endOfFrame;
        if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop();
          afterPop?.call();
        } else if (context.mounted) {
          allowPop.value = false;
        }
      } finally {
        leaving.value = false;
      }
    }

    // 聊天卡片的定位请求交给当前编辑会话，等画布就绪后由画布消费。
    useEffect(() {
      final canvas = canvasId;
      final node = nodeId;
      if (canvas != null && node != null && node.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            ref
                .read(productionCanvasFocusProvider.notifier)
                .request(work: work, canvasId: canvas, nodeId: node);
          }
        });
      }
      return null;
    }, [work, canvasId, nodeId]);

    Future<void> recognize(
      BuildContext directorContext, {
      required Future<void> Function() reset,
    }) async {
      final history = ProductionHistoryScope.of(directorContext);
      final service = history.service;
      final stagingId = ref.read(productionSubpageProvider(work))?.stagingId;
      if (stagingId == null) {
        throw StateError('No active director stage');
      }
      final choice = await showSceneRecognitionDialog(
        directorContext,
        service: service,
        canvasId: history.canvas.id,
      );
      if (choice == null || !directorContext.mounted || !context.mounted) {
        return;
      }
      final asset = await service.requireAsset(choice.assetId, type: 'image');
      if (!directorContext.mounted || !context.mounted) {
        return;
      }
      final model = _recognitionModel(ref.read(aiSettingsProvider));
      if (model == null) {
        ScaffoldMessenger.of(directorContext).showSnackBar(
          SnackBar(
            content: Text(
              directorContext.t(LocaleKeys.aiAttachmentModelUnsupported),
            ),
          ),
        );
        return;
      }
      final file = service.library.resolve(asset);
      if (choice.overwrite) {
        await reset();
      }
      if (!directorContext.mounted || !context.mounted) {
        return;
      }
      final prompt = sceneRecognitionPrompt(
        overwrite: choice.overwrite,
        stagingId: stagingId,
      );
      final title = context.t(LocaleKeys.directorRecognizeTitle);
      await _openTaskChat(
        context,
        episodeId,
        PendingChatHandoff(
          label: title,
          content: prompt,
          initialText: prompt,
          files: [NamedChatFile.path(file, name: p.basename(file))],
          providerId: model.providerId,
          model: model.model,
          autoSend: true,
        ),
      );
    }

    return PopScope(
      canPop: allowPop.value,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(productionRun(context, back));
        }
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          ListenableBuilder(
            listenable: overlay,
            builder: (context, _) => overlay.returnsToCanvas
                ? const LandscapeScope(child: SizedBox.shrink())
                : const SizedBox.shrink(),
          ),
          CanvasWorkOverlayScope(
            bus: overlay,
            child: ProductionHistoryRegion(
              novel: novel,
              episodeId: episodeId,
              child: ScreenplayDirectorShell(
                work: work,
                viewportBuilder: directorViewportBuilder,
                presentPanel: showMobileDirectorPanel,
                exportPresentation: const MobileDirectorExport(),
                recognize: recognitionModel == null ? null : recognize,
                registerFlush: (flush) => register.value = flush,
                builder: (openDirector, registerDirector) {
                  const platform = MobileEditingPlatform();
                  return CanvasEditingShell(
                    episodeId: episodeId.isEmpty ? null : episodeId,
                    novel: novel,
                    platform: platform,
                    readCanvasService: (context) =>
                        ProductionHistoryScope.of(context).service,
                    registerFlush: registerDirector,
                    builder: (registerCanvas) => _canvas(
                      context,
                      episodeId,
                      edit: (
                        openDirector: openDirector,
                        registerFlush: registerCanvas,
                        close: back,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

AiModelOption? _recognitionModel(AiSettings settings) =>
    resolveSelectableModelOption(
      options: settings.availableModelOptions
          .where((model) => model.supportsImageInput)
          .toList(),
      preferredOptionId: settings.defaultChatModelId,
    );
