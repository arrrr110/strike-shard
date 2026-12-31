# 卡牌效果动效契约（VFX Contract）

> 模块：`50-presentation` × `30-card` ｜ 状态：**第一批已实装（2026-12-31）**：`strike` / `mend` 一次性 + `inspire` 附着型；其余卡待配
> 背景：2026-12-30 用户定性「**动效是卡牌机制的组件，完成动效后 C3 才算真正完成**」。
> 本文件记录现状盘点、动效契约设计、第一版范围与已拍板/待办；**2026-12-31 第一批落地（见 §6）**。
> 相关：[30-card/CONTRACT.md](../30-card/CONTRACT.md)（事件/效果契约）、[30-card/DESIGN.md](../30-card/DESIGN.md)、
> [本模块 PRD](PRD.md)、[时间线与标记](timeline-and-markers.md)（设计储备）

## 0. 一句话

**把「动效原语」也做成可注册、可组合的契约**：`presentation_key` 绑到卡牌数据上，查一张配方表（`VfxRegistry`）
决定播什么原语、按什么顺序、落在哪个锚点；加新卡只写数据 + 可能加一条配方，**不动 `game_flow` / `EffectResolver`**。

## 1. 现状盘点（2026-12-30）

**已实现（能用的部分）**

| 层 | 有什么 | 位置 |
| --- | --- | --- |
| 原语 | 刀光 6 款（`SlashStyle`：fire / water / ultimate / double_wind / lightning / poisonous）、爆炸 | `scripts/vfx.gd` |
| 原语 | 屏幕抖动 | `scripts/shake_camera.gd` |
| 语义光 | 标准型辉光（绿可操作 / 黄选中 / 红目标 / 蓝费用联动） | `ShapeGlow` + `GlowPalette` |
| 卡牌 UI 动效（C4 第一版） | 选牌期入场/换牌/收缩、抽牌预览 0.5s → 归位、悬停预览、燃烧、幽灵卡摆放、虚线指示线 | `MulliganLayer` / `CardPreviewLayer` / `HandView` / `TargetingLine` |
| 事件→表现桥 | `Presenter`：`cue{slash/explosion/shake}` → Vfx；`hp_zero_reached` / `pending_routed` → 爆炸；`card_played.presentation_key` → `_cue` | `scripts/effects/presenter.gd` |
| 契约通道 | `CardDef.presentation_key` 已接进 `card_played`（必带）与 `damage_intent`（可选），已在 `EventRegistry` 登记 | `event_registry.gd` |

**缺口（不完善）**

| # | 缺口 | 具体表现 |
| --- | --- | --- |
| 1 | 卡牌效果没有专属演出 | 9 张卡 `presentation_key` 全是 `""`（除 `fatigue`）；卡牌伤害**没有刀光 / 飘字**，只有 0 血爆炸；`Presenter` 只认 3 个 cue 键，卡牌 key 填了也查不到东西 |
| 2 | 没有动效注册表 / 配方 | 没有 `VfxRegistry`（key → 配方）这一层；新卡想带动效只能改 `Presenter` 的 match 分支 |
| 3 | 原语少 | 缺：伤害 / 治疗数字**飘字**、受击闪白、治疗光、增益光、0 血蒙版（见本模块 PRD 的未实现清单） |
| 4 | 锚点与 key 没到结果层 | `damage_applied.at` / `hp_healed.at` 有位置快照；`stat_changed` 没 `at`；`heal_intent` / `stat_modifier_intent` / `zoc_multiplier_intent` / `draw_intent` 没带 `presentation_key`（沿 `cause` 链能回到 `card_played` 拿 key） |
| 5 | 没有时序 / 分组 | 多目标同帧同时播；没有「先刀光后飘字」的步骤编排；时间线 + 标记 + 物理闸门仍是设计储备 |
| 6 | 出牌本身的演出 | 卡从手牌飞向战场 / 放大淡出 / 弃牌堆飞行 —— C4 清单里有，未做 |

## 2. 动效契约（草案）：与效果契约同形

```
 CardDef.presentation_key（数据；新卡只填这个）
        │  card_played{owner, card_id, targets, presentation_key}（fact）
        ▼
   VfxRegistry（配方表：key → recipe = 有序步骤）── 查表
        ▼
   Presenter（调度）── 事件级默认演出 + 卡级配方
        │  锚点：at / targets_at（世界坐标快照，不回查规则）
        ▼
   Vfx 原语（slash / explosion / shake / float_text / flash / heal_glow …）
```

| 动效契约 | 对标的卡牌契约 | 内容 |
| --- | --- | --- |
| **原语** `Vfx` | handler | 固定动词表：`slash{style,scale}` / `explosion{scale}` / `shake{amount}` /（补）`float_text{kind, 值}` / `flash` / `heal_glow` … |
| **配方** `VfxRegistry` | `EffectRegistry` | `presentation_key → {steps = [{primitive, anchor, delay, …params}]}`，纯数据、closed set |
| **绑定 / 调度** `Presenter` | `GameFlow.emit_event` | ① 事件级默认演出（按 result 类型）；② `presentation_key` 查配方；③ 缺 key / 缺配方 → 静默跳过（零长度，规则照跑） |

**配方示意**（数值未定）：

```gdscript
const RECIPES := {
  &"strike": {steps = [
     {primitive = &"slash", anchor = &"target", style = &"fire", delay = 0.0},
     {primitive = &"float_text", anchor = &"target", kind = &"damage", delay = 0.06},
  ]},
  &"mend": {steps = [
     {primitive = &"heal_glow", anchor = &"target", delay = 0.0},
     {primitive = &"float_text", anchor = &"target", kind = &"heal", delay = 0.06},
  ]},
}
```

**一张卡的三种「联合」形态**：

| 形态 | 例子 | 怎么绑 |
| --- | --- | --- |
| 结果事件默认演出（零配置） | 任意伤害卡 | `damage_applied.at` → 飘字；`hp_zero_reached` → 爆炸；`hp_healed.at` → 治疗飘字 |
| 卡级配方（填一个 key） | `strike` 加刀光；`mend` 加治疗光 | `.tres` 填 `presentation_key`；新 key 在 `VfxRegistry` 加一条配方（复用已有 key 则连配方都不用写） |
| 多结果 × 多目标 | `volley` 3 个敌人 | `damage_applied` 每条各自在其 `at` 播默认演出；`cause` 链统一指回同一个 `card_played` |

## 3. 第一版范围（建议）

1. `VfxRegistry`（静态 const 配方表）+ `Presenter` 查表调度 + 事件级默认演出。
2. 原语补 **「数字飘字」**（伤害 / 治疗 / 增益，是通用底座，用字体即可，不依赖新素材）+
   6 款刀光按卡选款（`style` 参数已支持）。
3. 锚点：`damage_applied.at` / `hp_healed.at` 已有；给 `stat_changed` 补 `at`、给 `card_played` 补可选 `targets_at`（世界坐标快照）。
4. 时序：**fire-and-forget** —— 配方内按 `delay` 排步骤，不阻塞结算、不进入 `is_presenting()`；时间线 / 标记留设计储备。
5. 探针：`vfx_probe.gd` 增断言（配方查表、飘字数量、锚点位置、缺 key 静默）。

**明确不在第一版**：时间线 / 标记 / 物理闸门、完整事件队列、出牌飞行动画（另属 C4 清单）。

## 4. 待拍板（开工前）

| # | 事项 | 建议 / 落地 | 状态 |
| --- | --- | --- | --- |
| 1 | 绑定粒度 | 按 result 事件（`damage_applied` / `hp_healed` / `stat_changed`）沿 `cause` 链取 `card_played.presentation_key` → 查 `VfxRegistry.recipe(key)`；配方带 `event` 字段须匹配 | ✅ 已落地（2026-12-31） |
| 2 | 锚点来源 | 一次性用 `payload.at`（已有）；附着型用 `targets[0]` + `Presenter` 注入的 `_piece_of` Callable 贴棋子（**未**给 `stat_changed` 补 `at`、**未**给 `card_played` 补 `targets_at`） | ◐ 部分（够用） |
| 3 | 配方放哪儿 | `scripts/effects/vfx_registry.gd` 静态 const `RECIPES` + `load_sheet()` 读 pvfx manifest（缓存） | ✅ 已落地 |
| 4 | 第一版原语范围 | **改为 pvfx 网格素材原语**（`Vfx.play_sheet` / `attach_sheet`）；「数字飘字」**未做**；受击闪白 / 0 血蒙版未做 | ◐ 部分 |
| 5 | 时序 | 第一版 fire-and-forget（一次性播完自毁；附着型 loop 跟棋子直到 detach）；时间线后置 | ✅ 已落地 |

## 5. 临时动效素材（用户收集中）

已有可复用：6 款刀光（fire / water / ultimate / double_wind / lightning / poisonous）、爆炸、字体（飘字可用字体画）。

可选补充（有就用、没有就先用占位 / 不做）：

| 原语 | 用在 | 是否必需 |
| --- | --- | --- |
| 治疗光 `heal_glow` | `mend` | 可选 |
| 增益光 / 箭头 `buff_glow` | `inspire` | 可选 |
| 受击闪白 `flash` | 任意 `damage_applied` | 可用 shader 做，不一定要素材 |
| 0 血蒙版 | 0 血棋子 | 可选 |
| 号令 / 法术施放光 | `command` / 整体施放 | 可选 |

## 6. 第一批实装记录（2026-12-31）

| 项 | 落点 |
| --- | --- |
| 配方表 | `scripts/effects/vfx_registry.gd`：`VfxRegistry.RECIPES`（`strike` / `mend` / `inspire`）+ `load_sheet(manifest)`（读 pvfx manifest → `{texture, frames, cols=8, fps, pivot, size, loop}`，缓存） |
| 一次性原语 | `Vfx.play_sheet(spec, at, scale)`：pvfx grid 素材 → `Sprite2D`（`hframes=8` / `vframes=ceil(帧数/8)` / `frame_coords` 推帧，最近邻）；`offset = size/2 − pivot` 把 pivot 对齐到 `at`；播完自毁 |
| 附着型原语 | `Vfx.attach_sheet(spec, target, key, scale, offset)`：循环 loop，每帧跟到目标 `visual_center()`；`Vfx.detach(key)` 移除（`stat_reverted` 按 `modifier_id` 调）；`clear()`（reset_match）一起清；`attached_count()` 探针用 |
| 调度 | `Presenter`：`damage_applied` / `hp_healed` / `stat_changed` → 沿 `cause` 链回溯 `card_played.presentation_key` → 查配方（`oneshot` 播在 `payload.at` / `attached` 贴 `targets[0]`）；`stat_reverted` → 按 `modifier_id` 撤附着 |
| 注入 | `GameFlow._ready` → `_presenter.setup(_vfx, _camera, Callable(self, &"_piece_of_id"))`（附着型跟棋子走） |
| 卡牌数据 | `data/cards/strike.tres` → `presentation_key=&"strike"`；`mend` → `&"mend"`；`inspire` → `&"inspire"` |
| 素材归位 | `data/assets/effects/pvfx/{dual-claw-rend,pickup-magnet-burst,fortify-armor}.{png,json}`（PVFX Foundry 1.5 `lit/grid`；CC0 1.0；已登记 `data/README.md`；`.import` 已入库） |
| 编辑器旋钮 | `Vfx.card_vfx_scale`（全局整体缩放，Inspector）；**每张卡独立**：`VfxRegistry.RECIPES[key]` 的 `scale`（相对缩放 = 实际 = card_vfx_scale × scale）与 `offset`（世界偏移 Vector2，y 向下为正；oneshot 加在 `payload.at` 上、attached 加在目标视觉中心上）。其他导出参数不变 |
| 探针 | `tools/probe/vfx_probe.gd` → `_run_card_vfx()`：配方表 / `load_sheet` / `strike` 一次性 / `mend`（含满血不出）/ `inspire` 附着 + 跟随 + 回合末消失 + reset 清 |

**第一批配置（用户 2026-12-31 选定）**

| 卡 | 类型 | 素材（pvfx id） | 帧 / 时长 / 画布 / pivot | 配方 |
| --- | --- | --- | --- | --- |
| `mend` 治疗 | 一次性 | `bullets/pickup-magnet-burst` | 12 帧 / 55ms / 64×64 / (32,32) | `event=hp_healed`, `kind=oneshot` |
| `strike` 斩击 | 一次性 | `melee/dual-claw-rend` | 10 帧 / 65ms / 80×64 / (40,32) | `event=damage_applied`, `kind=oneshot` |
| `inspire` 激励 | 附着型（持续到回合末，`stat_reverted` 时消失） | `status/fortify-armor` | 16 帧循环 / 75ms / 64×64 / (32,50) | `event=stat_changed`, `kind=attached`, `offset=(0,24)`（2026-12-31 用户实测：下移一些） |

**尚未做**：其余 6 张卡（`spark` / `volley` / `insight` / `command` / `crystal` / `fatigue`）的动效配方与素材；
「数字飘字」原语；受击闪白 / 0 血蒙版；`card_played.targets_at` 快照；时间线 / 标记。

## 7. 变更记录

| 日期 | 变更 | 原因 |
| --- | --- | --- |
| 2026-12-30 | 新建草案：现状盘点 + 动效契约三层（原语 / 配方 / 绑定）+ 第一版范围 + 5 条待拍板 | 用户：「动效作为卡牌机制的组件，我们需要完成后才能真正实现 C3。待我收集完临时用动效素材，我们继续」 |
| 2026-12-31 | **第一批实装**：VfxRegistry 配方表 + Vfx.play_sheet/attach_sheet/detach + Presenter 按 cause 链查 key + 3 张卡 presentation_key + 3 组 pvfx 素材归位 + vfx_probe 断言 | 用户选定素材：mend→pickup-magnet-burst、strike→dual-claw-rend、inspire→fortify-armor（持续到回合末） |
| 2026-12-31（二） | 每条配方支持 `offset`（oneshot 也生效）；`inspire` 配方 `offset = (0, 24)` 下移 | 用户实测：「提升攻击力的效果应该再下移一些」+ 问「每个效果均可以独立调节效果大小和偏移吗？」 |
