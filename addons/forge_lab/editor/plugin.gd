@tool
extends EditorPlugin
## Optional bottom panel for humans reviewing agent-generated property edits.
## The headless adapter and runtime do not require plugin activation.

const Ops = preload("scene_ops.gd")
var panel: VBoxContainer
var input: CodeEdit
var output: CodeEdit
var approve: Button
var status: Label
var reviewed := ""

func _button(row: HBoxContainer, label: String, callback: Callable, info: String) -> Button:
	var control := Button.new()
	control.text = label
	control.tooltip_text = info
	control.pressed.connect(callback)
	row.add_child(control)
	return control

func _enter_tree() -> void:
	panel = VBoxContainer.new()
	panel.name = "ForgeLabReview"
	var row := HBoxContainer.new()
	panel.add_child(row)
	_button(row, "Inspect selection", _inspect, "Read the selected subtree, or the open scene if nothing is selected.")
	_button(row, "Preview", _preview, "Check a set-only request against the current unsaved scene.")
	approve = _button(row, "Apply with undo", _apply, "Apply as a single editor action. Saving the scene is a separate step.")
	approve.disabled = true
	status = Label.new()
	status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status.text = "Paste a request or inspect the scene"
	status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	row.add_child(status)
	_button(row, "Copy result", _copy, "Copy the JSON response to the clipboard.")
	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.custom_minimum_size.y = 220 * EditorInterface.get_editor_scale()
	panel.add_child(split)
	input = CodeEdit.new()
	output = CodeEdit.new()
	for edit in [input, output]:
		edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		edit.gutters_draw_line_numbers = true
		split.add_child(edit)
	input.placeholder_text = '{\n  "ops": [\n    {"op":"set", "path":"Camera3D", "property":"fov", "value":65}\n  ]\n}'
	input.text_changed.connect(_invalidate)
	output.editable = false
	output.placeholder_text = "Scene details, warnings and change previews appear here."
	scene_changed.connect(_scene_changed)
	add_control_to_bottom_panel(panel, "Forge Lab")

func _exit_tree() -> void:
	if scene_changed.is_connected(_scene_changed):
		scene_changed.disconnect(_scene_changed)
	if panel:
		remove_control_from_bottom_panel(panel)
		panel.queue_free()

func _scene_changed(_root: Node) -> void:
	_invalidate()
	output.text = ""

func _invalidate() -> void:
	reviewed = ""
	approve.disabled = true
	status.text = "Preview before applying"

func _show(data: Dictionary, title: String) -> void:
	status.text = data.get("error", title)
	status.tooltip_text = status.text
	output.text = JSON.stringify(data, "  ", false)

func _copy() -> void:
	if not output.text.is_empty():
		DisplayServer.clipboard_set(output.text)

func _inspect() -> void:
	_invalidate()
	var root := EditorInterface.get_edited_scene_root()
	if not root:
		_show({"error": "Open a scene first"}, "")
		return
	var scope := "."
	var selection := EditorInterface.get_selection().get_selected_nodes()
	if not selection.is_empty() and root.is_ancestor_of(selection[0]):
		scope = str(root.get_path_to(selection[0]))
	var report := Ops.inspect(root, {
		"scope": scope, "depth": 6, "fields": ["position", "rotation_degrees", "visible", "collision_layer", "collision_mask"]
	})
	report["scene"] = root.scene_file_path
	_show(report, "%d nodes • %d warnings" % [report.nodes.size(), report.diagnostics.size()])

func _prepare(plan: Array) -> Dictionary:
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		return {"error": "Open a scene first"}
	var parser := JSON.new()
	if parser.parse(input.text) != OK:
		return {"error": "Line %d • %s" % [parser.get_error_line(), parser.get_error_message()]}
	var req: Variant = parser.data
	if not req is Dictionary or not req.get("ops") is Array or req.ops.is_empty():
		return {"error": "Expected an object with a non-empty ops array"}
	if req.get("scene", root.scene_file_path) != root.scene_file_path:
		return {"error": "Request names a different scene"}
	if req.has("expected_sha256") and (not root.scene_file_path or req.expected_sha256 != FileAccess.get_sha256(root.scene_file_path)):
		return {"error": "File revision has changed"}
	var report := Ops.apply(root, req.ops, plan, true)
	report["scene"] = root.scene_file_path
	return report

func _signature(report: Dictionary, plan: Array) -> String:
	var ids: Array = []
	for step in plan:
		ids.append(step.node.get_instance_id())
		if step.old is Resource:
			ids.append(step.old.get_instance_id())
	return JSON.stringify([report, ids, input.text], "", true, true).sha256_text()

func _preview() -> void:
	_invalidate()
	var plan: Array = []
	var report := _prepare(plan)
	_show(report, "Review %d proposed changes" % plan.size())
	if not report.has("error"):
		reviewed = _signature(report, plan)
		approve.disabled = false

func _apply() -> void:
	var plan: Array = []
	var report := _prepare(plan)
	if report.has("error") or reviewed.is_empty() or reviewed != _signature(report, plan):
		_invalidate()
		_show(report, "Values changed. Preview again.")
		return
	_invalidate()
	var undo := get_undo_redo()
	undo.create_action("Forge Lab property edit", UndoRedo.MERGE_DISABLE, EditorInterface.get_edited_scene_root(), true)
	for step in plan:
		undo.add_do_property(step.node, step.key, step.new)
		undo.add_undo_property(step.node, step.key, step.old)
	undo.commit_action()
	_show(report, "Applied %d changes • undo available" % plan.size())
