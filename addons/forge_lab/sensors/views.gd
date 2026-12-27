extends RefCounted
## Every diagnostic view shares the live World3D, with a separate viewport and camera.
## All temporary overrides are removed before filesystem I/O.
const PASSES := ["color", "collision", "navigation", "skeleton", "depth", "ids", "unshaded", "overdraw"]

func capture(tools, root: Node, args: Dictionary, file: String) -> Dictionary:
	if DisplayServer.get_name() == "headless" or RenderingServer.get_current_rendering_driver_name() == "dummy":
		return {"ok": false, "error": "Captures require a rendered session. Headless Godot uses a dummy renderer."}
	var mode := str(args.get("pass", "color"))
	if mode not in PASSES:
		return {"ok": false, "error": "Unknown pass. Choose " + ", ".join(PASSES)}
	if not root or not root.is_inside_tree():
		return {"ok": false, "error": "No scene."}
	var viewport := root.get_viewport()
	var current := viewport.get_camera_3d()
	var orbit = args.get("orbit", {})
	if not orbit is Dictionary:
		return {"ok": false, "error": "orbit must contain target, optional yaw/pitch, height and distance."}
	if not orbit.is_empty():
		for key in ["yaw", "pitch", "distance", "height"]:
			if orbit.has(key) and not tools._number(orbit[key]):
				return {"ok": false, "error": "Invalid orbit " + key}
		if orbit.get("distance", 5) <= 0 or tools.point(root, orbit.get("target"), 0) == null:
			return {"ok": false, "error": "Provide a valid orbit target and positive distance."}
	if mode == "depth" and (not tools._number(args.get("range", 25)) or args.get("range", 25) <= 0):
		return {"ok": false, "error": "Provide a positive depth range."}
	var result := {"ok": true, "pass": mode}
	var offscreen: SubViewport
	var swaps := []
	var tree := root.get_tree()
	var was_paused := tree.paused
	if mode != "color" or not orbit.is_empty():
		if current == null and orbit.is_empty():
			return {"ok": false, "error": "No camera. Specify orbit.target."}
		offscreen = SubViewport.new()
		offscreen.world_3d = viewport.find_world_3d()
		offscreen.size = viewport.get_texture().get_size()
		offscreen.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		viewport.add_child(offscreen)
		viewport = offscreen
		var camera := Camera3D.new()
		if current:
			for property in ["projection", "fov", "size", "near", "far", "keep_aspect", "frustum_offset", "cull_mask", "environment", "attributes"]:
				camera.set(property, current.get(property))
		viewport.add_child(camera)
		if orbit.is_empty():
			camera.global_transform = current.get_camera_transform()
		else:
			var target: Vector3 = tools.point(root, orbit.target, orbit.get("height", 1))
			var pitch := deg_to_rad(clampf(orbit.get("pitch", 12), -89.9, 89.9))
			var yaw := deg_to_rad(orbit.get("yaw", 0))
			var offset := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
			camera.global_position = target + offset * float(orbit.get("distance", 5))
			camera.look_at(target, Vector3.UP)
		camera.make_current()
		result["eye"] = tools.vec(camera.global_position)
		match mode:
			"ids", "depth":
				var background := Environment.new()
				background.background_mode = Environment.BG_COLOR
				background.background_color = Color.BLACK
				camera.environment = background
				camera.attributes = null
				if mode == "ids" and tools._nodes(root, "GeometryInstance3D").size() > 110592:
					offscreen.free()
					return {"ok": false, "error": "Object pass supports at most 110592 geometry nodes."}
				# The game must not change a material that is about to be put back.
				tree.paused = true
				swaps = _override(tools, root, result, args)
			"unshaded":
				viewport.debug_draw = Viewport.DEBUG_DRAW_UNSHADED
			"overdraw":
				viewport.debug_draw = Viewport.DEBUG_DRAW_OVERDRAW
			"navigation", "collision", "skeleton":
				result["overlay_count"] = _overlay(tools, root, viewport, mode)
	# Allow transforms, new GPU resources and shadow maps to settle.
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	for swap in swaps:
		if is_instance_valid(swap[0]):
			swap[0].material_override = swap[1]
			swap[0].material_overlay = swap[2]
	if mode in ["ids", "depth"]:
		tree.paused = was_paused
	if offscreen:
		offscreen.free()
	if image == null or image.is_empty():
		return {"ok": false, "error": "Viewport readback produced no pixels."}
	if mode == "ids":
		# Forward+ and Compatibility can round colour channels differently.
		# Avoid the sRGB toe. Snap the bottom two bits for exact palette lookup.
		image.convert(Image.FORMAT_RGBA8)
		var pixels := image.get_data().to_int32_array()
		for i in pixels.size():
			if (pixels[i] & 0xffffff) != 0:
				pixels[i] = (pixels[i] & 0xfffcfcfc) | 0x00020202
		image.set_data(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8, pixels.to_byte_array())
	var status := image.save_png(file)
	if status != OK:
		return {"ok": false, "error": error_string(status)}
	result["width"] = image.get_width()
	result["height"] = image.get_height()
	if result.has("legend"):
		var key_file := FileAccess.open(file.get_basename() + ".ids.json", FileAccess.WRITE)
		if not key_file:
			return {"ok": false, "error": "Could not write the object palette."}
		key_file.store_string(JSON.stringify(result.legend))
		key_file.close()
		result["objects"] = result.legend.size()
		result["legend"] = file.get_file().get_basename() + ".ids.json"
	return result

func _override(tools, root: Node, result: Dictionary, args: Dictionary) -> Array:
	var swaps := []
	var mat := ShaderMaterial.new()
	var shader := Shader.new()
	var prefix := "shader_type spatial; render_mode unshaded, fog_disabled, cull_disabled; "
	var palette := {}
	if result["pass"] == "depth":
		shader.code = prefix + "uniform float scale_m; void fragment() { float d = clamp(1.0 + VERTEX.z / scale_m, 0.0, 1.0); ALBEDO = vec3(d); }"
		mat.shader = shader
		result["range"] = float(args.get("range", 25))
		mat.set_shader_parameter("scale_m", result["range"])
	else:
		shader.code = prefix + "uniform vec3 tint; void fragment() { ALBEDO = tint; }"
		result["legend"] = palette
	for item in tools._nodes(root, "GeometryInstance3D"):
		if not item.is_visible_in_tree():
			continue
		swaps.append([item, item.material_override, item.material_overlay])
		item.material_overlay = null
		if result["pass"] == "ids":
			mat = ShaderMaterial.new()
			mat.shader = shader
			var id := (swaps.size() * 0x9e3779) % 110592
			var red := id % 48
			var green := int(id / 48.0) % 48
			var blue := int(id / 2304.0)
			var rgb := 0x424242 + (red << 18) + (green << 10) + (blue << 2)
			var color := Color.hex((rgb << 8) | 0xff)
			var value := color if RenderingServer.get_current_rendering_method() == "gl_compatibility" else color.srgb_to_linear()
			mat.set_shader_parameter("tint", Vector3(value.r, value.g, value.b))
			palette[color.to_html(false)] = str(root.get_path_to(item))
		item.material_override = mat
	return swaps

func _wire(viewport: Viewport, mesh: Mesh, pose: Transform3D, color: Color) -> void:
	var item := MeshInstance3D.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.disable_fog = true
	mat.albedo_color = color
	mat.no_depth_test = true
	mat.render_priority = 127
	item.material_override = mat
	item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	item.mesh = mesh
	viewport.add_child(item)
	item.global_transform = pose

func _overlay(tools, root: Node, viewport: Viewport, mode: String) -> int:
	var count := 0
	var lines := PackedVector3Array()
	if mode == "collision":
		for shape: CollisionShape3D in tools._nodes(root, "CollisionShape3D"):
			if shape.disabled or not shape.shape:
				continue
			var color := Color("ff516f") if shape.get_parent() is Area3D else Color("35ffe3")
			# The debug mesh also includes a filled surface that would obscure the scene.
			var debug := shape.shape.get_debug_mesh() as ArrayMesh
			if debug == null:
				continue
			var wire := ArrayMesh.new()
			for i in debug.get_surface_count():
				var primitive := debug.surface_get_primitive_type(i)
				if primitive in [Mesh.PRIMITIVE_LINES, Mesh.PRIMITIVE_LINE_STRIP]:
					wire.add_surface_from_arrays(primitive, debug.surface_get_arrays(i))
			if wire.get_surface_count() > 0:
				_wire(viewport, wire, shape.global_transform, color)
				count += 1
	if mode == "skeleton":
		for rig: Skeleton3D in tools._nodes(root, "Skeleton3D"):
			for i in rig.get_bone_count():
				var parent := rig.get_bone_parent(i)
				if parent >= 0:
					lines.append(rig.to_global(rig.get_bone_global_pose(parent).origin))
					lines.append(rig.to_global(rig.get_bone_global_pose(i).origin))
					count += 1
	if mode == "navigation":
		for region: NavigationRegion3D in tools._nodes(root, "NavigationRegion3D"):
			var nav := region.navigation_mesh
			if not region.enabled or not nav:
				continue
			var verts := nav.get_vertices()
			for i in nav.get_polygon_count():
				var ids := nav.get_polygon(i)
				for j in ids.size():
					lines.append(region.to_global(verts[ids[j - 1]]))
					lines.append(region.to_global(verts[ids[j]]))
				count += 1
	if not lines.is_empty():
		var mesh := ImmediateMesh.new()
		mesh.surface_begin(Mesh.PRIMITIVE_LINES)
		for point in lines:
			mesh.surface_add_vertex(point)
		mesh.surface_end()
		_wire(viewport, mesh, Transform3D.IDENTITY, Color("ffc644"))
	return count
