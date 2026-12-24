extends SceneTree

## C3 第二批 · 卡牌交互探针（指向型目标选择 + 非指向型「置入棋盘」摆放；2026-12-24 修订）：
## 指向型：按下 → CARD_TARGET 子态（预览卡牌收起、手牌黄光、虚线滑动指示线）→
## 鼠标指向合法目标 → 目标黄光；左键确认出牌；右键 / Esc / 再按同一张 → 取消不扣费；
## 状态失效（离开 PLAYER_TURN / request_end_turn）自动取消；伤害 / 治疗卡 any_piece 可指敌我；
## 拖牌落到合法目标 = 出牌、落到空处 = 归还。
## 非指向型（2026-12-24 用户定）：不设虚线指示；按下 → CARD_PLACE 摆放态（幽灵卡跟鼠标、
## 原槽位压暗）→ 按住拖进棋盘松手 / 单击拿起后在棋盘内再次点击 = 执行（play_card）；
## 手牌区松手停留（粘滞摆放）；棋盘外松手 / 棋盘外点击 / 右键 / Esc / 再按同一张 = 弹回原位。
##
## headless 没有真鼠标：停掉 TurnController 的 _process，直接喂坐标调 update_visual_state /
## handle_left_press / handle_right_press；手牌按下/松手直接调 HandView 的回调（与真实信号同一路径）。

const MAIN := "res://sences/main.tscn"
const TURN_START := 0
const PLAYER_TURN := 1
const MOTION := 2
const TURN_END := 3
const ENEMY_TURN := 4
const AIM_CARD_TARGET := 4 # TurnController.AimState.CARD_TARGET
const AIM_CARD_PLACE := 5 # TurnController.AimState.CARD_PLACE
const FAR := Vector2(-9999.0, -9999.0)

var _scene: Node = null
var _flow: Node = null
var _turn: Node = null
var _cs: Variant = null
var _log: Variant = null
var _hand_view: Node = null
var _pool: CardPool = null
var _fails: Array[String] = []
var _f := 0
var _ran := false
var _done := false


func _initialize() -> void:
	_scene = load(MAIN).instantiate()
	(_scene.get_node("GameFlow") as Node).set("force_first_owner", 0)
	root.add_child(_scene)
	_flow = _scene.get_node("GameFlow")
	_turn = _scene.get_node("TurnController")
	_hand_view = _scene.get_node_or_null("UI/PlayerHud/Hand")
	_pool = load("res://data/card_pool.tres")
	var bot := _scene.get_node_or_null("EnemyBot")
	if bot != null:
		bot.set_process(false)
	_turn.set_process(false) # 真鼠标由探针直接喂坐标
	print("== 指向型目标选择探针（C3 第二批 2026-12-24）==")


func _process(_delta: float) -> bool:
	_f += 1
	if _f < 3:
		return false
	if not _ran:
		_ran = true
		_run() # 协程：同步部分立即跑完，异步尾巴（拖牌燃烧计时）跑完才置 _done
	if not _done:
		return false
	_report()
	return true


func _check(ok: bool, what: String) -> void:
	print(("  [ok]   " if ok else "  [FAIL] ") + what)
	if not ok:
		_fails.append(what)


func _go(p: int, from: int) -> void:
	_flow.set("phase", p)
	_flow.call("_enter", p, from)


func _pieces_of(owner_id: int) -> Array:
	var out: Array = []
	for n in get_nodes_in_group(&"pieces"):
		var p := n as RigidBody2D
		if p != null and is_instance_valid(p) and int(p.owner_id) == owner_id:
			out.append(p)
	out.sort_custom(func(a, b): return int(a.slot_index) < int(b.slot_index))
	return out


func _force_hand(ids: Array) -> bool:
	var cards: Array = []
	for id in ids:
		var def: CardDef = _pool.get_by_id(StringName(id))
		if def == null:
			return false
		cards.append(def)
	_cs.hand[0] = cards
	_flow.call("_refresh_card_ui")
	return true


func _fresh_turn() -> void:
	_flow.reset_match()
	_flow.call("debug_skip_mulligan", 0)
	_go(PLAYER_TURN, TURN_START)
	_flow.mana[0] = 10
	_log.clear()


## 模拟真实按下 / 松手（与 Button 的信号同一路径）：button_down → HandView 追踪；松手 pressed → _on_widget_pressed。
## GameFlow 接管时 cancel_press() 会让松手那一次 pressed 被吞掉（不触发 card_clicked）。
func _press_card(idx: int) -> void:
	var w := _hand_view.get_child(idx) as CardWidget
	_hand_view.call("_on_widget_button_down", w)
	_hand_view.call("_on_widget_pressed", w)


func _art_point(piece: RigidBody2D) -> Vector2:
	if piece.has_method(&"visual_center"):
		return piece.call(&"visual_center")
	return piece.global_position


func _glow_of(piece: RigidBody2D) -> int:
	return int(piece.call(&"get_glow"))


func _report() -> void:
	print("\n== 结果：%d 项失败 ==" % _fails.size())
	for f in _fails:
		print("  FAIL: " + f)
	if _fails.is_empty():
		print("  指向型目标选择链路完好。")
	quit(1 if _fails.size() > 0 else 0)


func _run() -> void:
	_cs = _flow.get("_card_system")
	_log = _flow.call("battle_log")
	_run_enter_and_glow()
	_run_cancel_paths()
	_run_confirm()
	_run_state_invalid()
	_run_placing()
	await _run_drag_target()
	_done = true


# ---------- 按下即进入目标选择 / 预览消失 / 辉光 / 指示线 ----------

func _run_enter_and_glow() -> void:
	print("\n-- 按下指向型卡：进入目标选择 / 预览卡牌消失 / 手牌黄光 / 指示线 --")
	_fresh_turn()
	var foes: Array = _pieces_of(1)
	var allies: Array = _pieces_of(0)
	var foe0: RigidBody2D = foes[0]
	var ally0: RigidBody2D = allies[0]
	_force_hand([&"strike", &"command", &"spark"])
	_flow.mana[0] = 10
	_log.clear()
	var widget0 := _hand_view.get_child(0) as CardWidget
	var vis := widget0.get_node("Visual") as Control
	widget0.mouse_entered.emit() # 悬停预览打开
	_check(is_equal_approx(vis.scale.x, CardWidget.PREVIEW_SCALE), "按下前：悬停预览放大中")
	_press_card(0) # 按下（长按 / 单击都走 button_down → 按下即进入）

	_check(int(_flow.get("_targeting_hand_index")) == 0,
			"按下指向型卡 → 进入目标选择（按下即进；松手 pressed 被吞掉，未取消）")
	_check(int(_turn.get("aim_state")) == AIM_CARD_TARGET, "TurnController aim_state = CARD_TARGET")
	_check(_cs.hand[0].size() == 3 and int(_flow.mana[0]) == 10 and _log.events.is_empty(),
			"进入目标选择：不扣费 / 不动手牌 / 无事件")
	_check(is_equal_approx(vis.scale.x, 1.0) and int(widget0.z_index) == 0,
			"点击卡牌后：预览卡牌消失（缩放回 1×、层级回 0）")
	# 2026-12-24 修订（用户定）：选中（选目标 / 摆放）期间所有手牌的悬停预览都不起效
	var widget1 := _hand_view.get_child(1) as CardWidget
	var vis1 := widget1.get_node("Visual") as Control
	widget1.mouse_entered.emit()
	_check(is_equal_approx(vis1.scale.x, 1.0) and int(widget1.z_index) == 0,
			"选目标中悬停其他手牌 → 不进入预览卡牌状态（选中期间所有预览静默）")
	widget1.mouse_exited.emit()
	widget0.mouse_entered.emit()
	_check(is_equal_approx(vis.scale.x, 1.0) and int(widget0.z_index) == 0,
			"选目标中悬停已选中的卡牌 → 同样不预览")
	widget0.mouse_exited.emit()
	var layer := _scene.get_node_or_null("UI/Targeting") as Control
	_check(layer != null and layer.visible, "UI/Targeting 层显示")
	var line: TargetingLine = _flow.get("_targeting_line")
	_check(line != null and line.is_active(), "虚线指示线激活")
	_check(widget0.is_glowing() and widget0.get_glow_color().is_equal_approx(GlowPalette.SELECTED),
			"手牌区选中的卡牌 = 黄光（GlowPalette.SELECTED）")

	# 空处：不常亮合法集（any_piece 全部可指，但未指向谁时所有棋子都不亮）
	_turn.call("update_visual_state", FAR)
	var none_ok := true
	for p in _pieces_of(0) + _pieces_of(1):
		if _glow_of(p) != PieceVisual.Glow.NONE:
			none_ok = false
	_check(none_ok, "未指向任何目标：所有棋子不亮（不常亮合法集）")
	_check(_turn.call("card_target_hovered_piece") == null, "空处没有当前目标")

	# 鼠标指向敌方目标 → 该目标黄光，其余不亮
	_turn.call("update_visual_state", _art_point(foe0))
	_check(_turn.call("card_target_hovered_piece") == foe0, "鼠标指向敌方棋子 → 当前目标 = 该棋子")
	_check(_glow_of(foe0) == PieceVisual.Glow.SELECTED, "目标呈黄色辉光（SELECTED）")
	var others_dark := true
	for p in _pieces_of(0) + _pieces_of(1):
		if p != foe0 and _glow_of(p) != PieceVisual.Glow.NONE:
			others_dark = false
	_check(others_dark, "其他棋子不亮")

	# 伤害卡 any_piece：指向友方也算合法目标（同样黄光）
	_turn.call("update_visual_state", _art_point(ally0))
	_check(_turn.call("card_target_hovered_piece") == ally0, "伤害卡指向友方 → 友方也是当前目标（any_piece）")
	_check(_glow_of(ally0) == PieceVisual.Glow.SELECTED and _glow_of(foe0) == PieceVisual.Glow.NONE,
			"友方亮黄；敌方停止亮")

	# 指示线：起点 = 卡牌中心；悬停目标时吸附到目标视觉中心（屏幕坐标）
	_turn.call("update_visual_state", _art_point(foe0))
	_flow.call("_update_targeting_line")
	var xf: Transform2D = _scene.get_viewport().get_canvas_transform()
	var total: int = _cs.hand[0].size()
	var expect_from: Vector2 = _hand_view.call("slot_center_global", 0, total)
	var expect_to: Vector2 = xf * _art_point(foe0)
	_check(line.line_from().distance_to(expect_from) < 0.5, "指示线起点 = 卡牌中心")
	_check(line.line_to().distance_to(expect_to) < 0.5, "悬停目标 → 指示线吸附到目标视觉中心（屏幕坐标）")
	_check(line.get("_color").is_equal_approx(GlowPalette.SELECTED), "吸附时指示线颜色 = 黄（SELECTED）")

	# 鼠标在空处：指示线指向鼠标（世界→屏幕）
	_turn.call("update_visual_state", Vector2(120.0, 90.0))
	_flow.call("_update_targeting_line")
	_check(line.line_to().distance_to(xf * Vector2(120.0, 90.0)) < 0.5, "未指向目标时指示线指向鼠标")
	_check(line.get("_color").is_equal_approx(GlowPalette.TARGET), "未吸附时指示线颜色 = 红（TARGET）")
	_turn.call("handle_right_press", FAR) # 清场

	# inspire 仍是 ally_piece：敌方非法（不悬停、不亮）；友方合法
	_force_hand([&"inspire"])
	_press_card(0)
	_check(int(_flow.get("_targeting_hand_index")) == 0, "inspire 按下 → 进入目标选择")
	_turn.call("update_visual_state", _art_point(foe0))
	_check(_turn.call("card_target_hovered_piece") == null and _glow_of(foe0) == PieceVisual.Glow.NONE,
			"inspire（ally_piece）：敌方是非法目标（不亮、不悬停）")
	_turn.call("update_visual_state", _art_point(ally0))
	_check(_turn.call("card_target_hovered_piece") == ally0 and _glow_of(ally0) == PieceVisual.Glow.SELECTED,
			"inspire：友方是合法目标（黄光）")
	_turn.call("handle_right_press", FAR)


# ---------- 取消：右键 / Esc / 再按同一张 / 按别的牌 ----------

func _run_cancel_paths() -> void:
	print("\n-- 取消路径：右键 / Esc / 再按同一张 → 不扣费 --")
	_fresh_turn()
	var allies: Array = _pieces_of(0)
	_force_hand([&"strike", &"command", &"spark"])
	_flow.mana[0] = 10
	_log.clear()
	var layer := _scene.get_node_or_null("UI/Targeting") as Control
	var line: TargetingLine = _flow.get("_targeting_line")

	# 右键取消
	_press_card(0)
	_turn.call("handle_right_press", FAR)
	_check(int(_flow.get("_targeting_hand_index")) == -1, "右键取消：退出目标选择")
	_check(int(_turn.get("aim_state")) == 0, "右键取消：aim_state 回 NONE")
	_check(_cs.hand[0].size() == 3 and int(_flow.mana[0]) == 10 and _log.events.is_empty(),
			"右键取消：不扣费 / 不动手牌 / 无事件")
	_check(not layer.visible and not line.is_active(), "右键取消：Targeting 层与指示线收起")
	_turn.call("update_visual_state", FAR)
	_check(_glow_of(allies[0]) == PieceVisual.Glow.SELECTABLE, "右键取消：我方棋子回绿（正常操作恢复）")
	var w_cancel0 := _hand_view.get_child(0) as CardWidget
	w_cancel0.mouse_entered.emit()
	_check(is_equal_approx((w_cancel0.get_node("Visual") as Control).scale.x, CardWidget.PREVIEW_SCALE),
			"右键取消后 → 悬停预览恢复")
	w_cancel0.mouse_exited.emit()

	# Esc 取消（走 TurnController._input）
	_press_card(0)
	_check(int(_flow.get("_targeting_hand_index")) == 0, "再次进入目标选择")
	var ev := InputEventKey.new()
	ev.keycode = KEY_ESCAPE
	ev.pressed = true
	_turn.call("_input", ev)
	_check(int(_flow.get("_targeting_hand_index")) == -1 and int(_turn.get("aim_state")) == 0,
			"Esc 取消：退出目标选择")
	_check(_cs.hand[0].size() == 3 and int(_flow.mana[0]) == 10 and _log.events.is_empty(),
			"Esc 取消：不扣费 / 无事件")

	# 再按同一张 = 撤回（按下 → 撤回；松手 pressed 被吞）
	_press_card(0)
	_press_card(0)
	_check(int(_flow.get("_targeting_hand_index")) == -1 and int(_turn.get("aim_state")) == 0,
			"再按同一张 = 撤回（不扣费）")
	_check(_cs.hand[0].size() == 3 and int(_flow.mana[0]) == 10 and _log.events.is_empty(),
			"撤回后手牌 / 费用 / 事件不变")

	# 目标选择中按别的牌：先退出旧的目标选择，再按那张牌走自己的流程
	# （command 非指向 → 拿起摆放（不执行）；右键撤回不扣费）
	_press_card(0)
	_press_card(1)
	_check(int(_flow.get("_targeting_hand_index")) == -1 and int(_turn.get("aim_state")) == AIM_CARD_PLACE,
			"目标选择中按别的牌：旧目标选择先退出；command（非指向）进入摆放态 CARD_PLACE")
	_check(int(_flow.get("_placing_hand_index")) == 1, "摆放态记录的是 command 的下标")
	_check(_cs.hand[0].size() == 3 and int(_flow.mana[0]) == 10 and _log.events.is_empty(),
			"按 command 只是拿起摆放：不扣费 / 不动手牌 / 无事件")
	_turn.call("handle_right_press", FAR)
	_check(int(_flow.get("_placing_hand_index")) == -1 and int(_turn.get("aim_state")) == 0
			and _cs.hand[0].size() == 3 and int(_flow.mana[0]) == 10 and _log.events.is_empty(),
			"右键撤回摆放：退出摆放态，不扣费 / 无事件")

	# 不能玩家回合 → 按下不进入目标选择
	_flow.set("phase", ENEMY_TURN)
	_press_card(0)
	_check(int(_flow.get("_targeting_hand_index")) == -1, "非 PLAYER_TURN 按牌不进入目标选择")
	_flow.set("phase", PLAYER_TURN)


# ---------- 确认：左键点合法目标 ----------

func _run_confirm() -> void:
	print("\n-- 确认：左键点合法目标 → play_card(index, target) --")
	_fresh_turn()
	var foes: Array = _pieces_of(1)
	var foe0: RigidBody2D = foes[0]
	var hp_before: int = foe0.hp
	_force_hand([&"strike"])
	_flow.mana[0] = 10
	_log.clear()
	var layer := _scene.get_node_or_null("UI/Targeting") as Control
	var line: TargetingLine = _flow.get("_targeting_line")
	_press_card(0)
	_turn.call("update_visual_state", _art_point(foe0))
	_turn.call("handle_left_press", _art_point(foe0))
	_check(int(_flow.get("_targeting_hand_index")) == -1 and int(_turn.get("aim_state")) == 0,
			"左键合法目标 → 确认并退出目标选择")
	_check(foe0.hp == hp_before - 10, "strike 生效（目标 −10）")
	_check(_cs.hand[0].is_empty() and int(_flow.mana[0]) == 9, "手牌 −1 / 扣 1 费")
	var cp: Variant = _log.last(&"card_played")
	_check(cp != null and cp.payload["card_id"] == &"strike"
			and cp.targets.size() == 1 and cp.targets[0] == _flow.piece_id_of(foe0),
			"card_played 的目标 = 左键点中的棋子")
	_check(_log.has_type(&"damage_applied"), "damage_applied 已发")
	_check(not layer.visible and not line.is_active(), "确认后指示线收起")

	# 伤害卡 any_piece：指向友方也能确认并生效
	_fresh_turn()
	var ally0: RigidBody2D = _pieces_of(0)[0]
	var ally_hp: int = ally0.hp
	_force_hand([&"strike"])
	_flow.mana[0] = 10
	_log.clear()
	_press_card(0)
	_turn.call("update_visual_state", _art_point(ally0))
	_turn.call("handle_left_press", _art_point(ally0))
	_check(int(_flow.get("_targeting_hand_index")) == -1 and ally0.hp == ally_hp - 10,
			"strike 指向友方（any_piece）→ 确认并 −10")

	# 非法目标（inspire 指向敌方）：不确认、仍在目标态；改点合法友方才确认
	_fresh_turn()
	var ally_i: RigidBody2D = _pieces_of(0)[0]
	var foe_e: RigidBody2D = _pieces_of(1)[0]
	var ally_atk: int = ally_i.atk
	_force_hand([&"inspire"])
	_flow.mana[0] = 10
	_log.clear()
	_press_card(0)
	_turn.call("update_visual_state", _art_point(foe_e))
	_turn.call("handle_left_press", _art_point(foe_e))
	_check(int(_flow.get("_targeting_hand_index")) == 0 and int(_turn.get("aim_state")) == AIM_CARD_TARGET,
			"点非法目标（inspire → 敌方）：不确认，仍在目标选择")
	_check(_log.count(&"card_played") == 0 and int(_flow.mana[0]) == 10, "点非法目标：无事件、不扣费")
	_turn.call("update_visual_state", _art_point(ally_i))
	_turn.call("handle_left_press", _art_point(ally_i))
	_check(int(_flow.get("_targeting_hand_index")) == -1 and ally_i.atk == ally_atk + 5,
			"改点合法友方 → 确认并生效（inspire：atk +5）")


# ---------- 状态失效自动取消 ----------

func _run_state_invalid() -> void:
	print("\n-- 状态失效自动取消 --")
	_fresh_turn()
	_force_hand([&"strike"])
	_flow.mana[0] = 10
	_press_card(0)
	_flow.set("phase", ENEMY_TURN)
	_flow.call("_process", 0.016)
	_check(int(_flow.get("_targeting_hand_index")) == -1 and int(_turn.get("aim_state")) == 0,
			"离开 PLAYER_TURN → 自动取消目标选择")
	var layer := _scene.get_node_or_null("UI/Targeting") as Control
	_check(not layer.visible, "自动取消：Targeting 层收起")

	_fresh_turn()
	_force_hand([&"strike"])
	_flow.mana[0] = 10
	_press_card(0)
	_flow.call("request_end_turn")
	_check(int(_flow.get("_targeting_hand_index")) == -1 and int(_turn.get("aim_state")) == 0,
			"request_end_turn → 取消目标选择")
	_check(_cs.hand[0].size() == 1 and int(_flow.mana[0]) == 10, "request_end_turn 取消不扣费")


# ---------- 非指向型卡「置入棋盘」摆放（2026-12-24） ----------

func _run_placing() -> void:
	print("\n-- 非指向型卡：拿起摆放 → 置入棋盘才执行 / 别处弹回 --")
	var xf: Transform2D = _scene.get_viewport().get_canvas_transform()
	var board: Rect2 = _flow.call("board_screen_rect")
	var board_center: Vector2 = board.get_center()
	var inside_world: Vector2 = xf.affine_inverse() * board_center
	var outside_screen := Vector2(5.0, 5.0) # 屏幕左上角：不在棋盘、不在手牌区
	var resolver: Variant = _flow.get("_effect_resolver")

	# 1) 按下非指向卡：进入摆放态（不执行），幽灵卡跟鼠标，原槽位压暗
	_fresh_turn()
	_force_hand([&"command", &"volley"])
	_flow.mana[0] = 10
	_log.clear()
	_press_card(0)
	_check(int(_flow.get("_placing_hand_index")) == 0 and int(_turn.get("aim_state")) == AIM_CARD_PLACE,
			"按下非指向卡（command）→ 进入摆放态 CARD_PLACE（不立刻打出）")
	_check(_cs.hand[0].size() == 2 and int(_flow.mana[0]) == 10 and _log.events.is_empty(),
			"拿起摆放：不扣费 / 不动手牌 / 无事件")
	var ghost: CardWidget = _flow.get("_placing_ghost")
	_check(ghost != null and is_instance_valid(ghost), "生成了跟鼠标走的幽灵卡")
	var layer: Control = _flow.get("_placing_layer")
	_check(layer != null and layer.visible, "PlacingLayer 显示")
	var w_orig := _hand_view.get_child(0) as CardWidget
	_check(w_orig.modulate.a < 0.5, "原槽位手牌压暗留底")
	# 选中（摆放）期间悬停其他手牌 → 不进入预览卡牌状态（2026-12-24 修订）
	var w_other := _hand_view.get_child(1) as CardWidget
	var vis_other := w_other.get_node("Visual") as Control
	w_other.mouse_entered.emit()
	_check(is_equal_approx(vis_other.scale.x, 1.0) and int(w_other.z_index) == 0,
			"摆放中悬停其他手牌 → 不进入预览卡牌状态（选中期间所有预览静默）")
	w_other.mouse_exited.emit()
	_turn.call("update_visual_state", inside_world)
	_flow.call("_update_placing_ghost")
	if ghost != null and is_instance_valid(ghost):
		_check(ghost.get_global_rect().get_center().distance_to(board_center) < 1.0,
				"幽灵卡中心跟到鼠标（屏幕坐标）")
		_check(ghost.modulate.a > 0.9, "鼠标在棋盘内：幽灵卡正常亮度（可放下）")

	# 2) 按住拖进棋盘松手 → 置入棋盘执行（无头下 is_mouse_button_pressed 恒 false → _process 视作松手）
	_flow.call("_process", 0.016)
	_check(int(_flow.get("_placing_hand_index")) == -1 and int(_turn.get("aim_state")) == 0,
			"棋盘内松手 → 退出摆放态")
	_check(_cs.hand[0].size() == 1 and int(_flow.mana[0]) == 8
			and _log.last(&"card_played") != null and _log.last(&"card_played").payload["card_id"] == &"command",
			"棋盘内松手（松开鼠标）＝ 置入棋盘：command 执行，扣 2 费 / 手牌 −1")
	_check(int(resolver.zoc_multiplier_pending(0)) == 2, "command 效果落地：己方 ZOC 倍率待发 ×2")
	_check(not layer.visible and _flow.get("_placing_ghost") == null, "执行后摆放层收起、幽灵卡脱手")

	# 3) 单击拿起（松手还在手牌区）→ 粘滞摆放；进棋盘再次点击 → 执行
	_fresh_turn()
	_force_hand([&"volley"])
	_flow.mana[0] = 10
	_log.clear()
	_press_card(0)
	var card_screen: Vector2 = _hand_view.call("slot_center_global", 0, 1)
	_turn.call("update_visual_state", xf.affine_inverse() * card_screen)
	_flow.call("_process", 0.016)
	_check(int(_flow.get("_placing_hand_index")) == 0 and int(_turn.get("aim_state")) == AIM_CARD_PLACE,
			"手牌区松手（没拖出）→ 留在粘滞摆放（不执行、不弹回）")
	_check(_cs.hand[0].size() == 1 and int(_flow.mana[0]) == 10 and _log.events.is_empty(),
			"粘滞摆放：不扣费 / 无事件")
	_turn.call("update_visual_state", inside_world)
	_flow.call("_process", 0.016)
	_turn.call("handle_left_press", inside_world)
	var foes: Array = _pieces_of(1)
	_check(int(_flow.get("_placing_hand_index")) == -1 and _cs.hand[0].is_empty()
			and int(_flow.mana[0]) == 7,
			"棋盘内再次点击 → volley 执行（扣 3 费 / 手牌 −1）")
	_check(_log.count(&"card_played") == 1 and _log.count(&"damage_applied") == foes.size(),
			"volley 对敌方全体各发一条 damage_applied")

	# 4) 棋盘外（非手牌区）松手 → 取消（弹回原位），不扣费
	_fresh_turn()
	_force_hand([&"insight"])
	_flow.mana[0] = 10
	_log.clear()
	_press_card(0)
	_turn.call("update_visual_state", xf.affine_inverse() * outside_screen)
	_flow.call("_process", 0.016)
	_check(int(_flow.get("_placing_hand_index")) == -1 and int(_turn.get("aim_state")) == 0,
			"棋盘外松手 → 取消摆放、退出子态")
	_check(_cs.hand[0].size() == 1 and int(_flow.mana[0]) == 10 and _log.events.is_empty(),
			"棋盘外松手：弹回原位（不扣费 / 不消耗 / 无事件）")
	_check(is_equal_approx((_hand_view.get_child(0) as CardWidget).modulate.a, 1.0),
			"取消后原槽位手牌恢复不透明")
	var w_after_cancel := _hand_view.get_child(0) as CardWidget
	w_after_cancel.mouse_entered.emit()
	_check(is_equal_approx((w_after_cancel.get_node("Visual") as Control).scale.x, CardWidget.PREVIEW_SCALE),
			"取消摆放后 → 悬停预览恢复")
	w_after_cancel.mouse_exited.emit()

	# 5) 右键 / Esc / 再按同一张 / 棋盘外点击 / request_end_turn / 状态失效 → 取消
	_fresh_turn()
	_force_hand([&"insight", &"command"])
	_flow.mana[0] = 10
	_log.clear()
	_press_card(0)
	_turn.call("handle_right_press", FAR)
	_check(int(_flow.get("_placing_hand_index")) == -1 and _cs.hand[0].size() == 2
			and int(_flow.mana[0]) == 10 and _log.events.is_empty(),
			"摆放中右键 → 取消（弹回，不扣费）")
	_press_card(0)
	var ev := InputEventKey.new()
	ev.keycode = KEY_ESCAPE
	ev.pressed = true
	_turn.call("_input", ev)
	_check(int(_flow.get("_placing_hand_index")) == -1 and int(_turn.get("aim_state")) == 0,
			"摆放中 Esc → 取消")
	_press_card(0)
	_press_card(0)
	_check(int(_flow.get("_placing_hand_index")) == -1 and _cs.hand[0].size() == 2
			and int(_flow.mana[0]) == 10, "再按同一张 → 撤回摆放（不扣费）")
	_press_card(0)
	_turn.call("handle_left_press", xf.affine_inverse() * outside_screen)
	_check(int(_flow.get("_placing_hand_index")) == -1 and _cs.hand[0].size() == 2
			and int(_flow.mana[0]) == 10 and _log.events.is_empty(),
			"粘滞摆放中点棋盘外 → 取消（不扣费 / 无事件）")
	_press_card(0)
	_flow.call("request_end_turn")
	_check(int(_flow.get("_placing_hand_index")) == -1 and _cs.hand[0].size() == 2,
			"request_end_turn → 取消摆放")
	_fresh_turn()
	_force_hand([&"insight"])
	_flow.mana[0] = 10
	_press_card(0)
	_flow.set("phase", ENEMY_TURN)
	_flow.call("_process", 0.016)
	_check(int(_flow.get("_placing_hand_index")) == -1 and int(_turn.get("aim_state")) == 0,
			"离开 PLAYER_TURN → 自动取消摆放")
	_flow.set("phase", PLAYER_TURN)


# ---------- 拖牌：落到合法目标 = 出牌；空处 = 归还 ----------

func _run_drag_target() -> void:
	print("\n-- 拖牌：落到合法目标 = 出牌；棋盘空处 = 归还 --")
	_fresh_turn()
	_force_hand([&"strike"])
	_flow.mana[0] = 10
	_log.clear()
	var foe0: RigidBody2D = _pieces_of(1)[0]
	var hp_before: int = foe0.hp
	var widget := _hand_view.get_child(0) as CardWidget
	var xf: Transform2D = _scene.get_viewport().get_canvas_transform()
	var drop_pos: Vector2 = xf * _art_point(foe0)
	var hold_before: float = float(_flow.get("dropped_card_hold_sec"))
	_flow.set("dropped_card_hold_sec", 0.15)
	_flow.call("_on_hand_card_dropped", 0, widget, drop_pos)
	_check(foe0.hp == hp_before - 10 and int(_flow.mana[0]) == 9 and _cs.hand[0].is_empty(),
			"拖到合法目标 → play_card(index, target) 生效（−10 / 扣 1 费 / 手牌 −1）")
	var cp: Variant = _log.last(&"card_played")
	_check(cp != null and cp.targets.size() == 1 and cp.targets[0] == _flow.piece_id_of(foe0),
			"card_played 目标 = 落点命中的棋子")
	await process_frame
	await create_timer(0.25).timeout
	await create_timer(0.7).timeout
	_flow.set("dropped_card_hold_sec", hold_before)

	# 落到棋盘空处（棋盘内、但不在任何棋子身上）→ 归还
	_fresh_turn()
	_force_hand([&"strike"])
	_flow.mana[0] = 10
	_log.clear()
	var card_strike: CardDef = _pool.get_by_id(&"strike")
	var rect: Rect2 = _flow.call("board_screen_rect")
	var empty_screen := Vector2.INF
	var y := rect.position.y + 6.0
	while y < rect.end.y and not is_finite(empty_screen.x):
		var x := rect.position.x + 6.0
		while x < rect.end.x:
			var pt := Vector2(x, y)
			if _flow.call("_legal_target_at_screen", card_strike, pt) == null:
				empty_screen = pt
				break
			x += 23.0
		y += 23.0
	_check(is_finite(empty_screen.x), "棋盘内找到一个不在任何合法目标上的落点")
	if is_finite(empty_screen.x):
		var w2 := _hand_view.get_child(0) as CardWidget
		var before_h: int = _cs.hand[0].size()
		w2.begin_drag_visual()
		_flow.call("_on_hand_card_dropped", 0, w2, empty_screen)
		_check(_cs.hand[0].size() == before_h and int(_flow.mana[0]) == 10,
				"拖到空处 → 不消耗手牌 / 不扣费")
		_check(w2.get_parent() == _hand_view and not _log.has_type(&"card_played"),
				"拖到空处 → 控件归还手牌、无 card_played 事件")
