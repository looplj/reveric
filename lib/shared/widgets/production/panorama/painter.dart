// 职责: 使用全景着色器投影纹理，供屏幕与离屏截图复用。
// 关联文件:
//   lib/shared/widgets/production/panorama/viewer.dart
//   lib/shared/widgets/production/panorama/capture.dart
//   shaders/equirect_view.frag
import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import '../../../models/production/panorama.dart';

void paintPanorama(
  ui.Canvas canvas,
  ui.Size size,
  ui.FragmentShader shader,
  ui.Image image,
  PanoramaView view,
) {
  shader.getUniformVec2('uSize').set(size.width, size.height);
  shader.getUniformFloat('uYaw').set(view.displayYaw);
  shader.getUniformFloat('uPitch').set(view.pitch);
  shader.getUniformFloat('uFov').set(view.fov);
  shader
      .getUniformVec2('uTextureSize')
      .set(image.width.toDouble(), image.height.toDouble());
  shader.setImageSampler(0, image);
  canvas.drawRect(ui.Offset.zero & size, ui.Paint()..shader = shader);
}

class PanoramaPainter extends CustomPainter {
  const PanoramaPainter(this.shader, this.image, this.view);
  final ui.FragmentShader shader;
  final ui.Image image;
  final PanoramaView view;
  @override
  void paint(ui.Canvas canvas, ui.Size size) =>
      paintPanorama(canvas, size, shader, image, view);
  @override
  bool shouldRepaint(PanoramaPainter old) =>
      old.shader != shader || old.image != image || old.view != view;
}
