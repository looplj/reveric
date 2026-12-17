"""Install Blender outputs and rebuild the offline catalogue from the manifests."""

import json
import re
import shutil
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / "assets/director/models/props"
MODELS = ROOT / "lib/shared/models/director"
GROUPS = {
    "transit": ("交通工具", "Vehicles"),
    "buildings": ("现代建筑", "Modern buildings"),
    "interiors": ("室内构件", "Interiors"),
    "furnishings": ("现代家具", "Modern furniture"),
    "urban": ("城市设施", "Street furniture"),
    "heritage": ("古代建筑", "Traditional buildings"),
    "period": ("古代家具", "Traditional furniture"),
    "nature": ("自然环境", "Nature"),
    "daily": ("生活用品", "Everyday objects"),
    "venues": ("场所陈设", "Venue equipment"),
    "fantasy": ("特殊环境", "Fantasy and sci-fi"),
}


def triangle_count(path):
    with path.open("rb") as f:
        length = struct.unpack_from("<I", f.read(20), 12)[0]
        g = json.loads(f.read(length))
    return sum(g["accessors"][p["indices"]]["count"] // 3 for m in g["meshes"] for p in m["primitives"])


def dart(text):
    return json.dumps(text, ensure_ascii=False).replace("$", r"\$")


def vector(values):
    return "[" + ", ".join(str(round(value, 7)) for value in values) + "]"


def main(source):
    translations = [ROOT / "assets/translations" / lang / "director.json" for lang in ("zh-CN", "en")]
    dictionaries = [json.loads(p.read_text()) for p in translations]

    def labels(key):
        return [entries["director." + key] for entries in dictionaries]

    base = (MODELS / "prop_catalog.dart").read_text()
    old = re.findall(r"PropPreset\(\s*'([^']+)'", base)
    titles = {name: (*labels("prop_" + name), "", triangle_count(ASSETS / (name + ".glb"))) for name in old}
    worlds = re.findall(
        r"'([a-z_]+)'",
        (MODELS / "layout.dart").read_text().split("const worldKinds")[0].split("const worldPointKinds")[1],
    )
    names = {"props_" + group: pair for group, pair in GROUPS.items()}
    rows, basic, files = [], [], []
    for group in [*GROUPS, "basic"]:
        for prop in json.loads((source / (group + ".json")).read_text()):
            name = prop["name"]
            pattern = r"[a-z][a-z0-9_]*" if group == "basic" else group + "_[a-z0-9_]+"
            if name in titles or not re.fullmatch(pattern, name):
                raise ValueError(name)
            names["prop_" + name] = (prop["zh"], prop["en"])
            titles[name] = (prop["zh"], prop["en"], prop["keywords"], prop["triangles"])
            for ext in ([".glb"] if group == "basic" else [".glb", ".glb.png", ".glb.back.png"]):
                files.append((source / (name + ext), ASSETS / (name + ext)))
            if prop["lod"]:
                files.append((source / (name + "_far.glb"), ASSETS / (name + ".glb.lod")))
            extra = ""
            if prop.get("direction"):
                extra += ", direction: " + dart(prop["direction"])
            if prop["supports"]:
                extra += ", supportHeights: " + vector(prop["supports"])
            if prop["lod"]:
                extra += ", lodTriangles: " + str(prop["lod"])
            target = basic if group == "basic" else rows
            target.append(
                f"  PropPreset('{name}', '{group}', {vector(prop['size'])}, {vector(prop['minimum'])}{extra}),"
            )
    for src, dst in files:
        if not src.is_file():
            raise FileNotFoundError(src)
    # Keep hand-authored localization entries and their original order.
    localized = []
    for i, entries in enumerate(dictionaries):
        entries.update({"director." + key: pair[i] for key, pair in names.items()})
        localized.append(json.dumps(entries, ensure_ascii=False, indent=2) + "\n")
    lines = [
        "// 职责: 由 scripts/director/install.py 生成 Blender 道具规格和双语检索词。",
        "// 关联文件:",
        "//   lib/shared/models/director/prop_catalog.dart",
        "//   lib/shared/localization/locale_keys.dart",
        "//   assets/translations/en/director.json",
        "//   assets/translations/zh-CN/director.json",
        "part of 'prop_catalog.dart';",
        "",
        "// dart format off",
        "const _stockGroups = " + str(list(GROUPS)) + ";",
        "const _basicProps = <PropPreset>[",
        *basic,
        "];",
        "const _stockProps = <PropPreset>[",
        *rows,
        "];",
        "const _propTitles = <String, (String, String, String, int)>{",
        *[
            f"  '{key}': ({dart(zh)}, {dart(en)}, {dart(tags)}, {tri}),"
            for key, (zh, en, tags, tri) in titles.items()
        ],
        "};",
        "const worldTitles = <String, (String, String)>{",
        *[f"  '{key}': ({dart(zh)}, {dart(en)})," for key in worlds for zh, en in [labels("brush_" + key)]],
        "};",
        "// dart format on",
        "",
    ]
    for src, dst in files:
        shutil.copyfile(src, dst)
    for p, text in zip(translations, localized):
        p.write_text(text)
    (MODELS / "stock.dart").write_text("\n".join(lines))
    locale = ROOT / "lib/shared/localization/locale_keys.dart"
    strings = ROOT / "lib/shared/widgets/director/strings.dart"
    locale_text = locale.read_text()
    start = "  // BEGIN generated director catalogue"
    end = "  // END generated director catalogue"
    entries = [start, "  static const directorStock = <String, String>{"]
    entries += [f"    '{key}': 'director.{key}'," for key in names]
    entries += ["  };", end]
    generated = "\n".join(entries)
    if start in locale_text:
        locale_text = (
            locale_text[: locale_text.index(start)]
            + generated
            + locale_text[locale_text.index(end) + len(end) :]
        )
    else:
        at = locale_text.index("  static const directorPropsBasic")
        locale_text = locale_text[:at] + generated + "\n" + locale_text[at:]
    locale.write_text(locale_text)
    mapping = strings.read_text()
    if "...LocaleKeys.directorStock" not in mapping:
        at = mapping.index("  'prop_cube':")
        strings.write_text(mapping[:at] + "  ...LocaleKeys.directorStock,\n" + mapping[at:])
    print(
        f"{len(rows) + len(basic)} generated models, {len(titles)} GLB entries, {len(worlds)} procedural kinds, {len(files)} files"
    )


if __name__ == "__main__":
    main(Path(sys.argv[1]))
