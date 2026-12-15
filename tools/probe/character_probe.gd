extends SceneTree

## M1a 角色装载探针：
##   · BattleSetup 把 6 枚棋子按 slot_index 贴上 CharacterDef
##   · 换 RosterDef 的 id 会换角色/属性（这里用非法阵容断言"拒绝且不半装载"）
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
	print("== M1a 角色装载探针 ==")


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

	var player_ids: Array = roster.get("player_ids")
	var enemy_ids: Array = roster.get("enemy_ids")
	_check(player_ids.size() == SLOTS, "阵容我方 3 人")
	_check(enemy_ids.size() == SLOTS, "阵容敌方 3 人")
	_check(_uniform_zoc(sides[0] + sides[1]), "所有棋子初始 ZOC 半径一致（元规则）")
	var all_defs: Array = pool.get("characters")
	var stripped := true
	for d in all_defs:
		if d.get("role_type") != null or d.get("zoc_radius") != null:
			stripped = false
	_check(stripped, "CharacterDef 已移除 role_type / zoc_radius（角色类型彻底删除）")

	for i in range(SLOTS):
		_check_slot(player_slots, player_ids, i, "我方")
		_check_slot(enemy_slots, enemy_ids, i, "敌方")

	print("\n-- reset_match 后属性仍等于定义 --")
	_flow.call("reset_match")
	for i in range(SLOTS):
		_check_slot(player_slots, player_ids, i, "我方(reset)")
		_check_slot(enemy_slots, enemy_ids, i, "敌方(reset)")

	print("\n-- 合法换阵容：只改 RosterDef，棋子属性跟着换 --")
	var alt = load("res://scripts/character/roster_def.gd").new()
	alt.player_ids.append(&"caster")
	alt.player_ids.append(&"guardian")
	alt.player_ids.append(&"duelist")
	for id in enemy_ids:
		alt.enemy_ids.append(id)
	var alt_errors: PackedStringArray = _setup.call("apply_roster", pool, alt)
	_check(alt_errors.is_empty(), "合法阵容通过（%d 条错误）" % alt_errors.size())
	var alt_p0 = player_slots.get(0)
	var alt_def = alt_p0.get("character_def") if alt_p0 != null else null
	var alt_id: StringName = alt_def.get("id") if alt_def != null else &""
	_check(alt_id == &"caster", "slot0 换成 caster（实际 %s）" % alt_id)
	if alt_def != null:
		_check(int(alt_p0.get("atk")) == int(alt_def.get("atk")),
				"换人后 slot0 atk 来自新定义")
		_check(int(alt_p0.get("max_hp")) == int(alt_def.get("max_hp")),
				"换人后 slot0 max_hp 来自新定义")
	# 还原原始阵容，别把后面的非法阵容测试建立在 alt 上
	_check(_setup.call("apply_roster", pool, roster).is_empty(), "还原原始阵容")

	print("\n-- 非法阵容：明确报错且不半装载 --")
	var bad = load("res://scripts/character/roster_def.gd").new()
	bad.player_ids.append(&"guardian")
	bad.player_ids.append(&"guardian") # 同边重复
	bad.player_ids.append(&"missing_id") # 不在池里
	bad.enemy_ids.append(&"support")
	bad.enemy_ids.append(&"guardian")
	bad.enemy_ids.append(&"duelist")
	var errors: PackedStringArray = _setup.call("apply_roster", pool, bad)
	_check(errors.size() > 0, "非法阵容返回错误（%d 条）" % errors.size())
	print("    错误：", "；".join(errors))
	var p0 = player_slots.get(0)
	var def0 = p0.get("character_def") if p0 != null else null
	var id0: StringName = def0.get("id") if def0 != null else &""
	_check(id0 == player_ids[0],
			"非法阵容没有改掉已有装载（slot0 仍是 %s）" % id0)


func _check_slot(slots: Dictionary, ids: Array, i: int, side: String) -> void:
	var p = slots.get(i)
	_check(p != null, "%s slot%d 有棋子" % [side, i])
	if p == null:
		return
	var def = p.get("character_def")
	_check(def != null, "%s slot%d 有 CharacterDef" % [side, i])
	if def == null:
		return
	var def_id: StringName = def.get("id")
	_check(def_id == ids[i], "%s slot%d id = %s（期望 %s）" % [side, i, def_id, ids[i]])
	_check(int(p.get("atk")) == int(def.get("atk")),
			"%s slot%d atk 来自定义" % [side, i])
	_check(int(p.get("max_hp")) == int(def.get("max_hp")),
			"%s slot%d max_hp 来自定义" % [side, i])
	_check(int(p.get("hp")) == int(def.get("max_hp")),
			"%s slot%d hp 从 max_hp 起" % [side, i])
	_check_visual(p, def, side, i)


func _check_visual(p: RigidBody2D, def: Resource, side: String, i: int) -> void:
	var sf = def.get("sprite_frames")
	if sf == null:
		return # M1a 占位阶段允许共用现有美术；挂上后自动校验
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
		print("  M1a 角色装载链路完好。")
	quit(1 if _fails.size() > 0 else 0)
