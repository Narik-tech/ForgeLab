"""Exercise Blender to Godot round-trip on disposable generated assets."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "addons/forge_lab/cli/blender_asset.py"
BLENDER = os.environ.get("BLENDER", "blender")
GODOT = os.environ.get("GODOT", "godot")

SEED = """
import bpy
obj = bpy.context.active_object
obj.data.uv_layers.remove(obj.data.uv_layers[0])
bpy.ops.export_scene.gltf(filepath='static.glb', export_format='GLB', export_texcoords=False)
obj.keyframe_insert('location', frame=1)
obj.location.x = 5
obj.keyframe_insert('location', frame=20)
bpy.ops.export_scene.gltf(filepath='animated.glb', export_format='GLB', export_texcoords=False)
"""

VERIFY = """
extends SceneTree
func _initialize() -> void:
	var scene = load("res://processed.glb").instantiate()
	var shapes = scene.find_children("*", "CollisionShape3D", true, false)
	var names = scene.find_children("*", "MeshInstance3D", true, false)
	if shapes.size() == 1 and shapes[0].shape is ConvexPolygonShape3D and names.size() == 1:
		var data = names[0].mesh.surface_get_arrays(0)
		if data[Mesh.ARRAY_TEX_UV].size() == data[Mesh.ARRAY_VERTEX].size():
			print("CHECK PASSED")
	scene.free()
	quit()
"""


@unittest.skipUnless(shutil.which(BLENDER) and shutil.which(GODOT), "Requires Blender and Godot")
class AssetRoundTrip(unittest.TestCase):
    def test_asset(self):
        with tempfile.TemporaryDirectory() as name:
            work = Path(name)

            def run(*args):
                result = subprocess.run(args, cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                        text=True, errors="replace", timeout=120)
                self.assertEqual(result.returncode, 0, result.stdout)
                return result.stdout

            blender = (BLENDER, "-b", "--factory-startup", "--disable-autoexec", "-t", "2",
                       "--python-exit-code", "1", "--python")
            (work / "seed.py").write_text(SEED, encoding="utf8")
            run(*blender, work / "seed.py")
            project = work / "game"
            project.mkdir()
            (project / "project.godot").write_text("config_version=5\n", encoding="utf8")
            (project / "verify.gd").write_text(VERIFY, encoding="utf8")
            static_bytes = (work / "static.glb").read_bytes()
            run(*blender, SCRIPT, "--", work / "static.glb", work / "static.json", project / "processed.glb")
            report = json.loads((work / "static.json").read_text(encoding="utf8"))
            self.assertTrue(report["ok"], report)
            self.assertEqual(report["triangles"], 12)
            self.assertTrue(report["changes"][0]["generated_uv"])
            self.assertEqual((work / "static.glb").read_bytes(), static_bytes)
            run(*blender, SCRIPT, "--", work / "animated.glb", work / "motion.json")
            motion = json.loads((work / "motion.json").read_text(encoding="utf8"))
            self.assertEqual(motion["actions"][0]["frame_range"], [1, 20])
            run(GODOT, "--headless", "--path", project, "--import")
            log = run(GODOT, "--headless", "--path", project, "--script", "res://verify.gd")
            self.assertIn("CHECK PASSED", log)


if __name__ == "__main__":
    unittest.main()
