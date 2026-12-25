// 职责: 用独立 Flutter GPU 场景捕获固定尺寸 PNG 并释放帧资源。
// 关联文件:
//   lib/shared/models/director/document.dart
//   lib/shared/services/director/scene_builder.dart
import 'dart:typed_data';
import 'package:flutter/painting.dart' show paintImage, BoxFit;
import 'background_image.dart';
import 'prop_models.dart';
import 'dart:ui' as ui;

import 'package:flutter_scene/scene.dart';

import 'package:reveric/shared/models/director/document.dart';
import 'package:reveric/shared/services/director/actor_models.dart';
import 'package:reveric/shared/services/director/scene_builder.dart';

abstract interface class FrameRenderer {
  Future<Uint8List> capture(
    DirectorDocument document,
    int frame,
    String cameraId,
  );
  void dispose();
}

class DirectorRenderer implements FrameRenderer {
  DirectorRenderer({this.backgrounds});
  final BackgroundImageOrchestrator? backgrounds;
  ui.Image? _backdrop;
  String? _digest;
  SceneBuilder? _builder;
  String? _identity;
  @override
  Future<Uint8List> capture(
    DirectorDocument document,
    int frame,
    String cameraId,
  ) async {
    await Scene.initializeStaticResources();
    // 默认环境光分帧预过滤，导出前等待完成，保证回到同一帧时反射一致。
    await Material.getDefaultEnvironmentMap().radianceComplete;
    await ActorModels.load();
    final layout = SceneBuilder.layoutOf(document);
    if (_identity != layout) {
      final next = SceneBuilder(
        document,
        props: await PropModels.load(document, images: backgrounds),
      );
      _builder?.dispose();
      _builder = next;
      _identity = layout;
    }
    final digest = document.backgroundImage;
    if (_digest != digest) {
      final image = digest == null
          ? null
          : await (backgrounds ?? BackgroundImageOrchestrator()).load(digest);
      _backdrop?.dispose();
      _backdrop = image;
      _digest = digest;
    }
    final builder = _builder!,
        camera = builder.apply(document, frame, cameraId);
    final recorder = ui.PictureRecorder();
    // Each capture owns its Picture and Image. No frame is retained by the app.
    final target = ui.Canvas(recorder);
    target.drawColor(
      ui.Color(
        0xFF000000 | int.parse(document.background.substring(1), radix: 16),
      ),
      ui.BlendMode.src,
    );
    if (_backdrop case final image?) {
      paintImage(
        canvas: target,
        rect: ui.Rect.fromLTWH(
          0,
          0,
          document.width.toDouble(),
          document.height.toDouble(),
        ),
        image: image,
        fit: BoxFit.cover,
      );
    }
    builder.scene.render(
      camera,
      target,
      viewport: ui.Rect.fromLTWH(
        0,
        0,
        document.width.toDouble(),
        document.height.toDouble(),
      ),
      pixelRatio: 1,
    );
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(document.width, document.height);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        throw StateError('capture_failed');
      }
      return data.buffer.asUint8List();
    } finally {
      image?.dispose();
      picture.dispose();
    }
  }

  @override
  void dispose() {
    _builder?.dispose();
    _backdrop?.dispose();
    _backdrop = null;
    _digest = null;
    _builder = null;
    _identity = null;
  }
}
