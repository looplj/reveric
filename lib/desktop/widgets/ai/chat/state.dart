// 职责: 封装 AiChatPanel 的局部 UI 状态（hooks 创建的 controllers、notifiers、refs）
// 关联文件:
//   lib/desktop/widgets/ai/chat/panel.dart
//   lib/shared/providers/settings_providers.dart
//   lib/shared/services/ai/chat_session_controller.dart
// 遵循的 Rules:
//   .agents/rules/hooks.md
import 'package:material_ui/material_ui.dart';
import '../../../../shared/widgets/ai/chat/composer_controller.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../shared/database/novel_content_database.dart'
    show WorkingChange;
import '../../../../shared/models/novel_workspace.dart';
import '../../../../shared/models/slash_entry.dart';
import '../../../../shared/models/work_ref.dart';
import '../../../../shared/providers/settings_providers.dart';
import '../../../../shared/services/ai/chat_session_controller.dart';
import '../../../../shared/services/working_overlay.dart';

// PendingChatHandoff / QueuedChatMessage 已移到 shared 控制器（单一发送编排），
// 这里 export 回吐，保持 composer/panel 引用零改动。
export '../../../../shared/services/ai/chat_session_controller.dart'
    show PendingChatHandoff, QueuedChatMessage;

class ComposerNotice {
  const ComposerNotice.warning({required this.message});

  final String message;
}

class AiChatPanelState {
  AiChatPanelState({
    required this.currentSession,
    required this.composerController,
    required this.composerFocusNode,
    required this.sendGuardUntil,
    required this.attachedReferences,
    required this.pendingHandoff,
    required this.composerOrigin,
    required this.composerNotice,
    required this.slashMatches,
    required this.slashIndex,
    required this.userScrolledUp,
    required this.consumedDraftId,
    required this.pendingAutoSendSessionId,
    required this.pendingLoadTarget,
    required this.slashMenuController,
    required this.composerInputLink,
    required this.modelSelectorLink,
    required this.modelSelectorOpenTrigger,
    required this.modelMenuVisible,
    required this.pendingModelSelection,
    required this.activePendingModelSelection,
  });

  final ObjectRef<({WorkRef work, String? sessionId})> currentSession;
  final ChatComposerController composerController;
  final FocusNode composerFocusNode;
  final ObjectRef<DateTime?> sendGuardUntil;
  final ValueNotifier<List<AiContextReference>> attachedReferences;
  final ValueNotifier<PendingChatHandoff?> pendingHandoff;
  final ChatComposerOrigin composerOrigin;
  final ValueNotifier<ComposerNotice?> composerNotice;
  final ValueNotifier<List<SlashEntry>> slashMatches;
  final ValueNotifier<int> slashIndex;
  final ObjectRef<bool> userScrolledUp;
  final ObjectRef<String?> consumedDraftId;
  final ValueNotifier<String?> pendingAutoSendSessionId;
  final ObjectRef<String?> pendingLoadTarget;
  final OverlayPortalController slashMenuController;

  /// 用于将 onboarding 气泡定位到 composer 输入框上方。
  final LayerLink composerInputLink;

  /// 用于将 onboarding 气泡定位到 model selector 按钮上方。
  final LayerLink modelSelectorLink;

  /// 增量触发 model selector 自动打开菜单。
  final ValueNotifier<int> modelSelectorOpenTrigger;

  /// model selector 菜单当前是否可见。
  final ValueNotifier<bool> modelMenuVisible;

  /// 用户已选择、等待随下一次发送应用的模型。
  final ValueNotifier<PendingChatModelSelection?> pendingModelSelection;

  /// 指向当前会话对应的 [pendingModelSelection]，避免异步回调写入已释放的旧通知器。
  final ObjectRef<ValueNotifier<PendingChatModelSelection?>>
  activePendingModelSelection;
}

AiChatPanelState useAiChatPanelState({
  required WidgetRef ref,
  required WorkRef work,
  required String? activeSessionId,
  List<WorkingChange> pendingAiChanges = const [],
  bool isAgentTurnActive = false,
  FocusNode? composerFocusNode,
}) {
  final target = (work: work, sessionId: activeSessionId);
  final currentSession = useRef(target)..value = target;
  final composerController = useChatComposerController();
  // hooks 规则要求无条件调用;外部节点优先,自建节点在外部提供时仅创建/释放不用。
  final ownComposerFocusNode = useFocusNode();
  final effectiveComposerFocusNode = composerFocusNode ?? ownComposerFocusNode;
  final sendGuardUntil = useRef<DateTime?>(null);
  final attachedReferences = useState(<AiContextReference>[]);
  final pendingHandoff = useState<PendingChatHandoff?>(null);
  final composerOrigin = useMemoized(ChatComposerOrigin.new);
  final composerNotice = useState<ComposerNotice?>(null);
  final slashMatches = useState<List<SlashEntry>>(const []);
  final slashIndex = useState(0);
  final userScrolledUp = useRef(false);
  final consumedDraftId = useRef<String?>(null);
  final pendingAutoSendSessionId = useState<String?>(null);
  final pendingLoadTarget = useRef<String?>(null);
  final slashMenuController = useMemoized(() => OverlayPortalController(), []);
  final composerInputLink = useMemoized(() => LayerLink(), []);
  final modelSelectorLink = useMemoized(() => LayerLink(), []);
  final modelSelectorOpenTrigger = useState(0);
  final modelMenuVisible = useState(false);
  final pendingModelSelection = useValueNotifier<PendingChatModelSelection?>(
    null,
    [target],
  );
  useValueListenable(pendingModelSelection);
  final activePendingModelSelection = useRef(pendingModelSelection)
    ..value = pendingModelSelection;

  final pendingAiChangeIds = pendingAiChanges
      .where(
        (change) =>
            change.status == workingChangeStatusActive &&
            change.source == workingChangeSourceAi,
      )
      .map((change) => change.id)
      .toList();
  final pendingAiChangeIdSet = pendingAiChangeIds.toSet();

  useEffect(() {
    var active = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (active) {
        ref
            .read(aiAutoAcceptFailedChangeIdsProvider(work).notifier)
            .retainOnly(pendingAiChangeIdSet);
      }
    });
    return () => active = false;
  }, [ref, work, pendingAiChangeIds.join(',')]);

  return useMemoized(
    () => AiChatPanelState(
      currentSession: currentSession,
      composerController: composerController,
      composerFocusNode: effectiveComposerFocusNode,
      sendGuardUntil: sendGuardUntil,
      attachedReferences: attachedReferences,
      pendingHandoff: pendingHandoff,
      composerOrigin: composerOrigin,
      composerNotice: composerNotice,
      slashMatches: slashMatches,
      slashIndex: slashIndex,
      userScrolledUp: userScrolledUp,
      consumedDraftId: consumedDraftId,
      pendingAutoSendSessionId: pendingAutoSendSessionId,
      pendingLoadTarget: pendingLoadTarget,
      slashMenuController: slashMenuController,
      composerInputLink: composerInputLink,
      modelSelectorLink: modelSelectorLink,
      modelSelectorOpenTrigger: modelSelectorOpenTrigger,
      modelMenuVisible: modelMenuVisible,
      pendingModelSelection: pendingModelSelection,
      activePendingModelSelection: activePendingModelSelection,
    ),
    [
      currentSession,
      composerController,
      effectiveComposerFocusNode,
      sendGuardUntil,
      attachedReferences,
      pendingHandoff,
      composerOrigin,
      composerNotice,
      slashMatches,
      slashIndex,
      userScrolledUp,
      consumedDraftId,
      pendingAutoSendSessionId,
      pendingLoadTarget,
      slashMenuController,
      composerInputLink,
      modelSelectorLink,
      modelSelectorOpenTrigger,
      modelMenuVisible,
      pendingModelSelection,
      activePendingModelSelection,
    ],
  );
}
