class_name MaterialDef
extends RefCounted

## Shared definition for one material id. Cells store the id, `extra`, and velocity.
## Density, friction, gravity, terminal velocity, repose, and elasticity are stored.
## Fluids also store viscosity and spread. Collapse and flow rate are derived.
## Empty is not a material: `of(VAZIO)` is null.

enum Category { IMMOVABLE, MOBILE }
enum Subtype { NONE, GRAIN, FLUID }
enum Behavior { NONE, FIRE, CONDENSE, DISSIPATE, SOLIDIFY }

var category: int = Category.IMMOVABLE
var subtype: int = Subtype.NONE
var behavior: int = Behavior.NONE
var density: int = 0
var friction: int = 0
var gravity_scale: int = 0
var terminal_velocity: int = 0
var angle_of_repose: int = 0
var elasticity: int = 0
var viscosity: int = 0
var spread: int = 0

static var _table: Array = []


static func of(id: int) -> MaterialDef:
	if _table.is_empty():
		_fill()
	if id < 0 or id >= _table.size():
		return null
	return _table[id]


static func _fill() -> void:
	_table.resize(Materials.COUNT)
	_table[Materials.Id.PEDRA] = _immobile()
	_table[Materials.Id.TIJOLO] = _immobile()
	_table[Materials.Id.AREIA] = _grain(40, 0)
	_table[Materials.Id.NEVE] = _grain(20, 70)
	_table[Materials.Id.AGUA] = _fluid(30, 0, 100, 1, Behavior.NONE)
	_table[Materials.Id.FOGO] = _fluid(8, 0, 0, -1, Behavior.FIRE)
	_table[Materials.Id.VAPOR] = _fluid(5, 0, 70, -1, Behavior.CONDENSE)
	_table[Materials.Id.FUMACA] = _fluid(4, 0, 70, -1, Behavior.DISSIPATE)
	_table[Materials.Id.LAVA] = _fluid(50, 80, 100, 1, Behavior.SOLIDIFY)


static func _immobile() -> MaterialDef:
	var def := MaterialDef.new()
	def.category = Category.IMMOVABLE
	def.gravity_scale = 0
	return def


static func _grain(density: int, friction: int) -> MaterialDef:
	var def := MaterialDef.new()
	def.category = Category.MOBILE
	def.subtype = Subtype.GRAIN
	def.density = density
	def.friction = friction
	def.gravity_scale = 1
	def.terminal_velocity = 1
	def.angle_of_repose = 1
	def.elasticity = 0
	return def


static func _fluid(density: int, viscosity: int, spread: int, gravity_scale: int, behavior: int) -> MaterialDef:
	var def := MaterialDef.new()
	def.category = Category.MOBILE
	def.subtype = Subtype.FLUID
	def.behavior = behavior
	def.density = density
	def.viscosity = viscosity
	def.spread = spread
	def.gravity_scale = gravity_scale
	def.terminal_velocity = 1
	def.elasticity = 0
	return def


## Chance of a diagonal collapse when the pile is steeper than the angle of repose.
## Not stored: sand (friction 0) always slides, snow (friction 70) slides 30%.
func collapse_chance() -> int:
	return clampi(100 - friction, 0, 100)


## Chance of one lateral step after the vertical move and the diagonal failed.
## Not stored. Distance is always one cell.
func flow_chance() -> int:
	return clampi(spread * (100 - viscosity) / 100, 0, 100)
