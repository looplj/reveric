// 职责: 将导演视角中的单指或鼠标笔触投到地面，支持绘制中环绕/平移/缩放并实时预览落点。
// 关联文件:
//   lib/shared/widgets/director/stage.dart
//   lib/shared/widgets/director/viewport.dart
//   lib/shared/widgets/director/panels/world.dart
//   lib/shared/services/director/session.dart
//   lib/shared/services/director/camera.dart
// 遵循的 Rules: .agents/rules/hooks.md
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vector_math/vector_math.dart' as v;

import '../../models/director/document.dart';
import '../../models/director/properties.dart';
import '../../services/director/camera.dart';
import '../../services/director/session.dart';
import '../../theme/theme.dart';
import 'viewport.dart';

class DirectorBrush extends HookWidget {
  const DirectorBrush({
    super.key,
    required this.session,
    required this.view,
    required this.kind,
  });
  final DirectorSession session;
  final ViewState view;
  final String kind;

  @override
  Widget build(BuildContext context) {
    useListenable(view);
    final pointers = useRef(<int>{});
    final paintPointer = useRef<int?>(null);
    final navPointer = useRef<int?>(null);
    final navButtons = useRef<int>(0);
    final scaleRef = useRef<double>(1.0);
    final points = useRef(<List<double>>[]);
    final draft = useState(<List<double>>[]);
    final hover = useState<List<double>?>(null);
    final isPath = worldPathKinds.contains(kind);
    final rowSpacing = isPath ? null : session.brushSpacing;
    final linked = isPath || rowSpacing != null;
    final colors = RevericTheme.colorsOf(context);
    final camera = view.camera(
      minFar: directorEditorMinFar(session.history.document),
    );

    void cancelPaint() {
      paintPointer.value = null;
      draft.value = [];
      points.value = [];
    }

    List<double>? groundHit(Offset offset, Size size) {
      if (!(Offset.zero & size).contains(offset)) {
        return null;
      }
      final ray = camera.screenPointToRay(offset, size);
      if (ray.direction.y.abs() < 1e-6) {
        return null;
      }
      final distance = -ray.origin.y / ray.direction.y;
      if (distance < 0 || distance > camera.fovFar) {
        return null;
      }
      final p = ray.origin + ray.direction * distance;
      if (p.x.abs() > objectPositionLimit || p.z.abs() > objectPositionLimit) {
        return null;
      }
      return [p.x, p.z];
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        void mark(Offset offset) {
          final hit = groundHit(offset, size);
          if (hit == null) {
            return;
          }
          if (points.value.isNotEmpty) {
            final last = points.value.last;
            final dx = hit[0] - last[0], dz = hit[1] - last[1];
            // 树木和灯笼按地面距离采样，避免缩放视口改变布置密度。
            final spacing = linked
                ? .25
                : switch (kind) {
                    'person' => 1.2,
                    'lantern' => 2.0,
                    'tree' || 'cherry' || 'stall' => 3.0,
                    _ => 10.0,
                  };
            if (dx * dx + dz * dz < spacing * spacing) {
              return;
            }
          }
          points.value.add(hit);
          draft.value = [...draft.value, hit];
        }

        return MouseRegion(
          cursor: SystemMouseCursors.precise,
          onHover: (event) => hover.value = groundHit(event.localPosition, size),
          onExit: (_) => hover.value = null,
          child: Listener(
            key: const ValueKey('director-brush-surface'),
            behavior: HitTestBehavior.opaque,
            onPointerSignal: (event) {
              if (event is PointerScrollEvent && !view.output) {
                view.zoom(event.scrollDelta.dy);
              }
            },
            onPointerDown: (event) {
              pointers.value.add(event.pointer);
              if (pointers.value.length > 1) {
                cancelPaint();
                navPointer.value = null;
                return;
              }
              if (event.buttons == kSecondaryMouseButton ||
                  event.buttons == kMiddleMouseButton) {
                navPointer.value = event.pointer;
                navButtons.value = event.buttons;
                return;
              }
              if (paintPointer.value != null) {
                cancelPaint();
                return;
              }
              if (event.buttons != kPrimaryMouseButton ||
                  session.hasPendingInput ||
                  session.readOnly) {
                return;
              }
              paintPointer.value = event.pointer;
              mark(event.localPosition);
            },
            onPointerMove: (event) {
              if (pointers.value.length > 1) {
                return;
              }
              if (navPointer.value == event.pointer && !view.output) {
                final isPan =
                    navButtons.value == kMiddleMouseButton ||
                    HardwareKeyboard.instance.isShiftPressed;
                if (isPan) {
                  view.pan(event.delta.dx, event.delta.dy);
                } else {
                  view.orbit(event.delta.dx, event.delta.dy);
                }
                return;
              }
              if (paintPointer.value == event.pointer) {
                hover.value = groundHit(event.localPosition, size);
                mark(event.localPosition);
              }
            },
            onPointerCancel: (event) {
              pointers.value.remove(event.pointer);
              if (navPointer.value == event.pointer) {
                navPointer.value = null;
              }
              if (paintPointer.value == event.pointer) {
                cancelPaint();
              }
            },
            onPointerUp: (event) {
              pointers.value.remove(event.pointer);
              if (navPointer.value == event.pointer) {
                navPointer.value = null;
                return;
              }
              if (paintPointer.value != event.pointer) {
                return;
              }
              mark(event.localPosition);
              final stroke = List<List<double>>.from(points.value);
              cancelPaint();
              if (stroke.isEmpty || session.brush != kind) {
                return;
              }
              session.attempt(() => session.commitStroke(stroke));
            },
            child: GestureDetector(
              onScaleStart: (_) => scaleRef.value = 1.0,
              onScaleUpdate: (details) {
                if (details.pointerCount >= 2 && !view.output) {
                  cancelPaint();
                  view.zoom(-math.log(details.scale / scaleRef.value) * 1000);
                  scaleRef.value = details.scale;
                  view.pan(
                    details.focalPointDelta.dx,
                    details.focalPointDelta.dy,
                  );
                }
              },
              child: CustomPaint(
                size: size,
                painter: _Draft(
                  points: draft.value,
                  hover: hover.value,
                  camera: camera,
                  color: colors.accent,
                  accent: colors.accentWarm,
                  kind: kind,
                  linked: linked,
                  rowSpacing: rowSpacing,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

double _reticleRadius(String kind) {
  if (worldPathKinds.contains(kind)) {
    return (worldWidths[kind] ?? 2.0) / 2;
  }
  return switch (kind) {
    'person' || 'lantern' => 0.7,
    'tree' || 'cherry' || 'stall' => 1.5,
    'hall' || 'hill' => 5.0,
    _ => 3.2,
  };
}

class _Draft extends CustomPainter {
  const _Draft({
    required this.points,
    required this.hover,
    required this.camera,
    required this.color,
    required this.accent,
    required this.kind,
    required this.linked,
    required this.rowSpacing,
  });

  final List<List<double>> points;
  final List<double>? hover;
  final DirectorCamera camera;
  final Color color;
  final Color accent;
  final String kind;
  final bool linked;
  final double? rowSpacing;

  void _drawGroundRing(
    Canvas canvas,
    Size size,
    double x,
    double z,
    double radius,
    Color strokeColor, {
    double fillAlpha = 0.12,
  }) {
    const segments = 20;
    final path = Path();
    var valid = 0;
    for (var i = 0; i <= segments; i++) {
      final a = i * math.pi * 2 / segments;
      final projected = camera.worldToScreen(
        v.Vector3(x + math.cos(a) * radius, 0, z + math.sin(a) * radius),
        size,
      );
      if (projected == null) {
        return;
      }
      if (valid == 0) {
        path.moveTo(projected.dx, projected.dy);
      } else {
        path.lineTo(projected.dx, projected.dy);
      }
      valid++;
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..color = strokeColor.withValues(alpha: fillAlpha)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = strokeColor.withValues(alpha: 0.9)
        ..strokeWidth = 1.5
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final radius = _reticleRadius(kind);
    if (hover case final h? when points.isEmpty) {
      _drawGroundRing(canvas, size, h[0], h[1], radius, accent);
      final center = camera.worldToScreen(v.Vector3(h[0], 0, h[1]), size);
      if (center != null) {
        canvas.drawCircle(center, 3.5, Paint()..color = accent);
      }
    }
    if (points.isEmpty) {
      return;
    }
    final projected = <Offset>[];
    for (final p in points) {
      final screen = camera.worldToScreen(v.Vector3(p[0], 0, p[1]), size);
      if (screen != null) {
        projected.add(screen);
      }
    }
    final pen = Paint()
      ..color = color
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    if (linked && projected.length > 1) {
      final line = Path()..moveTo(projected.first.dx, projected.first.dy);
      for (var i = 1; i < projected.length; i++) {
        line.lineTo(projected[i].dx, projected[i].dy);
      }
      canvas.drawPath(line, pen);
    }
    if (rowSpacing != null && points.isNotEmpty) {
      final preview = layoutRow(kind, points, spacing: rowSpacing!);
      final dotPaint = Paint()..color = accent;
      for (final item in preview) {
        final p = item['points'][0] as List;
        final x = (p[0] as num).toDouble();
        final z = (p[1] as num).toDouble();
        _drawGroundRing(
          canvas,
          size,
          x,
          z,
          math.min(radius, 1.4),
          accent,
          fillAlpha: 0.16,
        );
        final screen = camera.worldToScreen(v.Vector3(x, 0, z), size);
        if (screen != null) {
          canvas.drawCircle(screen, 4, dotPaint);
        }
      }
    } else {
      final dotPaint = Paint()..color = color;
      for (final (i, p) in points.indexed) {
        if (!linked) {
          _drawGroundRing(
            canvas,
            size,
            p[0],
            p[1],
            math.min(radius, 1.6),
            color,
            fillAlpha: 0.14,
          );
        }
        if (i < projected.length) {
          canvas.drawCircle(projected[i], RevericSpacing.xs, dotPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_Draft old) =>
      old.points != points ||
      old.hover != hover ||
      old.camera != camera ||
      old.color != color ||
      old.accent != accent ||
      old.kind != kind ||
      old.linked != linked ||
      old.rowSpacing != rowSpacing;
}
