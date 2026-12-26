@tool
extends RefCounted
## Single source of truth for the editor panel and CLI. No command payload is
## interpreted as GDScript, a method invocation or a serialized Object.

const NODE_TYPES := [
	"Node", "Node3D", "Marker3D", "Camera3D", "SpringArm3D", "RayCast3D",
	"MeshInstance3D", "CSGBox3D", "CSGCylinder3D", "CSGSphere3D", "Path3D",
	"DirectionalLight3D", "OmniLight3D", "SpotLight3D", "Label3D", "AudioStreamPlayer3D",
	"StaticBody3D", "RigidBody3D", "CharacterBody3D", "Area3D", "CollisionShape3D",
	"ShapeCast3D", "NavigationAgent3D", "NavigationRegion3D", "AnimationPlayer",
	"AnimationTree", "Timer", "CanvasLayer", "Control", "Label", "Button", "ColorRect",
	"MarginContainer", "VBoxContainer", "HBoxContainer", "PanelContainer", "TextureRect"
]
const RESOURCE_TYPES := [
	"BoxMesh", "CapsuleMesh", "PlaneMesh", "SphereMesh", "CylinderMesh", "QuadMesh",
	"BoxShape3D", "SphereShape3D", "CapsuleShape3D", "CylinderShape3D", "StandardMaterial3D"
]
const BLOCKED := ["owner", "script", "name", "scene_file_path", "unique_name_in_owner",
	"editor_description", "resource_path", "resource_scene_unique_id", "resource_name"]
const EXTRA := ["position", "rotation", "rotation_degrees", "scale", "size"]

static func local_path(path: String) -> bool:
	if not path.begins_with("res://") or "\\" in path or ":" in path.substr(6):
		return false
	var dir := DirAccess.open("res://")
	var cursor := "res://"
	for part in path.substr(6).split("/"):
		if part in ["", ".", ".."]:
			return false
		cursor = cursor.path_join(part)
		if dir.is_link(cursor):
			return false
	return true

static func _number(v: Variant) -> bool:
	return (v is int or v is float) and is_finite(float(v))

static func _path_ok(v: Variant) -> bool:
	if not v is String or v.is_empty() or v.begins_with("/") or ":" in v or "%" in v:
		return false
	return v == "." or not v.split("/").has("..")

static func node(root: Node, path: Variant) -> Node:
	if not _path_ok(path):
		return null
	return root.get_node_or_null(NodePath(path))

static func _owned(root: Node, n: Node) -> bool:
	return n == root or n.owner == root

static func _field(obj: Object, key: String) -> Dictionary:
	for p in obj.get_property_list():
		if p.name == key and not (p.usage & (PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP | PROPERTY_USAGE_CATEGORY)):
			return p
	return {}

static func encode(v: Variant) -> Variant:
	if v == null:
		return null
	match typeof(v):
		TYPE_VECTOR2, TYPE_VECTOR2I: return [v.x, v.y]
		TYPE_VECTOR3, TYPE_VECTOR3I: return [v.x, v.y, v.z]
		TYPE_VECTOR4, TYPE_VECTOR4I: return [v.x, v.y, v.z, v.w]
		TYPE_COLOR: return [v.r, v.g, v.b, v.a]
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING: return v
		TYPE_STRING_NAME, TYPE_NODE_PATH: return str(v)
		TYPE_OBJECT:
			if v is Resource:
				return {"type": v.get_class(), "resource": v.resource_path}
			return "<object>"
		_: return str(v).left(256)

static func _describe(v: Variant, requested: Variant) -> Variant:
	var result: Variant = encode(v)
	if v is Resource and requested is Dictionary and requested.has("props"):
		result["props"] = {}
		for key in requested.props:
			if not _field(v, key).is_empty():
				result.props[key] = encode(v.get(key))
	return result

static func _typed(obj: Object, key: String, value: Variant, nested := false) -> Dictionary:
	var p := _field(obj, key)
	if p.is_empty() or key in BLOCKED or (p.usage & PROPERTY_USAGE_READ_ONLY):
		return {"error": "Unknown or protected property: " + key}
	if not (p.usage & PROPERTY_USAGE_STORAGE) and key not in EXTRA:
		return {"error": "Not a stored property: " + key}
	if p.type == TYPE_OBJECT and not nested and value is Dictionary:
		var t = value.get("type")
		var props = value.get("props", {})
		if not t is String or t not in RESOURCE_TYPES or not props is Dictionary:
			return {"error": "Expected an allowed primitive resource."}
		var matches := false
		for allowed in str(p.class_name).split(",", false):
			if ClassDB.is_parent_class(t, allowed):
				matches = true
				break
		if not matches:
			return {"error": "Resource type does not match " + key}
		var res: Resource = ClassDB.instantiate(t)
		for name in props:
			var converted := _typed(res, name, props[name], true)
			if converted.has("error"):
				return converted
			res.set(name, converted.value)
		return {"value": res}
	if p.type == TYPE_BOOL and value is bool:
		return {"value": value}
	if p.type == TYPE_INT and _number(value) and absf(value) <= 9007199254740991.0 and value == floorf(value):
		return {"value": int(value)}
	if p.type == TYPE_FLOAT and _number(value):
		return {"value": float(value)}
	if value is String:
		match p.type:
			TYPE_STRING: return {"value": value}
			TYPE_STRING_NAME: return {"value": StringName(value)}
			TYPE_NODE_PATH: return {"value": NodePath(value)}
	if value is Array:
		for n in value:
			if not _number(n) or absf(n) > 1.0e30:
				return {"error": "Bad component in " + key}
		if value.size() == 2 and p.type == TYPE_VECTOR2:
			return {"value": Vector2(value[0], value[1])}
		if value.size() == 3 and p.type == TYPE_VECTOR3:
			return {"value": Vector3(value[0], value[1], value[2])}
		if value.size() == 4 and p.type == TYPE_COLOR:
			return {"value": Color(value[0], value[1], value[2], value[3])}
	return {"error": "Expected %s for %s" % [type_string(p.type), key]}

static func _target(root: Node, path: Variant) -> Dictionary:
	var n := node(root, path)
	if n == null:
		return {"error": "Missing or invalid relative node path: " + str(path)}
	if not _owned(root, n):
		return {"error": "Edit the source of this instance instead: " + str(path)}
	return {"node": n}

static func _depends_on(file: String, scene: String, seen: Dictionary) -> bool:
	if file == scene:
		return true
	if file in seen:
		return false
	seen[file] = true
	for dep in ResourceLoader.get_dependencies(file):
		var parts := dep.split("::")
		var next := parts[parts.size() - 1]
		if parts[0].begins_with("uid://"):
			var uid := ResourceUID.text_to_id(parts[0])
			if ResourceUID.has_id(uid):
				next = ResourceUID.get_id_path(uid)
		if next.ends_with(".tscn") and _depends_on(next, scene, seen):
			return true
	return false

static func _apply_one(root: Node, op: Dictionary, plan: Array, editor: bool) -> Dictionary:
	var kind = op.get("op")
	var path = op.get("path")
	if kind == "set":
		var target := _target(root, path)
		if target.has("error"):
			return target
		var n: Node = target.node
		var key = op.get("property")
		if not key is String or not op.has("value"):
			return {"error": "set requires property and value"}
		var result := _typed(n, key, op.value)
		if result.has("error"):
			return result
		var previous: Variant = n.get(key)
		if editor:
			for step in plan:
				if step.node == n and step.key == key:
					return {"error": "Duplicate field in editor transaction: " + key}
			plan.append({"node": n, "key": key, "old": previous, "new": result.value})
		else:
			n.set(key, result.value)
		var after: Variant = result.value if editor else n.get(key)
		return {"op": "set", "path": path, "property": key, "before": _describe(previous, op.value), "after": _describe(after, op.value)}
	if editor:
		return {"error": "The live editor accepts only set operations. Use the CLI for structural changes."}
	if kind in ["add", "instance"]:
		var parent := _target(root, op.get("parent", "."))
		if parent.has("error"):
			return parent
		var t = op.get("type")
		var child_name = op.get("name")
		if kind == "add" and (not t is String or t not in NODE_TYPES):
			return {"error": "Unsupported node type: " + str(t)}
		if not child_name is String or child_name.strip_edges().is_empty() or child_name.validate_node_name() != child_name or child_name != child_name.strip_edges():
			return {"error": "Invalid node name"}
		if parent.node.get_node_or_null(NodePath(child_name)) != null:
			return {"error": "Duplicate child: " + child_name}
		var added: Node
		if kind == "add":
			added = ClassDB.instantiate(t)
		else:
			var file = op.get("scene")
			if not file is String or not file.ends_with(".tscn") or not local_path(file) or file.begins_with("res://.godot/"):
				return {"error": "Instance requires a local res:// .tscn file"}
			if not FileAccess.file_exists(file) or _depends_on(file, root.scene_file_path, {}):
				return {"error": "Missing instance or cyclic dependency"}
			var part: PackedScene = ResourceLoader.load(file, "PackedScene")
			if part == null or not part.can_instantiate():
				return {"error": "Unable to load instance"}
			added = part.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
			if added == null:
				return {"error": "Unable to instantiate"}
			t = added.get_class()
		added.name = child_name
		parent.node.add_child(added)
		added.owner = root
		var summary := {"op": kind, "path": str(root.get_path_to(added)), "type": t}
		if kind == "instance":
			summary["scene"] = op.scene
		return summary
	if kind == "connect":
		var source := _target(root, path)
		var target := _target(root, op.get("target"))
		if source.has("error"):
			return source
		if target.has("error"):
			return target
		var sig = op.get("signal")
		var method = op.get("method")
		if not sig is String or not source.node.has_signal(sig) or not method is String or not target.node.has_method(method):
			return {"error": "Unknown signal or target method"}
		var callback := Callable(target.node, method)
		if source.node.is_connected(sig, callback) or source.node.connect(sig, callback, Object.CONNECT_PERSIST) != OK:
			return {"error": "Duplicate or invalid connection"}
		return op.duplicate()
	return {"error": "Unsupported operation: " + str(kind)}

static func apply(root: Node, ops: Variant, plan: Array, editor := false) -> Dictionary:
	if not ops is Array or ops.size() > 256:
		return {"error": "ops must be an array of up to 256 operations"}
	var changes: Array = []
	for op in ops:
		if not op is Dictionary:
			return {"error": "Every operation must be an object"}
		var change := _apply_one(root, op, plan, editor)
		if change.has("error"):
			change["op_index"] = changes.size()
			return change
		changes.append(change)
	return {"changes": changes}

static func _diagnose(root: Node, n: Node, diagnostics: Array) -> void:
	var path := str(root.get_path_to(n))
	var notes: Array = []
	if n is CollisionShape3D:
		if n.shape == null:
			notes.append("Empty collision shape")
		if not n.get_parent() is CollisionObject3D:
			notes.append("Collision shape has no collision object parent")
	if n is MeshInstance3D and n.mesh == null:
		notes.append("Empty mesh")
	if n is CollisionObject3D and n.get_shape_owners().is_empty():
		notes.append("No collision shapes in authored scene")
	if n is Node3D and absf(n.transform.basis.determinant()) < 0.0000001:
		notes.append("Singular transform")
	for p in n.get_property_list():
		if p.type == TYPE_NODE_PATH and p.usage & PROPERTY_USAGE_STORAGE:
			var ref: NodePath = n.get(p.name)
			if not ref.is_empty() and not ref.is_absolute() and n.get_node_or_null(ref) == null:
				notes.append("Unresolved %s: %s" % [p.name, ref])
	if n is AnimationPlayer:
		var base := n.get_node_or_null(n.root_node)
		if base:
			for key in n.get_animation_list():
				var animation: Animation = n.get_animation(key)
				for i in animation.get_track_count():
					var ref := animation.track_get_path(i)
					if not ref.is_absolute() and base.get_node_or_null(ref) == null:
						notes.append("Unresolved %s track %d: %s" % [key, i, ref])
	for note in notes:
		diagnostics.append({"path": path, "warning": note})

static func _schema(n: Node) -> Dictionary:
	var props := {}
	for p in n.get_property_list():
		if p.name in BLOCKED or p.usage & PROPERTY_USAGE_READ_ONLY:
			continue
		if not (p.usage & PROPERTY_USAGE_STORAGE) and not (p.name in EXTRA):
			continue
		if p.type not in [TYPE_FLOAT, TYPE_INT, TYPE_BOOL, TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH, TYPE_VECTOR2, TYPE_VECTOR3, TYPE_COLOR, TYPE_OBJECT]:
			continue
		if p.type == TYPE_OBJECT:
			props[p.name] = str(p.class_name)
		else:
			props[p.name] = type_string(p.type)
	var signals: Array = []
	var links: Array = []
	for entry in n.get_signal_list():
		signals.append(entry.name)
		for link in n.get_signal_connection_list(entry.name):
			if link.flags & Object.CONNECT_PERSIST:
				var callback: Callable = link.callable
				if callback.get_object() is Node:
					links.append({"signal": entry.name, "target_relative": str(n.get_path_to(callback.get_object())), "method": callback.get_method()})
	return {"fields": props, "signals": signals, "connections": links}

static func inspect(root: Node, request: Dictionary) -> Dictionary:
	var start := node(root, request.get("scope", "."))
	if start == null:
		return {"error": "Scope not found"}
	var depth = request.get("depth", 4)
	var limit = request.get("limit", 150)
	var fields = request.get("fields", [])
	if not _number(depth) or not _number(limit) or not fields is Array or fields.size() > 40:
		return {"error": "Use numeric depth, limit and up to 40 fields"}
	for key in fields:
		if not key is String or key in BLOCKED:
			return {"error": "Invalid or protected field"}
	depth = clampi(int(depth), 0, 64)
	limit = clampi(int(limit), 1, 1000)
	var schema = request.get("schema", false)
	if not schema is bool:
		return {"error":"schema must be boolean"}
	var queue := [[start, 0]]
	var nodes: Array = []
	var diagnostics: Array = []
	var truncated := false
	while not queue.is_empty() and nodes.size() < limit:
		var item: Array = queue.pop_front()
		var n: Node = item[0]
		var info := {"path": str(root.get_path_to(n)), "type": n.get_class(), "owned": _owned(root, n)}
		if n == start and schema:
			info["schema"] = _schema(n)
		if n.get_script():
			info["script"] = n.get_script().resource_path
		if n.scene_file_path:
			info["scene"] = n.scene_file_path
		if not fields.is_empty():
			info["fields"] = {}
			for key in fields:
				if not _field(n, key).is_empty():
					info.fields[key] = encode(n.get(key))
		nodes.append(info)
		_diagnose(root, n, diagnostics)
		if item[1] < depth:
			for child in n.get_children():
				queue.append([child, item[1] + 1])
		elif n.get_child_count() > 0:
			truncated = true
	return {"nodes": nodes, "diagnostics": diagnostics, "truncated": truncated or not queue.is_empty()}
