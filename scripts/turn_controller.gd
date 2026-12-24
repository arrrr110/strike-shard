extends Node2D

## 棋盘级选择协调 + 瞄准状态机：全盘至多一枚棋子处于选中态，鼠标点击也由这里统一解释。
##
## 为什么选择权不放在棋子自己身上：如果每枚棋子各自在 _input 里抢选中，裁决结果就取决于
## Godot 派发 _input 的节点树序 —— 那正是 design/10-turn/DESIGN.md 结构性红线 #2
##（"不依赖引擎回调顺序、字典迭代顺序、节点树顺序"）要防的东西。
## 这里一次性挑出"鼠标下最近的那枚"，结果只由几何决定。
##
## 用 Node2D 而不是 Node，是为了让 get_global_mouse_position() 和棋子那边
## 落在同一个坐标空间里。`main.tscn` 里现在有 Camera2D（还带一点 zoom），
## 但 `get_global_mouse_position()` 照样返回世界坐标 —— 它**包含** canvas transform，
## 所以这里、棋子的 `table_rect`、以及盘面上的瞄准线依然是同一套坐标。
##
##（副作用：相机抖动时鼠标的世界坐标也跟着偏。抖动的表现闸门因此也拦操作许可，
##  见 game_flow.gd 的 is_presenting()。）
##
## ── 四态瞄准（2026-11-08 改版） ─────────────────────────────────────
##
##   未选中 NONE
##     └─左键点本方棋子→ 调整 ADJUST（鼠标**不按下**：移动即改角度/力度）
##          ├─左键（任意地图位置，力度>0）→ 就绪 READY（角度/力度冻结）
##          └─右键→ NONE
##   就绪 READY
##     ├─左键圈外→ 角度 ANGLE（整机随鼠标转；**角度 = 棋子→鼠标延长线，直接指向目标**）
##     ├─左键圈内→ ADJUST（按当前鼠标重新取力）
##     └─右键→ ADJUST
##   角度 ANGLE
##     ├─左键圈外→ READY
##     ├─左键圈内→ ADJUST
##     └─右键→ READY
##
## **方向语义分两套**（2026-11-10 修正）：ADJUST 是弹弓逻辑，鼠标在扳机端，
## 发射 = 鼠标→棋子的反向延长线；ANGLE 是直接瞄准，发射 = 棋子→鼠标的延长线。
## 两者由 `player.gd` 的 `aim_point_mode` 区分，不要复用同一个取角公式。
##
## **按下才锁定，松手不发射。** 发射只从 GameFlow 的合并按钮走（就绪/角度两态，
## 按钮文字变成「发射」），见 `try_launch()`。其余状态同一个按钮只是空过。
##
## 棋盘边界不再是输入边界：鼠标可以离开棋盘，大圈也会画到棋盘外。
## 旧规则「鼠标出棋盘暂停蓄力」已删除；鼠标的硬边界是窗口。
##
## 右键是一级一级退，不是清空：ANGLE → READY → ADJUST → NONE。

const PIECES_GROUP := &"pieces"

## 真的发射出去了一枚棋子。阶段机靠它关上"发射边锁"。
signal piece_launched(piece: Node2D)
## 瞄准子态变化。GameFlow 用它刷新合并按钮的文字/配色。
signal aim_state_changed(state: int)
## 卡牌目标选择子态（C3 第二批 2026-12-24）：左键点合法目标 → 确认；右键 / Esc → 取消。
signal card_target_confirmed(piece: Node2D)
signal card_target_cancelled()
## 非指向型卡「置入棋盘」摆放子态（2026-12-24）：左键点棋盘 → 交给 GameFlow 判是否在棋盘内执行；
## 右键 / Esc → 取消。
signal card_place_clicked(world_pos: Vector2)
signal card_place_cancelled()

enum AimState { NONE, ADJUST, READY, ANGLE, CARD_TARGET, CARD_PLACE }

## 当前被选中的棋子（全盘唯一）。null 表示没有选中任何棋子。
var selected_piece: Node2D = null
## 当前瞄准子态。真相在这里；棋子的 aiming/aim_angle_live/aim_charge_live 是它的镜像。
var aim_state: int = AimState.NONE

## 目标选择子态（aim_state == CARD_TARGET）下的合法目标棋子 / 当前悬停的合法目标（null = 没悬停）
var _card_target_nodes: Array = []
var _card_target_hover: Node2D = null
## 最近一次 update_visual_state 喂进来的鼠标（世界坐标）；指示线 / 探针只读取用
var _last_mouse := Vector2.ZERO

## 鼠标当前悬停的棋子（只可能是"可选择-绿"集合里的；null = 没悬停）。由 _update_hover 维护。
var _hovered_piece: Node2D = null
## 棋子节点缓存：每帧辉光/悬停裁决都要遍历，不能每帧 get_nodes_in_group 新建数组（性能红线）。
## 当前六枚固定；召唤物落地后改由 register/unregister 同步。
var _piece_nodes: Array[Node2D] = []

## 阶段机（见 scripts/game_flow.gd）。**延迟到第一次用到时才去找** ——
## TurnController 在 main.tscn 里排在 GameFlow 之前，_ready 那会儿 GameFlow 还没进组。
## 找不到就当作永远允许操作，这样不建 GameFlow 的 headless 探针照样能把棋子逻辑单独跑起来。
var _game_flow: Node = null


func _ready() -> void:
	add_to_group(&"turn_controller")
	_refresh_piece_cache()


## 每帧用真实鼠标位置刷新辉光与悬停（唯一裁决处；_input 只负责把点击翻成裁决请求）。
func _process(_delta: float) -> void:
	update_visual_state(get_global_mouse_position())


## 按当前选择/瞄准状态统一刷新所有棋子的辉光与悬停。
## headless 探针没有真鼠标：停掉 _process 后直接喂坐标调它即可复现。
func update_visual_state(mouse: Vector2) -> void:
	_last_mouse = mouse
	_update_hover(mouse)      # 先更新悬停（卡牌目标态的"当前目标"靠它），再刷辉光
	_apply_glow_states()


## 辉光三态（互斥）：
##   SELECTED   选中（黄）
##   TARGET     选中我方角色期间，对方所有棋子（红）；退出选中即取消
##   SELECTABLE 我方回合、空闲态、未锁定、未被选中的我方棋子（绿）
## 其余情况 NONE。敌方棋子永远不是 SELECTABLE（点选过滤在 _pick；这里只管显示）。
##
## 卡牌目标选择子态（CARD_TARGET，C3 第二批）独立一套：
##   当前悬停的合法目标 = SELECTED（黄）；其余 NONE。
##   （2026-12-24 用户预期：伤害 / 治疗卡可对敌我使用 → `any_piece`，不再常亮"合法目标"红；
##    鼠标指向目标时目标才亮黄。`inspire` 等仍是 ally_piece：非法棋子不亮、不被悬停。）
func _apply_glow_states() -> void:
	if aim_state == AimState.CARD_PLACE:
		# 非指向型卡摆放中：所有棋子不亮（不误导成"可选择棋子"）
		for piece in _piece_nodes:
			if piece != null and is_instance_valid(piece) and piece.has_method(&"set_glow"):
				piece.call(&"set_glow", PieceVisual.Glow.NONE)
		return
	if aim_state == AimState.CARD_TARGET:
		for piece in _piece_nodes:
			if piece == null or not is_instance_valid(piece) or not piece.has_method(&"set_glow"):
				continue
			var glow: int = PieceVisual.Glow.NONE
			if piece == _card_target_hover and _card_target_nodes.has(piece):
				glow = PieceVisual.Glow.SELECTED
			piece.call(&"set_glow", glow)
		return
	var who := _active_owner()
	var selecting: bool = selected_piece != null and is_instance_valid(selected_piece)
	var can_pick: bool = aim_state == AimState.NONE and not selecting and _can_operate()
	var selected_owner: int = int(selected_piece.get("owner_id")) if selecting else -1
	for piece in _piece_nodes:
		if piece == null or not is_instance_valid(piece):
			continue
		if not piece.has_method(&"set_glow"):
			continue
		var glow: int = PieceVisual.Glow.NONE
		if selecting and piece == selected_piece:
			glow = PieceVisual.Glow.SELECTED
		elif selecting and int(piece.get("owner_id")) != selected_owner:
			glow = PieceVisual.Glow.TARGET
		elif can_pick and int(piece.get("owner_id")) == who and not bool(piece.get("locked")):
			glow = PieceVisual.Glow.SELECTABLE
		piece.call(&"set_glow", glow)


## 悬停只给"此刻真的能被 _pick 点中"的棋子（= 绿色那批）：点选过滤照旧在 _pick。
## 选中/瞄准期间不再悬停（_hovered_piece 会被清掉，贴图回落）。
## 卡牌目标态：只悬停合法目标（当前目标 → 黄光 + 上浮）。
func _update_hover(mouse: Vector2) -> void:
	if aim_state == AimState.CARD_TARGET:
		var target := _pick_card_target(mouse)
		_card_target_hover = target
		if target != _hovered_piece:
			_set_hovered_piece(target)
		return
	var hovered: Node2D = null
	if aim_state == AimState.NONE and selected_piece == null and _can_operate():
		hovered = _pick(mouse)
	if hovered == _hovered_piece:
		return
	_set_hovered_piece(hovered)


func _set_hovered_piece(piece: Node2D) -> void:
	if _hovered_piece != null and is_instance_valid(_hovered_piece) and _hovered_piece.has_method(&"set_hovered"):
		_hovered_piece.call(&"set_hovered", false)
	_hovered_piece = piece
	if _hovered_piece != null and _hovered_piece.has_method(&"set_hovered"):
		_hovered_piece.call(&"set_hovered", true)


func _refresh_piece_cache() -> void:
	_piece_nodes.clear()
	for node in get_tree().get_nodes_in_group(PIECES_GROUP):
		var p := node as Node2D
		if p != null and is_instance_valid(p):
			_piece_nodes.append(p)


## _input 只是薄适配层：把引擎事件翻成"带坐标的裁决请求"，
## 这样 headless 探针可以不依赖渲染，直接喂坐标复现整套选择逻辑。
func _input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key := event as InputEventKey
		if key.pressed and key.keycode == KEY_ESCAPE:
			if aim_state == AimState.CARD_TARGET:
				handle_card_target_cancel() # Esc = 取消卡牌目标选择（不扣费）
			elif aim_state == AimState.CARD_PLACE:
				card_place_cancelled.emit() # Esc = 取消摆放（卡牌弹回）
		return
	if not (event is InputEventMouseButton):
		return
	if event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		# UI 按钮（合并的发射/结束回合、重置）在 CanvasLayer 里，_input 比 GUI 先跑。
		# 不拦的话，按「发射」会同时被当成地图点击 —— 尤其它就在棋盘外，
		# 而棋盘外现在也是合法的瞄准区域。
		#
		# **只拦按钮，不拦所有 Control**：棋盘底板 ColorRect 也是 Control，
		# 用「hovered != null」会把整个棋盘的左键全部吃掉。
		if get_viewport().gui_get_hovered_control() is BaseButton:
			return
		handle_left_press(get_global_mouse_position())
	elif event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		handle_right_press(get_global_mouse_position())


## 左键按下。状态机唯一的点击入口；**松手不做事**（蓄力不是按住的）。
func handle_left_press(mouse: Vector2) -> void:
	if aim_state == AimState.CARD_TARGET:
		# 卡牌目标态：点到合法目标 = 确认；点到别处 = 不响应（保持目标态）
		var target := _pick_card_target(mouse)
		if target != null:
			card_target_confirmed.emit(target)
		return
	if aim_state == AimState.CARD_PLACE:
		# 非指向型卡摆放态：左键点击 → 交给 GameFlow 判「棋盘内执行 / 别处弹回」
		card_place_clicked.emit(mouse)
		return
	match aim_state:
		AimState.NONE:
			if not _can_operate():
				return
			var hit := _pick(mouse)
			if hit == null:
				return
			select(hit)
			_enter_adjust(true)
		AimState.ADJUST:
			if selected_piece == null:
				return
			# 用点击那一刻的位置再采样一次，保证锁定用的不是上一帧的缓存。
			selected_piece.update_aim(mouse)
			if selected_piece.charge <= 0.0:
				return # 零力度按下不锁定，避免误触
			_enter_ready()
		AimState.READY:
			if selected_piece == null:
				return
			if _inside_ring(mouse):
				_enter_adjust(false)
			else:
				_enter_angle(mouse)
		AimState.ANGLE:
			if selected_piece == null:
				return
			if _inside_ring(mouse):
				_enter_adjust(false)
			else:
				selected_piece.update_aim(mouse) # 角度仍活：锁定到点击方向
				_enter_ready()


## 右键：一级一级退（不是清空）。卡牌目标态下右键 = 取消目标选择。
func handle_right_press(mouse: Vector2) -> void:
	if aim_state == AimState.CARD_TARGET:
		handle_card_target_cancel()
		return
	if aim_state == AimState.CARD_PLACE:
		card_place_cancelled.emit()
		return
	match aim_state:
		AimState.ANGLE:
			if selected_piece != null:
				selected_piece.update_aim(mouse) # 角度活、力度冻结
			_enter_ready()
		AimState.READY:
			_enter_adjust(false)
		AimState.ADJUST:
			clear_selection()
		_:
			pass


func _inside_ring(mouse: Vector2) -> bool:
	return selected_piece != null \
			and selected_piece.global_position.distance_to(mouse) <= selected_piece.max_pull_radius


func _enter_adjust(fresh: bool) -> void:
	if selected_piece == null:
		return
	if fresh:
		selected_piece.begin_aim() # 第一次点选：力度从 0 开始
	else:
		selected_piece.set_aim_live(true, true) # 从就绪/角度回来：按当前鼠标重新取力
	_set_aim_state(AimState.ADJUST)


func _enter_ready() -> void:
	if selected_piece == null:
		return
	selected_piece.set_aim_live(false, false)
	_set_aim_state(AimState.READY)


func _enter_angle(mouse: Vector2) -> void:
	if selected_piece == null:
		return
	selected_piece.set_aim_live(true, false, true) # 直接瞄准：棋子→鼠标延长线
	selected_piece.update_aim(mouse) # 圈外第一次点击直接指到点击处
	_set_aim_state(AimState.ANGLE)


func _set_aim_state(s: int) -> void:
	aim_state = s
	aim_state_changed.emit(aim_state)


## 真的发射一枚。**玩家合并按钮和 bot 出手都落到这里** —— 所以阶段机看到的永远是同一件事
##（`piece_launched`），不需要第二条代码路径，也不会出现"某条路径忘了关边锁"。
func _release(piece: Node2D) -> bool:
	if not piece.release_charge():
		return false
	clear_selection()
	piece_launched.emit(piece)
	return true


## 玩家的合并按钮：只有就绪/角度两态允许发射。
func is_launch_ready() -> bool:
	if selected_piece == null or not is_instance_valid(selected_piece):
		return false
	if aim_state != AimState.READY and aim_state != AimState.ANGLE:
		return false
	return _can_operate()


func try_launch() -> bool:
	if not is_launch_ready():
		return false
	return _release(selected_piece)


## 程序化发射（敌方回合的 `EnemyBot` 走这里）。与玩家路径的差别**只有"谁决定方向与力度"**：
## 玩家的方向/力度来自鼠标，bot 的两者都由它自己算出来。**不进入玩家的瞄准表现**。
func launch(piece: Node2D, aim_at: Vector2, charge: float) -> bool:
	if piece == null or not is_instance_valid(piece) or piece.locked:
		return false
	select(piece)
	var dir := aim_at - piece.global_position
	piece.aim_dir = dir.normalized() if dir.length_squared() > 1.0 else Vector2.UP
	piece.charge = charge
	piece.pull_ratio = clampf(charge / piece.max_charge, 0.0, 1.0)
	piece.aiming = false # bot 不闪玩家那套圈/弩机
	return _release(piece)


## 操作许可由阶段机发放（spec："棋子 MUST NOT 自行判断当前是否可被操作"）。
## 问不到阶段机时放行 —— headless 探针不建 GameFlow，棋子逻辑要能独立验证。
## 这不是鼠标热路径（每次按下左键才问一次），所以现找即可，不必缓存。
func _can_operate() -> bool:
	if _game_flow == null or not is_instance_valid(_game_flow):
		_game_flow = get_tree().get_first_node_in_group(&"game_flow")
		if _game_flow == null:
			return true
	return _game_flow.can_operate_pieces()


## 选中一枚棋子。调用方只会在"当前没有选中者"时调它；
## 这里仍然先清旧的是为了让"至多一枚亮着"成为这条路径自身的不变量，而不是靠调用方守规矩。
func select(piece: Node2D) -> void:
	if piece == selected_piece:
		return
	clear_selection()
	_set_hovered_piece(null) # 选中后不再悬停（贴图回落）
	selected_piece = piece
	selected_piece.set_selected(true)


## 取消当前选中。若正在瞄准，由棋子自己把圈/弩机/瞄准线一起清掉。
func clear_selection() -> void:
	if selected_piece != null and is_instance_valid(selected_piece):
		selected_piece.set_selected(false)
	selected_piece = null
	_reset_card_target_state()
	_set_aim_state(AimState.NONE)


# ---------- 卡牌目标选择子态（C3 第二批 2026-12-24） ----------
#
# 流程：手牌点一张指向型卡（GameFlow）→ begin_card_target(合法目标棋子们) → 这里接管左/右键：
#   左键点合法目标 → card_target_confirmed(piece)（GameFlow 拿去 play_card(index, piece)）
#   右键 / Esc    → card_target_cancelled()（不扣费）
# 进入时先 clear_selection（清掉棋盘选中/蓄力）；退出回到 NONE，棋盘操作恢复。

## 进入卡牌目标选择子态。legal_nodes = 合法目标棋子（GameFlow 按 target_rule 给，含 0 血）。
func begin_card_target(legal_nodes: Array) -> void:
	clear_selection()
	_card_target_nodes.clear()
	for n in legal_nodes:
		if n != null and is_instance_valid(n):
			_card_target_nodes.append(n)
	_card_target_hover = null
	_set_hovered_piece(null)
	aim_state = AimState.CARD_TARGET
	aim_state_changed.emit(aim_state)


## 退出目标选择子态，回到 NONE（取消 / 确认 / 状态失效都走这里）。
func end_card_target() -> void:
	if aim_state != AimState.CARD_TARGET:
		return
	_reset_card_target_state()
	aim_state = AimState.NONE
	aim_state_changed.emit(aim_state)


func is_card_targeting() -> bool:
	return aim_state == AimState.CARD_TARGET


## 当前悬停的合法目标（没有 = null）。给指示线吸附 / 探针读。
func card_target_hovered_piece() -> Node2D:
	if _card_target_hover != null and is_instance_valid(_card_target_hover):
		return _card_target_hover
	return null


## 最近一次 update_visual_state 喂进来的鼠标（世界坐标）—— 指示线终点用它。
func last_mouse_position() -> Vector2:
	return _last_mouse


## 取消信号（右键 / Esc / 探针调用）；真正的状态退场由 GameFlow 收到后调 end_card_target()。
func handle_card_target_cancel() -> void:
	if aim_state != AimState.CARD_TARGET:
		return
	card_target_cancelled.emit()


# ---------- 非指向型卡「置入棋盘」摆放子态（2026-12-24） ----------
#
# 流程：按下非指向型手牌（GameFlow）→ begin_card_placing() → 幽灵卡跟鼠标：
#   在棋盘内松手 / 在棋盘内再次点击 → card_place_clicked(world_pos)（GameFlow 判「在棋盘内就执行」）
#   棋盘外点击 / 右键 / Esc → card_place_cancelled()（弹回手牌原位）
# 摆放中不亮任何棋子辉光；棋盘选中/蓄力进入时清掉。

func begin_card_placing() -> void:
	clear_selection()
	_set_hovered_piece(null)
	aim_state = AimState.CARD_PLACE
	aim_state_changed.emit(aim_state)


func end_card_placing() -> void:
	if aim_state != AimState.CARD_PLACE:
		return
	aim_state = AimState.NONE
	aim_state_changed.emit(aim_state)


func is_card_placing() -> bool:
	return aim_state == AimState.CARD_PLACE


func _reset_card_target_state() -> void:
	_card_target_nodes.clear()
	_card_target_hover = null


## 鼠标落点命中的合法目标；多枚同时命中取最近。
func _pick_card_target(mouse: Vector2) -> Node2D:
	var best: Node2D = null
	var best_distance := INF
	for piece in _card_target_nodes:
		if piece == null or not is_instance_valid(piece) or not piece.has_method(&"hit_test"):
			continue
		if not piece.call(&"hit_test", mouse):
			continue
		var distance: float = piece.global_position.distance_squared_to(mouse)
		if distance < best_distance:
			best_distance = distance
			best = piece
	return best


## 鼠标落点命中的棋子；万一多枚同时命中，取最近的一枚。
##
## **归属过滤在这里**：只挑"此刻轮到的那一方"的棋子。棋子自己不知道轮到谁，
## 也不该知道（见 player.gd 的 is_selectable）。
func _pick(mouse: Vector2) -> Node2D:
	if _piece_nodes.is_empty():
		_refresh_piece_cache() # 兜底：_ready 时没扫到棋子（理论上不会发生）
	var best: Node2D = null
	var best_distance := INF
	var who := _active_owner()
	for piece in _piece_nodes:
		if piece == null or not is_instance_valid(piece) or not piece.hit_test(mouse):
			continue
		if piece.owner_id != who:
			continue # 不是轮到的那一方的棋子
		var distance: float = piece.global_position.distance_squared_to(mouse)
		if distance < best_distance:
			best_distance = distance
			best = piece
	return best


## 此刻轮到哪一方。问不到阶段机时按我方算 —— headless 探针里单跑选择逻辑时用。
func _active_owner() -> int:
	if _game_flow == null or not is_instance_valid(_game_flow):
		return 0
	return _game_flow.active_owner_id()
