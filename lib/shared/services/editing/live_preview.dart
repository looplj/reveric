// 职责: 在单次播放快照中预解码相邻帧、直接输出合成图像，并按播放器请求供给局部混音。
// 关联文件:
//   lib/shared/services/editing/render_service.dart
//   lib/shared/services/editing/render_task.dart
//   lib/shared/services/compose/canvas_renderer.dart
//   lib/shared/services/remote_access/playback.dart
//   lib/shared/widgets/editing/preview.dart
part of 'render_service.dart';

/// 帧号使用工程坐标，音频时钟从打开时的播放头起算。
abstract interface class EditingLivePreview {
  Uri get audio;

  /// 串行请求。调用方拥有返回的图像。
  Future<ui.Image> frame(int frame);
  Future<void> dispose();
}

class _LivePreview implements EditingLivePreview {
  _LivePreview(
    this.task,
    this.start,
    this.resolution,
    this._scripts,
    this._onClosed,
  );
  final void Function(_LivePreview) _onClosed;
  final _RenderTask task;
  final int start;
  final int resolution;
  final EditingScripts? _scripts;
  _RenderTask? _audioTask;
  late final RemoteMediaProxy _proxy;
  @override
  Uri get audio => _proxy.uri;

  final _audioToken = MediaCancellation();
  final _primeToken = MediaCancellation();
  late final _main = task.document.mainClips;
  int _cut = 1;
  Future<void>? _priming;
  int _primedCut = -1;

  final _blocks = <int, Uint8List>{};
  final _plans = <int, ComposeFramePlan>{};
  Future<void> _audioTail = Future.value();
  Future<void>? _drawing;
  Future<void>? _closing;
  late final _stride =
      audioPreviewRate ~/ task.document.fps * audioPreviewFrameBytes;
  late final _samples = (task.document.totalFrames - start) * _stride;
  late final _header = audioPreviewHeader(_samples);

  // 只在主轨硬切前准备下一镜头。跨切点分批，避免新镜头拖住上一镜头的尾帧。
  Future<int> _prepareCut(int frame, int end) async {
    if (_primeToken.cancelled || task.document.mainTrack.hidden) {
      return end;
    }
    if (_priming != null) {
      if (frame < _primedCut) {
        return math.min(end, _primedCut);
      }
      await _priming;
      _priming = null;
      task._check();
      await task._decoder.activatePrimedTexture();
    }
    while (_cut < _main.length && _main[_cut].startFrame <= frame) {
      _cut++;
    }
    if (_cut >= _main.length) {
      return end;
    }
    final next = _main[_cut];
    final content = next.content;
    if (next.startFrame - frame > 2 * task.document.fps ||
        content is! EditingVideoContent ||
        content.source.mediaType != 'video' ||
        content.subject != null ||
        task.document.transitions.any((t) => t.toClipId == next.id)) {
      return end;
    }
    final previous = _main[_cut - 1];
    final from = previous.media;
    if (from != null &&
        from.source.assetId == content.source.assetId &&
        (from.sourceUsAt(previous.durationFrames, task.document.fps) -
                    content.sourceInUs)
                .abs() <=
            1) {
      return end;
    }
    _primedCut = next.startFrame;
    _priming = _prime(content);
    return math.min(end, _primedCut);
  }

  Future<void> _prime(EditingVideoContent content) async {
    try {
      final key = content.source.assetId;
      await task._source(key);
      if (!_primeToken.cancelled) {
        await task._decoder.primeTexture(
          key,
          content.sourceInUs / 1000000,
          _primeToken,
        );
      }
    } catch (error, stack) {
      if (!_primeToken.cancelled) {
        _log.error(
          'Preview prefetch failed at frame $_primedCut',
          error: error,
          stackTrace: stack,
        );
      }
    }
  }

  Future<void> serve() async {
    _proxy = await RemoteMediaProxy.serve(
      name: 'editing.audio',
      size: 44 + _samples,
      type: ContentType('audio', 'wav'),
      blockSize: audioPreviewRate * audioPreviewFrameBytes ~/ 2,
      extension: '.wav',
      read: _read,
    );
  }

  // 音频与画面并行，使用各自的取消令牌和脚本会话；同一脚本音轨只生成一次。
  Future<Uint8List> _mix(int first, int end) async {
    if (!task._audioWindows.any((w) => w.first < end && w.end > first)) {
      return Uint8List((end - first) * _stride);
    }
    var audio = _audioTask;
    if (audio == null) {
      audio = _RenderTask(
        task.document,
        task.projects,
        task.runner,
        await task.directory.createTemp('mix-'),
        _audioToken,
      );
      await audio.open(scripts: _scripts);
      _audioTask = audio;
    }
    final dir = await audio.directory.createTemp('pcm-');
    try {
      return await EditingRenderService._mixInterval(audio, dir, first, end);
    } finally {
      await dir.delete(recursive: true);
    }
  }

  // 播放器可能同时探测头部、尾部和实际播放位置。串行混音并复用最近的两秒分块。
  Future<Uint8List> _read(int offset, int length) {
    final result = _audioTail.then((_) async {
      if (_audioToken.cancelled) {
        throw const MediaException(MediaFailure.cancelled);
      }
      final out = Uint8List(length);
      var written = 0;
      if (offset < 44) {
        written = math.min(length, 44 - offset);
        out.setRange(0, written, _header, offset);
      }
      final frames = task.document.fps * 2;
      final blockSize = frames * _stride;
      while (written < length) {
        final pos = offset + written - 44;
        final index = pos ~/ blockSize;
        final from = start + index * frames;
        final end = math.min(from + frames, task.document.totalFrames);
        final block = _blocks.remove(index) ?? await _mix(from, end);
        if (block.length != (end - from) * _stride) {
          throw const FormatException('Incomplete preview audio');
        }
        _blocks[index] = block;
        if (_blocks.length > 3) {
          _blocks.remove(_blocks.keys.first);
        }
        final skip = pos % blockSize;
        final count = math.min(length - written, block.length - skip);
        out.setRange(written, written + count, block, skip);
        written += count;
      }
      return out;
    });
    _audioTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  @override
  Future<ui.Image> frame(int frame) {
    if (_closing != null || _drawing != null) {
      throw StateError('Preview closed or busy');
    }
    RangeError.checkValueInInterval(
      frame,
      start,
      task.document.totalFrames - 1,
    );
    final result = _draw(frame);
    _drawing = result.then<void>(
      (_) {
        _drawing = null;
      },
      onError: (Object _, StackTrace _) {
        _drawing = null;
      },
    );
    return result;
  }

  Future<ui.Image> _draw(int frame) async {
    task._check();
    _plans.removeWhere((n, _) => n < frame);
    if (!_plans.containsKey(frame)) {
      _plans.clear();
      final end = await _prepareCut(
        frame,
        math.min(frame + 6, task.document.totalFrames),
      );
      final plans = <ComposeFramePlan>[];
      for (var i = frame; i < end; i++) {
        task._check();
        plans.add(await task._plan(i, EditingSubtitles.burn));
        if (i == frame && !task._decoder.needsPreviewBatch(plans.first)) {
          break;
        }
      }
      // 预载器会按纹理预算拆批。只消费当前批，避免后续批次挤掉正在显示的帧。
      final group = await task._decoder
          .preparedBatches(plans, task.token, scale: resolution / 1080)
          .first;
      for (final plan in group) {
        _plans[plan.frame] = plan;
      }
    }
    task._check();
    final image = await task._canvas.renderImage(
      _plans.remove(frame)!,
      width: task._timeline.size.$1,
      height: task._timeline.size.$2,
      decoder: task._decoder,
      scale: resolution / 1080,
    );
    if (task.token.cancelled) {
      image.dispose();
      throw const MediaException(MediaFailure.cancelled);
    }
    return image;
  }

  @override
  Future<void> dispose() =>
      _closing ??= _close().whenComplete(() => _onClosed(this));

  Future<void> _close() async {
    try {
      await Future.wait([
        _proxy.close(),
        task.token.cancel(),
        _audioToken.cancel(),
        _primeToken.cancel(),
      ]);
    } finally {
      await Future.wait([_audioTail, ?_drawing, ?_priming]);
      _blocks.clear();
      _plans.clear();
      try {
        await Future.wait([task.dispose(), ?_audioTask?.dispose()]);
      } finally {
        await task.directory.delete(recursive: true);
      }
    }
  }
}
