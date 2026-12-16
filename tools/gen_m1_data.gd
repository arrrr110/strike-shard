extends SceneTree

## 角色数据生成器（M1c 形象装载；一次性/可重跑）。
##
## 在**临时副本**里运行，生成标准 .tres，再把 data/ 拷回仓库：
##   cp tools/gen_m1_data.gd <临时副本>/probe/ && Godot --headless --path <临时副本> --script res://probe/gen_m1_data.gd
##
## 不在仓库里直接跑：编辑器占着 .godot，ResourceSaver 会跟它抢缓存。
## 生成：6 份角色视觉 SpriteFrames（data/characters/visuals/<id>.tres）、
## 6 份 CharacterDef（data/characters/<id>.tres）、角色池、调试卡组构筑。
## 已有文件不覆盖（保留用户在编辑器里的微调）；要重新生成先手动删对应文件。

## id 与立绘文件名一致；数值/名字都是占位，用户在编辑器里微调。
const CHARACTERS := [
	{"id": &"silver_spear", "name": "银枪", "atk": 10, "hp": 70, "order": 0,
	 "desc": "占位：基础角色。"},
	{"id": &"red_headband_sword", "name": "红巾刀兵", "atk": 13, "hp": 60, "order": 1,
	 "desc": "占位：高攻低血。"},
	{"id": &"red_headband_shield", "name": "红巾盾兵", "atk": 8, "hp": 90, "order": 2,
	 "desc": "占位：高血低攻。"},
	{"id": &"yellow_bandana_sword", "name": "黄巾刀兵", "atk": 11, "hp": 65, "order": 3,
	 "desc": "占位：攻血均衡偏攻。"},
	{"id": &"yellow_bandana_shield", "name": "黄巾盾兵", "atk": 8, "hp": 85, "order": 4,
	 "desc": "占位：高血低攻。"},
	{"id": &"black_gold_halberd", "name": "黑金戟兵", "atk": 14, "hp": 70, "order": 5,
	 "desc": "占位：高攻。"},
]

## 256×192 帧、scale 0.5；帧中心放在 (0, -42) ⇒ 脚底≈底座中心。
## 各角色独立微调直接改 data/characters/<id>.tres 里的 visual_*。
const VISUAL_SCALE := Vector2(0.5, 0.5)
const VISUAL_OFFSET := Vector2(0.0, -42.0)
## 静态图时代：五个语义动画名都指向同一张静态帧（表现靠程序化动效）。
const ANIM_NAMES := [&"idle", &"walk", &"attack", &"be_hit", &"zoc"]

## 调试卡组构筑测试数据：双方各 3 格、6 个角色互不重复（卡组 deck 均为 null）。
const PLAYER_BUILD := [&"silver_spear", &"red_headband_sword", &"red_headband_shield"]
const ENEMY_BUILD := [&"yellow_bandana_sword", &"yellow_bandana_shield", &"black_gold_halberd"]


func _initialize() -> void:
	var def_script := load("res://scripts/character/character_def.gd")
	var pool_script := load("res://scripts/character/character_pool.gd")
	var roster_script := load("res://scripts/character/roster_def.gd")
	var slot_script := load("res://scripts/character/build_slot.gd")
	if def_script == null or pool_script == null or roster_script == null or slot_script == null:
		printerr("找不到角色数据脚本；先在临时副本里完成一次 import")
		quit(1)
		return

	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://data/characters/visuals"))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://data/rosters"))

	var defs: Array = []
	for row in CHARACTERS:
		var id: StringName = row["id"]
		var tex_path := "res://data/characters/visuals/%s.png" % String(id)
		var tex = load(tex_path)
		if tex == null:
			printerr("找不到角色立绘：%s（需要先在临时副本里完成 import）" % tex_path)
			quit(1)
			return

		var sf_path := "res://data/characters/visuals/%s.tres" % String(id)
		var sf: SpriteFrames = null
		if FileAccess.file_exists(sf_path):
			sf = load(sf_path) as SpriteFrames
			print("skip existing ", sf_path)
		else:
			sf = _make_static_frames(tex)
			var sf_err := ResourceSaver.save(sf, sf_path)
			if sf_err != OK:
				printerr("保存失败 %s：%s" % [sf_path, error_string(sf_err)])
				quit(1)
				return
			sf = load(sf_path) as SpriteFrames
			print("saved ", sf_path)

		var path := "res://data/characters/%s.tres" % String(id)
		# 已有文件不覆盖：用户可能已在编辑器里调好 visual_* / sprite_frames。
		# 需要重新生成时，先手动删除对应 .tres。
		if FileAccess.file_exists(path):
			var existing = load(path)
			if existing != null:
				defs.append(existing)
				print("skip existing ", path)
				continue
		var def = def_script.new()
		def.id = id
		def.display_name = row["name"]
		def.description = row["desc"]
		def.atk = int(row["atk"])
		def.max_hp = int(row["hp"])
		def.card_index = int(row["order"])
		def.sprite_frames = sf
		def.portrait = tex
		def.visual_scale = VISUAL_SCALE
		def.visual_offset = VISUAL_OFFSET
		def.visual_rotation_deg = 0.0
		def.flip_to_facing = true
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
		for id in PLAYER_BUILD:
			var slot = slot_script.new()
			slot.character_id = id
			slot.deck = null
			roster.player_builds.append(slot)
		for id in ENEMY_BUILD:
			var slot = slot_script.new()
			slot.character_id = id
			slot.deck = null
			roster.enemy_builds.append(slot)
		var roster_err := ResourceSaver.save(roster, roster_path)
		if roster_err != OK:
			printerr("保存卡组构筑失败：%s" % error_string(roster_err))
			quit(1)
			return

	print("角色数据生成完成（已有文件会跳过）")
	quit(0)


## 静态图时代的 SpriteFrames：五个语义动画名都指向同一张静态帧。
func _make_static_frames(tex: Texture2D) -> SpriteFrames:
	var sf := SpriteFrames.new()
	# SpriteFrames.new() 自带默认的 "default" 动画；棋子按语义名找动画，删掉它。
	if sf.has_animation(&"default"):
		sf.remove_animation(&"default")
	for a in ANIM_NAMES:
		sf.add_animation(a)
		sf.add_frame(a, tex)
		sf.set_animation_speed(a, 5.0)
		sf.set_animation_loop(a, a != &"attack")
	return sf
