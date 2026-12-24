class_name PropertyRegistry
extends RefCounted

## 属性登记表（最小集）：属性名 / 宿主 / 能否被 StatModifier 修正。
##
## 本批只开放 `atk` 的 `add` 修正（`inspire` 用）。
## `hp` 是动态值（挨打就变），「基础值 + 修正」的派生语义没想清楚前**不开放修正**；
## `max_hp` / `zoc_radius` 同理先只登记、不开放。

const PROPERTIES := {
	&"atk": {host = &"piece", modifiable = true, ops = [&"add"]},
	&"hp": {host = &"piece", modifiable = false, ops = []},
	&"max_hp": {host = &"piece", modifiable = false, ops = []},
	&"zoc_radius": {host = &"piece", modifiable = false, ops = []},
}


static func has_property(stat: StringName) -> bool:
	return PROPERTIES.has(stat)


## 返回空串 = 合法；否则是人类可读的原因。
static func validate_modifier(stat: StringName, op: StringName) -> String:
	if not PROPERTIES.has(stat):
		return "未注册的属性：%s" % stat
	var spec: Dictionary = PROPERTIES[stat]
	if not bool(spec.get("modifiable", false)):
		return "属性 %s 本批不支持 StatModifier 修正" % stat
	var ops: Array = spec.get("ops", [])
	if not ops.has(op):
		return "属性 %s 不支持 op=%s" % [stat, op]
	return ""
