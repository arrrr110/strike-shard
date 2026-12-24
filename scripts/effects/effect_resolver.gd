class_name EffectResolver
extends RefCounted

## 状态的唯一写入者：角色 hp / atk / StatModifier / ZOC 待发倍率。
##
## 输入是 intent 事件（`GameFlow.emit_event` 分派过来）；落地后产出 result 事件（走同一个 emit 出口）。
## **不持有 Node、不 import GameFlow**：依赖全部由 `setup()` 注入 Callable —— 避免循环引用，
## 也方便单测。`reset()` 只清自己的状态，**绝不写棋子数值**（reset_match 先调 reset()，
## 再让棋子的 `reset_to_home()` 复位）。
##
## 0 血规则（元规则，见 glossary）：hp > 0 时扣血，造成 0 血那一下的溢出丢弃；
## hp <= 0 时受到的任意伤害进入**该棋子所属归属方**的待结算池（由 add_pending 回调落地）。

var _emit: Callable = Callable()         # (GameEvent) -> bool   → GameFlow.emit_event
var _add_pending: Callable = Callable()  # (owner_id, amount)    → GameFlow.add_owner_pending_damage
var _center_of: Callable = Callable()    # (Node2D) -> Vector2   → 落点快照
var _piece_of: Callable = Callable()     # (StringName id) -> Node2D / null

var _modifiers: Array[StatModifier] = []
## piece_id -> {stat -> base_value}：第一次修正某棋子某属性时**懒捕获**当前值作为 base
## （保留 Debug 面板直接写 atk 的现状；最后一条修正到期时精确还原回 base）。
var _bases: Dictionary = {}
var _seq: int = 0
## 各归属方「下一次己方 ZOC 结算」的待发倍率（1 = 无）。索引 = owner_id。
var _zoc_mult: Array[int] = [1, 1]


func setup(emit: Callable, add_pending: Callable, center_of: Callable, piece_of: Callable) -> void:
	_emit = emit
	_add_pending = add_pending
	_center_of = center_of
	_piece_of = piece_of


## 消费一条 intent 事件；返回给调用方的即时结果（无关 / 失败 = {}）。
func resolve(e: GameEvent) -> Dictionary:
	if e == null:
		return {}
	match e.type:
		&"damage_intent":
			return _resolve_damage(e)
		&"heal_intent":
			return _resolve_heal(e)
		&"stat_modifier_intent":
			return _resolve_stat_modifier(e)
		&"zoc_multiplier_intent":
			return _resolve_zoc_multiplier(e)
	return {}


## 到期移除：`expiry_on` + `expiry_owner` 匹配的修正按**登记顺序**逐个移除并重算，
## 每移除一条发一次 `stat_reverted`。
func expire(on: StringName, owner_id: int) -> void:
	var i := 0
	while i < _modifiers.size():
		var mod: StatModifier = _modifiers[i]
		if mod.expiry_on != on or (mod.expiry_owner != owner_id and mod.expiry_owner != -1):
			i += 1
			continue
		_modifiers.remove_at(i)
		var piece: Node2D = _piece_of.call(mod.target) as Node2D
		if piece == null:
			continue
		var before: int = int(piece.get(mod.stat))
		var after: int = _recompute(mod.target, mod.stat)
		piece.set(mod.stat, after)
		_emit.call(GameEvent.make(&"stat_reverted", &"effect_resolver", [mod.target], {
			stat = mod.stat, old = before, value = after, base = _base_of(mod.target, mod.stat),
			delta = after - before, modifier_id = mod.id,
		}))


## 取走 owner 的待发 ZOC 倍率并清回 1（只作用于「己方下一次 ZOC 结算」）。
func consume_zoc_multiplier(owner_id: int) -> int:
	if owner_id < 0 or owner_id >= _zoc_mult.size():
		return 1
	var mult: int = _zoc_mult[owner_id]
	if mult == 1:
		return 1
	_zoc_mult[owner_id] = 1
	_emit.call(GameEvent.make(&"zoc_multiplier_changed", &"effect_resolver", [],
			{owner = owner_id, pending = 1}))
	return mult


func zoc_multiplier_pending(owner_id: int) -> int:
	if owner_id < 0 or owner_id >= _zoc_mult.size():
		return 1
	return _zoc_mult[owner_id]


func modifiers() -> Array[StatModifier]:
	return _modifiers.duplicate()


## 清空自己的全部运行时状态（不写棋子）。`reset_match` 在棋子 reset_to_home() 之前调。
func reset() -> void:
	_modifiers.clear()
	_bases.clear()
	_seq = 0
	_zoc_mult = [1, 1]


# ---------- intent 落地 ----------

func _resolve_damage(e: GameEvent) -> Dictionary:
	var piece := _target_of(e)
	if piece == null:
		return {}
	var amount: int = int(e.payload.get("amount", 0))
	if amount <= 0:
		return {}
	var target_id: StringName = e.targets[0]
	var at: Vector2 = _center_of.call(piece)
	var source_kind: StringName = e.payload.get("source_kind", &"generic")
	if int(piece.hp) <= 0:
		# 已 0 血：伤害进该棋子所属归属方的待结算池
		_add_pending.call(int(piece.owner_id), amount)
		var routed_payload := {
			amount = amount, dealt = amount, absorbed = 0,
			lethal = false, routed_to_pending = true,
			source_kind = source_kind, at = at,
		}
		if e.payload.has("multiplier"):
			routed_payload["multiplier"] = int(e.payload["multiplier"])
		var routed_applied := GameEvent.make(&"damage_applied", &"effect_resolver",
				[target_id], routed_payload, e)
		_emit.call(routed_applied)
		_emit.call(GameEvent.make(&"pending_routed", &"effect_resolver", [target_id], {
			owner = int(piece.owner_id), amount = amount, at = at,
		}, routed_applied))
		return {dealt = amount, lethal = false, routed_to_pending = true}

	var absorbed: int = mini(amount, int(piece.hp))
	piece.hp = int(piece.hp) - absorbed
	var lethal: bool = int(piece.hp) <= 0
	var applied_payload := {
		amount = amount, dealt = absorbed, absorbed = absorbed,
		lethal = lethal, routed_to_pending = false,
		source_kind = source_kind, at = at,
	}
	if e.payload.has("multiplier"):
		applied_payload["multiplier"] = int(e.payload["multiplier"])
	var applied := GameEvent.make(&"damage_applied", &"effect_resolver",
			[target_id], applied_payload, e)
	_emit.call(applied)
	if lethal:
		_emit.call(GameEvent.make(&"hp_zero_reached", &"effect_resolver", [target_id],
				{at = at}, applied))
	return {dealt = absorbed, lethal = lethal, routed_to_pending = false}


func _resolve_heal(e: GameEvent) -> Dictionary:
	var piece := _target_of(e)
	if piece == null:
		return {}
	var amount: int = int(e.payload.get("amount", 0))
	if amount <= 0:
		return {}
	var old_hp: int = int(piece.hp)
	var max_hp: int = int(piece.max_hp)
	if old_hp >= max_hp:
		return {healed = 0}
	var new_hp: int = mini(max_hp, old_hp + amount)
	var healed: int = new_hp - old_hp
	piece.hp = new_hp
	var at: Vector2 = _center_of.call(piece)
	_emit.call(GameEvent.make(&"hp_healed", &"effect_resolver", [e.targets[0]], {
		amount = healed, requested = amount, at = at,
	}, e))
	return {healed = healed}


func _resolve_stat_modifier(e: GameEvent) -> Dictionary:
	var piece := _target_of(e)
	if piece == null:
		return {}
	var stat: StringName = e.payload.get("stat", &"")
	var op: StringName = e.payload.get("op", &"add")
	var err := PropertyRegistry.validate_modifier(stat, op)
	if err != "":
		push_warning("EffectResolver: " + err)
		return {}
	var target_id: StringName = e.targets[0]
	var value: int = int(e.payload.get("value", 0))
	var before: int = int(piece.get(stat))
	_ensure_base(target_id, stat, piece)
	var mod := StatModifier.make(StringName("mod:%d" % _seq), e.source, target_id,
			stat, op, value, e.payload.get("expiry_on", &""),
			int(e.payload.get("expiry_owner", -1)))
	_seq += 1
	_modifiers.append(mod)
	var after: int = _recompute(target_id, stat)
	piece.set(stat, after)
	if after != before:
		_emit.call(GameEvent.make(&"stat_changed", &"effect_resolver", [target_id], {
			stat = stat, old = before, value = after, base = _base_of(target_id, stat),
			delta = after - before, op = op, modifier_id = mod.id,
		}, e))
	return {modifier_id = mod.id, value = after}


func _resolve_zoc_multiplier(e: GameEvent) -> Dictionary:
	var owner_id: int = int(e.payload.get("owner", -1))
	if owner_id < 0 or owner_id >= _zoc_mult.size():
		return {}
	var mult: int = int(e.payload.get("multiplier", 1))
	if mult < 1:
		mult = 1
	_zoc_mult[owner_id] *= mult
	_emit.call(GameEvent.make(&"zoc_multiplier_changed", &"effect_resolver", [],
			{owner = owner_id, pending = _zoc_mult[owner_id]}, e))
	return {pending = _zoc_mult[owner_id]}


# ---------- 内部 ----------

func _target_of(intent: GameEvent) -> Node2D:
	if intent.targets.is_empty():
		return null
	return _piece_of.call(intent.targets[0]) as Node2D


func _ensure_base(target_id: StringName, stat: StringName, piece: Node2D) -> void:
	if not _bases.has(target_id):
		_bases[target_id] = {}
	var d: Dictionary = _bases[target_id]
	if not d.has(stat):
		d[stat] = int(piece.get(stat))


func _base_of(target_id: StringName, stat: StringName) -> int:
	if not _bases.has(target_id):
		return 0
	var d: Dictionary = _bases[target_id]
	return int(d.get(stat, 0))


func _recompute(target_id: StringName, stat: StringName) -> int:
	var total: int = _base_of(target_id, stat)
	for m in _modifiers:
		if m.target == target_id and m.stat == stat and m.op == &"add":
			total += m.value
	return total
