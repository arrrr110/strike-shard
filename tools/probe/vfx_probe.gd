extends SceneTree

## 结算特效探针（2026-12-18）：Vfx 节点 / 六款刀光 / 爆炸只在 0 血或进待结算池时放 /
## 碰撞与 ZOC 接线 / reset 清空。
##
## 直接调规则层入口摆拍（不依赖棋盘摆法），跑法：`bash tools/verify.sh`。

const MAIN := "res://sences/main.tscn"

var _scene: Node = null
var _flow: Node = null
var _vfx: Node = null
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
