class_name ShapeGlow
extends ColorRect

## 标准型辉光组件（2026-12-23 实装，见 design/50-presentation/glow.md）。
##
## 用解析 SDF 画「贴着形状的硬边 + 向外渐隐的光晕 + 随时间外扩消散的细环 + 呼吸」
## （shaders/shape_glow.gdshader）。只服务**标准几何形状**：
##   · 主动技按钮 = 圆形     · 卡牌 = 圆角矩形     · 水晶 = 菱形
## 不规则剪影（角色贴图）仍走 aura.gdshader（2026-12-23 用户决定搁置：角色美术可能改）。
##
## 为什么不像 aura 那样采样贴图 alpha：标准形状用 SDF 更精确、成本恒定，
## 而且**不用管素材的透明留白** —— 节点矩形由 fit_around() 按「形状 + 光晕余量」自己算，
## 光晕不会被节点 quad 的边缘裁掉（aura 现在贴着角色底边就快被裁到了）。
##
## 用法（全部在代码里创建，不改场景）：
##   var g := ShapeGlow.new()
##   g.shape = ShapeGlow.Shape.DIAMOND
##   g.edge_width = ...            # 其他外观参数同理，add_child 前设好
##   parent.add_child(g)
##   g.fit_around(形状中心_父节点局部坐标, 半尺寸)   # 同时定好节点矩形（含光晕余量）
##   g.light(GlowPalette.COST)     # 点亮并上语义色；g.set_lit(false) 熄灭
## 语义色只从 GlowPalette 取，别在这里另写色号。

enum Shape { CIRCLE, ROUNDED_RECT, DIAMOND }

const SHAPE_SHADER := preload("res://shaders/shape_glow.gdshader")

@export_group("形状")
@export var shape: Shape = Shape.CIRCLE
## 圆角半径（仅 ROUNDED_RECT 用；局部像素）
@export var corner_radius: float = 4.0

@export_group("硬边 / 光晕")
## 硬边宽（局部像素；贴着形状外侧的清晰亮边，不参与呼吸）
@export var edge_width: float = 2.0
## 光晕渐隐宽（局部像素；硬边之外从亮到透明走多远）
@export var halo_width: float = 6.0
@export_range(0.0, 1.0) var halo_strength: float = 0.55

@export_group("扩散环")
## 扩散环强度（0 = 关掉扩散环，只留硬边 + 光晕）
@export var ring_strength: float = 0.5
## 扩散环半宽（局部像素）
@export var ring_half_width: float = 1.5

@export_group("呼吸")
## 呼吸 / 扩散环速度（次/秒）
@export var pulse_speed: float = 0.7
## 光晕亮度脉动幅度：在 1 与 1 - pulse_depth 之间来回（0 = 不呼吸）
@export_range(0.0, 1.0) var pulse_depth: float = 0.35
## 相位（0..1）：同屏多个实例错开，避免整排同步闪；_init 里按创建顺序自动赋一个
@export_range(0.0, 1.0) var pulse_phase: float = 0.0

var _mat: ShaderMaterial
var _shape_half := Vector2(31.0, 31.0)
var _lit := false

## 相位序列：同屏多个辉光自动错开（确定性，不用随机）。static 在场景重载间保留，无所谓。
static var _phase_serial := 0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false # 默认灭：light() / set_lit(true) 才亮
	pulse_phase = fposmod(float(_phase_serial) * 0.137, 1.0)
	_phase_serial += 1
	_mat = ShaderMaterial.new()
	_mat.shader = SHAPE_SHADER
	material = _mat


func _ready() -> void:
	if not resized.is_connected(_sync):
		resized.connect(_sync)
	_sync()


## 摆好形状：center = 形状中心（父节点局部坐标），half_extents = 形状半尺寸（局部像素）。
## 节点矩形自动放大到「形状 + 硬边 + 光晕 + 扩散环」的覆盖范围（不裁光晕）。
func fit_around(center: Vector2, half_extents: Vector2) -> void:
	_shape_half = half_extents
	var margin := edge_width + halo_width + ring_half_width
	size = (half_extents + Vector2(margin, margin)) * 2.0
	position = center - size * 0.5
	_sync()


## 换语义色（不改变亮灭）。注意不能叫 set_color —— ColorRect 原生就有 set_color，
## 同名会直接被解析器拒绝（「overrides a method from native class」）。
func set_glow_color(color: Color) -> void:
	_mat.set_shader_parameter(&"glow_color", color)


func set_lit(on: bool) -> void:
	_lit = on
	visible = on


## 点亮并换色（最常用）：语义色见 GlowPalette。
func light(color: Color) -> void:
	set_glow_color(color)
	set_lit(true)


func is_lit() -> bool:
	return _lit


func get_glow_color() -> Color:
	var c: Variant = _mat.get_shader_parameter(&"glow_color")
	return c if c is Color else Color.WHITE


func _sync() -> void:
	if _mat == null:
		return
	_mat.set_shader_parameter(&"shape_kind", int(shape))
	_mat.set_shader_parameter(&"quad_size", size)
	_mat.set_shader_parameter(&"shape_half", _shape_half)
	_mat.set_shader_parameter(&"corner_radius", corner_radius)
	_mat.set_shader_parameter(&"edge_width", edge_width)
	_mat.set_shader_parameter(&"halo_width", halo_width)
	_mat.set_shader_parameter(&"halo_strength", halo_strength)
	_mat.set_shader_parameter(&"ring_strength", ring_strength)
	_mat.set_shader_parameter(&"ring_half_width", ring_half_width)
	_mat.set_shader_parameter(&"pulse_speed", pulse_speed)
	_mat.set_shader_parameter(&"pulse_depth", pulse_depth)
	_mat.set_shader_parameter(&"pulse_phase", pulse_phase)
