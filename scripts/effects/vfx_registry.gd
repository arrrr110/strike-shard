class_name VfxRegistry
extends RefCounted

## 卡牌效果动效契约（C3 收口项，2026-12-31；见 design/50-presentation/VFX-CONTRACT.md）。
##
## `presentation_key`（CardDef）→ 配方（`RECIPES`，静态 closed set）：
##   · event    —— 绑定的事件类型（result 事件；key 沿 `cause` 链回溯到 `card_played` 取）
##   · kind     —— &"oneshot"：在事件 `payload.at` 播一次；
##                 &"attached"：贴到目标棋子（`targets[0]`），`stat_reverted` 按 `modifier_id` 移除
##   · manifest —— pvfx 素材的 manifest（同目录同名 `.png`；grid 8 列 + 逐帧时长 + pivot 都在 manifest 里）
##   · scale    —— 每条配方独立的相对缩放（实际缩放 = Vfx.card_vfx_scale × scale）
##   · offset   —— 每条配方独立的世界偏移（Vector2，y 向下为正；oneshot 加在 payload.at 上，
##                 attached 加在目标视觉中心上）。都是占位值，编辑器实测后再调
##
## 新增卡牌动效：`.tres` 填 `presentation_key`，这里加一条配方（复用已有 key 则不用加）；
## 核心（game_flow / EffectResolver）不改。

const RECIPES := {
	&"strike": {
		event = &"damage_applied", kind = &"oneshot",
		manifest = "res://data/assets/effects/pvfx/dual-claw-rend.json", scale = 1.0,
	},
	&"mend": {
		event = &"hp_healed", kind = &"oneshot",
		manifest = "res://data/assets/effects/pvfx/pickup-magnet-burst.json", scale = 1.0,
	},
	&"inspire": {
		event = &"stat_changed", kind = &"attached",
		manifest = "res://data/assets/effects/pvfx/fortify-armor.json", scale = 1.0,
		offset = Vector2(0.0, 50.0), # 2026-12-31 用户实测：光环再下移一些
	},
}

## pvfx Foundry grid 布局固定 8 列（行优先）——见 assets 包的 IMPORTING.md
const GRID_COLS := 8

## manifest 路径 → sheet 规格（读一次缓存；reset 不需要清，纯静态数据）
static var _sheet_cache: Dictionary = {}


## 取配方；没有登记 = {}（调用方静默跳过）。
static func recipe(key: StringName) -> Dictionary:
	return RECIPES.get(key, {})


## 读 pvfx manifest（grid）→ sheet 规格：
##   {texture, frames, cols, fps, pivot, size, loop}
## 读不到 / 解析失败 → {}（表现不拦结算）。
static func load_sheet(manifest_path: String) -> Dictionary:
	if _sheet_cache.has(manifest_path):
		return _sheet_cache[manifest_path]
	var out: Dictionary = {}
	var raw: String = FileAccess.get_file_as_string(manifest_path)
	if raw.is_empty():
		push_warning("VfxRegistry: 读不到 manifest %s" % manifest_path)
		_sheet_cache[manifest_path] = out
		return out
	var data: Variant = JSON.parse_string(raw)
	if typeof(data) != TYPE_DICTIONARY:
		push_warning("VfxRegistry: manifest 不是 JSON 对象：%s" % manifest_path)
		_sheet_cache[manifest_path] = out
		return out
	var frames: Array = data.get("frames", [])
	var tex: Texture2D = load(manifest_path.get_basename() + ".png") as Texture2D
	if frames.is_empty() or tex == null:
		push_warning("VfxRegistry: manifest 帧为空或贴图缺失：%s" % manifest_path)
		_sheet_cache[manifest_path] = out
		return out
	var first: Dictionary = frames[0]
	var dur: Dictionary = first.get("duration", {})
	var ms: float = float(dur.get("numerator_ms", 60)) / maxf(float(dur.get("denominator", 1)), 0.001)
	var size_arr: Array = data.get("source_size", [tex.get_width(), tex.get_height()])
	var pivot_arr: Array = data.get("pivot", [float(size_arr[0]) * 0.5, float(size_arr[1]) * 0.5])
	out = {
		texture = tex,
		frames = frames.size(),
		cols = GRID_COLS,
		fps = 1000.0 / maxf(ms, 0.001),
		size = Vector2(float(size_arr[0]), float(size_arr[1])),
		pivot = Vector2(float(pivot_arr[0]), float(pivot_arr[1])),
		loop = String(data.get("loop_mode", "none")) == "loop",
	}
	_sheet_cache[manifest_path] = out
	return out
