"""Low-poly prop construction in metres, Y up and +Z forward."""

from math import cos, isfinite, pi, sin, sqrt, tau


def _unit(a):
    d = sqrt(sum(x * x for x in a))
    if d < 1e-10:
        raise ValueError("Zero-length axis")
    return tuple(x / d for x in a)


def _cross(a, b):
    x, y, z = a
    u, v, w = b
    return y * w - z * v, z * u - x * w, x * v - y * u


def _move(verts, x, y, z, rot):
    if not any(rot):
        return [(i + x, j + y, k + z) for i, j, k in verts]
    a, b, c = rot
    ca, cb, cc, sa, sb, sc = cos(a), cos(b), cos(c), sin(a), sin(b), sin(c)
    result = []
    for i, j, k in verts:
        j, k = j * ca - k * sa, j * sa + k * ca
        i, k = i * cb + k * sb, k * cb - i * sb
        result.append((i * cc - j * sc + x, i * sc + j * cc + y, k + z))
    return result


def _axis(x, y, z, axis):
    if axis == "x":
        return y, -x, z
    if axis == "z":
        return x, -z, y
    if axis == "y":
        return x, y, z
    raise ValueError(axis)


def _sweep(n, rings, closed=False):
    faces = []
    for r in range(rings if closed else rings - 1):
        a, b = r * n, ((r + 1) % rings) * n
        for i in range(n):
            j = (i + 1) % n
            faces.append((a + i, b + i, b + j, a + j))
    return faces


class Model:
    def __init__(self, name, zh, en, keywords, supports=(), direction=None):
        self.name, self.zh, self.en, self.keywords = name, zh, en, keywords
        self.direction = direction
        self.supports = list(supports)
        self.vertices, self.faces, self.colors = [], [], []

    def mesh(self, vertices, faces, c):
        start = len(self.vertices)
        if not isinstance(c, int) or not 0 <= c <= 0xFFFFFF:
            raise ValueError((self.name, c))
        for v in vertices:
            if len(v) != 3 or not all(map(isfinite, v)):
                raise ValueError((self.name, v))
            self.vertices.append(tuple(v))
        for face in faces:
            if (
                len(set(face)) != len(face)
                or len(face) < 3
                or min(face) < 0
                or max(face) + start >= len(self.vertices)
            ):
                raise ValueError((self.name, face))
            self.faces.append(tuple(start + i for i in face))
            self.colors.append(c)

    def box(self, x, y, z, w, h, d, c, rot=(0, 0, 0), bevel=0):
        if min(w, h, d) <= 0:
            raise ValueError((self.name, w, h, d))
        a, b, e = w / 2, h / 2, d / 2
        k = min(bevel, 0.88 * min(a, b, e))
        if k > 0:
            # A bevel ring at each shoulder and a smaller inset octagonal cap.
            def ring(y, u, v, r):
                return [
                    (i, y, j)
                    for i, j in [
                        (u - r, v),
                        (-u + r, v),
                        (-u, v - r),
                        (-u, -v + r),
                        (-u + r, -v),
                        (u - r, -v),
                        (u, -v + r),
                        (u, v - r),
                    ]
                ]

            vertices = (
                ring(-b, a - k * 0.7, e - k * 0.7, k * 0.3)
                + ring(-b + k, a, e, k)
                + ring(b - k, a, e, k)
                + ring(b, a - k * 0.7, e - k * 0.7, k * 0.3)
            )
            n, layers = 8, 4
        else:
            vertices = [(i, j, l) for j in [-b, b] for i, l in [(a, e), (-a, e), (-a, -e), (a, -e)]]
            n, layers = 4, 2
        faces = _sweep(n, layers)
        faces += [tuple(range(n)), tuple(reversed(range(n * (layers - 1), n * layers)))]
        self.mesh(_move(vertices, x, y, z, rot), faces, c)

    def cyl(self, x, y, z, r, h, c, axis="y", n=12, top=None, rot=(0, 0, 0)):
        t = r if top is None else top
        if min(r, t) < 0 or max(r, t) <= 0 or h <= 0 or n < 3:
            raise ValueError((self.name, r, h, t, n))
        circles = [(cos(tau * i / n), sin(tau * i / n)) for i in range(n)]
        vertices = []
        rings = []
        faces = []
        for radius, level in [(r, -h / 2), (t, h / 2)]:
            offset = len(vertices)
            if radius:
                vertices.extend(_axis(radius * u, level, radius * v, axis) for u, v in circles)
                ring = [offset + i for i in range(n)]
                faces.append(tuple(ring if not offset else reversed(ring)))
            else:
                vertices.append(_axis(0, level, 0, axis))
                ring = [offset] * n
            rings.append(ring)
        a, b = rings
        for i in range(n):
            j = (i + 1) % n
            faces.append(tuple(dict.fromkeys((a[i], b[i], b[j], a[j]))))
        self.mesh(_move(vertices, x, y, z, rot), faces, c)

    def ball(self, x, y, z, rx, ry, rz, c, n=12, rings=6, rot=(0, 0, 0)):
        if min(rx, ry, rz) <= 0 or n < 3 or rings < 2:
            raise ValueError((self.name, rx, ry, rz, n, rings))
        vertices = []
        for j in range(1, rings):
            a = pi * j / rings
            vertices.extend(
                (rx * sin(a) * cos(tau * i / n), -ry * cos(a), rz * sin(a) * sin(tau * i / n))
                for i in range(n)
            )
        bottom = len(vertices)
        vertices.extend([(0, -ry, 0), (0, ry, 0)])
        faces = _sweep(n, rings - 1)
        for i in range(n):
            j = (i + 1) % n
            faces.extend([(bottom, i, j), (bottom + 1, bottom - n + j, bottom - n + i)])
        self.mesh(_move(vertices, x, y, z, rot), faces, c)

    def beam(self, a, b, r, c, n=8):
        axis = _unit([v - u for u, v in zip(a, b)])
        u = _unit(_cross(axis, (1, 0, 0) if abs(axis[0]) < 0.9 else (0, 0, 1)))
        v = _cross(u, axis)
        vertices = [
            tuple(p[k] + r * (u[k] * cos(tau * i / n) + v[k] * sin(tau * i / n)) for k in range(3))
            for p in [a, b]
            for i in range(n)
        ]
        faces = _sweep(n, 2) + [tuple(range(n)), tuple(reversed(range(n, 2 * n)))]
        self.mesh(vertices, faces, c)

    def torus(self, x, y, z, major, minor, c, axis="y", n=16, sides=6):
        vertices = []
        for j in range(sides):
            a = tau * j / sides
            radius = major + minor * cos(a)
            vertices.extend(
                _axis(radius * cos(tau * i / n), minor * sin(a), radius * sin(tau * i / n), axis)
                for i in range(n)
            )
        self.mesh(_move(vertices, x, y, z, (0, 0, 0)), _sweep(n, sides, True), c)


def collect(group):
    import importlib

    models = {}

    def model(name, *args, **kwargs):
        if name in models:
            raise ValueError("duplicate id: " + name)
        key = name if group == "basic" else group + "_" + name
        models[name] = Model(key, *args, **kwargs)
        return models[name]

    importlib.import_module(group).build(model)
    return list(models.values())
