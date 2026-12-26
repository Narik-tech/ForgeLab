extends Node3D
## Procedural scenery lives exclusively on the rendering side of the adapter.
## Build the stage once. Every pose depends on model ticks, not wall time.
const CLOUD := "6a7aa1"
const ASH := "8889a1"
const IRON := "24304a"
const LIGHT := "baddff"
const EDGE := "ffcd84"
const GILT := "b5793b"
const FIRE := "ff732f"
const METAL := "616f92"
const LAVA := "ff401e"
const DARK := "11172e"
const CYAN := "61edff"
const CRIMSON := "b23338"
var mats := {}
var chars := []
var embers := []
var flame := []
var sparks := []
var dice := RandomNumberGenerator.new()
var canopy: Node3D
var floor_art: Node3D

func build(player: Node3D, boss: Node3D) -> void:
	name = "Dusk"
	dice.seed = 571
	_world()
	_stage()
	_citadel()
	chars.append(_knight(player, false))
	chars.append(_knight(boss, true))
	for i in 20:
		sparks.append(_drum(self, 0.026, 0, 0.164, Vector3.ZERO, FIRE if i % 2 else EDGE, 5, 1.2))

func _joint(parent: Node3D, pos: Vector3, title: String = "") -> Node3D:
	var pivot := Node3D.new()
	if title:
		pivot.name = title
	parent.add_child(pivot)
	pivot.position = pos
	return pivot

func _mat(tint: String, glow: float) -> StandardMaterial3D:
	var key := tint + str(glow)
	if mats.has(key):
		return mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(tint)
	m.roughness = 0.85
	if tint in [METAL, EDGE, GILT, LIGHT, ASH, IRON]:
		m.metallic = 0.24
		m.roughness = 0.52
	if glow > 0:
		m.emission_enabled = true
		m.emission = Color(tint)
		m.emission_energy_multiplier = glow
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mats[key] = m
	return m

func _piece(parent: Node3D, mesh: Mesh, pos: Vector3, tint: String, glow := 0.0) -> MeshInstance3D:
	var obj := MeshInstance3D.new()
	obj.mesh = mesh
	obj.material_override = _mat(tint, glow)
	if glow > 0 or parent == canopy:
		obj.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(obj)
	obj.position = pos
	return obj

func _box(parent: Node3D, size: Vector3, pos: Vector3, tint: String, glow := 0.0) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	return _piece(parent, mesh, pos, tint, glow)

func _drum(parent: Node3D, bottom: float, top: float, h: float, pos: Vector3,
		tint: String, sides := 10, glow := 0.0) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = top
	mesh.bottom_radius = bottom
	mesh.height = h
	mesh.radial_segments = sides
	mesh.rings = 0
	return _piece(parent, mesh, pos, tint, glow)

func _disk(parent: Node3D, inner: float, outer: float, pos: Vector3, tint: String, glow := 0.0) -> MeshInstance3D:
	var mesh := TorusMesh.new()
	mesh.inner_radius = inner
	mesh.outer_radius = outer
	mesh.rings = 96
	mesh.ring_segments = 6
	return _piece(parent, mesh, pos, tint, glow)

func _world() -> void:
	var world := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color("0d1030")
	sky_mat.sky_horizon_color = Color("cca4ab")
	sky_mat.ground_horizon_color = Color("9f7496")
	sky_mat.ground_bottom_color = Color("241e3d")
	sky_mat.sky_curve = 0.22
	sky_mat.sun_angle_max = 0
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("aec6ff")
	env.ambient_light_energy = 0.57
	env.fog_enabled = true
	env.fog_light_color = Color("656491")
	env.fog_light_energy = 0.65
	env.fog_density = 0.013
	env.fog_sky_affect = 0.02
	world.environment = env
	add_child(world)
	var sun := DirectionalLight3D.new()
	add_child(sun)
	sun.rotation_degrees = Vector3(-31, -143, 0)
	sun.light_color = Color("ffe2c1")
	sun.light_energy = 1.39
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 28
	var fill := DirectionalLight3D.new()
	add_child(fill)
	fill.rotation_degrees = Vector3(-20, 21, 0)
	fill.light_color = Color("91bcff")
	fill.light_energy = 0.68

func _stage() -> void:
	floor_art = _joint(self, Vector3.ZERO, "Sanctum")
	var floor := floor_art
	_drum(floor, 9.7, 10.02, 1.3, Vector3.DOWN * 0.66, IRON, 48)
	_drum(floor, 10, 10, 0.13, Vector3.DOWN * 0.065, "343a53", 48)
	_drum(floor, 2.6, 2.6, 0.01, Vector3.ZERO, "272d43", 48)
	for radius in [0.87, 1.05, 2.29, 2.6, 2.77, 5.3, 5.45, 8.65, 9.1, 9.28, 9.85]:
		_disk(floor, radius - 0.028, radius + 0.028, Vector3.DOWN * 0.007,
				GILT if radius in [2.6, 2.77, 5.3, 9.1] else DARK)
	for i in 32:
		var spoke := _joint(floor, Vector3.ZERO)
		spoke.rotation.y = TAU * i / 32.0
		_box(spoke, Vector3(0.023, 0.007, 7.2), Vector3(0, 0.002, -6.37), "22293e")
		_box(spoke, Vector3(0.16, 0.02, 0.16), Vector3(0, 0.006, -2.60), GILT).rotation.y = PI / 4
		_box(spoke, Vector3(0.08, 0.015, 0.28), Vector3(0, 0.002, -8.85), EDGE, 0.4)
		if i % 2 == 0:
			var sigil := _joint(spoke, Vector3(0, 0.011, -1.65))
			sigil.scale.z = 2.55 if i % 4 == 0 else 1.65
			_box(sigil, Vector3(0.28, 0.003, 0.28), Vector3.ZERO, GILT).rotation.y = PI / 4
			_box(sigil, Vector3(0.20, 0.003, 0.20), Vector3.UP * 0.002, IRON).rotation.y = PI / 4
		_box(spoke, Vector3(1.89, 0.54, 0.65), Vector3(0, -0.17, -9.94), "32364f")
		if i % 4 == 0:
			_brazier(spoke)
		else:
			_box(spoke, Vector3(1.87, 0.10, 0.65), Vector3(0, 0.09, -9.94), METAL)
	for i in 100:
		var pos := Vector3(dice.randf_range(-12, 12), dice.randf_range(0.3, 7.5), dice.randf_range(-12, 12))
		var e := _drum(self, 0.012, 0.005, dice.randf_range(0.024, 0.092), pos, EDGE if i % 2 else FIRE, 4, 1.2)
		e.rotation.z = -0.38
		embers.append([e, pos])

func _brazier(spoke: Node3D) -> void:
	var torch := _joint(spoke, Vector3(0, 0, -9.72))
	_drum(torch, 0.49, 0.49, 0.44, Vector3.UP * 0.22, DARK, 8)
	_drum(torch, 0.45, 0.28, 1.23, Vector3.UP * 0.94, IRON, 8)
	for y in [0.44, 1.34, 1.43]:
		_drum(torch, 0.45, 0.45, 0.06, Vector3.UP * y, GILT, 8)
	_drum(torch, 0.26, 0.65, 0.38, Vector3.UP * 1.62, DARK, 8)
	_drum(torch, 0.65, 0.65, 0.102, Vector3.UP * 1.84, EDGE, 8)
	for i in 7:
		var h := dice.randf_range(0.34, 1.5)
		var stalk := _joint(torch, Vector3(dice.randf_range(-0.3, 0.3), 1.88, dice.randf_range(-0.3, 0.3)))
		_drum(stalk, 0.20, 0.0, h, Vector3.UP * h * 0.5, [FIRE, EDGE, LAVA][i % 3], 4, 1.1)
		stalk.rotation.z = dice.randf_range(-0.45, 0.45)
		flame.append(stalk)
	var light := OmniLight3D.new()
	torch.add_child(light)
	light.position.y = 2.34
	light.light_color = Color("ff722b")
	light.light_energy = 4.2
	light.omni_range = 5.4

func _citadel() -> void:
	canopy = _joint(self, Vector3.ZERO, "Crown")
	# Distant broken spires frame the eclipse.
	for i in 52:
		var wall := _joint(canopy, Vector3.ZERO)
		var ang := TAU * i / 52
		wall.rotation.y = ang
		var radius := dice.randf_range(25, 41)
		var height := dice.randf_range(4, 14)
		if ang > 0.33 and ang < 1.0:
			height *= 0.26
		var p := Vector3(0, -11, -radius)
		_drum(wall, 5.3, 2.2, (height + 11) * 2, p, "232342", 6)
		_drum(wall, 2.2, 0.0, 7.0, Vector3(0, height + 3.5, -radius), "22233d", 6)
	for i in 20:
		var fin := _joint(canopy, Vector3.ZERO)
		fin.rotation.y = TAU * i / 20 + 0.04
		if i == 2:
			continue
		var column := _joint(fin, Vector3(0, 0, -15.2))
		var h := dice.randf_range(3.3, 10.0)
		if i in [1, 3]:
			h = 8.7
		_drum(column, 1.55, 0.81, 12 + h, Vector3.UP * (h * 0.5 - 6), "242641", 8)
		for y in [0.24, 0.55, h - 0.99, h - 0.47, h]:
			_drum(column, 1.05, 1.15, 0.27, Vector3.UP * y, "454266", 8)
		_drum(column, 0.91, 0.0, 3.1, Vector3.UP * (h + 1.55), "24233e", 8)
		for j in [-1, 1]:
			var offset := Vector3(0.76 * j, 0, 0.42)
			_box(column, Vector3(0.26, h, 0.25), offset + Vector3.UP * h * 0.5, "353855")
			_drum(column, 0.23, 0, 1.88, offset + Vector3.UP * (h + 0.82), "353855", 4)
		_box(column, Vector3(0.20, h * 0.45, 0.08), Vector3(0, h * 0.49, 1.02), EDGE, 0.7)
		if i % 2 != 0:
			var banner := _joint(column, Vector3(0, h - 1.5, 1.16))
			_box(banner, Vector3(1.13, 3.73, 0.09), Vector3.DOWN * 1.86, "942f40")
			_box(banner, Vector3(1.68, 0.08, 0.14), Vector3.ZERO, GILT)
			_box(banner, Vector3(0.54, 0.54, 0.1), Vector3(0, -1.45, 0.04), EDGE).rotation.z = PI / 4
			_box(banner, Vector3(0.35, 0.35, 0.1), Vector3(0, -1.45, 0.054), "8d213d").rotation.z = PI / 4
	var halo := _joint(canopy, Vector3(-16.1, 6.9, -20.8))
	halo.rotation.y = 0.66
	halo.rotation.x = PI / 2
	_drum(halo, 4.2, 4.2, 0.08, Vector3.ZERO, "1c1b36", 96, 0.08)
	_disk(halo, 4.12, 4.44, Vector3.ZERO, EDGE, 1.16)
	_disk(halo, 4.46, 4.60, Vector3.ZERO, FIRE, 1.13)
	_disk(halo, 4.89, 4.94, Vector3.ZERO, "ffaa66", 1.03)
	for i in 64:
		var ray := _joint(halo, Vector3.ZERO)
		ray.rotation.y = i * TAU / 64
		var h := 1.32 if i % 8 == 0 else (0.62 if i % 2 == 0 else 0.21)
		_box(ray, Vector3(0.046, 0.04, h), Vector3(0, 0, 4.94 + h * 0.5), EDGE, 1.0)

func _knight(body: Node3D, enemy: bool) -> Dictionary:
	var rig := _joint(body, Vector3.ZERO, "Knight")
	var factor := 1.54 if enemy else 1.0
	rig.scale *= factor
	var steel := "2d2c43" if enemy else "8e9db7"
	var edge := GILT if enemy else "d5e7fc"
	var cloth := "661f32" if enemy else "214774"
	var gem := FIRE if enemy else CYAN
	var trim := EDGE if enemy else "85d7ef"
	var legs := []
	var cape := []
	var arms := []
	var trunk := _joint(rig, Vector3.UP * 0.95, "Spine")
	# Articulated cuisses, greaves and sabatons.
	for side in [-1.0, 1.0]:
		var leg := _joint(rig, Vector3(side * 0.165, 0.92, 0.13 * side))
		legs.append(leg)
		leg.rotation.z = 0.135 * side
		_drum(leg, 0.105, 0.14, 0.39, Vector3.DOWN * 0.2, DARK, 7)
		_drum(leg, 0.094, 0.128, 0.37, Vector3.DOWN * 0.63, steel, 7)
		_drum(leg, 0.13, 0.148, 0.06, Vector3.DOWN * 0.485, edge, 7)
		_box(leg, Vector3(0.155, 0.155, 0.14), Vector3(0, -0.404, -0.072), steel).rotation.z = PI / 4
		_box(leg, Vector3(0.223, 0.145, 0.385), Vector3(0, -0.844, -0.051), DARK)
		_box(leg, Vector3(0.232, 0.072, 0.162), Vector3(0, -0.797, -0.159), edge).rotation.x = -0.17
	_drum(trunk, 0.34, 0.23, 0.37, Vector3.DOWN * 0.054, cloth, 12).scale.z = 0.78
	_drum(trunk, 0.242, 0.347, 0.484, Vector3.UP * 0.309, steel, 8).scale.z = 0.72
	for i in 3:
		_drum(trunk, 0.283 + i * 0.01, 0.238 + i * 0.01, 0.099, Vector3.UP * (0.16 + i * 0.086), IRON if i != 2 else edge, 8).scale.z = 0.76
	_drum(trunk, 0.29, 0.267, 0.094, Vector3.UP * 0.062, DARK, 10).scale.z = 0.80
	_box(trunk, Vector3(0.093, 0.093, 0.054), Vector3(0, 0.059, -0.227), edge).rotation.z = PI / 4
	for side in [-1.0, 1.0]:
		_box(trunk, Vector3(0.081, 0.355, 0.067), Vector3(0.105 * side, 0.419, -0.192), edge).rotation.z = -0.84 * side
		_drum(trunk, 0.113, 0.095, 0.36, Vector3(side * 0.255, -0.061, 0), steel, 7).rotation.z = side * 0.28
	_box(trunk, Vector3(0.123, 0.123, 0.062), Vector3(0, 0.447, -0.261), gem, 1.2).rotation.z = PI / 4
	_drum(trunk, 0.335, 0.253, 0.141, Vector3.UP * 0.568, cloth, 10).scale.z = 0.88
	# A segmented mantle and pendant border.
	for index in 7:
		var i: int = index - 3
		var strip := _joint(trunk, Vector3(i * 0.083, 0.569, 0.191))
		var length := 1.23 - absf(i) * 0.079 + 0.068 * (index % 2)
		var tint: String = cloth if index % 2 else ("8a2836" if enemy else "2c5c8a")
		_box(strip, Vector3(0.172, length, 0.052), Vector3.DOWN * length * 0.5, tint)
		_box(strip, Vector3(0.174, 0.045, 0.059), Vector3.DOWN * (length - 0.071), edge)
		if i == 0:
			_box(strip, Vector3(0.224, 0.224, 0.07), Vector3(0, -0.37, 0.04), edge).rotation.z = PI / 4
			_box(strip, Vector3(0.146, 0.146, 0.072), Vector3(0, -0.37, 0.049), cloth).rotation.z = PI / 4
			_box(strip, Vector3(0.025, 0.55, 0.075), Vector3(0, -0.61, 0.05), edge)
		strip.rotation.z = i * 0.052
		cape.append(strip)
	# Helm with illuminated slit, articulated crown on the Warden.
	var head := _joint(trunk, Vector3.UP * 0.645, "Helm")
	_drum(head, 0.134, 0.194, 0.227, Vector3.UP * 0.082, steel, 8)
	_drum(head, 0.188, 0.188, 0.056, Vector3.UP * 0.171, DARK, 9)
	_drum(head, 0.209, 0.138, 0.158, Vector3.UP * 0.28, steel, 8)
	_drum(head, 0.208, 0.208, 0.031, Vector3.UP * 0.208, edge, 8)
	_drum(head, 0.14, 0.0, 0.091, Vector3.UP * 0.395, edge, 8)
	_box(head, Vector3(0.292, 0.027, 0.116), Vector3(0, 0.167, -0.125), gem, 1.5)
	_box(head, Vector3(0.046, 0.376, 0.062), Vector3(0, 0.19, -0.184), edge)
	if enemy:
		for side in [-1, 1]:
			for j in 2:
				var horn := _joint(head, Vector3(0.146 * side, 0.211, j * 0.149 - 0.08))
				horn.rotation.z = -side * (0.57 + j * 0.38)
				horn.rotation.x = 0.09 + j * 0.42
				_drum(horn, 0.055, 0.078, 0.237, Vector3.UP * 0.1, edge, 5)
				_drum(horn, 0.078, 0, 0.35, Vector3(-side * 0.075, 0.37, 0), EDGE, 5).rotation.z = side * 0.465
		_drum(head, 0.066, 0, 0.322, Vector3(0, 0.35, -0.178), EDGE, 4)
	else:
		_box(head, Vector3(0.075, 0.149, 0.345), Vector3(0, 0.401, 0.104), cloth).rotation.x = 0.037
		_box(head, Vector3(0.075, 0.365, 0.141), Vector3(0, 0.275, 0.234), cloth).rotation.x = -0.36
	for side in [-1.0, 1.0]:
		var arm := _joint(trunk, Vector3(side * 0.336, 0.491, 0))
		arms.append(arm)
		arm.rotation.z = side * 0.334
		_drum(arm, 0.093, 0.122, 0.312, Vector3.DOWN * 0.169, DARK, 7)
		var outer := 0.249 if enemy else 0.211
		_drum(arm, outer, outer * 0.49, 0.19, Vector3.UP * 0.041, steel, 7)
		_drum(arm, outer, outer * 0.96, 0.048, Vector3.DOWN * 0.058, edge, 7)
		_drum(arm, outer * 0.91, outer * 0.74, 0.077, Vector3.DOWN * 0.111, steel, 7)
		if enemy:
			for i in 3:
				_drum(arm, 0.08, 0.0, 0.31, Vector3(0.102 * side, 0.182, 0.122 * (i - 1)), edge, 5).rotation.z = -side * 1.02
		var wrist := _joint(arm, Vector3.DOWN * 0.281)
		wrist.rotation.x = 0.854
		_drum(wrist, 0.094, 0.132, 0.308, Vector3.DOWN * 0.14, steel, 7)
		_drum(wrist, 0.112, 0.108, 0.064, Vector3.DOWN * 0.242, edge, 7)
		_box(wrist, Vector3(0.158, 0.156, 0.18), Vector3.DOWN * 0.359, DARK)
	# The blade's local Y axis follows the hilt.
	var blade := _joint(arms[1], Vector3(0, -0.506, -0.271), "Greatsword")
	var reach := 1.5 if enemy else 1.196
	var wide := 0.186 if enemy else 0.122
	_drum(blade, 0.043, 0.043, 0.648, Vector3.DOWN * 0.028, DARK, 7)
	_drum(blade, 0.09, 0.036, 0.12, Vector3.DOWN * 0.354, edge, 5)
	_box(blade, Vector3(0.616, 0.07, 0.101), Vector3.UP * 0.222, edge)
	_box(blade, Vector3(0.148, 0.148, 0.117), Vector3.UP * 0.226, gem, 1.0).rotation.z = PI / 4
	_box(blade, Vector3(wide, reach, 0.065), Vector3.UP * (0.25 + reach * 0.5), edge)
	_box(blade, Vector3(wide * 0.45, reach, 0.071), Vector3.UP * (0.25 + reach * 0.5), gem, 1.4)
	_drum(blade, wide * 0.657, 0, 0.38, Vector3.UP * (0.44 + reach), trim, 4, 0.7).scale.z = 0.33
	var glint := OmniLight3D.new()
	blade.add_child(glint)
	glint.position.y = reach * 0.59
	glint.light_color = Color(gem)
	glint.omni_range = 2.22
	glint.light_energy = 0.94
	return {"rig": rig, "trunk": trunk, "head": head, "cape": cape, "arms": arms, "legs": legs,
		"blade": blade, "glint": glint, "factor": factor}

func pose(s: Dictionary) -> void:
	var now: int = s.tick
	for i in 2:
		var c: Dictionary = chars[i]
		var enemy := i == 1
		var hero_hit: int = now - s.flash
		var enemy_hit: int = now - s.boss_flash
		var hit: int = enemy_hit if enemy else hero_hit
		var dead: bool = s.boss_hp <= 0 if enemy else s.player_hp <= 0
		var walking: bool = s.walking if not enemy else (s.distance >= 3.42 and s.age < s.windup - 12)
		var step := sin(now * 0.25) * 0.43 if walking else 0.0
		var breath := sin(now * 0.064 + i * PI)
		var lift := 0.0
		var slash := 0.0
		var overhead := false
		var dodge := 0.0
		var spin := 0.0
		var contact := 0.0
		var elapsed := 0
		var parry := 0.0
		if enemy:
			var t: int = s.age - s.windup
			var duration: int = get_parent().MOVES[s.attack][1]
			elapsed = t - 1
			contact = smoothstep(-7, 0, elapsed) * (1.0 - smoothstep(duration + 1, duration + 23, elapsed))
			overhead = s.attack in ["slam", "cleave"]
			lift = smoothstep(0.0, float(s.windup), s.age)
			slash = smoothstep(-3.0, float(duration), t)
			var ease := smoothstep(duration + 4.0, duration + 31.0, t)
			if s.attack == "spin":
				spin = slash * TAU
			lift *= (1.0 - ease)
			slash *= (1.0 - ease)
		else:
			var t: int = now - s.swing_start
			elapsed = t - 12
			contact = smoothstep(-4, 0, elapsed) * (1.0 - smoothstep(5, 18, elapsed))
			lift = smoothstep(0.0, 9.0, t) * (1 - smoothstep(17.0, 32.0, t))
			slash = smoothstep(8.0, 15.0, t) * (1 - smoothstep(17.0, 32.0, t))
			dodge = smoothstep(0.0, 24.0, now - s.roll_start)
			parry = 1.0 if s.player_state == "block" else 0.0
		var tumble := sin(dodge * PI)
		var recoil := maxf(0.0, 1.0 - hit / 14.0)
		c.rig.position.y = (1.0 - cos(TAU * dodge)) * c.factor * 0.91
		c.rig.rotation.x = -TAU * dodge
		c.rig.position.z = 0.73 * sin(TAU * dodge)
		c.trunk.position.y = 0.95 + breath * 0.018 - absf(step) * 0.13 - tumble * 0.33
		c.trunk.rotation = Vector3(0.32 * recoil + 0.14 * lift - 0.54 * slash - 0.46 * tumble,
			0.15 + (-0.89 * lift + 1.81 * slash) * (0.31 if overhead else 1.0) + spin, step * 0.09)
		if dead:
			c.rig.rotation.x = 1.38
			c.rig.position.y = 0.29
		c.head.rotation.y = -c.trunk.rotation.y * 0.63
		c.arms[0].rotation.x = step + 0.052 + 0.39 * lift + parry * 0.97
		c.arms[1].rotation.x = 0.146 - step + (1.84 if overhead else 1.22) * lift - 0.71 * slash + 0.77 * parry
		c.arms[1].rotation.z = 0.30 + (0.11 if overhead else 0.56) * lift - 0.46 * slash
		c.blade.rotation = Vector3((-0.64 if enemy else -0.15) - (0.32 if overhead else 1.63) * lift - 0.86 * slash + parry * 0.51, 0,
			(-1.24 if enemy else -0.34) + 0.81 * lift + 0.72 * slash + 1.25 * parry)
		_sword(c, s.attack if enemy else "sweep", contact, elapsed, enemy)
		c.glint.light_energy = 1.21 + 1.8 * lift + (1.04 if enemy and s.phase == 2 else 0.0)
		c.legs[0].rotation.x = -step + 0.11 + tumble * 1.35
		c.legs[1].rotation.x = step - 0.11 + tumble * 1.35
		for j in 7:
			c.cape[j].rotation.x = -0.36 - 0.055 * sin(now * 0.084 + j) - absf(step) * 0.56 - 0.46 * slash
	var impact: int = now - maxi(s.flash, s.boss_flash)
	var victim: Node3D = chars[0 if s.flash > s.boss_flash else 1].rig.get_parent()
	for i in sparks.size():
		sparks[i].visible = impact < 10
		if impact < 10:
			var ray := Vector3(sin(7.0 * i), cos(2.43 * i), cos(7.0 * i)).normalized()
			sparks[i].position = victim.position + Vector3.UP * (1.22 if s.flash > s.boss_flash else 1.95) + ray * (0.64 + impact * 0.074)
			sparks[i].quaternion = Quaternion(Vector3.UP, ray)
			sparks[i].scale = Vector3.ONE * (1.18 - impact * 0.09)
	for i in embers.size():
		var elem: Array = embers[i]
		var pos: Vector3 = elem[1]
		pos.y = fposmod(pos.y + now * 0.012, 7.5)
		pos.x += sin(i + now * 0.011)
		elem[0].position = pos
	for i in flame.size():
		flame[i].scale.y = 0.96 + 0.20 * sin(i * 0.82 + now * 0.27)



func _sword(c: Dictionary, move: String, contact: float, elapsed: int, enemy: bool) -> void:
	var sword: Node3D = c.blade
	var axis := sword.global_basis.y.normalized()
	var base := sword.global_position
	if contact > 0:
		# Align the blade at impact and complete the arc through recovery.
		var opponent: Node3D = chars[0 if enemy else 1].rig.get_parent()
		var target := opponent.global_position + Vector3.UP * (1.24 if enemy else 1.93)
		var strike := base.direction_to(target)
		var yaw := clampf(elapsed * 0.23, -0.97, 1.22)
		match move:
			"slam": strike.y -= yaw
			"thrust", "lunge": pass
			"cleave":
				strike.y -= yaw * 0.7
				strike = strike.rotated(Vector3.UP, yaw * 0.65)
			"spin": strike = strike.rotated(Vector3.UP, elapsed * 0.52)
			_: strike = strike.rotated(Vector3.UP, yaw)
		axis = axis.slerp(strike.normalized(), contact)
	var limit := clampf((base.y - 0.05) / (3.28 if enemy else 1.82), 0.0, 1.0)
	if axis.y < -limit:
		axis = Vector3(axis.x, 0.0, axis.z).normalized() * sqrt(1.0 - limit * limit)
		axis.y = -limit
	var adjustment := Quaternion(sword.global_basis.y.normalized(), axis.normalized())
	sword.global_basis = Basis(adjustment) * sword.global_basis
