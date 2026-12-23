class_name DeckDef
extends Resource

## 临时牌库（C2）：卡牌 id 列表（可重复），双方各自拷贝一份洗牌抽取。
## **不绑角色、不进构筑**；正式牌库/构筑后续再接（见 PLAN C2 边界）。

@export var card_ids: Array[StringName] = []
