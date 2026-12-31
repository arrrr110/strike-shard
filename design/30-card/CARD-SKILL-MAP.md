# 卡牌 / 技能机制速查（表格 + 思维导图）

> 模块：`30-card` × `35-skill` ｜ 状态：**卡牌机制已实装（C3，2026-12-24）**；**技能系统是设计储备（未实现）**
> 创建：2026-12-30 ｜ 完整说明见 [CONTRACT.md](CONTRACT.md)；代码在 `scripts/effects/`、`scripts/card/`
> 图例：✅ = 已有代码；🧭 = 设计储备（未实现，名字/形状还可能变）

## 0. 一张思维导图看全貌

```
卡牌 / 技能机制
│
├─ ① 定义：东西「是什么」（不可变数据）
│   ├─ ✅ CardDef（data/cards/*.tres，9 张）
│   │   ├─ 身份：id / display_name / description / art
│   │   ├─ 门槛：cost
│   │   ├─ 效果契约：effect_id + effect_params
│   │   ├─ 目标规则：target_rule（any_piece / ally_piece / enemy_piece / ""）
│   │   └─ 演出：presentation_key（strike/mend/inspire 已填 → 动效契约）
│   └─ 🧭 SkillDef + Skill 类
│       ├─ SkillDef：id / 参数 / 演出键（不可变；状态不进 .tres）
│       └─ Skill：hooks / bind / unbind / on_hook / activate / settle / snapshot / restore
│
├─ ② 注册：东西「放哪儿、谁来找」（closed set，启动期）
│   ├─ ✅ 卡池 data/card_pool.tres（CardPool：id → CardDef）
│   ├─ ✅ 牌库 data/decks/debug_deck.tres（DeckDef：16 个 id，可重复）
│   ├─ ✅ EffectRegistry：effect_id → handler（8 个，setup() 登记）
│   ├─ ✅ EventRegistry.CATALOG：19 种事件 + 3 个 cue 键
│   ├─ ✅ PropertyRegistry：4 个属性（仅 atk 可 add 修正）
│   ├─ ✅ Presenter 演出表：cue 键 → Vfx / 相机
│   └─ 🧭 SkillRuntime.mount(host, skill)：innate 开局挂 / card 出牌时挂
│
├─ ③ 调用：一个东西「走一遍」的固定路线
│   ├─ 门槛 can_play_card（行动窗口 + 费用 + 有合法目标）
│   ├─ 拿 target：CARD_TARGET（指向型）/ CARD_PLACE（非指向型摆放）
│   ├─ play_card：弃牌 → 扣费 → 发 fact（card_played）
│   ├─ 效果：effect_id → EffectRegistry → handler.produce(ctx) → [intent 事件]
│   ├─ 出口：GameFlow.emit_event → validate → BattleLog → Presenter → Resolver
│   └─ 落地：Resolver 改状态 → 发 result 事件 → 回 emit_event → 表现 / 日志
│
├─ ④ 联合调用：多个东西「一起」怎么排（见 §4）
│   ├─ ✅ 一效果多目标：volley → 每个敌人一条 damage_intent
│   ├─ ✅ 多次使用叠加：command ×2→×4；inspire 两条修饰相加
│   ├─ ✅ 跨来源合流：号令改写 ZOC 倍率 → _strike_zoc 时兑现
│   ├─ ✅ 一条 intent 产多条 result（damage_applied → hp_zero_reached / pending_routed）
│   ├─ ✅ 碰撞 / ZOC / 卡牌 → 同一个 damage_intent（source_kind 区分）
│   ├─ ✅ 一个事件 → 多个只读消费者（BattleLog / Presenter / 探针）
│   └─ 🧭 Skill 订阅 intent、多技能排序、技能不互调、卡牌授予技能、Watcher
│
├─ ⑤ 硬边界（不能破）
│   ├─ 事件是纯数据（不存节点引用）
│   ├─ 只有 EffectResolver 改状态（hp / atk / 修正 / 倍率）
│   ├─ handler 只返回 intent（不写状态、不碰节点）
│   ├─ 核心不认识内容（game_flow 无卡名分支）
│   ├─ 先注册再发（closed set）
│   └─ 表现只读事件（缺资产 / 缺键不拦结算）
│
└─ ⑥ 验证
    ├─ bash tools/verify.sh（9 个探针）
    ├─ effects_probe.gd（7 张卡 / 0 血进池 / 倍率一次 / 事件注册）
    └─ targeting_probe.gd（目标选择 / 摆放 / 悬停预览静默 / 取消不扣费）
```

## 1. 定义：数据里写什么

### 1.1 `CardDef`（`data/cards/*.tres`）✅

| 字段 | 类型 | 含义 | 谁消费 |
| --- | --- | --- | --- |
| `id` | `StringName` | 稳定 id（事件 `card_id` / `source = card:<id>`） | 事件、卡池、牌库 |
| `display_name` / `description` / `art` | String / Texture | 卡面 | `CardWidget.setup` |
| `cost` | int | 费用 | `can_play_card`、`spend_mana` |
| **`effect_id`** | `StringName` | **效果契约的唯一入口** | `EffectRegistry.get_handler` |
| `effect_params` | `Dictionary` | handler 读的纯数据 | handler |
| **`target_rule`** | `StringName` | 目标合法性；`!= ""` = 指向型，`""` = 非指向 | `_legal_target_ids`、`_on_hand_card_pressed` |
| `presentation_key` | `StringName` | 演出键 | `Presenter` → `VfxRegistry`（`strike`/`mend`/`inspire` 已填） |

### 1.2 九张已注册卡（`data/cards/`）✅

| id | 名称 | 费 | `effect_id` | `effect_params` | `target_rule` |
| --- | --- | --- | --- | --- | --- |
| `strike` | 斩击 | 1 | `damage` | `{amount: 10}` | `any_piece` |
| `spark` | 火花 | 0 | `damage` | `{amount: 3}` | `any_piece` |
| `inspire` | 激励 | 1 | `buff_atk_turn` | `{amount: 5}` | `ally_piece` |
| `mend` | 治疗 | 1 | `heal` | `{amount: 15}` | `any_piece` |
| `volley` | 齐射 | 3 | `damage_all_enemies` | `{amount: 5}` | `""`（非指向） |
| `insight` | 洞察 | 1 | `draw` | `{count: 2}` | `""` |
| `command` | 号令 | 2 | `zoc_multiplier` | `{multiplier: 2}` | `""` |
| `crystal` | 水晶牌 | 0 | `crystal` | `{}` | `""`（special，不进牌库） |
| `fatigue` | 疲劳 | 0 | `fatigue` | `{}` | `""`（special，不进牌库） |

> 规律：`CardDef` 只回答「这张牌是什么」；**运行时状态（手牌 / 牌库 / 弃牌 / 疲劳）一律不进 `.tres`**，住 `CardSystem`。

### 1.3 `Skill` / `SkillDef` 🧭（设计储备，未实现）

| 项 | 内容 |
| --- | --- |
| `SkillDef` | 不可变定义：`id` / 参数 / 演出键（运行时状态绝不进 `.tres`） |
| `Skill`（第一切片简化契约） | `hooks()` / `bind(ctx)` / `unbind(ctx)` / `on_hook(hook, event, ctx) -> Array[GameEvent]` / `snapshot()` / `restore(data)` |
| `Skill`（完整草图） | 另有 `activate(event, ctx) -> Activation` / `settle(act, ctx) -> Array[GameEvent]` / `cancel(act, ctx)` |
| `SkillContext` | 宿主 id / owner / 棋盘查询 / 注入 RNG / `emit(event)`（**必须走 `GameFlow.emit_event`**）；不交 `Node` 出去 |
| `SkillInstance` | 持运行时状态（计数器 / 待发标记 / 层数）；`origin = innate / card / summon` |
| 排序 | `priority → host.card_index → mount_seq`（不依赖字典 / 节点树 / 回调顺序） |

## 2. 注册：放哪儿、谁来找

| 注册对象 | 文件 / 位置 | 登记形式 | 谁、何时读 | 怎么改 |
| --- | --- | --- | --- | --- |
| 卡牌定义 | `data/cards/*.tres` | `CardDef` 资源 | 卡池引用 | 新增/改 `.tres` |
| 卡池 | `data/card_pool.tres` | `CardPool.cards`（id → CardDef） | `CardSystem.setup()` `load()` | 把新卡加进 `cards` |
| 牌库 | `data/decks/debug_deck.tres` | `DeckDef.card_ids`（16 个 id） | `CardSystem.reset_match` 逐 id `get_by_id` | 改 id 列表 |
| 效果 handler | `scripts/effects/effect_registry.gd` `setup()` | `effect_id → handler`（8 个） | `GameFlow._resolve_card_effect` | 写 handler 类 + 这里登记 |
| 事件类型 | `scripts/effects/event_registry.gd` `CATALOG`（const） | type → 类别 / `scope` / payload 字段类型；`CUE_REQUIRED` | 每次 `emit_event` → `validate(e)` | 改 `CATALOG` + 发事件处 `make()` |
| 属性 | `scripts/effects/property_registry.gd` `PROPERTIES`（const） | 属性名 / 宿主 / 可否修正 / ops | `EffectResolver._resolve_stat_modifier` | 改 `PROPERTIES` |
| 演出配方 | `scripts/effects/presenter.gd` `_cue()` | cue 键 → Vfx / 相机 | `Presenter.present(e)` | 加一条 match 分支 |
| 🧭 技能挂载 | `SkillRuntime.mount(host, skill)` | 按 hook 索引的实例表 | 启动（`BattleSetup`，origin=innate）/ 出牌（origin=card） | 未实现 |

**closed set 的意思**：事件类型、属性、`effect_id` 都必须先登记；`emit_event` 遇到未登记的事件 = 失败 + 记 `BattleLog.errors`（探针会红）。运行中不动态新增。

## 3. 调用：一个东西走一遍的固定路线

### 3.1 一张卡（以 `strike` 为例）✅

| # | 在哪 | 发生什么 | 产出 |
| --- | --- | --- | --- |
| 1 | `HandView.card_pressed` → `GameFlow._on_hand_card_pressed(index)` | 按下手牌；`can_play_card(index)` 过门槛 | — |
| 2a | 指向型：`_begin_card_targeting` → `TurnController.begin_card_target` | 进入 `CARD_TARGET`：手牌黄光 / 悬停预览静默 / 虚线指示线；悬停合法目标亮黄；左键点目标确认 | `target`（棋子节点） |
| 2b | 非指向型：`_begin_card_placing` → `TurnController.begin_card_placing` | 进入 `CARD_PLACE`：幽灵卡跟鼠标；棋盘内松手 / 再次点击确认 | 无 `target` |
| 3 | `GameFlow.play_card(hand_index, target)` | 再验门槛 → 归一 target → `remove_from_hand` → `spend_mana` → `clear_selection` | 发 `card_discarded`、`mana_changed`、`card_played` |
| 4 | `_resolve_card_effect(card, targets, played)` | 组 `ctx` → `EffectRegistry.get_handler(effect_id)` → `handler.produce(ctx)` | `[intent 事件]`（例：`damage_intent{amount:10,…}`） |
| 5 | `GameFlow.emit_event(intent)` | validate → `BattleLog.events` → `Presenter.present` → 是 intent → `EffectResolver.resolve` | — |
| 6 | `EffectResolver.resolve(intent)` | **唯一改状态**的地方：扣血 / 登记修正 / 改倍率 → 发 result | `damage_applied` →（若 lethal）`hp_zero_reached` /（若已 0 血）`pending_routed`；这些 result 再回 ⑤ 的 `emit_event` |
| 7 | `Presenter.present(result)` | 只读：`hp_zero_reached` / `pending_routed` → 播爆炸；`cue` → 刀光 / 抖动 | `Vfx` / `ShakeCamera` 调用 |
| 8 | 回到 `play_card` | 返回值写 `_last_intent_result`；`play_card` 返回 `true` | 调用方读 `dealt` 等 |

### 3.2 四类事件（一句话版）✅

| 类别 | 一句话 | 谁发 | 谁接 |
| --- | --- | --- | --- |
| fact | 已经发生的事实（`card_played` / `turn_started`…） | 阶段机 / `GameFlow` | 日志、探针、将来的监听器 |
| intent | 请求结算（`damage_intent` / `heal_intent` / `stat_modifier_intent` / `zoc_multiplier_intent` / `draw_intent`） | handler / 伤害入口 | `EffectResolver`（`draw_intent` 例外走抽牌包装） |
| result | 结算结果（`damage_applied` / `stat_changed` / `card_drawn`…） | `EffectResolver` / 包装层 | 日志、`Presenter`、探针 |
| cue | 纯表现（`slash` / `explosion` / `shake`） | `GameFlow._emit_cue` | `Presenter` |

### 3.3 一个 intent 如何落地（`EffectResolver.resolve`）✅

| intent | 改什么 | 发什么 result |
| --- | --- | --- |
| `damage_intent`（目标 `hp > 0`） | `hp -= min(amount, hp)`；`lethal = hp <= 0` | `damage_applied{amount, dealt, absorbed, lethal, routed_to_pending:false, source_kind, at}`；lethal 再 `hp_zero_reached{at}` |
| `damage_intent`（目标已 0 血） | 进**该棋子所属归属方**待结算池 | `damage_applied{routed_to_pending:true}` → `pending_routed{owner, amount, at}` |
| `heal_intent` | `hp = min(max_hp, hp + amount)` | 只有真回复才发 `hp_healed{amount, requested, at}` |
| `stat_modifier_intent` | 登记 `StatModifier` → 重算 `base + Σ add` → 写回 | `stat_changed{stat, old, value, base, delta, op, modifier_id}` |
| `zoc_multiplier_intent` | `_zoc_mult[owner] *= multiplier` | `zoc_multiplier_changed{owner, pending}` |
| `draw_intent` | （不走 Resolver）`_handle_draw_intent` → `_draw_cards_with_fx` | 逐张 `card_drawn{owner, card_id, outcome}`（burn 再补 `card_discarded{reason:burn}`） |

## 4. 联合调用：多个东西一起跑的五种形态

| 形态 | 例子 | 怎么串起来的 | 结果 |
| --- | --- | --- | --- |
| **A. 一个效果 → 多条 intent** | `volley` 齐射 | `DamageAllEnemies.produce` 对 `enemy_ids` **每个一条** `damage_intent`（`cause` 都指同一个 `card_played`） | 每个目标独立走 `damage_applied` → 各自 0 血 / 进池 |
| **B. 多次使用 → 叠加** | `command` ×2 张 | 每次 `zoc_multiplier_intent` 都 `_zoc_mult[owner] *= 2`：×2 → ×4 | 己方**下一次** ZOC 结算 `consume_zoc_multiplier` 取走并清回 1（只用一次、跨回合保留、无 ZOC 不消耗） |
| **C. 同类修正 → 相加** | 同一棋子 `inspire` ×2 | 每条 `stat_modifier_intent` 登记一条 `StatModifier`（`mod:0`, `mod:1`）；值 = `base + 5 + 5`（重算，不是连加） | 回合末 `expire(&"turn_end", owner)` 按登记顺序逐条 `stat_reverted` |
| **D. 跨来源合流（卡牌 → 别的系统）** | 号令 × ZOC 结算 | 卡牌只改 `_zoc_mult`；`_strike_zoc` 里 `consume_zoc_multiplier(zoc_owner)` → `amount = _zoc_damage * mult` → 走同一个 `damage_intent{source_kind:zoc, multiplier}` | 卡牌效果在 ZOC 结算那一刻兑现；ZOC 仍走同一套 0 血规则 |
| **E. 一条 intent → 多条 result（因果链）** | `strike` 把目标打到 0 血 | `damage_intent` → `damage_applied` → `hp_zero_reached`（`cause` 逐级指回上一条）→ 目标再挨打 → `pending_routed` | 表现按 result 播（爆炸只在 0 血 / 进池时）；探针按因果链断言 |

**另外三条「联合」的公共约定：**

| 约定 | 内容 |
| --- | --- |
| 同出口 | 碰撞 / ZOC / 卡牌伤害都构同一个 `damage_intent`（`source_kind` = `collision` / `zoc` / `card` / `generic` 区分）→ 同一份 Resolver → 同一份 0 血 / 进池规则 |
| 一事件多消费者 | 每个事件按发射顺序同步走：`BattleLog`（流水）→ `Presenter`（表现）→ 探针（事后断言）；三方都只读、互不干扰 |
| 顺序 | 同步派发、按发射顺序；因果链靠 `cause` 记；**没有事件队列 / 全序键**（设计储备） |

### 4.1 🧭 联合调用的设计储备（35-skill，未实现）

| 议题 | 预定做法 |
| --- | --- |
| Skill 之间 | **不互相调用**；需要链式就「返回事件」回同一出口 → 天然无环、可回放 |
| 多 Skill 同时对同一事件生效 | 按 `priority → host.card_index → mount_seq` 排序（确定性） |
| Skill 怎么改伤害（#3 受击只掉 1 / #5 能量护盾） | 订阅 `damage_intent`（已带 `source_kind` / `source_owner` / `cause`）→ `activate` 登记修正 → `settle` 返回事件 → `EffectResolver` 落地 |
| 卡牌 → 技能（「卡牌授予技能」） | 出牌时 `SkillRuntime.mount(host, skill)`，`origin = card`；角色固有为 `origin = innate`（开局 `BattleSetup` 挂） |
| Watcher（属性条件 → 事件） | 监听属性条件，触发时只返回事件；尚未做 |
| 全局技能 | `GlobalSkill` / `BoardSkill` 特殊类（独立棋盘算法），设计储备 |
| ⚠️ 现状缺口 | `emit_event` 里 intent 是**直接**交 `EffectResolver.resolve()` 的，中间还没有「先问 Skill 要不要改」的钩子 —— 35-skill 第一切片要加的缝 |

## 5. 速查：想干一件事改哪儿

| 想做的事 | 改哪儿 | `game_flow` 要改吗 |
| --- | --- | --- |
| 加一张复用已有 `effect_id` 的卡 | 写 `data/cards/<id>.tres` + 加进 `debug_deck.tres` | 不改 |
| 改一张牌的数值（伤害 / 加攻 / 抽牌数） | 只改 `.tres` 的 `effect_params` | 不改 |
| 改一张牌的目标规则 | 只改 `.tres` 的 `target_rule` | 不改 |
| 加一种新效果（复用现有 intent） | `card_effect_handlers.gd` 写 handler + `effect_registry.gd` 登记 | 不改 |
| 加一种新 intent / result | `event_registry.gd` 的 `CATALOG` + 落地加 `effect_resolver.gd` 分支 / 表现加 `presenter.gd` | 只在发事件处接线 |
| 加一个演出键 | 发 `cue` 的 payload（登记 `CUE_REQUIRED`）+ `presenter.gd` 的 `_cue` | 发 cue 处 |
| 加一个可被修正的属性 | `property_registry.gd` 的 `PROPERTIES` | 不改 |
| 加一个技能（将来） | `Skill` 子类 + `SkillRuntime.mount` | 接缝见 35-skill/DESIGN §11.3 |
