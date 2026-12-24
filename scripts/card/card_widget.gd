class_name CardWidget
extends Button

## 手牌卡面控件（C2 占位美术；C4 2026-12-23 修订：尺寸 / 悬停预览 / 翻转）。
## 根是 Button（BaseButton）——`TurnController._input` 只跳过 BaseButton 上的点击，所以点卡牌不会穿透点到棋盘。
## 尺寸：手牌 = 贴图原生 1062×1471 的 0.1 倍（106×147）；预览 = 0.2 倍（212×294，PREVIEW_SCALE = 2.0）。
## 悬停：只放大到预览规格（C），**不做假 3D 扭转**；假 3D 翻转（卡背↔卡面）只在飞入/飞出时用
## （`set_flip_angle` / `clear_flip`，由 MulliganLayer / CardPreviewLayer 驱动）。

const CARD_W := 106.0
const CARD_H := 147.0
## 预览规格 = 手牌 × 2.0（106×147 → 212×294 ≈ 贴图 0.2 倍，参考 PlayerHud 下的参考节点）
const PREVIEW_SCALE := 2.0
const FLIP_FOV := 60.0
const FAKE3D_SHADER := preload("res://shaders/card_fake3d.gdshader")
const CARD_BACK_TEX := preload("res://data/assets/ui/card_back_cover.png")
## 标准型辉光（圆角矩形）的几何（手牌局部像素）：量自占位卡面 card_face_placeholder.png
## （1062×1471 → 显示 106×147，0.1 倍）。卡面主体（金色卡框）在 x 13.4..92.4 / y 12..141。
## 占位美术更换时只改这三个常量；光晕余量由 ShapeGlow.fit_around 自己算。
const GLOW_CENTER := Vector2(52.9, 76.5)
const GLOW_HALF := Vector2(39.5, 64.5)
const GLOW_CORNER := 5.0

@onready var _visual: Control = get_node_or_null("Visual") as Control
@onready var _art: TextureRect = get_node_or_null("Visual/Art") as TextureRect
@onready var _cost: Label = get_node_or_null("Visual/Cost") as Label
@onready var _name: Label = get_node_or_null("Visual/Name") as Label
@onready var _desc: Label = get_node_or_null("Visual/Desc") as Label

var card: CardDef = null
var hand_index: int = -1

## 手牌悬停 → 放大到预览规格（C）。选牌期预览 / 抽牌预览里关掉。
@export var hover_preview_enabled: bool = true
## 是否允许被 HandView 抓取拖拽（选牌期预览 / 抽牌预览卡置 false；2026-12-23 抓牌丢棋盘）
@export var drag_by_mouse_enabled: bool = true

var _back: TextureRect = null
var _mat_face: ShaderMaterial = null
var _mat_back: ShaderMaterial = null
## 标准型辉光层（圆角矩形；绿=可打出 / 黄=拖拽中）。垫在 Visual 最底层，只画卡面外圈。
var _glow: ShapeGlow = null
## 此刻是否可打出（由 GameFlow 用 can_play_card(i) 统一裁决后 set_playable 写入）
var _playable := false
## 正在为这张卡选目标（C3 第二批 2026-12-24）：黄光（正在操作），压过可打出的绿光
var _targeting := false
## 选中（选目标 / 摆放）期间由 GameFlow 经 HandView 统一置 true：全部手牌悬停预览静默
## （2026-12-24 用户定：「当玩家选中了卡牌时，所有预览卡牌效果都不起效」）。
var hover_preview_suppressed := false
## 只在「自己确实做过悬停放大」时才允许鼠标离开时复原 scale=1 ——
## 选牌期/抽牌预览里的卡是外部设成预览 scale 的，hover_preview_enabled=false，
## 鼠标划过再离开不能把它们的 scale 抹成 1（真机 bug：hover cover 离开后预览卡缩小）。
var _hover_scale_active := false
## 正在被拖拽（抓取中不做悬停预览放大）
var _drag_visual := false


func _ready() -> void:
	# 根节点旋转（手牌扇形）仍绕底边中点；悬停放大改由 Visual 自己绕同一点缩放（下面一行）。
	# 不设根 pivot 的话扇形会绕左上角转（Visual 重构时丢过一次）。
	pivot_offset = Vector2(CARD_W * 0.5, CARD_H)
	if _visual != null:
		_visual.pivot_offset = Vector2(CARD_W * 0.5, CARD_H) # 底边中点：向上放大不遮指针
	# 标准型辉光（2026-12-23）：圆角矩形，垫在 Art 下面 —— 只画卡面外圈（硬边 + 渐隐光晕 + 呼吸）
	_glow = ShapeGlow.new()
	_glow.shape = ShapeGlow.Shape.ROUNDED_RECT
	_glow.corner_radius = GLOW_CORNER
	_glow.edge_width = 1.8
	_glow.halo_width = 6.0
	_glow.halo_strength = 0.55
	_glow.ring_strength = 0.5
	_glow.ring_half_width = 1.4
	_glow.pulse_speed = 0.65
	_glow.pulse_depth = 0.35
	if _visual != null:
		_visual.add_child(_glow)
		_visual.move_child(_glow, 0) # 垫在 Art 之下：形状内部不画，只露外圈
		_glow.fit_around(GLOW_CENTER, GLOW_HALF)
	else:
		add_child(_glow)
		_glow.fit_around(GLOW_CENTER, GLOW_HALF)
	# 背面（翻转时由 shader 的 cull_back 与正面二选一显示）；挂在 Visual 下跟它一起缩放
	_back = TextureRect.new()
	_back.texture = CARD_BACK_TEX
	_back.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_back.stretch_mode = TextureRect.STRETCH_SCALE
	_back.anchor_right = 1.0
	_back.anchor_bottom = 1.0
	_back.offset_left = 0.0
	_back.offset_top = 0.0
	_back.offset_right = 0.0
	_back.offset_bottom = 0.0
	_back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_back.visible = false
	if _visual != null:
		_visual.add_child(_back)
	else:
		add_child(_back)
	mouse_entered.connect(_on_self_mouse_entered)
	mouse_exited.connect(_on_self_mouse_exited)


func setup(def: CardDef, index: int) -> void:
	card = def
	hand_index = index
	if def == null:
		return
	if _cost != null:
		_cost.text = str(def.cost)
	if _name != null:
		_name.text = def.display_name
	if _desc != null:
		_desc.text = def.description
	if _art != null and def.art != null:
		_art.texture = def.art


# ---------- 翻转（卡背 ↔ 卡面；只在飞入/飞出时用）----------

## 设置翻转角（0° = 正面；180° = 背面）。会临时给正面/背面挂 fake3d 材质。
func set_flip_angle(deg: float) -> void:
	if _back == null or _art == null:
		return
	if _glow != null:
		_glow.set_lit(false) # 翻转（飞入/飞出）期间不亮辉光；clear_flip 后按状态恢复
	if _mat_face == null:
		_mat_face = _make_flip_mat()
		_mat_back = _make_flip_mat()
		_art.material = _mat_face
		_back.material = _mat_back
	_back.visible = true
	_mat_face.set_shader_parameter(&"y_rot", deg)
	_mat_back.set_shader_parameter(&"y_rot", deg - 180.0)
	var front: bool = absf(wrapf(deg, -180.0, 180.0)) < 90.0
	for lbl in [_cost, _name, _desc]:
		if lbl != null:
			(lbl as Label).visible = front


## 结束翻转：恢复普通渲染（去掉 shader 材质、隐藏背面、显示文字）。
func clear_flip() -> void:
	if _art != null:
		_art.material = null
	if _back != null:
		_back.visible = false
		_back.material = null
	_mat_face = null
	_mat_back = null
	for lbl in [_cost, _name, _desc]:
		if lbl != null:
			(lbl as Label).visible = true
	_refresh_glow()


func _make_flip_mat() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = FAKE3D_SHADER
	m.set_shader_parameter(&"fov", FLIP_FOV)
	m.set_shader_parameter(&"x_rot", 0.0)
	m.set_shader_parameter(&"y_rot", 0.0)
	m.set_shader_parameter(&"cull_back", true)
	m.set_shader_parameter(&"rect_size", Vector2(CARD_W, CARD_H))
	return m


# ---------- 悬停预览（C：只放大，不做扭转）----------

func _on_self_mouse_entered() -> void:
	# 选中（选目标 / 摆放）期间所有手牌的悬停预览静默：`hover_preview_suppressed` 由 GameFlow 经 HandView
	# 在进入选中时统一置 true（2026-12-24 用户：「当玩家选中了卡牌时，所有预览卡牌效果都不起效」）。
	# `_targeting` 也兜一道：正在选目标的牌自己绝不预览。
	if not hover_preview_enabled or hover_preview_suppressed or _targeting \
			or _visual == null or _drag_visual:
		return
	_hover_scale_active = true
	z_index = 50 # 高于其他手牌；预览层 / 选牌层是 90/100，仍在其下
	# 2026-12-23 用户要求：悬停直接跳变到预览规格，不做缩放过渡。
	# **只缩放内部 Visual**（根 Button 保持原始 106×147）→ 鼠标判定区域始终是卡牌区里的原槽位：
	# 鼠标超出原卡（哪怕还在放大的预览图上）就立即结束预览。
	_visual.pivot_offset = Vector2(CARD_W * 0.5, CARD_H)
	# 预览卡正角度展示：抵消手牌扇形的 root.rotation（等比缩放与旋转可交换，副产物仍是正放大的卡）
	_visual.rotation = -rotation
	_visual.scale = Vector2(PREVIEW_SCALE, PREVIEW_SCALE)


func _on_self_mouse_exited() -> void:
	if _drag_visual:
		return
	if not _hover_scale_active or _visual == null:
		return # 不是我们自己放大起来的（选牌期/预览卡）→ 不碰 scale
	_hover_scale_active = false
	_visual.scale = Vector2.ONE # 鼠标移开：瞬间恢复（C 需求）
	_visual.rotation = 0.0
	z_index = 0


## 开始被拖拽（HandView 调用）：取消悬停放大（抓取时不预览、不放大），拖拽期间不响应 hover。
func begin_drag_visual() -> void:
	_drag_visual = true
	_hover_scale_active = false
	if _visual != null:
		_visual.scale = Vector2.ONE
		_visual.rotation = 0.0
	_refresh_glow() # 黄：正在被拿着（压过可打出的绿）


## 结束拖拽（归还手牌或丢入棋盘后）。
func end_drag_visual() -> void:
	_drag_visual = false
	_refresh_glow()


# ---------- 标准型辉光（2026-12-23）----------

## 是否「此刻可打出」（绿光）。由 GameFlow 用 can_play_card(i) 统一裁决后写入
## （与出牌共用同一门槛：我方行动窗口 + 费用够）；默认 false（预览卡 / 选牌期卡不亮）。
func set_playable(on: bool) -> void:
	if on == _playable:
		return
	_playable = on
	_refresh_glow()


## 正在为这张卡选目标（GameFlow 在进入 / 退出目标选择时写入）→ 黄光；进入时立刻收掉悬停预览。
func set_targeting(on: bool) -> void:
	if on == _targeting:
		return
	_targeting = on
	if on:
		_drop_hover_preview()
	_refresh_glow()


## 立刻取消悬停放大（进入选目标时"预览卡牌消失"：缩放回 1、层级回 0）。
func _drop_hover_preview() -> void:
	_hover_scale_active = false
	if _visual != null:
		_visual.scale = Vector2.ONE
		_visual.rotation = 0.0
	z_index = 0


## 外部（GameFlow 摆放/选目标）调用：立即结束悬停预览。
func end_hover_preview() -> void:
	_drop_hover_preview()


## 选中（选目标 / 摆放）期间由 HandView 统一写入：true = 悬停不进入预览状态，并立刻收掉现有预览。
func set_hover_preview_suppressed(on: bool) -> void:
	if on == hover_preview_suppressed:
		return
	hover_preview_suppressed = on
	if on:
		_drop_hover_preview()


## 当前最终辉光状态：拖拽中 / 选目标中 = 黄（正在操作）；可打出 = 绿；其余不亮。
func _refresh_glow() -> void:
	if _glow == null:
		return
	if _drag_visual or _targeting:
		_glow.light(GlowPalette.SELECTED)
	elif _playable:
		_glow.light(GlowPalette.ACTIONABLE)
	else:
		_glow.set_lit(false)


## 探针 / 调试：此刻亮着吗、什么颜色。
func is_glowing() -> bool:
	return _glow != null and _glow.is_lit()


func get_glow_color() -> Color:
	return _glow.get_glow_color() if _glow != null else Color(0, 0, 0, 0)


## 给“烧毁”用：先结束翻转，再换掉 Art 的材质；labels 交给调用方淡出。
func swap_art_material(mat: Material) -> void:
	clear_flip()
	if _art != null:
		_art.material = mat
