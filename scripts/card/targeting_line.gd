class_name TargetingLine
extends Control

## 指向型卡牌的目标指示线（C3 第二批 2026-12-24）：从正在选目标的卡牌出发，
## 指向鼠标（悬停在合法目标上时由调用方把终点吸附到目标），**虚线沿指向方向滑动**。
##
## 画在 `UI/Targeting`（占位容器）下，使用屏幕（UI 层）坐标；只读、不拦截输入。
## 参数是常量：手改这里即可调长 / 调宽 / 调滑速。

const DASH_LEN := 12.0   # 每段虚线的长度（px）
const GAP_LEN := 8.0     # 段间空隙（px）
const LINE_WIDTH := 3.0  # 线宽
const SLIDE_SPEED := 72.0 # 虚线向前滑动的速度（px/s）

var _active := false
var _from := Vector2.ZERO
var _to := Vector2.ZERO
var _color := Color.WHITE
var _phase := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)


## 更新线段端点（每帧由 GameFlow 喂）。首次调用会点亮并开始滑动动画。
func set_line(from_pos: Vector2, to_pos: Vector2, color: Color) -> void:
	_from = from_pos
	_to = to_pos
	_color = color
	if not _active:
		_active = true
		set_process(true)
	queue_redraw()


func clear_line() -> void:
	_active = false
	set_process(false)
	queue_redraw()


func is_active() -> bool:
	return _active


func line_from() -> Vector2:
	return _from


func line_to() -> Vector2:
	return _to


func _process(delta: float) -> void:
	if not _active:
		return
	_phase = fmod(_phase + SLIDE_SPEED * delta, DASH_LEN + GAP_LEN)
	queue_redraw()


func _draw() -> void:
	if not _active:
		return
	var delta_vec := _to - _from
	var total := delta_vec.length()
	if total < 0.5:
		return
	var dir := delta_vec / total
	# 虚线沿指向方向滑动：_phase 递增 → 每段向前推进；负起点让虚线从卡片一端连续"流"出来
	var t := -_phase
	while t < total:
		var a := maxf(t, 0.0)
		var b := minf(t + DASH_LEN, total)
		if b > a:
			draw_line(_from + dir * a, _from + dir * b, _color, LINE_WIDTH, true)
		t += DASH_LEN + GAP_LEN
