class_name PieceVisual
extends Node

## 棋子表现组件（薄）：**全部视觉状态的唯一写入者**（见 design/20-character/DESIGN.md §11）。
## 由 player.gd 在 _ready 里创建并挂成子节点 —— player.tscn / mob.tscn 共用，不用改场景结构。
##
## 当前负责：
##   · 贴图变换合成：基座 + 抵消刚体自转 + tilt + 悬停上浮（hover）；
##   · 辉光 uniform：语义色（绿=可选择 / 黄=选中 / 红=敌方目标）+ aura_width；
##   · 显示层级：y 越大越靠下 → z_index 越大越靠前（棋子之间 y-sort，避免堆叠错乱）。
## 闪白 / 0 血蒙版 / 一次性特效以后也收在这里；**别处不要直接写 sprite 的 transform 或 aura**。

enum Glow { NONE, SELECTABLE, SELECTED, TARGET }

var _piece: Node2D
var _sprite: AnimatedSprite2D
var _base: Node2D
var _aura: ShaderMaterial

var _sprite_base_rotation := 0.0
var _sprite_base_position := Vector2.ZERO
var _base_origin_rotation := 0.0
var _base_origin_position := Vector2.ZERO

## 是否被鼠标悬停（TurnController 裁决）。true 时贴图向上升起 hover_lift_px。
var hovered := false
## 当前上浮像素（0 = 没升起）。指数逼近目标值，升起/复原都有过渡。
var hover_lift := 0.0
var _glow: int = Glow.NONE


func setup(piece: Node2D) -> void:
	_piece = piece
	_sprite = piece.get("sprite") as AnimatedSprite2D
	_base = piece.get("base_sprite") as Node2D
	_aura = piece.get("aura_material") as ShaderMaterial
	capture_base_transform()
	if _base != null:
		_base_origin_rotation = _base.rotation
		_base_origin_position = _base.position
	_apply_glow()


## apply_character_def 改了贴图基座（visual_offset / rotation）之后调用：重新采样基座。
func capture_base_transform() -> void:
	if _sprite == null:
		return
	_sprite_base_rotation = _sprite.rotation
	_sprite_base_position = _sprite.position


func set_glow(glow: int) -> void:
	if glow == _glow:
		return
	_glow = glow
	_apply_glow()


func get_glow() -> int:
	return _glow


func set_hovered(on: bool) -> void:
	hovered = on


## 每帧：合成贴图/底座变换并更新 y 层级。**只有这里写 sprite / base 的 transform。**
func tick(delta: float, tilt_rad: float) -> void:
	if _piece == null:
		return
	var body_rot: float = _piece.rotation
	if _sprite != null:
		var target_lift: float = float(_piece.get("hover_lift_px")) if hovered else 0.0
		var stiffness: float = float(_piece.get("hover_stiffness"))
		hover_lift = lerpf(hover_lift, target_lift, 1.0 - exp(-stiffness * delta))
		if not hovered and hover_lift < 0.01:
			hover_lift = 0.0 # 归零，免得留一丝尾巴
		_sprite.rotation = _sprite_base_rotation - body_rot + tilt_rad
		# 位置偏移要抵消父节点旋转，否则贴图会绕着球心画圈；上浮是纯视觉，不碰物理。
		# ⚠️ 上浮**必须先加在基座位置上、再一起 rotated(-body_rot)**。若加在抵消之后，
		# 它会留在刚体局部坐标里 —— 碰撞后刚体带着残余自转时，「向上浮」被带歪成斜向
		#（2026-12-18 用户实测：经过一轮碰撞后悬停不再上浮、变成右下移动）。
		_sprite.position = (_sprite_base_position + Vector2(0.0, -hover_lift)).rotated(-body_rot)
	if _base != null:
		# 底座不跟刚体自转（也不做不倒翁 tilt）：只抵消旋转，保持世界朝向恒定。
		_base.rotation = _base_origin_rotation - body_rot
		_base.position = _base_origin_position.rotated(-body_rot)
	# 第四象限：y 越大越靠下 → 画得越靠前。乘 4 让 0.25px 内的贴近棋子也有确定先后。
	# 整棵子树共享这个层级（子节点 z_as_relative 默认 true），所以底座/数字跟着一起排。
	_piece.z_index = int(round(_piece.global_position.y * 4.0))


## 复位：清掉辉光与悬停（transform 由下一次 tick 重算）。
func reset() -> void:
	hovered = false
	hover_lift = 0.0
	_glow = Glow.NONE
	_apply_glow()


func _apply_glow() -> void:
	if _aura == null:
		return
	var color := Color(1.0, 1.0, 1.0, 1.0)
	var width := 0.0
	match _glow:
		Glow.SELECTABLE:
			color = _piece.get("glow_color_selectable")
			width = float(_piece.get("aura_width_glow"))
		Glow.SELECTED:
			color = _piece.get("glow_color_selected")
			width = float(_piece.get("aura_width_selected"))
		Glow.TARGET:
			color = _piece.get("glow_color_target")
			width = float(_piece.get("aura_width_glow"))
	_aura.set_shader_parameter(&"aura_color", color)
	_aura.set_shader_parameter(&"aura_width", width)
