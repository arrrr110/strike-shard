extends SceneTree

## 费用（水晶）探针（2026-12-22）：增长 / 刷新 / 上限 / 消耗蒙版 / 插槽常显。
## 直接调 GameFlow 的 `_enter` / `spend_mana`（不依赖棋盘走位与真实物理流程）。
##
## 规则（用户 2026-12-22 定）：初值 0；每方自己回合开始 +1 并刷新（第 1 回合各 1、第 2 回合各 2……）；
## 消耗的水晶不消失，加黑色半透明蒙版；下个自己回合开始全部充能完毕。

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
var _fails: Array[String] = []
var _f := 0
var _ran := false


func _initialize() -> void:
	_scene = load(MAIN).instantiate()
	root.add_child(_scene)
	_flow = _scene.get_node("GameFlow")
	_player_mana = _scene.get_node_or_null("UI/PlayerHud/PlayerMana")
	_enemy_mana = _scene.get_node_or_null("UI/EnemyHud/EnemyMana")
	var bot := _scene.get_node_or_null("EnemyBot")
	if bot != null:
		bot.set_process(false)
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


func _run() -> void:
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
			var f := mana_node.get_node_or_null("filled%d" % n) as Node2D
			if e == null or not e.visible:
				ok_empty = false
			if f == null or f.visible:
				ok_filled = false
			var m := mana_node.get_node_or_null("filled%d/SpentMask" % n) as Control
			if m == null or m.visible:
				ok_mask = false
		var tag: String = "我方" if mana_node == _player_mana else "敌方"
		_check(ok_empty, "%s 10 个 empty 插槽全程可见" % tag)
		_check(ok_filled, "%s 开局 10 个 filled 水晶全不可见" % tag)
		_check(ok_mask, "%s 每个 filled 都有 SpentMask 且开局隐藏" % tag)

	print("\n-- 我方第 1 回合行动开始：+1 并刷新 --")
	_flow.call("_enter", PLAYER_TURN, TURN_START)
	_check(int(_flow.mana[0]) == 1 and int(_flow.mana_max[0]) == 1, "我方 1 / 1")
	_check(int(_flow.mana[1]) == 0, "敌方仍 0（不跟着涨）")
	_check(_filled_visible(0, 1) and not _filled_visible(0, 2), "我方 filled1 亮、filled2 仍隐藏")
	_check(not _mask_visible(0, 1), "新水晶没有蒙版（未消耗）")

	print("\n-- MOTION 打完回访 PLAYER_TURN（不是新回合）：不能再涨 --")
	_flow.call("_enter", PLAYER_TURN, MOTION)
	_check(int(_flow.mana[0]) == 1 and int(_flow.mana_max[0]) == 1,
			"回访后仍是 1 / 1（没有重复增长）")

	print("\n-- 敌方第 1 回合行动开始：+1 并刷新 --")
	_flow.call("_enter", ENEMY_TURN, TURN_START)
	_check(int(_flow.mana[1]) == 1 and int(_flow.mana_max[1]) == 1, "敌方 1 / 1")
	_check(int(_flow.mana[0]) == 1, "我方保持 1 / 1")
	_check(_filled_visible(1, 1) and not _filled_visible(1, 2), "敌方 filled1 亮、filled2 隐藏")

	print("\n-- 我方第 2 回合行动开始：涨到 2 --")
	_flow.call("_enter", PLAYER_TURN, TURN_START)
	_check(int(_flow.mana[0]) == 2 and int(_flow.mana_max[0]) == 2, "我方 2 / 2")
	_check(_filled_visible(0, 1) and _filled_visible(0, 2), "filled1..2 都亮")
	_check(not _filled_visible(0, 3), "filled3 隐藏")

	print("\n-- 消耗 1 水晶：水晶不消失，盖黑色半透明蒙版 --")
	_check(_flow.spend_mana(0, 1), "spend_mana(0, 1) 成功")
	_check(int(_flow.mana[0]) == 1 and int(_flow.mana_max[0]) == 2, "变成 1 / 2")
	_check(_filled_visible(0, 1) and _filled_visible(0, 2), "两颗水晶都还在（不消失）")
	_check(not _mask_visible(0, 1), "第 1 颗（未消耗）无蒙版")
	_check(_mask_visible(0, 2), "第 2 颗（已消耗）有蒙版")
	var mask := _player_mana.get_node_or_null("filled2/SpentMask") as ColorRect
	_check(mask != null and mask.color.r < 0.05 and mask.color.g < 0.05 and mask.color.b < 0.05
			and mask.color.a > 0.05 and mask.color.a < 0.95,
			"蒙版是黑色半透明（alpha = %.2f）" % (1.0 if mask == null else mask.color.a))
	_check(_filled_visible(1, 1) and not _mask_visible(1, 1), "敌方水晶不受我方消耗影响")
	_check(not _flow.spend_mana(0, 99), "费用不够时 spend_mana 返回 false")
	_check(int(_flow.mana[0]) == 1 and int(_flow.mana_max[0]) == 2, "失败的消耗不改数值")

	print("\n-- 下回合我方行动开始：+1 且灰色水晶全部充能完毕 --")
	_flow.call("_enter", PLAYER_TURN, TURN_START)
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

	print("\n-- 上限：mana_cap = 10 封顶 --")
	for i in 12:
		_flow.call("_enter", PLAYER_TURN, TURN_START)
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


func _report() -> void:
	print("\n== 结果：%d 项失败 ==" % _fails.size())
	for f in _fails:
		print("  FAIL: " + f)
	if _fails.is_empty():
		print("  费用（水晶）链路完好。")
	quit(1 if _fails.size() > 0 else 0)
