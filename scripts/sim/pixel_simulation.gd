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
##
## Gravity is fixed-point (one sixteenth of a cell) and is added only on this
## visit. Down spends that velocity cell by cell, at most four steps, and stops
## on an immovable cell or on the chunk border. Up and sideways stay one step.

const FRAC := 16
const MAX_FALL_STEPS := 4
const GRAVITY := 16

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
	var vx: int
	var vy: int
	var swap_vx: int
	var swap_vy: int
	var restore_vx: int
	var restore_vy: int
	## Convert accepts the destination only while it still holds this id.
	## -1 means water, which is what boiling expects.
	var expect_id: int = -1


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
		Materials.Id.FUMACA:
			return 40 + int(_rand_u32() % 50)
		Materials.Id.LAVA:
			return 120 + int(_rand_u32() % 80)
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
	_grid.set_velocity(x, y, 0, 0)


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
				_grid.set_velocity(x, y, 0, 0)


func _update_cell(x: int, y: int) -> void:
	var i := _grid.index_of(x, y)
	if int(last_updated_tick[i]) == _now:
		return
	var id := _grid.material_at(x, y)
	var def := MaterialDef.of(id)
	if def == null or def.category != MaterialDef.Category.MOBILE:
		return
	if not _run_behavior(x, y, id, def):
		return
	if _grid.material_at(x, y) != id:
		return
	_integrate(x, y, id, def)


## Reactions first. False means the pixel was replaced or removed and must not
## move on this visit. The product is already stamped.
func _run_behavior(x: int, y: int, id: int, def: MaterialDef) -> bool:
	match def.behavior:
		MaterialDef.Behavior.FIRE:
			return _behave_fire(x, y)
		MaterialDef.Behavior.CONDENSE:
			return _behave_expire(x, y, id, true)
		MaterialDef.Behavior.DISSIPATE:
			return _behave_expire(x, y, id, false)
		MaterialDef.Behavior.SOLIDIFY:
			return _behave_lava(x, y)
		_:
			return true


func _behave_fire(x: int, y: int) -> bool:
	var life := _grid.extra_at(x, y)
	if life <= 0:
		_write_still(x, y, Materials.Id.VAZIO, 0)
		return false
	life = _boil(x, y, life) - 1
	if life <= 0:
		_write_still(x, y, Materials.Id.VAZIO, 0)
		return false
	_emit_smoke(x, y)
	_write(x, y, Materials.Id.FOGO, life)
	return true


## Vapor condenses into water. Smoke dissipates into empty. Neither keeps moving
## on the visit its life hits zero.
func _behave_expire(x: int, y: int, id: int, becomes_water: bool) -> bool:
	var life := _grid.extra_at(x, y) - 1
	if life <= 0:
		if becomes_water:
			_write_still(x, y, Materials.Id.AGUA, x & 1)
		else:
			_write_still(x, y, Materials.Id.VAZIO, 0)
		return false
	_write(x, y, id, life)
	return true


func _behave_lava(x: int, y: int) -> bool:
	if _touches(x, y, Materials.Id.AGUA):
		_write_still(x, y, Materials.Id.PEDRA, 0)
		return false
	var heat := _grid.extra_at(x, y) - 1
	if heat <= 0:
		_write_still(x, y, Materials.Id.PEDRA, 0)
		return false
	_write(x, y, Materials.Id.LAVA, heat)
	return true


func _touches(x: int, y: int, id: int) -> bool:
	var offsets: Array[Vector2i] = [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, -1), Vector2i(0, 1)]
	for offset in offsets:
		var nx := x + offset.x
		var ny := y + offset.y
		if _grid.in_bounds(nx, ny) and _grid.material_at(nx, ny) == id:
			return true
	return false


## Water is the flammable neighbor: it becomes vapor and the fire pays 24 life.
func _boil(x: int, y: int, life: int) -> int:
	var offsets: Array[Vector2i] = [
		Vector2i(0, -1), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(1, 0)
	]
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
			_write_still(nx, ny, Materials.Id.VAPOR, steam)
		else:
			var req := BorderMove.new()
			req.from = Vector2i(x, y)
			req.to = Vector2i(nx, ny)
			req.id = Materials.Id.VAPOR
			req.extra = steam
			req.kind = _CONVERT
			req.expect_id = Materials.Id.AGUA
			_outgoing.append(req)
		life -= 24
	return life


## One empty neighbor becomes smoke. The product is stamped and does not move
## until a later visit. Sides are tried before up, so the fire can still rise.
func _emit_smoke(x: int, y: int) -> void:
	var offsets: Array[Vector2i] = [Vector2i(-1, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	for offset in offsets:
		var nx := x + offset.x
		var ny := y + offset.y
		if not _grid.in_bounds(nx, ny):
			continue
		if _grid.material_at(nx, ny) != Materials.Id.VAZIO:
			continue
		var life := 40 + int(_rand_u32() % 40)
		if _same_chunk(x, y, nx, ny):
			_write_still(nx, ny, Materials.Id.FUMACA, life)
		else:
			var req := BorderMove.new()
			req.from = Vector2i(x, y)
			req.to = Vector2i(nx, ny)
			req.id = Materials.Id.FUMACA
			req.extra = life
			req.kind = _CONVERT
			req.expect_id = Materials.Id.VAZIO
			_outgoing.append(req)
		return


func _integrate(x: int, y: int, id: int, def: MaterialDef) -> void:
	var vx := _grid.get_vx(x, y)
	var vy := _grid.get_vy(x, y)
	vx = int(vx * (100 - def.friction) / 100)
	vy += GRAVITY * def.gravity_scale
	var limit := def.terminal_velocity * FRAC
	vy = clampi(vy, -limit, limit)
	_grid.set_velocity(x, y, vx, vy)
	# Grains do not keep a wait counter in extra. Sand always lands with 0.
	var carried := 0 if def.subtype == MaterialDef.Subtype.GRAIN else _grid.extra_at(x, y)
	if vy > 0:
		if _march_down(x, y, carried):
			return
		if def.elasticity == 0 and _blocked_step(x, y, 1):
			_grid.set_velocity(x, y, _grid.get_vx(x, y), 0)
		if def.subtype == MaterialDef.Subtype.GRAIN:
			_try_grain_slide(x, y, def)
		else:
			if _try_down_diagonals(x, y, carried):
				return
			_try_fluid_flow(x, y, id, def, carried)
	elif vy < 0:
		if _try_move(x, y, 0, -1, carried):
			return
		if _try_up_diagonals(x, y, carried):
			return
		if def.elasticity == 0 and _blocked_step(x, y, -1):
			_grid.set_velocity(x, y, _grid.get_vx(x, y), 0)
		_try_fluid_flow(x, y, id, def, carried)


## One cell of spread, and only when the diagonal is open (steeper than repose).
func _try_grain_slide(x: int, y: int, def: MaterialDef) -> bool:
	if def.angle_of_repose < 1:
		return false
	var chance := def.collapse_chance()
	if chance <= 0:
		return false
	if chance < 100 and int(_rand_u32() % 100) >= chance:
		return false
	return _try_down_diagonals(x, y, 0)


func _try_fluid_flow(x: int, y: int, id: int, def: MaterialDef, carried: int) -> bool:
	var chance := def.flow_chance()
	if chance <= 0:
		return false
	if chance < 100 and int(_rand_u32() % 100) >= chance:
		return false
	var dir := _flow_dir(x, y, id)
	if _try_move(x, y, dir, 0, carried):
		return true
	if id == Materials.Id.AGUA:
		var flip := 1 - (carried & 1)
		return _try_move(x, y, -dir, 0, flip)
	return _try_move(x, y, -dir, 0, carried)


func _flow_dir(x: int, y: int, id: int) -> int:
	var vx := _grid.get_vx(x, y)
	if vx > 0:
		return 1
	if vx < 0:
		return -1
	if id == Materials.Id.AGUA:
		return 1 if (_grid.extra_at(x, y) & 1) != 0 else -1
	return 1 if ((x + tick) & 1) != 0 else -1


## Spend the integer part of vy downward, one cell at a time. A single step uses
## the same move as before, so the column above still falls in this pass.
## More than one step is walked and written once at the landing cell. The march
## stops on a blocker, on a swap, and at the chunk border (one BorderMove).
func _march_down(x: int, y: int, carried: int) -> bool:
	var vy := _grid.get_vy(x, y)
	var budget := mini(int(vy / FRAC), MAX_FALL_STEPS)
	if budget <= 0:
		return false
	if budget == 1:
		return _try_move(x, y, 0, 1, carried)
	var id := _grid.material_at(x, y)
	var dest_y := y
	var walked := 0
	var hit := false
	while walked < budget:
		var ny := dest_y + 1
		if not _grid.in_bounds(x, ny):
			hit = true
			break
		if not _same_chunk(x, dest_y, x, ny):
			if walked > 0:
				var remain := vy - walked * FRAC
				_place_internal(x, y, dest_y, id, carried, remain)
				if _try_move(x, dest_y, 0, 1, carried):
					return true
				if _blocked_step(x, dest_y, 1) and _elasticity_zero(id):
					_zero_vy(x, dest_y)
				return true
			return _try_move(x, y, 0, 1, carried)
		var mode := _enter_mode(id, _grid.material_at(x, ny))
		if mode == 0:
			hit = true
			break
		if mode == 2:
			var steps := walked + 1
			_commit_swap(x, y, x, ny, id, carried, vy - steps * FRAC)
			return true
		dest_y = ny
		walked += 1
	if walked == 0:
		return false
	var landed := vy - walked * FRAC
	if hit and _elasticity_zero(id):
		landed = 0
	_place_internal(x, y, dest_y, id, carried, landed)
	return true


func _place_internal(x: int, from_y: int, to_y: int, id: int, extra: int, new_vy: int) -> void:
	var vx := _grid.get_vx(x, from_y)
	_write(x, to_y, id, extra)
	_grid.set_velocity(x, to_y, vx, new_vy)
	if to_y == from_y:
		return
	_write(x, from_y, Materials.Id.VAZIO, 0)
	_grid.set_velocity(x, from_y, 0, 0)
	_maybe_pull(x, from_y)


func _commit_swap(x: int, from_y: int, to_x: int, to_y: int, id: int, extra: int, new_vy: int) -> void:
	var dst := _grid.material_at(to_x, to_y)
	var dst_ex := _grid.extra_at(to_x, to_y)
	var dst_vx := _grid.get_vx(to_x, to_y)
	var dst_vy := _grid.get_vy(to_x, to_y)
	var src_vx := _grid.get_vx(x, from_y)
	_write(to_x, to_y, id, extra)
	_grid.set_velocity(to_x, to_y, src_vx, new_vy)
	_write(x, from_y, dst, dst_ex)
	_grid.set_velocity(x, from_y, dst_vx, dst_vy)


func _elasticity_zero(id: int) -> bool:
	var def := MaterialDef.of(id)
	return def != null and def.elasticity == 0


func _zero_vy(x: int, y: int) -> void:
	_grid.set_velocity(x, y, _grid.get_vx(x, y), 0)


func _blocked_step(x: int, y: int, dy: int) -> bool:
	var ny := y + dy
	if not _grid.in_bounds(x, ny):
		return true
	return _enter_mode(_grid.material_at(x, y), _grid.material_at(x, ny)) == 0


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
	var src_vx := _grid.get_vx(x, y)
	var src_vy := _grid.get_vy(x, y)
	var spent := _spent_vy(src, src_vy, dy)
	var dst_extra := _grid.extra_at(nx, ny)
	var dst_vx := _grid.get_vx(nx, ny)
	var dst_vy := _grid.get_vy(nx, ny)
	if _same_chunk(x, y, nx, ny):
		_write(nx, ny, src, new_extra)
		_grid.set_velocity(nx, ny, src_vx, spent)
		if mode == 1:
			_write(x, y, Materials.Id.VAZIO, 0)
			_grid.set_velocity(x, y, 0, 0)
			_maybe_pull(x, y)
		else:
			_write(x, y, dst, dst_extra)
			_grid.set_velocity(x, y, dst_vx, dst_vy)
		return true
	var req := BorderMove.new()
	req.from = Vector2i(x, y)
	req.to = Vector2i(nx, ny)
	req.id = src
	req.extra = new_extra
	req.kind = _MOVE
	req.vx = src_vx
	req.vy = spent
	req.restore_vx = src_vx
	req.restore_vy = src_vy
	if mode == 2:
		req.swap_id = dst
		req.swap_extra = _grid.extra_at(nx, ny)
		req.swap_vx = dst_vx
		req.swap_vy = dst_vy
	# Straight down into an empty neighbor cannot lose to another straight-down
	# request, so the source can be emptied now and the grains above still fall
	# in this pass. A rejected exit is put back. The march does not clear a
	# path that continues into the other chunk beyond this one step.
	if dx == 0 and dy > 0 and mode == 1:
		req.cleared = true
		_write(x, y, Materials.Id.VAZIO, 0)
		_grid.set_velocity(x, y, 0, 0)
	_outgoing.append(req)
	return true


func _spent_vy(id: int, vy: int, dy: int) -> int:
	var spent := vy - dy * FRAC
	var def := MaterialDef.of(id)
	if def == null or def.elasticity != 0:
		return spent
	if vy == 0:
		return 0
	if vy > 0 and spent < 0:
		return 0
	if vy < 0 and spent > 0:
		return 0
	return spent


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
	req.vx = _grid.get_vx(x, ny)
	req.vy = _grid.get_vy(x, ny)
	req.kind = _PULL
	_outgoing.append(req)


func _falls(id: int) -> bool:
	var def := MaterialDef.of(id)
	return def != null and def.category == MaterialDef.Category.MOBILE and def.gravity_scale > 0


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
		var want := move.expect_id
		if want < 0:
			want = Materials.Id.AGUA
		return dest == want
	if move.swap_id != 0:
		return dest == move.swap_id
	return dest == Materials.Id.VAZIO


func _commit(move: BorderMove) -> void:
	if move.kind == _CONVERT:
		_write_still(move.to.x, move.to.y, move.id, move.extra)
		return
	_write(move.to.x, move.to.y, move.id, move.extra)
	_grid.set_velocity(move.to.x, move.to.y, move.vx, move.vy)
	if move.kind == _PULL:
		if _grid.material_at(move.from.x, move.from.y) == move.id:
			_departed[_grid.index_of(move.from.x, move.from.y)] = 1
			_grid.wake_rect(move.from.x, move.from.y, 1, 1)
		return
	if move.swap_id != 0:
		_write(move.from.x, move.from.y, move.swap_id, move.swap_extra)
		_grid.set_velocity(move.from.x, move.from.y, move.swap_vx, move.swap_vy)
		return
	if not move.cleared:
		_write(move.from.x, move.from.y, Materials.Id.VAZIO, 0)
		_grid.set_velocity(move.from.x, move.from.y, 0, 0)


func _reject(move: BorderMove) -> void:
	if move.kind != _MOVE:
		return
	if move.cleared:
		if _grid.material_at(move.from.x, move.from.y) == Materials.Id.VAZIO:
			_write(move.from.x, move.from.y, move.id, move.extra)
			_grid.set_velocity(move.from.x, move.from.y, move.restore_vx, move.restore_vy)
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


func _write_still(x: int, y: int, mat: int, ex: int) -> void:
	_write(x, y, mat, ex)
	_grid.set_velocity(x, y, 0, 0)


func _rand_u32() -> int:
	var x := _rng & 0xFFFFFFFF
	x = (x ^ (x << 13)) & 0xFFFFFFFF
	x = (x ^ (x >> 17)) & 0xFFFFFFFF
	x = (x ^ (x << 5)) & 0xFFFFFFFF
	_rng = x
	return x
