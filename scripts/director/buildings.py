"""Street-scale exteriors. X/Z locate the plan center and Y the lowest floor."""

from math import atan2, hypot

STONE, CREAM, CLAY, BRICK = 0xBEBAB0, 0xF3E6D1, 0xC67552, 0xA55642
SLATE, IRON, GLASS, SKY = 0x536476, 0x334556, 0x648EA2, 0x9ABFC8
PINE, HONEY, MINT, CORAL = 0x437771, 0xDDA154, 0xAABFAC, 0xD45144
SIDES = (-1, 1)


def _centers(size, count):
    return [(i + 0.5) * size / count - size / 2 for i in range(count)]


def _gable(m, x, y, z, w, d, rise, wall, roof):
    # Extrude the end triangles. The roof extends beyond both eaves.
    m.mesh(
        [
            (x + u, y + v, z + side * d / 2)
            for side in SIDES
            for u, v in ((-w / 2, 0), (w / 2, 0), (0, rise))
        ],
        [(2, 1, 0), (3, 4, 5), (0, 1, 4, 3), (1, 2, 5, 4), (2, 0, 3, 5)],
        wall,
    )
    for side in SIDES:
        m.box(
            x + side * w / 4,
            y + rise / 2,
            z,
            hypot(w / 2, rise) + 0.65,
            0.22,
            d + 0.8,
            roof,
            rot=(0, 0, -side * atan2(rise, w / 2)),
        )
    m.box(x, y + rise + 0.12, z, 0.28, 0.22, d + 0.9, roof)


def _entry(m, x, y, z, w=2, depth=1.3, color=SLATE):
    m.box(x, y + 1.2, z + 0.12, w + 0.26, 2.4, 0.26, IRON)
    for side in SIDES:
        m.box(x + side * w / 4, y + 1.22, z + 0.26, w / 2 - 0.05, 2.16, 0.08, GLASS)
        m.box(x + side * 0.1, y + 1.12, z + 0.34, 0.05, 0.53, 0.08, CREAM)
    m.box(x, y + 2.53, z + depth / 2, w + 0.8, 0.21, depth, color)
    m.box(x, y + 0.05, z + 0.32, w + 0.52, 0.1, 0.7, STONE)


def _balcony(m, x, y, z, width, depth=1.1):
    m.box(x, y + 0.09, z + depth / 2, width, 0.18, depth, STONE)
    m.box(x, y + 0.68, z + depth - 0.06, width - 0.04, 0.98, 0.1, SKY)
    m.box(x, y + 1.19, z + depth - 0.06, width, 0.06, 0.14, IRON)
    for side in SIDES:
        m.box(x + side * (width / 2 - 0.07), y + 0.69, z + depth / 2, 0.14, 1.02, depth - 0.12, CREAM)


def _block(
    m,
    w,
    d,
    levels,
    bays,
    wall=CREAM,
    *,
    x=0,
    y=0,
    z=0,
    floor=3.2,
    balconies=(),
    entry=True,
    pitch=0,
    roof=SLATE,
    side_bays=2,
):
    """Masonry volume with a regular grid and optional projecting balcony bays."""
    height = levels * floor
    m.box(x, y + height / 2, z, w, height, d, wall)
    front = z + d / 2
    m.box(x, y + 0.18, z, w + 0.12, 0.36, d + 0.12, SLATE)
    for i in range(levels):
        base = y + i * floor
        if i:
            m.box(x, base, z, w + 0.21, 0.15, d + 0.21, CREAM)
        for j, offset in enumerate(_centers(w, bays)):
            if not i and entry and j == bays // 2:
                _entry(m, x + offset, base, front, min(2, w / bays - 0.5))
            else:
                wide = w / bays * 0.62
                balcony = i and j in balconies
                low = 0.22 if balcony else 0.84
                high = floor - 0.62
                mid = base + (low + high) / 2
                m.box(x + offset, mid, front + 0.035, wide + 0.16, high - low + 0.16, 0.1, IRON)
                m.box(x + offset, mid, front + 0.1, wide, high - low, 0.06, SKY)
                m.box(x + offset, mid, front + 0.15, 0.08, high - low + 0.1, 0.06, SLATE)
                if balcony:
                    _balcony(m, x + offset, base, front, wide + 0.52)
                else:
                    m.box(x + offset, base + low - 0.1, front + 0.13, wide + 0.36, 0.12, 0.37, STONE)
            m.box(x + offset, base + floor / 2, z - d / 2, w / bays * 0.52, floor * 0.53, 0.14, GLASS)
        for side in SIDES:
            for offset in _centers(d, side_bays):
                m.box(
                    x + side * w / 2,
                    base + floor / 2,
                    z + offset,
                    0.14,
                    floor * 0.54,
                    d / side_bays * 0.5,
                    GLASS,
                )
    if pitch:
        _gable(m, x, y + height, z, w, d, pitch, wall, roof)
    else:
        m.box(x, y + height, z, w + 0.48, 0.26, d + 0.48, roof)
    return y + height


def _curtain(m, x, y, z, w, d, levels, glass=GLASS, trim=CREAM, bay=3):
    """Continuous glazing with separate slab edges and vertical mullions."""
    height = levels * 3.6
    m.box(x, y + height / 2, z, w, height, d, glass)
    for i in range(levels):
        m.box(x, y + 3.6 * i + 0.34, z, w + 0.24, 0.66, d + 0.24, SLATE)
    for side in SIDES:
        for offset in _centers(w, round(w / bay)):
            m.box(x + offset, y + height / 2, z + side * (d / 2 + 0.09), 0.19, height, 0.23, trim)
        for offset in _centers(d, round(d / bay)):
            m.box(x + side * (w / 2 + 0.09), y + height / 2, z + offset, 0.23, height, 0.19, trim)
    m.box(x, y + height, z, w + 0.76, 0.42, d + 0.76, trim)
    return y + height


def _shutter(m, x, z, w, h):
    m.box(x, h / 2, z, w + 0.4, h, 0.24, IRON)
    for i in range(8):
        m.box(x, (i + 0.5) * h / 8, z + 0.13, w, h / 8 - 0.035, 0.08, STONE)
    m.box(x, h, z + 0.27, w + 0.7, 0.22, 0.76, SLATE)


def _shop(m, w, d, color):
    m.box(0, 1.9, 0, w, 3.8, d, CREAM)
    m.box(0, 3.6, 0, w + 0.36, 0.52, d + 0.36, color)
    _entry(m, 0, 0, d / 2, color=color)
    for side in SIDES:
        x = side * (w / 4 + 0.65)
        m.box(x, 1.58, d / 2, w / 2 - 1.72, 2.57, 0.18, IRON)
        for j in SIDES:
            m.box(x + j * (w / 2 - 1.8) / 4, 1.58, d / 2 + 0.1, (w / 2 - 2) / 2, 2.35, 0.09, GLASS)
        m.box(side * w / 2, 1.6, 0, 0.18, 2.44, d * 0.72, GLASS)


def build(model):
    m = model("bungalow", "红顶平房", "Red-roof bungalow", "住宅 郊区 house home")
    _block(m, 9, 7, 1, 3, pitch=2.7, roof=CLAY)
    m.box(2.5, 4.18, -1, 1, 3, 0.92, BRICK)
    m.box(2.5, 5.71, -1, 1.24, 0.24, 1.16, SLATE)
    m.box(0, 2.79, 4.6, 8.5, 0.24, 2.6, CLAY)
    m.box(0, 0.1, 4.6, 8.5, 0.2, 2.6, STONE)
    for x in (-4, -1.5, 1.5, 4):
        m.box(x, 1.42, 5.6, 0.18, 2.64, 0.18, CREAM)

    m = model("duplex", "双拼住宅", "Semi-detached homes", "双户 别墅 duplex houses")
    for side, wall in zip(SIDES, (MINT, CREAM)):
        _block(m, 7, 8, 2, 3, wall, x=side * 3.8, balconies=(1,), pitch=2, side_bays=0)
    m.box(0, 3.2, 0, 0.61, 6.4, 7.82, BRICK)

    m = model("terrace", "联排街屋", "Terraced houses", "排屋 街区 townhouses row")
    for i, wall in enumerate((CLAY, CREAM, MINT, BRICK)):
        x = (i - 1.5) * 5.4
        _block(m, 5.36, 8, 3, 3, wall, x=x, z=i * 0.62, balconies=(0, 2), side_bays=0)
        m.box(x, 10.05, i * 0.62 + 3.82, 5.28, 0.64, 0.34, wall)
        m.box(x, 10.4, i * 0.62 + 3.82, 5.39, 0.14, 0.57, CREAM)

    m = model("villa", "悬挑别墅", "Cantilever villa", "现代 豪宅 villa luxury")
    _block(m, 12, 8, 1, 3, STONE, x=-1)
    _curtain(m, 1, 3.3, 0.6, 12, 8, 1, bay=2)
    _balcony(m, 1, 3.32, 4.6, 11.8, 1.75)
    m.box(-5.45, 3.8, 2, 1.2, 7.6, 6, CLAY)
    for z in SIDES:
        m.cyl(6.6, 1.67, z * 3.1, 0.19, 3.34, CREAM)

    m = model("chalet", "山间木屋", "Mountain chalet", "度假 小屋 cabin lodge")
    _block(m, 7.6, 9, 1, 3, HONEY, pitch=4.9)
    m.cyl(0, 5, 4.55, 0.88, 0.16, CREAM, axis="z")
    m.cyl(0, 5, 4.66, 0.69, 0.09, GLASS, axis="z")
    for side in SIDES:
        for i in range(9):
            m.cyl(side * 3.74, 0.18 + i * 0.35, 0, 0.18, 9.52, CLAY, axis="z", n=8)

    m = model("walkup", "多层公寓", "Walk-up flats", "住宅 小区 apartment balconies")
    h = _block(m, 21, 11, 6, 7, MINT, balconies=(0, 2, 4, 6), side_bays=3)
    m.box(0, h + 0.94, 0, 4, 1.9, 6, STONE)
    for x in SIDES:
        m.box(x * 1.5, h / 2, 5.76, 0.42, h, 0.58, CREAM)

    m = model("highrise", "高层住宅楼", "Residential high-rise", "住宅 公寓 tower flats")
    h = _block(m, 17, 15, 15, 5, STONE, balconies=(0, 1, 3, 4), side_bays=4)
    m.box(0, h / 2 + 1, -7.95, 5, h + 2, 3.2, CLAY)
    for x in SIDES:
        m.box(x * 1.72, h / 2 + 1, 7.66, 0.26, h + 2, 0.68, BRICK)
    m.box(0, h + 2, 0, 5, 0.45, 19.5, BRICK)

    m = model("hotel", "迎宾酒店", "Hotel with porte-cochère", "宾馆 住宿 lobby resort")
    _curtain(m, 0, 0, 0, 27, 14, 1)
    _block(m, 23, 12, 8, 7, CREAM, y=3.78, entry=False, balconies=(0, 6), roof=HONEY)
    _entry(m, 0, 0, 7, 4, 6, HONEY)
    for side in SIDES:
        m.cyl(side * 2.14, 1.23, 12.7, 0.2, 2.46, IRON)
        m.box(side * 9.5, 15, 6.1, 0.46, 23, 0.6, HONEY)

    m = model("office", "玻璃办公楼", "Glass office building", "商务 写字楼 offices")
    h = _curtain(m, 0, 0, 0, 23, 15, 9, bay=2)
    _entry(m, 0, 0, 7.5, 4.8, 3.2)
    m.box(0, h + 1, 0, 10, 2, 8, SLATE)
    m.box(-10, h / 2 + 0.35, 0, 3.7, h + 0.7, 16.5, STONE)

    m = model("spire", "退台摩天楼", "Stepped skyscraper", "高楼 天际线 skyscraper tower")
    h = 0
    for width, floors in ((28, 3), (22, 13), (17, 6), (12, 4)):
        h = _curtain(m, 0, h, 0, width, width, floors, trim=STONE, bay=4)
    _entry(m, 0, 0, 14, 5, 4)
    m.cyl(0, h + 2, 0, 4, 4, SLATE, top=1.6)
    m.cyl(0, h + 9, 0, 0.55, 10, STONE, top=0.14)

    m = model("skybridge", "连廊双子楼", "Skybridge towers", "高楼 双塔 twin towers")
    for side in SIDES:
        _curtain(m, side * 12, 0, 0, 14, 14, 13, SKY, IRON)
        _entry(m, side * 12, 0, 7, 4, 2.8)
    _curtain(m, 0, 32.4, 0, 10, 7, 2)

    m = model("town_hall", "市政厅", "Town hall", "政府 钟楼 city clock")
    _block(m, 24, 11, 3, 9, BRICK)
    m.box(0, 7.6, 5.74, 5.5, 15.2, 4.5, CREAM)
    _entry(m, 0, 0, 7.98, 3)
    m.cyl(0, 12.3, 8, 1.96, 0.15, IRON, axis="z", n=24)
    m.cyl(0, 12.3, 8.12, 1.77, 0.1, CREAM, axis="z", n=24)
    for x, y in ((-0.9, 12.8), (0.4, 13.7)):
        m.beam((0, 12.3, 8.2), (x, y, 8.2), 0.09, IRON)
    m.cyl(0, 16.93, 5.74, 4.4, 3.62, PINE, n=4, top=0, rot=(0, 0.7854, 0))

    m = model("school", "学校教学楼", "School classroom block", "校园 中学 campus school")
    _block(m, 36, 10, 4, 11, CREAM, side_bays=3)
    _curtain(m, -10, 0, 5.4, 5, 5, 4, SKY, CLAY, 1.65)
    for i in range(4):
        m.box(0, i * 3.2 + 2.95, 5.68, 36.3, 0.25, 1.5, CLAY)
    for x in (-17, -4, 4, 10, 17):
        m.box(x, 6.4, 6.15, 0.35, 12.8, 0.35, STONE)

    m = model("hospital", "综合医院", "General hospital", "医疗 门诊 hospital clinic")
    _block(m, 30, 14, 2, 9, MINT)
    _block(m, 18, 11, 6, 5, y=6.52, entry=False, roof=PINE)
    m.box(0, 15.7, 5.8, 4.2, 19.5, 1, CREAM)
    for w, h in ((3, 0.91), (0.91, 3)):
        m.box(0, 22, 6.36, w, h, 0.15 if w == 3 else 0.19, PINE)
    m.box(0, 3.08, 9, 11, 0.41, 4.3, PINE)
    for side in SIDES:
        m.cyl(side * 5, 1.46, 10.7, 0.22, 2.92, STONE)

    m = model("museum", "柱廊博物馆", "Colonnaded museum", "艺术 展馆 classical museum")
    m.box(0, 4.3, -2, 22, 8.6, 12, STONE)
    for i in range(4):
        m.box(0, 0.1 + i * 0.2, 6, 22 - i * 0.5, 0.2, 8 - i * 0.9, CREAM)
    _entry(m, 0, 0.8, 4, 5, 1.5, CLAY)
    for x in _centers(21, 8):
        m.cyl(x, 4.38, 7, 0.44, 7.2, CREAM, top=0.35)
        for y in (1, 7.8):
            m.box(x, y, 7, 1.24, 0.44, 1.24, CREAM)
    m.box(0, 8.36, 6, 22, 0.76, 4.25, CREAM)
    _gable(m, 0, 8.6, 0, 22, 16, 3, CREAM, SLATE)

    m = model("library", "挑檐图书馆", "Public library", "文化 阅览室 library")
    _curtain(m, 0, 0, 0, 18, 13, 2, SKY, STONE)
    _entry(m, 0, 0, 6.5, 4)
    m.box(0, 7.62, 0, 21, 0.64, 16, CREAM)
    for x in _centers(19, 25):
        if abs(x) > 2.5:
            m.box(x, 3.7, 6.94, 0.28, 7.4, 0.92, HONEY)

    m = model("cinema", "街角电影院", "Art deco cinema", "影院 霓虹 movie theater")
    _shop(m, 16, 18, BRICK)
    m.box(0, 6.75, 0, 15.72, 6, 17.82, CLAY)
    for i in range(3):
        m.box(0, 7 + i * 0.5, 9 + i * 0.24, 8 - i * 2, 7 + i, 0.32, CREAM if i != 1 else CORAL)
    m.box(0, 3.45, 10, 13, 1.25, 3.5, HONEY)
    m.box(0, 3.48, 11.74, 12.6, 0.9, 0.11, CREAM)
    for x in _centers(12.4, 18):
        m.ball(x, 2.94, 11.78, 0.11, 0.11, 0.11, CREAM, n=6, rings=3)

    m = model("market", "街边便利店", "Convenience store", "商店 超市 shop grocery")
    _shop(m, 11, 8, PINE)
    m.box(0, 3.21, 0, 11.3, 0.17, 8.3, HONEY)
    m.box(0, 3.88, 4.25, 4, 1.19, 0.29, MINT)
    for x in _centers(3, 3):
        m.box(x, 3.88, 4.43, 0.56, 0.66, 0.14, CREAM)

    m = model("cafe", "遮阳篷咖啡馆", "Sidewalk café", "商铺 餐馆 cafe bistro")
    _shop(m, 9, 6, BRICK)
    _block(m, 8.8, 5.8, 1, 3, STONE, y=3.84, entry=False, pitch=1.8, roof=BRICK)
    for i, x in enumerate(_centers(9, 15)):
        c = CREAM if i % 2 else CORAL
        m.box(x, 2.87, 3.85, 0.6, 0.1, 1.9, c, rot=(0.37, 0, 0))
        m.box(x, 2.4, 4.72, 0.6, 0.27, 0.12, c)

    m = model("fuel_stop", "加油站", "Fuel station", "公路 服务区 gas station")
    _shop(m, 10, 5, SLATE)
    m.box(0, 4.8, 8, 16, 0.65, 9, CORAL)
    m.box(0, 4.43, 8, 15.82, 0.14, 8.82, CREAM)
    for x in SIDES:
        m.box(x * 4, 0.12, 8, 1.9, 0.24, 6, STONE)
        m.box(x * 4, 2.28, 8, 0.58, 4.2, 0.58, SLATE)
        for z in (6, 10):
            m.box(x * 4, 1.05, z, 1, 1.64, 0.72, CREAM)
            m.box(x * 4, 0.56, z, 1.08, 0.61, 0.78, CORAL)
            m.box(x * 4, 1.5, z, 1.05, 0.41, 0.79, IRON)

    m = model("station", "火车站", "Railway station", "交通 车站 terminal rail")
    _block(m, 32, 12, 2, 11, STONE, roof=PINE)
    _curtain(m, 0, 0, 4, 10, 8, 3, SKY, IRON, 1.5)
    _entry(m, 0, 0, 8, 5, 3, PINE)
    _gable(m, 0, 10.96, 4, 10, 8, 2.35, CREAM, PINE)
    m.box(0, 4.16, -9, 38, 0.35, 6.4, PINE)
    for x in _centers(36, 8):
        m.cyl(x, 2, -11, 0.18, 4, IRON)

    m = model("warehouse", "装卸仓库", "Loading warehouse", "物流 货运 storage depot")
    m.box(0, 3.4, 0, 18, 6.8, 24, STONE)
    _gable(m, 0, 6.8, 0, 18, 24, 2.5, STONE, PINE)
    for x in (-5.7, 0, 5.7):
        _shutter(m, x, 12, 4.35, 4.35)
    for x in SIDES:
        for z in _centers(24, 9):
            m.box(x * 9, 5.1, z, 0.14, 1.4, 2.28, GLASS)
            m.box(x * 9, 3.32, z - 1.26, 0.28, 6.64, 0.18, SLATE)

    m = model("factory", "工业厂房", "Factory with chimneys", "工厂 车间 industry plant")
    for x in (-8, 0, 8):
        m.box(x, 3.48, 0, 7.99, 6.96, 15, BRICK)
        _gable(m, x, 6.96, 0, 8, 15, 2.45, STONE, SLATE)
        m.box(x, 5.6, 7.51, 6, 1.74, 0.21, SKY)
        _shutter(m, x, 7.5, 4, 3.8)
    for x in (-9, -5):
        m.cyl(x, 9, -6, 1.38, 18, CLAY, top=0.88)
        for y in (15, 17.8):
            m.cyl(x, y, -6, 1.03, 0.65, CREAM)

    m = model("parking_deck", "立体停车楼", "Parking garage", "停车场 车库 parking structure")
    for i in range(5):
        m.box(0, 0.14 + i * 3, 0, 21, 0.28, 15, STONE)
        for side in SIDES:
            if i == 0 and side == 1:
                for x in SIDES:
                    m.box(x * 6.75, 0.72, 7.3, 7.5, 0.87, 0.26, CREAM)
            else:
                m.box(0, 0.72 + i * 3, side * 7.3, 21, 0.87, 0.26, CREAM)
            m.box(side * 10.3, 0.72 + i * 3, 0, 0.25, 0.87, 14.4, CREAM)
    for x in _centers(20, 5):
        for z in (-6.7, 0, 6.7):
            m.box(x, 6, z, 0.51, 12, 0.51, SLATE)
    m.box(6.7, 7, 7.2, 4.2, 14, 3.8, HONEY)
    _entry(m, 6.7, 0, 9.1)

    m = model("lighthouse", "海岸灯塔", "Coastal lighthouse", "海边 港口 beacon coast")
    for i in range(5):
        m.cyl(0, 1.5 + i * 3, 0, 3 - i * 0.25, 3, CREAM if i % 2 == 0 else CORAL, top=2.75 - i * 0.25, n=20)
    _entry(m, 0, 0, 2.86, 1.5)
    m.cyl(0, 15.16, 0, 2.64, 0.36, SLATE, n=20)
    m.cyl(0, 16.54, 0, 1.54, 2.4, HONEY)
    for x in SIDES:
        for z in SIDES:
            m.cyl(x * 1.13, 16.54, z * 1.13, 0.1, 2.45, IRON)
    m.cyl(0, 18.5, 0, 2.15, 1.6, CORAL, top=0.28)
    m.ball(0, 19.35, 0, 0.29, 0.36, 0.29, HONEY)
