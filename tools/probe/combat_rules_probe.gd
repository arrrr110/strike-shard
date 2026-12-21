extends SceneTree

## M0-1 战斗规则探针：0 血伤害路由、归属方待结算池、回合末结算、ZOC 基础 1×。
##
## 不依赖棋盘摆法：探针自己把棋子摆到确定位置，直接调用规则层入口。
## 跑法：`bash tools/verify.sh`（默认同时跑机制探针和本探针）。

const MAIN := "res://sences/main.tscn"

var _scene: Node = null
var _flow: Node = null
var _fails: Array[String] = []
var _f := 0
var _ran := false


func _initialize() -> void:
	_scene = load(MAIN).instantiate()
	root.add_child(_scene)
	_flow = _scene.get_node("GameFlow")
	# 规则探针不需要 bot 在敌方回合乱动
	var bot := _scene.get_node_or_null("EnemyBot")
	if bot != null:
		bot.set_process(false)
	print("== 战斗规则探针（M0-1）==")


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
	# 其余敌方停远处，避免进入行动角色的 ZOC
	for i in range(1, foes.size()):
		_place(foes[i], Vector2(600.0, 40.0 + 40.0 * float(i)))

	# 3 人覆盖：actor + ally1 + ally2 都能罩住 target
	_place(actor, Vector2(300, 260))
	_place(ally1, Vector2(240, 220))
	_place(ally2, Vector2(360, 220))
	_place(target, Vector2(300, 200))
	_flow.set("_actor", actor)

	print("\n-- 3 人覆盖：基础伤害必须是 1× --")
	_check(_flow.detect_zoc(), "检测到 ZOC 目标")
	var coverers: Array = _flow.get("_zoc_coverers")
	_check(coverers.size() == 3, "覆盖数 = 3（实际 %d）" % coverers.size())
	_flow.call("_start_zoc_check")
	var expected3: int = actor.atk + ally1.atk + ally2.atk
	var dmg3: int = _flow.get("_zoc_damage")
	_check(dmg3 == expected3,
			"3 人覆盖伤害 = atk 之和（1×）：期望 %d，实际 %d" % [expected3, dmg3])
	target.hp = 100
	_flow.call("_strike_zoc")
	_check(target.hp == 100 - expected3,
			"3 人覆盖实际扣血（期望 %d，实际 %d）" % [100 - expected3, target.hp])

	print("\n-- 2 人覆盖：基础伤害必须是 1× --")
	_place(ally2, Vector2(600, 380)) # 远离
	_place(actor, Vector2(300, 260))
	_place(ally1, Vector2(240, 220))
	_place(target, Vector2(300, 200))
	_flow.set("_actor", actor)
	_check(_flow.detect_zoc(), "2 人覆盖检测到目标")
	coverers = _flow.get("_zoc_coverers")
	_check(coverers.size() == 2, "覆盖数 = 2（实际 %d）" % coverers.size())
	_flow.call("_start_zoc_check")
	var expected2: int = actor.atk + ally1.atk
	var dmg2: int = _flow.get("_zoc_damage")
	_check(dmg2 == expected2,
			"2 人覆盖伤害 = atk 之和（1×）：期望 %d，实际 %d" % [expected2, dmg2])

	print("\n-- 1 人覆盖：普通 ZOC，伤害 = 行动棋子 atk --")
	_place(ally1, Vector2(600, 380)) # 远离
	_place(actor, Vector2(300, 260))
	_place(target, Vector2(300, 200))
	_flow.set("_actor", actor)
	_check(_flow.detect_zoc(), "1 人覆盖检测到目标")
	_flow.call("_start_zoc_check")
	var dmg1: int = _flow.get("_zoc_damage")
	_check(dmg1 == actor.atk,
			"1 人覆盖伤害 = 行动棋子 atk（期望 %d，实际 %d）" % [actor.atk, dmg1])

	print("\n-- 0 血角色被 ZOC：伤害进入它所属归属方的待结算池 --")
	target.hp = 0
	_set_owner_hp(99, 99)
	_set_pending(0, 0)
	_place(actor, Vector2(300, 260))
	_place(ally1, Vector2(240, 220))
	_place(ally2, Vector2(360, 220))
	_place(target, Vector2(300, 200))
	_flow.set("_actor", actor)
	_check(_flow.detect_zoc(), "0 血目标仍可被检测")
	_flow.call("_start_zoc_check")
	var zoc_debt: int = _flow.get("_zoc_damage")
	_flow.call("_strike_zoc")
	_check(target.hp == 0, "ZOC 不把 0 血角色打成负数")
	_check(_pending(target.owner_id) == zoc_debt,
			"0 血目标的 ZOC 伤害进入归属方待结算池（期望 %d，实际 %d）"
			% [zoc_debt, _pending(target.owner_id)])
	_check(_owner_hp(target.owner_id) == 99,
			"0 血目标的归属方血量当场不变（实际 %d）" % _owner_hp(target.owner_id))

	print("\n-- 0 血角色被碰撞：伤害进入待结算池；造成 0 血那一下溢出丢弃 --")
	target.hp = 0
	_set_owner_hp(99, 99)
	_set_pending(0, 0)
	_flow._apply_damage_to(target, 7)
	_check(target.hp == 0, "碰撞不把 0 血角色打成负数")
	_check(_pending(target.owner_id) == 7,
			"0 血碰撞伤害进入归属方待结算池（期望 7，实际 %d）" % _pending(target.owner_id))
	_check(_owner_hp(target.owner_id) == 99,
			"0 血碰撞当场不扣归属方血（实际 %d）" % _owner_hp(target.owner_id))

	target.hp = 5
	_set_pending(0, 0)
	_flow._apply_damage_to(target, 12)
	_check(target.hp == 0, "造成 0 血那一下把血量扣到 0")
	_check(_pending(target.owner_id) == 0,
			"造成 0 血那一下的溢出丢弃（待结算 = %d）" % _pending(target.owner_id))

	print("\n-- 回合末结算：待结算伤害统一打到归属方 --")
	_set_owner_hp(99, 99)
	_set_pending(10, 4)
	_flow._settle_owner_pending_damage()
	_check(_owner_hp(0) == 89, "我方归属方扣 10（实际 %d）" % _owner_hp(0))
	_check(_owner_hp(1) == 95, "敌方归属方扣 4（实际 %d）" % _owner_hp(1))
	_check(_pending(0) == 0 and _pending(1) == 0, "结算后待结算池清零")

	print("\n-- 对局结束：单方归零 / 同时归零 --")
	_flow.match_over = false
	_flow.winner = -1
	_set_owner_hp(5, 50)
	_set_pending(10, 0)
	_flow._settle_owner_pending_damage()
	_check(_flow.match_over, "归属方血量归零后 match_over = true")
	_check(_flow.winner == 1, "我方归零 → 敌方胜（winner = %d）" % _flow.winner)

	_flow.match_over = false
	_flow.winner = -1
	_set_owner_hp(5, 5)
	_set_pending(10, 10)
	_flow._settle_owner_pending_damage()
	_check(_flow.match_over, "双方同时归零仍进入 match_over")
	_check(_flow.winner == -1, "双方同时归零 = 平局（winner = %d）" % _flow.winner)

	print("\n-- 重置：待结算、对局状态、归属方血量全部复位 --")
	_flow.reset_match()
	_check(_owner_hp(0) == 99 and _owner_hp(1) == 99, "归属方血量回满")
	_check(_pending(0) == 0 and _pending(1) == 0, "待结算池清零")
	_check(not _flow.match_over and _flow.winner == -1, "match_over / winner 复位")

	print("\n-- 设置弹窗与投降（C1）--")
	_flow.call("_toggle_settings_popup")
	_check(bool(_flow.call("_popup_open")), "齿轮打开弹窗（_popup_open = true）")
	_flow.reset_match()
	_check(not bool(_flow.call("_popup_open")), "reset 会收起弹窗")
	_flow.surrender(0)
	_check(_flow.match_over and _flow.winner == 1,
			"我方投降 → match_over 且敌方胜（winner = %d）" % _flow.winner)
	_flow.reset_match()
	_check(not _flow.match_over and _flow.winner == -1, "投降后 reset 复位")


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


func _set_owner_hp(a: int, b: int) -> void:
	_flow.owner_hp[0] = a
	_flow.owner_hp[1] = b


func _set_pending(a: int, b: int) -> void:
	_flow.owner_pending_damage[0] = a
	_flow.owner_pending_damage[1] = b


func _owner_hp(owner_id: int) -> int:
	return int(_flow.owner_hp[owner_id])


func _pending(owner_id: int) -> int:
	return int(_flow.owner_pending_damage[owner_id])


func _report() -> void:
	print("\n== 结果：%d 项失败 ==" % _fails.size())
	for f in _fails:
		print("  FAIL: " + f)
	if _fails.is_empty():
		print("  M0-1 战斗规则链路完好。")
	quit(1 if _fails.size() > 0 else 0)
