// 职责: 按关系 ID 订阅详情、当前摘要和可用证据位置。
// 关联文件:
//   lib/shared/providers/relation_providers.dart
//   lib/shared/providers/screenplay_providers.dart
//   lib/shared/providers/novel_providers.dart
//   lib/shared/widgets/relation/detail.dart
//   lib/shared/widgets/relation/history.dart
// 遵循的 Rules:
//   .agents/rules/state-management.md
import 'package:hooks_riverpod/hooks_riverpod.dart';
import '../../database/novel_content_database.dart';
import '../../models/work_ref.dart';
import '../../providers/novel_providers.dart';
import '../../providers/relation_providers.dart';
import '../../providers/screenplay_providers.dart';

final relationDetailProvider = StreamProvider.autoDispose
    .family<EntityRelation?, RelationRef>((ref, target) async* {
      final queries = await ref.watch(
        relationQueriesProvider(target.work).future,
      );
      yield* queries.watchRelationById(target);
    });

final relationCurrentProvider = StreamProvider.autoDispose
    .family<RelationSummary?, RelationRef>((ref, target) async* {
      final queries = await ref.watch(
        relationQueriesProvider(target.work).future,
      );
      yield* queries.watchRelationSummaryById(target);
    });

class RelationEvidenceChoice {
  const RelationEvidenceChoice(this.kind, this.id, this.title);
  final String kind;
  final String id;
  final String title;
  String get key => '$kind:$id';
}

typedef RelationEvidenceNavigation = void Function(String kind, String id);

// 与目录及正文导航共用同一作品的订阅，卷、已删除的章节和失效场次不可选。
final relationEvidenceChoicesProvider = FutureProvider.autoDispose
    .family<List<RelationEvidenceChoice>, WorkRef>((ref, work) async {
      final (chapters, root) = await (
        ref.watch(chapterTreeProvider(work).future),
        ref.watch(screenplayRootProvider(work).future),
      ).wait;
      if (!ref.mounted) {
        throw StateError('relation.evidence_cancelled');
      }
      final scenes = root == null
          ? null
          : await ref.watch(
              screenplayScenesOfScreenplayProvider(work, root.id).future,
            );
      return [
        for (final chapter in chapters)
          if (chapter.isChapter)
            RelationEvidenceChoice('chapter', chapter.id, chapter.title ?? ''),
        if (scenes != null)
          for (final episode in scenes.values)
            for (final scene in episode)
              RelationEvidenceChoice('scene', scene.id, scene.title),
      ];
    });
