"""Untextured basic shapes in Y-up metre space."""

from math import cos, pi, sin


def _extrude(m, profile, depth):
    n = len(profile)
    vertices = [(x, y, z) for z in (-depth / 2, depth / 2) for x, y in profile]
    faces = [tuple(reversed(range(n))), tuple(range(n, 2 * n))]
    for i in range(n):
        j = (i + 1) % n
        faces.append((i, j, j + n, i + n))
    m.mesh(vertices, faces, 0xFFFFFF)


def build(model):
    m = model(
        "triangular_prism", "三角柱", "Triangular prism", "三棱柱 棱镜 屋脊 roof ridge",
        direction="+Z triangular face, ridge along Z, apex +Y",
    )
    _extrude(m, [(-0.5, 0), (0.5, 0), (0, 1)], 1)

    m = model(
        "trapezoid", "梯形板", "Trapezoid plate", "翼板 机翼 梯形片 trapezoidal panel wing fin",
        direction="+Z broad face, tapers along +Y from 1 m to 0.45 m",
        supports=[1],
    )
    _extrude(m, [(-0.5, 0), (0.5, 0), (0.225, 1), (-0.225, 1)], 0.1)

    m = model(
        "wedge", "楔形体", "Wedge", "楔块 斜坡 坡道 直角三棱柱 ramp slope",
        direction="+Z triangular face, slopes down toward +X",
    )
    _extrude(m, [(-0.5, 0), (0.5, 0), (-0.5, 1)], 1)

    m = model(
        "sector", "扇形", "Circular sector", "扇面 扇形板 圆扇形 fan arc",
        direction="+Z broad face, 60 degree arc opening toward +Y",
    )
    angles = [pi / 3 + pi * i / 72 for i in range(25)]
    _extrude(m, [(0, 0)] + [(cos(a), sin(a)) for a in angles], 0.1)

    m = model(
        "slanted_box", "斜切长方体", "Slanted box", "斜方块 斜柱 平行四边形 sheared block parallelepiped",
        direction="+Z parallelogram face, top shifted 0.3 m toward +X",
        supports=[1],
    )
    _extrude(m, [(-0.5, 0), (0.2, 0), (0.5, 1), (-0.2, 1)], 1)

    m = model(
        "wings", "翅膀", "Wings", "双翼 羽翼 羽毛 飞翼 机械翼 机翼 背饰 翼膀 wing pair feather",
        direction="+Z away from wearer, paired wings. Use the back attachment.",
    )
    # One neutral mantle at the spine; the two fans sweep away from the body.
    m.box(0, 0, .058, .246, .21, .116, 0xFFFFFF, bevel=.023)
    for side in (-1, 1):
        def plume(rows, layer):
            # Each section has a shallow ridge on both sides and thin edges.
            vertices, faces = [], []
            for x, top, low, thickness in rows:
                z = .063 + .35 * x + layer
                ridge = low + (top - low) * .58
                vertices.extend((side*x, y, z+d) for y,d in (
                    (top, 0), (ridge, thickness), (low, 0), (ridge, -thickness)
                ))
            for a in range(0, len(vertices)-4, 4):
                for i in range(4):
                    j = (i+1) % 4
                    faces.append((a+i, a+j, a+4+j, a+4+i))
            faces.extend([(3,2,1,0), tuple(range(len(vertices)-4, len(vertices)))])
            m.mesh(vertices, faces, 0xFFFFFF)

        # The outer feathers open up progressively toward the bottom.
        plume([(.055,.071,-.09,.058), (.38,.39,-.085,.095),
               (.76,.45,.078,.075), (1.18,.56,.274,.049), (1.55,.71,.68,.009)], .016)
        plume([(.15,.093,-.158,.056), (.48,.154,-.145,.084),
               (.94,.212,-.027,.05), (1.43,.306,.277,.008)], -.017)
        plume([(.15,-.005,-.19,.05), (.41,.015,-.238,.068),
               (.83,.001,-.23,.056), (1.24,-.028,-.053,.008)], -.034)
        plume([(.145,-.082,-.215,.042), (.36,-.124,-.314,.057),
               (.68,-.218,-.401,.043), (.993,-.321,-.342,.007)], -.043)
        plume([(.115,-.063,-.172,.043), (.27,-.179,-.359,.058),
               (.45,-.338,-.533,.039), (.674,-.582,-.61,.007)], -.021)
