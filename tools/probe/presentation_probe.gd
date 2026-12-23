extends SceneTree

## 角色表现层探针（2026-12-18）：辉光三态 / 悬停上浮 / 点击与悬停范围 / y 层级。
##
## 不依赖棋盘摆法：棋子从 pieces 组取；测试点用棋子自己的贴图/底座实时算。
## headless 没有真鼠标——关掉 TurnController 的 _process 后，由探针直接喂坐标调
## `update_visual_state(mouse)`（和 _process 里调的是同一个函数）。

const Lib = preload("probe_lib.gd")
const MAIN := "res://sences/main.tscn"
const FAR := Vector2(-9999.0, -9999.0)

var _scene: Node = null
var _flow: Node = null
var _turn: Node = null
var _f := 0
var _now := 0.0
var _step := 0
var _step_at := 0.0
var _started := false
var _fails: Array[String] = []

var _mine: Array = []
var _foes: Array = []
var _actor: RigidBody2D = null
var _actor_pos := Vector2.ZERO
var _hover_point := Vector2.ZERO
var _skipped_mulligan := false


func _initialize() -> void:
	_scene = load(MAIN).instantiate()
	root.add_child(_scene)
	_flow = _scene.get_node("GameFlow")
	_turn = _scene.get_node("TurnController")
	print("== 角色表现层探针 ==")


func _process(delta: float) -> bool:
	_f += 1
	_now += delta
	if _f < 3:
		return false
	if not _started:
		_started = true
		_turn.set_process(false) # 探针自己喂鼠标坐标
	return _advance()


func _enter(s: int) -> void:
	_step = s
	_step_at = _now


func _advance() -> bool:
	match _step:
		0:
			if not _skipped_mulligan:
				_skipped_mulligan = true
				_flow.call("debug_skip_mulligan", 0) # C4：跳过选牌期（强制我方先手）
			if _flow.phase != 1 or not bool(_flow.call("can_operate_pieces")):
				if _now - _step_at > 10.0:
					_check(false, "10 秒内没进可操作的 PLAYER_TURN（阶段 %d）" % int(_flow.phase))
					_report()
					return true
				return false
			_run_static_checks()
			_enter(1)
		1:
			if _now - _step_at < 0.6:
				return false
			_check_hover_up()
			_enter(2)
		2:
			if _now - _step_at < 0.8:
				return false
			_check_hover_down()
			_begin_hover_rotated()
			_enter(3)
		3:
			if _now - _step_at < 0.6:
				return false
			_check_hover_rotated()
			_report()
			return true
	return false


func _check(ok: bool, what: String) -> void:
	print(("  [ok]   " if ok else "  [FAIL] ") + what)
	if not ok:
		_fails.append(what)


func _art_point(p: Node) -> Vector2:
	var sprite := p.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	return sprite.global_position if sprite != null else (p as Node2D).global_position


func _run_static_checks() -> void:
	var sides := Lib.pieces_by_side(self)
	_mine = sides[0]
	_foes = sides[1]
	_check(_mine.size() >= 1 and _foes.size() >= 1, "场景里有敌我棋子")
	if _mine.is_empty() or _foes.is_empty():
		return
	_actor = _mine[0] as RigidBody2D
	_actor_pos = _actor.global_position

	print("\n-- 组件与材质 --")
	var vis_ok := true
	for p in _mine + _foes:
		if p.get_node_or_null("PieceVisual") == null or p.get("aura_material") == null:
			vis_ok = false
	_check(vis_ok, "所有棋子都有 PieceVisual 与 aura 材质（敌我都能亮辉光）")

	print("\n-- 角色贴图 + 底座可点 --")
	var art := _art_point(_actor)
	var saved_pick: float = float(_actor.get("pick_radius"))
	_actor.set("pick_radius", 0.0) # 关掉旧圆，单独验贴图矩形 + 底座椭圆
	var base_node := _actor.get_node_or_null("base") as Node2D
	var base_center: Vector2 = base_node.global_position if base_node != null else _actor.global_position
	_check(_actor.hit_test(art), "角色贴图区域可点中")
	_check(_actor.hit_test(base_center + Vector2(16.0, 10.0)), "底座区域可点中")
	_check(not _actor.hit_test(_actor.global_position + Vector2(0.0, 60.0)), "远离棋子不命中")
	_actor.set("pick_radius", saved_pick)

	print("\n-- y 层级：y 越大越靠前 --")
	var z_formula_ok := true
	for p in _mine + _foes:
		if int(p.z_index) != int(round(p.global_position.y * 4.0)):
			z_formula_ok = false
	_check(z_formula_ok, "棋子 z_index 按 y 排序（z = round(y × 4)）")
	var sorted: Array = (_mine + _foes).duplicate()
	sorted.sort_custom(func(a, b): return a.global_position.y < b.global_position.y)
	if sorted.size() >= 2:
		var top = sorted[0]
		var bottom = sorted[sorted.size() - 1]
		_check(top.global_position.y < bottom.global_position.y and int(top.z_index) < int(bottom.z_index),
				"y 更大的棋子 z_index 更大（下方压住上方）")

	print("\n-- 辉光：未选中 --")
	_turn.call("update_visual_state", FAR)
	for p in _mine:
		_check(int(p.call("get_glow")) == PieceVisual.Glow.SELECTABLE,
				"我方 %s = 绿（可选择）" % p.name)
	for p in _foes:
		_check(int(p.call("get_glow")) == PieceVisual.Glow.NONE,
				"敌方 %s = 无辉光" % p.name)
	_check(_turn.get("_hovered_piece") == null, "鼠标在空处没有悬停")
	var mat = _actor.get("aura_material") as ShaderMaterial
	_check(mat != null and (mat.get_shader_parameter(&"aura_color") as Color)
			.is_equal_approx(_actor.get("glow_color_selectable")),
			"绿色辉光 uniform 颜色 = glow_color_selectable")
	_check(mat != null and float(mat.get_shader_parameter(&"aura_width")) > 0.0,
			"绿色辉光宽度 > 0")

	print("\n-- 敌方不可点选 --")
	_turn.call("handle_left_press", _art_point(_foes[0]))
	_check(_turn.get("selected_piece") == null, "点敌方棋子不进入选中")
	_check(int(_turn.get("aim_state")) == 0, "瞄准状态保持 NONE")
	_turn.call("update_visual_state", FAR)

	print("\n-- 选中我方：黄 + 敌方全体红 --")
	_turn.call("handle_left_press", art)
	_check(_turn.get("selected_piece") == _actor, "点我方贴图可选中")
	_turn.call("update_visual_state", FAR)
	_check(int(_actor.call("get_glow")) == PieceVisual.Glow.SELECTED, "选中棋子 = 黄")
	_check(mat != null and (mat.get_shader_parameter(&"aura_color") as Color)
			.is_equal_approx(_actor.get("glow_color_selected")),
			"选中辉光 uniform 颜色 = glow_color_selected")
	for p in _foes:
		_check(int(p.call("get_glow")) == PieceVisual.Glow.TARGET, "敌方 %s = 红" % p.name)
	var foe_mat = _foes[0].get("aura_material") as ShaderMaterial
	_check(foe_mat != null and (foe_mat.get_shader_parameter(&"aura_color") as Color)
			.is_equal_approx(_foes[0].get("glow_color_target")),
			"敌方辉光 uniform 颜色 = glow_color_target")
	for p in _mine:
		if p != _actor:
			_check(int(p.call("get_glow")) == PieceVisual.Glow.NONE,
					"其他我方 %s 不亮绿" % p.name)
	if _mine.size() > 1:
		_turn.call("update_visual_state", _art_point(_mine[1]))
		_check(_turn.get("_hovered_piece") == null, "瞄准期间不悬停")
		_turn.call("update_visual_state", FAR)

	print("\n-- 退出选中：敌方红色取消、我方回绿 --")
	_turn.call("handle_right_press", FAR) # ADJUST -> clear_selection
	_check(_turn.get("selected_piece") == null, "右键退出选中")
	_turn.call("update_visual_state", FAR)
	for p in _foes:
		_check(int(p.call("get_glow")) == PieceVisual.Glow.NONE,
				"退出选中后敌方 %s 红取消" % p.name)
	for p in _mine:
		_check(int(p.call("get_glow")) == PieceVisual.Glow.SELECTABLE,
				"我方 %s 回绿" % p.name)

	print("\n-- 鼠标悬停：只响应我方绿色角色 --")
	_hover_point = _art_point(_actor)
	_turn.call("update_visual_state", _hover_point)
	_check(_turn.get("_hovered_piece") == _actor, "鼠标 cover 我方绿色角色 → 悬停")
	var av := _actor.get_node_or_null("PieceVisual")
	_check(av != null and bool(av.get("hovered")), "悬停标记已置上")
	_turn.call("update_visual_state", _art_point(_foes[0]))
	_check(_turn.get("_hovered_piece") == null, "敌方角色不触发悬停")
	_turn.call("update_visual_state", _hover_point)


func _check_hover_up() -> void:
	print("\n-- 悬停上浮（有过渡，不碰物理）--")
	var av := _actor.get_node_or_null("PieceVisual")
	var lift: float = float(av.get("hover_lift")) if av != null else 0.0
	_check(lift > 2.0, "悬停后贴图上浮已升起（%.2f px）" % lift)
	_check(_actor.global_position.is_equal_approx(_actor_pos), "上浮不碰物理（碰撞体位置不变）")
	var sprite := _actor.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	if av != null and sprite != null:
		var base_pos: Vector2 = av.get("_sprite_base_position")
		_check(sprite.position.y < base_pos.y - 1.0, "贴图节点 y 已抬高")
	# 底座区域也能触发悬停
	var base_node := _actor.get_node_or_null("base") as Node2D
	if base_node != null:
		var saved_pick: float = float(_actor.get("pick_radius"))
		_actor.set("pick_radius", 0.0)
		_turn.call("update_visual_state", base_node.global_position + Vector2(16.0, 10.0))
		_check(_turn.get("_hovered_piece") == _actor, "鼠标 cover 底座也可激活悬停")
		_actor.set("pick_radius", saved_pick)
	_turn.call("update_visual_state", FAR)


func _check_hover_down() -> void:
	print("\n-- 鼠标移开：上浮复原 --")
	var av := _actor.get_node_or_null("PieceVisual")
	var lift: float = float(av.get("hover_lift")) if av != null else 99.0
	_check(lift < 0.05, "鼠标移开后上浮复原（%.3f px）" % lift)
	var sprite := _actor.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	if av != null and sprite != null:
		var base_pos: Vector2 = av.get("_sprite_base_position")
		_check(absf(sprite.position.y - base_pos.y) < 0.05, "贴图节点 y 回到原位")


## 碰撞后刚体带着残余自转（_piece.rotation != 0）—— 悬停上浮必须是**世界向上**，
## 不能被刚体自转带歪（2026-12-18 回归：上浮曾被带成右下移动）。
func _begin_hover_rotated() -> void:
	_actor.rotation = 1.1
	_turn.call("update_visual_state", _hover_point)


func _check_hover_rotated() -> void:
	print("\n-- 刚体带自转时悬停仍向上浮（不跟自转方向歪）--")
	var av := _actor.get_node_or_null("PieceVisual")
	var sprite := _actor.get_node_or_null("AnimatedSprite2D") as AnimatedSprite2D
	var lift: float = float(av.get("hover_lift")) if av != null else 0.0
	_check(lift > 2.0, "自转 %.2f rad 时悬停上浮已升起（%.2f px）" % [_actor.rotation, lift])
	_check(_actor.global_position.is_equal_approx(_actor_pos), "自转 + 上浮都不碰物理")
	if av != null and sprite != null:
		var base_pos: Vector2 = av.get("_sprite_base_position")
		# 世界坐标里：相对「棋子 + 贴图基座」只应向上移，x 不该偏
		var world_delta: Vector2 = sprite.global_position - (_actor.global_position + base_pos)
		_check(absf(world_delta.x) < 0.05, "上浮不向侧面偏（dx = %.3f px）" % world_delta.x)
		_check(world_delta.y < -1.0, "上浮方向是世界向上（dy = %.2f px）" % world_delta.y)
	_actor.rotation = 0.0
	_turn.call("update_visual_state", FAR)


func _report() -> void:
	print("\n== 结果：%d 项失败 ==" % _fails.size())
	for f in _fails:
		print("  FAIL: " + f)
	if _fails.is_empty():
		print("  角色表现层链路完好。")
	quit(1 if _fails.size() > 0 else 0)
