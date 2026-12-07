class_name SimulationWorld
extends Node

## Facade the view (and, later, a Godot physics bridge) should use.
##
## PixelSimulation owns the cellular rules. This node owns the grid, runs one
## checkerboard phase per frame, and exposes paint, read, and wake_rect().
## The physics bridge is not implemented: a later version can move bodies in
## _physics_process and call set_cell() / wake_rect() here, without touching
## the checkerboard loop.

signal stepped(phase: int)

const BRUSH_RADIUS := 1

var grid: CellGrid
var rules: PixelSimulation


func _init() -> void:
	grid = CellGrid.new()
	rules = PixelSimulation.new(grid)


func _process(_delta: float) -> void:
	var ran := step()
	stepped.emit(ran)


func step() -> int:
	return rules.step()


func material_at(x: int, y: int) -> int:
	if not grid.in_bounds(x, y):
		return Materials.Id.VAZIO
	return grid.material_at(x, y)


func set_cell(x: int, y: int, id: int, extra: int = -1) -> void:
	if not grid.in_bounds(x, y):
		return
	var ex := extra
	if ex < 0:
		ex = rules.initial_extra(id)
	rules.forget_cell(x, y)
	grid.write_cell(x, y, id, ex, true)


func paint_brush(center: Vector2i, id: int, radius: int = BRUSH_RADIUS) -> void:
	_stamp(center.x, center.y, id, radius)


func paint_line(a: Vector2i, b: Vector2i, id: int, radius: int = BRUSH_RADIUS) -> void:
	var x0 := a.x
	var y0 := a.y
	var x1 := b.x
	var y1 := b.y
	var dx := absi(x1 - x0)
	var dy := -absi(y1 - y0)
	var sx := 1 if x0 < x1 else -1
	var sy := 1 if y0 < y1 else -1
	var err := dx + dy
	var guard := CellGrid.WIDTH + CellGrid.HEIGHT + 4
	while guard > 0:
		guard -= 1
		_stamp(x0, y0, id, radius)
		if x0 == x1 and y0 == y1:
			return
		var e2 := err * 2
		if e2 >= dy:
			err += dy
			x0 += sx
		if e2 <= dx:
			err += dx
			y0 += sy


func clear() -> void:
	grid.clear()
	rules.forget_all()


func wake_rect(x: int, y: int, w: int, h: int) -> void:
	grid.wake_rect(x, y, w, h)


func _stamp(cx: int, cy: int, id: int, radius: int) -> void:
	var r := maxi(0, radius)
	for y in range(cy - r, cy + r + 1):
		for x in range(cx - r, cx + r + 1):
			if not grid.in_bounds(x, y):
				continue
			var ex := 0
			if id != Materials.Id.VAZIO:
				ex = rules.initial_extra(id)
			rules.forget_cell(x, y)
			grid.write_cell(x, y, id, ex, true)
