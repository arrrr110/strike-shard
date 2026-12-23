class_name CardPool
extends Resource

## 卡池 = 卡牌对象映射表（id → CardDef）。照 CharacterPool 的形状：
## 只负责"有哪些牌"，不负责"这局带哪些牌"（那个在 DeckDef）。

@export var cards: Array[CardDef] = []


## 按稳定 id 取定义；找不到返回 null。
func get_by_id(id: StringName) -> CardDef:
	if id == &"":
		return null
	for c in cards:
		if c != null and c.id == id:
			return c
	return null


func all_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for c in cards:
		if c != null and c.id != &"":
			out.append(c.id)
	return out
