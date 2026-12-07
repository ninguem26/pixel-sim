class_name PixelSimulation
extends RefCounted

## One checkerboard phase per step. The 2×2 color belongs to the chunk
## coordinate (chunk_x % 2, chunk_y % 2), not to the pixel. Only active chunks
## of the running color are processed. Inside a chunk, rows go bottom-up, left
## to right.
##
## A chunk writes its own cells during the scan and may only read a neighbor.
## A move into another chunk is queued. After the scan, one serial transfer
## lets each destination accept at most one pixel. A pixel written this tick,
## including one that just arrived, is stamped and skipped until a later tick.

const SNOW_DELAY := 2
const SNOW_SLIDE_PERCENT := 30
const VAPOR_SPREAD_PERCENT := 70

const _MOVE := 0
const _PULL := 1
const _CONVERT := 2

var phase: int = 0
var tick: int = 0
var last_updated_tick: PackedInt32Array = PackedInt32Array()

var _grid: CellGrid
var _rng: int = 0xA3C59AC3
var _now: int = 1
var _departed: PackedByteArray = PackedByteArray()
var _outgoing: Array = []
var _scanning: bool = false
var _sx0: int = 0
var _sy0: int = 0
var _sx1: int = -1
var _sy1: int = -1


class BorderMove:
	extends RefCounted
	var from: Vector2i
	var to: Vector2i
	var id: int
	var extra: int
	var kind: int
	var cleared: bool
	var swap_id: int
	var swap_extra: int


func _init(grid: CellGrid) -> void:
	_grid = grid
	var cells := CellGrid.WIDTH * CellGrid.HEIGHT
	last_updated_tick.resize(cells)
	_departed.resize(cells)


static func chunk_color(cx: int, cy: int) -> int:
	return (cx & 1) | ((cy & 1) << 1)


func step() -> int:
	var running := phase
	_now = tick + 1
	_outgoing.clear()
	_grid.begin_phase()
	_simulate(running)
	_resolve_transfers()
	_grid.end_phase(running)
	phase = (running + 1) % CellGrid.PHASE_COUNT
	tick += 1
	return running


func initial_extra(id: int) -> int:
	match id:
		Materials.Id.FOGO:
			return 80 + int(_rand_u32() % 70)
		Materials.Id.VAPOR:
			return 100 + int(_rand_u32() % 80)
		Materials.Id.AGUA:
			return int(_rand_u32() & 1)
		_:
			return 0


## Paint and erase drop ownership flags. A departed source must not swallow a
## later edit, and a painted pixel is free to move on the next tick.
func forget_cell(x: int, y: int) -> void:
	if not _grid.in_bounds(x, y):
		return
	var i := _grid.index_of(x, y)
	_departed[i] = 0
	last_updated_tick[i] = 0


func forget_all() -> void:
	_departed.fill(0)
	last_updated_tick.fill(0)
	_outgoing.clear()


func _simulate(running: int) -> void:
	var limit := CellGrid.CHUNK_SIZE
	for cy in _grid.chunks_y:
		for cx in _grid.chunks_x:
			if chunk_color(cx, cy) != running:
				continue
			if int(_grid.active[cy * _grid.chunks_x + cx]) == 0:
				continue
			_scan_chunk(cx, cy, limit)
	_scanning = false


func _scan_chunk(cx: int, cy: int, limit: int) -> void:
	var x0 := cx * limit
	var y0 := cy * limit
	_sx0 = x0
	_sy0 = y0
	_sx1 = x0 + limit - 1
	_sy1 = y0 + limit - 1
	_scanning = true
	_release_departures(x0, y0, limit)
	var y := _sy1
	while y >= y0:
		var x := x0
		while x <= _sx1:
			_update_cell(x, y)
			x += 1
		y -= 1


func _release_departures(x0: int, y0: int, limit: int) -> void:
	for y in range(y0, y0 + limit):
		for x in range(x0, x0 + limit):
			var i := _grid.index_of(x, y)
			if int(_departed[i]) == 0:
				continue
			_departed[i] = 0
			if _grid.material_at(x, y) != Materials.Id.VAZIO:
				_write(x, y, Materials.Id.VAZIO, 0)


func _update_cell(x: int, y: int) -> void:
	var i := _grid.index_of(x, y)
	if int(last_updated_tick[i]) == _now:
		return
	var id := _grid.material_at(x, y)
	match id:
		Materials.Id.AREIA:
			_update_sand(x, y)
		Materials.Id.NEVE:
			_update_snow(x, y)
		Materials.Id.AGUA:
			_update_water(x, y)
		Materials.Id.FOGO:
			_update_fire(x, y)
		Materials.Id.VAPOR:
			_update_vapor(x, y)
		_:
			pass


func _update_sand(x: int, y: int) -> void:
	if _pinned_by_heavier_above(x, y):
		return
	if _try_move(x, y, 0, 1, 0):
		return
	_try_down_diagonals(x, y, 0)


func _update_snow(x: int, y: int) -> void:
	var waiting := _grid.extra_at(x, y)
	if waiting > 0:
		_write(x, y, Materials.Id.NEVE, waiting - 1)
		return
	if _pinned_by_heavier_above(x, y):
		return
	if _try_move(x, y, 0, 1, SNOW_DELAY):
		return
	if int(_rand_u32() % 100) < SNOW_SLIDE_PERCENT:
		_try_down_diagonals(x, y, SNOW_DELAY)


func _update_water(x: int, y: int) -> void:
	if _pinned_by_heavier_above(x, y):
		return
	var bit := _grid.extra_at(x, y) & 1
	var dir := -1 if bit == 0 else 1
	if _try_move(x, y, 0, 1, bit):
		return
	if _try_down_diagonals(x, y, bit):
		return
	if _try_move(x, y, dir, 0, bit):
		return
	var flip := 1 - bit
	_try_move(x, y, -dir, 0, flip)


func _update_fire(x: int, y: int) -> void:
	var life := _grid.extra_at(x, y)
	if life <= 0:
		_write(x, y, Materials.Id.VAZIO, 0)
		return
	life = _boil(x, y, life) - 1
	if life <= 0:
		_write(x, y, Materials.Id.VAZIO, 0)
		return
	# Stay under a denser pixel so it can swap down into this cell. Boiling the
	# water above would erase it before that swap, and stepping aside would
	# leave the heavier pixel falling into the hole instead of displacing us.
	if _pinned_by_heavier_above(x, y):
		_write(x, y, Materials.Id.FOGO, life)
		return
	if _try_move(x, y, 0, -1, life):
		return
	if _try_up_diagonals(x, y, life):
		return
	_write(x, y, Materials.Id.FOGO, life)


func _update_vapor(x: int, y: int) -> void:
	var life := _grid.extra_at(x, y) - 1
	if life <= 0:
		_write(x, y, Materials.Id.AGUA, x & 1)
		return
	if _pinned_by_heavier_above(x, y):
		_write(x, y, Materials.Id.VAPOR, life)
		return
	if _try_move(x, y, 0, -1, life):
		return
	if _try_up_diagonals(x, y, life):
		return
	if int(_rand_u32() % 100) < VAPOR_SPREAD_PERCENT:
		var dir := -1 if ((x + tick) & 1) == 0 else 1
		if _try_move(x, y, dir, 0, life):
			return
		if _try_move(x, y, -dir, 0, life):
			return
	_write(x, y, Materials.Id.VAPOR, life)


## Side neighbors only. Vertical water has to stay water so a denser pixel can
## swap through this fire; boiling it first turns the swap into fire rising
## through fresh vapor.
func _boil(x: int, y: int, life: int) -> int:
	var offsets: Array[Vector2i] = [Vector2i(-1, 0), Vector2i(1, 0)]
	for offset in offsets:
		if life <= 0:
			break
		var nx := x + offset.x
		var ny := y + offset.y
		if not _grid.in_bounds(nx, ny):
			continue
		if _grid.material_at(nx, ny) != Materials.Id.AGUA:
			continue
		var steam := 70 + int(_rand_u32() % 50)
		if _same_chunk(x, y, nx, ny):
			_write(nx, ny, Materials.Id.VAPOR, steam)
		else:
			var req := BorderMove.new()
			req.from = Vector2i(x, y)
			req.to = Vector2i(nx, ny)
			req.id = Materials.Id.VAPOR
			req.extra = steam
			req.kind = _CONVERT
			_outgoing.append(req)
		life -= 24
	return life


func _try_down_diagonals(x: int, y: int, new_extra: int) -> bool:
	var left_first := ((x + tick) & 1) == 0
	if left_first:
		if _try_move(x, y, -1, 1, new_extra):
			return true
		return _try_move(x, y, 1, 1, new_extra)
	if _try_move(x, y, 1, 1, new_extra):
		return true
	return _try_move(x, y, -1, 1, new_extra)


func _try_up_diagonals(x: int, y: int, new_extra: int) -> bool:
	var left_first := ((x + tick) & 1) == 0
	if left_first:
		if _try_move(x, y, -1, -1, new_extra):
			return true
		return _try_move(x, y, 1, -1, new_extra)
	if _try_move(x, y, 1, -1, new_extra):
		return true
	return _try_move(x, y, -1, -1, new_extra)


## Returns 1 to move into vazio, 2 to swap, 0 to stay blocked.
## Only a denser mobile swaps into a lighter mobile. An immovable cell blocks.
func _enter_mode(src: int, dst: int) -> int:
	if dst == Materials.Id.VAZIO:
		return 1
	var dst_def := MaterialDef.of(dst)
	if dst_def == null or dst_def.category == MaterialDef.Category.IMMOVABLE:
		return 0
	var src_def := MaterialDef.of(src)
	if src_def == null or src_def.category != MaterialDef.Category.MOBILE:
		return 0
	if src_def.density > dst_def.density:
		return 2
	return 0


func _try_move(x: int, y: int, dx: int, dy: int, new_extra: int) -> bool:
	var nx := x + dx
	var ny := y + dy
	if not _grid.in_bounds(nx, ny):
		return false
	var src := _grid.material_at(x, y)
	var dst := _grid.material_at(nx, ny)
	var mode := _enter_mode(src, dst)
	if mode == 0:
		return false
	if _same_chunk(x, y, nx, ny):
		var dst_extra := _grid.extra_at(nx, ny)
		_write(nx, ny, src, new_extra)
		if mode == 1:
			_write(x, y, Materials.Id.VAZIO, 0)
			_maybe_pull(x, y)
		else:
			_write(x, y, dst, dst_extra)
		return true
	var req := BorderMove.new()
	req.from = Vector2i(x, y)
	req.to = Vector2i(nx, ny)
	req.id = src
	req.extra = new_extra
	req.kind = _MOVE
	if mode == 2:
		req.swap_id = dst
		req.swap_extra = _grid.extra_at(nx, ny)
	# Straight down into an empty neighbor cannot lose to another straight-down
	# request, so the source can be emptied now and the grains above still fall
	# in this pass. A rejected exit is put back.
	if dx == 0 and dy > 0 and mode == 1:
		req.cleared = true
		_write(x, y, Materials.Id.VAZIO, 0)
	_outgoing.append(req)
	return true


## The top row just emptied. Read the grain above (it belongs to the other
## color) and ask to copy it down. The source stays put until its own color
## drops the departed flag, so this phase does not simulate that chunk.
func _maybe_pull(x: int, y: int) -> void:
	if y <= 0 or y % CellGrid.CHUNK_SIZE != 0:
		return
	if _grid.material_at(x, y) != Materials.Id.VAZIO:
		return
	var ny := y - 1
	if not _grid.in_bounds(x, ny):
		return
	var above := _grid.material_at(x, ny)
	if not _falls(above):
		return
	var i := _grid.index_of(x, ny)
	if int(_departed[i]) != 0:
		return
	var req := BorderMove.new()
	req.from = Vector2i(x, ny)
	req.to = Vector2i(x, y)
	req.id = above
	req.extra = _grid.extra_at(x, ny)
	req.kind = _PULL
	_outgoing.append(req)


func _falls(id: int) -> bool:
	var def := MaterialDef.of(id)
	return def != null and def.category == MaterialDef.Category.MOBILE and def.gravity_scale > 0


## Bottom-up freefall otherwise lets the lower pixel leave, and the heavier one
## only follows into the hole. Staying makes this pass a real displacement.
func _pinned_by_heavier_above(x: int, y: int) -> bool:
	if y <= 0:
		return false
	var above := MaterialDef.of(_grid.material_at(x, y - 1))
	var here := MaterialDef.of(_grid.material_at(x, y))
	if above == null or here == null:
		return false
	if above.category != MaterialDef.Category.MOBILE:
		return false
	return above.density > here.density


func _resolve_transfers() -> void:
	_outgoing.sort_custom(func(a: BorderMove, b: BorderMove) -> bool: return _comes_first(a, b))
	var claimed := {}
	for move in _outgoing:
		var border: BorderMove = move
		var key := border.to.y * CellGrid.WIDTH + border.to.x
		if claimed.has(key) or not _dest_open(border):
			_reject(border)
			continue
		claimed[key] = true
		_commit(border)
	_outgoing.clear()


## Straight down wins, then any other vertical, then diagonals. Inside a rank,
## the lower source (larger y) wins, then the smaller x.
func _comes_first(a: BorderMove, b: BorderMove) -> bool:
	var a_rank := _rank(a)
	var b_rank := _rank(b)
	if a_rank != b_rank:
		return a_rank < b_rank
	if a.from.y != b.from.y:
		return a.from.y > b.from.y
	if a.from.x != b.from.x:
		return a.from.x < b.from.x
	if a.to.y != b.to.y:
		return a.to.y < b.to.y
	return a.to.x < b.to.x


func _rank(move: BorderMove) -> int:
	if move.kind == _CONVERT:
		return 3
	var dx := absi(move.to.x - move.from.x)
	var dy := move.to.y - move.from.y
	if dx == 0 and dy > 0:
		return 0
	if dx == 0:
		return 1
	return 2


func _dest_open(move: BorderMove) -> bool:
	var dest := _grid.material_at(move.to.x, move.to.y)
	if move.kind == _CONVERT:
		return dest == Materials.Id.AGUA
	if move.swap_id != 0:
		return dest == move.swap_id
	return dest == Materials.Id.VAZIO


func _commit(move: BorderMove) -> void:
	if move.kind == _CONVERT:
		_write(move.to.x, move.to.y, move.id, move.extra)
		return
	_write(move.to.x, move.to.y, move.id, move.extra)
	if move.kind == _PULL:
		if _grid.material_at(move.from.x, move.from.y) == move.id:
			_departed[_grid.index_of(move.from.x, move.from.y)] = 1
			_grid.wake_rect(move.from.x, move.from.y, 1, 1)
		return
	if move.swap_id != 0:
		_write(move.from.x, move.from.y, move.swap_id, move.swap_extra)
		return
	if not move.cleared:
		_write(move.from.x, move.from.y, Materials.Id.VAZIO, 0)


func _reject(move: BorderMove) -> void:
	if move.kind != _MOVE:
		return
	if move.cleared:
		if _grid.material_at(move.from.x, move.from.y) == Materials.Id.VAZIO:
			_write(move.from.x, move.from.y, move.id, move.extra)
		return
	_grid.write_cell(move.from.x, move.from.y, move.id, move.extra, true)


func _same_chunk(x: int, y: int, nx: int, ny: int) -> bool:
	var size := CellGrid.CHUNK_SIZE
	return x / size == nx / size and y / size == ny / size


func _write(x: int, y: int, mat: int, ex: int) -> void:
	if _scanning and (x < _sx0 or x > _sx1 or y < _sy0 or y > _sy1):
		push_error("chunk wrote outside its own cells at %d,%d" % [x, y])
		return
	_grid.write_cell(x, y, mat, ex)
	if mat != Materials.Id.VAZIO and _grid.in_bounds(x, y):
		last_updated_tick[_grid.index_of(x, y)] = _now


func _rand_u32() -> int:
	var x := _rng & 0xFFFFFFFF
	x = (x ^ (x << 13)) & 0xFFFFFFFF
	x = (x ^ (x >> 17)) & 0xFFFFFFFF
	x = (x ^ (x << 5)) & 0xFFFFFFFF
	_rng = x
	return x
