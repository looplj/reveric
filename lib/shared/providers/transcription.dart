// 职责: 装配转写服务和应用启动时的任务恢复。
// 关联文件:
//   lib/shared/services/production/transcription_service.dart
//   lib/shared/providers/production_media.dart
//   lib/shared/providers/object_storage.dart

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/ai_provider.dart';
import '../utils/storage_paths.dart';
import '../models/work_ref.dart';
import '../models/transcription/result.dart';
import '../services/production/canvas_service.dart';
import '../services/production/transcription_service.dart';
import '../services/storyboard/service.dart';
import 'novel_providers.dart';
import 'object_storage.dart';
import 'production_media.dart';
import 'settings_providers.dart';

final transcriptionModelsProvider = Provider.autoDispose
    .family<List<AiModelOption>, SourceRef>((ref, source) {
      if (source != localSource) {
        throw StateError('workspace.source_unavailable');
      }
      return ref.watch(availableAiModelOptionsByKindProvider(AiModelKind.asr));
    });

final transcriptionServiceProvider = Provider<TranscriptionRuntime>((ref) {
  final database = ref.watch(appDatabaseProvider);
  final library = ref.watch(mediaLibraryServiceProvider);
  final works = ref.watch(novelQueriesProvider(localSource));
  final service = TranscriptionService(
    database: database,
    library: library,
    storage: ref.watch(objectStorageServiceProvider),
    canvasForWork: (workId) async {
      final work = await works.getWork(localWorkRef(workId));
      final path = work?.contentDatabasePath;
      if (work == null ||
          path == null ||
          !await File(RevericPaths.resolveDatabasePath(path)).exists()) {
        throw const TranscriptionException('source_missing');
      }
      if (!ref.mounted) {
        throw const TranscriptionException('cancelled');
      }
      final content = ref.read(novelContentDatabaseProvider(path));
      return ProductionCanvasService(
        StoryboardService(content, contentKind: work.contentKind),
        library,
        workId,
      );
    },
  );
  ref.onDispose(service.dispose);
  return service;
});

final transcriptionRecoveryProvider = FutureProvider<void>(
  (ref) => ref.watch(transcriptionServiceProvider).recover(),
);
