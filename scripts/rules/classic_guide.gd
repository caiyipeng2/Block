class_name ClassicGuide
extends RefCounted

## Restored from Block Blast Lite 1.5.46 ClassGuideInfo (usr_data_guide_1..3).
## Board values: 10 = empty cell, -1 = empty target slot, 1-7 = block color
## ids (color_id - 1 indexes the shipped palette).

const Deck = preload("res://scripts/rules/classic_deck.gd")

const STEPS: Array = [
	[
		[10, 10, 10, 5, 5, 5, 10, 10],
		[10, 10, 10, 4, 4, 4, 10, 10],
		[10, 10, 10, 2, 2, 2, 10, 10],
		[10, 10, 10, 6, 6, 6, 10, 10],
		[10, 10, 10, -1, -1, -1, 10, 10],
		[10, 10, 10, 7, 7, 7, 10, 10],
		[10, 10, 10, 1, 1, 1, 10, 10],
		[10, 10, 10, 3, 3, 3, 10, 10],
	],
	[
		[10, 10, 10, 10, 10, 10, 10, 10],
		[10, 10, 10, 10, 10, 10, 10, 10],
		[5, 4, -1, 2, 6, 7, 1, 3],
		[5, 4, -1, 2, 6, 7, 1, 3],
		[5, 4, -1, 2, 6, 7, 1, 3],
		[10, 10, 10, 10, 10, 10, 10, 10],
		[10, 10, 10, 10, 10, 10, 10, 10],
		[10, 10, 10, 10, 10, 10, 10, 10],
	],
	[
		[-1, -1, -1, 5, 5, -1, -1, -1],
		[-1, -1, -1, 5, 5, -1, -1, -1],
		[-1, -1, -1, 2, 2, -1, -1, -1],
		[5, 5, 2, -1, -1, 2, 5, 5],
		[5, 5, 2, -1, -1, 2, 5, 5],
		[-1, -1, -1, 2, 2, -1, -1, -1],
		[-1, -1, -1, 5, 5, -1, -1, -1],
		[-1, -1, -1, 5, 5, -1, -1, -1],
	],
]

## producerBlocks [-1, id, -1] and blocksColors per step: the guide tray only
## holds the middle piece (5 = 3x1, 4 = 1x3, 9 = 2x2 in deck shape ids).
const PIECE_SHAPE_IDS: Array = [5, 4, 9]
const PIECE_COLORS: Array = [4, 4, 1]

static func step_count() -> int:
	return STEPS.size()

static func board_cells(step: int, board_size: int) -> Array:
	var cells: Array = []
	if step < 0 or step >= STEPS.size() or board_size != 8:
		return cells
	var values: Array = STEPS[step]
	for y in range(8):
		for x in range(8):
			var value := int(values[y][x])
			if value >= 1 and value <= 7:
				cells.append({"x": x, "y": y, "color": value - 1})
	return cells

static func piece_for_step(step: int) -> PieceData:
	var index := clampi(step, 0, PIECE_SHAPE_IDS.size() - 1)
	var shape_id := int(PIECE_SHAPE_IDS[index])
	var piece := PieceData.new(Vector2i.ZERO, Deck.SHAPES[shape_id], "guide_%d" % step)
	piece.color_id = int(PIECE_COLORS[index]) - 1
	return piece
