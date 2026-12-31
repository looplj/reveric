// 职责: 保持所选画布的只读文档订阅，按播放器生命周期打开和释放本地 Range 代理。
// 关联文件:
//   lib/shared/services/remote_access/previews.dart
//   lib/shared/services/remote_access/playback.dart
//   lib/shared/providers/production_canvas.dart
//   lib/mobile/features/editing/remote_page.dart
//   lib/mobile/features/director/remote_page.dart

import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/director/document.dart';
import '../models/editing/document.dart';
import '../models/work_ref.dart';
import '../services/remote_access/previews.dart';
import '../services/remote_access/playback.dart';
import 'production_canvas.dart';
import 'remote_access_providers.dart';

final editingPreviewDocumentProvider = StreamProvider.autoDispose
    .family<PreviewDocument<EditingDocument>, PreviewTarget>((ref, target) {
      final work = target.canvas.work;
      if (work.source != localSource) {
        return ref
            .watch(remoteClientProvider(work.source))
            .watch(editingDocument, previewArgs(target));
      }
      return ref
          .watch(productionCanvasQueriesProvider(work).future)
          .asStream()
          .asyncExpand(
            (queries) => queries.watchEditing(target.canvas, target.id),
          )
          .map((row) {
            if (row == null) {
              throw StateError('editing.unavailable');
            }
            return (
              title: row.title,
              version: row.revision,
              document: row.document,
            );
          });
    });

final directorPreviewDocumentProvider = StreamProvider.autoDispose
    .family<PreviewDocument<DirectorDocument?>, PreviewTarget>((ref, target) {
      final work = target.canvas.work;
      if (work.source != localSource) {
        return ref
            .watch(remoteClientProvider(work.source))
            .watch(directorDocument, previewArgs(target));
      }
      return ref
          .watch(productionCanvasQueriesProvider(work).future)
          .asStream()
          .asyncExpand(
            (queries) => queries.watchStaging(target.canvas, target.id),
          )
          .map((row) {
            if (row == null) {
              throw StateError('director.unavailable');
            }
            final data = row.document;
            return (
              title: row.title,
              version: row.version,
              document: data == null ? null : DirectorDocument.fromJson(data),
            );
          });
    });

/// 已订阅画布拿到节点标题、时长与版本。只有可见的卡片才读取首帧。
typedef NodePoster = ({
  String title,
  int? frames,
  int? fps,
  int version,
  Future<Uint8List> Function()? read,
});

final productionNodePosterProvider = Provider.autoDispose
    .family<AsyncValue<NodePoster>, ({PreviewTarget target, bool editing})>((
      ref,
      key,
    ) {
      final target = key.target;
      final client = target.canvas.work.source == localSource
          ? null
          : ref.watch(remoteClientProvider(target.canvas.work.source));
      NodePoster poster(
        String title,
        int version,
        int? frames,
        bool hasFrame, [
        int? fps,
      ]) => (
        fps: fps,
        title: title,
        frames: frames,
        version: version,
        read: hasFrame && client != null
            ? () => client.read(key.editing ? editingFrame : directorFrame, {
                ...previewArgs(target),
                'version': version,
                'frame': 0,
              })
            : null,
      );
      if (key.editing) {
        return ref.watch(editingPreviewDocumentProvider(target)).whenData((
          row,
        ) {
          final frames = row.document.totalFrames;
          return poster(
            row.title,
            row.version,
            frames,
            frames > 0,
            row.document.fps,
          );
        });
      }
      return ref
          .watch(directorPreviewDocumentProvider(target))
          .whenData(
            (row) => poster(row.title, row.version, null, row.document != null),
          );
    });

typedef EditingPlayback = ({PreviewTarget target, int version});
final _movieKeyProvider = StreamProvider.autoDispose
    .family<String, EditingPlayback>((ref, request) {
      final source = request.target.canvas.work.source;
      final client = ref.watch(remoteClientProvider(source));
      return client.watch(editingPreview, {
        ...previewArgs(request.target),
        'version': request.version,
      });
    }, retry: (_, _) => null);

final editingPlaybackProvider = FutureProvider.autoDispose
    .family<Uri, EditingPlayback>((ref, request) async {
      final source = request.target.canvas.work.source;
      if (source == localSource) {
        throw StateError('editing.remote_only');
      }
      final client = ref.watch(remoteClientProvider(source));
      final key = await ref.watch(_movieKeyProvider(request).future);
      if (!ref.mounted) {
        throw StateError('editing.preview_closed');
      }
      final proxy = await RemoteMediaProxy.open(client, editingMovie, {
        'key': key,
      });
      if (!ref.mounted) {
        await proxy.close();
        throw StateError('editing.preview_closed');
      }
      ref.onDispose(() => unawaited(proxy.close()));
      return proxy.uri;
    }, retry: (_, _) => null);
