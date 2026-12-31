# 卡片机制 技术方案

> 模块：`30-card` ｜ 状态：**C3 机制已实装（2026-12-24）；C3 收口项「卡牌效果动效契约」第一批已实装（2026-12-31：strike/mend 一次性 + inspire 附着型；见 [VFX-CONTRACT.md](../50-presentation/VFX-CONTRACT.md)）** ｜ 创建：2026-12-24
> 需求见 [PRD.md](PRD.md) ｜ 规划见 [PLAN.md](PLAN.md) ｜ **契约架构总览见 [CONTRACT.md](CONTRACT.md)** ｜ 跨模块约定见 [游戏工程架构设计](../游戏工程架构设计.md)
>
> **已实现（C3 第一批 2026-12-24）**：`GameEvent` / `EventRegistry` / `emit_event` 单出口 /
> `BattleLog` / `EffectResolver` / `StatModifier` / `PropertyRegistry` / `Presenter` 演出表、
> 效果注册表 + 7 张临时卡效果、`effects_probe.gd`（进默认回归）。
> **已实现（C3 第二批 2026-12-24）**：指向型目标选择 —— `TurnController` 的 `CARD_TARGET` 子态、
> 按下即进入（长按 / 单击均可）、预览卡牌收起、手牌黄光、仅当前悬停目标黄光、
> 虚线滑动指示线（`scripts/card/targeting_line.gd`，从卡牌中心出发）、
> 左键确认 / 右键·Esc 取消不扣费、拖牌落到合法目标、`targeting_probe.gd`。
> **已实现（C3 第三批 2026-12-24）**：非指向型卡「置入棋盘」摆放 —— `TurnController.CARD_PLACE` 子态、
> 幽灵卡跟鼠标（`UI/PlacingLayer`）、原槽位手牌压暗；棋盘内松手 / 再次点击 = 执行，
> 棋盘外松手 / 点击 / 右键·Esc / 再按同一张 = 弹回原位；`targeting_probe.gd`。
> **未实现**：35-skill 的 `Skill` / `SkillRuntime`、事件队列 / 全序键 / 时间线 / 标记、`Watcher`、
> bot 出牌、卡牌专属演出配方（C4）。

## 1. 文件落点（`scripts/effects/`，全部由 `GameFlow` 持有，不建 autoload）

| 文件 | 类 | 职责 |
| --- | --- | --- |
| `game_event.gd` | `GameEvent extends RefCounted` | 纯数据 `{type, source, targets, payload, cause}` + `static make()`；不存节点引用 |
| `event_registry.gd` | `EventRegistry` | 静态事件目录（closed set）+ `validate(e) -> String`；`CUE_REQUIRED` |
| `battle_log.gd` | `BattleLog extends RefCounted` | 事件流水 `events` + `errors`（探针断言用）；`clear / count / of_type / last` |
| `property_registry.gd` | `PropertyRegistry` | 属性登记表（最小集）；`validate_modifier(stat, op)` |
| `stat_modifier.gd` | `StatModifier extends RefCounted` | 带生命期的属性修正纯数据：`{id, source, target, stat, op, value, expiry_on, expiry_owner}` |
| `effect_resolver.gd` | `EffectResolver extends RefCounted` | **唯一改 hp / atk / 修正 / 倍率 的出口**；消费 intent 事件；只经注入的 Callable 与 `GameFlow` 交互 |
| `effect_registry.gd` | `EffectRegistry extends RefCounted` | `effect_id → handler`；`setup()` 注册 7 张卡 + `crystal`/`fatigue` no-op |
| `card_effect_handlers.gd` | `CardEffectHandlers` | 无状态 handler 内部类；`produce(ctx) -> Array[GameEvent]`，**只返回 intent 事件** |
| `presenter.gd` | `Presenter extends RefCounted` | 演出表：订阅事件 → 同步调 `Vfx` / `ShakeCamera`（收编原直连）；缺资产/缺键静默忽略 |

`scripts/game_flow.gd` 负责接线：`emit_event()` 单出口、伤害/ZOC 走 intent、回合边界事件、
`play_card()` 目标校验与效果分派；旧的 `_play_slash` / `_play_explosion` / `_shake_for_damage` 直连已删除。
`player.gd`、`card_system.gd` 未改动（抽牌 / 弃牌事件在 `GameFlow` 的包装层发）。

## 2. 事件模型

- **`GameEvent`**：`type: StringName`、`source: StringName`、`targets: Array[StringName]`、`payload: Dictionary`、`cause: GameEvent`。
- **稳定 id**：棋子 `piece:<owner>:<slot>`（`GameFlow.piece_id_of` / `piece_ids_of(owner)` 按 slot 升序）；
  卡牌 `card:<card_id>`；系统来源 `game_flow` / `effect_resolver`。
  **`targets` 只放棋子 id**；owner 类信息一律进 `payload.owner`。
- **`EventRegistry`**：`CATALOG`（type → `{category, scope, payload, optional}`）是 closed set；
  `validate(e)` 校验：type 已注册 + 必填字段齐全且 `typeof` 对 + 未声明的 payload 键报错 + cue 按 key 校验几何字段。
  `scope`（`turn`/`match`/`phase`）先记下，供后续监听器生命期用（本批不改行为）。
- **唯一出口 `GameFlow.emit_event(e) -> bool`**：校验 →（失败：`push_error` + 记 `BattleLog.errors`，返回 false，**不入日志、不派发**）
  → 入 `BattleLog.events` → `Presenter.present(e)`（**同步**）→ intent 类交 `EffectResolver.resolve(e)`
  （`draw_intent` 走 `_handle_draw_intent` → `_draw_cards_with_fx`）。`GameFlow.battle_log()` 给探针/调试只读入口。
- 结算返回给调用方的即时结果放 `GameFlow._last_intent_result`（**只允许紧跟 `emit_event(intent)` 后读**，供 `dealt` 用）。
- 现有 `GameFlow` 信号（`owner_hp_changed` / `mana_changed` / `zoc_attacked` …）保留给 UI 当派生视图；
  **事件是真相**，不要求 UI 立刻改订阅。

### 事件目录（一期，全量注册）

| 事件 | 类别 | 关键 payload（必填） | 可选 |
| --- | --- | --- | --- |
| `turn_started` | fact | `owner:int` | |
| `turn_ended` | fact | `owner:int` | |
| `card_played` | fact | `owner:int, card_id:StringName`（targets = 目标棋子 id） | `presentation_key:StringName` |
| `damage_intent` | intent | `amount:int, source_kind:StringName, source_owner:int` | `multiplier:int, presentation_key:StringName` |
| `heal_intent` | intent | `amount:int` | |
| `stat_modifier_intent` | intent | `stat, op, value:int, expiry_on, expiry_owner:int` | |
| `zoc_multiplier_intent` | intent | `owner:int, multiplier:int` | |
| `draw_intent` | intent | `owner:int, count:int` | |
| `damage_applied` | result | `amount(请求), dealt(实际), absorbed, lethal:bool, routed_to_pending:bool, source_kind, at:Vector2` | `multiplier:int` |
| `hp_zero_reached` | result | `at:Vector2` | |
| `pending_routed` | result | `owner:int, amount:int, at:Vector2` | |
| `hp_healed` | result | `amount(实际), requested:int, at:Vector2` | |
| `stat_changed` | result | `stat, old, value, base, delta, op, modifier_id` | |
| `stat_reverted` | result | `stat, old, value, base, delta, modifier_id` | |
| `zoc_multiplier_changed` | result | `owner:int, pending:int` | |
| `card_drawn` | result | `owner:int, card_id, outcome:StringName`（hand / burn / fatigue） | |
| `card_discarded` | result | `owner:int, card_id, reason:StringName`（played / burn） | |
| `mana_changed` | result | `owner:int, mana:int, mana_max:int` | |
| `cue` | cue | `key:StringName` | `slash{from,to}` / `explosion{at}` / `shake{amount}` |

`source_kind`：`&"collision"` / `&"zoc"` / `&"card"` / `&"generic"`。
**因果链**：`card_played → intent(cause=card_played) → result(cause=intent) → hp_zero_reached / pending_routed(cause=damage_applied)`；
碰撞 / ZOC 的 intent `cause = null`。

## 3. 状态写入（EffectResolver）

`setup(emit, add_pending, center_of, piece_of)` 注入四个 Callable（不持有 Node / 不 import GameFlow）。`resolve(intent)`：

- **`damage_intent`**：目标 `hp > 0` → `absorbed = min(amount, hp)`、`hp -= absorbed`、`lethal = hp <= 0`，发 `damage_applied`，lethal 再发 `hp_zero_reached`；
  目标 `hp <= 0` → `add_pending(owner, amount)`、`damage_applied{routed_to_pending:true, dealt:amount, absorbed:0}` + `pending_routed`。
  0 血那一下的溢出丢弃、已 0 血的任意攻击进**该棋子所属归属方**待结算池 —— 元规则原样。
  返回 `{dealt, lethal, routed_to_pending}`。
- **`heal_intent`**：`new = min(max_hp, hp + amount)`；有回复才发 `hp_healed`（满血 / 溢出 0 不发）。
- **`stat_modifier_intent`**：先 `PropertyRegistry.validate_modifier`（本批只允许 `atk` + `add`；`hp` 是动态值、派生语义另设计，暂不开放）；
  第一次修正某棋子某属性时**懒捕获 base**（保留 Debug 面板直接写值的现状）；登记 `StatModifier`（`id = mod:<seq>`，`reset()` 归零）；
  `piece.set(stat, base + Σ add)` → 发 `stat_changed`。
- **`zoc_multiplier_intent`**：`_zoc_mult[owner] *= multiplier` → `zoc_multiplier_changed{pending}`。
- **`expire(on, owner)`**：按登记顺序移除 `expiry_on` + `expiry_owner` 匹配的修正 → 逐个重算写回 → 发 `stat_reverted`
  （还原是重算，不是「再减一次」）。
- **`consume_zoc_multiplier(owner) -> int`**：取走该 owner 的待发倍率并清回 1（>1 时发 `zoc_multiplier_changed{pending:1}`）。
- `modifiers()` / `zoc_multiplier_pending(owner)` / `reset()`（只清自己的状态，**绝不写棋子数值**）。

## 4. 效果契约（数据 + 注册表，核心不出卡名分支）

- `CardDef.effect_id → EffectRegistry` → handler `produce(ctx: Dictionary) -> Array[GameEvent]`（全是 intent）。
  ctx = `{owner, card_id, source, params, targets, ally_ids, enemy_ids, presentation_key, cause}`。
- 7 张临时卡：`damage`→`damage_intent`（`source_kind=&"card"`）；`damage_all_enemies`→对 `enemy_ids` 逐目标各一条；
  `heal`→`heal_intent`；`buff_atk_turn`→`stat_modifier_intent{atk, add, expiry_on=turn_end, expiry_owner=owner}`；
  `zoc_multiplier`→`zoc_multiplier_intent`；`draw`→`draw_intent`；`crystal` / `fatigue` → `NoOp`（`[]`）。
- **目标合法性** `_legal_target_ids(card, owner)`（按 slot 升序）：`any_piece` → 全部 6 枚（己方 3 + 对方 3；
  伤害 / 治疗卡 2026-12-24 起可对敌我使用：`strike` / `spark` / `mend` 的 `target_rule` 改为 `any_piece`）；
  `enemy_piece` → 对方全部棋子（含 0 血）；`ally_piece` → 己方全部棋子（含 0 血 / 满血；`inspire`）；
  `&""` → 不要求目标；未知 rule → `[]` + warning。
  `can_play_card(i)` 追加：`target_rule != &""` 时须有合法目标。
- **`play_card(hand_index, target = null)`**（2026-12-24 起）：`can_play_card` → 目标校验（`target` 可为棋子节点或 id；
  不合法 / 未传 → **return false，不扣费、不动手牌、不发事件**；`target_rule == &""` 忽略 target）→ `remove_from_hand`
  （发 `card_discarded{reason:played}`）→ `spend_mana`（发 `mana_changed`）→ `clear_selection` → 发 `card_played`
  → 查 handler（缺失：`push_warning` + `errors` 记 `effect_missing`，不崩；牌已消耗）→ 逐个 `emit_event(intent)`。
- **ZOC 倍率**：`_start_zoc_check` 的 `_zoc_damage` 保持 coverer `atk` 之和（未乘倍率）；
  `_strike_zoc` 早退守卫之后 `consume_zoc_multiplier(coverer.owner_id)` → `amount = _zoc_damage * mult` 走 `damage_intent{source_kind:zoc, multiplier}`。
  **只翻倍打出方自己一方的下一次 ZOC**（用户 2026-12-24 定）；敌方 ZOC 不消耗、不翻倍；多次号令相乘（×2→×4）。

## 5. GameFlow 接缝与顺序

- **伤害**：`_apply_damage_to(defender, amount, source_kind=&"generic", source=&"game_flow", source_owner=-1, multiplier=1) -> int`
  （前两参保持旧签名，旧探针直接 `call("_apply_damage_to", target, 5)` 仍可用）→ 构 `damage_intent` → `emit_event` → 返回 `dealt`。
  `_exchange(attacker, defender)` 仍返回原始 `attacker.atk`（`worst` 抖动口径不变），内部走 `source_kind=&"collision"`。
- **表现收编**：`_resolve_collision` / `_end_freeze` / `_strike_zoc` 改发 `cue` 事件（`slash{from,to}` / `shake{amount}`，世界坐标快照）；
  **爆炸**由 Presenter 听 `hp_zero_reached` / `pending_routed` → `Vfx.play_explosion(payload.at)` 播（仍是「只在 0 血 / 进池时」）。
  卡牌伤害**不抖屏**（只有碰撞 / ZOC 抖）。位置 / 数量与旧行为逐项一致（`vfx_probe` 零改动通过）。
- **回合边界**（`_enter`；`from` 是唯一判据，`MOTION` 回访不重复）：
  `PLAYER_TURN`(from ≠ MOTION) → `turn_started{0}` → `_start_turn_mana(0)` → `_draw_for_turn(0)`；
  `ENEMY_TURN`(from ≠ MOTION) → `turn_started{1}` → `_start_turn_mana(1)` → `_draw_for_turn(1)`；
  `TURN_END`(from PLAYER_TURN) → `_end_turn(0)`；`TURN_START`(from ENEMY_TURN) → `_end_turn(1)` → `_settle_owner_pending_damage()`。
  `_end_turn(owner)` = 发 `turn_ended{owner}` → `EffectResolver.expire(&"turn_end", owner)`。
- **费用**：`_start_turn_mana` / `spend_mana` 改值后发 `mana_changed`（`reset_match` 直写循环不发）。
- **抽牌 / 弃牌**：`_draw_for_turn(owner)` → `_draw_cards_with_fx(owner, CardSystem.DRAW_PER_TURN)`；
  统一包装：抽牌 → 按 results 发 `card_drawn`（burn 再发 `card_discarded{reason:burn}`）→ 无头瞬间完成 / 真机播既有抽牌动画。
  `draw_intent` 走同一包装。选牌期换牌（`mulligan_replace`）本批不事件化。
- **`reset_match`**：`_effect_resolver.reset()` 在棋子 `reset_to_home()` **之前**；`_battle_log.clear()` 在**最后**（重置过程的事件不进新局流水）。

## 6. 指向型目标选择（C3 第二批 2026-12-24，同日两次修订）

**交互**（入口 `GameFlow._on_hand_card_pressed`，按下即进入；`_on_hand_card_clicked` 仅兜底）：
- **按下**手牌里的**指向型**卡（`target_rule != &""` 且 `can_play_card`）→ 进入目标选择（**不扣费、不动手牌、不发事件**），
  并让 `HandView.cancel_press()` 放弃本次按压/拖拽判定 + 吞掉松手时的 `pressed`（长按 / 单击都能走这条路）。
  进入时**预览卡牌消失**（`CardWidget.end_hover_preview`：缩放回 1×、层级回 0）。非指向卡走 §6.1 的摆放态。
  **选中（选目标）期间所有手牌的悬停预览静默**（2026-12-24 用户定「当玩家选中了卡牌时，所有预览卡牌效果都不起效」）：
  `HandView.set_hover_preview_suppressed(true)` → `CardWidget.hover_preview_suppressed`，鼠标移入任何手牌都不放大
  （并立刻收掉现有预览）；退出选中（取消 / 确认 / 状态失效）恢复。水晶费用蓝光 `_on_hand_card_hover` 不受影响（蓝光规则照旧）。
- **`TurnController.AimState` 追加 `CARD_TARGET`**（旧值不变）：进入时先 `clear_selection()`（清棋盘选中/蓄力）；
  `_input` 左键点合法目标 → `card_target_confirmed(piece)`；右键 / Esc → `card_target_cancelled()`；
  退出后 `aim_state = NONE`，棋盘操作恢复。
- **辉光**：**只有当前悬停的合法目标亮 `Glow.SELECTED`（黄）**，其余一律 `NONE`（不常亮合法集）；
  正在选目标的手牌 = 黄光（`CardWidget.set_targeting`，压过可打出绿光）；非法棋子不亮、点了不确认。
  （2026-12-24 修订：原「合法目标常亮红 `Glow.TARGET`」按用户实测预期改为仅悬停黄光。）
- **确认**：`_on_card_target_confirmed(piece)` → 先退场 → `play_card(index, piece)`。
- **取消**（均不扣费、不动手牌、无事件）：右键 / Esc / 再按同一张 / 按别的牌（先退场，再按那张牌走自己的流程，见 §6.1）/
  `request_end_turn`（结束回合 / 发射）/ `reset_match` / 状态失效（`_process` 里 `can_play_card` 不再成立 → 自动取消）。
- **拖牌**：指向型卡拖到落点命中合法目标棋子（屏幕→世界→`hit_test`）→ `play_card(index, target)`；
  拖到棋盘空处 / 棋盘外 → 归还手牌（不消耗）。
- **虚线滑动指示线**：`scripts/card/targeting_line.gd`（`TargetingLine extends Control`，挂在 `UI/Targeting` 占位容器下）。
  起点 = 正在选目标的手牌**中心**（`hand_view.slot_center_global`，屏幕坐标）；终点 = 鼠标（世界→屏幕），
  悬停合法目标时**吸附到目标视觉中心**；颜色：跟鼠标 = `GlowPalette.TARGET` 红 / 吸附 = `GlowPalette.SELECTED` 黄。
  `_draw` 画虚线（`DASH_LEN 12` / `GAP_LEN 8` / `LINE_WIDTH 3`），`_phase` 按 `SLIDE_SPEED 72 px/s` 递增 →
  **虚线沿指向方向滑动**。每帧由 `GameFlow._process` 调 `_update_targeting_line()`（仅目标选择期间）；
  退出时 `clear_line()` + 隐藏图层。
- 探针：`tools/probe/targeting_probe.gd`（进默认回归）覆盖按下即进入 / 预览消失 / 悬停黄光 / 指示线起点与吸附 /
  取消路径不扣费 / 非法点击不确认 / 状态失效自动取消 / 拖牌落目标与落空处 / 非指向型摆放（§6.1）。
- 涉及文件：`scripts/turn_controller.gd`（子态 + 信号 + 选取）、`scripts/game_flow.gd`（流程 + 指示线驱动）、
  `scripts/card/card_widget.gd`（`set_targeting` / `end_hover_preview`）、`scripts/card/hand_view.gd`（`set_card_targeting` /
  `card_widget_at` / `set_card_dimmed`）、`scripts/card/targeting_line.gd`。

## 6.1 非指向型卡「置入棋盘」摆放（C3 第三批 2026-12-24）

用户 2026-12-24 定：**非指向型（全局）卡不设虚线指示**，改为把卡牌置入棋盘内松手（再次点击或松开鼠标）才视作执行；
其他地方松手卡牌弹回卡牌区原位。**不改任何规则**：执行仍走同一个 `play_card(index)`（门槛仍是 `can_play_card`）。

**交互**（入口 `GameFlow._on_hand_card_pressed` → `_begin_card_placing`）：
- **按下**非指向型可打出卡 → 进入摆放态（**不扣费、不动手牌、不发事件**）：`CardWidget` 幽灵卡
  （`CARD_WIDGET_SCENE` 实例，不可交互 / 不预览 / 不拖拽）挂在运行时建的 `UI/PlacingLayer`（最后子节点，最上层）上
  **居中跟鼠标**；原槽位手牌压暗（`HandView.set_card_dimmed`，α 0.25）留底；预览卡牌消失；`HandView.cancel_press()`。
  `TurnController` 进入 **`CARD_PLACE`** 子态（`begin_card_placing()`：清棋盘选中；所有棋子辉光 `NONE`）。
- **幽灵卡反馈**：鼠标在棋盘屏幕矩形（`board_screen_rect()`）内 → 正常亮度（可放下）；棋盘外 → α 0.65（放下会弹回）。
  摆放（选中）期间悬停任何手牌都不进入预览状态；退出摆放（取消 / 确认 / 状态失效）后恢复（同 §6，`set_hover_preview_suppressed`）。
  每帧 `GameFlow._process` 调 `_update_placing_ghost()`（鼠标屏幕坐标 = 相机变换 × `TurnController.last_mouse_position()`）。
- **两种确认方式**（都要求落点在棋盘内）：
  1. **按住拖进棋盘松手**：`_process` 轮询 `Input.is_mouse_button_pressed(LEFT)` 由真变假（`_placing_armed_release`）→
     `_on_placing_released_at(screen_pos)`：棋盘内 → 执行；手牌区（`HandView.get_global_rect()`，没怎么拖 = 单击「拿起」）→
     留在**粘滞摆放**等再次点击；其他地方 → 弹回原位。
  2. **再次点击**：粘滞摆放中，`TurnController` 的 `CARD_PLACE` 左键 → `card_place_clicked(world_pos)` →
     `_on_card_place_clicked`：棋盘内 → 执行；棋盘外 → 取消。
- **执行**（`_confirm_card_placing`）：先退场（`_clear_card_placing_state`）→ `play_card(index)`；幽灵卡留在落点：
  无头 → 直接 `queue_free`；真机 → 移入 `CardPreviewLayer`，沿用抓牌丢棋盘的 `_burn_dropped_card`（停滞 `dropped_card_hold_sec` → 燃烧 → 释放）。
- **取消**（均不扣费、不动手牌、无事件；幽灵卡 Tween 弹回原槽位后释放，真机 0.18s；`instant` / 无头直接释放）：
  棋盘外松手 / 棋盘外点击 / 右键 / Esc（`card_place_cancelled`）/ 再按同一张 / 按别的牌（先撤摆放，再按新牌走流程）/
  `request_end_turn` / `reset_match` / 状态失效（`_placing_still_valid()`：牌还在原下标且仍是同一张 / `TurnController` 仍在
  `CARD_PLACE` / `can_play_card` 成立）。
- 涉及文件：`scripts/turn_controller.gd`（`CARD_PLACE` 子态 + `card_place_clicked` / `card_place_cancelled` 信号 +
  `begin_card_placing` / `end_card_placing` / `is_card_placing`）、`scripts/game_flow.gd`（摆放态字段 / 幽灵卡 / 确认与取消 /
  `_process`）、`scripts/card/card_widget.gd`（`end_hover_preview`）、`scripts/card/hand_view.gd`（`card_widget_at` / `set_card_dimmed`）。
- 探针：`targeting_probe.gd` → `_run_placing()`（进入摆放态 / 幽灵卡跟鼠标 / 原槽位压暗 / 棋盘内松手执行 /
  手牌区松手粘滞 + 再次点击执行 / 棋盘外松手弹回 / 右键·Esc·再按同一张·棋盘外点击·`request_end_turn`·状态失效取消）。

## 7. 明确不做 / 备注

- **卡牌效果动效（`presentation_key` / 动效契约）**：2026-12-24 时记作「明确不做」；**2026-12-30 修订**为用户定性——
  动效是卡牌机制的组件，**C3 真正完成 = 动效契约实装**。**2026-12-31 第一批已实装**：`VfxRegistry`（`strike` / `mend` / `inspire`）
  + `Vfx.play_sheet / attach_sheet / detach` + `Presenter` 按 `cause` 链查 `presentation_key`；
  详见 [VFX-CONTRACT.md](../50-presentation/VFX-CONTRACT.md) §6；其余 6 张卡的动效待配。

- 选牌期换牌不产生 `card_drawn` / `card_discarded` 事件。
- 旧 `GameFlow` 信号仍在发（未删）；事件与信号并存，信号当派生视图。
- 没有 `Skill` / `Watcher` 订阅点；将来 `SkillContext.emit` 必须走同一个 `GameFlow.emit_event`（事件结构已按此留缝：
  intent 先于结果、带 `source_kind` / `source_owner` / `cause`）。
- 目标选择的角色辉光仍走 `PieceVisual` / `player.gd` 的 `glow_color_*` 导出（色号未收成 `GlowPalette` 单源，见 TODO 8）。
