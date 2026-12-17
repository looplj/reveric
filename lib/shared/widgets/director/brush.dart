// 职责: 将导演视角中的单指或鼠标笔触投到地面，松手后一次提交到布景历史。
// 关联文件:
//   lib/shared/widgets/director/stage.dart
//   lib/shared/widgets/director/panels/world.dart
//   lib/shared/services/director/session.dart
//   lib/shared/services/director/camera.dart
// 遵循的 Rules: .agents/rules/hooks.md
import 'package:flutter/gestures.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/director/properties.dart';
import '../../models/director/document.dart';
import '../../services/director/camera.dart';
import '../../services/director/session.dart';
import '../../theme/theme.dart';

class DirectorBrush extends HookWidget {
  const DirectorBrush({
    super.key,
    required this.session,
    required this.camera,
    required this.kind,
  });
  final DirectorSession session;
  final DirectorCamera camera;
  final String kind;

  @override
  Widget build(BuildContext context) {
    final pointer = useRef<int?>(null);
    final points = useRef(<List<double>>[]);
    final draft = useState(<Offset>[]);
    final linked =
        worldPathKinds.contains(kind) || session.brushSpacing != null;
    final color = RevericTheme.colorsOf(context).accent;
    void cancel() {
      pointer.value = null;
      draft.value = [];
      points.value = [];
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        void mark(Offset offset) {
          if (!(Offset.zero & size).contains(offset)) {
            return;
          }
          final ray = camera.screenPointToRay(offset, size);
          if (ray.direction.y.abs() < 1e-6) {
            return;
          }
          final distance = -ray.origin.y / ray.direction.y;
          if (distance < 0 || distance > camera.fovFar) {
            return;
          }
          final p = ray.origin + ray.direction * distance;
          if (p.x.abs() > objectPositionLimit ||
              p.z.abs() > objectPositionLimit) {
            return;
          }
          if (points.value.isNotEmpty) {
            final last = points.value.last;
            final dx = p.x - last[0], dz = p.z - last[1];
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
          points.value.add([p.x, p.z]);
          draft.value = [...draft.value, offset];
        }

        return Listener(
          key: const ValueKey('director-brush-surface'),
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) {
            if (pointer.value != null) {
              cancel();
              return;
            }
            if (event.buttons != kPrimaryMouseButton ||
                session.hasPendingInput ||
                session.readOnly) {
              return;
            }
            pointer.value = event.pointer;
            mark(event.localPosition);
          },
          onPointerMove: (event) {
            if (pointer.value == event.pointer) {
              mark(event.localPosition);
            }
          },
          onPointerCancel: (_) => cancel(),
          onPointerUp: (event) {
            if (pointer.value != event.pointer) {
              return;
            }
            mark(event.localPosition);
            final stroke = points.value;
            cancel();
            if (stroke.isEmpty || session.brush != kind) {
              return;
            }
            session.attempt(() => session.commitStroke(stroke));
          },
          child: CustomPaint(
            size: size,
            painter: _Draft(draft.value, color, linked),
          ),
        );
      },
    );
  }
}

class _Draft extends CustomPainter {
  const _Draft(this.dots, this.color, this.linked);
  final List<Offset> dots;
  final Color color;
  final bool linked;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..strokeWidth = RevericSpacing.xxs;
    for (final (i, p) in dots.indexed) {
      if (linked && i > 0) {
        canvas.drawLine(dots[i - 1], p, pen);
      }
      canvas.drawCircle(p, RevericSpacing.xs, pen);
    }
  }

  @override
  bool shouldRepaint(_Draft old) =>
      old.dots != dots || old.color != color || old.linked != linked;
}
