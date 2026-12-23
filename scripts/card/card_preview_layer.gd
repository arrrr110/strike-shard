class_name CardPreviewLayer
extends Control

## 卡牌动效临时层（C4 2026-12-23）：屏幕正中抽牌预览 / 烧毁 / 敌方牌背飞入的临时节点宿主。
## 挂在 `UI/CardPreviewLayer`（全屏、mouse_filter IGNORE、z_index 90 高于 HUD/手牌）。
## 只管“一次性预览节点”；手牌区本身仍由 HandView 管理。

const CARD_WIDGET_SCENE := preload("res://sences/card_widget.tscn")
const CARD_BACK_TEX := preload("res://data/assets/ui/card_back_cover.png")
const BURN_SHADER := preload("res://shaders/card_burn.gdshader")
const BURN_NOISE := preload("res://data/assets/ui/dissolve_noise.png")
const BACK_W := 52.0
const BACK_H := 72.0

const CENTER := Vector2(640.0, 360.0)


## 在 center 放一张预览规格的卡（不可交互）。
func spawn_preview(card: CardDef, center: Vector2 = CENTER,
		scale_mul: float = CardWidget.PREVIEW_SCALE) -> CardWidget:
	var w: CardWidget = CARD_WIDGET_SCENE.instantiate()
	w.hover_preview_enabled = false
	w.drag_by_mouse_enabled = false
	add_child(w)
	w.size = Vector2(CardWidget.CARD_W, CardWidget.CARD_H)
	w.pivot_offset = Vector2(CardWidget.CARD_W, CardWidget.CARD_H) * 0.5
	w.position = center - Vector2(CardWidget.CARD_W, CardWidget.CARD_H) * 0.5
	w.scale = Vector2(scale_mul, scale_mul)
	w.mouse_filter = Control.MOUSE_FILTER_IGNORE
	w.focus_mode = Control.FOCUS_NONE
	w.setup(card, -1)
	return w


## 放一张临时牌背（敌方抽牌飞入用），中心在 center。
func spawn_back(center: Vector2) -> TextureRect:
	var tr := TextureRect.new()
	tr.texture = CARD_BACK_TEX
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_SCALE
	tr.size = Vector2(BACK_W, BACK_H)
	tr.position = center - Vector2(BACK_W, BACK_H) * 0.5
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tr)
	return tr


## 翻转入场：卡背 → 卡面（飞入/预览出现时用）。
func flip_in(w: CardWidget, sec: float = 0.3) -> void:
	if w == null or not is_instance_valid(w):
		return
	w.set_flip_angle(180.0)
	var tw := create_tween().set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
	tw.tween_method(w.set_flip_angle, 180.0, 0.0, sec)
	tw.finished.connect(w.clear_flip)


## 把节点从当前位置/缩放 Tween 到目标（center 为中心点目标，全局/画布坐标）。
func move_to(node: Control, center: Vector2, scale_to: float, sec: float,
		ease_type: int = Tween.EASE_OUT, trans: int = Tween.TRANS_CUBIC) -> Tween:
	var size: Vector2 = node.size
	var tw := create_tween().set_parallel(true).set_ease(ease_type).set_trans(trans)
	tw.tween_property(node, "position", center - size * 0.5, sec)
	tw.tween_property(node, "scale", Vector2(scale_to, scale_to), sec)
	return tw


## 烧毁一张预览卡（噪声阈值 + 燃烧边缘；不需要等待，调用方自己按 sec 计时）。
func burn_card(w: CardWidget, sec: float = 0.55) -> void:
	if w == null or not is_instance_valid(w):
		return
	var mat := ShaderMaterial.new()
	mat.shader = BURN_SHADER
	mat.set_shader_parameter(&"dissolve_texture", BURN_NOISE)
	mat.set_shader_parameter(&"burn_color", Color(1.0, 0.42, 0.08, 1.0))
	mat.set_shader_parameter(&"dissolve_value", 1.0)
	w.swap_art_material(mat)
	var tw := create_tween()
	tw.tween_method(func(v: float) -> void: mat.set_shader_parameter(&"dissolve_value", v),
			1.0, 0.0, sec)
	for nm in ["Cost", "Name", "Desc"]:
		var lbl := w.get_node_or_null(nm) as CanvasItem
		if lbl != null:
			var t2 := create_tween()
			t2.tween_property(lbl, "modulate:a", 0.0, sec * 0.5)


func clear() -> void:
	for c in get_children():
		c.queue_free()
