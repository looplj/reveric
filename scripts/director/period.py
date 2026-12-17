"""Period furniture with timber joinery, curved rails and inset panels."""

from itertools import pairwise
from math import cos, pi, sin

DARK, ROSE, ELM, CANE = 0x512F27, 0x824733, 0xB97844, 0xE1B975
RED, GOLD, BRASS, JADE = 0xA1332A, 0xDAA64D, 0xB68848, 0x44776B
PAPER, SILK, INK, STONE = 0xF8E4B8, 0xD17D58, 0x373637, 0xABC6BF
SIDES = (-1, 1)


def _frame(m, w, d, h, wood=ROSE, inset=ELM, *, y=0, leg=0.052, rail=True):
    """Build a mortised apron and inset top. The surface ends at y + h."""
    dx, dz = w / 2 - leg, d / 2 - leg
    for side in SIDES:
        x, z = dx * side, dz * side
        for end in SIDES:
            m.box(x, y + h / 2 - 0.025, dz * end, leg, h - 0.05, leg, wood)
            m.box(x, y + 0.035, dz * end, leg * 1.17, 0.07, leg * 1.17, DARK)
        m.box(0, y + h - 0.085, z, dx * 2, 0.082, leg * 0.72, wood)
        m.box(x, y + h - 0.085, 0, leg * 0.72, 0.082, dz * 2, wood)
        if rail:
            m.box(0, y + h * 0.26, z, dx * 2, 0.032, leg * 0.6, wood)
            m.box(x, y + h * 0.31, 0, leg * 0.6, 0.032, dz * 2, wood)
    m.box(0, y + h - 0.027, 0, w, 0.05, d, wood)
    m.box(0, y + h - 0.008, 0, w - 0.092, 0.016, d - 0.092, inset)


def _panel(m, x, y, z, w, h, wood=ROSE, inset=ELM):
    m.box(x, y, z, w, h, 0.04, wood)
    m.box(x, y, z + 0.02, w - 0.07, h - 0.07, 0.02, inset)


def _pull(m, x, y, z, r=0.032):
    if r < 0.033:
        m.cyl(x, y, z + 0.018, r * 0.69, 0.046, BRASS, axis="z", n=8, top=r)
        return
    m.cyl(x, y + r, z + 0.014, r * 0.62, 0.04, BRASS, axis="z", n=8)
    m.torus(x, y, z + 0.033, r, r * 0.19, GOLD, axis="z", n=10, sides=4)


def _back(m, height, top, w, d, wood=ROSE):
    for side in SIDES:
        m.cyl(side * (w / 2 - 0.05), (height + top) / 2, -d / 2 + 0.05, 0.028, top - height, wood)
    _panel(m, 0, (height + top) / 2, -d / 2 + 0.05, w * 0.43, top - height, wood)
    m.cyl(0, top, -d / 2 + 0.05, 0.036, w + 0.12, wood, axis="x")
    m.cyl(0, top - 0.13, -d / 2 + 0.089, 0.063, 0.023, BRASS, axis="z")


def _arms(m, w, d, y, rise, wood=ROSE):
    for side in SIDES:
        x = side * (w / 2 - 0.05)
        m.cyl(x, y + rise / 2, d / 2 - 0.07, 0.026, rise, wood)
        m.box(x, y + rise, 0, 0.068, 0.04, d - 0.02, wood, bevel=0.014)


def _slats(m, x, y, z, w, h, n, wood=ROSE):
    for i in range(n):
        m.box(x + w * ((i + 0.5) / n - 0.5), y, z, 0.026, h, 0.026, wood)
    for side in SIDES:
        m.box(x, y + side * h / 2, z, w, 0.034, 0.041, wood)


def _chest(m, w, h, d, wood=ROSE):
    m.box(0, (h + 0.1) / 2, 0, w, h - 0.14, d, wood)
    for y in (0.137, h - 0.026):
        m.box(0, y, 0, w + 0.065, 0.052, d + 0.062, DARK)
    for side in SIDES:
        for end in SIDES:
            m.box(side * (w / 2 - 0.06), 0.06, end * (d / 2 - 0.06), 0.078, 0.12, 0.078, wood)


def _drawers(m, w, bottom, top, front, columns, rows):
    width, height = w / columns, (top - bottom) / rows
    for i in range(columns):
        for j in range(rows):
            x = (i + 0.5) * width - w / 2
            y = bottom + (j + 0.5) * height
            m.box(x, y, front + 0.015, width - 0.01, height - 0.009, 0.042, ELM if j % 2 else ROSE)
            _pull(m, x, y - 0.015, front + 0.036, min(0.036, height * 0.16))


def _mirror(m, y, z, r):
    m.cyl(0, y, z, r, 0.051, ROSE, axis="z", n=24)
    m.cyl(0, y, z + 0.029, r * 0.91, 0.021, BRASS, axis="z", n=24)
    m.cyl(0, y, z + 0.043, r * 0.81, 0.018, STONE, axis="z", n=24)


def _bed(m, w, d, h):
    _frame(m, w, d, h - 0.06, leg=0.082)
    m.box(0, h - 0.03, 0, w - 0.16, 0.06, d - 0.16, CANE, bevel=0.024)
    m.cyl(-w / 2 + 0.23, h + 0.09, 0, 0.102, d * 0.61, JADE, axis="z")
    for side in SIDES:
        m.cyl(-w / 2 + 0.23, h + 0.09, side * d * 0.306, 0.104, 0.027, GOLD, axis="z")


def build(model):
    m = model("official_chair", "官帽椅", "Official hat chair", "明式 靠背 椅子 chair", supports=[0.46])
    _frame(m, 0.59, 0.53, 0.46, inset=CANE)
    _back(m, 0.46, 1.09, 0.59, 0.53)
    _arms(m, 0.59, 0.53, 0.46, 0.23)
    for side in SIDES:
        m.beam((side * 0.33, 1.09, -0.215), (side * 0.409, 1.126, -0.215), 0.037, ROSE)

    m = model("horseshoe", "圈椅", "Horseshoe armchair", "圆背 木椅 roundback chair", supports=[0.45])
    _frame(m, 0.63, 0.56, 0.45, inset=CANE)
    _panel(m, 0, 0.687, -0.256, 0.209, 0.47)
    points = []
    for i in range(17):
        a = pi * (i / 16 - 0.5)
        y = 0.699 + 0.223 * cos(a)
        x, z = 0.316 * sin(a), 0.139 - 0.405 * cos(a)
        points.append((x, y, z))
        if i in (0, 4, 12, 16):
            m.cyl(x, (0.45 + y) / 2, z, 0.022, y - 0.45, ROSE)
    for a, b in pairwise(points):
        m.beam(a, b, 0.032, ROSE)
    for side in SIDES:
        m.ball(side * 0.316, 0.699, 0.139, 0.036, 0.036, 0.038, ELM)

    m = model("throne", "雕花宝座", "Carved throne", "皇宫 龙椅 throne seat", supports=[0.54])
    _frame(m, 1.22, 0.83, 0.48, RED, GOLD, leg=0.094)
    m.box(0, 0.51, 0, 1.04, 0.06, 0.66, SILK, bevel=0.025)
    for i in range(-1, 2):
        height = 0.93 if i == 0 else 0.72
        _panel(m, i * 0.388, 0.48 + height / 2, -0.371, 0.385, height, GOLD, RED)
        m.cyl(i * 0.388, 0.48 + height * 0.61, -0.335, 0.132, 0.025, GOLD, axis="z")
    for side in SIDES:
        m.box(side * 0.565, 0.68, 0, 0.081, 0.4, 0.78, RED)
        m.cyl(side * 0.565, 0.89, 0, 0.056, 0.86, GOLD, axis="z")
        m.ball(side * 0.565, 0.9, 0.386, 0.089, 0.078, 0.076, GOLD)
    for i in range(5):
        m.ball(i * 0.19 - 0.38, 1.459 - abs(i - 2) * 0.109, -0.37, 0.135, 0.116, 0.055, GOLD)

    m = model("stool", "方杌凳", "Square wooden stool", "木凳 坐具 square stool", supports=[0.42])
    _frame(m, 0.4, 0.4, 0.42, ELM, CANE, leg=0.04)
    for side in SIDES:
        m.box(0, 0.396, side * 0.201, 0.36, 0.013, 0.008, DARK)

    m = model("bench", "条凳", "Trestle bench", "长凳 乡村 tavern bench", supports=[0.44])
    m.box(0, 0.413, 0, 1.59, 0.054, 0.3, ELM)
    for side in SIDES:
        for end in SIDES:
            m.box(side * 0.589, 0.015, end * 0.14, 0.087, 0.03, 0.066, DARK)
            m.box(side * 0.589, 0.199, end * 0.111, 0.077, 0.393, 0.056, ROSE, rot=(-end * 0.15, 0, 0))
        m.box(side * 0.589, 0.183, 0, 0.065, 0.07, 0.25, ROSE)
    m.box(0, 0.197, 0, 1.35, 0.06, 0.045, DARK)

    m = model("drum_stool", "瓷鼓凳", "Porcelain drum stool", "绣墩 陶瓷 garden stool", supports=[0.44])
    m.cyl(0, 0.117, 0, 0.161, 0.234, JADE, top=0.218, n=20)
    m.cyl(0, 0.327, 0, 0.218, 0.186, JADE, top=0.162, n=20)
    for y in (0.035, 0.408):
        m.cyl(0, y, 0, 0.186, 0.064, STONE, n=20)
    for i in range(12):
        a = i * pi / 6
        m.ball(0.211 * sin(a), 0.23, 0.211 * cos(a), 0.021, 0.021, 0.021, PAPER, n=6, rings=3)

    m = model("folding_seat", "交杌", "Folding cross stool", "胡床 马扎 folding stool", supports=[0.43])
    for side in SIDES:
        for end in SIDES:
            x = side * 0.217 + end * 0.014
            m.cyl(x, 0.014, end * 0.191, 0.029, 0.028, DARK, n=8)
            m.beam((x, 0.017, end * 0.191), (x, 0.405, -end * 0.148), 0.024, ELM)
        m.cyl(side * 0.225, 0.223, 0.022, 0.032, 0.076, BRASS, axis="x")
        m.cyl(0, 0.405, side * 0.15, 0.025, 0.505, ROSE, axis="x")
    for i in range(9):
        m.box(i * 0.046 - 0.184, 0.417, 0, 0.039, 0.026, 0.316, CANE)

    m = model("luohan", "罗汉床", "Luohan daybed", "榻 坐卧 couch daybed", supports=[0.51])
    _bed(m, 2.08, 0.94, 0.51)
    for i in range(-1, 2):
        _panel(m, i * 0.68, 0.681, -0.44, 0.676, 0.476, ROSE, JADE)
    for side in SIDES:
        m.box(side * 0.996, 0.63, 0, 0.066, 0.369, 0.92, ROSE)
        m.box(side * 0.996, 0.825, 0, 0.082, 0.046, 0.94, ELM)

    m = model("canopy", "架子床", "Canopy bed", "卧房 帷帐 four poster bed", supports=[0.57])
    _bed(m, 2.24, 1.61, 0.57)
    for side in SIDES:
        for end in SIDES:
            m.cyl(side * 1.063, 1.35, end * 0.756, 0.047, 1.68, ROSE)
        m.box(side * 1.055, 1.38, 0, 0.06, 1.64, 1.46, RED)
        _slats(m, 0, 1.99, side * 0.756, 2.1, 0.32, 20)
        for i in range(4):
            m.cyl(side * (0.814 + i * 0.069), 1.21, 0.744, 0.061, 1.37, SILK if i % 2 else RED)
    m.box(0, 2.18, 0, 2.26, 0.083, 1.62, ROSE)
    m.box(0, 1.19, -0.744, 2.09, 1.31, 0.069, RED)

    m = model("kang_table", "炕桌", "Kang table", "矮桌 炕几 low table", supports=[0.29])
    _frame(m, 0.97, 0.61, 0.29, DARK, JADE, rail=False)
    for side in SIDES:
        m.box(0, 0.173, side * 0.254, 0.76, 0.041, 0.033, GOLD)

    m = model("writing_desk", "书案", "Scholar’s writing desk", "文房 书桌 desk study", supports=[0.81])
    _frame(m, 1.78, 0.76, 0.81, leg=0.07)
    _drawers(m, 1.57, 0.561, 0.755, 0.31, 3, 1)
    m.box(0, 0.656, 0, 1.56, 0.18, 0.63, DARK)
    m.box(0, 0.812, 0, 0.94, 0.006, 0.43, PAPER)

    m = model("qin_table", "琴案", "Qin table", "古琴 条案 instrument table", supports=[0.68])
    m.box(0, 0.652, 0, 1.56, 0.056, 0.467, DARK)
    m.box(0, 0.64, 0, 1.58, 0.014, 0.482, GOLD)
    for side in SIDES:
        m.box(side * 0.54, 0.35, 0, 0.089, 0.57, 0.302, ROSE)
        m.box(side * 0.54, 0.041, 0, 0.21, 0.082, 0.52, DARK)
        m.box(side * 0.54, 0.584, 0, 0.24, 0.096, 0.407, DARK)
    m.box(0, 0.22, 0, 1.21, 0.077, 0.065, ROSE)

    m = model("square_table", "八仙桌", "Eight immortals table", "方桌 餐桌 dining table", supports=[0.84])
    _frame(m, 1.13, 1.13, 0.84, ROSE, ELM, leg=0.083)
    for side in SIDES:
        _slats(m, 0, 0.68, side * 0.481, 0.91, 0.12, 8, DARK)

    m = model("altar", "翘头案", "Flanged altar table", "供桌 香案 altar console", supports=[0.97])
    _frame(m, 2.24, 0.54, 0.97, DARK, ROSE, leg=0.071)
    for side in SIDES:
        m.box(side * 1.089, 0.991, 0, 0.135, 0.094, 0.57, ROSE, rot=(0, 0, side * 0.41))
        m.box(side * 1.132, 1.044, 0, 0.066, 0.089, 0.57, DARK)
        for end in SIDES:
            m.beam((side * 1.05, 0.651, end * 0.2), (side * 0.812, 0.88, end * 0.2), 0.031, ROSE)

    m = model("tea_table", "圆茶桌", "Round tea table", "茶几 圆桌 tea table", supports=[0.72])
    m.cyl(0, 0.68, 0, 0.57, 0.07, ROSE, n=24)
    m.cyl(0, 0.712, 0, 0.503, 0.016, JADE, n=24)
    m.torus(0, 0.18, 0, 0.351, 0.031, ROSE, n=20)
    for i in range(6):
        x, z = cos(i * pi / 3), sin(i * pi / 3)
        m.cyl(x * 0.331, 0.017, z * 0.331, 0.05, 0.034, DARK, n=8)
        m.beam((x * 0.331, 0.008, z * 0.331), (x * 0.43, 0.65, z * 0.43), 0.041, ROSE)

    m = model("dresser", "梳妆台", "Rosewood dressing table", "闺房 镜台 vanity dresser", supports=[0.744])
    _frame(m, 1.09, 0.546, 0.744)
    _drawers(m, 0.914, 0.506, 0.68, 0.226, 2, 1)
    m.box(0, 0.59, 0, 0.89, 0.168, 0.458, ROSE)
    _mirror(m, 1.13, -0.166, 0.339)
    for side in SIDES:
        m.box(side * 0.342, 0.974, -0.166, 0.047, 0.469, 0.066, ROSE)
        m.ball(side * 0.342, 1.217, -0.166, 0.046, 0.046, 0.046, GOLD)

    m = model("bronze_mirror", "铜镜架", "Bronze mirror stand", "梳妆 台镜 mirror bronze")
    m.box(0, 0.03, 0, 0.426, 0.06, 0.22, DARK, bevel=0.014)
    for side in SIDES:
        m.box(side * 0.168, 0.19, 0, 0.034, 0.293, 0.048, ROSE)
    _mirror(m, 0.256, 0, 0.16)
    m.cyl(0, 0.25, 0, 0.019, 0.406, BRASS, axis="x")

    m = model("armoire", "圆角柜", "Rounded-corner armoire", "衣橱 立柜 cabinet wardrobe", supports=[1.79])
    _chest(m, 1.04, 1.79, 0.57)
    for side in SIDES:
        _panel(m, side * 0.237, 0.958, 0.292, 0.466, 1.51)
        m.cyl(side * 0.498, 0.947, 0.273, 0.037, 1.59, DARK)
        _pull(m, side * 0.07, 1, 0.323, 0.045)
    m.cyl(0, 1.043, 0.326, 0.119, 0.015, BRASS, axis="z")

    m = model(
        "apothecary", "百子药柜", "Apothecary chest", "药铺 抽屉 herbal medicine drawers", supports=[1.72]
    )
    _chest(m, 1.69, 1.72, 0.5, DARK)
    _drawers(m, 1.6, 0.193, 1.636, 0.25, 6, 7)

    m = model(
        "display",
        "博古架",
        "Curio display shelf",
        "多宝格 古董 shelving display",
        supports=[0.19, 0.59, 0.93, 1.28, 1.65, 2.02],
    )
    for side in SIDES:
        m.box(side * 0.83, 1.01, 0, 0.062, 2.02, 0.411, DARK)
    for y in (0.19, 0.93, 1.65, 2.02):
        m.box(0, y - 0.029, 0, 1.61, 0.058, 0.386, ROSE)
    for x, low, high in ((-0.2, 0.19, 0.93), (0.22, 0.93, 1.65), (-0.34, 1.65, 2.02)):
        m.box(x, (low + high) / 2, 0, 0.054, high - low, 0.38, ROSE)
    m.box(0.31, 0.561, 0, 1.01, 0.058, 0.386, ROSE)
    m.box(-0.296, 1.251, 0, 1.018, 0.058, 0.386, ROSE)

    m = model("scroll_rack", "卷轴架", "Scroll rack", "书画 画轴 manuscripts rack")
    for side in SIDES:
        m.box(side * 0.45, 0.61, 0, 0.052, 1.22, 0.286, ROSE)
        m.box(side * 0.45, 0.041, 0, 0.115, 0.082, 0.474, DARK)
    for i in range(4):
        y = 0.165 + i * 0.297
        m.box(0, y, 0, 0.88, 0.042, 0.295, ELM)
        for j in range(5):
            x = (j - 2) * 0.16
            m.cyl(x, y + 0.086, 0, 0.066, 0.338, PAPER if j % 2 else CANE, axis="z")
            m.cyl(x, y + 0.086, 0, 0.025, 0.39, JADE, axis="z", n=8)

    m = model("trunk", "铜包角衣箱", "Brass-bound clothes trunk", "木箱 嫁妆 chest trunk", supports=[0.48])
    _chest(m, 0.97, 0.48, 0.537, RED)
    m.box(0, 0.39, 0, 0.99, 0.098, 0.56, ROSE)
    for side in SIDES:
        m.box(side * 0.363, 0.29, 0, 0.051, 0.362, 0.588, BRASS)
        m.box(side * 0.506, 0.301, 0, 0.05, 0.132, 0.24, GOLD)
    _pull(m, 0, 0.31, 0.285, 0.048)

    m = model("basin", "面盆架", "Washbasin stand", "盥洗 木架 washstand basin")
    for i in range(4):
        x, z = 0.243 * cos(i * pi / 2), 0.243 * sin(i * pi / 2)
        m.cyl(x, 0.36, z, 0.024, 0.72, ROSE)
    for h in (0.17, 0.598):
        m.torus(0, h, 0, 0.243, 0.026, ROSE)
    m.cyl(0, 0.697, 0, 0.157, 0.188, BRASS, top=0.278, n=20)
    m.cyl(0, 0.789, 0, 0.244, 0.014, STONE, n=20)
    m.torus(0, 0.793, 0, 0.266, 0.019, GOLD)

    m = model("robe_rack", "衣桁", "Robe rack", "衣架 挂衣 coat rack")
    for side in SIDES:
        m.box(side * 0.568, 0.05, 0, 0.127, 0.1, 0.563, DARK)
        m.cyl(side * 0.568, 0.816, 0, 0.034, 1.481, ROSE)
        m.beam((side * 0.568, 1.226, 0), (side * 0.345, 1.502, 0), 0.026, ROSE)
        m.ball(side * 0.73, 1.541, 0, 0.064, 0.076, 0.064, BRASS)
    m.cyl(0, 1.535, 0, 0.041, 1.5, ROSE, axis="x")
    _slats(m, 0, 0.31, 0, 1.14, 0.253, 9)
    m.box(-0.221, 1.23, 0, 0.354, 0.711, 0.114, JADE, bevel=0.027)
    m.box(-0.221, 0.92, 0.054, 0.352, 0.034, 0.017, GOLD)

    m = model("standing_lamp", "宫灯架", "Standing palace lantern", "灯笼 落地灯 lantern lamp")
    m.cyl(0, 0.053, 0, 0.264, 0.106, DARK, top=0.216, n=8)
    m.cyl(0, 0.558, 0, 0.046, 0.929, ROSE)
    for y in (1.016, 1.62):
        m.cyl(0, y, 0, 0.269, 0.078, ROSE, n=6)
        m.cyl(0, y, 0, 0.273, 0.022, GOLD, n=6)
    m.cyl(0, 1.32, 0, 0.214, 0.561, PAPER, n=6)
    for i in range(6):
        m.cyl(0.213 * cos(i * pi / 3), 1.32, 0.213 * sin(i * pi / 3), 0.014, 0.571, DARK)
    m.cyl(0, 1.737, 0, 0.229, 0.178, RED, top=0.043, n=6)
    m.ball(0, 1.83, 0, 0.056, 0.072, 0.056, GOLD)

    m = model("incense", "香几", "Incense stand", "花几 高几 incense pedestal", supports=[0.98])
    for y, radius in ((0.109, 0.218), (0.94, 0.257)):
        m.cyl(0, y, 0, radius, 0.072, DARK, n=8)
    m.cyl(0, 0.974, 0, 0.205, 0.012, JADE, n=8)
    for i in range(4):
        x, z = sin(i * pi / 2), cos(i * pi / 2)
        m.cyl(x * 0.219, 0.014, z * 0.219, 0.039, 0.028, DARK, n=8)
        m.beam((x * 0.219, 0.006, z * 0.219), (x * 0.158, 0.482, z * 0.158), 0.032, ROSE)
        m.beam((x * 0.158, 0.482, z * 0.158), (x * 0.217, 0.931, z * 0.217), 0.032, ROSE)

    m = model("screen", "插屏", "Framed standing screen", "座屏 屏风 room screen")
    for side in SIDES:
        m.box(side * 0.718, 0.08, 0, 0.183, 0.16, 0.63, DARK)
        m.box(side * 0.718, 0.969, 0, 0.103, 1.79, 0.112, ROSE)
        m.ball(side * 0.718, 1.879, 0, 0.081, 0.083, 0.081, BRASS)
    _panel(m, 0, 1.061, 0, 1.34, 1.489, ELM, PAPER)
    _slats(m, 0, 0.224, 0, 1.38, 0.17, 12)
    m.cyl(0.25, 1.44, 0.033, 0.158, 0.016, RED, axis="z", n=20)
    for i in range(3):
        m.ball(
            i * 0.317 - 0.311,
            0.656,
            0.032 + i * 0.013,
            0.281,
            0.41 - i * 0.079,
            0.024,
            (STONE, JADE, INK)[i],
        )

    m = model("mat", "蒲团竹席", "Woven meditation mat", "坐垫 禅房 cushion mat", supports=[0.14])
    m.box(0, 0.01, 0, 1.06, 0.02, 0.923, ELM)
    for i in range(22):
        m.box(0, 0.022, i * 0.04 - 0.42, 1.014, 0.013, 0.037, CANE)
    m.cyl(0, 0.084, 0, 0.342, 0.112, SILK, n=24)
    m.torus(0, 0.112, 0, 0.325, 0.025, GOLD, n=24)

    m = model("book_case", "提梁书箱", "Handled book chest", "书笈 书箱 travel book box")
    m.box(0, 0.178, 0, 0.446, 0.356, 0.323, ELM)
    for y in (0.034, 0.316, 0.373):
        m.box(0, y, 0, 0.471, 0.044, 0.353, DARK)
    for side in SIDES:
        m.box(side * 0.22, 0.278, 0, 0.049, 0.488, 0.054, ROSE)
    m.cyl(0, 0.509, 0, 0.028, 0.491, ROSE, axis="x")
    m.box(0, 0.306, 0.183, 0.077, 0.137, 0.029, GOLD)
    _pull(m, 0, 0.29, 0.194)

    m = model("chess", "棋桌", "Go table", "围棋 对弈 go board game", supports=[0.68])
    _frame(m, 0.84, 0.79, 0.66, DARK, ELM)
    m.box(0, 0.67, 0, 0.594, 0.02, 0.594, CANE)
    for i in range(19):
        q = (i - 9) * 0.029
        m.box(q, 0.681, 0, 0.002, 0.002, 0.524, DARK)
        m.box(0, 0.681, q, 0.524, 0.002, 0.002, DARK)
    for x, z in ((0, 0), (6, 6), (6, -6), (-6, 6), (-6, -6)):
        m.cyl(0.029 * x, 0.684, 0.029 * z, 0.005, 0.005, INK, n=8)
