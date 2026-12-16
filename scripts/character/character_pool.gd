class_name CharacterPool
extends Resource

## 角色池 = 角色对象映射表（id → CharacterDef）。构筑页/调试卡组构筑/装载都从这里按 id 解析。
## 池子负责"有哪些角色"，不负责"这局上谁"。每个 CharacterDef 自带自己的形象字段。

@export var characters: Array[CharacterDef] = []


## 按稳定 id 取定义；找不到返回 null。
func get_by_id(id: StringName) -> CharacterDef:
	if id == &"":
		return null
	for c in characters:
		if c != null and c.id == id:
			return c
	return null


func all_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for c in characters:
		if c != null and c.id != &"":
			out.append(c.id)
	return out
