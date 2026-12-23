class_name MulliganLayer
extends Control

## 选牌期（换牌）层（C4 2026-12-23）。
## 挂在 `UI/MulliganLayer`（全屏、z_index 100、默认隐藏）：半黑遮罩 + 屏幕正中 4 个预览位
## + 金币/文案 + 「确定」按钮。
##   · 我方先手（first_owner == 0 表示我方先手）：3 张卡 + 4 号位金币 + 「你获得了先手」
##   · 我方后手（first_owner == 1）：4 张卡 + 「你是后手」
## 点卡 → 红 X 盖住卡面 + 红底白字「换牌」（再点取消）；确定 → 换牌卡原路返回 → 补新卡飞入
## → （换过牌时）等 0.5s → 全部收缩移动到卡牌区（目标槽位由 GameFlow 传入）。

signal confirm_requested(marked: Array)
signal confirm_anim_finished

const CARD_WIDGET_SCENE := preload("res://sences/card_widget.tscn")
const COIN_TEX := preload("res://data/assets/icons/icon_attack_coin.png")

const CARD_W := CardWidget.CARD_W
const CARD_H := CardWidget.CARD_H
const PREVIEW_SCALE := CardWidget.PREVIEW_SCALE
const SLOT_XS := [280.0, 520.0, 760.0, 1000.0]
const SLOT_Y := 320.0
## 屏幕右侧偏下（画外）的飞入/飞回起点
const FLY_IN_FROM := Vector2(1340.0, 560.0)
const FLY_SEC := 0.45
const STAGGER_SEC := 0.09
const BACK_SEC := 0.35
const WAIT_AFTER_REPLACE_SEC := 0.5
const SHRINK_SEC := 0.45

var _first_owner := 0
var _widgets: Array = [null, null, null, null]
var _marks: Array = [null, null, null, null]
var _marked := {}
var _busy := false
var _entrance_done := false
var _anim_token := 0
var _cards_root: Control = null
var _confirm: Button = null


func _ready() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP


## 打开选牌期：按 first_owner 与手牌数组摆 4 个预览位并播飞入。
func open(first_owner: int, cards: Array) -> void:
	_clear_nodes()
	_first_owner = first_owner
	_marked.clear()
	_busy = false
	_entrance_done = false
	_anim_token += 1
	var token := _anim_token
	visible = true

	var backdrop := ColorRect.new()
	backdrop.color = Color(0.0, 0.0, 0.0, 0.6)
	backdrop.size = Vector2(1280.0, 720.0)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(backdrop)

	_cards_root = Control.new()
	_cards_root.size = Vector2(1280.0, 720.0)
	_cards_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_cards_root)

	for i in 4:
		if i < cards.size():
			var w := _make_card(cards[i], i)
			_widgets[i] = w
			_make_mark_overlay(i)
		else:
			# 4 号位：我方先手 → 金币装饰（纯装饰，占位）
			var coin := TextureRect.new()
			coin.texture = COIN_TEX
			coin.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			coin.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			coin.size = Vector2(104.0, 104.0)
			coin.position = Vector2(SLOT_XS[i] - 52.0, SLOT_Y - 52.0)
			coin.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_cards_root.add_child(coin)

	var info := Label.new()
	info.text = "你获得了先手" if first_owner == 0 else "你是后手"
	info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info.position = Vector2(SLOT_XS[3] - 110.0, SLOT_Y + CARD_H * PREVIEW_SCALE * 0.5 + 40.0)
	info.size = Vector2(220.0, 28.0)
	info.add_theme_font_size_override(&"font_size", 18)
	info.add_theme_color_override(&"font_color", Color(1.0, 0.92, 0.7, 1.0))
	info.add_theme_color_override(&"font_outline_color", Color(0.08, 0.05, 0.03, 1.0))
	info.add_theme_constant_override(&"outline_size", 6)
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cards_root.add_child(info)

	_confirm = Button.new()
	_confirm.text = "确定"
	_confirm.size = Vector2(160.0, 48.0)
	_confirm.position = Vector2(640.0 - 80.0, 560.0 - 24.0)
	_confirm.disabled = true
	_confirm.pressed.connect(_on_confirm_pressed)
	add_child(_confirm)

	_play_entrance(cards.size(), token)


func _make_card(card: CardDef, slot: int) -> CardWidget:
	var w: CardWidget = CARD_WIDGET_SCENE.instantiate()
	w.hover_preview_enabled = false
	w.drag_by_mouse_enabled = false
	_cards_root.add_child(w)
	w.size = Vector2(CARD_W, CARD_H)
	w.pivot_offset = Vector2(CARD_W, CARD_H) * 0.5
	w.position = FLY_IN_FROM - Vector2(CARD_W, CARD_H) * 0.5
	w.scale = Vector2(PREVIEW_SCALE, PREVIEW_SCALE)
	w.setup(card, slot)
	w.pressed.connect(_on_card_pressed.bind(slot))
	return w


func _slot_center(i: int) -> Vector2:
	return Vector2(SLOT_XS[i], SLOT_Y)


func _make_mark_overlay(i: int) -> void:
	var c := _slot_center(i)
	var x_lbl := Label.new()
	x_lbl.text = "X"
	x_lbl.add_theme_font_size_override(&"font_size", 200)
	x_lbl.add_theme_color_override(&"font_color", Color(0.88, 0.1, 0.08, 0.96))
	x_lbl.add_theme_color_override(&"font_outline_color", Color(0.15, 0.02, 0.02, 0.95))
	x_lbl.add_theme_constant_override(&"outline_size", 10)
	x_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	x_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var half := Vector2(CARD_W, CARD_H) * PREVIEW_SCALE * 0.5
	x_lbl.position = c - half
	x_lbl.size = half * 2.0
	x_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	x_lbl.z_index = 30
	x_lbl.visible = false
	_cards_root.add_child(x_lbl)

	var badge := Control.new()
	badge.position = Vector2(c.x - 45.0, c.y + half.y + 8.0)
	badge.size = Vector2(90.0, 28.0)
	badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.z_index = 30
	badge.visible = false
	var bg := ColorRect.new()
	bg.color = Color(0.72, 0.12, 0.1, 1.0)
	bg.size = Vector2(90.0, 28.0)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_child(bg)
	var lbl := Label.new()
	lbl.text = "换牌"
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.size = Vector2(90.0, 28.0)
	lbl.add_theme_font_size_override(&"font_size", 16)
	lbl.add_theme_color_override(&"font_color", Color.WHITE)
	lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge.add_child(lbl)
	_cards_root.add_child(badge)
	_marks[i] = {"x": x_lbl, "badge": badge}


func _play_entrance(count: int, token: int) -> void:
	var last_tw: Tween = null
	for i in count:
		if token != _anim_token:
			return
		var w := _widgets[i] as CardWidget
		if w == null:
			continue
		# 从画外飞入 + 轻微扭转 + 卡背翻到卡面
		w.set_flip_angle(180.0)
		w.rotation = deg_to_rad(14.0)
		var tw := _cards_root.create_tween().set_parallel(true)
		tw.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		tw.tween_property(w, "position",
				_slot_center(i) - Vector2(CARD_W, CARD_H) * 0.5, FLY_SEC)
		tw.tween_property(w, "rotation", 0.0, FLY_SEC)
		tw.tween_method(w.set_flip_angle, 180.0, 0.0, FLY_SEC)
		tw.finished.connect(w.clear_flip)
		last_tw = tw
		await get_tree().create_timer(STAGGER_SEC).timeout
	if token != _anim_token:
		return
	if last_tw != null:
		await last_tw.finished
	else:
		await get_tree().create_timer(FLY_SEC).timeout
	if token != _anim_token:
		return
	_entrance_done = true
	if _confirm != null and is_instance_valid(_confirm):
		_confirm.disabled = false


func _on_card_pressed(slot: int) -> void:
	if _busy or not _entrance_done:
		return
	if _widgets[slot] == null or _marks[slot] == null:
		return
	if _marked.has(slot):
		_marked.erase(slot)
	else:
		_marked[slot] = true
	_refresh_marks()


func _refresh_marks() -> void:
	for i in 4:
		var m = _marks[i]
		if m == null:
			continue
		var on: bool = _marked.has(i)
		(m["x"] as Label).visible = on
		(m["badge"] as Control).visible = on


func _sorted_marked() -> Array:
	var out: Array = []
	for k in _marked.keys():
		out.append(int(k))
	out.sort()
	return out


func _on_confirm_pressed() -> void:
	if _busy or not _entrance_done:
		return
	_busy = true
	if _confirm != null and is_instance_valid(_confirm):
		_confirm.disabled = true
	confirm_requested.emit(_sorted_marked())


## GameFlow 调：播「换牌返回 → 补牌 → 停 0.5s → 收缩移动到手牌区」。
## marked: 被换的槽位数组；replacements: [{index, card}]；target_centers: 每槽的目标中心（屏幕坐标）。
func play_confirm(marked: Array, replacements: Array, target_centers: Array) -> void:
	_busy = true
	_anim_token += 1
	var token := _anim_token
	for i in 4:
		var m = _marks[i]
		if m != null:
			(m["x"] as Label).visible = false
			(m["badge"] as Control).visible = false

	if not marked.is_empty():
		# 1) 被换的卡原路返回（右下起点）：卡面翻回卡背 + 轻微扭转
		var back_tw: Tween = null
		for idx in marked:
			var w := _widgets[int(idx)] as CardWidget
			if w != null and is_instance_valid(w):
				var tw := _cards_root.create_tween().set_parallel(true)
				tw.set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_CUBIC)
				tw.tween_property(w, "position",
						FLY_IN_FROM - Vector2(CARD_W, CARD_H) * 0.5, BACK_SEC)
				tw.tween_property(w, "rotation", deg_to_rad(-14.0), BACK_SEC)
				tw.tween_method(w.set_flip_angle, 0.0, 180.0, BACK_SEC)
				back_tw = tw
		if back_tw != null:
			await back_tw.finished
		else:
			await get_tree().create_timer(BACK_SEC + 0.05).timeout
		if token != _anim_token:
			return
		for idx in marked:
			var w2 := _widgets[int(idx)] as CardWidget
			if w2 != null and is_instance_valid(w2):
				w2.queue_free()
			_widgets[int(idx)] = null
		# 2) 补入同数量新卡，飞进原预览位
		var last_rep_tw: Tween = null
		for e in replacements:
			var slot: int = int(e["index"])
			var nw := _make_card(e["card"], slot)
			_make_mark_overlay_existing(slot, nw)
			_widgets[slot] = nw
			nw.set_flip_angle(180.0)
			nw.rotation = deg_to_rad(14.0)
			var tw2 := _cards_root.create_tween().set_parallel(true)
			tw2.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
			tw2.tween_property(nw, "position",
					_slot_center(slot) - Vector2(CARD_W, CARD_H) * 0.5, FLY_SEC)
			tw2.tween_property(nw, "rotation", 0.0, FLY_SEC)
			tw2.tween_method(nw.set_flip_angle, 180.0, 0.0, FLY_SEC)
			tw2.finished.connect(nw.clear_flip)
			last_rep_tw = tw2
			await get_tree().create_timer(STAGGER_SEC).timeout
			if token != _anim_token:
				return
		if last_rep_tw != null:
			await last_rep_tw.finished
		else:
			await get_tree().create_timer(FLY_SEC).timeout
		if token != _anim_token:
			return
		# 3) 换牌位动效完毕后 0.5s
		await get_tree().create_timer(WAIT_AFTER_REPLACE_SEC).timeout
		if token != _anim_token:
			return

	# 4) 全部收缩并移动到手牌区
	for i in 4:
		var w3 := _widgets[i] as CardWidget
		if w3 == null or not is_instance_valid(w3):
			continue
		var target: Vector2 = target_centers[i] if i < target_centers.size() else _slot_center(i)
		var tw3 := _cards_root.create_tween().set_parallel(true)
		tw3.set_ease(Tween.EASE_IN_OUT).set_trans(Tween.TRANS_CUBIC)
		tw3.tween_property(w3, "position", target - Vector2(CARD_W, CARD_H) * 0.5, SHRINK_SEC)
		tw3.tween_property(w3, "scale", Vector2.ONE, SHRINK_SEC)
	await get_tree().create_timer(SHRINK_SEC + 0.05).timeout
	if token != _anim_token:
		return
	confirm_anim_finished.emit()


## 补位的新卡也给它建一份（隐藏的）标记层，保持 _marks 完整（之后不再可标记，但结构一致）
func _make_mark_overlay_existing(slot: int, _w: CardWidget) -> void:
	if _marks[slot] == null:
		_make_mark_overlay(slot)


## 交出当前预览位的卡牌控件（选牌期动画结束后由手牌区接管，避免重建一次手牌）。
func take_widgets() -> Array:
	var out: Array = []
	for w in _widgets:
		if w != null and is_instance_valid(w):
			out.append(w)
	return out


func hide_layer() -> void:
	_anim_token += 1
	visible = false
	_busy = false
	_entrance_done = false
	_marked.clear()
	_clear_nodes()


func _clear_nodes() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_widgets = [null, null, null, null]
	_marks = [null, null, null, null]
	_cards_root = null
	_confirm = null
