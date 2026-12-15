extends SceneTree

## M1a 数据生成器（一次性/可重跑）。
##
## 在**临时副本**里运行，生成标准 .tres，再把 data/ 拷回仓库：
##   cp tools/gen_m1_data.gd <临时副本>/probe/ && Godot --headless --path <临时副本> --script res://probe/gen_m1_data.gd
##
## 不在仓库里直接跑：编辑器占着 .godot，ResourceSaver 会跟它抢缓存。
## 生成的是占位角色 A/B/C/D；正式内容由用户替换。

const CHARACTERS := [
	{"id": &"guardian", "name": "守卫 A", "atk": 8, "hp": 90, "order": 0,
	 "desc": "占位：高血低攻。ZOC 与其他角色一致。"},
	{"id": &"duelist", "name": "斗士 B", "atk": 14, "hp": 60, "order": 1,
	 "desc": "占位：高攻低血。"},
	{"id": &"caster", "name": "术士 C", "atk": 10, "hp": 70, "order": 2,
	 "desc": "占位：均衡攻击/血量。"},
	{"id": &"support", "name": "支援 D", "atk": 9, "hp": 75, "order": 3,
	 "desc": "占位：偏低攻、偏高血。"},
]


func _initialize() -> void:
	var def_script := load("res://scripts/character/character_def.gd")
	var pool_script := load("res://scripts/character/character_pool.gd")
	var roster_script := load("res://scripts/character/roster_def.gd")
	if def_script == null or pool_script == null or roster_script == null:
		printerr("找不到角色数据脚本；先在临时副本里完成一次 import")
		quit(1)
		return

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://data/characters"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://data/rosters"))

	var defs: Array = []
	for row in CHARACTERS:
		var path := "res://data/characters/%s.tres" % String(row["id"])
		# 已有文件不覆盖：用户可能已在编辑器里挂好 sprite_frames / 调好 visual_*。
		# 需要重新生成占位数据时，先手动删除对应 .tres。
		if FileAccess.file_exists(path):
			var existing = load(path)
			if existing != null:
				defs.append(existing)
				print("skip existing ", path)
				continue
		var def = def_script.new()
		def.id = row["id"]
		def.display_name = row["name"]
		def.description = row["desc"]
		def.atk = int(row["atk"])
		def.max_hp = int(row["hp"])
		def.card_index = int(row["order"])
		var err := ResourceSaver.save(def, path)
		if err != OK:
			printerr("保存失败 %s：%s" % [path, error_string(err)])
			quit(1)
			return
		# **重新 load 一次**：让池子里引用的是外部 .tres，而不是把定义内嵌成 sub_resource。
		# 否则改 data/characters/*.tres 不会影响池子，等于有两个真相。
		var loaded = load(path)
		if loaded == null:
			printerr("生成后加载失败：%s" % path)
			quit(1)
			return
		defs.append(loaded)
		print("saved ", path)

	var pool_path := "res://data/character_pool.tres"
	if FileAccess.file_exists(pool_path):
		print("skip existing ", pool_path)
	else:
		var pool = pool_script.new()
		for d in defs:
			pool.characters.append(d)
		var pool_err := ResourceSaver.save(pool, pool_path)
		if pool_err != OK:
			printerr("保存角色池失败：%s" % error_string(pool_err))
			quit(1)
			return

	var roster_path := "res://data/rosters/debug_roster.tres"
	if FileAccess.file_exists(roster_path):
		print("skip existing ", roster_path)
	else:
		var roster = roster_script.new()
		for id in [&"guardian", &"duelist", &"caster"]:
			roster.player_ids.append(id)
		for id in [&"support", &"guardian", &"duelist"]:
			roster.enemy_ids.append(id)
		var roster_err := ResourceSaver.save(roster, roster_path)
		if roster_err != OK:
			printerr("保存阵容失败：%s" % error_string(roster_err))
			quit(1)
			return

	print("M1a 数据生成完成（已有文件会跳过）")
	quit(0)
