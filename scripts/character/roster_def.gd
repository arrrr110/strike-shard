class_name RosterDef
extends Resource

## 本局双方的"卡组构筑"（构筑页面未开发，当前用手填 .tres 暂代）。
## 每边恰好 3 格 BuildSlot（角色 id + 该角色的卡组）；数组顺序 = slot_index 0/1/2。
## 卡组 deck 属于 30-card 模块，当前恒为 null。

@export var player_builds: Array[BuildSlot] = []
@export var enemy_builds: Array[BuildSlot] = []
