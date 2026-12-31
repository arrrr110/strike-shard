class_name Presenter
extends RefCounted

## 演出表：订阅事件 → 同步调用 `Vfx` / `ShakeCamera` 原语（收编原先 GameFlow 的临时直连）。
##
## 只读事件：不改状态、不回查规则；`_vfx` / `_camera` 缺席或失效时静默跳过
##（表现不该拦住规则）。卡牌 `presentation_key` 也是在这里查表 ——
## 演出键没有对应配方 / 缺资产 → 静默忽略，不影响结算。
##
## 2026-12-31 起接入「卡牌效果动效契约」（`VfxRegistry` / VFX-CONTRACT.md）：
##   · 卡牌 result 事件（damage_applied / hp_healed / stat_changed）沿 `cause` 链回溯到
##     `card_played.presentation_key` → 查配方 → 一次性（payload.at 处播）/ 附着型（贴 targets[0] 棋子）；
##   · `stat_reverted` 按 `modifier_id` 移除附着型特效（回合结束的 inspire 光环）。
##   没 key / 没配方 / 缺素材 → 静默跳过（零长度，规则照跑）。

var _vfx: Vfx = null
var _camera: ShakeCamera = null
## 稳定棋子 id → 棋子节点（附着型特效要跟着棋子走）；由 GameFlow 注入。
var _piece_of: Callable = Callable()


func setup(vfx: Vfx, camera: ShakeCamera, piece_of: Callable = Callable()) -> void:
	_vfx = vfx
	_camera = camera
	_piece_of = piece_of


## 每个事件从 GameFlow.emit_event() 同步走到这里（按发射顺序）。
func present(e: GameEvent) -> void:
	if e == null:
		return
	match e.type:
		&"cue":
			_cue(StringName(e.payload.get("key", &"")), e.payload)
		&"hp_zero_reached", &"pending_routed":
			# 爆炸 = 「受到伤害」的表演：只在 0 血 / 伤害进待结算池时播（落点快照在 payload.at）
			_play_explosion(e.payload.get("at", Vector2.ZERO))
		&"card_played":
			var key: StringName = e.payload.get("presentation_key", &"")
			if key != &"":
				_cue(key, e.payload)
		&"damage_applied", &"hp_healed", &"stat_changed":
			_present_card_result(e)
		&"stat_reverted":
			_detach_card_effect(e)


# ---------- 卡牌效果动效契约（C3 收口项，2026-12-31） ----------

## 卡牌 result 事件 → 沿 cause 链找 `card_played.presentation_key` → VfxRegistry 配方 → 播。
func _present_card_result(e: GameEvent) -> void:
	var key := _card_key_of(e)
	if key == &"":
		return
	var recipe: Dictionary = VfxRegistry.recipe(key)
	if recipe.is_empty() or StringName(recipe.get("event", &"")) != e.type:
		return
	if _vfx == null or not is_instance_valid(_vfx):
		return
	var spec: Dictionary = VfxRegistry.load_sheet(String(recipe.get("manifest", "")))
	if spec.is_empty():
		return
	var scale_mul: float = float(recipe.get("scale", 1.0))
	var offset: Vector2 = recipe.get("offset", Vector2.ZERO)
	match StringName(recipe.get("kind", &"oneshot")):
		&"attached":
			if e.targets.is_empty() or not _piece_of.is_valid():
				return
			var piece: Node2D = _piece_of.call(e.targets[0]) as Node2D
			if piece == null or not is_instance_valid(piece):
				return
			var mod_id: StringName = StringName(e.payload.get("modifier_id", &""))
			if mod_id == &"":
				return
			_vfx.attach_sheet(spec, piece, mod_id, scale_mul, offset)
		_:
			var at: Vector2 = e.payload.get("at", Vector2.ZERO)
			_vfx.play_sheet(spec, at + offset, scale_mul)


## 沿 `cause` 链回溯到 `card_played`，取它的 `presentation_key`；找不到（碰撞 / ZOC 伤害等）= &""。
func _card_key_of(e: GameEvent) -> StringName:
	var cur: GameEvent = e
	var guard := 0
	while cur != null and guard < 8:
		if cur.type == &"card_played":
			return StringName(cur.payload.get("presentation_key", &""))
		cur = cur.cause
		guard += 1
	return &""


## stat_reverted（例如 inspire 到期）→ 按 modifier_id 撤掉对应的附着型特效。
func _detach_card_effect(e: GameEvent) -> void:
	var mod_id: StringName = StringName(e.payload.get("modifier_id", &""))
	if mod_id == &"" or _vfx == null or not is_instance_valid(_vfx):
		return
	_vfx.detach(mod_id)


func _cue(key: StringName, data: Dictionary) -> void:
	match key:
		&"slash":
			_play_slash(data.get("from", Vector2.ZERO), data.get("to", Vector2.ZERO))
		&"explosion":
			_play_explosion(data.get("at", Vector2.ZERO))
		&"shake":
			_shake(int(data.get("amount", 0)))
		_:
			pass # 未接配方的演出键：不影响结算（卡牌 presentation_key 走 VfxRegistry）


func _play_slash(from: Vector2, to: Vector2) -> void:
	if _vfx == null or not is_instance_valid(_vfx):
		return
	_vfx.play_slash(from, to)


func _play_explosion(at: Vector2) -> void:
	if _vfx == null or not is_instance_valid(_vfx):
		return
	_vfx.play_explosion(at)


func _shake(amount: int) -> void:
	if amount <= 0:
		return
	if _camera == null or not is_instance_valid(_camera):
		return
	_camera.shake_for_damage(amount)
