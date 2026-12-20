// 职责: 在同一移动横屏路由组合制片画布、导演台与剪辑，管理返回保存与常驻聊天。
// 关联文件:
//   lib/mobile/features/production/canvas_page.dart
//   lib/mobile/features/production/platform.dart
//   lib/shared/widgets/production/history_region.dart
//   lib/shared/widgets/screenplay/director_shell.dart
//   lib/shared/widgets/editing/canvas_shell.dart
//   lib/shared/widgets/ai/chat/floating.dart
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
import '../../../shared/components/reveric_icon_button.dart';
import '../../../shared/components/reveric_placeholder.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/database/app_database.dart' show Novel;
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/ai_provider.dart';
import '../../../shared/models/novel_workspace.dart';
import '../../../shared/models/queued_chat_message.dart';
import '../../../shared/models/screenplay_workspace_state.dart';
import '../../../shared/providers/production_chat.dart';
import '../../../shared/providers/production_view.dart';
import '../../../shared/providers/screenplay_workspace_state_provider.dart';
import '../../../shared/providers/settings_providers.dart';
import '../../../shared/services/ai/chat_attachments.dart';
import '../../../shared/services/director/session.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/ai/chat/floating.dart';
import '../../../shared/widgets/canvas/glass.dart';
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
import '../../../shared/widgets/screenplay/director_shell.dart';
import '../../pages/novel_chat_page.dart';
import '../director/export.dart';
import '../director/page.dart' show showMobileDirectorPanel;
import '../editing/host.dart';
import 'platform.dart';
import 'storyboard.dart';

class MobileProductionWorkspacePage extends HookConsumerWidget {
  const MobileProductionWorkspacePage.canvas({
    super.key,
    required this.novel,
    this.initialChatHandoff,
    this.openChatOnEntry = false,
    this.directorViewportBuilder,
  }) : episodeId = '',
       seasonId = null,
       hasMultipleSeasons = false;

  const MobileProductionWorkspacePage.episode({
    super.key,
    required this.novel,
    required this.episodeId,
    this.seasonId,
    this.hasMultipleSeasons = false,
    this.directorViewportBuilder,
  }) : assert(episodeId != ''),
       initialChatHandoff = null,
       openChatOnEntry = false;

  final Novel novel;
  final String episodeId;
  final String? seasonId;
  final bool hasMultipleSeasons;
  final PendingChatHandoff? initialChatHandoff;
  final bool openChatOnEntry;

  @visibleForTesting
  final Widget Function(DirectorSession, ViewState)? directorViewportBuilder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = novel.contentDatabasePath;
    const productionPlatform = MobileProductionPlatformAdapter();
    final overlay = useMemoized(
      () => CanvasWorkOverlayBus(handlesRoutePop: true),
    );
    useEffect(() => overlay.dispose, [overlay]);
    final register = useRef<Future<void> Function()?>(null);
    final leaving = useRef(false);
    final allowPop = useState(false);
    final handoff = useState(initialChatHandoff);
    final chatId = useState<String?>(null);
    final recognitionModel = episodeId.isEmpty
        ? null
        : ref.watch(aiSettingsProvider.select(_recognitionModel));
    final chat = productionChatProvider(localWorkRef(novel.id));
    final chatState = ref.read(chat.notifier);
    final chatOpen = ref.watch(chat.select((state) => state.open));
    final chatStarted = useRef(false);
    if (chatOpen) {
      chatStarted.value = true;
    }
    useEffect(() {
      if (path != null && path.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            chatState.setCanvas(true);
            if (openChatOnEntry || initialChatHandoff != null) {
              chatState.setOpen(true);
            }
          }
        });
      }
      return () {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          chatState.setCanvas(false);
        });
      };
    }, [chatState, path]);

    Future<void> back({String? sceneId}) async {
      if (leaving.value || allowPop.value) return;
      leaving.value = true;
      try {
        if (overlay.returnsToCanvas) {
          await overlay.popToCanvas();
          return;
        }
        await register.value?.call();
        if (!context.mounted) return;
        if (sceneId != null) {
          final state = screenplayWorkspaceStateControllerProvider(
            localWorkRef(novel.id),
          );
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
        } else if (context.mounted) {
          allowPop.value = false;
        }
      } finally {
        leaving.value = false;
      }
    }

    void openChat(PendingChatHandoff request) {
      handoff.value = request;
      chatState.setOpen(true);
    }

    // 独立制片画布和剧集共用制片工具，canvas 分区仅用于按名称寻址的构思画布。
    const section = NovelWorkspaceSection.storyboard;
    final currentEpisodeId = episodeId.isEmpty ? null : episodeId;

    // 自动发送的任务独立开会话，避免覆盖浮窗草稿或占用正在运行的会话队列。
    Future<void> openTaskChat(PendingChatHandoff request) async {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ScaffoldMessenger(
            child: MobileNovelChatPage(
              novelId: novel.id,
              databasePath: path!,
              currentSeasonId: seasonId,
              currentEpisodeId: currentEpisodeId,
              hasMultipleSeasons: hasMultipleSeasons,
              workspaceSection: section,
              handoff: request,
            ),
          ),
        ),
      );
    }

    Future<void> recognize(
      BuildContext directorContext, {
      required Future<void> Function() reset,
    }) async {
      final history = ProductionHistoryScope.of(directorContext);
      final service = history.service;
      final stagingId = ref
          .read(productionSubpageProvider(localWorkRef(novel.id)))
          ?.stagingId;
      if (stagingId == null) throw StateError('No active director stage');
      final choice = await showSceneRecognitionDialog(
        directorContext,
        service: service,
        canvasId: history.canvas.id,
      );
      if (choice == null || !directorContext.mounted || !context.mounted) {
        return;
      }
      final asset = await service.requireAsset(choice.assetId, type: 'image');
      if (!directorContext.mounted || !context.mounted) return;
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
      if (choice.overwrite) await reset();
      if (!directorContext.mounted || !context.mounted) return;
      final prompt = sceneRecognitionPrompt(
        overwrite: choice.overwrite,
        stagingId: stagingId,
      );
      final title = context.t(LocaleKeys.directorRecognizeTitle);
      await openTaskChat(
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

    if (path == null || path.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: Text(novel.title)),
        body: Center(
          child: RevericPlaceholder.error(
            title: context.t(LocaleKeys.libraryWorkspaceLoadFailed),
          ),
        ),
      );
    }

    return LandscapeScope(
      child: NovelOpenBoundary(
        novelId: novel.id,
        child: PopScope(
          canPop: allowPop.value,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              unawaited(productionRun(context, back));
            }
          },
          child: Scaffold(
            resizeToAvoidBottomInset: false,
            backgroundColor: RevericTheme.colorsOf(context).canvas,
            body: SafeArea(
              top: false,
              bottom: false,
              child: CanvasWorkOverlayScope(
                bus: overlay,
                child: ProductionPlatformScope(
                  adapter: productionPlatform,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ProductionHistoryRegion(
                        novel: novel,
                        episodeId: episodeId,
                        child: ScreenplayDirectorShell(
                          novelId: novel.id,
                          databasePath: path,
                          viewportBuilder: directorViewportBuilder,
                          presentPanel: showMobileDirectorPanel,
                          exportPresentation: const MobileDirectorExport(),
                          recognize: recognitionModel == null
                              ? null
                              : recognize,
                          registerFlush: (flush) => register.value = flush,
                          builder: (openDirector, registerDirector) {
                            Widget canvas(
                              ValueChanged<Future<void> Function()?>
                              registerCanvas,
                            ) {
                              return _WorkspaceCanvas(
                                target: (novel: novel, episodeId: episodeId),
                                onBack: () => productionRun(context, back),
                                registerFlush: registerCanvas,
                                ask: (prompt, {model, effort}) => openTaskChat(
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
                                actions: ProductionSceneActions(
                                  openDirector: openDirector,
                                  openSource: episodeId.isEmpty
                                      ? null
                                      : (id) => back(sceneId: id),
                                  attachReference: (reference) => openChat(
                                    PendingChatHandoff(
                                      label: reference.label,
                                      content: '',
                                      references: [reference],
                                    ),
                                  ),
                                ),
                              );
                            }

                            const platform = MobileEditingPlatform();
                            return CanvasEditingShell(
                              episodeId: episodeId.isEmpty ? null : episodeId,
                              novel: novel,
                              platform: platform,
                              readCanvasService: (context) =>
                                  ProductionHistoryScope.of(context).service,
                              registerFlush: registerDirector,
                              builder: canvas,
                            );
                          },
                        ),
                      ),
                      FloatingAiChat(
                        open: chatOpen,
                        onOpenChanged: chatState.setOpen,
                        sessionId: chatId.value,
                        mobileWorkspace: true,
                        panel: chatStarted.value
                            ? MobileNovelChatPanel(
                                novelId: novel.id,
                                databasePath: path,
                                currentSeasonId: seasonId,
                                currentEpisodeId: currentEpisodeId,
                                hasMultipleSeasons: hasMultipleSeasons,
                                workspaceSection: section,
                                visible:
                                    chatOpen &&
                                    (ModalRoute.isCurrentOf(context) ?? true),
                                handoff: handoff.value,
                                onCollapse: () => chatState.setOpen(false),
                                onSessionIdChanged: (id) => chatId.value = id,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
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

class _WorkspaceCanvas extends StatelessWidget {
  const _WorkspaceCanvas({
    required this.target,
    required this.onBack,
    required this.registerFlush,
    required this.ask,
    required this.actions,
  });

  final ({Novel novel, String episodeId}) target;
  final VoidCallback onBack;
  final ValueChanged<Future<void> Function()?> registerFlush;
  final void Function(String prompt, {AiModelOption? model, String? effort})
  ask;
  final ProductionSceneActions actions;

  @override
  Widget build(BuildContext context) {
    final (:novel, :episodeId) = target;
    return Stack(
      fit: StackFit.expand,
      children: [
        ProductionTextAsk(
          ask: ask,
          child: ProductionCanvasRegion(
            platform: const MobileProductionPlatformAdapter(),
            novel: novel,
            episodeId: episodeId,
            canvasTopInset: RevericSpacing.xs + RevericSizes.touchTargetSize,
            registerFlush: registerFlush,
            sceneActions: actions,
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
                    novel: novel,
                    episodeId: episodeId,
                    focusedClipId: focusedClipId,
                    onProduce: onProduce,
                    onSource: sceneActions.openSource,
                  ),
          ),
        ),
        Positioned(
          top: RevericSpacing.xs,
          left: RevericSpacing.md,
          child: CanvasGlass(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                RevericIconButton(
                  icon: RevericIcons.arrow_back,
                  tooltip: context.t(LocaleKeys.commonBack),
                  onPressed: onBack,
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * .31,
                  ),
                  child: Text(
                    novel.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RevericTheme.typographyOf(context).uiSemibold,
                  ),
                ),
                const SizedBox(width: RevericSpacing.md),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
