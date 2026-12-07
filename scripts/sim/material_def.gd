class_name MaterialDef
extends RefCounted

## Shared definition for one material id. Cells store the id and `extra` only.
## This slice reads category, density, and gravity_scale. The other fields are
## the stored knobs; movement is still one cell and does not integrate them.
## Empty is not a material: `of(VAZIO)` is null.

enum Category { IMMOVABLE, MOBILE }
enum Subtype { NONE, GRAIN, FLUID }
enum Behavior { NONE, FIRE, CONDENSE }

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
