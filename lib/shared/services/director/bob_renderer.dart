// 职责: 将导演台冻结帧的机位、灯光和可见几何交给本机 Bob 输出高清静帧或动画序列。
// 关联文件:
//   lib/shared/services/director/bob_geometry.dart
//   lib/shared/services/director/bob_runner.dart
//   lib/shared/services/director/export_task.dart
//   integration_test/director_bob_test.dart
// 遵循的 Rules:
//   .agents/rules/file-access.md
//   .agents/rules/error-handling.md
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart' show BoxFit, paintImage;
import 'package:flutter_scene/scene.dart';
import 'package:path/path.dart' as p;
import 'package:vector_math/vector_math.dart' as v;

import '../../logger/app_logger.dart';
import '../../models/director/document.dart';
import 'actor_models.dart';
import 'atmosphere.dart';
import 'background_image.dart';
import 'bob_geometry.dart';
import 'bob_runner.dart';
import 'camera.dart';
import 'prop_models.dart';
import 'model_lights.dart';
import 'renderer.dart';
import 'scene_builder.dart';

final _log = AppLogger.forModule('BobRenderer');

typedef BobRenderSettings = ({
  String resolution,
  int samples,
  bool fast,
  bool transparent,
});

({int width, int height}) bobRenderSize(
  DirectorDocument document,
  BobRenderSettings settings, {
  bool video = false,
}) {
  final short = switch (settings.resolution) {
    '1080p' => 1080,
    '2160p' => 2160,
    _ => throw const FormatException('resolution must be 1080p or 2160p.'),
  };
  if (settings.samples < 1 || settings.samples > 64) {
    throw const FormatException('samples must be between 1 and 64.');
  }
  if (video && settings.transparent) {
    throw const FormatException('transparent is supported only for stills.');
  }
  final w = document.width, h = document.height;
  final scale = math.min(short / math.min(w, h), 4096 / math.max(w, h));
  // H.264 的 yuv420p 要求偶数宽高。直接按最终尺寸渲染，避免编码时再缩放。
  int pixels(int axis) =>
      video ? 2 * (axis * scale / 2).round() : (axis * scale).round();
  return (width: pixels(w), height: pixels(h));
}

/// Bob 固定 Z 向上。把横滚烘焙到世界变换中，保留俯仰以对齐天空和地平线。
({v.Matrix4 transform, v.Vector3 look}) bobView(DirectorCamera camera) {
  final eye = camera.position;
  final forward = (camera.target - eye).normalized();
  final right = forward.cross(camera.up).normalized();
  final up = right.cross(forward).normalized();
  // 垂直俯拍时 Bob 无法从 Z 轴求右向量，改用水平视线并一起转动场景。
  final sine = forward.y.abs() > .9999 ? 0.0 : forward.y;
  final cosine = math.sqrt(1 - sine * sine);
  v.Vector4 row(v.Vector3 axis) =>
      v.Vector4(axis.x, axis.y, axis.z, -axis.dot(eye));
  final transform = v.Matrix4.identity()
    ..setRow(0, row(right))
    ..setRow(1, row(forward * cosine - up * sine))
    ..setRow(2, row(forward * sine + up * cosine));
  return (transform: transform, look: v.Vector3(0, cosine, sine));
}

String _tuple(v.Vector3 value) => '(${value.x},${value.y},${value.z})';

String _color(v.Vector3 linear) => '"${srgbHex(linear)}"';

String bobModelLights(Iterable<ModelLight> lights, v.Matrix4 matrix) {
  final source = StringBuffer();
  for (final entry in lights) {
    if (!entry.visible) {
      continue;
    }
    switch (entry.component) {
      case PointLightComponent(:final light, :final worldPosition):
        if (light.intensity > 0) {
          source.writeln(
            'light("point",at=${_tuple(matrix.transformed3(worldPosition))},'
            'color=${_color(light.color)},power=${light.intensity * 4 * math.pi})',
          );
        }
      case SpotLightComponent(
        :final light,
        :final worldPosition,
        :final worldDirection,
      ):
        if (light.intensity > 0) {
          final angle = light.outerConeAngle * 360 / math.pi;
          final blend = 1 - light.innerConeAngle / light.outerConeAngle;
          source.writeln(
            'light("spot",at=${_tuple(matrix.transformed3(worldPosition))},'
            'dir=${_tuple(matrix.rotate3(worldDirection)..normalize())},angle=$angle,blend=$blend,'
            'color=${_color(light.color)},power=${light.intensity * 4 * math.pi})',
          );
        }
      case DirectionalLightComponent(:final light, :final worldDirection):
        if (light.intensity > 0) {
          source.writeln(
            'light("sun",dir=${_tuple(matrix.rotate3(worldDirection))},'
            'color=${_color(light.color)},power=${light.intensity})',
          );
        }
    }
  }
  return source.toString();
}

String _lights(
  SceneBuilder builder,
  v.Matrix4 matrix, {
  required bool transparent,
}) {
  final scene = builder.scene, sky = builder.sky, fog = scene.fog;
  final key = scene.directionalLight!;
  final background = sky == null
      ? 'color="#ffffff"'
      : 'top=${_color(sky.zenithColor)},horizon=${_color(sky.horizonColor)},bottom=${_color(sky.groundColor)}';
  // 光追时雾会覆盖未命中几何的像素，使透明天空变成不透明的雾色。
  final mist = fog.enabled && !transparent
      ? ',fog=${fog.density},fog_color=${_color(fog.color)}'
      : '';
  final source = StringBuffer()
    ..writeln(
      'world($background,strength=${scene.environmentIntensity},'
      'sun=${_tuple(matrix.rotate3(-key.direction))},sun_color=${_color(key.color)},'
      'sun_strength=${key.intensity},sun_size=0.53$mist)',
    );
  source.write(
    bobModelLights(builder.modelLights.values.expand((l) => l), matrix),
  );
  for (final light in builder.sample.lighting['lights'] ?? const []) {
    final spot = light['kind'] == 'spot';
    final position = matrix.transformed3(vec(light['position']));
    final cone = spot
        ? ',dir=${_tuple(matrix.rotate3(vec(light['direction'])))},angle=${(light['angle'] as num) * 2},blend=0.25'
        : '';
    final power = (light['intensity'] as num) * 4 * math.pi;
    source.writeln(
      'light("${spot ? 'spot' : 'point'}",at=${_tuple(position)},'
      'color=${_color(linearColor(light['color']))},power=$power$cone)',
    );
  }
  return source.toString();
}

/// 导演台逐帧导出与原生场景脚本共用一个渲染槽，覆盖整段序列。
abstract final class BobRenderLock {
  static Object? _active;

  static void acquire(Object owner) {
    if (_active != null) {
      throw const BobException('busy', 'Another Bob render is running.');
    }
    _active = owner;
  }

  static void release(Object owner) {
    if (identical(_active, owner)) {
      _active = null;
    }
  }
}

class BobRenderer implements FrameRenderer {
  BobRenderer(
    this.settings, {
    this.backgrounds,
    this.runner = const BobRunner(timeout: Duration(minutes: 15)),
  });
  final BobRenderSettings settings;
  final BobRunner runner;
  final BackgroundImageOrchestrator? backgrounds;
  bool _cancelled = false;
  Completer<void>? _process;
  BobGeometryWriter? _sequence;
  DirectorDocument? _document;
  SceneBuilder? _builder;
  ui.Image? _background;

  void cancel() {
    _cancelled = true;
    if (_process case final token? when !token.isCompleted) {
      token.complete();
    }
  }

  void _check() {
    if (_cancelled) {
      throw const BobException('cancelled', 'Bob render cancelled.');
    }
  }

  void _acquire() {
    _check();
    if (!runner.supported) {
      throw const BobException(
        'unsupported',
        'Bob rendering requires a local desktop.',
      );
    }
    BobRenderLock.acquire(this);
  }

  /// 临时目录归导出任务所有，整段视频独占一次 Bob，避免被另一任务插入后在中途失败。
  Future<void> beginVideo(Directory temp) async {
    _acquire();
    final dir = await Directory(p.join(temp.path, 'bob')).create();
    _sequence = BobGeometryWriter(dir, () => _cancelled);
  }

  Future<void> endVideo() async {
    final dir = _sequence?.directory;
    _release();
    if (dir != null) {
      try {
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      } catch (error, stack) {
        _log.error(
          'video platform=${Platform.operatingSystem} cleanup failed',
          error: error.runtimeType,
          stackTrace: stack,
        );
      }
    }
  }

  void _release() {
    _builder?.dispose();
    _builder = null;
    _document = null;
    _background?.dispose();
    _background = null;
    _sequence = null;
    BobRenderLock.release(this);
  }

  @override
  Future<Uint8List> capture(
    DirectorDocument document,
    int frame,
    String cameraId,
  ) async {
    final sequence = _sequence;
    final (:width, :height) = bobRenderSize(
      document,
      settings,
      video: sequence != null,
    );
    _check();
    if (sequence == null) {
      _acquire();
    }
    Directory? temporary;
    try {
      final writer =
          sequence ??
          BobGeometryWriter(
            temporary = await Directory.systemTemp.createTemp(
              'reveric_bob_still_',
            ),
            () => _cancelled,
          );
      final dir = writer.directory;
      if (_builder == null) {
        await Scene.initializeStaticResources();
        await ActorModels.load();
        _check();
        _builder = SceneBuilder(
          document,
          props: await PropModels.load(document, images: backgrounds),
          // 无显式 world 时移除默认棚拍地板，显式布景的地面和地形仍是实体。
          showGround: !settings.transparent,
          offline: true,
        );
        _document = document;
        if (document.backgroundImage case final digest?
            when !settings.transparent) {
          _background = await (backgrounds ?? BackgroundImageOrchestrator())
              .load(digest);
        }
      } else if (!identical(_document, document)) {
        throw StateError('bob_document_changed');
      }
      _check();
      final builder = _builder!;
      final camera = builder.apply(document, frame, cameraId);
      final (:transform, :look) = bobView(camera);
      final geometry = await writer.write(
        builder.scene.root,
        worldToBob: transform,
      );
      if (geometry.isEmpty) {
        throw const BobException('unsupported', 'Bob needs visible geometry.');
      }
      final fov = camera.fovRadiansY * 180 / math.pi;
      final lens = builder.scene.depthOfField;
      final aperture = lens.enabled ? lens.focalLength / (2 * lens.fStop) : 0.0;
      // 透明底保留环境光，直接交付 Bob 的 RGBA，跳过纯色或图片背景合成。
      final composite = builder.sky == null && !settings.transparent;
      final transparent = settings.transparent || composite;
      final script =
          '''
$geometry
${_lights(builder, transform, transparent: settings.transparent)}
camera((0,0,0),${_tuple(look)},fov=$fov,aperture=$aperture,focus=${lens.focusDistance})
render(size=($width,$height),spp=${settings.samples},bounces=4,ground=false,studio=false,denoise=true,exposure=0,tonemap="agx",lens=0,bloom=0,transparent=$transparent)
''';
      await File(p.join(dir.path, 'scene.pipe')).writeAsString(script);
      _check();
      // 每个进程使用独立的取消信号，长视频不会在同一个 Future 上积累监听。
      final token = _process = Completer<void>();
      final png = await runner.renderStill(
        dir,
        width: width,
        height: height,
        fast: settings.fast,
        cancelled: token.future,
      );
      _process = null;
      _check();
      if (sequence != null) {
        // 即使下个进程退出码为零但没有写文件，也不能把上一帧当成新帧。
        await File(p.join(dir.path, 'frame.png')).delete();
      }
      return composite ? await _backdrop(document, png, width, height) : png;
    } finally {
      _process = null;
      if (sequence == null) {
        _release();
        if (temporary != null) {
          try {
            if (await temporary.exists()) {
              await temporary.delete(recursive: true);
            }
          } catch (error, stack) {
            _log.error(
              'still platform=${Platform.operatingSystem} cleanup failed',
              error: error.runtimeType,
              stackTrace: stack,
            );
          }
        }
      }
    }
  }

  Future<Uint8List> _backdrop(
    DirectorDocument document,
    Uint8List png,
    int width,
    int height,
  ) async {
    final codec = await ui.instantiateImageCodec(png);
    ui.Image? frame, output;
    final background = _background;
    ui.Picture? picture;
    try {
      frame = (await codec.getNextFrame()).image;
      _check();
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawColor(
        ui.Color(
          0xff000000 | int.parse(document.background.substring(1), radix: 16),
        ),
        ui.BlendMode.src,
      );
      if (background != null) {
        paintImage(
          canvas: canvas,
          rect: ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
          image: background,
          fit: BoxFit.cover,
        );
      }
      canvas.drawImage(frame, ui.Offset.zero, ui.Paint());
      picture = recorder.endRecording();
      output = await picture.toImage(width, height);
      final bytes = await output.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) {
        throw const BobException('bob_failed', 'PNG encoding failed.');
      }
      return Uint8List.sublistView(bytes);
    } finally {
      output?.dispose();
      picture?.dispose();
      frame?.dispose();
      codec.dispose();
    }
  }

  @override
  void dispose() {
    cancel();
    _release();
  }
}
