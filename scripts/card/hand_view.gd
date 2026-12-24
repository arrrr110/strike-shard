class_name HandView
extends Control

## 手牌区视图（C2 2026-12-22；C4 2026-12-23 扇形排布 + 持久控件微调）。
## 挂在 `UI/PlayerHud/Hand` 与 `UI/EnemyHud/EnemyHand` 上：
##   · 我方（show_backs = false）：CardWidget 横排 + **扇形曲线**（中间拱起、两端旋转 ±fan_rotation_deg）。
##     参考 `Godot4-Fake3D-Card-Game-UI-Demo` 的 hand_table：内容变化时不整排重建，而是
##     **复用已存在的 CardWidget**，把每张卡 Tween 到新的槽位/角度（新卡直接报到新槽位）；
##     只有真的新增/移除才增删控件 —— 手牌加入新卡时是「微调滑动」而不是「刷新」。
##   · 敌方（show_backs = true）：只按张数生成牌背（叠放、不显张数；空间压缩）。
## 固定 1280×720 设计坐标。

signal card_clicked(index: int)
## 手牌被按下（button_down，早于松手）。GameFlow 用它在「按下瞬间」接管指向型卡（进入目标选择）——
## 长按 / 单击都可：按下即进，松手时 Button 的 pressed 被 cancel_press() 吞掉。
signal card_pressed(index: int)
signal card_hovered(index: int, on: bool)
## 抓牌拖到某处松手：index = 手牌下标；widget = 被拖的 CardWidget；drop_pos = 松手时的屏幕坐标
signal card_drag_dropped(index: int, widget: CardWidget, drop_pos: Vector2)

const CARD_WIDGET_SCENE := preload("res://sences/card_widget.tscn")
const CARD_BACK_TEX := preload("res://data/assets/ui/card_back_cover.png")

const CARD_W := 106.0
const CARD_H := 147.0
const CARD_GAP := 4.0
const BACK_W := 52.0
const BACK_H := 72.0
const BACK_STEP := 20.0
const REFLOW_SEC := 0.28
## 抓起判定的鼠标位移阈值（px）
const DRAG_THRESHOLD := 8.0
## 手牌数 ≤ FAN_MIN_COUNT-1（=3）走标准 row；>3 才切扇形紧凑排列
const FAN_MIN_COUNT := 4

## true = 敌方手牌（只画牌背）
@export var show_backs: bool = false
## ≤3 张：标准 row —— 卡全量显示、相邻控件矩形间隔 row_gap_px、无旋转。
## 2026-12-23 修订：卡面占位贴图 1062×1471 的**有效内容只有 x=54..1007**（左右各 ~5% 透明边）→
## 106px 手牌里可见卡面宽 ≈95px，每张两侧共 ~10.9px 是「看不见的缝」。row_gap_px 量的是控件矩形，
## 所以 3→2 只改了 1px、看起来没动。**可见缝 ≈ row_gap_px + 10.9**；默认 -9 → 可见缝 ≈ 2px。
## 允许负值（控件矩形 -9 叠压的地方正好是透明边，不影响点击/悬停判定）。
@export_range(-20.0, 40.0, 0.5) var row_gap_px: float = -9.0
## >3 张：扇形紧凑 —— 相邻中心距 compact_step_px（< CARD_W = 叠压，右侧新卡压住左侧老卡）
@export_range(20.0, 120.0, 1.0) var compact_step_px: float = 72.0
## 扇形半径要大（弧更平缓、旋转角更小；大角会把底边卡角推出屏幕）
@export_range(200.0, 3000.0, 50.0) var fan_radius_px: float = 900.0

var _nodes: Array[Node] = []
## 上一次显示的内容（diff 用）
var _shown_cards: Array = []
var _shown_interactive := true
var _shown_backs_count := -1
## 末尾隐藏几张（抽牌预览期间：布局已按新数量排好、新卡控件先藏着等预览落位）
var _shown_hidden_tail := 0
## 位置重排是否做 Tween（headless 探针下关掉，同步到位）
var animate_layout := true
## 抓牌拖拽状态：按下某张 -> 位移超过阈值变成拖拽 -> 松手
var _press_widget: CardWidget = null
var _press_pos := Vector2.ZERO
var _drag_widget: CardWidget = null
var _drag_offset := Vector2.ZERO
## GameFlow 在 card_pressed 回调里调 cancel_press() 接管本次按下 → 不再进入拖拽判定
var _press_cancelled := false
## 接管后的松手：吞掉那一次 Button.pressed（避免又触发 card_clicked）
var _swallow_next_click := false
## 选中（选目标 / 摆放）期间：全部手牌悬停预览静默（GameFlow 进入 / 退出选中时写；
## 2026-12-24 用户定「当玩家选中了卡牌时，所有预览卡牌效果都不起效」）。记住状态：重建手牌时新控件也应用。
var _hover_preview_suppressed := false


func _ready() -> void:
	animate_layout = DisplayServer.get_name() != "headless"
	set_process(false)


## 轮询拖拽：Button 的 button_down/pressed 走原生路径；拖动（位移+跟随+松手）在这里判定。
func _process(_delta: float) -> void:
	if _press_widget == null:
		set_process(false)
		return
	if not is_instance_valid(_press_widget):
		_press_widget = null
		_drag_widget = null
		set_process(false)
		return
	var mouse := get_global_mouse_position()
	var down := Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
	if _drag_widget == null:
		if down and mouse.distance_to(_press_pos) >= DRAG_THRESHOLD:
			_drag_widget = _press_widget
			_kill_reflow(_drag_widget)
			_drag_widget.begin_drag_visual() # a) 抓取时不预览、不放大
			_drag_widget.rotation = 0.0 # 抓起时摆正（扇形角度只在槽位里）；归还时 Tween 回槽位角度
			_drag_offset = _drag_widget.global_position - mouse
			_drag_widget.z_index = 120 # 拖拽中画在 HUD 之上（同 CanvasLayer 内）
			card_hovered.emit(-1, false) # 清掉蓝光/悬停
		if not down:
			# 没拖动就松手 = 单击；交给 Button.pressed（_on_widget_pressed）
			_press_widget = null
			_drag_widget = null
			set_process(false)
			return
	else:
		if down:
			_drag_widget.global_position = mouse + _drag_offset
		else:
			var w := _drag_widget
			_press_widget = null
			_drag_widget = null
			set_process(false)
			var idx := _nodes.find(w)
			if idx >= 0:
				card_drag_dropped.emit(idx, w, mouse)
			else:
				return_dragged_widget(w)


## 丢掉一张被拖拽控件的跟踪（随后由 GameFlow 接管：丢进棋盘/烧毁 或 归还）。
## 只是告诉 reconcile「别把这张 widget 当移除的旧卡 free 掉」。
func detach_widget(w: CardWidget) -> void:
	if w != null and is_instance_valid(w):
		w.set_meta(&"_survive_detach", true)


## 归还被拖拽的控件：Tween 回自己的扇形槽位（丢弃位置非法 / 费用不够时）。
func return_dragged_widget(w: CardWidget) -> void:
	if w == null or not is_instance_valid(w):
		return
	if w.has_meta(&"_survive_detach"):
		w.remove_meta(&"_survive_detach")
	w.end_drag_visual()
	w.z_index = 0
	var idx := _nodes.find(w)
	if idx < 0 or w.get_parent() != self:
		return
	var total := _nodes.size()
	var target_pos := _layout_pos(idx, total)
	var target_rot := _slot_rotation(idx, total)
	if animate_layout:
		_kill_reflow(w)
		var tw := w.create_tween().set_parallel(true)
		tw.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		tw.tween_property(w, "position", target_pos, REFLOW_SEC)
		tw.tween_property(w, "rotation", target_rot, REFLOW_SEC)
		w.set_meta(&"_reflow_tween", tw)
	else:
		w.position = target_pos
		w.rotation = target_rot


## 更新手牌显示。cards 是 CardDef 数组（我方用；敌方只看数量）。
## hidden_tail：末尾 N 张控件先隐藏（但**布局仍按完整 cards 数量计算** → 抽牌预览前就触发扇形微调）。
## 内容与上次相同时直接跳过；有变化时只增删真正变化的控件，其余卡 Tween 微调到新位置。
func show_cards(cards: Array, interactive: bool = true, hidden_tail: int = 0) -> void:
	if show_backs:
		if _shown_backs_count == cards.size():
			return
		_clear_nodes()
		_build_backs(cards.size())
		_shown_backs_count = cards.size()
		_shown_cards = []
		return
	var same := false
	if interactive == _shown_interactive and cards.size() == _shown_cards.size():
		same = true
		for i in cards.size():
			if cards[i] != _shown_cards[i]:
				same = false
				break
	if same:
		if hidden_tail != _shown_hidden_tail:
			_set_hidden_tail(hidden_tail)
			_shown_hidden_tail = hidden_tail
		return
	_reconcile(cards, interactive)
	_set_hidden_tail(hidden_tail)
	_shown_hidden_tail = hidden_tail


## 接管一组已经在屏幕上落位的 CardWidget（选牌期预览卡收缩到位后直接转成手牌，避免重建/刷新）。
## cards: 最终手牌数组；widgets: 与 cards 前若干项一一对应的现成 CardWidget（其余新建，如后手水晶牌）。
func adopt_cards(cards: Array, widgets: Array) -> void:
	_clear_nodes()
	var total := cards.size()
	for i in total:
		var w: CardWidget = null
		if i < widgets.size() and widgets[i] != null and is_instance_valid(widgets[i]):
			w = widgets[i] as CardWidget
			# 摘掉选牌层连的 pressed 回调（保留 CardWidget 自己的 hover 回调）
			for conn in w.pressed.get_connections():
				w.pressed.disconnect(conn["callable"])
			if w.get_parent() != self:
				w.reparent(self)
		else:
			w = CARD_WIDGET_SCENE.instantiate()
			add_child(w)
		w.size = Vector2(CARD_W, CARD_H)
		w.hover_preview_enabled = true
		# 选牌期预览卡是 hover/drag 双关的（MulliganLayer._make_card）；接管成手牌要两个都恢复，
		# 否则起手的 3 张抓不动，只有后来抽到手牌区、由 _reconcile 新建的卡（最右）能抓。
		w.drag_by_mouse_enabled = true
		w.clear_flip()
		w.scale = Vector2.ONE
		w.z_index = 0
		w.pivot_offset = Vector2(CARD_W * 0.5, CARD_H)
		w.position = _layout_pos(i, total)
		w.rotation = _slot_rotation(i, total)
		w.visible = true
		w.setup(cards[i], i)
		_connect_widget(w, true)
		_nodes.append(w)
		move_child(w, i)
	_shown_cards = cards.duplicate()
	_shown_interactive = true
	_shown_backs_count = -1
	_shown_hidden_tail = 0
	_apply_hover_suppression_to_new()


## 手牌第 index 张的「可打出」辉光（绿）。GameFlow 用 can_play_card(i) 统一裁决后逐张写入；
## 下标越界（选牌期手牌区为空、抽牌预览隐藏尾部等）安全跳过。
func set_card_playable(index: int, on: bool) -> void:
	if index < 0 or index >= _nodes.size():
		return
	var w := _nodes[index] as CardWidget
	if w != null and is_instance_valid(w):
		w.set_playable(on)


## 手牌第 index 张「正在选目标」的黄光（C3 第二批）：由 GameFlow 在进入 / 退出目标选择时写入。
func set_card_targeting(index: int, on: bool) -> void:
	if index < 0 or index >= _nodes.size():
		return
	var w := _nodes[index] as CardWidget
	if w != null and is_instance_valid(w):
		w.set_targeting(on)


## 取第 index 张手牌的控件（没有 = null）。给 GameFlow 的摆放态/悬停预览收尾用。
func card_widget_at(index: int) -> CardWidget:
	if index < 0 or index >= _nodes.size():
		return null
	var w := _nodes[index] as CardWidget
	return w if w != null and is_instance_valid(w) else null


## 摆放态把原槽位的手牌压暗（幽灵卡拿在手上；原槽位留底）。on=false 恢复。
func set_card_dimmed(index: int, on: bool) -> void:
	if index < 0 or index >= _nodes.size():
		return
	var w := _nodes[index] as CardWidget
	if w != null and is_instance_valid(w):
		w.modulate.a = 0.25 if on else 1.0


## 选中（选目标 / 摆放）期间：全部手牌的悬停预览静默（并立刻收掉现有预览）。
## on=false 恢复 —— 鼠标重新移入即可预览。
func set_hover_preview_suppressed(on: bool) -> void:
	if on == _hover_preview_suppressed:
		return
	_hover_preview_suppressed = on
	for n in _nodes:
		var w := n as CardWidget
		if w != null and is_instance_valid(w):
			w.set_hover_preview_suppressed(on)


func is_hover_preview_suppressed() -> bool:
	return _hover_preview_suppressed


## 手牌重建后把「选中期间预览静默」补给新控件（_reconcile / adopt_cards 末尾调）。
func _apply_hover_suppression_to_new() -> void:
	if not _hover_preview_suppressed:
		return
	for n in _nodes:
		var w := n as CardWidget
		if w != null and is_instance_valid(w):
			w.set_hover_preview_suppressed(true)


# ---------- 槽位查询（带动画/选牌期拿目标位置用；全局坐标）----------

func _is_fan(total: int) -> bool:
	return total >= FAN_MIN_COUNT


## 扇形里第 index 张相对中线的偏角（弧度）；圆心在下方，左右向外倾。
func _fan_angle(index: int, total: int) -> float:
	var mid := float(total - 1) * 0.5
	return (float(index) - mid) * compact_step_px / fan_radius_px


## 扇形基线 y：往上抬到「最下角」刚好留在 Hand 矩形里（不越出屏幕底边）。
func _fan_base_y(total: int) -> float:
	var worst := 0.0
	for i in total:
		var th := _fan_angle(i, total)
		var drop: float = fan_radius_px * (1.0 - cos(th)) + absf(sin(th)) * CARD_W * 0.5
		worst = maxf(worst, drop)
	return size.y - 1.0 - CARD_H * 0.5 - worst


func slot_center_local(index: int, total: int) -> Vector2:
	var cx := size.x * 0.5
	if not _is_fan(total):
		# 标准 row：全量显示、相邻中心距 = CARD_W + row_gap_px、无旋转（可见缝见 row_gap_px 注释）
		var step := CARD_W + row_gap_px
		var total_w := CARD_W + step * float(maxi(total - 1, 0))
		var x0 := cx - total_w * 0.5
		return Vector2(x0 + step * index + CARD_W * 0.5, size.y * 0.5)
	# 扇形紧凑：大半径圆弧（两端略低），相邻中心距 compact_step_px（叠压）
	var base_y := _fan_base_y(total)
	var th := _fan_angle(index, total)
	return Vector2(cx + fan_radius_px * sin(th), base_y + fan_radius_px * (1.0 - cos(th)))


func slot_center_global(index: int, total: int) -> Vector2:
	return global_position + slot_center_local(index, total)


func _layout_pos(index: int, total: int) -> Vector2:
	return slot_center_local(index, total) - Vector2(CARD_W, CARD_H) * 0.5


func _slot_rotation(index: int, total: int) -> float:
	if not _is_fan(total):
		return 0.0
	return _fan_angle(index, total)


func back_center_local(index: int, total: int) -> Vector2:
	var total_w := BACK_W + BACK_STEP * float(maxi(total - 1, 0))
	var x0 := (size.x - total_w) * 0.5
	var y := (size.y - BACK_H) * 0.5
	return Vector2(x0 + BACK_STEP * index + BACK_W * 0.5, y + BACK_H * 0.5)


func back_center_global(index: int, total: int) -> Vector2:
	return global_position + back_center_local(index, total)


# ---------- 内部 ----------

func _reconcile(cards: Array, interactive: bool) -> void:
	var old_cards := _shown_cards
	var old_nodes: Array = _nodes.duplicate()
	var kept: Array = []
	kept.resize(old_nodes.size())
	kept.fill(false)
	var new_nodes: Array = []
	var k := 0
	for j in cards.size():
		var found := -1
		for t in range(k, old_nodes.size()):
			# 被拖走的控件（_survive_detach）不参与匹配：否则手牌里有同名卡（同一 CardDef 引用）时
			# 它会被误当成「留下的那张」，随后被 GameFlow 挪到棋盘，手牌区留下一个空壳引用。
			if (old_nodes[t] as Object).has_meta(&"_survive_detach"):
				continue
			if old_cards[t] == cards[j]:
				found = t
				break
		if found >= 0:
			kept[found] = true
			new_nodes.append(old_nodes[found])
			k = found + 1
		else:
			new_nodes.append(null)
	for t in old_nodes.size():
		if not kept[t]:
			_free_node(old_nodes[t])

	var total := cards.size()
	var reconnect := interactive != _shown_interactive
	for j in total:
		var w := new_nodes[j] as CardWidget
		var is_new := false
		if w == null or not is_instance_valid(w):
			w = CARD_WIDGET_SCENE.instantiate()
			add_child(w)
			w.size = Vector2(CARD_W, CARD_H)
			is_new = true
			new_nodes[j] = w
		if is_new or reconnect:
			_connect_widget(w, interactive)
		w.setup(cards[j], j)
		var target_pos := _layout_pos(j, total)
		var target_rot := _slot_rotation(j, total)
		w.visible = true
		if is_new:
			w.position = target_pos
			w.rotation = 0.0 if animate_layout else target_rot
			if animate_layout and absf(target_rot) > 0.0001:
				_kill_reflow(w)
				var tw := w.create_tween().set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
				tw.tween_property(w, "rotation", target_rot, REFLOW_SEC)
				w.set_meta(&"_reflow_tween", tw)
		elif not animate_layout:
			w.position = target_pos
			w.rotation = target_rot
		else:
			_kill_reflow(w)
			var tw := w.create_tween().set_parallel(true)
			tw.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
			tw.tween_property(w, "position", target_pos, REFLOW_SEC)
			tw.tween_property(w, "rotation", target_rot, REFLOW_SEC)
			w.set_meta(&"_reflow_tween", tw)
	_nodes.clear()
	for j in total:
		var node := new_nodes[j] as Node
		_nodes.append(node)
		# 子节点顺序 = 手牌顺序 → 右边的卡（下标大）后绘制、压住左边老卡（含下半部分）
		move_child(node, j)
	_shown_cards = cards.duplicate()
	_shown_interactive = interactive
	_shown_backs_count = -1
	_apply_hover_suppression_to_new()


## 隐藏/显示末尾 k 个控件（不改布局、不重建）。
func _set_hidden_tail(k: int) -> void:
	var total := _nodes.size()
	for i in total:
		var n := _nodes[i] as CanvasItem
		if n != null:
			n.visible = i < total - k


func _connect_widget(w: CardWidget, interactive: bool) -> void:
	# 先摘掉自己（HandView）之前连的回调，避免重复连接；CardWidget 自己的 hover 回调保留
	for sig in [w.pressed, w.button_down, w.mouse_entered, w.mouse_exited]:
		for conn in sig.get_connections():
			if conn["callable"].get_object() == self:
				sig.disconnect(conn["callable"])
	if not interactive:
		return
	w.pressed.connect(_on_widget_pressed.bind(w))
	w.button_down.connect(_on_widget_button_down.bind(w))
	w.mouse_entered.connect(_on_widget_hover.bind(w, true))
	w.mouse_exited.connect(_on_widget_hover.bind(w, false))


func _kill_reflow(w: Node) -> void:
	if w.has_meta(&"_reflow_tween"):
		var tw = w.get_meta(&"_reflow_tween")
		if tw != null and tw is Tween and (tw as Tween).is_valid():
			(tw as Tween).kill()
		w.remove_meta(&"_reflow_tween")


func _free_node(n: Node) -> void:
	if n != null and is_instance_valid(n):
		if n.has_meta(&"_survive_detach"):
			n.remove_meta(&"_survive_detach") # 被拖入棋盘的卡：由 GameFlow 接管，不释放
			return
		_kill_reflow(n)
		if n.get_parent() == self:
			remove_child(n)
		n.queue_free()


func _clear_nodes() -> void:
	for n in _nodes:
		_free_node(n)
	_nodes.clear()


func _build_backs(count: int) -> void:
	if count <= 0:
		return
	var y := (size.y - BACK_H) * 0.5
	for i in count:
		var tr := TextureRect.new()
		tr.texture = CARD_BACK_TEX
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_SCALE
		var c := back_center_local(i, count)
		tr.position = Vector2(c.x - BACK_W * 0.5, y)
		tr.size = Vector2(BACK_W, BACK_H)
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(tr)
		_nodes.append(tr)


func _on_widget_pressed(w: CardWidget) -> void:
	if _swallow_next_click:
		_swallow_next_click = false
		return # 本次按下已被 GameFlow 接管（进入目标选择）→ 不算点击
	if _drag_widget == w:
		return # 拖拽松手同帧可能触发原生 pressed：忽略，交给拖拽落点处理
	var idx := _nodes.find(w)
	if idx >= 0:
		card_clicked.emit(idx)


func _on_widget_button_down(w: CardWidget) -> void:
	if w == null or not w.drag_by_mouse_enabled:
		return
	_press_cancelled = false
	_swallow_next_click = false
	var idx := _nodes.find(w)
	if idx >= 0:
		card_pressed.emit(idx) # GameFlow 可在按下瞬间接管（指向型卡 → 目标选择）
	if _press_cancelled:
		_press_cancelled = false
		return
	_press_widget = w
	_press_pos = get_global_mouse_position()
	_drag_widget = null
	_drag_offset = Vector2.ZERO
	set_process(true)


## GameFlow 接管本次按下（指向型卡：按下即进入目标选择）：
## 清掉按压 / 拖拽判定，并吞掉松手时那一次 Button.pressed（不触发 card_clicked）。
func cancel_press() -> void:
	_press_cancelled = true
	_press_widget = null
	_drag_widget = null
	set_process(false)
	_swallow_next_click = true


func _on_widget_hover(w: CardWidget, on: bool) -> void:
	var idx := _nodes.find(w)
	if idx >= 0:
		card_hovered.emit(idx, on)
