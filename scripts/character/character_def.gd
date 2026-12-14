class_name CharacterDef
extends Resource

## 角色内容定义（不可变）。
##
## **只回答"这个角色是什么"**：id、名字、基础属性、形象、固有特性声明。
## 不存运行时状态（hp / 位置 / 计数器）。运行时状态仍住在棋子上。
##
## 一项 .tres 对应一个角色；通过 CharacterPool 按 id 解析。
## 改数值/换形象只改数据，不改场景和脚本。

## 稳定 id：存档、联机、构筑、特性注册表都用它；不要用节点名/文件名当 id。
@export var id: StringName = &""
@export var display_name: String = ""
## 构筑页/角色说明用；棋盘上不显示。
@export_multiline var description: String = ""

@export_group("基础属性")
## 角色差异化的基础骨架：只保留 atk / max_hp。ZOC 半径是全局元规则，不在这里差异化；
## 角色类型/循环克制已取消（2026-12-14）——机制差异由固有特性 + 专属卡牌承担。
@export var atk: int = 10
@export var max_hp: int = 70
## 内容层定序键；当前只作为排序/调试字段保留。
@export var card_index: int = 0

@export_group("形象")
## 必须包含 idle / walk / attack / be_hit / zoc 五个动画名。
## **为空时整组形象字段都不覆盖场景默认**——M1a 先用现有美术，只验证数据层。
@export var sprite_frames: SpriteFrames
## 构筑页/头像用；棋盘上暂不显示。
@export var portrait: Texture2D
@export var visual_scale: Vector2 = Vector2(0.3, 0.3)
@export var visual_offset: Vector2 = Vector2(0.0, 2.0)
@export var visual_rotation_deg: float = 0.0
@export var flip_to_facing: bool = true

@export_group("表现时长")
## 一次性动画的视觉停留（秒）。换更长的攻击图时 attack_hold_sec 要 ≥ 动画长度。
@export var attack_hold_sec: float = 0.8
@export var hit_hold_sec: float = 0.4
@export var zoc_hold_sec: float = 1.4

@export_group("特性（设计储备）")
## 固有特性的技能 id；运行时由 SkillRuntime 以 origin = innate 挂载。
## 本阶段只声明，不执行——执行随 35-skill 第一切片落地。
@export var innate_trait_ids: Array[StringName] = []
