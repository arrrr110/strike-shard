class_name RosterDef
extends Resource

## 本局双方阵容（M1a 的"构筑"）。
## 每边恰好 3 个 id；数组顺序 = slot_index 0/1/2。
## 构筑页面暂未开发——当前用 data/rosters/debug_roster.tres 调。

@export var player_ids: Array[StringName] = []
@export var enemy_ids: Array[StringName] = []
