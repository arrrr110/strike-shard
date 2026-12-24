class_name GameEvent
extends RefCounted

## 事件：机制里「发生了什么」的唯一真相载体（见 design/30-card/DESIGN.md）。
##
## 纯数据：可序列化、可回放；**不存节点引用**。表现要用的落点 / 方向在发事件时
## 快照进 `payload`（回放 / 时间线里不能再现查节点）。
## 生命周期很短：每次 `GameFlow.emit_event()` 现造一个，别在事件里放运行时状态。
##
## 字段约定（`EventRegistry` 登记并校验）：
##   · `type`    —— 事件类型（必须先在 EventRegistry.CATALOG 里登记，closed set）
##   · `source`  —— 来源稳定 id：棋子 `piece:<owner>:<slot>` / 卡牌 `card:<card_id>` /
##                  系统名（`game_flow` / `effect_resolver`）
##   · `targets` —— 受影响的**棋子 id**；owner 类信息一律进 `payload.owner`
##   · `payload` —— 纯数据字典（字段与类型见 EventRegistry.CATALOG）
##   · `cause`   —— 因果链：触发本事件的上一个事件（没有 = null）

var type: StringName = &""
var source: StringName = &""
var targets: Array[StringName] = []
var payload: Dictionary = {}
var cause: GameEvent = null


static func make(p_type: StringName, p_source: StringName = &"", p_targets: Array = [],
		p_payload: Dictionary = {}, p_cause: GameEvent = null) -> GameEvent:
	var e := GameEvent.new()
	e.type = p_type
	e.source = p_source
	for t in p_targets:
		e.targets.append(StringName(t))
	e.payload = p_payload
	e.cause = p_cause
	return e
