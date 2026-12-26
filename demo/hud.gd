extends Node2D
## A viewport-fixed HUD. Combat data comes directly from the observed model.
const GOLD := Color("e6bf7e")
const IVORY := Color("fff4db")
const SHADOW := Color("111323d8")
var snapshot := {}
var saved_until := -1
var serif := SystemFont.new()

func _ready() -> void:
	serif.font_names = PackedStringArray(["Georgia", "Liberation Serif", "DejaVu Serif", "Times New Roman"])

func show_state(state: Dictionary) -> void:
	snapshot = state
	queue_redraw()

func _label(text: String, x: float, y: float, size: int, color := IVORY, centered := false, title := false) -> void:
	var font: Font = serif if title else ThemeDB.fallback_font
	if centered:
		x -= font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x * 0.5
	var pos := Vector2(x, y)
	draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 4, SHADOW)
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)

func _diamond(x: float, y: float, r: float, color: Color) -> void:
	draw_colored_polygon(PackedVector2Array([Vector2(x-r, y), Vector2(x, y-r), Vector2(x+r, y), Vector2(x, y+r)]), color)

func _bar(x: float, y: float, width: float, h: float, value: float, tint: Color) -> void:
	draw_rect(Rect2(x-2, y-2, width+4, h+4), SHADOW)
	draw_rect(Rect2(x-1, y-1, width+2, h+2), Color("ad8658"), false)
	draw_rect(Rect2(x, y, width * value, h), tint)
	draw_rect(Rect2(x, y, width * value, h * 0.26), Color(1, 1, 1, 0.23))

func _draw() -> void:
	if snapshot.is_empty():
		return
	var s := snapshot
	var vp := get_viewport_rect().size
	var ratio := minf(vp.x / 1152.0, vp.y / 648.0)
	draw_set_transform((vp - Vector2(1152, 648) * ratio) * 0.5, 0, Vector2.ONE * ratio)
	for i in 62:
		var a := pow(1.0 - float(i) / 62.0, 2.0)
		draw_rect(Rect2(0, i * 2, 1152, 2), Color(0.024, 0.04, 0.092, a * 0.46))
		draw_rect(Rect2(0, 648 - 3 * (i + 1), 1152, 3), Color(0.024, 0.04, 0.092, a * 0.85))
	if s.tick - s.flash < 7:
		draw_rect(Rect2(0,0,1152,648), Color(0.79, 0.10, 0.02, 0.18 * (1.0 - (s.tick - s.flash) / 7.0)))
	_bar(68, 39, 240, 11, float(s.player_hp) / s.max_player_hp, Color("cf4342"))
	_bar(68, 58, 181, 5, s.stamina / 100.0, Color("5aba91"))
	_diamond(51, 51, 25, GOLD)
	_diamond(51, 51, 23, SHADOW)
	_diamond(51, 51, 13, Color("77e1f3") if s.invulnerable else GOLD)
	_diamond(51, 51, 10, SHADOW)
	draw_line(Vector2(51, 35), Vector2(51, 67), GOLD, 1.6)
	_label("V I G I L    /    %03d" % s.tick, 960, 50, 14, GOLD)
	_label("The Cinder Warden", 576, 553, 30, IVORY, true, true)
	_bar(220, 568, 712, 11, float(s.boss_hp) / s.max_boss_hp, Color("ad353a"))
	_diamond(208, 573.5, 8, GOLD)
	_diamond(944, 573.5, 8, GOLD)
	var info := "%s     /     %s     ·     %s" % ["I" if s.phase == 1 else "II", s.attack.to_upper(), s.boss_state.to_upper()]
	_label(info, 576, 603, 14, GOLD, true)
	if s.tick == 0:
		_label("WASD   Move      Space   Dodge      J   Strike      K   Guard      R   Reset      P   Save run", 576, 631, 14, IVORY, true)
	elif s.tick <= saved_until:
		_label("Run saved to user://forge_round.json", 576, 469, 15, IVORY, true)
	if s.outcome != "running":
		draw_rect(Rect2(0, 258, 1152, 134), SHADOW)
		_label("Cinders fade" if s.outcome == "won" else "Vigil ended", 576, 330, 56, GOLD, true, true)
		_label("R   Restart      P   Save run", 576, 364, 15, IVORY, true)

