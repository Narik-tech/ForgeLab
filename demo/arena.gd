extends Node3D
## Controlled simulation. Only lab_step advances the model in automation mode.
const Art = preload("res://demo/art.gd")
const Hud = preload("res://demo/hud.gd")
# Windup ticks, active ticks, total ticks, reach, half-angle degrees, damage, advance
const MOVES := {
	"sweep": [39, 6, 108, 3.8, 95, 25, 0.0],
	"slam": [62, 8, 139, 4.0, 31, 42, 0.4],
	"thrust": [27, 5, 83, 4.7, 16, 20, 0.85],
	"cleave": [49, 7, 116, 3.6, 54, 31, 0.65],
	"spin": [44, 12, 117, 4.0, 180, 25, 0.0],
	"lunge": [33, 5, 101, 4.9, 26, 32, 1.25],
}
const KEYS := {"forward": KEY_W, "left": KEY_A, "back": KEY_S, "right": KEY_D,
	"attack": KEY_J, "dodge": KEY_SPACE, "block": KEY_K}
var s: Dictionary
var art
var hud
var manual := false
var controlled := false
var recording := []
var held := {}
var saved_until := -1
var hero := Vector3.ZERO
var foe := Vector3.ZERO
var aim := Vector3.BACK
var roll := Vector3.ZERO

var original_async: bool

func _exit_tree() -> void:
	NavigationServer3D.map_set_use_async_iterations(get_world_3d().navigation_map, original_async)

func _ready() -> void:
	# This tiny, static region must be usable immediately after a scene reset.
	var nav := get_world_3d().navigation_map
	original_async = NavigationServer3D.map_get_use_async_iterations(nav)
	NavigationServer3D.map_set_use_async_iterations(nav, false)
	if DisplayServer.get_name() != "headless":
		art = Art.new()
		add_child(art)
		art.build($Player, $Boss)
		var canvas := CanvasLayer.new()
		canvas.name = "Interface"
		add_child(canvas)
		hud = Hud.new()
		canvas.add_child(hud)
	lab_reset({})
	controlled = false

func _physics_process(_delta: float) -> void:
	if controlled:
		return
	if Input.is_key_pressed(KEY_R):
		lab_reset({})
		controlled = false
		manual = false
		recording.clear()
		held.clear()
		saved_until = -1
		return
	var actions := {}
	for action in KEYS:
		if Input.is_key_pressed(KEYS[action]):
			actions[action] = 1.0
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		actions.attack = 1.0
	if Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		actions.block = 1.0
	manual = manual or not actions.is_empty()
	if manual and s.outcome == "running":
		for action in KEYS:
			if not actions.has(action):
				held.erase(action)
			elif held.has(action):
				held[action].duration += 1
			else:
				var segment := {"tick": s.tick + 1, "action": action, "duration": 1}
				recording.append(segment)
				held[action] = segment
		lab_step(actions)

func _unhandled_key_input(event: InputEvent) -> void:
	if controlled or not manual or not event is InputEventKey:
		return
	if event.keycode == KEY_P and event.pressed and not event.echo:
		var file := FileAccess.open("user://forge_round.json", FileAccess.WRITE)
		if not file:
			push_error("Cannot save scenario: " + error_string(FileAccess.get_open_error()))
			return
		var scenario := {"scene": "res://demo/arena.tscn", "ticks": s.tick,
			"options": {"seed": 1}, "inputs": recording}
		file.store_string(JSON.stringify(scenario, "\t"))
		file.close()
		print("Saved ", ProjectSettings.globalize_path("user://forge_round.json"))
		saved_until = s.tick + 120
		if hud:
			hud.saved_until = saved_until
			hud.queue_redraw()

func lab_reset(options: Dictionary) -> void:
	controlled = true
	var dist := clampf(float(options.get("distance", 3.2)), 1.1, 18.0)
	hero = Vector3.BACK * dist * 0.5
	foe = -hero
	aim = Vector3.BACK
	roll = Vector3.ZERO
	var fixed := str(options.get("attack", ""))
	if fixed not in MOVES:
		fixed = ""
	s = {
		"tick": 0, "rng": int(options.get("seed", 1)) & 0x7fffffff,
		"bot": str(options.get("bot", "manual")), "fixed": fixed,
		"player_hp": maxi(1, int(options.get("player_hp", 100))),
		"boss_hp": maxi(1, int(options.get("boss_hp", 300))),
		"stamina": clampi(int(options.get("stamina", 100)), 0, 100),
		"phase": 1, "attack": fixed if fixed else "sweep", "player_state": "idle",
		"boss_state": "windup", "invulnerable": false, "outcome": "running",
		"age": 0, "cycle": 0, "windup": 0, "react": 0, "next": 1,
		"roll_start": -100, "swing_start": -100, "stagger_until": 0,
		"regen": 0, "flash": -100, "boss_flash": -100, "contact": false,
		"walking": false, "distance": dist
	}
	s.ai_rng = s.rng
	s.max_boss_hp = s.boss_hp
	s.max_player_hp = s.player_hp
	s.windup = MOVES[s.attack][0]
	s.cycle = MOVES[s.attack][2]
	_sync()

func lab_actions() -> Array:
	return KEYS.keys()

func lab_state() -> Dictionary:
	var state := {}
	for k in ["tick", "bot", "player_hp", "boss_hp", "stamina", "phase", "attack",
			"player_state", "boss_state", "invulnerable", "outcome", "distance"]:
		state[k] = s[k]
	state.player_position = _array(hero)
	state.boss_position = _array(foe)
	state.attack_tick = s.age
	state.active_at = s.tick - s.age + 1 + s.windup
	state.active_until = state.active_at + MOVES[s.attack][1] - 1
	return state

func _array(v: Vector3) -> Array:
	return [v.x, v.y, v.z]

func _vector(v: Array) -> Vector3:
	return Vector3(v[0], v[1], v[2])

func lab_save() -> Dictionary:
	return {"model": s.duplicate(true), "hero": _array(hero), "foe": _array(foe),
		"aim": _array(aim), "roll": _array(roll)}

func lab_load(data: Dictionary) -> void:
	controlled = true
	s = data.model.duplicate(true)
	for key in s:
		if typeof(s[key]) == TYPE_FLOAT and key != "distance":
			s[key] = int(s[key])
	hero = _vector(data.hero)
	foe = _vector(data.foe)
	aim = _vector(data.aim)
	roll = _vector(data.roll)
	_sync()

func _rand(n: int, key := "ai_rng") -> int:
	s[key] = (s[key] * 1103515245 + 12345) & 0x7fffffff
	return (s[key] >> 8) % n

func _bot() -> Dictionary:
	var a := {}
	var t: int = s.age - s.windup
	match s.bot:
		"chaos":
			a[KEYS.keys()[_rand(KEYS.size())]] = 1.0
		"explorer":
			a.left = 1.0
			a.back = 0.55 if (s.tick / 120) % 2 == 0 else 0.0
		"aggressive":
			a.attack = 1.0
			a.forward = 1.0
		"defensive":
			if t > -13 and t <= MOVES[s.attack][1]:
				a.block = 1.0
			else:
				a.forward = 1.0
				if t > 15 and t < 27:
					a.attack = 1.0
		"exploit":
			a.left = 1.0
			a.forward = 0.65
			a.attack = 1.0
		"beginner", "intermediate", "expert":
			if s.age == s.react:
				a.dodge = 1.0
			elif t > MOVES[s.attack][1] or t < -48:
				if s.distance < 3.46 and s.stamina >= 24:
					a.attack = 1.0
			if s.distance > 2.95:
				a.forward = 1.0
	return a

func lab_step(actions: Dictionary) -> Array:
	var events: Array = []
	if s.outcome != "running":
		return events
	s.tick += 1
	var now: int = s.tick
	if now == s.next:
		if now > 1 and not s.fixed:
			s.attack = MOVES.keys()[_rand(MOVES.size(), "rng")]
		var move: Array = MOVES[s.attack]
		s.windup = move[0] - (5 if s.phase == 2 else 0)
		s.cycle = move[2] - (14 if s.phase == 2 else 0)
		s.contact = false
		s.react = s.windup - 6
		if s.bot == "beginner":
			s.react += _rand(43) - 3
		elif s.bot == "intermediate":
			s.react += _rand(29) - 6
		events.append({"kind": "windup", "attack": s.attack, "active_at": now + s.windup})
	s.age = now - s.next + 1
	var spec: Array = MOVES[s.attack]
	var t: int = s.age - s.windup
	s.boss_state = "windup" if t <= 0 else ("active" if t <= spec[1] else "recovery")
	if t == 1 or t == spec[1] + 1:
		events.append({"kind": s.boss_state, "attack": s.attack})
	var input := _bot()
	input.merge(actions, true)
	var dir := hero.direction_to(foe)
	var lateral := dir.cross(Vector3.UP)
	var intent: Vector3 = (dir * (float(input.get("forward", 0)) - float(input.get("back", 0)))
		+ lateral * (float(input.get("right", 0)) - float(input.get("left", 0)))).limit_length()
	var can_act: bool = now >= s.stagger_until and now - s.roll_start >= 29 and now - s.swing_start >= 32
	if can_act and input.get("dodge", 0) and s.stamina >= 24:
		s.roll_start = now
		s.stamina -= 24
		s.regen = now + 24
		roll = intent
		events.append({"kind": "dodge", "start": now + 3, "end": now + 17})
	elif can_act and input.get("attack", 0) and s.stamina >= 16:
		s.swing_start = now
		s.stamina -= 16
		s.regen = now + 21
		events.append({"kind": "attack", "target": "boss", "hit_at": now + 12})
	var d: int = now - s.roll_start
	var a: int = now - s.swing_start
	s.invulnerable = d >= 3 and d <= 17
	if d == 3 or d == 18:
		events.append({"kind": "iframes", "enabled": s.invulnerable})
	s.walking = false
	if now < s.stagger_until:
		s.player_state = "stagger"
	elif d < 29:
		s.player_state = "dodge" if d < 18 else "recovery"
		if d >= 2 and d < 18:
			hero += roll * 0.15
	elif a < 32:
		s.player_state = "attack" if a <= 12 else "recovery"
	elif input.get("block", 0):
		s.player_state = "block"
	else:
		s.walking = intent.length_squared() > 0.01
		s.player_state = "move" if s.walking else "idle"
		hero += intent * 0.096
	if now >= s.regen and s.player_state != "block":
		s.stamina = mini(100, s.stamina + 1)
	if t <= -12:
		aim = foe.direction_to(hero)
		if hero.distance_to(foe) > 3.35:
			foe += aim * 0.075
	if t > -7 and t <= 0:
		foe += aim * float(spec[6]) / 7.0
	hero = hero.limit_length(9.5)
	foe = foe.limit_length(9.2)
	if hero.distance_to(foe) < 1.10:
		foe = (hero + dir * 1.1).limit_length(9.2)
		hero = (foe - dir * 1.1).limit_length(9.5)
	s.distance = snappedf(hero.distance_to(foe), 0.0001)
	if a == 12:
		if s.distance <= 3.48:
			s.boss_hp = maxi(0, s.boss_hp - 24)
			s.boss_flash = now
			events.append({"kind": "damage", "target": "boss", "amount": 24, "hp": s.boss_hp})
			if s.phase == 1 and s.boss_hp * 2 <= s.max_boss_hp:
				s.phase = 2
				events.append({"kind": "phase", "phase": 2})
		else:
			events.append({"kind": "miss", "target": "boss"})
	if t > 0 and t <= spec[1] and not s.contact and s.boss_hp > 0:
		var angle := rad_to_deg(aim.angle_to(foe.direction_to(hero)))
		if s.distance <= spec[3] and angle <= spec[4]:
			s.contact = true
			var damage: int = spec[5]
			if s.invulnerable:
				events.append({"kind": "evade", "attack": s.attack})
			elif s.player_state == "block" and s.stamina >= damage:
				s.stamina -= damage
				s.regen = now + 20
				events.append({"kind": "block", "cost": damage})
			else:
				s.player_hp = maxi(0, s.player_hp - damage)
				s.stagger_until = now + 17
				s.flash = now
				s.player_state = "stagger"
				s.roll_start = -100
				s.swing_start = -100
				events.append({"kind": "damage", "target": "player", "amount": damage,
					"attack": s.attack, "hp": s.player_hp})
		elif t == spec[1]:
			events.append({"kind": "miss", "target": "player"})
	if s.age == s.cycle:
		s.next = now + 1
	if s.player_hp == 0 or s.boss_hp == 0:
		s.outcome = "won" if s.boss_hp == 0 else "lost"
		events.append({"kind": "outcome", "result": s.outcome})
	_sync()
	return events

func _sync() -> void:
	$Player.position = hero
	$Boss.position = foe
	var dir := hero.direction_to(foe)
	$Player.look_at(foe)
	$Boss.look_at(foe + aim)
	var target: Vector3 = hero + dir * s.distance * 0.45
	var right := dir.cross(Vector3.UP)
	$Camera3D.position = hero + right * (3.87 + maxf(0, s.distance - 3.2) * 0.26) - dir * (3.49 + maxf(0, 3.2 - s.distance) * 0.35) + Vector3.UP * 1.91
	$Camera3D.look_at(target + Vector3.UP * 1.33)
	if art:
		art.pose(s)
		hud.show_state(s)

