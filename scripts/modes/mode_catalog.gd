extends RefCounted

const L10n := preload("res://scripts/localization/game_locale.gd")
const CollectionTemplates = preload("res://scripts/modes/collection_templates.gd")
const CollectionTraySupplier = preload("res://scripts/rules/collection_tray_supplier.gd")
const LevelTable = preload("res://scripts/modes/adventure_level_table.gd")
const ChapterProgression = preload("res://scripts/modes/chapter_progression.gd")
const ClassicGuide = preload("res://scripts/rules/classic_guide.gd")
const FREE := "free"
const CLASSIC := "classic"
const ADVENTURE := "adventure"
const MAX_LEVELS := LevelTable.LEVEL_COUNT
const SETUP_ATTEMPTS := 8
const TARGET_KINDS := ["blue_diamond", "gold_gem", "yellow_star", "red_star", "purple_gem"]
const TARGET_NAMES := {"blue_diamond": "蓝色宝石", "gold_gem": "金色宝石", "yellow_star": "黄星", "red_star": "红星", "purple_gem": "紫色宝石"}

static func display_name(mode: String) -> String:
	match mode:
		CLASSIC:
			return L10n.t("经典模式")
		ADVENTURE:
			return L10n.t("闯关模式")
		_:
			return L10n.t("自由模式")

static func classic_setup(seed: int, config: GameRulesConfig, board_cursor: int = -1) -> Dictionary:
	var rules: GameRulesConfig = config if config != null else GameRulesConfig.new()
	if rules.competitor_classic and board_cursor >= 0:
		var restored := _competitor_board_setup(seed, rules, board_cursor)
		if not restored.is_empty():
			return restored
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var requested := roundi(float(rng.randi_range(16, 24)) * _board_scale(rules))
	var result := _initial_setup(seed, rules, requested, 0.0)
	result["mode"] = CLASSIC
	result["opening_assist_initial"] = true
	result["level_seed"] = seed
	result["difficulty_ratio"] = 0.0
	result["candidate_samples"] = 1
	result["solution_count_cap"] = 8
	return result

## Block Blast Lite opening boards: 2000 preset layouts consumed in order,
## colors 1-7 matching the shipped palette order.
const CLASSIC_BOARDS_PATH := "res://data/classic_boards.txt"

static func classic_board_count() -> int:
	var text := FileAccess.get_file_as_string(CLASSIC_BOARDS_PATH)
	if text.is_empty():
		return 0
	return text.split("\n", false).size()

static func classic_guide_total_steps() -> int:
	return ClassicGuide.step_count()

## First-run guide: three fixed boards from ClassGuideInfo, each with the
## middle-slot piece only. GameState advances the steps internally; a cursor
## is not consumed until the guide is finished.
static func classic_guide_setup(step: int, config: GameRulesConfig) -> Dictionary:
	var rules: GameRulesConfig = config if config != null else GameRulesConfig.new()
	return {
		"initial_cells": ClassicGuide.board_cells(step, rules.board_size),
		"initial_pieces": [],
		"initial_solution": [],
		"target_cells": [],
		"mode": CLASSIC,
		"opening_assist_initial": false,
		"level_seed": 0,
		"difficulty_ratio": 0.0,
		"candidate_samples": 1,
		"solution_count_cap": 8,
		"classic_guide_step": step,
		"initial_diagnostics": {
			"seed": 0,
			"reason": "classic_guide",
			"classic_guide_step": step,
			"solution_certified": false,
		},
	}

static func _competitor_board_setup(seed: int, rules: GameRulesConfig, board_cursor: int) -> Dictionary:
	var text := FileAccess.get_file_as_string(CLASSIC_BOARDS_PATH)
	if text.is_empty():
		return {}
	var lines := text.split("\n", false)
	if lines.is_empty():
		return {}
	var index := posmod(board_cursor, lines.size())
	var line: String = lines[index].strip_edges()
	var size := rules.board_size
	if line.length() < size * size:
		return {}
	var cells: Array = []
	for digit_index in range(size * size):
		var digit := line.unicode_at(digit_index) - 48
		if digit <= 0:
			continue
		cells.append({
			"x": posmod(digit_index, size),
			"y": int(floor(float(digit_index) / float(size))),
			"color": mini(digit, 7) - 1,
		})
	return {
		"initial_cells": cells,
		"initial_pieces": [],
		"initial_solution": [],
		"target_cells": [],
		"mode": CLASSIC,
		"opening_assist_initial": false,
		"level_seed": seed,
		"difficulty_ratio": 0.0,
		"candidate_samples": 1,
		"solution_count_cap": 8,
		"initial_diagnostics": {
			"seed": seed,
			"reason": "competitor_board",
			"board_index": index,
			"board_total": lines.size(),
			"solution_certified": false,
		},
	}

static func level_setup(level_id: int, total_levels: int, config: GameRulesConfig, retry_failures: int = 0) -> Dictionary:
	var base: GameRulesConfig = config if config != null else GameRulesConfig.new()
	var current := clampi(level_id, 1, clampi(total_levels, 1, MAX_LEVELS))
	var row := level_config(current)
	var objective := objective_config(current, total_levels)
	if row.is_empty():
		var invalid := _invalid_setup(0, 0, "invalid_level_configuration")
		invalid.merge({"mode": ADVENTURE, "level_id": current, "level_seed": 0, "config_valid": false, "config_errors": LevelTable.errors()})
		return invalid
	var base_difficulty := float(row["difficulty"]) / 100.0
	var failures := clampi(retry_failures, 0, 99)
	var assistance := retry_assistance(current, failures)
	var difficulty := base_difficulty * (1.0 - assistance)
	var level_seed := int(row["seed"])
	var result: Dictionary
	var score_level := str(row["objective_type"]) == "score"
	if score_level:
		if row.has("map"):
			result = _fixed_score_setup(level_seed, base, row)
		else:
			var requested := roundi(float(row["initial_fill"]) * _board_scale(base))
			result = _initial_setup(level_seed, base, requested, difficulty)
			result["target_cells"] = []
	else:
		if row.has("map"):
			result = _fixed_collection_setup(level_seed, collection_rules(base), current, objective, row, difficulty, assistance)
		else:
			result = _collection_setup(level_seed, collection_rules(base), current, objective, row, difficulty, assistance)
	for field in objective:
		result[field] = objective[field]
	result["mode"] = ADVENTURE
	result["level_id"] = current
	result["level_seed"] = level_seed
	result["difficulty_ratio"] = difficulty
	result["base_difficulty_ratio"] = base_difficulty
	result["retry_failures"] = failures
	result["retry_assist_strength"] = assistance
	result["config_valid"] = true
	result["shape_profile"] = str(row.get("shape_profile", "mixed"))
	result["extra_blocks"] = int(row.get("extra_blocks", 0))
	result["near_win_lines"] = int(row.get("near_win_lines", 0))
	result["randomness"] = float(row.get("randomness", 50.0))
	result["marker_rounds"] = int(row.get("marker_rounds", 10))
	result["candidate_samples"] = 1
	result["solution_count_cap"] = 8
	return result

static func retry_assistance(level_id: int, failures: int) -> float:
	# The first two levels already have their own continuous tutorial rescue.
	if level_id <= 2:
		return 0.0
	var row := level_config(level_id)
	if row.is_empty():
		return 0.0
	return minf(float(clampi(failures, 0, 99)) * float(row["retry_assist_step"]), float(row["retry_assist_max"])) / 100.0

## This private copy keeps all other modes' 3–5 cell pool and strict combo
## untouched. Geometry in collect rounds is ordinary configured 2–9 cell play.
static func collection_rules(base: GameRulesConfig) -> GameRulesConfig:
	var source: GameRulesConfig = base if base != null else GameRulesConfig.new()
	var rules: GameRulesConfig = source.duplicate(true)
	rules.min_piece_cells = 2
	rules.max_piece_cells = 9
	rules.combo_miss_tolerance = 2
	var pool: Array = []
	for count in range(2, 6):
		var horizontal: Array[Vector2i] = []
		var vertical: Array[Vector2i] = []
		for coordinate in range(count):
			horizontal.append(Vector2i(coordinate, 0))
			vertical.append(Vector2i(0, coordinate))
		pool.append(PieceData.new(Vector2i.ZERO, horizontal, "horizontal%d" % count))
		pool.append(PieceData.new(Vector2i.ZERO, vertical, "vertical%d" % count))
	for definition in source.shape_pool:
		var piece: PieceData = null
		if definition is ShapeDefinition:
			piece = definition.to_piece()
		elif definition is PieceData:
			piece = definition.duplicate_piece()
		elif definition is Dictionary:
			piece = PieceData.new(Vector2i.ZERO, definition.get("cells", []), str(definition.get("shape_id", "")))
		if piece != null and piece.is_valid_for_config(rules):
			pool.append(piece)
	pool.append(PieceData.new(Vector2i.ZERO, [Vector2i(0, 0), Vector2i(1, 0), Vector2i(1, 1), Vector2i(2, 1)], "zigzag4"))
	pool.append(PieceData.new(Vector2i.ZERO, [Vector2i(0, 0), Vector2i(1, 1), Vector2i(2, 2)], "diagonal3"))
	for dimensions in [Vector2i(2, 3), Vector2i(3, 2), Vector2i(3, 3)]:
		var cells: Array[Vector2i] = []
		for y in range(dimensions.y):
			for x in range(dimensions.x):
				cells.append(Vector2i(x, y))
		pool.append(PieceData.new(Vector2i.ZERO, cells, "rectangle%dx%d" % [dimensions.x, dimensions.y]))
	var unique_pool: Array = []
	var seen: Dictionary = {}
	for piece: PieceData in pool:
		var minimum := piece.cells[0]
		for cell in piece.cells:
			minimum.x = mini(minimum.x, cell.x)
			minimum.y = mini(minimum.y, cell.y)
		var coordinates := PackedStringArray()
		for cell in piece.cells:
			coordinates.append("%d:%d" % [cell.x - minimum.x, cell.y - minimum.y])
		coordinates.sort()
		var key := ";".join(coordinates)
		if not seen.has(key):
			seen[key] = true
			unique_pool.append(piece)
	rules.shape_pool = unique_pool
	return rules

static func reload_level_config() -> PackedStringArray:
	LevelTable.reload_table()
	if ChapterProgression.active() and not ChapterProgression.reload_data().is_empty():
		return ChapterProgression.errors()
	return PackedStringArray() if ChapterProgression.active() else LevelTable.errors()

static func level_config_errors() -> PackedStringArray:
	if ChapterProgression.active() and not ChapterProgression.errors().is_empty():
		return ChapterProgression.errors()
	return LevelTable.errors()

static func level_config(level_id: int) -> Dictionary:
	if ChapterProgression.active():
		var chapter := ChapterProgression.level(level_id)
		if not chapter.is_empty():
			return chapter
	return LevelTable.level(level_id)

static func target_score_for_level(level_id: int, total_levels: int = MAX_LEVELS) -> int:
	var row := level_config(clampi(level_id, 1, clampi(total_levels, 1, MAX_LEVELS)))
	return int(row.get("target_score", 0))

## Every positive per-kind cell in the table is a quota, independent of the
## physical marker count on the opening board.
static func objective_config(level_id: int, total_levels: int = MAX_LEVELS) -> Dictionary:
	var current := clampi(level_id, 1, clampi(total_levels, 1, MAX_LEVELS))
	var row := level_config(current)
	if row.is_empty():
		return {"config_valid": false, "objective_type": "invalid", "target_score": 0, "target_total": 0, "target_counts": {}, "target_kinds": [], "difficulty_label": "配置错误", "description": "关卡配置不可用"}
	var counts: Dictionary = {}
	var total := 0
	var descriptions := PackedStringArray()
	var kinds: Array[String] = []
	for kind: String in TARGET_KINDS:
		var amount := int(row.get(kind, 0))
		if amount > 0:
			counts[kind] = amount
			total += amount
			kinds.append(kind)
			descriptions.append("%s %d 个" % [TARGET_NAMES[kind], amount])
	return {
		"config_valid": true, "objective_type": row["objective_type"],
		"target_score": int(row["target_score"]),
		"target_total": total, "target_counts": counts, "target_kinds": kinds,
		"difficulty_label": row["difficulty_label"],
		"description": "目标 %d 分" % int(row["target_score"]) if row["objective_type"] == "score" else " · ".join(descriptions),
	}

static func objective_description(level_id: int, total_levels: int = MAX_LEVELS) -> String:
	# Keep objective_config's source data stable across language switches. Build
	# this player-facing sentence from translated templates and target names.
	var objective := objective_config(level_id, total_levels)
	if not bool(objective["config_valid"]):
		return L10n.t("关卡配置不可用")
	if objective["objective_type"] == "score":
		return L10n.t("目标 %d 分") % int(objective["target_score"])
	var descriptions := PackedStringArray()
	var counts: Dictionary = objective["target_counts"]
	for kind: String in TARGET_KINDS:
		var amount := int(counts.get(kind, 0))
		if amount > 0:
			descriptions.append(L10n.t("%s %d 个") % [L10n.t(TARGET_NAMES[kind]), amount])
	return " · ".join(descriptions)

static func collection_difficulty(level_id: int, total_levels: int = MAX_LEVELS) -> float:
	var row := level_config(clampi(level_id, 1, clampi(total_levels, 1, MAX_LEVELS)))
	return float(row.get("difficulty", 0.0)) / 100.0

static func _collection_setup(seed: int, rules: GameRulesConfig, level_id: int, objective: Dictionary, row: Dictionary, difficulty: float, assistance: float) -> Dictionary:
	var template := CollectionTemplates.create(level_id, rules.board_size, rules.palette.size(), str(row["template_id"]), bool(row["mirror"]))
	var requested := int(row["initial_markers"])
	if template.has("error"):
		return _invalid_setup(seed, requested, str(template["error"]))
	if requested > template["initial_cells"].size():
		return _invalid_setup(seed, requested, "initial_markers_exceed_actual_template_cells")
	var template_positions: Array[Vector2i] = []
	for entry: Dictionary in template["initial_cells"]:
		template_positions.append(Vector2i(entry["x"], entry["y"]))
	var template_board := BoardRules.new(rules.board_size)
	for entry: Dictionary in template["initial_cells"]:
		template_board.set_cell(entry["x"], entry["y"], entry["color"])
	if not template_board.duplicate_board().clear_full_lines()["cells"].is_empty():
		return _invalid_setup(seed, requested, "template_contains_full_line")
	var targets: Dictionary = {}
	var positions: Array[Vector2i] = template_positions.duplicate()
	var marker_rng := RandomNumberGenerator.new()
	marker_rng.seed = seed ^ 0x5A17
	for index in range(positions.size() - 1, 0, -1):
		var other := marker_rng.randi_range(0, index)
		var saved := positions[index]
		positions[index] = positions[other]
		positions[other] = saved
	var marker_kinds := _initial_marker_kinds(objective["target_counts"], requested, marker_rng)
	for index in range(mini(requested, marker_kinds.size())):
		targets[positions[index]] = marker_kinds[index]
	var requested_extras := int(row.get("extra_blocks", 0))
	var requested_near := int(row.get("near_win_lines", 0))
	var profile := str(row.get("shape_profile", "mixed"))
	var randomness := float(row.get("randomness", 50.0))
	var extra_plan := {"cells": [], "extra_applied": 0, "near_win_applied": 0}
	var supplied: Dictionary = {}
	var downgraded := false
	for attempt_extras in _extra_attempts(requested_extras):
		extra_plan = _place_extra_blocks(template_positions, rules.board_size, rules.palette.size(), seed, attempt_extras, requested_near)
		var board := _collection_board(template["initial_cells"], extra_plan["cells"], rules.board_size)
		var generator := RoundGenerator.new(seed, rules)
		var supplier := CollectionTraySupplier.new(rules, seed, difficulty, assistance, profile, randomness)
		supplied = supplier.build(board, objective["target_counts"], generator, targets)
		downgraded = attempt_extras != requested_extras
		if bool(supplied["diagnostics"].get("solution_certified", false)) and supplied["pieces"].size() == rules.tray_count:
			break
	var initial_cells: Array[Dictionary] = template["initial_cells"].duplicate(true)
	for entry: Dictionary in extra_plan["cells"]:
		initial_cells.append(entry)
	var diagnostics: Dictionary = supplied["diagnostics"]
	diagnostics["seed"] = seed
	diagnostics["requested_occupied"] = template["initial_cells"].size() + requested_extras
	diagnostics["initial_occupied"] = initial_cells.size()
	diagnostics["requested_initial_markers"] = requested
	diagnostics["initial_markers"] = targets.size()
	diagnostics["template_id"] = template["template_id"]
	diagnostics["template_name"] = template["template_name"]
	diagnostics["requested_extra_blocks"] = requested_extras
	diagnostics["extra_blocks"] = int(extra_plan["extra_applied"])
	diagnostics["requested_near_win_lines"] = requested_near
	diagnostics["near_win_lines"] = int(extra_plan["near_win_applied"])
	diagnostics["extra_blocks_downgraded"] = downgraded
	diagnostics["shape_profile_configured"] = str(row.get("shape_profile", "mixed"))
	diagnostics["shape_profile"] = profile
	diagnostics["randomness_configured"] = randomness
	return {
		"initial_cells": initial_cells, "initial_pieces": supplied["pieces"],
		"initial_solution": supplied["solution"], "target_cells": targets,
		"initial_diagnostics": diagnostics, "template_id": template["template_id"],
		"template_name": template["template_name"],
	}

## Fixed chapter boards come from the restored competitor level table. Every
## cell value 1-7 is an occupied color block; 100+ marks an embedded collectible.
static func _fixed_board_cells(map: Array, collect_kinds: Dictionary, rules: GameRulesConfig, targets: Dictionary) -> Array:
	var cells: Array = []
	var size := rules.board_size
	for index in range(mini(map.size(), size * size)):
		var value := int(map[index])
		var x := index % size
		var y := int(floor(float(index) / float(size)))
		if value >= 100:
			cells.append({"x": x, "y": y, "color": posmod(value - 101, 7)})
			var kind := str(collect_kinds.get(str(value), ""))
			if not kind.is_empty():
				targets[Vector2i(x, y)] = kind
		elif value >= 1:
			cells.append({"x": x, "y": y, "color": mini(value, 7) - 1})
	return cells

static func _fixed_score_setup(seed: int, rules: GameRulesConfig, row: Dictionary) -> Dictionary:
	if rules.shape_pool.is_empty():
		return _invalid_setup(seed, 0, "invalid_shape_pool")
	var targets: Dictionary = {}
	var cells := _fixed_board_cells(row.get("map", []), row.get("collect_kinds", {}), rules, targets)
	return {
		"initial_cells": cells, "initial_pieces": [], "initial_solution": [],
		"target_cells": [],
		"mode": ADVENTURE, "opening_assist_initial": false,
		"level_seed": seed, "difficulty_ratio": 0.0,
		"candidate_samples": 1, "solution_count_cap": 8,
		"template_id": "fixed", "template_name": "章节固定盘",
		"initial_diagnostics": {
			"seed": seed, "reason": "chapter_fixed_score", "chapter_level": true,
			"board_cells": cells.size(), "solution_certified": false,
			"requested_occupied": cells.size(), "initial_occupied": cells.size(),
		},
	}

static func _fixed_collection_setup(seed: int, rules: GameRulesConfig, level_id: int, objective: Dictionary, row: Dictionary, difficulty: float, assistance: float) -> Dictionary:
	if rules.shape_pool.is_empty():
		return _invalid_setup(seed, 0, "invalid_shape_pool")
	var targets: Dictionary = {}
	var cells := _fixed_board_cells(row.get("map", []), row.get("collect_kinds", {}), rules, targets)
	var board := BoardRules.new(rules.board_size)
	for entry: Dictionary in cells:
		board.set_cell(int(entry["x"]), int(entry["y"]), int(entry["color"]))
	var generator := RoundGenerator.new(seed, rules)
	var supplier := CollectionTraySupplier.new(
		rules, seed, difficulty, assistance,
		str(row.get("shape_profile", "mixed")), float(row.get("randomness", 50.0)),
		int(row.get("marker_rounds", 10)), false
	)
	var remaining: Dictionary = objective["target_counts"].duplicate()
	var supplied: Dictionary = supplier.build(board, remaining, generator, targets)
	var diagnostics: Dictionary = supplied["diagnostics"].duplicate(true)
	diagnostics["seed"] = seed
	diagnostics["reason"] = "chapter_fixed_collect"
	diagnostics["chapter_level"] = true
	diagnostics["chapter_level_id"] = level_id
	diagnostics["board_cells"] = cells.size()
	diagnostics["fixed_target_cells"] = targets.size()
	diagnostics["requested_occupied"] = cells.size()
	diagnostics["initial_occupied"] = cells.size()
	diagnostics["requested_initial_markers"] = targets.size()
	diagnostics["initial_markers"] = targets.size()
	diagnostics["requested_extra_blocks"] = 0
	diagnostics["extra_blocks"] = 0
	diagnostics["requested_near_win_lines"] = 0
	diagnostics["near_win_lines"] = 0
	diagnostics["extra_blocks_downgraded"] = false
	diagnostics["collect_efficiency"] = float(row.get("collect_efficiency", 1.0))
	diagnostics["level_param"] = str(row.get("level_param", ""))
	return {
		"initial_cells": cells, "initial_pieces": supplied["pieces"],
		"initial_solution": supplied["solution"], "target_cells": targets,
		"initial_diagnostics": diagnostics,
		"template_id": "fixed", "template_name": "章节固定盘",
	}

## Initial markers mirror the uneven quota split, so a two-target level does
## not start with a fifty-fifty pad that contradicts its displayed totals.
static func _initial_marker_kinds(counts: Dictionary, requested: int, rng: RandomNumberGenerator) -> Array[String]:
	var kinds: Array[String] = []
	var total := 0
	for kind: String in TARGET_KINDS:
		var amount := int(counts.get(kind, 0))
		if amount > 0:
			kinds.append(kind)
			total += amount
	var result: Array[String] = []
	if kinds.is_empty() or requested <= 0 or total <= 0:
		return result
	var fractions: Array[float] = []
	var assigned := 0
	for kind in kinds:
		var share := float(requested) * float(int(counts[kind])) / float(total)
		fractions.append(share - floorf(share))
		var whole := int(floorf(share))
		assigned += whole
		for count in range(whole):
			result.append(kind)
	var order: Array[int] = []
	for index in range(kinds.size()):
		order.append(index)
	order.sort_custom(func(a: int, b: int) -> bool:
		if is_equal_approx(fractions[a], fractions[b]):
			return int(counts[kinds[a]]) > int(counts[kinds[b]])
		return fractions[a] > fractions[b]
	)
	for index in range(mini(requested - assigned, order.size())):
		result.append(kinds[order[index]])
	for index in range(result.size() - 1, 0, -1):
		var other := rng.randi_range(0, index)
		var saved := result[index]
		result[index] = result[other]
		result[other] = saved
	return result

## Fewer extras are tried in turn so a crowded layout can never replace the
## template's certified opening with an unplayable board.
static func _extra_attempts(requested: int) -> Array[int]:
	var attempts: Array[int] = [maxi(0, requested)]
	var candidate := maxi(0, requested) >> 1
	while candidate > 0:
		if not attempts.has(candidate):
			attempts.append(candidate)
		candidate = candidate >> 1
	if not attempts.has(0):
		attempts.append(0)
	return attempts

static func _collection_board(template_cells: Array, extra_cells: Array, board_size: int) -> BoardRules:
	var board := BoardRules.new(board_size)
	for entry: Dictionary in template_cells:
		board.set_cell(entry["x"], entry["y"], entry["color"])
	for entry: Dictionary in extra_cells:
		board.set_cell(entry["x"], entry["y"], entry["color"])
	return board

## Extra blocks enrich the opening without ever completing a line. When
## near_win_target is positive, lines with one hole are built first so later
## supply pressure starts near a clear instead of from an even board.
static func _place_extra_blocks(template_cells: Array[Vector2i], board_size: int, palette_count: int, seed: int, requested: int, near_win_target: int) -> Dictionary:
	var template_occupied: Dictionary = {}
	for cell in template_cells:
		template_occupied[cell] = true
	var occupied := template_occupied.duplicate()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed ^ 0x2F6B
	var extras: Array[Dictionary] = []
	var near_achieved := mini(near_win_target, _count_near_lines(template_occupied, board_size))
	if requested > 0 and near_win_target > near_achieved:
		var lines: Array[Dictionary] = []
		for coordinate in range(board_size):
			var row_count := _line_count(occupied, true, coordinate, board_size)
			var column_count := _line_count(occupied, false, coordinate, board_size)
			if row_count < board_size:
				lines.append({"row": true, "index": coordinate, "count": row_count, "tie": rng.randf()})
			if column_count < board_size:
				lines.append({"row": false, "index": coordinate, "count": column_count, "tie": rng.randf()})
		lines.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			if int(a["count"]) != int(b["count"]):
				return int(a["count"]) > int(b["count"])
			return float(a["tie"]) < float(b["tie"])
		)
		for line: Dictionary in lines:
			if near_achieved >= near_win_target or extras.size() >= requested:
				break
			var is_row: bool = line["row"]
			var index: int = line["index"]
			if _line_count(occupied, is_row, index, board_size) >= board_size - 1:
				near_achieved += 1
				continue
			var holes: Array[Vector2i] = []
			for offset in range(board_size):
				var cell := Vector2i(offset, index) if is_row else Vector2i(index, offset)
				if not occupied.has(cell):
					holes.append(cell)
			for hole_index in range(holes.size() - 1, 0, -1):
				var other := rng.randi_range(0, hole_index)
				var saved := holes[hole_index]
				holes[hole_index] = holes[other]
				holes[other] = saved
			for hole in holes:
				if extras.size() >= requested:
					break
				if _line_count(occupied, is_row, index, board_size) >= board_size - 1:
					break
				if _completes_line(occupied, hole, board_size):
					continue
				occupied[hole] = true
				extras.append({"x": hole.x, "y": hole.y, "color": _extra_color(hole, palette_count)})
			if _line_count(occupied, is_row, index, board_size) == board_size - 1:
				near_achieved += 1
	var candidates: Array[Vector2i] = []
	for y in range(board_size):
		for x in range(board_size):
			var cell := Vector2i(x, y)
			if not occupied.has(cell):
				candidates.append(cell)
	for index in range(candidates.size() - 1, 0, -1):
		var other := rng.randi_range(0, index)
		var saved := candidates[index]
		candidates[index] = candidates[other]
		candidates[other] = saved
	for cell in candidates:
		if extras.size() >= requested:
			break
		if _completes_line(occupied, cell, board_size):
			continue
		occupied[cell] = true
		extras.append({"x": cell.x, "y": cell.y, "color": _extra_color(cell, palette_count)})
	return {
		"cells": extras, "extra_applied": extras.size(),
		"near_win_applied": _count_near_lines(occupied, board_size),
	}

static func _extra_color(cell: Vector2i, palette_count: int) -> int:
	return (floori(float(cell.x) / 2.0) + floori(float(cell.y) / 2.0)) % maxi(1, palette_count)

static func _line_count(occupied: Dictionary, is_row: bool, index: int, board_size: int) -> int:
	var count := 0
	for offset in range(board_size):
		var cell := Vector2i(offset, index) if is_row else Vector2i(index, offset)
		if occupied.has(cell):
			count += 1
	return count

static func _completes_line(occupied: Dictionary, cell: Vector2i, board_size: int) -> bool:
	var row_count := _line_count(occupied, true, cell.y, board_size)
	var column_count := _line_count(occupied, false, cell.x, board_size)
	return row_count + 1 >= board_size or column_count + 1 >= board_size

static func _count_near_lines(occupied: Dictionary, board_size: int) -> int:
	var count := 0
	for coordinate in range(board_size):
		if _line_count(occupied, true, coordinate, board_size) == board_size - 1:
			count += 1
		if _line_count(occupied, false, coordinate, board_size) == board_size - 1:
			count += 1
	return count

static func _board_scale(config: GameRulesConfig) -> float:
	return float(maxi(1, config.board_size) * maxi(1, config.board_size)) / 64.0

static func _initial_setup(seed: int, config: GameRulesConfig, requested: int, difficulty: float) -> Dictionary:
	var pool := _shape_pool(config)
	var board_size := maxi(1, config.board_size)
	var tray_count := maxi(1, config.tray_count)
	var target := clampi(requested, 1, maxi(1, board_size * board_size - 1))
	if pool.is_empty():
		return _invalid_setup(seed, target, "invalid_shape_pool")
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	var best: Dictionary = {}
	var attempted := 0
	for attempt in range(SETUP_ATTEMPTS):
		attempted = attempt + 1
		var pieces := _pick_pieces(pool, tray_count, board_size * board_size - target, board_size, rng)
		var candidate := _candidate(board_size, pieces, target, difficulty, config.palette.size(), rng, false)
		if candidate.is_empty():
			continue
		if best.is_empty() or candidate["initial_cells"].size() > best["initial_cells"].size():
			best = candidate
		if candidate["initial_cells"].size() == target:
			break
	if best.is_empty():
		# A row-major reservation of the smallest configured shape is the finite
		# fallback. It never invents a rotated shape or changes the play rules.
		var pieces: Array[PieceData] = []
		for _index in range(tray_count):
			pieces.append(pool[0].duplicate_piece())
		rng.seed = seed
		best = _candidate(board_size, pieces, target, difficulty, config.palette.size(), rng, true)
	if best.is_empty():
		return _invalid_setup(seed, target, "board_cannot_fit_initial_tray")
	best["initial_diagnostics"] = {
		"seed": seed,
		"reason": "reserved_route" if best["initial_cells"].size() == target else "reserved_route_reduced_density",
		"requested_occupied": target,
		"initial_occupied": best["initial_cells"].size(),
		"setup_attempts": attempted,
		"solution_certified": true
	}
	return best

static func _pick_pieces(pool: Array[PieceData], count: int, empty_budget: int, board_size: int, rng: RandomNumberGenerator) -> Array[PieceData]:
	var pieces: Array[PieceData] = []
	var minimum := pool[0].cell_count()
	# Keep room for at least one empty cell per row and column in addition to
	# the reserved route. Shared holes usually leave more spare cells than this.
	var budget := maxi(minimum * count, empty_budget - ceili(float(board_size) / 2.0))
	for index in range(count):
		var affordable: Array[PieceData] = []
		for piece in pool:
			if piece.cell_count() + minimum * (count - index - 1) <= budget:
				affordable.append(piece)
		var chosen: PieceData = affordable[rng.randi_range(0, affordable.size() - 1)]
		pieces.append(chosen.duplicate_piece())
		budget -= chosen.cell_count()
	return pieces

static func _candidate(board_size: int, pieces: Array[PieceData], target: int, difficulty: float, palette_count: int, rng: RandomNumberGenerator, deterministic: bool) -> Dictionary:
	var reserved_board := BoardRules.new(board_size)
	var reserved: Dictionary = {}
	var solution: Array[Dictionary] = []
	for index in range(pieces.size()):
		var legal := reserved_board.get_legal_origins(pieces[index])
		if legal.is_empty():
			return {}
		var origin: Vector2i = legal[0] if deterministic else legal[rng.randi_range(0, legal.size() - 1)]
		reserved_board.place(pieces[index], origin, 0)
		for local_cell in pieces[index].cells:
			reserved[origin + local_cell] = true
		solution.append({"piece_index": index, "origin": origin})
	_protect_line_holes(reserved, board_size, rng)
	var cells := _fill_layout(reserved, board_size, target, difficulty, maxi(1, palette_count), rng)
	if cells.is_empty():
		return {}
	var board := BoardRules.new(board_size)
	for cell in cells:
		board.set_cell(cell["x"], cell["y"], cell["color"])
	if not _replay_solution(board, pieces, solution):
		return {}
	return {"initial_cells": cells, "initial_pieces": pieces, "initial_solution": solution}

static func _protect_line_holes(protected: Dictionary, board_size: int, rng: RandomNumberGenerator) -> void:
	var empty_rows: Array[int] = []
	var empty_columns: Array[int] = []
	for coordinate in range(board_size):
		var row_has_hole := false
		var column_has_hole := false
		for other in range(board_size):
			row_has_hole = row_has_hole or protected.has(Vector2i(other, coordinate))
			column_has_hole = column_has_hole or protected.has(Vector2i(coordinate, other))
		if not row_has_hole:
			empty_rows.append(coordinate)
		if not column_has_hole:
			empty_columns.append(coordinate)
	while not empty_rows.is_empty() or not empty_columns.is_empty():
		var y: int = empty_rows.pop_back() if not empty_rows.is_empty() else rng.randi_range(0, board_size - 1)
		var x: int = empty_columns.pop_back() if not empty_columns.is_empty() else rng.randi_range(0, board_size - 1)
		protected[Vector2i(x, y)] = true

static func _fill_layout(protected: Dictionary, board_size: int, target: int, difficulty: float, palette_count: int, rng: RandomNumberGenerator) -> Array[Dictionary]:
	var candidates: Array[Dictionary] = []
	var anchor := Vector2(rng.randf_range(0.0, board_size - 1), rng.randf_range(0.0, board_size - 1))
	for y in range(board_size):
		for x in range(board_size):
			var position := Vector2i(x, y)
			if protected.has(position):
				continue
			var distance := Vector2(position).distance_to(anchor) / float(board_size)
			# Earlier boards leave broad open areas; later boards distribute the
			# occupied cells more widely while preserving a certified route.
			var priority := rng.randf() + distance * (1.0 - difficulty) * 2.0
			candidates.append({"position": position, "priority": priority})
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["priority"] < b["priority"])
	var cells: Array[Dictionary] = []
	var color_offset := rng.randi_range(0, palette_count - 1)
	for index in range(mini(target, candidates.size())):
		var position: Vector2i = candidates[index]["position"]
		var color := (floori(float(position.x) / 2.0) + floori(float(position.y) / 2.0) + color_offset) % palette_count
		cells.append({"x": position.x, "y": position.y, "color": color})
	return cells

static func _replay_solution(board: BoardRules, pieces: Array[PieceData], solution: Array[Dictionary]) -> bool:
	var replay := board.duplicate_board()
	if solution.size() != pieces.size():
		return false
	var used: Dictionary = {}
	for step in solution:
		var index: int = step["piece_index"]
		var origin: Vector2i = step["origin"]
		if index < 0 or index >= pieces.size() or used.has(index) or not replay.can_place(pieces[index], origin):
			return false
		replay.place(pieces[index], origin, 0)
		replay.clear_full_lines()
		used[index] = true
	return used.size() == pieces.size()

static func _shape_pool(config: GameRulesConfig) -> Array[PieceData]:
	var pool: Array[PieceData] = []
	for definition in config.shape_pool:
		var piece: PieceData = null
		if definition is ShapeDefinition:
			piece = definition.to_piece()
		elif definition is PieceData:
			piece = definition.duplicate_piece()
		elif definition is Dictionary:
			piece = PieceData.new(Vector2i.ZERO, definition.get("cells", []), str(definition.get("shape_id", "")))
		if piece != null and piece.is_valid_for_config(config):
			pool.append(piece)
	pool.sort_custom(func(a: PieceData, b: PieceData) -> bool: return a.cell_count() < b.cell_count())
	return pool

static func _invalid_setup(seed: int, target: int, reason: String) -> Dictionary:
	return {
		"initial_setup_invalid": true,
		"initial_cells": [], "initial_pieces": [], "initial_solution": [],
		"initial_diagnostics": {
			"seed": seed, "reason": reason, "requested_occupied": target,
			"initial_occupied": 0, "solution_certified": false
		}
	}
