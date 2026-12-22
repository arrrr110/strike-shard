class_name ManaHud
extends Control

## 一侧的费用水晶显示（2026-12-22 实装）。
## 由 `GameFlow` 调 `set_values(mana, mana_max)` 刷新；节点约定（用户占位美术）：
##   · `empty1..10`  = 水晶插槽，**全程可见**（不随数量隐藏）
##   · `filled1..10` = 已解锁的水晶，仅 `N <= mana_max` 显示
##   · `SpentMask`   = 代码挂到每个 filledN 下的黑色半透明蒙版：
##     已解锁但已消耗（`N > mana`）的水晶**不消失**，盖蒙版表示「本回合已消耗」；
##     下个自己回合开始（mana 刷新回 mana_max）蒙版全部隐藏 = 充能完毕。
## 后期动效（涨水晶脉冲 / 消耗反馈）监听 `GameFlow.mana_changed` 在本节点上叠加即可，不用改显隐规则。
##
## 悬停高亮（2026-12-22）：`set_highlight_count(N)` 把「最新 N 个正常可用的 filled 水晶」描蓝边
## （复用棋子的 aura 轮廓 shader，aura_width 0/正值开关）；可用水晶 < N 时一个都不高亮。

const SLOT_COUNT := 10
const AURA_SHADER := preload("res://shaders/aura.gdshader")

## 已消耗水晶的蒙版颜色（黑色半透明；Inspector 可调）
@export var spent_mask_color: Color = Color(0.0, 0.0, 0.0, 0.6)
## 悬停「主动技」时的高亮颜色与描边宽（贴图像素；rarity_6 贴图 197px，缩 0.2 后 12 ≈ 2.4px）
@export var highlight_color: Color = Color(0.35, 0.65, 1.0, 1.0)
@export var highlight_width: float = 12.0

var _filled: Array[Node2D] = []
var _empty: Array[Node2D] = []
var _masks: Array[ColorRect] = []
var _materials: Array[ShaderMaterial] = []
var _collected := false
var _mana := 0
var _mana_max := 0
var _highlight_count := 0


func _ready() -> void:
	_collect()
	set_values(0, 0) # 开局 0 水晶：filled 全不可见（empty 插槽仍可见）


func _collect() -> void:
	_filled.clear()
	_empty.clear()
	_masks.clear()
	_materials.clear()
	for i in SLOT_COUNT:
		var n := i + 1
		var f := get_node_or_null("filled%d" % n) as Sprite2D
		var e := get_node_or_null("empty%d" % n) as Sprite2D
		_filled.append(f)
		_empty.append(e)
		var mat: ShaderMaterial = null
		if f != null:
			mat = ShaderMaterial.new()
			mat.shader = AURA_SHADER
			mat.set_shader_parameter(&"aura_color", highlight_color)
			mat.set_shader_parameter(&"aura_width", 0.0)
			f.material = mat
		_materials.append(mat)
		var mask: ColorRect = null
		if f != null:
			mask = f.get_node_or_null("SpentMask") as ColorRect
			if mask == null:
				mask = ColorRect.new()
				mask.name = "SpentMask"
				mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
				f.add_child(mask)
			mask.color = spent_mask_color
			# 盖满整张水晶贴图：ColorRect 在 Sprite2D 局部坐标里，随父级缩放
			var size := Vector2.ZERO
			if f.texture != null:
				size = f.texture.get_size()
			mask.position = -size * 0.5
			mask.size = size
			mask.visible = false
		_masks.append(mask)
	_collected = true


## 刷新显示。mana = 当前可用水晶；mana_max = 已解锁总数（含已消耗的）。
func set_values(mana: int, mana_max: int) -> void:
	if not _collected:
		_collect()
	var m := maxi(mana, 0)
	var mmax := clampi(mana_max, 0, SLOT_COUNT)
	_mana = m
	_mana_max = mmax
	for i in SLOT_COUNT:
		var n := i + 1
		if _empty[i] != null:
			_empty[i].visible = true # 插槽全程可见
		var unlocked := n <= mmax
		if _filled[i] != null:
			_filled[i].visible = unlocked
		if _masks[i] != null:
			_masks[i].visible = unlocked and n > m
	_apply_highlight()


## 高亮「最新 N 个正常可用的 filled 水晶」（发蓝）。count = 0 关闭。
## 可用水晶（mana）< N 时一个都不高亮；已消耗/未解锁的永远不参与。
func set_highlight_count(count: int) -> void:
	_highlight_count = maxi(count, 0)
	_apply_highlight()


func _apply_highlight() -> void:
	var count := _highlight_count
	var can := count > 0 and _mana >= count
	var lo := _mana - count + 1 # 含：最新 N 个可用 = [mana-count+1 .. mana]
	var hi := _mana
	for i in SLOT_COUNT:
		if _materials[i] == null:
			continue
		var n := i + 1
		var lit := can and n >= lo and n <= hi
		_materials[i].set_shader_parameter(&"aura_width", highlight_width if lit else 0.0)
