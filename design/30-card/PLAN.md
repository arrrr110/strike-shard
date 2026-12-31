# 卡牌系统 开发计划

> 模块：`30-card` ｜ 状态：**C3 机制已实装（2026-12-24）：效果/事件地基 + 7 张卡效果 + 指向型目标选择 + 非指向型「置入棋盘」摆放；C3 收口项「卡牌效果动效契约」第一批已实装（2026-12-31：strike/mend 一次性 + inspire 附着型），其余卡待配** ｜ 创建/最近修订：2026-12-31
> 需求见 [PRD.md](PRD.md) ｜ 工程约定见 [游戏工程架构设计](../游戏工程架构设计.md)（设计储备）
> 技能语义见 [35-skill](../35-skill/PRD.md)（本期不接）
>
> **本期目标**：把卡牌从「文档里的分类」做成一条能玩的最小闭环——
> 手牌、费用、抽牌、出牌、三类效果（指向 / 非指向 / 特殊）都能在 `PLAYER_TURN` 里跑通。
>
> **本期明确不做**：角色专属卡按角色 id 绑定、卡组 / 牌库构筑、构筑页面、响应式出牌、
> 卡牌授予技能（35-skill）、完整表现时间线（队列/标记）、卡牌美术终稿。
>
> 一切数值（费用曲线、抽牌数、伤害量……）都是**占位值**，经导出项 / 数据文件可调。

## 0. 四个切片（按用户 2026-12-21 规划）

| 切片 | 内容 | 验收要点 |
| --- | --- | --- |
| **C1 页面布局** | 重新设计页面布局，把各功能区收进命名容器；视口规格一起定 | 旧操作不变、探针全过；容器就位、路径迁移不静默失败 |
| **C2 卡牌 + 费用 + 临时卡** | 卡牌数据模型、费用 / 手牌 / 牌库 / 抽弃状态机、临时公共卡数据、手牌与费用 UI | 能抽牌、付费、出牌、进弃牌；reset 复位；`card_probe` |
| **C3 卡牌机制 + 架构落地** | 落 [游戏工程架构设计](../游戏工程架构设计.md) 的 S1/S2 最小集；指向型 / 非指向型 / 特殊效果；目标选择交互 | 三类卡都真的改变局面；事件注册可断言；探针 |
| **C4 丝滑体验** | 手牌动效、指向指示、出牌演出、失败反馈；参数导出给编辑器调 | 用户实机确认手感；探针只保证行为不回归 |

每片完成后跑 `bash tools/verify.sh`，用户再在编辑器里实机验。

---

## C1：页面布局与功能区容器

**状态：容器骨架已搭（2026-12-21），待用户在编辑器里看布局 / 调美术。**

**视口**：用户已定为 **1280×720**（`project.godot` 已改）。棋盘世界矩形暂保持
161..621 × 61..401（460×340）、相机在 (360,240)、`ShakeCamera` 现算 zoom = 1.0588
→ 棋盘在屏幕约中央 (429..916 × 170..530)，四壁距可视边充足（旧 `max_pull_radius` 裁切冲突随之解除）。
若想把棋盘铺得更满：调相机 zoom 或改棋盘世界尺寸（会改走位距离 / ZOC 相对大小，要重试手感）。

### 用户确认的界面基准（2026-12-21）

| 项 | 结论 |
| --- | --- |
| 功能分区 | 上下镜像的敌我 HUD（头像 / 主动技 / 手牌 / 费用水晶）+ 中央棋盘 + 左侧卡牌使用记录 + 右侧牌库 / 发射 |
| 头像 | 右下方放归属方血量数值（**占位初定 30**，数值体系统一后再定）；可点击发表情【未实现】；待结算伤害沿用既有需求 |
| 主动技 | 每方常驻的「卡牌式技能」槽（未来可点击）：有单体 / 群体、**消耗费用**、是差异性来源、**性价比低于卡牌技能**。规则细则待设计【未实现】 |
| 发射按钮 | 「发射」即回合结束——碰撞 / ZOC / 结算都在点击之后发生；文案用户偏好「发射」（空过时仍显示「结束回合」） |
| 敌方手牌 | 仅露牌背、**不显示张数**；敌方手牌区压缩，空间留给本方手牌区 |
| 详情悬停 | 卡牌详情 / 角色详情统一显示在窗口**右上**（`UI/DetailPanel`）【C2/C3 接，节点已占位】 |
| 设置 | 左上角齿轮按钮 → 弹窗：A 投降（头像爆炸、本局判负）；B 设置（其它基础配置，后期规划） |
| 牌库 | 带剩余张数；牌库空后每次抽牌触发**疲劳伤害**（1、2、3、4……递增）作用于头像（归属方血量） |

### 功能区容器（已建，`sences/main.tscn`）

```
UI (CanvasLayer)
├── EnemyHud (Control)          顶部 0..104
│   ├── Avatar/Hp              敌方头像占位 + 血量数值占位（"30"）
│   ├── ActiveSkill (Button)   主动技槽（disabled 占位）
│   ├── EnemyHand              敌方手牌（牌背，压缩）
│   └── EnemyMana              敌方费用水晶
├── PlayerHud (Control)         底部 560..720
│   ├── Avatar/Hp              我方头像占位 + 血量数值占位（"30"）
│   ├── ActiveSkill (Button)   主动技槽（disabled 占位）
│   ├── Hand                   我方手牌区（C2 填卡）
│   └── PlayerMana             我方费用水晶
├── LogPanel (Control)          左侧：卡牌使用记录（占位）
├── RightPanel (Control)        右侧：EnemyDeck / EndTurnButton / PlayerDeck（各带占位与 Count 占位）
├── SettingsButton (Button)     左上角：设置（齿轮美术后补）
├── DetailPanel (Control)       右上：卡牌/角色详情悬停（visible=false 占位）
├── Targeting (Control)         C3：目标选择指示（空）
├── SettingsPopup (Control)     初始隐藏：OptionsButton（disabled 占位）/ SurrenderButton
└── Overlay (Control)           LifeCycle / OwnerHp（暂时隐藏，C2 拆到头像）/ ResetButton（调试）/ 调试坐标标签（隐藏）
```

- 迁入的旧节点：`LifeCycle`、`EndTurnButton`、`ResetButton`、`OwnerHp`、两个调试坐标 Label；
  脚本里的 `../UI/...` 路径已同步，`mechanism_probe` 断言容器路径存在（防 `get_node_or_null` 静默失败）。
- 容器统一 `mouse_filter = IGNORE`（点击穿透到棋盘），按钮保持接收鼠标。
- C1 顺带接上：齿轮开合弹窗；`GameFlow.surrender(owner_id)`（判负：`match_over` + `winner = 对方`）；
  弹窗打开时 `can_operate_pieces()` 为假（避免穿透点到棋盘）。**头像爆炸的视觉未做**（C4 表现）；
  `OptionsButton`（设置）置灰占位。
- 占位 Label（各区名字、"30"、Count "0"）只是给编辑器看位置的临时物，C2/C4 用正式内容替换。

### 任务

- [x] 视口 1280×720（用户 2026-12-21 已改 `project.godot`）。
- [x] `sences/main.tscn` 容器骨架 + 旧 UI 节点迁入 + `game_flow.gd` / `tile_map_layer.gd` 路径同步。
- [x] 探针断言容器路径存在（`mechanism_probe`）；`combat_rules_probe` 补投降判负断言。
- [x] 设置按钮 → 弹窗开合、投降判负的最小逻辑。
- [ ] 用户在编辑器里看布局 / 调美术；决定棋盘是否放大。
- [ ] 头像美术、表情点击、主动技启用、详情面板内容、设置页 → 后续切片。

### 布局基准：固定 1280×720 设计画布，整体居中（2026-12-21 用户修订）

- **不做弹性布局**（那是前端 flex 的诉求）。整个 UI 按 1280×720 固定坐标摆放，不需要锚点 / 弹性容器 / Stage。
- `project.godot` 设 `window/stretch/aspect="keep"`（mode 仍 `canvas_items`）：任意窗口尺寸下，
  1280×720 逻辑画布等比缩放并**整块居中**——宽屏左右留边、高屏上下留边（黑边），
  所有元素随之居中，永不拉伸变形。
- 世界（棋盘 / 相机）不变：相机 (360,240)、zoom 1.0588，棋盘落在 1280×720 画布中央附近。
- 容器树保持 C1 已建的这一套（固定偏移、`mouse_filter = IGNORE`）：
  ```
  UI (CanvasLayer，固定 1280×720 设计坐标)
  ├── EnemyHud     顶 0..104：Avatar(头像+Hp)、ActiveSkill、EnemyHand(压缩牌背)、EnemyMana
  ├── PlayerHud    底 560..720：Avatar(头像+Hp)、ActiveSkill、Hand(手牌区)、PlayerMana
  ├── LogPanel     左 12..180 × 120..540：卡牌使用记录
  ├── RightPanel   右 1100..1276 × 104..560：EnemyDeck / EndTurnButton / PlayerDeck
  ├── SettingsButton  左上
  ├── DetailPanel     右上（hidden，悬停时盖在其上显示）
  ├── SettingsPopup   居中（hidden）
  ├── Targeting / Overlay  全屏（目标指示 / 提示 / LifeCycle / ResetButton）
  ```
- `DetailPanel` 是**浮层**（右上悬停时显示，盖住 EnemyMana 左上角也无妨）；其余区域各占固定位置、互不重叠。

### 待用户搭建：节点 + 美术素材清单（固定位置，无需锚点）

| 区域 | 节点（建在对应容器下） | 美术素材（归位 `data/assets/ui/` 并在 data/README 登记） |
| --- | --- | --- |
| 头像（敌/我各一） | `Avatar`（Control/Button）内含头像图（TextureRect）、头像框、`Hp` Label、待结算角标（留）、表情气泡（留 hidden） | 头像框（菱形/圆框）+ 头像底图（敌我各一）、表情图（后期） |
| 主动技（×2） | `ActiveSkill` Button 内含图标 TextureRect、费用角标 Label、禁用/悬停态 | 技能图标（占位 1 张）、圆形边框、禁用遮罩 |
| 费用水晶（×2） | `PlayerMana` / `EnemyMana` 内水晶槽（10 个 TextureRect 或数字 Label） | 水晶满/空图标、数字字体 |
| 我方手牌 | `Hand` 内 `card_widget.tscn`（C2 建）：卡框/卡图/费用角标/名称/描述 | 卡框（9-slice）、卡背、费用图标、卡图占位、中文 UI 字体 |
| 敌方手牌 | `EnemyHand` 内若干牌背 TextureRect（叠放、不显数量） | 小卡背 |
| 牌库（×2） | `EnemyDeck` / `PlayerDeck`：牌背面图/图标 + `Count` Label + 名称 | 牌库背图/图标 |
| 发射按钮 | `EndTurnButton`（已有 Button） | 按钮底图 9-slice（常态/悬停/按下/禁用）可选 |
| 日志面板 | `LogPanel`：面板背景 + `Entries`（VBox/ScrollContainer） | 面板底图（半透明 9-slice） |
| 设置按钮 | `SettingsButton`（已有 Button） | 齿轮 icon（常态/悬停） |
| 设置弹窗 | `SettingsPopup`：背景板、标题、`OptionsButton`、`SurrenderButton`、关闭 | 弹窗底板 9-slice、按钮底图 |
| 详情面板（右上） | `DetailPanel`：面板底 + 大图区/标题/描述（C2/C3 动态填） | 面板底图 9-slice、卡牌大图框 |
| 阶段指示 | `LifeCycle`（已有 Label） | 可选徽标/字体色 |
| 提示 / 目标 | `Targeting` / `Overlay`：箭头、高亮、toast 底图 | 箭头/光圈/提示底图（C3/C4） |

> 非交互容器保持 `mouse_filter = IGNORE`；已有节点被脚本按路径引用（`Overlay/LifeCycle`、`RightPanel/EndTurnButton`、
> `Overlay/ResetButton`、`Overlay/OwnerHp`、`SettingsButton`、`SettingsPopup/SurrenderButton`）——
> 改父级/改名后要同步 `game_flow.gd` / `tile_map_layer.gd` / `mechanism_probe.gd` 的路径。
>
> **2026-12-21 用户占位美术落地后确认的 C2 契约**：头像血量 = `{Enemy,Player}Hud/Avatar/hp/value`（Label，
> 2026-12-22 已实装显示真实 `owner_hp`）；费用水晶 = `{Enemy,Player}Mana/filled1..10` 与 `empty1..10`
> （C2 控制显隐：`filledN.visible = N <= mana`、`emptyN.visible = mana < N <= mana_max`；命名不要改）；
> 手牌区 = `PlayerHud/Hand`；敌方手牌 = `EnemyHud/EnemyHand`；UI 占位贴图已归位 `data/assets/ui/`（12 张）。
> 重置按钮已移入 `SettingsPopup/ResetButton`（2026-12-22）。

---

## C2：卡牌 / 费用机制 + 临时卡牌数据

### 数据契约（临时，不带构筑绑定）

| 文件 / 类 | 内容 | 状态 |
| --- | --- | --- |
| `scripts/card/card_def.gd` (`CardDef`, Resource) | `id` / `display_name` / `description` / `cost` / `kind`（公共卡）/ `target_rule`（C3 用）/ `effect_id` + `effect_params` / `presentation_key` / `art` | 新建 |
| `scripts/card/card_pool.gd` (`CardPool`) | id → `CardDef` 映射表（照 `CharacterPool`） | 新建 |
| `scripts/card/deck_def.gd` (`DeckDef`) | 临时牌库：`card_ids: Array[StringName]`（可重复）；**不绑角色、不进构筑** | 新建 |
| `data/cards/*.tres` | 临时公共卡（6–8 张，见下表） | 新建 |
| `data/card_pool.tres` | 卡池 | 新建 |
| `data/decks/debug_deck.tres` | 调试牌库（双方各抽各的，同一份表） | 新建 |

`CardDef` 只放**不可变内容**；手牌/牌库/费用这些运行时状态住在状态机里，**绝不进 `.tres`**
（Resource 默认跨实例共享，踩过的坑同 `SkillDef`）。

### 临时卡牌草案（占位，数值随便调；三类效果覆盖全）

| id | 名称 | 费 | 类型 | 效果（占位） |
| --- | --- | --- | --- | --- |
| `strike` | 斩击 | 1 | 指向 · 敌方棋子 | 造成 10 伤害 |
| `spark` | 火花 | 0 | 指向 · 敌方棋子 | 造成 3 伤害（0 费卡存在 → 回合只能手动结束，已接受） |
| `inspire` | 激励 | 1 | 指向 · 我方棋子 | `atk +5`，直到本回合结束（StatModifier） |
| `mend` | 治疗 | 1 | 指向 · 我方棋子 | 回复 15 血（不超 `max_hp`） |
| `volley` | 齐射 | 3 | 非指向 | 敌方全体造成 5 伤害 |
| `insight` | 洞察 | 1 | 非指向 | 抽 2 张牌 |
| `command` | 号令 | 2 | 特殊 | 下一次 ZOC 结算伤害 ×2，结算后消耗 |

### 费用 / 手牌 / 抽牌（占位规则，全部待拍板）

| 项 | 建议占位 | 备注 |
| --- | --- | --- |
| 费用 | **初值 0、每方自己的回合开始 +1 并刷新**（第 1 回合各 1、第 2 回合各 2……） | 用户 2026-12-22 定；上限待定（10 个水晶槽，暂按导出参数 cap=10） |
| 起手 | 3 张 | 开局（`MATCH_START` / 首次回合开始）抽 |
| 每回合抽牌 | 自己回合开始抽 1 | 与费用刷新同一拍 |
| 手牌上限 | 8 张 | 超出：新抽的牌直接进弃牌堆（占位） |
| 牌库 | 16 张（临时牌库），UI 显示剩余张数 | 抽空后每次抽牌触发**疲劳伤害：1、2、3、4……递增**，作用于头像（归属方血量）【2026-12-21 用户定】；无洗回 |
| 弃牌堆 | 打出的牌进弃牌堆 | 只计数，本期不回收 |
| 随机源 | 注入种子的 `RandomNumberGenerator` | 照 `enemy_bot.gd` 的 `rng_seed` 模式；洗牌/抽牌只走它 |

### 状态机与接缝

- **`scripts/card/card_system.gd`（或 `card_state.gd`）**：每方 `deck / hand / discard / mana /
  mana_max`，接口 `draw()` / `can_play()` / `pay_and_discard()` / `reset()`；
  由 `GameFlow` 持有（**不建 autoload**，照 `SkillRuntime` 的约定）。
- **回合开始钩子**：现有 5 阶段里敌方没有独立 `TURN_START`。
  抽牌 / 费用刷新挂在「某一方自己的回合开始」：进入 `PLAYER_TURN`（owner=0）与
  进入 `ENEMY_TURN`（owner=1）时各触发一次 `turn_started(owner)`。
  这一步先把钩子落到 `game_flow.gd`；正式事件化在 C3 统一收口。
- **`GameFlow.play_card(hand_index, target = null) -> bool`**：替换空占位。
  只在当前行动方回合、未 `is_presenting()` 时允许；校验费用 → 扣费 → 移出手牌 → 进弃牌 →
  交给效果（C2 先留 `_resolve_card_effect` 空壳，C3 填）。
- **重置**：`reset_match()` 要复位双方牌库 / 手牌 / 弃牌 / 费用 / 抽牌种子游标。
- **`scripts/card/card_widget.gd` + `sences/card_widget.tscn`**：卡面显示（费用、名字、描述、卡图占位）；
  放在 `UI/PlayerHud/Hand` 里，按手牌状态重建/复用。C2 只做「看得见、能点亮/置灰」，
  选中、悬停放大、动效留给 C3/C4。

### 任务

- [x] **费用（水晶）增长先行实装（2026-12-22）**：`scripts/mana_hud.gd`（`ManaHud`，挂 `EnemyMana`/`PlayerMana`）
      + `game_flow` 的 `mana`/`mana_max`、`_start_turn_mana`（自己回合开始 +1 并刷新，MOTION 回访不重复）、
      `spend_mana`（已消耗→黑色半透明蒙版）、上限 `mana_cap=10`、`reset_match` 归零；`mana_probe.gd` 进默认回归。
- [x] **主动技先行实装（2026-12-22）**：`active_skill_cost = 2`；`GameFlow.can_use_active_skill / use_active_skill`
      （当前无效果、只扣费）；我方 `ActiveSkill` 按钮可点 + hover 蓝光（最新 N 颗可用水晶，`ManaHud.set_highlight_count`
      ~~复用 `aura.gdshader`~~ **2026-12-23 修订**：标准型菱形 `ShapeGlow` 蓝光 + 主动技按钮圆形绿光，见 [glow.md](../50-presentation/glow.md)）；
      敌方按钮置灰，`EnemyBot.should_use_active_skill()` 占位决策（费用够则敌方回合发动一次）；
      `mana_probe` 覆盖。
- [x] `CardDef` / `CardPool` / `DeckDef` + 7 张临时卡 `data/cards/*.tres` + `data/card_pool.tres` + `data/decks/debug_deck.tres`（2026-12-22）
- [x] `CardSystem`（`scripts/card/card_system.gd`）：牌库/手牌/弃牌/疲劳、种子洗牌（Fisher-Yates + 注入 RNG）、
      起手 3 / 每回合抽 1 / 手牌上限 8 / 牌库空 → 疲劳 1,2,3…（发 `fatigue_damage` → GameFlow 扣 owner_hp）
- [x] `GameFlow.play_card(hand_index)`：行动窗口/费用校验 → 移出手牌进弃牌 → `spend_mana` → `_resolve_card_effect` 空壳；
      `_on_card_fatigue_damage` 落归属方血量并查胜负；`reset_match` 复位牌库/手牌/弃牌/疲劳
- [x] 手牌 UI：`scripts/card/hand_view.gd`（挂 `PlayerHud/Hand` 与 `EnemyHud/EnemyHand`，敌方 `show_backs=true`
      只画牌背）+ `scripts/card/card_widget.gd` + `sences/card_widget.tscn`（占位卡面：卡图 + 费用/名称/描述 Label）；
      牌库剩余数字写入 `RightPanel/{Player,Enemy}Deck/Count`；手牌 hover 复用蓝光高亮（`GameFlow._refresh_mana_highlight`）
- [x] `tools/probe/card_probe.gd` 进默认回归（数据/起手/确定性/回合抽牌/悬停蓝光/出牌扣费/门槛/上限/疲劳/reset）
- [x] **标准型辉光接入（2026-12-23）**：`scripts/shape_glow.gd` + `shaders/shape_glow.gdshader` + `scripts/glow_palette.gd`；
      卡牌圆角矩形（绿 = 可打出 / 黄 = 拖拽中）、我方主动技圆形（绿 = 可发动）、水晶菱形（蓝 = 悬停费用联动）；
      探针 `mana_probe` / `card_probe` 覆盖；见 [glow.md](../50-presentation/glow.md)
- [ ] **C3 接**：`_resolve_card_effect` 效果注册表 + 指向型目标选择（`CardDef.target_rule` / `effect_id` 已备好）
- [ ] `CardSystem` 状态机（牌库、手牌、弃牌、费用、抽牌、洗牌用种子 RNG）。
- [ ] 回合开始钩子（owner 参数化）：费用增长刷新 + 抽 1。
- [ ] `GameFlow.play_card()` 壳：合法性、扣费、移牌、占位效果出口、`reset_match` 复位。
- [ ] `UI/PlayerHud` 接上：手牌渲染（卡面 + 费用，填 `Hand`）、费用水晶（`PlayerMana` / `EnemyMana`）、
      牌库剩余数字（`RightPanel/{PlayerDeck,EnemyDeck}/Count`）与弃牌数；敌方手牌只露牌背；
      头像血量（`Avatar/Hp`）接 `owner_hp` 并拆掉旧的隐藏 `OwnerHp`；可打出/不可打出样式。
- [ ] `tools/probe/card_probe.gd` 进默认回归：抽牌确定性（同种子同手牌）、费用增长/扣减、出牌合法性、reset。
- [ ] 用户在编辑器里看：手牌摆得下、文字看得清、点击/按钮不跟棋盘抢焦点（`TurnController` 只拦 `BaseButton` 的坑）。

**注**：C2 的「出牌」先由 UI 选中牌 → 点「打出」或直接点击（非指向）触发；指向型的目标选择在 C3 做。

---

## C3：卡牌机制 + 工程架构落地

**目标**：落 [游戏工程架构设计](../游戏工程架构设计.md) 的 **S1 + S2 最小集**，
并把三类卡（指向 / 非指向 / 特殊）的效果做成「数据 + 注册的效果契约」，核心不出卡名分支。

### 架构落地（只取卡牌需要的部分）

| 落点 | 本期做 | 备注 |
| --- | --- | --- |
| `GameEvent`（纯数据 `{type, source, targets, payload, cause}`） | 做 | 表现要用的落点/方向快照进 payload |
| `EventRegistry` + 单出口 `emit_event(e)` | 做 | debug / 探针断言未注册事件即失败；事件全集见下 |
| `BattleLog`（事件流水，探针断言用） | 做 | 轻量数组即可 |
| `Presenter` + 演出表 | 做 | **收编现有刀光 / 爆炸 / 抖动直连**；卡牌演出键查表 → `Vfx` / 飘字 / 音效；`Vfx` 留作原语执行器 |
| `EffectResolver` | 做 | 唯一改状态出口：伤害走现有 0 血→待结算池规则；治疗、`StatModifier`、ZOC 倍率修正 |
| `PropertyRegistry` / `StatModifier` | 最小集 | `atk` / `hp` 的带生命期修正（`inspire` 本回合结束还原）；`turn_started/ended` 到期 |
| `Watcher` / `Skill` 契约 | **本期不做** | 监听器/技能是 35-skill 第一切片；卡牌本期只做「打出即结算」的效果 |
| 事件队列 / 全序键 / 时间线 / 标记 | **本期不做** | 同步派发、卡牌演出直连 Presenter；场地卡/时间线时再上 |

### 事件清单（一期，必须全部注册）

| 类别 | 事件 | 关键 payload |
| --- | --- | --- |
| fact | `turn_started {owner}`、`card_played {owner, card_id, targets}` | owner、卡 id、目标 id 列表 |
| intent | `damage_intent`（卡牌伤害也走） | source、target、amount |
| result | `damage_applied`、`hp_zero_reached`、`pending_routed`、`stat_changed`、`stat_reverted`、`card_drawn`、`card_discarded`、`mana_changed` | `damage_applied` 带 `amount / lethal / routed_to_pending` 与落点快照 |
| cue | 结果事件上的 `presentation_key`（或独立 cue） | 只读、缺资产不影响结算 |

现有 `damage` 路径（碰撞 / ZOC）的事件化在 C3 一起收口，旧行为不变（`vfx_probe`、`combat_rules_probe` 必须继续全过）。

### 三类卡牌机制

| 类型 | 规则 | 交互流程 |
| --- | --- | --- |
| **指向型** | `CardDef.target_rule` 指定合法目标集合（如 `enemy_piece` / `ally_piece`）；无合法目标则牌不可打出 | 点手牌 → 进入目标选择（沿用既有三态辉光：合法 / 当前 / 非法提示）→ 左键确认 / 右键或取消键撤回（**撤回不扣费**）→ 确认后扣费并结算 |
| **非指向型** | 无目标，打出即结算 | 点手牌直接结算（或拖出/按钮确认，C4 定手感） |
| **特殊效果** | 改规则参数或挂一次性/持续修正：`command`（下一次 ZOC 伤害 ×2，`_strike_zoc` 读走并清除）、`inspire`（本回合 `atk +5`，回合结束还原） | 同非指向 / 指向；效果走注册的效果契约 |

- **效果契约**：`CardDef.effect_id` → 注册表里的 effect handler（`effect_id → Callable/RefCounted`）；
  handler 只接收事件/上下文并返回「效果事件 / 修正」，**不碰节点、不写 hp**——落地归 `EffectResolver`。
  核心与卡牌效果都不出现 `if card_id == ...`。
- **目标合法性**：0 血角色仍是合法目标（对敌伤害进归属方待结算池）；`mend` 对满血 / 0 血目标的
  是否合法 **待拍板**（占位：仅 `0 < hp < max_hp` 可被治疗）。
- **交互冲突**：`TurnController` 现有 `aim_state`（NONE / ADJUST / READY / ANGLE）加上「卡牌目标选择」
  子态：进入时挂起棋盘选中/蓄力，退出恢复；右键统一取消。注意 `TurnController._input` 现在只拦
  `BaseButton`，卡牌 Control 的鼠标事件不要让棋盘“穿透”。
- **数值**：`volley`（全体 5 伤）走逐目标 `damage_intent` → `damage_applied`，每个目标独立走 0 血/进池；
  `command` 倍率作用在 ZOC 总和上、结算后清除；`insight` 抽牌走 `CardSystem.draw()`。

### 任务

- [x] `GameEvent` + `EventRegistry` + `emit_event` 单出口；`BattleLog`；未注册事件在探针里直接失败。（2026-12-24）
- [x] `EffectResolver`：伤害出口收编；`StatModifier` / `turn_started` / `turn_ended`；`PropertyRegistry` 最小集。（2026-12-24）
- [x] `Presenter` 演出表：收编刀光 / 爆炸 / 抖动直连（cue 事件）；卡牌 `presentation_key` → 演出表查键（当前全为空键）。
- [x] 效果注册表 + 三类卡效果（按上表草案）。（2026-12-24；落点见 [DESIGN.md](DESIGN.md)）
- [x] **指向型目标选择交互**（`TurnController` 子态 + 辉光 + 取消不扣费）——**C3 第二批（2026-12-24）**：
      点手牌指向型卡进入 `CARD_TARGET`（~~合法目标红 / 当前目标黄~~ **2026-12-24（三）修订：按下即进入、仅悬停目标黄光** / 手牌黄光）；左键确认 / 右键·Esc·再点同一张 / 状态失效
      取消不扣费；拖牌落到合法目标 = 出牌；**虚线滑动指示线** `scripts/card/targeting_line.gd`（~~从卡牌上沿~~ **修订：从卡牌中心**指向鼠标，
      悬停合法目标时吸附）；`targeting_probe.gd` 进默认回归。详见 [DESIGN.md](DESIGN.md) §6
- [x] `CardSystem` / `GameFlow.play_card` 接上效果；ZOC 倍率读取与消耗。（2026-12-24）
- [x] 效果探针：新增 `tools/probe/effects_probe.gd`（三类效果、目标合法性、0 血进池、倍率只生效一次、
      事件注册断言、旧探针零改动全过）；`card_probe.gd` 已适配 `play_card(index, target)` 与强制手牌。
      **「取消不扣费」UI 断言**：`tools/probe/targeting_probe.gd`（2026-12-24 已落地，进默认回归）。
- [x] 文档同步：`PRD.md` 决策表、[DESIGN.md](DESIGN.md)（新建）、`design/README.md`、`TODO.md` 对账、
      `游戏工程架构设计.md` 状态、`glossary.md`、`35-skill/DESIGN.md` 落点注记。（2026-12-24）
- [x] **目标选择修订 + 非指向型「置入棋盘」摆放** —— **C3 第三批（2026-12-24）**：按下即进入目标选择 /
      预览卡牌消失 / 仅当前悬停目标黄光 / 指示线从卡牌中心出发；`strike`·`spark`·`mend` → `any_piece`；
      非指向型卡不设虚线：按下拿起幽灵卡（`TurnController.CARD_PLACE` + `UI/PlacingLayer` + 原槽位压暗）→
      棋盘内松手 / 再次点击 = 执行（`play_card`），棋盘外松手 / 点击 / 右键·Esc / 再按同一张 = 弹回原位；
      `targeting_probe.gd` 增 `_run_placing`。详见 [DESIGN.md](DESIGN.md) §6 / §6.1

- [x] **选中期间悬停预览静默（2026-12-24 第四批）**：进入选目标 / 摆放 → `HandView.set_hover_preview_suppressed(true)`
      → 全部手牌（含已选中的）悬停不放大预览，退出选中恢复；`targeting_probe.gd` 断言更新；蓝光规则照旧。
- [ ] **卡牌效果动效契约（C3 收口项，2026-12-30 定性）**：动效是卡牌机制的组件，**动效契约落地后 C3 才算真正完成**
      （此前 2026-12-24 的「C3 完成」改记为「C3 机制完成」）。见 [VFX-CONTRACT.md](../50-presentation/VFX-CONTRACT.md)：
      - [x] **第一批（2026-12-31）**：`VfxRegistry` 配方表（`strike` / `mend` / `inspire`）+ `Presenter` 按 `cause` 链查
        `presentation_key` + `Vfx.play_sheet / attach_sheet / detach`（pvfx 网格素材，`Vfx.card_vfx_scale`）；
        **strike/mend 一次性、inspire 附着型 loop（回合末 `stat_reverted` 消失）**；素材归位
        `data/assets/effects/pvfx/` 并登记 `data/README.md`；`vfx_probe.gd` 扩 `_run_card_vfx()`。
      - [ ] 其余 6 张卡（`spark` / `volley` / `insight` / `command` / `crystal` / `fatigue`）的动效配方与素材（待定）；
        「数字飘字」等新原语未做。

---

## C4：微调卡牌动态效果，丝滑体验

> **需求与拍板见 [ANIM.md](ANIM.md)（2026-12-23，A–D 四段动效 + Q1–Q8 已拍板 + 第一版实现清单）**：选牌期入场/换牌、
> 手牌悬停预览、回合开始抽牌演出；结合参考项目 `Godot4-Fake3D-Card-Game-UI-Demo` 的 fake3d 倾斜、
> 可打断 Tween、扇形曲线、阴影/高光手法（只借表现，不搬其状态机/拖拽）。

只做手感与动效，不加规则。全部时长 / 曲线 / 缩放做成导出参数，最终由用户在编辑器里定。

- 手牌：入场（抽牌）、悬停抬起放大、选中抬起、不可用置灰、费用不足抖动/红闪、多张时收缩间距。
- 出牌：卡牌飞向战场 / 放大淡出、打出瞬间的停顿节奏、弃牌飞向弃牌堆。
- 目标选择：指向指示（箭头 / 连线 / 合法目标呼吸高亮 / 非法反馈）、确认与取消的瞬间反馈。
- 效果演出：卡牌 `presentation_key` 对应的特效 / 飘字 / 屏幕反馈（走 `Presenter` 演出表与 `Vfx` 原语）。
- 性能：手牌控件复用、不在每帧分配容器（遵守性能红线）。
- 验收：用户实机手感确认；`bash tools/verify.sh` 行为不回归（探针不验手感）。

---

## 验证方案

- **自动**：每个切片完成跑 `bash tools/verify.sh`；默认回归新增 `card_probe.gd`
  （与 `mechanism / combat_rules / character / presentation / vfx` 并列）。
- **手工**：用户在编辑器里跑 `main.tscn` 验布局、交互与手感。

## 分工

- **Agent**：GDScript、数据 `.tres`、简单 `.tscn` 容器、探针、`design/` 文档。
- **用户**：页面布局与美术、卡面 / 图标素材（归位 `data/` 并登记）、视口拍板、实机手感验证。

## 待拍板（开工前 / 切片内定）

1. ~~视口规格~~ **已定：1280×720**（2026-12-21）。
2. ~~费用~~ **已定：初值 0、每方自己回合开始 +1 并刷新**（2026-12-22）；上限待定（暂按 10 个水晶槽封顶）。
3. 手牌：起手张数、每回合抽牌数、上限、牌库张数、抽空是否洗回（建议 3 / 1 / 8 / 16 / 不洗回）。
4. 敌方 bot 是否出牌：建议本期先不出（敌方状态对称保留、手牌只露牌背），留后续。
5. ~~治疗规则~~ **已定（2026-12-24 用户）**：`mend` 合法目标 = **任何己方棋子（含 0 血，可把 0 血奶回）**；
   满血目标合法但实际回复 0（牌照常消耗）；回复量夹 `max_hp`。`inspire` 目标同样含 0 血己方棋子。
   - **号令倍率归属（2026-12-24 用户定）**：`command` 只翻倍**打出方自己一方**的下一次 ZOC 结算；
     敌方 ZOC 不消耗、不翻倍；多次打出相乘（×2→×4）；跨回合保留直到结算；无 ZOC 结算不消耗。
6. 卡牌美术来源与占位方式（先纯色卡面占位？）。
7. **主动技**规则：每回合可用次数 / 单体·群体效果 / 与角色或归属方的绑定方式（费用交互已先行实装 2026-12-22，真实效果待设计）。
8. 头像血量占位 **30**（用户初定）——数值体系统一时全局落地（代码/文档里的 99 仍是旧占位）。
9. 投降的「头像爆炸」视觉、头像表情、设置页内容 —— 后续切片。

## 完成标准（本专题 Definition of Done）

- 玩家可以在自己的回合看到手牌与费用、每回合抽牌、支付费用打出
  **指向 / 非指向 / 特殊** 三类各至少一张牌，效果正确落到局面；
- 取消 / 非法目标不扣费；`reset_match` 把牌库、手牌、弃牌、费用、种子全部复位；
- 事件注册可断言、效果不写死在 `game_flow` 的内容分支里；
- 旧探针全过 + `card_probe` 全过；`design/` 文档与代码一致。

## 修订记录

| 日期 | 变更 | 原因 |
| --- | --- | --- |
| 2026-12-21 | 初版：C1 布局 / C2 卡牌+费用+临时卡 / C3 机制+架构 / C4 动效四切片；待拍板清单 | 用户规划；开始实现卡牌系统 |
| 2026-12-24 | **C3 第一批落地**：`scripts/effects/`（GameEvent / EventRegistry / BattleLog / PropertyRegistry / StatModifier / EffectResolver / EffectRegistry / CardEffectHandlers / Presenter）；`emit_event` 单出口；碰撞/ZOC/卡牌伤害全走 `damage_intent`；回合边界事件 + `StatModifier` 到期还原；7 张临时卡效果 + ZOC 倍率（仅己方下一次）；新增 `effects_probe.gd`；`card_probe.gd` 适配目标参数。**指向型目标选择 UI 未做**（下一步）。决策：`mend` 可治 0 血、`command` 仅己方 | 用户 2026-12-24：先落技能/效果机制（架构设计要慎重） |
| 2026-12-24（二） | **C3 第二批落地（C3 完成）**：指向型目标选择 —— `TurnController` 加 `AimState.CARD_TARGET` 子态；点手牌指向型卡进入（合法目标红 / 当前目标黄 / 手牌黄光）；左键确认，右键 / Esc / 再点同一张 / 点别的牌 / `request_end_turn` / 状态失效 → 取消不扣费；拖牌落到合法目标 = 出牌、落空 = 归还；新增 **`TargetingLine` 虚线滑动指示线**（`UI/Targeting`）；新增 `targeting_probe.gd` | 用户实测群体伤害 / ZOC×2 没问题，要求继续；「指向型技能的效果可以采用虚线带滑动效果」 |
| 2026-12-24（三） | **目标选择修订 + 非指向型「置入棋盘」摆放**：按下即进入 / 预览消失 / 仅悬停黄光 / 指示线从卡牌中心；`any_piece`（strike·spark·mend 可指敌我）；非指向型卡按下拿起幽灵卡（`CARD_PLACE` 子态、`UI/PlacingLayer`、原槽位压暗）→ 棋盘内松手或再次点击 = 执行，别处松手 / 点击 / 右键·Esc = 弹回；`targeting_probe.gd` 增 `_run_placing` | 用户实测反馈：指向箭头缺失、伤害 / 治疗可指敌我；「全局卡牌不设虚线指示，而是将卡牌置入棋盘内松手（再次点击或松开鼠标）才视作执行，其他地方松手卡牌弹回卡牌区原位」 |
| 2026-12-24（四） | **选中期间悬停预览静默**：`HandView.set_hover_preview_suppressed` / `CardWidget.hover_preview_suppressed`；进入选目标 / 摆放时全部手牌不进预览卡牌状态（并收掉现有预览），退出选中（取消 / 确认 / 状态失效）恢复；重建手牌时自动补；水晶蓝光照旧；`targeting_probe.gd` 断言更新 | 用户：「当玩家选中了卡牌时，所有预览卡牌效果都不起效」；「指向和非指向卡牌在选中状态下，依然会让其他卡牌进入预览卡牌状态」 |
| 2026-12-30 | **C3 定性修订**：卡牌效果动效（动效契约）是卡牌机制的组件 → C3 真正完成 = 动效契约实装；草案见 [50-presentation/VFX-CONTRACT.md](../50-presentation/VFX-CONTRACT.md)；等用户收集临时动效素材后开工 | 用户：「动效作为卡牌机制的组件，我们需要完成后才能真正实现 C3。待我收集完临时用动效素材，我们继续」 |
| 2026-12-31 | **C3 动效契约第一批实装**：`VfxRegistry`（strike/mend/inspire 配方，pvfx manifest 驱动）+ `Presenter` 卡牌 result 事件查配方 + `Vfx.play_sheet / attach_sheet / detach` + `card_vfx_scale` + 3 组 pvfx 素材归位（`data/assets/effects/pvfx/`）+ `vfx_probe` 扩 `_run_card_vfx()` | 用户选定素材：mend→`bullets/pickup-magnet-burst`、strike→`melee/dual-claw-rend`、inspire→`status/fortify-armor`（持续到回合末消失） |
