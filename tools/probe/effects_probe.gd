extends SceneTree

## C3 效果 / 事件探针（2026-12-24）：
## 事件 closed set 与校验、回合边界事件、三类卡牌效果（指向 / 非指向 / 特殊）、
## 目标合法性、0 血进池 / 致死溢出、StatModifier 到期还原、ZOC 倍率（只认己方下一次）、
## 抽牌事件（含满手 burn）、cue / Vfx、reset_match 清零。
##
## 直接调规则层入口（不依赖棋盘摆法、不写死数值 —— 血量 / 攻击力从棋子现读）。
## 跑法：`bash tools/verify.sh`（已登记进默认回归）。

const MAIN := "res://sences/main.tscn"
const TURN_START := 0
const PLAYER_TURN := 1
const MOTION := 2
const TURN_END := 3
const ENEMY_TURN := 4

var _scene: Node = null
var _flow: Node = null
var _cs: Variant = null
var _log: Variant = null
var _resolver: Variant = null
var _vfx: Node = null
var _camera: Node = null
var _pool: CardPool = null
var _fails: Array[String] = []
var _f := 0
var _ran := false


func _initialize() -> void:
	_scene = load(MAIN).instantiate()
	(_scene.get_node("GameFlow") as Node).set("force_first_owner", 0)
	root.add_child(_scene)
	_flow = _scene.get_node("GameFlow")
	_vfx = _scene.get_node_or_null("Vfx")
	_camera = _scene.get_node_or_null("ShakeCamera")
	_pool = load("res://data/card_pool.tres")
	var bot := _scene.get_node_or_null("EnemyBot")
	if bot != null:
		bot.set_process(false)
	print("== 效果 / 事件探针（C3 2026-12-24）==")


func _process(_delta: float) -> bool:
	_f += 1
	if _f < 3:
		return false
	if not _ran:
		_ran = true
		_run()
		_report()
		return true
	return true


func _check(ok: bool, what: String) -> void:
	print(("  [ok]   " if ok else "  [FAIL] ") + what)
	if not ok:
		_fails.append(what)


func _go(p: int, from: int) -> void:
	_flow.set("phase", p)
	_flow.call("_enter", p, from)


func _pieces_of(owner_id: int) -> Array:
	var out: Array = []
	for n in get_nodes_in_group(&"pieces"):
		var p := n as RigidBody2D
		if p != null and is_instance_valid(p) and int(p.owner_id) == owner_id:
			out.append(p)
	out.sort_custom(func(a, b): return int(a.slot_index) < int(b.slot_index))
	return out


func _force_hand(ids: Array) -> bool:
	var cards: Array = []
	for id in ids:
		var def: CardDef = _pool.get_by_id(StringName(id))
		if def == null:
			return false
		cards.append(def)
	_cs.hand[0] = cards
	_flow.call("_refresh_card_ui")
	return true


## 干净的一套「我方行动回合」：reset → 跳选牌 → 进 PLAYER_TURN（回合开始事件已发完）→ 法力拉满 → 清日志。
func _fresh_turn() -> void:
	_flow.reset_match()
	_flow.call("debug_skip_mulligan", 0)
	_go(PLAYER_TURN, TURN_START)
	_flow.mana[0] = 10
	_log.clear()


func _events(type: StringName) -> Array:
	return _log.of_type(type)


func _last(type: StringName) -> Variant:
	return _log.last(type)


func _vfx_count(hframes: int = -1) -> int:
	if _vfx == null:
		return 0
	var n := 0
	for c in _vfx.get_children():
		var s := c as Sprite2D
		if s == null or s.is_queued_for_deletion():
			continue
		if hframes < 0 or s.hframes == hframes:
			n += 1
	return n


func _place(p: RigidBody2D, at: Vector2) -> void:
	p.linear_velocity = Vector2.ZERO
	p.angular_velocity = 0.0
	p.global_position = at
	p.rotation = 0.0


## 摆一个 3 人围攻局：攻击方 3 枚围住对方 slot `target_slot` 的棋子（同 vfx_probe 的摆位）
## 并完成 `_start_zoc_check()`（WINDUP）。`_actor` = 攻击方 slot0。
func _setup_siege(attacker_owner: int, target_slot: int = 0) -> void:
	var atk_side: Array = _pieces_of(attacker_owner)
	var def_side: Array = _pieces_of(1 - attacker_owner)
	_place(atk_side[0], Vector2(300, 260))
	_place(atk_side[1], Vector2(240, 220))
	_place(atk_side[2], Vector2(360, 220))
	_place(def_side[target_slot], Vector2(300, 200))
	for i in range(def_side.size()):
		if i == target_slot:
			continue
		_place(def_side[i], Vector2(600.0, 40.0 + 40.0 * float(i)))
	_flow.set("_actor", atk_side[0])
	_flow.call("_start_zoc_check")


func _run() -> void:
	# GameFlow._ready 此时已跑完，再取它持有的对象（_initialize 里还太早）
	_cs = _flow.get("_card_system")
	_log = _flow.call("battle_log")
	_resolver = _flow.get("_effect_resolver")
	_run_registry()
	_run_turn_events()
	_run_strike()
	_run_target_legality()
	_run_volley()
	_run_mend()
	_run_inspire()
	_run_command()
	_run_insight()
	_run_special_and_misc()
	_run_cue_and_reset()


# ---------- 事件 closed set / 校验 ----------

func _run_registry() -> void:
	print("\n-- 事件 closed set / 校验 --")
	var must_have: Array = [
		&"turn_started", &"turn_ended", &"card_played",
		&"damage_intent", &"heal_intent", &"stat_modifier_intent",
		&"zoc_multiplier_intent", &"draw_intent",
		&"damage_applied", &"hp_zero_reached", &"pending_routed", &"hp_healed",
		&"stat_changed", &"stat_reverted", &"zoc_multiplier_changed",
		&"card_drawn", &"card_discarded", &"mana_changed", &"cue",
	]
	var missing: Array = []
	for t in must_have:
		if not EventRegistry.has(t):
			missing.append(t)
	_check(missing.is_empty(), "必须注册的事件全在 EventRegistry.types()（缺 %s）" % str(missing))

	_check(EventRegistry.validate(GameEvent.make(&"turn_started", &"game_flow", [], {owner = 0})) == "",
			"合法样例通过校验（turn_started）")
	_check(EventRegistry.validate(GameEvent.make(&"cue", &"game_flow", [],
			{key = &"slash", from = Vector2.ZERO, to = Vector2.ONE})) == "",
			"合法 cue slash 通过校验")
	_check(EventRegistry.validate(GameEvent.make(&"nope_not_registered")) != "",
			"未注册事件类型校验失败")
	_check(EventRegistry.validate(GameEvent.make(&"turn_started", &"game_flow", [], {owner = "x"})) != "",
			"payload 字段类型错误校验失败")
	_check(EventRegistry.validate(GameEvent.make(&"turn_started", &"game_flow", [],
			{owner = 0, extra = 1})) != "", "payload 未声明字段校验失败")
	_check(EventRegistry.validate(GameEvent.make(&"cue", &"game_flow", [], {key = &"bogus"})) != "",
			"未注册 cue 演出键校验失败")
	_check(EventRegistry.validate(GameEvent.make(&"cue", &"game_flow", [], {key = &"slash"})) != "",
			"cue slash 缺 from/to 校验失败")

	var err_before: int = _log.errors.size()
	var bad_ok: bool = _flow.emit_event(GameEvent.make(&"nope_not_registered"))
	_check(not bad_ok, "emit_event(未注册事件) 返回 false")
	_check(_log.errors.size() == err_before + 1, "未注册事件记入 BattleLog.errors")
	_check(not _log.has_type(&"nope_not_registered"), "未注册事件不进事件流水")
	_log.errors.clear()


# ---------- 回合边界事件 ----------

func _run_turn_events() -> void:
	print("\n-- 回合边界事件（turn_started / turn_ended / mana_changed / card_drawn）--")
	_flow.call("debug_skip_mulligan", 0)
	_log.clear()
	_go(PLAYER_TURN, TURN_START)
	var ts: Array = _events(&"turn_started")
	_check(ts.size() == 1 and int(ts[0].payload["owner"]) == 0, "进入 PLAYER_TURN：turn_started{owner:0} 恰一次")
	var mc: Variant = _last(&"mana_changed")
	var cd: Array = _events(&"card_drawn")
	_check(mc != null and int(mc.payload["owner"]) == 0 and int(mc.payload["mana"]) == 1
			and int(mc.payload["mana_max"]) == 1, "回合开始发 mana_changed{owner:0, mana:1}")
	_check(cd.size() == 1 and int(cd[0].payload["owner"]) == 0
			and cd[0].payload["outcome"] == &"hand", "回合开始抽 1 张 → card_drawn{owner:0, outcome:hand}")
	var i_ts: int = _log.events.find(ts[0]) if ts.size() > 0 else -1
	var i_mc: int = _log.events.find(mc) if mc != null else -1
	var i_cd: int = _log.events.find(cd[0]) if cd.size() > 0 else -1
	_check(i_ts >= 0 and i_mc > i_ts and i_cd > i_mc,
			"顺序：turn_started → mana_changed → card_drawn")

	# MOTION 回访枢纽：不重复发 turn_started / mana_changed / card_drawn
	_log.clear()
	_go(PLAYER_TURN, MOTION)
	_check(_events(&"turn_started").is_empty() and _events(&"mana_changed").is_empty()
			and _events(&"card_drawn").is_empty(),
			"MOTION 回访枢纽不重复发 turn_started / mana_changed / card_drawn")

	# 我方回合结束：PLAYER_TURN → TURN_END 发 turn_ended(0)
	_log.clear()
	_go(TURN_END, PLAYER_TURN)
	var te0: Array = _events(&"turn_ended")
	_check(te0.size() == 1 and int(te0[0].payload["owner"]) == 0,
			"TURN_END(from PLAYER_TURN)：turn_ended{owner:0}")

	# 敌方回合开始：ENEMY_TURN(from TURN_END) → turn_started(1) + mana + draw
	_log.clear()
	_go(ENEMY_TURN, TURN_END)
	var ts1: Array = _events(&"turn_started")
	_check(ts1.size() == 1 and int(ts1[0].payload["owner"]) == 1, "进入 ENEMY_TURN：turn_started{owner:1}")
	_check(_events(&"mana_changed").size() == 1 and _events(&"card_drawn").size() == 1,
			"敌方回合开始同样发 mana_changed + card_drawn")
	_log.clear()
	_go(ENEMY_TURN, MOTION)
	_check(_events(&"turn_started").is_empty(), "MOTION 回访 ENEMY_TURN 不重复发 turn_started")
	_log.clear()
	_go(TURN_START, ENEMY_TURN)
	var te1: Array = _events(&"turn_ended")
	_check(te1.size() == 1 and int(te1[0].payload["owner"]) == 1,
			"TURN_START(from ENEMY_TURN)：turn_ended{owner:1}")

	# reset_match 清日志 / errors
	var bad: bool = _flow.emit_event(GameEvent.make(&"nope_not_registered"))
	_check(not bad and not _log.errors.is_empty(), "（准备）未注册事件进 errors")
	_flow.reset_match()
	_check(_log.events.is_empty() and _log.errors.is_empty(), "reset_match 后事件流水与 errors 清空")


# ---------- strike（指向 · 敌方） ----------

func _run_strike() -> void:
	print("\n-- strike（指向 · 敌方）：card_played → damage_intent → damage_applied --")
	_fresh_turn()
	var foes: Array = _pieces_of(1)
	var e0: RigidBody2D = foes[0]
	var e1: RigidBody2D = foes[1]
	var e2: RigidBody2D = foes[2]
	var a0: RigidBody2D = _pieces_of(0)[0]
	var hp0: int = e0.hp
	var eid0: StringName = _flow.piece_id_of(e0)
	_check(hp0 > 10, "敌方棋子血量可测（hp=%d）" % hp0)
	_force_hand([&"strike"])
	_log.clear()
	var ok: bool = _flow.play_card(0, e0)
	_check(ok, "play_card(0, enemy_piece) 返回 true")
	_check(e0.hp == hp0 - 10, "目标 −10（%d → %d）" % [hp0, e0.hp])
	var cp: Variant = _last(&"card_played")
	var di: Variant = _last(&"damage_intent")
	var da: Variant = _last(&"damage_applied")
	_check(cp != null and int(cp.payload["owner"]) == 0 and cp.payload["card_id"] == &"strike"
			and cp.targets.size() == 1 and cp.targets[0] == eid0,
			"card_played{owner:0, card_id:strike, targets:[目标 id]}")
	_check(di != null and di.source == &"card:strike" and di.targets[0] == eid0
			and int(di.payload["amount"]) == 10 and di.payload["source_kind"] == &"card"
			and int(di.payload["source_owner"]) == 0 and di.cause == cp,
			"damage_intent{amount:10, source_kind:card, source_owner:0}，cause = card_played")
	_check(da != null and da.source == &"effect_resolver" and da.targets[0] == eid0
			and int(da.payload["amount"]) == 10 and int(da.payload["dealt"]) == 10
			and int(da.payload["absorbed"]) == 10 and da.payload["lethal"] == false
			and da.payload["routed_to_pending"] == false and da.payload["source_kind"] == &"card"
			and da.payload["at"] is Vector2 and da.cause == di,
			"damage_applied{amount:10, dealt:10, absorbed:10, lethal:false, routed:false, at 快照}，cause = damage_intent")
	_check(_events(&"hp_zero_reached").is_empty() and _events(&"pending_routed").is_empty(),
			"未致死 / 未进池 → 不发 hp_zero_reached / pending_routed")
	var disc: Array = _events(&"card_discarded")
	_check(disc.size() == 1 and disc[0].payload["reason"] == &"played", "card_discarded{reason:played}")
	_check(int(_flow.mana[0]) == 9, "扣 1 费（10 → 9）")
	_check(_cs.hand[0].is_empty() and _cs.discard[0][-1].id == &"strike", "移出手牌、进弃牌堆")
	_check(_camera != null and not _camera.is_shaking(), "卡牌伤害不抖屏（只有碰撞 / ZOC 才抖）")
	_check(_log.errors.is_empty(), "本段无错误")

	print("\n-- strike → 0 血目标：伤害进待结算池 --")
	_flow.mana[0] = 10
	e1.hp = 0
	var pending_before: int = int(_flow.owner_pending_damage[1])
	_vfx.call("clear")
	_force_hand([&"strike"])
	_log.clear()
	ok = _flow.play_card(0, e1)
	var eid1: StringName = _flow.piece_id_of(e1)
	_check(ok and e1.hp == 0, "打到 0 血目标：hp 仍是 0")
	_check(int(_flow.owner_pending_damage[1]) == pending_before + 10,
			"伤害进敌方待结算池（%d → %d）" % [pending_before, int(_flow.owner_pending_damage[1])])
	var da1: Variant = _last(&"damage_applied")
	var pr: Variant = _last(&"pending_routed")
	_check(da1 != null and da1.payload["routed_to_pending"] == true and da1.payload["lethal"] == false
			and int(da1.payload["dealt"]) == 10 and int(da1.payload["absorbed"]) == 0,
			"damage_applied{routed_to_pending:true, lethal:false, dealt:10, absorbed:0}")
	_check(pr != null and pr.targets[0] == eid1 and int(pr.payload["owner"]) == 1
			and int(pr.payload["amount"]) == 10 and pr.cause == da1 and pr.payload["at"] is Vector2,
			"pending_routed{owner:1, amount:10}，cause = damage_applied")
	_check(_events(&"hp_zero_reached").is_empty(), "已 0 血不再发 hp_zero_reached")
	_check(_vfx_count(9) == 1, "进池时放 1 条 9 帧爆炸")

	print("\n-- strike → 致死（溢出丢弃）：hp 5 −10 → absorbed 5 + hp_zero_reached --")
	_flow.mana[0] = 10
	e2.hp = 5
	pending_before = int(_flow.owner_pending_damage[1])
	_vfx.call("clear")
	_force_hand([&"strike"])
	_log.clear()
	ok = _flow.play_card(0, e2)
	_check(ok and e2.hp == 0, "打到 0 血（hp 5 → 0）")
	_check(int(_flow.owner_pending_damage[1]) == pending_before, "造成 0 血那一下不进待结算池")
	var da2: Variant = _last(&"damage_applied")
	var hz: Variant = _last(&"hp_zero_reached")
	_check(da2 != null and da2.payload["lethal"] == true and da2.payload["routed_to_pending"] == false
			and int(da2.payload["dealt"]) == 5 and int(da2.payload["absorbed"]) == 5
			and int(da2.payload["amount"]) == 10,
			"damage_applied{amount:10, dealt:5, absorbed:5, lethal:true}")
	_check(hz != null and hz.targets[0] == _flow.piece_id_of(e2) and hz.cause == da2
			and hz.payload["at"] is Vector2, "hp_zero_reached，cause = damage_applied")
	_check(_vfx_count(9) == 1, "致死时放 1 条 9 帧爆炸")


# ---------- 目标合法性 ----------

func _run_target_legality() -> void:
	print("\n-- 目标合法性：不传 / 非法目标 → false 且不扣费不动手牌；any_piece 可指敌我 --")
	_fresh_turn()
	var foes: Array = _pieces_of(1)
	var allies: Array = _pieces_of(0)
	var a0: RigidBody2D = allies[0]
	_force_hand([&"strike", &"spark"])
	_log.clear()
	var h_before: int = _cs.hand[0].size()
	var ok: bool = _flow.play_card(0) # 没带目标
	_check(not ok and _cs.hand[0].size() == h_before and int(_flow.mana[0]) == 10
			and _log.events.is_empty(), "指向型不传目标 → false，手牌 / 费用 / 事件都不动")
	# 非法目标：inspire 仍是 ally_piece → 指敌方非法
	_force_hand([&"inspire"])
	ok = _flow.play_card(0, foes[0])
	_check(not ok and _cs.hand[0].size() == 1 and _log.events.is_empty(),
			"inspire（ally_piece）指向敌方 → false，不消耗")
	_force_hand([&"strike", &"spark"])
	ok = _flow.play_card(0, &"piece:9:9")
	_check(not ok and _cs.hand[0].size() == 2 and _log.events.is_empty(), "不存在的目标 id → false")

	# 合法目标集合：any_piece = 全部 6 枚（含 0 血）
	foes[2].hp = 0
	var card_strike: CardDef = _pool.get_by_id(&"strike")
	var ids: Array = _flow.call("_legal_target_ids", card_strike, 0)
	_check(ids.size() == 6 and ids.has(_flow.piece_id_of(foes[2]))
			and ids.has(_flow.piece_id_of(a0)),
			"strike（any_piece）合法目标 = 全部 6 枚（含 0 血）")
	# 伤害卡 any_piece：可指向友方
	var a0_hp: int = a0.hp
	ok = _flow.play_card(0, a0)
	_check(ok and a0.hp == a0_hp - 10, "strike 指向友方（any_piece）→ true 且 −10")

	# spark（0 费）在 0 水晶时带目标可打出
	_flow.mana[0] = 0
	var ha: Array = _cs.hand[0]
	_check(ha.size() == 1 and ha[0].id == &"spark", "余下 spark")
	ok = _flow.play_card(0, foes[0])
	_check(ok and int(_flow.mana[0]) == 0, "spark（0 费）带目标可打出、费用不变")


# ---------- volley（非指向） ----------

func _run_volley() -> void:
	print("\n-- volley（非指向）：逐目标 damage_intent，0 血进池 / 致死溢出各自独立 --")
	_fresh_turn()
	var foes: Array = _pieces_of(1)
	var e0: RigidBody2D = foes[0]
	var e1: RigidBody2D = foes[1]
	var e2: RigidBody2D = foes[2]
	e0.hp = 10
	e1.hp = 0
	e2.hp = 4
	_flow.owner_pending_damage[1] = 0
	_vfx.call("clear")
	_force_hand([&"volley"])
	_log.clear()
	var ok: bool = _flow.play_card(0)
	_check(ok, "play_card(0)（volley 非指向）→ true")
	_check(e0.hp == 5, "e0 10 → 5")
	_check(e1.hp == 0 and int(_flow.owner_pending_damage[1]) == 5, "e1 已 0 血 → 进池 5")
	_check(e2.hp == 0, "e2 4 → 0（致死）")
	_check(int(_flow.owner_pending_damage[1]) == 5, "致死那一下不额外进池（池仍 5）")
	var intents: Array = _events(&"damage_intent")
	var t0: StringName = _flow.piece_id_of(e0)
	var t1: StringName = _flow.piece_id_of(e1)
	var t2: StringName = _flow.piece_id_of(e2)
	_check(intents.size() == 3 and int(intents[0].payload["amount"]) == 5,
			"3 条 damage_intent（每条 amount 5）")
	_check(intents.size() == 3 and intents[0].targets[0] == t0 and intents[1].targets[0] == t1
			and intents[2].targets[0] == t2, "intents 按 slot 顺序（e0 → e1 → e2）")
	var app: Array = _events(&"damage_applied")
	_check(app.size() == 3 and app[0].payload["routed_to_pending"] == false
			and app[1].payload["routed_to_pending"] == true and app[2].payload["lethal"] == true,
			"3 条 damage_applied 各自结果正确")
	_check(_events(&"pending_routed").size() == 1 and _events(&"hp_zero_reached").size() == 1,
			"pending_routed ×1 + hp_zero_reached ×1")
	_check(_vfx_count(9) == 2, "爆炸 2 条（e1 进池 + e2 致死）")


# ---------- mend（指向 · 己方） ----------

func _run_mend() -> void:
	print("\n-- mend（指向 · 己方）：治疗夹顶、可治 0 血、满血合法但回复 0、敌方不可选 --")
	_fresh_turn()
	var allies: Array = _pieces_of(0)
	var a0: RigidBody2D = allies[0]
	var a1: RigidBody2D = allies[1]
	var a2: RigidBody2D = allies[2]
	a0.hp = 50
	a1.hp = a1.max_hp - 10
	a2.hp = 0
	_flow.mana[0] = 10
	_force_hand([&"mend"])
	_log.clear()
	var ok: bool = _flow.play_card(0, a0)
	var hh: Variant = _last(&"hp_healed")
	_check(ok and a0.hp == 65, "a0 50 → 65")
	_check(hh != null and int(hh.payload["amount"]) == 15 and int(hh.payload["requested"]) == 15
			and hh.cause == _last(&"heal_intent") and hh.payload["at"] is Vector2,
			"hp_healed{amount:15, requested:15}，cause = heal_intent")

	_force_hand([&"mend"])
	_flow.mana[0] = 10
	_log.clear()
	ok = _flow.play_card(0, a1)
	hh = _last(&"hp_healed")
	_check(ok and a1.hp == a1.max_hp and hh != null and int(hh.payload["amount"]) == 10
			and int(hh.payload["requested"]) == 15, "a1 回复夹到 max_hp（healed 10 / requested 15）")

	_force_hand([&"mend"])
	_flow.mana[0] = 10
	_log.clear()
	ok = _flow.play_card(0, a2)
	hh = _last(&"hp_healed")
	_check(ok and a2.hp == 15 and hh != null and int(hh.payload["amount"]) == 15, "0 血友方 → 15（可治）")

	_force_hand([&"mend"])
	_flow.mana[0] = 10
	_log.clear()
	var hp_full: int = a0.max_hp
	a0.hp = hp_full
	ok = _flow.play_card(0, a0)
	_check(ok and a0.hp == hp_full and _events(&"hp_healed").is_empty()
			and _cs.discard[0][-1].id == &"mend",
			"满血目标合法；实际回复 0（不发 hp_healed），牌照常弃掉")

	# 治疗卡 any_piece：可指向敌方
	_force_hand([&"mend"])
	_flow.mana[0] = 10
	var foe0: RigidBody2D = _pieces_of(1)[0]
	foe0.hp = 50
	ok = _flow.play_card(0, foe0)
	_check(ok and foe0.hp == 65, "mend 指向敌方（any_piece）合法 → 50 → 65")


# ---------- inspire（指向 · 己方） ----------

func _run_inspire() -> void:
	print("\n-- inspire（指向 · 己方）：atk +5 本回合 → turn_ended 后还原 --")
	_fresh_turn()
	var a0: RigidBody2D = _pieces_of(0)[0]
	var atk_base: int = a0.atk
	_force_hand([&"inspire"])
	_log.clear()
	var ok: bool = _flow.play_card(0, a0)
	var sc: Variant = _last(&"stat_changed")
	_check(ok and a0.atk == atk_base + 5, "atk %d → %d" % [atk_base, a0.atk])
	_check(sc != null and sc.targets[0] == _flow.piece_id_of(a0) and sc.payload["stat"] == &"atk"
			and int(sc.payload["old"]) == atk_base and int(sc.payload["value"]) == atk_base + 5
			and int(sc.payload["base"]) == atk_base and int(sc.payload["delta"]) == 5
			and sc.payload["op"] == &"add" and sc.payload["modifier_id"] == &"mod:0",
			"stat_changed{stat:atk, old:%d, value:%d, base:%d, delta:5, op:add}" % [
				atk_base, atk_base + 5, atk_base])
	_check(_resolver.modifiers().size() == 1, "EffectResolver.modifiers() 1 条")
	_resolver.expire(&"turn_end", 1)
	_check(a0.atk == atk_base + 5, "expire(turn_end, owner=1) 不动 owner 0 的修正")
	_log.clear()
	_go(TURN_END, PLAYER_TURN)
	var rev: Variant = _last(&"stat_reverted")
	var te_idx: int = _log.events.find(_last(&"turn_ended"))
	var rv_idx: int = _log.events.find(rev)
	_check(a0.atk == atk_base and _resolver.modifiers().is_empty(),
			"turn_ended 后 atk 回到 %d、修正清空" % atk_base)
	_check(rev != null and rev.targets[0] == _flow.piece_id_of(a0)
			and int(rev.payload["old"]) == atk_base + 5 and int(rev.payload["value"]) == atk_base
			and int(rev.payload["delta"]) == -5 and rev.payload["modifier_id"] == &"mod:0",
			"stat_reverted{old:atk+5, value:atk, delta:-5}")
	_check(te_idx >= 0 and rv_idx > te_idx, "顺序：turn_ended → stat_reverted")

	print("\n-- inspire 的攻击力进入 ZOC 合计 --")
	_fresh_turn()
	_setup_siege(0, 0)
	var zoc_base: int = int(_flow.get("_zoc_damage"))
	_camera.stop()
	_fresh_turn()
	var a_i: RigidBody2D = _pieces_of(0)[0]
	_force_hand([&"inspire"])
	ok = _flow.play_card(0, a_i)
	_setup_siege(0, 0)
	var zoc_after: int = int(_flow.get("_zoc_damage"))
	_check(ok and zoc_after == zoc_base + 5,
			"激励后 ZOC 合计 = 基准 + 5（%d → %d）" % [zoc_base, zoc_after])
	_camera.stop()


# ---------- command（号令 · ZOC 倍率） ----------

func _run_command() -> void:
	print("\n-- command（号令）：只翻倍己方下一次 ZOC 结算，结算后清除 --")
	_fresh_turn()
	_setup_siege(0, 0)
	var zoc_base: int = int(_flow.get("_zoc_damage"))
	_check(_flow.call("zoc_target") != null and zoc_base > 0, "围攻局成立（ZOC 基准伤害 %d）" % zoc_base)

	_fresh_turn()
	_force_hand([&"command"])
	_log.clear()
	var ok: bool = _flow.play_card(0)
	_check(ok, "play_card(command) → true")
	var zi: Variant = _last(&"zoc_multiplier_intent")
	var zc: Variant = _last(&"zoc_multiplier_changed")
	_check(zi != null and int(zi.payload["owner"]) == 0 and int(zi.payload["multiplier"]) == 2
			and zi.cause == _last(&"card_played"), "zoc_multiplier_intent{owner:0, multiplier:2}")
	_check(zc != null and int(zc.payload["owner"]) == 0 and int(zc.payload["pending"]) == 2,
			"zoc_multiplier_changed{pending:2}")
	_check(int(_resolver.zoc_multiplier_pending(0)) == 2
			and int(_resolver.zoc_multiplier_pending(1)) == 1,
			"待发倍率只在 owner 0：pending(0)=2 / pending(1)=1")

	var target: RigidBody2D = _pieces_of(1)[0]
	target.hp = 200
	_setup_siege(0, 0)
	var zd: int = int(_flow.get("_zoc_damage"))
	_check(zd == zoc_base, "start_zoc_check 的 _zoc_damage 仍是原始和（%d）" % zd)
	_flow.call("_strike_zoc")
	_check(200 - target.hp == zoc_base * 2, "实际扣血 = 基准 × 2（%d）" % (zoc_base * 2))
	var di2: Variant = _last(&"damage_intent")
	var da3: Variant = _last(&"damage_applied")
	_check(di2 != null and int(di2.payload["amount"]) == zoc_base * 2
			and int(di2.payload["multiplier"]) == 2 and di2.payload["source_kind"] == &"zoc",
			"damage_intent{amount:%d, multiplier:2, source_kind:zoc}" % (zoc_base * 2))
	_check(da3 != null and int(da3.payload["dealt"]) == zoc_base * 2
			and int(da3.payload["multiplier"]) == 2,
			"damage_applied{dealt:%d, multiplier:2}" % (zoc_base * 2))
	_check(int(_resolver.zoc_multiplier_pending(0)) == 1, "结算后倍率清除（pending 回 1）")
	var zcs: Array = _events(&"zoc_multiplier_changed")
	_check(zcs.size() == 2 and int(zcs[0].payload["pending"]) == 2 and int(zcs[1].payload["pending"]) == 1,
			"zoc_multiplier_changed 先 2 后 1")
	_camera.stop()

	target.hp = 200
	_setup_siege(0, 0)
	_flow.call("_strike_zoc")
	_check(200 - target.hp == zoc_base, "下一次 ZOC 回到 1×（−%d）" % zoc_base)
	_camera.stop()

	print("\n-- 号令只认己方：敌方 ZOC 不翻倍、不消耗 owner 0 的待发倍率 --")
	_fresh_turn()
	_force_hand([&"command"])
	ok = _flow.play_card(0)
	var ally_target: RigidBody2D = _pieces_of(0)[0]
	ally_target.hp = 200
	_setup_siege(1, 0)
	var enemy_base: int = int(_flow.get("_zoc_damage"))
	_flow.call("_strike_zoc")
	_check(200 - ally_target.hp == enemy_base, "敌方 ZOC 按 1× 结算（−%d）" % enemy_base)
	_check(int(_resolver.zoc_multiplier_pending(0)) == 2, "owner 0 的待发倍率不被消耗（仍 2）")
	_camera.stop()

	print("\n-- 号令叠加 / 不消耗 / 跨回合 --")
	_fresh_turn()
	_force_hand([&"command", &"command"])
	_flow.mana[0] = 10
	ok = _flow.play_card(0) and _flow.play_card(0)
	_check(ok and int(_resolver.zoc_multiplier_pending(0)) == 4, "两次号令 → pending 4（×2→×4）")
	_camera.stop()

	_fresh_turn()
	_force_hand([&"command"])
	ok = _flow.play_card(0)
	_flow.set("_actor", null)
	_flow.call("_start_zoc_check")
	_check(_flow.call("zoc_target") == null, "无 ZOC 目标")
	_flow.call("_strike_zoc")
	_check(int(_resolver.zoc_multiplier_pending(0)) == 2, "没有 ZOC 结算 → 倍率仍在（pending 2）")

	_fresh_turn()
	_force_hand([&"command"])
	ok = _flow.play_card(0)
	_go(TURN_END, PLAYER_TURN)
	_check(int(_resolver.zoc_multiplier_pending(0)) == 2, "turn_ended(0) 后 pending 仍为 2")

	print("\n-- 号令 + 0 血目标：×2 的伤害进待结算池 --")
	_fresh_turn()
	_force_hand([&"command"])
	ok = _flow.play_card(0)
	var tgt0: RigidBody2D = _pieces_of(1)[0]
	tgt0.hp = 0
	_flow.owner_pending_damage[1] = 0
	_setup_siege(0, 0)
	var zd0: int = int(_flow.get("_zoc_damage"))
	_flow.call("_strike_zoc")
	_check(int(_flow.owner_pending_damage[1]) == zd0 * 2 and tgt0.hp == 0,
			"0 血目标：进池 %d（= 基准 %d × 2）" % [zd0 * 2, zd0])
	_camera.stop()


# ---------- insight（抽牌） ----------

func _run_insight() -> void:
	print("\n-- insight：抽 2 张 → draw_intent → card_drawn ×2 --")
	_fresh_turn()
	_force_hand([&"insight"])
	var deck_before: int = _cs.deck[0].size()
	_log.clear()
	var ok: bool = _flow.play_card(0)
	_check(ok, "play_card(insight) → true")
	_check(_cs.hand[0].size() == 2 and _cs.deck[0].size() == deck_before - 2,
			"手牌 0 → 2，牌库 −2")
	var dr: Variant = _last(&"draw_intent")
	_check(dr != null and int(dr.payload["owner"]) == 0 and int(dr.payload["count"]) == 2
			and dr.cause == _last(&"card_played"), "draw_intent{owner:0, count:2}")
	var draws: Array = _events(&"card_drawn")
	_check(draws.size() == 2 and draws[0].payload["outcome"] == &"hand"
			and draws[1].payload["outcome"] == &"hand", "2 条 card_drawn{outcome:hand}")

	_fresh_turn()
	_force_hand([&"insight", &"strike", &"spark", &"mend", &"command"])
	_log.clear()
	var dis_before: int = _cs.discard[0].size()
	ok = _flow.play_card(0) # insight：手牌 4 → 抽 2 → 5 手 + 1 burn
	_check(ok and _cs.hand[0].size() == 5, "满手场景：手牌回到 5")
	var draws2: Array = _events(&"card_drawn")
	var has_hand := false
	var has_burn := false
	for d in draws2:
		if d.payload["outcome"] == &"hand":
			has_hand = true
		if d.payload["outcome"] == &"burn":
			has_burn = true
	_check(has_hand and has_burn, "满手溢出：card_drawn 一条 hand、一条 burn")
	var burn_disc: Array = []
	for e in _events(&"card_discarded"):
		if e.payload["reason"] == &"burn":
			burn_disc.append(e)
	_check(burn_disc.size() == 1, "burn 另发一条 card_discarded{reason:burn}")
	_check(_cs.discard[0].size() == dis_before + 2, "弃牌 +2（insight 本身 + burn 那张）")


# ---------- crystal / 未知 effect_id ----------

func _run_special_and_misc() -> void:
	print("\n-- crystal（no-op）与未知 effect_id --")
	_fresh_turn()
	_force_hand([&"crystal"])
	_log.clear()
	var ok: bool = _flow.play_card(0)
	_check(ok, "crystal 可打出（NoOp handler）")
	_check(_events(&"damage_intent").is_empty() and _events(&"heal_intent").is_empty()
			and _events(&"stat_modifier_intent").is_empty()
			and _events(&"zoc_multiplier_intent").is_empty()
			and _events(&"draw_intent").is_empty(), "crystal 不产生任何 intent")
	_check(_events(&"card_played").size() == 1 and _events(&"card_discarded").size() == 1,
			"crystal 只有 card_played + card_discarded")

	_fresh_turn()
	var mystery := CardDef.new()
	mystery.id = &"mystery_probe"
	mystery.display_name = "？"
	mystery.description = ""
	mystery.cost = 0
	mystery.kind = &"public"
	mystery.effect_id = &"no_such_effect"
	mystery.target_rule = &""
	_cs.hand[0] = [mystery]
	_flow.call("_refresh_card_ui")
	_log.clear()
	ok = _flow.play_card(0)
	var has_missing := false
	for er in _log.errors:
		if er.get("type", &"") == &"effect_missing":
			has_missing = true
	_check(ok and has_missing, "未知 effect_id：play_card 返回 true，errors 记 effect_missing")
	_check(_events(&"card_played").size() == 1, "card_played 仍发出")
	_log.errors.clear()


# ---------- cue / Vfx / reset ----------

func _run_cue_and_reset() -> void:
	print("\n-- cue 事件 + reset_match 清零 --")
	_fresh_turn()
	_vfx.call("clear")
	var live_before: int = int(_vfx.call("live_count"))
	var cue_ok: bool = _flow.emit_event(GameEvent.make(&"cue", &"game_flow", [],
			{key = &"slash", from = Vector2(10, 10), to = Vector2(20, 20)}))
	_check(cue_ok and int(_vfx.call("live_count")) == live_before + 1, "cue slash → Vfx 多 1 条刀光")
	var bogus_ok: bool = _flow.emit_event(GameEvent.make(&"cue", &"game_flow", [], {key = &"bogus"}))
	_check(not bogus_ok and not _log.errors.is_empty(), "未知 cue key → 校验失败 + errors")
	_log.errors.clear()

	_fresh_turn()
	var atk_home: int = int(_pieces_of(0)[0].atk)
	_force_hand([&"command", &"inspire"])
	_flow.mana[0] = 10
	var ok: bool = _flow.play_card(0)
	ok = _flow.play_card(0, _pieces_of(0)[0])
	_check(ok and _resolver.modifiers().size() == 1
			and int(_resolver.zoc_multiplier_pending(0)) == 2, "reset 前：1 条修正 + pending 2")
	_flow.reset_match()
	_check(_resolver.modifiers().is_empty() and int(_resolver.zoc_multiplier_pending(0)) == 1,
			"reset_match 清空修正与待发倍率")
	_check(int(_pieces_of(0)[0].atk) == atk_home and _log.events.is_empty()
			and _log.errors.is_empty(), "reset_match 后 atk 回原位、事件流水与 errors 清空")


func _report() -> void:
	print("\n== 结果：%d 项失败 ==" % _fails.size())
	for f in _fails:
		print("  FAIL: " + f)
	if _fails.is_empty():
		print("  效果 / 事件链路完好。")
	quit(1 if _fails.size() > 0 else 0)
