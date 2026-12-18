extends Node2D

## 血量显示（**调试级，不是最终 UI**）：
## 在每枚棋子头上画血量与类型，并画出此刻行动那一方的控制域圆。
##
## 为什么用 `_draw` 而不是给每枚棋子挂一个 `Label`：
##   棋子是刚体，会自转；挂在它下面的 Label 会跟着转，要再写一份抵消旋转的逻辑。
##   这个节点挂在 `main` 下（不在棋盘容器里），用世界坐标画，不受刚体旋转影响，
##   而且不必改 `player.tscn` / `mob.tscn`。
##
## 代价：设计期在编辑器里看不到它，只有运行起来才画。最终的血条 / 头像框
## 属于美术与布局工作，由用户在编辑器里做 —— 那时把这个节点删掉即可。

const PIECE_GROUP := &"pieces"

## 字号
@export var font_size: int = 16
## 血量文字相对棋子中心的偏移（向上为负）
@export var piece_label_offset := Vector2(0, -26)
## 是否画控制域圆。**没有它玩家看不见 ZOC，"围攻"就没法规划** ——
## 这跟"看不见的系统"是同一条教训。最终形态（做进美术、或做成地面高亮）归用户。
@export var draw_zoc: bool = true
## 是否画头顶的调试数字（ATK / 血量 / 角色名）。底座数值图标 + 数字上线后默认关，
## 免得两套数字叠在一起；调试需要时在编辑器里勾上。
@export var draw_piece_stats: bool = false
## Debug-lite：在行动角色 ZOC 内的每个敌方头顶画「×覆盖数」。由 DebugPanel 切换。
@export var show_coverer_counts: bool = false

## 归属方血量面板**不在这里画** —— 它是屏幕上的 UI，而本节点画在世界坐标里。
## 加了相机之后，世界坐标的东西会跟着抖动、UI 不该跟着。所以它挪到了
## `main.tscn` 的 `UI`（CanvasLayer）下的 `OwnerHp` 标签里。

var _font: Font
var _game_flow: Node = null


func _ready() -> void:
	_font = ThemeDB.fallback_font
	z_index = 2000 # 保证画在棋子之上（棋子按 y 排 z_index，最高约 1600：见 PieceVisual.tick）
	_game_flow = get_tree().get_first_node_in_group(&"game_flow")
	# Debug-lite 面板：只在 debug 构建、非 headless 时创建。
	# 脚本无条件 load 一次，让 headless 探针也能抓到语法错误；但不实例化。
	var debug_script := load("res://scripts/debug_panel.gd")
	if debug_script != null and OS.is_debug_build() \
			and DisplayServer.get_name() != "headless":
		var panel: CanvasLayer = debug_script.new()
		add_child(panel)


func _process(_delta: float) -> void:
	queue_redraw() # 棋子在动，每帧重画


func _draw() -> void:
	if _font == null:
		return
	if draw_zoc:
		_draw_zoc()
	if show_coverer_counts:
		_draw_coverer_counts()
	if draw_piece_stats:
		_draw_piece_hp()


## 画出**此刻行动那一方**的控制域圆。行动角色的那个画亮一些 ——
## ZOC 结算就是从它的控制域出发挑目标的。
func _draw_zoc() -> void:
	if _game_flow == null or not is_instance_valid(_game_flow):
		_game_flow = get_tree().get_first_node_in_group(&"game_flow")
		if _game_flow == null:
			return
	var who: int = _game_flow.active_owner_id()
	var actor: Node2D = _game_flow.actor_piece()
	for node in get_tree().get_nodes_in_group(PIECE_GROUP):
		var piece := node as RigidBody2D
		if piece == null or not is_instance_valid(piece) or piece.owner_id != who:
			continue
		var is_actor: bool = piece == actor
		var col := Color(0.35, 0.75, 1.0, 0.55) if is_actor else Color(0.35, 0.75, 1.0, 0.20)
		draw_arc(piece.global_position, piece.zoc_radius, 0.0, TAU, 64, col,
				1.5 if is_actor else 1.0, true)

	# 本次检测到的 ZOC 目标：套一个醒目的环，让"检测"这一步看得见
	var target: RigidBody2D = _game_flow.zoc_target()
	if target != null and is_instance_valid(target):
		draw_arc(target.global_position, target.body_radius + 6.0, 0.0, TAU, 48,
				Color(1.0, 0.85, 0.2, 0.9), 2.5, true)


## Debug-lite：行动角色 ZOC 内的每个敌方头顶画覆盖数（1/2/3 人）。
func _draw_coverer_counts() -> void:
	if _game_flow == null or not is_instance_valid(_game_flow):
		_game_flow = get_tree().get_first_node_in_group(&"game_flow")
		if _game_flow == null:
			return
	var actor: Node2D = _game_flow.actor_piece()
	if actor == null:
		return
	for node in get_tree().get_nodes_in_group(PIECE_GROUP):
		var e := node as RigidBody2D
		if e == null or not is_instance_valid(e) or e.owner_id == actor.owner_id:
			continue
		# 只标行动角色 ZOC 内的候选目标；行动角色以外的队友覆盖不参与选靶
		if actor.global_position.distance_to(e.global_position) > actor.zoc_radius + e.body_radius:
			continue
		var n: int = _game_flow.coverers_of(e).size()
		if n <= 0:
			continue
		var col := Color(0.85, 0.85, 0.85)
		if n >= 3:
			col = Color(1.0, 0.45, 0.25) # 三子围攻
		elif n == 2:
			col = Color(1.0, 0.85, 0.3)  # 夹击
		_draw_centered("×%d" % n,
				e.global_position + Vector2(26.0, piece_label_offset.y), col)


func _draw_piece_hp() -> void:
	for node in get_tree().get_nodes_in_group(PIECE_GROUP):
		var piece := node as RigidBody2D
		if piece == null or not is_instance_valid(piece):
			continue

		var hp: int = piece.hp
		var max_hp: int = piece.max_hp
		# 只显示当前血量，不显示上限（用户要求）
		var label := "0" if hp <= 0 else str(hp)
		var color := Color(0.92, 0.92, 0.92)
		if hp <= 0:
			color = Color(1.0, 0.35, 0.35) # 0 血：显眼地标出来
		elif float(hp) <= float(max_hp) * 0.34:
			color = Color(1.0, 0.78, 0.3)

		var pos: Vector2 = piece.global_position + piece_label_offset
		# 第一行：类型 + 攻击力。颜色**跟着血量走**（用户要求"和血量一致"），
		# 所以 0 血时两行一起变红，低血时一起变黄。
		var tag := "ATK %d" % piece.atk
		_draw_centered(tag, pos - Vector2(0.0, font_size + 2.0), color)
		# 第二行：血量
		_draw_centered(label, pos, color)
		# M1 调试辅助：有 CharacterDef 时在头顶多画一行名字（最终 UI 会替换）。
		if piece.get("character_def") != null and piece.has_method(&"character_name"):
			var cname := String(piece.call(&"character_name"))
			if cname != "":
				_draw_centered(cname, pos - Vector2(0.0, (font_size + 2.0) * 2.0), color)


## 以 x 为中心画一行字
func _draw_centered(text: String, pos: Vector2, color: Color) -> void:
	var w: float = _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	draw_string(_font, pos - Vector2(w * 0.5, 0.0), text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
