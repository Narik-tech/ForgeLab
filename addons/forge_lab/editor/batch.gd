extends SceneTree
## Headless adapter. Scene edits always run in a disposable process.

const Ops = preload("scene_ops.gd")
const STORE := "res://.godot/forge_lab"
const BACKUPS := STORE + "/backups"

class Diagnostics extends Logger:
	var errors: Array = []
	var warnings: Array = []

	func _log_error(_fn: String, file: String, line: int, code: String, rationale: String,
			_notify: bool, kind: int, _traces: Array[ScriptBacktrace]) -> void:
		var target := warnings if kind == ERROR_TYPE_WARNING else errors
		if target.size() < 20:
			target.append({"source": file, "line": line, "message": rationale if rationale else code})

var capture := Diagnostics.new()

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		printerr("Expected request and result paths")
		quit(2)
		return
	var input := JSON.new()
	var result := {"error": "Expected a JSON object"}
	if input.parse(FileAccess.get_file_as_string(args[0])) == OK and input.data is Dictionary:
		OS.add_logger(capture)
		result = _run(input.data)
		OS.remove_logger(capture)
		if not capture.errors.is_empty():
			result["engine_errors"] = capture.errors
			if not result.has("error"):
				result["error"] = "Engine errors during scene processing"
		if not capture.warnings.is_empty():
			result["engine_warnings"] = capture.warnings
	result["ok"] = not result.has("error")
	var out := FileAccess.open(args[1], FileAccess.WRITE)
	if not out:
		printerr("Cannot open result file")
		quit(2)
		return
	out.store_string(JSON.stringify(result))
	out.close()
	quit(0 if result.ok else 1)

func _run(req: Dictionary) -> Dictionary:
	var file = req.get("scene")
	if not file is String or not Ops.local_path(file) or not file.ends_with(".tscn") or file.begins_with("res://.godot/"):
		return {"error": "Expected a local res:// scene with .tscn extension and no symlinks"}
	if not FileAccess.file_exists(file):
		return {"error": "Scene missing: " + file}
	var commit = req.get("commit", false)
	if not commit is bool:
		return {"error": "commit must be boolean"}
	var initial := FileAccess.get_sha256(file)
	if initial.is_empty():
		return {"error": "Scene unreadable"}
	if (commit or req.has("expected_sha256")) and req.get("expected_sha256") != initial:
		return {"error": "Missing or stale expected_sha256. Preview before committing.", "sha256": initial}
	var saved: PackedScene = ResourceLoader.load(file, "PackedScene")
	if not saved or not capture.errors.is_empty():
		return {"error": "Cannot load scene"}
	var root_node := saved.instantiate(PackedScene.GEN_EDIT_STATE_MAIN)
	if not root_node:
		return {"error": "Cannot instantiate scene"}
	var result := _process_scene(req, root_node, initial, saved.get_state())
	root_node.free()
	return result

func _process_scene(req: Dictionary, root_node: Node, initial: String, state: SceneState) -> Dictionary:
	var result := Ops.apply(root_node, req.get("ops", []), [])
	if result.has("error"):
		return result
	result.merge(Ops.inspect(root_node, req))
	result.merge({"committed": false, "scene": req.scene, "sha256": initial})
	if result.has("error") or not req.get("commit", false):
		return result
	if result.changes.is_empty():
		return {"error": "Empty commit"}
	if not capture.errors.is_empty():
		return {"error": "Cannot commit after engine error"}
	var source: String = req.scene
	if not Ops.local_path(BACKUPS) or DirAccess.make_dir_recursive_absolute(BACKUPS) != OK:
		return {"error": "Cannot create local backup directory"}
	var lock := STORE.path_join(source.sha256_text() + ".lock")
	if DirAccess.make_dir_absolute(lock) != OK:
		return {"error": "Scene is locked or read-only", "lock": lock}
	var stage := source.get_base_dir().path_join(".forge-%s-%s.tscn" % [OS.get_process_id(), Time.get_ticks_usec()])
	if not Ops.local_path(stage) or FileAccess.file_exists(stage):
		DirAccess.remove_absolute(lock)
		return {"error": "Staging path unavailable"}
	var details := _stage(root_node, state, source, initial, stage, result.changes)
	if FileAccess.file_exists(stage):
		DirAccess.remove_absolute(stage)
	DirAccess.remove_absolute(lock)
	result.merge(details, true)
	return result

func _stage(root_node: Node, state: SceneState, source: String, initial: String, stage: String, changes: Array) -> Dictionary:
	var packed := PackedScene.new()
	if packed.pack(root_node) != OK or ResourceSaver.save(packed, stage) != OK:
		return {"error": "Cannot save staged scene"}
	# A temporary path does not inherit the original file's UID. Read the header
	# directly as the import cache can be empty in a fresh checkout.
	var original := FileAccess.open(source, FileAccess.READ)
	if not original:
		return {"error": "Source disappeared"}
	var header := original.get_line()
	original.close()
	var uid_pattern := RegEx.create_from_string('uid="(uid://[a-z0-9]+)"')
	var found := uid_pattern.search(header)
	if "uid=" in header and not found:
		return {"error": "Unrecognized scene UID in header"}
	if found:
		var uid := ResourceUID.text_to_id(found.get_string(1))
		if uid == ResourceUID.INVALID_ID or ResourceSaver.set_uid(stage, uid) != OK:
			return {"error": "Cannot preserve scene UID"}
		var check := FileAccess.open(stage, FileAccess.READ)
		if check == null or not found.get_string() in check.get_line():
			return {"error": "UID mismatch after save"}
		check.close()
	var verify: PackedScene = ResourceLoader.load(stage, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE)
	if not verify or not capture.errors.is_empty():
		return {"error": "Staged scene failed to load"}
	var reload_root := verify.instantiate(PackedScene.GEN_EDIT_STATE_MAIN)
	if not reload_root:
		return {"error": "Staged scene failed to instantiate"}
	var reason := _verify(root_node, reload_root, state, verify.get_state(), changes)
	reload_root.free()
	if not reason.is_empty():
		return {"error": reason}
	if not capture.errors.is_empty() or not Ops.local_path(source) or FileAccess.get_sha256(source) != initial:
		return {"error": "Scene changed or engine errors during staging"}
	var backup := BACKUPS.path_join(initial + ".tscn")
	if not Ops.local_path(backup):
		return {"error": "Unsafe backup path"}
	if not FileAccess.file_exists(backup) and DirAccess.copy_absolute(source, backup) != OK:
		return {"error": "Backup failed"}
	if FileAccess.get_sha256(backup) != initial or FileAccess.get_sha256(source) != initial:
		return {"error": "Backup mismatch or concurrent edit"}
	if DirAccess.rename_absolute(stage, source) != OK:
		return {"error": "Cannot replace original", "backup": backup}
	return {"committed": true, "previous_sha256": initial, "sha256": FileAccess.get_sha256(source), "backup": backup}

func _verify(a: Node, b: Node, before: SceneState, after: SceneState, changes: Array) -> String:
	if after.get_node_count() < before.get_node_count() or after.get_connection_count() < before.get_connection_count():
		return "Loss of scene nodes or persistent signals on save"
	var queue := [a]
	while not queue.is_empty():
		var n: Node = queue.pop_back()
		var other := b.get_node_or_null(a.get_path_to(n))
		if not other or n.get_class() != other.get_class() or n.get_child_count() != other.get_child_count():
			return "Node structure changed on reload"
		if n.get_script() and not other.get_script():
			return "Lost attached script on reload"
		queue.append_array(n.get_children())
	for change in changes:
		var x := Ops.node(a, change.path)
		var y := Ops.node(b, change.path)
		if not x or not y:
			return "Missing changed node on reload"
		if change.op == "instance" and y.scene_file_path != change.scene:
			return "Lost instance link on reload"
		if change.op == "connect" and not y.is_connected(change.signal, Callable(Ops.node(b, change.target), change.method)):
			return "Lost signal on reload"
		if change.op == "set":
			var lhs: Variant = x.get(change.property)
			var rhs: Variant = y.get(change.property)
			if x is Node3D and change.property in ["rotation", "rotation_degrees", "scale"]:
				# Only the transform is stored. The same turn can read back as other angles.
				if not x.transform.basis.is_equal_approx(y.transform.basis):
					return "Transform mismatch on reload"
			elif lhs is Resource:
				if not rhs is Resource or lhs.get_class() != rhs.get_class():
					return "Resource mismatch on reload"
			elif lhs is Vector3 or lhs is Vector2 or lhs is Color:
				if not lhs.is_equal_approx(rhs):
					return "Vector mismatch on reload"
			elif lhs is float:
				if not is_equal_approx(lhs, rhs):
					return "Float mismatch on reload"
			elif lhs != rhs:
				return "Property not persisted: " + change.property
	return ""
