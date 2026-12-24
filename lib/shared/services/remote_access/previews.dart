// 职责: 从电脑订阅画布上的剪辑和导演场景，按选定帧或播放请求生成预览。
// 关联文件:
//   lib/shared/providers/remote_previews.dart
//   lib/shared/services/production/canvas_queries.dart
//   lib/shared/services/director/renderer.dart
//   lib/shared/services/editing/render_service.dart
//   lib/shared/services/remote_access/playback.dart

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../logger/app_logger.dart';
import '../../models/director/document.dart';
import '../../models/editing/document.dart';
import '../../models/work_ref.dart';
import '../../providers/async_read.dart';
import '../../providers/editing.dart';
import '../../providers/production_canvas.dart';
import '../../providers/remote_previews.dart';
import '../../utils/random_id.dart';
import '../director/renderer.dart';
import '../production/ffmpeg_runner.dart';
import '../production/media_service.dart';
import 'playback.dart';
import 'rpc.dart';
import 'subscriptions.dart';

final _log = AppLogger.forModule('RemotePreviews');

/// 画布上的剪辑或导演场景。做成 class，当前 Dart TFA 在形状推断不一致时仍按字段读取
/// `.canvas`。
/// https://github.com/dart-lang/sdk/issues/64944
/// `.agents/rules/flutter-workarounds.md`
final class PreviewTarget {
  const PreviewTarget({required this.canvas, required this.id});

  final CanvasRef canvas;
  final String id;

  @override
  bool operator ==(Object other) =>
      other is PreviewTarget && other.canvas == canvas && other.id == id;

  @override
  int get hashCode => Object.hash(canvas, id);
}

typedef PreviewDocument<T> = ({String title, int version, T document});

Params previewArgs(PreviewTarget target) => {
  'workId': target.canvas.work.workId,
  'canvasId': target.canvas.canvasId,
  'id': target.id,
};
PreviewTarget _hostTarget(Params args) => PreviewTarget(
  canvas: (
    work: localWorkRef(args['workId']),
    canvasId: args['canvasId'] as String,
  ),
  id: args['id'] as String,
);

RemoteMethod<PreviewDocument<T>> _document<T>(
  String name,
  Params? Function(T) encode,
  T Function(Params?) decode,
) => RemoteMethod(
  name,
  (v) => {
    'title': v.title,
    'version': v.version,
    'document': encode(v.document),
  },
  (data) {
    final v = data as Params;
    return (
      title: v['title'] as String,
      version: v['version'] as int,
      document: decode(v['document']),
    );
  },
);

final editingDocument = _document<EditingDocument>(
  'editing.document',
  (doc) => doc.toJson(),
  (data) => EditingDocument.fromJson(data!),
);
final directorDocument = _document<DirectorDocument?>(
  'director.document',
  (doc) => doc?.toJson(),
  (data) => data == null ? null : DirectorDocument.fromJson(data),
);
const editingFrame = 'editing.frame';
const directorFrame = 'director.frame';
const editingMovie = 'editing.movie';
final editingPreview = RemoteMethod<String>(
  'editing.preview',
  (v) => v,
  (v) => v as String,
);

void registerPreviewRoutes(
  RemoteRouter router,
  ProviderContainer container, {
  FrameRenderer Function() renderer = DirectorRenderer.new,
}) {
  router.stream(
    editingDocument,
    (a) => watchProvider(
      container,
      editingPreviewDocumentProvider(_hostTarget(a)),
    ),
  );
  router.stream(
    directorDocument,
    (a) => watchProvider(
      container,
      directorPreviewDocumentProvider(_hostTarget(a)),
    ),
  );
  router.binary(directorFrame, (a) async {
    final current = await container.readFuture(
      directorPreviewDocumentProvider(_hostTarget(a)).future,
    );
    final document = current.document;
    if (document == null || current.version != a['version']) {
      throw StateError('director.preview_unavailable');
    }
    final frame = RangeError.checkValueInInterval(
      a['frame'],
      0,
      document.durationFrames,
    );
    final capture = renderer();
    try {
      return await capture.capture(
        document,
        frame,
        a['camera'] ?? document.cameraAt(frame),
      );
    } finally {
      capture.dispose();
    }
  });

  Future<EditingDocument> readEditing(PreviewTarget target, int version) async {
    final current = await container.readFuture(
      editingPreviewDocumentProvider(target).future,
    );
    if (current.version != version) {
      throw StateError('editing.preview_stale');
    }
    return current.document;
  }

  router.binary(editingFrame, (a) async {
    final target = _hostTarget(a);
    final document = await readEditing(target, a['version']);
    return container.withProvider(
      editingRendererProvider((
        work: target.canvas.work,
        editingId: target.id,
      )).future,
      (future) async => (await future).frameAt(
        document,
        a['frame'],
        cancellation: MediaCancellation(),
      ),
    );
  });

  // 预览只存在于播放订阅期间，退出页面或断线时终止渲染并释放临时文件。
  final movies = <String, EncodedMedia>{};
  registerPlayback(router, editingMovie, (a) async {
    final movie = movies[a['key']];
    if (movie == null) {
      throw StateError('editing.preview_closed');
    }
    return (file: movie.file, mime: 'video/mp4');
  });
  router.stream(editingPreview, (a) {
    final target = _hostTarget(a);
    final key = buildRandomId('preview');
    final cancellation = MediaCancellation();
    final updates = StreamController<String>();
    updates.onListen = () async {
      try {
        final document = await readEditing(target, a['version']);
        if (!updates.hasListener) {
          return;
        }
        final media = await container.withProvider(
          productionCanvasServiceProvider(target.canvas.work).future,
          (canvas) async {
            final editing = container.read(canvasEditingProvider(await canvas));
            // 独立队列，不中断电脑上正在生成的预览。
            final renderer = editing.openRenderer((
              work: target.canvas.work,
              editingId: target.id,
            ));
            try {
              return await renderer.render(
                document,
                cancellation: cancellation,
                progress: (_, _) {},
                preview: true,
                resolution: '480p',
              );
            } finally {
              await renderer.dispose();
            }
          },
        );
        if (!updates.hasListener) {
          await media.dispose();
          return;
        }
        movies[key] = media;
        updates.add(key);
      } catch (error, stack) {
        if (updates.hasListener) {
          updates.addError(error, stack);
          await updates.close();
        }
      }
    };
    updates.onCancel = () async {
      final movie = movies.remove(key);
      try {
        await cancellation.cancel();
        await movie?.dispose();
      } catch (error, stack) {
        _log.error(
          'Preview cleanup failed: ${error.runtimeType}',
          stackTrace: stack,
        );
      }
    };
    return updates.stream;
  });
}
