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

const SLOT_COUNT := 10

## 已消耗水晶的蒙版颜色（黑色半透明；Inspector 可调）
@export var spent_mask_color: Color = Color(0.0, 0.0, 0.0, 0.6)

var _filled: Array[Node2D] = []
var _empty: Array[Node2D] = []
var _masks: Array[ColorRect] = []
var _collected := false


func _ready() -> void:
	_collect()
	set_values(0, 0) # 开局 0 水晶：filled 全不可见（empty 插槽仍可见）


func _collect() -> void:
	_filled.clear()
	_empty.clear()
	_masks.clear()
	for i in SLOT_COUNT:
		var n := i + 1
		var f := get_node_or_null("filled%d" % n) as Sprite2D
		var e := get_node_or_null("empty%d" % n) as Sprite2D
		_filled.append(f)
		_empty.append(e)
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
	for i in SLOT_COUNT:
		var n := i + 1
		if _empty[i] != null:
			_empty[i].visible = true # 插槽全程可见
		var unlocked := n <= mmax
		if _filled[i] != null:
			_filled[i].visible = unlocked
		if _masks[i] != null:
			_masks[i].visible = unlocked and n > m
