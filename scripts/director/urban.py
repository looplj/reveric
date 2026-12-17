"""Modular street furniture and utility fittings in metres."""

import itertools
from math import cos, sin, tau

IRON, SLATE, STEEL, SILVER = 0x323C47, 0x526573, 0x849393, 0xBBCCCB
IVORY, LAMP, YELLOW, RED = 0xEEE7CD, 0xFFDF8C, 0xEBA543, 0xC3443A
GLASS, BLUE, GREEN, OAK = 0x7397A6, 0x356493, 0x367C69, 0xB37745
STONE, SAND, CLAY = 0xA29C93, 0xD8C5A6, 0xB86547
SIDES = (-1, 1)


def pole(m, h, c=SLATE, r=0.064):
    for y, a, b, l in [(0.041, 2.35, 2.35, 0.082), (0.217, 1.64, 1.27, 0.304), (0.392, 1.49, 1.49, 0.052)]:
        m.cyl(0, y, 0, a * r, l, c, top=b * r)
    m.cyl(0, (h + 0.4) / 2, 0, r, h - 0.4, c, top=r * 0.772)
    for s in SIDES:
        m.cyl(s * r * 1.84, 0.092, 0, 0.02, 0.026, SILVER, n=6)


def lights(model):
    m = model("avenue_lamp", "弯臂路灯", "Arched streetlight", "城市 道路 照明 street lamp")
    pole(m, 5.31, r=0.107)
    points = [
        (0, 5.268, 0),
        (0, 5.616, 0.071),
        (0, 5.877, 0.264),
        (0, 6.049, 0.567),
        (0, 6.112, 1.054),
        (0, 6.117, 1.531),
    ]
    for a, b in itertools.pairwise(points):
        m.beam(a, b, 0.082, SLATE)
    m.ball(0, 6.117, 1.651, 0.312, 0.165, 0.618, SLATE)
    m.ball(0, 6.025, 1.671, 0.273, 0.129, 0.528, LAMP)
    m.beam((0, 5.178, 0), (0, 6.108, 1.261), 0.029, SLATE)

    m = model("gas_lamp", "双头庭院灯", "Twin lantern post", "复古 路灯 花园 lamp park")
    pole(m, 2.784, IRON, 0.088)
    m.ball(0, 2.85, 0, 0.115, 0.144, 0.115, YELLOW)
    for s in SIDES:
        x = s * 0.526
        m.beam((0, 2.139, 0), (x, 2.526, 0), 0.039, IRON)
        m.beam((0, 2.526, 0), (x, 2.526, 0), 0.051, IRON)
        for y, r, t, h, c in [
            (2.603, 0.063, 0.183, 0.152, IRON),
            (2.926, 0.165, 0.229, 0.516, LAMP),
            (3.253, 0.311, 0.089, 0.157, IRON),
        ]:
            m.cyl(x, y, 0, r, h, c, n=6, top=t)
        m.ball(x, 3.363, 0, 0.058, 0.079, 0.058, YELLOW)
        for i in range(6):
            a = i * tau / 6
            m.beam(
                (x + 0.161 * cos(a), 2.67, 0.161 * sin(a)),
                (x + 0.23 * cos(a), 3.185, 0.23 * sin(a)),
                0.016,
                IRON,
            )

    m = model("signal", "交通信号灯", "Traffic signal", "红绿灯 路口 traffic light")
    pole(m, 3.284)
    m.box(0, 2.959, 0.148, 0.528, 1.298, 0.259, IRON, bevel=0.092)
    for i, c in enumerate([0x59C49A, YELLOW, RED]):
        y = 2.563 + i * 0.396
        m.cyl(0, y, 0.287, 0.167, 0.068, SLATE, axis="z", n=20)
        m.ball(0, y, 0.318, 0.139, 0.033, 0.139, c, n=16)
        m.box(0, y + 0.173, 0.373, 0.371, 0.035, 0.267, IRON, rot=(0.12, 0, 0), bevel=0.016)

    m = model("wayfinder", "道路指示牌", "Directional signpost", "路牌 箭头 指南 sign street")
    pole(m, 2.976, STEEL)
    for i, c in enumerate([GREEN, BLUE, CLAY]):
        s = 1 if i % 2 else -1
        y = 2.137 + i * 0.316
        m.box(s * 0.361, y, 0.096, 1.158, 0.27, 0.081, c, bevel=0.026)
        m.box(s * 0.937, y, 0.096, 0.191, 0.191, 0.082, c, rot=(0, 0, tau / 8))
        m.box(s * 0.344, y, 0.143, 0.751, 0.041, 0.025, IVORY)
        for t in SIDES:
            m.box(s * 0.72, y + 0.047 * t, 0.149, 0.168, 0.037, 0.022, IVORY, rot=(0, 0, -0.59 * t * s))

    m = model("no_entry", "禁止驶入标志", "No entry sign", "禁行 路牌 road sign")
    pole(m, 2.362, STEEL)
    m.cyl(0, 2.299, 0.094, 0.388, 0.089, IVORY, axis="z", n=32)
    m.cyl(0, 2.299, 0.144, 0.354, 0.025, RED, axis="z", n=32)
    m.box(0, 2.299, 0.165, 0.537, 0.128, 0.025, IVORY)


def roads(model):
    m = model("traffic_cone", "反光路锥", "Traffic cone", "施工 雪糕筒 安全锥 road work")
    m.box(0, 0.031, 0, 0.432, 0.062, 0.432, IRON, bevel=0.031)
    for i, c in enumerate([0xDB5F2F, IVORY, 0xDB5F2F, IVORY, 0xDB5F2F]):
        m.cyl(0, 0.127 + i * 0.133, 0, 0.165 - i * 0.026, 0.133, c, n=16, top=0.139 - i * 0.026)
    m.cyl(0, 0.729, 0, 0.025, 0.006, IRON)

    m = model("bollard", "隔离柱", "Cast iron bollard", "路桩 防撞柱 步行街 post")
    pole(m, 0.904, IRON, 0.094)
    for y, r, c in [(0.469, 0.102, SLATE), (0.722, 0.091, YELLOW), (0.826, 0.113, IRON)]:
        m.cyl(0, y, 0, r, 0.063, c)
    m.ball(0, 0.93, 0, 0.124, 0.132, 0.124, IRON)

    m = model("guardrail", "道路护栏", "Road guardrail", "公路 栏杆 高速路 barrier highway")
    for x in [-1.678, 0, 1.678]:
        m.box(x, 0.394, 0, 0.111, 0.788, 0.124, SLATE)
        m.box(x, 0.849, 0, 0.13, 0.128, 0.14, STEEL)
        m.box(x, 0.85, 0.074, 0.087, 0.058, 0.018, YELLOW)
    for s in SIDES:
        for i in range(2):
            m.box(
                0,
                0.567 + s * (0.043 + i * 0.083),
                0.097,
                3.928,
                0.104,
                0.038,
                SILVER,
                rot=(s * (1 - 2 * i) * 0.68, 0, 0),
            )

    m = model("bike_stand", "自行车停车架", "Bicycle rack", "停车 单车 bike stand")
    for s in SIDES:
        m.box(0, 0.042, s * 0.352, 2.476, 0.084, 0.088, SLATE)
    for i in range(6):
        x = (i - 2.5) * 0.441
        for s in SIDES:
            m.beam((x, 0.039, s * 0.352), (x, 0.524, s * 0.286), 0.026, STEEL)
        for j in range(8):
            a, b = j * tau / 16, (j + 1) * tau / 16
            m.beam(
                (x, 0.524 + 0.286 * sin(a), 0.286 * cos(a)),
                (x, 0.524 + 0.286 * sin(b), 0.286 * cos(b)),
                0.026,
                STEEL,
            )

    m = model("crossing", "斑马线", "Pedestrian crossing", "人行横道 过街 道路 zebra crosswalk")
    m.box(0, 0.017, 0, 4.998, 0.034, 7.212, SLATE)
    for i in range(9):
        m.box(0, 0.036, (i - 4) * 0.76, 3.862, 0.006, 0.412, IVORY)
    for s in SIDES:
        m.box(s * 2.343, 0.036, 0, 0.171, 0.006, 7.212, IVORY)


def utilities(model):
    m = model("charger", "电动车充电桩", "EV charging station", "停车场 电动汽车 charger")
    m.box(0, 0.062, 0, 0.884, 0.124, 0.559, SLATE, bevel=0.039)
    m.box(0, 0.971, 0, 0.738, 1.757, 0.44, IVORY, bevel=0.107)
    m.box(0, 1.376, 0.209, 0.599, 0.578, 0.085, IRON, bevel=0.042)
    m.box(0, 1.43, 0.257, 0.436, 0.247, 0.026, GLASS)
    m.box(0, 0.782, 0.225, 0.599, 0.076, 0.025, GREEN)
    for s in SIDES:
        points = [
            (0.327, 1.622),
            (0.484, 1.661),
            (0.594, 1.445),
            (0.621, 0.547),
            (0.592, 0.319),
            (0.482, 0.307),
            (0.42, 0.487),
            (0.433, 1.04),
        ]
        for (x, y), (u, v) in itertools.pairwise(points):
            m.beam((s * x, y, 0), (s * u, v, 0), 0.027, IRON)
        m.box(s * 0.397, 1.078, 0, 0.134, 0.331, 0.141, GREEN, rot=(0, 0, s * 0.277), bevel=0.042)

    m = model("hydrant", "消防栓", "Fire hydrant", "市政 红色 消火栓 water")
    for y, r, h, c in [
        (0.049, 0.218, 0.098, IRON),
        (0.416, 0.137, 0.721, RED),
        (0.229, 0.175, 0.082, RED),
        (0.761, 0.18, 0.063, RED),
    ]:
        m.cyl(0, y, 0, r, h, c, n=16)
    m.ball(0, 0.803, 0, 0.161, 0.121, 0.161, RED)
    m.cyl(0, 0.942, 0, 0.058, 0.078, IRON, n=6)
    for i in range(8):
        a = i * tau / 8
        m.cyl(0.179 * cos(a), 0.104, 0.179 * sin(a), 0.02, 0.034, STEEL, n=6)
    for s in SIDES:
        m.cyl(s * 0.165, 0.519, 0, 0.097, 0.188, RED, axis="x")
        m.cyl(s * 0.263, 0.519, 0, 0.116, 0.056, IRON, axis="x")
        m.cyl(s * 0.309, 0.519, 0, 0.049, 0.051, STEEL, axis="x", n=6)

    m = model("storm_grate", "排水沟盖", "Storm drain grate", "下水道 沟渠 雨水 drain sewer")
    m.box(0, 0.013, 0, 0.887, 0.026, 0.485, IRON)
    for s in SIDES:
        m.box(0, 0.044, s * 0.219, 0.887, 0.049, 0.048, STEEL)
    for i in range(13):
        m.box((i - 6) * 0.069, 0.044, 0, 0.046, 0.049, 0.398, SLATE)

    m = model("manhole", "圆形井盖", "Manhole cover", "下水道 市政 道路 sewer")
    m.cyl(0, 0.013, 0, 0.398, 0.026, IRON, n=32)
    m.cyl(0, 0.028, 0, 0.361, 0.016, SLATE, n=32)
    for r in [0.176, 0.379]:
        m.torus(0, 0.033, 0, r, 0.009, STEEL, n=32)
    for i in range(18):
        a = tau * i / 18
        m.box(0.267 * sin(a), 0.04, 0.267 * cos(a), 0.044, 0.009, 0.13, STEEL, rot=(0, a, 0))

    m = model("utility_pole", "架空线电杆", "Utility pole", "电线杆 电力 power pole")
    m.cyl(0, 4.12, 0, 0.18, 8.24, STONE, top=0.105)
    for y in [6.733, 7.918]:
        m.box(0, y, 0.157, 2.489, 0.103, 0.139, SLATE)
        for x in [-1.135, -0.539, 0.539, 1.135]:
            m.cyl(x, y + 0.163, 0.157, 0.043, 0.239, SLATE)
            for i in range(3):
                m.cyl(x, y + 0.141 + i * 0.065, 0.157, 0.111, 0.056, GREEN, top=0.072)
        for s in SIDES:
            m.beam((0, y - 0.607, 0.087), (s * 1.039, y, 0.158), 0.037, STEEL)
    for i in range(5):
        m.cyl(0, 0.159 + i * 0.247, 0, 0.182, 0.237, IRON if i % 2 else YELLOW)

    m = model("power_box", "配电箱", "Utility cabinet", "变电箱 电力 electrical box")
    m.box(0, 0.121, 0, 1.451, 0.242, 0.84, STONE, bevel=0.042)
    m.box(0, 0.982, 0, 1.312, 1.48, 0.717, GREEN, bevel=0.039)
    m.box(0, 1.733, 0, 1.433, 0.089, 0.838, SLATE, bevel=0.04)
    for s in SIDES:
        m.box(s * 0.318, 0.971, 0.359, 0.596, 1.361, 0.052, STEEL, bevel=0.024)
        m.box(s * 0.107, 0.991, 0.412, 0.035, 0.224, 0.064, IRON)
        for i in range(6):
            m.box(s * 0.318, 0.42 + i * 0.079, 0.401, 0.401, 0.038, 0.061, SLATE, rot=(0.283, 0, 0))

    m = model("postbox", "街头邮筒", "Pillar postbox", "邮箱 信箱 mail post")
    m.cyl(0, 0.13, 0, 0.312, 0.26, IRON, n=20)
    m.cyl(0, 0.737, 0, 0.271, 1.032, RED, n=20)
    m.cyl(0, 1.252, 0, 0.326, 0.096, RED, n=20)
    m.ball(0, 1.281, 0, 0.302, 0.168, 0.302, RED, n=20)
    m.box(0, 1.004, 0.259, 0.432, 0.137, 0.072, IRON, bevel=0.025)
    m.box(0, 1.082, 0.308, 0.455, 0.038, 0.138, RED, rot=(0.193, 0, 0))
    m.box(0, 0.743, 0.269, 0.212, 0.208, 0.039, IVORY)
    for i in range(4):
        m.box(0, 0.696 + i * 0.032, 0.292, 0.157, 0.009, 0.012, STEEL)


def seating(m, x, y, z, w):
    for i in range(4):
        m.box(x, y - 0.034, z - 0.186 + i * 0.124, w, 0.068, 0.112, OAK, bevel=0.016)
    for s in SIDES:
        m.box(x + s * w * 0.393, (y - 0.067) / 2, z, 0.107, y - 0.067, 0.369, IRON, bevel=0.023)
        m.beam((x + s * w * 0.393, 0.091, z), (x + s * w * 0.393, y + 0.391, z - 0.328), 0.034, IRON)
    for i in range(3):
        m.box(
            x,
            y + 0.143 + i * 0.128,
            z - 0.198 - i * 0.053,
            w,
            0.112,
            0.061,
            OAK,
            rot=(-0.397, 0, 0),
            bevel=0.013,
        )


def shelters(model):
    m = model("park_bench", "公园长椅", "Park bench", "街边 座椅 seat outdoor", supports=[0.46])
    seating(m, 0, 0.46, 0, 1.878)
    for s in SIDES:
        x = s * 0.806
        m.beam((x, 0.436, 0.197), (x, 0.679, 0.159), 0.029, IRON)
        m.beam((x, 0.674, 0.16), (x, 0.674, -0.254), 0.034, IRON)

    m = model("bus_stop", "公交候车亭", "Bus stop shelter", "车站 站台 station bus", supports=[0.496])
    seating(m, -0.465, 0.496, -0.154, 2.219)
    for x in [-1.894, 0.818, 1.894]:
        m.box(x, 1.209, -0.692, 0.088, 2.418, 0.123, SLATE)
        m.beam((x, 1.929, -0.692), (x, 2.352, 0.558), 0.049, SLATE)
    m.box(0, 2.422, 0, 4.227, 0.136, 1.972, GREEN, bevel=0.047)
    m.box(0, 2.278, 0.964, 3.895, 0.216, 0.058, BLUE)
    m.box(0, 2.278, 1.004, 2.438, 0.041, 0.028, IVORY)
    m.box(-0.53, 1.389, -0.698, 2.693, 1.758, 0.046, GLASS)
    m.box(1.354, 1.292, -0.644, 1.018, 1.97, 0.126, SLATE)
    m.box(1.354, 1.311, -0.573, 0.89, 1.716, 0.041, IVORY)
    for i in range(6):
        m.box(1.354, 1.801 - i * 0.193, -0.548, 0.721, 0.048, 0.015, RED if i % 2 else GREEN)

    m = model("phone_kiosk", "公共电话亭", "Telephone booth", "座机 街头 通话 phone kiosk")
    m.box(0, 0.072, 0, 1.061, 0.144, 1.058, IRON)
    m.box(0, 1.192, 0, 0.89, 2.167, 0.889, GLASS)
    m.ball(0, 2.369, 0, 0.674, 0.257, 0.669, RED, n=16)
    m.box(0, 2.295, 0, 1.132, 0.258, 1.132, RED, bevel=0.064)
    for s in SIDES:
        m.box(0, 2.304, s * 0.568, 0.881, 0.129, 0.022, IVORY)
        m.box(s * 0.568, 2.304, 0, 0.022, 0.129, 0.881, IVORY)
        for t in SIDES:
            m.box(s * 0.45, 1.192, t * 0.45, 0.115, 2.166, 0.115, RED)
            m.box(s * 0.455, 1.192, t * 0.139, 0.047, 2.166, 0.044, RED)
            m.box(s * 0.139, 1.192, t * 0.455, 0.044, 2.166, 0.047, RED)
        for i in range(6):
            y = 0.186 + i * 0.343
            m.box(0, y, s * 0.463, 0.938, 0.052, 0.053, RED)
            m.box(s * 0.463, y, 0, 0.053, 0.052, 0.938, RED)
    m.box(0.337, 1.104, 0.514, 0.062, 0.287, 0.088, YELLOW, bevel=0.023)

    m = model("newsstand", "街头报刊亭", "Newsstand", "杂志 摊位 kiosk newspaper", supports=[1.056])
    m.box(0, 0.497, 0, 2.548, 0.994, 1.839, GREEN, bevel=0.061)
    m.box(0, 1.021, 0.733, 2.729, 0.07, 0.886, OAK)
    m.box(0, 1.693, -0.881, 2.547, 1.593, 0.114, GREEN)
    for s in SIDES:
        m.box(s * 1.209, 1.743, 0.716, 0.1, 1.512, 0.1, GREEN)
        m.box(s * 1.209, 1.743, -0.269, 0.103, 1.512, 1.134, GLASS)
    for j in range(3):
        m.box(0, 1.029 + j * 0.417, -0.641, 2.387, 0.071, 0.372, OAK)
        for i in range(8):
            x = (i - 3.5) * 0.286
            m.box(
                x,
                1.241 + j * 0.417,
                -0.682,
                0.25,
                0.359,
                0.068,
                [IVORY, RED, BLUE, YELLOW][(i + j) % 4],
                rot=(-0.187, 0, 0),
            )
            m.box(x, 1.32 + j * 0.417, -0.656, 0.193, 0.058, 0.021, SLATE)
    m.box(0, 2.528, 0, 2.865, 0.184, 2.203, SLATE, bevel=0.061)
    for i in range(11):
        m.box(
            (i - 5) * 0.259, 2.458, 1.242, 0.258, 0.107, 0.669, IVORY if i % 2 else GREEN, rot=(0.262, 0, 0)
        )


def park(model):
    m = model("planter", "街道花箱", "Street planter", "花坛 植物 绿化 flower bed")
    m.box(0, 0.344, 0, 1.741, 0.662, 0.642, CLAY, bevel=0.074)
    m.box(0, 0.657, 0, 1.835, 0.124, 0.718, SAND, bevel=0.048)
    m.box(0, 0.718, 0, 1.686, 0.043, 0.576, IRON)
    for i in range(8):
        x = (i - 3.5) * 0.208
        z = 0.118 * (-1) ** i
        m.ball(x, 0.821, z, 0.244, 0.176, 0.241, GREEN, n=7, rings=4)
        m.ball(x, 0.973, z, 0.113, 0.098, 0.115, RED if i % 3 else YELLOW, n=7, rings=4)

    m = model("recycle", "分类回收站", "Recycling station", "垃圾桶 环保 trash bins")
    m.box(0, 0.062, 0, 1.659, 0.124, 0.671, SLATE, bevel=0.037)
    for i, c in enumerate([BLUE, GREEN, RED]):
        x = (i - 1) * 0.529
        m.box(x, 0.562, 0, 0.506, 0.917, 0.594, STEEL, bevel=0.059)
        m.box(x, 1.051, 0, 0.525, 0.226, 0.626, c, bevel=0.079)
        m.box(x, 1.052, 0.304, 0.361, 0.098, 0.049, IRON, bevel=0.022)
        m.torus(x, 0.672, 0.302, 0.104, 0.032, c, axis="z")

    m = model("fountain", "广场喷泉", "Tiered fountain", "公园 水池 花园 water plaza")
    for y, r, h, t, c in [
        (0.133, 1.878, 0.266, 1.716, STONE),
        (0.271, 1.639, 0.067, 1.639, GLASS),
        (0.707, 0.387, 0.908, 0.21, SAND),
        (1.145, 0.342, 0.356, 1.036, SAND),
        (1.317, 0.945, 0.065, 0.945, GLASS),
        (1.685, 0.184, 0.766, 0.103, SAND),
        (2.125, 0.217, 0.233, 0.528, SAND),
    ]:
        m.cyl(0, y, 0, r, h, c, top=t, n=24)
    for y, r in [(0.32, 1.708), (1.331, 1.008), (2.238, 0.512)]:
        m.torus(0, y, 0, r, 0.058, SAND, n=32)
    for i in range(8):
        a = tau * i / 8
        points = [(0.48, 2.232), (0.616, 2.246), (0.779, 2.018), (0.843, 1.34)]
        for (r, y), (t, h) in itertools.pairwise(points):
            m.beam((r * cos(a), y, r * sin(a)), (t * cos(a), h, t * sin(a)), 0.026, GLASS, n=5)

    m = model("street_clock", "街头立钟", "Street clock", "广场 时钟 公园 time park")
    pole(m, 2.731, IRON, 0.111)
    m.cyl(0, 2.997, 0, 0.541, 0.268, GREEN, axis="z", n=32)
    m.cyl(0, 2.997, 0, 0.466, 0.302, IVORY, axis="z", n=32)
    for s in SIDES:
        for i in range(12):
            a = tau * i / 12
            m.box(
                0.39 * sin(a), 2.997 + 0.39 * cos(a), s * 0.159, 0.026, 0.083, 0.023, IRON, rot=(0, 0, -a)
            )
        m.beam((0, 2.997, s * 0.168), (s * 0.246, 3.138, s * 0.168), 0.022, IRON)
        m.beam((0, 2.997, s * 0.168), (-s * 0.174, 3.102, s * 0.168), 0.029, IRON)
        m.ball(0, 2.997, s * 0.181, 0.056, 0.041, 0.056, YELLOW)
    m.ball(0, 3.613, 0, 0.119, 0.132, 0.119, YELLOW)


def build(model):
    lights(model)
    roads(model)
    utilities(model)
    shelters(model)
    park(model)
