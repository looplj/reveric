// 职责: 章节批注的状态与行为所有者 — 解析锚点、开合气泡、增改解决与删除。
// 关联文件:
//   lib/desktop/widgets/workspace/chapter_editor.dart
//   lib/shared/models/chapter_comment.dart
//   lib/shared/utils/chapter_comment_anchor.dart
//   lib/shared/providers/chapter_highlight_provider.dart
//   lib/shared/services/chapter_annotation_commands.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
// 遵循的 Rules:
//   .agents/rules/hooks.md
//   .agents/rules/state-management.md

import 'package:material_ui/material_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../shared/localization/app_localization.dart';
import '../../../shared/localization/locale_keys.dart';
import '../../../shared/logger/app_logger.dart';
import '../../../shared/models/chapter_comment.dart';
import '../../../shared/models/optional.dart';
import '../../../shared/models/work_ref.dart';
import '../../../shared/providers/chapter_highlight_provider.dart';
import '../../../shared/services/chapter_annotation_commands.dart';
import '../../../shared/utils/chapter_comment_anchor.dart';

final _log = AppLogger.forModule('ChapterCommentSession');

/// 正在新建、尚未落库的一条批注。
@immutable
class ChapterCommentDraft {
  const ChapterCommentDraft({
    required this.start,
    required this.end,
    required this.quote,
  });

  final int start;
  final int end;
  final String quote;
}

/// 一章批注的读写门面。
///
/// 存在的理由是边界而不是省代码：批注的状态（当前打开哪条、正在新建什么）和行为
/// （增/改/解决/删）是一簇内聚的东西，塞进 [ChapterEditor] 的构造参数就是参数袋。
/// 这里把它们收成一个带方法的对象，向下只暴露行为。
///
/// 按批注 ID 提交改动，批注和正文从同一份章节快照刷新。
class ChapterCommentSession {
  ChapterCommentSession({
    required this.enabled,
    required this.comments,
    required this.draft,
    required this._activeComment,
    required this._onOpenDraft,
    required this._onOpenThread,
    required this._onDismiss,
    required this._onCancel,
    required this._onSubmit,
    required this._onContentChanged,
    required this._onToggleResolved,
    required this._onDelete,
  });

  /// 没有章节身份时整套批注功能关闭。
  final bool enabled;

  /// 本章未删除的批注原始列表（锚点未校准）。
  ///
  /// 校准放在渲染侧做：正文在编辑器内逐键变化，只有那里拿得到最新文本
  /// （见 [resolveChapterComments]）。这里保持存储原样，避免两处解析打架。
  final List<ChapterComment> comments;

  /// 新建中的选区；没有在新建则为 null。
  final ChapterCommentDraft? draft;

  final ChapterComment? _activeComment;
  final void Function(int start, int end, String quote) _onOpenDraft;
  final void Function(String id) _onOpenThread;
  final Future<void> Function() _onDismiss;
  final VoidCallback _onCancel;
  final Future<void> Function(String content) _onSubmit;
  final ValueChanged<String> _onContentChanged;
  final Future<void> Function() _onToggleResolved;
  final Future<void> Function() _onDelete;

  bool get hasPopover => draft != null || _activeComment != null;

  ChapterComment? get activeComment => _activeComment;

  /// 当前气泡打开的批注 id；新建中为 null。
  String? get activeId => _activeComment?.id;

  /// 气泡里要显示的原文：新建取选区，查看取批注引文。
  String get activeQuote => draft?.quote ?? _activeComment?.quote ?? '';

  int get unresolvedCount => comments.where((c) => !c.isResolved).length;

  bool get isEmpty => comments.isEmpty;

  /// 新建中的选区区间；查看既有批注时为 null（那条要按正文重新校准）。
  ChapterCommentAnchor? get draftAnchor {
    final current = draft;
    if (current == null) {
      return null;
    }
    return ChapterCommentAnchor(start: current.start, end: current.end);
  }

  void openDraft({
    required int start,
    required int end,
    required String quote,
  }) => _onOpenDraft(start, end, quote);

  void openThread(String id) => _onOpenThread(id);

  Future<void> dismiss() => _onDismiss();

  void cancel() => _onCancel();

  Future<void> submit(String content) => _onSubmit(content);

  void updateContent(String content) => _onContentChanged(content);

  Future<void> toggleResolved() => _onToggleResolved();

  Future<void> delete() => _onDelete();
}

/// 建立一章的批注会话。
///
/// [stored] 直接来自章节行（含已软删除项）。
ChapterCommentSession useChapterCommentSession({
  required WidgetRef ref,
  required ChapterRef? chapter,
  required List<ChapterComment>? stored,
}) {
  final activeId = useState<String?>(null);
  final draft = useState<ChapterCommentDraft?>(null);
  final editingContent = useRef<String?>(null);
  final saving = useRef(false);
  final context = ref.context;

  final storedComments = stored ?? const <ChapterComment>[];
  final visible = useMemoized(
    () => storedComments.where((c) => !c.isDeleted).toList(growable: false),
    [storedComments],
  );

  // 章节切换或批注被删后，指向不存在条目的 activeId 自然收敛为 null。
  final activeComment = visible
      .where((c) => c.id == activeId.value)
      .firstOrNull;

  Future<void> write(
    Future<void> Function(ChapterAnnotationCommands, ChapterRef) action,
  ) async {
    if (chapter == null || saving.value || !context.mounted) {
      return;
    }
    saving.value = true;
    try {
      final commands = await ref.read(
        chapterAnnotationCommandsProvider(chapter.work).future,
      );
      await action(commands, chapter);
    } catch (error, stackTrace) {
      _log.error(
        'Failed to save annotation chapterId=${chapter.chapterId}',
        error: error,
        stackTrace: stackTrace,
      );
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(content: Text(context.t(LocaleKeys.commonSaveFailed))),
        );
      }
    } finally {
      saving.value = false;
    }
  }

  void close() {
    draft.value = null;
    activeId.value = null;
    editingContent.value = null;
  }

  Future<void> submitContent(String text, {bool dismiss = false}) {
    final pending = draft.value;
    final current = activeComment;
    return write((commands, target) async {
      if (pending != null) {
        final id = await commands.createComment(
          target,
          start: pending.start,
          end: pending.end,
          quote: pending.quote,
          content: text,
        );
        if (!context.mounted || draft.value != pending) {
          return;
        }
        draft.value = null;
        activeId.value = id;
      } else if (current != null) {
        await commands.updateComment(
          target,
          commentId: current.id,
          content: Optional.present(text),
        );
        if (!context.mounted || activeId.value != current.id) {
          return;
        }
      }
      if (editingContent.value?.trim() == text) {
        editingContent.value = null;
        if (dismiss) {
          close();
        }
      }
    });
  }

  return ChapterCommentSession(
    enabled: chapter != null,
    comments: visible,
    draft: draft.value,
    activeComment: activeComment,
    onOpenDraft: (start, end, quote) {
      activeId.value = null;
      draft.value = ChapterCommentDraft(start: start, end: end, quote: quote);
      editingContent.value = null;
    },
    onOpenThread: (id) {
      draft.value = null;
      activeId.value = id;
      // 只记录本地输入，避免关闭未编辑的气泡时把旧内容写回。
      editingContent.value = null;
    },
    onDismiss: () async {
      final text = editingContent.value?.trim() ?? '';
      if (text.isNotEmpty && text != activeComment?.content.trim()) {
        await submitContent(text, dismiss: true);
      } else {
        close();
      }
    },
    onCancel: close,
    onSubmit: submitContent,
    onContentChanged: (content) {
      editingContent.value = content == activeComment?.content ? null : content;
    },
    onToggleResolved: () async {
      final current = activeComment;
      if (current != null) {
        await write(
          (commands, target) => commands.updateComment(
            target,
            commentId: current.id,
            resolved: Optional.present(!current.isResolved),
          ),
        );
      }
    },
    onDelete: () async {
      final current = activeComment;
      if (current != null) {
        await write((commands, target) async {
          await commands.deleteComment(target, commentId: current.id);
          if (context.mounted && activeId.value == current.id) {
            close();
          }
        });
      }
    },
  );
}
