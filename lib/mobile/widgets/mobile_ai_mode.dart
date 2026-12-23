// 职责: 移动端作品内 AI 五模式定义与跨模式 pushReplacement 导航（对话/圆桌/独白/小剧场/角色扮演）。
// 关联文件:
//   lib/mobile/providers/ai_mode_session_memory_provider.dart
//   lib/mobile/pages/novel_chat_page.dart
//   lib/mobile/features/council/page.dart
//   lib/mobile/features/monologue/page.dart
//   lib/mobile/features/theater/page.dart
//   lib/mobile/features/roleplay/page.dart
//   lib/mobile/widgets/mobile_ai_mode_switch_strip.dart
//   lib/shared/models/ai_session_mode.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/design-system.md
//   .agents/rules/state-management.md
import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../shared/database/app_database.dart' show Novel;
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';
import '../../shared/models/ai_session_mode.dart';
import '../../shared/models/content_kind.dart';
import '../../shared/models/novel_workspace.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/providers/session_access.dart';
import '../../shared/providers/async_read.dart';
import '../../shared/providers/novel_providers.dart';
import '../../shared/providers/workspace_capabilities.dart';
import '../../shared/logger/app_logger.dart';
import '../../shared/theme/theme.dart';
import '../features/council/page.dart';
import '../features/monologue/page.dart';
import '../features/production/canvas_page.dart';
import '../pages/novel_chat_page.dart';
import '../features/roleplay/page.dart';
import '../features/theater/page.dart';
import '../providers/ai_mode_session_memory_provider.dart';

final _log = AppLogger.forModule('MobileAiMode');

/// 作品内 AI 页共享上下文，供模式切换条跨页 [pushReplacementMobileAiModePage] 使用。
class MobileAiNovelContext {
  const MobileAiNovelContext({
    required this.novelId,
    this.source = localSource,
    required this.novelName,
    this.novelDescription,
    this.novelDraft = false,
    this.chapterId,
    this.chapterTitle,
    this.chapterNumber,
    this.workspaceContent,
    this.contentKind = contentKindNovel,
    this.currentSeasonId,
    this.currentEpisodeId,
    this.hasMultipleSeasons = false,
    this.workspaceSection,
  });

  final String novelId;
  final SourceRef source;
  WorkRef get work => (source: source, workId: novelId);
  final String novelName;
  final String? novelDescription;

  /// 「快速开书」草稿(未收入书库)。仅 chat 模式据此注入 novel_draft remind。
  final bool novelDraft;
  final String? chapterId;
  final String? chapterTitle;
  final int? chapterNumber;
  final String? workspaceContent;
  final String contentKind;
  final String? currentSeasonId;
  final String? currentEpisodeId;
  final bool hasMultipleSeasons;
  final NovelWorkspaceSection? workspaceSection;

  /// 独立画布的普通聊天和从横屏工作台发起的任务都使用制作画布工具。
  NovelWorkspaceSection? get chatWorkspaceSection =>
      workspaceSection ??
      (contentKind == contentKindCanvas
          ? NovelWorkspaceSection.storyboard
          : null);
}

class MobileAiModeEntry {
  const MobileAiModeEntry({
    required this.mode,
    required this.icon,
    required this.labelKey,
  });

  final AiSessionMode mode;
  final String icon;
  final String labelKey;
}

/// 作品内 AI 页横向模式切换条使用的五个模式（含 chat）。
const List<MobileAiModeEntry> mobileAiModes = [
  MobileAiModeEntry(
    mode: AiSessionMode.chat,
    icon: RevericIcons.chat_rounded,
    labelKey: LocaleKeys.aiSessionModeChat,
  ),
  MobileAiModeEntry(
    mode: AiSessionMode.council,
    icon: RevericIcons.groups_rounded,
    labelKey: LocaleKeys.aiSessionModeCouncil,
  ),
  MobileAiModeEntry(
    mode: AiSessionMode.monologue,
    icon: RevericIcons.person_rounded,
    labelKey: LocaleKeys.aiSessionModeMonologue,
  ),
  MobileAiModeEntry(
    mode: AiSessionMode.theater,
    icon: RevericIcons.theater_comedy_rounded,
    labelKey: LocaleKeys.aiSessionModeTheater,
  ),
  MobileAiModeEntry(
    mode: AiSessionMode.roleplay,
    icon: RevericIcons.add_comment_outlined,
    labelKey: LocaleKeys.aiSessionModeRoleplay,
  ),
];

String mobileAiModeLabel(BuildContext context, AiSessionMode mode) {
  final entry = mobileAiModes.firstWhere(
    (item) => item.mode == mode,
    orElse: () => mobileAiModes.first,
  );
  return context.t(entry.labelKey);
}

/// 从非对话 AI 模式页打开独立画布作品的横屏制片画布。
void openMobileAiModeCanvas(BuildContext context, Novel novel) {
  if (ModalRoute.isCurrentOf(context) != true) {
    return;
  }
  FocusManager.instance.primaryFocus?.unfocus();
  unawaited(
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => MobileProductionCanvasPage(novel: novel),
      ),
    ),
  );
}

/// 解析切到 [targetMode] 时应打开的会话 id。
///
/// 优先级：显式 [existingSessionId] → 进程内记忆 → chat 的 preferred session。
/// [rememberedSessionId] / [preferredChatSessionId] 由调用方解析后传入，便于单测。
String? resolveMobileAiModeTargetSessionId({
  required AiSessionMode targetMode,
  String? existingSessionId,
  String? rememberedSessionId,
  String? preferredChatSessionId,
  bool restoreRemembered = true,
  bool useChatPreferredFallback = true,
}) {
  if (existingSessionId != null && existingSessionId.isNotEmpty) {
    return existingSessionId;
  }
  if (restoreRemembered &&
      rememberedSessionId != null &&
      rememberedSessionId.isNotEmpty) {
    return rememberedSessionId;
  }
  if (useChatPreferredFallback &&
      targetMode == AiSessionMode.chat &&
      preferredChatSessionId != null &&
      preferredChatSessionId.isNotEmpty) {
    return preferredChatSessionId;
  }
  return null;
}

/// 切换到目标模式页；同模式 no-op。默认替换当前模式页，嵌入聊天以 `replace: false` 保留工作台。
///
/// [seedText] 由 chat 的下一步建议带入，预填圆桌议题 / 小剧场场景；角色扮演的
/// seed 语义是角色名（入口是「和谁演」而不是「演什么」），由目标页解析成角色卡。
///
/// 切走前把 [currentSessionId] 写入进程内记忆；进入时优先恢复目标模式记忆的
/// 会话，chat 无记忆时再恢复首选会话。显式「新建」应传
/// `restoreRemembered: false` 与 `useChatPreferredFallback: false`，并先 clear 记忆。
Future<void> pushReplacementMobileAiModePage(
  BuildContext context, {
  required AiSessionMode mode,
  required MobileAiNovelContext novel,
  AiSessionMode? currentMode,
  String? currentSessionId,
  String? existingSessionId,
  bool rememberCurrent = true,
  bool restoreRemembered = true,
  bool useChatPreferredFallback = true,
  String? seedText,
  bool replace = true,
}) async {
  if (currentMode != null && currentMode == mode) {
    return;
  }

  final container = ProviderScope.containerOf(context, listen: false);
  // 其他模式仍在本机执行；只在进入时使用当前作品已持有的内容库。
  String? localPath;
  if (mode != AiSessionMode.chat) {
    if (!container.read(shelfCapabilitiesProvider(novel.source)).canEdit) {
      return;
    }
    try {
      final record = await container.readFuture(
        novelProvider(novel.work).future,
      );
      localPath = record?.contentDatabasePath;
    } catch (error, stack) {
      _log.error(
        'Open AI mode failed work=${novel.novelId}',
        error: error,
        stackTrace: stack,
      );
    }
    if (!context.mounted) {
      return;
    }
    if (localPath == null || localPath.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.t(LocaleKeys.commonLoadFailed))),
      );
      return;
    }
  }
  final memory = container.read(
    mobileAiModeSessionMemoryProvider(novel.work).notifier,
  );

  if (rememberCurrent && currentMode != null) {
    memory.remember(currentMode, currentSessionId);
  }

  var targetSessionId = resolveMobileAiModeTargetSessionId(
    targetMode: mode,
    existingSessionId: existingSessionId,
    rememberedSessionId: restoreRemembered ? memory.sessionIdFor(mode) : null,
    restoreRemembered: restoreRemembered,
    useChatPreferredFallback: false,
  );

  if (targetSessionId == null &&
      useChatPreferredFallback &&
      mode == AiSessionMode.chat) {
    try {
      targetSessionId = await container
          .read(sessionHistoryActionsProvider(novel.work))
          .preferredId();
    } catch (_) {
      // preferred 读取失败时退回空草稿，不阻断模式切换。
    }
  } else if (targetSessionId != null && existingSessionId == null) {
    try {
      if (!await container
          .read(sessionHistoryActionsProvider(novel.work))
          .exists(targetSessionId)) {
        memory.clear(mode);
        targetSessionId = null;
      }
    } catch (_) {
      memory.clear(mode);
      targetSessionId = null;
    }
  }

  if (!context.mounted) {
    return;
  }

  final page = _mobileAiModePage(
    localPath: localPath,
    mode: mode,
    novel: novel,
    sessionId: targetSessionId,
    seedText: seedText,
  );

  final navigator = Navigator.of(context);
  final route = MaterialPageRoute<void>(builder: (_) => page);
  if (replace) {
    navigator.pushReplacement(route);
  } else {
    await navigator.push(route);
  }
}

Widget _mobileAiModePage({
  required String? localPath,
  required AiSessionMode mode,
  required MobileAiNovelContext novel,
  String? sessionId,
  String? seedText,
}) {
  return switch (mode) {
    AiSessionMode.chat => MobileNovelChatPage(
      work: novel.work,
      chapterId: novel.chapterId,
      chapterTitle: novel.chapterTitle,
      chapterNumber: novel.chapterNumber,
      currentSeasonId: novel.currentSeasonId,
      currentEpisodeId: novel.currentEpisodeId,
      hasMultipleSeasons: novel.hasMultipleSeasons,
      workspaceSection: novel.workspaceSection,
      existingSessionId: sessionId,
    ),
    AiSessionMode.council => MobileCouncilPage(
      novelId: novel.novelId,
      novelName: novel.novelName,
      databasePath: localPath!,
      novelDescription: novel.novelDescription,
      chapterTitle: novel.chapterTitle,
      workspaceContent: novel.workspaceContent,
      initialSessionId: sessionId,
      initialTopic: seedText,
    ),
    AiSessionMode.monologue => MobileMonologuePage(
      novelId: novel.novelId,
      novelName: novel.novelName,
      databasePath: localPath!,
      novelDescription: novel.novelDescription,
      chapterTitle: novel.chapterTitle,
      workspaceContent: novel.workspaceContent,
      initialSessionId: sessionId,
    ),
    AiSessionMode.theater => MobileTheaterPage(
      novelId: novel.novelId,
      novelName: novel.novelName,
      databasePath: localPath!,
      novelDescription: novel.novelDescription,
      chapterTitle: novel.chapterTitle,
      workspaceContent: novel.workspaceContent,
      initialSessionId: sessionId,
      initialScene: seedText,
    ),
    AiSessionMode.roleplay => MobileRoleplayPage(
      novelId: novel.novelId,
      novelName: novel.novelName,
      databasePath: localPath!,
      novelDescription: novel.novelDescription,
      chapterTitle: novel.chapterTitle,
      workspaceContent: novel.workspaceContent,
      initialSessionId: sessionId,
      // 角色扮演的 seed 是角色名，不是议题 / 场景那样的自由文本。
      initialCharacterName: seedText,
    ),
  };
}
