"""Read-only GLB diagnostics and optional static-prop preparation. Run via Blender."""
import json
from pathlib import Path
import struct
import sys

import bmesh
import bpy


def read_manifest(source):
    if source.suffix.lower() != ".glb":
        raise ValueError("Use a self-contained GLB 2.0 file.")
    with source.open("rb") as stream:
        header = stream.read(20)
        magic, version, length, size, kind = struct.unpack("<4sIII4s", header)
        if (magic, version, kind) != (b"glTF", 2, b"JSON") or length != source.stat().st_size:
            raise ValueError("Invalid GLB 2.0 header.")
        if not 0 < size <= min(length - 20, 64 * 1024**2):
            raise ValueError("Missing or excessively large JSON chunk.")
        manifest = json.loads(stream.read(size))
    for group in ("buffers", "images"):
        if any("uri" in item and not item["uri"].startswith("data:") for item in manifest.get(group, [])):
            raise ValueError("Pack external dependencies into the GLB before auditing.")
    return manifest


def inspect_mesh(obj):
    mesh = obj.data
    mesh.calc_loop_triangles()
    info = {
        "name": obj.name, "vertices": len(mesh.vertices),
        "triangles": len(mesh.loop_triangles), "materials": [slot.name for slot in obj.material_slots],
        "dimensions_blender_xyz": list(obj.dimensions),
        "uv_sets": [layer.name for layer in mesh.uv_layers],
        "negative_scale": obj.matrix_world.determinant() < 0,
        "shape_keys": len(mesh.shape_keys.key_blocks) if mesh.shape_keys else 0,
    }
    geometry = bmesh.new()
    try:
        geometry.from_mesh(mesh)
        # glTF often splits vertices at hard normals and UV seams.
        bmesh.ops.remove_doubles(geometry, verts=geometry.verts[:], dist=1e-6)
        info["boundary_edges"] = sum(edge.is_boundary for edge in geometry.edges)
        info["nonmanifold_edges"] = sum(not edge.is_manifold for edge in geometry.edges)
        info["loose_vertices"] = sum(not v.link_faces for v in geometry.verts)
    finally:
        geometry.free()
    info["degenerate_triangles"] = sum(t.area < 1e-12 for t in mesh.loop_triangles)
    if obj.find_armature():
        info["unweighted_vertices"] = sum(not any(g.weight > 0 for g in v.groups) for v in mesh.vertices)
    return info


def collision_helper(obj, index):
    """Store only convex hull geometry so the imported prop has a cheap static collision proxy."""
    work = bmesh.new()
    try:
        work.from_mesh(obj.data)
        bmesh.ops.remove_doubles(work, verts=work.verts[:], dist=1e-6)
        if len(work.verts) < 4:
            return None
        hull = bmesh.ops.convex_hull(work, input=work.verts[:], use_existing_faces=False)
        hull_faces = [f for f in hull["geom"] if isinstance(f, bmesh.types.BMFace)]
        if len(hull_faces) < 4:
            return None
        points = list(dict.fromkeys(v for face in hull_faces for v in face.verts))
        ids = {v: i for i, v in enumerate(points)}
        faces = [[ids[v] for v in face.verts] for face in hull_faces]
        mesh = bpy.data.meshes.new(f"ForgeHull{index}")
        mesh.from_pydata([v.co[:] for v in points], [], faces)
        mesh.update()
        temp = bmesh.new()
        temp.from_mesh(mesh)
        volume = abs(temp.calc_volume())
        temp.free()
        if volume < 1e-12:
            bpy.data.meshes.remove(mesh)
            return None
    finally:
        work.free()
    helper = bpy.data.objects.new(f"ForgeHull{index}-convcolonly", mesh)
    bpy.context.scene.collection.objects.link(helper)
    helper.parent = obj
    return helper.name


def prepare(objects, output):
    changes = []
    for i, obj in enumerate(objects):
        item = {"mesh": obj.name}
        if not obj.data.polygons or obj.name.endswith(("-col", "-colonly", "-convcol", "-convcolonly")):
            item["skipped"] = "Empty or marked collision mesh"
        else:
            if not obj.data.uv_layers:
                bpy.ops.object.select_all(action="DESELECT")
                bpy.context.view_layer.objects.active = obj
                obj.select_set(True)
                bpy.ops.object.mode_set(mode="EDIT")
                try:
                    bpy.ops.mesh.select_all(action="SELECT")
                    bpy.ops.uv.smart_project(island_margin=0.02)
                finally:
                    bpy.ops.object.mode_set(mode="OBJECT")
                item["generated_uv"] = bool(obj.data.uv_layers)
            item["collision"] = collision_helper(obj, i)
        changes.append(item)
    status = bpy.ops.export_scene.gltf(
        filepath=str(output), export_format="GLB", export_animations=False,
        export_texcoords=True, export_cameras=True, export_lights=True, export_extras=True,
        export_image_format="AUTO",
    )
    if "FINISHED" not in status:
        raise RuntimeError("Blender export failed.")
    read_manifest(output)
    return changes


def main(source, output):
    manifest = read_manifest(source)
    if output:
        if output.suffix.lower() != ".glb" or output.exists() or output.is_symlink():
            raise ValueError("Use a new .glb output filename. Existing files are never replaced.")
        if manifest.get("animations") or manifest.get("skins"):
            raise ValueError("Preparation accepts static props only. Audit animated GLBs without an output path.")
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if "FINISHED" not in bpy.ops.import_scene.gltf(filepath=str(source)):
        raise ValueError("Blender could not import the asset.")
    objects = list(bpy.context.scene.objects)
    meshes = [obj for obj in objects if obj.type == "MESH"]
    observations = [inspect_mesh(o) for o in meshes]
    summary = {
        "ok": True, "source": str(source), "blender": bpy.app.version_string,
        "meshes": observations, "triangles": sum(o["triangles"] for o in observations),
        "materials": [m.name for m in bpy.data.materials],
        "images": [{"name": img.name, "size": list(img.size)} for img in bpy.data.images if img.type == "IMAGE"],
        "rigs": [{"name": o.name, "bones": len(o.data.bones),
                  "roots": [b.name for b in o.data.bones if not b.parent]}
                 for o in objects if o.type == "ARMATURE"],
        "animations": [{"name": clip.get("name", "Unnamed"), "channels": len(clip.get("channels", []))}
                       for clip in manifest.get("animations", [])],
        "actions": [{"name": a.name, "frame_range": list(a.frame_range)} for a in bpy.data.actions],
        "warnings": [],
    }
    if not meshes:
        summary["warnings"].append("No mesh objects found.")
    for item in observations:
        for key in ("negative_scale", "degenerate_triangles", "nonmanifold_edges", "loose_vertices", "unweighted_vertices"):
            if item.get(key):
                summary["warnings"].append(f"{item['name']} {key} = {item[key]}")
        if not item["uv_sets"]:
            summary["warnings"].append(f"{item['name']} has no UV set.")
    if output:
        if not meshes or any(o.data.shape_keys for o in meshes):
            raise ValueError("Preparation requires static mesh objects without shape keys.")
        summary["changes"] = prepare(meshes, output)
        summary["processed"] = str(output)
    return summary


if __name__ == "__main__":
    args = sys.argv[sys.argv.index("--") + 1:]
    src, report = map(Path, args[:2])
    try:
        result = main(src, Path(args[2]) if len(args) == 3 else None)
    except Exception as exc:
        result = {"ok": False, "error": str(exc)}
    with report.open("x", encoding="utf-8") as stream:
        json.dump(result, stream, allow_nan=False, indent=2)
