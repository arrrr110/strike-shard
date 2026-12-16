class_name BuildSlot
extends Resource

## 卡组构筑的一格：上阵角色 id + 该角色的卡组。
##
## 构筑页面暂未开发——当前用 data/rosters/debug_roster.tres 的手填数据暂代。
## 卡组属于 30-card 模块（未实现）；在它定稿前 `deck` 恒为 null，
## 类型先用 Resource 占位，30-card 落地后换成具体的卡组类型。
@export var character_id: StringName = &""
## 该角色携带的卡组。30-card 未实现前为 null。
@export var deck: Resource = null
