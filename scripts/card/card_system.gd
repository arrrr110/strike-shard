class_name CardSystem
extends RefCounted

## 卡牌状态机（C2 2026-12-22；C4 规则补充 2026-12-23）：牌库 / 手牌 / 弃牌 / 疲劳，每方一份。
## 由 `GameFlow` 持有（**不建 autoload**）；费用 `mana` / `mana_max` 仍在 `GameFlow` 上。
##
## 规则（占位值，数据/导出可调；见 design/30-card/PRD.md 2026-12-23 补充）：
##   · 先手方起手 3 张；后手方起手 4 张，且确定换牌后额外获得 1 张「水晶牌」（`crystal`）
##   · 每方自己回合开始抽 1；**手牌上限 5**：超出的新抽牌直接进弃牌堆（结果 outcome = &"burn"）
##   · 牌库抽空后进入疲劳抽卡：每次抽牌 fatigue +1，抽到特殊卡 `fatigue`（不入手牌），
##     立即发 `fatigue_damage(owner, fatigue)`（GameFlow 扣归属方血量；1、2、3……）
##   · 洗牌用注入种子的 RandomNumberGenerator；同种子 = 同一结果（可复现）
##   · 换牌：被换的牌回牌库、重洗，补抽同数量新牌放回原槽位（升序处理）

const DEFAULT_POOL_PATH := "res://data/card_pool.tres"
const DEFAULT_DECK_PATH := "res://data/decks/debug_deck.tres"
const DEFAULT_RNG_SEED := 20261222

const STARTING_HAND := 3
const SECOND_PLAYER_HAND := 4
const DRAW_PER_TURN := 1
const HAND_LIMIT := 5
const CRYSTAL_CARD_ID := &"crystal"
const FATIGUE_CARD_ID := &"fatigue"

## 任意一方的手牌 / 牌库（剩余数）/ 弃牌变化后发（UI 刷新用）
signal state_changed(owner_id: int)
## 牌库空时抽牌 → 疲劳伤害（1、2、3……）；GameFlow 负责扣 owner_hp 并查胜负
signal fatigue_damage(owner_id: int, amount: int)

## 索引 = owner_id（0 我方 / 1 敌方）。元素 = CardDef（不可变定义，可重复引用）
var deck: Array[Array] = [[], []]
var hand: Array[Array] = [[], []]
var discard: Array[Array] = [[], []]
var fatigue: Array[int] = [0, 0]

## 本局先手归属方（0 我方 / 1 敌方）；由 GameFlow 决定后传进 reset_match
var first_owner: int = 0
## 洗牌/抽牌的种子（由 GameFlow 注入；同种子 = 同一串手牌）
var rng_seed: int = DEFAULT_RNG_SEED

var _rng := RandomNumberGenerator.new()
var _pool: CardPool = null
var _deck_def: DeckDef = null
var _crystal_given: Array[bool] = [false, false]


## 加载卡池与临时牌库（数据路径可传参，默认走 data/）。
func setup(pool_path: String = DEFAULT_POOL_PATH, deck_path: String = DEFAULT_DECK_PATH) -> void:
	_pool = load(pool_path) as CardPool
	_deck_def = load(deck_path) as DeckDef
	if _pool == null:
		push_warning("CardSystem：载不到卡池 %s" % pool_path)
	if _deck_def == null:
		push_warning("CardSystem：载不到牌库 %s" % deck_path)


## 开新局：按牌库表重建双方牌库 → 用种子洗牌 → 发起手（先手 3 / 后手 4）。
func reset_match(first_owner_arg: int = 0) -> void:
	first_owner = clampi(first_owner_arg, 0, 1)
	_rng.seed = rng_seed
	_crystal_given = [false, false]
	for o in 2:
		deck[o] = []
		hand[o] = []
		discard[o] = []
		fatigue[o] = 0
		if _deck_def != null:
			for id in _deck_def.card_ids:
				var def: CardDef = _pool.get_by_id(id) if _pool != null else null
				if def != null:
					deck[o].append(def)
				else:
					push_warning("CardSystem：牌库里的卡 id '%s' 不在卡池里，跳过" % String(id))
		_shuffle(deck[o])
	for o in 2:
		var n: int = STARTING_HAND if o == first_owner else SECOND_PLAYER_HAND
		draw_cards(o, n)


## 抽 n 张牌（回合开始抽 1 / 换牌补抽 / 卡牌效果抽牌都走这里）。
## 返回每张的结果（按抽取顺序）：`{card: CardDef, outcome: &"hand" | &"burn" | &"fatigue"}`。
##   · hand    —— 进入手牌
##   · burn    —— 手牌已满（>= HAND_LIMIT）：进弃牌堆，不入手牌
##   · fatigue —— 牌库空：抽到特殊卡 `fatigue`（不入手牌）+ 发 fatigue_damage（递增 1、2、3……）
func draw_cards(owner_id: int, count: int) -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	if owner_id < 0 or owner_id >= 2:
		return results
	for i in count:
		if deck[owner_id].is_empty():
			fatigue[owner_id] += 1
			fatigue_damage.emit(owner_id, fatigue[owner_id])
			results.append({"card": _special(FATIGUE_CARD_ID), "outcome": &"fatigue"})
			continue
		var card: CardDef = deck[owner_id].pop_back()
		if hand[owner_id].size() >= HAND_LIMIT:
			discard[owner_id].append(card)
			results.append({"card": card, "outcome": &"burn"})
		else:
			hand[owner_id].append(card)
			results.append({"card": card, "outcome": &"hand"})
	state_changed.emit(owner_id)
	return results


## 换牌（选牌期确定时调用）：把 marked_indices 指向的手牌放回牌库、重洗，
## 再从牌库顶补抽同数量新牌放回原槽位。返回补入的新牌（升序）：
## `[{index: int, card: CardDef}]`。空列表 = 没换。
func mulligan_replace(owner_id: int, marked_indices: Array[int]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if owner_id < 0 or owner_id >= 2:
		return out
	var n := hand[owner_id].size()
	var marked := {}
	var sorted_idx: Array[int] = []
	for idx in marked_indices:
		if idx >= 0 and idx < n and not marked.has(idx):
			marked[idx] = true
			sorted_idx.append(idx)
	sorted_idx.sort()
	if sorted_idx.is_empty():
		return out
	# 记下被换掉的牌，放回牌库
	var removed: Array[CardDef] = []
	for idx in sorted_idx:
		removed.append(hand[owner_id][idx])
	for c in removed:
		deck[owner_id].append(c)
	_shuffle(deck[owner_id])
	# 按原槽位重建手牌
	var repl: Dictionary = {}
	for idx in sorted_idx:
		if deck[owner_id].is_empty():
			break # 极端情况：牌库没牌可补；该槽位丢弃（正常 16 张牌库不会发生）
		var new_card: CardDef = deck[owner_id].pop_back()
		repl[idx] = new_card
		out.append({"index": idx, "card": new_card})
	var new_hand: Array = []
	for i in n:
		if marked.has(i):
			if repl.has(i):
				new_hand.append(repl[i])
		else:
			new_hand.append(hand[owner_id][i])
	hand[owner_id] = new_hand
	state_changed.emit(owner_id)
	return out


## 选牌期确认：后手方追加 1 张「水晶牌」（`crystal`）；先手方无。只发一次。
func confirm_mulligan(owner_id: int) -> void:
	if owner_id < 0 or owner_id >= 2:
		return
	if owner_id == first_owner or _crystal_given[owner_id]:
		return
	_crystal_given[owner_id] = true
	var c := _special(CRYSTAL_CARD_ID)
	if c != null:
		hand[owner_id].append(c)
		state_changed.emit(owner_id)


## 从手牌移出第 index 张并放进弃牌堆（出牌流转；费用由 GameFlow 扣）。
func remove_from_hand(owner_id: int, index: int) -> bool:
	if owner_id < 0 or owner_id >= 2:
		return false
	if index < 0 or index >= hand[owner_id].size():
		return false
	var card: CardDef = hand[owner_id][index]
	hand[owner_id].remove_at(index)
	discard[owner_id].append(card)
	state_changed.emit(owner_id)
	return true


func hand_size(owner_id: int) -> int:
	return hand[owner_id].size() if owner_id >= 0 and owner_id < 2 else 0


func deck_size(owner_id: int) -> int:
	return deck[owner_id].size() if owner_id >= 0 and owner_id < 2 else 0


func discard_size(owner_id: int) -> int:
	return discard[owner_id].size() if owner_id >= 0 and owner_id < 2 else 0


func _special(id: StringName) -> CardDef:
	return _pool.get_by_id(id) if _pool != null else null


## Fisher-Yates（用自己的 `_rng`；Godot 的 Array.shuffle() 走全局 RNG，不可复现）
func _shuffle(arr: Array) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := _rng.randi_range(0, i)
		var tmp: Variant = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp
