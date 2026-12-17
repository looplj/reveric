"""Generate transparent catalogue views directly from the Blender triangles."""

import struct
import zlib

import numpy as np


def _png(path, pixels):
    height, width, _ = pixels.shape

    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    rows = b"".join(b"\0" + row.tobytes() for row in pixels)
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">2I5B", width, height, 8, 6, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(rows, 8))
        + chunk(b"IEND", b"")
    )


def render(mesh, palette, path, back=False):
    # Work in Blender's Z-up space. Orthographic scale fits the actual silhouette.
    view = np.array([-0.68, 1, 0.48] if back else [0.68, -1, 0.48])
    view /= np.linalg.norm(view)
    right = np.cross([0, 0, 1], view)
    right /= np.linalg.norm(right)
    matrix = np.array([right, np.cross(right, view), view]).T
    points = np.array([v.co[:] for v in mesh.vertices]) @ matrix
    low, high = points.min(axis=0), points.max(axis=0)
    side = 384
    points = (points - (low + high) * 0.5) * (0.89 * side / max((high - low)[:2])) + side / 2
    z = np.full((side, side), -1e9)
    image = np.zeros((side, side, 4), dtype=float)
    x = np.arange(side) + 0.5
    for face in mesh.polygons:
        (ax, ay, az), (bx, by, bz), (cx, cy, cz) = points[list(face.vertices)]
        area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
        if area >= -1e-8:
            continue
        i, j = int(min(ax, bx, cx)), int(max(ax, bx, cx)) + 1
        a, b = int(min(ay, by, cy)), int(max(ay, by, cy)) + 1
        dx, dy = x[i:j] - ax, x[a:b, None] - ay
        u = ((cy - ay) * dx - (cx - ax) * dy) / area
        v = ((bx - ax) * dy - (by - ay) * dx) / area
        depth = az + (bz - az) * u + (cz - az) * v
        tile = z[a:b, i:j]
        mask = (u >= 0) & (v >= 0) & (u + v <= 1) & (depth > tile)
        tile[mask] = depth[mask]
        rgb = palette[face.material_index]
        nx, ny, nz = np.asarray(face.normal[:]) @ matrix
        shade = 0.68 + 0.39 * max(0, -0.52 * nx - 0.76 * ny + 0.42 * nz) + 0.105 * nz
        image[a:b, i:j][mask] = [min(255, ((rgb >> s) & 255) * shade) for s in (16, 8, 0)] + [255]
    # Small contact shadows around depth discontinuities. Average premultiplied samples.
    occlusion = np.zeros_like(z)
    for axis in (0, 1):
        for step in (-6, -2, 2, 6):
            delta = np.roll(z, step, axis) - z
            occlusion += (delta > abs(step) * 1.4) & (delta < 45)
    image[:, :, :3] *= 1 - 0.03 * occlusion[:, :, None]
    image = image.reshape(side // 2, 2, side // 2, 2, 4).mean(axis=(1, 3))
    image[:, :, :3] *= 255 / np.maximum(1, image[:, :, 3:])
    if np.count_nonzero(image[:, :, 3]) < 30:
        raise ValueError(f"Empty preview: {path}")
    _png(path, image.round().clip(0, 255).astype(np.uint8))
