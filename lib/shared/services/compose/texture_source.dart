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

abstract class _TextureSource {
  _TextureSource(this.id, this.meta);

  final int id;
  final _SourceMeta meta;
  late (int, int) target = (meta.width, meta.height);

  static Future<_TextureSource> open(_SourceMeta meta) async {
    // 剪辑取帧由平台原生解码器按时间线调度。Windows 使用 MF + D3D11，
    // Linux 保留 FVP 的设备适配和 PTS 校验，普通播放器仍由原播放链路管理。
    if (Platform.isLinux) {
      return _LinuxTexture.create(meta);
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
    return _ChannelTexture(id, meta);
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
    // 预热时还没有绘制指令，候播纹理为原图。正常读取时 Apple 在颜色转换时缩放。
    return snapshot(scaled: !primed && (Platform.isIOS || Platform.isMacOS));
  }

  Future<ui.Image> snapshot({bool scaled = false}) async {
    // 外部纹理不保证有 mipmap。每一级最多缩小一半，避免直接从 5K 单点采样到预览尺寸。
    final (w, h) = target;
    var width = scaled ? w : math.max(w, (meta.width + 1) ~/ 2);
    var height = scaled ? h : math.max(h, (meta.height + 1) ~/ 2);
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
      id,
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
      // 必须等当前纹理在 raster 线程完成快照，才能推进同一解码器。
      image = await scene.toImage(width, height);
    } finally {
      scene.dispose();
      rotationLayer?.dispose();
    }
    while (width > w || height > h) {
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
      }
    }
    // Windows 的 ANGLE 和解码器使用不同的 D3D11 设备。scene.toImage 返回时，
    // 前一张图可能仍未采样共享纹理。用依赖这张图的 1×1 读取等到采样完成，
    // 防止一批缓存帧全变成最后一帧。整张图仍留在 GPU 上。
    if (Platform.isWindows) {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawImage(image, ui.Offset.zero, ui.Paint());
      final picture = recorder.endRecording();
      ui.Image? fence;
      try {
        fence = await picture.toImage(1, 1);
        if (await fence.toByteData() == null) {
          throw StateError('Cannot synchronize the shared video texture');
        }
      } catch (_) {
        image.dispose();
        rethrow;
      } finally {
        fence?.dispose();
        picture.dispose();
      }
    }
    return image;
  }
}

class _ChannelTexture extends _TextureSource {
  _ChannelTexture(super.id, super.meta);

  @override
  Future<void> publish(int position) =>
      _texturesChannel.invokeMethod<void>('read', {
        'id': id,
        'frame': meta.vfr ? (position * meta.fps / 1000000).floor() : position,
        'timeUs': meta.vfr ? position : (position * 1000000 / meta.fps).round(),
        'targetWidth': meta.swapAxes ? target.$2 : target.$1,
        'targetHeight': meta.swapAxes ? target.$1 : target.$2,
      });

  @override
  Future<void> close() =>
      _texturesChannel.invokeMethod<void>('close', {'id': id});
}

// FVP 在 Linux 注册 GL 纹理。播放器始终暂停，
// 不接管音频设备和预览时钟。只有定位到目标时间戳后才能消费纹理。
class _LinuxTexture extends _TextureSource {
  _LinuxTexture(super.id, super.meta, this.player);

  final mdk.Player player;
  static const _timeout = Duration(seconds: 10);
  static const _absolute = mdk.SeekFlag(
    mdk.SeekFlag.fromStart | mdk.SeekFlag.inCache,
  );
  int _current = -1;

  static Future<_LinuxTexture> create(_SourceMeta meta) async {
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
      return _LinuxTexture(id, meta, player);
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
    final at = await player
        .seek(
          position: step ? 1 : ((frame + 0.25) * 1000 / meta.fps).floor(),
          flags: step
              ? const mdk.SeekFlag(mdk.SeekFlag.frame | mdk.SeekFlag.fromNow)
              : _absolute,
        )
        .timeout(_timeout);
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
