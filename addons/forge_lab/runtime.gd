## Disposable automation main loop. Only launched by CLI in a tools build.
## No autoload, listener, console evaluation, or export-time hooks required.
extends SceneTree

const Sensors = preload("res://addons/forge_lab/sensors/sensors.gd")
const MAX_SLOTS := 32
var sensors = Sensors.new()
var mailbox: String
var game: Node
var tick := 0
var mode := ""
var slots := {}
var history: Array = []
var held := {}
var watches := {}
var allowed_actions: Array = []
var scene_path := ""

func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if not OS.has_feature("editor") or args.size() != 1 or not FileAccess.file_exists(args[0].path_join("session")):
		printerr("Forge Lab requires a session created by its CLI.")
		quit(2)
		return
	mailbox = args[0]
	paused = true
	_serve.call_deferred()

func _send(data: Dictionary) -> void:
	var tmp := mailbox.path_join("pending")
	var file := FileAccess.open(tmp, FileAccess.WRITE)
	file.store_string(JSON.stringify(data, "", true, true))
	file.close()
	DirAccess.rename_absolute(tmp, mailbox.path_join("reply"))

func _serve() -> void:
	_send({"ok": true, "protocol": 1, "engine": Engine.get_version_info().string,
		"physics_hz": Engine.physics_ticks_per_second, "user_dir": OS.get_user_data_dir()})
	var request := mailbox.path_join("request")
	var last := Time.get_ticks_msec()
	while true:
		if not FileAccess.file_exists(request):
			if Time.get_ticks_msec()-last > 900000 or not FileAccess.file_exists(mailbox.path_join("session")):
				quit()
				return
			OS.delay_msec(5)
			await process_frame
			continue
		var data = JSON.parse_string(FileAccess.get_file_as_string(request))
		DirAccess.remove_absolute(request)
		if data is not Dictionary:
			_send(_error("Expected an object."))
			continue
		if data.get("op") == "close":
			_send({"ok":true})
			quit()
			return
		var answer = await _dispatch(data)
		_send(answer if answer is Dictionary else _error("No result. Check the Godot log."))
		last = Time.get_ticks_msec()

func _error(message: String) -> Dictionary:
	return {"ok": false, "error":message, "tick":tick}

func _dispatch(d: Dictionary) -> Dictionary:
	var op: String = d.get("op", "")
	if op == "open":
		return await _open_scene(d)
	if not is_instance_valid(game):
		return _error("Open a scene first.")
	match op:
		"state": return {"ok":true, "tick":tick, "state":_state()}
		"tree": return _inspect(d)
		"step": return await _step(d)
		"save", "load": return _checkpoint(op, d.get("name", "default"))
		"query":
			await physics_frame
			return sensors.query(game, d)
		"capture":
			if DisplayServer.get_name() == "headless":
				return _error("Reopen with render=true to capture frames.")
			var path := mailbox.path_join("frame.png")
			var result: Dictionary = await sensors.capture(game, d, path)
			result.tick = tick
			return result
		"events":
			var matches: Array = []
			for ev in history:
				if ev.tick >= int(d.get("since", 0)) and (not d.has("kind") or ev.kind == d.kind):
					matches.append(ev)
			return {"ok":true, "events":matches.slice(-clampi(int(d.get("limit",50)),1,1000)), "total":matches.size()}
	return _error("Unknown operation: "+op)

func _open_scene(d: Dictionary) -> Dictionary:
	var path: String = d.get("scene", ProjectSettings.get_setting("application/run/main_scene",""))
	if path.begins_with("uid://"):
		path = ResourceUID.get_id_path(ResourceUID.text_to_id(path))
	if not path.begins_with("res://") or ".." in path or path.get_extension() not in ["tscn","scn"] or not ResourceLoader.exists(path):
		return _error("Expected an existing res:// scene.")
	var packed = load(path)
	if packed is not PackedScene:
		return _error("Could not load scene.")
	_apply({})
	if is_instance_valid(game):
		current_scene = null
		game.free()
	tick = 0
	history.clear()
	slots.clear()
	scene_path = path
	game = packed.instantiate()
	root.add_child(game)
	current_scene = game
	mode = "adapter" if game.has_method("lab_step") and not d.get("native",false) else "native"
	if game.has_method("lab_reset") and mode == "adapter":
		game.call("lab_reset",d.get("options",{}))
	watches.clear()
	allowed_actions = []
	if mode == "adapter" and game.has_method("lab_actions"):
		allowed_actions = Array(game.call("lab_actions"))
	var watch = d.get("watch", {})
	if watch is not Dictionary:
		return _error("watch must map labels to Node:property strings.")
	for label in watch:
		if watch[label] is not String or not label.is_valid_identifier():
			return _error("Watch names must be identifiers and values must be strings.")
		var parts: PackedStringArray = watch[label].split(":")
		if parts.size() != 2 or parts[0].begins_with("/") or ".." in parts[0]:
			return _error("Use scene-relative Node:property watch paths.")
		var target := game.get_node_or_null(parts[0])
		if not target or not parts[1] in target:
			return _error("Cannot watch " + watch[label])
		watches[label] = parts
	# Let newly added bodies enter the physics space before the first query.
	await physics_frame
	await process_frame
	return {"ok":true,"mode":mode,"scene":path,"tick":tick,"state":_state(),
		"branching":_supports_save(), "actions":allowed_actions if mode == "adapter" else Array(InputMap.get_actions()).filter(func(a): return not a.begins_with("ui_")),
		"physics_hz":Engine.physics_ticks_per_second}

func _supports_save() -> bool:
	return mode == "adapter" and game.has_method("lab_save") and game.has_method("lab_load")

func _checkpoint(op: String, label: String) -> Dictionary:
	if not _supports_save():
		return _error("Checkpoints require lab_save and lab_load in adapter mode.")
	if op == "save":
		if slots.size() >= MAX_SLOTS and not slots.has(label):
			return _error("Checkpoint limit reached.")
		slots[label] = {"data":game.call("lab_save").duplicate(true), "tick":tick,
			"events": history.duplicate(true)}
	else:
		if not slots.has(label):
			return _error("Unknown checkpoint.")
		var slot: Dictionary = slots[label]
		tick = slot.tick
		history = slot.events.duplicate(true)
		game.call("lab_load",slot.data.duplicate(true))
	return {"ok":true,"name":label,"tick":tick,"state":_state()}

func _state() -> Dictionary:
	var result := {"tick":tick, "nodes":get_node_count(), "scene":scene_path}
	if game.has_method("lab_state"):
		result = game.call("lab_state").duplicate(true)
	if not watches.is_empty():
		result.watch = {}
		for label in watches:
			var parts: PackedStringArray = watches[label]
			var target := game.get_node_or_null(parts[0])
			result.watch[label] = _plain(target.get(parts[1])) if target and parts[1] in target else null
	return result

func _apply(actions: Dictionary) -> void:
	for key in held:
		if not actions.has(key):
			Input.action_release(key)
	for key in actions:
		if held.get(key) != actions[key]:
			Input.action_press(key, float(actions[key]))
	held = actions.duplicate()

func _step(d: Dictionary) -> Dictionary:
	var count := int(d.get("ticks",1))
	if count < 1 or count > 100000:
		return _error("ticks must be in 1..100000.")
	var schedule := {}
	var stop := {}
	var active := {}
	var samples: Array = []
	var events: Array = []
	var timings: Array = []
	var interval := int(d.get("sample",0))
	var first := tick
	for e in d.get("inputs",[]):
		var at := int(e.tick)
		var end := at + int(e.get("duration",1))
		var key: String = e.action
		if not allowed_actions.is_empty() and key not in allowed_actions:
			return _error("Unknown adapter action: "+key)
		if mode == "native" and not InputMap.has_action(key):
			return _error("Missing InputMap action: "+key)
		if not schedule.has(at):
			schedule[at] = []
		schedule[at].append([key, float(e.get("strength",1)), end])
	var started := Time.get_ticks_usec()
	if mode == "native":
		# Stage action edges between idle and physics. Inside physics_frame,
		# Input marks just_pressed for the following tick.
		await create_timer(0.0, true, false, true).timeout
	for i in count:
		tick += 1
		for key in stop.keys():
			if stop[key] <= tick:
				active.erase(key)
				stop.erase(key)
		for action in schedule.get(tick,[]):
			active[action[0]] = action[1]
			stop[action[0]] = action[2]
		var before := Time.get_ticks_usec()
		var emitted = []
		if mode == "adapter":
			emitted = game.call("lab_step",active.duplicate())
			if d.get("render_each",false):
				await process_frame
		else:
			_apply(active)
			await physics_frame
			if i == 0:
				paused = false
			await create_timer(0.0, true, false, true).timeout
			if not is_instance_valid(game):
				paused = true
				_apply({})
				return _error("Scene exited during step.")
			if game.has_method("lab_events"):
				emitted = game.call("lab_events")
		timings.append(Time.get_ticks_usec()-before)
		if emitted is not Array:
			paused = true
			return _error("Adapter must return an array of events.")
		for ev in emitted:
			if ev is not Dictionary or not ev.has("kind"):
				paused = true
				return _error("Expected events with kind.")
			ev = ev.duplicate(true)
			ev.tick = tick
			events.append(ev)
			history.append(ev)
		if interval > 0 and ((tick-first)%interval == 0 or i+1 == count):
			samples.append({"tick":tick,"state":_state()})
		if d.get("until","") != "" and _state().get("outcome") == d.until:
			break
	paused = true
	if history.size() > 10000:
		history = history.slice(-10000)
	var elapsed := Time.get_ticks_usec()-started
	timings.sort()
	return {"ok":true, "start":first,"tick":tick,"state":_state(),"events":events,"samples":samples,
		"profile":{"elapsed_us":elapsed, "step_p50_us":timings[timings.size()/2],
			"step_p95_us":timings[int(timings.size()*0.95)],"step_max_us":timings.back(),
			"nodes":get_node_count(),"objects":Performance.get_monitor(Performance.OBJECT_COUNT),
			"static_bytes":OS.get_static_memory_usage(),
			"draw_calls":Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
			"primitives":Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME)}}

func _plain(v: Variant) -> Variant:
	match typeof(v):
		TYPE_VECTOR2, TYPE_VECTOR2I: return [v.x,v.y]
		TYPE_VECTOR3, TYPE_VECTOR3I: return [v.x,v.y,v.z]
		TYPE_COLOR: return [v.r,v.g,v.b,v.a]
		TYPE_OBJECT: return v.resource_path if v is Resource else str(v)
		TYPE_STRING, TYPE_INT, TYPE_BOOL, TYPE_FLOAT, TYPE_NIL: return v
	return str(v).left(500)

func _inspect(d: Dictionary) -> Dictionary:
	var path: String = d.get("path",".")
	if path.begins_with("/") or ".." in path:
		return _error("Path must be relative to the scene root.")
	var start := game.get_node_or_null(path)
	if not start:
		return _error("Node not found: "+path)
	var rows := []
	var queue := [[start,0]]
	var limit := clampi(int(d.get("limit",80)),1,1000)
	while not queue.is_empty() and rows.size() < limit:
		var pair = queue.pop_front()
		var node: Node = pair[0]
		if pair[1] < int(d.get("depth",3)):
			for child in node.get_children():
				queue.append([child,pair[1]+1])
		if d.has("type") and not node.is_class(d.type):
			continue
		var row := {"path":str(game.get_path_to(node)), "type":node.get_class(),"children":node.get_child_count()}
		if node.get_script():
			row.script = node.get_script().resource_path
		if node is Node3D:
			row.global_position = _plain(node.global_position)
		if d.has("fields"):
			row.values = {}
			for field in d.fields:
				row.values[field] = _plain(node.get(field)) if field in node else null
		rows.append(row)
	return {"ok":true,"tick":tick,"nodes":rows,"truncated":not queue.is_empty()}
