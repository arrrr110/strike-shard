extends CanvasLayer

## Debug-lite 面板（F1 开关）。只做当前开发需要的调试，不是正式 UI。
##
## 由 `hp_overlay.gd` 在 debug 构建、非 headless 时创建；不放 main.tscn，
## 避免把调试节点焊进场景。headless 探针不会实例化它。
##
## 能做的事：
##   · 查看阶段 / 归属方血量 / 待结算 / ZOC 目标与覆盖数
##   · 改选中棋子的 HP / atk / zoc_radius / role_type
##   · 给归属方加待结算伤害、强制阶段、重置
##   · 切换「显示覆盖数」与「碰撞暂停」A/B
##
## 不碰正常玩法路径：所有写操作都走 GameFlow 的 debug_* 接口或棋子导出属性。

const PIECES_GROUP := &"pieces"
## 与 player.gd 的 RoleType 同序：NONE / PROTECTOR / FIGHTER / CASTER
const ROLE_IDS := [1, 2, 3, 0]
const ROLE_NAMES := ["护卫", "斗士", "施法者", "无属性"]
const PHASE_NAMES := ["TURN_START", "PLAYER_TURN", "MOTION", "TURN_END", "ENEMY_TURN"]

var _flow: Node = null
var _overlay: Node = null

var _panel: PanelContainer = null
var _status: Label = null
var _piece_picker: OptionButton = null
var _hp_spin: SpinBox = null
var _atk_spin: SpinBox = null
var _zoc_spin: SpinBox = null
var _role_picker: OptionButton = null
var _pending_label: Label = null
var _collision_toggle: CheckButton = null
var _cover_toggle: CheckButton = null

var _pieces: Array[RigidBody2D] = []
var _selected: RigidBody2D = null
var _syncing := false


func _ready() -> void:
	layer = 20
	_flow = get_tree().get_first_node_in_group(&"game_flow")
	_overlay = get_parent()
	if _flow == null or not is_instance_valid(_flow):
		queue_free()
		return
	_build_ui()
	_refresh_piece_list()
	_panel.visible = false
	set_process(true)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo \
			and event.keycode == KEY_F1:
		_panel.visible = not _panel.visible
		if _panel.visible:
			_refresh_piece_list()
		get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if _panel == null or not _panel.visible:
		return
	_refresh_status()
	_sync_piece_controls(false)


# ---------- UI 构建 ----------

func _build_ui() -> void:
	_panel = PanelContainer.new()
	_panel.position = Vector2(8, 58)
	_panel.custom_minimum_size = Vector2(310, 0)
	add_child(_panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override(&"margin_left", 8)
	margin.add_theme_constant_override(&"margin_top", 6)
	margin.add_theme_constant_override(&"margin_right", 8)
	margin.add_theme_constant_override(&"margin_bottom", 6)
	_panel.add_child(margin)

	var v := VBoxContainer.new()
	v.add_theme_constant_override(&"separation", 4)
	margin.add_child(v)

	var title := Label.new()
	title.text = "DEBUG-LITE  (F1)"
	title.add_theme_font_size_override(&"font_size", 14)
	v.add_child(title)

	_status = Label.new()
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(294, 0)
	v.add_child(_status)

	v.add_child(HSeparator.new())
	v.add_child(_label("调试对象"))
	_piece_picker = OptionButton.new()
	_piece_picker.item_selected.connect(_on_piece_selected)
	v.add_child(_piece_picker)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override(&"h_separation", 8)
	grid.add_theme_constant_override(&"v_separation", 2)
	v.add_child(grid)

	grid.add_child(_label("HP"))
	_hp_spin = SpinBox.new()
	_hp_spin.min_value = 0
	_hp_spin.max_value = 200
	_hp_spin.step = 1
	_hp_spin.value_changed.connect(_on_hp_changed)
	grid.add_child(_hp_spin)

	grid.add_child(_label("ATK"))
	_atk_spin = SpinBox.new()
	_atk_spin.min_value = 0
	_atk_spin.max_value = 200
	_atk_spin.step = 1
	_atk_spin.value_changed.connect(_on_atk_changed)
	grid.add_child(_atk_spin)

	grid.add_child(_label("ZOC 半径"))
	_zoc_spin = SpinBox.new()
	_zoc_spin.min_value = 0
	_zoc_spin.max_value = 200
	_zoc_spin.step = 5
	_zoc_spin.value_changed.connect(_on_zoc_changed)
	grid.add_child(_zoc_spin)

	grid.add_child(_label("角色类型"))
	_role_picker = OptionButton.new()
	for i in ROLE_IDS.size():
		_role_picker.add_item(ROLE_NAMES[i], ROLE_IDS[i])
	_role_picker.item_selected.connect(_on_role_selected)
	grid.add_child(_role_picker)

	var piece_buttons := HBoxContainer.new()
	piece_buttons.add_child(_button("0 血", _on_zero_pressed))
	piece_buttons.add_child(_button("回满", _on_heal_pressed))
	piece_buttons.add_child(_button("伤害 10", _on_damage_pressed))
	v.add_child(piece_buttons)

	v.add_child(HSeparator.new())
	_pending_label = _label("待结算：—")
	v.add_child(_pending_label)
	var pending_buttons := HBoxContainer.new()
	pending_buttons.add_child(_button("我 +10", _on_pending_mine))
	pending_buttons.add_child(_button("敌 +10", _on_pending_enemy))
	pending_buttons.add_child(_button("清空", _on_pending_clear))
	v.add_child(pending_buttons)

	v.add_child(HSeparator.new())
	_collision_toggle = CheckButton.new()
	_collision_toggle.text = "碰撞暂停（旧路径）"
	_collision_toggle.button_pressed = bool(_flow.collision_pause_enabled)
	_collision_toggle.toggled.connect(_on_collision_toggled)
	v.add_child(_collision_toggle)

	_cover_toggle = CheckButton.new()
	_cover_toggle.text = "显示 ZOC 覆盖数"
	_cover_toggle.button_pressed = bool(_overlay.show_coverer_counts) if _overlay != null else false
	_cover_toggle.toggled.connect(_on_cover_toggled)
	v.add_child(_cover_toggle)

	var global_buttons := HBoxContainer.new()
	global_buttons.add_child(_button("跳 PLAYER_TURN", _on_force_player_turn))
	global_buttons.add_child(_button("重置", _on_reset))
	v.add_child(global_buttons)

	var hint := Label.new()
	hint.text = "F1 关闭｜修改是临时的，重置会回到开局快照"
	hint.add_theme_font_size_override(&"font_size", 11)
	v.add_child(hint)


func _label(text: String) -> Label:
	var l := Label.new()
	l.text = text
	return l


func _button(text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	return b


# ---------- 棋子选择 / 同步 ----------

func _refresh_piece_list() -> void:
	_pieces.clear()
	_piece_picker.clear()
	for node in get_tree().get_nodes_in_group(PIECES_GROUP):
		var p := node as RigidBody2D
		if p == null or not is_instance_valid(p):
			continue
		_pieces.append(p)
		var side := "我" if p.owner_id == 0 else "敌"
		_piece_picker.add_item("%s  [%s]" % [p.name, side])

	var keep: RigidBody2D = null
	if _selected != null and is_instance_valid(_selected) and _pieces.has(_selected):
		keep = _selected
	elif _pieces.size() > 0:
		keep = _pieces[0]
	if keep != null:
		var idx := _pieces.find(keep)
		_piece_picker.select(idx)
		_select_piece(keep)
	else:
		_selected = null


func _on_piece_selected(index: int) -> void:
	if index < 0 or index >= _pieces.size():
		return
	_select_piece(_pieces[index])


func _select_piece(p: RigidBody2D) -> void:
	_selected = p
	_sync_piece_controls(true)


func _sync_piece_controls(force: bool) -> void:
	if _selected == null or not is_instance_valid(_selected):
		return
	if not force and (_hp_spin.has_focus() or _atk_spin.has_focus() or _zoc_spin.has_focus()):
		return
	_syncing = true
	_hp_spin.max_value = maxi(_selected.max_hp, 1)
	_hp_spin.set_value_no_signal(float(_selected.hp))
	_atk_spin.set_value_no_signal(float(_selected.atk))
	_zoc_spin.max_value = 200.0
	_zoc_spin.set_value_no_signal(_selected.zoc_radius)
	var role_idx := ROLE_IDS.find(int(_selected.role_type))
	if role_idx >= 0:
		_role_picker.select(role_idx)
	_syncing = false


func _refresh_status() -> void:
	var phase_idx: int = int(_flow.phase)
	var phase_name: String = PHASE_NAMES[phase_idx] if phase_idx >= 0 and phase_idx < PHASE_NAMES.size() else str(phase_idx)
	var actor: Node2D = _flow.actor_piece()
	var target: RigidBody2D = _flow.zoc_target()
	var coverers: Array = _flow.zoc_coverers()
	var sel_name := "—"
	if _selected != null and is_instance_valid(_selected):
		sel_name = String(_selected.name)

	var lines := PackedStringArray()
	lines.append("阶段 %s" % phase_name)
	lines.append("归属方：我 HP %d / 99  待结算 %d" % [
		int(_flow.owner_hp[0]), int(_flow.owner_pending_damage[0])])
	lines.append("归属方：敌 HP %d / 99  待结算 %d" % [
		int(_flow.owner_hp[1]), int(_flow.owner_pending_damage[1])])
	lines.append("行动棋子 %s ｜ 调试对象 %s" % [
		String(actor.name) if actor != null else "—", sel_name])
	lines.append("ZOC 目标 %s ｜ 覆盖 %d" % [
		String(target.name) if target != null else "—", coverers.size()])
	if _flow.match_over:
		lines.append("对局结束：%s" % ("平局" if int(_flow.winner) == -1 else "%s胜" % ("我方" if int(_flow.winner) == 0 else "敌方")))
	_status.text = "\n".join(lines)

	var p0 := int(_flow.owner_pending_damage[0])
	var p1 := int(_flow.owner_pending_damage[1])
	_pending_label.text = "待结算：我 %d ｜ 敌 %d" % [p0, p1]


# ---------- 写操作 ----------

func _on_hp_changed(value: float) -> void:
	if _syncing or _selected == null or not is_instance_valid(_selected):
		return
	_selected.hp = int(value)


func _on_atk_changed(value: float) -> void:
	if _syncing or _selected == null or not is_instance_valid(_selected):
		return
	_selected.atk = int(value)


func _on_zoc_changed(value: float) -> void:
	if _syncing or _selected == null or not is_instance_valid(_selected):
		return
	_selected.zoc_radius = value


func _on_role_selected(index: int) -> void:
	if _syncing or _selected == null or not is_instance_valid(_selected):
		return
	var role_id := int(_role_picker.get_item_id(index))
	_selected.role_type = role_id


func _on_zero_pressed() -> void:
	if _selected == null or not is_instance_valid(_selected):
		return
	_selected.hp = 0
	_sync_piece_controls(true)


func _on_heal_pressed() -> void:
	if _selected == null or not is_instance_valid(_selected):
		return
	_selected.hp = _selected.max_hp
	_sync_piece_controls(true)


func _on_damage_pressed() -> void:
	if _selected == null or not is_instance_valid(_selected):
		return
	_flow.debug_apply_damage_to(_selected, 10)
	_sync_piece_controls(true)


func _on_pending_mine() -> void:
	_flow.add_owner_pending_damage(0, 10)


func _on_pending_enemy() -> void:
	_flow.add_owner_pending_damage(1, 10)


func _on_pending_clear() -> void:
	_flow.debug_set_owner_pending_damage(0, 0)
	_flow.debug_set_owner_pending_damage(1, 0)


func _on_collision_toggled(on: bool) -> void:
	_flow.collision_pause_enabled = on


func _on_cover_toggled(on: bool) -> void:
	if _overlay != null and is_instance_valid(_overlay):
		_overlay.show_coverer_counts = on


func _on_force_player_turn() -> void:
	_flow.debug_force_phase(1) # GameFlow.Phase.PLAYER_TURN
	_sync_piece_controls(true)


func _on_reset() -> void:
	_flow.reset_match()
	_refresh_piece_list()
