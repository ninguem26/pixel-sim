class_name CellGrid
extends RefCounted

## Storage for the pixel grid and its active chunks.
## Simulation rules and the view both go through this object.
## A future physics bridge should wake regions with wake_rect() and write cells
## with write_cell(); it should not invent its own chunk state.
##
## y + 1 is down, matching the texture and the screen.

const WIDTH := 320
const HEIGHT := 180
const CHUNK_SIZE := 20
const PHASE_COUNT := 4

var chunks_x: int = 0
var chunks_y: int = 0
var chunk_count: int = 0

var material: PackedByteArray = PackedByteArray()
var extra: PackedByteArray = PackedByteArray()
## Lateral and vertical velocity, in sixteenths of a cell. Stored as signed
## bytes. Empty and immovable cells stay at zero. Writing velocity does not
## wake a chunk: a supported pixel with elasticity 0 must be able to sleep.
var vel_x: PackedByteArray = PackedByteArray()
var vel_y: PackedByteArray = PackedByteArray()
var active: PackedByteArray = PackedByteArray()
var changed: PackedByteArray = PackedByteArray()
var dirty: PackedInt32Array = PackedInt32Array()
var needs_full_redraw: bool = false

var _seen: PackedInt32Array = PackedInt32Array()
var _epoch: int = 1


func _init() -> void:
	assert(WIDTH % CHUNK_SIZE == 0)
	assert(HEIGHT % CHUNK_SIZE == 0)
	chunks_x = WIDTH / CHUNK_SIZE
	chunks_y = HEIGHT / CHUNK_SIZE
	chunk_count = chunks_x * chunks_y
	var cells := WIDTH * HEIGHT
	material.resize(cells)
	extra.resize(cells)
	vel_x.resize(cells)
	vel_y.resize(cells)
	_seen.resize(cells)
	active.resize(chunk_count)
	changed.resize(chunk_count)


func index_of(x: int, y: int) -> int:
	return y * WIDTH + x


func in_bounds(x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < WIDTH and y < HEIGHT


func material_at(x: int, y: int) -> int:
	return material[index_of(x, y)]


func extra_at(x: int, y: int) -> int:
	return extra[index_of(x, y)]


func get_vx(x: int, y: int) -> int:
	return _unpack_vel(vel_x[index_of(x, y)])


func get_vy(x: int, y: int) -> int:
	return _unpack_vel(vel_y[index_of(x, y)])


## Does not mark the chunk changed. Callers that move a pixel already write the cell.
func set_velocity(x: int, y: int, vx: int, vy: int) -> void:
	if not in_bounds(x, y):
		return
	var i := index_of(x, y)
	vel_x[i] = _pack_vel(vx)
	vel_y[i] = _pack_vel(vy)


func chunk_index(cx: int, cy: int) -> int:
	return cy * chunks_x + cx


func chunk_active(cx: int, cy: int) -> bool:
	if cx < 0 or cy < 0 or cx >= chunks_x or cy >= chunks_y:
		return false
	return active[chunk_index(cx, cy)] != 0


func active_count() -> int:
	var total := 0
	for flag in active:
		if int(flag) != 0:
			total += 1
	return total


func write_cell(x: int, y: int, mat: int, ex: int, wake_even_if_same: bool = false) -> void:
	if not in_bounds(x, y):
		return
	var i := index_of(x, y)
	var clamped := ex & 255
	var same := int(material[i]) == mat and int(extra[i]) == clamped
	if same and not wake_even_if_same:
		return
	if not same:
		material[i] = mat
		extra[i] = clamped
		mark_dirty(i)
	_touch(x, y)


func mark_dirty(i: int) -> void:
	if int(_seen[i]) == _epoch:
		return
	_seen[i] = _epoch
	dirty.append(i)


func begin_phase() -> void:
	changed.fill(0)


## `phase` is the chunk color that just ran. Only those chunks are judged.
## A chunk sleeps when its own color ran and nothing inside it changed.
## The other three colors are not required to pass through the chunk.
func end_phase(phase: int) -> void:
	var y_bit_match := (phase >> 1) & 1
	var x_bit_match := phase & 1
	for cy in chunks_y:
		if (cy & 1) != y_bit_match:
			continue
		for cx in chunks_x:
			if (cx & 1) != x_bit_match:
				continue
			var i := chunk_index(cx, cy)
			if int(active[i]) == 0:
				changed[i] = 0
				continue
			if int(changed[i]) != 0:
				changed[i] = 0
			else:
				active[i] = 0
				changed[i] = 0


func clear() -> void:
	material.fill(0)
	extra.fill(0)
	vel_x.fill(0)
	vel_y.fill(0)
	active.fill(0)
	changed.fill(0)
	dirty.clear()
	_bump_epoch()
	needs_full_redraw = true


func consume_dirty() -> PackedInt32Array:
	var out := dirty.duplicate()
	dirty.clear()
	_bump_epoch()
	return out


## Marks every chunk overlapping the rectangle as active, without changing cells.
## This is the hook a physics body would use when it overlaps the grid.
func wake_rect(x: int, y: int, w: int, h: int) -> void:
	if w <= 0 or h <= 0:
		return
	var x0 := maxi(0, x)
	var y0 := maxi(0, y)
	var x1 := mini(WIDTH - 1, x + w - 1)
	var y1 := mini(HEIGHT - 1, y + h - 1)
	if x0 > x1 or y0 > y1:
		return
	var cx0 := x0 / CHUNK_SIZE
	var cy0 := y0 / CHUNK_SIZE
	var cx1 := x1 / CHUNK_SIZE
	var cy1 := y1 / CHUNK_SIZE
	for cy in range(cy0, cy1 + 1):
		for cx in range(cx0, cx1 + 1):
			_activate(cx, cy, false)


func _touch(x: int, y: int) -> void:
	var cx := x / CHUNK_SIZE
	var cy := y / CHUNK_SIZE
	_activate(cx, cy, true)
	var local_x := x % CHUNK_SIZE
	var local_y := y % CHUNK_SIZE
	if local_x == 0:
		_activate(cx - 1, cy, false)
	elif local_x == CHUNK_SIZE - 1:
		_activate(cx + 1, cy, false)
	if local_y == 0:
		_activate(cx, cy - 1, false)
	elif local_y == CHUNK_SIZE - 1:
		_activate(cx, cy + 1, false)


func _activate(cx: int, cy: int, mark_changed: bool) -> void:
	if cx < 0 or cy < 0 or cx >= chunks_x or cy >= chunks_y:
		return
	var ci := chunk_index(cx, cy)
	active[ci] = 1
	if mark_changed:
		changed[ci] = 1


func _pack_vel(v: int) -> int:
	return clampi(v, -127, 127) & 255


func _unpack_vel(b: int) -> int:
	if b >= 128:
		return b - 256
	return b


func _bump_epoch() -> void:
	_epoch += 1
	if _epoch >= 0x7fffffff:
		_epoch = 1
		_seen.fill(0)
