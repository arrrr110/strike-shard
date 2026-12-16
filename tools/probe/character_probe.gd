extends SceneTree

## 角色装载探针（M1a 数据层 + M1c 形象装载）：
##   · BattleSetup 把 6 枚棋子按 slot_index 贴上 CharacterDef 与构筑格（角色 id + 卡组）
##   · 每枚棋子按自己的定义渲染形象：SpriteFrames（五动画名）/ visual_scale / 旧 offset 归零
##   · 换 RosterDef 的构筑会换角色、属性与形象（这里用非法构筑断言"拒绝且不半装载"）
##   · reset_match 后属性仍等于定义，不退回场景默认值
##   · 角色池里的定义来自外部 .tres（不是池内嵌副本）

const MAIN := "res://sences/main.tscn"
const SLOTS := 3

var _scene: Node = null
var _setup: Node = null
var _flow: Node = null
var _f := 0
var _ran := false
var _fails: Array[String] = []


func _initialize() -> void:
	_scene = load(MAIN).instantiate()
	root.add_child(_scene)
	print("== 角色装载探针 ==")


func _process(_delta: float) -> bool:
	_f += 1
	if _f < 3:
		return false
	if not _ran:
		_ran = true
		_run()
		_report()
		return true
	return true


func _check(ok: bool, what: String) -> void:
	print(("  [ok]   " if ok else "  [FAIL] ") + what)
	if not ok:
		_fails.append(what)


func _run() -> void:
	_setup = _scene.get_node_or_null("BattleSetup")
	_flow = _scene.get_node_or_null("GameFlow")
	_check(_setup != null, "BattleSetup 节点存在")
	_check(_flow != null, "GameFlow 节点存在")
	if _setup == null or _flow == null:
		return

	var pool = _setup.get("pool")
	var roster = _setup.get("roster")
	_check(pool != null, "BattleSetup.pool 已装载")
	_check(roster != null, "BattleSetup.roster 已装载")
	if pool == null or roster == null:
		return

	var sides := _pieces_by_side()
	var player_slots := _slot_map(sides[0])
	var enemy_slots := _slot_map(sides[1])
	_check(player_slots.size() == SLOTS, "我方有 3 个 slot（实际 %d）" % player_slots.size())
	_check(enemy_slots.size() == SLOTS, "敌方有 3 个 slot（实际 %d）" % enemy_slots.size())

	var player_builds: Array = roster.get("player_builds")
	var enemy_builds: Array = roster.get("enemy_builds")
	_check(player_builds.size() == SLOTS, "我方卡组构筑 3 格")
	_check(enemy_builds.size() == SLOTS, "敌方卡组构筑 3 格")
	_check(_uniform_zoc(sides[0] + sides[1]), "所有棋子初始 ZOC 半径一致（元规则）")
	var all_defs: Array = pool.get("characters")
	var stripped := true
	for d in all_defs:
		if d.get("role_type") != null or d.get("zoc_radius") != null:
			stripped = false
	_check(stripped, "CharacterDef 已移除 role_type / zoc_radius（角色类型彻底删除）")
	# 角色对象映射表：池子里每个 id 都能被 get_by_id 解析回同一个对象
	var map_ok := true
	for d in all_defs:
		if d == null or d.get("id") == &"" or pool.call("get_by_id", d.get("id")) != d:
			map_ok = false
	_check(map_ok, "角色池 id → CharacterDef 映射表可解析")

	for i in range(SLOTS):
		_check_slot(player_slots, player_builds, i, "我方")
		_check_slot(enemy_slots, enemy_builds, i, "敌方")

	print("\n-- reset_match 后属性仍等于定义 --")
	_flow.call("reset_match")
	for i in range(SLOTS):
		_check_slot(player_slots, player_builds, i, "我方(reset)")
		_check_slot(enemy_slots, enemy_builds, i, "敌方(reset)")

	print("\n-- 底座数值图标：未选中显示、选中隐藏、数字跟随属性 --")
	var sp = player_slots.get(0)
	var sp_atk_icon: Node2D = null
	var sp_hp_icon: Node2D = null
	var sp_hp_label: Label = null
	if sp != null:
		sp_atk_icon = sp.get_node_or_null("base/atk") as Node2D
		sp_hp_icon = sp.get_node_or_null("base/hp") as Node2D
		sp_hp_label = sp.get_node_or_null("base/hp/value") as Label
	_check(sp_atk_icon != null and sp_hp_icon != null and sp_hp_label != null,
			"底座 atk/hp 图标与数字 Label 存在")
	if sp != null and sp_atk_icon != null and sp_hp_icon != null and sp_hp_label != null:
		_check(sp_atk_icon.visible and sp_hp_icon.visible, "未选中时显示 atk/hp 图标")
		sp.call("set_selected", true)
		_check(not sp_atk_icon.visible and not sp_hp_icon.visible, "选中后 atk/hp 图标隐藏")
		sp.call("set_selected", false)
		_check(sp_atk_icon.visible and sp_hp_icon.visible, "取消选中后恢复显示")
		var old_hp := int(sp.get("hp"))
		sp.set("hp", 3)
		sp.call("_update_stat_display")
		_check(sp_hp_label.text == "3", "hp 改值后数字同步（%s）" % sp_hp_label.text)
		sp.set("hp", old_hp)
		sp.call("_update_stat_display")

	print("\n-- 合法换构筑：只改 RosterDef，棋子属性与形象跟着换 --")
	var player_ids := _build_ids(player_builds)
	var enemy_ids := _build_ids(enemy_builds)
	var slot_script = load("res://scripts/character/build_slot.gd")
	var alt = load("res://scripts/character/roster_def.gd").new()
	# 我方 0/1 互换：slot0 一定换人（同边不允许重复 → 两个 id 必然不同）
	_add_slot(alt.player_builds, slot_script, player_ids[1])
	_add_slot(alt.player_builds, slot_script, player_ids[0])
	_add_slot(alt.player_builds, slot_script, player_ids[2])
	for id in enemy_ids:
		_add_slot(alt.enemy_builds, slot_script, id)
	var alt_errors: PackedStringArray = _setup.call("apply_roster", pool, alt)
	_check(alt_errors.is_empty(), "合法构筑通过（%d 条错误）" % alt_errors.size())
	var alt_p0 = player_slots.get(0)
	var alt_def = alt_p0.get("character_def") if alt_p0 != null else null
	var alt_id: StringName = alt_def.get("id") if alt_def != null else &""
	_check(alt_id == player_ids[1], "slot0 换成 %s（实际 %s）" % [player_ids[1], alt_id])
	if alt_p0 != null and alt_def != null:
		_check(int(alt_p0.get("atk")) == int(alt_def.get("atk")),
				"换人后 slot0 atk 来自新定义")
		_check(int(alt_p0.get("max_hp")) == int(alt_def.get("max_hp")),
				"换人后 slot0 max_hp 来自新定义")
		var alt_sprite := alt_p0.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
		_check(alt_sprite != null and alt_sprite.sprite_frames == alt_def.get("sprite_frames"),
				"换人后 slot0 形象跟着换成新定义的 SpriteFrames")
		var alt_build = alt_p0.get("build_slot")
		_check(alt_build != null and alt_build.get("character_id") == player_ids[1],
				"换人后 slot0 构筑格跟着换")
	# 还原原始构筑，别把后面的非法构筑测试建立在 alt 上
	_check(_setup.call("apply_roster", pool, roster).is_empty(), "还原原始构筑")

	print("\n-- 非法构筑：明确报错且不半装载 --")
	var bad = load("res://scripts/character/roster_def.gd").new()
	_add_slot(bad.player_builds, slot_script, player_ids[0])
	_add_slot(bad.player_builds, slot_script, player_ids[0]) # 同边重复
	_add_slot(bad.player_builds, slot_script, &"missing_id") # 不在池里
	for id in enemy_ids:
		_add_slot(bad.enemy_builds, slot_script, id)
	var errors: PackedStringArray = _setup.call("apply_roster", pool, bad)
	_check(errors.size() > 0, "非法构筑返回错误（%d 条）" % errors.size())
	print("    错误：", "；".join(errors))
	var p0 = player_slots.get(0)
	var def0 = p0.get("character_def") if p0 != null else null
	var id0: StringName = def0.get("id") if def0 != null else &""
	_check(id0 == player_ids[0],
			"非法构筑没有改掉已有装载（slot0 仍是 %s）" % id0)


func _check_slot(slots: Dictionary, builds: Array, i: int, side: String) -> void:
	var p = slots.get(i)
	_check(p != null, "%s slot%d 有棋子" % [side, i])
	if p == null:
		return
	var build = builds[i] if i < builds.size() else null
	_check(build != null, "%s slot%d 有构筑格" % [side, i])
	var want_id: StringName = build.get("character_id") if build != null else &""
	if build != null:
		_check(_has_property(build, "character_id") and _has_property(build, "deck"),
				"%s slot%d 构筑格含 character_id + deck 字段" % [side, i])
	var got_build = p.get("build_slot")
	_check(got_build != null and got_build == build,
			"%s slot%d 已挂上构筑格（角色 id + 卡组）" % [side, i])
	var def = p.get("character_def")
	_check(def != null, "%s slot%d 有 CharacterDef" % [side, i])
	if def == null:
		return
	var def_id: StringName = def.get("id")
	_check(def_id == want_id, "%s slot%d id = %s（期望 %s）" % [side, i, def_id, want_id])
	_check(int(p.get("atk")) == int(def.get("atk")),
			"%s slot%d atk 来自定义" % [side, i])
	_check(int(p.get("max_hp")) == int(def.get("max_hp")),
			"%s slot%d max_hp 来自定义" % [side, i])
	_check(int(p.get("hp")) == int(def.get("max_hp")),
			"%s slot%d hp 从 max_hp 起" % [side, i])
	_check_visual(p, def, side, i)
	_check_stat_display(p, def, side, i)


func _check_stat_display(p: RigidBody2D, def: Resource, side: String, i: int) -> void:
	var atk_label := p.get_node_or_null("base/atk/value") as Label
	var hp_label := p.get_node_or_null("base/hp/value") as Label
	_check(atk_label != null and hp_label != null,
			"%s slot%d 底座 atk/hp 数字 Label 存在" % [side, i])
	if atk_label == null or hp_label == null:
		return
	_check(atk_label.label_settings != null and atk_label.label_settings.font != null,
			"%s slot%d 数字 Label 配置了字体" % [side, i])
	_check(atk_label.text == str(int(def.get("atk"))),
			"%s slot%d atk 数字 = 定义 atk（%s）" % [side, i, atk_label.text])
	_check(hp_label.text == str(int(p.get("hp"))),
			"%s slot%d hp 数字 = 当前 hp（%s）" % [side, i, hp_label.text])


func _check_visual(p: RigidBody2D, def: Resource, side: String, i: int) -> void:
	var sf = def.get("sprite_frames")
	_check(sf != null, "%s slot%d CharacterDef 带 SpriteFrames" % [side, i])
	if sf == null:
		return
	for a in ["idle", "walk", "attack", "be_hit", "zoc"]:
		_check(sf.has_animation(StringName(a)),
				"%s slot%d SpriteFrames 有动画 %s" % [side, i, a])
	var sprite := p.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	_check(sprite != null, "%s slot%d 有 AnimatedSprite2D" % [side, i])
	if sprite == null:
		return
	_check(sprite.sprite_frames == sf, "%s slot%d 已应用角色 SpriteFrames" % [side, i])
	var vs: Vector2 = def.get("visual_scale")
	_check(sprite.scale.is_equal_approx(vs),
			"%s slot%d visual_scale 已应用到 sprite（%s）" % [side, i, str(sprite.scale)])
	_check(sprite.offset.is_zero_approx(),
			"%s slot%d 场景旧 offset 未叠加到角色形象（%s）" % [side, i, str(sprite.offset)])


func _build_ids(builds: Array) -> Array:
	var out: Array = []
	for b in builds:
		out.append(b.get("character_id") if b != null else &"")
	return out


func _add_slot(builds: Array, slot_script, id: StringName) -> void:
	var slot = slot_script.new()
	slot.character_id = id
	slot.deck = null
	builds.append(slot)


func _has_property(obj: Object, prop_name: String) -> bool:
	for entry in obj.get_property_list():
		if String(entry.get("name", "")) == prop_name:
			return true
	return false


func _uniform_zoc(pieces: Array) -> bool:
	if pieces.is_empty():
		return false
	var base := float(pieces[0].get("zoc_radius"))
	for p in pieces:
		if not is_equal_approx(float(p.get("zoc_radius")), base):
			return false
	return true


func _pieces_by_side() -> Array:
	var mine: Array = []
	var enemy: Array = []
	for node in get_nodes_in_group(&"pieces"):
		var p := node as RigidBody2D
		if p == null or not is_instance_valid(p):
			continue
		if int(p.get("kind")) != 0:
			continue
		if int(p.get("owner_id")) == 0:
			mine.append(p)
		else:
			enemy.append(p)
	return [mine, enemy]


func _slot_map(pieces: Array) -> Dictionary:
	var map := {}
	for p in pieces:
		map[int(p.get("slot_index"))] = p
	return map


func _report() -> void:
	print("\n== 结果：%d 项失败 ==" % _fails.size())
	for f in _fails:
		print("  FAIL: " + f)
	if _fails.is_empty():
		print("  角色装载链路完好。")
	quit(1 if _fails.size() > 0 else 0)
