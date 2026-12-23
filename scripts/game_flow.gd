class_name GameFlow
extends Node

## 回合阶段机。
##
## 阶段图（本期只做回合级；选中/蓄力仍归 TurnController 自己管，不是阶段）：
##
##   TURN_START ─(停留 1s + 全场静止)→ PLAYER_TURN
##   PLAYER_TURN ─┬─(发射)→ MOTION ─(全场静止)→ PLAYER_TURN
##                └─(点结束回合 且 全场静止)→ TURN_END
##   TURN_END ─(停留 1s)→ ENEMY_TURN ─┬─(bot 发射)→ MOTION ─(全场静止)→ ENEMY_TURN
##                                    └─(bot 收工 且 全场静止)→ TURN_START
##
## **`MOTION` 回到"发起方自己的枢纽"**（靠 `_active_owner` 判定），不写死回 PLAYER_TURN ——
## 这是敌方回合能复用同一套运动/静止/ZOC 机制的前提（2026-10-13）。
## 规则本来就对称：`_actor` 机制不区分敌我，谁被发射谁就是行动角色。
##
## 两条来自 design/10-turn/DESIGN.md 的硬规矩：
##   · 每物理帧至多推进一条边（红线 #3，用 if 不用 while），防帧内级联自激
##   · 输入许可集中在这一处发放，棋子和选择层都不自行判断（决策 11）
##
## 本节点是回合状态的唯一持有者，对应 DESIGN.md 里 TurnContext + GameFlow 的位置。
## 本期的回合瞬时量只有"发射边锁"和"结束回合意愿"两项。

enum Phase { TURN_START, PLAYER_TURN, MOTION, TURN_END, ENEMY_TURN }

const NO_TRANSITION := -1
const PIECES_GROUP := &"pieces"
## 归属方血量标签上显示的名字。索引 = `owner_id`，与 `owner_hp` 同序。
const OWNER_NAMES := ["我方", "敌方"]

const PHASE_NAMES := {
	Phase.TURN_START: "TURN_START 回合开始",
	Phase.PLAYER_TURN: "PLAYER_TURN 我的回合",
	Phase.MOTION: "MOTION 移动碰撞",
	Phase.TURN_END: "TURN_END 回合结束",
	Phase.ENEMY_TURN: "ENEMY_TURN 敌方回合",
}

## 主动技圆形辉光的圆盘几何（`ActiveSkill` 按钮局部坐标；量自底图 card_minion_4.png
## 701×741 缩 0.1 的不透明上半圈拟合：贴图圆心 (349, 331) → 按钮 (35.84, 36.02)，
## 半径 30.72；贴图底部是投影，不算圆盘）。底图换了只改这两个常量。
const ACTIVE_SKILL_GLOW_CENTER := Vector2(35.84, 36.02)
const ACTIVE_SKILL_GLOW_RADIUS := 30.72

signal phase_changed(from_phase: int, to_phase: int)
signal owner_hp_changed(owner_id: int, hp: int)
## 归属方待结算伤害变化。索引 = **承受伤害的归属方**（0 我方 / 1 敌方）。
signal owner_pending_damage_changed(owner_id: int, amount: int)
## 回合末把待结算伤害真正打到归属方。留给后期动效/表演接。
signal owner_damage_settled(owner_id: int, amount: int)
## ZOC 检测完成（检测是纯查询，不发伤害）。表现层将来可以挂在这里。
signal zoc_detected(target: RigidBody2D, coverers: Array)
## ZOC 攻击已施加（单向）。携带目标与实际扣掉的血量。
signal zoc_attacked(target: RigidBody2D, damage: int)
## 归属方费用（水晶）变化。索引 = owner_id；mana = 当前可用，mana_max = 已解锁总数。
signal mana_changed(owner_id: int, mana: int, mana_max: int)

## 各归属方的当前血量，索引 = owner_id
var owner_hp: Array[int] = []
## 各归属方**即将在回合末承受的伤害**，索引 = 承受伤害的归属方。
## 来源：该归属方的棋子已经 0 血后受到的攻击（碰撞/ZOC/技能，MVP 先接前两者）。
var owner_pending_damage: Array[int] = []
## 各归属方的费用（水晶）：索引 = owner_id。**初值 0；每方自己回合开始 +growth 并刷新**（2026-12-22）。
## mana = 当前可用（出牌/主动技消耗它）；mana_max = 已解锁总数（含本回合已消耗的）。
var mana: Array[int] = [0, 0]
var mana_max: Array[int] = [0, 0]
## 对局是否结束；winner：0/1 = 获胜归属方，-1 = 平局（仅在 match_over 为真时有意义）
var match_over := false
var winner := -1

@export_group("归属方")
## 归属方血量池（对局级状态，比回合并寿）。索引 = `owner_id`。
## 归零即该方失败、对局结束。
@export var owner_max_hp: int = 99

@export_group("费用（水晶）")
## 水晶槽上限（UI 共 10 个槽；暂按 10 封顶）
@export_range(1, 10, 1) var mana_cap: int = 10
## 每方自己回合开始时增长并刷新的水晶数（第 1 回合 1、第 2 回合 2……）
@export_range(0, 10, 1) var mana_growth: int = 1

@export_group("主动技")
## 主动技费用（水晶数，当前 2）。当前主动技**没有任何效果**，只按费用消耗水晶（2026-12-22）。
@export_range(0, 10, 1) var active_skill_cost: int = 2

@export_group("卡牌")
## 洗牌 / 抽牌的种子（同种子 = 同一串手牌；联机 / 回放时注入）
@export var card_rng_seed: int = 20261222

@export_group("对局开始")
## 先手归属方：-1 = 按 starter_rng_seed 随机；0 = 强制我方先手；1 = 强制敌方先手（调试 / 探针）
@export_range(-1, 1, 1) var force_first_owner: int = -1
## 先手 / 后手随机种子（同种子 → 同一先手）
@export var starter_rng_seed: int = 20261223

@export_group("卡牌动效（C4）")
## 回合开始抽牌：屏幕正中预览停留时长（秒）
@export_range(0.0, 3.0, 0.05) var draw_preview_hold_sec: float = 0.5
## 多张抽牌：预览依次出现的间隔（秒）
@export_range(0.0, 3.0, 0.05) var draw_interval_sec: float = 0.3
## 预览卡飞入/归位时长（秒）
@export_range(0.05, 3.0, 0.05) var card_fly_sec: float = 0.45
## 敌方抽牌牌背飞入起点：屏幕右侧偏上画外
@export var enemy_fly_in_from: Vector2 = Vector2(1340.0, -80.0)
## 抓牌丢入棋盘后，卡在落点停滞多久再进燃烧效果（秒，2026-12-23）
@export_range(0.0, 3.0, 0.1) var dropped_card_hold_sec: float = 1.0

@export_group("节奏")
## TURN_START / TURN_END / ENEMY_TURN 各自的停留时长。只为看得见，没有规则含义
@export_range(0.0, 5.0, 0.1) var dwell_sec: float = 1.0

@export_group("静止判定")
## 线速度阈值（px/s）。与棋子自己的 rest_speed 对齐
@export_range(0.0, 200.0, 1.0) var rest_lin_speed: float = 10.0
## 角速度阈值（rad/s）。独立于线速度 —— 原地打转不算静止（spec 要求）
@export_range(0.0, 20.0, 0.1) var rest_ang_speed: float = 0.5
## 去抖：连续这么多物理帧都静止才算数。6 帧 @ 60Hz = 0.1 秒（constraints.md 的性能红线）
@export_range(1, 60, 1) var rest_debounce_frames: int = 6
## 超时兜底：等这么久还没静止就强制放行并报警（spec 要求，防死等）
@export_range(0.0, 60.0, 0.5) var rest_timeout_sec: float = 8.0

var phase: Phase = Phase.TURN_START

## 此刻轮到哪一方。`MOTION` 靠它知道该回哪个枢纽；显示层靠它决定画谁的控制域。
## **在 `_enter` 里由阶段决定**，不是从 `phase` 现算的 —— 因为 `MOTION` 期间"轮到谁"不变，
## 而 `phase != PLAYER_TURN` 那种写法会把 `MOTION` 误判成敌方回合（ZOC 圈会画错边）。
var _active_owner := 0

## 发射边锁：**每一位方各自一把**，在自己回合开始时打开，发射一次后关上。
## 这是"边上的开关"，不是"剩余次数"计数器 —— 计数器必须在每条路径上记得扣减，
## 漏一条路径就是一个可被绕过的 bug（设计文档决策 9）。索引 = `owner_id`。
##
## ⚠️ **必须是两把，不能一把。** 玩家出完手之后走的是
## `PLAYER_TURN → TURN_END → ENEMY_TURN`，**不经过 `TURN_START`** ——
## 一把锁的话敌方会被玩家那一发锁死，整个敌方回合动不了。
##（2026-10-13 踩到：探针里 bot 卡在敌方回合 25 秒没动静。）
var launch_available: Array[bool] = [false, false]

var _end_turn_requested := false
var _launched_this_phase := false
var _dwell := 0.0
var _rest_frames := 0
var _rest_wait := 0.0
var _pieces: Array[Node] = [] # 热路径复用，每物理帧不分配容器
## 本回合的**行动角色**：玩家发射出去的那一枚。
## **只有它与敌方的碰撞才结算伤害**——撞自己人、以及被撞飞的角色再撞到别人，
## 都不执行血量交换（2026-10-10 用户规则）。回合开始清空。
var _actor: Node2D = null

## 本物理帧已经结算过的碰撞对。`body_entered` 对接触双方**各发一次**，
## 不去重就会把同一次碰撞结算两遍。每物理帧重置（一次接触只算一次）。
var _settled_pairs: Dictionary = {}

## 碰撞冻结（2026-10-12）。**2026-12-14 起默认关闭**：碰撞流畅度优先于打击感，
## 伤害在碰撞回调里立即结算。保留这条路径给 `--energy` A/B 和未来技能/时间线演示。
##
##   撞上 → 等冲量落地（见下）→ **冻结物理** → 行动角色播 attack、被撞方播 be_hit
##        → 等**行动角色的攻击动画**播完 → 解冻 → **结算伤害（双向）+ 抖一下** → 物理继续
##
## 为什么能冻：`PhysicsServer2D.set_active(false)` 停的是物理积分，**不停场景树**，
## 所以 `_process` 照常跑、动画照常播。实测（本机 4.7.2）：
## 冻结 1 秒位置零漂移、速度与角速度原样保留，解冻后的轨迹与"从不冻结"逐帧完全一致。
##
## ⚠️ **但 `_physics_process` 也照常跑** —— 阶段机不会自己停。所以 `_physics_process`
## 开头有一道显式的冻结闸门，否则动画还在播、阶段就已经翻页了（决策 4 的"表现排空"）。
@export_group("碰撞暂停（默认关闭）")
## 关闭（默认）：碰撞不暂停，伤害在碰撞回调里立即结算；棋子继续运动。
## 打开：旧行为，冻结物理 → 播 attack/be_hit → 解冻 → 结算。仅供 A/B 与未来时间线演示。
@export var collision_pause_enabled: bool = false

var _impact_frozen := false
var _impact_timer := 0.0
## 待结算的碰撞对。同一物理步里撞到两枚会攒成两条，解冻时一起结算。
var _impact_pending: Array = []

## ⚠️ **冻结必须延后几个物理步才生效**（2026-10-13 实测）。
##
## 实测：`body_entered` 回调触发的那一步，只有**撞人的那枚**速度被结算掉，
## 被撞的那枚要再等两步才拿到速度：
##
##   帧 18  行动 v=0    目标 v=0     ← 回调在这一步触发
##   帧 19  行动 v=0    目标 v=0
##   帧 20  行动 v=0    目标 v=395   ← 冲量这才落地
##
## 在回调里当场 `set_active(false)`，这份冲量就**永久被吞掉**：撞人的停住、被撞的纹丝不动。
## 低速接近时冲量早就落完了，看不出来；高速接近（蓄力 480、每秒走 6.7 px）时稳定复现 ——
## 这就是"打完动画之后球没劲"的真凶之一。判断依据见 tools/probe/energy_probe.gd 的 d/e 趟对照。
const FREEZE_DELAY_STEPS := 3
var _freeze_delay := 0
var _freeze_actor: RigidBody2D = null

var _turn_controller: Node = null
var _phase_label: Label = null
var _end_turn_button: Button = null
var _reset_button: Button = null
var _camera: ShakeCamera = null
## 结算特效宿主（世界层节点，见 scripts/vfx.gd）。缺席时静默跳过：表现不该拦住规则。
var _vfx: Vfx = null
var _owner_hp_label: Label = null
## 头像上的归属方血量数值（2026-12-22 实装：显示真实 owner_hp；Player=owner 0，Enemy=owner 1）
var _player_hp_label: Label = null
var _enemy_hp_label: Label = null
## 费用水晶显示（ManaHud，挂在 UI/{Player,Enemy}Hud/Mana 容器上）
var _player_mana_hud: ManaHud = null
var _enemy_mana_hud: ManaHud = null
## 主动技按钮（PlayerHud 可点击；EnemyHud 置灰，由 EnemyBot 在敌方回合决定是否发动）
var _player_active_skill: Button = null
var _enemy_active_skill: Button = null
var _player_active_skill_hovered := false
## 我方主动技按钮的圆形辉光（标准型；绿色 = 可发动）。`_ready` 里挂到按钮底下。
var _player_active_skill_glow: ShapeGlow = null
## 上帧 `is_presenting()` 的缓存：抖屏 / 冻结起止没有信号，`_process` 里比对变化来刷新辉光。
var _was_presenting := false
## 卡牌（C2 2026-12-22）：状态机（牌库/手牌/弃牌/疲劳）+ 手牌区视图 + 牌库剩余数字
var _card_system: CardSystem = null
var _hand_view: HandView = null
var _enemy_hand_view: HandView = null
var _player_deck_count: Label = null
var _enemy_deck_count: Label = null
## 当前鼠标 cover 的手牌费用（0 = 没有；用于蓝光高亮）
var _hover_card_cost := 0

## 本局先手归属方（0 我方 / 1 敌方）。我方后手时：敌方回合先开始（2026-12-23）。
var first_owner := 0
## 选牌期是否进行中（挡阶段机与一切操作；确认并播完动效后结束）
var _mulligan_active := false
## 卡牌动效播放中（挡阶段机与操作；ESC 设置除外【未实现】）
var _card_animating := false
## 动画期间屏蔽 state_changed 的自动 UI 刷新（由动画函数自己控制显隐）
var _suppress_card_refresh := false
## 抽牌预览期间手牌区隐藏末尾 N 张（新抽的卡落地后才显示）
var _pending_player_hide := 0
var _pending_enemy_hide := 0
var _mulligan_layer: MulliganLayer = null
var _card_preview_layer: CardPreviewLayer = null
## 设置弹窗（C1 容器骨架）：齿轮按钮开合；投降判负；选项页置灰占位。
var _settings_button: Button = null
var _settings_popup: Control = null
var _surrender_button: Button = null


func _ready() -> void:
	add_to_group(&"game_flow")

	# 本节点在 main.tscn 里排在最后，此时 StaticBody2D 那棵子树已经 ready，
	# pieces 组（含 Mob）已经满了。走 register_piece 是为了顺带把 bumped 信号连上。
	_pieces.clear()
	for p in get_tree().get_nodes_in_group(PIECES_GROUP):
		register_piece(p)
	owner_hp = [owner_max_hp, owner_max_hp]
	owner_pending_damage = [0, 0]
	mana = [0, 0]
	mana_max = [0, 0]
	_turn_controller = get_tree().get_first_node_in_group(&"turn_controller")

	# ⚠️ **UI 全在 `UI/`（CanvasLayer）下，路径里必须带 `UI/`。**
	# 加相机时这些节点从 `main` 下搬进了 UI 层（世界坐标里的东西会跟着抖，屏幕 UI 不该跟着），
	# 但**搬完忘了改这里的路径**——用的又是 `get_node_or_null`，于是静默失败：
	# 阶段名不显示、"结束回合"与"重置"两个按钮直接变死。这类错不会报错，只会"点了没反应"。
	# 2026-12-21 C1 容器化后：LifeCycle/OwnerHp 在 `UI/Overlay`，发射/结束回合按钮在
	# `UI/RightPanel`，重置移入 `UI/SettingsPopup`（2026-12-22）；路径由 mechanism_probe 断言防静默失败。
	_phase_label = get_node_or_null("../UI/Overlay/LifeCycle") as Label
	_end_turn_button = get_node_or_null("../UI/RightPanel/EndTurnButton") as Button

	if _end_turn_button != null:
		# 发射和结束回合合并成一个按钮（2026-11-08）：就绪/角度两态是「发射」，
		# 其余状态是「结束回合」（空过）。具体由 _on_turn_action_pressed 分流。
		_end_turn_button.pressed.connect(_on_turn_action_pressed)
	_reset_button = get_node_or_null("../UI/SettingsPopup/ResetButton") as Button
	if _reset_button != null:
		_reset_button.pressed.connect(reset_match)
	_camera = get_node_or_null("../ShakeCamera") as ShakeCamera
	_vfx = get_node_or_null("../Vfx") as Vfx
	_owner_hp_label = get_node_or_null("../UI/Overlay/OwnerHp") as Label
	_player_hp_label = get_node_or_null("../UI/PlayerHud/Avatar/hp/value") as Label
	_enemy_hp_label = get_node_or_null("../UI/EnemyHud/Avatar/hp/value") as Label
	_player_mana_hud = get_node_or_null("../UI/PlayerHud/PlayerMana") as ManaHud
	_enemy_mana_hud = get_node_or_null("../UI/EnemyHud/EnemyMana") as ManaHud
	_refresh_mana_hud() # 开局 0 水晶：filled 全隐藏、empty 插槽常显
	# 主动技（2026-12-22）：我方按钮可点击 + 悬停蓝光；敌方按钮置灰（bot 决定是否发动）
	_player_active_skill = get_node_or_null("../UI/PlayerHud/ActiveSkill") as Button
	_enemy_active_skill = get_node_or_null("../UI/EnemyHud/ActiveSkill") as Button
	if _player_active_skill != null:
		_player_active_skill.pressed.connect(_on_player_active_skill_pressed)
		_player_active_skill.mouse_entered.connect(_on_player_active_skill_hover.bind(true))
		_player_active_skill.mouse_exited.connect(_on_player_active_skill_hover.bind(false))
		_player_active_skill_glow = _make_active_skill_glow()
	_sync_active_skill_cost_labels()
	# 卡牌（C2）：手牌区视图（HandView 挂在 Hand / EnemyHand 上）+ 牌库剩余数字
	_hand_view = get_node_or_null("../UI/PlayerHud/Hand") as HandView
	_enemy_hand_view = get_node_or_null("../UI/EnemyHud/EnemyHand") as HandView
	_player_deck_count = get_node_or_null("../UI/RightPanel/PlayerDeck/Count") as Label
	_enemy_deck_count = get_node_or_null("../UI/RightPanel/EnemyDeck/Count") as Label
	if _hand_view != null:
		_hand_view.card_clicked.connect(_on_hand_card_clicked)
		_hand_view.card_hovered.connect(_on_hand_card_hover)
		_hand_view.card_drag_dropped.connect(_on_hand_card_dropped)
	_card_system = CardSystem.new()
	_card_system.rng_seed = card_rng_seed
	_card_system.setup()
	_card_system.state_changed.connect(_on_card_state_changed)
	_card_system.fatigue_damage.connect(_on_card_fatigue_damage)
	# C4：选牌期层 / 抽牌预览层（UI 最上层）
	_mulligan_layer = get_node_or_null("../UI/MulliganLayer") as MulliganLayer
	_card_preview_layer = get_node_or_null("../UI/CardPreviewLayer") as CardPreviewLayer
	if _mulligan_layer != null:
		_mulligan_layer.confirm_requested.connect(_on_mulligan_confirm_requested)
		_mulligan_layer.confirm_anim_finished.connect(_on_mulligan_anim_finished)
	# 设置弹窗（C1）：齿轮开合；投降判负；「设置」选项按钮在场景里置灰占位。
	_settings_button = get_node_or_null("../UI/SettingsButton") as Button
	_settings_popup = get_node_or_null("../UI/SettingsPopup") as Control
	_surrender_button = get_node_or_null("../UI/SettingsPopup/SurrenderButton") as Button
	if _settings_button != null:
		_settings_button.pressed.connect(_toggle_settings_popup)
	if _surrender_button != null:
		_surrender_button.pressed.connect(_on_surrender_pressed)
	owner_hp_changed.connect(_on_owner_hp_changed)
	owner_pending_damage_changed.connect(_on_owner_pending_damage_changed)
	_update_owner_hp_label()
	if _turn_controller != null and _turn_controller.has_signal(&"piece_launched"):
		_turn_controller.piece_launched.connect(_on_piece_launched)
	# 瞄准子态一变就刷新合并按钮的文字/配色（PLAYER_TURN 内部的状态变化
	# 不会触发 _enter，所以必须单独接这条信号）。
	if _turn_controller != null and _turn_controller.has_signal(&"aim_state_changed"):
		_turn_controller.aim_state_changed.connect(_on_aim_state_changed)

	_begin_match_setup() # 决定先手 + 发牌 + 进选牌期（C4）
	_enter(phase) # 开局停在 TURN_START，让玩家从头看到一整圈


func _physics_process(delta: float) -> void:
	_settled_pairs.clear() # 一次接触开始只结算一次；每物理帧重置（见 _on_piece_bumped）
	_tick_freeze_delay()   # 仅 collision_pause_enabled = true 时才会真拉起冻结；默认空转

	# **表现期间不推进阶段、也不累计停留时间**（见 is_presenting）。
	# 碰撞暂停默认关；抖动期间仍然不推进阶段，避免玩家在画面抖着时瞄准。
	if is_presenting():
		return
	# 选牌期 / 卡牌动效期间：阶段机停摆、不累计 dwell（仅 ESC 打开设置例外【未实现】）
	if is_ui_locked():
		return

	_dwell += delta

	# 至多一条边，用 if 不用 while（红线 #3）
	var next := _poll(delta)
	if next == NO_TRANSITION:
		return

	var from := phase
	_leave(from)
	phase = next
	_enter(next, from)
	phase_changed.emit(from, next)


## 当前阶段的完成条件。未完成返回 NO_TRANSITION。
func _poll(delta: float) -> int:
	if match_over:
		return NO_TRANSITION
	match phase:
		Phase.TURN_START:
			# 进新回合也要全场静止 —— 敌方棋子可能还没停稳
			if _dwell >= dwell_sec and _board_at_rest(delta):
				return Phase.PLAYER_TURN
		Phase.PLAYER_TURN:
			if _launched_this_phase:
				_launched_this_phase = false
				return Phase.MOTION
			# 结束回合的意愿可能是在 MOTION 期间点的，所以在这个阶段才被兑现
			if _end_turn_requested and _board_at_rest(delta):
				return Phase.TURN_END
		Phase.MOTION:
			# ZOC 分两拍走完：等静止 → 播 zoc（检查）→ 播 attack/be_hit 并结算。
			# **两拍期间 MOTION 都不结束**，玩家不能趁动画还在播的时候操作（决策 4）。
			if _zoc_stage == ZocStage.DONE:
				return _hub_of(_active_owner) # 谁发起的就回谁那儿，不写死回 PLAYER_TURN
			if _zoc_stage == ZocStage.WINDUP:
				_zoc_timer -= delta
				if _zoc_timer <= 0.0:
					_strike_zoc()
				return NO_TRANSITION
			if _board_at_rest(delta):
				_start_zoc_check()
			return NO_TRANSITION
		Phase.TURN_END:
			if _dwell >= dwell_sec:
				return Phase.ENEMY_TURN
		Phase.ENEMY_TURN:
			# 与 PLAYER_TURN 同构：出手走 MOTION，收工后回 TURN_START。
			# "收工"由 bot 调 `request_end_turn()` 声明 —— 和玩家按按钮是同一个意愿位。
			if _launched_this_phase:
				_launched_this_phase = false
				return Phase.MOTION
			if _end_turn_requested and _board_at_rest(delta):
				return Phase.TURN_START
	return NO_TRANSITION


## 某一方的枢纽阶段。`MOTION` 与"轮到谁"都靠它对应。
func _hub_of(owner: int) -> int:
	return Phase.PLAYER_TURN if owner == 0 else Phase.ENEMY_TURN


## `from` = 从哪个阶段来的。**枢纽阶段会被 `MOTION` 回访**（打完回到发起方的枢纽），
## 所以要区分"回合开始"和"刚出完手回来" —— 靠 `from != MOTION`。
func _enter(p: Phase, from: int = NO_TRANSITION) -> void:
	_dwell = 0.0
	_rest_frames = 0
	_rest_wait = 0.0 # 静止等待按阶段各自计时，免得上个阶段的等待算到这个阶段头上

	match p:
		Phase.TURN_START:
			# 敌方回合结束没有独立 TURN_END 阶段；这里补一次回合末结算（等技能系统落地
			# 再把这段挪到正式的 TURN_END(owner=1)）。棋子已经静止、ZOC 也已结算完。
			if from == Phase.ENEMY_TURN:
				_settle_owner_pending_damage()
			launch_available[0] = true # 玩家的边锁：新回合重开
			_actor = null # 上回合的行动角色作废
			_active_owner = 0 # 下一个是玩家的回合；显示层照着画控制域
			# 结束回合的意愿在上一个阶段就被兑现了。玩家那条路会经过 TURN_END（在那儿清），
			# 敌方那条路是 ENEMY_TURN → TURN_START 直连 —— 不在这儿一并清，它会一路带到下一回合。
			_end_turn_requested = false
		Phase.PLAYER_TURN:
			_active_owner = 0
			# 自己的回合开始（不是 MOTION 打完回访）：水晶 +1 并刷新（消耗的灰水晶充能完毕）；抽 1 张牌
			if from != Phase.MOTION:
				_start_turn_mana(0)
				_draw_for_turn(0)
		Phase.ENEMY_TURN:
			# 玩家回合末的归属方结算：TURN_END 停留结束、进入敌方回合前。
			# 现阶段没有回合结束技能；等技能系统落地后，这个调用点要放到技能之后。
			if from == Phase.TURN_END:
				_settle_owner_pending_damage()
			_active_owner = 1
			# **只有"敌方回合开始"才重开它的边锁**。从 MOTION 回来的那次是它自己刚出完手，
			# 重开会让它一回合打两发 —— 和玩家那边是同一个坑（枢纽会被 MOTION 回访）。
			if from != Phase.MOTION:
				launch_available[1] = true
				_start_turn_mana(1)
				_draw_for_turn(1)
		Phase.TURN_END:
			_end_turn_requested = false # 意愿被兑现了，清掉

	_update_button()
	_update_label()
	_refresh_mana_highlight()
	_refresh_glow_states()


func _leave(p: Phase) -> void:
	if p == Phase.MOTION:
		_zoc_stage = ZocStage.NONE # ZOC 表现在 MOTION 内部走完，进来时复位
	# 离开**任何一方的枢纽**都清掉选中/蓄力。否则会出现"棋子停在蓄力态、但已经进了
	# 对方回合"这种悬挂状态 —— 玩家选中棋子后直接点结束回合时，没有任何东西在动，
	# 静止闸门会立刻放行。bot 出手前也会选中它要用的那枚，同样要清。
	if (p == Phase.PLAYER_TURN or p == Phase.ENEMY_TURN) \
			and _turn_controller != null and is_instance_valid(_turn_controller):
		_turn_controller.clear_selection()


# ---------- 对外 ----------

## 选牌期 / 卡牌动效期间：阶段机与一切操作停摆（仅 ESC 打开设置例外【未实现】）。
func is_ui_locked() -> bool:
	return _mulligan_active or _card_animating


func _sync_ui_lock() -> void:
	if _settings_button != null and is_instance_valid(_settings_button):
		_settings_button.disabled = is_ui_locked()
	_refresh_glow_states() # 锁 / 解锁都改变「此刻能不能出牌」→ 绿光跟着变


## 操作许可：只有"我的回合"、本回合还没发射过、**且没有表现在播**，才允许选中/蓄力。
## TurnController 每次按下左键前问一句（spec："操作许可由阶段机发放"）。
func can_operate_pieces() -> bool:
	return phase == Phase.PLAYER_TURN and launch_available[0] and not is_presenting() \
			and not match_over and not _popup_open() and not is_ui_locked()


# ---------- 费用（水晶） ----------

## 某一方自己的回合开始：水晶 `mana_growth` 增长（夹 `mana_cap`）并**刷新** ——
## 上回合被消耗（灰掉）的水晶全部充能完毕（mana 回到上限）。
## 2026-12-22 用户定：初值 0；第 1 回合我方行动开始 1 颗、敌方行动开始 1 颗；第 2 回合各 2 颗……
func _start_turn_mana(owner_id: int) -> void:
	if owner_id < 0 or owner_id >= mana_max.size():
		return
	var new_max: int = mini(mana_max[owner_id] + mana_growth, mana_cap)
	mana_max[owner_id] = new_max
	mana[owner_id] = new_max
	mana_changed.emit(owner_id, mana[owner_id], mana_max[owner_id])
	_refresh_mana_hud()


## 消耗费用（C2 出牌 / 主动技都走这里）。不够返回 false。
## **消耗的水晶不消失**：显示层给已消耗的水晶盖黑色半透明蒙版（ManaHud），
## 直到该方下个回合开始刷新回满。返回是否扣费成功。
func spend_mana(owner_id: int, amount: int) -> bool:
	if owner_id < 0 or owner_id >= mana.size() or amount < 0:
		return false
	if mana[owner_id] < amount:
		return false
	mana[owner_id] -= amount
	mana_changed.emit(owner_id, mana[owner_id], mana_max[owner_id])
	_refresh_mana_hud()
	return true


func _refresh_mana_hud() -> void:
	if _player_mana_hud != null and is_instance_valid(_player_mana_hud):
		_player_mana_hud.set_values(mana[0], mana_max[0])
	if _enemy_mana_hud != null and is_instance_valid(_enemy_mana_hud):
		_enemy_mana_hud.set_values(mana[1], mana_max[1])
	_refresh_mana_highlight()
	_refresh_glow_states() # 水晶数变了 → 可打出 / 可发动的绿光跟着变（含 0 费牌）


# ---------- 主动技（2026-12-22：只做费用交互，当前无任何效果） ----------

## 主动技能否发动：自己的回合、本回合还没发射、没有表现/弹窗在播、可用水晶 >= 费用。
func can_use_active_skill(owner_id: int) -> bool:
	if match_over or owner_id < 0 or owner_id >= mana.size():
		return false
	if is_presenting() or _popup_open() or is_ui_locked():
		return false
	if mana[owner_id] < active_skill_cost:
		return false
	if owner_id == 0:
		return phase == Phase.PLAYER_TURN and launch_available[0]
	return phase == Phase.ENEMY_TURN and launch_available[1]


## 发动主动技：**当前没有任何效果**，只消耗 `active_skill_cost` 颗水晶
## （消耗从远端开始，由 ManaHud 的黑色蒙版显示）。玩家点击 / EnemyBot 决策共用这个入口。
func use_active_skill(owner_id: int) -> bool:
	if not can_use_active_skill(owner_id):
		return false
	return spend_mana(owner_id, active_skill_cost)


func _on_player_active_skill_pressed() -> void:
	use_active_skill(0)


func _on_player_active_skill_hover(on: bool) -> void:
	_player_active_skill_hovered = on
	_refresh_mana_highlight()


## 悬停我方主动技 / 手牌时：若此刻花得起（我方行动窗口 + 费用够），把**最新 N 颗正常可用的
## 水晶**描蓝；否则不高亮（可用水晶 < N 时也不高亮）。离开 / 状态变化都会重新计算。
## 蓝光只在我方行动回合 + 鼠标 cover 主动技或卡牌时出现（2026-12-22 用户确认）。
func _refresh_mana_highlight() -> void:
	if _player_mana_hud == null or not is_instance_valid(_player_mana_hud):
		return
	var cost := 0
	if _player_active_skill_hovered:
		cost = active_skill_cost
	elif _hover_card_cost > 0:
		cost = _hover_card_cost
	var n := cost if _player_can_highlight(cost) else 0
	_player_mana_hud.set_highlight_count(n)


## 我方此刻能否为 `cost` 颗水晶点亮悬停蓝光（= 我方行动窗口内、费用够）。
func _player_can_highlight(cost: int) -> bool:
	if cost <= 0 or match_over or is_presenting() or _popup_open() or is_ui_locked():
		return false
	if phase != Phase.PLAYER_TURN or not launch_available[0]:
		return false
	return mana[0] >= cost


## 让主动技按钮上的费用角标显示与导出参数 `active_skill_cost` 一致（数据只有一个来源）。
func _sync_active_skill_cost_labels() -> void:
	for path in ["../UI/PlayerHud/ActiveSkill/Cast/value", "../UI/EnemyHud/ActiveSkill/Cast/value"]:
		var lbl := get_node_or_null(path) as Label
		if lbl != null:
			lbl.text = str(active_skill_cost)


## 我方主动技按钮的圆形辉光（标准型，`ShapeGlow` + shape_glow.gdshader）。垫在按钮底图 / 图标之下。
func _make_active_skill_glow() -> ShapeGlow:
	if _player_active_skill == null:
		return null
	var glow := ShapeGlow.new()
	glow.name = "Glow"
	glow.shape = ShapeGlow.Shape.CIRCLE
	glow.edge_width = 2.0
	glow.halo_width = 6.0
	glow.halo_strength = 0.55
	glow.ring_strength = 0.5
	glow.ring_half_width = 1.4
	glow.pulse_speed = 0.65
	glow.pulse_depth = 0.35
	_player_active_skill.add_child(glow)
	_player_active_skill.move_child(glow, 0) # 垫在底图 / 图标下面
	glow.fit_around(ACTIVE_SKILL_GLOW_CENTER, Vector2(ACTIVE_SKILL_GLOW_RADIUS, ACTIVE_SKILL_GLOW_RADIUS))
	return glow


## 标准型辉光的状态裁决（2026-12-23，见 design/50-presentation/glow.md）：**绿 = 此刻真的能操作**。
##   · 手牌第 i 张：`can_play_card(i)`（与出牌 / 抓牌丢棋盘共用同一门槛：行动窗口 + 费用够）
##   · 我方主动技：`can_use_active_skill(0)`
## 会影响这两者判定的事件之后都要调：阶段切换 / 水晶变化 / 出手 / UI 锁 / 弹窗 / 抖屏起止 / 手牌变化。
## 蓝（水晶费用联动）由 `_refresh_mana_highlight` 管；卡牌拖拽黄光由 CardWidget 自己管。
func _refresh_glow_states() -> void:
	if _hand_view != null and is_instance_valid(_hand_view) and _card_system != null:
		for i in _card_system.hand[0].size():
			_hand_view.set_card_playable(i, can_play_card(i))
	if _player_active_skill_glow != null and is_instance_valid(_player_active_skill_glow):
		if can_use_active_skill(0):
			_player_active_skill_glow.light(GlowPalette.ACTIONABLE)
		else:
			_player_active_skill_glow.set_lit(false)


## 设置弹窗开着视作「有模态 UI」：不给操作许可，否则点弹窗空白处会穿透点到棋盘。
func _popup_open() -> bool:
	return _settings_popup != null and is_instance_valid(_settings_popup) \
			and _settings_popup.visible


func _toggle_settings_popup() -> void:
	if _settings_popup == null or not is_instance_valid(_settings_popup):
		return
	_settings_popup.visible = not _settings_popup.visible
	if _settings_popup.visible and _turn_controller != null and is_instance_valid(_turn_controller) \
			and _turn_controller.has_method(&"clear_selection"):
		_turn_controller.clear_selection() # 打开弹窗时收起选中/瞄准，免得拖拽状态挂着
	_refresh_glow_states() # 弹窗开着 = 有模态 UI = 此刻不能出牌 → 绿光收掉；关掉后恢复


func _hide_settings_popup() -> void:
	if _settings_popup != null and is_instance_valid(_settings_popup):
		_settings_popup.visible = false
		_refresh_glow_states()


func _on_surrender_pressed() -> void:
	surrender(0)


## 投降：本局判负，对方获胜（设置弹窗 → 投降）。
## 「头像直接爆炸」的视觉【未实现】——留给表现层（C4）。
func surrender(owner_id: int) -> void:
	if match_over:
		return
	if owner_id < 0 or owner_id >= 2:
		return
	match_over = true
	winner = 1 - owner_id
	_hide_settings_popup()
	if _turn_controller != null and is_instance_valid(_turn_controller) \
			and _turn_controller.has_method(&"clear_selection"):
		_turn_controller.clear_selection()
	_update_button()
	_update_owner_hp_label()
	_refresh_glow_states() # 对局结束 → 绿光全灭


## 敌方回合的出手许可。**与玩家共用同一个发射边锁机制**（决策 11：
## 输入许可统一由阶段机发放）—— bot 不问这套，就绕过了边锁，"每回合一次"立刻失效。
func can_enemy_launch() -> bool:
	return phase == Phase.ENEMY_TURN and launch_available[1] and not is_presenting() \
			and not match_over and not is_ui_locked()


## 全场是否已停稳。**纯查询，不碰阶段机的去抖计数** —— bot 用它决定"现在能不能出手"，
## 若直接调 `_board_at_rest(0)` 会把阶段机的 `_rest_frames` / `_rest_wait` 搅乱。
func board_is_resting() -> bool:
	for node in _pieces:
		if not is_instance_valid(node):
			continue
		var body := node as RigidBody2D
		if body != null and _piece_is_moving(body):
			return false
	return true


## 这一枚在动吗。**"什么算在动"只在这里定义一次**，`_board_at_rest` 与 `board_is_resting` 共用。
func _piece_is_moving(body: RigidBody2D) -> bool:
	return body.linear_velocity.length_squared() > rest_lin_speed * rest_lin_speed \
			or absf(body.angular_velocity) > rest_ang_speed


## 表现是否还在播（碰撞暂停[默认关] / 屏幕抖动）。**阶段机与操作许可都靠它放行**（决策 4 的"表现排空"）。
##
## 两件事都要拦，理由各不一样：
##   · 碰撞暂停：仅当 `collision_pause_enabled = true` 时才可能发生；默认关，不拦物理/阶段
##   · 抖动：相机一动，`get_global_mouse_position()` 就跟着偏（实测），
##     不拦的话玩家会在画面还抖着的时候开始蓄力，瞄准方向是抖的
func is_presenting() -> bool:
	if _impact_frozen:
		return true
	return _camera != null and is_instance_valid(_camera) and _camera.is_shaking()


## 此刻轮到哪一方行动。**显示层靠它来决定画谁的控制域**，选择层靠它决定"哪些棋子能点"
## —— 归属判定收在这里，而不是写死在棋子身上（写死会让敌方永远选不中，见 player.gd 的 is_selectable）。
##
## 值是 `_enter` 里按阶段写下的，**不是从 `phase` 现算**：`MOTION` 期间"轮到谁"不变，
## 而 `phase == PLAYER_TURN ? 0 : 1` 这种写法会把 `MOTION` 判成敌方回合，ZOC 圈会画错边。
func active_owner_id() -> int:
	return _active_owner


## 本回合的行动角色（发射出去的那一枚）。NULL 表示本回合还没发射过。
## ZOC 结算从它的控制域出发；调试显示也用它来高亮。
func actor_piece() -> Node2D:
	return _actor if _actor != null and is_instance_valid(_actor) else null


# ---------- 调试接口（Debug-lite） ----------
# 只给 debug_panel / 探针用。不要把它们接进正常玩法路径。

## 强制跳到某个阶段。不做动画/冻结/抖动的排空检查 —— 这是调试工具，允许破坏时序。
func debug_force_phase(target_phase: int) -> bool:
	if match_over:
		return false
	if target_phase < Phase.TURN_START or target_phase > Phase.ENEMY_TURN:
		return false
	var from := phase
	_leave(from)
	phase = target_phase
	_end_turn_requested = false
	_launched_this_phase = false
	match phase:
		Phase.TURN_START:
			_actor = null
			_active_owner = 0
			launch_available[0] = true
		Phase.PLAYER_TURN:
			_actor = null
			_active_owner = 0
			launch_available[0] = true
		Phase.ENEMY_TURN:
			_actor = null
			_active_owner = 1
			launch_available[1] = true
		_:
			pass
	_enter(phase, from)
	phase_changed.emit(from, phase)
	return true


## 直接设置某归属方的待结算伤害（调试用；会发信号刷新 UI）。
func debug_set_owner_pending_damage(owner_id: int, amount: int) -> void:
	if owner_id < 0 or owner_id >= owner_pending_damage.size():
		return
	owner_pending_damage[owner_id] = maxi(0, amount)
	owner_pending_damage_changed.emit(owner_id, owner_pending_damage[owner_id])


## 直接对某个棋子施加伤害（走正常路由：>0 扣血，0 血进所属归属方待结算池）。
func debug_apply_damage_to(piece: RigidBody2D, amount: int) -> int:
	if piece == null or not is_instance_valid(piece):
		return 0
	return _apply_damage_to(piece, amount)


## 把伤害结算到某个归属方的血量池上。返回实际扣掉多少（血量下限 0）。
##
## **只由回合末结算调用**（`_settle_owner_pending_damage()`）。平时对棋子的攻击
## 不再直接改归属方血量，而是先进 `owner_pending_damage`。
func damage_owner(who: int, amount: int) -> int:
	if who < 0 or who >= owner_hp.size() or amount <= 0:
		return 0
	var before := owner_hp[who]
	owner_hp[who] = maxi(0, before - amount)
	var dealt := before - owner_hp[who]
	if dealt > 0:
		owner_hp_changed.emit(who, owner_hp[who])
	return dealt


## 0 血棋子受到攻击时，伤害进入**它所属归属方**的待结算池。
## 不是攻击方的“头像攻击力”——归属方血量只扣自己阵营的账。
func add_owner_pending_damage(owner_id: int, amount: int) -> void:
	if owner_id < 0 or owner_id >= owner_pending_damage.size() or amount <= 0:
		return
	owner_pending_damage[owner_id] += amount
	owner_pending_damage_changed.emit(owner_id, owner_pending_damage[owner_id])


## 回合末统一结算：先把双方待结算池快照下来，再各自打到自己归属方，随后清零。
## 这是一个**逻辑占位**；`owner_damage_settled` 信号留给后期动效/表演。
func _settle_owner_pending_damage() -> void:
	var pending := owner_pending_damage.duplicate()
	var has_any := false
	for amount in pending:
		if amount > 0:
			has_any = true
			break
	if not has_any:
		return

	for i in owner_pending_damage.size():
		owner_pending_damage[i] = 0
		owner_pending_damage_changed.emit(i, 0)

	for i in pending.size():
		var amount: int = pending[i]
		if amount <= 0:
			continue
		var dealt := damage_owner(i, amount)
		owner_damage_settled.emit(i, dealt)

	_check_match_over()


func _check_match_over() -> void:
	if match_over:
		return
	var p0: int = owner_hp[0] if owner_hp.size() > 0 else 0
	var p1: int = owner_hp[1] if owner_hp.size() > 1 else 0
	if p0 <= 0 and p1 <= 0:
		match_over = true
		winner = -1 # 平局
	elif p0 <= 0:
		match_over = true
		winner = 1
	elif p1 <= 0:
		match_over = true
		winner = 0
	if match_over:
		print("对局结束：%s" % ("平局" if winner == -1 else "%s胜" % OWNER_NAMES[winner]))
		_update_owner_hp_label()
		_update_button()
		_update_label()
		_refresh_glow_states() # 对局结束 → 绿光全灭


## 棋子名单增删。阶段机 `_ready` 时从 `pieces` 组播一次种；
## 之后**运行时新生成 / 被销毁的棋子**（将来的召唤物）靠这两个方法进出名单。
##
## 不做成每帧重新扫组：`get_nodes_in_group` 每次调用都会新建一个数组，
## 会违反"静止判定每物理帧零分配"的性能红线（见 constraints.md）。
func register_piece(p: Node) -> void:
	if p == null or _pieces.has(p):
		return
	_pieces.append(p)
	# 连上"撞到另一枚棋子"的上报。棋子只报事实，怎么结算由这里决定。
	if p.has_signal(&"bumped") and not p.bumped.is_connected(_on_piece_bumped):
		p.bumped.connect(_on_piece_bumped.bind(p))


func unregister_piece(p: Node) -> void:
	_pieces.erase(p)


## 声明"轮到的那一方不再出手了"。**玩家按结束回合按钮、bot 决策完都走这里** ——
## 同一个意愿位，所以"点了只记下、静止后才真的走"这条对双方自动成立。
func request_end_turn() -> void:
	if match_over or is_ui_locked():
		return
	if phase == Phase.PLAYER_TURN or phase == Phase.MOTION or phase == Phase.ENEMY_TURN:
		_end_turn_requested = true


## 重开一局（ResetButton）：棋子回到**开局快照**、归属方血量回满、回合从 `TURN_START` 重来。
##
## 棋子那边的快照是它在 `_ready` 时自己存的，所以"初始位置/血量/攻击力"就是你在编辑器里摆的值。
func reset_match() -> void:
	# 1. 棋子：位置 / 自转 / 速度 / 血量 / 攻击力 / 朝向 / 动画 / 蓄力 / 选中 / 描边
	for node in _pieces:
		if is_instance_valid(node) and node.has_method(&"reset_to_home"):
			node.reset_to_home()

	# 2. 归属方血量池回满；待结算伤害清零；对局状态复位
	for i in owner_hp.size():
		owner_hp[i] = owner_max_hp
		owner_hp_changed.emit(i, owner_hp[i])
	for i in owner_pending_damage.size():
		owner_pending_damage[i] = 0
		owner_pending_damage_changed.emit(i, 0)
	for i in mana.size():
		mana[i] = 0
		mana_max[i] = 0
		mana_changed.emit(i, 0, 0)
	_hover_card_cost = 0
	_player_active_skill_hovered = false
	_pending_player_hide = 0
	_pending_enemy_hide = 0
	_suppress_card_refresh = false
	_refresh_mana_hud()
	match_over = false
	winner = -1

	# 3. 本回合瞬时量
	_actor = null
	_end_turn_requested = false
	_launched_this_phase = false
	_settled_pairs.clear()

	# 4. ZOC 表现有可能停在半路（比如重置时正播着 zoc），一并清掉
	_zoc_stage = ZocStage.NONE
	_zoc_timer = 0.0
	_zoc_damage = 0
	_zoc_target = null
	_zoc_coverers = []

	# 5. 表现闸门也要清：可能正冻着物理（重置落在冻结窗口内）、或正抖着画面。
	#    不清冻结会把伤害打到刚复位的棋子上；不清抖动会让新一局开局先抖一下。
	#    按钮不受阶段机管辖，所以这两个状态是真的够得着的。
	_clear_impact_freeze()
	if _camera != null and is_instance_valid(_camera):
		_camera.stop()
	if _vfx != null and is_instance_valid(_vfx):
		_vfx.clear() # 旧一局的刀光/爆炸别飘进新一局
	_hide_settings_popup()

	if _turn_controller != null and is_instance_valid(_turn_controller):
		_turn_controller.clear_selection()

	# 6. 回到开局阶段（_enter 会打开发射边锁、复位 _actor、刷新按钮与阶段名）
	var from := phase
	phase = Phase.TURN_START
	_begin_match_setup() # 新一局：重新决定先手 + 发牌 + 进选牌期
	_enter(phase)
	phase_changed.emit(from, Phase.TURN_START)
	_update_owner_hp_label()


# ---------- 卡牌（C2 2026-12-22） ----------
#
# 出牌是 PLAYER_TURN 枢纽上的**动作**（不切阶段）；"此刻允不允许操作"由这里统一裁决。
# 三条不能破的约束（design/30-card/PRD.md）：
#   · 它是动作，MUST NOT 引起阶段切换
#   · 它 MUST NOT 把"每回合一次发射"变成可累加的次数资源
#   · 0 费卡使"还能操作"永不为空，所以回合结束只能由按钮显式声明
#
# C2 只做「费用 / 手牌流转」：效果出口 `_resolve_card_effect` 是空壳，C3 按 effect_id 查
# 效果注册表经 EffectResolver 落地（含目标选择）。

## 这张手牌此刻能不能打（play_card 与「抓牌丢棋盘」共用同一套门槛）。
func can_play_card(hand_index: int) -> bool:
	if _card_system == null or match_over:
		return false
	if phase != Phase.PLAYER_TURN or not launch_available[0]:
		return false
	if is_presenting() or _popup_open() or is_ui_locked():
		return false
	if hand_index < 0 or hand_index >= _card_system.hand[0].size():
		return false
	var card: CardDef = _card_system.hand[0][hand_index]
	return card != null and mana[0] >= card.cost


## 玩家使用手牌里的第 hand_index 张牌。返回是否真的打出了。
## 要求我方行动窗口（PLAYER_TURN、本回合未发射、无表现/弹窗在播）、费用足够。
## 成功：移出手牌进弃牌 → 扣费（花不起时不扣）→ 占位效果 → 返回 true。
func play_card(hand_index: int, _target: Variant = null) -> bool:
	if not can_play_card(hand_index):
		return false
	var card: CardDef = _card_system.hand[0][hand_index]
	if not _card_system.remove_from_hand(0, hand_index):
		return false
	if card.cost > 0:
		spend_mana(0, card.cost)
	if _turn_controller != null and is_instance_valid(_turn_controller) 			and _turn_controller.has_method(&"clear_selection"):
		_turn_controller.clear_selection() # 出牌时收起棋盘选中/瞄准
	_resolve_card_effect(card, _target)
	return true


## 卡牌效果出口（C2 空壳）。C3：按 CardDef.effect_id 查效果注册表 → 产出事件 → EffectResolver 落地。
func _resolve_card_effect(_card: CardDef, _target: Variant) -> void:
	pass


func _on_hand_card_clicked(index: int) -> void:
	play_card(index)


## 棋盘在屏幕上的矩形（世界 table_rect 经相机变换）。抓牌丢棋盘用它判落点。
func board_screen_rect() -> Rect2:
	var world := Rect2(161.0, 61.0, 460.0, 340.0)
	for node in _pieces:
		var tr = node.get("table_rect")
		if tr is Rect2:
			world = tr
			break
	var xf := get_viewport().get_canvas_transform()
	var p0: Vector2 = xf * world.position
	var p1: Vector2 = xf * world.end
	return Rect2(p0, p1 - p0)


## 抓牌松手（HandView 发出）：落点在棋盘内且能出牌 → 视作使用：
## c) 丢入瞬间 play_card（移出手牌/扣费/进弃牌 → 计数器与扇形立刻更新）；
##    拖拽的这张控件挪到预览层留在落点 → 停滞 `dropped_card_hold_sec`(1s) → 燃烧（临时效果）→ 销毁。
## 否则（丢在棋盘外 / 费用不够 / 不在行动窗口）→ 原路飞回手牌槽位。
func _on_hand_card_dropped(index: int, widget: CardWidget, drop_pos: Vector2) -> void:
	if widget == null or not is_instance_valid(widget):
		return
	var in_board: bool = board_screen_rect().has_point(drop_pos)
	if not in_board or not can_play_card(index):
		if _hand_view != null and is_instance_valid(_hand_view):
			_hand_view.return_dragged_widget(widget)
		return
	if _hand_view != null and is_instance_valid(_hand_view):
		_hand_view.detach_widget(widget) # 刷新手牌时别把它 free 掉
	if not play_card(index):
		if _hand_view != null and is_instance_valid(_hand_view):
			_hand_view.return_dragged_widget(widget)
		return
	widget.end_drag_visual()
	widget.set_playable(false) # 已经打出去了：拖拽黄光 / 可打出绿光都收掉（别跟着燃烧卡飘）
	widget.hover_preview_enabled = false
	widget.mouse_filter = Control.MOUSE_FILTER_IGNORE
	widget.focus_mode = Control.FOCUS_NONE
	widget.z_index = 0
	if _card_preview_layer != null and is_instance_valid(_card_preview_layer):
		widget.reparent(_card_preview_layer, true)
		_burn_dropped_card(widget) # 异步：停滞 1s → 燃烧 → 释放
	else:
		widget.queue_free()


## 丢入棋盘的卡：停滞 `dropped_card_hold_sec` 后再进燃烧效果（当前临时效果）。
func _burn_dropped_card(w: CardWidget) -> void:
	await get_tree().create_timer(dropped_card_hold_sec).timeout
	if not is_instance_valid(w):
		return
	if _card_preview_layer == null or not is_instance_valid(_card_preview_layer):
		w.queue_free()
		return
	_card_preview_layer.burn_card(w, 0.6)
	await get_tree().create_timer(0.65).timeout
	if is_instance_valid(w):
		w.queue_free()


func _on_hand_card_hover(index: int, on: bool) -> void:
	if on and _card_system != null and index >= 0 and index < _card_system.hand[0].size():
		var c: CardDef = _card_system.hand[0][index]
		_hover_card_cost = c.cost if c != null else 0
	else:
		_hover_card_cost = 0
	_refresh_mana_highlight()


func _on_card_state_changed(_owner_id: int) -> void:
	if _suppress_card_refresh:
		return
	_refresh_card_ui()


## 疲劳伤害：牌库空时抽牌（1、2、3……递增）直接打归属方血量；归零即败（查胜负）。
func _on_card_fatigue_damage(owner_id: int, amount: int) -> void:
	if amount <= 0:
		return
	damage_owner(owner_id, amount)
	_check_match_over()


## 把 CardSystem 的状态刷到 UI：我方手牌（CardWidget 列表）、敌方手牌（牌背）、牌库剩余数。
func _refresh_card_ui() -> void:
	if _card_system == null:
		return
	_hover_card_cost = 0 # 手牌重建 → 旧悬停失效
	var player_cards: Array = _card_system.hand[0]
	if _mulligan_active:
		# 选牌期：我方手牌在 MulliganLayer 的预览位里，手牌区为空
		if _hand_view != null and is_instance_valid(_hand_view):
			_hand_view.show_cards([], true, 0)
	else:
		# 抽牌预览期间：**布局仍按完整手牌数**（先引发扇形微调），末尾新卡控件先隐藏
		if _hand_view != null and is_instance_valid(_hand_view):
			_hand_view.show_cards(player_cards, true, _pending_player_hide)
	var enemy_cards: Array = _card_system.hand[1]
	if _pending_enemy_hide > 0:
		enemy_cards = enemy_cards.slice(0, maxi(enemy_cards.size() - _pending_enemy_hide, 0))
	if _enemy_hand_view != null and is_instance_valid(_enemy_hand_view):
		_enemy_hand_view.show_cards(enemy_cards, false)
	if _player_deck_count != null and is_instance_valid(_player_deck_count):
		_player_deck_count.text = str(_card_system.deck[0].size())
	if _enemy_deck_count != null and is_instance_valid(_enemy_deck_count):
		_enemy_deck_count.text = str(_card_system.deck[1].size())
	_refresh_mana_highlight()
	_refresh_glow_states() # 手牌变了（新建的控件默认不亮）→ 重新按 can_play_card 裁决绿光


# ---------- 对局开始 / 选牌期 / 抽牌动效（C4 2026-12-23） ----------

## 先手随机（同 starter_rng_seed → 同一先手）；force_first_owner >= 0 时强制。
func _roll_first_owner() -> int:
	if force_first_owner >= 0:
		return clampi(force_first_owner, 0, 1)
	var rng := RandomNumberGenerator.new()
	rng.seed = starter_rng_seed
	return rng.randi_range(0, 1)


## 新一局开场：决定先手 → 发牌（先手 3 / 后手 4）→ 打开选牌期（阶段机与操作被锁住）。
func _begin_match_setup() -> void:
	first_owner = _roll_first_owner()
	_card_animating = false
	_suppress_card_refresh = false
	_pending_player_hide = 0
	_pending_enemy_hide = 0
	_mulligan_active = true
	_hover_card_cost = 0
	_player_active_skill_hovered = false
	# 上一局遗留的落点卡 / 燃烧卡 / 抽牌预览一并清掉（重开一局不该带着旧特效）
	if _card_preview_layer != null and is_instance_valid(_card_preview_layer):
		_card_preview_layer.clear()
	if _card_system != null:
		_card_system.rng_seed = card_rng_seed
		_card_system.reset_match(first_owner)
		# 敌方不走换牌演出：起手即发好，后手方的水晶牌也立刻到位（玩家只看得到牌背/数量）
		_card_system.confirm_mulligan(1)
		if _mulligan_layer != null and is_instance_valid(_mulligan_layer):
			_mulligan_layer.open(first_owner, _card_system.hand[0])
	_refresh_card_ui()
	_sync_ui_lock()


## 选牌期「确定」：规则立即生效（换牌回牌库补抽 / 后手加水晶牌），随后播动画；
## 动画结束后 `_finish_mulligan()` 解锁并开始第一回合（后手则敌方回合先开始）。
func _on_mulligan_confirm_requested(marked: Array) -> void:
	if not _mulligan_active or _card_animating or _card_system == null:
		return
	var marked_idx: Array[int] = []
	for i in marked:
		marked_idx.append(int(i))
	marked_idx.sort()
	var replacements: Array[Dictionary] = []
	_suppress_card_refresh = true
	if not marked_idx.is_empty():
		replacements = _card_system.mulligan_replace(0, marked_idx)
	_card_system.confirm_mulligan(0) # 后手：追加 1 张水晶牌
	_suppress_card_refresh = false
	var total: int = _card_system.hand[0].size()
	var preview_count: int = CardSystem.SECOND_PLAYER_HAND if first_owner == 1 else CardSystem.STARTING_HAND
	var target_centers: Array = []
	for i in preview_count:
		if _hand_view != null and is_instance_valid(_hand_view):
			target_centers.append(_hand_view.slot_center_global(i, total))
		else:
			target_centers.append(Vector2(640.0, 640.0))
	if _anim_instant() or _mulligan_layer == null or not is_instance_valid(_mulligan_layer):
		if _mulligan_layer != null and is_instance_valid(_mulligan_layer):
			_mulligan_layer.hide_layer()
		_finish_mulligan()
		return
	_card_animating = true
	_sync_ui_lock()
	_mulligan_layer.play_confirm(marked_idx, replacements, target_centers)


func _on_mulligan_anim_finished() -> void:
	# 预览卡已经收缩摆到手牌区的位置：直接把这几张 CardWidget 接管成手牌，
	# 不再 hide 之后用 HandView 重建一遍（真机：确认后还会出现一次手牌区刷新）。
	if _mulligan_layer != null and is_instance_valid(_mulligan_layer):
		var widgets: Array = _mulligan_layer.take_widgets()
		if _hand_view != null and is_instance_valid(_hand_view) and _card_system != null:
			_hand_view.adopt_cards(_card_system.hand[0], widgets)
		_mulligan_layer.hide_layer()
	_finish_mulligan()


func _finish_mulligan() -> void:
	_mulligan_active = false
	_card_animating = false
	_sync_ui_lock()
	_refresh_card_ui()
	if first_owner == 1 and phase == Phase.TURN_START:
		_start_enemy_first_turn() # 我方后手：敌方回合先开始


func _start_enemy_first_turn() -> void:
	var from := phase
	_leave(from)
	phase = Phase.ENEMY_TURN
	_enter(Phase.ENEMY_TURN, NO_TRANSITION)
	phase_changed.emit(from, Phase.ENEMY_TURN)


## 无头探针下跳过所有卡牌动效（同步完成），避免 0.5s 计时拖慢回归。
func _anim_instant() -> bool:
	return DisplayServer.get_name() == "headless"


## 探针 / 调试用：跳过选牌期，按 first_owner_override（-1 = 保持当前）直接进入对局（起手已发好）。
func debug_skip_mulligan(first_owner_override: int = -1) -> void:
	if first_owner_override >= 0:
		first_owner = clampi(first_owner_override, 0, 1)
	if _mulligan_layer != null and is_instance_valid(_mulligan_layer):
		_mulligan_layer.hide_layer()
	if _card_system != null:
		_card_system.rng_seed = card_rng_seed
		_card_system.reset_match(first_owner)
		_card_system.confirm_mulligan(0)
		_card_system.confirm_mulligan(1)
	_mulligan_active = false
	_card_animating = false
	_pending_player_hide = 0
	_pending_enemy_hide = 0
	_suppress_card_refresh = false
	_sync_ui_lock()
	_refresh_card_ui()


## 某方回合开始的抽牌（从 CardSystem 拿结果，非无头下播动效）。
func _draw_for_turn(owner_id: int) -> void:
	if _card_system == null:
		return
	_suppress_card_refresh = true
	var results: Array = _card_system.draw_cards(owner_id, CardSystem.DRAW_PER_TURN)
	_suppress_card_refresh = false
	if _anim_instant():
		_pending_player_hide = 0
		_pending_enemy_hide = 0
		_refresh_card_ui()
		return
	if owner_id == 0:
		_play_player_draw_animation(results)
	else:
		_play_enemy_draw_animation(results)


## 我方抽牌演出（D 2026-12-23 改）：
##   a) 预览动画播放前先把手牌计数/布局更新（末尾新卡控件隐藏但占位）→ 引发扇形排布微调；
##   b) 仿照开局选牌入场：一张一张地抽 —— 每张在 **4 号位**（选牌期预览位 4）以预览规格出现
##      （从右侧画外飞入 + 卡背翻卡面），停 0.5s 后飞向手牌区最右侧；burn / fatigue 结果在 4 号位烧毁。
func _play_player_draw_animation(results: Array) -> void:
	if results.is_empty() or _card_preview_layer == null \
			or not is_instance_valid(_card_preview_layer):
		_refresh_card_ui()
		return
	_card_animating = true
	_sync_ui_lock()
	_hover_card_cost = 0
	_refresh_mana_highlight()
	var hand_new := 0
	for r in results:
		if r["outcome"] == &"hand":
			hand_new += 1
	# a) 动画前先更新"计数器"：手牌按最终数量排好（新卡先隐藏）→ 现有手牌立刻扇形微调
	_pending_player_hide = hand_new
	_refresh_card_ui()
	var total_hand: int = _card_system.hand[0].size()
	var next_new_idx: int = total_hand - hand_new
	var preview_center := Vector2(MulliganLayer.SLOT_XS[3], MulliganLayer.SLOT_Y) # 4 号位
	var cw := CardWidget.CARD_W
	var ch := CardWidget.CARD_H
	for r in results:
		# 1) 仿开局入场：从右侧画外飞入 4 号位，卡背翻卡面 + 轻微扭转
		var w: CardWidget = _card_preview_layer.spawn_preview(
				r["card"], MulliganLayer.FLY_IN_FROM, CardWidget.PREVIEW_SCALE)
		w.set_flip_angle(180.0)
		w.rotation = deg_to_rad(14.0)
		var fly := _card_preview_layer.create_tween().set_parallel(true)
		fly.set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		fly.tween_property(w, "position", preview_center - Vector2(cw, ch) * 0.5, card_fly_sec)
		fly.tween_property(w, "rotation", 0.0, card_fly_sec)
		fly.tween_method(w.set_flip_angle, 180.0, 0.0, card_fly_sec)
		await fly.finished
		w.clear_flip()
		await get_tree().create_timer(draw_preview_hold_sec).timeout
		if r["outcome"] == &"hand":
			# 2) 归位：飞到该卡在手牌区的新槽位（最右侧那一批，按抽牌顺序从左到右）
			var target: Vector2 = preview_center
			if _hand_view != null and is_instance_valid(_hand_view):
				target = _hand_view.slot_center_global(next_new_idx, total_hand)
			next_new_idx += 1
			_card_preview_layer.move_to(w, target, 1.0, card_fly_sec)
			await get_tree().create_timer(card_fly_sec + 0.02).timeout
			if is_instance_valid(w):
				w.queue_free()
			# 这张落位：把隐藏的对应手牌控件显形（不重建、无刷新）
			_pending_player_hide = maxi(_pending_player_hide - 1, 0)
			_refresh_card_ui()
		else:
			# 溢出/疲劳：在 4 号位完成预览后烧毁，不进手牌区
			_card_preview_layer.burn_card(w, 0.6)
			await get_tree().create_timer(0.65).timeout
			if is_instance_valid(w):
				w.queue_free()
	_pending_player_hide = 0
	_card_animating = false
	_sync_ui_lock()
	_refresh_card_ui()


## 敌方抽牌（D）：不经过屏幕正中；牌背从屏幕右侧偏上画外飞入敌方手牌区。
func _play_enemy_draw_animation(results: Array) -> void:
	if results.is_empty() or _card_preview_layer == null 			or not is_instance_valid(_card_preview_layer):
		_refresh_card_ui()
		return
	var n_hand := 0
	for r in results:
		if r["outcome"] == &"hand":
			n_hand += 1
	if n_hand <= 0:
		_refresh_card_ui()
		return
	_card_animating = true
	_sync_ui_lock()
	_pending_enemy_hide = n_hand
	_refresh_card_ui()
	var total: int = _card_system.hand[1].size()
	var start_idx := total - n_hand
	var temps: Array = []
	for i in n_hand:
		var target := Vector2(1000.0, 640.0)
		if _enemy_hand_view != null and is_instance_valid(_enemy_hand_view):
			target = _enemy_hand_view.back_center_global(start_idx + i, total)
		var tr: TextureRect = _card_preview_layer.spawn_back(enemy_fly_in_from)
		_card_preview_layer.move_to(tr, target, 1.0, card_fly_sec)
		temps.append(tr)
	await get_tree().create_timer(card_fly_sec + 0.05).timeout
	for t in temps:
		if t != null and is_instance_valid(t):
			t.queue_free()
	_pending_enemy_hide = 0
	_card_animating = false
	_sync_ui_lock()
	_refresh_card_ui()


## 把一张牌装载到一枚角色上（专属卡 / 构筑，后续 C 切片；本期不做）。
func load_card(_card: Variant, _piece: Node) -> bool:
	push_warning("GameFlow.load_card 尚未实现，见 design/30-card/PRD.md")
	return false


# ---------- 碰撞结算 ----------
#
# 这是结算的**最简形态**：撞上了就当场扣血。
#
# 文档里的完整设计是"冻结物理 → 生成事件 → 事件队列按全序键串行结算 → 表现 → 排空 → 解冻"
# （见 DESIGN.md 的设计储备部分）。那套服务的核心需求是**表现**——让伤害数字在撞击那一刻跳出来、
# 而运动暂停等待。现在还没有表现，先不引入闸门与队列，免得架构先于需求定型。
# 接表现时再补，届时 `_resolve_collision` 就是"生成一个碰撞事件"的位置。


## 一次棋子碰撞的结算。**伤害是双向的**（双方各打出自己的 atk，
## 不是"撞的一方打人、被撞的一方挨打"），
## 但**表现是单向的**：`a` 是行动角色（撞过去的那一枚），它播 attack，`b` 播 be_hit。
func _resolve_collision(a: RigidBody2D, b: RigidBody2D) -> void:
	# 1. 表现：行动角色挥剑并转向被撞的那一枚，被撞的挨打；**不暂停物理**
	a.play_attack(b)
	b.play_be_hit()
	if collision_pause_enabled:
		# 旧路径：等冲量落地后冻结，动画播完再结算。默认不走这里。
		_impact_pending.append([a, b])
		if not _impact_frozen and _freeze_delay <= 0:
			_freeze_delay = FREEZE_DELAY_STEPS # **不在这里 set_active**，理由见 FREEZE_DELAY_STEPS 的注释
			_freeze_actor = a
		return
	# 2. 默认路径：碰撞流畅度优先，伤害立即结算；棋子继续运动
	var dealt_ab := _exchange(a, b)
	var dealt_ba := _exchange(b, a)
	var worst := maxi(dealt_ab, dealt_ba)
	_shake_for_damage(worst)
	# 刀光 = 造成伤害的表演，单向（行动角色 → 被撞者，和 attack/be_hit 同一约定）。
	# 没打出伤害（atk <= 0）就不演"造成伤害"。
	if dealt_ab > 0:
		_play_slash(a, b)


## 把 amount 点伤害打到 defender 身上。**伤害去向的唯一出口**（碰撞与 ZOC 共用）。
##
## 2026-12-14 口径：
##   · 角色还有血：扣角色血；**造成 0 血那一下的溢出丢弃**。
##   · 角色已 0 血：伤害不再扣角色，也不当场扣归属方；进入**该棋子所属归属方**的待结算池，
##     回合末统一打到归属方血量上。
##   · 碰撞 / ZOC / 技能都走同一条路，不再区分来源（技能伤害以后也接这里）。
## 返回本次实际“落地”的伤害量：扣血时 = 扣掉的血量；0 血时 = 进入待结算池的伤害。
func _apply_damage_to(defender: RigidBody2D, amount: int) -> int:
	if amount <= 0:
		return 0
	if defender.hp <= 0:
		add_owner_pending_damage(defender.owner_id, amount)
		_play_explosion(defender) # 已 0 血再挨打（伤害进待结算池）
		return amount
	var absorbed: int = mini(amount, defender.hp)
	defender.hp -= absorbed
	if defender.hp <= 0:
		_play_explosion(defender) # 这一下打到 0 血
	return absorbed


## attacker 打 defender 一次。伤害 = 攻击方 atk（类型克制已彻底删除，2026-12-14）。
##
## ⚠️ **这里只管数值，不碰表现**。返回**实际打出的伤害量**，由调用方决定怎么表现
## （抖动档位）；动画由调用方按"谁是行动角色"决定（见 `_resolve_collision`）。
## 曾经把 `play_attack/play_be_hit` 写在这里，结果：它在同一帧被调用两次，
## 后一次把前一次覆盖掉 —— 攻击方播了 be_hit、被撞的播了 attack，完全反了。
func _exchange(attacker: RigidBody2D, defender: RigidBody2D) -> int:
	var dmg: int = attacker.atk
	if dmg <= 0:
		return 0
	_apply_damage_to(defender, dmg)
	return dmg


# ---------- ZOC 结算（环节 3） ----------
#
# 规则见 [10-turn PRD 功能 5]。要点：
#   · **单向伤害**：只有目标掉血，本方一概不掉
#   · 从**本回合发射的那枚棋子**的控制域出发挑目标
#   · 优先挑被本方**最多**控制域交叠的敌方；2 枚=夹击，3 枚=围攻
#   · **基础倍率统一 1×**：夹击/围攻只影响选靶优先级与数量，不额外乘伤害；
#     倍率由卡牌负责（2026-12-14 用户决定）
#   · **每回合只结算一个目标**
#   · 伤害 = **所有罩住目标的本方棋子的 atk 之和**
#   · 角色与召唤物**一视同仁**（召唤物也有控制域）
#
# 触发点：`MOTION` 结束时（全场静止后的一次性收口）。没有发射就没有行动角色，也就没有 ZOC。


## 控制域是否与目标**交叠**。
##
## ZOC 的定义（2026-10-12 用户明确）：以棋子为圆心、半径 `zoc_radius` 的圆，
## **没有碰撞体积**（不是物理体、不进碰撞检测），**只在 ZOC 步骤里查一次**。
## 判定的是"ZOC 圆与目标的 **CollisionShape2D** 交叠"，所以要把目标自己的
## 形状半径算进来 —— 不是"目标中心落在圆内"。
func _zoc_hits(holder: Node2D, target: RigidBody2D) -> bool:
	return holder.global_position.distance_to(target.global_position) \
			<= holder.zoc_radius + target.body_radius


## 罩住 target 的**我方**棋子。纯查询、不缓存（红线 #4），召唤物也算。
func coverers_of(target: RigidBody2D) -> Array[Node2D]:
	var out: Array[Node2D] = []
	if _actor == null or not is_instance_valid(_actor):
		return out
	var mine: int = _actor.owner_id
	for node in _pieces:
		var p := node as Node2D
		if p == null or not is_instance_valid(p) or p.owner_id != mine:
			continue
		if _zoc_hits(p, target):
			out.append(p)
	return out


## ZOC 表现分两拍（2026-10-12 用户决定"先 zoc 再 attack"）：
##   NONE   —— 还没开始，MOTION 在等全场静止
##   WINDUP —— 参与方都在播 zoc（检查/列阵），MOTION **不结束**
##   DONE   —— 已结算，MOTION 可以走了
## 中途卡住 MOTION 是必须的：不然动画还在播，玩家已经能操作了（决策 4 的"表现排空"）。
enum ZocStage { NONE, WINDUP, DONE }
var _zoc_stage := ZocStage.NONE
var _zoc_timer := 0.0
var _zoc_damage := 0
## 上一次 ZOC 检测的结果。**检测与攻击分成两拍**（见上面的 ZocStage）：
##   · `detect_zoc()` 是纯查询，只把结果写在这里，不改任何状态
##   · `_start_zoc_check()` 是第一拍：检测 + 让参与方播 zoc
##   · `_strike_zoc()` 是第二拍：读这份结果施加一次单向伤害
## 分开的好处：检测结果**可观察**（调试显示、表现层、以后的 bot 都用得上），
## 而且"检查"和"生效"不再是一件事。
var _zoc_target: RigidBody2D = null
var _zoc_coverers: Array[Node2D] = []


## ZOC 检测。**纯查询、不改状态**，返回"这次有没有检测到目标"。
##
## 步骤（2026-10-12 用户明确）：
##   1. 以**刚发射过的那枚棋子**（行动角色）的控制域为主
##   2. 逐个看我方**所有**棋子的控制域，统计每个敌方被几枚交叠
##   3. 优先挑交叠最多的（2 枚=夹击，3 枚=围攻）；数目相同时挑离行动角色最近的
##   4. 没有交叠就没检测到
func detect_zoc() -> bool:
	_zoc_target = null
	_zoc_coverers = []
	if _actor == null or not is_instance_valid(_actor):
		return false # 本回合没发射过：没有行动角色，就不检测

	var mine: int = _actor.owner_id
	var best: RigidBody2D = null
	var best_cover := 0
	var best_dist := INF
	for node in _pieces:
		var e := node as RigidBody2D
		if e == null or not is_instance_valid(e) or e.owner_id == mine:
			continue
		if not _zoc_hits(_actor, e):
			continue # 不在**行动角色**的控制域里 —— 不参选（"以它为主"）
		var n := coverers_of(e).size()
		var d: float = _actor.global_position.distance_to(e.global_position)
		# 用"严格更优"比较，结果不依赖遍历顺序（红线 #2）
		if n > best_cover or (n == best_cover and d < best_dist):
			best = e
			best_cover = n
			best_dist = d

	if best == null:
		return false
	_zoc_target = best
	_zoc_coverers = coverers_of(best)
	zoc_detected.emit(_zoc_target, _zoc_coverers)
	return true


## 本次检测到的目标（null = 没检测到）
func zoc_target() -> RigidBody2D:
	return _zoc_target if _zoc_target != null and is_instance_valid(_zoc_target) else null


## 罩住本次目标的这些我方棋子
func zoc_coverers() -> Array[Node2D]:
	return _zoc_coverers


## ZOC 的**第一拍**：检测 + 让参与方摆出 zoc 姿态（检查/列阵）。**不结算伤害**。
func _start_zoc_check() -> void:
	_zoc_damage = 0
	if not detect_zoc():
		_zoc_stage = ZocStage.DONE # 没检测到目标，直接放行
		return
	var who: Node2D = _actor
	_zoc_timer = who.zoc_windup_sec() if who != null else 0.35
	for p in _zoc_coverers:
		_zoc_damage += p.atk
		p.play_zoc() # 罩住目标的我方棋子：摆出检查姿态
	_zoc_target.play_zoc() # 被检查的目标：同样进入 ZOC 表现（不想要的话去掉这一行）
	_zoc_stage = ZocStage.WINDUP


## ZOC 的**第二拍**：攻击方摆攻击姿态、目标挨打，**单向**结算伤害。
func _strike_zoc() -> void:
	_zoc_stage = ZocStage.DONE
	if _zoc_target == null or not is_instance_valid(_zoc_target) or _zoc_damage <= 0:
		return
	for p in _zoc_coverers:
		if is_instance_valid(p):
			p.play_attack(_zoc_target) # 参与围攻的每一枚都转向目标
			if p.atk > 0:
				_play_slash(p, _zoc_target) # 每个罩住目标的 coverer 各一道刀光（按各自方向）
	_zoc_target.play_be_hit()
	var dealt := _apply_damage_to(_zoc_target, _zoc_damage) # 单向：只有目标掉血
	if dealt > 0:
		zoc_attacked.emit(_zoc_target, dealt)
	_shake_for_damage(dealt)


## 棋子来报"我撞到另一枚棋子了"。
##
## **只有"本回合的行动角色 × 敌方"这一种碰撞才结算**（2026-10-10 用户规则）：
## 撞自己人不结算，被撞飞的角色再撞到别人也不结算。所以一次发射最多只在
## 行动角色与敌方之间发生血量交换。
##
## 同一对在同一物理帧里会收到两次（接触双方各报一次），用**与顺序无关**的键去重
## ——不依赖谁先被回调（结构性红线 #2）。
func _on_piece_bumped(reported: RigidBody2D, reporter: RigidBody2D) -> void:
	if reported == null or not is_instance_valid(reported):
		return

	var a := _actor
	if a == null or not is_instance_valid(a):
		return # 本回合还没发射过：谁撞谁都不结算

	# 这一对里谁不是行动角色，谁就是"另一方"
	var b: RigidBody2D = null
	if reporter == a:
		b = reported
	elif reported == a:
		b = reporter
	if b == null:
		return # 两边都不是行动角色：本方互撞，或被撞飞的角色再撞人
	if b.owner_id == a.owner_id:
		return # 撞的是自己人

	var lo := mini(a.get_instance_id(), b.get_instance_id())
	var hi := maxi(a.get_instance_id(), b.get_instance_id())
	var key := "%d_%d" % [lo, hi]
	if _settled_pairs.has(key):
		return
	_settled_pairs[key] = true
	_resolve_collision(a, b)


# ---------- 碰撞冻结 ----------
#
# 计时用 `_process` 的 delta，不用 `_physics_process` 的 —— 动画是在 `_process` 里推进的，
# 两边用同一个时钟，帧率与物理帧率不一致时才不会对不上。


func _process(delta: float) -> void:
	# 抖屏 / 碰撞冻结起止会改变「此刻能不能出牌」（is_presenting 没信号）→ 每帧比一下布尔，
	# 变了才刷新绿光。只是一次 bool 比较，不是每帧写 uniform。
	var presenting := is_presenting()
	if presenting != _was_presenting:
		_was_presenting = presenting
		_refresh_glow_states()
	if not _impact_frozen:
		return
	_impact_timer -= delta
	if _impact_timer <= 0.0:
		_end_freeze()


## 冻结的延时生效：数够 `FREEZE_DELAY_STEPS` 个物理步之后才真的拉闸。
## 计数在 `_physics_process` 里走，所以"步"就是物理步，跟帧率无关。
func _tick_freeze_delay() -> void:
	if _freeze_delay <= 0:
		return
	_freeze_delay -= 1
	if _freeze_delay > 0:
		return
	_impact_frozen = true
	_impact_timer = _freeze_actor.attack_windup_sec() if is_instance_valid(_freeze_actor) else 0.2
	PhysicsServer2D.set_active(false)


## 解冻 + 结算。**先解冻再结算**：结算会改血量、发信号，不该在一个"物理停着"的状态里做。
func _end_freeze() -> void:
	_impact_frozen = false
	_impact_timer = 0.0
	_freeze_delay = 0 # 延时闸门也要撤，否则解冻之后它还会再冻我一次
	PhysicsServer2D.set_active(true)

	var pairs := _impact_pending
	_impact_pending = []
	# 这一批里**最重的一下**决定抖多狠：同一物理步撞了两枚时，
	# 别让后结算的轻伤盖掉重伤（ShakeCamera 自己也会拦"更弱的别打断更猛的"）
	var worst := 0
	for pair in pairs:
		var a: RigidBody2D = pair[0]
		var b: RigidBody2D = pair[1]
		if is_instance_valid(a) and is_instance_valid(b):
			var dealt_ab := _exchange(a, b) # 双向：双方各打出自己的 atk
			var dealt_ba := _exchange(b, a)
			worst = maxi(worst, maxi(dealt_ab, dealt_ba))
			if dealt_ab > 0:
				_play_slash(a, b) # 刀光在伤害落地这一拍（解冻结算）放，和抖动同拍
	_shake_for_damage(worst)


## 伤害落地那一刻的抖动。**这是抖动的唯一入口** —— 想改"多少伤害抖多狠"，
## 去 `ShakeCamera` 上调 `severe_at` / `destructive_at`，别在这里判断档位。
## 相机缺席（headless 探针、或忘了摆相机）时静默跳过：表现不该拦住规则。
##
## ⚠️ **临时直连**：`50-presentation` 的设计里，这类表现应由时间线的 `hit` 标记驱动
##（见 design/50-presentation/timeline-and-markers.md）。时间线落地后，
## 这个调用点要挪到标记上；在那之前"奖励直连、惩罚空等"（决策 4 的取向）。
func _shake_for_damage(amount: int) -> void:
	if amount <= 0:
		return
	if _camera != null and is_instance_valid(_camera):
		_camera.shake_for_damage(amount)


## 刀光（**造成伤害**的表演，2026-12-18）：从攻击者视觉中心指向受击者视觉中心，落在受击者处。
## **单向**（沿用 attack / be_hit 的单向约定）：碰撞里只有行动角色朝被撞者放；
## ZOC 里每个罩住目标的 coverer 各放一道（按各自方向）。与抖动同样是**临时直连**，
## 时间线落地后挪到 `hit` 标记上（见 design/50-presentation/timeline-and-markers.md）。
func _play_slash(attacker: Node2D, target: Node2D) -> void:
	if _vfx == null or not is_instance_valid(_vfx):
		return
	if attacker == null or not is_instance_valid(attacker):
		return
	if target == null or not is_instance_valid(target):
		return
	_vfx.play_slash(_visual_center_of(attacker), _visual_center_of(target))


## 爆炸（**受到伤害**的表演）：**只在 0 血 / 伤害进待结算池时**播（2026-12-18 用户决定）。
## 触发点收在 `_apply_damage_to`（伤害去向的唯一出口），碰撞 / ZOC / 将来技能自动一致。
func _play_explosion(target: Node2D) -> void:
	if _vfx == null or not is_instance_valid(_vfx):
		return
	if target == null or not is_instance_valid(target):
		return
	_vfx.play_explosion(_visual_center_of(target))


## 棋子的视觉中心（角色贴图中心，世界坐标）。棋子没这个方法（探针替身）就退回球心。
func _visual_center_of(piece: Node2D) -> Vector2:
	if piece == null or not is_instance_valid(piece):
		return Vector2.ZERO
	if piece.has_method(&"visual_center"):
		var c: Vector2 = piece.call(&"visual_center")
		return c
	return piece.global_position


## 解冻 + 丢掉待结算的碰撞对。重置时用。
## 不丢的话：冻结窗口内点"重置"，`_process` 里的计时器照常走到头，会把伤害
## 结算到**刚复位的棋子**身上（计时器只管解冻，不认自己已经过期了）。
func _clear_impact_freeze() -> void:
	if _impact_frozen:
		PhysicsServer2D.set_active(true)
	_impact_frozen = false
	_impact_timer = 0.0
	_freeze_delay = 0 # 还没拉闸的延时也要撤，否则重置之后它会把新一局冻住
	_freeze_actor = null
	_impact_pending.clear()


## 兜底：万一在冻结中途退出（切场景 / 关游戏），别把物理永久冻死。
func _exit_tree() -> void:
	_clear_impact_freeze()


# ---------- 内部 ----------

func _on_piece_launched(piece: Node) -> void:
	var body := piece as RigidBody2D
	if body != null:
		launch_available[body.owner_id] = false # **只关出手那一方**的边锁，另一方的原样
	_launched_this_phase = true
	_actor = piece as Node2D # 它成为本回合的行动角色，只有它能造成伤害
	_refresh_mana_highlight() # 出手后本回合不能再发动主动技（悬停蓝光跟着收掉）
	_refresh_glow_states() # 同理：出手后手牌 / 主动技的绿光全部收掉


## 合并按钮的唯一入口（2026-11-08）：
##   · 就绪/角度两态 → 发射；发射成功后顺手把「结束回合」的意愿也立起来
##     （发射永远是本回合最后一次事件，所以合并是安全的）
##   · 其余状态（未选中/矢量调整）→ 空过：只立「结束回合」意愿
##
## **发射失败不会静默变成空过**：就绪/角度态下按这个按钮，意图是发射；
## 状态异常时宁可不动，也不替玩家把回合结束掉。
func _on_turn_action_pressed() -> void:
	if _turn_controller != null and is_instance_valid(_turn_controller) \
			and _turn_controller.has_method(&"is_launch_ready") \
			and _turn_controller.is_launch_ready():
		if _turn_controller.try_launch():
			request_end_turn()
		return
	request_end_turn()


func _on_aim_state_changed(_state: int) -> void:
	_update_button()


func _update_button() -> void:
	if _end_turn_button == null:
		return
	if match_over:
		_end_turn_button.disabled = true
		_end_turn_button.text = "对局结束"
		_end_turn_button.modulate = Color.WHITE
		return
	# 我的回合和移动碰撞期间都能点。点了只是记下意愿，不会立刻切阶段
	_end_turn_button.disabled = phase != Phase.PLAYER_TURN and phase != Phase.MOTION
	var launch_ready := false
	if _turn_controller != null and is_instance_valid(_turn_controller) \
			and _turn_controller.has_method(&"is_launch_ready"):
		launch_ready = _turn_controller.is_launch_ready()
	# 「发射」这个视觉提示只在就绪/角度两态出现；其余状态是「结束回合」。
	_end_turn_button.text = "发射" if launch_ready else "结束回合"
	_end_turn_button.modulate = Color(1.0, 0.72, 0.35) if launch_ready else Color.WHITE


func _update_label() -> void:
	if _phase_label == null:
		return
	if match_over:
		_phase_label.text = "MATCH_END 对局结束\n%s" % ("平局" if winner == -1 else "%s胜" % OWNER_NAMES[winner])
		return
	_phase_label.text = str(PHASE_NAMES.get(phase, "?"))


# ---------- 归属方血量显示 ----------
#
# 标签本身在 `main.tscn` 的 `UI`（CanvasLayer）下。**世界坐标里的东西会跟着相机抖，
# 屏幕 UI 不该跟着抖** —— 加了相机之后，它就从 hp_overlay.gd 的 `_draw` 挪到了这里。
#
# 只在这里刷新、不在 `_process` 里每帧刷：归属方血量是**对局级状态**（比回合并寿），
# 只有 `damage_owner()` 与 `reset_match()` 会改它，两处都发 `owner_hp_changed`。


func _on_owner_hp_changed(_owner_id: int, _hp: int) -> void:
	_update_owner_hp_label()


func _on_owner_pending_damage_changed(_owner_id: int, _amount: int) -> void:
	_update_owner_hp_label()


func _update_owner_hp_label() -> void:
	# 头像血量数值（真实 owner_hp，99 实装）：Player = owner 0，Enemy = owner 1
	if _player_hp_label != null and is_instance_valid(_player_hp_label) and owner_hp.size() > 0:
		_player_hp_label.text = str(owner_hp[0])
	if _enemy_hp_label != null and is_instance_valid(_enemy_hp_label) and owner_hp.size() > 1:
		_enemy_hp_label.text = str(owner_hp[1])
	if _owner_hp_label == null or not is_instance_valid(_owner_hp_label):
		return
	var lines := PackedStringArray()
	var any_zero := false
	for i in owner_hp.size():
		var who: String = OWNER_NAMES[i] if i < OWNER_NAMES.size() else "归属方 %d" % i
		var pending: int = owner_pending_damage[i] if i < owner_pending_damage.size() else 0
		var pending_text := "  待结算 %d" % pending if pending > 0 else ""
		lines.append("%s  %d / %d%s" % [who, owner_hp[i], owner_max_hp, pending_text])
		if owner_hp[i] <= 0:
			any_zero = true
	if match_over:
		lines.append("对局结束：%s" % ("平局" if winner == -1 else "%s胜" % OWNER_NAMES[winner]))
	_owner_hp_label.text = "\n".join(lines)
	# 有一方归零就整体标红。**逐行上色做不到**（一个 Label 只有一个颜色），
	# 要分色得拆成两个标签或换 RichTextLabel —— 那是最终 UI 的事，等美术定。
	_owner_hp_label.modulate = Color(1.0, 0.4, 0.4) if any_zero or match_over else Color.WHITE


## 全场静止：所有棋子的线速度与角速度各自低于阈值，且连续 N 个物理帧都如此。
##
## 去抖是必须的：碰撞瞬间速度会恰好过零，单帧判定会误判（spec 明确要求）。
## 角速度用独立阈值：线速度接近 0 但还在原地打转不算静止。
## 每物理帧调用，_pieces 在 _ready 里缓存，热路径上不分配容器。
##
##（文档规划的是独立的 scripts/core/utils/board_query.gd，这一版先放在这里，
##  等 HIT_SETTLE / ZOC_SETTLE 那批一起拆出去。）
func _board_at_rest(delta: float) -> bool:
	_rest_wait += delta

	var moving: RigidBody2D = null
	for node in _pieces:
		if not is_instance_valid(node):
			continue
		var body := node as RigidBody2D
		if body == null:
			continue
		if _piece_is_moving(body):
			moving = body
			break

	if moving == null:
		_rest_frames += 1
		if _rest_frames < rest_debounce_frames:
			return false
		_rest_frames = 0
		_rest_wait = 0.0
		return true

	_rest_frames = 0 # 有东西重新动起来，去抖计数归零重来
	if rest_timeout_sec > 0.0 and _rest_wait >= rest_timeout_sec:
		# 超时兜底：强制放行，但要留下能排查的线索
		push_warning("静止判定超时 %.1fs，强制放行。仍在动的是 %s（线速度 %.1f，角速度 %.2f）" % [
			_rest_wait, moving.name, moving.linear_velocity.length(), moving.angular_velocity])
		_rest_wait = 0.0
		_rest_frames = 0
		return true
	return false
