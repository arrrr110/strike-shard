class_name StatModifier
extends RefCounted

## 带生命期的属性修正（纯数据）。
##
## 派生口径：`属性值 = 基础值 + Σ 修正`（由 EffectResolver 重算，不是「再减一次」）。
## 到期由 `EffectResolver.expire(on, owner)` 移除并重算 → `stat_reverted`。
## 运行时状态（id / 序号）不进 `.tres`；`id` 由 Resolver 按登记顺序发（`mod:<seq>`，reset 归零）。

var id: StringName = &""
## 来源 id（如 `card:inspire`）
var source: StringName = &""
## 被修正的棋子 id（`piece:<owner>:<slot>`）
var target: StringName = &""
var stat: StringName = &""
var op: StringName = &"add"
var value: int = 0
## 何时到期：`&"turn_end"`（本批只此一种）
var expiry_on: StringName = &""
## 到谁的回合结束到期：0 / 1；-1 = 不限
var expiry_owner: int = -1


static func make(p_id: StringName, p_source: StringName, p_target: StringName,
		p_stat: StringName, p_op: StringName, p_value: int,
		p_expiry_on: StringName, p_expiry_owner: int) -> StatModifier:
	var m := StatModifier.new()
	m.id = p_id
	m.source = p_source
	m.target = p_target
	m.stat = p_stat
	m.op = p_op
	m.value = p_value
	m.expiry_on = p_expiry_on
	m.expiry_owner = p_expiry_owner
	return m
