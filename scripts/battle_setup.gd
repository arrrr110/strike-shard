class_name BattleSetup
extends Node

## 开战装载：读角色对象映射表（CharacterPool，id → CharacterDef）+ 本局卡组构筑
## （RosterDef，每边三格 BuildSlot = 角色 id + 卡组），校验后把 CharacterDef 与构筑格
## 贴到场景里的六个槽位（双方各 3 枚）。
##
## **不改成运行时生成棋子**：M1a 继续用 main.tscn 里摆好的六枚棋子当槽位，
## 每枚棋子用 `slot_index` 表明自己是 0/1/2。等召唤物/构筑页真正需要动态生成时，
## 再升级为"按定义实例化到 Marker2D"。
##
## 顺序：必须排在棋子之后、GameFlow 之前。GameFlow._ready 会扫描 pieces 组；
## 若 BattleSetup 在它之后，第一次 reset 会退回场景默认值。

const PIECES_GROUP := &"pieces"
const DEFAULT_POOL_PATH := "res://data/character_pool.tres"
const DEFAULT_ROSTER_PATH := "res://data/rosters/debug_roster.tres"
const CHARACTER_KIND := 0 # player.gd 的 Kind.CHARACTER
const SLOT_COUNT := 3

@export var pool: CharacterPool
@export var roster: RosterDef


func _ready() -> void:
	# 没在编辑器里手动挂资源时，走默认数据路径（方便调试/探针）。
	if pool == null:
		pool = load(DEFAULT_POOL_PATH)
	if roster == null:
		roster = load(DEFAULT_ROSTER_PATH)

	var errors := apply_roster(pool, roster)
	for e in errors:
		push_error("BattleSetup: " + e)


## 校验 + 装载。纯函数式对外入口：先整体校验，全部通过才写棋子；
## 返回人类可读错误列表，空数组 = 成功或"未配置"。
func apply_roster(pool_arg: CharacterPool, roster_arg: RosterDef) -> PackedStringArray:
	var errors := PackedStringArray()

	# 没配数据是兼容路径：不装载、只警告，让单独加载 player.tscn 的探针继续跑。
	if pool_arg == null or roster_arg == null:
		push_warning("BattleSetup: 角色池或卡组构筑未配置，跳过装载")
		return errors

	var pool_ids := _validate_pool(pool_arg, errors)
	_validate_side("我方", roster_arg.player_builds, pool_ids, errors)
	_validate_side("敌方", roster_arg.enemy_builds, pool_ids, errors)

	var player_pieces: Array = []
	var enemy_pieces: Array = []
	for node in get_tree().get_nodes_in_group(PIECES_GROUP):
		var p := node as RigidBody2D
		if p == null or not is_instance_valid(p):
			continue
		if int(p.get("kind")) != CHARACTER_KIND:
			continue
		var owner_id := int(p.get("owner_id"))
		var slot := int(p.get("slot_index"))
		if slot < 0 or slot >= SLOT_COUNT:
			errors.append("棋子 %s 的 slot_index=%d 越界（应为 0..2）" % [p.name, slot])
			continue
		if owner_id == 0:
			player_pieces.append(p)
		elif owner_id == 1:
			enemy_pieces.append(p)
		else:
			errors.append("棋子 %s 的 owner_id=%d 非法" % [p.name, owner_id])

	var player_slots := _validate_slots(player_pieces, "我方", errors)
	var enemy_slots := _validate_slots(enemy_pieces, "敌方", errors)

	if not errors.is_empty():
		return errors

	_apply_side(player_slots, roster_arg.player_builds, pool_arg, errors)
	_apply_side(enemy_slots, roster_arg.enemy_builds, pool_arg, errors)
	return errors


func _validate_pool(pool_arg: CharacterPool, errors: PackedStringArray) -> Dictionary:
	var ids := {}
	for c in pool_arg.characters:
		if c == null:
			errors.append("角色池里有空定义")
			continue
		if c.id == &"":
			errors.append("角色池里有 id 为空的定义")
			continue
		if ids.has(c.id):
			errors.append("角色池 id 重复：%s" % c.id)
			continue
		ids[c.id] = c
	return ids


func _validate_side(side: String, builds: Array[BuildSlot], pool_ids: Dictionary,
		errors: PackedStringArray) -> void:
	if builds.size() != SLOT_COUNT:
		errors.append("%s卡组构筑必须是 3 格（当前 %d）" % [side, builds.size()])
	var seen := {}
	for i in range(builds.size()):
		var build: BuildSlot = builds[i]
		if build == null:
			errors.append("%s卡组构筑第 %d 格为空" % [side, i])
			continue
		var id := build.character_id
		if id == &"":
			errors.append("%s卡组构筑第 %d 格角色 id 为空" % [side, i])
			continue
		if seen.has(id):
			errors.append("%s卡组构筑角色 id 重复：%s" % [side, id])
			continue
		seen[id] = true
		if not pool_ids.has(id):
			errors.append("%s卡组构筑角色 id 不在角色池：%s" % [side, id])


func _validate_slots(pieces: Array, side: String, errors: PackedStringArray) -> Dictionary:
	var slots := {}
	for p in pieces:
		var slot := int(p.get("slot_index"))
		if slots.has(slot):
			errors.append("%s槽位 %d 重复（%s 与 %s）" % [side, slot, slots[slot].name, p.name])
			continue
		slots[slot] = p
	if slots.size() != SLOT_COUNT:
		errors.append("%s槽位数量 = %d，应为 %d" % [side, slots.size(), SLOT_COUNT])
	return slots


func _apply_side(slots: Dictionary, builds: Array[BuildSlot], pool_arg: CharacterPool,
		errors: PackedStringArray) -> void:
	for i in range(SLOT_COUNT):
		var p := slots.get(i) as RigidBody2D
		if p == null:
			errors.append("槽位 %d 没有棋子" % i)
			continue
		var build := builds[i]
		if build == null:
			errors.append("槽位 %d 的卡组构筑格为空" % i)
			continue
		var def := pool_arg.get_by_id(build.character_id)
		if def == null:
			errors.append("槽位 %d 找不到角色定义：%s" % [i, build.character_id])
			continue
		if not p.has_method(&"apply_character_def"):
			errors.append("棋子 %s 没有 apply_character_def()" % p.name)
			continue
		p.call("apply_character_def", def)
		# 构筑格（角色 id + 卡组）也挂到棋子上：卡牌系统落地后从这里取该角色的卡组。
		p.set(&"build_slot", build)
