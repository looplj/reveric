"""Equipment and fixtures for institutional, hospitality and production sets."""

from itertools import pairwise
from math import cos, sin, tau

iron, dark, silver = 0x242936, 0x475666, 0xAEBFC8
white, cream, gold = 0xF2F1EA, 0xE5D6B6, 0xD5A645
oak, wood, espresso = 0xD59C61, 0x97573D, 0x563631
sage, mint, sky = 0x316A5D, 0x7EBFB6, 0x8CC5D9
blue, red, orange = 0x295384, 0x9A3843, 0xE4693B
sides = (-1, 1)


def legs(m, x, z, y, c=silver, w=0.052):
    for s in sides:
        for i in sides:
            m.box(s * x, y / 2, i * z, w, y, w, c)


def casters(m, x, z, r=0.046):
    for i in sides:
        for j in sides:
            m.cyl(i * x, r, j * z, r, 0.038, iron, axis="x")
            m.cyl(i * x, 2 * r, j * z, 0.016, r * 1.2, silver)


def tripod(m, h, r):
    for i in range(3):
        a = tau * i / 3
        x, z = r * sin(a), r * cos(a)
        m.beam((x, 0.023, z), (0, h, 0), 0.021, dark)
        m.beam((x * 0.72, h * 0.28, z * 0.72), (0, h * 0.28, 0), 0.012, silver)
        m.ball(x, 0.023, z, 0.03, 0.023, 0.03, iron, n=8, rings=4)
    m.cyl(0, h * 0.656, 0, 0.022, h * 0.79, silver)


def panel(m, x, y, z, w, h):
    m.box(x, y, z, w, h, 0.047, espresso)
    m.box(x, y, z + 0.025, w - 0.072, h - 0.081, 0.02, wood, bevel=0.009)


def dial(m, x, y, z, r):
    m.cyl(x, y, z, r, 0.029, dark, axis="z")
    m.cyl(x, y, z + 0.016, r * 0.84, 0.009, white, axis="z")
    m.beam((x, y, z + 0.023), (x + r * 0.46, y + r * 0.46, z + 0.023), 0.004, orange)


def build(model):
    m = model("exam_couch", "诊查床", "Examination couch", "医院 诊室 体检 clinic exam", supports=[0.712])
    legs(m, 0.291, 0.802, 0.623)
    m.box(0, 0.59, 0, 0.701, 0.077, 1.896, white)
    m.box(0, 0.665, 0.237, 0.69, 0.094, 1.421, mint, bevel=0.031)
    m.box(0, 0.73, -0.71, 0.69, 0.094, 0.506, mint, rot=(0.259, 0, 0), bevel=0.032)
    for i in sides:
        m.box(0.291 * i, 0.182, 0, 0.039, 0.058, 1.608, silver)

    m = model("privacy_curtain", "医用隔帘", "Medical privacy curtain", "医院 病房 屏风 hospital screen")
    casters(m, 0.817, 0.207)
    for s in sides:
        m.box(0.817 * s, 0.124, 0, 0.056, 0.044, 0.499, silver)
        m.cyl(0.817 * s, 1.004, 0, 0.022, 1.741, silver)
    m.cyl(0, 1.86, 0, 0.023, 1.679, silver, axis="x")
    for i in range(20):
        x = (i - 9.5) * 0.079
        m.torus(x, 1.84, 0, 0.044, 0.006, dark, axis="x", n=10, sides=4)
        m.box(x, 1.064, 0, 0.099, 1.509, 0.019, mint if i % 2 else sky, rot=(0, (-1) ** i * 0.61, 0))

    m = model(
        "ct_scanner", "CT 扫描仪", "CT scanner", "医院 放射科 检查 hospital radiology", supports=[0.933]
    )
    m.box(0, 0.251, -0.83, 1.79, 0.502, 0.761, white, bevel=0.085)
    m.torus(0, 1.13, -0.83, 0.74, 0.316, white, axis="z", n=32, sides=10)
    m.torus(0, 1.13, -0.611, 0.544, 0.072, mint, axis="z", n=32)
    m.box(0, 0.411, 0.354, 0.475, 0.822, 1.278, dark, bevel=0.056)
    m.box(0, 0.868, 0.251, 0.562, 0.13, 1.966, white, bevel=0.047)
    m.box(0.812, 1.31, -0.534, 0.237, 0.172, 0.068, dark, bevel=0.022)
    m.box(0.812, 1.31, -0.496, 0.195, 0.113, 0.014, sky)

    m = model("vital_monitor", "心电监护仪", "Patient monitor", "医院 病房 心电 ECG hospital")
    m.box(0, 0.171, 0, 0.455, 0.342, 0.192, white, bevel=0.037)
    m.box(-0.032, 0.178, 0.096, 0.334, 0.235, 0.018, iron)
    for j, c in enumerate((mint, sky, gold)):
        y = 0.107 + 0.069 * j
        points = [
            (-0.183, y, 0.106),
            (-0.125, y, 0.106),
            (-0.099, y + 0.023, 0.106),
            (-0.087, y - 0.02, 0.106),
            (-0.068, y + 0.007, 0.106),
            (-0.043, y, 0.106),
            (0.097, y, 0.106),
        ]
        for a, b in pairwise(points):
            m.beam(a, b, 0.003, c, n=6)
        m.cyl(0.17, y, 0.099, 0.02, 0.026, c, axis="z")
    m.box(0, 0.36, 0, 0.25, 0.043, 0.062, dark, bevel=0.014)

    m = model("dental_chair", "牙科诊疗椅", "Dental chair", "医院 牙医 clinic dentist", supports=[0.654])
    m.cyl(0, 0.078, 0, 0.312, 0.156, white, top=0.227)
    m.cyl(0, 0.331, 0, 0.176, 0.456, silver)
    m.box(0, 0.588, 0, 0.563, 0.132, 0.57, mint, bevel=0.046)
    m.box(0, 0.856, -0.46, 0.567, 0.76, 0.133, mint, rot=(-0.583, 0, 0), bevel=0.048)
    m.box(0, 1.204, -0.712, 0.289, 0.231, 0.106, white, rot=(-0.583, 0, 0), bevel=0.036)
    m.box(0, 0.421, 0.523, 0.45, 0.11, 0.678, mint, rot=(0.541, 0, 0), bevel=0.04)
    for s in sides:
        m.box(0.303 * s, 0.727, -0.062, 0.063, 0.065, 0.518, white, bevel=0.024)
        m.cyl(0.303 * s, 0.66, -0.21, 0.02, 0.179, silver)

    m = model(
        "medical_cart", "护理推车", "Nursing cart", "医院 病房 护士 medical trolley", supports=[0.971]
    )
    casters(m, 0.292, 0.221)
    m.box(0, 0.512, 0, 0.677, 0.813, 0.495, white, bevel=0.028)
    for i in range(4):
        y = 0.234 + 0.187 * i
        m.box(0, y, 0.25, 0.623, 0.163, 0.037, mint if i < 3 else sky, bevel=0.009)
        m.box(0, y + 0.032, 0.282, 0.245, 0.023, 0.036, dark)
    m.box(0, 0.943, 0, 0.732, 0.056, 0.569, silver)
    for z in (-0.218, 0.218):
        m.cyl(0.385, 0.886, z, 0.016, 0.138, silver, axis="x")
    m.cyl(0.435, 0.886, 0, 0.023, 0.464, dark, axis="z")

    m = model(
        "waiting_seats", "候诊排椅", "Waiting room seats", "医院 机场 车站 linked chairs", supports=[0.468]
    )
    for s in sides:
        m.box(0.655 * s, 0.215, 0, 0.065, 0.43, 0.083, silver)
        m.box(0.655 * s, 0.027, 0, 0.09, 0.054, 0.58, dark)
    m.box(0, 0.378, 0, 1.647, 0.094, 0.126, dark)
    for i in (-1, 0, 1):
        x = 0.604 * i
        m.box(x, 0.438, 0, 0.569, 0.06, 0.491, blue, bevel=0.021)
        m.box(x, 0.663, -0.267, 0.569, 0.5, 0.062, blue, rot=(-0.135, 0, 0), bevel=0.026)
        for j in range(4):
            m.box(x, 0.68 + 0.044 * j, -0.236 - 0.006 * j, 0.348, 0.014, 0.02, dark)

    m = model("ultrasound", "超声诊断仪", "Ultrasound console", "医院 检查 彩超 ultrasound clinic")
    casters(m, 0.239, 0.199)
    m.box(0, 0.148, 0, 0.596, 0.086, 0.547, silver)
    m.box(0, 0.555, -0.079, 0.404, 0.731, 0.338, white, bevel=0.05)
    m.box(0, 0.958, 0, 0.67, 0.11, 0.524, white, bevel=0.041)
    m.cyl(0, 1.102, -0.199, 0.044, 0.222, dark)
    m.box(0, 1.397, -0.2, 0.624, 0.408, 0.084, dark, bevel=0.022)
    m.box(0, 1.398, -0.154, 0.56, 0.344, 0.019, iron)
    m.cyl(0, 1.398, -0.14, 0.124, 0.015, silver, axis="z")
    for i in range(9):
        m.cyl(0.06 * (i - 4), 1.03, 0.02, 0.019, 0.045, mint)
        m.box(0.06 * (i - 4), 1.017, 0.12, 0.043, 0.018, 0.081, dark)

    m = model("walker", "助行架", "Walking frame", "医院 康复 老人 mobility walker")
    for s in sides:
        for j in sides:
            m.beam((s * 0.291, 0.024, j * 0.218), (s * 0.246, 0.842, j * 0.174), 0.016, silver)
            m.cyl(s * 0.291, 0.036, j * 0.218, 0.024, 0.072, dark)
        m.cyl(0.246 * s, 0.842, 0, 0.025, 0.398, blue, axis="z")
        m.cyl(0.274 * s, 0.328, 0, 0.016, 0.407, silver, axis="z")
    for y, z in [(0.704, -0.18), (0.362, -0.201)]:
        m.cyl(0, y, z, 0.02, 0.552, silver, axis="x")

    m = model(
        "judge_bench", "审判席", "Judge’s bench", "法庭 法官 法院 courthouse", supports=[0.822, 1.146]
    )
    m.box(0, 0.08, 0, 3.249, 0.16, 1.012, espresso)
    m.box(0, 0.549, 0.321, 3.126, 0.858, 0.243, wood)
    m.box(0, 0.78, 0, 3.195, 0.084, 0.917, wood)
    for s in sides:
        m.box(1.49 * s, 0.55, 0, 0.15, 0.929, 0.91, espresso)
    for i in (-1, 0, 1):
        panel(m, 1.013 * i, 0.577, 0.46, 0.966, 0.738)
    m.box(0, 1.013, 0.37, 3.16, 0.194, 0.239, wood)
    m.box(0, 1.103, 0.367, 3.29, 0.086, 0.362, espresso)
    m.cyl(0, 0.654, 0.519, 0.19, 0.055, gold, axis="z", n=24)
    m.cyl(0, 0.654, 0.547, 0.15, 0.018, red, axis="z", n=24)

    m = model(
        "witness_stand",
        "证人席",
        "Witness stand",
        "法院 证人 法庭 court testimony",
        supports=[0.174, 1.091],
    )
    m.box(0, 0.087, 0, 1.169, 0.174, 0.979, espresso)
    panel(m, 0, 0.576, 0.466, 1.112, 0.875)
    for i in sides:
        m.box(0.54 * i, 0.584, 0, 0.078, 0.883, 0.918, wood)
        m.box(0.54 * i, 1.049, 0, 0.143, 0.084, 0.942, espresso)
    m.box(0, 1.049, 0.457, 1.224, 0.084, 0.218, espresso)
    m.beam((-0.368, 1.086, 0.461), (-0.302, 1.337, 0.322), 0.013, dark)
    m.ball(-0.302, 1.337, 0.322, 0.038, 0.038, 0.038, iron)

    m = model("court_rail", "法庭围栏", "Courtroom balustrade", "法院 旁听席 木栏 court gallery")
    for s in sides:
        m.box(s * 0.942, 0.518, 0, 0.144, 1.036, 0.156, wood)
        m.box(s * 0.942, 1.056, 0, 0.191, 0.072, 0.193, espresso)
        m.ball(s * 0.942, 1.155, 0, 0.081, 0.081, 0.081, gold)
    for i in range(-6, 7):
        m.cyl(i * 0.134, 0.531, 0, 0.036, 0.881, wood, n=8)
        m.cyl(i * 0.134, 0.533, 0, 0.054, 0.198, espresso, top=0.036, n=8)
    for y in (0.069, 0.965):
        m.box(0, y, 0, 1.896, 0.138, 0.132, espresso)

    m = model("scales", "天平摆件", "Scales of justice", "法院 律所 公平 law balance")
    m.cyl(0, 0.036, 0, 0.153, 0.072, espresso, top=0.125)
    m.cyl(0, 0.321, 0, 0.026, 0.536, gold, top=0.014)
    m.cyl(0, 0.521, 0, 0.016, 0.537, gold, axis="x")
    m.ball(0, 0.595, 0, 0.031, 0.043, 0.031, gold)
    for s in sides:
        x = s * 0.241
        m.cyl(x, 0.185, 0, 0.04, 0.056, gold, top=0.118)
        for i in range(3):
            a = tau * i / 3
            m.beam((x, 0.531, 0), (x + 0.116 * cos(a), 0.21, 0.116 * sin(a)), 0.005, gold)

    m = model("law_books", "法律卷宗", "Law volumes", "律所 法庭 书籍 律师 law books")
    for i in range(4):
        x = (i - 1.5) * 0.079
        m.box(x, 0.169, 0, 0.076, 0.338, 0.235, red if i % 2 else espresso, bevel=0.008)
        m.box(x, 0.334, -0.004, 0.062, 0.019, 0.207, cream)
        for y in (0.032, 0.204, 0.299):
            m.box(x, y, 0.118, 0.069, 0.01, 0.005, gold)
        m.box(x, 0.251, 0.119, 0.046, 0.05, 0.005, wood)

    m = model("jury_box", "陪审席", "Jury box", "法庭 陪审员 法院 court panel", supports=[0.47, 0.793])
    m.box(0, 0.1615, -0.387, 2.331, 0.323, 0.783, espresso)
    for y, z in [(0.47, 0.311), (0.793, -0.479)]:
        for i in (-1, 0, 1):
            x = i * 0.743
            m.box(x, y - 0.274, z, 0.123, 0.392, 0.169, wood)
            m.box(x, y - 0.046, z, 0.612, 0.092, 0.542, red, bevel=0.029)
            m.box(x, y + 0.156, z - 0.236, 0.626, 0.463, 0.102, red, bevel=0.039)
    for i in sides:
        m.box(i * 1.131, 0.381, 0, 0.084, 0.762, 1.646, wood)
    panel(m, 0, 0.372, 0.782, 2.282, 0.744)
    m.box(0, 0.746, 0.78, 2.357, 0.07, 0.145, espresso)

    m = model("chalkboard", "教室黑板", "Classroom chalkboard", "学校 讲课 粉笔 school board")
    m.box(0, 0.667, 0, 3.227, 1.334, 0.087, oak)
    m.box(0, 0.667, 0.048, 3.101, 1.215, 0.023, sage)
    m.box(0, 0.078, 0.101, 3.167, 0.044, 0.136, wood)
    m.box(0.77, 0.124, 0.116, 0.171, 0.051, 0.073, cream)
    for i in range(4):
        m.box(-1.128, 0.98 - 0.154 * i, 0.062, 0.591 + 0.127 * (i % 3), 0.016, 0.006, white)
    for a, b in [
        ((0.372, 0.42, 0.062), (0.711, 1.032, 0.062)),
        ((0.711, 1.032, 0.062), (1.077, 0.42, 0.062)),
        ((1.077, 0.42, 0.062), (0.372, 0.42, 0.062)),
    ]:
        m.beam(a, b, 0.009, cream)

    m = model(
        "teachers_desk", "教师讲台桌", "Teacher’s desk", "教室 学校 教师 classroom desk", supports=[0.854]
    )
    for s in sides:
        m.box(0.712 * s, 0.392, 0, 0.071, 0.784, 0.611, oak)
    m.box(0, 0.412, 0.277, 1.414, 0.676, 0.052, wood)
    m.box(0, 0.813, 0, 1.621, 0.082, 0.712, oak, bevel=0.014)
    m.box(0, 0.896, 0.32, 1.608, 0.089, 0.045, wood)
    for i in range(3):
        m.box(0, 0.308 + i * 0.109, 0.307, 1.248, 0.051, 0.021, oak)

    m = model("lockers", "校园储物柜", "School lockers", "走廊 更衣室 校园 storage school")
    m.box(0, 0.943, 0, 1.492, 1.886, 0.497, dark)
    for i in range(4):
        x = (i - 1.5) * 0.366
        m.box(x, 0.978, 0.252, 0.354, 1.763, 0.04, blue if i % 2 else mint, bevel=0.012)
        for j in range(4):
            m.box(x, 1.612 + 0.044 * j, 0.274, 0.209, 0.017, 0.009, dark)
        m.box(x + 0.102, 0.962, 0.292, 0.035, 0.168, 0.054, silver)
        m.box(x, 1.406, 0.273, 0.11, 0.063, 0.007, white)

    m = model("student_chair", "学生椅", "Student chair", "教室 课椅 classroom seat", supports=[0.453])
    legs(m, 0.197, 0.174, 0.421, dark, 0.029)
    m.box(0, 0.431, 0, 0.459, 0.044, 0.408, oak, bevel=0.014)
    for s in sides:
        m.beam((0.197 * s, 0.391, -0.174), (0.197 * s, 0.794, -0.234), 0.018, dark)
    m.box(0, 0.728, -0.208, 0.481, 0.201, 0.044, oak, rot=(-0.14, 0, 0), bevel=0.016)

    m = model("lectern", "演讲台", "Lectern", "学校 礼堂 演讲 podium speech")
    m.box(0, 0.054, 0, 0.69, 0.108, 0.552, espresso)
    m.box(0, 0.587, 0, 0.491, 1.041, 0.36, wood)
    panel(m, 0, 0.618, 0.18, 0.422, 0.924)
    m.box(0, 1.116, 0, 0.748, 0.076, 0.592, espresso, rot=(-0.181, 0, 0))
    m.cyl(0, 0.807, 0.225, 0.114, 0.038, gold, axis="z", n=18)
    for s in sides:
        m.beam((0.249 * s, 1.139, 0.153), (0.17 * s, 1.447, -0.126), 0.013, iron)
        m.ball(0.17 * s, 1.447, -0.126, 0.033, 0.038, 0.052, dark)

    m = model("globe", "地球仪", "Classroom globe", "学校 地理 教具 earth globe")
    m.cyl(0, 0.026, 0, 0.127, 0.052, wood, top=0.083)
    m.cyl(0, 0.087, 0, 0.019, 0.084, gold)
    m.torus(0, 0.311, 0, 0.201, 0.012, gold, axis="z", n=24)
    m.ball(0, 0.311, 0, 0.182, 0.182, 0.182, blue, n=24, rings=12)
    m.beam((-0.081, 0.124, 0), (0.081, 0.498, 0), 0.008, gold)
    for a, b in [
        (0.3, 0.45),
        (0.04, -0.17),
        (-0.92, 0.359),
        (-1.341, -0.287),
        (1.52, 0.391),
        (2.6, -0.351),
    ]:
        m.ball(
            0.166 * sin(a) * cos(b),
            0.311 + 0.166 * sin(b),
            0.166 * cos(a) * cos(b),
            0.076,
            0.069,
            0.027,
            sage,
            rot=(-b, a, 0),
        )

    m = model("projector", "投影仪", "Projector", "会议 学校 放映 classroom projector")
    m.box(0, 0.064, 0, 0.345, 0.128, 0.245, white, bevel=0.029)
    for z, r, c in [(0.126, 0.058, dark), (0.143, 0.049, iron), (0.151, 0.038, sky)]:
        m.cyl(0.079, 0.067, z, r, 0.019, c, axis="z", n=20)
    for i in range(7):
        m.box(-0.127 + 0.018 * i, 0.061, 0.123, 0.009, 0.074, 0.008, dark)
    m.cyl(0.096, 0.129, 0.027, 0.017, 0.009, mint)

    m = model("microscope", "显微镜", "Microscope", "学校 实验室 光学 science lab")
    m.box(0, 0.023, 0, 0.197, 0.046, 0.286, white, bevel=0.018)
    m.box(0, 0.192, -0.097, 0.061, 0.316, 0.061, silver, rot=(-0.091, 0, 0))
    m.box(0, 0.157, 0, 0.184, 0.029, 0.205, dark)
    m.box(0, 0.332, -0.031, 0.104, 0.081, 0.196, white, bevel=0.02)
    m.cyl(0, 0.267, 0.039, 0.029, 0.076, dark)
    m.cyl(0, 0.389, 0.062, 0.022, 0.129, iron, rot=(0.451, 0, 0))
    m.cyl(0, 0.263, -0.094, 0.042, 0.104, dark, axis="x")
    m.cyl(0, 0.061, 0.039, 0.037, 0.04, mint)

    m = model("school_bell", "下课铃", "School bell", "校园 教室 电铃 school recess")
    m.box(0, 0.121, 0, 0.261, 0.242, 0.063, dark, bevel=0.018)
    m.ball(-0.017, 0.126, 0.043, 0.109, 0.109, 0.068, red, n=20)
    m.cyl(-0.017, 0.126, 0.109, 0.024, 0.026, silver, axis="z")
    m.beam((0.071, 0.022, 0.039), (0.106, 0.137, 0.065), 0.009, silver)
    m.ball(0.106, 0.137, 0.065, 0.026, 0.026, 0.026, iron)

    m = model(
        "hotel_desk",
        "酒店接待台",
        "Hotel reception desk",
        "酒店 大堂 前台 lobby check-in",
        supports=[0.796, 1.18],
    )
    m.box(0, 0.099, 0, 2.918, 0.198, 0.851, espresso)
    m.box(0, 0.613, 0.273, 2.881, 0.986, 0.319, wood)
    for s in sides:
        m.box(1.374 * s, 0.623, -0.117, 0.135, 0.982, 0.698, wood)
    m.box(0, 0.766, -0.185, 2.69, 0.06, 0.612, oak)
    m.box(0, 1.143, 0.239, 3.017, 0.074, 0.594, cream, bevel=0.016)
    for i in range(-14, 15):
        m.box(0.096 * i, 0.631, 0.446, 0.044, 0.934, 0.055, gold if abs(i) > 12 else oak)

    m = model("service_bell", "前台按铃", "Service bell", "酒店 接待台 呼叫 desk bell")
    m.cyl(0, 0.014, 0, 0.069, 0.028, espresso, n=24)
    m.ball(0, 0.027, 0, 0.061, 0.049, 0.061, gold, n=20)
    m.cyl(0, 0.078, 0, 0.007, 0.033, silver)
    m.cyl(0, 0.097, 0, 0.016, 0.009, gold)

    m = model(
        "luggage_cart",
        "酒店行李车",
        "Hotel luggage cart",
        "酒店 大堂 行李 bellhop trolley",
        supports=[0.222],
    )
    casters(m, 0.488, 0.243, 0.062)
    m.box(0, 0.179, 0, 1.187, 0.086, 0.631, red, bevel=0.024)
    for i in sides:
        z = i * 0.271
        for j in sides:
            m.cyl(j * 0.521, 0.799, z, 0.026, 1.211, gold)
            m.beam((j * 0.521, 1.39, z), (j * 0.289, 1.672, z), 0.026, gold)
        m.cyl(0, 1.671, z, 0.026, 0.608, gold, axis="x")
        m.cyl(0.521 * i, 0.939, 0, 0.026, 0.558, gold, axis="z")
    m.cyl(0, 1.673, 0, 0.031, 0.581, gold, axis="z")
    m.ball(0, 1.739, 0, 0.074, 0.074, 0.074, gold)

    m = model(
        "linen_cart", "客房布草车", "Housekeeping cart", "酒店 清洁 毛巾 linen towels", supports=[1.103]
    )
    casters(m, 0.408, 0.224)
    for y in (0.136, 0.608, 1.078):
        m.box(0, y, 0, 0.924, 0.05, 0.524, dark)
    for s in sides:
        m.box(s * 0.438, 0.609, 0, 0.048, 0.971, 0.519, wood)
        for i in range(4):
            m.box(
                0.194 * s, 0.213 + 0.104 * i, 0, 0.372, 0.105, 0.461, white if i % 2 else cream, bevel=0.036
            )
    for j in range(5):
        m.cyl(0.16 * (j - 2), 0.712, 0, 0.079, 0.466, mint, axis="z")
    m.box(0.612, 0.655, 0, 0.324, 0.693, 0.474, cream, bevel=0.042)
    m.box(0.609, 0.981, 0, 0.374, 0.051, 0.512, oak)

    m = model(
        "luggage_rack",
        "折叠行李架",
        "Folding luggage rack",
        "酒店 行李箱 托架 hotel stand",
        supports=[0.529],
    )
    for i in sides:
        for j in sides:
            m.beam((0.318 * i, 0.021, j * 0.264), (0.318 * i, 0.489, -0.214 * j), 0.021, wood)
        m.cyl(0.318 * i, 0.279, 0, 0.035, 0.059, gold, axis="x")
        m.cyl(0, 0.489, 0.214 * i, 0.023, 0.758, wood, axis="x")
    for i in range(5):
        m.box(0.142 * (i - 2), 0.514, 0, 0.069, 0.03, 0.475, espresso)

    m = model("door_hanger", "请勿打扰门牌", "Do not disturb sign", "酒店 客房 挂牌 room hanger")
    m.box(0, 0.104, 0, 0.113, 0.208, 0.012, red, bevel=0.005)
    m.torus(0, 0.237, 0, 0.048, 0.012, red, axis="z", n=20)
    m.cyl(0, 0.127, 0.006, 0.039, 0.008, white, axis="z", n=20)
    m.box(0, 0.127, 0.011, 0.06, 0.013, 0.004, red)
    for i in range(2):
        m.box(0, 0.041 + 0.02 * i, 0.006, 0.071 - i * 0.019, 0.009, 0.004, cream)

    m = model("key_rack", "客房钥匙架", "Room key board", "酒店 前台 钥匙 hotel keys")
    m.box(0, 0.436, 0, 1.116, 0.872, 0.079, wood, bevel=0.026)
    for j in range(4):
        y = 0.122 + 0.202 * j
        for i in range(6):
            x = (i - 2.5) * 0.173
            m.box(x, y + 0.058, 0.041, 0.105, 0.039, 0.009, cream)
            m.cyl(x, y, 0.059, 0.011, 0.061, gold, axis="z", n=8)
            if (j + i) % 3:
                m.box(x, y - 0.045, 0.074, 0.049, 0.099, 0.016, red, bevel=0.006)
                m.box(x + 0.022, y - 0.069, 0.085, 0.014, 0.128, 0.01, gold, rot=(0, 0, 0.25))

    m = model("studio_camera", "演播室摄像机", "Studio camera", "电视 三脚架 录像 broadcast tripod")
    tripod(m, 1.162, 0.556)
    m.box(0, 1.266, 0, 0.287, 0.167, 0.424, iron)
    m.box(0, 1.488, -0.078, 0.348, 0.301, 0.526, dark, bevel=0.047)
    m.cyl(0, 1.481, 0.311, 0.121, 0.314, iron, axis="z", n=16)
    m.box(0, 1.481, 0.463, 0.346, 0.288, 0.078, iron)
    m.cyl(0, 1.481, 0.509, 0.114, 0.034, blue, axis="z", n=20)
    m.box(0, 1.692, -0.199, 0.213, 0.147, 0.136, iron)
    m.box(0, 1.692, -0.271, 0.183, 0.118, 0.012, sky)
    m.box(0, 1.662, 0.074, 0.092, 0.066, 0.092, red)
    for s in sides:
        m.beam((0.116 * s, 1.275, 0), (0.269 * s, 1.21, -0.669), 0.024, dark)

    m = model("softbox", "摄影柔光箱", "Softbox light", "摄影棚 灯光 studio softbox")
    tripod(m, 0.593, 0.456)
    m.cyl(0, 1.287, 0, 0.022, 1.411, dark)
    m.box(0, 1.88, 0, 0.21, 0.181, 0.345, iron, bevel=0.04)
    m.cyl(0, 1.881, 0.322, 0.149, 0.417, dark, axis="z", n=8, top=0.589)
    m.cyl(0, 1.881, 0.537, 0.564, 0.019, white, axis="z", n=8)

    m = model("microphone", "立式麦克风", "Microphone on stand", "演播室 舞台 话筒 live mic")
    m.cyl(0, 0.036, 0, 0.206, 0.072, iron, top=0.123)
    m.cyl(0, 0.783, 0, 0.018, 1.453, dark)
    m.cyl(0, 0.87, 0, 0.027, 0.084, silver)
    m.beam((0, 1.496, 0.184), (0, 1.614, -0.24), 0.018, dark)
    m.beam((0, 1.592, -0.166), (0, 1.619, -0.343), 0.031, iron)
    m.ball(0, 1.625, -0.37, 0.052, 0.052, 0.062, silver)
    m.cyl(0, 1.489, 0, 0.049, 0.079, iron, axis="x")

    m = model("clapperboard", "场记板", "Clapperboard", "剧组 打板 电影 film slate")
    m.box(0, 0.108, 0, 0.312, 0.216, 0.023, iron, bevel=0.006)
    m.box(-0.006, 0.245, 0, 0.312, 0.033, 0.022, iron, rot=(0, 0, 0.245))
    for i in range(6):
        x = -0.125 + i * 0.049
        m.box(x, 0.196, 0.012, 0.023, 0.031, 0.004, white, rot=(0, 0, -0.421))
        m.box(x - 0.006, 0.245 + 0.25 * x, 0.012, 0.023, 0.031, 0.004, white, rot=(0, 0, -0.176))
    for y in (0.047, 0.109, 0.167):
        m.box(0, y, 0.012, 0.288, 0.004, 0.004, white)
    for s in sides:
        m.box(s * 0.054, 0.138, 0.012, 0.004, 0.057, 0.004, white)
    m.cyl(-0.141, 0.205, 0, 0.014, 0.036, silver, axis="z")

    m = model("mixing_desk", "调音台", "Audio mixing console", "录音棚 导播 音响 sound mixer")
    m.box(0, 0.069, 0, 0.883, 0.138, 0.559, dark, bevel=0.034)
    m.box(0, 0.178, -0.212, 0.854, 0.117, 0.136, iron)
    for i in range(12):
        x = (i - 5.5) * 0.067
        m.box(x, 0.14, 0.116, 0.011, 0.008, 0.224, iron)
        m.box(x, 0.152, 0.032 + (7 * i % 9) * 0.02, 0.039, 0.022, 0.023, white)
        for j, c in enumerate((sky, gold, red)):
            m.cyl(x, 0.15, -0.116 + 0.041 * j, 0.015, 0.029, c, n=8)
        m.box(x, 0.239, -0.213, 0.044, 0.009, 0.088, mint if i % 3 else orange)

    m = model(
        "news_desk", "新闻主播台", "News anchor desk", "演播室 主持人 播报 TV studio", supports=[0.909]
    )
    m.box(0, 0.067, 0, 2.322, 0.134, 0.851, dark, bevel=0.041)
    m.box(0, 0.469, 0.179, 2.131, 0.718, 0.281, blue, bevel=0.07)
    for s in sides:
        m.box(0.978 * s, 0.481, -0.033, 0.122, 0.789, 0.614, silver)
    m.box(0, 0.858, 0, 2.591, 0.102, 1.03, sky, bevel=0.042)
    m.box(0, 0.474, 0.319, 1.369, 0.477, 0.043, iron)
    m.box(0, 0.474, 0.343, 1.291, 0.411, 0.018, blue)
    m.cyl(0, 0.475, 0.357, 0.152, 0.021, sky, axis="z", n=20)

    m = model("spotlight", "舞台聚光灯", "Stage spotlight", "演出 聚光 灯具 theatre light")
    m.box(0, 0.025, 0, 0.475, 0.05, 0.394, iron)
    for s in sides:
        m.box(0.213 * s, 0.229, 0, 0.039, 0.439, 0.074, dark)
        m.cyl(0.205 * s, 0.417, 0, 0.061, 0.106, silver, axis="x")
        m.box(0.221 * s, 0.416, 0.343, 0.023, 0.391, 0.253, iron, rot=(0, 0.292 * s, 0))
        m.box(0, 0.416 + 0.225 * s, 0.343, 0.391, 0.023, 0.253, iron, rot=(-0.292 * s, 0, 0))
    m.cyl(0, 0.416, 0, 0.189, 0.476, dark, axis="z", n=16)
    m.cyl(0, 0.416, 0.233, 0.174, 0.041, iron, axis="z", n=16)
    m.cyl(0, 0.416, 0.257, 0.144, 0.021, cream, axis="z", n=20)
    m.torus(0, 0.416, 0.22, 0.192, 0.019, iron, axis="z")

    m = model("green_screen", "摄影绿幕", "Green screen", "抠像 背景布 chroma key studio")
    for s in sides:
        x = 1.773 * s
        for i in range(3):
            a = tau * i / 3
            m.beam((x, 0.426, 0), (x + 0.356 * sin(a), 0.02, 0.356 * cos(a)), 0.02, dark)
        m.cyl(x, 1.486, 0, 0.023, 2.306, iron)
    m.cyl(0, 2.594, 0, 0.026, 3.784, iron, axis="x")
    m.box(0, 1.33, 0, 3.374, 2.604, 0.024, 0x35AC66)
    m.box(0, 0.02, 0.581, 3.375, 0.04, 1.201, 0x35AC66)

    m = model(
        "director_chair", "导演椅", "Director’s chair", "影视 片场 导演 folding seat", supports=[0.591]
    )
    for s in sides:
        for j in sides:
            m.beam((0.288 * s, 0.022, 0.211 * j), (-0.247 * s, 0.56, 0.211 * j), 0.022, oak)
            m.cyl(0.251 * s, 0.686, 0.211 * j, 0.023, 0.262, wood)
        m.box(0.25 * s, 0.808, 0, 0.081, 0.046, 0.544, oak)
        m.cyl(0.25 * s, 0.903, -0.215, 0.022, 0.379, oak)
        m.cyl(0.252 * s, 0.552, 0, 0.027, 0.51, oak, axis="z")
    m.box(0, 0.571, 0, 0.51, 0.04, 0.471, iron)
    m.box(0, 0.973, -0.219, 0.544, 0.212, 0.04, iron)
    m.box(0, 0.96, -0.241, 0.312, 0.057, 0.005, cream)

    m = model("teleprompter", "提词器", "Teleprompter", "演讲 主播 演播室 prompter")
    tripod(m, 0.749, 0.437)
    m.cyl(0, 1.022, 0, 0.027, 0.608, dark)
    m.box(0, 1.338, 0, 0.588, 0.075, 0.462, iron)
    m.box(0, 1.381, 0, 0.519, 0.017, 0.409, sky)
    m.box(0, 1.555, 0, 0.548, 0.516, 0.026, dark, rot=(0.785, 0, 0))
    m.box(0, 1.544, 0.012, 0.515, 0.473, 0.018, blue, rot=(0.785, 0, 0))
    for i in range(5):
        m.box(0, 1.42 + 0.052 * i, -0.077 + 0.052 * i, 0.392 - i * 0.019, 0.014, 0.015, white)

    m = model("espresso_machine", "商用咖啡机", "Espresso machine", "咖啡馆 意式 吧台 cafe")
    m.box(0, 0.041, 0, 0.704, 0.082, 0.541, silver, bevel=0.014)
    m.box(0, 0.239, -0.137, 0.664, 0.409, 0.256, red, bevel=0.043)
    m.box(0, 0.437, 0, 0.737, 0.184, 0.518, red, bevel=0.041)
    for s in sides:
        x = 0.174 * s
        m.cyl(x, 0.34, 0.131, 0.079, 0.078, dark)
        m.cyl(x, 0.292, 0.143, 0.012, 0.191, iron, axis="z")
        m.beam((x, 0.302, 0.179), (x, 0.284, 0.411), 0.023, espresso)
        dial(m, x, 0.44, 0.259, 0.051)
        m.beam((0.318 * s, 0.379, 0.145), (0.382 * s, 0.114, 0.23), 0.014, silver)
    for i in range(15):
        m.box(0.041 * (i - 7), 0.085, 0.114, 0.022, 0.009, 0.266, dark)

    m = model("coffee_grinder", "磨豆机", "Coffee grinder", "咖啡馆 研磨 coffee cafe")
    m.cyl(0, 0.032, 0, 0.126, 0.064, dark)
    m.cyl(0, 0.181, -0.038, 0.093, 0.303, iron)
    m.cyl(0, 0.397, -0.038, 0.062, 0.148, espresso, top=0.134, n=20)
    m.cyl(0, 0.485, -0.038, 0.139, 0.028, iron, n=20)
    m.box(0, 0.258, 0.084, 0.112, 0.078, 0.121, silver)
    m.cyl(0, 0.211, 0.119, 0.036, 0.049, dark)
    dial(m, 0, 0.157, 0.054, 0.042)

    m = model("register", "收银机", "Cash register", "商店 咖啡馆 POS checkout")
    m.box(0, 0.061, 0, 0.432, 0.122, 0.396, dark, bevel=0.013)
    m.box(0, 0.065, 0.198, 0.387, 0.083, 0.024, iron)
    m.box(0, 0.068, 0.214, 0.128, 0.016, 0.027, silver)
    m.box(0, 0.157, -0.121, 0.371, 0.081, 0.152, iron)
    m.box(0, 0.277, -0.13, 0.334, 0.193, 0.053, dark, rot=(-0.246, 0, 0), bevel=0.014)
    m.box(0, 0.282, -0.104, 0.301, 0.158, 0.012, mint, rot=(-0.246, 0, 0))
    for i in range(7):
        for j in range(4):
            m.box(0.052 * (i - 3), 0.134, 0.041 * j, 0.042, 0.026, 0.034, orange if i == 6 else white)

    m = model("pastry_case", "甜点展示柜", "Pastry display", "甜品店 咖啡馆 bakery cake")
    m.box(0, 0.314, 0, 1.379, 0.628, 0.682, wood, bevel=0.023)
    for s in sides:
        for i in sides:
            m.box(0.652 * s, 0.918, 0.319 * i, 0.043, 0.61, 0.042, gold)
    for k in range(3):
        y = 0.633 + 0.283 * k
        m.box(0, y, 0, 1.388, 0.042, 0.709, sky)
        if k == 2:
            break
        for i in range(6):
            x = 0.215 * (i - 2.5)
            m.cyl(x, y + 0.064, 0, 0.084, 0.087, cream, top=0.077)
            m.cyl(x, y + 0.118, 0, 0.081, 0.023, red if (k + i) % 2 else espresso)
            m.ball(x, y + 0.141, 0, 0.021, 0.019, 0.021, orange, n=8, rings=4)

    m = model("menu_board", "咖啡馆菜单牌", "Chalk menu board", "店铺 菜单 黑板 menu cafe")
    for s in sides:
        for j in sides:
            m.beam((s * 0.332, 0.026, j * 0.328), (0.332 * s, 1.203, 0), 0.029, wood)
        m.box(0, 0.7, 0.139 * s, 0.664, 0.918, 0.056, oak, rot=(-s * 0.251, 0, 0))
        m.box(0, 0.705, 0.171 * s, 0.585, 0.836, 0.018, iron, rot=(-s * 0.251, 0, 0))
    m.cyl(0, 1.195, 0, 0.034, 0.783, espresso, axis="x")
    for i in range(5):
        m.box(-0.062, 0.457 + 0.111 * i, 0.251 - 0.0284 * i, 0.346 - i * 0.018, 0.021, 0.014, cream)
        m.box(0.184, 0.457 + 0.111 * i, 0.251 - 0.0284 * i, 0.077, 0.021, 0.014, gold)

    m = model(
        "cake_stand",
        "三层点心架",
        "Tiered cake stand",
        "下午茶 甜品 蛋糕架 tea dessert",
        supports=[0.046, 0.226, 0.406],
    )
    m.cyl(0, 0.027, 0, 0.085, 0.054, wood)
    m.cyl(0, 0.247, 0, 0.011, 0.456, gold)
    for i in range(3):
        y = 0.037 + 0.18 * i
        r = 0.188 - 0.037 * i
        m.cyl(0, y, 0, r, 0.018, white, n=24)
        m.torus(0, y, 0, r, 0.006, gold, n=24)
    m.torus(0, 0.518, 0, 0.048, 0.008, gold, axis="z")

    m = model(
        "cafe_stool", "咖啡馆曲木凳", "Bentwood café stool", "咖啡馆 圆凳 bistro seating", supports=[0.483]
    )
    m.cyl(0, 0.457, 0, 0.206, 0.052, oak, n=24)
    for i in range(4):
        a = tau * i / 4
        m.beam(
            (0.219 * cos(a), 0.021, 0.219 * sin(a)), (0.137 * cos(a), 0.451, 0.137 * sin(a)), 0.021, wood
        )
    m.torus(0, 0.179, 0, 0.189, 0.016, wood, n=24)
    m.torus(0, 0.433, 0, 0.186, 0.014, espresso, n=24)

    m = model("syrups", "糖浆瓶组", "Syrup dispensers", "饮料 咖啡馆 cafe syrup")
    m.box(0, 0.026, 0, 0.446, 0.052, 0.124, wood, bevel=0.011)
    for i, c in enumerate((espresso, orange, red, gold)):
        x = (i - 1.5) * 0.106
        m.cyl(x, 0.172, 0, 0.045, 0.244, c)
        m.cyl(x, 0.171, 0, 0.046, 0.1, cream)
        m.cyl(x, 0.318, 0, 0.045, 0.05, c, top=0.017)
        m.cyl(x, 0.364, 0, 0.014, 0.043, iron)
        m.box(x, 0.392, 0.024, 0.024, 0.02, 0.087, iron)

    m = model("cloche", "银餐罩托盘", "Serving cloche", "餐厅 客房 送餐 hotel room service")
    m.cyl(0, 0.016, 0, 0.244, 0.032, wood, n=24)
    m.torus(0, 0.034, 0, 0.232, 0.012, gold, n=24)
    m.cyl(0, 0.096, 0, 0.181, 0.136, silver, top=0.144, n=24)
    m.ball(0, 0.158, 0, 0.148, 0.072, 0.148, silver, n=24)
    m.cyl(0, 0.239, 0, 0.022, 0.055, gold)
    m.ball(0, 0.267, 0, 0.04, 0.019, 0.04, gold)

    m = model("treadmill", "跑步机", "Treadmill", "健身房 跑步 gym cardio", supports=[0.195])
    m.box(0, 0.092, 0, 0.862, 0.184, 1.91, dark, bevel=0.044)
    m.box(0, 0.186, 0, 0.653, 0.018, 1.772, iron)
    for s in sides:
        m.beam((0.384 * s, 0.133, -0.814), (0.384 * s, 1.273, -0.587), 0.042, silver)
        m.box(0.384 * s, 1.101, -0.378, 0.082, 0.071, 0.532, iron, bevel=0.029)
        m.box(0.421 * s, 0.13, 0, 0.036, 0.042, 1.593, orange)
    m.box(0, 1.28, -0.599, 0.875, 0.224, 0.211, dark, rot=(-0.32, 0, 0), bevel=0.041)
    m.box(0, 1.307, -0.498, 0.413, 0.144, 0.026, blue, rot=(-0.32, 0, 0))

    m = model("exercise_bike", "动感单车", "Spin bike", "健身房 骑行 spin cardio cycling", supports=[0.932])
    for i in sides:
        m.box(0, 0.044, 0.464 * i, 0.589, 0.088, 0.094, iron)
        m.beam((0, 0.061, 0.464 * i), (0, 0.859, -0.271 * i), 0.037, dark)
        m.box(0.131 * i, 0.327 + 0.12 * i, 0.04, 0.159, 0.041, 0.115, iron)
        m.beam((0.094 * i, 0.327, 0.04), (0.094 * i, 0.327 + 0.12 * i, 0.04), 0.019, silver)
    m.cyl(0, 0.327, 0.04, 0.132, 0.194, orange, axis="x")
    m.cyl(0, 0.346, -0.242, 0.227, 0.094, dark, axis="x", n=24)
    m.box(0, 0.891, 0.271, 0.239, 0.082, 0.292, iron, bevel=0.032)
    m.beam((0, 0.82, -0.24), (0, 1.074, -0.316), 0.029, silver)
    m.cyl(0, 1.064, -0.316, 0.033, 0.503, iron, axis="x")

    m = model("yoga_mat", "瑜伽垫", "Yoga mat", "健身 拉伸 pilates gym", supports=[0.014])
    m.box(0, 0.007, 0, 0.684, 0.014, 1.751, mint, bevel=0.005)
    m.cyl(0, 0.088, -0.816, 0.079, 0.685, sage, axis="x", n=20)
    for s in sides:
        m.box(0.301 * s, 0.014, 0, 0.018, 0.001, 1.696, sage)
        m.torus(s * 0.342, 0.089, -0.816, 0.052, 0.009, mint, axis="x")

    m = model("stability_ball", "瑜伽球", "Stability ball", "健身房 训练球 exercise gym")
    m.ball(0, 0.338, 0, 0.338, 0.338, 0.338, sky, n=24, rings=16)
    for i in range(-3, 4):
        m.torus(0, 0.338 + 0.073 * i, 0, (0.338**2 - (0.073 * i) ** 2) ** 0.5, 0.004, blue, n=24)

    m = model("stepper", "踏步机", "Step machine", "健身房 踏步 cardio gym")
    m.box(0, 0.06, 0, 0.712, 0.12, 0.877, dark, bevel=0.028)
    for i in sides:
        x = 0.182 * i
        m.box(x, 0.224 + i * 0.061, 0.054, 0.275, 0.086, 0.504, iron, bevel=0.019)
        m.box(x, 0.158 + i * 0.031, 0.016, 0.126, 0.112 + i * 0.062, 0.24, silver)
        m.beam((x, 0.091, -0.38), (0.29 * i, 1.244, -0.172), 0.028, silver)
        m.cyl(0.291 * i, 1.252, -0.112, 0.036, 0.319, iron, axis="z")
    m.cyl(0, 1.146, -0.186, 0.028, 0.577, dark, axis="x")
    m.box(0, 1.209, -0.197, 0.244, 0.182, 0.086, dark)
    m.box(0, 1.219, -0.153, 0.192, 0.121, 0.019, mint)

    m = model("basketball_hoop", "篮球架", "Basketball hoop", "学校 篮球场 体育馆 court sports")
    m.box(0, 0.161, -0.49, 1.036, 0.322, 1.486, blue, bevel=0.068)
    m.box(0, 1.612, -0.172, 0.186, 2.771, 0.186, dark)
    m.beam((0, 2.323, -0.172), (0, 3.276, 0.784), 0.078, silver)
    m.box(0, 3.356, 0.774, 1.803, 1.054, 0.092, white)
    for s in sides:
        m.box(0.302 * s, 3.286, 0.826, 0.037, 0.483, 0.022, red)
        m.box(0, 3.286 + 0.222 * s, 0.826, 0.601, 0.035, 0.021, red)
    m.torus(0, 3.05, 1.048, 0.229, 0.018, orange, n=24)
    for i in range(12):
        a = tau * i / 12
        for s in sides:
            b = a + s * tau / 12
            m.beam(
                (0.229 * cos(a), 3.05, 1.048 + 0.229 * sin(a)),
                (0.136 * cos(b), 2.621, 1.048 + 0.136 * sin(b)),
                0.006,
                white,
                n=6,
            )
    m.torus(0, 2.621, 1.048, 0.136, 0.006, white, n=12)

    m = model("badminton_net", "羽毛球网", "Badminton net", "学校 球场 体育馆 sports gym")
    for s in sides:
        m.box(3.068 * s, 0.086, 0, 0.297, 0.172, 0.703, blue)
        m.cyl(3.068 * s, 0.856, 0, 0.035, 1.404, silver)
    m.box(0, 1.532, 0, 6.146, 0.044, 0.037, white)
    for i in range(8):
        m.box(0, 0.781 + 0.098 * i, 0, 6.138, 0.011, 0.012, dark)
    for i in range(-30, 31):
        m.box(0.101 * i, 1.148, 0, 0.009, 0.745, 0.009, iron)

    m = model("ping_pong", "乒乓球台", "Table tennis table", "球场 体育馆 乒乓 ping pong", supports=[0.76])
    legs(m, 0.666, 1.036, 0.69, dark, 0.063)
    m.box(0, 0.717, 0, 1.525, 0.086, 2.74, blue)
    m.box(0, 0.839, 0, 1.803, 0.158, 0.022, dark)
    m.box(0, 0.912, 0, 1.81, 0.019, 0.023, white)
    for i in (-1, 0, 1):
        m.box(i * 0.741, 0.76, 0, 0.015, 0.002, 2.722, white)
    for s in sides:
        m.box(0, 0.76, s * 1.35, 1.492, 0.002, 0.018, white)
        m.cyl(s * 0.792, 0.821, 0, 0.024, 0.224, iron)

    m = model("plyo_box", "跳箱", "Plyometric box", "健身房 训练 跳跃 gym exercise", supports=[0.77])
    for i in range(4):
        w = 0.918 - 0.081 * i
        m.box(0, 0.094 + i * 0.181, 0, w, 0.188, 0.707, oak if i % 2 else wood, bevel=0.02)
        m.box(0, 0.102 + i * 0.181, 0.354, 0.209, 0.049, 0.009, espresso)
    m.box(0, 0.739, 0, 0.698, 0.062, 0.716, red, bevel=0.026)

    m = model("rowing_machine", "划船机", "Rowing machine", "健身房 划船 cardio gym", supports=[0.431])
    for i in sides:
        m.box(0, 0.046, 0.889 * i, 0.572, 0.092, 0.123, iron)
        m.box(0, 0.183, 0.889 * i, 0.091, 0.278, 0.099, dark)
        m.box(0.174 * i, 0.29, -0.36, 0.182, 0.074, 0.366, dark, rot=(0.741, 0, 0))
    m.box(0, 0.307, 0, 0.116, 0.117, 1.913, silver)
    m.box(0, 0.391, 0.27, 0.398, 0.08, 0.262, iron, bevel=0.028)
    m.cyl(0, 0.528, -0.79, 0.273, 0.208, dark, axis="x", n=24)
    m.cyl(0, 0.528, -0.79, 0.196, 0.219, orange, axis="x", n=24)
    m.cyl(0, 0.528, -0.79, 0.161, 0.23, iron, axis="x", n=24)
    m.cyl(0, 0.666, -0.547, 0.029, 0.479, iron, axis="x")
    m.beam((0, 0.632, -0.795), (0, 0.996, -0.613), 0.021, dark)
    m.box(0, 0.991, -0.614, 0.169, 0.152, 0.051, dark)
    m.box(0, 0.993, -0.584, 0.135, 0.103, 0.017, mint)
