extends SceneTree

## Headless checks for the pixel rules. Not part of the running scene.
##   godot --headless --path pixel-sim --script res://scripts/self_check.gd

var _failures: Array[String] = []
var _nodes: Array[Node] = []


func _init() -> void:
	var code := _run()
	quit(code)


func _run() -> int:
	print("Godot ", Engine.get_version_info().string)
	_check_colors()
	_check_chunk_phase()
	_check_bottom_up()
	_check_off_phase_and_fall()
	_check_slide_and_conflict()
	_check_density()
	_check_material_defs()
	_check_density_swaps()
	_check_static_and_sleep()
	_check_edge_wake_and_cross_chunk()
	_check_boundary_updates_once()
	_check_ownership_transfers()
	_check_water_flow()
	_check_fire_and_vapor()
	_check_velocity_and_fluids()
	_check_clear_and_wake_rect()
	_check_paint_line()
	for node in _nodes:
		node.free()
	_nodes.clear()
	if _failures.is_empty():
		print("SELF-CHECK OK")
		return 0
	print("SELF-CHECK FAILED: %d" % _failures.size())
	for msg in _failures:
		print(" - ", msg)
	return 1


func _make() -> SimulationWorld:
	var world := SimulationWorld.new()
	_nodes.append(world)
	return world


func _check_colors() -> void:
	_eq(PixelSimulation.chunk_color(0, 0), 0, "chunk color 0,0")
	_eq(PixelSimulation.chunk_color(1, 0), 1, "chunk color 1,0")
	_eq(PixelSimulation.chunk_color(0, 1), 2, "chunk color 0,1")
	_eq(PixelSimulation.chunk_color(1, 1), 3, "chunk color 1,1")
	_eq(PixelSimulation.chunk_color(4, 5), 2, "chunk color 4,5")


func _check_chunk_phase() -> void:
	# (11, 10) is an odd pixel, which used to be color 1. Its chunk (0, 0) is color 0.
	var odd := _make()
	odd.set_cell(11, 10, Materials.Id.AREIA, 0)
	odd.rules.phase = 1
	odd.step()
	_eq(odd.material_at(11, 10), Materials.Id.AREIA, "odd pixel stays on the wrong chunk color")
	_eq(odd.material_at(11, 11), Materials.Id.VAZIO, "odd pixel does not fall off-color")
	odd.rules.phase = 0
	odd.step()
	_eq(odd.material_at(11, 11), Materials.Id.AREIA, "odd pixel falls when its chunk color runs")

	# (30, 10) is an even pixel, which used to be color 0. Its chunk (1, 0) is color 1.
	var even := _make()
	even.set_cell(30, 10, Materials.Id.AREIA, 0)
	_true(even.grid.chunk_active(1, 0), "the other chunk is active")
	even.rules.phase = 0
	even.step()
	_eq(even.material_at(30, 10), Materials.Id.AREIA, "active chunk of another color does not move")
	even.rules.phase = 1
	even.step()
	_eq(even.material_at(30, 11), Materials.Id.AREIA, "that chunk moves on its own color")

	# Both pixel parities inside one chunk move on that chunk's single color.
	var both := _make()
	both.set_cell(10, 10, Materials.Id.AREIA, 0)
	both.set_cell(11, 10, Materials.Id.AREIA, 0)
	both.rules.phase = 0
	both.step()
	_eq(both.material_at(10, 11), Materials.Id.AREIA, "even pixel in the chunk moves")
	_eq(both.material_at(11, 11), Materials.Id.AREIA, "odd pixel in the same chunk moves too")


func _check_bottom_up() -> void:
	# Two grains in a walled shaft, two empty cells below. Bottom-up lets both
	# advance one row. A top-down pass would leave the upper grain stuck and a
	# second step would drop the lower grain two cells.
	var world := _make()
	for y in range(8, 15):
		world.set_cell(7, y, Materials.Id.PEDRA, 0)
		world.set_cell(9, y, Materials.Id.PEDRA, 0)
	world.set_cell(8, 10, Materials.Id.AREIA, 0)
	world.set_cell(8, 11, Materials.Id.AREIA, 0)
	world.rules.phase = 0
	world.step()
	_eq(world.material_at(8, 11), Materials.Id.AREIA, "upper grain falls into the vacated cell")
	_eq(world.material_at(8, 12), Materials.Id.AREIA, "lower grain moves first, one cell down")
	_eq(world.material_at(8, 10), Materials.Id.VAZIO, "top of the stack is empty")
	_eq(world.material_at(8, 13), Materials.Id.VAZIO, "lower grain is not double-stepped")


func _check_off_phase_and_fall() -> void:
	var world := _make()
	world.set_cell(10, 10, Materials.Id.AREIA, 0)
	world.rules.phase = 1
	world.step()
	_eq(world.material_at(10, 10), Materials.Id.AREIA, "sand waits for its color")
	_eq(world.material_at(10, 11), Materials.Id.VAZIO, "sand did not fall off-phase")
	world.rules.phase = 0
	world.step()
	_eq(world.material_at(10, 11), Materials.Id.AREIA, "sand falls on its color")
	_eq(world.material_at(10, 10), Materials.Id.VAZIO, "sand left its cell")


func _check_slide_and_conflict() -> void:
	var world := _make()
	world.set_cell(40, 12, Materials.Id.PEDRA, 0)
	world.set_cell(40, 11, Materials.Id.AREIA, 0)
	world.rules.phase = PixelSimulation.chunk_color(2, 0)
	world.rules.tick = 0
	world.step()
	_eq(world.material_at(39, 12), Materials.Id.AREIA, "sand slides down-left first")
	_eq(world.material_at(40, 11), Materials.Id.VAZIO, "sand left the blocked cell")

	var clash := _make()
	for x in [9, 10, 12, 13]:
		clash.set_cell(x, 11, Materials.Id.PEDRA, 0)
	clash.set_cell(10, 10, Materials.Id.AREIA, 0)
	clash.set_cell(12, 10, Materials.Id.AREIA, 0)
	clash.rules.phase = 0
	clash.rules.tick = 0
	clash.step()
	_eq(clash.material_at(11, 11), Materials.Id.AREIA, "one sand claims the shared diagonal")
	_eq(clash.material_at(12, 10), Materials.Id.AREIA, "the other sand stays")
	_eq(clash.material_at(10, 10), Materials.Id.VAZIO, "first sand moved")


func _check_density() -> void:
	var world := _make()
	for x in [9, 10, 11]:
		world.set_cell(x, 12, Materials.Id.PEDRA, 0)
	world.set_cell(9, 11, Materials.Id.PEDRA, 0)
	world.set_cell(11, 11, Materials.Id.PEDRA, 0)
	world.set_cell(10, 10, Materials.Id.AREIA, 0)
	world.set_cell(10, 11, Materials.Id.AGUA, 0)
	world.rules.phase = 0
	world.step()
	_eq(world.material_at(10, 11), Materials.Id.AREIA, "sand sinks through water")
	_eq(world.material_at(10, 10), Materials.Id.AGUA, "water swaps upward")

	var snow := _make()
	for x in range(10, 15):
		snow.set_cell(x, 12, Materials.Id.PEDRA, 0)
	snow.set_cell(10, 11, Materials.Id.PEDRA, 0)
	snow.set_cell(14, 11, Materials.Id.PEDRA, 0)
	snow.set_cell(11, 11, Materials.Id.AGUA, 1)
	snow.set_cell(12, 11, Materials.Id.AGUA, 1)
	snow.set_cell(13, 11, Materials.Id.AGUA, 1)
	snow.set_cell(12, 10, Materials.Id.NEVE, 0)
	snow.rules.phase = 0
	snow.step()
	_eq(snow.material_at(12, 10), Materials.Id.NEVE, "snow rests on water")
	_eq(snow.material_at(12, 11), Materials.Id.AGUA, "water stays under snow")


func _check_material_defs() -> void:
	var sand := MaterialDef.of(Materials.Id.AREIA)
	_eq(sand.category, MaterialDef.Category.MOBILE, "sand is mobile")
	_eq(sand.subtype, MaterialDef.Subtype.GRAIN, "sand is a grain")
	_eq(sand.density, 40, "sand density")
	_eq(sand.friction, 0, "sand friction")
	_eq(sand.gravity_scale, 1, "sand gravity")
	_eq(sand.terminal_velocity, 4, "sand terminal velocity")
	_eq(sand.angle_of_repose, 1, "sand angle of repose")
	_eq(sand.elasticity, 0, "sand elasticity")

	var snow := MaterialDef.of(Materials.Id.NEVE)
	_eq(snow.category, MaterialDef.Category.MOBILE, "snow is mobile")
	_eq(snow.subtype, MaterialDef.Subtype.GRAIN, "snow is a grain")
	_eq(snow.density, 20, "snow density")
	_eq(snow.friction, 70, "snow friction")
	_eq(snow.gravity_scale, 1, "snow gravity")
	_eq(snow.angle_of_repose, 1, "snow angle of repose")

	var water := MaterialDef.of(Materials.Id.AGUA)
	_eq(water.subtype, MaterialDef.Subtype.FLUID, "water is a fluid")
	_eq(water.behavior, MaterialDef.Behavior.NONE, "water has no special behavior")
	_eq(water.density, 30, "water density")
	_eq(water.viscosity, 0, "water viscosity")
	_eq(water.spread, 100, "water spread")
	_eq(water.gravity_scale, 1, "water gravity")
	_eq(water.terminal_velocity, 4, "water terminal velocity")
	_eq(water.elasticity, 0, "water elasticity")

	var fire := MaterialDef.of(Materials.Id.FOGO)
	_eq(fire.subtype, MaterialDef.Subtype.FLUID, "fire is a fluid")
	_eq(fire.behavior, MaterialDef.Behavior.FIRE, "fire behavior")
	_eq(fire.density, 8, "fire density")
	_eq(fire.viscosity, 0, "fire viscosity")
	_eq(fire.spread, 0, "fire spread")
	_eq(fire.gravity_scale, -1, "fire rises")
	_eq(fire.terminal_velocity, 4, "fire terminal velocity")

	var vapor := MaterialDef.of(Materials.Id.VAPOR)
	_eq(vapor.subtype, MaterialDef.Subtype.FLUID, "vapor is a fluid")
	_eq(vapor.behavior, MaterialDef.Behavior.CONDENSE, "vapor condenses")
	_eq(vapor.density, 5, "vapor density")
	_eq(vapor.viscosity, 0, "vapor viscosity")
	_eq(vapor.spread, 70, "vapor spread")
	_eq(vapor.gravity_scale, -1, "vapor rises")

	var smoke := MaterialDef.of(Materials.Id.FUMACA)
	_eq(smoke.subtype, MaterialDef.Subtype.FLUID, "smoke is a fluid")
	_eq(smoke.behavior, MaterialDef.Behavior.DISSIPATE, "smoke dissipates")
	_eq(smoke.density, 4, "smoke density")
	_eq(smoke.gravity_scale, -1, "smoke rises")
	_eq(smoke.spread, 70, "smoke spread")
	_eq(smoke.elasticity, 0, "smoke elasticity")

	var lava := MaterialDef.of(Materials.Id.LAVA)
	_eq(lava.subtype, MaterialDef.Subtype.FLUID, "lava is a fluid")
	_eq(lava.behavior, MaterialDef.Behavior.SOLIDIFY, "lava solidifies")
	_eq(lava.density, 50, "lava density")
	_eq(lava.viscosity, 80, "lava viscosity")
	_eq(lava.spread, 100, "lava spread")
	_eq(lava.gravity_scale, 1, "lava gravity")
	_eq(lava.elasticity, 0, "lava elasticity")
	_eq(lava.flow_chance(), 20, "lava flow rate is derived")
	_eq(water.flow_chance(), 100, "water flow rate is derived")
	_eq(sand.collapse_chance(), 100, "sand collapse is derived")
	_eq(snow.collapse_chance(), 30, "snow collapse is derived")

	var stone := MaterialDef.of(Materials.Id.PEDRA)
	_eq(stone.category, MaterialDef.Category.IMMOVABLE, "stone is immovable")
	_eq(stone.gravity_scale, 0, "stone has no gravity")
	var brick := MaterialDef.of(Materials.Id.TIJOLO)
	_eq(brick.category, MaterialDef.Category.IMMOVABLE, "brick is immovable")
	_eq(brick.gravity_scale, 0, "brick has no gravity")
	_eq(MaterialDef.of(Materials.Id.VAZIO), null, "empty has no material definition")


func _check_density_swaps() -> void:
	# Grain extra after a real move is the value the mover writes. Sand and snow
	# land with 0, so a lighter pixel initiating the swap would keep the grain's
	# original extra instead. Sand starts at 7 to show that overwrite.
	_assert_grain_sinks(Materials.Id.AREIA, 7, 0, Materials.Id.FOGO, 40, 39, "sand sinks through fire")
	_assert_grain_sinks(Materials.Id.AREIA, 7, 0, Materials.Id.VAPOR, 50, 49, "sand sinks through vapor")
	_assert_grain_sinks(Materials.Id.NEVE, 7, 0, Materials.Id.FOGO, 40, 39, "snow sinks through fire")
	_assert_water_enters(Materials.Id.FOGO, 40, "water swaps into fire")
	_assert_water_enters(Materials.Id.VAPOR, 50, "water swaps into vapor")
	_assert_fire_rises_through_vapor()
	_assert_blocked(Materials.Id.AREIA, 0, Materials.Id.PEDRA, "stone blocks sand")
	_assert_blocked(Materials.Id.AGUA, 1, Materials.Id.TIJOLO, "brick blocks water")
	_assert_vapor_is_not_pulled()


func _assert_grain_sinks(grain: int, start_extra: int, landed_extra: int, lower_id: int, lower_extra: int, after_extra: int, msg: String) -> void:
	var world := _make()
	world.set_cell(10, 10, grain, start_extra)
	world.set_cell(10, 11, lower_id, lower_extra)
	world.set_cell(10, 12, Materials.Id.PEDRA, 0)
	world.set_cell(9, 11, Materials.Id.PEDRA, 0)
	world.set_cell(11, 11, Materials.Id.PEDRA, 0)
	world.set_cell(9, 10, Materials.Id.PEDRA, 0)
	world.set_cell(11, 10, Materials.Id.PEDRA, 0)
	world.rules.phase = 0
	world.rules.tick = 0
	world.step()
	_eq(world.material_at(10, 11), grain, msg)
	_eq(world.grid.extra_at(10, 11), landed_extra, "%s writes the mover extra" % msg)
	_eq(world.material_at(10, 10), lower_id, "%s displaces the lighter pixel" % msg)
	_eq(world.grid.extra_at(10, 10), after_extra, "%s keeps the lighter pixel's ticked extra" % msg)


func _assert_water_enters(other: int, other_extra: int, msg: String) -> void:
	# Water is on the left, so it updates first and steps right into the
	# lighter pixel. Fire must not get a turn to boil that water.
	var world := _make()
	world.set_cell(10, 10, Materials.Id.AGUA, 1)
	world.set_cell(11, 10, other, other_extra)
	world.set_cell(9, 10, Materials.Id.PEDRA, 0)
	world.set_cell(10, 11, Materials.Id.PEDRA, 0)
	world.set_cell(9, 11, Materials.Id.PEDRA, 0)
	world.set_cell(11, 11, Materials.Id.PEDRA, 0)
	world.rules.phase = 0
	world.rules.tick = 0
	world.step()
	_eq(world.material_at(11, 10), Materials.Id.AGUA, msg)
	_eq(world.grid.extra_at(11, 10), 1, "%s keeps the water direction" % msg)
	_eq(world.material_at(10, 10), other, "%s displaces the lighter pixel" % msg)
	_eq(world.grid.extra_at(10, 10), other_extra, "%s does not update the displaced pixel" % msg)


func _assert_fire_rises_through_vapor() -> void:
	var world := _make()
	world.set_cell(10, 10, Materials.Id.VAPOR, 40)
	world.set_cell(10, 11, Materials.Id.FOGO, 80)
	world.rules.phase = 0
	world.step()
	_eq(world.material_at(10, 10), Materials.Id.FOGO, "fire rises through vapor")
	_eq(world.grid.extra_at(10, 10), 79, "fire loses one life as it enters vapor")
	_eq(world.material_at(10, 11), Materials.Id.VAPOR, "vapor swaps below the fire")
	_eq(world.grid.extra_at(10, 11), 40, "displaced vapor is not updated again")


func _assert_blocked(mover: int, mover_extra: int, wall: int, msg: String) -> void:
	var world := _make()
	world.set_cell(10, 10, mover, mover_extra)
	world.set_cell(10, 11, wall, 0)
	world.set_cell(9, 11, wall, 0)
	world.set_cell(11, 11, wall, 0)
	world.set_cell(9, 10, wall, 0)
	world.set_cell(11, 10, wall, 0)
	world.rules.phase = 0
	world.step()
	_eq(world.material_at(10, 10), mover, msg)
	_eq(world.material_at(10, 11), wall, "%s keeps the cell" % msg)


func _assert_vapor_is_not_pulled() -> void:
	var world := _make()
	world.set_cell(10, 19, Materials.Id.VAPOR, 40)
	world.set_cell(10, 20, Materials.Id.AREIA, 0)
	world.rules.phase = PixelSimulation.chunk_color(0, 1)
	world.step()
	_eq(world.material_at(10, 21), Materials.Id.AREIA, "sand below the seam still falls")
	_eq(world.material_at(10, 20), Materials.Id.VAZIO, "vapor is not pulled into the seam")
	_eq(world.material_at(10, 19), Materials.Id.VAPOR, "vapor stays in the upper chunk")
	_eq(world.grid.extra_at(10, 19), 40, "vapor in the other color does not tick")


func _check_static_and_sleep() -> void:
	var world := _make()
	world.set_cell(30, 12, Materials.Id.PEDRA, 0)
	world.set_cell(29, 12, Materials.Id.PEDRA, 0)
	world.set_cell(31, 12, Materials.Id.PEDRA, 0)
	world.set_cell(30, 11, Materials.Id.AREIA, 0)
	world.set_cell(30, 13, Materials.Id.TIJOLO, 0)
	_true(world.grid.chunk_active(1, 0), "paint wakes the chunk")
	_eq(PixelSimulation.chunk_color(1, 0), 1, "settled sand lives in a color-1 chunk")
	world.rules.phase = 0
	world.step()
	_true(world.grid.chunk_active(1, 0), "another color does not put the chunk to sleep")
	_eq(world.material_at(30, 11), Materials.Id.AREIA, "sand waits for its chunk color")
	world.rules.phase = 2
	world.step()
	world.rules.phase = 3
	world.step()
	_true(world.grid.chunk_active(1, 0), "the other three colors leave the chunk awake")
	world.rules.phase = 1
	world.step()
	_true(not world.grid.chunk_active(1, 0), "chunk sleeps after its own color with no change")
	_eq(world.material_at(30, 11), Materials.Id.AREIA, "settled sand stays")
	_eq(world.material_at(30, 12), Materials.Id.PEDRA, "stone stays")
	_eq(world.material_at(30, 13), Materials.Id.TIJOLO, "brick stays")

	var frozen := _make()
	var grid := frozen.grid
	var i := grid.index_of(10, 10)
	grid.material[i] = Materials.Id.AREIA
	grid.extra[i] = 0
	for _n in 8:
		frozen.step()
	_eq(frozen.material_at(10, 10), Materials.Id.AREIA, "sleeping chunk is not processed")


func _check_edge_wake_and_cross_chunk() -> void:
	var painted := _make()
	_true(not painted.grid.chunk_active(0, 1), "lower chunk starts asleep")
	painted.set_cell(10, 19, Materials.Id.AGUA, 0)
	_true(painted.grid.chunk_active(0, 1), "writing the chunk edge wakes the neighbor")

	var cross := _make()
	var grid := cross.grid
	var i := grid.index_of(10, 19)
	grid.material[i] = Materials.Id.AREIA
	grid.extra[i] = 0
	grid.active[grid.chunk_index(0, 0)] = 1
	cross.rules.phase = PixelSimulation.chunk_color(0, 0)
	_true(not grid.chunk_active(0, 1), "destination starts asleep")
	cross.step()
	_eq(cross.material_at(10, 20), Materials.Id.AREIA, "sand crosses into the next chunk")
	_true(grid.chunk_active(0, 1), "the write wakes the destination chunk")


func _check_boundary_updates_once() -> void:
	# Color 0 above color 2. The lower chunk starts asleep, with two empty rows
	# so a second scan would drop the grain again. Waking it must not do that.
	var fall := _make()
	var grid := fall.grid
	grid.material[grid.index_of(10, 19)] = Materials.Id.AREIA
	grid.active[grid.chunk_index(0, 0)] = 1
	fall.rules.phase = 0
	_true(not grid.chunk_active(0, 1), "lower color starts asleep")
	fall.step()
	_eq(fall.material_at(10, 20), Materials.Id.AREIA, "boundary grain moves one cell")
	_eq(fall.material_at(10, 19), Materials.Id.VAZIO, "boundary grain left its cell")
	_eq(fall.material_at(10, 21), Materials.Id.VAZIO, "woken chunk does not move the grain again")
	_eq(fall.rules.last_updated_tick[grid.index_of(10, 20)], fall.rules.tick, "crossing grain is stamped for this tick")
	_true(grid.chunk_active(0, 1), "the crossing wakes the other color")
	_eq(PixelSimulation.chunk_color(0, 1), 2, "the chunk below is a different color")

	var stack := _make()
	var cells := stack.grid
	for y in [17, 18, 19]:
		cells.material[cells.index_of(12, y)] = Materials.Id.AREIA
	cells.active[cells.chunk_index(0, 0)] = 1
	stack.rules.phase = 0
	stack.step()
	_eq(stack.material_at(12, 18), Materials.Id.AREIA, "top grain at the boundary advances one")
	_eq(stack.material_at(12, 19), Materials.Id.AREIA, "middle grain at the boundary advances one")
	_eq(stack.material_at(12, 20), Materials.Id.AREIA, "bottom grain crosses one cell")
	_eq(stack.material_at(12, 17), Materials.Id.VAZIO, "boundary stack leaves the old top empty")
	_eq(stack.material_at(12, 21), Materials.Id.VAZIO, "bottom grain is not double-stepped after the wake")

	var flow := _make()
	var wet := flow.grid
	for x in [18, 19, 20]:
		wet.material[wet.index_of(x, 16)] = Materials.Id.PEDRA
	wet.material[wet.index_of(18, 15)] = Materials.Id.PEDRA
	wet.material[wet.index_of(19, 15)] = Materials.Id.AGUA
	wet.extra[wet.index_of(19, 15)] = 1
	wet.active[wet.chunk_index(0, 0)] = 1
	flow.rules.phase = 0
	flow.rules.tick = 0
	flow.step()
	_eq(flow.material_at(20, 15), Materials.Id.AGUA, "water crosses one cell into the next color")
	_eq(flow.material_at(21, 15), Materials.Id.VAZIO, "water does not keep flowing in the woken chunk")
	_eq(flow.material_at(20, 16), Materials.Id.PEDRA, "water does not fall through the next floor")

	var steam := _make()
	var gas := steam.grid
	gas.material[gas.index_of(10, 20)] = Materials.Id.VAPOR
	gas.extra[gas.index_of(10, 20)] = 40
	gas.active[gas.chunk_index(0, 1)] = 1
	steam.rules.phase = PixelSimulation.chunk_color(0, 1)
	steam.step()
	_eq(steam.material_at(10, 19), Materials.Id.VAPOR, "vapor crosses up into the other color")
	_eq(steam.grid.extra_at(10, 19), 39, "vapor loses one life, not two")
	_eq(steam.material_at(10, 18), Materials.Id.VAZIO, "woken chunk above does not lift the vapor again")

	var diag := _make()
	var corner := diag.grid
	corner.material[corner.index_of(19, 20)] = Materials.Id.PEDRA
	corner.material[corner.index_of(19, 19)] = Materials.Id.AREIA
	corner.active[corner.chunk_index(0, 0)] = 1
	diag.rules.phase = 0
	diag.rules.tick = 0
	diag.step()
	_eq(diag.material_at(20, 20), Materials.Id.AREIA, "diagonal step lands in the corner chunk")
	_eq(diag.material_at(21, 21), Materials.Id.VAZIO, "corner chunk does not move the grain again")
	_eq(PixelSimulation.chunk_color(1, 1), 3, "the corner chunk is a different color")

func _check_ownership_transfers() -> void:
	# Lower color shifts its column. The grain above the seam is only read, so
	# the upper chunk stays where it is, and the vacated top cell is refilled.
	var seam := _make()
	var pile := seam.grid
	for y in range(16, 31):
		pile.material[pile.index_of(8, y)] = Materials.Id.AREIA
	pile.active[pile.chunk_index(0, 0)] = 1
	pile.active[pile.chunk_index(0, 1)] = 1
	seam.rules.phase = PixelSimulation.chunk_color(0, 1)
	seam.step()
	for y in range(16, 20):
		_eq(seam.material_at(8, y), Materials.Id.AREIA, "upper sand waits on the lower color (y=%d)" % y)
		_eq(int(seam.rules.last_updated_tick[pile.index_of(8, y)]), 0, "upper sand is not stamped on the lower color (y=%d)" % y)
	_eq(seam.material_at(8, 20), Materials.Id.AREIA, "chunk seam stays filled")
	_eq(seam.material_at(8, 19), Materials.Id.AREIA, "sand remains directly above the seam")
	_eq(seam.material_at(8, 21), Materials.Id.AREIA, "sand remains directly below the seam")
	_eq(seam.material_at(8, 31), Materials.Id.AREIA, "lower sand falls one cell on its own color")
	_eq(seam.material_at(8, 32), Materials.Id.VAZIO, "lower sand is not double-stepped")
	_eq(seam.rules.last_updated_tick[pile.index_of(8, 20)], seam.rules.tick, "seam entrant is stamped for this tick")
	_true(seam.grid.chunk_active(0, 0), "accepting the seam grain wakes the source chunk")
	# The source chunk drops the departed grain on its own color and the column
	# above falls one cell. Mass returns to the original 15.
	seam.step()
	seam.step()
	_eq(seam.material_at(8, 16), Materials.Id.VAZIO, "upper sand moves on its own color")
	_eq(seam.material_at(8, 17), Materials.Id.AREIA, "upper column follows on its own color")
	_eq(seam.material_at(8, 20), Materials.Id.AREIA, "seam stays filled after the source color")
	_eq(_count_sand(seam, 8, 0, 40), 15, "pending seam grain is released by the source chunk")

	var painted := _make()
	var hold := painted.grid
	for y in range(16, 31):
		hold.material[hold.index_of(8, y)] = Materials.Id.AREIA
	hold.active[hold.chunk_index(0, 0)] = 1
	hold.active[hold.chunk_index(0, 1)] = 1
	painted.rules.phase = PixelSimulation.chunk_color(0, 1)
	painted.step()
	painted.set_cell(8, 19, Materials.Id.TIJOLO, 0)
	painted.rules.phase = PixelSimulation.chunk_color(0, 0)
	painted.step()
	_eq(painted.material_at(8, 19), Materials.Id.TIJOLO, "paint on a transferred source is kept")

	# Two diagonal exits want one cell in the chunk below. Smaller x wins.
	var clash := _make()
	var cells := clash.grid
	for x in [9, 10, 12, 13]:
		cells.material[cells.index_of(x, 20)] = Materials.Id.PEDRA
	cells.material[cells.index_of(10, 19)] = Materials.Id.AREIA
	cells.material[cells.index_of(12, 19)] = Materials.Id.AREIA
	cells.active[cells.chunk_index(0, 0)] = 1
	clash.rules.phase = 0
	clash.rules.tick = 0
	clash.step()
	_eq(clash.material_at(11, 20), Materials.Id.AREIA, "contested cell accepts one pixel")
	_eq(clash.material_at(10, 19), Materials.Id.VAZIO, "smaller x leaves its origin")
	_eq(clash.material_at(12, 19), Materials.Id.AREIA, "rejected pixel stays at its origin")
	_eq(clash.material_at(11, 21), Materials.Id.VAZIO, "accepted pixel is not updated again this tick")
	_eq(clash.rules.last_updated_tick[cells.index_of(11, 20)], clash.rules.tick, "accepted pixel is stamped for this tick")

	# Straight down beats a diagonal into the same cell.
	var down := _make()
	var col := down.grid
	col.material[col.index_of(10, 19)] = Materials.Id.AREIA
	col.material[col.index_of(11, 19)] = Materials.Id.AREIA
	col.material[col.index_of(11, 20)] = Materials.Id.PEDRA
	col.material[col.index_of(12, 20)] = Materials.Id.PEDRA
	col.active[col.chunk_index(0, 0)] = 1
	down.rules.phase = 0
	down.rules.tick = 0
	down.step()
	_eq(down.material_at(10, 20), Materials.Id.AREIA, "straight down wins the contested cell")
	_eq(down.material_at(11, 19), Materials.Id.AREIA, "diagonal loser stays at its origin")
	_eq(down.material_at(10, 19), Materials.Id.VAZIO, "winning grain left its cell")
	_eq(down.material_at(10, 21), Materials.Id.VAZIO, "winning grain does not fall again this tick")

	# A walled column keeps crossing the seam without opening a row.
	var rain := _make()
	var shaft := rain.grid
	for y in range(14, 50):
		shaft.material[shaft.index_of(7, y)] = Materials.Id.PEDRA
		shaft.material[shaft.index_of(9, y)] = Materials.Id.PEDRA
	for y in range(16, 31):
		shaft.material[shaft.index_of(8, y)] = Materials.Id.AREIA
	shaft.active[shaft.chunk_index(0, 0)] = 1
	shaft.active[shaft.chunk_index(0, 1)] = 1
	rain.rules.phase = 0
	for _n in 16:
		rain.step()
		var mass := _count_material(rain, Materials.Id.AREIA)
		_true(mass == 15 or mass == 16, "walled column mass stays within one pending transfer (mass %d, phase %d)" % [mass, rain.rules.phase])
		_assert_no_seam_hole(rain, 8)


func _count_sand(world: SimulationWorld, x: int, y0: int, y1: int) -> int:
	var total := 0
	for y in range(y0, y1):
		if world.material_at(x, y) == Materials.Id.AREIA:
			total += 1
	return total


func _count_material(world: SimulationWorld, id: int) -> int:
	var total := 0
	for y in CellGrid.HEIGHT:
		for x in CellGrid.WIDTH:
			if world.material_at(x, y) == id:
				total += 1
	return total


func _assert_no_seam_hole(world: SimulationWorld, x: int) -> void:
	var y := CellGrid.CHUNK_SIZE
	while y < CellGrid.HEIGHT - 1:
		var above := world.material_at(x, y - 1)
		var here := world.material_at(x, y)
		var below := world.material_at(x, y + 1)
		if above == Materials.Id.AREIA and below == Materials.Id.AREIA:
			_eq(here, Materials.Id.AREIA, "no empty row at the chunk seam y=%d" % y)
		y += CellGrid.CHUNK_SIZE


func _check_water_flow() -> void:
	var world := _make()
	for x in range(6, 11):
		world.set_cell(x, 15, Materials.Id.PEDRA, 0)
	world.set_cell(8, 14, Materials.Id.AGUA, 1)
	world.rules.phase = 0
	world.step()
	_eq(world.material_at(9, 14), Materials.Id.AGUA, "water flows to the stored side")
	_eq(world.grid.extra_at(9, 14), 1, "water keeps its direction")
	_eq(world.material_at(8, 14), Materials.Id.VAZIO, "water left the source")


func _check_fire_and_vapor() -> void:
	var boil := _make()
	boil.set_cell(8, 8, Materials.Id.FOGO, 80)
	boil.set_cell(9, 8, Materials.Id.AGUA, 0)
	boil.rules.phase = 0
	boil.step()
	_eq(boil.material_at(9, 8), Materials.Id.VAPOR, "fire turns adjacent water into vapor")

	var dying := _make()
	dying.set_cell(16, 10, Materials.Id.FOGO, 1)
	dying.rules.phase = 0
	dying.step()
	_eq(dying.material_at(16, 10), Materials.Id.VAZIO, "fire dies when its life runs out")
	_eq(dying.material_at(16, 9), Materials.Id.VAZIO, "a dying fire does not keep rising")

	var steam := _make()
	steam.set_cell(18, 10, Materials.Id.VAPOR, 50)
	steam.rules.phase = 0
	steam.step()
	_eq(steam.material_at(18, 9), Materials.Id.VAPOR, "vapor rises")
	_eq(steam.grid.extra_at(18, 9), 49, "vapor life ticks down as it rises")

	var rain := _make()
	rain.set_cell(4, 4, Materials.Id.VAPOR, 1)
	rain.rules.phase = 0
	rain.step()
	_eq(rain.material_at(4, 4), Materials.Id.AGUA, "vapor condenses back into water")


func _check_velocity_and_fluids() -> void:
	var accel := _make()
	accel.set_cell(8, 10, Materials.Id.AREIA, 0)
	accel.rules.phase = 0
	accel.step()
	_eq(accel.material_at(8, 11), Materials.Id.AREIA, "first visit falls one cell")
	_eq(accel.grid.get_vy(8, 11), PixelSimulation.GRAVITY, "first visit keeps one cell of downward speed")
	accel.step()
	accel.step()
	accel.step()
	_eq(accel.material_at(8, 11), Materials.Id.AREIA, "speed waits while other chunk colors run")
	accel.step()
	_eq(accel.material_at(8, 13), Materials.Id.AREIA, "second visit falls two cells")
	_eq(accel.material_at(8, 11), Materials.Id.VAZIO, "second visit left the previous cell")
	_eq(accel.grid.get_vy(8, 13), 2 * PixelSimulation.GRAVITY, "gravity added another cell of speed")
	accel.step()
	accel.step()
	accel.step()
	accel.step()
	_eq(accel.material_at(8, 16), Materials.Id.AREIA, "third visit falls three cells")
	_eq(accel.grid.get_vy(8, 16), 3 * PixelSimulation.GRAVITY, "speed keeps growing until the terminal cap")

	var sand_def := MaterialDef.of(Materials.Id.AREIA)
	var saved_terminal := sand_def.terminal_velocity
	sand_def.terminal_velocity = 4
	var fall := _make()
	fall.set_cell(10, 8, Materials.Id.AREIA, 0)
	fall.set_cell(10, 11, Materials.Id.PEDRA, 0)
	# Three sixteenths already stored, plus one cell of gravity, capped at terminal 4.
	fall.grid.set_velocity(10, 8, 0, 3 * PixelSimulation.FRAC)
	fall.rules.phase = 0
	fall.step()
	sand_def.terminal_velocity = saved_terminal
	_eq(fall.material_at(10, 10), Materials.Id.AREIA, "grain falls more than one cell when velocity allows")
	_eq(fall.material_at(10, 8), Materials.Id.VAZIO, "grain left its start cell")
	_eq(fall.material_at(10, 9), Materials.Id.VAZIO, "grain does not stop after the first empty cell")
	_eq(fall.material_at(10, 11), Materials.Id.PEDRA, "stone stops the march")
	_eq(fall.material_at(10, 12), Materials.Id.VAZIO, "grain does not tunnel past stone")
	_eq(fall.grid.get_vy(10, 10), 0, "elasticity 0 zeroes vy when the march hits stone")

	var rest := _make()
	rest.set_cell(12, 11, Materials.Id.AREIA, 0)
	rest.set_cell(11, 12, Materials.Id.PEDRA, 0)
	rest.set_cell(12, 12, Materials.Id.PEDRA, 0)
	rest.set_cell(13, 12, Materials.Id.PEDRA, 0)
	rest.rules.phase = 0
	rest.step()
	_eq(rest.material_at(12, 11), Materials.Id.AREIA, "elasticity 0 does not bounce")
	_eq(rest.material_at(12, 10), Materials.Id.VAZIO, "bounced sand would occupy the cell above")
	_eq(rest.grid.get_vy(12, 11), 0, "supported sand keeps vy at zero")

	var pile := _make()
	for x in range(20, 90):
		pile.set_cell(x, 40, Materials.Id.PEDRA, 0)
	for dy in range(1, 8):
		pile.set_cell(30, 40 - dy, Materials.Id.AREIA, 0)
		pile.set_cell(70, 40 - dy, Materials.Id.NEVE, 0)
	for _i in 32:
		pile.step()
	var sand_top := _top_y(pile, Materials.Id.AREIA, 20, 50, 30, 41)
	var snow_top := _top_y(pile, Materials.Id.NEVE, 55, 90, 30, 41)
	var sand_width := _span_width(pile, Materials.Id.AREIA, 20, 50, 30, 41)
	var snow_width := _span_width(pile, Materials.Id.NEVE, 55, 90, 30, 41)
	_true(sand_width > snow_width, "sand spreads wider than snow (sand %d, snow %d)" % [sand_width, snow_width])
	_true(snow_top < sand_top, "snow holds a steeper pile (snow top %d, sand top %d)" % [snow_top, sand_top])

	var wet := _make()
	for x in range(0, 40):
		wet.set_cell(x, 16, Materials.Id.PEDRA, 0)
	wet.set_cell(8, 15, Materials.Id.AGUA, 1)
	for _i in 80:
		wet.step()
	var water_x := _max_x(wet, Materials.Id.AGUA, 0, 40, 10, 20)

	var magma := _make()
	for x in range(0, 40):
		magma.set_cell(x, 16, Materials.Id.PEDRA, 0)
	magma.set_cell(8, 15, Materials.Id.LAVA, 200)
	magma.grid.set_velocity(8, 15, PixelSimulation.FRAC, 0)
	for _i in 80:
		magma.step()
	var lava_x := _max_x(magma, Materials.Id.LAVA, 0, 40, 10, 20)
	_true(water_x - 8 > lava_x - 8, "water flows farther than lava (water x %d, lava x %d)" % [water_x, lava_x])

	var flame := _make()
	flame.set_cell(10, 10, Materials.Id.FOGO, 40)
	flame.set_cell(14, 10, Materials.Id.FUMACA, 1)
	flame.set_cell(16, 10, Materials.Id.FUMACA, 24)
	flame.rules.phase = 0
	flame.step()
	_eq(flame.material_at(10, 9), Materials.Id.FOGO, "fire rises")
	_eq(flame.grid.extra_at(10, 9), 39, "fire loses one life as it rises")
	_eq(flame.material_at(14, 10), Materials.Id.VAZIO, "smoke dissipates")
	_eq(flame.material_at(14, 9), Materials.Id.VAZIO, "dead smoke does not rise")
	_eq(flame.material_at(16, 9), Materials.Id.FUMACA, "smoke rises")
	_eq(flame.grid.extra_at(16, 9), 23, "smoke life ticks as it rises")

	var cool := _make()
	cool.set_cell(4, 6, Materials.Id.LAVA, 1)
	cool.set_cell(6, 6, Materials.Id.LAVA, 80)
	cool.set_cell(7, 6, Materials.Id.AGUA, 0)
	cool.set_cell(6, 7, Materials.Id.PEDRA, 0)
	cool.rules.phase = 0
	cool.step()
	_eq(cool.material_at(4, 6), Materials.Id.PEDRA, "lava solidifies when its heat runs out")
	_eq(cool.material_at(4, 7), Materials.Id.VAZIO, "fresh stone does not fall on the same visit")
	_eq(cool.material_at(6, 6), Materials.Id.PEDRA, "lava solidifies beside water")


func _check_clear_and_wake_rect() -> void:
	var world := _make()
	world.set_cell(3, 3, Materials.Id.AREIA, 0)
	world.clear()
	_eq(world.material_at(3, 3), Materials.Id.VAZIO, "clear empties the cell")
	_eq(world.grid.active_count(), 0, "clear puts every chunk to sleep")
	_true(world.grid.needs_full_redraw, "clear asks the view to redraw")
	world.wake_rect(0, 0, 25, 25)
	_true(world.grid.chunk_active(0, 0), "wake_rect wakes the first chunk")
	_true(world.grid.chunk_active(1, 1), "wake_rect covers the overlapping chunk")
	_true(not world.grid.chunk_active(2, 2), "wake_rect does not wake distant chunks")


func _check_paint_line() -> void:
	var world := _make()
	world.paint_line(Vector2i(0, 0), Vector2i(5, 0), Materials.Id.AREIA, 0)
	_eq(world.material_at(0, 0), Materials.Id.AREIA, "line paints the start")
	_eq(world.material_at(5, 0), Materials.Id.AREIA, "line paints the end")
	_eq(world.material_at(3, 0), Materials.Id.AREIA, "line paints the middle")


func _top_y(world: SimulationWorld, id: int, x0: int, x1: int, y0: int, y1: int) -> int:
	var top := y1
	for y in range(y0, y1):
		for x in range(x0, x1):
			if world.material_at(x, y) == id and y < top:
				top = y
	return top


func _span_width(world: SimulationWorld, id: int, x0: int, x1: int, y0: int, y1: int) -> int:
	var min_x := x1
	var max_x := x0 - 1
	for y in range(y0, y1):
		for x in range(x0, x1):
			if world.material_at(x, y) != id:
				continue
			if x < min_x:
				min_x = x
			if x > max_x:
				max_x = x
	if max_x < min_x:
		return 0
	return max_x - min_x + 1


func _max_x(world: SimulationWorld, id: int, x0: int, x1: int, y0: int, y1: int) -> int:
	var found := x0 - 1
	for y in range(y0, y1):
		for x in range(x0, x1):
			if world.material_at(x, y) == id and x > found:
				found = x
	return found


func _eq(got: Variant, want: Variant, msg: String) -> void:
	if got != want:
		_fail("%s (got %s, want %s)" % [msg, str(got), str(want)])
	else:
		print("ok: ", msg)


func _true(cond: bool, msg: String) -> void:
	if not cond:
		_fail(msg)
	else:
		print("ok: ", msg)


func _fail(msg: String) -> void:
	_failures.append(msg)
	print("FAIL: ", msg)
