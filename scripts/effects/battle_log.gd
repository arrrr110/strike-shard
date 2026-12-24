class_name BattleLog
extends RefCounted

## 事件流水（轻量数组）：探针断言用 + 将来玩家战报的雏形。
## 事件是唯一真相：这里记的就是「本局发生过什么」——由 GameFlow.emit_event() 单出口写入。

## 通过校验的事件，按发射顺序。
var events: Array[GameEvent] = []
## 发射阶段捕获的错误（未注册事件 / payload 不合法 / effect_id 无 handler…）。
## 探针断言它为空；`reset_match()` 清空。
var errors: Array[Dictionary] = []


func clear() -> void:
	events.clear()
	errors.clear()


func count(type: StringName) -> int:
	var n := 0
	for e in events:
		if e.type == type:
			n += 1
	return n


func of_type(type: StringName) -> Array[GameEvent]:
	var out: Array[GameEvent] = []
	for e in events:
		if e.type == type:
			out.append(e)
	return out


## 最近一条该类型的事件（没有 = null）。
func last(type: StringName) -> GameEvent:
	for i in range(events.size() - 1, -1, -1):
		if events[i].type == type:
			return events[i]
	return null


func has_type(type: StringName) -> bool:
	return last(type) != null
