class_name Vfx
extends Node2D

## 结算特效（刀光 / 爆炸）—— **纯表现**：不碰物理、不进 `is_presenting()`、不拦阶段机。
## 由 `game_flow.gd` 直连调用（和屏幕抖动同一层级；时间线仍未实现，见
## design/50-presentation/PRD.md 与 timeline-and-markers.md 的「临时直连」节）。
##
## 素材是**水平条带序列帧**（`data/assets/effects/`，规格见 data/README.md /
## tools/cut_effects.py）：每个特效 = 一个 `Sprite2D`（`hframes` = 帧数）+ 脚本推进
## `frame`，播完 `queue_free`。不用 AnimatedSprite2D / SpriteFrames：那需要为 7 条横条
## 手搓上百个 AtlasTexture；Sprite2D 的 hframes 天然就是我们要的分帧，且零 .tres 维护。
##
## 这个节点是世界层（跟着相机抖），自身 `z_index = 2000`（在棋子之上，与 HpOverlay 同档）。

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

## 正在播的一次性特效：{node: Sprite2D, t: float, fps: float, frames: int}
## 只在 spawn / 播完时增删；同时在播的通常只有个位数条。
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


func _spawn(tex: Texture2D, frames: int, pos: Vector2, rot: float, sc: float, fps: float,
		nearest: bool) -> Sprite2D:
	if tex == null or frames <= 0:
		return null
	var s := Sprite2D.new()
	s.texture = tex
	s.hframes = maxi(frames, 1)
	s.frame = 0
	s.position = pos
	s.rotation = rot
	s.scale = Vector2(sc, sc)
	if nearest:
		s.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	add_child(s)
	_live.append({"node": s, "t": 0.0, "fps": fps, "frames": frames})
	set_process(true)
	return s


func _process(delta: float) -> void:
	if _live.is_empty():
		set_process(false)
		return
	var i := _live.size() - 1
	while i >= 0:
		var e: Dictionary = _live[i]
		var s: Sprite2D = e["node"] as Sprite2D
		var fps: float = maxf(float(e["fps"]), 0.001)
		var frames: int = int(e["frames"])
		var t: float = float(e["t"]) + delta
		if not is_instance_valid(s) or t >= float(frames) / fps:
			if is_instance_valid(s):
				s.queue_free()
			_live.remove_at(i)
		else:
			e["t"] = t
			s.frame = mini(int(t * fps), frames - 1)
		i -= 1
	if _live.is_empty():
		set_process(false)
