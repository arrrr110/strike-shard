# 表现与动效 产品需求文档

> 模块：`50-presentation` ｜ 状态：编写中 ｜ 最近修订：2026-12-31
> 专题文档：[屏幕抖动](screen-shake.md)（已实现）、[标准型辉光](glow.md)（已实现）、
> [**卡牌效果动效契约**](VFX-CONTRACT.md)（**第一批已实装 2026-12-31**——C3 收口项：strike/mend 一次性 + inspire 附着型）、
> [棋盘元素与数字可读性](board-and-numbers.md)（设计）、
> [表现时间线与标记](timeline-and-markers.md)（未实现）

## 代码现状（2026-12-23）

- **已实现**：屏幕抖动；**结算特效（刀光 / 爆炸）**（`scripts/vfx.gd` + `main.tscn` 的 `Vfx` 节点）；
  数字样式（`data/assets/icons/stat_number_label_settings.tres`，见 `20-character`）；
  角色辉光 / 悬停 / y 层级（`scripts/piece_visual.gd`，见 `20-character/DESIGN.md` §11）；
  **标准型辉光**（主动技圆形 / 卡牌圆角矩形 / 水晶菱形，`ShapeGlow` + `GlowPalette`，见 [glow.md](glow.md)）。
- **已实现（2026-12-31 新增）**：**卡牌效果动效契约第一批**（`VfxRegistry` 配方表 + `Vfx.play_sheet / attach_sheet / detach`
  + pvfx 网格素材；`strike` / `mend` 一次性、`inspire` 附着型 loop），见 [VFX-CONTRACT.md](VFX-CONTRACT.md)。
- **未实现**：表现时间线（`Presenter` / `GameEvent` / 标记）、伤害飘字、受击闪白、
  0 血蒙版、伤害分档；其余 6 张卡的动效配方与素材。

## 结算特效（2026-12-18 已落地）

需求：碰撞结算与 ZOC 结算的「造成伤害 / 受到伤害」表演。

| 项 | 结论 |
| --- | --- |
| 刀光（造成伤害） | 素材：CraftPix Magic Slash Effects **6 款全部归位** `data/assets/effects/` 备用；**当前默认 `slash_ultimate.png`（金，20 帧）** |
| 刀光触发 | 碰撞默认路径 `_resolve_collision`：行动角色 → 被撞者放 1 道（`dealt_ab > 0` 才放）；旧冻结路径 `_end_freeze` 在解冻结算同拍；ZOC `_strike_zoc`：每个罩住目标且 `atk > 0` 的 coverer 各 1 道（按各自方向） |
| 双向伤害的表演口径 | **沿用现有单向表演**：只有行动角色 / coverer 放刀光，被撞者播 `be_hit`；不演行动角色被反击的那一下（2026-12-18 用户决定） |
| 爆炸（受到伤害） | 素材：Tiny Swords `Explosions.png`（9 帧 ×192²，原样入库为 `explosion.png`）；**只在 0 血 / 伤害进待结算池时播**（2026-12-18 用户决定） |
| 爆炸触发点 | 收在 `_apply_damage_to`（伤害去向的唯一出口）：`hp > 0` 被打到 0 → 爆；`hp == 0` 再挨打进待结算池 → 爆。碰撞 / ZOC / 将来技能自动一致 |
| 落点与朝向 | 受击者**角色贴图中心**（`player.gd` 的 `visual_center()`）；刀光朝 from→to 方向旋转；爆炸固定朝向 |
| 表现性质 | 纯视觉：不碰物理、不进 `is_presenting()`、不拦阶段机（状态机不等待特效）；播完自毁；`reset_match()` 清空 |
| 接线方式 | **临时直连**（与屏幕抖动同一层级）：`game_flow.gd` 的 `_play_slash` / `_play_explosion` 调 `Vfx`；时间线落地后挪到 `hit` 标记上（见 [时间线](timeline-and-markers.md)） |
| 可调参数（编辑器） | `Vfx` 导出项：`slash_style`（默认 `ULTIMATE`）/ `slash_fps` 24 / `slash_scale` 1.0 / `slash_rotation_offset_deg` 0 / `explosion_fps` 18 / `explosion_scale` 0.6 / `explosion_nearest_filter` |
| 素材入库 | 6 款刀光 + 爆炸由 `tools/cut_effects.py` 裁切拼条生成 → `data/assets/effects/`；规格与许可登记在 `data/README.md` |
| 验证 | `tools/probe/vfx_probe.gd`（进默认回归） |

### 关键决策表

| 日期 | 决策 | 依据 |
| --- | --- | --- |
| 2026-12-18 | **素材归口 `data/` 定为纪律**（含字体）：运行时只引用 `data/`；`verify.sh` 拦截引用原始素材库 | 用户拍板 |
| 2026-12-18 | **六款刀光全部入库备用**，当前默认只用 `Ultimate Slash` | 用户决定 |
| 2026-12-18 | **爆炸只在 0 血 / 伤害进待结算池时播**（普通命中只有刀光 + 抖动） | 用户决定 |
| 2026-12-18 | 碰撞**双向掉血**但沿用**单向表演**：行动角色放刀光朝被撞者，不演被反击那一下 | 用户决定 |
| 2026-12-23 | **标准型辉光**：主动技 = 圆形、卡牌 = 圆角矩形、水晶 = 菱形（解析 SDF）；语义色唯一来源 `GlowPalette`（绿=可操作 / 黄=选中或操作中 / 红=目标 / 蓝=费用联动；不可用 = 不发光）；角色 aura 描边搁置不动 | 用户确认；角色美术可能改 |

## 标准型辉光（2026-12-23 已落地）

把「可操作 / 选中 / 费用联动」的光收成一套标准型，形状按物体类型固定，详见 [glow.md](glow.md)。

| 项 | 结论 |
| --- | --- |
| 形状 | 主动技 = **圆形**；卡牌 = **圆角矩形**；水晶 = **菱形** |
| 语义色 | `GlowPalette` 唯一来源：绿 = 可操作、黄 = 选中/操作中、红 = 目标/敌方（标准型暂未使用）、蓝 = 费用联动；**不可用 = 不发光**（不用红） |
| 手牌卡 | 此刻可打出（`can_play_card(i)`：我方行动窗口 + 费用够）= 绿；拖拽中 = 黄（压过绿）；翻转 / 打出去后不亮；0 水晶时只有 0 费牌亮绿 |
| 我方主动技 | `can_use_active_skill(0)` = 绿；敌方按钮不挂辉光 |
| 水晶 | 悬停手牌 / 我方主动技时，最新 N 颗**可用** filled 水晶 = 蓝；可用 < N 一颗都不亮；已消耗 / 未解锁不参与 |
| 角色 | 特异剪影，已有 `aura.gdshader` 描边；**2026-12-23 用户决定搁置不动**（角色美术可能改） |
| 实现 | `scripts/shape_glow.gd` + `shaders/shape_glow.gdshader` + `scripts/glow_palette.gd`；接入 `game_flow.gd` / `card_widget.gd` / `hand_view.gd` / `mana_hud.gd`；不改场景 |
| 验证 | `mana_probe.gd`、`card_probe.gd`（亮灭 / 颜色 uniform / 形状枚举）；`bash tools/verify.sh` 默认回归 |

## 待定（手感，归用户在编辑器里定）

- 标准型辉光的硬边宽 / 光晕宽 / 扩散环 / 呼吸速度与深度 —— 占位值，见 [glow.md](glow.md) 参数表。
- 刀光缩放 / fps / 旋转偏置；爆炸缩放 / fps —— 全是 `Vfx` 的导出项。
- ZOC 多人围攻的刀光是否错峰、或改用 `Double Wind` / 其它款式的特殊编排。
- 六款刀光将来如何按技能 / 元素分语义（当前只有 `Ultimate` 启用）。
- 受击闪白、伤害飘字、0 血蒙版 —— 仍在残留清单里，见 [TODO](../TODO.md) 与
  `20-character` 的残留项。
