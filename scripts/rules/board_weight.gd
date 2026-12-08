class_name BoardWeight
extends RefCounted

## Exact port of Block Blast Lite BinaryBoard.getWeightValueObj for the 8x8
## board. ControlWeightTrait treats [370, 450] or <= 100 as healthy and
## injects a score algorithm whenever the weight leaves that window.

const PROBE_3X3: Array = [
	Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0),
	Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1),
	Vector2i(0, 2), Vector2i(1, 2), Vector2i(2, 2),
]
const PROBE_5X1: Array = [
	Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 0), Vector2i(4, 0),
]
const PROBE_1X5: Array = [
	Vector2i(0, 0), Vector2i(0, 1), Vector2i(0, 2), Vector2i(0, 3), Vector2i(0, 4),
]

static func compute(board: BoardRules) -> float:
	if board == null or board.size != 8:
		return 0.0
	var filled: Array = []
	for y in range(8):
		var row: Array = []
		for x in range(8):
			row.append(board.get_cell(x, y) >= 0)
		filled.append(row)
	var empty := 0
	var column_counts := [0, 0, 0, 0, 0, 0, 0, 0]
	var vertical_touches := [0, 0, 0, 0, 0, 0, 0, 0]
	var horizontal_pressure := 0
	for y in range(8):
		var row_count := 0
		var row_touches := 0
		for x in range(8):
			if filled[y][x]:
				row_count += 1
				column_counts[x] += 1
				continue
			empty += 1
			if x > 0 and filled[y][x - 1]:
				row_touches += 1
			if x < 7 and filled[y][x + 1]:
				row_touches += 1
			if y > 0 and filled[y - 1][x]:
				vertical_touches[x] += 1
			if y < 7 and filled[y + 1][x]:
				vertical_touches[x] += 1
		horizontal_pressure += row_count * row_touches
	var vertical_pressure := 0
	for x in range(8):
		vertical_pressure += column_counts[x] * vertical_touches[x]
	var pressure := float(horizontal_pressure + vertical_pressure)
	var fits_3x3 := float(_fit_count(board, PROBE_3X3))
	var fits_5x1 := float(_fit_count(board, PROBE_5X1))
	var fits_1x5 := float(_fit_count(board, PROBE_1X5))
	var bonus := fits_3x3 + 20.0 if fits_3x3 >= 3.0 else 2.0 * fits_3x3 + 10.0 + fits_5x1 / 3.0 + 3.0 + fits_1x5 / 3.0 + 3.0
	var gap := float(empty) - 32.0
	if empty >= 32:
		return 246.0 + pressure - bonus - gap * gap / 5.0
	if fits_3x3 > 0.0:
		return 246.0 + pressure - bonus + gap * gap / 5.0
	return 246.0 + pressure - bonus + gap * gap / 2.0

static func _fit_count(board: BoardRules, cells: Array) -> int:
	var piece := PieceData.new(Vector2i.ZERO, cells)
	return board.get_legal_origins(piece).size()
