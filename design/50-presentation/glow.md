# 标准型辉光

> 模块：`50-presentation` ｜ 状态：**已实现**（2026-12-23）｜ 最近修订：2026-12-23
> 代码：`scripts/shape_glow.gd`（`ShapeGlow` 组件）、`shaders/shape_glow.gdshader`、
> `scripts/glow_palette.gd`（`GlowPalette` 语义色）
> 接入：`scripts/game_flow.gd`（主动技）、`scripts/card/card_widget.gd` + `scripts/card/hand_view.gd`（卡牌）、
> `scripts/mana_hud.gd`（水晶）
> 验证：`tools/probe/mana_probe.gd`、`tools/probe/card_probe.gd`（`bash tools/verify.sh` 默认回归）

## 要什么（2026-12-23 用户确认）

把「可操作 / 选中 / 费用联动」的光从各写各的收成一套**标准型**，形状按物体类型固定：

| 表面 | 标准形状 |
| --- | --- |
| 主动技按钮 | **圆形** |
| 卡牌 | **圆角矩形** |
| 水晶 | **菱形** |

**角色是特异剪影，已有 `aura.gdshader` 贴图轮廓描边，先搁置不动**（2026-12-23 用户决定：
角色美术素材未来可能改，等定了再说）。本文件只管三个标准形状；角色的辉光三态见
[20-character/DESIGN §11](../20-character/DESIGN.md)。

### 语义色（唯一来源 `GlowPalette`）

| 语义 | 颜色 | 色号 | 说明 |
| --- | --- | --- | --- |
| 可操作 | 绿 `ACTIONABLE` | `#50ff76` | 此刻真能操作：可打出的手牌、可发动的我方主动技 |
| 当前选中 / 正在操作 | 黄 `SELECTED` | `#ffe46c` | 被抓起拖拽中的卡牌（压过可打出的绿） |
| 目标 / 敌方 | 红 `TARGET` | `#ff5038` | 标准型表面**暂未使用**（C3 指向型卡合法目标沿用） |
| 费用联动 | 蓝 `COST` | `#59a6ff` | 悬停卡牌 / 主动技时，本次要消耗的最新 N 颗水晶 |

**不可用 = 不发光。** 不要用红表示不可用 —— 红在棋盘上的语义是「敌方 / 目标」。
角色侧 `player.gd` 的 `glow_color_*` 导出默认值仍是同一套色号的第二份（角色侧搁置未收口，见 [TODO](../TODO.md) 第 8 条）。

## 各表面什么时候亮

| 表面 | 形状 | 什么时候亮 | 颜色 | 裁决入口 |
| --- | --- | --- | --- | --- |
| 手牌卡 | 圆角矩形 | `can_play_card(i)` 为真（我方行动窗口、本回合未发射、无表现/弹窗/锁、`mana >= cost`） | 绿 `ACTIONABLE` | `GameFlow._refresh_glow_states()` → `HandView.set_card_playable(i, on)` → `CardWidget.set_playable(on)` |
| 拖拽中的手牌卡 | 圆角矩形 | 抓起拖拽中（压过绿，优先级最高） | 黄 `SELECTED` | `CardWidget.begin_drag_visual()` / `end_drag_visual()` |
| 我方主动技按钮 | 圆形 | `can_use_active_skill(0)` 为真（我方行动窗口 + `mana[0] >= active_skill_cost`） | 绿 `ACTIONABLE` | `GameFlow._refresh_glow_states()` |
| 最新 N 颗可用水晶 | 菱形 | 悬停手牌（N = 该牌费用）或我方主动技（N = `active_skill_cost`），且此刻花得起；可用数量 < N 时**一颗都不亮** | 蓝 `COST` | `GameFlow._refresh_mana_highlight()` → `ManaHud.set_highlight_count(N)` |

不亮的情况：选牌期 / 抽牌预览 / 悬停预览里的卡（默认 `_playable = false`）、翻转（飞入/飞出）期间的卡
（`set_flip_angle` 收掉，`clear_flip` 恢复）、已经打出去留在落点的卡（`set_playable(false)`）、
敌方主动技按钮（不挂辉光，不是玩家可操作的）、已消耗 / 未解锁的水晶。

**0 水晶规则**：`can_play_card` 只看 `mana >= cost`，所以 0 水晶时只有 **0 费牌**亮绿，有费用的牌不亮。

## 视觉构成（`shaders/shape_glow.gdshader`）

解析 SDF 画三层 + 呼吸，**只画形状外侧**（`d <= 0` 直接 `discard`，发光层永远垫在卡面 / 图标 / 水晶下面）：

1. **硬边** `d ∈ [0, edge_width]`：`alpha = 1`。贴着形状的清晰亮边，状态一眼可读，**不参与呼吸**。
2. **光晕** `d` 从 `edge_width` 走到 `edge_width + halo_width`：`alpha = (1 - t)² × halo_strength`。
3. **扩散环**：相位 `ph = fract(TIME × pulse_speed + pulse_phase)`，从硬边外沿走到光晕尽头并消散，
   窄环半宽 `ring_half_width`，强度 `(1 - ph)² × ring_strength`。
4. **呼吸**：光晕亮度在 `[1 - pulse_depth, 1]` 之间脉动；
   `breathe = 1 - pulse_depth × (0.5 - 0.5 cos(TAU × (TIME × pulse_speed + pulse_phase)))`。
   `pulse_phase` 由 `ShapeGlow._init` 按创建顺序 ×0.137 自动错开（确定性，不用随机），避免同屏整排同步闪。

实现要点：

- **三种 SDF 由 `shape_kind` 选**：0 圆 `length(p) - r`；1 圆角矩形 `sdRoundBox`（Inigo Quilez）；
  2 菱形 = 第一象限边 `x/a + y/b = 1` 的线性距离 `(b|x| + a|y| - ab) / sqrt(a² + b²)`
  （顶点外侧略有偏差，描边 / 光晕只关心边界附近，够用）。
- 坐标系：形状永远居中于节点矩形，`p = (UV - 0.5) × quad_size`（节点局部像素）。
- 抗锯齿：固定 `aa = 0.75px`（SDF 梯度模长为 1，不需要 `fwidth`，避开 `gl_compatibility` / 驱动差异）。
- 预乘 alpha：`render_mode blend_premul_alpha`，输出 `vec4(rgb × a, a)`。
- ⚠️ 与 `aura.gdshader` 同一个坑：片段里覆写 `COLOR`，**`modulate` / `self_modulate` 会被吃掉**，
  颜色只认 `glow_color` uniform（走 `set_glow_color` / `light`）。
- **为什么不像角色那样采样贴图 alpha**：标准形状用 SDF 更精确、成本恒定，而且不用管素材的透明留白 ——
  节点矩形由 `ShapeGlow.fit_around()` 按「形状 + 光晕余量」自己算，光晕不会被节点 quad 边缘裁掉。

## 组件 `ShapeGlow`（`scripts/shape_glow.gd`）

`extends ColorRect`，**全部在代码里创建，不改场景**：

```gdscript
var g := ShapeGlow.new()
g.shape = ShapeGlow.Shape.DIAMOND   # CIRCLE / ROUNDED_RECT / DIAMOND
g.edge_width = 10.0                 # 其他外观参数同理，add_child 前设好
parent.add_child(g)
g.fit_around(center, half_extents)  # 形状中心（父节点局部坐标）+ 形状半尺寸 → 同时定好节点矩形
g.light(GlowPalette.COST)           # 点亮并上语义色；g.set_lit(false) 熄灭
```

| 成员 | 作用 |
| --- | --- |
| `fit_around(center, half_extents)` | 记下 `_shape_half`；节点 `size = (half_extents + margin) × 2`，`margin = edge_width + halo_width + ring_half_width`；`position = center - size/2`。**光晕余量自动算，不裁光晕** |
| `set_glow_color(color)` | 换语义色（不改亮灭）。不能叫 `set_color` —— `ColorRect` 原生有 `set_color`，会被解析器拒绝 |
| `set_lit(on)` / `light(color)` | 亮灭；`light` = 换色 + 点亮（最常用） |
| `is_lit()` / `get_glow_color()` | 探针 / 调试查询 |
| `shape` / `corner_radius` | 形状与圆角半径（仅 `ROUNDED_RECT` 用） |
| `edge_width` / `halo_width` / `halo_strength` | 硬边宽、光晕渐隐宽、光晕强度（局部像素） |
| `ring_strength` / `ring_half_width` | 扩散环强度（0 = 关掉）与半宽 |
| `pulse_speed` / `pulse_depth` / `pulse_phase` | 呼吸 / 扩散环速度（次/秒）、亮度脉动幅度（0 = 不呼吸）、相位 0..1（自动错开） |

`_sync()` 在 `_ready` / `resized` / `fit_around` 时把形状与外观写入 shader uniform
（`shape_kind` / `quad_size` / `shape_half` / `corner_radius` / …）。语义色只从 `GlowPalette` 取，
不要在调用点另写色号。

## 几何常量（量自占位美术；换图只改常量）

| 表面 | 常量 | 值 | 量法 / 出处 |
| --- | --- | --- | --- |
| 主动技圆 | `ACTIVE_SKILL_GLOW_CENTER` / `ACTIVE_SKILL_GLOW_RADIUS`（`game_flow.gd`） | `(35.84, 36.02)` / `30.72`（`ActiveSkill` 按钮局部坐标） | `card_minion_4.png` 701×741 缩 0.1 的不透明上半圈拟合（贴图底部是投影，不算圆盘） |
| 卡牌圆角矩形 | `GLOW_CENTER` / `GLOW_HALF` / `GLOW_CORNER`（`card_widget.gd`） | `(52.9, 76.5)` / `(39.5, 64.5)` / `5.0`（手牌局部像素） | `card_face_placeholder.png` 1062×1471 → 显示 106×147（0.1×）；金色卡框 x 13.4..92.4 / y 12..141 |
| 水晶菱形 | `DIAMOND_CENTER` / `DIAMOND_HALF`（`mana_hud.gd`） | `(-2.5, -3.5)` / `(65, 65)`（**贴图像素**，相对贴图中心） | `rarity_6.png` 197×197 不透明区 x 31..161 / y 30..160；贴图在场景里缩 0.2，子节点局部坐标 = 贴图像素，所以水晶侧参数都用贴图像素 |

换占位美术（卡面 / 水晶贴图 / 主动技底图）时只改这些常量，光晕余量由 `fit_around` 自己算。
水晶的辉光挂在 `filledN` 的 `Glow` 子节点上并 `show_behind_parent = true`（垫在水晶贴图下面）。

## 参数默认值（占位，手感归用户在编辑器里定）

| 参数 | `ShapeGlow` 默认 | 卡牌（`card_widget.gd`） | 主动技（`game_flow.gd`） | 水晶（`mana_hud.gd`） |
| --- | --- | --- | --- | --- |
| `corner_radius` | 4.0 | 5.0 | — | — |
| `edge_width` | 2.0 | 1.8 | 2.0 | 10（≈ 屏上 2px） |
| `halo_width` | 6.0 | 6.0 | 6.0 | 30（≈ 屏上 6px） |
| `halo_strength` | 0.55 | 0.55 | 0.55 | 0.55 |
| `ring_strength` | 0.5 | 0.5 | 0.5 | 0.5 |
| `ring_half_width` | 1.5 | 1.4 | 1.4 | 6.0（≈ 屏上 1.2px） |
| `pulse_speed` | 0.7 | 0.65 | 0.65 | 0.7 |
| `pulse_depth` | 0.35 | 0.35 | 0.35 | 0.35 |

- 水晶的 `highlight_color`（默认 `GlowPalette.COST`）/ `highlight_edge_width` / `highlight_halo_width`
  是 `ManaHud` 的导出项，Inspector 可调：颜色在每次点亮时读取，两个宽度只在 `_collect()`（`_ready`）
  时读取（改了要重新加载场景生效）。
- 卡牌 / 主动技的 `ShapeGlow` 在代码里创建，外观写在各自的创建函数里；要改就得改那几行常量
  （或将来改成场景导出节点，目前没做）。

## 状态裁决与刷新时机

**绿光 = 此刻真的能操作**，裁决只有一处：`GameFlow._refresh_glow_states()`。

- 手牌：`for i in hand[0].size()` → `_hand_view.set_card_playable(i, can_play_card(i))`
  （与出牌 / 抓牌丢棋盘**共用同一门槛** `can_play_card`，不另写判断；预览卡 / 隐藏尾部下标越界安全跳过）。
- 我方主动技：`can_use_active_skill(0)` → `light(GlowPalette.ACTIONABLE)`，否则 `set_lit(false)`。

会改变判定结果的事件之后都要调（现有调用点）：

| 事件 | 位置 |
| --- | --- |
| 阶段切换（回合开始 / 行动窗口开合） | `_enter()` 末尾 |
| 水晶变化（增长 / 消耗） | `_refresh_mana_hud()` |
| UI 锁变化（选牌期 / 卡牌动效） | `_sync_ui_lock()` |
| 设置弹窗开 / 关 | `_toggle_settings_popup()` / `_hide_settings_popup()` |
| 投降 / 对局结束 | `surrender()` / `_check_match_over()` |
| 打出手牌（落点卡收光、剩余手牌重算） | `_on_hand_card_dropped()` |
| 手牌刷新（新卡默认不亮 → 重算） | `_refresh_card_ui()` |
| 出手（本轮行动窗口关闭） | `_on_piece_launched()` |
| 抖屏 / 碰撞冻结起止（`is_presenting()` 没信号） | `_process()` 里比对上帧布尔，变了才刷新 |

**蓝光**：`GameFlow._refresh_mana_highlight()`（2026-12-22 已有）在主动技 / 手牌 hover、阶段 / 水晶 /
UI 锁变化时调 `ManaHud.set_highlight_count(N)`；判定走 `_player_can_highlight(cost)`。
**黄光**：`CardWidget` 自己 `_refresh_glow()`（拖拽中压过绿；`clear_flip` 后按当前状态恢复）。

> 维护注意：新增任何会改变 `can_play_card` / `can_use_active_skill` 判定结果的事件源，
> 都要在变化点调 `_refresh_glow_states()`，否则绿光会停在旧状态。

## 验证

`bash tools/verify.sh` 默认回归里，两个探针覆盖（headless 验的是**节点 / 亮灭 / 颜色 uniform**，
不验最终渲染观感 —— shader 实际效果归用户在编辑器里看）：

- `mana_probe.gd`：我方 `ActiveSkill` 按钮挂了圆形 `ShapeGlow`（且它在按钮底下）；2/2 水晶时亮绿
  `ACTIONABLE`；1 < 2 费熄灭；回升恢复；敌方回合熄灭；扣费后熄灭；reset 回选牌期熄灭；
  敌方 `ActiveSkill` 不挂 `Glow`。10 颗 `filledN` 各挂一个菱形 `ShapeGlow`（`filledN/Glow`）；
  hover 时最新 N 颗点亮为蓝 `COST`；离开灭；扣费后全灭；reset 无残留蓝光。
- `card_probe.gd`：手牌逐张 `is_glowing() == can_play_card(i)`，可打出的亮绿 `ACTIONABLE`；
  0 水晶时只有 0 费牌亮绿；抓取拖拽中变黄 `SELECTED`；丢入棋盘打出去后落点卡熄灭；
  剩余手牌按新水晶数重算绿光。

## 未实现 / 搁置 / 待定

- **红 = 目标**（`GlowPalette.TARGET`）：标准型表面还没有消费点，等 C3 指向型卡目标选择【未实现】。
- **角色侧迁移到标准型**：角色是特异形状，仍走 `aura.gdshader` 贴图轮廓描边；
  因角色美术可能改，2026-12-23 用户决定搁置。角色色号与 `GlowPalette` 同值但是第二份（记在 TODO 第 8 条）。
- **手感参数**：硬边宽 / 光晕宽 / 扩散环 / 呼吸速度与深度全是占位值 —— 在编辑器里看实际画面再定。

## 关键决策表

| 日期 | 决策 | 依据 |
| --- | --- | --- |
| 2026-12-23 | **标准型按物体类型定形状**：主动技 = 圆形、卡牌 = 圆角矩形、水晶 = 菱形；特异剪影的角色暂不改（搁置） | 用户确认；角色美术素材未来可能改 |
| 2026-12-23 | **标准型走解析 SDF（`ShapeGlow` + `shape_glow.gdshader`）**，不再复用 `aura.gdshader` 的贴图描边；水晶悬停蓝光从 aura 描边换成菱形辉光 | 形状精确、成本恒定、不受透明留白影响；节点矩形自动含光晕余量 |
| 2026-12-23 | **语义色唯一来源 `GlowPalette`**：绿 = 可操作、黄 = 选中/操作中、红 = 目标/敌方、蓝 = 费用联动；不可用 = 不发光（不用红） | 用户确认 |
| 2026-12-23 | **绿光 = 此刻真的能操作**：卡牌用 `can_play_card(i)`、我方主动技用 `can_use_active_skill(0)`（与出牌 / 发动同一门槛）；0 水晶时只有 0 费牌亮绿 | 用户确认（0 水晶规则） |
| 2026-12-23 | 水晶蓝光只点最新 N 颗**正常可用**的 filled；可用 < N 一颗都不亮；已消耗 / 未解锁不参与 | 沿用 2026-12-22 悬停高亮规则 |

## 对账（2026-12-23）

- **旧债**：无被这次逼出的旧债；水晶悬停高亮原先在 `ManaHud._collect()` 里给每颗水晶换
  `aura.gdshader` 材质当蓝边，已随本次替换删除（`AURA_SHADER` / `_materials` / 导出
  `highlight_width` 一并移除）。
- **新中间产物**：`ShapeGlow`（薄表现组件）+ `GlowPalette`（语义色常量）。三个标准表面共用一套
  SDF 与一套语义色，且 C3 目标红、角色侧将来收口都要读同一处 —— 属功能逼出来的，保留。
- **同一概念碰了几处**：绿光的「此刻能不能操作」直接复用 `can_play_card` / `can_use_active_skill`
  （单一裁决，没有第二份）；但蓝光的 `_player_can_highlight` 是行动窗口判断的既有第二份，
  角色色号与 `GlowPalette` 也是第二份 —— 已记入 [TODO](../TODO.md)「探讨」第 8 条，等角色美术定稿 /
  C3 目标选择时一起收口。
