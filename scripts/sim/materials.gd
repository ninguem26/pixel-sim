class_name Materials
extends Object

## Material ids for the pixel simulation. Colors are view data; the rules never read them.

enum Id {
	VAZIO,
	AREIA,
	NEVE,
	AGUA,
	PEDRA,
	TIJOLO,
	FOGO,
	VAPOR,
	FUMACA,
	LAVA,
}

const COUNT := 10


static func display_name(id: int) -> String:
	match id:
		Id.VAZIO:
			return "Vazio"
		Id.AREIA:
			return "Areia"
		Id.NEVE:
			return "Neve"
		Id.AGUA:
			return "Água"
		Id.PEDRA:
			return "Pedra"
		Id.TIJOLO:
			return "Tijolo"
		Id.FOGO:
			return "Fogo"
		Id.VAPOR:
			return "Vapor"
		Id.FUMACA:
			return "Fumaça"
		Id.LAVA:
			return "Lava"
		_:
			return "Vazio"


static func color_of(id: int, extra: int = 0, x: int = 0, y: int = 0) -> Color:
	match id:
		Id.AREIA:
			return _grain(Color("e2b657"), x, y)
		Id.NEVE:
			return _grain(Color("e7eef6"), x, y)
		Id.AGUA:
			return Color("2f78d0")
		Id.PEDRA:
			return _grain(Color("7d786f"), x, y)
		Id.TIJOLO:
			return _grain(Color("c2503a"), x, y)
		Id.FOGO:
			var hot := clampf(float(extra) / 140.0, 0.0, 1.0)
			return Color("c2410c").lerp(Color("ffe14a"), hot)
		Id.VAPOR:
			var dense := clampf(float(extra) / 160.0, 0.0, 1.0)
			return Color("9eb0bf").lerp(Color("e7eef5"), dense)
		Id.FUMACA:
			var fade := clampf(float(extra) / 80.0, 0.0, 1.0)
			return Color("5c656e").lerp(Color("c5ced6"), fade)
		Id.LAVA:
			var heat := clampf(float(extra) / 160.0, 0.0, 1.0)
			return Color("8a2a12").lerp(Color("ffb020"), heat)
		_:
			return Color("0e1218")


static func _grain(base: Color, x: int, y: int) -> Color:
	var n := (x * 13 + y * 7) & 3
	var amount := float(n) * 0.03
	if (n & 1) == 0:
		return base.lerp(Color.WHITE, amount)
	return base.lerp(Color.BLACK, amount)
