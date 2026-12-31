# data/ —— 游戏素材归口（纪律）

> **纪律（2026-12-18 用户拍板）**：真正被游戏使用的素材（图、字体、音频、特效……）
> 一律放在 `data/` 下按用途分类的目录里，并在本文件登记来源/许可。
> `dodge_the_creeps_2d_assets/` 等目录只是**原始素材库 / 暂存区**，运行时场景、脚本、数据
> **不得直接引用**（`bash tools/verify.sh` 会扫运行时文件的 `res://` 引用并拦截违纪）。
> 新素材先归位到 `data/` 对应分类、在本文件登记，再在场景 / `.tres` 里引用；**字体同理**。
> **没用到的素材不进 `data/`**，留在素材库。

## 目录

「目前引用」= 谁在运行时用它；空 = 预留/搁置，不算已启用。

| 路径 | 放什么 | 目前引用 |
| --- | --- | --- |
| `assets/bases/` | 底座贴图 `base_*.png`（7 色：black / blue / green / red / white / wood / yellow）。P12 定我方红 / 敌方黑，其它色搁置 | 仅 `base_wood.png`（`player.tscn` / `mob.tscn`） |
| `assets/crossbow/` | 弩机切图 `crossbow_parts.png`（弩身 / 弓臂 / 箭 / 标尺；`player.tscn` 的 `CrossbowPivot` 用 region 切） | `player.tscn` |
| `assets/fonts/` | 实际使用的字体：`BelweGotisch-VGRB.ttf`（只取数字） | `assets/icons/stat_number_label_settings.tres` |
| `assets/icons/` | 数值图标 `icon_attack_coin.png` / `icon_hp_drop.png`，以及数字样式 `stat_number_label_settings.tres`（Belwe Gotisch、字号、描边；`player.tscn` / `mob.tscn` 的 `value` Label 共用） | `player.tscn`、`mob.tscn` |
| `assets/effects/` | 结算特效水平条带序列帧：`slash_{fire,water,ultimate,double_wind,lightning,poisonous}.png`（6 款刀光，默认用 ultimate）、`explosion.png`（9 帧爆炸）。帧数/单帧尺寸见下表；裁切规则与复现见 `tools/cut_effects.py` | `scripts/vfx.gd`、`sences/main.tscn` 的 `Vfx` 节点 |
| `assets/effects/pvfx/` | 卡牌效果动效契约（C3 收口项，2026-12-31）的 pvfx 网格素材：`dual-claw-rend.png/.json`（strike 斩击，10 帧 / 8 列 / 80×64）、`pickup-magnet-burst.png/.json`（mend 治疗，12 帧 / 8 列 / 64×64）、`fortify-armor.png/.json`（inspire 激励，16 帧循环 / 8 列 / 64×64）。`.json` = pvfx manifest（逐帧时长 / pivot / canvas 尺寸）；grid 布局 = 8 列行优先。规则见 [VFX-CONTRACT](../design/50-presentation/VFX-CONTRACT.md) | `scripts/effects/vfx_registry.gd`（经 `Presenter` → `Vfx.play_sheet` / `attach_sheet`） |
| `assets/ui/` | UI 占位美术：`card_minion_4.png` / `emblem_key_2.png`（主动技叠图）、`rarity_6.png`（费用水晶-满 / 主动技费用角标）、`decor_small_6.png`（水晶-空）、`card_back_cover.png`（卡背）、`card_face_placeholder.png`（手牌卡面占位）、`decor_big_5.png`（牌库叠图）、`banner_carved_3slides.png`（日志底板）、`button_blue_9slides.png`（日志条目底）、`button_blue_3slides.png`（发射按钮图标）、`icon_fire_slash.png`（日志条目图标）、`icon_regular_02.png`（设置按钮图标）、`dissolve_noise.png`（C4 烧毁溶解噪声，128² 可复现生成） | `sences/main.tscn` / `scripts/card/card_preview_layer.gd` |
| `characters/` | `CharacterDef`：`<id>.tres`，id = 文件名 | `character_pool.tres`、`battle_setup.gd` |
| `characters/visuals/` | 角色立绘 `<id>.png` + 对应 `SpriteFrames` `<id>.tres` | `characters/<id>.tres`、`player.tscn` / `mob.tscn` |
| `rosters/` | 卡组构筑测试数据 `debug_roster.tres`（`RosterDef` / `BuildSlot`） | `battle_setup.gd` |
| `character_pool.tres` | 角色对象映射表（id → `CharacterDef`） | `battle_setup.gd` |
| `cards/`、`card_pool.tres` | 临时公共卡 `CardDef`（7 张）+ 特殊占位卡 `crystal.tres` / `fatigue.tres`（C4）与卡池 | `scripts/card/card_system.gd`（经 GameFlow） |
| `decks/` | C2 临时牌库 `DeckDef`（`debug_deck.tres`，16 张 id） | 同上 |

`.import` / `.uid` 是 Godot 生成物，跟资源一起入库，不要手改。

**留在素材库、没进 `data/` 的**（备忘，别误引用）：
- 字体：`dodge_the_creeps_2d_assets/fonts/HarmonyOS_Sans_SC.ttf`、`Xolonium-Regular.ttf`（未使用）。
- 特效：Tiny Swords 的 `Effects/Fire`（循环火焰，不是撞击/结算形态）；CraftPix 的 `AI` / `EPS` / 其余 PNG 序列帧 / 预览 GIF。
- 特效（2026-12-31 新增）：`pvfx-foundry-thirteen-spritesheets/` 除上面已归位 3 个之外的其余 550 个效果（按需再归位，别整包搬）；`Pixel Holy Spell Effect 32x32 Pack 3/`（两张 32px 网格图，未用；缺许可文件，归位前先补来源/许可）。
- 卡面素材：`dodge_the_creeps_2d_assets/1_Free Pack/` 中除 `assets/ui/` 已归位的那 7 张外的其余卡框/装饰（未用到）。

### 特效条带规格（`data/assets/effects/`）

裁切/缩放/拼条由 `tools/cut_effects.py` 生成（用 `dodge_the_creeps_2d_assets/sprite_pipeline/.venv/bin/python` 跑），
规则：整段动画 alpha 并集包围盒统一裁切 → 预乘 alpha 缩 0.25 倍 → 横向拼条。

| 文件 | 帧数 | 单帧尺寸 | 源 |
| --- | --- | --- | --- |
| `slash_fire.png` | 12 | 152×126 | CraftPix `Fire Slash`（800×600 单张帧，源包围盒 609×502） |
| `slash_water.png` | 12 | 150×132 | CraftPix `Water Slash`（源包围盒 601×530） |
| `slash_ultimate.png` | 20 | 188×120 | CraftPix `Ultimate Slash`（源包围盒 754×482） |
| `slash_double_wind.png` | 18 | 164×99 | CraftPix `Double Wind Slashes`（源包围盒 656×395） |
| `slash_lightning.png` | 12 | 172×132 | CraftPix `Lightning Slash`（源包围盒 688×526） |
| `slash_poisonous.png` | 24 | 188×123 | CraftPix `Poisonous Slashes`（源包围盒 752×491） |
| `explosion.png` | 9 | 192×192 | Tiny Swords `Effects/Explosion/Explosions.png`（原样复制改名） |

## 素材来源 / 许可

| 素材 | 来源 | 备注 |
| --- | --- | --- |
| `assets/fonts/BelweGotisch-VGRB.ttf` | Belwe Gotisch，Typographer Mediengestaltung / Dieter Steffmann 2002 数字化 | 作者自述可免费商用、无限制；但文件内嵌 `All rights reserved`、第三方目录口径不一。**商业发行前留存授权证据或换 OFL 字体** |
| `assets/crossbow/crossbow_parts.png` | 项目自制抠图（原名「抠图需求 (1) (1).png」，已从素材库根搬走） | 弩机零件 |
| `assets/bases/*`、`assets/icons/*`、`characters/visuals/*.png` | 项目内 AI 生成 / 自制 | — |
| `assets/effects/slash_*.png` | CraftPix「Free Magic Slash Effects Asset Pack」（`craftpix-net-837255-...`）；包内 `license.txt` 指向 <https://craftpix.net/file-licenses/> | 6 款刀光全部入库备用；**当前默认只用 `slash_ultimate.png`**，其余留给技能/元素按款接。商业发行前核对 CraftPix 免费许可条款 |
| `assets/effects/explosion.png` | Tiny Swords (Update 010) 的 `Effects/Explosion/Explosions.png` | 素材包内未附许可文件，以原发布页为准 |
| `assets/effects/pvfx/*`（`dual-claw-rend` / `pickup-magnet-burst` / `fortify-armor`） | **PVFX Foundry 1.5** by Studio Deimos（<https://nerijs.itch.io/pvfx-foundry>）；包内 `LICENSE.txt`：**CC0 1.0 Universal**（可商用、无需署名；建议 `VFX from PVFX Foundry by Studio Deimos`）。源文件：`pvfx-foundry-thirteen-spritesheets/effects/{melee/dual-claw-rend,bullets/pickup-magnet-burst,status/fortify-armor}/lit/grid/`（`sprite-sheet.png` 改名 + `manifest.json`） | 只归位用到的 3 个；`strict` 等其余版本留在素材库 |
| `assets/ui/*`（7 张卡面/水晶/主动技叠图：`card_minion_4` / `emblem_key_2` / `rarity_6` / `decor_small_6` / `card_back_cover` / `card_face_placeholder` / `decor_big_5`） | `1_Free Pack` — Dumivid, Pack: Mechanized Magic（包内 `_License.txt`：**CC0 1.0 Universal**，版权放弃） | 占位美术，可自由使用/替换 |
| `assets/ui/*`（3 张 Tiny Swords UI：`banner_carved_3slides` / `button_blue_9slides` / `button_blue_3slides`、`icon_regular_02`） | Tiny Swords (Update 010) 的 `UI/` | 与 explosion 同包；素材包内未附许可文件，以原发布页为准 |
| `assets/ui/icon_fire_slash.png` | CraftPix「Free Magic Slash Effects」的 `Icons/PNG/Icons_Fire Slash.png` | 与 `slash_*.png` 同包，许可见上 |
