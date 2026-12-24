class_name EffectRegistry
extends RefCounted

## `CardDef.effect_id` → 效果 handler（注册表）。
##
## handler 只接收纯数据 ctx、返回 intent 事件的数组；**不碰节点、不写 hp** —— 落地归 EffectResolver。
## 新增 effect_id = 写一个 handler（`scripts/effects/card_effect_handlers.gd`）+ 在这里 setup() 注册；
## 核心（game_flow）里不出现卡名 / effect_id 分支。
## 启动期登记一次（GameFlow._ready）；运行中不新增。

var _handlers: Dictionary = {}


func setup() -> void:
	_handlers = {
		&"damage": CardEffectHandlers.Damage.new(),
		&"damage_all_enemies": CardEffectHandlers.DamageAllEnemies.new(),
		&"heal": CardEffectHandlers.Heal.new(),
		&"buff_atk_turn": CardEffectHandlers.BuffAtkTurn.new(),
		&"zoc_multiplier": CardEffectHandlers.ZocMultiplier.new(),
		&"draw": CardEffectHandlers.Draw.new(),
		# 特殊卡（占位效果 / 不进手牌）：注册成 no-op，打出不报缺 handler
		&"crystal": CardEffectHandlers.NoOp.new(),
		&"fatigue": CardEffectHandlers.NoOp.new(),
	}


func has(effect_id: StringName) -> bool:
	return _handlers.has(effect_id)


## 返回 handler 实例（RefCounted）；没有注册 = null。
func get_handler(effect_id: StringName) -> RefCounted:
	return _handlers.get(effect_id, null)
