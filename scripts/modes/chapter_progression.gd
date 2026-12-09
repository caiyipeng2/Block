extends RefCounted

## Block Blast Lite chapter source (LevelConfigGameL61/L49, 96 levels).
## Maps and collect quotas are restored from the 1.1.5 resources bundle.
## Set SOURCE to "l49" for the easier target table, or ENABLED=false to fall
## back to the tuned config/adventure_levels.csv curve.
const PATH := "res://data/chapter_levels.json"
const SOURCE := "l61"
const ENABLED := true
const LEVEL_COUNT := 96
const CELL_COUNT := 64
const TARGET_KINDS := ["blue_diamond", "gold_gem", "yellow_star", "red_star", "purple_gem"]
const DIFFICULTY_LABELS := ["入门", "进阶", "挑战", "大师"]

static var _loaded := false
static var _levels: Dictionary = {}
static var _errors := PackedStringArray()
static var _weight_min := 0
static var _weight_max := 0

static func active() -> bool:
	return ENABLED

static func errors() -> PackedStringArray:
	if not _loaded:
		reload_data()
	return _errors.duplicate()

static func reload_data() -> PackedStringArray:
	_loaded = true
	_levels = {}
	_errors = PackedStringArray()
	_weight_min = 0
	_weight_max = 0
	if not ENABLED:
		return _errors.duplicate()
	var file := FileAccess.open(PATH, FileAccess.READ)
	if file == null:
		_errors.append("章节数据无法读取（%s，错误码 %d）" % [PATH, FileAccess.get_open_error()])
		return _errors.duplicate()
	var payload: Variant = JSON.parse_string(file.get_as_text())
	file.close()
	if not payload is Dictionary:
		_errors.append("章节数据不是有效 JSON 对象。")
		return _errors.duplicate()
	var raw_levels: Variant = payload.get(SOURCE, [])
	if not raw_levels is Array or raw_levels.size() != LEVEL_COUNT:
		_errors.append("章节数据 %s 需要 %d 关。" % [SOURCE, LEVEL_COUNT])
		return _errors.duplicate()
	for level in raw_levels:
		if not level is Dictionary:
			_errors.append("章节关卡条目格式错误。")
			continue
		var weight := int(level.get("weight_min", 0))
		_weight_min = weight if _weight_min == 0 else mini(_weight_min, weight)
		_weight_max = maxi(_weight_max, weight)
	if _errors.is_empty():
		for level in raw_levels:
			_parse_level(level)
	return _errors.duplicate()

static func level(level_id: int) -> Dictionary:
	if not _loaded:
		reload_data()
	var row: Dictionary = _levels.get(clampi(level_id, 1, LEVEL_COUNT), {})
	return row.duplicate(true)

static func level_count() -> int:
	return LEVEL_COUNT

static func _parse_level(level: Dictionary) -> void:
	var number := int(level.get("num", 0))
	var kind_type := int(level.get("type", 0))
	if number < 1 or number > LEVEL_COUNT:
		_errors.append("章节关卡编号超出范围：%d。" % number)
		return
	if _levels.has(number):
		_errors.append("章节关卡编号重复：%d。" % number)
		return
	if kind_type != 1 and kind_type != 2:
		_errors.append("章节第 %d 关的目标类型无效。" % number)
		return
	var map: Variant = level.get("map", [])
	if not map is Array or map.size() != CELL_COUNT:
		_errors.append("章节第 %d 关地图需要 %d 格。" % [number, CELL_COUNT])
		return
	var collect: Variant = level.get("collect", {})
	if not collect is Dictionary:
		_errors.append("章节第 %d 关收集目标格式错误。" % number)
		return
	var counts: Dictionary = {}
	var kind_map: Dictionary = {}
	var required_keys: Array[int] = []
	for raw_key in collect.keys():
		var key := int(str(raw_key))
		var amount := int(collect[raw_key])
		if key < 100 or amount <= 0:
			_errors.append("章节第 %d 关收集目标无效。" % number)
			return
		required_keys.append(key)
		counts[str(key)] = amount
	required_keys.sort()
	for index in range(required_keys.size()):
		if index >= TARGET_KINDS.size():
			_errors.append("章节第 %d 关收集物种类超过 %d 种。" % [number, TARGET_KINDS.size()])
			return
		kind_map[str(required_keys[index])] = TARGET_KINDS[index]
	var normalized_map: Array[int] = []
	for cell in map:
		var value := int(cell)
		if value < 0 or (value > 7 and value < 100):
			_errors.append("章节第 %d 关地图数值无效：%d。" % [number, value])
			return
		normalized_map.append(value)
	if kind_type == 2 and counts.is_empty():
		_errors.append("章节第 %d 关缺少收集目标。" % number)
		return
	var kind_counts: Dictionary = {}
	for kind: String in TARGET_KINDS:
		kind_counts[kind] = 0
	for kind in kind_map.values():
		var key := _key_for_kind(kind_map, kind)
		kind_counts[kind] = int(counts[key])
	var difficulty := 0.0
	if _weight_max > _weight_min:
		difficulty = clampf(float(int(level.get("weight_min", 0)) - _weight_min) / float(_weight_max - _weight_min) * 100.0, 0.0, 100.0)
	var difficulty_label: String = DIFFICULTY_LABELS[mini(int(difficulty / 25.0), DIFFICULTY_LABELS.size() - 1)]
	var row := {
		"level_id": number,
		"objective_type": "score" if kind_type == 1 else "collect",
		"target_score": int(level.get("target", 0)),
		"blue_diamond": int(kind_counts["blue_diamond"]),
		"gold_gem": int(kind_counts["gold_gem"]),
		"yellow_star": int(kind_counts["yellow_star"]),
		"red_star": int(kind_counts["red_star"]),
		"purple_gem": int(kind_counts["purple_gem"]),
		"difficulty": difficulty,
		"template_id": "fixed",
		"mirror": 0,
		"initial_fill": 0,
		"initial_markers": 0,
		"seed": 700000 + number * 7919,
		"difficulty_label": difficulty_label,
		"note": "竞品章节 · %s · 关卡 %d" % [SOURCE.to_upper(), number],
		"retry_assist_step": 20.0,
		"retry_assist_max": 60.0,
		"shape_profile": "mixed",
		"extra_blocks": 0,
		"near_win_lines": 0,
		"randomness": 50.0,
		"marker_rounds": clampi(roundi(10.0 / maxf(0.5, float(level.get("collect_efficiency", 1.0)))), 4, 24),
		"map": normalized_map,
		"collect_kinds": kind_map,
		"collect_efficiency": float(level.get("collect_efficiency", 1.0)),
		"collect_dense": int(level.get("collect_dense", 0)),
		"level_param": str(level.get("level_param", "")),
		"weight_min": int(level.get("weight_min", 0)),
		"weight_max": int(level.get("weight_max", 0)),
	}
	_levels[number] = row

static func _key_for_kind(kind_map: Dictionary, kind: String) -> String:
	for key in kind_map:
		if kind_map[key] == kind:
			return str(key)
	return ""

static func map_value_kind(value: int, kind_map: Dictionary) -> String:
	return str(kind_map.get(str(value), ""))
