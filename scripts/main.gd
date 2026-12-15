extends Control

const WorldScript := preload("res://scripts/sim/simulation_world.gd")
const ViewScript := preload("res://scripts/view/world_view.gd")

var _world: SimulationWorld
var _view: WorldView
var _selected: int = Materials.Id.AREIA
var _last := Vector2i(-1, -1)
var _material_buttons: Array[Button] = []
var _grade: CheckButton
var _xadrez: CheckButton
var _phase_label: Label
var _phase_swatch: ColorRect
var _active_label: Label
var _brush_label: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = _build_theme()
	get_window().min_size = Vector2i(960, 600)

	_world = WorldScript.new()
	_world.name = "SimulationWorld"
	add_child(_world)
	_world.stepped.connect(_on_stepped)

	var background := ColorRect.new()
	background.color = Color("12141a")
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	background.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_bottom", 12)
	add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(column)

	column.add_child(_build_toolbar())

	var hint := Label.new()
	hint.text = "Botão esquerdo pinta, botão direito apaga. Teclas 1 a 9 e 0 escolhem o material. G alterna a grade, X alterna o xadrez, L limpa."
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_color_override("font_color", Color("b7c0ce"))
	column.add_child(hint)

	_view = ViewScript.new()
	_view.name = "WorldView"
	_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_view.custom_minimum_size = Vector2(CellGrid.WIDTH, CellGrid.HEIGHT)
	column.add_child(_view)
	_view.setup(_world.grid)
	_view.stroke.connect(_on_stroke)
	_apply_selection(_selected)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	if key.ctrl_pressed or key.alt_pressed or key.meta_pressed:
		return
	match key.keycode:
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9:
			_apply_selection(int(key.keycode) - KEY_1)
			get_viewport().set_input_as_handled()
		KEY_0:
			_apply_selection(Materials.Id.LAVA)
			get_viewport().set_input_as_handled()
		KEY_G:
			_grade.button_pressed = not _grade.button_pressed
			get_viewport().set_input_as_handled()
		KEY_X:
			_xadrez.button_pressed = not _xadrez.button_pressed
			get_viewport().set_input_as_handled()
		KEY_L:
			_on_clear()
			get_viewport().set_input_as_handled()


func _build_toolbar() -> Control:
	var panel := PanelContainer.new()
	var panel_style := StyleBoxFlat.new()
	panel_style.bg_color = Color("1a1f29")
	panel_style.set_corner_radius_all(8)
	panel_style.set_content_margin_all(10)
	panel.add_theme_stylebox_override("panel", panel_style)

	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 8)
	flow.add_theme_constant_override("v_separation", 8)
	panel.add_child(flow)

	var group := ButtonGroup.new()
	group.allow_unpress = false
	for id in Materials.COUNT:
		var button := Button.new()
		button.toggle_mode = true
		button.button_group = group
		button.text = Materials.display_name(id)
		var shortcut := str(id + 1)
		if id == Materials.Id.LAVA:
			shortcut = "0"
		button.tooltip_text = "%s (tecla %s)" % [Materials.display_name(id), shortcut]
		button.custom_minimum_size = Vector2(0, 34)
		button.toggled.connect(_on_material_toggled.bind(id))
		_style_material_button(button, id, id == _selected)
		flow.add_child(button)
		_material_buttons.append(button)

	_grade = CheckButton.new()
	_grade.text = "Grade"
	_grade.tooltip_text = "Mostra as bordas dos blocos e destaca os que estão ativos (tecla G)"
	_grade.toggled.connect(_on_grade)
	flow.add_child(_grade)

	_xadrez = CheckButton.new()
	_xadrez.text = "Xadrez"
	_xadrez.tooltip_text = "Pinta as 4 cores nas células da grade e destaca a cor que está executando (tecla X)"
	_xadrez.toggled.connect(_on_checker)
	flow.add_child(_xadrez)

	var clear_button := Button.new()
	clear_button.text = "Limpar"
	clear_button.tooltip_text = "Apaga o mundo (tecla L)"
	clear_button.pressed.connect(_on_clear)
	flow.add_child(clear_button)

	_phase_swatch = ColorRect.new()
	_phase_swatch.custom_minimum_size = Vector2(18, 18)
	_phase_swatch.color = PhaseStyle.color_of(0)
	_phase_swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
	flow.add_child(_phase_swatch)

	_phase_label = Label.new()
	_phase_label.text = "Fase 1/4 · vermelho"
	flow.add_child(_phase_label)

	_active_label = Label.new()
	_active_label.text = "Blocos ativos: 0"
	flow.add_child(_active_label)

	_brush_label = Label.new()
	_brush_label.text = "Pincel: Areia"
	flow.add_child(_brush_label)
	return panel


func _build_theme() -> Theme:
	var built := Theme.new()
	built.default_font_size = 15
	var ink := Color("e8edf5")
	built.set_color("font_color", "Label", ink)
	built.set_color("font_color", "Button", ink)
	built.set_color("font_hover_color", "Button", ink)
	built.set_color("font_pressed_color", "Button", Color.WHITE)
	built.set_color("font_color", "CheckButton", ink)
	built.set_color("font_hover_color", "CheckButton", Color.WHITE)
	built.set_color("font_pressed_color", "CheckButton", ink)
	return built


func _on_material_toggled(on: bool, id: int) -> void:
	if on:
		_apply_selection(id)


func _apply_selection(id: int) -> void:
	_selected = id
	for i in _material_buttons.size():
		var button := _material_buttons[i]
		var on := i == id
		button.set_pressed_no_signal(on)
		_style_material_button(button, i, on)
	_brush_label.text = "Pincel: %s" % Materials.display_name(id)


func _style_material_button(button: Button, id: int, selected: bool) -> void:
	var fill := Materials.color_of(id, 120, 1, 1)
	button.add_theme_stylebox_override("normal", _swatch_style(fill, selected, false))
	button.add_theme_stylebox_override("hover", _swatch_style(fill, true, true))
	button.add_theme_stylebox_override("pressed", _swatch_style(fill, true, false))
	button.add_theme_stylebox_override("focus", _swatch_style(fill, selected, false))
	var ink := _ink(fill)
	button.add_theme_color_override("font_color", ink)
	button.add_theme_color_override("font_hover_color", ink)
	button.add_theme_color_override("font_pressed_color", ink)
	button.add_theme_color_override("font_focus_color", ink)


func _swatch_style(fill: Color, selected: bool, hover: bool) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = fill.lightened(0.08) if hover else fill
	box.set_corner_radius_all(4)
	box.set_content_margin_all(8)
	box.set_border_width_all(2 if selected else 1)
	box.border_color = Color.WHITE if selected else Color(0, 0, 0, 0.45)
	return box


func _ink(fill: Color) -> Color:
	var luminance := fill.r * 0.299 + fill.g * 0.587 + fill.b * 0.114
	if luminance > 0.62:
		return Color(0.09, 0.09, 0.11)
	return Color(0.98, 0.98, 0.99)


func _on_grade(enabled: bool) -> void:
	_view.set_show_grid(enabled)


func _on_checker(enabled: bool) -> void:
	_view.set_show_checker(enabled)


func _on_clear() -> void:
	_world.clear()
	_last = Vector2i(-1, -1)
	_view.sync(_world.grid)
	_refresh_counts()


func _on_stroke(cell: Vector2i, erase: bool, is_start: bool) -> void:
	if cell.x < 0:
		_last = Vector2i(-1, -1)
		return
	var id := Materials.Id.VAZIO if erase else _selected
	if is_start or _last.x < 0:
		_world.paint_brush(cell, id)
	else:
		_world.paint_line(_last, cell, id)
	_last = cell
	_view.sync(_world.grid)
	_refresh_counts()


func _on_stepped(ran: int) -> void:
	_view.sync(_world.grid)
	_view.set_phase(ran)
	_phase_label.text = "Fase %d/4 · %s" % [ran + 1, PhaseStyle.name_of(ran)]
	_phase_swatch.color = PhaseStyle.color_of(ran)
	_refresh_counts()


func _refresh_counts() -> void:
	_active_label.text = "Blocos ativos: %d" % _world.grid.active_count()
