"""Open-front sets, architectural inserts and fitted utilities, in meters."""

from math import atan2, cos, hypot, pi, sin

IVORY, WALL, TAN, WOOD = 0xF8F2E4, 0xDEDACB, 0xCCA575, 0x81583F
SLATE, STEEL, GLASS, INK = 0x515960, 0xACB8BA, 0x91B5BE, 0x303640
TEAL, GREEN, GOLD, BRICK = 0x447670, 0xA5BEB0, 0xD9A354, 0xA15445
SIDES = (-1, 1)


def _wall(m, w, x=0, y=0, z=0, h=3, color=WALL):
    m.box(x, y + h / 2, z, w, h, 0.16, color)
    m.box(x, y + 0.09, z + 0.08, w, 0.18, 0.06, WOOD)
    m.box(x, y + h - 0.06, z + 0.08, w, 0.12, 0.08, IVORY)


def _opening(m, w, hole, top, x=0, y=0, z=0, sill=0):
    m.box(x, y + 1.5 + top / 2, z, w, 3 - top, 0.16, WALL)
    m.box(x, y + top + 0.055, z, hole + 0.24, 0.11, 0.25, WOOD)
    if sill:
        m.box(x, y + sill / 2, z, hole, sill, 0.16, WALL)
        m.box(x, y + sill, z + 0.05, hole + 0.26, 0.085, 0.36, TAN)
    for side in SIDES:
        dx = x + side * (w + hole) / 4
        m.box(dx, y + top / 2, z, (w - hole) / 2, top, 0.16, WALL)
        m.box(x + side * (hole + 0.1) / 2, y + (top + sill) / 2, z, 0.1, top - sill, 0.24, WOOD)
        m.box(dx, y + 0.08, z + 0.08, (w - hole) / 2, 0.16, 0.06, WOOD)


def _planks(m, w, d, count):
    m.box(0, 0.028, 0, w, 0.056, d, WOOD)
    for i in range(count):
        m.box(
            0,
            0.068,
            d * ((i + 0.5) / count - 0.5),
            w,
            0.024,
            d / count - 0.006,
            (TAN, 0xD8B98E, 0xD0AB80)[i % 3],
        )


def _rail(m, x, y, z, w):
    count = max(2, round(w / 0.24))
    for i in range(count + 1):
        m.cyl(x + w * (i / count - 0.5), y + 0.5, z, 0.021, 1, SLATE, n=8)
    m.box(x, y + 1, z, w + 0.09, 0.075, 0.1, WOOD)
    m.box(x, y + 0.15, z, w + 0.045, 0.04, 0.04, SLATE)


def _flight(m, x, y, z, w, steps, rise=0.17, run=0.28):
    for i in range(steps):
        m.box(x, y + rise * (i + 0.5), z - i * run, w, rise, run, IVORY)
        m.box(x, y + rise * (i + 1), z - i * run, w + 0.05, 0.04, run + 0.04, TAN)
    for side in SIDES:
        dx = x + side * (w / 2 - 0.07)
        for i in range(steps):
            m.box(dx, y + rise * (i + 1) + 0.46, z - i * run, 0.032, 0.92, 0.032, SLATE)
        m.beam((dx, y + rise + 0.92, z), (dx, y + rise * steps + 0.92, z - run * (steps - 1)), 0.04, WOOD)
        m.box(
            dx,
            y + (steps + 1) * rise / 2 - 0.08,
            z - run * steps / 2,
            0.11,
            0.21,
            hypot(run, rise) * (steps - 2),
            SLATE,
            rot=(atan2(rise, run), 0, 0),
        )


def _cupboards(m, x, y, z, count, color=GREEN, h=0.84, d=0.6):
    w = count * 0.6
    m.box(x, y + h / 2, z, w, h, d, SLATE)
    for i in range(count):
        dx = x + (i + 0.5) * 0.6 - w / 2
        m.box(dx, y + h / 2 + 0.032, z + d / 2, 0.59, h - 0.084, 0.04, color)
        m.box(dx, y + h - 0.09, z + d / 2 + 0.035, 0.21, 0.02, 0.036, WOOD)
    m.box(x, y + h + 0.03, z, w + 0.05, 0.06, d + 0.08, IVORY)


def _tap(m, x, y, z):
    m.cyl(x, y + 0.15, z, 0.023, 0.3, STEEL)
    m.cyl(x, y + 0.3, z + 0.095, 0.023, 0.22, STEEL, axis="z")
    m.cyl(x, y + 0.279, z + 0.19, 0.023, 0.058, STEEL)


def _sink(m, x, y, z):
    m.box(x, y + 0.012, z, 0.74, 0.025, 0.43, STEEL, bevel=0.01)
    m.box(x, y + 0.025, z, 0.65, 0.008, 0.37, SLATE)
    m.cyl(x, y + 0.03, z, 0.045, 0.008, STEEL)
    _tap(m, x, y, z - 0.269)


def _hob(m, x, y, z):
    m.box(x, y + 0.014, z, 0.72, 0.028, 0.5, INK)
    for side in SIDES:
        for row in SIDES:
            m.torus(x + side * 0.18, y + 0.032, z + row * 0.12, 0.09, 0.009, STEEL, sides=4)


def _tiled(m, w, h, z):
    m.box(0, h / 2, z, w, h, 0.08, STEEL)
    for i in range(round(w / 0.3)):
        for j in range(round(h / 0.3)):
            m.box(
                -w / 2 + 0.15 + i * 0.3,
                0.15 + j * 0.3,
                z + 0.045,
                0.294,
                0.294,
                0.02,
                GREEN if j == 4 else IVORY,
            )


def build(model):
    m = model("wainscot", "护墙板墙面", "Wainscoted wall", "室内 墙裙 panels wall")
    _wall(m, 4, color=GREEN)
    m.box(0, 1, 0.1, 4, 0.08, 0.12, IVORY)
    for i in range(5):
        m.box(i * 0.8 - 1.6, 0.55, 0.091, 0.78, 0.87, 0.035, IVORY)
        m.box(i * 0.8 - 1.6, 0.56, 0.112, 0.65, 0.68, 0.025, WALL)

    m = model("corner", "转角砖墙", "Exposed brick corner", "墙角 红砖 masonry corner")
    _wall(m, 3, color=STEEL)
    m.box(-1.42, 1.5, 1.58, 0.16, 3, 3, WALL)
    m.box(-1.34, 0.09, 1.58, 0.06, 0.18, 3, WOOD)
    for j in range(15):
        for i in range(8 if j % 2 else 7):
            left = max(-1.5, -1.5 + (i - 0.5 * (j % 2)) * 3 / 7)
            right = min(1.5, -1.5 + (i + 1 - 0.5 * (j % 2)) * 3 / 7)
            m.box(
                (left + right) / 2,
                j * 0.18 + 0.29,
                0.088,
                right - left - 0.014,
                0.165,
                0.036,
                BRICK if (i + j) % 3 else 0xBA6950,
            )

    m = model("passage", "带门洞隔墙", "Doorway wall", "通道 门套 open door")
    _opening(m, 3.6, 1.15, 2.22)
    m.box(0, 0.015, 0, 1.15, 0.03, 0.21, TAN)

    m = model("arch", "拱形通道", "Round archway", "拱门 门廊 arch passage")
    for side in SIDES:
        m.box(side * 1.29, 1.5, 0, 0.98, 3, 0.26, WALL)
        m.box(side * 0.88, 0.86, 0, 0.16, 1.72, 0.34, TAN)
        m.box(side * 0.88, 1.7, 0, 0.24, 0.13, 0.41, WOOD)
    for i in range(16):
        a, b = i * pi / 16, (i + 1) * pi / 16
        # Each voussoir spans a slice from the circular soffit to the top of the wall.
        p, q = (0.8 * cos(a), 1.72 + 0.8 * sin(a)), (0.8 * cos(b), 1.72 + 0.8 * sin(b))
        m.mesh(
            [(x, y, z) for z in (-0.13, 0.13) for x, y in (q, p, (p[0], 3), (q[0], 3))],
            [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)],
            WALL,
        )
        mid = (a + b) / 2
        m.box(
            0.87 * cos(mid),
            1.72 + 0.87 * sin(mid),
            0,
            0.179,
            0.16,
            0.35,
            WOOD if i in (7, 8) else TAN,
            rot=(0, 0, mid - pi / 2),
        )

    m = model("sash", "推拉窗墙面", "Sash window wall", "窗台 开窗 wall window", supports=[0.8625])
    _opening(m, 4, 2.5, 2.51, sill=0.82)
    for x in (-0.63, 0, 0.63):
        m.box(x, 1.66, 0, 0.045, 1.7, 0.074, WOOD)
    m.box(0, 1.97, 0, 2.5, 0.05, 0.08, WOOD)

    m = model("bay", "飘窗坐台", "Bay window seat", "窗台 坐凳 alcove window", supports=[0.51])
    _opening(m, 3.6, 2.4, 2.55)
    m.box(0, 0.21, -0.28, 2.43, 0.42, 0.82, GREEN)
    m.box(0, 0.465, -0.28, 2.52, 0.09, 0.86, TAN)
    m.box(0, 2.56, -0.36, 2.56, 0.13, 0.86, WOOD)
    for x in (-1.18, -0.39, 0.39, 1.18):
        m.box(x, 1.5, -0.66, 0.066, 2, 0.066, WOOD)
    m.box(0, 2.13, -0.66, 2.4, 0.055, 0.08, WOOD)

    m = model("sliding", "双轨移门", "Sliding patio doors", "阳台 玻璃 sliding door")
    _opening(m, 4, 3, 2.45)
    for side in SIDES:
        x = side * 0.96
        m.box(x, 1.22, side * 0.04, 1.12, 2.44, 0.072, SLATE)
        m.box(x, 1.31, side * 0.04, 1, 2.08, 0.08, GLASS)
        m.box(x - side * 0.52, 1.12, side * 0.04 + 0.054, 0.036, 0.42, 0.05, STEEL)
    m.box(0, 0.02, 0, 3, 0.04, 0.17, STEEL)

    m = model("slats", "木格栅隔断", "Slatted room divider", "室内 分隔 privacy screen")
    for y in (0.06, 2.94):
        m.box(0, y, 0, 3, 0.12, 0.21, WOOD)
    for i in range(17):
        m.box(i * 0.176 - 1.408, 1.5, 0, 0.058, 2.76, 0.18, TAN, rot=(0, 0.35, 0))

    m = model("parquet", "拼木地板", "Plank flooring", "地面 木板 floor", supports=[0.08])
    _planks(m, 4, 4, 24)

    m = model("ceiling", "嵌灯吊顶", "Recessed ceiling", "天花 顶灯 ceiling panel")
    m.box(0, 0.21, 0, 4, 0.06, 4, IVORY)
    for side in SIDES:
        m.box(side * 1.83, 0.108, 0, 0.34, 0.16, 4, WALL)
        m.box(0, 0.108, side * 1.83, 3.32, 0.16, 0.34, WALL)
        for z in (-1, 0, 1):
            m.cyl(side * 1.83, 0.02, z, 0.105, 0.04, STEEL)
            m.cyl(side * 1.83, 0.009, z, 0.083, 0.018, 0xFFE8AF)

    m = model("studio", "开面单间", "Cutaway studio", "房间 室内 room apartment", supports=[0.08])
    _planks(m, 5, 4, 20)
    _opening(m, 5, 2.7, 2.48, y=0.08, z=-1.92, sill=0.9)
    m.box(0, 1.77, -1.92, 0.08, 1.6, 0.08, WOOD)
    for side in SIDES:
        m.box(side * 2.42, 1.58, 0.08, 0.16, 3, 3.84, GREEN)
        m.box(side * 2.34, 0.16, 0.08, 0.065, 0.16, 3.84, WOOD)

    m = model("hallway", "客房走廊", "Hotel corridor", "过道 多门 hallway doors", supports=[0.08])
    _planks(m, 2.8, 8, 28)
    m.box(0, 0.084, 0, 1.4, 0.008, 8, TEAL)
    for side in SIDES:
        m.box(side * 1.34, 1.58, 0, 0.12, 3, 8, WALL)
        m.box(side * 1.28, 1, 0, 0.07, 0.08, 8, TAN)
        for z in (-2.8, 0, 2.8):
            m.box(side * 1.265, 1.2, z, 0.12, 2.24, 1.18, WOOD)
            m.box(side * 1.2, 1.16, z, 0.04, 2.16, 1, TAN)
            m.box(side * 1.157, 1.1, z + 0.37, 0.09, 0.09, 0.19, GOLD)
            m.box(side * 1.21, 2.63, z, 0.14, 0.16, 0.41, IVORY)

    m = model("loft", "复式夹层", "Loft mezzanine", "阁楼 楼梯 loft room", supports=[0.08, 2.48])
    _planks(m, 6, 6, 25)
    _wall(m, 6, y=0.08, z=-2.92, h=5, color=GREEN)
    m.box(0, 2.39, -2, 6, 0.18, 1.92, TAN)
    _rail(m, -0.65, 2.48, -1.12, 4.55)
    _flight(m, 2.28, 0.08, 2.74, 1.18, 14)
    for x in (-2.8, 1.55, 2.82):
        m.box(x, 1.19, -1.2, 0.15, 2.22, 0.15, SLATE)

    m = model("balcony", "外挑阳台", "Projecting balcony", "露台 栏杆 terrace deck", supports=[0.16])
    m.box(0, 0.08, 0, 4, 0.16, 1.5, WALL)
    _rail(m, 0, 0.16, 0.68, 3.88)
    for side in SIDES:
        m.box(side * 1.94, 0.66, 0, 0.12, 1, 1.5, GREEN)
        m.box(side * 1.94, 1.16, 0, 0.14, 0.07, 1.5, WOOD)

    m = model(
        "flight",
        "双扶手直梯",
        "Straight stair flight",
        "楼梯 台阶 stairs handrail",
        supports=[round(0.17 * i + 0.02, 3) for i in range(1, 18)],
    )
    _flight(m, 0, 0, 2.24, 1.34, 17)

    m = model(
        "spiral",
        "螺旋楼梯",
        "Spiral staircase",
        "旋转 楼梯 spiral steps",
        supports=[round(0.17 * i, 3) for i in range(1, 19)],
    )
    m.cyl(0, 2, 0, 0.095, 4, SLATE)
    previous = None
    for i in range(18):
        a = i * pi / 9
        y = 0.17 * (i + 1)
        m.box(0.57 * sin(a), y - 0.04, 0.57 * cos(a), 0.385, 0.08, 1.08, TAN, rot=(0, a, 0))
        x, z = 1.04 * sin(a), 1.04 * cos(a)
        m.cyl(x, y + 0.46, z, 0.022, 0.92, SLATE)
        point = x, y + 0.92, z
        if previous:
            m.beam(previous, point, 0.036, WOOD)
        previous = point

    m = model("elevator", "敞门电梯轿厢", "Open elevator car", "升降梯 elevator lift", supports=[0.08])
    m.box(0, 0.04, 0, 2.2, 0.08, 1.94, SLATE)
    m.box(0, 1.33, -0.93, 2.2, 2.5, 0.08, STEEL)
    m.box(0, 1.1, -0.8, 2.1, 0.055, 0.09, INK)
    for side in SIDES:
        m.box(side * 1.06, 1.33, 0, 0.08, 2.5, 1.94, STEEL)
        m.box(side * 0.83, 1.33, 0.93, 0.52, 2.5, 0.1, SLATE)
        m.box(side * 0.65, 1.2, 0.99, 0.13, 2.24, 0.09, STEEL)
    m.box(0, 2.45, 0.97, 2.2, 0.27, 0.15, SLATE)
    m.box(0, 2.45, 1.06, 0.48, 0.18, 0.04, INK)
    m.box(0.87, 1.26, 1, 0.19, 0.48, 0.06, INK)
    for y in (1.18, 1.33):
        m.cyl(0.87, y, 1.04, 0.045, 0.04, GOLD, axis="z")

    m = model("escalator", "自动扶梯", "Escalator", "商场 电梯 escalator stairs")
    for i in range(16):
        m.box(0, 0.1 + 0.2 * i, 2.625 - 0.35 * i, 1.06, 0.2, 0.35, SLATE)
        m.box(0, 0.2 + 0.2 * i, 2.79 - 0.35 * i, 1.06, 0.016, 0.025, GOLD)
    for side in SIDES:
        x = side * 0.6
        m.box(x, 2.115, 0, 0.17, 1.18, 6.44, GLASS, rot=(atan2(0.2, 0.35), 0, 0))
        m.beam((x, 1.15, 2.625), (x, 4.15, -2.625), 0.071, INK)
        for y, z in ((0.92, 2.625), (3.92, -2.625)):
            m.cyl(x, y, z, 0.27, 0.22, INK, axis="x")

    m = model("galley", "一字型厨房", "Fitted kitchen", "橱柜 厨具 kitchen wall", supports=[0.9])
    _tiled(m, 3.6, 2.4, -0.35)
    _cupboards(m, 0, 0, 0, 6)
    _cupboards(m, -0.6, 1.59, -0.125, 4, IVORY, 0.72, 0.36)
    _sink(m, -0.88, 0.9, 0)
    _hob(m, 1, 0.9, 0)
    m.box(1, 1.68, -0.035, 1, 0.15, 0.57, SLATE)
    m.box(1, 2.05, -0.135, 0.4, 0.74, 0.35, STEEL)

    m = model("island", "中岛料理台", "Kitchen island", "台面 岛台 kitchen prep", supports=[0.95])
    _cupboards(m, 0, 0, -0.12, 4, WOOD)
    m.box(0, 0.925, 0, 2.6, 0.05, 1.1, WALL)
    for side in SIDES:
        m.box(side * 1.27, 0.45, 0, 0.06, 0.9, 1.1, WALL)

    m = model("sink", "水槽地柜", "Kitchen sink unit", "水池 洗菜盆 kitchen tap", supports=[0.9])
    _cupboards(m, 0, 0, 0, 2)
    _sink(m, 0, 0.9, 0)

    m = model("range", "嵌入式灶台", "Built-in range", "烤箱 厨房 oven cooktop", supports=[0.9])
    _cupboards(m, 0, 0, 0, 2, TAN)
    _hob(m, 0, 0.9, 0)
    m.box(0, 0.47, 0.33, 0.83, 0.74, 0.06, STEEL)
    m.box(0, 0.414, 0.372, 0.73, 0.48, 0.04, INK)
    m.box(0, 0.6, 0.422, 0.71, 0.032, 0.066, SLATE)
    for x in (-0.27, -0.1, 0.1, 0.27):
        m.cyl(x, 0.747, 0.395, 0.047, 0.072, SLATE, axis="z")

    m = model("vanity", "浴室洗手台", "Bathroom vanity", "镜柜 洗脸盆 basin mirror", supports=[0.83])
    _cupboards(m, 0, 0, 0, 2, TAN, 0.77)
    _tiled(m, 1.2, 2.1, -0.35)
    m.cyl(0, 1.57, -0.27, 0.411, 0.065, WOOD, axis="z", n=24)
    m.cyl(0, 1.57, -0.23, 0.379, 0.03, GLASS, axis="z", n=24)
    m.ball(0, 0.83, 0.065, 0.334, 0.108, 0.22, IVORY)
    m.ball(0, 0.87, 0.065, 0.275, 0.082, 0.174, STEEL)
    _tap(m, 0, 0.83, -0.23)

    m = model("tub", "嵌入式浴缸", "Inset bathtub", "浴室 泡澡 bath tub")
    m.box(0, 0.13, 0, 1.78, 0.26, 0.79, IVORY, bevel=0.042)
    for side in SIDES:
        m.box(side * 0.85, 0.35, 0, 0.13, 0.45, 0.83, IVORY, bevel=0.045)
        m.box(0, 0.35, side * 0.36, 1.65, 0.45, 0.11, IVORY, bevel=0.035)
    m.box(0, 0.306, 0, 1.61, 0.094, 0.639, GLASS)
    _tap(m, 0.66, 0.575, -0.36)

    m = model("shower", "淋浴间", "Walk-in shower", "花洒 卫生间 shower stall", supports=[0.1])
    _tiled(m, 1.2, 2.4, -0.57)
    m.box(0, 0.05, 0, 1.2, 0.1, 1.15, WALL)
    m.box(-0.58, 1.15, 0, 0.04, 2.1, 1.12, GLASS)
    m.box(-0.31, 1.15, 0.55, 0.56, 2.1, 0.04, GLASS)
    for y in (1.07, 2.04):
        m.cyl(0, y, -0.49, 0.036, 0.13, STEEL, axis="z")
    m.cyl(0, 1.59, -0.458, 0.025, 1.2, STEEL)
    m.cyl(0, 2.18, -0.26, 0.025, 0.45, STEEL, axis="z")
    m.cyl(0, 2.15, -0.05, 0.15, 0.05, SLATE)
    m.cyl(0, 1.07, -0.45, 0.053, 0.37, STEEL, axis="x")

    m = model("toilet", "座便器", "Flush toilet", "卫生间 马桶 toilet WC", supports=[0.45])
    m.cyl(0, 0.16, 0, 0.155, 0.32, IVORY, top=0.12)
    m.ball(0, 0.316, 0.047, 0.206, 0.119, 0.29, IVORY)
    m.ball(0, 0.418, 0.047, 0.213, 0.032, 0.284, WALL)
    m.box(0, 0.583, -0.23, 0.389, 0.398, 0.17, IVORY, bevel=0.025)
    m.box(0, 0.793, -0.23, 0.408, 0.03, 0.19, WALL)
    m.cyl(0, 0.811, -0.23, 0.041, 0.009, STEEL)

    m = model("laundry", "洗烘壁龛", "Laundry alcove", "洗衣机 烘干机 utility washer dryer")
    for side in SIDES:
        m.box(side * 0.36, 0.97, 0, 0.06, 1.94, 0.78, TAN)
    for i in range(2):
        y = i * 0.93
        m.box(0, y + 0.01, 0, 0.68, 0.02 if not i else 0.04, 0.73, WOOD)
        m.box(0, y + 0.47, 0, 0.635, 0.9, 0.71, IVORY)
        m.cyl(0, y + 0.43, 0.366, 0.25, 0.064, STEEL, axis="z", n=20)
        m.cyl(0, y + 0.43, 0.4, 0.2, 0.035, INK, axis="z", n=20)
        m.box(0.121, y + 0.795, 0.36, 0.286, 0.098, 0.026, SLATE)
        m.cyl(-0.146, y + 0.795, 0.37, 0.063, 0.05, STEEL, axis="z")
    m.box(0, 1.94, 0, 0.78, 0.06, 0.79, WOOD)

    m = model("hearth", "石砌壁炉", "Stone fireplace", "客厅 炉台 fireplace mantel", supports=[1.21])
    m.box(0, 0.6, -0.15, 1.52, 1.2, 0.32, SLATE)
    m.box(0, 0.08, 0.18, 1.8, 0.16, 0.8, WALL)
    for side in SIDES:
        for i in range(4):
            m.box(side * 0.612, 0.26 + i * 0.21, 0.16, 0.31, 0.205, 0.35, WALL)
        m.cyl(0, 0.25, 0.18 + side * 0.077, 0.083, 0.68, WOOD, axis="x", rot=(0, side * 0.13, 0))
    m.box(0, 1.024, 0.11, 1.56, 0.17, 0.48, WALL)
    m.box(0, 1.16, 0, 1.74, 0.1, 0.8, TAN)

    m = model("radiator", "壁挂暖气片", "Panel radiator", "暖气 供暖 heater radiator")
    for y in (0.14, 0.68):
        m.cyl(0, y, 0, 0.035, 1.27, STEEL, axis="x")
    for i in range(15):
        m.box(i * 0.08 - 0.56, 0.41, 0, 0.06, 0.64, 0.146, IVORY, bevel=0.018)
    for side in SIDES:
        m.cyl(side * 0.625, 0.08, 0, 0.021, 0.16, STEEL)

    m = model("stage", "幕布舞台", "Proscenium stage", "剧院 演出 剧场 theatre curtain", supports=[0.6])
    m.box(0, 0.273, 0, 8, 0.546, 4.4, WOOD)
    m.box(0, 0.573, 0, 8.04, 0.054, 4.44, TAN)
    m.box(0, 2.61, -2.13, 8, 4.02, 0.14, SLATE)
    for side in SIDES:
        m.box(side * 3.85, 2.6, 0, 0.3, 4, 4.25, WOOD)
        for i in range(6):
            m.cyl(side * (2.71 + i * 0.211), 2.6, 2, 0.163, 4, BRICK if i % 2 else 0x793339)
    m.box(0, 4.49, 0, 8, 0.32, 4.4, WOOD)
    m.box(0, 4.31, 2.16, 8, 0.62, 0.24, BRICK)
    m.box(0, 4, 2.17, 8, 0.062, 0.26, GOLD)
