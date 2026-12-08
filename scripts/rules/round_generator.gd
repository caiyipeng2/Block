class_name RoundGenerator
extends RefCounted

const Deck = preload("res://scripts/rules/classic_deck.gd")

var seed: int
var rules_config: GameRulesConfig
var _rng: RandomNumberGenerator
var max_attempts: int = 100
var candidate_samples: int = 1
var solution_count_cap: int = 8
var solution_node_budget: int = 2000
var _shape_pool: Array[PieceData] = []

var last_solution: Array[Dictionary] = []
var last_diagnostics: Dictionary = {}
var _round_counter: int = 0
var _search_nodes: int = 0
var _fallback_nodes: int = 0
var _round_nodes: int = 0
var _duplicate_candidates: int = 0
var _warning_emitted: bool = false
var _sampled_candidates: int = 0
var _random_sampled_candidates: int = 0
var _last_rating: Dictionary = {}
var _last_initial_origins: int = 0

func _init(initial_seed: int = 0, config: GameRulesConfig = null) -> void:
	seed = initial_seed
	rules_config = config if config != null else GameRulesConfig.new()
	_rng = RandomNumberGenerator.new()
	_rng.seed = initial_seed
	max_attempts = max(0, rules_config.generation_attempts)
	_shape_pool = _build_shape_pool(rules_config)

## Unified tray entry: classic/free modes use the pool sampler that mirrors the
## source game; everything else keeps the certified solvable generator.
func generate_tray(board: BoardRules, difficulty_score: int = 0) -> Array[PieceData]:
	if rules_config.lite_tray_sampling or rules_config.competitor_classic:
		return generate_lite_round(board, difficulty_score)
	return generate_solvable_round(board, [], difficulty_score)

## Direct pool sampling (Block Blast Lite semantics): draw tray_count pieces
## from the (score-filtered, optionally weighted) pool. A tray whose pieces all
## lack legal origins is rerolled per piece, up to dead_tray_replace_count
## replacements. A tray can stay unplayable on a nearly full board; callers
## end the round instead of pretending the draw is always solvable.
func generate_lite_round(board: BoardRules, difficulty_score: int = 0) -> Array[PieceData]:
	last_solution = []
	_warning_emitted = false
	_round_nodes = 0
	_search_nodes = 0
	_fallback_nodes = 0
	_duplicate_candidates = 0
	_sampled_candidates = 0
	_random_sampled_candidates = 0
	_last_rating = {}
	_last_initial_origins = 0
	var started_usec := Time.get_ticks_usec()
	var tray_count: int = maxi(0, rules_config.tray_count)
	var pool := _pool_for_score(difficulty_score)
	if board == null or tray_count <= 0 or pool.is_empty():
		last_diagnostics = _diagnostics(0, false, "invalid_config", started_usec)
		_log_generation_issue("RoundGenerator could not generate a round: invalid board, tray count, or shape pool.")
		_round_counter += 1
		return []
	var weights := _weights_for_pool(pool, difficulty_score)
	var use_deck: bool = rules_config.competitor_classic
	var danger := _is_danger_board(board)
	var tray: Array[PieceData] = []
	for _index in range(tray_count):
		tray.append(_draw_lite_piece(pool, weights, use_deck, difficulty_score).duplicate_piece())
	var replacements := _replace_dead_lite_pieces(board, tray, pool, weights, use_deck, difficulty_score, danger)
	# Near-death DDA: fewer than the configured minimum pieces fit. Redraw the
	# whole tray a bounded number of times and keep the most playable draw.
	var redraws := 0
	var best_playable := _playable_piece_count(board, tray)
	var best_origins := _total_legal_origins(board, tray)
	while best_playable > 0 and best_playable < rules_config.near_death_min_playable and redraws < rules_config.near_death_rerolls:
		redraws += 1
		var candidate: Array[PieceData] = []
		for _index in range(tray_count):
			candidate.append(_draw_lite_piece(pool, weights, use_deck, difficulty_score).duplicate_piece())
		var candidate_replacements := _replace_dead_lite_pieces(board, candidate, pool, weights, use_deck, difficulty_score, danger)
		var candidate_playable := _playable_piece_count(board, candidate)
		var candidate_origins := _total_legal_origins(board, candidate)
		if candidate_playable > best_playable or (candidate_playable == best_playable and candidate_origins > best_origins):
			tray = candidate
			replacements = candidate_replacements
			best_playable = candidate_playable
			best_origins = candidate_origins
		if best_playable >= rules_config.near_death_min_playable:
			break
	var playable := _tray_has_legal_move(board, tray)
	last_diagnostics = _diagnostics(1, false, "lite_tray", started_usec)
	last_diagnostics["lite_tray"] = true
	last_diagnostics["competitor_deck"] = use_deck
	last_diagnostics["pool_size"] = pool.size()
	last_diagnostics["danger_board"] = danger
	last_diagnostics["near_death_redraws"] = redraws
	last_diagnostics["late_tier"] = rules_config.late_pool_score > 0 and difficulty_score >= rules_config.late_pool_score
	last_diagnostics["dead_replacements"] = replacements
	last_diagnostics["tray_playable"] = playable
	_round_counter += 1
	if not playable:
		_log_generation_issue("RoundGenerator drew a dead tray for the current board.")
	return tray

## The source game's no-death layer replaces every piece without a legal
## origin individually (bounded by dead_tray_replace_count) instead of only
## replacing a completely dead tray.
func _replace_dead_lite_pieces(board: BoardRules, tray: Array[PieceData], pool: Array[PieceData], weights: Array[float], use_deck: bool, difficulty_score: int, danger: bool) -> int:
	var replacements := 0
	var limit := clampi(rules_config.dead_tray_replace_count, 0, tray.size())
	while replacements < limit:
		var replaced := false
		for index in range(tray.size()):
			if replacements >= limit:
				break
			if not board.get_legal_origins(tray[index]).is_empty():
				continue
			tray[index] = _draw_safe_lite_piece(pool, weights, use_deck, difficulty_score, danger).duplicate_piece()
			replacements += 1
			replaced = true
		if not replaced:
			break
	return replacements

## Fallback layer: on a nearly full board draw small shapes so the replaced
## piece has a real chance of fitting.
func _draw_safe_lite_piece(pool: Array[PieceData], weights: Array[float], use_deck: bool, difficulty_score: int, danger: bool) -> PieceData:
	if not danger:
		return _draw_lite_piece(pool, weights, use_deck, difficulty_score)
	if use_deck:
		return Deck.pick_small(_rng, difficulty_score, 3)
	var small: Array[PieceData] = []
	for piece in pool:
		if piece.cells.size() <= 3:
			small.append(piece)
	if small.is_empty():
		return _pick_piece(pool, weights)
	return small[_rng.randi_range(0, small.size() - 1)]

func _playable_piece_count(board: BoardRules, tray: Array[PieceData]) -> int:
	var count := 0
	for piece in tray:
		if not board.get_legal_origins(piece).is_empty():
			count += 1
	return count

func _total_legal_origins(board: BoardRules, tray: Array[PieceData]) -> int:
	var total := 0
	for piece in tray:
		total += board.get_legal_origins(piece).size()
	return total

func _is_danger_board(board: BoardRules) -> bool:
	if board == null:
		return false
	var occupied := 0
	for y in range(board.size):
		for x in range(board.size):
			if board.get_cell(x, y) >= 0:
				occupied += 1
	return board.size * board.size - occupied <= rules_config.danger_free_cells

## Competitor classic draws come from the restored 31-shape, score-banded
## deck; other modes keep the configured pool sampler.
func _draw_lite_piece(pool: Array[PieceData], weights: Array[float], use_deck: bool, difficulty_score: int) -> PieceData:
	if use_deck:
		return Deck.pick(_rng, difficulty_score)
	return _pick_piece(pool, weights)

func _tray_has_legal_move(board: BoardRules, tray: Array[PieceData]) -> bool:
	for piece in tray:
		if not board.get_legal_origins(piece).is_empty():
			return true
	return false

## Late-tier pool filter: drop configured easy ids once the score threshold is
## crossed, mirroring the source game's removeBlockArr pools.
func _pool_for_score(score: int) -> Array[PieceData]:
	if rules_config.late_pool_score <= 0 or score < rules_config.late_pool_score:
		return _shape_pool
	var removed := rules_config.late_remove_shape_ids
	if removed.is_empty():
		return _shape_pool
	var pruned: Array[PieceData] = []
	for piece in _shape_pool:
		if not removed.has(piece.shape_id):
			pruned.append(piece)
	if pruned.size() < maxi(1, rules_config.tray_count):
		return _shape_pool
	return pruned

## Empty weights keep the legacy uniform draw. Late tiers bias towards larger
## pieces by raising the bias to the number of cells above the pool minimum.
func _weights_for_pool(pool: Array[PieceData], score: int) -> Array[float]:
	var weights: Array[float] = []
	var late := rules_config.late_pool_score > 0 and score >= rules_config.late_pool_score
	var bias := rules_config.late_weight_bias if late else 1.0
	if bias <= 1.0:
		return weights
	var minimum_cells := 99
	for piece in pool:
		minimum_cells = mini(minimum_cells, piece.cells.size())
	for piece in pool:
		weights.append(pow(bias, float(piece.cells.size() - minimum_cells)))
	return weights

func _pick_piece(pool: Array[PieceData], weights: Array[float]) -> PieceData:
	if weights.is_empty():
		return pool[_rng.randi_range(0, pool.size() - 1)]
	var total := 0.0
	for weight in weights:
		total += weight
	var roll := _rng.randf() * total
	for index in range(pool.size()):
		roll -= weights[index]
		if roll <= 0.0:
			return pool[index]
	return pool[pool.size() - 1]

func generate_solvable_round(board: BoardRules, certified_fallback: Array[PieceData] = [], difficulty_score: int = 0) -> Array[PieceData]:
	last_solution = []
	_warning_emitted = false
	_round_nodes = 0
	_search_nodes = 0
	_fallback_nodes = 0
	_duplicate_candidates = 0
	_sampled_candidates = 0
	_random_sampled_candidates = 0
	_last_rating = {}
	_last_initial_origins = 0
	var started_usec := Time.get_ticks_usec()
	var tray_count: int = maxi(0, rules_config.tray_count)
	if board == null or tray_count <= 0 or _shape_pool.is_empty():
		last_diagnostics = _diagnostics(0, false, "invalid_config", started_usec)
		_log_generation_issue("RoundGenerator could not generate a round: invalid board, tray count, or shape pool.")
		_round_counter += 1
		return []

	var attempts := 0
	var sample_limit := clampi(candidate_samples, 1, 12)
	var ranked := sample_limit > 1 or not certified_fallback.is_empty()
	var best: Dictionary = {}
	var sampled_keys: Dictionary = {}
	if certified_fallback.size() == tray_count and _valid_candidate(certified_fallback):
		var certified_solution := find_solution(board, certified_fallback)
		_round_nodes += _search_nodes
		if certified_solution.size() == tray_count:
			best = _rate_candidate(board, certified_fallback, certified_solution, "certified_fallback")
			sampled_keys[_candidate_key(certified_fallback)] = true
	var impossible_candidates: Dictionary = {}
	for _attempt in range(max_attempts):
		attempts += 1
		var candidate: Array[PieceData] = []
		for _i in range(tray_count):
			candidate.append(_shape_pool[_rng.randi_range(0, _shape_pool.size() - 1)].duplicate_piece())
		var candidate_key := _candidate_key(candidate)
		if impossible_candidates.has(candidate_key):
			_duplicate_candidates += 1
			continue
		if ranked and sampled_keys.has(candidate_key):
			_duplicate_candidates += 1
			continue
		var solution := find_solution(board, candidate)
		_round_nodes += _search_nodes
		if solution.size() == tray_count:
			if not ranked:
				_sampled_candidates = 1
				_random_sampled_candidates = 1
				last_solution = _copy_solution(solution)
				last_diagnostics = _diagnostics(attempts, false, "random", started_usec)
				_round_counter += 1
				return candidate
			var rated := _rate_candidate(board, candidate, solution, "sampled_random")
			_random_sampled_candidates += 1
			sampled_keys[candidate_key] = true
			if best.is_empty() or _candidate_is_better(rated, best):
				best = rated
			if _random_sampled_candidates >= sample_limit:
				break
			continue
		impossible_candidates[candidate_key] = true
	if not best.is_empty():
		last_solution = _copy_solution(best["solution"])
		_last_rating = best["rating"].duplicate()
		_last_initial_origins = best["initial_legal_origins"]
		var reason: String = best["reason"]
		last_diagnostics = _diagnostics(attempts, reason == "certified_fallback", reason, started_usec)
		_round_counter += 1
		var selected: Array[PieceData] = best["pieces"]
		return selected

	# A constructive search places shapes while it searches. It avoids the old
	# exhaustive pool^tray_count tuple enumeration and still has no hard cutoff.
	var fallback := _constructive_fallback(board, tray_count)
	_round_nodes += _fallback_nodes
	if not fallback.is_empty():
		var fallback_solution := find_solution(board, fallback)
		_round_nodes += _search_nodes
		if fallback_solution.size() == tray_count:
			last_solution = _copy_solution(fallback_solution)
			if ranked:
				var fallback_rating := _rate_candidate(board, fallback, fallback_solution, "constructive_fallback")
				_last_rating = fallback_rating["rating"].duplicate()
				_last_initial_origins = fallback_rating["initial_legal_origins"]
			last_diagnostics = _diagnostics(attempts, true, "constructive_fallback", started_usec)
			_log_generation_issue("RoundGenerator used constructive fallback after random attempts.")
			_round_counter += 1
			return fallback

	last_diagnostics = _diagnostics(attempts, true, "no_solution", started_usec)
	_log_generation_issue("RoundGenerator found no solvable round for the current board.")
	_round_counter += 1
	return []

## Count placement sequences without exchanging identical tray shapes. Budget
## exhaustion reports a lower bound, never an unsolvability certificate.
func count_solutions(board: BoardRules, pieces: Array[PieceData], limit: int = 8, max_nodes: int = 2000) -> Dictionary:
	if board == null:
		return {"count": 0, "exact": true, "truncated": false, "nodes": 0}
	if pieces.is_empty():
		return {"count": 1, "exact": true, "truncated": false, "nodes": 0}
	var remaining: Array[int] = []
	for index in range(pieces.size()):
		if pieces[index] == null or pieces[index].cells.is_empty():
			return {"count": 0, "exact": true, "truncated": false, "nodes": 0}
		remaining.append(index)
	var context := {"count": 0, "nodes": 0, "capped": false, "truncated": false}
	_count_search(board, pieces, remaining, maxi(1, limit), maxi(0, max_nodes), context)
	return {
		"count": context["count"],
		"exact": not context["capped"] and not context["truncated"],
		"truncated": context["truncated"],
		"nodes": context["nodes"],
	}

func _count_search(board: BoardRules, pieces: Array[PieceData], remaining: Array[int], limit: int, max_nodes: int, context: Dictionary) -> void:
	if context["capped"] or context["truncated"]:
		return
	if context["nodes"] >= max_nodes:
		context["truncated"] = true
		return
	context["nodes"] += 1
	if remaining.is_empty():
		context["count"] += 1
		if context["count"] >= limit:
			context["capped"] = true
		return
	var seen_shapes: Dictionary = {}
	for position in range(remaining.size()):
		var index: int = remaining[position]
		var piece: PieceData = pieces[index]
		var identity := _piece_identity(piece)
		if seen_shapes.has(identity):
			continue
		seen_shapes[identity] = true
		for origin in board.get_legal_origins(piece):
			var next := board.duplicate_board()
			next.place(piece, origin, 1)
			next.clear_full_lines()
			var next_remaining: Array[int] = remaining.duplicate()
			next_remaining.remove_at(position)
			_count_search(next, pieces, next_remaining, limit, max_nodes, context)
			if context["capped"] or context["truncated"]:
				return

func _valid_candidate(pieces: Array[PieceData]) -> bool:
	for piece in pieces:
		if piece == null or not piece.is_valid_for_config(rules_config):
			return false
	return true

func _rate_candidate(board: BoardRules, pieces: Array[PieceData], solution: Array[Dictionary], reason: String) -> Dictionary:
	var rating := count_solutions(board, pieces, solution_count_cap, solution_node_budget)
	_round_nodes += int(rating["nodes"])
	_sampled_candidates += 1
	var initial_origins := 0
	var copy: Array[PieceData] = []
	for piece in pieces:
		initial_origins += board.get_legal_origins(piece).size()
		copy.append(piece.duplicate_piece())
	return {
		"pieces": copy,
		"solution": _copy_solution(solution),
		"rating": rating,
		"initial_legal_origins": initial_origins,
		"reason": reason,
	}

func _candidate_is_better(candidate: Dictionary, current: Dictionary) -> bool:
	var candidate_rating: Dictionary = candidate["rating"]
	var current_rating: Dictionary = current["rating"]
	var candidate_unique: bool = candidate_rating["exact"] and candidate_rating["count"] == 1
	var current_unique: bool = current_rating["exact"] and current_rating["count"] == 1
	if candidate_unique != current_unique:
		return candidate_unique
	# A zero lower bound after running out of nodes says nothing about difficulty;
	# the separate complete witness already proved this candidate is solvable.
	var candidate_count: int = candidate_rating["count"] if not candidate_rating["truncated"] and candidate_rating["count"] > 0 else maxi(1, solution_count_cap) + 1
	var current_count: int = current_rating["count"] if not current_rating["truncated"] and current_rating["count"] > 0 else maxi(1, solution_count_cap) + 1
	if candidate_count != current_count:
		return candidate_count < current_count
	if candidate_rating["exact"] != current_rating["exact"]:
		return candidate_rating["exact"]
	return candidate["initial_legal_origins"] < current["initial_legal_origins"]

func has_any_solution(board: BoardRules, pieces: Array[PieceData]) -> bool:
	if pieces.is_empty():
		return true
	return not find_solution(board, pieces).is_empty()

## Returns one complete placement sequence. An empty result means no solution;
## callers that need the empty-input identity should use has_any_solution().
func find_solution(board: BoardRules, pieces: Array[PieceData]) -> Array[Dictionary]:
	_search_nodes = 0
	var result: Array[Dictionary] = []
	if board == null or pieces.is_empty():
		return result
	var remaining: Array[int] = []
	for index in range(pieces.size()):
		if pieces[index] == null or pieces[index].cells.is_empty():
			return result
		remaining.append(index)
	var failed_states: Dictionary = {}
	var path: Array[Dictionary] = []
	if _search_solution(board, pieces, remaining, path, failed_states):
		result = _copy_solution(path)
	return result

func _search_solution(board: BoardRules, pieces: Array[PieceData], remaining: Array[int], path: Array[Dictionary], failed_states: Dictionary) -> bool:
	_search_nodes += 1
	if remaining.is_empty():
		return true
	var memo_key := _state_key(board, pieces, remaining)
	if failed_states.has(memo_key):
		return false
	var seen_shapes: Dictionary = {}
	for position in range(remaining.size()):
		var index: int = remaining[position]
		var piece: PieceData = pieces[index]
		if piece == null or piece.cells.is_empty():
			continue
		var identity := _piece_identity(piece)
		if seen_shapes.has(identity):
			continue
		seen_shapes[identity] = true
		for origin in board.get_legal_origins(piece):
			var next := board.duplicate_board()
			next.place(piece, origin, 1)
			next.clear_full_lines()
			path.append({"piece_index": index, "origin": origin})
			var next_remaining: Array[int] = remaining.duplicate()
			next_remaining.remove_at(position)
			if _search_solution(next, pieces, next_remaining, path, failed_states):
				return true
			path.pop_back()
	failed_states[memo_key] = true
	return false

func _constructive_fallback(board: BoardRules, tray_count: int) -> Array[PieceData]:
	_fallback_nodes = 0
	var failed_states: Dictionary = {}
	var chosen: Array[PieceData] = []
	return _constructive_search(board, tray_count, 0, chosen, failed_states)

func _constructive_search(board: BoardRules, tray_count: int, depth: int, chosen: Array[PieceData], failed_states: Dictionary) -> Array[PieceData]:
	_fallback_nodes += 1
	if depth == tray_count:
		var completed: Array[PieceData] = []
		for piece in chosen:
			completed.append(piece.duplicate_piece())
		return completed
	var memo_key := _occupancy_key(board) + "|depth=" + str(depth)
	if failed_states.has(memo_key):
		return []
	for piece in _shape_pool:
		for origin in board.get_legal_origins(piece):
			var next := board.duplicate_board()
			next.place(piece, origin, 1)
			next.clear_full_lines()
			chosen.append(piece.duplicate_piece())
			var result := _constructive_search(next, tray_count, depth + 1, chosen, failed_states)
			chosen.pop_back()
			if result.size() == tray_count:
				return result
	failed_states[memo_key] = true
	return []

func _build_shape_pool(config: GameRulesConfig) -> Array[PieceData]:
	var pool: Array[PieceData] = []
	var seen: Dictionary = {}
	for definition in config.shape_pool:
		var piece: PieceData = null
		if definition is ShapeDefinition:
			piece = definition.to_piece()
		elif definition is PieceData:
			piece = definition.duplicate_piece()
		elif definition is Dictionary:
			piece = PieceData.new(Vector2i.ZERO, definition.get("cells", []), str(definition.get("shape_id", "")))
		if piece == null or not piece.is_valid_for_config(config) or piece.cells.is_empty():
			continue
		var identity := _piece_identity(piece)
		if seen.has(identity):
			continue
		seen[identity] = true
		pool.append(piece)
	return pool

func _piece_identity(piece: PieceData) -> String:
	var coords := PackedStringArray()
	var minimum := Vector2i.ZERO
	if not piece.cells.is_empty():
		minimum = piece.cells[0]
	for cell in piece.cells:
		minimum.x = mini(minimum.x, cell.x)
		minimum.y = mini(minimum.y, cell.y)
	for cell in piece.cells:
		coords.append("%d:%d" % [cell.x - minimum.x, cell.y - minimum.y])
	coords.sort()
	return "cells:" + ",".join(coords)

func _candidate_key(pieces: Array[PieceData]) -> String:
	var identities := PackedStringArray()
	for piece in pieces:
		identities.append(_piece_identity(piece))
	identities.sort()
	return "|".join(identities)

func _state_key(board: BoardRules, pieces: Array[PieceData], remaining: Array[int]) -> String:
	var identities := PackedStringArray()
	for index in remaining:
		identities.append(_piece_identity(pieces[index]))
	identities.sort()
	return _occupancy_key(board) + "|pieces=" + "|".join(identities)

func _occupancy_key(board: BoardRules) -> String:
	var key := ""
	for y in range(board.size):
		for x in range(board.size):
			key += "1" if board.get_cell(x, y) != -1 else "0"
	return key

func _copy_solution(solution: Array[Dictionary]) -> Array[Dictionary]:
	var copy: Array[Dictionary] = []
	for step in solution:
		copy.append(step.duplicate(true))
	return copy

func _diagnostics(attempts: int, fallback_used: bool, reason: String, started_usec: int) -> Dictionary:
	return {
		"seed": seed,
		"round": _round_counter,
		"attempts": attempts,
		"fallback_used": fallback_used,
		"reason": reason,
		"nodes_elapsed": _round_nodes,
		"duplicate_candidates": _duplicate_candidates,
		"sampled_candidates": _sampled_candidates,
		"random_sampled_candidates": _random_sampled_candidates,
		"solution_count": _last_rating.get("count", -1),
		"solution_count_exact": _last_rating.get("exact", false),
		"truncated": _last_rating.get("truncated", false),
		"solution_count_nodes": _last_rating.get("nodes", 0),
		"initial_legal_origins": _last_initial_origins,
		"elapsed_ms": float(Time.get_ticks_usec() - started_usec) / 1000.0
	}

func _log_generation_issue(message: String) -> void:
	if _warning_emitted:
		return
	_warning_emitted = true
	push_warning(message)

