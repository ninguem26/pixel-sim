class_name PhaseStyle
extends Object

## View-only colors for the 2×2 chunk checkerboard. The simulation does not read these.

const COUNT := 4


static func name_of(phase: int) -> String:
	match phase & 3:
		0:
			return "vermelho"
		1:
			return "verde"
		2:
			return "azul"
		_:
			return "amarelo"


static func color_of(phase: int) -> Color:
	match phase & 3:
		0:
			return Color(1.0, 0.353, 0.353)
		1:
			return Color(0.243, 0.878, 0.478)
		2:
			return Color(0.302, 0.549, 1.0)
		_:
			return Color(1.0, 0.847, 0.290)
