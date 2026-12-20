// 职责: 为桌面分集制作组合分镜、剪辑、导演和共享画布。
// 关联文件:
//   lib/shared/widgets/production/region.dart
//   lib/desktop/features/production/platform.dart
//   lib/desktop/features/storyboard/region.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json
// 遵循的 Rules:
//   .agents/rules/hooks.md

import 'package:file_selector/file_selector.dart' show XFile;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../../shared/models/work_ref.dart';
import '../../../shared/database/app_database.dart' show Novel;
import '../../../shared/models/production/library_asset.dart';
import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/models/ai_provider.dart';
import '../../../shared/models/novel_workspace.dart';
import '../../../shared/providers/production_media.dart';
import '../../../shared/providers/screenplay_workspace_state_provider.dart';
import '../../../shared/providers/storyboard.dart';
import '../../../shared/services/ai/chat_attachments.dart' show NamedChatFile;
import '../../../shared/services/production/canvas_service.dart';
import '../../../shared/theme/theme.dart';
import '../../../shared/widgets/editing/canvas_shell.dart';
import '../../../shared/widgets/production/support.dart';
import '../../../shared/widgets/production/edit_session.dart';
import '../../../shared/widgets/production/history_region.dart';
import '../../../shared/widgets/production/platform_adapter.dart';
import '../../../shared/widgets/production/region.dart' as shared;
import '../../../shared/widgets/production/scene_recognition.dart';
import '../../../shared/widgets/production/text_node.dart';
import '../../../shared/widgets/screenplay/chrome.dart';
import '../../../shared/widgets/screenplay/director_shell.dart';
import '../../../shared/widgets/screenplay/loading.dart';
import '../../widgets/desktop_window_frame.dart';
import '../asset/asset_library_view.dart';
import '../editing/platform.dart';
import '../storyboard/region.dart';
import 'platform.dart';

/// 向聊天发一段制片相关的话；带 [files] 时这些文件作为附件放在正文之前。
/// [send] 为 true 时打开聊天后直接发送，否则只预填、由用户补完再发。
/// 带 [model] 时用该模型和 [effort] 档位新开对话并直接发送。
typedef ProductionAsk =
    void Function(
      String prompt, {
      List<XFile> files,
      bool send,
      AiModelOption? model,
      String? effort,
      List<AiContextReference> references,
    });

class ProductionRegion extends HookConsumerWidget {
  const ProductionRegion({
    super.key,
    required this.novel,
    required this.registerFlush,
    this.selectedClipId,
    this.onAsk,
    this.onAddFrame,
    this.chat,
  });
  final Novel novel;
  final ValueChanged<Future<void> Function()?> registerFlush;
  final String? selectedClipId;
  final ProductionAsk? onAsk;
  final AddProductionFrame? onAddFrame;

  /// 浮在画布、剪辑和导演台上方的聊天层，由宿主按当前视图决定是否提供。
  final Widget? chat;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final workspace = ref.watch(
      screenplayWorkspaceStateControllerProvider(localWorkRef(novel.id)),
    );
    final askRef = useRef(onAsk)..value = onAsk;
    final flushRef = useRef(registerFlush)..value = registerFlush;
    // 聊天状态只更新浮层；制作内容按作品与导航目标更新，自身的数据订阅仍照常重建。
    // 宿主每次 build 都会创建回调，通过 ref 转发以免缓存旧闭包。
    final content = useMemoized(
      () {
        if (workspace.episodeId == null) {
          return const SizedBox.shrink();
        }
        final path = novel.contentDatabasePath!;
        final episodeId = workspace.episodeId!;
        final ask = onAsk == null
            ? null
            : (
                String prompt, {
                List<XFile> files = const [],
                bool send = false,
                AiModelOption? model,
                String? effort,
                List<AiContextReference> references = const [],
              }) => askRef.value?.call(
                prompt,
                files: files,
                send: send,
                model: model,
                effort: effort,
                references: references,
              );
        Future<void> recognize(
          BuildContext context, {
          required Future<void> Function() reset,
        }) async {
          final library = ref.read(mediaLibraryServiceProvider);
          final shots = await ref.read(
            storyboardServiceProvider(localWorkRef(novel.id)).future,
          );
          if (!context.mounted) {
            return;
          }
          final service = ProductionCanvasService(shots, library, novel.id);
          final canvas = await service.ensureCanvas(episodeId);
          if (!context.mounted) {
            return;
          }
          final choice = await showSceneRecognitionDialog(
            context,
            service: service,
            canvasId: canvas.id,
          );
          if (choice == null) {
            return;
          }
          final asset = await service.requireAsset(
            choice.assetId,
            type: 'image',
          );
          if (choice.overwrite) {
            await reset();
          }
          final file = service.library.resolve(asset);
          ask!(
            sceneRecognitionPrompt(overwrite: choice.overwrite),
            files: [NamedChatFile.path(file, name: p.basename(file))],
          );
        }

        return ScreenplayDirectorShell(
          key: ValueKey(episodeId),
          novelId: novel.id,
          databasePath: path,
          recognize: ask == null ? null : recognize,
          navigationTarget: (episodeId, workspace.sceneId, selectedClipId),
          registerFlush: (flush) => flushRef.value(flush),
          builder: (open, register) => ProductionHistoryRegion(
            novel: novel,
            episodeId: episodeId,
            child: CanvasEditingShell(
              platform: const DesktopEditingPlatform(),
              readCanvasService: (context) =>
                  ProductionHistoryScope.of(context).service,
              novel: novel,
              episodeId: episodeId,
              registerFlush: register,
              builder: (registerCanvas) => ProductionTextAsk(
                ask: ask == null
                    ? null
                    : (prompt, {model, effort}) =>
                          ask(prompt, send: true, model: model, effort: effort),
                child: ProductionCanvasRegion(
                  novel: novel,
                  episodeId: episodeId,
                  registerFlush: registerCanvas,
                  selectedClipId: selectedClipId,
                  sceneActions: ProductionSceneActions(
                    ask: ask,
                    attachReference: ask == null
                        ? null
                        : (reference) => ask('', references: [reference]),
                    openDirector: open,
                  ),
                ),
              ),
            ),
          ),
        );
      },
      [
        novel,
        workspace.episodeId,
        workspace.sceneId,
        selectedClipId,
        onAsk != null,
      ],
    );
    if (workspace.episodeId == null) {
      if (!workspace.isHydrated) {
        return const ScreenplayLoading();
      }
      return Center(child: Text(context.t(LocaleKeys.storyboardNoEpisode)));
    }
    return ProductionPlatformScope(
      adapter: desktopProductionPlatform,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (onAddFrame == null)
            content
          else
            ProductionFrameChatScope(
              episodeId: workspace.episodeId!,
              onAdd: onAddFrame!,
              child: content,
            ),
          // 放在两个子页面外，打开剪辑或导演台时不会随底层画布一起隐藏。
          if (chat != null)
            Positioned.fill(
              top: ScreenplayRegionToolbar.floatingExtent,
              child: chat!,
            ),
        ],
      ),
    );
  }
}

class ProductionCanvasRegion extends shared.ProductionCanvasRegion {
  const ProductionCanvasRegion({
    super.key,
    required super.novel,
    required super.episodeId,
    required super.registerFlush,
    super.selectedClipId,
    required super.sceneActions,
  }) : super(
         platform: desktopProductionPlatform,
         storyboardBuilder: StoryboardRegion.new,
         assetDrawerBuilder: _assetDrawer,
         canvasDrawerTop: DesktopWindowFrame.titleBarHeight + RevericSpacing.sm,
       );
}

Widget _assetDrawer(
  String novelId, {
  required VoidCallback onClose,
  required Future<void> Function(LibraryAsset asset) onAddToCanvas,
}) => AssetLibraryView(
  fixedNovelId: novelId,
  compact: true,
  onClose: onClose,
  onAddToCanvas: onAddToCanvas,
);
