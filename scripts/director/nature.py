"""Seeded branching, folded foliage, mineral formations and water features."""

from math import cos, sin, tau
from random import Random

BARK, WOOD, CUT = 0x70513B, 0x916544, 0xD7AB6A
PINE, LEAF, LIME, MOSS = 0x365D47, 0x658645, 0x95A955, 0x547558
GOLD, PINK, RED, WHITE = 0xEBB13B, 0xE58D94, 0xBC5240, 0xF3EAD3
STONE, SHALE, ROCK, SAND = 0x958F85, 0x565D64, 0x767676, 0xD5AE70
WATER, FOAM, DEEP = 0x64A8B2, 0xC0E1D8, 0x417982
TURN = 2.39996


def polar(x, y, z, a, r):
    return x + r * cos(a), y, z + r * sin(a)


def crown(m, p, w, h, c):
    m.ball(*p, w, h, w * 0.88, c, n=8, rings=5, rot=(0.093, p[1], 0.166))


def frond(m, p, a, r, h, w, c):
    """Two creases along a curved leaf give it depth from below."""
    x, y, z = p
    mid = polar(x, y + h * 0.7 + r * 0.26, z, a, r * 0.44)
    tip = polar(x, y + h, z, a, r)
    left = polar(*mid, a + tau / 4, w)
    right = polar(*mid, a - tau / 4, w)
    upper = (mid[0], mid[1] + w * 0.32, mid[2])
    lower = (mid[0], mid[1] - w * 0.28, mid[2])
    m.mesh(
        [p, left, tip, right, upper, lower],
        [(i, (i + 1) % 4, 4) for i in range(4)] + [((i + 1) % 4, i, 5) for i in range(4)],
        c,
    )


def roots(m, r, c=BARK):
    m.cyl(0, 0.283, 0, r * 1.39, 0.56, c, n=8, top=r * 0.86)
    for i in range(6):
        m.beam((0, 0.418, 0), polar(0, r * 0.311, 0, TURN * i, r * (1.9 + i * 0.19)), r * 0.318, c, n=6)


def canopy(model):
    rng = Random(136)
    m = model("oak", "大橡树", "Old oak", "乔木 阔叶 大树 tree forest")
    roots(m, 0.475)
    m.beam((0, 0.23, 0), (0.18, 2.796, -0.16), 0.395, BARK)
    for i in range(15):
        a = TURN * i
        y = 2.832 + i * 0.187
        r = rng.uniform(1.8, 2.7) * (1 - i / 19)
        tip = polar(0.18, y, -0.16, a, r)
        fork = polar(0.18, 1.968 + i * 0.069, -0.16, a, r * 0.61)
        m.beam((0.18, 1.623 + i * 0.054, -0.16), fork, 0.161, BARK)
        m.beam(fork, tip, 0.12, BARK)
        crown(m, tip, rng.uniform(1.23, 1.697), 1.247, [LEAF, MOSS, LIME, LEAF][i % 4])

    m = model("birch", "白桦树", "Silver birch", "白杨 乔木 tree woodland")
    for j in range(3):
        a = j * tau / 3
        h = 5.92 - j * 0.638
        tip = polar(0, h, 0, a, 0.849)
        m.beam((0, 0, 0), tip, 0.102, WHITE)
        for i in range(10):
            y = 0.36 + i * 0.414
            p = polar(0, y, 0, a, 0.849 * y / h)
            m.cyl(*p, 0.111, 0.054 + (0.061 if i % 3 else 0), BARK, n=8)
        for i in range(6):
            y = h * (0.511 + i * 0.09)
            p = polar(0, y, 0, a, 0.849 * y / h)
            end = polar(*p, TURN * i, 0.693 - i * 0.087)
            q = (end[0], y + 0.508, end[2])
            m.beam(p, q, 0.043, WHITE, n=6)
            crown(m, q, 0.812, 1, [LIME, LEAF, 0xB4BB61][i % 3])

    m = model("cherry", "樱花树", "Cherry blossom tree", "春天 樱树 sakura pink")
    roots(m, 0.268)
    m.beam((0, 0.172, 0), (-0.454, 1.906, 0.218), 0.221, BARK)
    for i in range(9):
        a = i * TURN
        fork = polar(-0.454, 1.882 + i * 0.139, 0.218, a, 1.037)
        p = polar(*fork, a + 0.36, 1.003)
        q = (p[0], p[1] + 0.437, p[2])
        m.beam((-0.452, 1.711, 0.218), fork, 0.122, BARK)
        m.beam(fork, q, 0.074, BARK)
        for point in [fork, q]:
            crown(m, point, 1.113, 0.786, [PINK, 0xF6C6BC, 0xD87688][i % 3])
    crown(m, (-0.371, 3.405, 0.111), 1.306, 0.887, 0xF2A8AD)

    m = model("willow", "垂柳", "Weeping willow", "柳树 河边 tree waterside")
    roots(m, 0.363)
    m.cyl(0, 1.689, 0, 0.32, 3.315, BARK, top=0.167)
    for i in range(9):
        a = i * TURN
        y = 3.372 + rng.random()
        p = polar(0, y, 0, a, 1.782)
        m.beam((0, 2.472, 0), p, 0.129, BARK)
        crown(m, p, 1.218, 0.746, MOSS)
        for j in range(5):
            q = polar(*p, a - 1.5 + j * 0.73, 0.766)
            h = rng.uniform(1.571, 3.064)
            m.cyl(q[0], y - h / 2, q[2], 0.043, h, [LIME, LEAF, MOSS][j % 3], top=0.21, n=5)
    crown(m, (0, 4.181, 0), 1.797, 0.974, LEAF)

    for winter in [False, True]:
        if winter:
            m = model("bare_tree", "枯树", "Leafless tree", "冬季 树枝 枯木 winter deadwood")
        else:
            m = model("maple", "秋枫", "Autumn maple", "红枫 秋天 红叶 tree fall")
        roots(m, 0.228)
        m.cyl(0, 1.778, 0, 0.209, 3.479, WOOD, top=0.068, n=8)
        for i in range(10):
            y = 1.288 + i * 0.218
            a = i * TURN
            p = polar(0, y + 0.469, 0, a, 1.521 - 0.098 * i)
            m.beam((0, y, 0), p, 0.092, WOOD, n=6)
            for s in [-1, 1]:
                q = polar(p[0], p[1] + rng.uniform(0.451, 1.028), p[2], a + s * 1.052, 0.621)
                m.beam(p, q, 0.048, WOOD, n=6)
                if winter:
                    for t in [-1, 1]:
                        m.beam(q, polar(q[0], q[1] + 0.474, q[2], a + t, 0.29), 0.019, WOOD, n=5)
                else:
                    crown(m, q, 0.916, 0.794, [RED, 0xDA6630, 0xE88735, GOLD][(i + s) % 4])


def groves(model):
    m = model("fir", "山地冷杉", "Mountain fir", "森林 松树 evergreen pine")
    m.cyl(0, 1.682, 0, 0.196, 3.364, BARK, top=0.117)
    for i in range(6):
        r = 1.651 - i * 0.187
        y = 0.894 + i * 0.777
        m.cyl(0, y + 0.901, 0, r, 1.802, [PINE, MOSS][i % 2], top=0, n=11, rot=(0, i * 0.37, 0))
        for j in range(7):
            p = polar(0, y + 0.326, 0, j * tau / 7 + 0.37 * i, r * 0.661)
            m.cyl(*p, r * 0.397, 1.011, PINE if j % 2 else MOSS, n=6, top=0)

    m = model("pine", "迎客松", "Windswept pine", "松树 山崖 bonsai cliff")
    roots(m, 0.301)
    path = [
        (0, 0.219, 0),
        (-0.868, 1.26, 0.184),
        (-0.474, 2.509, 0),
        (0.81, 3.061, 0.348),
        (1.617, 4.154, 0),
    ]
    for i in range(4):
        p, q = path[i : i + 2]
        m.beam(p, q, 0.238 - i * 0.042, BARK)
        for j in range(3):
            end = polar(q[0] + i * 0.239, q[1] + 0.231, q[2], j * tau / 3, 1.611 - 0.238 * i)
            m.beam(q, end, 0.086, BARK)
            crown(m, end, 1.308, 0.471, PINE if j % 2 else MOSS)

    m = model("cypress", "意大利柏树", "Italian cypress", "常青树 柏树 绿化 evergreen")
    m.cyl(0, 2.47, 0, 0.15, 4.94, BARK, top=0.078)
    m.ball(0, 3.627, 0, 0.864, 3.159, 0.864, PINE, n=10, rings=9)
    for i in range(16):
        p = polar(0, 1.854 + i * 0.258, 0, i * TURN, 0.592)
        m.ball(*p, 0.367, 1.089, 0.344, MOSS if i % 3 else PINE, n=7, rings=5)

    m = model("palm", "椰树", "Coconut palm", "棕榈 沙滩 海岛 tropical tree")
    for i in range(15):
        m.cyl(
            0.0039 * i * i,
            0.191 + i * 0.336,
            0,
            0.218 - i * 0.004,
            0.41,
            WOOD if i % 3 else BARK,
            top=0.184 - i * 0.004,
            n=9,
            rot=(0, 0, -0.019 * i),
        )
    top = (0.781, 5.106, 0)
    for i in range(17):
        a = i * TURN
        frond(m, top, a, 2.598 - 0.069 * i, -1.416 + i * 0.189, 0.437, [PINE, LEAF, LIME][i // 6])
        if i < 5:
            m.ball(*polar(0.781, 4.965, 0, a, 0.231), 0.159, 0.225, 0.159, BARK, n=8, rings=5)

    m = model("bamboo", "竹丛", "Bamboo grove", "竹林 青竹 bamboo forest")
    for i in range(7):
        a = i * TURN
        x, y, z = polar(0, 0, 0, a, 0.109 * i)
        for j in range(7 + i % 3):
            p = polar(x, j * 0.571, z, a, 0.034 * j)
            q = polar(x, (j + 1) * 0.571, z, a, 0.034 * (j + 1))
            m.beam(p, q, 0.073, MOSS, n=5)
            m.cyl(*q, 0.084, 0.053, LIME, n=5)
            if j >= 4:
                for t in range(4):
                    frond(m, q, a + t * 0.679, 0.689, 0.26 - t * 0.076, 0.108, LEAF if t % 2 else LIME)

    m = model("stump", "树桩", "Tree stump", "伐木 木墩 forest seat", supports=[0.694])
    roots(m, 0.416)
    m.cyl(0, 0.374, 0, 0.501, 0.621, BARK, top=0.421, n=12)
    for i in range(5):
        m.cyl(0, 0.688 + i * 0.001, 0, 0.39 - i * 0.078, 0.004, CUT if i % 2 == 0 else WOOD, n=14)
    m.beam((0.254, 0.313, 0), (0.689, 0.557, 0), 0.143, BARK)

    m = model("fallen_log", "倒木", "Fallen log", "木头 原木 圆木 timber")
    m.cyl(0, 0.308, 0, 0.308, 3.421, BARK, axis="x", top=0.249)
    for s in [-1, 1]:
        for i in range(4):
            m.cyl(
                s * (1.714 + i * 0.004),
                0.308,
                0,
                0.219 - i * 0.052,
                0.009,
                WOOD if i % 2 else CUT,
                axis="x",
            )
        m.beam((s * 0.714, 0.391, 0), (s * 0.943, 0.72, 0.264 * s), 0.091, BARK)


def undergrowth(model):
    rng = Random(322)
    m = model("hedge", "修剪绿篱", "Garden hedge", "灌木 围栏 garden bush")
    m.box(0, 0.61, 0, 2.477, 1.147, 0.778, MOSS, bevel=0.153)
    for i in range(14):
        x = (i - 6.5) * 0.176
        crown(m, (x, 1.061, rng.uniform(-0.117, 0.117)), 0.347, 0.219, [LEAF, MOSS][i % 2])
        crown(m, (x, rng.uniform(0.196, 0.914), (-1) ** i * 0.292), 0.277, 0.342, LEAF)

    m = model("azalea", "杜鹃花丛", "Azalea shrub", "花灌木 花园 flowers bush")
    for i in range(11):
        p = polar(0, 0.55 - i * 0.031, 0, i * TURN, 0.061 * i)
        crown(m, p, 0.386, 0.382, LEAF if i % 2 else MOSS)
        for j in range(3):
            q = polar(p[0], p[1] + 0.267, p[2], i * TURN + j * 0.716 - 0.714, 0.195)
            m.ball(*q, 0.104, 0.102, 0.11, PINK if j % 2 else RED, n=6, rings=4)

    m = model("fern", "蕨丛", "Woodland fern", "蕨类 林地 草地 grass")
    for i in range(9):
        a = i * TURN
        path = [polar(0, 0.426 * sin(j * 0.381), 0, a, j * 0.11) for j in range(8)]
        for j in range(7):
            m.beam(path[j], path[j + 1], 0.011, MOSS, n=4)
            if j:
                for s in [-1, 1]:
                    frond(
                        m, path[j], a + s * 0.897, 0.254 - j * 0.022, 0.041, 0.043, LEAF if j % 2 else LIME
                    )

    m = model("meadow", "草丛", "Meadow grass", "草地 杂草 灌丛 grass field")
    for i in range(67):
        p = polar(0, 0, 0, i * TURN, rng.uniform(0.056, 0.787))
        frond(m, p, i * TURN, 0.161, rng.uniform(0.174, 0.561), 0.039, [LIME, LEAF, MOSS][i % 3])

    m = model("cattails", "香蒲", "Pond cattails", "芦苇 水草 池塘 reeds")
    for i in range(11):
        p = polar(0, 0, 0, i * TURN, 0.042 * i)
        h = rng.uniform(0.798, 1.439)
        m.cyl(p[0], h / 2, p[2], 0.012, h, LEAF, n=6)
        m.ball(p[0], h, p[2], 0.039, 0.193, 0.039, BARK, n=7, rings=6)
        for j in range(5):
            frond(m, p, i * TURN + j * 1.079, 0.376, h * 0.71, 0.042, MOSS if j % 2 else LIME)

    m = model("aloe", "芦荟", "Aloe rosette", "龙舌兰 多肉 succulent plant")
    for i in range(24):
        frond(
            m,
            (0, 0, 0),
            TURN * i,
            0.678 - 0.026 * i,
            0.112 + 0.028 * i,
            0.12 - 0.002 * i,
            [MOSS, 0x74A787, PINE][i % 3],
        )

    m = model("cactus", "柱状仙人掌", "Saguaro cactus", "沙漠 仙人掌 desert")
    for x, h in [(0, 2.746), (-0.646, 1.897), (0.612, 2.33)]:
        base = 0.86 if x < 0 else 1.294 if x > 0 else 0
        if x:
            m.beam((0, base, 0), (x, base, 0), 0.16, MOSS)
            m.ball(x, base, 0, 0.16, 0.16, 0.16, MOSS)
        m.cyl(x, (h + base) / 2, 0, 0.16, h - base, MOSS, n=10)
        m.ball(x, h, 0, 0.16, 0.199, 0.16, MOSS, n=10)
        for j in range(8):
            p = polar(x, (h + base) / 2, 0, j * tau / 8, 0.151)
            m.cyl(*p, 0.019, h - base, LEAF, n=5)
        m.ball(x, h + 0.212, 0, 0.083, 0.067, 0.087, RED, n=7, rings=4)

    m = model("toadstools", "蘑菇群", "Forest mushrooms", "菌菇 森林 mushroom")
    for i in range(6):
        x, _, z = polar(0, 0, 0, TURN * i, 0.068 * i)
        h = 0.336 - i * 0.038
        m.cyl(x, h / 2, z, 0.07, h, WHITE, top=0.043, n=8)
        m.ball(x, h, z, h * 0.692, h * 0.331, h * 0.692, RED if i % 2 else WOOD, n=10)
        for j in range(6):
            p = polar(x, h * 1.267, z, TURN * j, h * 0.391)
            m.ball(*p, h * 0.088, h * 0.062, h * 0.088, WHITE, n=5, rings=3)


def flowers(model):
    m = model("daisies", "雏菊丛", "Wild daisies", "鲜花 野花 wildflower meadow")
    for i in range(13):
        x, _, z = polar(0, 0, 0, i * TURN, 0.031 * i)
        h = 0.226 + 0.158 * (i % 4) / 3
        m.cyl(x, h / 2, z, 0.006, h, LEAF, n=5)
        frond(m, (x, h * 0.26, z), i * TURN, 0.112, 0.07, 0.031, LIME)
        for j in range(8):
            a = j * tau / 8
            frond(m, (x, h, z), a, 0.082, 0.021, 0.024, WHITE)
        m.ball(x, h + 0.014, z, 0.03, 0.025, 0.031, GOLD, n=7, rings=4)

    m = model("sunflower", "向日葵", "Sunflower", "太阳花 田野 花 flower")
    m.cyl(0, 0.788, 0, 0.032, 1.576, MOSS, top=0.022)
    for i in range(6):
        frond(m, (0, 0.248 + i * 0.179, 0), i * TURN, 0.447, -0.077, 0.164, LEAF)
    m.ball(0, 1.554, 0.068, 0.211, 0.211, 0.061, BARK, n=20)
    for i in range(21):
        a = i * tau / 21
        m.ball(
            0.229 * cos(a),
            1.554 + 0.229 * sin(a),
            0.042,
            0.148,
            0.067,
            0.041,
            GOLD if i % 2 else 0xF8CF53,
            n=8,
            rings=4,
            rot=(0, 0, a),
        )

    m = model("lotus", "荷花", "Lotus blossom", "荷叶 莲花 池塘 water lily")
    for i in range(5):
        p = polar(0, 0.021 + i * 0.009, 0, i * TURN, 0.37)
        m.ball(*p, 0.281, 0.023, 0.249, MOSS if i % 2 else LEAF, n=14, rings=4)
        m.beam((0, 0, 0), p, 0.011, LEAF)
    m.cyl(0, 0.123, 0, 0.014, 0.246, LEAF)
    for i in range(20):
        frond(
            m,
            (0, 0.217, 0),
            i * TURN,
            0.229 - 0.009 * i,
            0.05 + 0.009 * i,
            0.077,
            PINK if i % 2 else 0xF6D4D4,
        )
    m.cyl(0, 0.293, 0, 0.034, 0.116, GOLD, top=0.061)


def rock(m, x, y, z, w, h, d, c, seed):
    rng = Random(seed)
    vertices = []
    angles = [i * tau / 8 + rng.uniform(-0.136, 0.136) for i in range(8)]
    for j, (r, level) in enumerate([(0.859, 0), (1, 0.412), (0.691, 1)]):
        for a in angles:
            t = r * rng.uniform(0.879, 1.098)
            dy = level if j == 0 else level + rng.uniform(-0.126, 0.126)
            vertices.append((x + w * (cos(a) * t + j * 0.059), y + h * dy, z + d * sin(a) * t))
    vertices.extend([(x, y, z), (x + w * 0.15, y + h, z)])
    faces = []
    for i in range(8):
        a, b = i, (i + 1) % 8
        faces.extend([(24, a, b), (25, b + 16, a + 16)])
        for k in [0, 8]:
            faces.extend([(a + k, a + k + 8, b + k), (b + k, a + k + 8, b + k + 8)])
    m.mesh(vertices, faces, c)


def drift(m, x, z, w, h, d, c):
    verts, faces = [], []
    for j in range(4):
        a = j * tau / 16
        for i in range(16):
            t = i * tau / 16
            verts.append((x + w * (cos(a) * cos(t) + 0.28 * sin(a)), h * sin(a), z + d * cos(a) * sin(t)))
    verts.append((x + 0.28 * w, h, z))
    faces.append(tuple(range(16)))
    for i in range(16):
        k = (i + 1) % 16
        for j in [0, 16, 32]:
            faces.append((i + j, i + j + 16, k + j + 16, k + j))
        faces.append((i + 48, 64, k + 48))
    m.mesh(verts, faces, c)


def terrain(model):
    rng = Random(853)
    m = model("boulder", "巨石", "Granite boulder", "石头 岩石 granite rock")
    rock(m, 0, 0, 0, 1.236, 1.562, 0.984, STONE, 1)
    for i in range(4):
        rock(m, *polar(0, 0, 0, i * 0.814, 0.933), 0.426, 0.646 - i * 0.133, 0.43, ROCK, i)

    m = model("pebbles", "河滩卵石", "River pebbles", "碎石 小石头 gravel rocks")
    for i in range(28):
        p = polar(0, 0.046, 0, i * TURN, 0.139 * i**0.5)
        m.ball(
            *p,
            rng.uniform(0.078, 0.181),
            rng.uniform(0.047, 0.117),
            0.114,
            [ROCK, SAND, SHALE, STONE][i % 4],
            n=8,
            rings=4,
            rot=(0, i * TURN, 0),
        )

    m = model(
        "stepping_stones", "汀步石", "Stepping stones", "小径 石板 花园 garden path", supports=[0.134]
    )
    for i in range(6):
        m.cyl(
            (i % 2 - 0.5) * 0.305,
            0.067,
            (i - 2.5) * 0.533,
            0.299,
            0.134,
            STONE if i % 2 else ROCK,
            n=7,
            top=0.277,
            rot=(0, i, 0),
        )

    m = model("basalt", "玄武岩柱", "Basalt columns", "石柱 悬崖 cliff rock")
    for i in range(21):
        p = polar(0, 0, 0, i * TURN, i**0.5 * 0.642)
        h = 4.144 - i * 0.152 + rng.uniform(-0.37, 0.37)
        m.cyl(p[0], h / 2, p[2], 0.679, h, [ROCK, SHALE, 0x63656B][i % 3], n=6, top=0.61)

    m = model("peak", "雪山", "Snow peak", "高山 山峰 mountain snow")
    for i in range(8):
        p = polar(0, 0, 0, i * TURN, 0.942 * i)
        h = 11.64 - i * 1.088
        m.cyl(
            p[0],
            h * 0.389,
            p[2],
            h * 0.612,
            h * 0.778,
            ROCK if i % 2 else SHALE,
            top=h * 0.154,
            n=7,
            rot=(0, i, 0),
        )
        m.cyl(p[0], h * 0.875, p[2], h * 0.174, h * 0.25, WHITE, top=0, n=7, rot=(0, i, 0))

    m = model("dune", "沙丘", "Sand dune", "沙漠 沙地 desert sand")
    for i in range(5):
        drift(
            m, i * 0.978, i * 1.308, 5.587 - i * 0.38, 1.782 - i * 0.271, 2.754, SAND if i % 2 else 0xE0BE82
        )

    m = model("pond", "林间池塘", "Woodland pond", "湖水 水面 池塘 lake water")
    m.ball(0, 0.128, 0, 3.253, 0.138, 2.281, WATER, n=28)
    for i in range(25):
        a = i * tau / 25
        rock(
            m,
            3.104 * cos(a),
            0,
            2.142 * sin(a),
            0.52,
            rng.uniform(0.242, 0.646),
            0.443,
            STONE if i % 2 else SHALE,
            i,
        )
    for i in range(9):
        m.cyl(1.371 + 0.418 * cos(i * TURN), 0.261, 0.411 + 0.416 * sin(i * TURN), 0.165, 0.029, LEAF, n=9)

    m = model("waterfall", "瀑布", "Waterfall", "溪流 悬崖 水流 cascade river")
    for i in range(7):
        rock(m, (i - 3) * 0.891, 0, 0, 1.164, 4.129 if i % 3 else 3.449, 1.31, SHALE if i % 2 else ROCK, i)
    m.ball(0, 0.236, 2.033, 2.784, 0.297, 1.936, DEEP, n=16)
    for i in range(11):
        x = (i - 5) * 0.218
        z = 1.43 + rng.uniform(-0.165, 0.169)
        m.beam((x, 4.153, 0.193), (x, 4.061, z), 0.211, WATER)
        m.beam((x, 4.061, z), (x, 0.364, z + 0.683), 0.208, FOAM if i % 3 == 0 else WATER)
        m.ball(x, 0.592, z + 0.69, 0.395, 0.273, 0.388, FOAM, n=8, rings=5)

    m = model("stream", "溪流河段", "Stream segment", "水面 河流 river water")
    m.box(0, 0.099, 0, 2.591, 0.198, 5.712, DEEP)
    for i in range(18):
        z = (i - 8.5) * 0.301
        rock(
            m,
            (-1) ** i * 1.283,
            0,
            z,
            0.436,
            0.331 + rng.random() * 0.271,
            0.497,
            ROCK if i % 3 else STONE,
            i,
        )
        m.ball(rng.uniform(-0.91, 0.91), 0.199, z, 0.062, 0.008, 0.258, WATER, n=7, rings=4)

    m = model("snowdrift", "积雪堆", "Snowdrift", "冬季 雪地 winter snow")
    for i in range(11):
        x, _, z = polar(0, 0, 0, i * TURN, 0.154 * i)
        drift(m, x, z, 1.144, 0.874 - i * 0.067, 0.937, WHITE if i % 3 else 0xD7DFE3)

    m = model("mangrove", "红树林", "Mangrove", "湿地 气生根 tropical tree swamp")
    m.cyl(0, 1.768, 0, 0.286, 2.118, BARK, top=0.126, n=8)
    for i in range(11):
        a = i * TURN
        p = polar(0, 0.896, 0, a, 0.914)
        m.beam((0, 1.47, 0), p, 0.095, BARK)
        for s in [-1, 1]:
            m.beam(p, polar(0, 0.012, 0, a + s * 0.263, 1.446), 0.055, WOOD, n=6)
        q = polar(0, 2.527 + 0.124 * i, 0, a, 1.867 - 0.143 * i)
        m.beam((0, 1.922, 0), q, 0.092, BARK)
        crown(m, q, 1.089, 0.683, MOSS if i % 3 else LEAF)


def build(model):
    canopy(model)
    groves(model)
    undergrowth(model)
    flowers(model)
    terrain(model)
