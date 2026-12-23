// 职责: 解析作品「继续写」的落点 — 小说取最近改过的章节与末句，剧本取工作区记住的场次与末句；桌面与移动端共用。
// 关联文件:
//   lib/shared/providers/work_resume.dart
//   lib/shared/providers/novel_workspace_state_provider.dart
//   lib/shared/localization/locale_keys.dart
//   assets/translations/en/common.json
//   assets/translations/zh-CN/common.json
//   assets/translations/en/screenplay.json
//   assets/translations/zh-CN/screenplay.json

import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../localization/app_localization.dart';
import '../../localization/locale_keys.dart';
import '../../models/content_kind.dart';
import '../../models/novel.dart';
import '../../models/novel_workspace.dart';
import '../../models/work_ref.dart';
import '../../providers/novel_workspace_state_provider.dart';
import '../../providers/work_resume.dart';
import '../screenplay/labels.dart';

/// 「继续写」卡片要回答的两件事：停在哪（[where]），最后写了什么（[excerpt]）。
class WorkResumePoint {
  const WorkResumePoint({this.where, this.excerpt, this.chapterId});

  final String? where;
  final String? excerpt;

  /// 小说的落点章节；打开作品前用它把工作区定位到这一章。
  final String? chapterId;
}

/// 在 build 中调用。数据还没加载出来或作品没有正文时，返回空落点。
WorkResumePoint watchWorkResumePoint(
  BuildContext context,
  WidgetRef ref,
  Novel work, {
  SourceRef source = localSource,
}) {
  if ((source == localSource && !work.hasContentDatabase) ||
      work.contentKind == contentKindCanvas) {
    return const WorkResumePoint();
  }
  final target = (source: source, workId: work.id);
  return work.contentKind == contentKindScreenplay
      ? _screenplayResumePoint(context, ref, target)
      : _novelResumePoint(context, ref, target);
}

WorkResumePoint _novelResumePoint(
  BuildContext context,
  WidgetRef ref,
  WorkRef work,
) {
  final chapter = ref.watch(chapterResumeProvider(work)).value;
  if (chapter == null) {
    return const WorkResumePoint();
  }
  final number = chapter.number == null
      ? null
      : context.t(
          LocaleKeys.commonChapterNumber,
          namedArgs: {'number': '${chapter.number}'},
        );
  final title = chapter.title?.trim() ?? '';
  return WorkResumePoint(
    where: [?number, if (title.isNotEmpty) title].join(' · '),
    excerpt: chapter.excerpt,
    chapterId: chapter.id,
  );
}

WorkResumePoint _screenplayResumePoint(
  BuildContext context,
  WidgetRef ref,
  WorkRef work,
) {
  final point = ref.watch(screenplayResumeProvider(work)).value;
  if (point == null) {
    return const WorkResumePoint();
  }
  final scene = point.scene;
  return WorkResumePoint(
    where: [
      // 只有一季时季号是噪音。
      if (point.seasonNumber case final number?)
        context.t(
          LocaleKeys.screenplaySeason,
          namedArgs: {'number': '$number'},
        ),
      [
        context.t(
          LocaleKeys.screenplayEpisode,
          namedArgs: {'number': '${point.episodeNumber}'},
        ),
        if (point.episodeTitle.isNotEmpty) point.episodeTitle,
      ].join(' '),
      if (scene != null)
        '${screenplaySceneLabel(context, scene)} ${screenplaySceneTitle(context, scene)}',
    ].join(' · '),
    excerpt: point.excerpt,
  );
}

/// 打开小说前把工作区定位到 [chapterId]，编辑器恢复时直接落在这一章。
/// 剧本工作区自己记住季 / 集 / 场，不需要这一步。
Future<void> selectResumeChapter(
  WidgetRef ref,
  String novelId,
  String chapterId,
) async {
  final provider = novelWorkspaceStateControllerProvider(novelId);
  // 定位后会异步落库；持有订阅直到写完，避免 provider 中途被回收。
  final subscription = ref.listenManual(provider, (_, _) {});
  try {
    final controller = ref.read(provider.notifier);
    await controller.ready;
    controller.updateSelection(
      WorkspaceSelection(
        section: NovelWorkspaceSection.chapters,
        itemId: chapterId,
      ),
    );
    await controller.flush();
  } finally {
    subscription.close();
  }
}
