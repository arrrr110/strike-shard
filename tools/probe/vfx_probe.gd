extends SceneTree

## 结算特效探针（2026-12-18；2026-12-31 增卡牌效果动效契约）：
## Vfx 节点 / 六款刀光 / 爆炸只在 0 血或进待结算池时放 / 碰撞与 ZOC 接线 / reset 清空；
## 卡牌效果动效契约（VfxRegistry 配方 → Vfx 原语）：strike / mend 一次性、inspire 附着型 loop。
##
## 直接调规则层入口摆拍（不依赖棋盘摆法），跑法：`bash tools/verify.sh`。

const MAIN := "res://sences/main.tscn"

var _scene: Node = null
var _flow: Node = null
var _vfx: Node = null
var _cs: Variant = null
var _pool: CardPool = null
var _fails: Array[String] = []
var _f := 0
var _ran := false


func _initialize() -> void:
	_scene = load(MAIN).instantiate()
	root.add_child(_scene)
	_flow = _scene.get_node("GameFlow")
	_vfx = _scene.get_node_or_null("Vfx")
	# 规则探针不需要 bot 在敌方回合乱动
	var bot := _scene.get_node_or_null("EnemyBot")
	if bot != null:
		bot.set_process(false)
	print("== 结算特效探针（2026-12-18）==")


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
	print("\n-- Vfx 节点 --")
	if _vfx == null:
		_check(false, "main.tscn 里有 Vfx 节点")
		return
	_check(true, "main.tscn 里有 Vfx 节点")
	_check(_vfx.z_index >= 1600, "Vfx 在棋子之上（z_index = %d）" % int(_vfx.z_index))
	_check(int(_vfx.call("live_count")) == 0, "开局没有在播的特效")

	print("\n-- 刀光：默认款式（读导出 slash_style）、落点在受击者、朝攻击方向 --")
	# 默认款式是编辑器可调导出项（用户会改）—— 期望帧数从节点当前导出值现算，不写死。
	var default_style: int = int(_vfx.get("slash_style"))
	var slash_frames: int = int(Vfx.SLASH_STYLES[default_style]["frames"])
	_clear()
	var from := Vector2(200, 300)
	var to := Vector2(300, 200)
	var slash: Sprite2D = _vfx.call("play_slash", from, to)
	_check(slash != null and slash.hframes == slash_frames,
			"默认刀光 = 导出款式 %d（%d 帧）" % [default_style, slash_frames])
	_check(slash != null and slash.position.distance_to(to) < 0.01, "刀光落在受击者处（to）")
	_check(slash != null
			and absf(angle_difference(slash.rotation, (to - from).angle())) < 0.001,
			"刀光按 from→to 方向旋转")
	_check(int(_vfx.call("live_count")) == 1, "在播 1 条")

	print("\n-- 六款刀光都能播、帧数和素材规格一致 --")
	for st in Vfx.SLASH_STYLES.keys():
		var s: Sprite2D = _vfx.call("play_slash", from, to, int(st))
		var want: int = int(Vfx.SLASH_STYLES[st]["frames"])
		_check(s != null and s.hframes == want, "款式 %d：%d 帧" % [int(st), want])
	_clear()
	_check(int(_vfx.call("live_count")) == 0, "clear() 后没有在播的特效")

	print("\n-- 爆炸：9 帧、按导出缩放；播完自动回收 --")
	var expl: Sprite2D = _vfx.call("play_explosion", to)
	_check(expl != null and expl.hframes == 9, "爆炸 = 9 帧")
	_check(expl != null and is_equal_approx(expl.scale.x, float(_vfx.get("explosion_scale"))),
			"爆炸缩放走导出参数")
	_check(expl != null and expl.position.distance_to(to) < 0.01, "爆炸落在指定点")
	_vfx.call("_process", 100.0) # 手动快进完一条的寿命
	_check(int(_vfx.call("live_count")) == 0, "播完自动回收（生命周期结束即摘除）")

	print("\n-- 碰撞：普通命中只放一道刀光，不爆炸 --")
	var sides := _pieces_by_side()
	var mine: Array = sides[0]
	var foes: Array = sides[1]
	if mine.size() < 3 or foes.size() < 1:
		_fails.append("场景里我方不足 3 枚或敌方不足 1 枚")
		return
	var actor: RigidBody2D = mine[0]
	var ally1: RigidBody2D = mine[1]
	var ally2: RigidBody2D = mine[2]
	var target: RigidBody2D = foes[0]
	_place(actor, Vector2(300, 300))
	_place(target, Vector2(300, 200))
	_clear()
	_flow.set("_actor", actor)
	actor.hp = 70
	target.hp = 70
	_flow.call("_resolve_collision", actor, target)
	_check(target.hp == 70 - actor.atk, "碰撞扣血照常（目标 70→%d）" % target.hp)
	_check(int(_vfx.call("live_count")) == 1, "普通命中只放 1 条特效（实际 %d）"
			% int(_vfx.call("live_count")))
	var only := _first_child_sprite()
	_check(only != null and only.hframes == slash_frames, "这一条是刀光（%d 帧）" % slash_frames)
	_check(only != null and only.position.distance_to(target.visual_center()) < 0.01,
			"刀光落在目标角色贴图中心")

	print("\n-- 碰撞：打出 0 血时追加一次爆炸 --")
	_clear()
	_flow.set("_actor", actor)
	actor.hp = 70
	target.hp = 1 # 这一下会打到 0 血
	_flow.call("_resolve_collision", actor, target)
	_check(target.hp == 0, "这一下打到 0 血")
	_check(int(_vfx.call("live_count")) == 2, "刀光 + 爆炸共 2 条（实际 %d）"
			% int(_vfx.call("live_count")))
	_check(_count_hframes(9) == 1, "其中有 1 条 9 帧爆炸")
	_check(_count_hframes(slash_frames) == 1, "其中有 1 条 %d 帧刀光" % slash_frames)

	print("\n-- 0 血再挨打（进待结算池）也爆炸 --")
	_clear()
	target.hp = 0
	_flow.owner_pending_damage[target.owner_id] = 0
	_flow.call("_apply_damage_to", target, 5)
	_check(int(_flow.owner_pending_damage[target.owner_id]) == 5, "伤害进待结算池")
	_check(int(_vfx.call("live_count")) == 1 and _count_hframes(9) == 1,
			"进池时放 1 条爆炸")

	print("\n-- ZOC：每个罩住目标的 coverer 各一道刀光 --")
	_clear()
	for i in range(1, foes.size()):
		_place(foes[i], Vector2(600.0, 40.0 + 40.0 * float(i)))
	_place(actor, Vector2(300, 260))
	_place(ally1, Vector2(240, 220))
	_place(ally2, Vector2(360, 220))
	_place(target, Vector2(300, 200))
	target.hp = 70
	_flow.set("_actor", actor)
	_check(_flow.detect_zoc(), "3 人覆盖检测到目标")
	_flow.call("_start_zoc_check")
	_clear()
	_flow.call("_strike_zoc")
	_check(int(_vfx.call("live_count")) == 3, "3 个 coverer → 3 道刀光（实际 %d）"
			% int(_vfx.call("live_count")))
	_check(_count_hframes(slash_frames) == 3, "3 道都是刀光")
	_check(_count_hframes(9) == 0, "没打到 0 血 → 不爆炸")
	var all_at_target := true
	for n in _vfx.get_children():
		var s := n as Sprite2D
		# clear() 是 queue_free，同帧内旧节点还在树上 —— 只数没排队删除的
		if s != null and not s.is_queued_for_deletion() \
				and s.position.distance_to(target.visual_center()) > 0.01:
			all_at_target = false
	_check(all_at_target, "刀光都落在目标角色贴图中心")

	print("\n-- ZOC 打到 0 血：再加一次爆炸 --")
	_clear()
	target.hp = 1
	_flow.set("_actor", actor)
	_check(_flow.detect_zoc(), "3 人覆盖再次检测到目标")
	_flow.call("_start_zoc_check")
	_clear()
	_flow.call("_strike_zoc")
	_check(target.hp == 0, "ZOC 打到 0 血")
	_check(_count_hframes(9) == 1, "0 血时放 1 条爆炸")

	print("\n-- 重置清空在播特效 --")
	_check(int(_vfx.call("live_count")) > 0, "重置前确实有特效在播")
	_flow.reset_match()
	_check(int(_vfx.call("live_count")) == 0, "reset_match() 清空特效")

	_run_card_vfx()


## 卡牌效果动效契约（C3 收口项 2026-12-31）：presentation_key → VfxRegistry 配方 → Vfx 原语。
##   strike → damage_applied → 一次性 pvfx 特效（落在 payload.at）
##   mend → hp_healed → 一次性 pvfx 特效（满血无 hp_healed → 不出）
##   inspire → stat_changed → 附着型 loop，跟棋子走；stat_reverted（回合结束）→ 消失
func _run_card_vfx() -> void:
	_cs = _flow.get("_card_system")
	_pool = load("res://data/card_pool.tres")
	print("\n-- 卡牌效果动效契约：配方表 --")
	_check(not VfxRegistry.recipe(&"strike").is_empty(), "VfxRegistry：strike 配方已登记")
	_check(not VfxRegistry.recipe(&"mend").is_empty(), "VfxRegistry：mend 配方已登记")
	_check(not VfxRegistry.recipe(&"inspire").is_empty(), "VfxRegistry：inspire 配方已登记")
	_check(VfxRegistry.recipe(&"nope").is_empty(), "VfxRegistry：未登记 key → 空配方（静默跳过）")
	var spec: Dictionary = VfxRegistry.load_sheet("res://data/assets/effects/pvfx/dual-claw-rend.json")
	_check(not spec.is_empty() and int(spec.get("frames", 0)) == 10
			and int(spec.get("cols", 0)) == 8 and int(round(float(spec.get("fps", 0.0)))) == 15,
			"load_sheet：dual-claw-rend = 10 帧 / 8 列 / ≈15fps（65ms/帧）")

	print("\n-- strike：damage_applied → 一次性特效（pvfx dual-claw-rend） --")
	_fresh_card_turn()
	var foe0: RigidBody2D = _pieces_by_side()[1][0]
	foe0.hp = 70
	_force_hand([&"strike"])
	_flow.play_card(0, foe0)
	var sp: Sprite2D = _live_sprite_by_tex("pvfx/dual-claw-rend.png")
	_check(sp != null and sp.hframes == 8 and sp.vframes == 2, "strike：8 列网格特效（10 帧 → 8×2）")
	_check(sp != null and sp.position.distance_to(foe0.visual_center()) < 0.01,
			"strike：特效落在目标视觉中心（payload.at）")
	_check(int(_vfx.call("live_count")) == 1, "strike：Vfx 里 1 条在播")
	_vfx.call("_process", 100.0)
	_check(int(_vfx.call("live_count")) == 0, "strike：播完自动回收")

	print("\n-- mend：hp_healed → 一次性特效（pvfx pickup-magnet-burst）；满血不出 --")
	_fresh_card_turn()
	var ally0: RigidBody2D = _pieces_by_side()[0][0]
	ally0.hp = 1
	_force_hand([&"mend"])
	_flow.play_card(0, ally0)
	sp = _live_sprite_by_tex("pvfx/pickup-magnet-burst.png")
	_check(sp != null and sp.position.distance_to(ally0.visual_center()) < 0.01,
			"mend：hp_healed → 特效落在目标视觉中心")
	_check(int(_vfx.call("live_count")) == 1, "mend：Vfx 里 1 条在播")
	_vfx.call("_process", 100.0)
	_fresh_card_turn()
	ally0 = _pieces_by_side()[0][0]
	ally0.hp = ally0.max_hp
	_force_hand([&"mend"])
	_flow.play_card(0, ally0)
	_check(int(_vfx.call("live_count")) == 0, "mend 满血（无 hp_healed）→ 不出特效")

	print("\n-- inspire：stat_changed → 附着型 loop（pvfx fortify-armor），随棋子 / 回合末消失 --")
	_fresh_card_turn()
	ally0 = _pieces_by_side()[0][0]
	_force_hand([&"inspire"])
	_flow.play_card(0, ally0)
	sp = _live_sprite_by_tex("pvfx/fortify-armor.png")
	var insp_off: Vector2 = VfxRegistry.recipe(&"inspire").get("offset", Vector2.ZERO)
	_check(sp != null and int(_vfx.call("attached_count")) == 1, "inspire：附着型循环特效 1 条")
	_check(sp != null and sp.hframes == 8 and sp.vframes == 2, "inspire：8 列网格（16 帧 → 8×2）")
	_check(sp != null and sp.position.distance_to(ally0.visual_center() + insp_off) < 0.01,
			"inspire：贴在目标视觉中心 + 配方 offset（下移 %s）" % str(insp_off))
	if sp != null:
		_check(sp.offset.is_equal_approx(Vector2(0.0, -18.0)),
				"inspire：pivot(32,50) 对齐（sprite.offset = size/2 − pivot = (0,-18)）")
		ally0.global_position += Vector2(24.0, -12.0)
		_vfx.call("_process", 0.016)
		_check(sp.position.distance_to(ally0.visual_center() + insp_off) < 0.01,
				"inspire：附着特效跟着棋子走（每帧刷新位置）")
	_flow.call("_end_turn", 0)
	_check(int(_vfx.call("attached_count")) == 0 and int(_vfx.call("live_count")) == 0,
			"回合结束（turn_ended → expire → stat_reverted）→ 附着特效消失")
	_fresh_card_turn()
	ally0 = _pieces_by_side()[0][0]
	_force_hand([&"inspire"])
	_flow.play_card(0, ally0)
	_check(int(_vfx.call("attached_count")) == 1, "（准备）附着特效在播")
	_flow.reset_match()
	_check(int(_vfx.call("live_count")) == 0, "reset_match() 清掉附着特效")


func _fresh_card_turn() -> void:
	_flow.reset_match()
	_flow.call("debug_skip_mulligan", 0)
	_flow.set("phase", 1) # PLAYER_TURN
	_flow.call("_enter", 1, 0)
	_flow.mana[0] = 10
	_clear()


func _force_hand(ids: Array) -> void:
	var cards: Array = []
	for id in ids:
		cards.append(_pool.get_by_id(StringName(id)))
	_cs.hand[0] = cards
	_flow.call("_refresh_card_ui")


func _live_sprite_by_tex(suffix: String) -> Sprite2D:
	for c in _vfx.get_children():
		var s := c as Sprite2D
		if s == null or s.is_queued_for_deletion():
			continue
		if s.texture != null and String(s.texture.resource_path).ends_with(suffix):
			return s
	return null


func _clear() -> void:
	_vfx.call("clear")


func _first_child_sprite() -> Sprite2D:
	for n in _vfx.get_children():
		var s := n as Sprite2D
		if s != null and not s.is_queued_for_deletion():
			return s
	return null


func _count_hframes(h: int) -> int:
	var n := 0
	for c in _vfx.get_children():
		var s := c as Sprite2D
		if s != null and not s.is_queued_for_deletion() and s.hframes == h:
			n += 1
	return n


func _pieces_by_side() -> Array:
	var mine: Array = []
	var foe: Array = []
	for n in get_nodes_in_group(&"pieces"):
		var p := n as RigidBody2D
		if p == null or not is_instance_valid(p):
			continue
		if p.owner_id == 0:
			mine.append(p)
		else:
			foe.append(p)
	return [mine, foe]


func _place(p: RigidBody2D, at: Vector2) -> void:
	p.linear_velocity = Vector2.ZERO
	p.angular_velocity = 0.0
	p.global_position = at
	p.rotation = 0.0


func _report() -> void:
	print("\n== 结果：%d 项失败 ==" % _fails.size())
	for f in _fails:
		print("  FAIL: " + f)
	if _fails.is_empty():
		print("  结算特效链路完好。")
	quit(1 if _fails.size() > 0 else 0)
