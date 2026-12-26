extends Node3D
var count := 0
var presses := 0
var starts := 0
var releases := 0

func _physics_process(_delta: float) -> void:
	count += 1
	if Input.is_action_just_pressed("ui_accept"):
		starts += 1
	if Input.is_action_just_released("ui_accept"):
		releases += 1
	if Input.is_action_pressed("ui_accept"):
		presses += 1

func lab_state() -> Dictionary:
	return {"count":count, "presses":presses, "starts":starts, "releases":releases}
