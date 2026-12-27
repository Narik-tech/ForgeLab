"""Integration tests for the native editor adapter. All writes use a temporary project."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
ADAPTER = Path("addons/forge_lab/editor")
GODOT = os.environ.get("GODOT", "godot")

SCENE = """[gd_scene format=3 uid="uid://dbiwcld3tmbet"]

[ext_resource type="Script" path="res://test.gd" id="1"]

[node name="Stage" type="Node3D" unique_id=2410213]
script = ExtResource("1")

[node name="Hero" type="CharacterBody3D" parent="." unique_id=794428]
"""

SCRIPT = """extends Node3D
@export var stamina: int = 36
func _ready() -> void:
    push_error("Test scene must stay off-tree")
func _on_timeout() -> void:
    pass
"""

PART = """[gd_scene format=3]
[node name="Unit" type="Node3D"]
[node name="Marker" type="Marker3D" parent="."]
"""


def setting(path, key, value):
    return {"op": "set", "path": path, "property": key, "value": value}


class SceneEdits(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="forge-editor-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        shutil.copytree(ROOT / ADAPTER, self.root / ADAPTER)
        (self.root / "project.godot").write_text('config_version=5\n', encoding="utf-8")
        (self.root / "test.gd").write_text(SCRIPT, encoding="utf-8")
        (self.root / "unit.tscn").write_text(PART, encoding="utf-8")
        self.scene = self.root / "stage.tscn"
        self.scene.write_text(SCENE, encoding="utf-8")
        self.original = self.scene.read_bytes()
        self.initial = hashlib.sha256(self.original).hexdigest()

    def request(self, ok=True, **values):
        req = self.root / "in.json"
        out = self.root / "out.json"
        out.unlink(missing_ok=True)
        req.write_text(json.dumps({"scene": "res://stage.tscn", **values}), encoding="utf-8")
        result = subprocess.run(
            [GODOT, "--headless", "--path", str(self.root), "--script",
             "res://addons/forge_lab/editor/batch.gd", "--", str(req), str(out)],
            capture_output=True, timeout=30, text=True, errors="replace")
        log = result.stdout + result.stderr
        self.assertTrue(out.is_file(), log)
        answer = json.loads(out.read_text(encoding="utf-8"))
        self.assertIs(answer["ok"], ok, (answer, log))
        self.assertEqual(result.returncode, 0 if ok else 1, (answer, log))
        if ok:
            self.assertNotIn("ERROR:", log)
        return answer

    def test_preview_commit_backup_and_signal(self):
        ops = [
            setting(".", "stamina", 120),
            setting("Hero", "position", [1, 2, 3]),
            {"op": "add", "parent": "Hero", "name": "Hurtbox", "type": "CollisionShape3D"},
            setting("Hero/Hurtbox", "shape", {"type": "BoxShape3D", "props": {"size": [1, 2, 1]}}),
            {"op": "add", "name": "Alarm", "type": "Timer"},
            {"op": "connect", "path": "Alarm", "signal": "timeout", "target": ".", "method": "_on_timeout"},
        ]
        dry = self.request(ops=ops, scope="Hero", fields=["position"])
        self.assertEqual(self.scene.read_bytes(), self.original)
        self.assertFalse(dry["committed"])
        self.assertFalse(dry["diagnostics"])
        self.assertEqual(dry["changes"][3]["after"]["props"]["size"], [1, 2, 1])
        self.assertEqual(dry["nodes"][0]["fields"]["position"], [1, 2, 3])
        result = self.request(ops=ops, commit=True, expected_sha256=dry["sha256"])
        self.assertTrue(result["committed"])
        self.assertEqual(result["previous_sha256"], self.initial)
        self.assertEqual(result["sha256"], hashlib.sha256(self.scene.read_bytes()).hexdigest())
        backup = self.root / result["backup"].removeprefix("res://")
        self.assertEqual(backup.read_bytes(), self.original)
        after = self.scene.read_text(encoding="utf-8")
        for marker in ['uid="uid://dbiwcld3tmbet"', "unique_id=794428", "stamina = 120", "BoxShape3D"]:
            self.assertIn(marker, after)
        alarm = self.request(scope="Alarm", schema=True)
        self.assertEqual(alarm["nodes"][0]["schema"]["connections"][0]["method"], "_on_timeout")
        self.request(ok=False, ops=ops, commit=True, expected_sha256=dry["sha256"])

    def test_turns_and_mirrored_scale(self):
        for key, value in (("rotation_degrees", [0, 180, 0]), ("rotation_degrees", [0, 270, 0]),
                           ("rotation_degrees", [120, 30, 200]), ("rotation", [0, 4, 0]), ("scale", [-1, 1, 1])):
            with self.subTest(key=key, value=value):
                self.scene.write_bytes(self.original)
                result = self.request(ops=[setting("Hero", key, value)], commit=True, expected_sha256=self.initial)
                self.assertTrue(result["committed"])
                self.assertIn("transform = Transform3D(", self.scene.read_text(encoding="utf-8"))

    def test_scope_and_incomplete_scene(self):
        result = self.request(depth=0, fields=["stamina"], schema=True)
        self.assertTrue(result["truncated"])
        self.assertEqual(result["nodes"][0]["fields"]["stamina"], 36)
        self.assertEqual(result["nodes"][0]["schema"]["fields"]["stamina"], "int")
        self.assertEqual(self.request(scope="Hero")["diagnostics"][0]["path"], "Hero")

    def test_bad_operations_never_change_original(self):
        prefix = [setting("Hero", "position", [3, 0, 3])]
        for op in (
            setting(".", "script", "res://test.gd"), setting(".", "stamina", 12.5),
            setting("Hero", "position", ["bad", 0, 3]), setting("../Hero", "position", [3, 2, 1]),
            {"op": "add", "name": "Hero", "type": "Node3D"},
            {"op": "instance", "scene": "res://stage.tscn", "name": "Self"},
            {"op": "evaluate", "code": "pass"},
        ):
            with self.subTest(op=op):
                result = self.request(ok=False, ops=prefix + [op], commit=True, expected_sha256=self.initial)
                self.assertEqual(result["op_index"], 1)
                self.assertEqual(self.scene.read_bytes(), self.original)

    def test_instances_preserve_source_ownership(self):
        op = {"op": "instance", "name": "Lookout", "scene": "res://unit.tscn"}
        current = self.request(ops=[op], commit=True, expected_sha256=self.initial)
        nested = self.request(scope="Lookout/Marker")
        self.assertFalse(nested["nodes"][0]["owned"])
        self.request(ok=False, expected_sha256=current["sha256"], commit=True,
                     ops=[setting("Lookout/Marker", "visible", False)])

    def test_lock_revision_and_path_guards(self):
        args = {"ops": [setting(".", "stamina", 42)], "commit": True}
        self.request(ok=False, **args)
        self.request(ok=False, scene="res://../stage.tscn")
        lock = self.root / ".godot/forge_lab" / (hashlib.sha256(b"res://stage.tscn").hexdigest() + ".lock")
        lock.mkdir(parents=True)
        result = self.request(ok=False, expected_sha256=self.initial, **args)
        self.assertIn("lock", result)
        self.assertEqual(self.scene.read_bytes(), self.original)

    def test_reject_symlink(self):
        try:
            (self.root / "proxy.tscn").symlink_to(self.scene)
        except OSError as exc:
            self.skipTest(str(exc))
        self.request(ok=False, scene="res://proxy.tscn")


if __name__ == "__main__":
    unittest.main()
