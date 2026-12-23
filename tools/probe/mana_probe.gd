extends SceneTree

## 费用（水晶）探针（2026-12-22）：增长 / 刷新 / 上限 / 消耗蒙版 / 插槽常显 / 主动技费用交互。
## 直接调 GameFlow 的 `_enter` / `spend_mana` / 主动技入口（不依赖棋盘走位与真实物理流程）。
##
## 规则（用户 2026-12-22 定）：初值 0；每方自己回合开始 +1 并刷新（第 1 回合各 1、第 2 回合各 2……）；
## 消耗的水晶不消失，加黑色半透明蒙版（从远端开始）；下个自己回合开始全部充能完毕。
## 主动技（2026-12-22）：当前无效果，只扣费（费用 2）；hover 时最新 N 颗可用水晶发蓝；
## 我方按钮可点；敌方由 EnemyBot.should_use_active_skill() 决定（只在敌方回合）。

const MAIN := "res://sences/main.tscn"

# GameFlow.Phase 的枚举值（探针里直接调 `_enter` 用）
const TURN_START := 0
const PLAYER_TURN := 1
const MOTION := 2
const TURN_END := 3
const ENEMY_TURN := 4

var _scene: Node = null
var _flow: Node = null
var _player_mana: Node = null
var _enemy_mana: Node = null
var _bot: Node = null
var _fails: Array[String] = []
var _f := 0
var _ran := false


func _initialize() -> void:
	_scene = load(MAIN).instantiate()
	root.add_child(_scene)
	_flow = _scene.get_node("GameFlow")
	_player_mana = _scene.get_node_or_null("UI/PlayerHud/PlayerMana")
	_enemy_mana = _scene.get_node_or_null("UI/EnemyHud/EnemyMana")
	_bot = _scene.get_node_or_null("EnemyBot")
	if _bot != null:
		_bot.set_process(false) # 主动技/发射的 bot 自动流程不在本探针里跑（只直接测决策方法）
	print("== 费用（水晶）探针（2026-12-22）==")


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


## 模拟一次阶段进入：同时改 `phase`（权限判定用）并调 `_enter`。
func _go(p: int, from: int) -> void:
	_flow.set("phase", p)
	_flow.call("_enter", p, from)


func _run() -> void:
	_flow.call("debug_skip_mulligan", 0) # C4：跳过选牌期，解锁操作许可
	if _player_mana == null or _enemy_mana == null:
		_check(false, "UI/PlayerHud/PlayerMana 与 UI/EnemyHud/EnemyMana 在场景里")
		return
	_check(true, "UI/PlayerHud/PlayerMana 与 UI/EnemyHud/EnemyMana 在场景里")

	print("\n-- 开局：0 水晶；插槽全程可见、水晶全不可见 --")
	_check(int(_flow.mana[0]) == 0 and int(_flow.mana_max[0]) == 0, "我方开局 0 / 0")
	_check(int(_flow.mana[1]) == 0 and int(_flow.mana_max[1]) == 0, "敌方开局 0 / 0")
	for mana_node in [_player_mana, _enemy_mana]:
		var ok_empty := true
		var ok_filled := true
		var ok_mask := true
		for n in range(1, 11):
			var e := mana_node.get_node_or_null("empty%d" % n) as Node2D
			var f := mana_node.get_node_or_null("filled%d" % n) as Sprite2D
			if e == null or not e.visible:
				ok_empty = false
			if f == null or f.visible:
				ok_filled = false
			var m := f.get_node_or_null("SpentMask") if f != null else null
			if m == null or (m as Control).visible:
				ok_mask = false
		var tag: String = "我方" if mana_node == _player_mana else "敌方"
		_check(ok_empty, "%s 10 个 empty 插槽全程可见" % tag)
		_check(ok_filled, "%s 开局 10 个 filled 水晶全不可见" % tag)
		_check(ok_mask, "%s 每个 filled 都有 SpentMask 且开局隐藏" % tag)
	var diamond_ok := true
	for n in range(1, 11):
		var g := _player_mana.get_node_or_null("filled%d/Glow" % n) as ShapeGlow
		if g == null or g.shape != ShapeGlow.Shape.DIAMOND:
			diamond_ok = false
	_check(diamond_ok, "10 颗 filled 水晶各挂一个菱形 ShapeGlow（filledN/Glow）")

	print("\n-- 我方第 1 回合行动开始：+1 并刷新 --")
	_go(PLAYER_TURN, TURN_START)
	_check(int(_flow.mana[0]) == 1 and int(_flow.mana_max[0]) == 1, "我方 1 / 1")
	_check(int(_flow.mana[1]) == 0, "敌方仍 0（不跟着涨）")
	_check(_filled_visible(0, 1) and not _filled_visible(0, 2), "我方 filled1 亮、filled2 仍隐藏")
	_check(not _mask_visible(0, 1), "新水晶没有蒙版（未消耗）")

	print("\n-- MOTION 打完回访 PLAYER_TURN（不是新回合）：不能再涨 --")
	_go(PLAYER_TURN, MOTION)
	_check(int(_flow.mana[0]) == 1 and int(_flow.mana_max[0]) == 1,
			"回访后仍是 1 / 1（没有重复增长）")

	print("\n-- 敌方第 1 回合行动开始：+1 并刷新 --")
	_go(ENEMY_TURN, TURN_START)
	_check(int(_flow.mana[1]) == 1 and int(_flow.mana_max[1]) == 1, "敌方 1 / 1")
	_check(int(_flow.mana[0]) == 1, "我方保持 1 / 1")
	_check(_filled_visible(1, 1) and not _filled_visible(1, 2), "敌方 filled1 亮、filled2 隐藏")

	print("\n-- 我方第 2 回合行动开始：涨到 2 --")
	_go(PLAYER_TURN, TURN_START)
	_check(int(_flow.mana[0]) == 2 and int(_flow.mana_max[0]) == 2, "我方 2 / 2")
	_check(_filled_visible(0, 1) and _filled_visible(0, 2), "filled1..2 都亮")
	_check(not _filled_visible(0, 3), "filled3 隐藏")

	print("\n-- 标准型辉光（2026-12-23）：主动技可发动（费用够 + 行动窗口）→ 圆形绿光 --")
	var skill_glow := _scene.get_node_or_null("UI/PlayerHud/ActiveSkill/Glow") as ShapeGlow
	_check(skill_glow != null and skill_glow.shape == ShapeGlow.Shape.CIRCLE,
			"我方 ActiveSkill 按钮挂了圆形 ShapeGlow（按钮底下）")
	_check(skill_glow != null and skill_glow.is_lit()
			and skill_glow.get_glow_color().is_equal_approx(GlowPalette.ACTIONABLE),
			"水晶 2 ≥ 主动技 2 费：主动技亮绿光（GlowPalette.ACTIONABLE）")
	var enemy_skill_glow := _scene.get_node_or_null("UI/EnemyHud/ActiveSkill/Glow")
	_check(enemy_skill_glow == null, "敌方主动技按钮不挂辉光（不是玩家可操作的）")

	print("\n-- 消耗 1 水晶：水晶不消失，盖黑色半透明蒙版（从远端）--")
	_check(_flow.spend_mana(0, 1), "spend_mana(0, 1) 成功")
	_check(int(_flow.mana[0]) == 1 and int(_flow.mana_max[0]) == 2, "变成 1 / 2")
	_check(_filled_visible(0, 1) and _filled_visible(0, 2), "两颗水晶都还在（不消失）")
	_check(not _mask_visible(0, 1), "第 1 颗（未消耗）无蒙版")
	_check(_mask_visible(0, 2), "第 2 颗（远端，已消耗）有蒙版")
	var mask := _player_mana.get_node_or_null("filled2/SpentMask") as ColorRect
	_check(mask != null and mask.color.r < 0.05 and mask.color.g < 0.05 and mask.color.b < 0.05
			and mask.color.a > 0.05 and mask.color.a < 0.95,
			"蒙版是黑色半透明（alpha = %.2f）" % (1.0 if mask == null else mask.color.a))
	_check(_filled_visible(1, 1) and not _mask_visible(1, 1), "敌方水晶不受我方消耗影响")
	_check(not _flow.spend_mana(0, 99), "费用不够时 spend_mana 返回 false")
	_check(int(_flow.mana[0]) == 1 and int(_flow.mana_max[0]) == 2, "失败的消耗不改数值")
	_check(skill_glow != null and not skill_glow.is_lit(), "水晶 1 < 2 费：主动技绿光熄灭")

	print("\n-- 下回合我方行动开始：+1 且灰色水晶全部充能完毕 --")
	_go(PLAYER_TURN, TURN_START)
	_check(int(_flow.mana[0]) == 3 and int(_flow.mana_max[0]) == 3, "我方 3 / 3")
	var no_mask := true
	var all_filled := true
	for n in range(1, 4):
		if _mask_visible(0, n):
			no_mask = false
		if not _filled_visible(0, n):
			all_filled = false
	_check(no_mask, "上回合的蒙版全部隐藏（充能完毕）")
	_check(all_filled, "filled1..3 亮")
	_check(skill_glow != null and skill_glow.is_lit(), "水晶回到 3 ≥ 2：主动技绿光恢复")

	print("\n-- 主动技（我方）：hover 最新 N 颗可用水晶发蓝；点击扣费（从远端）--")
	var skill_btn := _scene.get_node_or_null("UI/PlayerHud/ActiveSkill") as Button
	_check(skill_btn != null and not skill_btn.disabled, "我方主动技按钮可点击")
	var cost_lbl := _scene.get_node_or_null("UI/PlayerHud/ActiveSkill/Cast/value") as Label
	_check(cost_lbl != null and cost_lbl.text == "2", "主动技费用角标 = 2")
	_check(int(_flow.get("active_skill_cost")) == 2, "导出 active_skill_cost = 2")
	_check(not _hl(0, 2) and not _hl(0, 3), "hover 前没有蓝光")
	if skill_btn != null:
		skill_btn.mouse_entered.emit()
	_check(_hl(0, 2) and _hl(0, 3) and not _hl(0, 1),
			"hover（可用 3 >= 2）：最新 2 颗可用水晶（第 2、3 颗）发蓝")
	var crystal_glow := _player_mana.get_node_or_null("filled3/Glow") as ShapeGlow
	_check(crystal_glow != null and crystal_glow.is_lit()
			and crystal_glow.get_glow_color().is_equal_approx(GlowPalette.COST),
			"水晶辉光是蓝色 GlowPalette.COST（菱形 ShapeGlow）")
	if skill_btn != null:
		skill_btn.mouse_exited.emit()
	_check(not _hl(0, 2) and not _hl(0, 3), "鼠标离开：蓝光消失")
	if skill_btn != null:
		skill_btn.mouse_entered.emit()
		skill_btn.pressed.emit()
	_check(int(_flow.mana[0]) == 1 and int(_flow.mana_max[0]) == 3, "点击后 1 / 3（扣 2）")
	_check(not _mask_visible(0, 1) and _mask_visible(0, 2) and _mask_visible(0, 3),
			"消耗从远端开始：第 2、3 颗盖蒙版，第 1 颗仍正常")
	_check(_filled_visible(0, 1) and _filled_visible(0, 2) and _filled_visible(0, 3), "水晶不消失")
	_check(not _hl(0, 1) and not _hl(0, 2) and not _hl(0, 3),
			"扣费后可用 1 < 2：蓝光全灭")
	_check(skill_glow != null and not skill_glow.is_lit(),
			"点击主动技扣费后可用 1 < 2：主动技绿光熄灭")
	if skill_btn != null:
		skill_btn.mouse_exited.emit()
		skill_btn.mouse_entered.emit()
	_check(not _hl(0, 1) and not _hl(0, 2) and not _hl(0, 3),
			"可用水晶 1 < 2：hover 没有蓝光")
	var mana_before := int(_flow.mana[0])
	if skill_btn != null:
		skill_btn.pressed.emit()
	_check(int(_flow.mana[0]) == mana_before, "费用不足时点击主动技不生效")
	if skill_btn != null:
		skill_btn.mouse_exited.emit()

	print("\n-- 主动技（敌方）：只在敌方回合、由 bot 逻辑决定 --")
	_check(not _flow.can_use_active_skill(1), "我方回合里敌方主动技不可发动")
	_go(ENEMY_TURN, TURN_START)
	_check(int(_flow.mana[1]) == 2 and int(_flow.mana_max[1]) == 2, "敌方第 2 回合 2 / 2")
	_check(_flow.can_use_active_skill(1), "敌方回合、费用够：敌方主动技可发动")
	_check(not _flow.can_use_active_skill(0), "敌方回合里我方主动技不可发动")
	_check(skill_glow != null and not skill_glow.is_lit(), "敌方回合：我方主动技绿光熄灭")
	_check(_bot != null and bool(_bot.call("should_use_active_skill")),
			"bot 决策：费用够时决定发动主动技")
	_check(_flow.use_active_skill(1), "敌方主动技发动成功")
	_check(int(_flow.mana[1]) == 0 and int(_flow.mana_max[1]) == 2, "敌方扣费后 0 / 2")
	_check(_mask_visible(1, 1) and _mask_visible(1, 2), "敌方两颗水晶都进入消耗状态")
	_check(_filled_visible(1, 1) and _filled_visible(1, 2), "敌方水晶不消失")
	_check(int(_flow.mana[0]) == 1 and _mask_visible(0, 2) and _mask_visible(0, 3),
			"我方水晶不受敌方主动技影响")

	print("\n-- 上限：mana_cap = 10 封顶 --")
	for i in 12:
		_go(PLAYER_TURN, TURN_START)
	_check(int(_flow.mana_max[0]) == 10 and int(_flow.mana[0]) == 10,
			"涨到 10 封顶不再增长（实际 %d / %d）" % [int(_flow.mana[0]), int(_flow.mana_max[0])])
	_check(_filled_visible(0, 10), "filled10 亮")

	print("\n-- 重置：水晶回到 0 / 0，显隐复原 --")
	_flow.reset_match()
	_check(int(_flow.mana[0]) == 0 and int(_flow.mana_max[0]) == 0, "我方归零")
	_check(int(_flow.mana[1]) == 0 and int(_flow.mana_max[1]) == 0, "敌方归零")
	var reset_ok := true
	for n in range(1, 11):
		if _filled_visible(0, n) or _mask_visible(0, n) or not _empty_visible(0, n):
			reset_ok = false
	_check(reset_ok, "重置后 filled 全隐藏、empty 仍常显、无蒙版")
	_check(not _hl(0, 1) and not _hl(0, 2), "重置后没有残留蓝光")
	_check(skill_glow != null and not skill_glow.is_lit(), "重置回选牌期：主动技绿光熄灭")


func _mana_node(owner_id: int) -> Node:
	return _player_mana if owner_id == 0 else _enemy_mana


func _filled_visible(owner_id: int, n: int) -> bool:
	var node := _mana_node(owner_id).get_node_or_null("filled%d" % n) as Node2D
	return node != null and node.visible


func _empty_visible(owner_id: int, n: int) -> bool:
	var node := _mana_node(owner_id).get_node_or_null("empty%d" % n) as Node2D
	return node != null and node.visible


func _mask_visible(owner_id: int, n: int) -> bool:
	var node := _mana_node(owner_id).get_node_or_null("filled%d/SpentMask" % n) as Control
	return node != null and node.visible


## 第 n 颗 filled 水晶是否被点亮（ShapeGlow 菱形子节点 `filledN/Glow`，标准型辉光）
func _hl(owner_id: int, n: int) -> bool:
	var node := _mana_node(owner_id).get_node_or_null("filled%d/Glow" % n) as ShapeGlow
	return node != null and node.is_lit()


func _report() -> void:
	print("\n== 结果：%d 项失败 ==" % _fails.size())
	for f in _fails:
		print("  FAIL: " + f)
	if _fails.is_empty():
		print("  费用（水晶）链路完好。")
	quit(1 if _fails.size() > 0 else 0)
