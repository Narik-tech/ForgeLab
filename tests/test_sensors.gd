extends SceneTree
## Run via godot --headless --script tests/test_sensors.gd. Drop --headless to exercise PNG capture.
const Sensors = preload("res://addons/forge_lab/sensors/sensors.gd")
class Errors extends Logger:
	var count := 0
	func _log_error(_fn: String, _file: String, _line: int, _code: String, _rationale: String,
			_notify: bool, kind: int, _traces: Array[ScriptBacktrace]) -> void:
		if kind != ERROR_TYPE_WARNING:
			count += 1

## Ends its flash as soon as the game runs, and only once, the way a hit effect does.
class Flash extends Node:
	var box: MeshInstance3D
	func _process(_delta: float) -> void:
		box.material_overlay = null
		set_process(false)

var bad := 0
var sensor := Sensors.new()
var arena := Node3D.new()

func _initialize() -> void:
	call_deferred("_run")

func check(condition: bool, message: String) -> void:
	if not condition:
		bad += 1
		printerr("FAILED ", message)

func _bounds_of_effects() -> void:
	var hero := Node3D.new()
	hero.name = "Hero"
	hero.position = Vector3(50, 0, 50)
	arena.add_child(hero)
	var trail := MeshInstance3D.new()
	trail.mesh = ImmediateMesh.new()
	trail.top_level = true
	hero.add_child(trail)
	check(not sensor.query(arena, {"kind": "bounds", "node": "Hero"}).ok, "only an empty effect")
	var body := MeshInstance3D.new()
	body.mesh = BoxMesh.new()
	hero.add_child(body)
	var found := sensor.query(arena, {"kind": "bounds", "node": "Hero"})
	check(found.size == [1.0, 1.0, 1.0] and found.count == 1, "empty effect in bounds")
	check(not found.has("unmeasured"), "nothing unmeasured")
	var batch := MultiMeshInstance3D.new()
	batch.name = "Batch"
	batch.multimesh = MultiMesh.new()
	batch.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	batch.multimesh.mesh = BoxMesh.new()
	batch.multimesh.instance_count = 2
	batch.multimesh.set_instance_transform(0, Transform3D(Basis.IDENTITY, Vector3(-2, 0, 0)))
	batch.multimesh.set_instance_transform(1, Transform3D(Basis.IDENTITY, Vector3(2, 0, 0)))
	hero.add_child(batch)
	found = sensor.query(arena, {"kind": "bounds", "node": "Hero"})
	var alone := sensor.query(arena, {"kind": "bounds", "node": "Hero/Batch"})
	if DisplayServer.get_name() == "headless":
		check(found.get("unmeasured") == ["Hero/Batch"] and found.unmeasured_count == 1, "unmeasured batch")
		check(not alone.ok and "MultiMesh" in alone.error, "batch alone")
	else:
		check(found.size == [5.0, 1.0, 1.0] and not found.has("unmeasured"), "batch in bounds")
		check(alone.ok, "batch alone")
	hero.free()

func _own_body() -> void:
	for body: PhysicsBody3D in [CharacterBody3D.new(), StaticBody3D.new()]:
		body.name = "Owner"
		body.position = Vector3(20, 1, 0)
		var hull := CollisionShape3D.new()
		hull.shape = BoxShape3D.new()
		body.add_child(hull)
		var head := Node3D.new()
		head.name = "Head"
		body.add_child(head)
		arena.add_child(body)
		var seen := sensor.query(arena, {"kind": "ray", "from": [20, 1, 5], "to": "Owner/Head", "height": 0})
		check(seen.blocked == (body is StaticBody3D), "ray to a part of a " + body.get_class())
		body.free()

func _stopped_clip(player: AnimationPlayer) -> void:
	var errors := Errors.new()
	OS.add_logger(errors)
	player.play("stab")
	player.pause()
	check(sensor.query(arena, {"kind": "animation"}).mixers[0].has("time"), "paused clip")
	player.stop()
	check(not sensor.query(arena, {"kind": "animation"}).mixers[0].has("time"), "stopped clip")
	OS.remove_logger(errors)
	check(errors.count == 0, "engine errors for a stopped clip")

func _flash_during_capture(box: MeshInstance3D, dir: String) -> void:
	paused = false
	for mode in ["ids", "depth"]:
		box.material_overlay = StandardMaterial3D.new()
		var flash := Flash.new()
		flash.box = box
		arena.add_child(flash)
		var shot := await sensor.capture(arena, {"pass": mode}, dir.path_join("flash.png"))
		check(shot.ok and not paused, mode + " resumes the game")
		await process_frame
		await process_frame
		check(box.material_overlay == null, mode + " leaves the flash to the game")
		flash.free()
		DirAccess.remove_absolute(dir.path_join("flash.png"))
	DirAccess.remove_absolute(dir.path_join("flash.ids.json"))
	paused = true

func _run() -> void:
	root.add_child(arena)
	var camera := Camera3D.new()
	camera.position = Vector3(0, 1, 5)
	arena.add_child(camera)
	var wall := StaticBody3D.new()
	wall.name = "Wall"
	wall.position = Vector3(0, 1, 0)
	arena.add_child(wall)
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	wall.add_child(shape)
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	wall.add_child(box)
	var player := AnimationPlayer.new()
	wall.add_child(player)
	var clip := Animation.new()
	clip.track_set_path(clip.add_track(Animation.TYPE_VALUE), NodePath("Removed:position"))
	var lib := AnimationLibrary.new()
	lib.add_animation("stab", clip)
	player.add_animation_library("", lib)
	var rig := Skeleton3D.new()
	arena.add_child(rig)
	rig.add_bone("root")
	rig.add_bone("arm")
	rig.set_bone_parent(1, 0)
	rig.set_bone_pose_position(1, Vector3(1, 1, 0))
	var nav := NavigationRegion3D.new()
	var mesh := NavigationMesh.new()
	mesh.vertices = PackedVector3Array([Vector3(-3, 0, -3), Vector3(3, 0, -3), Vector3(3, 0, 3), Vector3(-3, 0, 3)])
	mesh.add_polygon(PackedInt32Array([0, 1, 2, 3]))
	nav.navigation_mesh = mesh
	arena.add_child(nav)
	for i in 40:
		if i > 2 and sensor.query(arena, {"kind": "path", "from": [1, 0, 1], "to": [-1, 0, -1]}).get("reachable", false):
			break
		await physics_frame
	paused = true
	var result := sensor.query(arena, {"kind": "ray", "from": [0, 1, 5], "to": [0, 1, -5]})
	check(result.blocked and result.hit.collider == "Wall", "ray")
	check(not sensor.query(arena, {"kind": "ray", "from": [0, 1, 5], "to": "Wall", "height": 0}).blocked, "endpoint")
	check(sensor.query(arena, {"kind": "camera", "target": [0, 1, -2]}).blocked, "camera")
	check(sensor.query(arena, {"kind": "camera", "target": [1, 1, 0]}).clear_view, "camera clear")
	check(sensor.query(arena, {"kind": "overlap", "at": "Wall", "radius": 1}).hits.size() == 1, "overlap")
	check(sensor.query(arena, {"kind": "bounds", "node": "Wall"}).size == [1.0, 1.0, 1.0], "bounds")
	box.visible = false
	check(sensor.query(arena, {"kind": "bounds", "node": "Wall"}).source == "collision", "collision fallback")
	box.visible = true
	_bounds_of_effects()
	_own_body()
	_stopped_clip(player)
	check(sensor.query(arena, {"kind": "skeleton", "offset": 1}).bones[0].world == [1.0, 1.0, 0.0], "skeleton")
	check(not sensor.query(arena, {"kind": "animation", "clip": "stab"}).tracks[0].node_resolved, "missing track node")
	check(not sensor.query(arena, {"kind": "bounds", "node": ".."}).ok, "traversal")
	check(not sensor.query(arena, {"kind": "ray", "from": [0], "to": [1]}).ok, "malformed points")
	check(sensor.query(arena, {"kind": "path", "from": [1, 0, 1], "to": [-1, 0, -1]}).get("reachable", false), "path")
	check(not sensor.query(arena, {"kind": "path", "from": [1, 0, 1], "to": [10, 0, 10]}).get("reachable", true), "partial path")
	var dir := OS.get_cache_dir().path_join("forge-lab-sensors-%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(dir)
	if DisplayServer.get_name() == "headless":
		check(not (await sensor.capture(arena, {}, dir + "/test.png")).ok, "headless")
	else:
		for mode in Sensors.Views.PASSES:
			var output: String = dir.path_join(mode + ".png")
			var args := {"pass": mode}
			if mode == "collision":
				args["orbit"] = {"target": "Wall", "height": 0, "yaw": 20}
			var shot := await sensor.capture(arena, args, output)
			check(shot.ok and FileAccess.file_exists(output), mode)
			check(box.material_override == null and camera.is_current(), "restore")
			if mode in ["collision", "navigation", "skeleton"]:
				check(shot.overlay_count == 1, mode + " overlay")
			if mode == "ids":
				var image := Image.load_from_file(output)
				var key := image.get_pixel(image.get_width() >> 1, image.get_height() >> 1).to_html(false)
				var palette = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join(shot.legend)))
				check(palette.has(key), "object color " + key + " expected " + str(palette))
				DirAccess.remove_absolute(dir.path_join(shot.legend))
			DirAccess.remove_absolute(output)
		await _flash_during_capture(box, dir)
	DirAccess.remove_absolute(dir)
	print("Sensors ", "PASS" if bad == 0 else "FAIL")
	quit(1 if bad > 0 else 0)
