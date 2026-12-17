"""Chinese courtyards, timber framing and swept roofs for period sets."""

from itertools import pairwise
from math import cos, pi, sin, tau

RED, TIMBER, OAK, GOLD = 0x9B3930, 0x613A2C, 0xAF6E3E, 0xDBA24A
JADE, TILE, RIDGE, DARK = 0x38736B, 0x435565, 0x677986, 0x313D44
STONE, ASH, PLASTER, PAPER = 0xBDB5A3, 0x858785, 0xEBDFBF, 0xF7D994
SIDES = (-1, 1)


def _roof(m, x, y, z, w, d, height, *, ridge=None, sides=4, color=TILE):
    """Sweep a tiled hip roof from the ridge to a lifted polygonal eave."""
    if ridge is None:
        ridge = max(0, (w - 0.79 * d) / 2) if sides == 4 else 0
    if sides == 4:
        corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
    else:
        corners = [(cos(tau * i / sides), sin(tau * i / sides)) for i in range(sides)]

    def point(i, u, t):
        a, b = corners[i], corners[(i + 1) % sides]
        px, pz = (p + (q - p) * u for p, q in zip(a, b))
        lift = abs(2 * u - 1) ** 3 * t**3
        return (
            x + px * (ridge * (1 - t) + w / 2 * t),
            y + height * ((1 - t) * (0.97 - 0.59 * t) + 0.22 * lift + 0.03),
            z + pz * d / 2 * t,
        )

    thickness = min(0.19, height * 0.14)
    divisions = 6 if sides == 4 else 4
    rings = (0, 0.32, 0.61, 0.84, 1)
    edge = [(i, k / divisions) for i in range(sides) for k in range(divisions)]
    n = len(edge)
    verts, faces = [], []
    indices = {}

    def index(p):
        key = tuple(round(c, 8) for c in p)
        if key not in indices:
            indices[key] = len(verts)
            verts.append(p)
        return indices[key]

    top = []
    for layer in range(2):
        grid = [
            [index((a, b - layer * thickness, c)) for a, b, c in (point(i, u, t) for i, u in edge)]
            for t in rings
        ]
        for inner, outer in pairwise(grid):
            for i in range(n):
                j = (i + 1) % n
                a, b, c, e = inner[i], inner[j], outer[j], outer[i]
                if a != b:
                    faces.append((a, b, c) if not layer else (c, b, a))
                faces.append((a, c, e) if not layer else (e, c, a))
        if layer:
            for i in range(n):
                j = (i + 1) % n
                faces.append((top[i], top[j], grid[-1][j], grid[-1][i]))
        else:
            top = grid[-1]
    m.mesh(verts, faces, color)

    # Corner ribs follow the same sampled curves as the roof surface.
    cap = GOLD if color == GOLD else RIDGE
    for i in range(sides):
        for a, b in pairwise(rings):
            m.beam(point(i, 0, a), point(i, 0, b), thickness * 0.61, cap, n=6)
        tip = point(i, 0, 1)
        m.beam(
            tip,
            (x + (tip[0] - x) * 1.04, tip[1] + thickness * 1.72, z + (tip[2] - z) * 1.04),
            thickness * 0.61,
            cap,
            n=6,
        )
    if ridge:
        m.box(x, y + height, z, ridge * 2 + 0.44, thickness * 1.54, thickness * 1.76, cap)
        for side in SIDES:
            m.cyl(
                x + side * ridge,
                y + height + thickness,
                z,
                thickness,
                thickness * 2,
                cap,
                top=thickness * 0.6,
            )
    else:
        m.cyl(x, y + height + 0.08, z, 0.21, 0.38, GOLD, top=0.08)
        m.ball(x, y + height + 0.29, z, 0.13, 0.16, 0.13, GOLD, n=8, rings=4)


def _post(m, x, y, z, h, c=RED, r=0.14):
    m.cyl(x, y + h / 2, z, r, h, c, n=10)
    m.cyl(x, y + 0.13, z, r * 1.56, 0.26, STONE, top=r * 1.34, n=8)
    m.box(x, y + h - 0.3, z, r * 3, 0.17, r * 3, OAK)
    m.box(x, y + h - 0.13, z, r * 4.4, 0.18, r * 2.58, JADE)


def _lantern(m, x, y, z):
    m.cyl(x, y - 0.16, z, 0.026, 0.32, TIMBER)
    m.ball(x, y - 0.49, z, 0.22, 0.32, 0.22, RED, n=10)
    for h in (0.21, 0.77):
        m.cyl(x, y - h, z, 0.142, 0.066, GOLD)
    m.cyl(x, y - 0.9, z, 0.04, 0.24, RED, top=0.015)


def _rail(m, x, y, z, w, c=RED):
    for h in (0.21, 0.87):
        m.box(x, y + h, z, w, 0.099, 0.11, c)
    steps = max(1, round(w / 0.58))
    for i in range(steps + 1):
        m.box(x + w * (i / steps - 0.5), y + 0.45, z, 0.108, 0.9, 0.108, c)


def _steps(m, x, z, width, count=3):
    for i in range(count):
        h = 0.16 * (count - i)
        m.box(x, h / 2, z + 0.32 * i + 0.16, width, h, 0.32, STONE)


def _frame(m, x, y, z, w, d, h, bays, wood=RED):
    for side in SIDES:
        for i in range(bays + 1):
            _post(m, x + w * (i / bays - 0.5), y, z + side * d / 2, h, wood)
        m.box(x, y + h - 0.09, z + side * d / 2, w + 0.65, 0.27, 0.25, wood)
        m.box(x + side * w / 2, y + h - 0.08, z, 0.25, 0.27, d + 0.65, wood)


def _hall(
    m,
    w,
    d,
    bays,
    *,
    x=0,
    z=0,
    h=3.2,
    levels=1,
    roof=TILE,
    wood=TIMBER,
    plaster=PLASTER,
    lanterns=False,
    enclosed=True,
):
    """Assemble a raised plinth, equal-width timber bays and recessed lattice doors."""
    m.box(x, 0.24, z, w + 1, 0.48, d + 1, STONE)
    _steps(m, x, z + d / 2 + 0.5, min(w, w / bays + 1))
    for level in range(levels):
        y = 0.48 + level * h
        if level:
            m.box(x, y, z, w + 0.82, 0.21, d + 0.8, wood)
            _rail(m, x, y, z + d / 2 + 0.28, w + 0.6, wood)
        _frame(m, x, y, z, w, d, h, bays, wood)
        if enclosed:
            m.box(x, y + h / 2, z - 0.34, w - 0.17, h, d - 0.91, plaster)
            front = z + d / 2 - 0.78
            width = w / bays
            for i in range(bays):
                dx = x + w * ((i + 0.5) / bays - 0.5)
                m.box(dx, y + h * 0.43, front, width - 0.22, h * 0.86, 0.13, wood)
                m.box(dx, y + h * 0.56, front + 0.08, width - 0.43, h * 0.46, 0.07, PAPER)
                for j in range(5):
                    m.box(
                        dx + (width - 0.43) * (j - 2) / 5,
                        y + h * 0.56,
                        front + 0.12,
                        0.058,
                        h * 0.47,
                        0.07,
                        wood,
                    )
                m.box(dx, y + h * 0.67, front + 0.14, width - 0.34, 0.064, 0.07, wood)
                if i == bays // 2:
                    for side in SIDES:
                        m.box(
                            dx + side * width * 0.22,
                            y + h * 0.16,
                            front + 0.073,
                            width * 0.36,
                            h * 0.24,
                            0.067,
                            OAK,
                        )
        if lanterns:
            for side in SIDES:
                _lantern(m, x + side * w * 0.41, y + h - 0.15, z + d / 2 + 0.13)
    top = 0.48 + h * levels
    m.box(x, top, z, w + 0.78, 0.27, d + 0.68, JADE if wood == RED else OAK)
    _roof(m, x, top + 0.04, z, w + 2.24, d + 2, d * 0.38, color=roof)
    return top


def _pavilion(m, sides, radius, levels=1):
    m.cyl(0, 0.19, 0, radius + 0.6, 0.38, STONE, n=sides, rot=(0, pi / sides, 0))
    for i in range(sides):
        a = tau * (i + 0.5) / sides
        _post(m, radius * cos(a), 0.38, radius * sin(a), 3.18, RED)
        b = a + tau / sides
        for y in (3.34, 3.54):
            m.beam(
                (radius * cos(a), y, radius * sin(a)),
                (radius * cos(b), y, radius * sin(b)),
                0.137,
                JADE if y > 3.4 else RED,
            )
    m.cyl(0, 3.57, 0, radius + 0.42, 0.23, RED, n=sides, rot=(0, pi / sides, 0))
    for i in range(levels):
        r = radius + 1 - 0.76 * i
        if i:
            m.cyl(0, 4.46, 0, r * 0.72, 1.8, RED, n=sides)
        _roof(m, 0, 3.64 + i * 1.66, 0, 2 * r, 2 * r, 2.03, ridge=0, sides=sides)


def _bridge(m, length, wide, rise):
    previous = None
    for i in range(17):
        x = (i - 8) * length / 17
        y = rise * (1 - (x * 2 / length) ** 2)
        m.box(x, 0.22 + y, 0, length / 17, 0.44, wide, STONE)
        for side in SIDES:
            z = side * (wide / 2 - 0.09)
            m.box(x, 0.88 + y, z, 0.15, 1, 0.15, ASH)
            m.ball(x, 1.39 + y, z, 0.11, 0.11, 0.11, STONE, n=6, rings=3)
            if previous is not None:
                px, py = previous
                m.beam((px, 1.19 + py, z), (x, 1.19 + y, z), 0.065, ASH)
        previous = x, y
    for side in SIDES:
        m.box(side * length * 0.46, 0.13, 0, length * 0.08, 0.26, wide + 0.22, ASH)


def _fortress(m, w, d, h, opening=False):
    gap = 4 if opening else 0
    for side in SIDES:
        m.box(side * (w + gap) / 4, h / 2, 0, (w - gap) / 2, h, d, ASH)
        m.box(0, h + 0.34, side * (d / 2 - 0.22), w, 0.68, 0.44, STONE)
        n = round(w / 1.5)
        for i in range(n):
            m.box(w * ((i + 0.5) / n - 0.5), h + 0.99, side * (d / 2 - 0.22), 0.82, 0.65, 0.44, ASH)
    if gap:
        m.box(0, h - 0.85, 0, gap, 1.7, d, ASH)
        for side in SIDES:
            m.box(side * 2.18, (h - 1.7) / 2, 0, 0.38, h - 1.7, d + 0.26, STONE)
        m.box(0, h - 1.52, 0, 4.82, 0.38, d + 0.26, STONE)
    m.box(0, h, 0, w + 0.14, 0.22, d + 0.28, DARK)


def build(model):
    m = model("square_pavilion", "四角凉亭", "Square pavilion", "园林 亭子 garden shelter", supports=[0.48])
    _hall(m, 3.4, 3.4, 1, wood=RED, enclosed=False)
    _rail(m, 0, 0.48, -1.7, 3.4)

    m = model(
        "hexagonal", "六角水榭", "Hexagonal waterside pavilion", "园林 水亭 pavilion", supports=[0.38]
    )
    _pavilion(m, 6, 2.16)
    for side in SIDES:
        _lantern(m, side * 1.92, 3.39, 1.39)

    m = model(
        "octagonal",
        "重檐八角亭",
        "Double-eaved octagonal pavilion",
        "花园 亭阁 garden gazebo",
        supports=[0.38],
    )
    _pavilion(m, 8, 2.82, 2)

    m = model("gallery", "园林长廊", "Covered garden walk", "回廊 廊柱 walkway corridor", supports=[0.48])
    _hall(m, 14, 2.4, 6, enclosed=False, wood=RED)
    _rail(m, 0, 0.48, -1.2, 14)

    m = model("stone_bridge", "石拱桥", "Arched stone footbridge", "园林 石桥 bridge")
    _bridge(m, 9, 2.44, 1.23)

    m = model("covered_bridge", "风雨廊桥", "Covered timber bridge", "水乡 古桥 bridge crossing")
    _bridge(m, 13, 3.4, 0.28)
    _frame(m, 0, 0.45, 0, 11.8, 3.1, 3.33, 6, TIMBER)
    _roof(m, 0, 3.78, 0, 14, 4.85, 1.53)
    _roof(m, 0, 4.91, 0, 5.1, 4, 1.56)

    m = model("moon_gate", "月洞门", "Moon gate", "圆门 花园 院墙 garden gate")
    # Four quadrants of wall around a circular opening, with a dressed stone rim.
    for i in range(32):
        a, b = i * tau / 32, (i + 1) * tau / 32

        def ring(t, radius):
            return radius * cos(t), 1.43 + radius * sin(t)

        def outer(t):
            return ring(t, 1.43 / max(abs(cos(t)), abs(sin(t))))

        quad = ring(a, 1.36), outer(a), outer(b), ring(b, 1.36)
        m.mesh(
            [(x, y, z) for z in (-0.14, 0.14) for x, y in quad],
            [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)],
            PLASTER,
        )
    m.torus(0, 1.43, 0, 1.36, 0.113, ASH, axis="z", n=32)
    for side in SIDES:
        m.box(side * 2.03, 1.43, 0, 1.2, 2.86, 0.28, PLASTER)
    _roof(m, 0, 2.87, 0, 5.5, 0.78, 0.42)

    m = model("garden_wall", "漏窗粉墙", "Garden wall with fretwork", "花窗 白墙 garden lattice")
    for side in SIDES:
        m.box(side * 1.62, 1.36, 0, 1.76, 2.72, 0.27, PLASTER)
    m.box(0, 0.43, 0, 1.48, 0.86, 0.27, PLASTER)
    m.box(0, 2.48, 0, 1.48, 0.48, 0.27, PLASTER)
    for i in range(-3, 4):
        m.box(i * 0.22, 1.55, 0, 0.07, 1.39, 0.13, ASH)
        m.box(0, 1.55 + i * 0.2, 0, 1.5, 0.07, 0.14, ASH)
    m.box(0, 0.17, 0, 5.04, 0.34, 0.38, ASH)
    _roof(m, 0, 2.73, 0, 5.26, 0.8, 0.4)

    m = model("spirit_screen", "照壁", "Courtyard screen wall", "影壁 四合院 spirit screen")
    m.box(0, 0.3, 0, 5, 0.6, 1, ASH)
    m.box(0, 1.98, 0, 4.56, 2.76, 0.58, RED)
    m.box(0, 1.98, 0, 3.92, 2.17, 0.63, PLASTER)
    m.box(0, 1.98, 0, 1.39, 1.39, 0.69, GOLD, rot=(0, 0, pi / 4))
    m.cyl(0, 1.98, 0, 0.58, 0.75, JADE, axis="z", n=8)
    _roof(m, 0, 3.36, 0, 5.42, 1.63, 0.79)

    m = model("paifang", "三间牌楼", "Three-bay ceremonial arch", "牌坊 大街 paifang arch")
    for x in (-5.75, -2.55, 2.55, 5.75):
        _post(m, x, 0, 0, 6.16 if abs(x) < 3 else 4.47, RED, 0.24)
        m.box(x, 0.51, 0, 0.87, 1.02, 1.32, ASH)
    for x, w, h in ((-4.15, 3.2, 4.42), (4.15, 3.2, 4.42), (0, 5.1, 6.1)):
        for y in (h - 0.15, h - 1.29):
            m.box(x, y, 0, w + 0.84, 0.28, 0.47, RED)
        m.box(x, h - 0.72, 0, w, 0.91, 0.3, JADE)
        m.box(x, h - 0.72, 0, w * 0.53, 0.69, 0.41, GOLD)
        m.box(x, h - 0.72, 0, w * 0.48, 0.54, 0.45, DARK)
        _roof(m, x, h, 0, w + 1.61, 2.54, 1.14, color=GOLD)

    m = model("gatehouse", "朱漆宅门", "Vermilion courtyard gate", "府门 门楼 residence gate")
    _hall(m, 4.75, 2.5, 1, wood=RED, lanterns=True, enclosed=False)
    for side in SIDES:
        m.box(side * 1.12, 1.93, 0, 2.21, 2.9, 0.24, RED)
        m.cyl(side * 0.27, 1.94, 0.15, 0.077, 0.12, GOLD, axis="z")
        m.torus(side * 0.27, 1.79, 0.19, 0.15, 0.03, GOLD, axis="z")
        for i in range(4):
            for j in range(5):
                m.cyl(side * (0.27 + i * 0.51), 0.78 + j * 0.56, 0.131, 0.056, 0.05, GOLD, axis="z", n=8)

    m = model("courtyard", "四合院", "Courtyard compound", "院落 住宅 siheyuan compound")
    _hall(m, 13, 4, 5, z=-5)
    for side in SIDES:
        _hall(m, 3.8, 5.6, 1, x=side * 5.3, z=1.8)
        m.box(side * 7.1, 1.25, 5.79, 0.3, 2.5, 2.1, PLASTER)
        m.box(side * 4.41, 1.25, 6.84, 5.82, 2.5, 0.36, PLASTER)
        _roof(m, side * 4.41, 2.5, 6.84, 6.06, 0.93, 0.4)
    _frame(m, 0, 0, 6.84, 3, 1.06, 3.15, 1)
    _roof(m, 0, 3.14, 6.84, 4.45, 2.2, 0.94)

    m = model("residence", "三间正房", "Three-bay residence", "古宅 厢房 courtyard house")
    _hall(m, 9, 5, 3, lanterns=True)

    m = model("teahouse", "临街茶楼", "Open-front teahouse", "茶馆 酒楼 tea house")
    _hall(m, 9.6, 5, 3, levels=2, enclosed=False, lanterns=True)
    m.box(0, 3.64, -2.46, 9.4, 6.36, 0.17, PLASTER)
    for side in SIDES:
        _rail(m, side * 3.2, 0.48, 2.5, 3.2, TIMBER)

    m = model("inn", "古镇客栈", "Roadside inn", "旅店 商铺 lodging inn")
    _hall(m, 12.4, 6.1, 5, levels=2, lanterns=True)
    _roof(m, 0, 3.53, 3.42, 13.3, 2.58, 0.78)
    m.box(5.83, 6.17, 3.52, 0.17, 0.18, 3.12, TIMBER)
    m.box(5.83, 5.21, 4.82, 1.01, 1.85, 0.15, RED)
    m.box(5.83, 5.21, 4.91, 0.79, 1.65, 0.06, GOLD)

    m = model("shop", "布幌商铺", "Cloth-awning shop", "古街 店铺 merchant shop")
    _hall(m, 6, 4, 2, enclosed=False)
    m.box(0, 2.03, -0.81, 5.91, 3.12, 2.29, PLASTER)
    m.box(0, 0.97, 1.84, 5.36, 0.98, 0.68, OAK)
    for i in range(6):
        m.box(i - 2.5, 3.23, 2.84, 0.99, 0.09, 1.85, JADE if i % 2 else PAPER, rot=(0.38, 0, 0))

    m = model("stilt_house", "吊脚楼", "Riverside stilt house", "木楼 水乡 stilt dwelling")
    _frame(m, 0, 0, 0, 7.2, 4.6, 5.47, 3, TIMBER)
    m.box(0, 2.3, 0, 8, 0.27, 5.55, OAK)
    m.box(0, 3.92, -0.64, 7, 3, 3.46, OAK)
    for x in (-2.4, 0, 2.4):
        m.box(x, 4, 1.11, 1.63, 1.8, 0.11, TIMBER)
        m.box(x, 4, 1.19, 1.39, 1.53, 0.08, PAPER)
    _rail(m, 0, 2.43, 2.6, 7.55, TIMBER)
    _roof(m, 0, 5.47, 0, 9.6, 6.56, 2)

    m = model("manor", "深宅绣楼", "Manor tower", "宅院 闺阁 mansion tower")
    _hall(m, 6, 5.2, 3, levels=3, wood=RED)
    for y in (3.56, 6.76):
        _roof(m, 0, y, 0, 8.12, 7.12, 1.27)

    m = model("granary", "圆形粮仓", "Round granary", "乡村 谷仓 barn grain")
    m.cyl(0, 0.34, 0, 3.18, 0.68, ASH, n=20)
    m.cyl(0, 2.4, 0, 3, 3.56, OAK, n=20)
    for y in (1, 2.4, 3.9):
        m.cyl(0, y, 0, 3.06, 0.165, TIMBER, n=20)
    m.box(0, 1.71, 3, 1.36, 2.1, 0.23, TIMBER)
    m.cyl(0, 5.28, 0, 3.72, 2.4, GOLD, n=20, top=0.22)
    _steps(m, 0, 3, 1.77, 4)

    m = model("cottage", "茅草屋", "Thatched cottage", "乡村 草屋 hut cottage")
    _hall(m, 5.6, 3.69, 3, roof=OAK)
    _roof(m, 0, 3.85, 0, 7.94, 5.71, 1.63, color=GOLD)

    m = model("magistrate", "县衙大堂", "Magistrate hall", "衙门 官府 yamen court")
    _hall(m, 11.4, 7, 3, h=4.1, wood=RED, enclosed=False)
    m.box(0, 2.52, -3.43, 11.26, 4.08, 0.19, PLASTER)
    m.box(0, 4.06, 3.58, 3.46, 0.88, 0.23, GOLD)
    m.box(0, 4.06, 3.72, 3.27, 0.72, 0.09, DARK)
    for side in SIDES:
        m.box(side * 5.62, 2.49, 0, 0.16, 4, 6.9, RED)

    m = model("palace", "金瓦宫殿", "Golden-roof palace", "皇宫 大殿 imperial palace")
    top = _hall(m, 23, 11, 7, h=5.62, wood=RED, roof=GOLD, lanterns=True)
    m.box(0, top + 1.58, 0, 18.8, 3.25, 8.9, RED)
    m.box(0, top + 3.25, 0, 19.3, 0.39, 9.3, JADE)
    _roof(m, 0, top + 3.39, 0, 22.25, 11.81, 4, color=GOLD)
    for side in SIDES:
        _rail(m, side * 7, 0.48, 5.88, 9.1, STONE)

    m = model("temple", "山寺佛殿", "Mountain temple", "寺庙 庙宇 shrine temple")
    top = _hall(m, 12, 8.9, 5, h=4.4, wood=RED, plaster=GOLD)
    for side in SIDES:
        m.cyl(side * 4.79, top + 1.5, 0, 0.24, 2.9, GOLD, top=0.05)
        _lantern(m, side * 2.4, top - 0.12, 4.61)
    m.box(0, top - 0.63, 4.65, 2.4, 0.96, 0.26, DARK)

    m = model("pagoda", "七层宝塔", "Seven-storey pagoda", "佛塔 古塔 pagoda")
    for i in range(7):
        y, r = i * 3.18, 4.1 - i * 0.36
        m.cyl(0, y + 1.63, 0, r, 3.27, RED if i % 2 else PLASTER, n=8)
        m.cyl(0, y + 0.17, 0, r + 0.24, 0.34, ASH, n=8)
        for k in range(8):
            a = tau * k / 8
            m.cyl(r * cos(a), y + 1.5, r * sin(a), 0.116, 3, TIMBER, n=6)
        _roof(m, 0, y + 2.74, 0, 2 * r + 2, 2 * r + 2, 1.97, sides=8)
    m.cyl(0, 25.5, 0, 0.5, 4, GOLD, top=0.05)
    for i in range(5):
        m.cyl(0, 24.08 + 0.54 * i, 0, 0.92 - i * 0.13, 0.21, GOLD, top=0.69 - i * 0.13)

    m = model("belfry", "古钟楼", "Bell pavilion", "寺院 悬钟 bell tower")
    _hall(m, 4.9, 4.9, 1, h=5, wood=RED, enclosed=False)
    m.cyl(0, 4.97, 0, 0.135, 1.1, TIMBER)
    m.cyl(0, 3.42, 0, 1.22, 2.06, JADE, top=0.91)
    m.cyl(0, 2.42, 0, 1.32, 0.24, GOLD)
    m.ball(0, 4.33, 0, 0.94, 0.49, 0.94, JADE)

    m = model("drum_tower", "鼓楼", "Drum tower", "古城 鼓阁 drum pavilion")
    _hall(m, 6, 5, 2, levels=2, wood=RED, enclosed=False)
    m.box(0, 2.04, 0, 5.83, 3.1, 4.81, PLASTER)
    m.box(0, 4.01, 0, 2.6, 0.68, 1.49, TIMBER)
    m.cyl(0, 5.42, 0, 1.18, 1.76, RED, axis="z", n=20)
    m.cyl(0, 5.42, 0, 1.04, 1.81, PAPER, axis="z", n=20)

    m = model("city_gate", "重楼城门", "Fortified city gate", "城楼 古城 gatehouse")
    _fortress(m, 21, 9, 7, opening=True)
    _frame(m, 0, 7, 0, 13, 5, 4.14, 5)
    m.box(0, 9, 0, 12.71, 4, 4.65, RED)
    _roof(m, 0, 11.1, 0, 16.81, 8.54, 2.71)
    m.box(0, 13.22, 0, 10.4, 3.52, 4.82, PLASTER)
    _roof(m, 0, 14.95, 0, 13.4, 7.05, 2.62)

    m = model(
        "city_wall", "城墙垛口", "Crenellated city wall", "古城 长城 battlements wall", supports=[7.11]
    )
    _fortress(m, 12, 5, 7)
    for y in (1, 3.8, 6.5):
        m.box(0, y, 0, 12.01, 0.2, 5.07, STONE)

    m = model("watchtower", "角楼", "Corner watchtower", "古城 城楼 watchtower")
    _fortress(m, 9, 9, 8)
    _frame(m, 0, 8, 0, 6, 6, 4.17, 2)
    _roof(m, 0, 12.16, 0, 10, 10, 3.44, ridge=0)

    m = model("well", "井亭", "Roofed village well", "古井 水井 courtyard well")
    m.cyl(0, 0.35, 0, 1.11, 0.7, ASH)
    m.cyl(0, 0.71, 0, 1.18, 0.18, STONE)
    m.cyl(0, 0.801, 0, 0.87, 0.012, DARK)
    for side in SIDES:
        _post(m, side * 1.02, 0, 0, 2.88, TIMBER, 0.096)
    m.cyl(0, 1.87, 0, 0.089, 2.64, OAK, axis="x")
    m.cyl(0, 1.87, 0, 0.146, 0.52, GOLD, axis="x")
    m.cyl(0, 1.31, 0.129, 0.024, 1.02, GOLD)
    _roof(m, 0, 2.87, 0, 3.6, 2.44, 0.99)
