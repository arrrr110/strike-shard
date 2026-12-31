# 卡牌 / 技能契约架构概述

> 模块：`30-card` × `35-skill`（跨模块）｜ 状态：**C3 已实装（2026-12-24）**；35-skill 接缝为**设计储备**
> 创建：2026-12-24
> **一页纸速查（表格 + 思维导图）见 [CARD-SKILL-MAP.md](CARD-SKILL-MAP.md)**；
> 读契约架构从这里入门；实现细节见 [30-card/DESIGN.md](DESIGN.md)、[35-skill/DESIGN.md](../35-skill/DESIGN.md)，
> 跨模块约定见 [游戏工程架构设计.md](../游戏工程架构设计.md)，术语见 [glossary.md](../00-overview/glossary.md)。
> 文中标注【未实现】/「设计储备」的是还没写代码的部分。

## 0. 一句话

**事件是唯一真相；内容只产生「意图」；只有一个类能改状态；表现只读事件。**
卡牌效果、将来的技能、演出、探针都挂在这条单向数据流上；核心 `game_flow` 里不出现卡名 / `effect_id` 分支。

## 1. 总图

```
  内容（数据 + 纯函数）                核心（规则骨架）                     只读下游
 ┌────────────────────────┐
 │ data/cards/*.tres       │
 │  CardDef                │
 │   effect_id + params    │
 │   target_rule / pres.key│
 └───────────┬────────────┘
             │ play_card(hand_index, target)
             ▼
 ┌────────────────────────┐      ┌───────────────────────────────────────────────┐
 │ EffectRegistry          │      │ GameFlow.emit_event(e)  ◀── 唯一出口 ──┐        │
 │  effect_id → handler    │      │  1) EventRegistry.validate(e)         │        │
 │   └ handler.produce(ctx)│      │     失败 → push_error + BattleLog.errors│      │
 │        └─ [intent 事件] ┼─────▶│            （不入流水、不派发）          │      │
 └────────────────────────┘      │  2) BattleLog.events.append(e)        │        │
                                 │  3) Presenter.present(e)（只读：cue / 爆炸）│      │
                                 │  4) category == intent ?              │        │
                                 │       draw_intent → _handle_draw_intent│        │
                                 │       其他 → EffectResolver.resolve(e) │        │
                                 │               │ 唯一改 hp/atk/修正/倍率 │        │
                                 │               └─ 产出 result 事件 ─────┼──▶ 回到 emit_event
                                 │     _last_intent_result（仅紧跟 emit 后读）│       │
                                 └───────────────────────────────────────┘        │
                                                                                  │
  阶段机 / 物理 / 伤害入口 ── 构 intent ───────────────────────────────────────────┘
  Presenter ──▶ Vfx / ShakeCamera（原语执行器）
  BattleLog ──▶ 探针断言（events / errors）
```

## 2. 四条硬边界（review 用：判断一个改动是否违约）

| # | 边界 | 现在由谁守住 |
| --- | --- | --- |
| 1 | **依赖单向**：`core → contracts ← content / presentation` | `EffectResolver` 只拿 4 个注入的 Callable，不 import `GameFlow`；`Presenter` 只拿 `Vfx` / 相机；`CardEffectHandlers` 全部无状态纯函数 |
| 2 | **每种状态只有一个写入者** | hp / atk / `StatModifier` / ZOC 倍率只在 `EffectResolver` 改；`_apply_damage_to` 只是「构 intent 的入口」，不直接扣血。唯一例外：`draw_intent` 走 `_handle_draw_intent → _draw_cards_with_fx`（要碰 `CardSystem` + 抽牌动画） |
| 3 | **核心不认识内容** | `game_flow` 里只有 `effect_id → EffectRegistry.get_handler()` 的查表；没有 `if card.id == …` |
| 4 | **真相是纯数据** | `GameEvent` 不存节点引用；表现要用的落点 / 方向在**发事件时**快照进 `payload`（`at` / `from` / `to`）。运行时状态（修正 id、计数）住 `EffectResolver` / 实例，不进 `.tres`、不进事件 |

## 3. 事件模型：`GameEvent` + `EventRegistry`

### 3.1 字段（`scripts/effects/game_event.gd`）

| 字段 | 类型 | 说明 |
| --- | --- | --- |
| `type` | `StringName` | 事件类型，必须在 `EventRegistry.CATALOG` 里登记（closed set） |
| `source` | `StringName` | 来源稳定 id：棋子 `piece:<owner>:<slot>` / 卡牌 `card:<card_id>` / 系统 `game_flow` / `effect_resolver` |
| `targets` | `Array[StringName]` | 受影响的**棋子 id**（只放棋子 id；owner 类信息一律进 `payload.owner`） |
| `payload` | `Dictionary` | 纯数据；字段名与 `typeof()` 类型在 `CATALOG` 里声明（`payload` 必填 + `optional` 可选） |
| `cause` | `GameEvent` | 因果链：触发本事件的上一条事件（没有 = `null`） |

`GameEvent.make(type, source, targets, payload, cause)` 是唯一构造方式。生命周期很短（每次 `emit_event` 现造）。

### 3.2 四类事件

| 类别 | 含义 | 谁产生 | 谁消费 | 本批已注册 |
| --- | --- | --- | --- | --- |
| **fact** | 已经发生的事实 | 阶段机 / `GameFlow` | 日志、探针、将来的监听器 | `turn_started` / `turn_ended` / `card_played` |
| **intent** | 请求结算 | 效果 handler；`GameFlow` 的碰撞 / ZOC 伤害入口 | `EffectResolver`（**将来 `Skill` 也订阅这里**） | `damage_intent` / `heal_intent` / `stat_modifier_intent` / `zoc_multiplier_intent` / `draw_intent` |
| **result** | 结算结果 | `EffectResolver`；抽牌 / 费用 / 弃牌的包装层 | `BattleLog`、`Presenter`、探针 | `damage_applied` / `hp_zero_reached` / `pending_routed` / `hp_healed` / `stat_changed` / `stat_reverted` / `zoc_multiplier_changed` / `card_drawn` / `card_discarded` / `mana_changed` |
| **cue** | 纯表现指令 | `GameFlow._emit_cue` | `Presenter` | `cue{key = slash / explosion / shake}` |

要点：
- `source_kind`：`collision` / `zoc` / `card` / `generic`；`source_owner` = 发起方 owner。
- 伤害的三条来源（碰撞 / ZOC / 卡牌）**都走同一个 `damage_intent`**，只是 `source_kind` 不同。
- `presentation_key` 可选挂在 `damage_intent` / `card_played` 上（2026-12-31 起 `strike` / `mend` / `inspire` 已填并接 `VfxRegistry`；其余空）。

### 3.3 事件目录是 closed set（`event_registry.gd`）

- `CATALOG` 是**静态 const**；运行时没有动态注册入口。新增事件类型 = 改这里 + 在发事件处 `GameEvent.make()`。
- `validate(e)` 顺序：`null` → 未注册 `type` → `source` 类型 → `targets` 类型 → 必填 payload 缺键 / 类型不符 →
  未声明的 payload 键 → `cue` 的演出键必须在 `CUE_REQUIRED` 里且几何字段齐全。
- 校验失败：`push_error` + 记 `BattleLog.errors`，**不入 `BattleLog.events`、不派发**；`emit_event` 返回 `false`。
- `scope`（`turn` / `match` / `phase`）先记在 `CATALOG` 里，供将来监听器 / 计数生命期用；**本批不改行为**。

### 3.4 因果链（`cause`）

```
card_played
  └─ damage_intent           (cause = card_played)
       └─ damage_applied     (cause = damage_intent)
            ├─ hp_zero_reached    (cause = damage_applied)   ← lethal 时
            └─ pending_routed     (cause = damage_applied)   ← 目标已 0 血时
```

碰撞 / ZOC 的 `damage_intent` 的 `cause = null`（没有上游事实事件——`collision_fact` 还没做【未实现】）。
作用：表现分组（群体卡一次 `card_played`，多个结果都指回同一 intent）、台账 / 回放。

## 4. 唯一出口：`GameFlow.emit_event(e) -> bool`

```
validate(e) ── 失败 ──▶ push_error + BattleLog.errors 记一条（不派发）
   │ 通过
   ├─▶ BattleLog.events.append(e)            ← 事件流水（唯一真相；探针断言用）
   ├─▶ Presenter.present(e)                  ← 同步；只读（cue / 零血爆炸 / card_played 的 presentation_key）
   └─▶ EventRegistry.category(e.type) == intent ?
            ├─ draw_intent → _handle_draw_intent(e) → _draw_cards_with_fx(...)
            └─ 其他 → _last_intent_result = EffectResolver.resolve(e)
                         ↳ Resolver 产出的 result 事件再走同一个 emit_event（同步链式）
```

- **`_last_intent_result`**：结算返回给调用方的即时结果（`{dealt, lethal, routed_to_pending}` 等），
  **只允许紧跟 `emit_event(intent)` 之后读**。没有事件队列，同步调用约定；事件队列落地时替换。
- 现有 `GameFlow` 信号（`owner_hp_changed` / `mana_changed` / `zoc_attacked` …）保留给 UI 当**派生视图**；
  **事件是真相**，不要求 UI 立刻改订阅。
- 抽牌 / 弃牌 / 费用的 result 事件在 `GameFlow` 的包装层发（动作在 `CardSystem` 上）；
  `_draw_cards_with_fx` 按抽牌结果逐条发 `card_drawn{owner, card_id, outcome}`（burn 再补一条
  `card_discarded{reason:burn}`）。
- 回合边界事件：`_enter` 发 `turn_started{owner}` / `turn_ended{owner}`；`_end_turn(owner)` = 发 `turn_ended`
  → `EffectResolver.expire(&"turn_end", owner)`。

## 5. 效果契约：内容怎么进来

### 5.1 三步（新卡不改 `game_flow`）

1. `data/cards/<id>.tres` 写 `CardDef`：`effect_id` / `effect_params` / `target_rule` / `presentation_key`
2. `scripts/effects/card_effect_handlers.gd` 写一个**无状态**类：`produce(ctx: Dictionary) -> Array[GameEvent]`，**只返回 intent**
3. `scripts/effects/effect_registry.gd` 的 `setup()` 里登记 `effect_id → handler`（启动期一次，运行中不新增）

### 5.2 `ctx` 字段（由 `GameFlow._resolve_card_effect` 组装）

| 字段 | 含义 |
| --- | --- |
| `owner` | 出牌方 owner id（0 我方 / 1 敌方；当前玩家出牌恒为 0） |
| `card_id` | `CardDef.id` |
| `source` | `card:<card_id>` |
| `params` | `CardDef.effect_params`（纯数据） |
| `targets` | 合法目标 id 数组（按 slot 升序；指向型 1 个，非指向型为空） |
| `ally_ids` / `enemy_ids` | 双方全部棋子 id（按 slot 升序） |
| `presentation_key` | `CardDef.presentation_key`（`strike` / `mend` / `inspire` 已填，2026-12-31） |
| `cause` | 上游 `card_played` 事件（接因果链） |

### 5.3 现有 handler（`scripts/effects/card_effect_handlers.gd`）

| `effect_id` | handler | 产出 | 用在 | `effect_params` |
| --- | --- | --- | --- | --- |
| `damage` | `Damage` | 1 条 `damage_intent`（`targets[0]`） | `strike`(10) / `spark`(3) | `amount` |
| `damage_all_enemies` | `DamageAllEnemies` | 对 `enemy_ids` 每个一条 `damage_intent`（各自独立走 0 血 / 进池） | `volley`(5) | `amount` |
| `heal` | `Heal` | `heal_intent`（`targets[0]`） | `mend`(15) | `amount` |
| `buff_atk_turn` | `BuffAtkTurn` | `stat_modifier_intent{stat=atk, op=add, expiry_on=turn_end, expiry_owner=owner}` | `inspire`(5) | `amount` |
| `zoc_multiplier` | `ZocMultiplier` | `zoc_multiplier_intent{owner, multiplier}` | `command`(2) | `multiplier` |
| `draw` | `Draw` | `draw_intent{owner, count}` | `insight`(2) | `count` |
| `crystal` / `fatigue` | `NoOp` | `[]`（占位，不进手牌） | 水晶牌 / 疲劳卡 | — |

handler 缺失：`push_warning` + `BattleLog.errors` 记 `effect_missing`，**不崩**（牌已消耗，结算不受阻）。

### 5.4 目标合法性（`target_rule`）

- `_legal_target_ids(card, owner)`（按 slot 升序）：
  - `any_piece` → 全部 6 枚（己方 3 + 对方 3）—— `strike` / `spark` / `mend`（2026-12-24 起伤害 / 治疗可指敌我）
  - `enemy_piece` → 对方全部；`ally_piece` → 己方全部（`inspire`）
  - `&""` → 不要求目标（`volley` / `insight` / `command`）
  - 未知 rule → `[]` + warning
- **0 血棋子仍是合法目标**（对敌伤害进归属方待结算池；`mend` 可把 0 血奶回；满血合法但实际回复 0）。
- `can_play_card(i)`：我方行动窗口（`PLAYER_TURN`、本回合未发射、无表现 / 弹窗 / 动效锁）+ 费用够 +
  `target_rule != &""` 时须有合法目标。
- `play_card(hand_index, target = null)`：`target` 可为棋子节点或 id；**不合法 / 没带 → `return false`**（不扣费、不动手牌、不发事件）；
  `target_rule == &""` 忽略 `target`。
- 目标选择 UI 只是「怎么拿到 target」的壳：指向型 → `CARD_TARGET` 子态（点合法目标 → 确认 → `play_card(idx, piece)`）；
  非指向型 → `CARD_PLACE` 摆放（棋盘内松手 / 再次点击 → `play_card(idx)`）。**门槛始终在 `play_card` 里**。

### 5.5 `play_card` 内的顺序

```
can_play_card → _normalize_card_target（指向型必须合法）
  → remove_from_hand → emit card_discarded{reason:played}
  → spend_mana → emit mana_changed
  → clear_selection（收起棋盘选中 / 瞄准）
  → emit card_played{owner, card_id, presentation_key}（targets = 目标棋子 id 列表，source = card:<id>）
  → _resolve_card_effect：effect_id 查表 → handler.produce(ctx) → 逐个 emit_event(intent)
```

## 6. 结算器 `EffectResolver`（唯一写入者）

`scripts/effects/effect_resolver.gd`。`setup(emit, add_pending, center_of, piece_of)` 注入 4 个 Callable：
**不持有 Node、不 import GameFlow**（防循环引用、可单测）。

### 6.1 四个 intent 怎么落地

| intent | 规则 | 产出 result |
| --- | --- | --- |
| `damage_intent` | 目标 `hp > 0`：`absorbed = min(amount, hp)`、`hp -= absorbed`、`lethal = hp <= 0` | `damage_applied{amount, dealt=absorbed, absorbed, lethal, routed_to_pending=false, source_kind, at[, multiplier]}`；`lethal` 再发 `hp_zero_reached{at}` |
| 同上 | 目标 `hp <= 0`：`add_pending(该棋子 owner, amount)`（元规则：0 血后任意攻击进**该棋子所属归属方**待结算池；造成 0 血那一下的溢出丢弃） | `damage_applied{amount, dealt=amount, absorbed=0, lethal=false, routed_to_pending=true, at}` → `pending_routed{owner, amount, at}` |
| `heal_intent` | `new = min(max_hp, hp + amount)`；只有真的有回复才发 | `hp_healed{amount=实际, requested, at}`（满血 / 溢出 0 **不发**） |
| `stat_modifier_intent` | `PropertyRegistry.validate_modifier`（本批只允许 `atk` + `add`）→ 懒捕获 base → 登记 `StatModifier` → 按 `base + Σ add` 重算写回 | `stat_changed{stat, old, value, base, delta, op, modifier_id}` |
| `zoc_multiplier_intent` | `_zoc_mult[owner] *= multiplier`（倍率下限 1） | `zoc_multiplier_changed{owner, pending}` |

### 6.2 到期 / 消费 / 复位

- `expire(on, owner)`：按登记顺序移除 `expiry_on` + `expiry_owner` 匹配的修正 → 逐条重算写回 →
  `stat_reverted`。**还原是重算，不是「再减一次」**。
- `consume_zoc_multiplier(owner) -> int`：取走该 owner 的待发倍率并清回 1（>1 时发 `zoc_multiplier_changed{pending:1}`）。
  只翻倍**打出方自己一方**的下一次 ZOC 结算；多次打出相乘（×2→×4）；跨回合保留；无 ZOC 结算不消耗。
  调用点在 `_strike_zoc` 的早退守卫之后：`amount = _zoc_damage * mult` 走 `damage_intent{source_kind:zoc, multiplier}`。
- `reset()`：清空自己的 `_modifiers` / `_bases` / `_seq` / `_zoc_mult`，**绝不写棋子数值**
  （`reset_match` 先调它，再让棋子 `reset_to_home()`）。

### 6.3 属性登记表 `PropertyRegistry` 与 `StatModifier`

| 属性 | 宿主 | 可被 StatModifier 修正 | 允许 op |
| --- | --- | --- | --- |
| `atk` | piece | ✅ | `add` |
| `hp` | piece | ❌（动态值；「基础值 + 修正」语义没想清楚前不开放） | — |
| `max_hp` | piece | ❌ | — |
| `zoc_radius` | piece | ❌ | — |

`StatModifier` 是纯数据：`{id, source, target, stat, op, value, expiry_on, expiry_owner}`。
`id` 由 Resolver 按登记顺序发（`mod:<seq>`，`reset()` 归零）；`expiry_on` 本批只有 `turn_end`；
`expiry_owner = -1` 表示不限。派生口径：**属性值 = 基础值 + Σ 修正**（懒捕获 base，兼容 Debug 面板直接写值）。

## 7. 表现契约 `Presenter`

`scripts/effects/presenter.gd`。`setup(vfx, camera, piece_of)` 注入原语执行器 + 棋子 id→节点的查询 Callable；
**只读事件**：不改状态、不回查规则；`Vfx` / 相机缺席、失效、缺配方 / 缺资产 → **静默跳过**（表现不拦结算）。

| 收到的事件 | 动作 |
| --- | --- |
| `cue{key}` | `slash{from,to}` → `Vfx.play_slash`；`explosion{at}` → `Vfx.play_explosion`；`shake{amount}` → `ShakeCamera.shake_for_damage` |
| `hp_zero_reached` / `pending_routed` | 爆炸 `Vfx.play_explosion(payload.at)`（**只在 0 血 / 进待结算池时播**） |
| `card_played` | 取 `presentation_key` → `_cue`（只认 slash / explosion / shake；卡牌效果动效走 `VfxRegistry`，见下） |
| `damage_applied` / `hp_healed` / `stat_changed` | 沿 `cause` 链回溯 `card_played.presentation_key` → `VfxRegistry.recipe(key)`：`oneshot` 在 `payload.at` 播 pvfx 特效（`strike` / `mend`）；`attached` 贴 `targets[0]` 棋子（`inspire` 的 `fortify-armor` loop） |
| `stat_reverted` | 按 `modifier_id` → `Vfx.detach(modifier_id)` 撤掉附着型特效（回合末的 inspire 光环） |

`Vfx` 留作**原语执行器**；`Presenter` 是「事件 → 原语」的唯一桥（旧的 `_play_slash` / `_play_explosion` /
`_shake_for_damage` 直连已从 `GameFlow` 删除）。卡牌伤害不抖屏（只有碰撞 / ZOC 抖）。
**卡牌效果动效契约**（2026-12-31 第一批实装）：`VfxRegistry.RECIPES`（`presentation_key` → `{event, kind, manifest, scale}`）
+ `Vfx.play_sheet / attach_sheet / detach`（pvfx 网格素材，`Vfx.card_vfx_scale`）；详见 [VFX-CONTRACT.md](../50-presentation/VFX-CONTRACT.md)。
【未实现】`CueRegistry`（独立的 cue 键配方表）、其余卡牌的动效配方、数字飘字等新原语。

## 8. 注册表速查（closed set 一览）

| 注册表 | 文件 | 登记内容 | 现有条目 | 怎么改 | 未实现 |
| --- | --- | --- | --- | --- | --- |
| `EventRegistry` | `event_registry.gd` | 事件类型、类别、`scope`、payload 字段与类型、`CUE_REQUIRED` | 19 种事件 + 3 个演出键 | 改 `CATALOG` + 发事件处 `make()` | 动态注册（不做） |
| `PropertyRegistry` | `property_registry.gd` | 属性名 / 宿主 / 能否修正 / ops | 4 个属性（仅 `atk` 可修） | 改 `PROPERTIES` | `hp` 等属性的修正语义 |
| `EffectRegistry` | `effect_registry.gd` | `effect_id → handler` 实例 | 8 个（含 2 个 NoOp） | 写 handler + `setup()` 登记 | — |
| `VfxRegistry` | `vfx_registry.gd` | `presentation_key → 动效配方`（event / kind / manifest / scale） | 3 条（`strike` / `mend` / `inspire`） | 改 `RECIPES` + 归位 pvfx 素材 | 其余卡按需加；数字飘字原语未做 |
| `CueRegistry` | — | 演出键 → 配方 | — | — | 【未实现】 |
| `ContentRegistry` | — | 角色 / 卡 / 技能定义 | — | — | 【未实现】 |
| `SkillRuntime` / `Watcher` | — | 技能挂载 / 监听器 | — | — | 【未实现】 |

## 9. 卡牌 vs 技能：同一套契约上的两个内容入口

### 9.1 现在（C3）：卡牌 = 打出即结算的无状态 handler

- 卡牌效果只有「一次性、同步、无状态」一种形态：`play_card → handler.produce(ctx) → intent → Resolver 落地`。
- 没有 `Skill` / `Watcher` / 监听器；没有事件队列（同步派发）。

### 9.2 35-skill 怎么接（设计储备，**未实现**）

- **同一份事件、同一个出口**：`SkillContext.emit` 必须走 `GameFlow.emit_event()`，不另起一套事件。
  `GameEvent` 不另放 `scripts/skills/` 一份。
- **`Skill` 契约**（35-skill/DESIGN §11.2）：`hooks() / bind(ctx) / unbind(ctx) / on_hook(hook, event, ctx) -> Array[GameEvent] /
  snapshot() / restore(data)`。技能**只返回事件或修正**，不写 `hp` / `atk`、不碰节点、不播动画。
- **订阅点**：已注册的 **intent 事件**就是技能订阅点 —— `damage_intent` 已带 `source_kind` / `source_owner` / `cause`，
  技能在激活阶段对伤害做钳制 / 免疫（35-skill 的 #3 受击只掉 1 / #5 能量护盾）。
  ⚠️ **现状缺口**：`emit_event` 里 intent 是**直接**交给 `EffectResolver.resolve()` 的，中间还没有「先问技能要不要改」的钩子；
  这是 35-skill 第一切片要加的缝（35-skill/DESIGN §11.3 的 `_apply_damage_to`：先 `runtime.modify_damage(intent)` 再落血）。
- **`SkillRuntime`** 由 `GameFlow` 持有（不建 autoload）；`mount(host, skill)` 登记实例；`origin = innate / card / summon`；
  排序 `priority → card_index → mount_seq`；状态住 `SkillInstance`（纯数据 `snapshot` / `restore`），不进 `.tres`。
- **直接复用**：`GameEvent` / `EventRegistry` / `BattleLog` / `EffectResolver` / `StatModifier`（#1 立即增益）/ `PropertyRegistry`。
- **未做**：`Skill` / `SkillRuntime` / `SkillContext` / `Watcher`、`collision_fact` / `direction_changed` 事实层、
  事件队列 / 全序键 / 时间线 / 标记 / `PhysicsGate`、`hp` 的 `StatModifier`、`CueRegistry`、`skill_*` 事件类型。

## 10. 从 `data/cards` 到结算的完整逻辑链

### 10.1 起点：注册数据（`data/cards/*.tres`）→ 卡池 → 牌库

| 文件 | 类 | 内容 |
| --- | --- | --- |
| `data/cards/*.tres`（9 张） | `CardDef` | `id` / `display_name` / `description` / `cost` / `kind` / `effect_id` / `effect_params` / `target_rule` / `presentation_key`（`art` 留空用占位底图） |
| `data/card_pool.tres` | `CardPool` | `cards: Array[CardDef]` = 9 张全量；`get_by_id(id)` = id → `CardDef` 查找 |
| `data/decks/debug_deck.tres` | `DeckDef` | `card_ids: Array[StringName]` = 16 个 id（3×strike、2×spark、2×inspire、2×mend、2×volley、3×insight、2×command）—— **只放 id**，可重复 |

9 张卡的全部注册字段：

| id | 名称 | 费 | `effect_id` | `effect_params` | `target_rule` | 备注 |
| --- | --- | --- | --- | --- | --- | --- |
| `strike` | 斩击 | 1 | `damage` | `{amount: 10}` | `any_piece` | |
| `spark` | 火花 | 0 | `damage` | `{amount: 3}` | `any_piece` | 0 费卡 |
| `inspire` | 激励 | 1 | `buff_atk_turn` | `{amount: 5}` | `ally_piece` | |
| `mend` | 治疗 | 1 | `heal` | `{amount: 15}` | `any_piece` | 可指敌我（2026-12-24 起） |
| `volley` | 齐射 | 3 | `damage_all_enemies` | `{amount: 5}` | 未写 → `""` | 非指向 |
| `insight` | 洞察 | 1 | `draw` | `{count: 2}` | 未写 → `""` | 非指向 |
| `command` | 号令 | 2 | `zoc_multiplier` | `{multiplier: 2}` | 未写 → `""` | 非指向 |
| `crystal` | 水晶牌 | 0 | `crystal` | `{}` | 未写 → `""` | `kind=special`；后手补偿位（handler = NoOp），**不进牌库** |
| `fatigue` | 疲劳 | 0 | `fatigue` | `{}` | 未写 → `""` | `kind=special`；牌库空抽到（handler = NoOp）；`presentation_key=fatigue`，**不进牌库** |

- `CardDef` 只放**不可变内容**；运行时状态（手牌 / 牌库 / 弃牌 / 疲劳）住 `CardSystem`，**绝不进 `.tres`**。
- 卡池 / 牌库都不由 `game_flow` 直接引用：`CardSystem.setup()` 里 `load("res://data/card_pool.tres")` 与
  `load("res://data/decks/debug_deck.tres")`（`DEFAULT_POOL_PATH` / `DEFAULT_DECK_PATH`，可传参）。
- 卡牌效果与数据的绑定只有一根线：**`CardDef.effect_id`** → `EffectRegistry` 的 handler。
  `effect_params` 只是 handler 读的纯数据（`amount` / `count` / `multiplier`）；`target_rule` 只决定「怎么拿到 targets」。

### 10.2 载入 → 洗牌 → 手牌（`CardSystem`）

1. `GameFlow._ready()`：`_card_system = CardSystem.new()` → `rng_seed = card_rng_seed` → `setup()` 载入卡池 + 牌库；
   接 `state_changed → _on_card_state_changed`（UI 刷新）与 `fatigue_damage → _on_card_fatigue_damage`。
2. `_begin_match_setup()`：`_roll_first_owner()`（`starter_rng_seed` 随机先手）→ `_card_system.reset_match(first_owner)`：
   - 两方各自：`deck_def.card_ids` 逐 id `pool.get_by_id(id)` 展开成 16 个 `CardDef`（同一个 Resource 引用，可重复）
     → Fisher-Yates 用自己的 seeded `_rng` 洗牌（不用全局 `Array.shuffle()`）→ `draw_cards(owner, 3 或 4)`（先手 3 / 后手 4）。
   - `draw_cards`：`deck[owner].pop_back()` → 手牌未满（`HAND_LIMIT = 5`）→ `hand.append`（`outcome = &"hand"`）；
     已满 → `discard.append`（`outcome = &"burn"`）；牌库空 → 抽 `fatigue` 特殊卡（不入手牌）+ `fatigue[owner] += 1` +
     `fatigue_damage.emit(owner, n)` → `GameFlow._on_card_fatigue_damage` → `damage_owner(owner, n)`
     （直接改 `owner_hp` + `owner_hp_changed` 信号，**不走事件**）+ `_check_match_over()`。
   - 抽完 `state_changed.emit(owner)` → `_on_card_state_changed` → `_refresh_card_ui()` → `HandView.show_cards(hand[0])` →
     每张 `CardWidget.setup(card)`（`cost` / `display_name` / `description` / `art`）；敌方 `show_backs = true`（只露牌背）。
3. 选牌期（C4）：`MulliganLayer.open(first_owner, hand[0])` 打开预览位；确定时 `mulligan_replace(0, marked)` 把被换的牌放回牌库重洗、
   补抽回原槽位；后手 `confirm_mulligan` 追加 1 张 `crystal`（`_special(&"crystal")` → `pool.get_by_id`）；
   动画结束 `adopt_cards` 把预览卡控件直接接管成手牌。
4. 回合开始：`_enter(PLAYER_TURN)` → `_start_turn_mana(0)`（emit `mana_changed`）→ `_draw_for_turn(0)` →
   `_draw_cards_with_fx(0, 1)`：`CardSystem.draw_cards` → `_emit_draw_events` 逐条 emit `card_drawn{owner, card_id, outcome}`
   （burn 再补 `card_discarded{reason:burn}`）→ 真机播抽牌预览动画（headless 瞬间完成）。

### 10.3 手牌 → 出牌交互（`GameFlow` ↔ `TurnController` ↔ `HandView`）

- **能不能打（绿光）**：`_refresh_glow_states()` 对每张手牌 `_hand_view.set_card_playable(i, can_play_card(i))`。
  `can_play_card(i)` 门槛：`_card_system != null`、未 `match_over`、`phase == PLAYER_TURN` 且 `launch_available[0]`、
  `not is_presenting()`、`not _popup_open()`、`not is_ui_locked()`、下标有效、`card != null`、`mana[0] >= card.cost`、
  且 `card.target_rule != &""` 时 `_legal_target_ids(card, 0)` 非空。
- **按下手牌**（`HandView.card_pressed`）→ `GameFlow._on_hand_card_pressed(index)`：
  - **指向型**（`target_rule != &""`）→ `_begin_card_targeting(index, card)`：
    `_legal_target_ids(card, 0)` → 棋子节点列表 → `TurnController.begin_card_target(targets)` → `aim_state = CARD_TARGET`；
    手牌黄光；全手牌悬停预览静默；`UI/Targeting` 显示虚线指示线（从卡牌中心指向鼠标 / 悬停合法目标时吸附到目标视觉中心）。
    鼠标悬停合法目标 → `_pick_card_target(mouse)` → 该棋子黄光（`Glow.SELECTED`）。左键点合法目标 →
    `card_target_confirmed(piece)` → `_on_card_target_confirmed` → `_cancel_card_targeting()` → `play_card(idx, piece)`。
    取消（不扣费）：右键 / Esc / 再按同一张 / 按别的牌 / `request_end_turn` / `reset_match` / 状态失效。
  - **非指向型**（`target_rule == &""`）→ `_begin_card_placing(index, card)`：`aim_state = CARD_PLACE`；
    幽灵卡（`CARD_WIDGET_SCENE` 实例，挂 `UI/PlacingLayer`）跟鼠标；原槽位压暗；悬停预览静默；
    棋盘内松手 / 在棋盘内再次点击 → `_confirm_card_placing()` → `play_card(idx)`；
    棋盘外松手 / 点击 / 右键 / Esc / 再按同一张 → `_cancel_card_placing()`（幽灵卡弹回）。
  - 两条路最后都汇到同一个入口：`play_card(hand_index, target = null)`。
  - `_on_hand_card_dropped(index, widget, drop_pos)` 是 C4 抓牌拖拽的旧入口（仍被 `card_probe` 覆盖）；
    可打出卡按下时已被 `_on_hand_card_pressed` 接管（`cancel_press`），常规 UI 不再走 HandView 自己的拖拽。

### 10.4 结算链（以 `strike` 斩击为例）

1. 玩家按下手牌 → `CARD_TARGET` 子态 → 点合法目标 → `_on_card_target_confirmed(piece)` → 退场 → `play_card(idx, piece)`。
2. `play_card`：`can_play_card` 门槛 → `_normalize_card_target` → `remove_from_hand` →
   emit `card_discarded{owner:0, card_id:strike, reason:played}` → `spend_mana` → emit `mana_changed{owner, mana, mana_max}` →
   `clear_selection` → emit `card_played{owner:0, card_id:strike, presentation_key:""}`（`targets=[piece:1:<slot>]`，`source=card:strike`）
   → `_resolve_card_effect`。
3. `_resolve_card_effect`：组 `ctx` → `EffectRegistry.get_handler(&"damage")` → `Damage.produce(ctx)` →
   `[damage_intent{amount:10, source_kind:card, source_owner:0, presentation_key:""}]`（`targets=[piece:1:<slot>]`，`cause=card_played`）。
4. `emit_event(damage_intent)` → 校验 ✓ → 入 `BattleLog` → `Presenter`（intent 不看）→ `EffectResolver.resolve`：
   - 目标 `hp > 0`：`hp -= min(10, hp)` → emit `damage_applied{amount:10, dealt, absorbed, lethal, routed_to_pending:false, source_kind:card, at}`
     （`cause=damage_intent`）→ 若 lethal 再 emit `hp_zero_reached{at}`（`cause=damage_applied`）。
   - 目标已 0 血：`add_owner_pending_damage(owner, 10)` → `damage_applied{routed_to_pending:true, dealt:10, absorbed:0}` →
     `pending_routed{owner, amount:10, at}`。
5. `Presenter` 收到 `hp_zero_reached` / `pending_routed` → `Vfx.play_explosion(payload.at)`。
6. 返回值 `{dealt, lethal, routed_to_pending}` 写入 `_last_intent_result`；`_apply_damage_to` 读它并返回 `dealt`。
7. 回合末：`turn_ended{owner}` → `EffectResolver.expire(&"turn_end", owner)` → 到期修正逐条 `stat_reverted`。

其它牌的差异只在 handler 返回的 intent：
- `volley`：`DamageAllEnemies` → 对 `enemy_ids` **每个一条** `damage_intent`（各自独立走 0 血 / 进池），多条的 `cause` 是同一个 `card_played`。
- `inspire`：`stat_modifier_intent` → 登记 `atk add +5, expiry_on=turn_end, expiry_owner=owner` → `stat_changed`；该 owner 回合结束 `stat_reverted`。
- `command`：`zoc_multiplier_intent` → pending ×2 → 己方下一次 `_strike_zoc` 里 `consume_zoc_multiplier` 后 `damage_intent{source_kind:zoc, multiplier:2}`。
- `insight`：`draw_intent` → `_handle_draw_intent` → `_draw_cards_with_fx` → 按结果发 `card_drawn`（burn 再补 `card_discarded{reason:burn}`）。

## 11. 不变量 / review 红线（违约长什么样）

| 不变量 | 违约样例 |
| --- | --- |
| 核心不认识内容 | 在 `game_flow` 里写 `if card.id == &"strike": …` / 按 `effect_id` 写分支 |
| 唯一写入者 | 某 handler / 某处直接 `piece.hp -= n`（应产出 `damage_intent` 交给 Resolver） |
| handler 只返回 intent | `produce()` 直接返回 `damage_applied` / `cue` 事件，或直接改节点 / 改状态 |
| 事件是纯数据 | 往 `payload` 塞 `Node2D` / 字典里放节点引用（落点 / 方向应在发事件时快照成 `Vector2`） |
| 先注册再发 | 随手 `GameEvent.make(&"some_new_event")`（`emit_event` 会失败并记 `errors`，探针会红） |
| 表现只读事件 | `Presenter` 回查「现在哪个阶段 / 谁还剩多少血」；缺资产时抛错拦住结算 |
| 派生数字重算 | 到期时「再减一次 value」而不是按 `base + Σ 修正` 重算 |
| 因果链 | result 事件不带 `cause` / 顺序颠倒（intent 必须先于 result） |
| 运行时状态不进 `.tres` | 把计数器 / 待发标记 / 修正 id 写进 `CardDef`（Resource 默认跨实例共享） |

## 12. 怎么验证

- `bash tools/verify.sh` —— 默认回归 9 个探针：`mechanism` / `combat_rules` / `character` / `presentation` /
  `vfx` / `mana` / `card` / `effects` / `targeting`。
- `tools/probe/effects_probe.gd`：7 张临时卡效果、目标合法性、0 血进池、倍率只生效一次、事件注册可断言
  （`BattleLog.errors` 必须为空）、旧探针零改动全过。
- `tools/probe/targeting_probe.gd`：指向型选目标 / 非指向型摆放 / 选中时悬停预览静默 / 取消不扣费。
- 断言口径 = `BattleLog.events`（唯一真相）+ `BattleLog.errors` 为空 + `_last_intent_result`。

## 13. 已知边界 / 未实现清单

- 事件队列 / 全序键 / 时间线 / 标记 / `PhysicsGate`（设计储备）。
- `Watcher` / `Skill` / `SkillRuntime` / `SkillContext`（35-skill 第一切片）。
- `CueRegistry` / `ContentRegistry`。
- `collision_fact` / `direction_changed` 等事实事件（碰撞 / ZOC 的 intent `cause = null`）。
- `hp` 的 `StatModifier`（`PropertyRegistry` 未开放）；`max_hp` / `zoc_radius` 同。
- 卡牌专属演出配方：2026-12-31 第一批已接（`strike` / `mend` / `inspire`，见上）；其余 6 张卡（`spark` / `volley` / `insight` / `command` / `crystal` / `fatigue`）待配。bot 出牌；选牌期换牌不事件化。
- `_last_intent_result` 的同步一次性读约定（没有队列）；旧 `GameFlow` 信号仍并存当派生视图。
- 角色辉光色号未收成 `GlowPalette` 单源（见 TODO 8）。

## 14. 要加一样东西，动哪几处

| 要做的事 | 要改的文件 | `game_flow` 要改吗 |
| --- | --- | --- |
| 新增一张卡（复用已有 `effect_id`） | `data/cards/<id>.tres` + 加到 `data/decks/*.tres`（或卡池） | 不改 |
| 新增一种 `effect_id`（复用现有 intent） | `card_effect_handlers.gd` 写 handler + `effect_registry.gd` 登记 | 不改 |
| 新增一种 intent / result 事件 | `event_registry.gd` 的 `CATALOG`；发事件处 `make()`；需要落地 → `effect_resolver.gd` 加分支；需要表现 → `presenter.gd` | 只在发事件的地方接线 |
| 新增一种演出键 | 发 `cue` 的 payload / `CUE_REQUIRED` 登记 + `presenter.gd` 的 `_cue` 配方（`CueRegistry` 未做前） | 发 cue 处加字段 |
| 给卡牌加效果动效 | `.tres` 填 `presentation_key` + `VfxRegistry.RECIPES` 加一条配方（复用已有 key 则不用）+ 素材归位 `data/assets/effects/pvfx/`（`.png` + `.json` manifest） | 不改 |
| 新增一个属性 / 允许属性修正 | `property_registry.gd` 的 `PROPERTIES` | 不改 |
| 新增一个技能（将来） | `scripts/skills/` 的 `Skill` 子类 + `SkillRuntime.mount(...)`（**设计储备**） | 接缝见 35-skill/DESIGN §11.3 |
