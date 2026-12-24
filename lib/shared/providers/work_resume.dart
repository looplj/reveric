// 职责: 在作品所在设备解析最近编辑的章节或剧本场次，向书架提供同一份落点和摘句。
// 关联文件:
//   lib/shared/widgets/novel/resume_point.dart
//   lib/shared/providers/chapter_providers.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/providers/screenplay_workspace_state_provider.dart
//   lib/shared/services/remote_access/works.dart

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show StreamProviderFamily;

import '../models/screenplay.dart';
import '../models/work_ref.dart';
import '../utils/chapter_last_sentence.dart';
import 'chapter_providers.dart';
import 'remote_reading.dart';
import 'screenplay_providers.dart';
import 'screenplay_workspace_state_provider.dart';

export 'remote_reading.dart' show ChapterResume;

// 书架按编辑时间，作品概览和目录按章节顺序。两端都只订阅需要的摘句。
final chapterResumeProvider = _chapterPreview(lastWritten: false);
final lastWrittenPreviewProvider = _chapterPreview(lastWritten: true);

StreamProviderFamily<ChapterResume?, WorkRef> _chapterPreview({
  required bool lastWritten,
}) => StreamProvider.autoDispose.family<ChapterResume?, WorkRef>((ref, work) {
  if (work.source != localSource) {
    return watchRemoteReading(ref, work, remoteChapterResume, {
      if (lastWritten) 'lastWritten': true,
    });
  }
  final provider = lastWritten
      ? lastWrittenChapterProvider
      : lastEditedChapterProvider;
  return ref
      .watch(provider(work).future)
      .asStream()
      .map(
        (chapter) => chapter == null
            ? null
            : (
                id: chapter.id,
                number: chapter.chapterNum,
                title: chapter.title,
                excerpt: extractLastWrittenSentence(chapter.content),
              ),
      );
});

final screenplayResumeProvider = StreamProvider.autoDispose
    .family<ScreenplayResume?, WorkRef>((ref, work) async* {
      if (work.source != localSource) {
        yield* watchRemoteReading(ref, work, remoteScreenplayResume);
        return;
      }
      final root = await ref.watch(screenplayRootProvider(work).future);
      if (!ref.mounted) {
        return;
      }
      if (root == null) {
        yield null;
        return;
      }
      final state = ref.watch(screenplayWorkspaceStateControllerProvider(work));
      final (episodes, seasons) = await (
        ref.watch(screenplayEpisodesOfScreenplayProvider(work, root.id).future),
        ref.watch(screenplaySeasonsProvider(work, root.id).future),
      ).wait;
      if (!ref.mounted) {
        return;
      }
      final episode =
          episodes.where((e) => e.id == state.episodeId).firstOrNull ??
          episodes.where((e) => e.seasonId == state.seasonId).firstOrNull ??
          episodes.firstOrNull;
      if (episode == null) {
        yield null;
        return;
      }
      final season = seasons.where((s) => s.id == episode.seasonId).firstOrNull;
      final previews = await ref.watch(
        screenplayEpisodeScriptPreviewProvider(work, episode.id).future,
      );
      final (:preview, :quote) = screenplayContinuePoint(
        previews,
        state.sceneId,
      );
      yield (
        seasonNumber: seasons.length > 1 ? season?.seasonNumber : null,
        episodeId: episode.id,
        episodeNumber: episode.episodeNumber,
        episodeTitle: episode.title.trim(),
        scene: preview?.scene,
        excerpt: quote,
      );
    });
