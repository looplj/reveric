"""Ruins, subterranean scenery, fantastical landmarks and space outposts."""

from math import cos, sin, tau
from random import Random

SAND, LIMESTONE, STONE, SLATE = 0xB89569, 0xD5C499, 0x92887D, 0x51515E
MOSS, PINE, WOOD, BRASS = 0x798556, 0x3D605B, 0x6E463D, 0xC99041
NIGHT, IRON, STEEL, WHITE = 0x282845, 0x404D64, 0x7D92A1, 0xCDDADF
TEAL, AQUA, VIOLET, PINK = 0x287E93, 0x73EAD8, 0x6F5DB3, 0xD676AC
EMBER, GOLD = 0xCF5E36, 0xF9BE5A
SIDES = (-1, 1)
TURN = 2.39996


def radial(r, y, a):
    return r * sin(a), y, r * cos(a)


def arch(m, y, r, t, d, n, colors, cut=0):
    for i in range(n - cut):
        a, b = tau * (i + 0.024) / (2 * n), tau * (i + 0.976) / (2 * n)
        verts = [
            (u * cos(v), y + u * sin(v), z)
            for z in [-d / 2, d / 2]
            for u, v in [(r, a), (r + t, a), (r + t, b), (r, b)]
        ]
        faces = [(3, 2, 1, 0), (4, 5, 6, 7)]
        for j in range(4):
            k = (j + 1) % 4
            faces.append((j, k, k + 4, j + 4))
        m.mesh(verts, faces, colors[i % len(colors)])


def rubble(m, x, z, r, c, a):
    m.ball(x, r * 0.389, z, r, r * 0.598, r * 0.798, c, n=6, rings=4, rot=(0.17, a, 0.128))


def ruins(model):
    rng = Random(89)
    m = model("archway", "古城拱门", "Ancient archway", "遗迹 石门 遗址 ruins gate")
    arch(m, 2.166, 1.356, 0.586, 0.981, 13, [SAND, LIMESTONE, STONE])
    for s in SIDES:
        x = s * 1.649
        for i in range(5):
            m.box(x, 0.214 + i * 0.432, 0, 0.61, 0.428, 0.968, SAND if i % 2 else STONE, bevel=0.041)
        for y in [0.171, 2.069]:
            m.box(x, y, 0, 0.876, 0.307, 1.194, LIMESTONE, bevel=0.048)
        for i in range(4):
            rubble(m, x + 0.164 * i * s, 0.623, rng.uniform(0.128, 0.389), MOSS, i)

    m = model("column", "断裂石柱", "Fractured column", "残垣 古希腊 神庙 ruin pillar")
    m.box(0, 0.191, 0, 1.619, 0.382, 1.619, STONE, bevel=0.074)
    for y, r, h in [(0.453, 0.749, 0.18), (0.587, 0.655, 0.096), (0.719, 0.604, 0.179)]:
        m.cyl(0, y, 0, r, h, LIMESTONE, n=20)
    for i in range(11):
        x, h, z = radial(0.397, 2.107 + 0.069 * i, i * tau / 11)
        m.cyl(x, 0.719 + h / 2, z, 0.147, h, SAND, n=8)
    m.cyl(0, 1.719, 0, 0.403, 2.217, LIMESTONE)
    m.cyl(1.243, 0.511, 0.163, 0.51, 1.543, SAND, axis="z", rot=(0, 0.278, 0), n=16)
    m.cyl(1.442, 0.511, 0.893, 0.609, 0.141, LIMESTONE, axis="z", rot=(0, 0.278, 0), n=16)

    m = model("breach", "残垣", "Breached stone wall", "废墟 断墙 城墙 ruin wall")
    for i, h in enumerate([6, 5, 3, 2, 1, 1, 2, 4, 5]):
        for j in range(h):
            m.box(
                (i - 4) * 0.662 + 0.073 * (j % 2),
                0.209 + j * 0.419,
                0,
                0.657,
                0.416,
                0.726,
                [STONE, SAND, SLATE][(i + j) % 3],
                bevel=0.043,
            )
        rubble(m, (i - 4) * 0.689, 0.576, rng.uniform(0.213, 0.472), STONE, i)
        if i % 2:
            rubble(m, (i - 4) * 0.662, h * 0.03, 0.256, MOSS, i)
    for i in range(6):
        m.box(
            rng.uniform(-1.875, 1.875),
            0.193,
            rng.uniform(0.759, 1.49),
            0.644,
            0.411,
            0.716,
            SAND,
            rot=(0.253, i, 0.073),
            bevel=0.056,
        )

    m = model("pyramid", "阶梯神庙", "Step pyramid", "金字塔 神殿 古文明 temple")
    for i in range(6):
        w = 9.124 - i * 0.982
        m.box(0, 0.417 + i * 0.834, 0, w, 0.834, w, SAND if i % 2 else STONE, bevel=0.066)
        m.box(0, 0.78 + i * 0.834, 0, w + 0.143, 0.107, w + 0.143, LIMESTONE)
    for i in range(20):
        m.box(0, 0.125 + i * 0.25, 5.946 - i * 0.201, 1.747, 0.259, 0.469, LIMESTONE)
    for s in SIDES:
        m.beam((s * 0.93, 0.126, 6.121), (s * 0.93, 5.163, 1.879), 0.183, STONE)
        m.box(s * 1.021, 6.062, 0, 0.947, 2.118, 2.782, STONE)
    m.box(0, 7.224, 0, 3.629, 0.449, 3.539, SAND, bevel=0.092)
    m.box(0, 7.612, 0, 2.933, 0.339, 2.966, LIMESTONE)

    m = model("henge", "巨石阵", "Standing stone circle", "遗迹 石环 megalith ring")
    for i in range(10):
        a = i * tau / 10
        x, y, z = radial(3.528, 1.537, a)
        m.box(x, y, z, 0.913, 3.074, 0.792, STONE, rot=(0, a, 0.046), bevel=0.186)
        if i % 3:
            m.box(
                *radial(3.357, 3.296, a + tau / 20),
                2.194,
                0.496,
                0.857,
                SLATE,
                rot=(0, a + tau / 20, 0),
                bevel=0.109,
            )
        rubble(m, x * 0.797, z * 0.797, 0.479, MOSS, i)

    m = model("obelisk", "方尖碑", "Solar obelisk", "石碑 神庙 monument")
    for i in range(3):
        m.box(
            0,
            0.166 + i * 0.332,
            0,
            2.498 - i * 0.457,
            0.332,
            2.498 - i * 0.457,
            STONE if i % 2 else SAND,
            bevel=0.057,
        )
    m.cyl(0, 3.371, 0, 0.931, 4.764, LIMESTONE, n=4, top=0.562, rot=(0, tau / 8, 0))
    m.cyl(0, 6.087, 0, 0.567, 0.693, BRASS, n=4, top=0, rot=(0, tau / 8, 0))
    for i in range(10):
        m.box(0, 1.363 + i * 0.422, 0.651 - i * 0.023, 0.186, 0.186, 0.047, BRASS, rot=(0, 0, tau / 8))

    m = model("well", "废弃古井", "Abandoned well", "石井 水井 古村 village well")
    for i in range(4):
        for j in range(12):
            a = (j + i * 0.5) * tau / 12
            m.box(
                *radial(0.908, 0.137 + i * 0.274, a),
                0.472,
                0.273,
                0.323,
                STONE if (i + j) % 2 else SAND,
                rot=(0, a, 0),
                bevel=0.041,
            )
    m.cyl(0, 0.244, 0, 0.799, 0.086, NIGHT, n=16)
    for s in SIDES:
        m.box(s * 0.923, 1.654, 0, 0.154, 1.622, 0.176, WOOD)
    m.cyl(0, 2.242, 0, 0.134, 2.429, WOOD, axis="x")
    for i in range(7):
        m.torus((i - 3) * 0.061, 2.242, 0, 0.143, 0.027, SAND, axis="x")
    m.cyl(0, 1.274, 0.146, 0.024, 1.95, SAND, n=6)
    m.box(1.203, 2.076, 0, 0.079, 0.412, 0.092, IRON)
    m.cyl(1.369, 1.902, 0, 0.053, 0.36, WOOD, axis="x")

    m = model("dolmen", "巨石棚", "Dolmen", "史前 石棚 遗址 megalith")
    for x, z in [(-1.417, 0.132), (1.308, 0.313), (0.039, -0.907)]:
        m.cyl(x, 0.891, z, 0.786, 1.782, SLATE, n=6, top=0.568, rot=(0, x, 0.077 * x))
        rubble(m, x - 0.22, z + 0.608, 0.499, STONE, x)
    m.box(0, 1.937, 0, 4.524, 0.553, 2.972, STONE, rot=(0, 0.117, 0.031), bevel=0.191)
    for i in range(6):
        rubble(m, 1.78 * cos(i), 1.088 * sin(i), 0.273, MOSS, i)
        m.ball(1.679 * cos(i), 2.167, 1.058 * sin(i), 0.418, 0.18, 0.255, MOSS, n=6, rings=4)

    m = model("pavilion", "圆顶神龛", "Rotunda shrine", "石亭 神殿 sanctuary")
    for i in range(3):
        m.cyl(0, 0.107 + i * 0.214, 0, 2.43 - i * 0.202, 0.214, SAND, n=24)
    for i in range(8):
        x, y, z = radial(1.67, 2.202, (i + 0.5) * tau / 8)
        m.cyl(x, y, z, 0.186, 3.14, LIMESTONE, top=0.154)
        for h in [0.753, 3.717]:
            m.box(x, h, z, 0.462, 0.242, 0.465, STONE, bevel=0.031)
    m.cyl(0, 3.921, 0, 2.268, 0.271, SAND, n=24)
    m.ball(0, 4.013, 0, 2.087, 1.493, 2.087, PINE, n=24, rings=8)
    m.cyl(0, 5.739, 0, 0.176, 0.665, BRASS, top=0.047)
    m.ball(0, 6.074, 0, 0.119, 0.119, 0.119, GOLD)

    m = model("sundial", "日晷", "Monumental sundial", "古代 时钟 astronomical clock")
    m.cyl(0, 0.146, 0, 1.283, 0.292, STONE, n=24)
    m.cyl(0, 0.683, 0, 0.733, 0.809, SAND, n=8, top=0.519)
    m.cyl(0, 1.114, 0, 1.258, 0.178, LIMESTONE, n=32)
    m.torus(0, 1.212, 0, 1.178, 0.039, BRASS, n=32)
    for i in range(24):
        a = i * tau / 24
        m.box(*radial(0.968, 1.221, a), 0.048, 0.044, 0.241 if i % 2 else 0.34, SLATE, rot=(0, a, 0))
    m.beam((0, 1.192, 0.381), (0, 2.457, -0.646), 0.055, BRASS)
    m.beam((0, 1.184, -0.621), (0, 2.457, -0.646), 0.032, BRASS)


def crystal(m, x, y, z, r, h, c, tilt=0):
    m.cyl(x, y + h * 0.38, z, r, h * 0.76, c, n=6, top=r * 0.86, rot=(0, 0, tilt))
    m.cyl(
        x - h * 0.5 * sin(tilt),
        y + h * 0.38 + h * 0.5 * cos(tilt),
        z,
        r * 0.86,
        h * 0.24,
        c,
        n=6,
        top=0,
        rot=(0, 0, tilt),
    )


def caves(model):
    rng = Random(544)
    m = model("cavern", "岩洞入口", "Cavern entrance", "洞穴 山洞 cave rock")
    for i in range(11):
        a = i * tau / 20
        x = 2.763 * cos(a)
        y = 0.673 + 2.903 * sin(a)
        m.ball(
            x,
            y,
            0,
            1.347,
            1.389,
            2.183,
            [STONE, SLATE, IRON][i % 3],
            n=8,
            rings=5,
            rot=(0, 0.113 * i, 0.217 * i),
        )
        if 2 < i < 8:
            m.cyl(x, y - 1.071, 0.935, 0.038, 1.694, SLATE, n=6, top=0.403)
    for s in SIDES:
        for i in range(5):
            rubble(
                m, s * (1.472 + i * 0.464), 1.363, 0.651 + rng.random() * 0.56, STONE if i % 2 else SLATE, i
            )

    m = model("stalagmites", "石笋群", "Stalagmite cluster", "洞穴 钟乳石 cave rock")
    for i in range(14):
        x, y, z = radial(i**0.5 * 0.436, 0, i * TURN)
        h = rng.uniform(1.337, 2.447) * (1 - i * 0.048)
        m.cyl(x, h / 2, z, 0.412, h, STONE if i % 2 else SAND, n=7, top=0.043)
        m.cyl(x, h * 0.152, z, 0.572, h * 0.304, SLATE, n=7, top=0.274)

    m = model("amethyst", "紫晶簇", "Amethyst cluster", "水晶 宝石 crystal gem")
    for i in range(10):
        x, y, z = radial(0.17 * i, 0, i * TURN)
        rubble(m, x, z, 0.478, SLATE, i)
        crystal(m, x, 0.073, z, 0.311, 2.737 - 0.193 * i, [VIOLET, 0x947AC9, PINK][i % 3], -0.198 * x)

    m = model("ice_bridge", "冰川拱桥", "Glacial bridge", "冰洞 极地 ice arch")
    arch(m, 0.754, 2.629, 1.124, 2.315, 14, [WHITE, 0x8AB6CD, 0xA9CADB])
    for s in SIDES:
        m.box(s * 3.166, 0.443, 0, 1.436, 0.886, 2.637, WHITE, bevel=0.146)
    for i in range(17):
        x = (i - 8) * 0.291
        h = rng.uniform(0.373, 1.144)
        m.cyl(
            x,
            1.069 + (2.629**2 - x * x) ** 0.5 - h * 0.5,
            1.117,
            0.017,
            h,
            AQUA if i % 2 else WHITE,
            n=5,
            top=0.136,
        )

    m = model("lava", "熔岩裂谷", "Lava fissure", "火山 熔岩 岩浆 volcano magma")
    m.box(0, 0.131, 0, 3.486, 0.262, 6.838, EMBER, bevel=0.121)
    for i in range(12):
        x = 0.364 * sin(i * 1.834)
        z = (i - 5.5) * 0.553
        m.ball(x, 0.272, z, 0.474, 0.039, 0.59, GOLD, n=8, rings=4)
        for s in SIDES:
            m.cyl(
                x + s * 1.562,
                0.184,
                z,
                1.199,
                0.442 + rng.random() * 0.411,
                SLATE if i % 2 else NIGHT,
                n=6,
                top=1.071,
            )


def landmarks(model):
    m = model("sky_island", "浮空岛", "Floating island", "空中 奇幻 悬浮 island sky", supports=[3.944])
    m.cyl(0, 1.863, 0, 0.387, 3.726, SLATE, top=3.142, n=11)
    m.cyl(0, 3.759, 0, 3.249, 0.37, MOSS, top=3.103, n=11)
    for i in range(12):
        x, y, z = radial(2.351, 2.675, i * tau / 12)
        m.cyl(x, y, z, 0.107, 1.957 + 0.384 * sin(i), STONE if i % 2 else SLATE, n=6, top=0.978)
        if i % 2:
            crystal(m, x, 3.832, z, 0.256, 0.964 + 0.347 * cos(i), AQUA)
    m.cyl(0, 0.176, 0, 0.019, 0.352, VIOLET, top=0.436, n=6)

    m = model("portal", "星环传送门", "Astral portal", "奇幻 入口 gateway magic")
    for i in range(3):
        m.box(
            0,
            0.154 + i * 0.308,
            0,
            5.127 - i * 0.415,
            0.308,
            2.711 - i * 0.35,
            SLATE if i % 2 else NIGHT,
            bevel=0.067,
        )
    for r, t, c in [(2.033, 0.278, NIGHT), (1.741, 0.061, AQUA), (2.36, 0.061, BRASS)]:
        m.torus(0, 2.811, 0, r, t, c, axis="z", n=40)
    for i in range(16):
        a = i * tau / 16
        x, y = 2.101 * sin(a), 2.811 + 2.101 * cos(a)
        m.box(x, y, 0, 0.387, 0.788, 0.665, SLATE, rot=(0, 0, -a), bevel=0.084)
        m.box(x, y, 0.336, 0.209, 0.209, 0.052, AQUA, rot=(0, 0, tau / 8 - a))

    m = model("spirit_tree", "星光灵树", "Starlight tree", "神树 魔法 enchanted forest")
    m.cyl(0, 1.679, 0, 0.472, 3.358, VIOLET, top=0.114, n=7)
    for i in range(9):
        a = i * TURN
        p = radial(1.303, 1.97 + i * 0.183, a)
        q = radial(2.09, 3.762 + 0.561 * cos(a), a + 0.371)
        m.beam((0, 1.612, 0), p, 0.152, VIOLET)
        m.beam(p, q, 0.109, VIOLET)
        m.ball(*q, 1.234, 0.744, 1.07, PINK if i % 2 else VIOLET, n=8, rings=5)
        m.beam((0, 0.947, 0), radial(1.212, 0.043, a), 0.167, NIGHT)
        x, y, z = q
        m.cyl(x, y - 0.713, z, 0.019, 1.426, BRASS, n=5)
        m.ball(x, y - 1.516, z, 0.121, 0.216, 0.121, AQUA, n=6, rings=4)

    m = model("mooncap", "月光巨菇", "Giant mooncaps", "蘑菇 梦境 mushroom forest")
    for i in range(5):
        x, y, z = radial(i * 0.722, 0, TURN * i)
        h = 3.412 - i * 0.619
        m.cyl(x, h / 2, z, h * 0.163, h, WHITE, n=9, top=h * 0.089)
        m.ball(x, h, z, h * 0.637, h * 0.197, h * 0.63, TEAL if i % 2 else VIOLET, n=16)
        m.torus(x, h - 0.116, z, h * 0.589, 0.048, AQUA, n=20)
        for j in range(7):
            a = j * tau / 7
            m.ball(
                x + 0.36 * h * sin(a),
                h * 1.142,
                z + 0.36 * h * cos(a),
                0.162 * h,
                0.053 * h,
                0.097 * h,
                AQUA,
                n=6,
                rings=4,
            )

    m = model("oracle_pool", "占星池", "Oracle pool", "水镜 魔法 神殿 magic water")
    m.cyl(0, 0.194, 0, 2.155, 0.388, NIGHT, n=12)
    m.cyl(0, 0.396, 0, 1.927, 0.073, TEAL, n=24)
    for i in range(12):
        a = i * tau / 12
        x, y, z = radial(2.013, 0.455, a)
        m.box(x, y, z, 1.043, 0.314, 0.417, SLATE, rot=(0, a, 0), bevel=0.051)
        if i % 2:
            crystal(m, x, 0.582, z, 0.162, 0.768, AQUA)
        m.beam((0, 0.443, 0), radial(1.461, 0.443, a), 0.017, BRASS, n=5)
    for r in [0.669, 1.478]:
        m.torus(0, 0.442, 0, r, 0.032, GOLD, n=32)


def deck(m, r, c=IRON):
    m.cyl(0, 0.137, 0, r, 0.274, c, n=12, top=r * 0.92)
    m.cyl(0, 0.276, 0, r * 0.863, 0.096, STEEL, n=12)
    for i in range(6):
        a = i * tau / 6
        m.box(*radial(r * 0.807, 0.329, a), r * 0.366, 0.036, 0.062, AQUA, rot=(0, a, 0))


def outpost(model):
    m = model("relay", "深空天线", "Deep space antenna", "卫星 碟形 雷达 satellite dish")
    deck(m, 1.428)
    m.cyl(0, 1.079, 0, 0.697, 1.534, IRON, top=0.316)
    m.cyl(0, 1.826, 0, 0.537, 1.293, STEEL, axis="x")
    m.cyl(0, 2.441, 0.314, 0.397, 1.11, WHITE, top=2.292, rot=(0.591, 0, 0), n=24)
    m.cyl(0, 2.915, 0.634, 2.044, 0.097, STEEL, rot=(0.591, 0, 0), n=24)
    for s in SIDES:
        m.beam((s * 1.811, 2.916, 0.635), (0, 4.228, 1.513), 0.042, IRON)
    m.beam((0, 3.857, -0.789), (0, 4.228, 1.513), 0.042, IRON)
    m.ball(0, 4.228, 1.513, 0.244, 0.244, 0.244, GOLD)

    m = model("power_core", "聚能反应堆", "Energy reactor", "能源 核心 科幻 sci fi power")
    deck(m, 1.729)
    for y in [0.527, 3.59]:
        m.cyl(0, y, 0, 1.379, 0.506, IRON, n=12)
        m.cyl(0, y, 0, 1.431, 0.153, STEEL, n=12)
    m.cyl(0, 2.061, 0, 0.814, 2.623, TEAL, n=16)
    for i in range(9):
        m.torus(0, 0.981 + i * 0.272, 0, 0.848, 0.067, AQUA)
    for i in range(6):
        a = i * tau / 6
        m.box(*radial(1.21, 2.061, a), 0.362, 2.927, 0.257, WHITE, rot=(0, a, 0), bevel=0.064)

    m = model("airlock", "气闸门", "Airlock hatch", "舱门 太空 船舱 space door")
    m.box(0, 1.793, 0, 3.828, 3.586, 0.716, IRON, bevel=0.332)
    m.cyl(0, 1.788, 0, 1.679, 0.898, STEEL, axis="z", n=8)
    m.cyl(0, 1.788, 0, 1.45, 0.937, NIGHT, axis="z", n=8)
    m.cyl(0, 1.788, 0, 1.326, 1.003, WHITE, axis="z", n=8)
    for s in SIDES:
        m.box(0, 1.788, s * 0.504, 0.05, 2.643, 0.026, IRON)
        m.torus(0, 1.788, s * 0.516, 0.517, 0.081, STEEL, axis="z")
        m.cyl(0, 1.788, s * 0.521, 0.473, 0.07, TEAL, axis="z")
        m.box(0, 3.375, s * 0.399, 0.744, 0.117, 0.094, AQUA)

    m = model("cryo_pod", "休眠舱", "Cryogenic capsule", "太空 冷冻舱 sci fi pod")
    deck(m, 1.097)
    m.ball(0, 1.614, 0, 0.841, 1.516, 0.775, WHITE, n=16, rings=10)
    m.ball(0, 1.698, 0.371, 0.709, 1.174, 0.568, TEAL, n=16, rings=10)
    for s in SIDES:
        m.box(s * 0.761, 1.578, 0.134, 0.211, 2.043, 0.456, IRON, bevel=0.093)
        m.box(s * 0.762, 1.617, 0.366, 0.094, 1.485, 0.052, AQUA)
    m.box(0, 0.625, 0.794, 0.782, 0.458, 0.286, STEEL, rot=(-0.231, 0, 0), bevel=0.072)
    m.box(0, 0.696, 0.941, 0.564, 0.192, 0.042, NIGHT, rot=(-0.231, 0, 0))

    m = model("gantry", "检修栈桥", "Maintenance gantry", "通道 太空 工业 bridge walkway", supports=[1.472])
    m.box(0, 1.263, 0, 2.662, 0.297, 6.137, IRON, bevel=0.083)
    for i in range(17):
        m.box(0, 1.441, (i - 8) * 0.352, 2.432, 0.062, 0.291, STEEL)
    for s in SIDES:
        for j in range(5):
            z = (j - 2) * 1.462
            m.box(s * 1.236, 1.231, z, 0.131, 2.462, 0.128, STEEL)
            if j < 4:
                m.beam((s * 1.236, 0.08, z), (s * 1.236, 1.269, z + 1.462), 0.079, IRON)
        for y in [1.857, 2.461]:
            m.box(s * 1.236, y, 0, 0.133, 0.106, 6.097, GOLD)

    m = model("orrery", "星轨仪", "Planetary orrery", "太阳系 天文 行星 space hologram")
    deck(m, 1.511)
    m.cyl(0, 0.816, 0, 0.707, 1.01, IRON, top=0.464)
    m.cyl(0, 1.432, 0, 1.189, 0.232, STEEL, n=24)
    m.cyl(0, 1.847, 0, 0.082, 0.644, BRASS)
    m.ball(0, 2.262, 0, 0.462, 0.462, 0.462, GOLD, n=16)
    for i in range(5):
        r = 0.661 + i * 0.281
        h = 1.693 + i * 0.191
        m.torus(0, h, 0, r, 0.027, BRASS, n=32)
        m.beam((0, h, 0), radial(r, h, TURN * i), 0.024, BRASS)
        m.ball(
            *radial(r, h, TURN * i),
            0.104 + i * 0.021,
            0.104 + i * 0.021,
            0.104 + i * 0.021,
            [WHITE, EMBER, TEAL, VIOLET, AQUA][i],
        )

    m = model("solar_array", "太阳能阵列", "Solar array", "光伏 基地 电力 solar panel")
    for s in SIDES:
        m.box(s * 1.271, 0.11, 0, 0.911, 0.22, 1.901, IRON, bevel=0.074)
        m.cyl(s * 1.271, 0.973, 0, 0.122, 1.564, STEEL)
        m.beam((s * 1.271, 0.619, 0), (s * 1.271, 1.392, 0.941), 0.057, STEEL)
    m.box(0, 1.841, 0, 4.294, 0.147, 2.483, WHITE, rot=(0.403, 0, 0))
    for i in range(8):
        for j in range(5):
            z = (j - 2) * 0.472
            m.box(
                (i - 3.5) * 0.521,
                1.932 - z * sin(0.403),
                z * cos(0.403),
                0.496,
                0.05,
                0.451,
                NIGHT if (i + j) % 2 else 0x384872,
                rot=(0.403, 0, 0),
            )

    m = model("beacon", "导航信标", "Navigation beacon", "灯塔 轨道 基地 signal tower")
    deck(m, 1.179)
    m.cyl(0, 2.081, 0, 0.672, 3.557, IRON, top=0.224, n=6)
    for i in range(3):
        a = tau * i / 3
        m.beam(radial(0.909, 0.286, a), radial(0.288, 3.821, a), 0.101, WHITE)
        m.beam(radial(0.27, 4.189, a), radial(0.514, 5.243, a), 0.044, STEEL)
    for y, r, h, c in [
        (3.841, 0.546, 0.313, STEEL),
        (4.215, 0.344, 0.509, AQUA),
        (4.517, 0.452, 0.133, IRON),
    ]:
        m.cyl(0, y, 0, r, h, c)
    m.cyl(0, 4.912, 0, 0.057, 0.83, STEEL)
    m.ball(0, 5.411, 0, 0.142, 0.142, 0.142, EMBER)

    m = model("rover", "行星探测车", "Planetary rover", "太空 漫游车 space robot")
    m.box(0, 0.819, 0, 1.687, 0.518, 2.116, WHITE, bevel=0.119)
    for s in SIDES:
        for i in [-1, 0, 1]:
            z = i * 1.091
            m.cyl(s * 0.969, 0.384, z, 0.384, 0.428, IRON, axis="x", n=16)
            m.cyl(s * 1.184, 0.384, z, 0.244, 0.062, STEEL, axis="x")
            m.beam((s * 0.617, 0.878, z * 0.68), (s * 0.992, 0.384, z), 0.096, STEEL)
        m.box(s * 0.721, 1.173, -0.281, 1.353, 0.121, 1.356, NIGHT, bevel=0.046)
        for i in range(4):
            m.box(s * (0.251 + 0.299 * i), 1.238, -0.281, 0.024, 0.017, 1.314, STEEL)
    m.cyl(0, 1.534, 0.682, 0.094, 1.104, IRON)
    m.box(0, 2.118, 0.694, 0.792, 0.321, 0.388, WHITE, bevel=0.059)
    for s in SIDES:
        m.cyl(s * 0.194, 2.118, 0.914, 0.113, 0.179, TEAL, axis="z")

    m = model("observatory", "天文观测穹顶", "Observatory dome", "天文台 科幻 telescope station")
    m.cyl(0, 1.507, 0, 3.651, 3.014, WHITE, n=24)
    m.cyl(0, 2.977, 0, 3.893, 0.503, IRON, n=24)
    m.ball(0, 3.077, 0, 3.615, 3.026, 3.615, STEEL, n=24, rings=12)
    m.box(0, 1.223, 3.647, 1.736, 2.446, 0.277, IRON, bevel=0.095)
    m.box(0, 1.077, 3.798, 1.413, 2.154, 0.102, TEAL)
    for i in range(1, 12):
        a = i * tau / 12
        m.box(*radial(3.614, 1.699, a), 1.083, 0.854, 0.156, TEAL, rot=(0, a, 0))
    m.beam((0, 3.497, 0), (0, 5.761, 4.027), 0.586, WHITE, n=16)
    m.beam((0, 5.57, 3.681), (0, 5.826, 4.166), 0.693, IRON, n=16)
    m.beam((0, 5.676, 3.861), (0, 5.868, 4.214), 0.597, TEAL, n=16)


def build(model):
    ruins(model)
    caves(model)
    landmarks(model)
    outpost(model)
