// 职责: 为 Compose 脚本提供透视相机、平面裁剪投影与确定性的镜头抖动。
// 关联文件:
//   lib/shared/services/compose/prelude.dart
//   lib/shared/services/compose/spec.dart

const composeCameraPrelude = r'''
  function dot(a, b) {
    return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  }
  function cross(a, b) {
    return [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
  }
  function unit(field, v) {
    const length = Math.hypot(...v);
    if (!(length > 1e-9)) {
      invalid(field, 'degenerate camera axes');
    }
    return v.map(x => x / length);
  }

  // Clip in the plane's local space, before the homogeneous divide.
  function clipDepth(poly, depth, bound, sign) {
    const result = [];
    for (let i = 0; i < poly.length; i++) {
      const a = poly[(i + poly.length - 1) % poly.length],
        b = poly[i];
      const da = sign * (depth(a) - bound),
        db = sign * (depth(b) - bound);
      if (da < 0 !== db < 0) {
        const t = da / (da - db);
        result.push([mix(a[0], b[0], t), mix(a[1], b[1], t)]);
      }
      if (db >= 0) {
        result.push(b);
      }
    }
    return result;
  }

  const cameraFields = new Set(['position','target','up','roll','fovDeg','near','far','orbit']);
  const planeFields = new Set(['draw','size','anchor','position','rotation','scale','billboard']);
  function perspective(ctx, o = {}) {
    const cx = ctx.width / 2,
      cy = ctx.height / 2;
    options('camera.perspective', o, cameraFields);
    const fov = number('camera.perspective.fovDeg', o.fovDeg ?? 50, 1, 175);
    const focal = cy / Math.tan((fov * Math.PI) / 360);
    const near = number('camera.perspective.near', o.near ?? 1, 0.001);
    const far = number('camera.perspective.far', o.far ?? 1000000, near);
    if (far === near) {
      invalid('camera.perspective.far', 'expected far > near');
    }
    const target = vector('camera.perspective.target', o.target ?? [cx, cy, 0], 3);
    let eye = vector('camera.perspective.position', o.position ?? [cx, cy, focal], 3);
    if (o.orbit !== undefined) {
      if (o.position !== undefined) {
        invalid('camera.perspective.orbit', 'choose position or orbit');
      }
      const [yaw, pitch, r] = vector('camera.perspective.orbit', o.orbit, 3);
      number('camera.perspective.orbit.radius', r, 0.001);
      eye = [
        target[0] + r * Math.cos(pitch) * Math.sin(yaw),
        target[1] - r * Math.sin(pitch),
        target[2] + r * Math.cos(pitch) * Math.cos(yaw),
      ];
    }
    const back = unit(
      'camera.perspective.position',
      eye.map((x, i) => x - target[i])
    );
    const up = vector('camera.perspective.up', o.up ?? [0, -1, 0], 3);
    const right = unit('camera.perspective.up', cross(back, up));
    const down = cross(back, right);
    const roll = number('camera.perspective.roll', o.roll ?? 0);
    // Each row below is one column of a column-major matrix.
    const view = mat4.multiply(mat4.rotateZ(-roll), [
      right[0], down[0], back[0], 0,
      right[1], down[1], back[1], 0,
      right[2], down[2], back[2], 0,
      -dot(right, eye), -dot(down, eye), -dot(back, eye), 1,
    ]);
    const projection = mat4.multiply(mat4.translate(cx, cy, 0), [
      1, 0, 0, 0,
      0, 1, 0, 0,
      0, 0, 0, -1 / focal,
      0, 0, 0, 0,
    ]);
    const viewProjection = mat4.multiply(projection, view);
    const billboard = [
      view[0], view[4], view[8], 0,
      view[1], view[5], view[9], 0,
      view[2], view[6], view[10], 0,
      0, 0, 0, 1,
    ];
    function project(point) {
      const [x, y, z] = vector('camera.perspective.point', point, 3);
      const depth = -(view[2] * x + view[6] * y + view[10] * z + view[14]);
      if (depth < near || depth > far) {
        return null;
      }
      const scale = focal / depth;
      const m = viewProjection;
      return {
        x: scale * (m[0] * x + m[4] * y + m[8] * z + m[12]),
        y: scale * (m[1] * x + m[5] * y + m[9] * z + m[13]),
        depth,
        scale,
      };
    }
    function draw(planes) {
      if (!Array.isArray(planes) || planes.length > 256) {
        invalid('camera.perspective.planes', 'expected up to 256 planes');
      }
      const visible = [];
      planes.forEach((plane, index) => {
        const field = 'camera.perspective.planes[' + index + ']';
        options(field, plane, planeFields);
        callback(field+'.draw', plane.draw);
        flag(field+'.billboard', plane.billboard);
        const size = vector(field+'.size', plane.size ?? [ctx.width, ctx.height], 2);
        const [w, h] = size;
        if (!(w > 0 && h > 0)) {
          invalid(field+'.size', 'expected positive dimensions');
        }
        const anchor = vector(field+'.anchor', plane.anchor ?? [w / 2, h / 2], 2);
        const pos = vector(field+'.position', plane.position ?? [cx, cy, 0], 3);
        const [rx, ry, rz] = vector(field+'.rotation', plane.rotation ?? [0, 0, 0], 3);
        const scale = number(field+'.scale', plane.scale ?? 1, 0);
        if (scale === 0) {
          return;
        }
        const local = mat4.compose(
          view,
          mat4.translate(...pos),
          plane.billboard ? billboard : mat4.identity(),
          mat4.rotateZ(rz),
          mat4.rotateY(ry),
          mat4.rotateX(rx),
          mat4.scale(scale, scale, scale),
          mat4.translate(-anchor[0], -anchor[1], 0)
        );
        const depth = p => -(local[2] * p[0] + local[6] * p[1] + local[14]);
        let polygon = clipDepth(
          [
            [0, 0],
            [w, 0],
            [w, h],
            [0, h],
          ],
          depth,
          near,
          1
        );
        polygon = clipDepth(polygon, depth, far, -1);
        if (polygon.length < 3) {
          return;
        }
        const matrix = mat4.multiply(projection, local);
        // Preserve a non-singular z axis for Canvas inverse-matrix operations.
        matrix[2] = matrix[6] = matrix[14] = 0;
        matrix[10] = 1;
        visible.push({ index, depth: depth([w / 2, h / 2]), polygon, matrix, draw: plane.draw });
      });
      visible.sort((a, b) => b.depth - a.depth || a.index - b.index);
      for (const item of visible) {
        ctx.save();
        try {
          ctx.transform(item.matrix);
          const clip = item.polygon.map(([x, y], i) => [i === 0 ? 'M' : 'L', x, y]);
          clip.push(['Z']);
          ctx.clipPath(clip);
          item.draw(ctx, item.index);
        } finally {
          ctx.restore();
        }
      }
    }
    return Object.freeze({ project, draw, focal });
  }

  const shakeFields = new Set(['frame','intensity','strength','rotation','seed']);
  function cameraShake(ctx, opts, draw) {
    const o = options('camera.shake', opts, shakeFields);
    callback('camera.shake.draw', draw);
    const frame = number('camera.shake.frame', o.frame ?? ctx.frame);
    const intensity = number('camera.shake.intensity', o.intensity ?? 12, 0);
    const strength = number('camera.shake.strength', o.strength ?? 1, 0, 1);
    const rotation = number('camera.shake.rotation', o.rotation ?? 0.012, 0);
    const seed = integer('camera.shake.seed', o.seed ?? 77, 0, 4294967295);
    const random = rng(seed + Math.floor(frame) * 31);
    const offset = () => (random.next() * 2 - 1) * strength;
    const dx = offset() * intensity, dy = offset() * intensity;
    const angle = offset() * rotation;
    ctx.save();
    try {
      ctx.translate(dx, dy);
      if (angle) { ctx.rotate(angle, ctx.width / 2, ctx.height / 2); }
      draw(ctx);
    } finally { ctx.restore(); }
  }
''';
