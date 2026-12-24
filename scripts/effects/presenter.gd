class_name Presenter
extends RefCounted

## 演出表：订阅事件 → 同步调用 `Vfx` / `ShakeCamera` 原语（收编原先 GameFlow 的临时直连）。
##
## 只读事件：不改状态、不回查规则；`_vfx` / `_camera` 缺席或失效时静默跳过
##（表现不该拦住规则）。卡牌 `presentation_key` 也是在这里查表 ——
## 演出键没有对应配方 / 缺资产 → 静默忽略，不影响结算。

var _vfx: Vfx = null
var _camera: ShakeCamera = null


func setup(vfx: Vfx, camera: ShakeCamera) -> void:
	_vfx = vfx
	_camera = camera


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


func _cue(key: StringName, data: Dictionary) -> void:
	match key:
		&"slash":
			_play_slash(data.get("from", Vector2.ZERO), data.get("to", Vector2.ZERO))
		&"explosion":
			_play_explosion(data.get("at", Vector2.ZERO))
		&"shake":
			_shake(int(data.get("amount", 0)))
		_:
			pass # 未接配方的演出键：不影响结算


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
