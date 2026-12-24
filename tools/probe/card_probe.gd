extends SceneTree

## 卡牌探针（C2 2026-12-22；C4 2026-12-23 更新）：
## 卡池/牌库数据、先手/后手发牌、选牌期（换牌/水晶牌/确定）、确定性、回合抽牌、
## 手牌上限 5（溢出 burn）、牌库空 → 疲劳特殊卡 + 递增伤害、手牌悬停蓝光、出牌、reset。
## headless 下 `GameFlow._anim_instant()` 为真 → 卡牌动效同步完成，探针不等 0.5s。

const MAIN := "res://sences/main.tscn"
const TURN_START := 0
const PLAYER_TURN := 1
const MOTION := 2
const TURN_END := 3
const ENEMY_TURN := 4

var _scene: Node = null
var _flow: Node = null
var _cs: Variant = null
var _hand_view: Node = null
var _enemy_hand_view: Node = null
var _mulligan_layer: Node = null
var _fails: Array[String] = []
var _f := 0
var _ran := false
## `_run()` 末尾有异步尾巴（抓牌停滞/燃烧计时）→ 跑完才置 true
var _done := false


func _initialize() -> void:
	_scene = load(MAIN).instantiate()
	# 探针固定我方先手（force_first_owner 在 _ready 前设）
	(_scene.get_node("GameFlow") as Node).set("force_first_owner", 0)
	root.add_child(_scene)
	_flow = _scene.get_node("GameFlow")
	_hand_view = _scene.get_node_or_null("UI/PlayerHud/Hand")
	_enemy_hand_view = _scene.get_node_or_null("UI/EnemyHud/EnemyHand")
	_mulligan_layer = _scene.get_node_or_null("UI/MulliganLayer")
	var bot := _scene.get_node_or_null("EnemyBot")
	if bot != null:
		bot.set_process(false)
	print("== 卡牌探针（C2/C4 2026-12-23）==")


func _process(_delta: float) -> bool:
	_f += 1
	if _f < 3:
		return false
	if not _ran:
		_ran = true
		_run() # 协程：同步部分立即跑完，异步尾巴（抓牌停滞/燃烧）跑完才置 _done
	if not _done:
		return false
	_report()
	return true


func _check(ok: bool, what: String) -> void:
	print(("  [ok]   " if ok else "  [FAIL] ") + what)
	if not ok:
		_fails.append(what)


func _go(p: int, from: int) -> void:
	_flow.set("phase", p)
	_flow.call("_enter", p, from)


func _hand_count() -> int:
	return _hand_view.get_child_count() if _hand_view != null else -1


func _enemy_back_count() -> int:
	return _enemy_hand_view.get_child_count() if _enemy_hand_view != null else -1


func _deck_label_text(owner_id: int) -> String:
	var path := "UI/RightPanel/PlayerDeck/Count" if owner_id == 0 else "UI/RightPanel/EnemyDeck/Count"
	var lbl := _scene.get_node_or_null(path) as Label
	return lbl.text if lbl != null else ""


func _avatar_hp_text(owner_id: int) -> String:
	var path := "UI/PlayerHud/Avatar/hp/value" if owner_id == 0 else "UI/EnemyHud/Avatar/hp/value"
	var lbl := _scene.get_node_or_null(path) as Label
	return lbl.text if lbl != null else ""


func _hl(n: int) -> bool:
	var node := _scene.get_node_or_null("UI/PlayerHud/PlayerMana/filled%d/Glow" % n) as ShapeGlow
	return node != null and node.is_lit()


## 把我的手牌替换成指定的牌 id（确定性：不依赖洗牌种子）并刷新手牌区。
func _force_hand(ids: Array) -> bool:
	var pool: CardPool = load("res://data/card_pool.tres")
	if pool == null or _cs == null:
		return false
	var cards: Array = []
	for id in ids:
		var def: CardDef = pool.get_by_id(StringName(id))
		if def == null:
			return false
		cards.append(def)
	_cs.hand[0] = cards
	_flow.call("_refresh_card_ui")
	return true


func _piece_of_owner(owner_id: int) -> Node:
	for n in get_nodes_in_group(&"pieces"):
		var p := n as RigidBody2D
		if p != null and is_instance_valid(p) and int(p.owner_id) == owner_id:
			return p
	return null


func _run() -> void:
	_cs = _flow.get("_card_system")
	if _cs == null:
		_check(false, "GameFlow 持有 card_system")
		return
	_check(true, "GameFlow 持有 card_system")

	print("\n-- 数据：卡池 9 张（7 普通 + 水晶牌 + 疲劳牌）/ 牌库 16 张 --")
	var pool := load("res://data/card_pool.tres") as CardPool
	var deck_def := load("res://data/decks/debug_deck.tres") as DeckDef
	_check(pool != null and pool.cards.size() == 9, "卡池有 9 张 CardDef（实际 %d）" % (pool.cards.size() if pool else -1))
	_check(deck_def != null and deck_def.card_ids.size() == 16, "牌库 16 张")
	if pool != null and deck_def != null:
		_check(pool.get_by_id(&"crystal") != null, "有特殊卡 crystal（水晶牌）")
		_check(pool.get_by_id(&"fatigue") != null, "有特殊卡 fatigue（疲劳）")
		var ok_deck := true
		for id in deck_def.card_ids:
			if pool.get_by_id(id) == null:
				ok_deck = false
		_check(ok_deck, "牌库里每个 id 都能在卡池解析")
		var strike := pool.get_by_id(&"strike")
		_check(strike != null and strike.cost == 1 and strike.target_rule == &"any_piece"
				and int(strike.effect_params.get("amount", 0)) == 10,
				"strike = 1 费 / 指向任意棋子（any_piece）/ 10 伤害")
		var spark := pool.get_by_id(&"spark")
		_check(spark != null and spark.cost == 0, "spark = 0 费")

	print("\n-- 悬停 / 预览层回退检查（真机 bug 回归）--")
	if pool != null:
		var wprev: CardWidget = (load("res://sences/card_widget.tscn") as PackedScene).instantiate()
		wprev.hover_preview_enabled = false
		_flow.add_child(wprev)
		wprev.scale = Vector2(2.0, 2.0)
		wprev.mouse_entered.emit()
		wprev.mouse_exited.emit()
		_check(is_equal_approx(wprev.scale.x, 2.0),
				"hover_preview_enabled=false 的预览卡：hover 离开后 scale 不被抹成 1")
		wprev.queue_free()
		var cpv := _scene.get_node_or_null("UI/CardPreviewLayer")
		if cpv != null:
			var pv = cpv.call("spawn_preview", pool.get_by_id(&"strike"), Vector2(640.0, 360.0))
			_check(pv != null and pv is CardWidget,
					"CardPreviewLayer.spawn_preview 可用（无残留属性赋值错误）")
			if pv != null:
				_check(pv.drag_by_mouse_enabled == false, "预览/选牌卡 drag_by_mouse_enabled = false（不可抓）")
				pv.queue_free()

	print("\n-- 开局选牌期（强制我方先手）：我方 3 张 / 牌库 13；敌方后手 4+水晶牌 = 5 牌背 / 牌库 12 --")
	_check(bool(_flow.get("_mulligan_active")), "选牌期激活（_mulligan_active）")
	_check(int(_flow.get("first_owner")) == 0, "我方先手（first_owner = 0）")
	_check(_flow.call("is_ui_locked") == true, "选牌期 UI 锁定")
	_check(not _flow.can_operate_pieces(), "选牌期不可操作棋子")
	_check(int(_cs.hand[0].size()) == 3 and int(_cs.deck[0].size()) == 13, "我方 手牌 3 / 牌库 13")
	_check(int(_cs.hand[1].size()) == 5 and int(_cs.deck[1].size()) == 12,
			"敌方（后手）手牌 5（4+水晶牌）/ 牌库 12")
	_check(int(_cs.discard[0].size()) == 0 and int(_cs.fatigue[0]) == 0, "弃牌 0 / 疲劳 0")
	_check(_mulligan_layer != null and bool(_mulligan_layer.get("visible")), "MulliganLayer 显示中")
	_check(_scene.get_node_or_null("UI/CardPreviewLayer") != null, "CardPreviewLayer 节点在")
	_check(_hand_count() == 0, "选牌期我方手牌区为空（卡在预览位；实际 %d）" % _hand_count())
	_check(_enemy_back_count() == 5, "敌方手牌区 5 张牌背（实际 %d）" % _enemy_back_count())
	_check(_deck_label_text(0) == "13" and _deck_label_text(1) == "12",
			"牌库数字 13 / 12（实际 %s / %s）" % [_deck_label_text(0), _deck_label_text(1)])

	print("\n-- CardSystem 规则单测：同种子确定性 / 先手后手 / 换牌 / 水晶牌 --")
	var csa := CardSystem.new()
	csa.rng_seed = 12345
	csa.setup()
	csa.reset_match(0)
	var csb := CardSystem.new()
	csb.rng_seed = 12345
	csb.setup()
	csb.reset_match(0)
	var same := true
	if int(csa.hand[0].size()) != int(csb.hand[0].size()) or int(csa.deck[0].size()) != int(csb.deck[0].size()):
		same = false
	else:
		for i in range(csa.hand[0].size()):
			if csa.hand[0][i].id != csb.hand[0][i].id:
				same = false
		for i in range(csa.deck[0].size()):
			if csa.deck[0][i].id != csb.deck[0][i].id:
				same = false
	_check(same, "同 rng_seed 的第二个 CardSystem 手牌/牌库顺序一致")

	var csp := CardSystem.new()
	csp.rng_seed = 777
	csp.setup()
	csp.reset_match(1) # 我方后手
	_check(int(csp.hand[0].size()) == 4 and int(csp.deck[0].size()) == 12, "后手方起手 4 / 牌库 12")
	_check(int(csp.hand[1].size()) == 3 and int(csp.deck[1].size()) == 13, "先手方起手 3 / 牌库 13")
	csp.confirm_mulligan(0)
	_check(int(csp.hand[0].size()) == 5 and csp.hand[0][4].id == &"crystal",
			"后手方确定后获赠 1 张水晶牌（手牌 4 → 5）")
	csp.confirm_mulligan(0)
	_check(int(csp.hand[0].size()) == 5, "水晶牌只送一次")
	csp.confirm_mulligan(1)
	_check(int(csp.hand[1].size()) == 3, "先手方不送水晶牌")

	var old_card: CardDef = csa.hand[0][1]
	var old_unmarked: CardDef = csa.hand[0][2]
	var repl: Array = csa.mulligan_replace(0, [1])
	_check(repl.size() == 1 and int(repl[0]["index"]) == 1, "换 1 张：返回 1 张补位（原槽位 index=1）")
	_check(int(csa.hand[0].size()) == 3 and int(csa.deck[0].size()) == 13,
			"换牌后手牌 3 / 牌库 13（换下的回牌库、补抽 1 张）")
	_check(repl.size() == 1 and csa.hand[0][1] == repl[0]["card"], "新牌进入原预览位（slot 1）")
	_check(csa.hand[0][2] == old_unmarked, "未标记的槽位 2 不动")
	_check(csa.deck[0].has(old_card) or csa.hand[0][1] == old_card, "换下的牌进了牌库")
	var rep2: Array = csa.mulligan_replace(0, [2, 0])
	_check(rep2.size() == 2 and int(rep2[0]["index"]) == 0 and int(rep2[1]["index"]) == 2,
			"换 2 张：补位按槽位升序 index 0, 2")

	print("\n-- 流程确定：换牌 → 解锁 → 手牌区 3 张 --")
	_flow.call("_on_mulligan_confirm_requested", [1])
	_check(not bool(_flow.get("_mulligan_active")), "确定后选牌期结束")
	_check(not bool(_flow.call("is_ui_locked")), "确定后 UI 解锁")
	_check(not bool(_mulligan_layer.get("visible")), "MulliganLayer 隐藏")
	_check(int(_cs.hand[0].size()) == 3 and int(_cs.deck[0].size()) == 13, "我方 3 / 13（换 1 张后）")
	_check(_hand_count() == 3, "手牌区出现 3 个卡牌控件（实际 %d）" % _hand_count())
	_check(_deck_label_text(0) == "13", "牌库数字 13")
	var r0: float = (_hand_view.get_child(0) as Control).rotation
	_check(absf(r0) < 0.001, "3 张及以下：标准 row 无旋转（实际 %.3f°）" % rad_to_deg(r0))
	var sc0: Vector2 = _hand_view.call("slot_center_local", 0, 3)
	var sc1: Vector2 = _hand_view.call("slot_center_local", 1, 3)
	var sc2: Vector2 = _hand_view.call("slot_center_local", 2, 3)
	var gap: float = _hand_view.get("row_gap_px")
	# row_gap_px 是手感参数（用户在编辑器里调，2026-12-23 场景里是 -18）：探针只验排布按 gap 算，
	# 不锁具体数值（见 constraints.md「手感以编辑器实测为准」）。
	_check(absf((sc1.x - sc0.x) - (HandView.CARD_W + gap)) < 0.01 and absf(sc1.y - sc0.y) < 0.01,
			"3 张及以下：row 间隔 = CARD_W + row_gap_px（%.1fpx）、同高" % gap)
	_check(absf(sc1.x - float(_hand_view.size.x) * 0.5) < 0.01
			and absf(sc1.y - float(_hand_view.size.y) * 0.5) < 0.01
			and absf((sc0.x + sc2.x) * 0.5 - sc1.x) < 0.01,
			"≤3 张 row 在手牌区内居中（中点 = 区域中心、左右对称）")
	var first_widget: Node = _hand_view.get_child(0) if _hand_count() > 0 else null
	_flow.call("_refresh_card_ui")
	_flow.call("_refresh_card_ui")
	_check(first_widget != null and _hand_view.get_child(0) == first_widget,
			"手牌内容没变时重复 refresh 不重建控件（防闪烁/刷新两次）")

	print("\n-- 我方回合开始：+1 张手牌（3→4），牌库 13→12；敌方不动 --")
	var w0_before: Node = _hand_view.get_child(0) if _hand_count() > 0 else null
	_go(PLAYER_TURN, TURN_START)
	_check(w0_before != null and _hand_view.get_child(0) == w0_before,
			"新卡加入时复用已有手牌控件（不整排重建）")
	if _hand_count() == 4:
		var rot0: float = (_hand_view.get_child(0) as Control).rotation
		var rot1: float = (_hand_view.get_child(1) as Control).rotation
		var rot3: float = (_hand_view.get_child(3) as Control).rotation
		_check(rot0 < -0.01 and rot3 > 0.01, "扇形排布：两端卡片有旋转（%.2f° / %.2f°）" % [rad_to_deg(rot0), rad_to_deg(rot3)])
		_check(absf(rot1) > 0.001 and absf(rot0) > absf(rot1), "扇形旋转从两端向中间递减")
	_check(int(_flow.mana[0]) == 1 and int(_flow.mana_max[0]) == 1, "水晶同步 1 / 1")
	_check(int(_cs.hand[0].size()) == 4 and int(_cs.deck[0].size()) == 12, "我方 手牌 4 / 牌库 12")
	_check(int(_cs.hand[1].size()) == 5 and int(_cs.deck[1].size()) == 12, "敌方 手牌 5 / 牌库 12（不变）")
	_check(_hand_count() == 4, "手牌区变成 4 个控件（实际 %d）" % _hand_count())
	_check(_deck_label_text(0) == "12" and _deck_label_text(1) == "12", "牌库数字 12 / 12")
	var fc0: Vector2 = _hand_view.call("slot_center_local", 0, 4)
	var fc1: Vector2 = _hand_view.call("slot_center_local", 1, 4)
	var fc3: Vector2 = _hand_view.call("slot_center_local", 3, 4)
	_check((fc1.x - fc0.x) < HandView.CARD_W, "4 张起：扇形紧凑（相邻中心距 %.1f < 卡宽，重叠）" % (fc1.x - fc0.x))
	_check(absf((fc0.x + fc3.x) * 0.5 - float(_hand_view.size.x) * 0.5) < 0.01,
			"扇形水平居中（左右对称）")
	_check(fc0.y > _hand_view.call("slot_center_local", 0, 3).y - 30.0, "扇形整体在屏幕内（基线抬升）")
	_check(not bool(_flow.get("_card_animating")), "headless：抽牌动效同步完成不锁")

	print("\n-- 标准型辉光（2026-12-23）：手牌可打出（can_play_card）→ 绿；不可打出不亮 --")
	var green_ok := true
	var green_color_ok := true
	for i in range(_cs.hand[0].size()):
		var wg := _hand_view.get_child(i) as CardWidget
		var can: bool = _flow.can_play_card(i)
		if wg == null or wg.is_glowing() != can:
			green_ok = false
		if can and (wg == null or not wg.get_glow_color().is_equal_approx(GlowPalette.ACTIONABLE)):
			green_color_ok = false
	_check(green_ok, "手牌逐张：is_glowing() == can_play_card(i)（费用够 + 行动窗口）")
	_check(green_color_ok, "可打出的牌亮绿光（GlowPalette.ACTIONABLE）")
	var has_playable_check := false
	for i in range(_cs.hand[0].size()):
		if _flow.can_play_card(i):
			has_playable_check = true
	_check(has_playable_check, "此刻手牌里至少有一张可打出的牌（1 水晶手牌）")

	print("\n-- 手牌悬停蓝光：最新 cost 颗可用水晶（我方行动回合）--")
	var hover_idx := -1
	for i in range(_cs.hand[0].size()):
		var c: CardDef = _cs.hand[0][i]
		if c.cost == 1:
			hover_idx = i
			break
	if hover_idx < 0:
		for i in range(_cs.hand[0].size()):
			var c2: CardDef = _cs.hand[0][i]
			if c2.cost > 0:
				hover_idx = i
				break
	if hover_idx >= 0 and hover_idx < _hand_count():
		var hc: CardDef = _cs.hand[0][hover_idx]
		var widget := _hand_view.get_child(hover_idx) as CardWidget
		widget.mouse_entered.emit()
		var expect := hc.cost <= int(_flow.mana[0]) and hc.cost > 0
		_check(_hl(1) == expect and not _hl(2), "hover 费用 %d 的牌 → 第 1 颗蓝光 = %s" % [hc.cost, str(expect)])
		widget.mouse_exited.emit()
		_check(not _hl(1) and not _hl(2), "鼠标离开卡牌：蓝光消失")
	else:
		_check(false, "手牌里找不到可测 hover 的牌")

	print("\n-- 出牌：合法 → 扣费 / 进弃牌 / 手牌减少 --")
	# C3：效果已接真 —— 指向型卡必须带合法目标。强制手牌（不依赖洗牌种子）：
	_force_hand([&"strike", &"insight", &"spark"])
	var enemy_piece := _piece_of_owner(1)
	var play_idx := 0
	_check(_cs.hand[0].size() == 3 and enemy_piece != null,
			"强制手牌 [strike, insight, spark]，且敌方棋子可取")
	if _cs.hand[0].size() == 3 and enemy_piece != null:
		var played: CardDef = _cs.hand[0][play_idx]
		var mana_before := int(_flow.mana[0])
		var hand_before := int(_cs.hand[0].size())
		var discard_before := int(_cs.discard[0].size())
		var deck_before := int(_cs.deck[0].size())
		var ok: bool = _flow.play_card(play_idx, enemy_piece) # 指向型：显式带目标
		_check(ok, "play_card(hand_index, target) 返回 true")
		_check(int(_cs.hand[0].size()) == hand_before - 1, "手牌 -1")
		_check(int(_cs.discard[0].size()) == discard_before + 1
				and _cs.discard[0][_cs.discard[0].size() - 1] == played, "打出的牌进弃牌堆")
		_check(int(_flow.mana[0]) == mana_before - played.cost, "水晶扣 %d" % played.cost)
		_check(int(_cs.deck[0].size()) == deck_before, "牌库不变")
		_check(_hand_count() == hand_before - 1, "手牌区控件同步减少")

	print("\n-- 出牌门槛：费用不足 / 非我方回合 → 拒绝且不扣牌 --")
	_check(_flow.spend_mana(0, int(_flow.mana[0])) and int(_flow.mana[0]) == 0, "把余额花到 0")
	# 0 水晶规则（2026-12-23 用户补充）：只有 0 费牌绿；有费用的牌不亮
	var zero_ok := true
	for i in range(_cs.hand[0].size()):
		var wz := _hand_view.get_child(i) as CardWidget
		var expect_zero: bool = _cs.hand[0][i].cost == 0 and bool(_flow.can_play_card(i))
		if wz == null or wz.is_glowing() != expect_zero:
			zero_ok = false
		if expect_zero and not wz.get_glow_color().is_equal_approx(GlowPalette.ACTIONABLE):
			zero_ok = false
	_check(zero_ok, "水晶 0：只有 0 费牌亮绿光，有费用的牌不亮")
	var expensive_idx := -1
	var free_idx := -1
	for i in range(_cs.hand[0].size()):
		var c4: CardDef = _cs.hand[0][i]
		if c4.cost > 0 and expensive_idx < 0:
			expensive_idx = i
		if c4.cost == 0 and free_idx < 0:
			free_idx = i
	if expensive_idx >= 0:
		var hb := int(_cs.hand[0].size())
		_check(not _flow.play_card(expensive_idx), "0 水晶时打不出有费用的牌")
		_check(int(_cs.hand[0].size()) == hb, "被拒后手牌不变")
	if free_idx >= 0:
		var hb2 := int(_cs.hand[0].size())
		# C3：spark 是指向型，必须带合法目标（此处敌方棋子仍在）
		var free_card: CardDef = _cs.hand[0][free_idx]
		var free_ok: bool = _flow.play_card(free_idx, enemy_piece) \
				if free_card.target_rule != &"" else bool(_flow.play_card(free_idx))
		_check(free_ok, "0 费牌在 0 水晶时可打出")
		_check(int(_cs.hand[0].size()) == hb2 - 1, "0 费牌打出后手牌 -1")
	if int(_cs.hand[0].size()) > 0:
		_flow.set("phase", ENEMY_TURN)
		var hb3 := int(_cs.hand[0].size())
		_check(not _flow.play_card(0), "非我方回合（phase=ENEMY_TURN）play_card 被拒")
		_check(int(_cs.hand[0].size()) == hb3, "被拒后手牌不变")
		_flow.set("phase", PLAYER_TURN)

	print("\n-- 手牌上限 5（溢出 burn）/ 牌库抽空 → 疲劳特殊卡 + 递增伤害 --")
	_flow.call("debug_skip_mulligan", 0)
	_check(int(_cs.hand[0].size()) == 3 and int(_cs.deck[0].size()) == 13, "skip 后回到 手牌 3 / 牌库 13")
	_check(_avatar_hp_text(0) == "99" and _avatar_hp_text(1) == "99", "头像血量 99 / 99")
	var res: Array = _cs.draw_cards(0, 13)
	var n_hand := 0
	var n_burn := 0
	for r in res:
		if r["outcome"] == &"hand":
			n_hand += 1
		elif r["outcome"] == &"burn":
			n_burn += 1
	_check(n_hand == 2 and n_burn == 11, "抽 13 张：2 张入手上限 5、11 张溢出 burn（%d / %d）" % [n_hand, n_burn])
	_check(int(_cs.hand[0].size()) == 5 and int(_cs.discard[0].size()) == 11, "手牌封顶 5 / 弃牌 11")
	_check(int(_cs.deck[0].size()) == 0, "牌库抽空")
	_check(_hand_count() == 5, "手牌区 5 个控件（实际 %d）" % _hand_count())
	_check(_deck_label_text(0) == "0", "牌库数字变 0")
	var res2: Array = _cs.draw_cards(0, 3)
	var all_fatigue := res2.size() == 3
	for r in res2:
		if r["outcome"] != &"fatigue" or r["card"] == null or r["card"].id != &"fatigue":
			all_fatigue = false
	_check(all_fatigue, "牌库空：3 次都抽到特殊疲劳卡（outcome = fatigue）")
	_check(int(_cs.fatigue[0]) == 3, "疲劳计数 3")
	_check(int(_flow.owner_hp[0]) == 93, "归属方血量 99 → 93（1+2+3）")
	_check(_avatar_hp_text(0) == "93", "头像血量同步显示 93")
	_check(int(_flow.owner_hp[1]) == 99, "敌方血量不受影响")
	_check(int(_cs.hand[0].size()) == 5, "疲劳卡不进手牌（手牌仍是 5）")

	print("\n-- 敌方回合开始：敌方（后手 5 张已满）抽 1 → 溢出 burn，牌背仍 5 / 牌库 11 --")
	_flow.call("debug_skip_mulligan", 0)
	_check(int(_cs.hand[1].size()) == 5 and int(_cs.deck[1].size()) == 12, "skip 后敌方 5 / 12")
	_go(ENEMY_TURN, TURN_START)
	_check(int(_cs.hand[1].size()) == 5 and int(_cs.deck[1].size()) == 11, "敌方 手牌 5（抽到的 burn）/ 牌库 11")
	_check(_enemy_back_count() == 5, "敌方手牌区 5 张牌背（实际 %d）" % _enemy_back_count())
	_check(_deck_label_text(1) == "11", "敌方牌库数字 11")
	_check(int(_cs.discard[1].size()) == 1, "敌方溢出那张进弃牌堆")

	print("\n-- reset：回到选牌期（重新发牌）--")
	_flow.reset_match()
	_check(bool(_flow.get("_mulligan_active")), "reset 后重新进入选牌期")
	_check(_mulligan_layer != null and bool(_mulligan_layer.get("visible")), "MulliganLayer 再次显示")
	_check(int(_cs.hand[0].size()) == 3 and int(_cs.hand[1].size()) == 5, "我方（先手）3 / 敌方（后手）4+水晶=5")
	_check(int(_cs.deck[0].size()) == 13 and int(_cs.deck[1].size()) == 12, "牌库 13 / 12")
	_check(int(_cs.discard[0].size()) == 0 and int(_cs.fatigue[0]) == 0, "弃牌 0 / 疲劳 0")
	_check(int(_flow.owner_hp[0]) == 99 and int(_flow.owner_hp[1]) == 99, "归属方血量回满")
	_check(_hand_count() == 0, "选牌期手牌区为空（实际 %d）" % _hand_count())
	_check(_enemy_back_count() == 5, "敌方牌背 5（实际 %d）" % _enemy_back_count())
	_check(_deck_label_text(0) == "13" and _deck_label_text(1) == "12", "牌库数字回到 13 / 12")

	print("\n-- 选牌期交接：adopt_cards 直接接管已落位的 CardWidget（不重建）--")
	var hv := HandView.new()
	hv.size = Vector2(696.0, 152.0)
	_scene.add_child(hv)
	var w0: CardWidget = (load("res://sences/card_widget.tscn") as PackedScene).instantiate()
	# 模拟选牌期预览卡的状态（MulliganLayer._make_card 会把 hover/drag 都关掉）
	w0.hover_preview_enabled = false
	w0.drag_by_mouse_enabled = false
	_scene.add_child(w0)
	var two: Array = [_cs.hand[0][0], _cs.hand[0][1]]
	hv.adopt_cards(two, [w0])
	_check(w0.hover_preview_enabled and w0.drag_by_mouse_enabled,
			"adopt_cards 恢复预览卡的 hover/drag 开关（选牌期接管的起手牌也能抓）")
	_check(hv.get_child_count() == 2, "接管 1 张 + 新建 1 张 = 2 个手牌控件（实际 %d）" % hv.get_child_count())
	_check(hv.get_child_count() > 0 and hv.get_child(0) == w0, "预览卡控件原样变成手牌（同一实例，不重建）")
	_check((hv.get("_shown_cards") as Array).size() == 2, "_shown_cards 已同步为接管内容")
	var second_w: Node = hv.get_child(1)
	hv.show_cards(two, true, 1) # 末尾 1 张隐藏（抽牌预览期间）
	_check((hv.get_child(0) as CanvasItem).visible and not (second_w as CanvasItem).visible,
			"hidden_tail=1：只隐藏末尾那张，布局不变")
	_check(hv.get_child(1) == second_w, "hidden_tail 变化不重建控件")
	hv.show_cards(two, true, 0)
	_check((second_w as CanvasItem).visible, "hidden_tail=0 后重新显形")
	hv.queue_free()

	await _check_drag_drop()
	_done = true


## 抓牌丢入棋盘（2026-12-23）：a) 抓取不放大；b) 停滞 1s 后燃烧；c) 丢入瞬间计数/布局更新。
func _check_drag_drop() -> void:
	print("\n-- 抓牌丢入棋盘（视作使用）：a 抓取不放大 / b 停滞→燃烧 / c 丢入瞬间计数更新 --")
	_flow.call("debug_skip_mulligan", 0)
	_go(PLAYER_TURN, TURN_START)
	_check(int(_cs.hand[0].size()) == 4 and _hand_count() == 4, "抓牌前置：我方回合开始后 手牌 4 / 控件 4")
	# C3：拖拽段固定用非指向牌 command（不抽牌、不改手牌结构）；把法力调够 2
	_flow.mana[0] = 2
	_force_hand([&"command", &"strike", &"spark", &"insight"])
	_check(int(_cs.hand[0].size()) == 4 and _hand_count() == 4, "强制手牌 [command, strike, spark, insight] / 控件 4")

	var rect: Rect2 = _flow.call("board_screen_rect")
	var board_center := rect.get_center()
	_check(rect.size.x > 100.0 and rect.size.y > 100.0 and rect.has_point(board_center)
			and not rect.has_point(Vector2(8.0, 8.0)),
			"棋盘屏幕矩形 %s：中心在棋盘内、屏幕角落在外" % str(rect))

	# 拖拽测试牌 = 第 0 张 command（非指向、买得起）
	var idx := 0
	if _hand_view.get_child(idx) == null:
		_check(false, "手牌里有可拖拽的 CardWidget")
		return
	var card: CardDef = _cs.hand[0][idx]
	_check(card.id == &"command", "拖拽测试牌 = command（非指向）")
	var widget := _hand_view.get_child(idx) as CardWidget
	var vis := widget.get_node("Visual") as Control

	# a) 抓取时取消悬停放大；拖拽期间 hover 不再放大
	widget.mouse_entered.emit()
	var hover_scaled: bool = is_equal_approx(vis.scale.x, CardWidget.PREVIEW_SCALE)
	widget.begin_drag_visual()
	_check(hover_scaled and is_equal_approx(vis.scale.x, 1.0),
			"a) 悬停放大过 → begin_drag_visual 抓取立刻回到 1×（不预览）")
	_check(widget.is_glowing() and widget.get_glow_color().is_equal_approx(GlowPalette.SELECTED),
			"抓取拖拽中：辉光变黄（GlowPalette.SELECTED，正在操作）")
	widget.mouse_entered.emit()
	_check(is_equal_approx(vis.scale.x, 1.0), "a) 拖拽期间 hover 不再放大")
	_check(widget.drag_by_mouse_enabled, "手牌卡 drag_by_mouse_enabled = true（可抓）")

	# c) 丢入棋盘瞬间：视作使用 —— 手牌 -1 / 进弃牌 / 扣费 / 手牌区当场重排
	var hold_before: float = _flow.dropped_card_hold_sec
	_check(is_equal_approx(hold_before, 1.0), "b) 停滞参数默认 1.0s")
	_flow.dropped_card_hold_sec = 0.15 # 探针加速（逻辑同一条计时器，只是缩短）
	var hand_before: int = _cs.hand[0].size()
	var discard_before: int = _cs.discard[0].size()
	var mana_before: int = _flow.mana[0]
	var deck_before: int = _cs.deck[0].size()
	_flow.call("_on_hand_card_dropped", idx, widget, board_center)
	_check(int(_cs.hand[0].size()) == hand_before - 1,
			"c) 丢入瞬间手牌 -1（%d → %d）" % [hand_before, int(_cs.hand[0].size())])
	_check(int(_cs.discard[0].size()) == discard_before + 1 and _cs.discard[0][-1] == card,
			"c) 丢入瞬间该牌进弃牌堆")
	_check(int(_flow.mana[0]) == mana_before - card.cost, "c) 丢入瞬间扣费 %d" % card.cost)
	_check(int(_cs.deck[0].size()) == deck_before, "c) 牌库不变")
	_check(_hand_count() == hand_before - 1, "c) 手牌区控件当场 -1（实际 %d）" % _hand_count())
	_check(not widget.is_glowing(), "c) 丢入棋盘打出去后：落点卡辉光熄灭（不跟燃烧卡飘）")
	var remain_ok := true
	for i in range(_cs.hand[0].size()):
		var wr := _hand_view.get_child(i) as CardWidget
		if wr == null or wr.is_glowing() != _flow.can_play_card(i):
			remain_ok = false
	_check(remain_ok, "c) 剩余手牌绿光按新水晶数重算（can_play_card 同一门槛）")
	if _hand_count() > 0:
		var w0 := _hand_view.get_child(0) as Control
		var exp_pos: Vector2 = _hand_view.call("_layout_pos", 0, _hand_count())
		_check(w0.position.distance_to(exp_pos) < 0.5, "c) 手牌区扇形当场重排到新槽位")

	var preview_layer := _scene.get_node_or_null("UI/CardPreviewLayer")
	_check(preview_layer != null and widget.get_parent() == preview_layer,
			"丢入的卡挪到 CardPreviewLayer 留在落点")
	_check(widget.mouse_filter == Control.MOUSE_FILTER_IGNORE and not widget.hover_preview_enabled,
			"落点卡不再响应鼠标/悬停")
	var art := widget.get_node_or_null("Visual/Art") as TextureRect
	_check(art != null and art.material == null, "b) 停滞期间未进入燃烧（Art 无 burn 材质）")

	await process_frame
	_check(is_instance_valid(widget) and art.material == null, "b) 停滞中仍留在落点、未燃烧")
	await create_timer(0.25).timeout
	_check(is_instance_valid(widget) and art.material is ShaderMaterial,
			"b) 停滞结束 → 进入燃烧（Art 换上 burn shader 材质）")
	await create_timer(0.7).timeout
	_check(not is_instance_valid(widget), "燃烧结束后落点卡被释放")
	_flow.dropped_card_hold_sec = hold_before

	# 落点在棋盘外 → 不算使用：归还手牌槽位
	var before_h: int = _cs.hand[0].size()
	var w_out := _hand_view.get_child(0) as CardWidget
	w_out.begin_drag_visual()
	_flow.call("_on_hand_card_dropped", 0, w_out, Vector2(8.0, 8.0))
	var back_pos: Vector2 = _hand_view.call("_layout_pos", 0, before_h)
	_check(int(_cs.hand[0].size()) == before_h and w_out.get_parent() == _hand_view
			and w_out.z_index == 0 and not bool(w_out.get("_drag_visual")),
			"落点在棋盘外：不消耗，卡归还手牌")
	_check(w_out.position.distance_to(back_pos) < 0.5, "归还后位置回到自己的手牌槽位")

	# 不在行动窗口（非我方回合）→ 同一门槛拒绝、归还
	_flow.set("phase", ENEMY_TURN)
	var before_h2: int = _cs.hand[0].size()
	var w_rej := _hand_view.get_child(0) as CardWidget
	w_rej.begin_drag_visual()
	_flow.call("_on_hand_card_dropped", 0, w_rej, board_center)
	_check(int(_cs.hand[0].size()) == before_h2 and w_rej.get_parent() == _hand_view,
			"非我方回合丢入棋盘：被拒、手牌不变、卡归还")
	_flow.set("phase", PLAYER_TURN)

	# 同名卡（同一 CardDef 引用）手牌里：detach 掉的控件不会被 reconcile 误当成留下的那张
	var hv2 := HandView.new()
	hv2.size = Vector2(696.0, 152.0)
	_scene.add_child(hv2)
	var dup: CardDef = card
	hv2.show_cards([dup, dup, dup], true)
	var dw := hv2.get_child(0) as CardWidget
	hv2.detach_widget(dw)
	hv2.show_cards([dup, dup], true) # 等价于 play_card 移走一张后的刷新
	var nodes_after: Array = hv2.get("_nodes")
	_check(nodes_after.size() == 2 and not nodes_after.has(dw),
			"同名卡：detach 掉的控件不被误当成留下的同名卡")
	_check(not dw.has_meta(&"_survive_detach"), "detach 标记在 reconcile 时被清掉")
	hv2.remove_child(dw)
	dw.free()
	hv2.queue_free()


func _report() -> void:
	print("\n== 结果：%d 项失败 ==" % _fails.size())
	for f in _fails:
		print("  FAIL: " + f)
	if _fails.is_empty():
		print("  卡牌（C2/C4）链路完好。")
	quit(1 if _fails.size() > 0 else 0)
