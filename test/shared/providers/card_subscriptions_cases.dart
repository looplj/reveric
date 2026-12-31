// 职责: 验证卡片和工作区在首次异步查询前被卸载时安全取消订阅。
// 关联文件:
//   lib/shared/providers/chapter_providers.dart
//   lib/shared/providers/outline_providers.dart
//   lib/shared/providers/work_resume.dart
//   lib/shared/providers/character_providers.dart
//   lib/shared/providers/production_canvas.dart
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/work_ref.dart';
import 'package:reveric/shared/providers/chapter_providers.dart';
import 'package:reveric/shared/providers/character_providers.dart';
import 'package:reveric/shared/providers/outline_providers.dart';
import 'package:reveric/shared/providers/production_canvas.dart';
import 'package:reveric/shared/providers/work_resume.dart';
import 'package:reveric/shared/services/chapter_queries.dart';
import 'package:reveric/shared/services/character_queries.dart';
import 'package:reveric/shared/services/outline_queries.dart';
import 'package:reveric/shared/services/production/canvas_queries.dart';

void main() {
  final work = localWorkRef('book');
  final target = (work: work, chapterId: 'chapter');
  final providers = <String, StreamProvider<Object?>>{
    'chapter card': chapterByIdProvider(target),
    'chapter tree': chapterTreeProvider(work),
    'chapter body': chapterContentByIdProvider(target),
    'last written': lastWrittenChapterProvider(work),
    'last edited': lastEditedChapterProvider(work),
    'resume preview': chapterResumeProvider(work),
    'last written preview': lastWrittenPreviewProvider(work),
    'outline list': outlinesProvider(work),
    'outline card': outlineProvider((work: work, documentId: 'outline')),
    'characters': characterProfilesProvider(work),
    'production canvas': productionCanvasSnapshotProvider((
      work: work,
      canvasId: 'canvas',
    )),
  };
  for (final entry in providers.entries) {
    test('dispose ${entry.key} before first query completes', () async {
      var started = 0;
      final container = ProviderContainer(
        overrides: [
          chapterQueriesProvider.overrideWith((ref, work) {
            started++;
            return Completer<ChapterQueries>().future;
          }),
          outlineQueriesProvider.overrideWith((ref, work) {
            started++;
            return Completer<OutlineQueries>().future;
          }),
          characterQueriesProvider.overrideWith((ref, work) {
            started++;
            return Completer<CharacterQueries>().future;
          }),
          productionCanvasQueriesProvider.overrideWith((ref, work) {
            started++;
            return Completer<ProductionCanvasQueries>().future;
          }),
        ],
      );
      container.listen(entry.value, (_, _) {});
      container.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(started, 1);
    });
  }
}
