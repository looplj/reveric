// 职责: 将各平台解码器在目标帧发布的外部纹理快照交给 Compose 的图像缓存。
// 关联文件:
//   lib/shared/services/compose/frame_decoder.dart
//   lib/shared/services/compose/VideoTextures.swift
//   android/app/src/main/kotlin/ai/reveric/ComposeTextures.kt
//   lib/shared/services/production/runtime.dart
//   windows/runner/compose_textures.cpp

part of 'frame_decoder.dart';

const _texturesChannel = MethodChannel('reveric/compose_textures');

/// macOS 最后一帧释放后仍有混音、封装和全片回解，隐藏窗口时也要保留任务活动。
/// 原生按仍在运行的任务计数，取消一个导出不会影响其他导出和预览。
Future<T> withVideoExportActivity<T>(Future<T> Function() run) async {
  if (!Platform.isMacOS || ui.PlatformDispatcher.instance.engineId == null) {
    return run();
  }
  await _texturesChannel.invokeMethod<void>('beginExport');
  try {
    return await run();
  } finally {
    await _texturesChannel.invokeMethod<void>('endExport');
  }
}

// 按素材尺寸累计调用方等待的墙钟时间。原生 read 各阶段已包含在 channelUs 中，
// 不可重复相加。快照与缩放计到 Future 完成，不为计时额外等待 GPU。
class _TextureTimings {
  final values = <String, int>{};

  void add(String key, int value) {
    values[key] = (values[key] ?? 0) + value;
  }

  void record(String stage, Stopwatch watch) {
    add('${stage}Us', watch.elapsedMicroseconds);
    add('${stage}Count', 1);
  }
}

abstract class _TextureSource {
  _TextureSource(this.id, this.meta, this.timings);

  final _TextureTimings timings;

  final int id;
  int get textureId => id;
  final _SourceMeta meta;
  late (int, int) target = (meta.width, meta.height);

  static Future<_TextureSource> open(
    _SourceMeta meta,
    _TextureTimings timings,
  ) async {
    // 剪辑取帧由平台原生解码器按时间线调度。Windows 使用 MF + D3D11，
    // Linux 保留 FVP 的设备适配和 PTS 校验，普通播放器仍由原播放链路管理。
    if (Platform.isLinux) {
      return _LinuxTexture.create(meta, timings);
    }
    final id = await _texturesChannel.invokeMethod<int>('open', {
      'path': meta.file.absolute.path,
      'width': meta.width,
      'height': meta.height,
      'fps': meta.fps,
      'bt709': meta.bt709,
      'fullRange': meta.fullRange,
      'rotation': meta.rotation,
      'tenBit': meta.tenBit,
      'vfr': meta.vfr,
    });
    if (id == null || id < 0) {
      throw StateError('Invalid Compose texture id');
    }
    return Platform.isWindows
        ? _WindowsTexture(id, meta, timings)
        : _ChannelTexture(id, meta, timings);
  }

  int? _primed;

  // 只在平台纹理里留一帧，不占用当前剪辑的图像缓存。
  Future<void> prime(int frame) async {
    await publish(frame);
    _primed = frame;
  }

  Future<void> publish(int frame);
  Future<void> close();

  Future<ui.Image> read(int frame) async {
    final primed = _primed == frame;
    if (!primed) {
      await publish(frame);
    }
    _primed = null;
    // 预热时还没有绘制指令，候播纹理为原图。正常读取时 Apple 和 Windows 在转色时缩放。
    return snapshot(
      scaled:
          !primed && (Platform.isIOS || Platform.isMacOS || Platform.isWindows),
    );
  }

  Future<ui.Image> snapshot({bool scaled = false}) async {
    // 外部纹理不保证有 mipmap。每一级最多缩小一半，避免直接从 5K 单点采样到预览尺寸。
    final (w, h) = target;
    var width = scaled ? w : math.max(w, (meta.width + 1) ~/ 2);
    var height = scaled ? h : math.max(h, (meta.height + 1) ~/ 2);
    final watch = Stopwatch()..start();
    final sceneBuilder = ui.SceneBuilder();
    ui.TransformEngineLayer? rotationLayer;
    if (meta.rotation != 0) {
      // FFprobe 的旋转角为逆时针，Flutter 画布的 y 轴向下。原生纹理统一保持编码方向。
      final transform = Matrix4.translationValues(
        meta.rotation == 90 ? 0 : width.toDouble(),
        meta.rotation == 270 ? 0 : height.toDouble(),
        0,
      )..rotateZ(-meta.rotation * math.pi / 180);
      rotationLayer = sceneBuilder.pushTransform(transform.storage);
    }
    sceneBuilder.addTexture(
      textureId,
      width: (meta.swapAxes ? height : width).toDouble(),
      height: (meta.swapAxes ? width : height).toDouble(),
      filterQuality: ui.FilterQuality.medium,
    );
    if (meta.rotation != 0) {
      sceneBuilder.pop();
    }
    final scene = sceneBuilder.build();
    late ui.Image image;
    try {
      // 快照提交后保留独立的图像，Windows 在共享槽回绕前另行确认采样完成。
      image = await scene.toImage(width, height);
    } finally {
      scene.dispose();
      rotationLayer?.dispose();
      timings.record('snapshot', watch);
    }
    while (width > w || height > h) {
      watch.reset();
      final source = image;
      width = math.max(w, (width + 1) ~/ 2);
      height = math.max(h, (height + 1) ~/ 2);
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawImageRect(
        source,
        ui.Rect.fromLTWH(
          0,
          0,
          source.width.toDouble(),
          source.height.toDouble(),
        ),
        ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
      final picture = recorder.endRecording();
      try {
        image = await picture.toImage(width, height);
      } finally {
        picture.dispose();
        source.dispose();
        timings.record('resize', watch);
      }
    }
    return image;
  }
}

class _ChannelTexture extends _TextureSource {
  _ChannelTexture(super.id, super.meta, super.timings);

  Map<String, Object> _readRequest(int position) => {
    'id': id,
    'frame': meta.vfr ? (position * meta.fps / 1000000).floor() : position,
    'timeUs': meta.vfr ? position : (position * 1000000 / meta.fps).round(),
    'targetWidth': meta.swapAxes ? target.$2 : target.$1,
    'targetHeight': meta.swapAxes ? target.$1 : target.$2,
  };

  Future<int?> _read(Map<String, Object> request) async {
    final watch = Stopwatch()..start();
    try {
      return await _texturesChannel.invokeMethod<int>('read', request);
    } finally {
      timings.record('channel', watch);
    }
  }

  @override
  Future<void> publish(int position) async {
    await _read(_readRequest(position));
  }

  // 直出不发布 Flutter 纹理。通道只传临时令牌，Windows 写入编码缓冲区，
  // Apple 将 CVPixelBuffer 留给编码线程取走。
  Future<bool> readNativeFrame(int position, int bufferToken) async {
    final watch = Stopwatch()..start();
    final success = await _texturesChannel.invokeMethod<bool>(
      Platform.isWindows ? 'readNV12' : 'readPixel',
      _readRequest(position)..['bufferToken'] = bufferToken,
    );
    if (success == null) {
      throw StateError('Missing native frame result');
    }
    if (success) {
      timings.record(Platform.isWindows ? 'nv12' : 'pixel', watch);
    }
    return success;
  }

  @override
  Future<void> close() async {
    final native = await _texturesChannel.invokeMapMethod<String, int>(
      'close',
      {'id': id, 'timings': true},
    );
    native?.forEach(timings.add);
  }
}

// Windows 的 ANGLE 与解码器使用不同的 D3D11 设备。scene.toImage 返回时
// 还不能覆盖共享纹理，Flutter 的 release_callback 只表示 EGL 已绑定句柄。
// 每个槽有独立的纹理 ID，回绕时一次读回整组快照各一个像素，确认采样完成。
class _WindowsTexture extends _ChannelTexture {
  _WindowsTexture(super.id, super.meta, super.timings);

  // 按 D3D11 实际输出尺寸控制每路 96 MiB 预算，至少一个槽。
  // 预热首帧仍为原图，首次按绘制计划缩小时需先等这帧采样完成。
  (int, int)? _publishedSize;
  int _capacity = 0;
  int _used = 0;
  @override
  late int textureId;
  late ui.PictureRecorder _recorder;
  late ui.Canvas _canvas;

  @override
  Future<void> publish(int position) async {
    if (_publishedSize != target || _used == _capacity) {
      await _finishReads();
      _capacity = ((96 << 20) ~/ (target.$1 * target.$2 * 4)).clamp(1, 3);
    }
    final published = await _read(_readRequest(position)..['slot'] = _used);
    if (published == null || published < 0) {
      throw StateError('Invalid Windows video texture id');
    }
    textureId = published;
    _publishedSize = target;
  }

  @override
  Future<ui.Image> snapshot({bool scaled = false}) async {
    final image = await super.snapshot(scaled: scaled);
    ui.PictureRecorder? started;
    try {
      if (_used == 0) {
        _recorder = started = ui.PictureRecorder();
        _canvas = ui.Canvas(_recorder);
      }
      // 每帧使用不同目标像素，避免后一次绘制覆盖前一次依赖。
      _canvas.drawImageRect(
        image,
        const ui.Rect.fromLTWH(0, 0, 1, 1),
        ui.Rect.fromLTWH(_used.toDouble(), 0, 1, 1),
        ui.Paint()..blendMode = ui.BlendMode.src,
      );
      _used++;
      return image;
    } catch (_) {
      image.dispose();
      // 已记录过的槽仍由 close 同步，只清理本次打开的空录制。
      if (started != null && started.isRecording) {
        started.endRecording().dispose();
      }
      rethrow;
    }
  }

  Future<void> _finishReads() async {
    final count = _used;
    if (count == 0) {
      return;
    }
    final watch = Stopwatch()..start();
    _used = 0;
    final picture = _recorder.endRecording();
    ui.Image? fence;
    try {
      fence = await picture.toImage(count, 1);
      if (await fence.toByteData() == null) {
        throw StateError('Cannot synchronize shared video textures');
      }
    } finally {
      fence?.dispose();
      picture.dispose();
      timings.record('fence', watch);
    }
  }

  @override
  Future<void> close() async {
    try {
      await _finishReads();
    } finally {
      await super.close();
    }
  }
}

// FVP 在 Linux 注册 GL 纹理。播放器始终暂停，
// 不接管音频设备和预览时钟。只有定位到目标时间戳后才能消费纹理。
class _LinuxTexture extends _TextureSource {
  _LinuxTexture(super.id, super.meta, super.timings, this.player);

  final mdk.Player player;
  static const _timeout = Duration(seconds: 10);
  static const _absolute = mdk.SeekFlag(
    mdk.SeekFlag.fromStart | mdk.SeekFlag.inCache,
  );
  int _current = -1;

  static Future<_LinuxTexture> create(
    _SourceMeta meta,
    _TextureTimings timings,
  ) async {
    await initializeMediaRuntime();
    final player = mdk.Player();
    // prepare 失败也可能是读取或定位错误。仅在硬解器明确报告打开失败时走 FFmpeg。
    int? decoderOpenError;
    final events = player.onEvent.listen((event) {
      if (event.category == 'decoder.video') {
        decoderOpenError = event.detail == 'open' && event.error < 0
            ? event.error
            : null;
      }
    });
    try {
      player
        ..setProperty('keep_open', '1')
        ..setProperty('avio.protocol_whitelist', 'file')
        ..videoDecoders = ['VAAPI', 'CUDA', 'VDPAU', 'V4L2M2M']
        ..activeAudioTracks = []
        ..activeSubtitleTracks = []
        ..media = meta.file.absolute.path;
      final at = await player.prepare(flags: _absolute).timeout(_timeout);
      if (at < 0 && decoderOpenError != null) {
        throw PlatformException(
          code: 'video_texture_unsupported',
          message: 'Linux hardware decoder open failed ($decoderOpenError)',
        );
      }
      if (at < 0 ||
          at * meta.fps > 500 ||
          await player.textureSize.timeout(_timeout) == null) {
        throw PlatformException(
          code: 'video_texture',
          message: 'Linux decoder prepare failed ($at)',
        );
      }
      final id = await player.updateTexture(
        width: meta.width,
        height: meta.height,
        fit: false,
      );
      if (id < 0) {
        throw PlatformException(
          code: 'video_texture',
          message: 'Linux texture creation failed',
        );
      }
      return _LinuxTexture(id, meta, timings, player);
    } catch (_) {
      await player.dispose();
      rethrow;
    } finally {
      await events.cancel();
    }
  }

  @override
  Future<void> publish(int frame) async {
    if (frame == _current) {
      return;
    }
    final step = _current >= 0 && frame == _current + 1;
    final watch = Stopwatch()..start();
    final at = await player
        .seek(
          position: step ? 1 : ((frame + 0.25) * 1000 / meta.fps).floor(),
          flags: step
              ? const mdk.SeekFlag(mdk.SeekFlag.frame | mdk.SeekFlag.fromNow)
              : _absolute,
        )
        .timeout(_timeout);
    timings.record('seek', watch);
    if (at < 0 || (at * meta.fps / 1000 - frame).abs() > 0.45) {
      throw PlatformException(
        code: 'video_texture',
        message: 'Linux decoder returned ${at}ms for frame $frame',
      );
    }
    _current = frame;
  }

  // seek 完成表示已解码。只有渲染线程实际取出的帧匹配，才能写入时间线缓存。
  @override
  Future<ui.Image> read(int frame) async {
    await publish(frame);
    for (var attempt = 0; attempt < 3; attempt++) {
      final image = await snapshot();
      var keep = false;
      try {
        final pts = await const MethodChannel(
          'fvp',
        ).invokeMethod<double>('RenderedTime', {'texture': id});
        if (pts != null && pts >= 0 && (pts * meta.fps - frame).abs() < 0.45) {
          keep = true;
          return image;
        }
      } finally {
        if (!keep) {
          image.dispose();
        }
      }
    }
    throw PlatformException(
      code: 'video_texture',
      message: 'No matching texture for frame $frame',
    );
  }

  @override
  Future<void> close() => player.dispose();
}
