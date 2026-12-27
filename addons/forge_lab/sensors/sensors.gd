extends RefCounted
## Synchronous 3D observations. Use the main physics thread with the world synchronized.
## Every returned value is JSON-native, including positions and rotations.
const Views = preload("views.gd")
const KINDS := ["ray", "camera", "path", "overlap", "bounds", "animation", "skeleton"]

func query(root: Node, args: Dictionary) -> Dictionary:
	if not is_instance_valid(root) or not root.is_inside_tree():
		return _error("Mount the scene before requesting observations.")
	var kind = args.get("kind")
	if not kind in KINDS:
		return _error("Unknown query. Choose " + ", ".join(KINDS))
	for key in ["height", "from_height", "to_height", "radius", "tolerance", "mask", "layers", "limit", "offset"]:
		if args.has(key) and not _number(args[key]):
			return _error(key + " must be a finite number.")
	var limit := clampi(int(args.get("limit", 64)), 1, 512)
	var node := _node(root, args.get("node", "."))
	if node == null:
		return _error("Expected a node path relative to the scene.")
	var world := root.get_viewport().find_world_3d()
	match kind:
		"animation":
			return _animation(root, node, limit, args)
		"skeleton":
			return _skeleton(root, node, limit, args)
		"bounds":
			return _bounds(root, node, limit, args)
		"overlap":
			var center = point(root, args.get("at"), args.get("height", 0))
			if center == null or args.get("radius", 1.0) <= 0:
				return _error("Use at and a positive radius.")
			var probe := PhysicsShapeQueryParameters3D.new()
			var sphere := SphereShape3D.new()
			sphere.radius = args.get("radius", 1.0)
			probe.shape = sphere
			probe.transform = Transform3D(Basis.IDENTITY, center)
			probe.collision_mask = int(args.get("mask", 0xffffffff))
			probe.collide_with_areas = bool(args.get("areas", true))
			var hits := world.direct_space_state.intersect_shape(probe, limit + 1)
			var out := []
			for hit in hits.slice(0, limit):
				out.append({"collider": _path(root, hit.collider), "shape": hit.shape})
			return {"ok": true, "hits": out, "truncated": hits.size() > limit}
	var camera := root.get_viewport().get_camera_3d()
	var start
	var end
	var ignore: Array[RID] = []
	if kind == "camera":
		if camera == null:
			return _error("No current 3D camera.")
		start = camera.get_camera_transform().origin
		end = point(root, args.get("target"), args.get("height", 1.0))
		_exclude(root, args.get("target"), ignore)
	else:
		var h := float(args.get("height", 0 if kind == "path" else 1))
		start = point(root, args.get("from"), args.get("from_height", h))
		end = point(root, args.get("to"), args.get("to_height", h))
		if kind == "ray":
			_exclude(root, args.get("from"), ignore)
			_exclude(root, args.get("to"), ignore)
	if start == null or end == null:
		return _error("Use a relative Node3D path or [x,y,z] for each endpoint.")
	if kind == "path":
		return _pathfind(world, start, end, limit, args)
	if start.is_equal_approx(end):
		return _error("Ray endpoints must differ.")
	var mask := int(args.get("mask", 0xffffffff))
	var ray := PhysicsRayQueryParameters3D.create(start, end, mask, ignore)
	ray.collide_with_areas = bool(args.get("areas", false))
	ray.hit_from_inside = true
	var hit := world.direct_space_state.intersect_ray(ray)
	var result := {"ok": true, "from": vec(start), "to": vec(end),
		"distance": start.distance_to(end), "blocked": not hit.is_empty()}
	if not hit.is_empty():
		result["hit"] = {"point": vec(hit.position), "normal": vec(hit.normal),
			"collider": _path(root, hit.collider), "distance": start.distance_to(hit.position)}
	if kind == "camera":
		result["in_frustum"] = camera.is_position_in_frustum(end)
		result["clear_view"] = result.in_frustum and not result.blocked
		if not camera.is_position_behind(end):
			var pixel := camera.unproject_position(end)
			result["pixel"] = [pixel.x, pixel.y]
	return result

func capture(root: Node, args: Dictionary, output_absolute_png: String) -> Dictionary:
	return await Views.new().capture(self, root, args, output_absolute_png)

func _number(value) -> bool:
	return (value is float or value is int) and is_finite(float(value))

func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}

func _node(root: Node, path) -> Node:
	if not path is String or path.is_empty() or path.begins_with("/") or ":" in path or ".." in path.split("/"):
		return null
	return root.get_node_or_null(NodePath(path))

func _path(root: Node, obj) -> String:
	return str(root.get_path_to(obj)) if obj is Node else "<server>"

func point(root: Node, value, height: float):
	if value is Array and value.size() == 3 and value.all(_number):
		return Vector3(value[0], value[1], value[2])
	var node := _node(root, value) as Node3D
	return node.global_position + Vector3.UP * height if node != null else null

func vec(v: Vector3) -> Array:
	return [v.x, v.y, v.z]

func _nodes(base: Node, type: String) -> Array[Node]:
	var list := base.find_children("*", type, true, false)
	if base.is_class(type):
		list.push_front(base)
	return list

func _exclude(root: Node, path, ignore: Array[RID]) -> void:
	var node := _node(root, path)
	if not node:
		return
	for obj in _nodes(node, "CollisionObject3D"):
		ignore.append(obj.get_rid())
	# A head or a hand is inside the body it belongs to. Static bodies stay, as a
	# marker placed under the level must not make its walls transparent.
	while node != root:
		node = node.get_parent()
		if node is CollisionObject3D and not node is StaticBody3D:
			ignore.append(node.get_rid())
			if node is PhysicsBody3D:
				return

func _pathfind(world: World3D, start: Vector3, end: Vector3, limit: int, args: Dictionary) -> Dictionary:
	var nav := world.navigation_map
	if not nav.is_valid() or NavigationServer3D.map_get_regions(nav).is_empty():
		return _error("No navigation regions on the default World3D map.")
	if NavigationServer3D.map_get_iteration_id(nav) == 0:
		return _error("Navigation has not synchronized yet. Advance physics and retry.")
	var tolerance := float(args.get("tolerance", 0.5))
	if tolerance < 0:
		return _error("Tolerance cannot be negative.")
	var route := NavigationServer3D.map_get_path(nav, start, end, true, int(args.get("layers", 1)))
	var length := 0.0
	var points := []
	for i in route.size():
		if i > 0:
			length += route[i].distance_to(route[i-1])
		if i < limit:
			points.append(vec(route[i]))
	var result := {"ok": true, "reachable": false, "points": points,
		"length": length, "truncated": route.size() > limit}
	if not route.is_empty():
		result["start_gap"] = start.distance_to(route[0])
		result["end_gap"] = end.distance_to(route[-1])
		result.reachable = result.start_gap <= tolerance and result.end_gap <= tolerance
	return result

func _bounds(root: Node, node: Node, limit: int, args: Dictionary) -> Dictionary:
	var bounds := AABB()
	var rows := []
	var total := 0
	var source := "geometry"
	var unmeasured := []
	for item in _nodes(node, "VisualInstance3D"):
		if not item.is_visible_in_tree():
			continue
		if not item is GeometryInstance3D:
			continue
		var local: AABB = item.get_aabb()
		if local.size.is_zero_approx() and item is MultiMeshInstance3D:
			var batch: MultiMesh = item.multimesh
			if batch and batch.mesh and batch.instance_count > 0 and batch.visible_instance_count != 0:
				# The dummy renderer keeps no instance transforms.
				local = batch.custom_aabb
				if local.size.is_zero_approx():
					unmeasured.append(_path(root, item))
		# An effect with nothing to draw must not pull the bounds to its origin.
		if local.size.is_zero_approx():
			continue
		var box: AABB = item.global_transform * local
		bounds = box if total == 0 else bounds.merge(box)
		total += 1
		if args.get("detail", false) and rows.size() < limit:
			rows.append({"node": _path(root, item), "center": vec(box.get_center()), "size": vec(box.size)})
	if total == 0:
		source = "collision"
		for shape: CollisionShape3D in _nodes(node, "CollisionShape3D"):
			if shape.disabled or not shape.shape:
				continue
			var mesh := shape.shape.get_debug_mesh()
			if not mesh:
				continue
			var box := shape.global_transform * mesh.get_aabb()
			bounds = box if total == 0 else bounds.merge(box)
			total += 1
			if args.get("detail", false) and rows.size() < limit:
				rows.append({"node": _path(root, shape), "center": vec(box.get_center()), "size": vec(box.size)})
	if total == 0:
		if not unmeasured.is_empty():
			return _error("This renderer cannot measure MultiMesh geometry. Use a rendered session.")
		return _error("No visible geometry or enabled collision shape in subtree.")
	var result := {"ok": true, "center": vec(bounds.get_center()), "size": vec(bounds.size),
		"count": total, "geometry": rows, "source": source}
	if not unmeasured.is_empty():
		result["unmeasured_count"] = unmeasured.size()
		result["unmeasured"] = unmeasured.slice(0, limit)
	return result

func _skeleton(root: Node, node: Node, limit: int, args: Dictionary) -> Dictionary:
	var bones := []
	var total := 0
	var offset := maxi(0, int(args.get("offset", 0)))
	for rig: Skeleton3D in _nodes(node, "Skeleton3D"):
		for i in rig.get_bone_count():
			total += 1
			if total <= offset or bones.size() >= limit:
				continue
			var pose: Transform3D = rig.global_transform * rig.get_bone_global_pose(i)
			var q := pose.basis.get_rotation_quaternion()
			bones.append({"rig": _path(root, rig), "name": str(rig.get_bone_name(i)),
				"index": i, "parent": rig.get_bone_parent(i), "world": vec(pose.origin),
				"rotation_xyzw": [q.x, q.y, q.z, q.w]})
	return {"ok": true, "count": total, "bones": bones, "truncated": total > offset + limit}

func _animation(root: Node, node: Node, limit: int, args: Dictionary) -> Dictionary:
	var mixers := []
	var tracks := []
	var total := 0
	var offset := maxi(0, int(args.get("offset", 0)))
	var clips_found := 0
	for mixer: AnimationMixer in _nodes(node, "AnimationMixer"):
		var path := _path(root, mixer)
		var clips := mixer.get_animation_list()
		var row := {"node": path, "type": mixer.get_class(), "active": mixer.active,
			"count": clips.size(), "clips": Array(clips.slice(0, limit)),
			"root_delta": vec(mixer.get_root_motion_position())}
		if mixer is AnimationPlayer:
			row["playing"] = mixer.is_playing()
			row["current"] = str(mixer.current_animation)
			# After stop() a clip is still assigned, but it has no position to read.
			if mixer.is_animation_active():
				row["time"] = mixer.current_animation_position
				row["duration"] = mixer.current_animation_length
				row["speed"] = mixer.get_playing_speed()
		if mixer is AnimationTree:
			var states := {}
			for prop in mixer.get_property_list():
				if str(prop.name).ends_with("/playback"):
					var playback = mixer.get(prop.name)
					if playback is AnimationNodeStateMachinePlayback:
						states[str(prop.name)] = str(playback.get_current_node())
			row["states"] = states
		if mixers.size() < limit:
			mixers.append(row)
		if not args.has("clip") or not str(args.clip) in clips:
			continue
		clips_found += 1
		var clip := mixer.get_animation(str(args.clip))
		var base := mixer.get_node_or_null(mixer.root_node)
		for i in clip.get_track_count():
			total += 1
			if total <= offset or tracks.size() >= limit:
				continue
			var dest := clip.track_get_path(i)
			var names := dest.get_concatenated_names()
			var target := base
			if base and not names.is_empty():
				target = base.get_node_or_null(NodePath(names))
			tracks.append({"mixer": path, "index": i, "path": str(dest), "type": clip.track_get_type(i),
				"keys": clip.track_get_key_count(i), "enabled": clip.track_is_enabled(i),
				"node_resolved": target != null, "duration": clip.length})
	if args.has("clip") and clips_found == 0:
		return _error("Clip not found in this subtree.")
	return {"ok": true, "mixers": mixers, "tracks": tracks, "track_count": total,
		"truncated": total > offset + limit}
