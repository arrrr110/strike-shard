class_name EventRegistry
extends RefCounted

## 事件目录（closed set）：登记「可能发生」的每一种事件 —— 类别 / 作用域 / payload 结构。
##
## · `GameFlow.emit_event(e)` 会先调 `validate(e)`：未登记的 type、缺字段、字段类型不对、
##   未声明的 payload 键 → 返回失败 + 记进 `BattleLog.errors`（探针断言 errors 为空）。
## · 登记是静态的（本文件的 const 目录）。**运行时没有动态注册入口** ——
##   新增事件类型 = 改这里 + 在发事件处用 GameEvent.make() 造。
## · `scope` 记下作用域（turn / match / phase），供后续监听器生命期用；本批不改行为。

const CATEGORY_FACT := &"fact"
const CATEGORY_INTENT := &"intent"
const CATEGORY_RESULT := &"result"
const CATEGORY_CUE := &"cue"

const SCOPE_TURN := &"turn"
const SCOPE_MATCH := &"match"
const SCOPE_PHASE := &"phase"

## payload 字段 → `typeof()` 类型。`optional` 里的字段可缺省，但出现时类型必须对。
const CATALOG := {
	# ---------- fact：发生了什么 ----------
	&"turn_started": {
		category = &"fact", scope = &"turn",
		payload = {owner = TYPE_INT},
	},
	&"turn_ended": {
		category = &"fact", scope = &"turn",
		payload = {owner = TYPE_INT},
	},
	&"card_played": {
		category = &"fact", scope = &"turn",
		payload = {owner = TYPE_INT, card_id = TYPE_STRING_NAME},
		optional = {presentation_key = TYPE_STRING_NAME},
	},
	# ---------- intent：请求结算（EffectResolver 消费；将来 Skill 也订阅这里） ----------
	&"damage_intent": {
		category = &"intent", scope = &"phase",
		payload = {amount = TYPE_INT, source_kind = TYPE_STRING_NAME, source_owner = TYPE_INT},
		optional = {multiplier = TYPE_INT, presentation_key = TYPE_STRING_NAME},
	},
	&"heal_intent": {
		category = &"intent", scope = &"phase",
		payload = {amount = TYPE_INT},
	},
	&"stat_modifier_intent": {
		category = &"intent", scope = &"turn",
		payload = {
			stat = TYPE_STRING_NAME, op = TYPE_STRING_NAME, value = TYPE_INT,
			expiry_on = TYPE_STRING_NAME, expiry_owner = TYPE_INT,
		},
	},
	&"zoc_multiplier_intent": {
		category = &"intent", scope = &"match",
		payload = {owner = TYPE_INT, multiplier = TYPE_INT},
	},
	&"draw_intent": {
		category = &"intent", scope = &"turn",
		payload = {owner = TYPE_INT, count = TYPE_INT},
	},
	# ---------- result：结算结果（只读；表现 / 日志 / 探针断言） ----------
	&"damage_applied": {
		category = &"result", scope = &"phase",
		payload = {
			amount = TYPE_INT, dealt = TYPE_INT, absorbed = TYPE_INT,
			lethal = TYPE_BOOL, routed_to_pending = TYPE_BOOL,
			source_kind = TYPE_STRING_NAME, at = TYPE_VECTOR2,
		},
		optional = {multiplier = TYPE_INT},
	},
	&"hp_zero_reached": {
		category = &"result", scope = &"phase",
		payload = {at = TYPE_VECTOR2},
	},
	&"pending_routed": {
		category = &"result", scope = &"phase",
		payload = {owner = TYPE_INT, amount = TYPE_INT, at = TYPE_VECTOR2},
	},
	&"hp_healed": {
		category = &"result", scope = &"phase",
		payload = {amount = TYPE_INT, requested = TYPE_INT, at = TYPE_VECTOR2},
	},
	&"stat_changed": {
		category = &"result", scope = &"turn",
		payload = {
			stat = TYPE_STRING_NAME, old = TYPE_INT, value = TYPE_INT, base = TYPE_INT,
			delta = TYPE_INT, op = TYPE_STRING_NAME, modifier_id = TYPE_STRING_NAME,
		},
	},
	&"stat_reverted": {
		category = &"result", scope = &"turn",
		payload = {
			stat = TYPE_STRING_NAME, old = TYPE_INT, value = TYPE_INT, base = TYPE_INT,
			delta = TYPE_INT, modifier_id = TYPE_STRING_NAME,
		},
	},
	&"zoc_multiplier_changed": {
		category = &"result", scope = &"match",
		payload = {owner = TYPE_INT, pending = TYPE_INT},
	},
	&"card_drawn": {
		category = &"result", scope = &"turn",
		payload = {owner = TYPE_INT, card_id = TYPE_STRING_NAME, outcome = TYPE_STRING_NAME},
	},
	&"card_discarded": {
		category = &"result", scope = &"turn",
		payload = {owner = TYPE_INT, card_id = TYPE_STRING_NAME, reason = TYPE_STRING_NAME},
	},
	&"mana_changed": {
		category = &"result", scope = &"turn",
		payload = {owner = TYPE_INT, mana = TYPE_INT, mana_max = TYPE_INT},
	},
	# ---------- cue：纯表现（只读；缺资产 / 缺键不影响结算） ----------
	&"cue": {
		category = &"cue", scope = &"phase",
		payload = {key = TYPE_STRING_NAME},
		optional = {
			from = TYPE_VECTOR2, to = TYPE_VECTOR2, at = TYPE_VECTOR2, amount = TYPE_INT,
		},
	},
}

## `cue` 事件的演出键 → 该键必带的几何 / 数值字段。
const CUE_REQUIRED := {
	&"slash": {from = TYPE_VECTOR2, to = TYPE_VECTOR2},
	&"explosion": {at = TYPE_VECTOR2},
	&"shake": {amount = TYPE_INT},
}


static func has(t: StringName) -> bool:
	return CATALOG.has(t)


static func types() -> Array:
	return CATALOG.keys()


static func category(t: StringName) -> StringName:
	if not CATALOG.has(t):
		return &""
	return StringName(CATALOG[t].get("category", &""))


## 返回空串 = 通过；否则是人类可读的失败原因。
static func validate(e: GameEvent) -> String:
	if e == null:
		return "事件为 null"
	if not CATALOG.has(e.type):
		return "未注册的事件类型：%s" % e.type
	var spec: Dictionary = CATALOG[e.type]
	if typeof(e.source) != TYPE_STRING_NAME:
		return "%s: source 必须是 StringName" % e.type
	if typeof(e.targets) != TYPE_ARRAY:
		return "%s: targets 必须是数组" % e.type
	var required: Dictionary = spec.get("payload", {})
	var optional: Dictionary = spec.get("optional", {})
	for k in required:
		if not e.payload.has(k):
			return "%s: payload 缺少必填字段 %s" % [e.type, k]
		if typeof(e.payload[k]) != required[k]:
			return "%s: payload.%s 类型应为 %d（实际 %d）" % [
				e.type, k, int(required[k]), typeof(e.payload[k])]
	for k in e.payload:
		if required.has(k):
			continue
		if not optional.has(k):
			return "%s: payload 里有未声明的字段 %s" % [e.type, k]
		if typeof(e.payload[k]) != optional[k]:
			return "%s: payload.%s 类型应为 %d（实际 %d）" % [
				e.type, k, int(optional[k]), typeof(e.payload[k])]
	if e.type == &"cue":
		return _validate_cue(e.payload)
	return ""


static func _validate_cue(payload: Dictionary) -> String:
	var key: StringName = payload.get("key", &"")
	if not CUE_REQUIRED.has(key):
		return "cue: 未注册的演出键 %s" % key
	var req: Dictionary = CUE_REQUIRED[key]
	for k in req:
		if not payload.has(k):
			return "cue.%s: 缺少 %s" % [key, k]
		if typeof(payload[k]) != req[k]:
			return "cue.%s: %s 类型应为 %d（实际 %d）" % [
				key, k, int(req[k]), typeof(payload[k])]
	return ""
