class_name CardDef
extends Resource

## 卡牌内容定义（不可变，C2 2026-12-22）。
##
## **只回答"这张牌是什么"**：id、名字、描述、费用、效果键/参数、目标规则、演出键。
## 运行时状态（手牌 / 牌库 / 弃牌 / 疲劳）住在 CardSystem，**绝不放进 .tres**
##（Resource 默认跨实例共享，踩过的坑同 SkillDef）。
## 本期只做公共卡 + 临时占位数据；角色专属卡 / 牌库构筑绑定后续（见 PLAN C2）。

@export var id: StringName = &""
@export var display_name: String = ""
@export_multiline var description: String = ""
@export_range(0, 10, 1) var cost: int = 0
## 类别：本期恒为 public；专属卡后续加 character_id 绑定。
@export var kind: StringName = &"public"

@export_group("效果（C3 接）")
## 效果契约 id；C3 的效果注册表按它派发。C2 只存、不执行。
@export var effect_id: StringName = &""
## 效果参数（伤害量 / 加攻值……占位数值）。
@export var effect_params: Dictionary = {}
## 目标规则：enemy_piece / ally_piece / ""（非指向）——C3 目标选择用。
@export var target_rule: StringName = &""
## 演出键（C3/C4 用；核心不认识它，表现层只读）。
@export var presentation_key: StringName = &""
## 卡面图；留空则 CardWidget 用占位底图。
@export var art: Texture2D
