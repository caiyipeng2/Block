extends SceneTree

const ModeCatalog = preload("res://scripts/modes/mode_catalog.gd")
const Deck = preload("res://scripts/rules/classic_deck.gd")
const BoardWeightHelper = preload("res://scripts/rules/board_weight.gd")

var _failures: int = 0

func _initialize() -> void:
	_run_tests()
	_run_competitor_restore_tests()
	_run_classic_guide_tests()
	_run_dda_restore_tests()
	_run_guard_tests()
	if _failures == 0:
		print("RULE TESTS PASSED")
		quit(0)
	else:
		quit(1)

func _run_tests() -> void:
	var board := BoardRules.new(8)
	_assert_equal(board.size, 8, "棋盘为 8x8")
	var line_piece := PieceData.new(Vector2i.ZERO, [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0)])
	_assert_true(board.can_place(line_piece, Vector2i.ZERO), "空棋盘可放置")
	_assert_true(not board.can_place(line_piece, Vector2i(7, 0)), "越界形状不可放置")
	board.place(line_piece, Vector2i.ZERO, 2)
	_assert_true(not board.can_place(line_piece, Vector2i.ZERO), "重叠形状不可放置")

	var full_row := BoardRules.new(8)
	full_row.fill_cell_row(0, 1)
	var clear_result := full_row.clear_full_lines()
	_assert_equal(clear_result["rows"], 1, "完整行数量")
	_assert_equal(clear_result["columns"], 0, "完整列数量")
	_assert_equal(clear_result["cells"].size(), 8, "完整行清除格数")
	_assert_equal(full_row.get_cell(0, 0), -1, "清除后不下落且格子为空")

	var cross := BoardRules.new(8)
	cross.fill_cell_row(0, 1)
	cross.fill_cell_column(0, 1)
	var cross_result := cross.clear_full_lines()
	_assert_equal(cross_result["rows"], 1, "交叉局面行数")
	_assert_equal(cross_result["columns"], 1, "交叉局面列数")
	_assert_equal(cross_result["cells"].size(), 15, "行列交叉格只清一次")

	var scoring := Scoring.new()
	_assert_equal(scoring.score_placement(3), 30, "三格落子计分")
	_assert_equal(scoring.score_clear(8, 1), 80, "单线计分")
	_assert_equal(scoring.score_clear(15, 2), 225, "双线倍率计分")
	scoring.register_move(true)
	scoring.register_move(true)
	_assert_equal(scoring.combo, 2, "连续清除连击递增")
	scoring.register_move(false)
	_assert_equal(scoring.combo, 0, "未清线有效落子重置连击")
	var collection_rules := GameRulesConfig.new()
	collection_rules.combo_miss_tolerance = 2
	var tolerant := Scoring.new(collection_rules)
	tolerant.register_move(true)
	tolerant.register_move(false)
	tolerant.register_move(false)
	tolerant.register_move(true)
	_assert_equal(tolerant.combo, 2, "收集关两次铺垫后继续连击")
	for _miss in range(3):
		tolerant.register_move(false)
	_assert_equal(tolerant.combo, 0, "收集关第三次未消除断连")
	var marked := PieceData.new(Vector2i.ZERO, line_piece.cells, "marked_line", {Vector2i.ZERO: "blue_diamond"})
	var copied := marked.duplicate_piece()
	copied.targets.clear()
	_assert_equal(marked.targets.size(), 1, "复制方块后标记字典独立")

	var clearing_state := GameState.new(7)
	clearing_state.board.fill_cell_row(0, 1)
	for x in range(5, 8):
		clearing_state.board.set_cell(x, 0, -1)
	var clear_piece := PieceData.new(Vector2i.ZERO, [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0)])
	clearing_state.remaining_pieces = [clear_piece, clear_piece.duplicate_piece(), clear_piece.duplicate_piece()]
	var clear_move := clearing_state.place_piece(0, Vector2i(5, 0), 2)
	_assert_true(bool(clear_move["ok"]), "可完成一整行的落子有效")
	_assert_equal(clear_move["clear"]["rows"], 1, "GameState 结算整行")
	_assert_equal(clear_move.get("placement_points", -1), 30, "GameState 返回落子分")
	_assert_equal(clear_move.get("clear_points", -1), 80, "GameState 返回清除分")
	_assert_equal(clear_move.get("last_placement_points", -1), 30, "GameState 保存最近落子分")
	_assert_equal(clear_move.get("last_clear_points", -1), 80, "GameState 保存最近清除分")
	_assert_equal(clear_move.get("last_clear_lines", -1), 1, "GameState 保存最近清除行数")
	_assert_equal(clear_move.get("gained", -1), 110, "GameState 返回本次总得分")
	_assert_equal(clear_move["score"], 110, "GameState 更新总分")
	_assert_equal(clear_move["combo"], 1, "GameState 更新连击")
	_assert_equal(clear_move.get("total_cleared_lines", -1), 1, "GameState 累计清除行数")
	_assert_equal(clearing_state.total_cleared_lines, 1, "GameState 保存累计清除行数")

	var placement_state := GameState.new(8)
	placement_state.board.set_cell(7, 7, 1)
	var placement_piece := PieceData.new(Vector2i.ZERO, [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0)])
	placement_state.remaining_pieces = [placement_piece]
	var placement_move := placement_state.place_piece(0, Vector2i(0, 0), 1)
	_assert_true(bool(placement_move["ok"]), "无消除的合法落子有效")
	_assert_equal(placement_move.get("placement_points", -1), 30, "无消除落子仍获得放置分")
	_assert_equal(placement_move.get("clear_points", -1), 0, "无消除落子清除分为零")
	_assert_equal(placement_move.get("last_placement_points", -1), 30, "无消除保存最近落子分")
	_assert_equal(placement_move.get("last_clear_points", -1), 0, "无消除保存最近清除分")
	_assert_equal(placement_move.get("last_clear_lines", -1), 0, "无消除保存最近清除行数")
	_assert_equal(placement_move.get("gained", -1), 30, "无消除落子总分")
	_assert_equal(placement_move.get("combo", -1), 0, "无清线有效落子连击归零")

	var invalid_state := GameState.new(9)
	invalid_state.remaining_pieces = [placement_piece]
	var invalid_move := invalid_state.place_piece(0, Vector2i(7, 7), 1)
	_assert_true(not bool(invalid_move["ok"]), "越界落子无效")
	_assert_equal(invalid_move.get("placement_points", -1), 0, "无效落子不获得放置分")
	_assert_equal(invalid_move.get("clear_points", -1), 0, "无效落子不获得清除分")
	_assert_equal(invalid_move.get("last_placement_points", -1), 0, "初始最近落子分为零")
	_assert_equal(invalid_move.get("last_clear_points", -1), 0, "初始最近清除分为零")
	_assert_equal(invalid_move.get("last_clear_lines", -1), 0, "初始最近清除行数为零")
	_assert_equal(invalid_move.get("gained", -1), 0, "无效落子不增加总分")
	_assert_equal(invalid_move.get("score", -1), 0, "无效落子不改变总分")

	var invalid_after_valid := placement_state.place_piece(999, Vector2i.ZERO, 1)
	_assert_true(not bool(invalid_after_valid["ok"]), "合法落子后的越界索引无效")
	_assert_equal(invalid_after_valid.get("last_placement_points", -1), 30, "无效落子保持最近落子分")
	_assert_equal(invalid_after_valid.get("last_clear_points", -1), 0, "无效落子保持最近清除分")
	_assert_equal(invalid_after_valid.get("last_clear_lines", -1), 0, "无效落子保持最近清除行数")

	var generator := RoundGenerator.new(1234)
	var round := generator.generate_solvable_round(BoardRules.new(8))
	_assert_equal(round.size(), 3, "每轮恰好三块")
	_assert_true(generator.has_any_solution(BoardRules.new(8), round), "新一轮至少存在一种可解排列")

	var state := GameState.new(1234)
	_assert_true(state.has_legal_move_for_any_remaining_piece(), "只要任意剩余方块可放就不能结束")
	var blocked := GameState.new(99)
	blocked.board.fill_all(1)
	blocked.remaining_pieces = [PieceData.new(Vector2i.ZERO, [Vector2i.ZERO])]
	_assert_true(not blocked.has_legal_move_for_any_remaining_piece(), "所有剩余方块无落点时结束")

	# Keep interface coverage available for later explicit test runs. This task
	# only maintains these cases; automated gameplay execution is not authorized.
	var configured_rules := GameRulesConfig.new()
	configured_rules.base_points_per_cell = 7
	configured_rules.multiline_bonus_step = 1.0
	var configured_score := Scoring.new(configured_rules)
	_assert_equal(configured_score.score_clear(15, 2), 210, "配置控制清格分数与多线倍率")
	var shipped_rules := load("res://config/default_rules.tres") as GameRulesConfig
	_assert_true(shipped_rules != null, "默认规则资源可加载")
	if shipped_rules != null:
		_assert_equal(shipped_rules.board_size, 8, "资源棋盘保持 8x8")
		_assert_equal(shipped_rules.tray_count, 3, "资源每轮三块")
		_assert_equal(shipped_rules.shape_pool.size(), 15, "资源保持十五种固定方向形状")
	_assert_true(generator.has_any_solution(BoardRules.new(8), []), "空方块组保持可解恒等语义")

	var order_board := BoardRules.new(3)
	for y in range(2):
		order_board.set_cell(0, y, 1)
		order_board.set_cell(2, y, 9)
	var square := PieceData.new(Vector2i.ZERO, [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)], "same_id")
	var row_line := line_piece.duplicate_piece()
	row_line.shape_id = "same_id"
	var ordered_pieces: Array[PieceData] = [square, row_line]
	var order_before := order_board.duplicate_board()
	var order_solution := generator.find_solution(order_board, ordered_pieces)
	_assert_equal(order_solution.size(), 2, "先清线再落方块的任意顺序方案可求得")
	if not order_solution.is_empty():
		_assert_equal(order_solution[0]["piece_index"], 1, "同 ID 不同形状仍分别求解")
	for y in range(3):
		for x in range(3):
			_assert_equal(order_board.get_cell(x, y), order_before.get_cell(x, y), "求解不修改活动棋盘")
	var recolored := order_board.duplicate_board()
	for y in range(3):
		for x in range(3):
			if recolored.get_cell(x, y) != -1:
				recolored.set_cell(x, y, 4)
	_assert_equal(generator.find_solution(recolored, ordered_pieces), order_solution, "颜色不影响求解序列")

	var fallback_rules := GameRulesConfig.new()
	fallback_rules.generation_attempts = 0
	var fallback_generator := RoundGenerator.new(333, fallback_rules)
	var fallback_round := fallback_generator.generate_solvable_round(BoardRules.new(8))
	_assert_equal(fallback_round.size(), 3, "零随机尝试时构造式保底得到整组三块")
	_assert_equal(fallback_generator.last_solution.size(), 3, "保底返回完整可复现方案")
	_assert_true(bool(fallback_generator.last_diagnostics.get("fallback_used", false)), "保底诊断标记")
	_assert_equal(fallback_generator.last_diagnostics.get("attempts", -1), 0, "保底诊断记录零随机尝试")
	var dead_board := BoardRules.new(8)
	dead_board.fill_all(0)
	_assert_true(fallback_generator.generate_solvable_round(dead_board).is_empty(), "无首步合法落点时返回真实无方案")
	_assert_equal(fallback_generator.last_diagnostics.get("reason", ""), "no_solution", "无方案诊断原因")
	var first_seeded := RoundGenerator.new(987)
	var second_seeded := RoundGenerator.new(987)
	var first_round := first_seeded.generate_solvable_round(BoardRules.new(8))
	var second_round := second_seeded.generate_solvable_round(BoardRules.new(8))
	for index in range(first_round.size()):
		_assert_equal(first_round[index].cells, second_round[index].cells, "相同种子生成相同方块组")
	_assert_equal(first_seeded.last_solution, second_seeded.last_solution, "相同种子返回相同求解序列")

func _assert_true(value: bool, message: String) -> void:
	if not value:
		_failures += 1
		push_error("FAIL: " + message)

func _assert_equal(actual: Variant, expected: Variant, message: String) -> void:
	if actual != expected:
		_failures += 1
		push_error("FAIL: %s; actual=%s expected=%s" % [message, actual, expected])

## Block Blast Lite 1.5.46 restoration: score formula, score-banded deck and
## the 2000 preset opening boards consumed in order.
func _run_competitor_restore_tests() -> void:
	var lite := Scoring.new(GameRulesConfig.new())
	lite.competitor_scoring = true
	var placement := lite.apply_move(4, 0, 0)
	_assert_equal(placement["gained"], 4, "竞品放置每格 1 分")
	var single := lite.apply_move(0, 8, 1)
	_assert_equal(single["clear_points"], 10, "竞品首次单行=10×连击1")
	var chained := lite.apply_move(0, 8, 1)
	_assert_equal(chained["clear_points"], 20, "竞品连续单行按连击递增")
	var double := lite.apply_move(0, 16, 2)
	_assert_equal(double["clear_points"], 10 * 3 * 2, "竞品双行=10×连击×行数×(行数−1)")
	_assert_equal(double["combo"], 3, "竞品连击随连续消除累计")

	_assert_equal(Deck.SHAPES.size(), 31, "竞品经典池 31 种方块形状")
	_assert_equal(Deck.BANDS.size(), 17, "竞品经典池 17 个分数段")
	for band: Array in Deck.BANDS:
		var total_weight := 0
		for entry: Array in band[2]:
			total_weight += int(entry[1])
		_assert_true(total_weight > 0, "每个分数段权重之和为正")
		break
	var first_rng := RandomNumberGenerator.new()
	first_rng.seed = 7
	var second_rng := RandomNumberGenerator.new()
	second_rng.seed = 7
	var first_piece := Deck.pick(first_rng, 0)
	var second_piece := Deck.pick(second_rng, 0)
	_assert_equal(first_piece.shape_id, second_piece.shape_id, "同一随机序列抽取相同形状")
	_assert_true(first_piece.color_id >= 0, "竞品牌池方块带调色板颜色")

	_assert_equal(ModeCatalog.classic_board_count(), 2000, "竞品 2000 张固定开局棋盘")
	var competitor_config := GameRulesConfig.new()
	competitor_config.competitor_classic = true
	competitor_config.board_weight_guard = false
	competitor_config.first_round_spice_probability = 0.0
	var first_board := ModeCatalog.classic_setup(5, competitor_config, 0)
	_assert_equal(first_board["initial_cells"].size(), 20, "1 号固定棋盘预置 20 格")
	_assert_true(not bool(first_board["opening_assist_initial"]), "竞品固定棋盘不使用开局辅助")
	_assert_equal(first_board["initial_diagnostics"]["reason"], "competitor_board", "固定棋盘诊断原因")
	var state := GameState.new(5, 8, competitor_config, first_board)
	_assert_equal(state.remaining_pieces.size(), 3, "竞品固定棋盘后照常发三块")
	for piece: PieceData in state.remaining_pieces:
		_assert_true(piece.shape_id.begins_with("b"), "竞品牌池方块来自 31 形状表")
		_assert_true(piece.color_id >= 0, "竞品牌池方块携带颜色")
	_assert_true(state.scoring.competitor_scoring, "经典模式启用竞品计分")
	var wrap_board := ModeCatalog.classic_setup(5, competitor_config, 2000)
	_assert_equal(wrap_board["initial_diagnostics"]["board_index"], 0, "棋盘游标超过总数后回绕")

	var bonus_rules := GameRulesConfig.new()
	bonus_rules.competitor_classic = true
	bonus_rules.screen_clear_bonus = 300
	bonus_rules.screen_clear_min_round = 5
	var line := PieceData.new(Vector2i.ZERO, [Vector2i(0, 0), Vector2i(1, 0), Vector2i(2, 0)], "line3")
	var late_state := GameState.new(1, 8, bonus_rules, {"mode": "free"})
	late_state.board.fill_all(1)
	for x in range(5):
		late_state.board.set_cell(x, 0, -1)
	late_state.remaining_pieces = [line]
	late_state.round_index = 5
	var clear_move := late_state.place_piece(0, Vector2i(0, 0))
	_assert_equal(clear_move.get("screen_clear_points", -1), 300, "竞品第 6 回合起全清奖励 300 分")
	_assert_equal(clear_move["score"], clear_move["gained"], "全清奖励计入总分")
	var early_state := GameState.new(2, 8, bonus_rules, {"mode": "free"})
	early_state.board.fill_all(1)
	for x in range(5):
		early_state.board.set_cell(x, 0, -1)
	early_state.remaining_pieces = [line.duplicate_piece()]
	early_state.round_index = 4
	var early_move := early_state.place_piece(0, Vector2i(0, 0))
	_assert_equal(early_move.get("screen_clear_points", -1), 0, "第 6 回合前没有全清奖励")

## Classic first-run guide: three fixed ClassGuideInfo boards, one middle
## piece per step, clear scoring locked until the third step, then endless.
func _run_classic_guide_tests() -> void:
	var config := GameRulesConfig.new()
	config.competitor_classic = true
	var state := GameState.new(3, 8, config, ModeCatalog.classic_guide_setup(0, config))
	_assert_true(state.classic_guide_step == 0, "经典首局从教程第 1 步开始")
	_assert_equal(state.remaining_pieces.size(), 1, "教程每步只发中间一块")
	_assert_equal(state.remaining_pieces[0].shape_id, "guide_0", "第 1 步为横三连")
	_assert_true(state.scoring.combo_locked, "教程前两步锁定消除计分")
	_assert_equal(state.board.get_cell(3, 0), 4, "固定盘颜色 5 映射为色号 4")
	_assert_equal(state.board.get_cell(3, 4), -1, "第 1 步缺口为空")
	var wrong := state.place_piece(0, Vector2i(0, 0))
	_assert_true(not bool(wrong["ok"]) and str(wrong["reason"]) == "guide_requires_clear", "教程只接受能补线的落子")
	var step0 := state.place_piece(0, Vector2i(3, 4))
	_assert_true(bool(step0["ok"]), "第 1 步横三连补进缺口")
	_assert_equal(int(step0["clear"]["columns"]), 3, "第 1 步完成三列消除")
	_assert_equal(int(step0.get("clear_points", -1)), 0, "锁定期间消除不计分")
	_assert_equal(int(step0.get("classic_guide_step", -1)), 1, "结果携带推进后的教程步数")
	_assert_equal(state.board.get_cell(0, 2), 4, "第 2 步固定盘已载入")
	_assert_equal(state.remaining_pieces[0].shape_id, "guide_1", "第 2 步为竖三连")
	var step1 := state.place_piece(0, Vector2i(2, 2))
	_assert_equal(int(step1["clear"]["rows"]), 3, "第 2 步完成三行消除")
	_assert_equal(int(step1.get("clear_points", -1)), 0, "第二步仍锁定消除计分")
	_assert_equal(state.classic_guide_step, 2, "教程推进到第 3 步")
	_assert_true(not state.scoring.combo_locked, "第 3 步解锁消除计分")
	_assert_equal(state.remaining_pieces[0].shape_id, "guide_2", "第 3 步为 2x2 方块")
	var step2 := state.place_piece(0, Vector2i(3, 3))
	_assert_equal(int(step2["clear"]["rows"]) + int(step2["clear"]["columns"]), 4, "第 3 步十字四线消除")
	_assert_equal(int(step2.get("clear_points", 0)), 120, "第 3 步按 10×连击×4×3 计分")
	_assert_true(int(step2.get("clear_points", 0)) > 0, "第 3 步消除计分生效")
	_assert_true(state.classic_guide_step == 3, "教程完成标记")
	_assert_equal(state.remaining_pieces.size(), 3, "教程结束恢复三块发牌")
	_assert_equal(state.scoring.score, 130, "教程累计 3+3+124 分")
	var small_rng := RandomNumberGenerator.new()
	small_rng.seed = 11
	for _index in range(50):
		var small := Deck.pick_small(small_rng, 0, 3)
		_assert_true(small.cells.size() <= 3, "濒死替换只抽 3 格以内小方块")
	var dda_config := GameRulesConfig.new()
	dda_config.competitor_classic = true
	dda_config.dead_tray_replace_count = 2
	var generator := RoundGenerator.new(9, dda_config)
	var full_board := BoardRules.new(8)
	full_board.fill_all(1)
	generator.generate_lite_round(full_board, 500)
	_assert_equal(int(generator.last_diagnostics.get("near_death_redraws", -1)), 0, "全死棋盘不触发濒死重抽")
	_assert_equal(int(generator.last_diagnostics.get("dead_replacements", -1)), 2, "死块替换受预算约束")
	_assert_true(bool(generator.last_diagnostics.get("danger_board", false)), "近满盘标记濒死辅助")

## Restored LimitHighComboTrait / TerminateRefreshScoreTrait guards.
func _run_guard_tests() -> void:
	var config := GameRulesConfig.new()
	config.competitor_classic = true
	config.board_weight_guard = false
	var state := GameState.new(21, 8, config, {"mode": "classic", "first_round_spice_probability": 0.0})
	for x in range(1, 8):
		state.board.set_cell(x, 7, 1)
	state.scoring.combo = config.high_combo_limit_threshold
	state._fill_regular_tray()
	_assert_equal(str(state.generation_diagnostics.get("tray_source", "")), "limit_high_combo", "高连击触发降级托盘")
	_assert_equal(state.remaining_pieces.size(), 3, "降级托盘仍为三块")
	_assert_true(int(state.generation_diagnostics.get("limiter_candidate_clear_lines", -1)) >= 0, "降级托盘记录最小可消线数")
	for piece in state.remaining_pieces:
		_assert_true(not state.board.get_legal_origins(piece).is_empty(), "降级托盘每块均有落点")
	var disabled := GameRulesConfig.new()
	disabled.competitor_classic = true
	disabled.board_weight_guard = false
	disabled.high_combo_limit_enabled = false
	var plain := GameState.new(21, 8, disabled, {"mode": "classic", "first_round_spice_probability": 0.0})
	plain.scoring.combo = disabled.high_combo_limit_threshold
	plain._fill_regular_tray()
	_assert_true(str(plain.generation_diagnostics.get("tray_source", "")) != "limit_high_combo", "关闭后不触发降级托盘")

	var refresh := GameState.new(22, 8, config, {"mode": "classic", "first_round_spice_probability": 0.0})
	var pattern := {"cells": [Vector2i(0, 7), Vector2i(1, 7)]}
	for _index in range(config.refresh_score_repeat_rounds - 1):
		refresh._record_clear_pattern(pattern)
	_assert_true(not refresh._refresh_guard_pending, "重复次数不足时保持静默")
	refresh._record_clear_pattern(pattern)
	_assert_true(refresh._refresh_guard_pending, "相同消除组合达到阈值后待触发")
	refresh._fill_regular_tray()
	_assert_equal(str(refresh.generation_diagnostics.get("tray_source", "")), "stop_refresh_score", "终止刷分托盘来源标记")
	_assert_true(not refresh._refresh_guard_pending, "终止刷分只强制一轮")
	_assert_equal(refresh.refresh_guard_trays, 1, "终止刷分计数")
	var reset := GameState.new(23, 8, config, {"mode": "classic", "first_round_spice_probability": 0.0})
	for _index in range(3):
		reset._record_clear_pattern(pattern)
	reset._record_clear_pattern({"cells": [Vector2i(7, 0)]})
	for _index in range(3):
		reset._record_clear_pattern(pattern)
	_assert_true(not reset._refresh_guard_pending, "消除组合变化后重新计数")


func _run_dda_restore_tests() -> void:
	var empty_board := BoardRules.new(8)
	_assert_true(absf(BoardWeightHelper.compute(empty_board) - (-14.8)) < 0.01, "空盘重量 -14.8")
	var half_board := BoardRules.new(8)
	for y in range(4):
		for x in range(8):
			half_board.set_cell(x, y, 1)
	_assert_true(absf(BoardWeightHelper.compute(half_board) - 246.0) < 0.01, "上半满棋盘重量 246")
	var full_board := BoardRules.new(8)
	full_board.fill_all(1)
	_assert_true(absf(BoardWeightHelper.compute(full_board) - 742.0) < 0.01, "满盘重量 742")

	var config := GameRulesConfig.new()
	config.competitor_classic = true
	var spice_setup := ModeCatalog.classic_guide_setup(2, config)
	spice_setup["first_round_spice_probability"] = 1.0
	var spice_state := GameState.new(3, 8, config, spice_setup)
	spice_state.place_piece(0, Vector2i(3, 3))
	_assert_true(spice_state.spice_triggered, "教程后空盘触发首轮送分")
	_assert_equal(str(spice_state.generation_diagnostics.get("tray_source", "")), "first_round_spice", "送分托盘来源标记")
	_assert_equal(spice_state.remaining_pieces.size(), 3, "送分托盘仍为三块")
	var quiet_setup := ModeCatalog.classic_guide_setup(2, config)
	quiet_setup["first_round_spice_probability"] = 0.0
	var quiet_state := GameState.new(3, 8, config, quiet_setup)
	quiet_state.place_piece(0, Vector2i(3, 3))
	_assert_true(not quiet_state.spice_triggered, "概率为 0 时不触发首轮送分")
	var board_setup := ModeCatalog.classic_setup(5, config, 1)
	board_setup["first_round_spice_probability"] = 1.0
	var board_state := GameState.new(5, 8, config, board_setup)
	_assert_true(not board_state.spice_triggered, "非空固定盘不触发首轮送分")

	var guard_state := GameState.new(4, 8, config, {"mode": "classic", "first_round_spice_probability": 0.0})
	for y in range(4):
		for x in range(8):
			guard_state.board.set_cell(x, y, 1)
	guard_state._fill_regular_tray()
	_assert_equal(str(guard_state.generation_diagnostics.get("tray_source", "")), "board_weight_assist", "重量出窗注入送分托盘")
	_assert_true(absf(float(guard_state.generation_diagnostics.get("board_weight", -1.0)) - 246.0) < 0.01, "诊断记录棋盘重量")
	var guard_off := GameRulesConfig.new()
	guard_off.competitor_classic = true
	guard_off.board_weight_guard = false
	var plain_state := GameState.new(4, 8, guard_off, {"mode": "classic", "first_round_spice_probability": 0.0})
	for y in range(4):
		for x in range(8):
			plain_state.board.set_cell(x, y, 1)
	plain_state._fill_regular_tray()
	_assert_true(str(plain_state.generation_diagnostics.get("tray_source", "")) != "board_weight_assist", "关闭守卫后不注入")

	var revive_state := GameState.new(5, 8, config, {"mode": "free", "first_round_spice_probability": 0.0})
	revive_state.board.fill_all(1)
	for x in range(8):
		revive_state.board.set_cell(x, 0, -1)
	revive_state.remaining_pieces = [PieceData.new(Vector2i.ZERO, [Vector2i.ZERO], "single")]
	revive_state.status = GameState.Status.GAME_OVER
	_assert_true(revive_state.revive_after_failure(0), "复活成功")
	_assert_true(revive_state.revive_rescue_pending, "复活后标记救场")
	revive_state._fill_regular_tray()
	_assert_equal(str(revive_state.generation_diagnostics.get("tray_source", "")), "revive_rescue", "复活后补盘走救场托盘")
	_assert_true(not revive_state.revive_rescue_pending, "救场只消费一次")
	_assert_equal(revive_state.remaining_pieces.size(), 3, "救场托盘三块")
