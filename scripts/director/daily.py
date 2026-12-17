"""Personal belongings, small electronics, tableware and story props."""

from math import cos, sin, tau

ink, graphite, nickel = 0x24232B, 0x424D5E, 0xADC0C9
cocoa, leather, tan = 0x553634, 0xAC6038, 0xDEAC74
brass, ivory, milk = 0xE3A53F, 0xF3DFC1, 0xFFF6E8
sea, aqua, sky, denim = 0x176D6B, 0x77BFB5, 0x8ECAE2, 0x345884
wine, coral, pink, leaf = 0x89283F, 0xE45541, 0xF2A39A, 0x618358
sides = (-1, 1)


def arch(m, x, y, z, w, h, r, c):
    for s in sides:
        m.beam((x + s * w / 2, y, z), (x + s * w * 0.38, y + h, z), r, c)
    m.beam((x - w * 0.38 - r / 2, y + h, z), (x + w * 0.38 + r / 2, y + h, z), r, c)


def turned(m, profile, n=16):
    """Revolve successive (bottom radius, top radius, height, colour) sections."""
    y = 0
    for r, t, h, c in profile:
        m.cyl(0, y + h / 2, 0, r, h, c, top=t, n=n)
        y += h


def lens(m, x, y, z, r):
    for i, c in enumerate((ink, nickel, graphite, ink, denim)):
        m.cyl(x, y, z + i * r * 0.46, r * (1 - i * 0.07), r * (0.22 if i == 4 else 0.71), c, axis="z", n=20)
    m.ball(x - r * 0.2, y + r * 0.22, z + 1.96 * r, r * 0.159, r * 0.159, r * 0.04, sky, n=8, rings=4)


def build(model):
    m = model("backpack", "双肩背包", "Backpack", "书包 旅行 school bag")
    m.box(0, 0.209, 0, 0.319, 0.418, 0.176, denim, bevel=0.071)
    m.box(0, 0.122, 0.105, 0.255, 0.185, 0.091, sea, bevel=0.041)
    m.box(0, 0.159, 0.15, 0.206, 0.009, 0.005, nickel)
    m.box(-0.076, 0.145, 0.154, 0.014, 0.032, 0.006, brass)
    m.box(0, 0.296, 0.091, 0.064, 0.057, 0.012, tan, rot=(0, 0, 0.785))
    arch(m, 0, 0.412, 0, 0.104, 0.056, 0.012, cocoa)
    for s in sides:
        m.box(s * 0.157, 0.115, 0, 0.056, 0.149, 0.137, sea, bevel=0.023)
        m.beam((s * 0.079, 0.376, -0.076), (s * 0.118, 0.243, -0.165), 0.021, denim)
        m.beam((s * 0.118, 0.243, -0.165), (s * 0.126, 0.055, -0.07), 0.019, denim)

    m = model("satchel", "邮差包", "Messenger bag", "单肩包 皮包 satchel shoulder")
    m.box(0, 0.136, 0, 0.362, 0.272, 0.12, leather, bevel=0.026)
    m.box(0, 0.208, 0.051, 0.36, 0.151, 0.044, tan, bevel=0.019)
    for s in sides:
        m.box(s * 0.111, 0.152, 0.076, 0.029, 0.2, 0.009, cocoa)
        m.box(s * 0.111, 0.119, 0.084, 0.043, 0.031, 0.01, brass)
        m.beam((s * 0.176, 0.174, 0), (s * 0.052, 0.596, 0), 0.013, cocoa)
    m.cyl(0, 0.596, 0, 0.019, 0.121, cocoa, axis="x")

    m = model("briefcase", "公文包", "Briefcase", "商务 手提箱 business attache")
    m.box(0, 0.153, 0, 0.434, 0.306, 0.109, cocoa, bevel=0.019)
    m.box(0, 0.153, 0.021, 0.439, 0.311, 0.012, tan, bevel=0.004)
    arch(m, 0, 0.305, 0, 0.138, 0.062, 0.013, ink)
    for s in sides:
        m.box(s * 0.134, 0.304, 0, 0.054, 0.02, 0.08, brass)
        m.box(s * 0.134, 0.277, 0.057, 0.037, 0.044, 0.008, brass)

    m = model("canvas_tote", "帆布袋", "Canvas tote", "手提 环保 布包 shopping bag")
    m.box(0, 0.179, 0, 0.352, 0.358, 0.115, ivory, bevel=0.03)
    for s in sides:
        arch(m, 0, 0.335, s * 0.052, 0.17, 0.195, 0.013, sea)
        for i in sides:
            m.box(i * 0.084, 0.182, s * 0.057, 0.026, 0.35, 0.006, sea)
    m.cyl(0, 0.176, 0.057, 0.06, 0.008, coral, axis="z", n=16)
    m.box(0, 0.128, 0.062, 0.127, 0.017, 0.004, brass)

    m = model("duffel", "运动旅行包", "Duffel bag", "健身 行李 sports gym bag")
    m.cyl(0, 0.137, 0, 0.137, 0.491, sea, axis="x", n=16)
    for s in sides:
        m.cyl(0.255 * s, 0.137, 0, 0.123, 0.048, denim, axis="x", n=16)
        m.cyl(0.121 * s, 0.137, 0, 0.141, 0.034, ink, axis="x", n=16)
        arch(m, 0, 0.244, 0.082 * s, 0.241, 0.124, 0.016, ink)
    m.box(0, 0.14, 0.137, 0.118, 0.045, 0.008, ivory, bevel=0.003)

    m = model("handbag", "手提女包", "Top-handle handbag", "皮包 女士 purse leather bag")
    m.box(0, 0.099, 0, 0.265, 0.198, 0.111, wine, bevel=0.031)
    m.box(0, 0.163, 0.053, 0.255, 0.096, 0.02, coral, bevel=0.009)
    m.cyl(0, 0.122, 0.065, 0.019, 0.013, brass, axis="z")
    for s in sides:
        arch(m, 0, 0.192, s * 0.024, 0.14, 0.095, 0.009, wine)
        for i in sides:
            m.box(i * 0.071, 0.192, s * 0.037, 0.026, 0.026, 0.031, brass)

    m = model("paper_bag", "购物纸袋", "Paper shopping bag", "商场 礼品 shopping carrier")
    for s in sides:
        m.box(0, 0.19, 0.077 * s, 0.291, 0.38, 0.005, coral)
        m.box(0.144 * s, 0.19, 0, 0.005, 0.38, 0.15, wine)
        arch(m, 0, 0.369, s * 0.07, 0.13, 0.118, 0.006, ivory)
        m.box(0, 0.055, 0.08 * s, 0.29, 0.016, 0.003, brass)
    m.box(0, 0.006, 0, 0.286, 0.012, 0.153, wine)
    m.box(0, 0.195, 0.081, 0.084, 0.084, 0.004, ivory, rot=(0, 0, 0.785))

    m = model("wallet", "钱包", "Wallet", "钱夹 皮夹 卡包 cash card")
    m.box(0, 0.012, 0, 0.124, 0.024, 0.097, cocoa, bevel=0.01)
    for i in range(3):
        m.box(0, 0.012 + 0.004 * i, -0.039 - i * 0.006, 0.089, 0.003, 0.065, (aqua, ivory, denim)[i])
    m.box(0.044, 0.025, 0, 0.047, 0.006, 0.033, leather, bevel=0.002)
    m.cyl(0.03, 0.029, 0, 0.007, 0.004, brass)

    m = model("umbrella", "撑开的雨伞", "Open umbrella", "雨天 遮阳 parasol rain")
    m.cyl(0, 0.411, 0, 0.009, 0.809, nickel)
    for i in range(10):
        a = tau * i / 10
        b = tau * (i + 1) / 10
        v = [
            (0, 0.782, 0),
            (0.331 * cos(a), 0.728, 0.331 * sin(a)),
            (0.331 * cos(b), 0.728, 0.331 * sin(b)),
            (0.546 * cos(a), 0.541, 0.546 * sin(a)),
            (0.546 * cos(b), 0.541, 0.546 * sin(b)),
        ]
        inner = [(x, y - 0.003, z) for x, y, z in v]
        m.mesh(
            v + inner,
            [(0, 2, 1), (1, 2, 4, 3), (5, 6, 7), (6, 8, 9, 7), (3, 4, 9, 8)],
            wine if i % 2 else coral,
        )
        m.beam(v[0], v[1], 0.004, ivory, n=6)
        m.beam(v[1], v[3], 0.004, ivory, n=6)
    m.cyl(0, 0.097, 0, 0.018, 0.174, cocoa)
    m.beam((0, 0.018, 0), (0.074, 0.018, 0), 0.018, cocoa)
    m.cyl(0.074, 0.044, 0, 0.018, 0.072, cocoa)
    m.cyl(0, 0.795, 0, 0.017, 0.05, brass)

    m = model("sunglasses", "太阳镜", "Sunglasses", "墨镜 眼镜 shades glasses")
    m.cyl(0, 0.031, 0, 0.003, 0.047, brass, axis="x")
    for s in sides:
        m.torus(0.036 * s, 0.03, 0, 0.029, 0.003, cocoa, axis="z", n=20)
        m.cyl(0.036 * s, 0.03, 0, 0.028, 0.004, graphite, axis="z", n=20)
        m.beam((s * 0.064, 0.037, 0), (s * 0.069, 0.037, -0.105), 0.003, brass)
        m.beam((s * 0.069, 0.037, -0.105), (s * 0.058, 0.012, -0.137), 0.004, cocoa)

    m = model("laptop", "笔记本电脑", "Open laptop", "电脑 办公 notebook computer")
    m.box(0, 0.009, 0, 0.35, 0.018, 0.232, nickel, bevel=0.006)
    m.box(0, 0.129, -0.133, 0.349, 0.23, 0.012, ink, rot=(-0.19, 0, 0), bevel=0.005)
    m.box(0, 0.131, -0.127, 0.332, 0.211, 0.003, denim, rot=(-0.19, 0, 0))
    m.box(0, 0.019, 0.068, 0.128, 0.003, 0.071, graphite, bevel=0.001)
    for i in range(5):
        for j in range(13):
            m.box((j - 6) * 0.023, 0.02, -0.084 + i * 0.023, 0.021, 0.004, 0.019, ink)
    m.cyl(0, 0.017, -0.106, 0.009, 0.295, graphite, axis="x")

    m = model("tablet", "平板电脑", "Tablet", "电子屏 触控 pad touchscreen")
    m.box(0, 0.006, 0, 0.175, 0.012, 0.248, graphite, bevel=0.005)
    m.box(0, 0.012, 0, 0.16, 0.002, 0.225, denim)
    for i in range(3):
        for j in range(4):
            m.box(
                (i - 1) * 0.048,
                0.014,
                (j - 2) * 0.042,
                0.022,
                0.002,
                0.022,
                (aqua, coral, brass, ivory)[(i + j) % 4],
            )
    m.cyl(0, 0.012, 0.118, 0.004, 0.001, nickel)

    m = model("camera", "单反相机", "SLR camera", "摄影 照相机 DSLR photo")
    m.box(0, 0.046, 0, 0.152, 0.092, 0.062, ink, bevel=0.012)
    m.box(0.059, 0.045, 0.026, 0.041, 0.089, 0.062, graphite, bevel=0.015)
    m.box(-0.009, 0.094, 0, 0.058, 0.035, 0.054, nickel, bevel=0.012)
    m.box(-0.009, 0.101, 0.029, 0.041, 0.011, 0.009, milk)
    m.cyl(0.055, 0.095, 0.02, 0.013, 0.016, coral)
    lens(m, -0.01, 0.046, 0.04, 0.039)

    m = model("camcorder", "手持摄像机", "Camcorder", "录像机 DV video camera")
    m.box(0, 0.046, 0, 0.091, 0.092, 0.187, graphite, bevel=0.022)
    arch(m, 0, 0.089, 0, 0.067, 0.058, 0.011, ink)
    lens(m, 0, 0.045, 0.096, 0.042)
    m.box(-0.104, 0.049, -0.035, 0.122, 0.076, 0.013, ink, bevel=0.005)
    m.box(-0.105, 0.049, -0.042, 0.106, 0.059, 0.004, sky)
    m.cyl(0.043, 0.069, -0.057, 0.011, 0.014, coral, axis="x")

    m = model("headphones", "头戴耳机", "Headphones", "音乐 耳麦 stereo headset")
    for i in range(10):
        a = tau * i / 20
        b = a + tau / 20
        m.beam(
            (0.095 * cos(a), 0.099 + 0.121 * sin(a), 0),
            (0.095 * cos(b), 0.099 + 0.121 * sin(b), 0),
            0.011,
            graphite,
        )
    for s in sides:
        m.box(0.095 * s, 0.082, 0, 0.014, 0.051, 0.023, nickel)
        m.ball(s * 0.094, 0.057, 0, 0.024, 0.057, 0.052, ink)
        m.cyl(0.115 * s, 0.056, 0, 0.034, 0.016, brass, axis="x")
        m.cyl(0.124 * s, 0.056, 0, 0.029, 0.008, graphite, axis="x")

    m = model("boombox", "便携收录机", "Portable cassette stereo", "磁带 音响 boombox music")
    m.box(0, 0.118, 0, 0.538, 0.236, 0.135, graphite, bevel=0.021)
    arch(m, 0, 0.232, 0, 0.281, 0.074, 0.014, ink)
    for s in sides:
        m.cyl(0.164 * s, 0.111, 0.069, 0.088, 0.023, ink, axis="z", n=20)
        m.torus(0.164 * s, 0.111, 0.08, 0.087, 0.008, nickel, axis="z", n=20)
        m.cyl(0.164 * s, 0.111, 0.083, 0.037, 0.013, graphite, axis="z")
    m.box(0, 0.084, 0.068, 0.135, 0.076, 0.017, nickel)
    m.box(0, 0.09, 0.077, 0.088, 0.031, 0.006, ink)
    m.box(0, 0.174, 0.069, 0.116, 0.033, 0.011, aqua)
    for i in range(6):
        m.box(-0.067 + i * 0.027, 0.238, 0.04, 0.022, 0.016, 0.031, coral if i == 0 else nickel)

    m = model("landline", "转盘电话", "Rotary telephone", "座机 复古 电话 desk phone")
    m.box(0, 0.039, 0, 0.237, 0.078, 0.19, wine, bevel=0.029)
    m.cyl(0, 0.081, 0.024, 0.065, 0.015, ivory, n=24)
    for i in range(10):
        a = tau * i / 11
        m.cyl(0.05 * cos(a), 0.09, 0.024 + 0.05 * sin(a), 0.009, 0.005, ink, n=8)
    m.cyl(0, 0.091, 0.024, 0.027, 0.008, brass)
    m.cyl(0, 0.132, -0.061, 0.019, 0.211, coral, axis="x")
    for s in sides:
        m.cyl(0.096 * s, 0.109, -0.061, 0.039, 0.068, coral, top=0.03)
        m.cyl(0.096 * s, 0.079, -0.061, 0.039, 0.013, wine)

    m = model("alarm", "双铃闹钟", "Twin bell alarm clock", "床头 时间 clock timer")
    m.cyl(0, 0.079, 0, 0.071, 0.057, coral, axis="z", n=24)
    m.cyl(0, 0.079, 0.03, 0.062, 0.005, ivory, axis="z", n=24)
    for s in sides:
        m.beam((0.042 * s, 0.029, 0), (0.057 * s, 0.004, 0), 0.006, brass)
        m.beam((0.028 * s, 0.131, 0), (0.056 * s, 0.162, 0), 0.006, brass)
        m.ball(0.055 * s, 0.153, 0, 0.039, 0.022, 0.035, coral, rot=(0, 0, -s * 0.54))
    m.beam((0, 0.079, 0.035), (-0.028, 0.105, 0.035), 0.004, ink)
    m.beam((0, 0.079, 0.035), (0.043, 0.091, 0.035), 0.003, ink)
    m.cyl(0, 0.154, 0, 0.008, 0.032, brass)

    m = model("gamepad", "游戏手柄", "Game controller", "主机 手柄 gamepad joystick")
    m.box(0, 0.026, 0, 0.152, 0.042, 0.068, ivory, bevel=0.018)
    for s in sides:
        m.ball(s * 0.066, 0.026, 0.023, 0.027, 0.026, 0.059, ivory, rot=(0, 0.324 * s, 0))
        m.cyl(0.026 * s, 0.049, 0.019, 0.012, 0.014, ink)
    for w, d in [(0.035, 0.011), (0.011, 0.035)]:
        m.box(-0.053, 0.049, -0.013, w, 0.007, d, graphite)
    for i, c in enumerate((aqua, coral, denim, brass)):
        m.cyl(0.053 + 0.013 * cos(i * tau / 4), 0.049, -0.011 + 0.013 * sin(i * tau / 4), 0.005, 0.007, c)

    m = model("mouse", "无线鼠标", "Wireless mouse", "办公 电脑 computer mouse")
    m.ball(0, 0.023, 0, 0.037, 0.023, 0.061, graphite, n=16)
    m.box(0, 0.041, -0.022, 0.002, 0.009, 0.034, ink)
    m.cyl(0, 0.044, -0.022, 0.009, 0.01, nickel, axis="x")
    m.box(0, 0.044, 0.022, 0.013, 0.003, 0.007, aqua)

    m = model("teapot", "紫砂壶", "Clay teapot", "茶壶 泡茶 tea pot")
    m.ball(0, 0.064, 0, 0.089, 0.064, 0.083, leather, n=16, rings=8)
    m.cyl(0, 0.008, 0, 0.05, 0.016, cocoa)
    m.cyl(0, 0.12, 0, 0.063, 0.019, cocoa, top=0.042)
    m.ball(0, 0.136, 0, 0.019, 0.014, 0.019, leather)
    m.torus(-0.081, 0.069, 0, 0.047, 0.012, cocoa, axis="z")
    m.beam((0.066, 0.044, 0), (0.109, 0.073, 0), 0.022, leather)
    m.beam((0.103, 0.067, 0), (0.134, 0.125, 0), 0.015, leather)
    m.cyl(0.134, 0.127, 0, 0.012, 0.004, cocoa)

    m = model("gaiwan", "盖碗", "Lidded tea bowl", "茶具 茶杯 porcelain gaiwan")
    turned(
        m,
        [
            (0.048, 0.073, 0.014, milk),
            (0.029, 0.061, 0.061, milk),
            (0.061, 0.061, 0.004, denim),
            (0.057, 0.027, 0.018, milk),
            (0.014, 0.018, 0.013, denim),
        ],
    )
    m.torus(0, 0.014, 0, 0.072, 0.003, denim)

    m = model("tea_tray", "功夫茶盘", "Gongfu tea tray", "茶具 茶海 tea set", supports=[0.045])
    m.box(0, 0.016, 0, 0.405, 0.032, 0.239, cocoa, bevel=0.012)
    for i in range(10):
        m.box(0, 0.037, (i - 4.5) * 0.022, 0.382, 0.016, 0.018, leather)
    for i in (-1, 0, 1):
        m.cyl(0.114 * i, 0.063, 0.034, 0.023, 0.036, milk, top=0.041)
        m.cyl(0.114 * i, 0.081, 0.034, 0.036, 0.003, tan)
        m.torus(0.114 * i, 0.081, 0.034, 0.041, 0.003, sea, n=12)

    m = model("flask", "保温杯", "Vacuum flask", "水壶 保温瓶 thermos")
    turned(
        m,
        [
            (0.041, 0.041, 0.016, nickel),
            (0.043, 0.043, 0.174, sea),
            (0.043, 0.032, 0.021, sea),
            (0.031, 0.031, 0.014, nickel),
            (0.042, 0.042, 0.047, graphite),
        ],
    )
    m.box(0, 0.124, 0.043, 0.024, 0.043, 0.004, ivory)
    m.torus(0.04, 0.248, 0, 0.022, 0.005, nickel, axis="z")

    m = model("bubble_tea", "珍珠奶茶", "Bubble tea", "饮料 奶茶 boba milk tea")
    turned(m, [(0.032, 0.048, 0.144, tan), (0.049, 0.049, 0.01, milk)])
    m.cyl(0.013, 0.182, 0, 0.007, 0.102, coral, rot=(0, 0, -0.24))
    m.cyl(0, 0.093, 0.04, 0.024, 0.006, wine, axis="z")
    for j in range(2):
        for i in range(13):
            a = (i + 0.5 * j) * tau / 13
            m.ball(
                0.033 * cos(a), 0.013 + j * 0.014, 0.033 * sin(a), 0.007, 0.007, 0.007, cocoa, n=6, rings=4
            )

    m = model("wine_bottle", "红酒瓶", "Wine bottle", "葡萄酒 餐厅 酒水 vineyard")
    turned(
        m,
        [
            (0.039, 0.039, 0.056, sea),
            (0.04, 0.04, 0.099, ivory),
            (0.039, 0.039, 0.052, sea),
            (0.039, 0.015, 0.044, sea),
            (0.015, 0.015, 0.031, sea),
            (0.017, 0.017, 0.056, wine),
        ],
    )
    m.box(0, 0.104, 0.04, 0.033, 0.034, 0.004, wine, rot=(0, 0, 0.785))
    m.torus(0, 0.324, 0, 0.016, 0.003, brass)

    m = model("flute", "香槟杯", "Champagne flute", "酒杯 高脚杯 toast glass")
    turned(
        m,
        [
            (0.033, 0.028, 0.005, sky),
            (0.005, 0.004, 0.101, nickel),
            (0.006, 0.027, 0.032, sky),
            (0.027, 0.026, 0.061, brass),
            (0.026, 0.024, 0.027, sky),
        ],
    )
    m.torus(0, 0.226, 0, 0.024, 0.002, milk)

    m = model("soda_can", "易拉罐", "Soda can", "汽水 饮料 罐装 soft drink")
    turned(
        m,
        [
            (0.027, 0.034, 0.011, nickel),
            (0.034, 0.034, 0.102, coral),
            (0.034, 0.028, 0.01, coral),
            (0.028, 0.028, 0.003, nickel),
        ],
    )
    m.torus(0, 0.126, 0, 0.028, 0.002, nickel)
    m.torus(0, 0.129, 0.006, 0.008, 0.002, graphite, n=10)
    m.cyl(0, 0.065, 0.033, 0.021, 0.006, ivory, axis="z")
    m.box(0, 0.065, 0.037, 0.034, 0.008, 0.003, wine, rot=(0, 0, 0.45))

    m = model("water_bottle", "矿泉水瓶", "Water bottle", "饮用水 饮料 plastic water")
    turned(
        m,
        [
            (0.035, 0.035, 0.075, sky),
            (0.036, 0.036, 0.066, denim),
            (0.035, 0.035, 0.034, sky),
            (0.035, 0.015, 0.034, sky),
            (0.015, 0.015, 0.021, milk),
        ],
    )
    for y in (0.017, 0.039, 0.061, 0.162):
        m.torus(0, y, 0, 0.035, 0.002, aqua, n=12)
    m.box(0, 0.11, 0.036, 0.026, 0.027, 0.004, ivory, rot=(0, 0, 0.785))

    m = model("carton", "牛奶盒", "Milk carton", "早餐 乳品 dairy milk")
    m.box(0, 0.081, 0, 0.081, 0.162, 0.081, milk)
    m.box(0, 0.041, 0, 0.083, 0.069, 0.083, sky)
    for s in sides:
        m.box(s * 0.02, 0.18, 0, 0.058, 0.008, 0.081, denim, rot=(0, 0, -s * 0.785))
    m.box(0, 0.208, 0, 0.006, 0.024, 0.081, milk)
    m.cyl(0, 0.111, 0.041, 0.023, 0.005, denim, axis="z")

    m = model("plate", "瓷餐盘", "Dinner plate", "餐具 碟子 dish dining", supports=[0.018])
    turned(m, [(0.063, 0.065, 0.008, denim), (0.089, 0.126, 0.01, milk)], n=24)
    m.torus(0, 0.019, 0, 0.122, 0.006, milk, n=24)
    m.torus(0, 0.019, 0, 0.103, 0.002, denim, n=24)

    m = model("ramen", "拉面碗", "Ramen bowl", "面条 汤碗 noodles soup")
    turned(
        m,
        [
            (0.052, 0.052, 0.015, graphite),
            (0.058, 0.117, 0.078, wine),
            (0.117, 0.117, 0.008, ink),
            (0.112, 0.112, 0.002, leather),
        ],
        n=24,
    )
    for i in range(4):
        m.torus(-0.018, 0.104, 0.01, 0.034 + 0.009 * i, 0.004, tan, n=14)
    m.ball(0.042, 0.106, -0.037, 0.036, 0.008, 0.031, milk)
    m.ball(0.043, 0.112, -0.037, 0.018, 0.007, 0.016, brass)
    for i in range(3):
        m.box(-0.062 + i * 0.044, 0.121, -0.081, 0.039, 0.083, 0.005, leaf, rot=(-0.32, 0.14 * i, 0))

    m = model("bento", "便当盒", "Bento lunch", "午饭 饭盒 lunch box rice")
    m.box(0, 0.034, 0, 0.229, 0.068, 0.156, wine, bevel=0.017)
    m.box(0, 0.066, 0, 0.216, 0.009, 0.144, ink, bevel=0.004)
    m.box(-0.049, 0.071, 0, 0.109, 0.022, 0.134, milk, bevel=0.009)
    m.ball(-0.05, 0.083, 0, 0.016, 0.012, 0.016, coral)
    for i in range(3):
        m.box(0.056, 0.076, 0.015 + 0.02 * i, 0.074, 0.025, 0.017, brass, rot=(0, 0.06, 0), bevel=0.006)
        m.ball(0.03 + 0.025 * i, 0.077, -0.036, 0.018, 0.016, 0.021, leaf, n=8, rings=4)

    m = model("chopsticks", "筷子与筷托", "Chopsticks and rest", "餐具 就餐 chopsticks dining")
    m.box(0, 0.008, -0.051, 0.069, 0.016, 0.019, sea, bevel=0.006)
    for i in sides:
        m.beam((0.01 * i, 0.026, -0.115), (0.014 * i, 0.005, 0.121), 0.005, leather)
        m.beam((0.013 * i, 0.01, 0.065), (0.014 * i, 0.005, 0.121), 0.006, wine)
        m.beam((0.013 * i, 0.01, 0.065), (0.013 * i, 0.009, 0.071), 0.007, brass)

    m = model("skillet", "平底锅", "Frying pan", "锅 烹饪 煎锅 skillet")
    turned(m, [(0.118, 0.135, 0.038, graphite), (0.132, 0.132, 0.003, ink)], n=24)
    m.torus(0, 0.042, 0, 0.134, 0.007, nickel, n=24)
    m.beam((0.118, 0.026, 0), (0.195, 0.052, 0), 0.012, nickel)
    m.box(0.254, 0.062, 0, 0.176, 0.034, 0.047, cocoa, rot=(0, 0, 0.155), bevel=0.013)
    m.cyl(0.316, 0.09, 0, 0.009, 0.005, brass)

    m = model("moka", "摩卡壶", "Moka pot", "咖啡壶 coffee espresso maker")
    turned(
        m,
        [
            (0.057, 0.038, 0.075, nickel),
            (0.038, 0.038, 0.014, ink),
            (0.038, 0.062, 0.088, nickel),
            (0.063, 0.028, 0.015, graphite),
            (0.011, 0.017, 0.019, ink),
        ],
        n=8,
    )
    m.beam((-0.051, 0.166, 0), (-0.103, 0.173, 0), 0.013, ink)
    m.beam((-0.1, 0.176, 0), (-0.095, 0.082, 0), 0.013, ink)
    m.beam((0.041, 0.151, 0), (0.079, 0.181, 0), 0.016, nickel)

    m = model("birthday_cake", "生日蛋糕", "Birthday cake", "甜品 蜡烛 庆生 dessert party")
    turned(
        m,
        [
            (0.154, 0.154, 0.012, brass),
            (0.124, 0.124, 0.048, pink),
            (0.124, 0.124, 0.016, milk),
            (0.124, 0.124, 0.04, pink),
            (0.128, 0.128, 0.024, milk),
        ],
        n=24,
    )
    for i in range(10):
        a = tau * i / 10
        m.ball(
            0.102 * cos(a),
            0.149,
            0.102 * sin(a),
            0.016,
            0.019,
            0.016,
            coral if i % 2 else ivory,
            n=8,
            rings=4,
        )
    for i in (-1, 0, 1):
        m.cyl(0.038 * i, 0.179, 0, 0.006, 0.083, sea)
        m.ball(0.038 * i, 0.232, 0, 0.008, 0.015, 0.008, brass, n=8, rings=4)

    m = model("pizza", "披萨", "Pizza", "外卖 西餐 pie pepperoni")
    m.cyl(0, 0.012, 0, 0.169, 0.024, tan, n=24)
    m.cyl(0, 0.025, 0, 0.149, 0.008, brass, n=24)
    m.torus(0, 0.024, 0, 0.157, 0.012, tan, n=24)
    for i in range(9):
        a = i * tau / 9
        m.cyl(0.11 * cos(a), 0.032, 0.11 * sin(a), 0.023, 0.007, coral)
        m.box(0.061 * cos(a), 0.031, 0.061 * sin(a), 0.027, 0.005, 0.011, leaf, rot=(0, -a, 0))
    m.cyl(0, 0.032, 0, 0.026, 0.008, wine)

    m = model("fruit_bowl", "水果盘", "Bowl of fruit", "苹果 橙子 水果 apples oranges")
    turned(m, [(0.064, 0.061, 0.015, sea), (0.061, 0.163, 0.071, aqua)])
    m.torus(0, 0.087, 0, 0.161, 0.006, sea)
    for i in range(6):
        a = tau * i / 6
        m.ball(0.096 * cos(a), 0.112, 0.096 * sin(a), 0.047, 0.046, 0.047, (coral, brass, leaf)[i % 3])
        m.cyl(0.096 * cos(a), 0.159, 0.096 * sin(a), 0.004, 0.017, cocoa, n=6)
    m.ball(0, 0.134, 0, 0.058, 0.053, 0.058, coral)
    m.box(0.021, 0.185, 0, 0.048, 0.005, 0.019, leaf, rot=(0, 0, 0.35))

    m = model("sandwich", "三明治", "Sandwich", "面包 早餐 toast sandwich")
    for y, h, c in [
        (0.012, 0.024, tan),
        (0.029, 0.012, leaf),
        (0.042, 0.014, pink),
        (0.053, 0.008, brass),
        (0.069, 0.024, tan),
    ]:
        m.box(0, y, 0, 0.132, h, 0.119, c, rot=(0, (y * 40) % 0.25, 0), bevel=h * 0.31)
    m.box(0, 0.081, 0, 0.111, 0.003, 0.098, ivory, rot=(0, 0.01, 0))

    m = model("gift", "丝带礼盒", "Wrapped gift", "礼物 生日 present ribbon")
    m.box(0, 0.098, 0, 0.254, 0.196, 0.217, wine, bevel=0.009)
    m.box(0, 0.193, 0, 0.269, 0.046, 0.229, coral, bevel=0.009)
    for w, d in ((0.041, 0.233), (0.272, 0.041)):
        m.box(0, 0.109, 0, w, 0.218, d, brass)
    for s in sides:
        m.torus(0.032 * s, 0.249, 0, 0.03, 0.009, brass, axis="z")
    m.ball(0, 0.233, 0, 0.021, 0.018, 0.021, tan)

    m = model("ring_case", "求婚戒盒", "Open ring box", "婚戒 求婚 珠宝 engagement diamond")
    m.box(0, 0.015, 0, 0.082, 0.03, 0.077, wine, bevel=0.009)
    m.box(0, 0.032, 0, 0.071, 0.009, 0.068, ivory, bevel=0.003)
    m.box(0, 0.061, -0.045, 0.082, 0.077, 0.022, wine, rot=(-0.31, 0, 0), bevel=0.009)
    m.box(0, 0.064, -0.034, 0.068, 0.064, 0.006, ivory, rot=(-0.31, 0, 0))
    m.torus(0, 0.041, 0, 0.014, 0.003, brass, axis="z")
    m.cyl(0, 0.06, 0, 0.003, 0.01, sky, top=0.009, n=8)
    m.cyl(0, 0.067, 0, 0.009, 0.004, milk, top=0.006, n=8)

    m = model("bouquet", "鲜花束", "Flower bouquet", "花束 玫瑰 表白 roses flowers")
    turned(m, [(0.047, 0.029, 0.091, ivory), (0.033, 0.033, 0.04, wine), (0.029, 0.148, 0.264, ivory)])
    for i in range(9):
        a = tau * i / 9
        x, z = 0.107 * cos(a), 0.107 * sin(a)
        m.ball(x, 0.411, z, 0.046, 0.047, 0.046, coral if i % 3 else pink, n=8, rings=4)
        m.cyl(x, 0.451, z, 0.025, 0.02, wine, top=0.013, n=8)
        m.ball(x * 1.38, 0.39, z * 1.38, 0.044, 0.019, 0.02, leaf, n=8, rings=4, rot=(0, -a, 0.475))
    m.ball(0, 0.423, 0, 0.067, 0.071, 0.067, pink)
    m.torus(0, 0.48, 0, 0.032, 0.015, coral, n=10)

    m = model("teddy", "泰迪熊", "Teddy bear", "毛绒 玩偶 玩具 plush toy")
    m.ball(0, 0.123, 0, 0.108, 0.123, 0.095, tan)
    m.ball(0, 0.277, 0, 0.13, 0.111, 0.108, tan)
    m.ball(0, 0.248, 0.094, 0.058, 0.043, 0.036, ivory)
    m.ball(0, 0.26, 0.127, 0.019, 0.014, 0.012, cocoa)
    m.torus(0, 0.185, 0, 0.084, 0.014, coral)
    for s in sides:
        m.ball(0.105 * s, 0.36, 0, 0.043, 0.048, 0.031, leather)
        m.ball(0.051 * s, 0.292, 0.097, 0.012, 0.013, 0.009, ink, n=8)
        m.ball(0.102 * s, 0.119, 0.029, 0.045, 0.084, 0.045, tan, rot=(0, 0, s * 0.42))
        m.ball(0.079 * s, 0.05, 0.08, 0.057, 0.049, 0.078, leather)

    m = model("photo_frame", "桌面相框", "Framed photograph", "照片 纪念 picture frame")
    m.box(0, 0.099, 0, 0.159, 0.198, 0.018, leather, bevel=0.006)
    m.box(0, 0.099, 0.01, 0.138, 0.177, 0.005, ivory)
    m.box(0, 0.102, 0.013, 0.121, 0.144, 0.003, sky)
    m.cyl(0.027, 0.145, 0.016, 0.018, 0.004, brass, axis="z")
    m.box(0, 0.06, 0.016, 0.121, 0.057, 0.004, sea)
    m.beam((0, 0.14, -0.006), (0, 0.007, -0.089), 0.009, cocoa)

    m = model("scented_candle", "香薰蜡烛", "Scented candle", "蜡烛 香氛 candlelight")
    turned(
        m,
        [
            (0.048, 0.048, 0.012, cocoa),
            (0.049, 0.049, 0.088, sea),
            (0.045, 0.045, 0.003, ivory),
            (0.002, 0.002, 0.011, ink),
        ],
    )
    m.torus(0, 0.101, 0, 0.048, 0.003, brass)
    m.box(0, 0.056, 0.047, 0.039, 0.039, 0.008, ivory)
    m.ball(0, 0.129, 0, 0.009, 0.021, 0.009, brass)

    m = model("perfume", "香水瓶", "Perfume bottle", "香氛 化妆品 scent beauty")
    m.box(0, 0.042, 0, 0.095, 0.084, 0.048, pink, bevel=0.019)
    m.box(0, 0.044, 0.024, 0.047, 0.041, 0.003, milk)
    m.cyl(0, 0.087, 0, 0.017, 0.016, brass)
    m.cyl(0, 0.108, 0, 0.026, 0.029, graphite, top=0.031, n=8)
    m.cyl(0, 0.122, 0, 0.031, 0.003, brass, n=8)

    m = model("envelope", "火漆信封", "Sealed envelope", "信件 邀请函 letter invitation")
    m.box(0, 0.003, 0, 0.187, 0.006, 0.114, ivory)
    for s in sides:
        m.beam((0, 0.007, 0.015), (0.092 * s, 0.007, -0.055), 0.002, tan)
    m.cyl(0, 0.01, 0.015, 0.017, 0.007, wine)
    m.torus(0, 0.014, 0.015, 0.011, 0.002, coral)

    m = model("fedora", "礼帽", "Fedora", "帽子 绅士 hat")
    turned(
        m,
        [
            (0.171, 0.174, 0.012, leather),
            (0.104, 0.101, 0.042, cocoa),
            (0.101, 0.089, 0.071, leather),
            (0.089, 0.067, 0.014, leather),
        ],
        n=24,
    )
    m.box(0.095, 0.033, 0, 0.024, 0.036, 0.084, cocoa, bevel=0.009)
    m.box(0.109, 0.033, 0, 0.009, 0.031, 0.019, brass)

    m = model("passport", "护照与登机牌", "Passport and boarding pass", "旅行 证件 机票 travel ticket")
    m.box(0, 0.005, 0, 0.093, 0.01, 0.131, wine, bevel=0.004)
    m.box(0.014, 0.005, -0.062, 0.067, 0.002, 0.148, ivory, rot=(0, -0.09, 0))
    m.torus(0, 0.011, 0, 0.022, 0.002, brass)
    m.box(0, 0.011, -0.042, 0.057, 0.002, 0.006, brass)
    m.box(0, 0.011, 0, 0.003, 0.002, 0.045, brass)
    m.box(0, 0.011, 0, 0.045, 0.002, 0.003, brass)
    for i in range(8):
        m.box(0.002 + 0.005 * i, 0.0064, -0.099, 0.002, 0.001, 0.023, ink, rot=(0, -0.09, 0))
