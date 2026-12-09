class_name GameRulesConfig
extends Resource

@export_range(1, 32, 1) var board_size: int = 8
@export_range(1, 8, 1) var tray_count: int = 3
@export_range(1, 9, 1) var min_piece_cells: int = 3
@export_range(1, 9, 1) var max_piece_cells: int = 5
## Default modes break on the first miss; collection rules use two setup moves.
@export_range(0, 5, 1) var combo_miss_tolerance: int = 0
@export_range(0, 1000, 1) var base_points_per_cell: int = 10
@export_range(0.0, 5.0, 0.1) var multiline_bonus_step: float = 0.5
@export_range(0, 1000, 1) var generation_attempts: int = 100
@export var shape_pool: Array = []
## Score at which the late pool (pruned ids + larger-piece bias) activates.
## Zero keeps every score on the ordinary pool.
@export_range(0, 100000, 1) var late_pool_score: int = 0
## Shape ids removed once late_pool_score is reached, mirroring the source
## game's late-game "remove the easy pieces" pool filter.
@export var late_remove_shape_ids: PackedStringArray = PackedStringArray()
## Multiplier per extra cell when sampling the late pool; 1.0 disables bias.
@export_range(1.0, 4.0, 0.1) var late_weight_bias: float = 1.0
## How many remaining pieces may be rerolled when a partial tray goes dead.
## Zero keeps the classic instant-failure rule.
@export_range(0, 3, 1) var dead_tray_replace_count: int = 0
## Classic/free draws follow the source game: sample the pool directly and
## only reroll pieces when the whole tray is dead, instead of certifying a
## complete three-piece solution. Adventure/collection keep certification.
@export var lite_tray_sampling: bool = false
## Restored Block Blast Lite classic rules: one point per placed cell, the
## 10 x combo clear formula, a fixed 2000-board opening pool consumed in
## order, and the 31-shape score-banded deck from ClassicDeck.
@export var competitor_classic: bool = false
## Whole-board clear bonus restored from the source game (300 points, live
## only after screen_clear_min_round completed rounds).
@export_range(0, 5000, 1) var screen_clear_bonus: int = 0
@export_range(0, 99, 1) var screen_clear_min_round: int = 5
## Restored first-round spice offer: with this probability the first regular
## tray of a classic run (empty board only) is a certified clear-friendly
## draw, matching the source game's ALGO_FILL_REPEAT injection.
@export_range(0.0, 1.0, 0.05) var first_round_spice_probability: float = 0.8
## Board weight guard restored from the source game: when the computed board
## weight leaves [370, 450] while above 100, inject a clear-friendly tray
## (the source's ALGO_SCORE algorithm).
@export var board_weight_guard: bool = true
@export_range(0.0, 1.0, 0.05) var board_weight_assist_probability: float = 1.0
## Near-death DDA restored from the source game's libtask layers: when fewer
## than near_death_min_playable tray pieces have a legal origin, redraw the
## whole tray up to near_death_rerolls times and keep the most playable draw.
@export_range(0, 4, 1) var near_death_rerolls: int = 2
@export_range(1, 3, 1) var near_death_min_playable: int = 2
## Free-cell count at or below which dead-piece replacements prefer small
## shapes (the source game's fallback block layer).
@export_range(0, 64, 1) var danger_free_cells: int = 18
## High combo limiter restored from LimitHighComboTrait: once the live combo
## reaches the threshold, the next tray prefers shapes whose best placement
## clears the fewest lines (the native statelessIdDowngrade behaviour).
@export var high_combo_limit_enabled: bool = true
@export_range(2, 30, 1) var high_combo_limit_threshold: int = 13
## Anti-refresh guard restored from TerminateRefreshScoreTrait: the same clear
## pattern repeated over this many consecutive clears forces one limiter tray
## and suppresses further farming assists.
@export var refresh_score_guard_enabled: bool = true
@export_range(2, 12, 1) var refresh_score_repeat_rounds: int = 6
@export_range(3, 24, 1) var refresh_score_window: int = 10
## Shapes the opening assist may use before opening_score_limit. Empty means
## the whole pool. Keeping this small preserves the bounded beam search.
@export var opening_shape_ids: PackedStringArray = PackedStringArray(
	["line3", "step3", "square4", "tee4", "corner5"]
)

## Palette order matches the source game's block color ids 1-7.
@export var palette: PackedColorArray = PackedColorArray([
	Color("#5370e6"),
	Color("#ebc13a"),
	Color("#9466d2"),
	Color("#f0832e"),
	Color("#ce3938"),
	Color("#50c449"),
	Color("#51c1ed")
])
@export var background_color: Color = Color("#38558f")
@export var board_color: Color = Color("#182443")
@export var empty_cell_color: Color = Color("#202b49")
@export var primary_color: Color = Color("#ffc94a")
@export var secondary_color: Color = Color("#4477f3")
@export var text_color: Color = Color("#edf7ff")

@export var placement_duration: float = 0.12
@export var clear_duration: float = 0.32
@export var rebound_duration: float = 0.20

func _init() -> void:
	# Keep directly instantiated configs equivalent to the shipped resource.
	if shape_pool.is_empty():
		shape_pool = _default_shape_definitions()

func _default_shape_definitions() -> Array:
	# 15 fixed-orientation shapes across 3-5 cells: three triominoes, eight
	# tetrominoes, four pentominoes. Orientation matters because MVP pieces
	# never rotate, so mirrored/rotated variants are distinct draws.
	return [
		_shape("line3", [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0)]),
		_shape("step3", [Vector2i(0, 0), Vector2i(0, 1), Vector2i(1, 1)]),
		_shape("line3v", [Vector2i(0, 0), Vector2i(0, 1), Vector2i(0, 2)]),
		_shape("square4", [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]),
		_shape("tee4", [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(1, 1)]),
		_shape("line4", [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 0)]),
		_shape("line4v", [Vector2i(0, 0), Vector2i(0, 1), Vector2i(0, 2), Vector2i(0, 3)]),
		_shape("l4", [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(0, 1)]),
		_shape("j4", [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(2, 1)]),
		_shape("s4", [Vector2i(1, 0), Vector2i(2, 0), Vector2i(0, 1), Vector2i(1, 1)]),
		_shape("z4", [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(2, 1)]),
		_shape("corner5", [Vector2i(0, 0), Vector2i(0, 1), Vector2i(0, 2), Vector2i(1, 2), Vector2i(2, 2)]),
		_shape("line5", [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 0), Vector2i(4, 0)]),
		_shape("plus5", [Vector2i(0, 1), Vector2i(1, 1), Vector2i(2, 1), Vector2i(1, 0), Vector2i(1, 2)]),
		_shape("p5", [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(0, 2)]),
	]

func _shape(identifier: String, local_cells: Array) -> ShapeDefinition:
	var definition := ShapeDefinition.new()
	definition.shape_id = identifier
	definition.cells.assign(local_cells)
	return definition

