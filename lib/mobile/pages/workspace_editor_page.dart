// 职责: 移动端作品编辑入口 — 按内容类型分派编辑器，并处理进入时打开聊天。
// 关联文件:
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

import '../../shared/database/app_database.dart';
import '../../shared/models/content_kind.dart';
import '../../shared/models/work_ref.dart';
import '../../shared/models/queued_chat_message.dart';
import '../features/screenplay/editor_page.dart';
import 'novel_editor_page.dart';
import 'novel_chat_page.dart';
import '../../shared/components/reveric_placeholder.dart';
import '../../shared/localization/app_localization.dart';
import '../../shared/localization/locale_keys.dart';

class MobileWorkspaceEditorPage extends HookWidget {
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
  Widget build(BuildContext context) {
    final isScreenplay = novel.contentKind == contentKindScreenplay;
    final isCanvas = novel.contentKind == contentKindCanvas;
    final path = novel.contentDatabasePath;
    final kickoffPrompt = initialChatKickoffPrompt?.trim();
    final hasKickoff = kickoffPrompt != null && kickoffPrompt.isNotEmpty;
    // 小说聊天由 MobileNovelEditorPage 打开，这里只处理剧本入口。
    final shouldOpenChat =
        source == localSource &&
        isScreenplay &&
        (initialChatHandoff != null || openChatOnEntry || hasKickoff);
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

    if (isCanvas) {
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
      return MobileNovelChatPage(
        work: work,
        restorePreferred:
            !openChatOnEntry && initialChatHandoff == null && !hasKickoff,
        handoff:
            initialChatHandoff ??
            (hasKickoff
                ? PendingChatHandoff(
                    label: initialChatKickoffTitle ?? '',
                    content: kickoffPrompt,
                    initialText: kickoffPrompt,
                  )
                : null),
      );
    }
    if (isScreenplay) {
      return MobileScreenplayEditorPage(novel: novel);
    }
    return MobileNovelEditorPage(
      novel: novel,
      initialChatKickoffPrompt: initialChatKickoffPrompt,
      initialChatKickoffTitle: initialChatKickoffTitle,
      initialChatHandoff: initialChatHandoff,
      openChatOnEntry: openChatOnEntry,
    );
  }
}
