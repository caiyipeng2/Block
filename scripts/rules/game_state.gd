class_name GameState
extends RefCounted

const TutorialTrayBuilder = preload("res://scripts/rules/tutorial_tray_builder.gd")
const ModeCatalog = preload("res://scripts/modes/mode_catalog.gd")
const CollectionTraySupplier = preload("res://scripts/rules/collection_tray_supplier.gd")
const OpeningTraySupplier = preload("res://scripts/rules/opening_tray_supplier.gd")
const ClassicGuide = preload("res://scripts/rules/classic_guide.gd")
const BoardWeight = preload("res://scripts/rules/board_weight.gd")
const OPENING_ASSIST_SCORE_LIMIT := 1500
const TARGET_KINDS := ["blue_diamond", "gold_gem", "yellow_star", "red_star", "purple_gem"]

enum Status { PLAYING, GAME_OVER, LEVEL_COMPLETE }

var rules_config: GameRulesConfig
var board: BoardRules
var remaining_pieces: Array[PieceData] = []
var scoring: Scoring
var generator: RoundGenerator
var status: Status = Status.PLAYING
var round_index: int = 0
var total_cleared_lines: int = 0
var total_placed_cells: int = 0
var total_cleared_cells: int = 0
var total_moves: int = 0
var generation_diagnostics: Dictionary = {}
## Breakdown of the most recent legal placement. Invalid moves do not overwrite it.
var last_placement_points: int = 0
var last_clear_points: int = 0
var last_clear_lines: int = 0
var mode := "free"
var level_id := 0
var target_score := 0
## Physical markers may outnumber the remaining collection quota.
var objective_type := "score"
var target_cells: Dictionary = {}
var target_total := 0
var target_collected := 0
var target_counts: Dictionary = {}
var target_collected_counts: Dictionary = {}
var target_remaining_counts: Dictionary = {}
var difficulty_label := ""
var retry_assist_strength := 0.0
var revive_used := false
## Classic first-run guide (restored 3-step tutorial): active while the step
## index is 0..2, then 3 marks completion and the endless run continues.
var classic_guide_active := false
var classic_guide_step := -1
## Restored DDA assists: first-round spice offer (FirstRoundSpiceOfferTrait),
## revive rescue and the board-weight guard (ControlWeightTrait).
var spice_triggered := false
var spice_trigger_move := -1
var revive_rescue_pending := false
var _spice_offer_pending := false
var _spice_probability := 0.0
## Restored anti-farm/anti-combo guards (LimitHighComboTrait / TerminateRefreshScoreTrait).
var _clear_signatures: Array[String] = []
var _refresh_guard_pending := false
var high_combo_limited_trays := 0
var refresh_guard_trays := 0
var _tutorial_builder: TutorialTrayBuilder
var _chapter_fixed_board := false
var _collection_targets_valid := true
var _collection_supplier: CollectionTraySupplier
var _opening_supplier: OpeningTraySupplier

func _init(initial_seed: int = 0, board_size: int = 8, config: GameRulesConfig = null, setup: Dictionary = {}) -> void:
	mode = str(setup.get("mode", "free"))
	level_id = maxi(0, int(setup.get("level_id", 0)))
	_chapter_fixed_board = bool(setup.get("initial_diagnostics", {}).get("chapter_level", false))
	objective_type = "collect" if mode == "adventure" and str(setup.get("objective_type", "score")) == "collect" else "score"
	rules_config = config if config != null else GameRulesConfig.new()
	if config == null:
		rules_config.board_size = board_size
	if objective_type == "collect":
		rules_config = ModeCatalog.collection_rules(rules_config)
	board = BoardRules.new(rules_config.board_size)
	scoring = Scoring.new(rules_config)
	scoring.competitor_scoring = rules_config.competitor_classic and mode in ["free", "classic"]
	generator = RoundGenerator.new(initial_seed, rules_config)
	target_score = maxi(0, int(setup.get("target_score", 0))) if mode == "adventure" and objective_type == "score" else 0
	difficulty_label = str(setup.get("difficulty_label", ""))
	if not bool(setup.get("config_valid", true)) or bool(setup.get("initial_setup_invalid", false)):
		generation_diagnostics = setup.get("initial_diagnostics", {"reason": "invalid_level_configuration", "solution_certified": false}).duplicate(true)
		status = Status.GAME_OVER
		return
	generator.candidate_samples = clampi(int(setup.get("candidate_samples", 1)), 1, 12) if mode == "adventure" else 1
	generator.solution_count_cap = clampi(int(setup.get("solution_count_cap", 8)), 2, 32)
	if objective_type == "collect":
		var difficulty := clampf(float(setup.get("difficulty_ratio", ModeCatalog.collection_difficulty(level_id))), 0.0, 1.0)
		retry_assist_strength = clampf(float(setup.get("retry_assist_strength", 0.0)), 0.0, 1.0)
		_collection_supplier = CollectionTraySupplier.new(
			rules_config, initial_seed, difficulty, retry_assist_strength,
			str(setup.get("shape_profile", "mixed")), float(setup.get("randomness", 50.0)),
			int(setup.get("marker_rounds", CollectionTraySupplier.TARGET_ROUNDS))
		)
	for entry: Dictionary in setup.get("initial_cells", []):
		board.set_cell(int(entry["x"]), int(entry["y"]), int(entry["color"]))
	if objective_type == "collect":
		_read_collection_targets(setup)
		if bool(setup.get("initial_setup_invalid", false)):
			_collection_targets_valid = false
	var guide_step := int(setup.get("classic_guide_step", -1))
	if mode == "classic" and rules_config.competitor_classic and guide_step >= 0 and guide_step < ClassicGuide.step_count():
		classic_guide_active = true
		classic_guide_step = guide_step
		scoring.combo_locked = guide_step < 2
	if mode == "classic" and rules_config.competitor_classic:
		var spice_probability := clampf(float(setup.get("first_round_spice_probability", rules_config.first_round_spice_probability)), 0.0, 1.0)
		if spice_probability > 0.0:
			_spice_offer_pending = true
			_spice_probability = spice_probability
	if classic_guide_active:
		remaining_pieces = [ClassicGuide.piece_for_step(classic_guide_step)]
		generation_diagnostics = setup.get("initial_diagnostics", {"reason": "classic_guide"}).duplicate(true)
	elif _uses_tutorial_supplier():
		_tutorial_builder = TutorialTrayBuilder.new(rules_config)
		_fill_tutorial_tray(rules_config.tray_count)
	elif _accept_initial_tray(setup):
		generation_diagnostics = setup.get("initial_diagnostics", {}).duplicate(true)
		if _uses_opening_supplier() and bool(setup.get("opening_assist_initial", false)):
			_fill_regular_tray()
		elif mode == "adventure" and objective_type != "collect" and generator.candidate_samples > 1:
			remaining_pieces = generator.generate_solvable_round(board, remaining_pieces)
			generation_diagnostics["difficulty_selection"] = generator.last_diagnostics.duplicate(true)
	elif objective_type == "collect":
		if _collection_targets_valid and target_total > 0:
			_fill_collection_tray()
		else:
			generation_diagnostics = setup.get("initial_diagnostics", {}).duplicate(true)
			if generation_diagnostics.is_empty():
				generation_diagnostics = {"reason": "invalid_collection_objectives", "solution_certified": false}
	else:
		_fill_regular_tray()
	if remaining_pieces.is_empty():
		status = Status.GAME_OVER

func _accept_initial_tray(setup: Dictionary) -> bool:
	if objective_type == "collect" and not _collection_targets_valid:
		return false
	var pieces: Array[PieceData] = []
	for piece in setup.get("initial_pieces", []):
		if not piece is PieceData or not piece.is_valid_for_config(rules_config):
			return false
		pieces.append(piece.duplicate_piece())
	if pieces.size() != rules_config.tray_count:
		return false
	var path: Array = setup.get("initial_solution", [])
	if path.size() != pieces.size():
		return false
	var check := board.duplicate_board()
	var seen := {}
	for step: Dictionary in path:
		var index := int(step.get("piece_index", -1))
		var origin: Vector2i = step.get("origin", Vector2i(-99, -99))
		if index < 0 or index >= pieces.size() or seen.has(index) or not check.can_place(pieces[index], origin):
			return false
		seen[index] = true
		check.place(pieces[index], origin, 0)
		check.clear_full_lines()
	remaining_pieces = pieces
	generator.last_solution.assign(path)
	return true

func has_legal_move_for_any_remaining_piece() -> bool:
	for piece in remaining_pieces:
		if not board.get_legal_origins(piece).is_empty():
			return true
	return false

func can_revive() -> bool:
	if status != Status.GAME_OVER or revive_used:
		return false
	for y in range(board.size):
		for x in range(board.size):
			if board.get_cell(x, y) >= 0 and not target_cells.has(Vector2i(x, y)):
				return true
	return false

## One presentation-driven rescue per run: clear up to max_clear occupied cells
## that are not collection markers, then keep or recertify the current tray.
func revive_after_failure(max_clear: int = 8) -> bool:
	if not can_revive():
		return false
	var candidates: Array[Vector2i] = []
	for y in range(board.size):
		for x in range(board.size):
			var cell := Vector2i(x, y)
			if board.get_cell(x, y) >= 0 and not target_cells.has(cell):
				candidates.append(cell)
	if candidates.is_empty():
		return false
	var rng := RandomNumberGenerator.new()
	rng.seed = absi(generator.seed ^ (total_moves * 7919) ^ (round_index * 104729) ^ 0x5EED)
	for index in range(candidates.size() - 1, 0, -1):
		var other := rng.randi_range(0, index)
		var saved := candidates[index]
		candidates[index] = candidates[other]
		candidates[other] = saved
	var original_board := board
	var original_pieces := remaining_pieces.duplicate()
	var trial := board.duplicate_board()
	for index in range(mini(maxi(0, max_clear), candidates.size())):
		trial.set_cell(candidates[index].x, candidates[index].y, -1)
	board = trial
	if rules_config.competitor_classic and mode in ["free", "classic"]:
		# Restored revive algorithm: the next regular tray is a rescue draw.
		revive_rescue_pending = true
	if remaining_pieces.is_empty() or not has_legal_move_for_any_remaining_piece():
		if _uses_tutorial_supplier():
			_fill_tutorial_tray(rules_config.tray_count)
		elif objective_type == "collect":
			_fill_collection_tray()
		else:
			_fill_regular_tray()
	if remaining_pieces.is_empty() or not has_legal_move_for_any_remaining_piece():
		board = original_board
		remaining_pieces = original_pieces
		revive_rescue_pending = false
		return false
	revive_used = true
	status = Status.PLAYING
	return true

func place_piece(piece_index: int, origin: Vector2i, color_id: int = 0) -> Dictionary:
	if status != Status.PLAYING or piece_index < 0 or piece_index >= remaining_pieces.size():
		return _invalid_move_result("unavailable")
	var piece := remaining_pieces[piece_index]
	if not board.can_place(piece, origin):
		return _invalid_move_result("illegal")
	if classic_guide_active:
		# The guide only accepts the line-clearing placement that teaches the
		# intended move; anything else keeps the piece in the tray.
		var probe := board.duplicate_board()
		probe.place(piece, origin, color_id)
		var probe_clear := probe.clear_full_lines()
		if int(probe_clear["rows"]) + int(probe_clear["columns"]) <= 0:
			return _invalid_move_result("guide_requires_clear")
	var placed_cells: Array[Vector2i] = []
	for local_cell in piece.cells:
		placed_cells.append(origin + local_cell)
	var placed_targets: Dictionary = {}
	if objective_type == "collect":
		for local_cell: Vector2i in piece.targets:
			var world_cell := origin + local_cell
			var kind := str(piece.targets[local_cell])
			if piece.cells.has(local_cell) and TARGET_KINDS.has(kind):
				target_cells[world_cell] = kind
				placed_targets[world_cell] = kind
	board.place(piece, origin, color_id)
	var clear_result := board.clear_full_lines()
	if rules_config.competitor_classic and mode in ["classic", "free"]:
		_record_clear_pattern(clear_result)
	var collected_targets: Array[Vector2i] = []
	var collected_target_events: Array[Dictionary] = []
	for cell in clear_result["cells"]:
		if target_cells.has(cell):
			var kind := str(target_cells[cell])
			target_cells.erase(cell)
			collected_targets.append(cell)
			var counted := int(target_remaining_counts.get(kind, 0)) > 0
			collected_target_events.append({"cell": cell, "kind": kind, "counted": counted})
			if counted:
				target_collected_counts[kind] = int(target_collected_counts[kind]) + 1
				target_remaining_counts[kind] = int(target_remaining_counts[kind]) - 1
				target_collected += 1
	var cleared_lines: int = clear_result["rows"] + clear_result["columns"]
	var scoring_result := scoring.apply_move(placed_cells.size(), clear_result["cells"].size(), cleared_lines)
	var placement_points: int = scoring_result["placement_points"]
	var clear_points: int = scoring_result["clear_points"]
	var gained: int = scoring_result["gained"]
	var screen_clear_points := 0
	if scoring.competitor_scoring and rules_config.screen_clear_bonus > 0 and cleared_lines > 0 and not _board_has_blocks() and round_index + 1 > rules_config.screen_clear_min_round:
		# Whole-board clear pays a flat bonus once the early rounds are over,
		# mirroring the source game's getClearScreenScore unlock rule.
		screen_clear_points = rules_config.screen_clear_bonus
		scoring.score += screen_clear_points
		gained += screen_clear_points
	last_placement_points = placement_points
	last_clear_points = clear_points
	last_clear_lines = cleared_lines
	total_cleared_lines += cleared_lines
	total_placed_cells += placed_cells.size()
	total_cleared_cells += clear_result["cells"].size()
	total_moves += 1
	remaining_pieces.remove_at(piece_index)
	var round_refilled := false
	var tray_adapted := false
	if _objective_complete():
		status = Status.LEVEL_COMPLETE
	elif remaining_pieces.is_empty():
		if classic_guide_active:
			round_refilled = _advance_classic_guide()
			if remaining_pieces.is_empty():
				status = Status.GAME_OVER
			elif not has_legal_move_for_any_remaining_piece():
				status = Status.GAME_OVER
		else:
			round_index += 1
			if _uses_tutorial_supplier():
				_fill_tutorial_tray(rules_config.tray_count)
			elif objective_type == "collect":
				_fill_collection_tray()
			else:
				_fill_regular_tray()
			round_refilled = not remaining_pieces.is_empty()
			if remaining_pieces.is_empty():
				status = Status.GAME_OVER
			elif not has_legal_move_for_any_remaining_piece():
				# Lite-style draws may hand over a fully dead tray once the board is
				# nearly full; there is no legal action left, so the round ends now.
				status = Status.GAME_OVER
	elif _uses_tutorial_supplier():
		# After a player's different choice, certify the whole remaining tray,
		# not just one currently legal move. Only replace it when that path died.
		var remaining_solution := generator.find_solution(board, remaining_pieces)
		if remaining_solution.size() != remaining_pieces.size():
			_fill_tutorial_tray(remaining_pieces.size(), remaining_pieces)
			tray_adapted = true
			if remaining_pieces.is_empty():
				status = Status.GAME_OVER
		else:
			generator.last_solution.assign(remaining_solution)
	elif not has_legal_move_for_any_remaining_piece():
		status = Status.GAME_OVER
	return {
		"ok": true,
		"clear": clear_result,
		"placement_points": placement_points,
		"clear_points": clear_points,
		"screen_clear_points": screen_clear_points,
		"last_placement_points": last_placement_points,
		"last_clear_points": last_clear_points,
		"last_clear_lines": last_clear_lines,
		"gained": gained,
		"score": scoring.score,
		"combo": scoring_result["combo"],
		"classic_guide_step": classic_guide_step,
		"round_index": round_index,
		"total_cleared_lines": total_cleared_lines,
		"total_placed_cells": total_placed_cells,
		"total_cleared_cells": total_cleared_cells,
		"total_moves": total_moves,
		"placed_cells": placed_cells,
		"placed_color": color_id,
		"placed_targets": placed_targets,
		"round_refilled": round_refilled,
		"tray_adapted": tray_adapted,
		"certified_round_supplied": false,
		"tutorial": _uses_tutorial_supplier(),
		"generation_diagnostics": generation_diagnostics.duplicate(true),
		"level_complete": status == Status.LEVEL_COMPLETE,
		"collected_targets": collected_targets,
		"collected_target_events": collected_target_events,
		"objective_type": objective_type,
		"target_total": target_total,
		"target_collected": target_collected,
		"target_remaining": target_total - target_collected,
		"marked_cells_remaining": target_cells.size(),
		"target_counts": target_counts.duplicate(),
		"target_collected_counts": target_collected_counts.duplicate(),
		"target_remaining_counts": target_remaining_counts.duplicate(),
		"difficulty_label": difficulty_label,
		"status": status
	}

func _invalid_move_result(reason: String) -> Dictionary:
	return {
		"ok": false,
		"reason": reason,
		"placement_points": 0,
		"clear_points": 0,
		"screen_clear_points": 0,
		"last_placement_points": last_placement_points,
		"last_clear_points": last_clear_points,
		"last_clear_lines": last_clear_lines,
		"gained": 0,
		"tray_adapted": false,
		"certified_round_supplied": false,
		"classic_guide_step": classic_guide_step,
		"tutorial": _uses_tutorial_supplier(),
		"score": scoring.score if scoring != null else 0,
		"combo": scoring.combo if scoring != null else 0,
		"collected_targets": [],
		"collected_target_events": [],
		"objective_type": objective_type,
		"target_total": target_total,
		"target_collected": target_collected,
		"target_remaining": target_total - target_collected,
		"marked_cells_remaining": target_cells.size(),
		"target_counts": target_counts.duplicate(),
		"target_collected_counts": target_collected_counts.duplicate(),
		"target_remaining_counts": target_remaining_counts.duplicate(),
		"difficulty_label": difficulty_label,
	}

func _read_collection_targets(setup: Dictionary) -> void:
	var supplied = setup.get("target_cells", [])
	if not supplied is Array and not supplied is Dictionary:
		_collection_targets_valid = false
		return
	var physical_counts: Dictionary = {}
	for entry in supplied:
		if typeof(entry) != TYPE_VECTOR2I:
			_collection_targets_valid = false
			continue
		var cell: Vector2i = entry
		var kind := str(supplied[entry]) if supplied is Dictionary else "red_star"
		if not TARGET_KINDS.has(kind) or board.get_cell(cell.x, cell.y) < 0:
			_collection_targets_valid = false
			continue
		if not target_cells.has(cell):
			target_cells[cell] = kind
			physical_counts[kind] = int(physical_counts.get(kind, 0)) + 1
	var declared = setup.get("target_counts", physical_counts)
	if not declared is Dictionary:
		_collection_targets_valid = false
		return
	for kind in declared:
		if not TARGET_KINDS.has(str(kind)) or int(declared[kind]) < 0:
			_collection_targets_valid = false
			continue
		target_counts[str(kind)] = int(declared[kind])
	for kind in physical_counts:
		if not target_counts.has(kind):
			_collection_targets_valid = false
	for kind in target_counts:
		target_total += int(target_counts[kind])
		target_collected_counts[kind] = 0
		target_remaining_counts[kind] = int(target_counts[kind])
	if setup.has("target_total") and int(setup["target_total"]) != target_total:
		_collection_targets_valid = false
	if target_total <= 0:
		_collection_targets_valid = false

func _fill_collection_tray() -> void:
	var supplied := _collection_supplier.build(board, target_remaining_counts, generator, target_cells)
	remaining_pieces.assign(supplied["pieces"])
	generator.last_solution.assign(supplied["solution"])
	generation_diagnostics = supplied["diagnostics"].duplicate(true)
	generation_diagnostics["seed"] = generator.seed
	generation_diagnostics["round"] = round_index
	generator.last_diagnostics = generation_diagnostics.duplicate(true)

func _uses_opening_supplier() -> bool:
	return mode in ["free", "classic"] and not rules_config.competitor_classic and scoring.score < OPENING_ASSIST_SCORE_LIMIT

## Loads the next fixed guide board and its single middle-slot piece. The
## tutorial gate stays on for steps 0-1 and unlocks clear scoring at step 2,
## mirroring the source game's classGuideStep >= 2 rule.
func _advance_classic_guide() -> bool:
	classic_guide_step += 1
	if classic_guide_step < ClassicGuide.step_count():
		_load_classic_guide_step(classic_guide_step)
		return true
	classic_guide_active = false
	classic_guide_step = ClassicGuide.step_count()
	scoring.combo_locked = false
	scoring.combo = 0
	scoring.combo_misses = 0
	round_index += 1
	_fill_regular_tray()
	return not remaining_pieces.is_empty()

func _load_classic_guide_step(step: int) -> void:
	board = BoardRules.new(rules_config.board_size)
	for entry: Dictionary in ClassicGuide.board_cells(step, rules_config.board_size):
		board.set_cell(int(entry["x"]), int(entry["y"]), int(entry["color"]))
	remaining_pieces = [ClassicGuide.piece_for_step(step)]
	scoring.combo_locked = step < 2
	scoring.combo = 0
	scoring.combo_misses = 0
	generation_diagnostics = {"classic_guide": true, "classic_guide_step": step}
	generator.last_diagnostics = generation_diagnostics.duplicate(true)

func _board_has_blocks() -> bool:
	for y in range(board.size):
		for x in range(board.size):
			if board.get_cell(x, y) >= 0:
				return true
	return false

func _fill_regular_tray() -> void:
	if _try_special_assist_tray():
		return
	if _try_guard_tray():
		return
	if not _uses_opening_supplier():
		# Adventure levels keep the certified three-piece solution guarantee;
		# classic/free follow the source game's pool sampling instead.
		if mode == "adventure":
			remaining_pieces = generator.generate_solvable_round(board, [], scoring.score)
		else:
			remaining_pieces = generator.generate_tray(board, scoring.score)
		generation_diagnostics = generator.last_diagnostics.duplicate(true)
		generation_diagnostics["round"] = round_index
		generator.last_diagnostics = generation_diagnostics.duplicate(true)
		return
	if _opening_supplier == null:
		_opening_supplier = OpeningTraySupplier.new(rules_config, generator.seed)
	var supplied := _opening_supplier.build(board, generator, OPENING_ASSIST_SCORE_LIMIT)
	remaining_pieces.assign(supplied["pieces"])
	generator.last_solution.assign(supplied["solution"].duplicate(true))
	generation_diagnostics = supplied["diagnostics"].duplicate(true)
	generation_diagnostics["seed"] = generator.seed
	generation_diagnostics["round"] = round_index
	generator.last_diagnostics = generation_diagnostics.duplicate(true)

## Restored DDA assists for classic/free (competitor rules): the revive
## rescue and the first-round spice offer draw a certified clear-friendly
## tray, and the board-weight guard injects the source game's ALGO_SCORE
## equivalent whenever the board weight leaves its healthy window.
func _try_special_assist_tray() -> bool:
	if not rules_config.competitor_classic or mode not in ["free", "classic"]:
		_spice_offer_pending = false
		revive_rescue_pending = false
		return false
	if revive_rescue_pending:
		revive_rescue_pending = false
		if _build_assist_tray("revive_rescue"):
			return true
	if _spice_offer_pending:
		_spice_offer_pending = false
		if _spice_probability > 0.0 and not _board_has_blocks():
			var spice_rng := _assist_rng(0x51CE0FFE)
			if spice_rng.randf() < _spice_probability and _build_assist_tray("first_round_spice"):
				spice_triggered = true
				spice_trigger_move = total_moves
				return true
	if mode == "classic" and rules_config.board_weight_guard and rules_config.board_weight_assist_probability > 0.0:
		var weight := BoardWeight.compute(board)
		if weight > 100.0 and (weight < 370.0 or weight > 450.0):
			var weight_rng := _assist_rng(0x5EEDBEEF)
			if weight_rng.randf() < rules_config.board_weight_assist_probability and _build_assist_tray("board_weight_assist"):
				generation_diagnostics["board_weight"] = weight
				generator.last_diagnostics = generation_diagnostics.duplicate(true)
				return true
	return false

## Restored guard layers: LimitHighComboTrait downgrades the tray when the
## live combo is high, and TerminateRefreshScoreTrait interrupts a repeated
## clear cycle by forcing one hard, assist-free draw.
func _try_guard_tray() -> bool:
	if not rules_config.competitor_classic or mode not in ["classic", "free"]:
		_refresh_guard_pending = false
		return false
	if rules_config.refresh_score_guard_enabled and _refresh_guard_pending:
		_refresh_guard_pending = false
		if _build_limiter_tray("stop_refresh_score"):
			refresh_guard_trays += 1
			return true
	if rules_config.high_combo_limit_enabled and scoring.combo >= rules_config.high_combo_limit_threshold:
		if _build_limiter_tray("limit_high_combo"):
			high_combo_limited_trays += 1
			return true
	return false

func _build_limiter_tray(reason: String) -> bool:
	var best: Array[PieceData] = []
	var best_clear := 1 << 30
	var best_origins := 1 << 30
	var size := board.size
	var row_counts := PackedInt32Array()
	var column_counts := PackedInt32Array()
	row_counts.resize(size)
	column_counts.resize(size)
	for y in range(size):
		for x in range(size):
			if board.get_cell(x, y) >= 0:
				row_counts[y] += 1
				column_counts[x] += 1
	for _attempt in range(8):
		var tray: Array[PieceData] = generator.generate_tray(board, scoring.score)
		if tray.size() != rules_config.tray_count:
			continue
		var clear_total := 0
		var origin_total := 0
		var placeable := true
		for piece: PieceData in tray:
			var origins := board.get_legal_origins(piece)
			origin_total += origins.size()
			if origins.is_empty():
				placeable = false
				break
			var minimum := 99
			for origin: Vector2i in origins:
				minimum = mini(minimum, _immediate_clear_lines(piece, origin, row_counts, column_counts))
				if minimum == 0:
					break
			clear_total += minimum
		if not placeable:
			continue
		if clear_total < best_clear or (clear_total == best_clear and origin_total < best_origins):
			best = tray
			best_clear = clear_total
			best_origins = origin_total
	if best.is_empty():
		return false
	remaining_pieces.assign(best)
	generator.last_solution = []
	generation_diagnostics = {
		"reason": "guard_limiter", "tray_source": reason,
		"limiter_candidate_clear_lines": best_clear,
		"limiter_candidate_origins": best_origins,
		"high_combo": scoring.combo,
		"refresh_guard": reason == "stop_refresh_score",
		"seed": generator.seed, "round": round_index,
	}
	generator.last_diagnostics = generation_diagnostics.duplicate(true)
	return true

func _immediate_clear_lines(piece: PieceData, origin: Vector2i, row_counts: PackedInt32Array, column_counts: PackedInt32Array) -> int:
	var added_rows: Dictionary = {}
	var added_columns: Dictionary = {}
	for local_cell: Vector2i in piece.cells:
		var world := origin + local_cell
		added_rows[world.y] = int(added_rows.get(world.y, 0)) + 1
		added_columns[world.x] = int(added_columns.get(world.x, 0)) + 1
	var lines := 0
	for row in added_rows:
		if int(row_counts[row]) + int(added_rows[row]) >= row_counts.size():
			lines += 1
	for column in added_columns:
		if int(column_counts[column]) + int(added_columns[column]) >= column_counts.size():
			lines += 1
	return lines

func _record_clear_pattern(clear_result: Dictionary) -> void:
	var cleared: Array = clear_result.get("cells", [])
	if cleared.is_empty():
		_clear_signatures.clear()
		return
	var parts := PackedStringArray()
	for cell in cleared:
		if cell is Vector2i:
			parts.append("%d:%d" % [cell.x, cell.y])
	parts.sort()
	_clear_signatures.append("|".join(parts))
	while _clear_signatures.size() > rules_config.refresh_score_window:
		_clear_signatures.pop_front()
	if rules_config.refresh_score_guard_enabled and _trailing_repeat_count() >= rules_config.refresh_score_repeat_rounds:
		_refresh_guard_pending = true
		_clear_signatures.clear()

func _trailing_repeat_count() -> int:
	if _clear_signatures.is_empty():
		return 0
	var last := _clear_signatures[_clear_signatures.size() - 1]
	var count := 0
	for index in range(_clear_signatures.size() - 1, -1, -1):
		if _clear_signatures[index] != last:
			break
		count += 1
	return count

func _build_assist_tray(reason: String) -> bool:
	if _opening_supplier == null:
		_opening_supplier = OpeningTraySupplier.new(rules_config, generator.seed)
	var supplied := _opening_supplier.build(board, generator, OPENING_ASSIST_SCORE_LIMIT)
	var pieces: Array = supplied.get("pieces", [])
	if pieces.size() != rules_config.tray_count:
		return false
	remaining_pieces.assign(pieces)
	generator.last_solution.assign(supplied.get("solution", []).duplicate(true))
	generation_diagnostics = supplied["diagnostics"].duplicate(true)
	generation_diagnostics["seed"] = generator.seed
	generation_diagnostics["round"] = round_index
	generation_diagnostics["tray_source"] = reason
	generator.last_diagnostics = generation_diagnostics.duplicate(true)
	return true

func _assist_rng(tag: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = absi(generator.seed ^ (total_moves * 7919) ^ (round_index * 104729) ^ tag)
	return rng

func _uses_tutorial_supplier() -> bool:
	return mode == "adventure" and objective_type == "score" and (level_id == 1 or level_id == 2) and not _chapter_fixed_board

func _fill_tutorial_tray(count: int, preferred_pieces: Array[PieceData] = []) -> void:
	var supplied := _tutorial_builder.build(board, count, preferred_pieces)
	remaining_pieces.assign(supplied["pieces"])
	generator.last_solution.assign(supplied["solution"])
	generation_diagnostics = supplied["diagnostics"].duplicate(true)
	generation_diagnostics["seed"] = generator.seed
	generation_diagnostics["round"] = round_index
	generator.last_diagnostics = generation_diagnostics.duplicate(true)

func _objective_complete() -> bool:
	if mode != "adventure":
		return false
	if objective_type == "collect":
		return target_total > 0 and target_collected >= target_total
	return target_score > 0 and scoring.score >= target_score

func is_game_over() -> bool:
	return status == Status.GAME_OVER

func is_level_complete() -> bool:
	return status == Status.LEVEL_COMPLETE

