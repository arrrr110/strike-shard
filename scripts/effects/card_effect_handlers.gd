class_name CardEffectHandlers
extends RefCounted

## 卡牌效果契约的 handler 实现（全部无状态）。
##
## 统一契约：`produce(ctx: Dictionary) -> Array[GameEvent]`，返回的全部是 **intent 事件**；
## 不碰节点、不写 hp —— 落地由 EffectResolver 负责（经 GameFlow.emit_event 单出口）。
##
## ctx 字段（由 GameFlow.play_card 组装）：
##   owner:int, card_id:StringName, source:StringName(&"card:<id>"),
##   params:Dictionary(effect_params), targets:Array[StringName]（合法目标 id）,
##   ally_ids:Array[StringName], enemy_ids:Array[StringName]（按 slot 排序）,
##   presentation_key:StringName, cause:GameEvent(card_played)

class NoOp extends RefCounted:
	func produce(_ctx: Dictionary) -> Array[GameEvent]:
		return []


class Damage extends RefCounted:
	func produce(ctx: Dictionary) -> Array[GameEvent]:
		var out: Array[GameEvent] = []
		var targets: Array = ctx.get("targets", [])
		if targets.is_empty():
			return out
		out.append(_damage(ctx, StringName(targets[0])))
		return out

	func _damage(ctx: Dictionary, target_id: StringName) -> GameEvent:
		var params: Dictionary = ctx.get("params", {})
		return GameEvent.make(&"damage_intent", ctx.get("source", &""), [target_id], {
			amount = int(params.get("amount", 0)),
			source_kind = &"card",
			source_owner = int(ctx.get("owner", -1)),
			presentation_key = StringName(ctx.get("presentation_key", &"")),
		}, ctx.get("cause"))


class DamageAllEnemies extends RefCounted:
	func produce(ctx: Dictionary) -> Array[GameEvent]:
		var out: Array[GameEvent] = []
		var params: Dictionary = ctx.get("params", {})
		var amount: int = int(params.get("amount", 0))
		var source: StringName = ctx.get("source", &"")
		var owner_id: int = int(ctx.get("owner", -1))
		var pres: StringName = StringName(ctx.get("presentation_key", &""))
		var cause: GameEvent = ctx.get("cause")
		for id in ctx.get("enemy_ids", []):
			# 逐目标发 damage_intent（每个目标独立走 0 血 / 进池规则）
			out.append(GameEvent.make(&"damage_intent", source, [StringName(id)], {
				amount = amount,
				source_kind = &"card",
				source_owner = owner_id,
				presentation_key = pres,
			}, cause))
		return out


class Heal extends RefCounted:
	func produce(ctx: Dictionary) -> Array[GameEvent]:
		var out: Array[GameEvent] = []
		var targets: Array = ctx.get("targets", [])
		if targets.is_empty():
			return out
		var params: Dictionary = ctx.get("params", {})
		out.append(GameEvent.make(&"heal_intent", ctx.get("source", &""),
				[StringName(targets[0])], {
			amount = int(params.get("amount", 0)),
		}, ctx.get("cause")))
		return out


class BuffAtkTurn extends RefCounted:
	func produce(ctx: Dictionary) -> Array[GameEvent]:
		var out: Array[GameEvent] = []
		var targets: Array = ctx.get("targets", [])
		if targets.is_empty():
			return out
		var params: Dictionary = ctx.get("params", {})
		out.append(GameEvent.make(&"stat_modifier_intent", ctx.get("source", &""),
				[StringName(targets[0])], {
			stat = &"atk",
			op = &"add",
			value = int(params.get("amount", 0)),
			expiry_on = &"turn_end",
			expiry_owner = int(ctx.get("owner", -1)),
		}, ctx.get("cause")))
		return out


class ZocMultiplier extends RefCounted:
	func produce(ctx: Dictionary) -> Array[GameEvent]:
		var params: Dictionary = ctx.get("params", {})
		return [GameEvent.make(&"zoc_multiplier_intent", ctx.get("source", &""), [], {
			owner = int(ctx.get("owner", -1)),
			multiplier = int(params.get("multiplier", 1)),
		}, ctx.get("cause"))]


class Draw extends RefCounted:
	func produce(ctx: Dictionary) -> Array[GameEvent]:
		var params: Dictionary = ctx.get("params", {})
		return [GameEvent.make(&"draw_intent", ctx.get("source", &""), [], {
			owner = int(ctx.get("owner", -1)),
			count = int(params.get("count", 0)),
		}, ctx.get("cause"))]
