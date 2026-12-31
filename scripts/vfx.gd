class_name Vfx
extends Node2D

## 结算 / 卡牌效果特效 —— **纯表现**：不碰物理、不进 `is_presenting()`、不拦阶段机。
## 由 `Presenter`（事件→演出表）与 `game_flow.gd` 的临时直连调用；时间线仍未实现，
## 见 design/50-presentation/PRD.md 与 timeline-and-markers.md 的「临时直连」节。
##
## 素材两种形态：
##   · **水平条带序列帧**（`data/assets/effects/`，规格见 data/README.md / tools/cut_effects.py）：
##     刀光 / 爆炸 = 一个 `Sprite2D`（`hframes` = 帧数）+ 脚本推进 `frame`，播完 `queue_free`；
##   · **pvfx 网格序列帧**（`data/assets/effects/pvfx/`，8 列行优先 + manifest.json）：
##     同样用 `Sprite2D`，`hframes = 8 / vframes = ceil(帧数/8)` + `frame_coords` 推进；
##     manifest 驱动（逐帧时长 / pivot）。见 `VfxRegistry` / VFX-CONTRACT.md。
##
## 这个节点是世界层（跟着相机抖），自身 `z_index = 2000`（在棋子之上，与 HpOverlay 同档）。
## 它是**唯一的特效宿主**：一次性特效与附着在棋子上的 loop 特效都在这里按需 spawn 实例。

## 六款刀光：贴图 + 帧数（单帧宽 = 贴图宽 / 帧数，见 data/README.md 的规格表）。
## 当前默认只用 ULTIMATE；其余留给技能 / 元素按款接（用户 2026-12-18 决定：六款全入库备用）。
enum SlashStyle { FIRE, WATER, ULTIMATE, DOUBLE_WIND, LIGHTNING, POISONOUS }

const SLASH_STYLES := {
	SlashStyle.FIRE: {"texture": preload("res://data/assets/effects/slash_fire.png"), "frames": 12},
	SlashStyle.WATER: {"texture": preload("res://data/assets/effects/slash_water.png"), "frames": 12},
	SlashStyle.ULTIMATE: {"texture": preload("res://data/assets/effects/slash_ultimate.png"), "frames": 20},
	SlashStyle.DOUBLE_WIND: {"texture": preload("res://data/assets/effects/slash_double_wind.png"), "frames": 18},
	SlashStyle.LIGHTNING: {"texture": preload("res://data/assets/effects/slash_lightning.png"), "frames": 12},
	SlashStyle.POISONOUS: {"texture": preload("res://data/assets/effects/slash_poisonous.png"), "frames": 24},
}

@export_group("刀光（造成伤害）")
## 默认款式：碰撞与 ZOC 当前都放这一款；以后技能 / 元素按需要传别的 `SlashStyle`。
@export var slash_style: SlashStyle = SlashStyle.FIRE
@export_range(1.0, 60.0, 1.0) var slash_fps: float = 24.0
@export var slash_scale: float = 1.0
## 贴图默认朝向（0 = 向右）与「攻击方向」之间的修正角 —— 编辑器里试出来的手感值。
@export_range(-180.0, 180.0, 1.0) var slash_rotation_offset_deg: float = 0.0

@export_group("爆炸（受击：0 血 / 进待结算池）")
@export var explosion_texture: Texture2D = preload("res://data/assets/effects/explosion.png")
@export var explosion_frames: int = 9
@export_range(1.0, 60.0, 1.0) var explosion_fps: float = 18.0
@export var explosion_scale: float = 0.6
## 爆炸素材是像素画（Tiny Swords），最近邻采样才不发糊；刀光素材是平滑手绘，走项目默认。
@export var explosion_nearest_filter: bool = true

@export_group("卡牌效果（C3 动效契约，2026-12-31）")
## 卡牌效果特效（pvfx 网格素材）的整体缩放倍数：实际缩放 = 本值 × 配方里的 scale（VfxRegistry）
@export_range(0.1, 8.0, 0.05) var card_vfx_scale: float = 1.0

## 正在播的特效：{node, t, fps, frames, cols, loop, follow, follow_offset, key}
##   cols = 0：单行条带（`frame` 推进）；cols > 0：网格（`frame_coords` 推进，cols = 列数）
##   loop = true：循环播（附着型，直到 detach / clear）；follow != null：每帧跟到目标棋子视觉中心
## 只在 spawn / 播完 / detach 时增删；同时在播的通常只有个位数条。
var _live: Array[Dictionary] = []


func _ready() -> void:
	set_process(false) # 没特效时零开销


## 从 from_pos（攻击者视觉中心）到 to_pos（受击者视觉中心）放一道刀光。
## 刀光落在 **to_pos**，按攻击方向旋转。返回生成的 Sprite2D（探针用；不需要可忽略）。
## style < 0 = 用导出的默认款式。
func play_slash(from_pos: Vector2, to_pos: Vector2, style: int = -1) -> Sprite2D:
	var st: int = slash_style if style < 0 else style
	if not SLASH_STYLES.has(st):
		st = SlashStyle.ULTIMATE
	var info: Dictionary = SLASH_STYLES[st]
	var dir := to_pos - from_pos
	var rot := dir.angle() if dir.length_squared() > 0.001 else 0.0
	rot += deg_to_rad(slash_rotation_offset_deg)
	return _spawn(info["texture"], info["frames"], to_pos, rot, slash_scale, slash_fps, false)


## 在 at（受击者视觉中心）放一次爆炸。
func play_explosion(at: Vector2) -> Sprite2D:
	return _spawn(explosion_texture, explosion_frames, at, 0.0, explosion_scale,
			explosion_fps, explosion_nearest_filter)


## 用 pvfx 网格规格（`VfxRegistry.load_sheet` 的返回值）在 at 播一次**一次性**特效。
## pivot 对齐到 at（sprite.offset 抵消 canvas 中心与 pivot 的差）；像素素材走最近邻。
func play_sheet(spec: Dictionary, at: Vector2, scale_mul: float = 1.0) -> Sprite2D:
	if spec.is_empty():
		return null
	var tex: Texture2D = spec.get("texture") as Texture2D
	var frames: int = int(spec.get("frames", 0))
	if tex == null or frames <= 0:
		return null
	var size: Vector2 = spec.get("size", Vector2.ZERO)
	var pivot: Vector2 = spec.get("pivot", size * 0.5)
	var sc: float = card_vfx_scale * scale_mul
	return _spawn(tex, frames, at, 0.0, sc, float(spec.get("fps", 12.0)), true,
			int(spec.get("cols", 0)), size * 0.5 - pivot, false)


## 附着在目标棋子上的**循环**特效（例如 inspire 的强化光环）：每帧跟到目标视觉中心 + offset，
## 直到 `detach(key)`（例如 stat_reverted 按 modifier_id 移除）或 `clear()`。
func attach_sheet(spec: Dictionary, target: Node2D, key: StringName, scale_mul: float = 1.0,
		offset: Vector2 = Vector2.ZERO) -> Sprite2D:
	if spec.is_empty() or target == null or not is_instance_valid(target):
		return null
	var tex: Texture2D = spec.get("texture") as Texture2D
	var frames: int = int(spec.get("frames", 0))
	if tex == null or frames <= 0:
		return null
	if key != &"":
		detach(key) # 同一 key 重挂：先撤旧的（同一 modifier 不会双份）
	var size: Vector2 = spec.get("size", Vector2.ZERO)
	var pivot: Vector2 = spec.get("pivot", size * 0.5)
	var sc: float = card_vfx_scale * scale_mul
	var s := _spawn(tex, frames, _anchor_of(target), 0.0, sc, float(spec.get("fps", 12.0)), true,
			int(spec.get("cols", 0)), size * 0.5 - pivot, true, target, offset, key)
	if s != null:
		_follow(s, target, offset)
	return s


## 移除附着型特效（按 key）。
func detach(key: StringName) -> void:
	var i := _live.size() - 1
	while i >= 0:
		var e: Dictionary = _live[i]
		if StringName(e.get("key", &"")) == key:
			var s: Node = e.get("node") as Node
			if is_instance_valid(s):
				s.queue_free()
			_live.remove_at(i)
		i -= 1
	if _live.is_empty():
		set_process(false)


## 清掉所有正在播的特效（重置对局时用，免得旧一局的刀光飘进新一局）。
func clear() -> void:
	for e in _live:
		var n: Node = e["node"] as Node
		if is_instance_valid(n):
			n.queue_free()
	_live.clear()
	set_process(false)


## 当前在播条数（探针用）。
func live_count() -> int:
	return _live.size()


## 当前附着型（loop）特效条数（探针用）。
func attached_count() -> int:
	var n := 0
	for e in _live:
		if bool(e.get("loop", false)):
			n += 1
	return n


func _spawn(tex: Texture2D, frames: int, pos: Vector2, rot: float, sc: float, fps: float,
		nearest: bool, cols: int = 0, offset: Vector2 = Vector2.ZERO, loop: bool = false,
		follow: Node2D = null, follow_offset: Vector2 = Vector2.ZERO,
		key: StringName = &"") -> Sprite2D:
	if tex == null or frames <= 0:
		return null
	var s := Sprite2D.new()
	s.texture = tex
	if cols > 0:
		s.hframes = cols
		s.vframes = int(ceil(float(frames) / float(cols)))
		s.frame_coords = Vector2i.ZERO
	else:
		s.hframes = maxi(frames, 1)
		s.frame = 0
	s.offset = offset
	s.position = pos
	s.rotation = rot
	s.scale = Vector2(sc, sc)
	if nearest:
		s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(s)
	_live.append({
		"node": s, "t": 0.0, "fps": fps, "frames": frames, "cols": cols,
		"loop": loop, "follow": follow, "follow_offset": follow_offset, "key": key,
	})
	set_process(true)
	return s


## 推进一帧：单行条带用 `frame`，网格用 `frame_coords`（8 列行优先）。
func _apply_frame(s: Sprite2D, f: int, cols: int) -> void:
	if cols > 0:
		s.frame_coords = Vector2i(f % cols, f / cols)
	else:
		s.frame = f


## 附着型特效的锚点：棋子有 `visual_center()` 用它，否则退回节点位置。
func _anchor_of(target: Node2D) -> Vector2:
	if target.has_method(&"visual_center"):
		var c: Variant = target.call(&"visual_center")
		if c is Vector2:
			return c
	return target.global_position


func _follow(s: Sprite2D, target: Node2D, offset: Vector2) -> void:
	s.global_position = _anchor_of(target) + offset


func _process(delta: float) -> void:
	if _live.is_empty():
		set_process(false)
		return
	var i := _live.size() - 1
	while i >= 0:
		var e: Dictionary = _live[i]
		var s: Sprite2D = e["node"] as Sprite2D
		if not is_instance_valid(s):
			_live.remove_at(i)
			i -= 1
			continue
		var fps: float = maxf(float(e["fps"]), 0.001)
		var frames: int = int(e["frames"])
		var cols: int = int(e.get("cols", 0))
		var loop: bool = bool(e.get("loop", false))
		var follow: Node2D = e.get("follow") as Node2D
		if follow != null and not is_instance_valid(follow):
			s.queue_free()
			_live.remove_at(i)
			i -= 1
			continue
		var dur: float = float(frames) / fps
		var t: float = float(e["t"]) + delta
		if t >= dur and not loop:
			s.queue_free()
			_live.remove_at(i)
			i -= 1
			continue
		if loop:
			t = fmod(t, dur)
		e["t"] = t
		_apply_frame(s, mini(int(t * fps), frames - 1), cols)
		if follow != null:
			_follow(s, follow, e.get("follow_offset", Vector2.ZERO))
		i -= 1
	if _live.is_empty():
		set_process(false)
