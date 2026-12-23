// 职责: 按内容类型打开共享工作区或聊天，按作品来源传递编辑能力。
// 关联文件:
//   lib/shared/providers/workspace_capabilities.dart
//   lib/mobile/pages/novel_editor_page.dart
//   lib/mobile/features/screenplay/editor_page.dart
//   lib/shared/models/content_kind.dart
//   lib/shared/database/app_database.dart
//   lib/mobile/pages/novel_chat_page.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/library.json
//   assets/translations/zh-CN/library.json
// 遵循的 Rules:
//   .agents/rules/hooks.md

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../shared/database/app_database.dart';
import '../../shared/models/content_kind.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/models/queued_chat_message.dart';
import '../features/screenplay/editor_page.dart';
import '../../shared/providers/workspace_capabilities.dart';
import 'novel_editor_page.dart';
import 'novel_chat_page.dart';
import '../../shared/components/reveric_placeholder.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';

class MobileWorkspaceEditorPage extends HookConsumerWidget {
  const MobileWorkspaceEditorPage({
    super.key,
    required this.novel,
    this.source = localSource,
    this.initialChatKickoffPrompt,
    this.initialChatKickoffTitle,
    this.initialChatHandoff,
    this.openChatOnEntry = false,
  });

  final Novel novel;
  final SourceRef source;
  WorkRef get work => (source: source, workId: novel.id);
  final String? initialChatKickoffPrompt;

  /// 开场会话的标题。
  final String? initialChatKickoffTitle;
  final PendingChatHandoff? initialChatHandoff;
  final bool openChatOnEntry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isScreenplay = novel.contentKind == contentKindScreenplay;
    final isCanvas = novel.contentKind == contentKindCanvas;
    final path = novel.contentDatabasePath;
    final kickoffPrompt = initialChatKickoffPrompt?.trim();
    final hasKickoff = kickoffPrompt != null && kickoffPrompt.isNotEmpty;
    final openChat =
        initialChatHandoff != null || openChatOnEntry || hasKickoff;
    // 小说聊天由 MobileNovelEditorPage 打开，这里只处理剧本入口。
    final shouldOpenChat = source == localSource && isScreenplay && openChat;
    useEffect(() {
      if (!shouldOpenChat || path == null || path.isEmpty) {
        return null;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) {
          return;
        }
        Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => MobileNovelChatPage(
              work: work,
              handoff:
                  initialChatHandoff ??
                  (hasKickoff
                      ? PendingChatHandoff(
                          label: initialChatKickoffTitle ?? '',
                          content: kickoffPrompt,
                          initialText: kickoffPrompt,
                          autoSend: true,
                        )
                      : null),
            ),
          ),
        );
      });
      return null;
    }, [novel.id, path, shouldOpenChat, kickoffPrompt, initialChatHandoff]);

    if (isCanvas || (source != localSource && openChat)) {
      if (source == localSource && (path == null || path.isEmpty)) {
        return Scaffold(
          appBar: AppBar(title: Text(novel.title)),
          body: Center(
            child: RevericPlaceholder.error(
              title: context.t(LocaleKeys.libraryWorkspaceLoadFailed),
            ),
          ),
        );
      }
      return MobileNovelChatPage(
        key: ValueKey(work),
        work: work,
        restorePreferred: !openChat,
        handoff:
            initialChatHandoff ??
            (hasKickoff
                ? PendingChatHandoff(
                    label: initialChatKickoffTitle ?? '',
                    content: kickoffPrompt,
                    initialText: kickoffPrompt,
                    autoSend: !isCanvas,
                  )
                : null),
      );
    }
    final canEdit = ref.watch(
      workspaceCapabilitiesProvider(source).select((access) => access.canEdit),
    );
    if (isScreenplay) {
      return MobileScreenplayEditorPage(
        key: ValueKey(work),
        novel: novel,
        source: source,
        canEdit: canEdit,
      );
    }
    return MobileNovelEditorPage(
      key: ValueKey(work),
      source: source,
      canEdit: canEdit,
      novel: novel,
      initialChatKickoffPrompt: initialChatKickoffPrompt,
      initialChatKickoffTitle: initialChatKickoffTitle,
      initialChatHandoff: initialChatHandoff,
      openChatOnEntry: openChatOnEntry,
    );
  }
}
