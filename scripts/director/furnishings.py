"""Movable home and office furniture, with dimensions in metres."""

from itertools import pairwise
from math import cos, sin, tau

oak, walnut, bark = 0xD8AA75, 0x995D3D, 0x523830
cream, sand, gold = 0xF8ECD6, 0xD7C4AA, 0xD59A49
iron, steel, silver = 0x30333B, 0x566272, 0xABBDC3
teal, mint, clay, blue = 0x337678, 0x87B5A7, 0xC65D41, 0x425F86
sides = (-1, 1)


def feet(m, x, z, h, c=walnut, width=0.05, spread=0):
    for i in sides:
        for j in sides:
            m.beam((i * (x + spread), width / 2, j * (z + spread)), (i * x, h, j * z), width / 2, c)
            m.cyl(i * (x + spread), width / 2, j * (z + spread), width / 2, width, c, n=8)


def radial(n, radius):
    for i in range(n):
        a = tau * i / n
        yield radius * sin(a), radius * cos(a)


def drawer(m, x, y, z, w, h, color):
    m.box(x, y, z, w, h, 0.027, color, bevel=0.005)
    m.box(x, y + 0.2 * h, z + 0.026, min(0.16, w * 0.4), 0.019, 0.036, gold, bevel=0.004)


def build(model):
    m = model(
        "task_chair",
        "人体工学转椅",
        "Ergonomic task chair",
        "办公椅 滚轮 电脑 swivel office",
        supports=[0.49],
    )
    for x, z in radial(5, 0.29):
        m.beam((0, 0.15, 0), (x, 0.08, z), 0.023, steel)
        m.cyl(x, 0.04, z, 0.04, 0.038, iron, axis="x")
    m.cyl(0, 0.27, 0, 0.041, 0.31, iron)
    m.cyl(0, 0.355, 0, 0.03, 0.15, silver)
    m.box(0, 0.445, 0, 0.52, 0.09, 0.49, steel, bevel=0.035)
    m.box(0, 0.725, -0.225, 0.47, 0.51, 0.082, iron, rot=(-0.12, 0, 0), bevel=0.03)
    m.box(0, 1.02, -0.27, 0.3, 0.14, 0.12, steel, bevel=0.045)
    for x in sides:
        m.box(0.256 * x, 0.55, 0, 0.035, 0.22, 0.04, iron)
        m.box(0.256 * x, 0.66, 0, 0.065, 0.035, 0.26, steel, bevel=0.012)
    for i in range(5):
        m.box(0, 0.62 + 0.061 * i, -0.166 - 0.0073 * i, 0.36, 0.014, 0.021, steel)

    m = model("wingback", "耳翼扶手椅", "Wingback armchair", "单人沙发 客厅 lounge seat", supports=[0.45])
    feet(m, 0.29, 0.29, 0.22, spread=0.05)
    m.box(0, 0.25, 0, 0.77, 0.16, 0.76, bark, bevel=0.04)
    m.box(0, 0.375, 0.04, 0.67, 0.15, 0.68, teal, bevel=0.054)
    m.box(0, 0.71, -0.316, 0.77, 0.84, 0.18, teal, rot=(-0.09, 0, 0), bevel=0.07)
    for i in sides:
        m.box(0.36 * i, 0.516, 0, 0.128, 0.35, 0.78, teal, bevel=0.058)
        m.box(0.347 * i, 0.871, -0.22, 0.125, 0.47, 0.36, teal, bevel=0.054)
        for j in sides:
            m.ball(i * 0.134, 0.79 + 0.09 * j, -0.23 - 0.009 * j, 0.023, 0.023, 0.018, mint, n=8, rings=4)

    m = model("rocker", "木摇椅", "Wooden rocking chair", "摇椅 休闲 rocker seat", supports=[0.43])
    m.box(0, 0.402, 0, 0.56, 0.056, 0.51, oak, bevel=0.018)
    for s in sides:
        x = 0.238 * s
        for k in range(-4, 4):
            m.beam(
                (x, 0.025 + 0.009 * k * k, k * 0.132),
                (x, 0.025 + 0.009 * (k + 1) ** 2, (k + 1) * 0.132),
                0.025,
                walnut,
            )
        for j in sides:
            m.beam((x, 0.05, j * 0.222), (x, 0.637, j * 0.15), 0.022, walnut)
        m.box(x, 0.65, 0, 0.075, 0.04, 0.46, oak, bevel=0.014)
    for i in range(-3, 4):
        m.beam((0.075 * i, 0.41, -0.22), (0.082 * i, 0.99, -0.39), 0.018, walnut)
    m.box(0, 1, -0.39, 0.59, 0.12, 0.055, oak, rot=(-0.27, 0, 0), bevel=0.02)

    m = model("bar_stool", "旋转吧椅", "Swivel bar stool", "高脚凳 酒吧 bar seat", supports=[0.77])
    m.cyl(0, 0.03, 0, 0.226, 0.06, steel, top=0.115, n=20)
    m.cyl(0, 0.387, 0, 0.038, 0.68, silver)
    m.cyl(0, 0.72, 0, 0.201, 0.1, clay, n=20)
    m.box(0, 0.812, -0.163, 0.293, 0.205, 0.077, clay, bevel=0.029)
    m.torus(0, 0.268, 0, 0.157, 0.014, steel)
    m.cyl(0, 0.268, 0, 0.013, 0.32, steel, axis="z")

    m = model("pouf", "软包脚凳", "Upholstered pouf", "圆墩 换鞋 ottoman footstool", supports=[0.39])
    for y, r, h, c in [
        (0.037, 0.212, 0.074, bark),
        (0.181, 0.281, 0.23, clay),
        (0.301, 0.28, 0.018, gold),
        (0.35, 0.286, 0.08, clay),
    ]:
        m.cyl(0, y, 0, r, h, c, n=24)
    for x, z in radial(18, 0.273):
        m.cyl(x, 0.181, z, 0.014, 0.21, 0xA34732, n=6)

    m = model("folding_chair", "折叠椅", "Folding chair", "活动 金属 会议 foldable seat", supports=[0.46])
    for s in sides:
        x = 0.214 * s
        m.beam((x, 0.017, 0.255), (x, 0.828, -0.235), 0.017, silver)
        m.beam((x, 0.017, -0.24), (x, 0.438, 0.183), 0.017, silver)
        m.cyl(x, 0.314, 0.075, 0.032, 0.05, iron, axis="x")
    for z in (-0.14, 0.14):
        m.cyl(0, 0.12, z, 0.017, 0.43, silver, axis="x")
    m.box(0, 0.43, 0, 0.452, 0.06, 0.4, blue, bevel=0.018)
    m.box(0, 0.758, -0.194, 0.465, 0.168, 0.052, blue, rot=(-0.45, 0, 0), bevel=0.022)

    m = model("chaise", "贵妃榻", "Chaise longue", "躺椅 沙发 daybed lounge", supports=[0.425])
    feet(m, 0.73, 0.28, 0.23, bark, 0.07)
    m.box(0, 0.255, 0, 1.66, 0.14, 0.72, walnut, bevel=0.041)
    m.box(0.143, 0.375, 0, 1.365, 0.1, 0.712, mint, bevel=0.04)
    m.box(-0.695, 0.536, 0, 0.49, 0.145, 0.71, mint, rot=(0, 0, -0.87), bevel=0.064)
    m.cyl(-0.596, 0.64, 0, 0.103, 0.635, cream, axis="z", n=16)
    for i in sides:
        m.cyl(-0.596, 0.64, 0.319 * i, 0.035, 0.01, gold, axis="z")

    m = model(
        "sectional", "转角沙发", "L-shaped sectional", "客厅 多人 sofa couch corner", supports=[0.445]
    )
    for x, depth in [(-0.78, 1.65), (0, 0.86), (0.78, 0.86)]:
        z = depth / 2 - 0.43
        m.box(x, 0.153, z, 0.761, 0.306, depth, steel, bevel=0.026)
        m.box(x, 0.365, z + 0.088, 0.769, 0.16, depth - 0.181, blue, bevel=0.048)
        m.box(x, 0.59, -0.31, 0.769, 0.588, 0.216, blue, rot=(-0.09, 0, 0), bevel=0.052)
    for s in sides:
        m.box(s * 1.23, 0.344, 0, 0.16, 0.608, 0.86, blue, bevel=0.056)
        m.box(
            s * 0.928,
            0.611,
            -0.055,
            0.363,
            0.34,
            0.167,
            cream if s == 1 else gold,
            rot=(-0.24, 0.34 * s, 0.13 * s),
            bevel=0.065,
        )

    m = model("beanbag", "懒人沙发", "Beanbag", "软座 地垫 bean bag chair")
    m.ball(0, 0.214, 0, 0.44, 0.214, 0.452, gold, n=16)
    m.ball(0, 0.394, -0.221, 0.386, 0.31, 0.209, gold, rot=(-0.32, 0, 0))
    m.torus(0, 0.18, 0, 0.439, 0.012, clay, n=16)
    m.box(0.424, 0.19, 0.105, 0.064, 0.06, 0.09, cream, rot=(0, -0.24, 0))

    m = model(
        "reading_bench",
        "窗台阅读凳",
        "Cubby reading bench",
        "储物 飘窗 换鞋 seat storage",
        supports=[0.069, 0.47],
    )
    for y in (0.039, 0.351):
        m.box(0, y, 0, 1.45, 0.06, 0.512, oak)
    for x in (-0.7, -0.23, 0.23, 0.7):
        m.box(x, 0.188, 0, 0.05, 0.376, 0.51, walnut)
    m.box(0, 0.425, 0, 1.446, 0.09, 0.5, mint, bevel=0.038)
    for i in sides:
        m.box(0.468 * i, 0.19, 0, 0.383, 0.244, 0.45, sand, bevel=0.024)
        m.box(0.468 * i, 0.23, 0.225, 0.114, 0.031, 0.01, bark, bevel=0.004)

    m = model(
        "standing_desk",
        "升降工作台",
        "Standing desk",
        "办公桌 电脑桌 adjustable office workstation",
        supports=[1.08],
    )
    m.box(0, 1.053, 0, 1.48, 0.054, 0.742, oak, bevel=0.014)
    for s in sides:
        x = s * 0.581
        m.box(x, 0.03, 0, 0.098, 0.06, 0.687, steel, bevel=0.012)
        m.box(x, 0.337, 0, 0.086, 0.57, 0.144, steel)
        m.box(x, 0.82, 0, 0.07, 0.428, 0.124, silver)
        m.box(x, 1, 0, 0.108, 0.059, 0.647, steel)
    m.box(0, 0.948, 0, 1.18, 0.092, 0.08, iron)
    m.box(0.45, 1.004, 0.35, 0.138, 0.044, 0.061, iron)
    for x in (0.421, 0.466):
        m.cyl(x, 1.005, 0.382, 0.01, 0.007, mint, axis="z")

    m = model(
        "executive_desk", "经理办公桌", "Executive desk", "老板桌 写字台 office drawers", supports=[0.765]
    )
    m.box(0, 0.729, 0, 1.91, 0.072, 0.86, walnut, bevel=0.012)
    m.box(0, 0.423, -0.326, 1, 0.54, 0.068, bark)
    for i in sides:
        x = i * 0.665
        m.box(x, 0.35, 0, 0.454, 0.7, 0.693, bark)
        for j in range(3):
            drawer(m, x, 0.154 + j * 0.208, 0.359, 0.433, 0.197, walnut)
    m.box(0, 0.684, 0.12, 0.869, 0.081, 0.405, walnut)
    m.box(0, 0.68, 0.33, 0.27, 0.017, 0.028, gold)

    m = model("corner_desk", "转角办公桌", "Corner workstation", "L型 电脑桌 desk office", supports=[0.745])
    m.box(0, 0.719, -0.48, 1.695, 0.052, 0.734, cream, bevel=0.009)
    m.box(-0.504, 0.719, 0.386, 0.687, 0.052, 1, cream, bevel=0.009)
    for x, z, w, d in [
        (0.767, -0.48, 0.05, 0.68),
        (-0.737, -0.477, 0.054, 0.65),
        (-0.505, 0.801, 0.62, 0.05),
    ]:
        m.box(x, 0.35, z, w, 0.7, d, teal)
    m.box(0, 0.846, -0.82, 1.69, 0.396, 0.044, mint)
    m.box(-0.827, 0.846, 0.043, 0.044, 0.396, 1.68, mint)

    m = model("console", "玄关桌", "Entry console", "条案 走廊 玄关 hallway table", supports=[0.168, 0.85])
    feet(m, 0.575, 0.146, 0.806, bark)
    m.box(0, 0.144, 0, 1.19, 0.048, 0.33, oak)
    m.box(0, 0.825, 0, 1.297, 0.05, 0.412, walnut)
    m.box(0, 0.729, 0, 1.21, 0.15, 0.36, bark)
    for s in sides:
        drawer(m, 0.298 * s, 0.727, 0.188, 0.581, 0.135, oak)

    m = model(
        "pedestal_table", "郁金香圆桌", "Tulip table", "圆桌 餐桌 洽谈 bistro pedestal", supports=[0.741]
    )
    m.cyl(0, 0.052, 0, 0.314, 0.104, cream, top=0.096, n=24)
    m.cyl(0, 0.364, 0, 0.096, 0.521, cream, top=0.041, n=24)
    m.cyl(0, 0.656, 0, 0.041, 0.08, cream, top=0.191, n=24)
    m.cyl(0, 0.718, 0, 0.502, 0.046, oak, n=32)

    m = model(
        "nesting_tables",
        "子母边几",
        "Nested side tables",
        "圆几 茶几 nesting end tables",
        supports=[0.358, 0.521],
    )
    for x, y, r, c in [(-0.207, 0.521, 0.336, teal), (0.262, 0.358, 0.239, cream)]:
        for dx, dz in radial(3, r * 0.81):
            m.beam((x + dx, 0.016, dz), (x + dx, y - 0.02, dz), 0.016, gold)
        m.torus(x, 0.016, 0, r * 0.81, 0.016, gold)
        m.cyl(x, y - 0.018, 0, r, 0.036, c, n=24)

    m = model("media_unit", "电视地柜", "Media console", "客厅 电视柜 TV stand", supports=[0.15, 0.476])
    feet(m, 0.826, 0.157, 0.126, iron)
    for y in (0.126, 0.452):
        m.box(0, y, 0, 1.846, 0.048, 0.458, walnut)
    for x in (-0.9, -0.327, 0.327, 0.9):
        m.box(x, 0.29, 0, 0.043, 0.31, 0.432, bark)
    for s in sides:
        for i in range(12):
            m.box(s * (0.351 + 0.046 * i), 0.29, 0.215, 0.038, 0.28, 0.035, oak)
    m.box(0, 0.292, 0, 0.632, 0.026, 0.403, bark)

    m = model(
        "glass_case",
        "玻璃展示柜",
        "Glass display cabinet",
        "陈列 展柜 display shelves",
        supports=[0.216, 0.609, 1.002, 1.395],
    )
    m.box(0, 0.108, 0, 0.795, 0.216, 0.438, bark)
    m.box(0, 1, -0.199, 0.757, 1.572, 0.032, sand)
    m.box(0, 1.799, 0, 0.795, 0.064, 0.438, walnut)
    for s in sides:
        for j in sides:
            m.box(s * 0.36, 1, j * 0.188, 0.048, 1.58, 0.048, walnut)
        m.box(s * 0.024, 0.987, 0.193, 0.033, 1.568, 0.031, walnut)
        m.cyl(s * 0.046, 0.945, 0.236, 0.015, 0.144, gold)
        m.box(s * 0.046, 0.945, 0.217, 0.018, 0.028, 0.044, gold)
    for y in (0.609, 1.002, 1.395):
        m.box(0, y - 0.014, 0, 0.722, 0.028, 0.368, 0xA2D3D8)

    m = model(
        "record_cabinet", "黑胶唱片柜", "Record cabinet", "唱片机 收纳 音乐 vinyl player", supports=[0.196]
    )
    feet(m, 0.387, 0.163, 0.166, spread=0.048)
    m.box(0, 0.173, 0, 0.93, 0.046, 0.44, oak)
    m.box(0, 0.574, 0, 0.93, 0.048, 0.44, oak)
    for x in (-0.445, 0, 0.445):
        m.box(x, 0.374, 0, 0.04, 0.36, 0.431, walnut)
    for i in range(15):
        m.box(-0.397 + i * 0.023, 0.36, 0.026, 0.021, 0.328, 0.348, [teal, clay, bark, sand, blue][i % 5])
    m.box(-0.11, 0.638, 0, 0.528, 0.08, 0.401, bark, bevel=0.013)
    m.cyl(-0.162, 0.688, 0, 0.164, 0.021, iron, n=24)
    m.cyl(-0.162, 0.702, 0, 0.048, 0.008, clay)
    m.beam((0.087, 0.687, -0.14), (0.015, 0.713, 0.103), 0.012, silver)

    m = model(
        "shoe_cabinet", "翻斗鞋柜", "Tilt-out shoe cabinet", "玄关 收纳 shoe storage", supports=[1.125]
    )
    m.box(0, 0.544, 0, 0.921, 1.088, 0.291, walnut)
    for i in range(3):
        m.box(0, 0.226 + i * 0.34, 0.164, 0.892, 0.324, 0.044, cream, bevel=0.012)
        m.box(0, 0.34 + i * 0.34, 0.199, 0.37, 0.027, 0.037, oak)
    m.box(0, 1.098, 0, 0.946, 0.054, 0.354, oak, bevel=0.012)

    m = model("coat_tree", "树形衣帽架", "Coat tree", "衣架 门厅 hat rack hanger")
    m.cyl(0, 0.035, 0, 0.246, 0.07, walnut, top=0.183)
    m.cyl(0, 0.902, 0, 0.037, 1.704, oak)
    for i, (x, z) in enumerate(radial(6, 0.218)):
        y = 1.37 + 0.097 * i
        m.beam((0, y - 0.201, 0), (x, y, z), 0.021, oak)
        m.ball(x, y, z, 0.036, 0.036, 0.036, walnut, n=8, rings=4)

    m = model("garment_rail", "移动挂衣架", "Rolling garment rack", "服装 衣架 衣帽间 clothes rail")
    for x in (-0.574, 0.574):
        for z in (-0.219, 0.219):
            m.cyl(x, 0.038, z, 0.038, 0.034, iron, axis="x")
        m.box(x, 0.088, 0, 0.058, 0.048, 0.522, iron)
        m.cyl(x, 0.884, 0, 0.021, 1.552, silver)
    m.cyl(0, 1.65, 0, 0.023, 1.254, silver, axis="x")
    for j in range(-2, 3):
        m.box(0, 0.129, 0.089 * j, 1.126, 0.034, 0.066, oak)

    m = model(
        "ladder_shelf",
        "梯形置物架",
        "Leaning ladder shelf",
        "花架 书架 shelves ladder",
        supports=[0.184, 0.548, 0.912, 1.276, 1.64],
    )
    for s in sides:
        m.beam((0.351 * s, 0.025, 0.232), (0.351 * s, 1.73, -0.111), 0.025, bark)
        m.box(0.351 * s, 0.862, -0.212, 0.05, 1.724, 0.05, bark)
    for j in range(5):
        d = 0.498 - 0.071 * j
        m.box(0, 0.163 + 0.364 * j, d / 2 - 0.246, 0.744, 0.042, d, oak)
        m.box(0, 0.215 + 0.364 * j, -0.228, 0.682, 0.084, 0.028, walnut)

    m = model("bookcase", "满架藏书", "Stocked bookcase", "家庭 图书馆 书架 books library")
    m.box(0, 0.956, -0.141, 1.122, 1.912, 0.036, walnut)
    for s in sides:
        m.box(s * 0.546, 0.955, 0, 0.04, 1.91, 0.336, bark)
    for j in range(6):
        m.box(0, 0.044 + 0.37 * j, 0, 1.096, 0.044, 0.334, oak)
        if j == 5:
            break
        for i in range(17):
            h = 0.222 + 0.019 * ((i * 3 + j) % 6)
            x = -0.49 + 0.061 * i
            m.box(
                x,
                0.066 + 0.37 * j + h / 2,
                0.016,
                0.057,
                h,
                0.261,
                (teal, clay, blue, cream, bark, walnut)[(i + j * 3) % 6],
            )
            m.box(x, 0.038 + 0.37 * j + h, 0.148, 0.053, 0.014, 0.006, sand)

    m = model("bunk_bed", "双层床", "Bunk bed", "宿舍 上下铺 dorm bunk", supports=[0.462, 1.506])
    for i in sides:
        for j in sides:
            m.box(i * 0.51, 0.9, j * 0.986, 0.075, 1.8, 0.072, walnut)
        m.box(i * 0.51, 1.732, -0.185, 0.041, 0.13, 1.57, oak)
        m.box(0, 1.732, i * 0.984, 1.033, 0.133, 0.045, oak)
    for y in (0.32, 1.364):
        m.box(0, y - 0.052, 0, 1.07, 0.104, 1.996, oak)
        m.box(0, y + 0.071, 0, 0.959, 0.142, 1.953, cream, bevel=0.045)
        m.box(0, y + 0.188, -0.726, 0.645, 0.093, 0.32, mint, bevel=0.041)
    for z in (0.563, 0.923):
        m.box(0.554, 0.766, z, 0.049, 1.532, 0.046, walnut)
    for k in range(5):
        m.cyl(0.561, 0.251 + 0.271 * k, 0.743, 0.021, 0.39, oak, axis="z")

    m = model("crib", "婴儿床", "Baby crib", "婴儿房 摇篮 nursery cot", supports=[0.378])
    feet(m, 0.351, 0.603, 0.22, oak, 0.058)
    m.box(0, 0.248, 0, 0.76, 0.121, 1.284, oak)
    m.box(0, 0.339, 0, 0.691, 0.078, 1.201, cream, bevel=0.024)
    for s in sides:
        m.box(0, 0.582, s * 0.614, 0.754, 0.808, 0.05, mint, bevel=0.021)
        m.box(0.351 * s, 0.868, 0, 0.059, 0.061, 1.276, oak, bevel=0.019)
        for k in range(-7, 8):
            m.cyl(s * 0.351, 0.557, 0.077 * k, 0.014, 0.578, cream, n=8)

    m = model("nightstand", "床头柜", "Bedside drawer", "卧室 边柜 bedside table", supports=[0.129, 0.54])
    for s in sides:
        m.box(s * 0.232, 0.27, 0, 0.044, 0.54, 0.4, walnut)
    m.box(0, 0.106, 0, 0.461, 0.046, 0.398, oak)
    m.box(0, 0.402, 0, 0.444, 0.196, 0.384, bark)
    drawer(m, 0, 0.4, 0.2, 0.421, 0.174, oak)
    m.box(0, 0.52, 0, 0.526, 0.04, 0.431, cream, bevel=0.01)

    m = model("vanity", "圆镜梳妆台", "Dressing table", "化妆台 卧室 mirror vanity desk", supports=[0.781])
    feet(m, 0.493, 0.173, 0.639, walnut, spread=0.036)
    m.box(0, 0.697, 0, 1.113, 0.168, 0.477, cream, bevel=0.02)
    for i in (-1, 0, 1):
        drawer(m, i * 0.36, 0.695, 0.239, 0.35, 0.122, oak)
    m.box(0, 0.904, -0.217, 0.106, 0.252, 0.026, gold)
    m.cyl(0, 1.147, -0.207, 0.314, 0.036, silver, axis="z", n=32)
    m.torus(0, 1.147, -0.207, 0.316, 0.024, gold, axis="z", n=32)

    m = model("cheval_mirror", "落地穿衣镜", "Standing mirror", "全身镜 卧室 floor mirror")
    for s in sides:
        m.box(s * 0.334, 0.03, 0, 0.078, 0.06, 0.51, walnut)
        m.box(s * 0.334, 0.534, 0, 0.058, 0.961, 0.048, oak)
        m.cyl(s * 0.323, 0.947, 0, 0.044, 0.124, gold, axis="x")
    m.box(0, 0.946, 0, 0.569, 1.641, 0.071, walnut, rot=(-0.122, 0, 0), bevel=0.029)
    m.box(0, 0.951, 0.037, 0.505, 1.577, 0.014, silver, rot=(-0.122, 0, 0), bevel=0.006)
    m.box(0, 0.108, 0, 0.644, 0.049, 0.104, oak)

    m = model("dresser", "五斗橱", "Chest of drawers", "卧室 收纳 斗柜 dresser", supports=[1.214])
    feet(m, 0.446, 0.198, 0.146, bark, 0.073)
    m.box(0, 0.645, 0, 1.022, 1.042, 0.485, walnut)
    for i in range(5):
        y = 0.244 + 0.201 * i
        m.box(0, y, 0.25, 0.98, 0.186, 0.045, oak, bevel=0.01)
        for s in sides:
            m.cyl(0.268 * s, y, 0.285, 0.024, 0.044, gold, axis="z")
    m.box(0, 1.19, 0, 1.064, 0.048, 0.544, bark)

    m = model("task_light", "折臂台灯", "Articulated desk lamp", "阅读 办公灯 drafting light")
    m.cyl(0, 0.021, 0, 0.112, 0.042, teal, n=20)
    p = [(0, 0.051, 0), (-0.164, 0.354, 0), (0.076, 0.493, 0)]
    for x, y, z in p:
        m.cyl(x, y, z, 0.032, 0.083, gold, axis="z")
    for s in sides:
        for a, b in pairwise(p):
            m.beam((*a[:2], 0.028 * s), (*b[:2], 0.028 * s), 0.01, teal)
    m.cyl(0.121, 0.435, 0, 0.109, 0.165, teal, top=0.037, rot=(0, 0, 0.671), n=20)
    m.ball(0.173, 0.37, 0, 0.046, 0.046, 0.046, cream)

    m = model("bedside_lamp", "床头灯", "Bedside lamp", "陶瓷 台灯 卧室 night lamp")
    m.cyl(0, 0.016, 0, 0.088, 0.032, gold)
    m.ball(0, 0.121, 0, 0.11, 0.108, 0.11, blue, n=16)
    m.cyl(0, 0.237, 0, 0.03, 0.126, gold)
    m.cyl(0, 0.344, 0, 0.174, 0.201, cream, top=0.118, n=20)
    for y, r in [(0.247, 0.173), (0.441, 0.119)]:
        m.torus(0, y, 0, r, 0.007, gold, n=20)

    m = model("pendant", "工业吊灯", "Industrial pendant", "吧台 灯具 悬挂 ceiling light")
    m.cyl(0, 0.774, 0, 0.07, 0.048, iron)
    m.cyl(0, 0.501, 0, 0.008, 0.56, iron)
    m.cyl(0, 0.221, 0, 0.063, 0.119, gold)
    m.cyl(0, 0.125, 0, 0.235, 0.142, teal, top=0.073, n=24)
    m.ball(0, 0.069, 0, 0.067, 0.069, 0.067, cream)
    m.torus(0, 0.055, 0, 0.231, 0.008, gold, n=24)

    m = model("chandelier", "多头枝形吊灯", "Globe chandelier", "客厅 灯具 ceiling fixture")
    m.cyl(0, 0.675, 0, 0.106, 0.05, gold)
    m.cyl(0, 0.394, 0, 0.023, 0.582, bark)
    m.cyl(0, 0.143, 0, 0.066, 0.138, gold)
    for i, (x, z) in enumerate(radial(6, 0.398)):
        y = 0.126 + 0.046 * (i % 2)
        m.beam((0, y, 0), (x, y, z), 0.015, gold)
        m.cyl(x, y + 0.042, z, 0.043, 0.104, gold)
        m.ball(x, y + 0.159, z, 0.104, 0.104, 0.104, cream, n=10)

    m = model("sconce", "双头壁灯", "Twin wall sconce", "墙灯 走廊 wall light")
    m.box(0, 0.175, 0, 0.115, 0.287, 0.04, iron, bevel=0.017)
    m.box(0, 0.175, 0.082, 0.055, 0.046, 0.147, gold)
    m.cyl(0, 0.175, 0.148, 0.051, 0.133, gold)
    for y in (0.062, 0.288):
        m.cyl(0, y, 0.148, 0.067, 0.124, cream, n=16)
        m.torus(0, y, 0.148, 0.068, 0.005, sand)

    m = model("fan", "落地电扇", "Pedestal fan", "风扇 家电 standing fan")
    m.cyl(0, 0.036, 0, 0.246, 0.072, teal, top=0.186, n=20)
    m.cyl(0, 0.529, 0, 0.032, 1.024, silver)
    m.cyl(0, 1.118, 0, 0.11, 0.224, teal, axis="z")
    for i in range(3):
        a = tau * i / 3
        m.ball(0.131 * sin(a), 1.118 + 0.131 * cos(a), 0.12, 0.081, 0.128, 0.017, mint, rot=(0, 0, -a))
    for z in (0.086, 0.163):
        m.torus(0, 1.118, z, 0.283, 0.01, steel, axis="z", n=24)
    for x, y in radial(12, 0.283):
        m.beam((0, 1.118, 0.192), (x, 1.118 + y, 0.163), 0.005, silver, n=6)
        m.beam((x, 1.118 + y, 0.163), (x, 1.118 + y, 0.086), 0.005, steel, n=6)
    m.cyl(0, 1.118, 0.162, 0.062, 0.082, teal, axis="z")

    m = model("radiogram", "复古收音机", "Vintage radio", "音响 广播 retro speaker")
    m.box(0, 0.154, 0, 0.491, 0.308, 0.186, walnut, bevel=0.034)
    m.box(-0.085, 0.154, 0.094, 0.265, 0.244, 0.02, bark, bevel=0.008)
    for k in range(9):
        m.box(-0.085, 0.052 + 0.025 * k, 0.109, 0.247, 0.014, 0.018, oak)
    m.box(0.139, 0.21, 0.096, 0.144, 0.074, 0.024, sand)
    m.box(0.126, 0.21, 0.111, 0.008, 0.057, 0.008, clay)
    for x in (0.099, 0.176):
        m.cyl(x, 0.097, 0.108, 0.032, 0.048, gold, axis="z")
    m.beam((0.166, 0.298, -0.028), (0.402, 0.696, -0.028), 0.005, silver)

    m = model("speaker", "落地音箱", "Tower loudspeaker", "音响 家庭影院 hifi audio")
    m.box(0, 0.028, 0, 0.361, 0.056, 0.422, bark)
    m.box(0, 0.547, 0, 0.312, 0.984, 0.371, walnut, bevel=0.014)
    m.box(0, 0.552, 0.183, 0.281, 0.947, 0.031, iron)
    for y, r in [(0.241, 0.118), (0.527, 0.118), (0.809, 0.067)]:
        m.cyl(0, y, 0.204, r, 0.022, steel, axis="z", n=20)
        m.torus(0, y, 0.218, r, 0.012, silver, axis="z", n=20)
        m.ball(0, y, 0.22, r * 0.44, r * 0.44, r * 0.24, iron, n=10, rings=4)

    m = model("printer", "办公打印机", "Office printer", "扫描 复印 设备 copier scanner")
    m.box(0, 0.144, 0, 0.532, 0.288, 0.416, cream, bevel=0.025)
    m.box(0, 0.315, 0, 0.534, 0.06, 0.42, steel, bevel=0.016)
    m.box(0, 0.352, -0.018, 0.474, 0.036, 0.329, silver, bevel=0.012)
    m.box(0, 0.119, 0.211, 0.459, 0.115, 0.021, iron)
    m.box(0, 0.067, 0.302, 0.461, 0.022, 0.208, steel)
    m.box(0, 0.081, 0.292, 0.294, 0.01, 0.189, cream)
    for i, c in enumerate((mint, clay)):
        m.cyl(0.154 + 0.048 * i, 0.237, 0.209, 0.014, 0.018, c, axis="z")

    m = model("wall_clock", "挂钟", "Wall clock", "时间 钟表 analog clock")
    m.cyl(0, 0.222, 0, 0.222, 0.056, teal, axis="z", n=32)
    m.cyl(0, 0.222, 0.028, 0.205, 0.012, cream, axis="z", n=32)
    for x, y in radial(12, 0.181):
        m.beam((x, 0.222 + y, 0.036), (x * 0.88, 0.222 + y * 0.88, 0.036), 0.006, iron)
    m.beam((0, 0.222, 0.04), (-0.087, 0.273, 0.04), 0.01, iron)
    m.beam((0, 0.222, 0.048), (0.124, 0.29, 0.048), 0.007, iron)
    m.cyl(0, 0.222, 0.045, 0.016, 0.03, clay, axis="z")
