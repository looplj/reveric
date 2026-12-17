"""Vehicles assembled around axle stations and longitudinal hull sections."""

from math import cos, sin, tau

RUBBER, GLASS, STEEL, CHROME = 0x272833, 0x325266, 0x596472, 0xC0CCCE
CREAM, RED, GOLD, BLUE, TEAL = 0xF7EACA, 0xBD433B, 0xF4B344, 0x537FB4, 0x318681
OAK, WALNUT, LIGHT = 0xBD8044, 0x663B30, 0xFFF6B4
SIDES = (-1, 1)


def shell(m, color, rows, keel=0.83):
    """Bridge octagonal frames defined by z, half beam, floor and crown."""
    verts, faces = [], []
    for z, w, b, t in rows:
        h = t - b
        ring = [
            (-keel * w, b),
            (keel * w, b),
            (w, b + 0.23 * h),
            (w, b + 0.76 * h),
            (0.83 * w, t),
            (-0.83 * w, t),
            (-w, b + 0.76 * h),
            (-w, b + 0.23 * h),
        ]
        start = len(verts)
        verts.extend((x, y, z) for x, y in ring)
        if start:
            for i in range(8):
                a, b = start + i, start + (i + 1) % 8
                faces.extend([(a - 8, b - 8, b), (b, a, a - 8)])
    faces += [tuple(reversed(range(8))), tuple(range(start, start + 8))]
    m.mesh(verts, faces, color)


def running_gear(m, half_track, r, *axles):
    for z in axles:
        m.cyl(0, r, z, r * 0.22, half_track * 2, STEEL, axis="x")
        for s in SIDES:
            x = s * half_track
            m.cyl(x, r, z, r, r * 0.73, RUBBER, axis="x", n=24)
            m.cyl(x + s * 0.33 * r, r, z, 0.66 * r, 0.1 * r, CHROME, axis="x", n=16)
            m.cyl(x + s * 0.39 * r, r, z, 0.46 * r, 0.04 * r, STEEL, axis="x")
            m.cyl(x + s * 0.42 * r, r, z, 0.23 * r, 0.08 * r, CHROME, axis="x")
            for i in range(5):
                a = tau * i / 5
                m.box(
                    x + s * 0.41 * r,
                    r + 0.36 * r * cos(a),
                    z + 0.36 * r * sin(a),
                    r * 0.04,
                    r * 0.54,
                    r * 0.12,
                    CHROME,
                    rot=(a, 0, 0),
                )


def fascia(m, w, front, rear, y):
    for end, z in [(1, front), (-1, rear)]:
        m.box(0, y - 0.2, z, 1.86 * w, 0.13, 0.13, STEEL, bevel=0.04)
        m.box(0, y - 0.18, z + end * 0.07, 0.43, 0.105, 0.02, CREAM)
        for s in SIDES:
            m.box(s * w * 0.69, y, z, 0.44 * w, 0.15, 0.08, LIGHT if end > 0 else RED, bevel=0.035)
    m.box(0, y, front, 0.82 * w, 0.19, 0.075, RUBBER, bevel=0.03)
    for dy in [-0.045, 0.045]:
        m.box(0, y + dy, front + 0.04, 0.73 * w, 0.018, 0.015, CHROME)


def cabin(m, w, y, h, ends, color, posts):
    back, rear, brow, front = ends
    shell(
        m,
        GLASS,
        [
            (back, w, y - 0.04, y + 0.035),
            (rear, w, y - 0.04, y + h),
            (brow, w, y - 0.04, y + h),
            (front, w, y - 0.04, y + 0.035),
        ],
    )
    m.box(0, y + h, (brow + rear) / 2, w * 1.77, 0.094, brow - rear + 0.13, color, bevel=0.04)
    for s in SIDES:
        for low, high in [(back, rear), (front, brow)]:
            m.beam((s * w * 0.94, y, low), (s * w * 0.89, y + h, high), 0.045, color)
        for post in posts:
            m.box(s * w, y + h * 0.45, post, 0.057, h * 0.96, 0.09, STEEL)
        m.beam((s * w, y + 0.03, front - 0.14), (s * (w + 0.19), y + 0.1, front - 0.2), 0.035, STEEL)
        m.box(s * (w + 0.19), y + 0.13, front - 0.22, 0.21, 0.118, 0.155, color, bevel=0.05)


def cars(model):
    m = model("sedan", "城市轿车", "City sedan", "汽车 家用车 car saloon")
    running_gear(m, 0.81, 0.315, -1.32, 1.34)
    shell(
        m,
        BLUE,
        [
            (-2.21, 0.81, 0.3, 0.85),
            (-1.9, 0.91, 0.22, 0.95),
            (-0.9, 0.92, 0.21, 0.96),
            (0.91, 0.92, 0.21, 0.93),
            (1.72, 0.91, 0.24, 0.87),
            (2.19, 0.81, 0.29, 0.78),
        ],
    )
    cabin(m, 0.82, 0.91, 0.53, (-1.74, -0.94, 0.38, 1.18), BLUE, [-0.28])
    fascia(m, 0.86, 2.19, -2.21, 0.63)
    for s in SIDES:
        m.box(s * 0.91, 0.38, 0, 0.04, 0.032, 1.98, CHROME)
        for z in [-0.93, -0.13]:
            m.box(s * 0.92, 0.75, z, 0.04, 0.036, 0.17, CHROME, bevel=0.012)

    m = model(
        "roadster", "复古敞篷车", "Vintage roadster", "汽车 跑车 老爷车 convertible car", supports=[0.61]
    )
    running_gear(m, 0.79, 0.33, -1.27, 1.31)
    shell(
        m,
        RED,
        [
            (-2, 0.55, 0.31, 0.7),
            (-1.56, 0.74, 0.29, 0.83),
            (-1, 0.74, 0.28, 0.8),
            (-0.83, 0.73, 0.27, 0.49),
            (0.36, 0.73, 0.26, 0.49),
            (0.46, 0.73, 0.27, 0.87),
            (1.47, 0.64, 0.31, 0.82),
            (2, 0.43, 0.36, 0.71),
        ],
    )
    m.box(0, 1.01, 0.37, 1.36, 0.44, 0.052, GLASS, rot=(-0.29, 0, 0))
    m.box(0, 1.22, 0.305, 1.42, 0.035, 0.05, CHROME)
    for s in SIDES:
        m.box(s * 0.34, 0.55, -0.34, 0.5, 0.12, 0.54, WALNUT, bevel=0.05)
        m.box(s * 0.34, 0.78, -0.63, 0.49, 0.62, 0.14, WALNUT, rot=(-0.18, 0, 0), bevel=0.06)
        m.box(s * 0.706, 0.55, -0.23, 0.095, 0.46, 1.55, RED, bevel=0.035)
        m.beam((s * 0.68, 0.81, 0.44), (s * 0.68, 1.22, 0.305), 0.026, CHROME)
        for z in [-1.27, 1.31]:
            m.ball(s * 0.781, 0.638, z, 0.188, 0.126, 0.613, RED, n=16)
        m.cyl(s * 0.535, 0.65, 1.876, 0.13, 0.26, CHROME, axis="z")
        m.cyl(s * 0.535, 0.65, 2.015, 0.11, 0.022, LIGHT, axis="z")
        m.ball(s * 0.45, 0.59, -2, 0.08, 0.08, 0.04, RED)
    m.box(0, 0.53, 2, 0.676, 0.35, 0.068, RUBBER, bevel=0.032)
    for i in range(-4, 5):
        m.box(i * 0.065, 0.53, 2.04, 0.02, 0.284, 0.018, CHROME)
    m.torus(-0.33, 0.86, 0.153, 0.142, 0.016, WALNUT, axis="z")
    m.beam((-0.33, 0.86, 0.153), (-0.33, 0.69, 0.55), 0.025, CHROME)
    m.beam((-0.47, 0.86, 0.153), (-0.19, 0.86, 0.153), 0.012, CHROME)

    m = model("expedition", "越野车", "Expedition SUV", "吉普 汽车 四驱 offroad jeep car")
    green = 0x718253
    running_gear(m, 0.91, 0.408, -1.34, 1.28)
    m.box(0, 0.717, 0, 1.975, 0.71, 4.18, green, bevel=0.13)
    cabin(m, 0.905, 1.05, 0.765, (-2, -1.82, 0.4, 0.8), CREAM, [-1.18, -0.34])
    fascia(m, 0.96, 2.09, -2.09, 0.76)
    m.cyl(0, 1.06, -2.19, 0.405, 0.28, RUBBER, axis="z", n=24)
    m.cyl(0, 1.06, -2.34, 0.23, 0.03, STEEL, axis="z")
    for s in SIDES:
        m.box(s * 0.676, 1.903, -0.72, 0.06, 0.108, 2.3, STEEL)
        m.box(s, 0.37, 0, 0.19, 0.07, 1.65, STEEL)
        for z in [-1.34, 1.28]:
            m.box(s * 0.975, 0.872, z, 0.224, 0.111, 1.09, RUBBER, bevel=0.05)
    for z in [-1.65, -0.72, 0.22]:
        m.box(0, 1.957, z, 1.58, 0.063, 0.084, STEEL)

    m = model("pickup", "皮卡", "Pickup truck", "货斗 货车 汽车 utility car", supports=[0.78])
    running_gear(m, 0.91, 0.37, -1.56, 1.57)
    m.box(0, 0.56, 0, 1.982, 0.44, 4.938, TEAL, bevel=0.11)
    shell(m, TEAL, [(-0.4, 0.99, 0.63, 1.1), (1.36, 0.99, 0.64, 1.1), (2.46, 0.96, 0.63, 0.997)])
    cabin(m, 0.89, 1.057, 0.696, (-0.35, -0.26, 0.79, 1.31), TEAL, [0.02])
    fascia(m, 0.98, 2.47, -2.47, 0.73)
    for s in SIDES:
        m.box(s * 0.92, 0.94, -1.39, 0.133, 0.437, 2.11, TEAL, bevel=0.038)
        m.box(s * 0.92, 1.161, -1.39, 0.139, 0.035, 2.11, RUBBER)
        m.beam((s * 0.76, 1.12, -0.47), (s * 0.76, 1.67, -0.47), 0.052, CHROME)
        m.beam((s * 0.76, 1.67, -0.47), (s * 0.76, 1.115, -0.96), 0.052, CHROME)
    m.beam((-0.76, 1.67, -0.47), (0.76, 1.67, -0.47), 0.052, CHROME)
    m.box(0, 0.94, -2.395, 1.8, 0.376, 0.13, TEAL)
    m.box(0, 1.025, -2.471, 0.326, 0.054, 0.04, RUBBER)


def commercial(model):
    m = model("microbus", "复古面包车", "Retro camper van", "露营车 旅行车 汽车 van car")
    running_gear(m, 0.79, 0.322, -1.35, 1.38)
    m.box(0, 0.746, 0, 1.845, 1, 4.39, TEAL, bevel=0.19)
    cabin(m, 0.897, 1.18, 0.77, (-2.18, -2.01, 1.884, 2.184), CREAM, [-1.32, -0.32, 0.69])
    m.box(0, 1.188, 0, 1.863, 0.106, 4.425, CREAM, bevel=0.045)
    m.box(0, 2.02, -0.25, 1.524, 0.175, 2.844, CREAM, bevel=0.08)
    for s in SIDES:
        m.cyl(s * 0.607, 0.716, 2.207, 0.159, 0.075, CHROME, axis="z")
        m.cyl(s * 0.607, 0.716, 2.25, 0.125, 0.029, LIGHT, axis="z")
        m.beam((s * 0.869, 1.192, 2.193), (0, 0.763, 2.219), 0.037, CREAM)
        m.box(s * 0.704, 0.747, -2.19, 0.125, 0.311, 0.059, RED)
    for z in [2.2, -2.2]:
        m.box(0, 0.417, z, 1.794, 0.145, 0.143, CREAM, bevel=0.07)

    m = model("food_van", "餐车", "Street food truck", "小吃 摊贩 移动餐厅 van cafe", supports=[1.11])
    running_gear(m, 0.994, 0.406, -1.757, 1.75)
    m.box(0, 0.672, 0, 2.129, 0.72, 5.43, GOLD, bevel=0.11)
    cabin(m, 1.006, 1, 0.984, (0.937, 1.02, 2.292, 2.69), GOLD, [])
    fascia(m, 1.054, 2.709, -2.709, 0.729)
    m.box(0, 1.718, -0.861, 2.105, 1.92, 3.704, CREAM, bevel=0.085)
    m.box(1.049, 1.664, -0.839, 0.04, 1.154, 2.755, GLASS)
    m.box(1.297, 1.071, -0.839, 0.588, 0.078, 2.871, OAK)
    for i in range(10):
        z = -2.16 + 0.297 * i
        c = RED if i % 2 else CREAM
        m.box(1.526, 2.21, z, 1.113, 0.068, 0.296, c, rot=(0, 0, -0.187))
        m.box(2.059, 2.045, z, 0.063, 0.17, 0.296, c)
    for z in [-2.14, 0.51]:
        m.beam((1.061, 1.588, z), (1.992, 2.095, z), 0.029, STEEL)
    m.cyl(0, 2.738, -1.71, 0.31, 0.206, STEEL)
    m.cyl(0, 2.855, -1.71, 0.421, 0.098, CHROME, top=0.294)

    for tram in [False, True]:
        if tram:
            m = model("streetcar", "有轨电车", "Heritage tram", "轨道 列车 train trolley")
            for z in [-2.76, -1.67, 1.67, 2.76]:
                m.cyl(0, 0.367, z, 0.1, 1.721, STEEL, axis="x")
                for s in SIDES:
                    m.cyl(s * 0.778, 0.367, z, 0.367, 0.17, RUBBER, axis="x", n=20)
            for s in SIDES:
                m.box(0, 0.427, s * 3.72, 1.34, 0.158, 0.823, STEEL)
                for x in [-0.34, 0.34]:
                    m.beam((x, 2.989, 0), (x, 3.718, s * 1.378), 0.038, STEEL)
                    m.beam((x, 3.718, s * 1.378), (x, 4.475, 0), 0.038, STEEL)
            m.box(0, 4.476, 0, 1.812, 0.073, 0.139, STEEL)
            color = RED
        else:
            m = model("city_bus", "城市公交车", "City bus", "大巴 巴士 客车 coach transit")
            color = 0x3F9A9A
            running_gear(m, 1.147, 0.469, -2.513, 2.354)
            m.box(0, 3.06, -1.068, 1.77, 0.304, 3.156, CREAM, bevel=0.112)
            for z in [-1.751, -0.468]:
                m.cyl(0, 3.213, z, 0.476, 0.042, STEEL, n=20)
            for z in [-1.009, 3.245]:
                m.box(1.251, 1.59, z, 0.065, 2.232, 1.064, STEEL)
                for dz in [-0.241, 0.241]:
                    m.box(1.289, 1.676, z + dz, 0.021, 1.863, 0.413, GLASS)
        m.box(0, 1.019, 0, 2.494, 1.196, 8.077, color, bevel=0.14)
        m.box(0, 2.164, 0, 2.447, 1.356, 8.019, GLASS, bevel=0.095)
        for y, h in [(1.487, 0.125), (2.791, 0.25)]:
            m.box(0, y, 0, 2.49, h, 8.078, CREAM, bevel=0.05)
        m.box(0, 2.943, 0, 2.521, 0.133, 8.116, color, bevel=0.062)
        for s in SIDES:
            for i in range(8):
                m.box(s * 1.213, 2.09, 1.111 * (i - 3.5), 0.066, 1.248, 0.086, CREAM if tram else STEEL)
            m.box(0, 2.185, s * 4.014, 0.062, 1.373, 0.062, STEEL)
            m.box(0, 2.697, s * 4.047, 1.419, 0.314, 0.061, RUBBER)
            m.box(0, 2.697, s * 4.086, 0.893, 0.089, 0.018, GOLD)
        fascia(m, 1.231, 4.032, -4.032, 0.893)

    for mixer in [False, True]:
        if mixer:
            m = model(
                "concrete_mixer", "混凝土搅拌车", "Concrete mixer truck", "建筑 水泥车 construction lorry"
            )
        else:
            m = model("box_truck", "厢式货车", "Box truck", "物流 快递 卡车 delivery lorry")
        running_gear(m, 1.048, 0.488, -2.49, -1.352, 2.286)
        m.box(0, 0.69, 0, 2.147, 0.417, 6.721, STEEL)
        m.box(0, 1.146, 2.261, 2.276, 0.99, 2.279, GOLD if mixer else BLUE, bevel=0.133)
        cabin(m, 1.083, 1.561, 1.137, (1.193, 1.309, 3.046, 3.388), GOLD if mixer else BLUE, [1.765])
        fascia(m, 1.109, 3.394, -3.367, 1.128)
        for s in SIDES:
            m.box(s * 1.085, 1.017, -1.94, 0.401, 0.104, 2.358, STEEL)
        if mixer:
            for z, y, r, t, d, c in [
                (-2.65, 2.18, 0.519, 1.057, 1.098, CREAM),
                (-1.845, 2.01, 1.057, 1.123, 0.562, RED),
                (-0.945, 1.817, 1.123, 0.96, 1.293, CREAM),
                (-0.02, 1.624, 0.96, 0.432, 0.648, RED),
            ]:
                m.cyl(0, y, z, r, d, c, axis="z", rot=(0.21, 0, 0), n=20, top=t)
            m.box(0, 1.228, 0.629, 1.14, 1.056, 0.652, GOLD)
            for s in SIDES:
                m.beam((s * 0.897, 0.891, -3.081), (s * 0.402, 2.183, -2.815), 0.11, STEEL)
            m.cyl(0, 2.489, -3.194, 0.233, 0.864, GOLD, top=0.667)
            m.box(0, 1.643, -3.716, 0.566, 0.189, 1.396, STEEL, rot=(-0.36, 0, 0))
        else:
            m.box(0, 2.196, -1.157, 2.436, 2.263, 4.498, CREAM, bevel=0.073)
            m.box(0, 0.983, -1.157, 2.316, 0.21, 4.425, STEEL)
            for s in SIDES:
                for i in range(13):
                    m.box(s * 1.221, 2.177, -3.184 + i * 0.334, 0.03, 1.998, 0.044, CHROME)
                m.box(s * 0.578, 2.193, -3.409, 1.127, 2.098, 0.062, CHROME)
                m.box(s * 0.273, 2.193, -3.462, 0.044, 2.139, 0.067, STEEL)


def wheel(m, x, z, r, t, c):
    m.torus(x, r, z, r - t, t, c, axis="x", n=24)
    m.torus(x, r, z, r - 1.75 * t, t * 0.38, CHROME if c == RUBBER else OAK, axis="x", n=24, sides=4)
    m.cyl(x, r, z, 1.18 * t, 0.152, STEEL, axis="x")
    for i in range(12):
        a = tau * i / 12
        m.beam(
            (x, r, z),
            (x, r + (r - 1.8 * t) * cos(a), z + (r - 1.8 * t) * sin(a)),
            t * 0.28,
            CHROME if c == RUBBER else OAK,
            n=5,
        )


def cycles(model):
    m = model("bicycle", "公路自行车", "Road bicycle", "单车 脚踏车 bike cycle", supports=[0.956])
    for z in [-0.536, 0.536]:
        wheel(m, 0, z, 0.344, 0.024, RUBBER)
    crank = (0, 0.295, -0.087)
    neck = (0, 0.844, 0.371)
    seat = (0, 0.896, -0.22)
    for point in [seat, neck]:
        m.beam(crank, point, 0.023, TEAL)
        for s in SIDES:
            m.beam((s * 0.072, 0.344, -0.536 if point == seat else 0.536), point, 0.016, TEAL)
    m.beam(seat, neck, 0.02, TEAL)
    m.box(0, 0.925, -0.21, 0.156, 0.062, 0.274, WALNUT, bevel=0.027)
    m.beam(neck, (0, 0.99, 0.411), 0.021, STEEL)
    m.box(0, 0.99, 0.411, 0.544, 0.034, 0.043, CHROME)
    m.cyl(0.064, 0.295, -0.087, 0.102, 0.024, STEEL, axis="x")
    for s in SIDES:
        m.beam((0.064, 0.295 + s * 0.094, -0.087), (0.064, 0.344 + s * 0.039, -0.536), 0.009, STEEL)
        m.beam((s * 0.089, 0.295, -0.087), (s * 0.089, 0.295, -0.087 + s * 0.157), 0.015, STEEL)
        m.box(s * 0.119, 0.295, -0.087 + s * 0.157, 0.124, 0.028, 0.075, RUBBER)
        m.beam((s * 0.26, 0.99, 0.41), (s * 0.26, 0.926, 0.29), 0.024, WALNUT)

    for scooter in [False, True]:
        if scooter:
            m = model("scooter", "踏板车", "Motor scooter", "电动车 摩托 moped vespa", supports=[0.77])
            r, z, c = 0.235, 0.576, 0xE9A696
            m.box(0, 0.253, 0, 0.407, 0.145, 1.174, c, bevel=0.066)
            m.ball(0, 0.469, -0.454, 0.305, 0.243, 0.477, c)
            m.box(0, 0.633, 0.394, 0.482, 0.832, 0.139, c, rot=(-0.193, 0, 0), bevel=0.069)
            m.box(0, 0.705, -0.443, 0.411, 0.13, 0.651, WALNUT, bevel=0.06)
        else:
            m = model("motorbike", "巡航摩托车", "Cruiser motorcycle", "机车 motorbike", supports=[0.75])
            r, z, c = 0.339, 0.741, 0xA33735
            m.ball(0, 0.793, 0.097, 0.252, 0.195, 0.355, c)
            m.box(0, 0.691, -0.417, 0.349, 0.118, 0.61, RUBBER, bevel=0.056)
            m.cyl(0, 0.499, 0.012, 0.224, 0.478, STEEL, axis="x")
            for s in SIDES:
                m.beam((s * 0.113, r, -z), (s * 0.113, 0.512, 0.02), 0.059, RUBBER)
                m.beam((s * 0.129, r, -z), (s * 0.129, 0.684, -0.443), 0.044, CHROME)
                m.beam((s * 0.137, 0.467, 0.119), (s * 0.137, 0.856, 0.432), 0.042, STEEL)
                m.cyl(s * 0.237, 0.341, -0.367, 0.071, 1.048, CHROME, axis="z", rot=(0.082, 0, 0))
                for i in range(5):
                    m.box(s * 0.239, 0.413 + i * 0.045, 0, 0.027, 0.019, 0.275, CHROME)
        for sign in SIDES:
            wheel(m, 0, sign * z, r, r * 0.235, RUBBER)
            m.ball(0, 2 * r + 0.009, sign * z, r * 0.366, r * 0.16, r * 0.824, c)
            m.beam((sign * 0.105, r, z), (sign * 0.105, 1.027, 0.304), 0.031, CHROME)
            m.beam((sign * 0.094, 1.022, 0.309), (sign * 0.365, 1.067, 0.21), 0.027, RUBBER)
        m.box(0, 1.027, 0.307, 0.283, 0.062, 0.066, STEEL)
        m.cyl(0, 0.943, 0.438, 0.122, 0.2, c, axis="z")
        m.cyl(0, 0.943, 0.543, 0.095, 0.024, LIGHT, axis="z")


def coaches(model):
    for coach in [True, False]:
        if coach:
            m = model("carriage", "古典马车", "Horse carriage", "马车 车厢 wagon coach", supports=[1.21])
            m.box(0, 1.61, -0.327, 1.315, 1.541, 1.989, 0x743632, bevel=0.195)
            m.box(0, 2.408, -0.327, 1.521, 0.184, 2.17, WALNUT, bevel=0.088)
            m.box(0, 1.133, 1.187, 1.171, 0.154, 0.558, OAK)
            m.box(0, 1.331, 0.836, 1.135, 0.506, 0.175, WALNUT)
            for s in SIDES:
                m.box(s * 0.673, 1.828, -0.327, 0.057, 0.733, 1.69, GOLD)
                for z in [-0.906, -0.327, 0.252]:
                    m.box(s * 0.704, 1.828, z, 0.024, 0.635, 0.453, GLASS)
                m.box(s * 0.668, 1.127, -0.327, 0.046, 0.557, 0.662, OAK)
                m.box(s * 0.778, 0.815, -0.327, 0.316, 0.067, 0.724, STEEL)
                m.box(0, 1.861, -0.327 + s * 0.993, 1.021, 0.609, 0.045, GLASS)
        else:
            m = model("rickshaw", "人力黄包车", "Pulled rickshaw", "人力车 车夫 handcart", supports=[0.835])
            m.box(0, 0.775, 0, 1.02, 0.12, 0.59, RED, bevel=0.05)
            m.box(0, 1.115, -0.329, 1.01, 0.876, 0.13, RED, rot=(-0.222, 0, 0), bevel=0.05)
            m.box(0, 0.49, 0.544, 0.952, 0.098, 0.667, OAK)
            m.box(0, 1.898, -0.035, 1.282, 0.099, 1.187, 0x394252, bevel=0.047)
            for s in SIDES:
                for z in [-0.497, 0.409]:
                    m.beam((s * 0.513, 0.778, -0.157), (s * 0.549, 1.898, z), 0.024, OAK)
                m.beam((s * 0.477, 0.777, 0.196), (s * 0.477, 0.491, 0.635), 0.037, OAK)
                m.beam((s * 0.51, 0.505, 0.401), (s * 0.51, 0.037, 0.65), 0.034, STEEL)
        for z, r in [(-1.07, 0.621), (1.16, 0.488)] if coach else [(0, 0.612)]:
            x = 0.872 if coach else 0.664
            m.cyl(0, r, z, 0.071, 2 * x, STEEL, axis="x")
            m.box(0, (r + 0.888) / 2, z, 0.326, 0.888 - r, 0.21, WALNUT)
            for s in SIDES:
                wheel(m, s * x, z, r, 0.051, WALNUT)
        for s in SIDES:
            m.beam((s * 0.52, 0.739, 0), (s * 0.438, 0.859, 3.322 if coach else 2.393), 0.05, WALNUT)


def vessel(m, w, length, h, color):
    rows = []
    for scale, breadth, lift in [
        (-1, 0.68, 0.14),
        (-0.72, 0.974, 0),
        (0.2, 1, 0),
        (0.609, 0.806, 0.07),
        (0.898, 0.391, 0.216),
        (1, 0.066, 0.41),
    ]:
        rows.append((scale * length / 2, breadth * w, lift * h, h * (1 + lift * 0.39)))
    shell(m, color, rows, keel=0.414)
    shell(m, OAK, [(z, r * 0.914, t - 0.058, t + 0.032) for z, r, b, t in rows])


def watercraft(model):
    m = model("rowboat", "木桨小舟", "Rowboat", "木船 舢板 dinghy boat", supports=[0.491])
    vessel(m, 0.728, 3.676, 0.36, WALNUT)
    for z in [-0.82, 0, 0.824]:
        m.box(0, 0.441, z, 1.068, 0.1, 0.222, OAK)
    for s in SIDES:
        m.beam((s * 0.223, 0.513, -1.306), (s * 0.608, 0.449, 1.199), 0.031, CREAM)
        m.box(s * 0.573, 0.46, 0.954, 0.161, 0.044, 0.638, CREAM, rot=(0, s * 0.15, 0), bevel=0.021)

    m = model("sailboat", "单桅帆船", "Sailing yacht", "风帆 游艇 sail boat")
    vessel(m, 1.21, 6.592, 0.942, CREAM)
    m.box(0, 1.152, -0.754, 1.733, 0.404, 2.395, GLASS, bevel=0.143)
    m.box(0, 1.356, -0.754, 1.748, 0.112, 2.394, CREAM, bevel=0.052)
    m.cyl(0, 3.938, 0.389, 0.063, 6.098, CHROME, top=0.034)
    m.beam((0, 1.89, 0.389), (0, 1.89, -2.599), 0.045, CHROME)
    for z, y, c in [(-2.568, 1.923, CREAM), (2.969, 1.196, RED)]:
        m.beam((0, 6.915, 0.389), (0, 0.956, z), 0.016, STEEL)
        verts = [(x, b, a) for x in [-0.024, 0.024] for a, b in [(0.389, y), (0.389, 6.792), (z, y)]]
        faces = [(0, 1, 2), (5, 4, 3), (0, 3, 4, 1), (1, 4, 5, 2), (2, 5, 3, 0)]
        m.mesh(verts, faces if z < 0 else [tuple(reversed(f)) for f in faces], c)

    m = model("ferry", "客运渡轮", "Passenger ferry", "轮船 渡船 ship boat")
    vessel(m, 2.481, 12.609, 1.337, BLUE)
    m.box(0, 2.208, -0.704, 3.883, 1.714, 7.447, CREAM, bevel=0.157)
    m.box(0, 3.094, -0.704, 4.419, 0.201, 7.994, CREAM, bevel=0.076)
    cabin(m, 1.629, 3.173, 1.287, (0.147, 0.312, 2.604, 2.956), CREAM, [1.438])
    for s in SIDES:
        for i in range(7):
            m.box(s * 1.947, 2.413, -3.754 + i * 0.993, 0.042, 0.773, 0.818, GLASS, bevel=0.02)
        for z in [-3.539, -0.348, 2.477]:
            m.torus(s * 2.464, 0.914, z, 0.402, 0.114, RUBBER, axis="x")
        m.cyl(s * 0.897, 4.11, -2.777, 0.499, 1.874, RED)
        m.cyl(s * 0.897, 5.061, -2.777, 0.51, 0.293, STEEL)
        m.torus(s * 1.381, 2.255, 3.045, 0.414, 0.111, RED, axis="z")


def aircraft(model):
    m = model("biplane", "双翼飞机", "Biplane", "螺旋桨 飞机 aircraft plane")
    shell(
        m,
        GOLD,
        [
            (-3.266, 0.124, 0.885, 1.206),
            (-0.337, 0.456, 0.74, 1.639),
            (1.545, 0.502, 0.616, 1.648),
            (2.347, 0.422, 0.69, 1.543),
        ],
    )
    m.ball(0, 1.582, 0.092, 0.398, 0.33, 0.713, GLASS)
    m.ball(0, 1.387, -2.887, 0.077, 0.794, 0.544, RED)
    m.ball(0, 1.162, -2.831, 1.393, 0.069, 0.513, GOLD)
    for y in [0.839, 2.327]:
        m.ball(0, y, 0.523, 4.274, 0.109, 0.812, GOLD, n=24)
    for s in SIDES:
        for z in [0.132, 0.896]:
            for x in [0.536, 2.972]:
                m.beam((s * x, 0.844, z), (s * (x + 0.136), 2.33, z), 0.035, STEEL)
        m.beam((0, 0.906, 1.072), (s * 0.942, 0.282, 1.178), 0.074, STEEL)
        m.cyl(s * 0.942, 0.282, 1.178, 0.282, 0.17, RUBBER, axis="x", n=20)
    m.beam((0, 1, -2.734), (0, 0.153, -2.964), 0.051, STEEL)
    m.cyl(0, 0.153, -2.964, 0.153, 0.088, RUBBER, axis="x")
    m.cyl(0, 1.117, 2.405, 0.433, 0.29, RED, axis="z", n=20)
    m.ball(0, 1.116, 2.618, 0.114, 1.024, 0.056, WALNUT, rot=(0, 0, 0.681))
    m.ball(0, 1.117, 2.625, 0.152, 0.152, 0.167, CHROME)

    m = model("helicopter", "民用直升机", "Civil helicopter", "飞机 rotorcraft chopper")
    m.ball(0, 1.459, 0.225, 1.058, 1.079, 2.034, RED, n=20, rings=10)
    m.ball(0, 1.624, 1.187, 0.987, 0.918, 1.337, GLASS, n=16, rings=8)
    m.beam((0, 2.418, 1.723), (0, 1.004, 2.243), 0.049, CREAM)
    m.cyl(0, 1.824, -3.311, 0.135, 4.872, RED, axis="z", top=0.497, rot=(0.16, 0, 0))
    m.ball(0, 2.361, -5.49, 0.099, 0.853, 0.342, CREAM, rot=(-0.292, 0, 0))
    m.cyl(0, 2.492, -5.49, 0.105, 0.564, STEEL, axis="x")
    m.box(0.332, 2.492, -5.49, 0.106, 0.132, 1.608, RUBBER, rot=(0.617, 0, 0))
    m.cyl(0, 2.684, 0, 0.197, 0.608, STEEL)
    for i in range(2):
        m.box(0, 2.995 + i * 0.061, 0, 9.316, 0.058, 0.229, RUBBER, rot=(0, i * tau / 4, 0))
    for s in SIDES:
        m.box(s * 0.994, 0.069, 0.146, 0.129, 0.138, 3.101, STEEL, bevel=0.061)
        m.beam((s * 0.994, 0.069, 1.658), (s * 0.994, 0.25, 2.106), 0.067, STEEL)
        for z in [-0.771, 1.046]:
            m.beam((s * 0.609, 0.965, z), (s * 0.994, 0.069, z), 0.06, STEEL)
        m.box(s * 1.008, 1.717, -0.165, 0.09, 0.694, 0.692, GLASS, bevel=0.044)


def build(model):
    cars(model)
    commercial(model)
    cycles(model)
    coaches(model)
    watercraft(model)
    aircraft(model)
