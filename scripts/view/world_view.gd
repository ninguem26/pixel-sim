class_name WorldView
extends Control

## Draws the grid texture and the optional overlays. Mouse input is converted
## to cell coordinates and emitted; this node never changes the simulation.

signal stroke(cell: Vector2i, erase: bool, is_start: bool)

const _INVALID := Vector2i(-1, -1)

var _screen: TextureRect
var _image: Image
var _texture: ImageTexture
var _active_image: Image
var _active_texture: ImageTexture
var _shader_mat: ShaderMaterial
var _scale: int = 1
var _painting := false


func setup(grid: CellGrid) -> void:
	var bg := ColorRect.new()
	bg.color = Color("08090c")
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)

	_image = Image.create(CellGrid.WIDTH, CellGrid.HEIGHT, false, Image.FORMAT_RGBA8)
	_image.fill(Materials.color_of(Materials.Id.VAZIO))
	_texture = ImageTexture.create_from_image(_image)

	_active_image = Image.create(grid.chunks_x, grid.chunks_y, false, Image.FORMAT_RGBA8)
	_active_image.fill(Color.BLACK)
	_active_texture = ImageTexture.create_from_image(_active_image)

	var shader := load("res://shaders/overlay.gdshader") as Shader
	_shader_mat = ShaderMaterial.new()
	_shader_mat.shader = shader
	_shader_mat.set_shader_parameter("chunk_size", Vector2(CellGrid.CHUNK_SIZE, CellGrid.CHUNK_SIZE))
	_shader_mat.set_shader_parameter("active_map", _active_texture)
	_shader_mat.set_shader_parameter("show_grid", false)
	_shader_mat.set_shader_parameter("show_checker", false)
	_shader_mat.set_shader_parameter("phase", 0)
	for i in PhaseStyle.COUNT:
		var tint := PhaseStyle.color_of(i)
		_shader_mat.set_shader_parameter("color%d" % i, Vector3(tint.r, tint.g, tint.b))

	_screen = TextureRect.new()
	_screen.texture = _texture
	_screen.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_screen.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_screen.stretch_mode = TextureRect.STRETCH_SCALE
	_screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen.material = _shader_mat
	add_child(_screen)

	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_CROSS
	resized.connect(_layout_screen)
	call_deferred("_layout_screen")


func sync(grid: CellGrid) -> void:
	var redraw := grid.needs_full_redraw
	if redraw:
		_image.fill(Materials.color_of(Materials.Id.VAZIO))
		grid.needs_full_redraw = false
	var dirty := grid.consume_dirty()
	for index in dirty:
		var i := int(index)
		var x := i % CellGrid.WIDTH
		var y := i / CellGrid.WIDTH
		_image.set_pixel(x, y, Materials.color_of(grid.material[i], grid.extra[i], x, y))
	if redraw or dirty.size() > 0:
		_texture.update(_image)
	_upload_active(grid)


func set_show_grid(enabled: bool) -> void:
	_shader_mat.set_shader_parameter("show_grid", enabled)


func set_show_checker(enabled: bool) -> void:
	_shader_mat.set_shader_parameter("show_checker", enabled)


func set_phase(phase: int) -> void:
	_shader_mat.set_shader_parameter("phase", phase)


func cell_at(local: Vector2) -> Vector2i:
	if _screen == null or _scale <= 0:
		return _INVALID
	var p := (local - _screen.position) / float(_scale)
	var x := int(floor(p.x))
	var y := int(floor(p.y))
	if x < 0 or y < 0 or x >= CellGrid.WIDTH or y >= CellGrid.HEIGHT:
		return _INVALID
	return Vector2i(x, y)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index != MOUSE_BUTTON_LEFT and button.button_index != MOUSE_BUTTON_RIGHT:
			return
		if button.pressed:
			_painting = true
			var erase := button.button_index == MOUSE_BUTTON_RIGHT
			stroke.emit(cell_at(button.position), erase, true)
		else:
			_painting = false
		accept_event()
	elif event is InputEventMouseMotion and _painting:
		var motion := event as InputEventMouseMotion
		var erase := (motion.button_mask & MOUSE_BUTTON_MASK_RIGHT) != 0
		stroke.emit(cell_at(motion.position), erase, false)
		accept_event()


func _input(event: InputEvent) -> void:
	if not _painting:
		return
	if event is InputEventMouseButton and not event.pressed:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT or button.button_index == MOUSE_BUTTON_RIGHT:
			_painting = false


func _layout_screen() -> void:
	if _screen == null:
		return
	var avail := size
	if avail.x < 8.0 or avail.y < 8.0:
		return
	var sx := int(avail.x) / CellGrid.WIDTH
	var sy := int(avail.y) / CellGrid.HEIGHT
	_scale = sx if sx < sy else sy
	if _scale < 1:
		_scale = 1
	var dest := Vector2(CellGrid.WIDTH * _scale, CellGrid.HEIGHT * _scale)
	_screen.size = dest
	_screen.position = ((avail - dest) * 0.5).floor()


func _upload_active(grid: CellGrid) -> void:
	for cy in grid.chunks_y:
		for cx in grid.chunks_x:
			var on := int(grid.active[cy * grid.chunks_x + cx]) != 0
			_active_image.set_pixel(cx, cy, Color.WHITE if on else Color.BLACK)
	_active_texture.update(_active_image)
