// 职责: 按作品装配剪辑持久化与共用渲染依赖。
// 关联文件:
//   lib/shared/services/editing/service.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/providers/production_media.dart
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/work_ref.dart';
import '../services/editing/service.dart';
import '../services/editing/sessions.dart';
import '../services/editing/render_service.dart';
import '../services/production/ffmpeg_runner.dart';
import 'novel_providers.dart';
import 'production_media.dart';

final localEditingServiceProvider = FutureProvider.autoDispose
    .family<EditingService, WorkRef>((ref, work) async {
      if (work.source != localSource) {
        throw StateError('workspace.read_only');
      }
      final lease = ref.keepAlive();
      try {
        final library = ref.watch(mediaLibraryServiceProvider);
        final content = await ref.watch(
          resolvedWorkContentProvider(work).future,
        );
        return EditingService(content.database, library, novelId: work.workId);
      } finally {
        lease.close();
      }
    });

final editingProjectsProvider = FutureProvider.autoDispose
    .family<EditingProjects, WorkRef>(
      (ref, work) => ref.watch(localEditingServiceProvider(work).future),
    );

final editingRenderServiceProvider = FutureProvider.autoDispose
    .family<EditingRenderService, WorkRef>((ref, work) async {
      final projects = await ref.watch(
        localEditingServiceProvider(work).future,
      );
      if (!ref.mounted) {
        throw StateError('Editing workspace closed');
      }
      final service = EditingRenderService(projects, FfmpegRunner());
      ref.onDispose(() => unawaited(service.dispose()));
      return service;
    });

// 只缓存轻量文档历史，最多保留 32 个闲置会话；UI 和运行中的命令不回收。
final editingSessionsProvider = Provider<EditingSessions>((ref) {
  final sessions = EditingSessions();
  ref.onDispose(sessions.dispose);
  return sessions;
});
