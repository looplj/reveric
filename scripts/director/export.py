"""Run with Blender --background --factory-startup --python-exit-code 1 --python scripts/director/export.py -- OUT [groups ...]."""

import json
import re
import struct
import sys
from pathlib import Path

import bmesh
import bpy

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from geometry import collect
from preview import render


def material(rgb):
    name = f"paint_{rgb:06x}"
    if name in bpy.data.materials:
        return bpy.data.materials[name]
    mat = bpy.data.materials.new(name)

    def linear(channel):
        c = (channel & 255) / 255
        return c / 12.92 if c < 0.04045 else ((c + 0.055) / 1.055) ** 2.4

    mat.diffuse_color = (*(linear(rgb >> shift) for shift in (16, 8, 0)), 1)
    # glTF reads the BSDF sockets, not the solid-mode viewport swatch.
    if mat.node_tree is None:
        mat.use_nodes = True
    shader = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = mat.diffuse_color
    shader.inputs["Roughness"].default_value = 0.78
    mat.use_backface_culling = True
    return mat


def measure(path, grounded=True):
    with path.open("rb") as file:
        header = file.read(20)
        assert header[:4] == b"glTF"
        gltf = json.loads(file.read(struct.unpack_from("<I", header, 12)[0]))
    assert len(gltf["nodes"]) == 1 and len(gltf["meshes"]) == 1
    assert not any(k in gltf["nodes"][0] for k in ("matrix", "rotation", "translation", "scale"))
    for paint in gltf["materials"]:
        expected = bpy.data.materials[paint["name"]].diffuse_color
        color = paint["pbrMetallicRoughness"].get("baseColorFactor", [1, 1, 1, 1])
        if any(abs(a - b) > 1e-5 for a, b in zip(expected, color)):
            raise ValueError(f"GLB colour mismatch: {path} {paint}")
    primitives = gltf["meshes"][0]["primitives"]
    attrs = [gltf["accessors"][p["attributes"]["POSITION"]] for p in primitives]
    triangles = sum(gltf["accessors"][p["indices"]]["count"] for p in primitives) // 3
    low = [min(a["min"][i] for a in attrs) for i in range(3)]
    high = [max(a["max"][i] for a in attrs) for i in range(3)]
    assert (
        (not grounded or abs(low[1]) < 1e-5) and triangles > 0 and all(a < b for a, b in zip(low, high))
    ), path
    return low, [b - a for a, b in zip(low, high)], triangles


def save(obj, path, grounded=True):
    result = bpy.ops.export_scene.gltf(
        filepath=str(path),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_texcoords=False,
        export_normals=True,
        export_animations=False,
        export_cameras=False,
        export_lights=False,
        export_apply=True,
        export_materials="EXPORT",
    )
    if result != {"FINISHED"}:
        raise RuntimeError(f"Blender could not export {obj.name}")
    return measure(path, grounded)


def export(m, out):
    assert re.fullmatch("[a-z][a-z0-9_]*", m.name), m.name
    bounds = [(min(axis), max(axis)) for axis in zip(*m.vertices)]
    ox, oy, oz = sum(bounds[0]) / 2, bounds[1][0], sum(bounds[2]) / 2
    mesh = bpy.data.meshes.new(m.name)
    # Y-up metre space to Blender Z-up. glTF export reverses this basis change.
    mesh.from_pydata([(x - ox, oz - z, y - oy) for x, y, z in m.vertices], [], m.faces)
    palette = list(dict.fromkeys(m.colors))
    for rgb in palette:
        mesh.materials.append(material(rgb))
    for poly, color in zip(mesh.polygons, m.colors, strict=True):
        poly.material_index = palette.index(color)
    if mesh.validate():
        raise ValueError(f"Invalid mesh: {m.name}")
    bm = bmesh.new()
    bm.from_mesh(mesh)
    bmesh.ops.recalc_face_normals(bm, faces=list(bm.faces))
    bmesh.ops.triangulate(bm, faces=list(bm.faces))
    if any(face.calc_area() < 1e-13 for face in bm.faces):
        raise ValueError(f"Degenerate triangle: {m.name}")
    bm.to_mesh(mesh)
    bm.free()
    mesh.update()
    obj = bpy.data.objects.new(m.name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    try:
        low, size, triangles = save(obj, out / (m.name + ".glb"))
        supports = sorted({round(s - oy, 6) for s in m.supports})
        if any(not 0 <= h <= size[1] + 1e-5 for h in supports):
            raise ValueError(f"Support height outside {m.name}: {supports} vs {size}")
        render(mesh, palette, out / (m.name + ".glb.png"))
        render(mesh, palette, out / (m.name + ".glb.back.png"), back=True)
        lod = 0
        if triangles >= 900:
            modifier = obj.modifiers.new("Distance", "DECIMATE")
            modifier.ratio = 0.38
            modifier.use_collapse_triangulate = True
            _, _, lod = save(obj, out / (m.name + "_far.glb"), grounded=False)
            if not 0 < lod < triangles:
                raise ValueError(f"LOD was not simplified: {m.name}")
        return {
            "name": m.name,
            "lod": lod,
            "zh": m.zh,
            "en": m.en,
            "keywords": m.keywords,
            "direction": m.direction,
            "minimum": low,
            "size": size,
            "triangles": triangles,
            "supports": supports,
        }
    finally:
        bpy.data.objects.remove(obj, do_unlink=True)
        bpy.data.meshes.remove(mesh)


if __name__ == "__main__":
    if not bpy.app.background:
        raise RuntimeError("Use a separate background Blender process")
    args = sys.argv[sys.argv.index("--") + 1 :]
    out = Path(args[0]).resolve()
    out.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    groups = args[1:] or [
        "transit",
        "buildings",
        "interiors",
        "furnishings",
        "urban",
        "heritage",
        "period",
        "nature",
        "daily",
        "venues",
        "fantasy",
        "basic",
    ]
    for group in groups:
        entries = [export(m, out) for m in collect(group)]
        (out / (group + ".json")).write_text(
            json.dumps(entries, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
        )
        print("EXPORTED", group, len(entries), sum(e["triangles"] for e in entries), flush=True)
