extends Node2D

const ArenaData = preload("res://arena_data.gd")
const AIClientScript = preload("res://ai_client.gd")
const SettingsPanelScript = preload("res://settings_panel.gd")
const ChatPanelScript = preload("res://chat_panel.gd")

const VIEW_W: float = 1280.0
const VIEW_H: float = 600.0
const GRID_COLS: int = ArenaData.GRID_COLS
const GRID_ROWS: int = ArenaData.GRID_ROWS
const TILE_SIZE: float = 38.0
const MAP_SCALE: float = 0.76
const GRID_ORIGIN: Vector2 = Vector2(32.0, 86.0)
const PLAYFIELD_W: float = float(GRID_COLS) * TILE_SIZE
const PLAYFIELD_H: float = float(GRID_ROWS) * TILE_SIZE

# 顶部与底部按钮区域
var btn_settings: Rect2 = Rect2(476.0, 8.0, 76.0, 30.0)
var btn_chat: Rect2 = Rect2(558.0, 8.0, 88.0, 30.0)
var btn_speed: Rect2 = Rect2(652.0, 8.0, 78.0, 30.0)
var btn_restart: Rect2 = Rect2(736.0, 8.0, 64.0, 30.0)

var btn_buildings: Array[Rect2] = []
var btn_airstrike: Rect2 = Rect2(1148.0, 474.0, 118.0, 36.0)
var btn_units: Array[Rect2] = []
var btn_clear_queue: Rect2 = Rect2(812.0, 548.0, 108.0, 46.0)
var btn_commit: Rect2 = Rect2(930.0, 548.0, 336.0, 46.0)
var btn_upgrade: Rect2 = Rect2(812.0, 548.0, 220.0, 46.0)
var btn_sell: Rect2 = Rect2(1042.0, 548.0, 224.0, 46.0)

# 大厅/结算弹窗按钮
var btn_lobby_start: Rect2 = Rect2(462.0, 372.0, 170.0, 44.0)
var btn_lobby_settings: Rect2 = Rect2(648.0, 372.0, 170.0, 44.0)
var btn_brief_skip: Rect2 = Rect2(555.0, 378.0, 170.0, 38.0)

var ui_font: Font = null
var ai_client: Node = null
var settings_panel: CanvasLayer = null
var chat_panel: CanvasLayer = null
var chat_histories: Dictionary = {"blue": [], "red": []}

var building_defs: Array[Dictionary] = []
var unit_defs: Array[Dictionary] = []
var side_configs: Dictionary = {}

# 比赛状态："lobby" / "briefing" / "prep" / "battle" / "gameover"
var match_phase: String = "lobby"
var round_num: int = 0
var speed_mult: float = 1.0
var winner_side: String = ""

var side_gold: Dictionary = {"blue": ArenaData.START_GOLD, "red": ArenaData.START_GOLD}
var side_base_hp: Dictionary = {"blue": ArenaData.BASE_HP, "red": ArenaData.BASE_HP}
var side_ready: Dictionary = {"blue": false, "red": false}
var side_briefed: Dictionary = {"blue": false, "red": false}
var side_status: Dictionary = {"blue": "待命", "red": "待命"}
var side_thought: Dictionary = {"blue": "等待开局...", "red": "等待开局..."}
var side_airstrike_cd: Dictionary = {"blue": 1, "red": 1}
var side_airstrike_used_round: Dictionary = {"blue": false, "red": false}
var pending_airstrikes: Dictionary = {"blue": Vector2i(-1, -1), "red": Vector2i(-1, -1)}
var active_airstrikes: Array[Dictionary] = []
var side_stats: Dictionary = {
	"blue": {"kills": 0, "razed": 0, "lost_buildings": 0, "base_dmg_dealt": 0},
	"red": {"kills": 0, "razed": 0, "lost_buildings": 0, "base_dmg_dealt": 0},
}
var last_round_summary: Dictionary = {"blue": "首回合尚未交战", "red": "首回合尚未交战"}

var prep_launch_delay: float = 0.0
var spawn_queues: Dictionary = {"blue": [], "red": []}
var spawn_row_timers: Dictionary = {"blue": [], "red": []}
var prep_snapshot_buildings: Array[Dictionary] = []

# 手动操作状态
var active_human_side: String = "blue"
var selected_build_idx: int = 0
var selected_building_id: int = -1
var selected_spawn_row: int = 4
var hover_pos: Vector2 = Vector2(-100.0, -100.0)

# 实体列表
var next_building_id: int = 1
var next_unit_id: int = 1
var buildings: Array[Dictionary] = []
var units: Array[Dictionary] = []
var projectiles: Array[Dictionary] = []
var rings: Array[Dictionary] = []
var particles: Array[Dictionary] = []
var float_texts: Array[Dictionary] = []
var tracers: Array[Dictionary] = []

# 共享加权流场：flow_fields[defending_side][flow_kind] = Dictionary(Vector2i -> Vector2i)
var flow_fields: Dictionary = {
	"blue": {"agile": {}, "siege": {}},
	"red": {"agile": {}, "siege": {}},
}

var shake_timer: float = 0.0


func _ready() -> void:
	randomize()
	setup_font()
	setup_ui_rects()
	building_defs = ArenaData.get_building_defs()
	unit_defs = ArenaData.get_unit_defs()
	side_configs = AIClientScript.load_all_configs()

	ai_client = AIClientScript.new()
	add_child(ai_client)
	ai_client.test_finished.connect(_on_ai_test_finished)
	ai_client.briefing_finished.connect(_on_ai_briefing_finished)
	ai_client.decision_finished.connect(_on_ai_decision_finished)
	ai_client.chat_finished.connect(_on_ai_chat_finished)

	settings_panel = SettingsPanelScript.new()
	add_child(settings_panel)
	settings_panel.setup_ui(ui_font)
	settings_panel.settings_saved.connect(_on_settings_saved)
	settings_panel.test_requested.connect(_on_settings_test_requested)
	settings_panel.panel_closed.connect(func() -> void: queue_redraw())

	chat_panel = ChatPanelScript.new()
	add_child(chat_panel)
	chat_panel.setup_ui(ui_font)
	chat_panel.message_submitted.connect(_on_chat_message_submitted)
	chat_panel.history_cleared.connect(_on_chat_history_cleared)
	chat_panel.panel_closed.connect(func() -> void: queue_redraw())

	reset_arena_state()
	match_phase = "lobby"
	queue_redraw()


func setup_font() -> void:
	var sf := SystemFont.new()
	sf.font_names = PackedStringArray(["Microsoft YaHei", "SimHei"])
	sf.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
	ui_font = sf


func setup_ui_rects() -> void:
	btn_buildings.clear()
	var bw: float = 118.0
	var bh: float = 36.0
	var bgap: float = 8.0
	var bx0: float = 14.0
	var by0: float = 474.0
	for i in range(9):
		btn_buildings.append(Rect2(bx0 + float(i) * (bw + bgap), by0, bw, bh))
	btn_airstrike = Rect2(bx0 + 9.0 * (bw + bgap), by0, bw, bh)

	btn_units.clear()
	var uw: float = 124.0
	var uh: float = 46.0
	var ugap: float = 8.0
	var ux0: float = 14.0
	var uy0: float = 548.0
	for i in range(6):
		btn_units.append(Rect2(ux0 + float(i) * (uw + ugap), uy0, uw, uh))


func reset_arena_state() -> void:
	ai_client.cancel_all_requests()
	round_num = 0
	winner_side = ""
	side_gold = {"blue": ArenaData.START_GOLD, "red": ArenaData.START_GOLD}
	side_base_hp = {"blue": ArenaData.BASE_HP, "red": ArenaData.BASE_HP}
	side_ready = {"blue": false, "red": false}
	side_briefed = {"blue": false, "red": false}
	side_status = {"blue": "待命", "red": "待命"}
	side_thought = {"blue": "等待开局...", "red": "等待开局..."}
	side_airstrike_cd = {"blue": 1, "red": 1}
	side_airstrike_used_round = {"blue": false, "red": false}
	pending_airstrikes = {"blue": Vector2i(-1, -1), "red": Vector2i(-1, -1)}
	active_airstrikes.clear()
	side_stats = {
		"blue": {"kills": 0, "razed": 0, "lost_buildings": 0, "base_dmg_dealt": 0},
		"red": {"kills": 0, "razed": 0, "lost_buildings": 0, "base_dmg_dealt": 0},
	}
	last_round_summary = {"blue": "首回合尚未交战", "red": "首回合尚未交战"}
	prep_launch_delay = 0.0
	spawn_queues = {"blue": [], "red": []}
	_reset_spawn_row_timers(0.0)
	prep_snapshot_buildings.clear()

	selected_build_idx = 0
	selected_building_id = -1
	selected_spawn_row = 4
	next_building_id = 1
	next_unit_id = 1
	buildings.clear()
	units.clear()
	projectiles.clear()
	rings.clear()
	particles.clear()
	float_texts.clear()
	tracers.clear()
	shake_timer = 0.0
	rebuild_all_flow_fields()


func start_new_match() -> void:
	reset_arena_state()
	var any_api: bool = false
	for side in ["blue", "red"]:
		var ctrl: String = str(side_configs[side]["controller"])
		if ctrl == "api":
			any_api = true
			side_briefed[side] = false
			side_status[side] = "阅读规则中..."
			side_thought[side] = "正在接收《双边对垒规则说明书》..."
			ai_client.send_rules_briefing(side, side_configs[side], ArenaData.build_rules_manual(side))
		else:
			side_briefed[side] = true
			side_status[side] = "已就绪"
			side_thought[side] = "规则就绪，随时开战！"

	if any_api:
		match_phase = "briefing"
	else:
		begin_round_prep()
	queue_redraw()


func _on_settings_saved(configs: Dictionary, start_new: bool) -> void:
	side_configs = configs
	AIClientScript.save_all_configs(side_configs)
	if chat_panel != null:
		chat_panel.update_configs(side_configs)
	if start_new or match_phase == "lobby":
		if start_new:
			start_new_match()
	queue_redraw()


func _on_chat_history_cleared(side: String) -> void:
	chat_histories[side] = []


func _on_chat_message_submitted(side: String, user_text: String) -> void:
	var cfg: Dictionary = side_configs[side]
	var ctrl: String = str(cfg.get("controller", "local_ai"))
	var ai_name: String = str(cfg.get("name", "蓝方" if side == "blue" else "红方"))
	var ai_col: String = "#7dd3fc" if side == "blue" else "#fca5a5"
	chat_panel.append_line(side, "你", "#fde047", user_text)

	var hist: Array = chat_histories[side]
	hist.append({"speaker": "朋友", "text": user_text})
	if hist.size() > 16:
		hist.pop_front()

	if ctrl == "human":
		chat_panel.append_line(side, "系统", "#94a3b8", "当前阵营为玩家手动操作。请在【AI 设置】中将其切换为「外部大模型 API」或「内置本地 AI」后再聊天。")
		return

	if ctrl == "local_ai":
		var reply: String = _generate_local_ai_chat_reply(side, user_text)
		hist.append({"speaker": ai_name, "text": reply})
		chat_panel.append_line(side, ai_name, ai_col, reply)
		return

	# 外部大模型 API：仅传一句轻背景（不塞整堆战术 JSON），让对话像日常聊天一样自然
	chat_panel.set_busy(side, true)
	var prev_hist: Array = hist.slice(0, maxi(0, hist.size() - 1))
	ai_client.send_chat_message(side, cfg, build_casual_chat_context(side), prev_hist, user_text)


func _on_ai_chat_finished(side: String, ok: bool, reply: String) -> void:
	if chat_panel == null:
		return
	chat_panel.set_busy(side, false)
	var ai_name: String = str(side_configs[side].get("name", "AI"))
	var ai_col: String = "#7dd3fc" if side == "blue" else "#fca5a5"
	if ok:
		var hist: Array = chat_histories[side]
		hist.append({"speaker": ai_name, "text": reply})
		if hist.size() > 16:
			hist.pop_front()
		chat_panel.append_line(side, ai_name, ai_col, reply)
	else:
		chat_panel.append_line(side, "通讯异常", "#f87171", reply)


func _generate_local_ai_chat_reply(side: String, user_text: String) -> String:
	var opp: String = "red" if side == "blue" else "blue"
	var my_hp: int = int(side_base_hp[side])
	var opp_hp: int = int(side_base_hp[opp])
	var my_g: int = int(side_gold[side])
	if user_text.contains("想") or user_text.contains("啥") or user_text.contains("干嘛") or user_text.contains("怎么") or user_text.contains("为什么"):
		return "我这一回合的想法是：%s。目前剩余资金 %dg。" % [str(side_thought[side]), my_g]
	if user_text.contains("赢") or user_text.contains("输") or user_text.contains("打得过"):
		return "当前我方基地 %d 血，敌方基地 %d 血，%s。" % [my_hp, opp_hp, "我方暂时领先" if my_hp > opp_hp else ("我方暂时落后" if my_hp < opp_hp else "双方持平")]
	return "当前第 %d 回合，我方基地 %d 血、余金 %dg，这一轮我的想法是：%s。" % [round_num, my_hp, my_g, str(side_thought[side])]


func build_casual_chat_context(side: String) -> String:
	var opp: String = "red" if side == "blue" else "blue"
	var my_hp: int = int(side_base_hp[side])
	var opp_hp: int = int(side_base_hp[opp])
	var mood: String = "势均力敌"
	if my_hp > opp_hp + 3:
		mood = "目前稍微占点上风"
	elif my_hp < opp_hp - 3:
		mood = "目前有点被压着打"
	return "打到第%d回合，%s（你剩%d血，对面剩%d血），你刚才心里闪过的念头是「%s」" % [
		round_num, mood, my_hp, opp_hp, str(side_thought[side])
	]


func _on_settings_test_requested(side: String, cfg: Dictionary) -> void:
	ai_client.test_connection(side, cfg)


func _on_ai_test_finished(side: String, ok: bool, message: String) -> void:
	if settings_panel != null:
		settings_panel.set_test_status(side, ok, message, false)


func _on_ai_briefing_finished(side: String, ok: bool, declaration: String) -> void:
	if match_phase != "briefing":
		return
	side_briefed[side] = true
	if ok:
		side_status[side] = "已读规则"
		side_thought[side] = declaration
	else:
		side_status[side] = "握手失败(将兜底)"
		side_thought[side] = "规则握手异常: " + declaration.left(28)

	if bool(side_briefed["blue"]) and bool(side_briefed["red"]):
		begin_round_prep()


func begin_round_prep() -> void:
	match_phase = "prep"
	round_num += 1
	if round_num > 1:
		var inc: int = ArenaData.get_round_income(round_num)
		side_gold["blue"] = int(side_gold["blue"]) + inc
		side_gold["red"] = int(side_gold["red"]) + inc
		# 每新回合推进空袭冷却（用完后置 3 -> 下回合变 2 -> 再下回合变 1 -> 再下回合变 0 就绪）
		for s in ["blue", "red"]:
			side_airstrike_cd[s] = maxi(0, int(side_airstrike_cd[s]) - 1)

	side_airstrike_used_round = {"blue": false, "red": false}
	pending_airstrikes = {"blue": Vector2i(-1, -1), "red": Vector2i(-1, -1)}
	active_airstrikes.clear()
	side_ready = {"blue": false, "red": false}
	spawn_queues = {"blue": [], "red": []}
	prep_launch_delay = 0.0
	selected_building_id = -1

	# 保存回合初可见建筑快照，确保红蓝双边同回合盲选公平
	prep_snapshot_buildings.clear()
	for b in buildings:
		prep_snapshot_buildings.append({
			"side": str(b["side"]),
			"type": str(b["type"]),
			"x": int(b["cell"].x),
			"y": int(b["cell"].y),
			"level": int(b["level"]),
			"hp": roundi(float(b["hp"])),
			"max_hp": roundi(float(b["max_hp"])),
		})

	# 决定手动操作默认控制方
	if str(side_configs["blue"]["controller"]) == "human":
		active_human_side = "blue"
	elif str(side_configs["red"]["controller"]) == "human":
		active_human_side = "red"

	# 分别触发蓝红双方准备决策
	for side in ["blue", "red"]:
		var ctrl: String = str(side_configs[side]["controller"])
		var state_dict: Dictionary = build_ai_state_dict(side)
		if ctrl == "api":
			side_status[side] = "AI 思考中..."
			ai_client.request_round_decision(side, side_configs[side], ArenaData.build_rules_manual(side), JSON.stringify(state_dict))
		elif ctrl == "local_ai":
			var seed_idx: int = 0 if side == "blue" else 1
			var dec: Dictionary = ArenaData.decide_local_ai(side, state_dict, seed_idx)
			apply_ai_decision(side, dec)
			side_ready[side] = true
			side_status[side] = "已部署就绪"
		else:
			side_status[side] = "等待手动部署"

	check_both_sides_ready()


func build_ai_state_dict(side: String) -> Dictionary:
	var opp: String = "red" if side == "blue" else "blue"
	var my_b: Array[Dictionary] = []
	var enemy_b: Array[Dictionary] = []
	for snap in prep_snapshot_buildings:
		var item: Dictionary = {
			"type": snap["type"],
			"x": snap["x"],
			"y": snap["y"],
			"level": snap["level"],
			"hp": snap["hp"],
			"max_hp": snap["max_hp"],
		}
		if str(snap["side"]) == side:
			my_b.append(item)
		else:
			enemy_b.append(item)
	var xr: Vector2i = ArenaData.get_side_build_range(side)
	return {
		"round": round_num,
		"my_side": side,
		"my_build_x_range": [xr.x, xr.y],
		"rows_range": [0, GRID_ROWS - 1],
		"my_gold": int(side_gold[side]),
		"my_base_hp": int(side_base_hp[side]),
		"enemy_base_hp": int(side_base_hp[opp]),
		"my_airstrike_cd": int(side_airstrike_cd[side]),
		"enemy_airstrike_cd": int(side_airstrike_cd[opp]),
		"attack_tech_mult": ArenaData.get_attack_tech_mult(round_num),
		"last_round_report": str(last_round_summary[side]),
		"my_buildings": my_b,
		"enemy_buildings": enemy_b,
	}


func _on_ai_decision_finished(side: String, ok: bool, payload: Dictionary, error_msg: String) -> void:
	if match_phase != "prep":
		return
	if ok and not payload.is_empty():
		apply_ai_decision(side, payload)
		side_status[side] = "已部署就绪"
	else:
		# 兜底策略：接口出错或超时时由本地战术 AI 接管本回合，绝不卡死
		var fallback_dec: Dictionary = ArenaData.decide_local_ai(side, build_ai_state_dict(side), 0 if side == "blue" else 1)
		apply_ai_decision(side, fallback_dec)
		side_thought[side] = "[兜底] " + error_msg.left(26)
		side_status[side] = "兜底就绪"
	side_ready[side] = true
	check_both_sides_ready()


func apply_ai_decision(side: String, payload: Dictionary) -> void:
	var thought_txt: String = str(payload.get("thought", "")).strip_edges()
	if not thought_txt.is_empty():
		side_thought[side] = thought_txt.left(44)

	var raw_actions: Variant = payload.get("actions", [])
	if not (raw_actions is Array):
		return

	var valid_ops: int = 0
	for act in raw_actions:
		if not (act is Dictionary):
			continue
		var a: Dictionary = act
		var op: String = str(a.get("op", "")).strip_edges().to_lower()
		if op == "build":
			var btype: String = str(a.get("type", "")).strip_edges().to_lower()
			var bx: int = int(a.get("x", -1))
			var by: int = int(a.get("y", -1))
			var bidx: int = ArenaData.find_building_def_index(btype)
			if bidx != -1 and place_building_for_side(side, Vector2i(bx, by), bidx, true):
				valid_ops += 1
		elif op == "upgrade":
			var ux: int = int(a.get("x", -1))
			var uy: int = int(a.get("y", -1))
			var b_i: int = find_building_index_at_cell(Vector2i(ux, uy))
			if b_i != -1 and str(buildings[b_i]["side"]) == side:
				if upgrade_building_by_index(b_i, true):
					valid_ops += 1
		elif op == "sell":
			var sx: int = int(a.get("x", -1))
			var sy: int = int(a.get("y", -1))
			var b_i: int = find_building_index_at_cell(Vector2i(sx, sy))
			if b_i != -1 and str(buildings[b_i]["side"]) == side:
				sell_building_by_index(b_i, true)
				valid_ops += 1
		elif op == "spawn":
			var uid: String = str(a.get("unit", "")).strip_edges().to_lower()
			var row: int = clampi(int(a.get("row", 4)), 0, GRID_ROWS - 1)
			var cnt: int = clampi(int(a.get("count", 1)), 1, 50)
			for _k in range(cnt):
				if queue_unit_for_side(side, uid, row, true):
					valid_ops += 1
				else:
					break
		elif op == "airstrike":
			var ax: int = int(a.get("x", -1))
			var ay: int = int(a.get("y", -1))
			if schedule_airstrike_for_side(side, Vector2i(ax, ay), true):
				valid_ops += 1

	# 若外部 AI 返回空操作且未派兵，帮它派最基础试探兵避免僵局
	var q: Array = spawn_queues[side]
	if valid_ops == 0 and q.is_empty() and int(side_gold[side]) >= 8:
		queue_unit_for_side(side, "infantry", randi() % GRID_ROWS, true)


func check_both_sides_ready() -> void:
	if match_phase != "prep":
		return
	if bool(side_ready["blue"]) and bool(side_ready["red"]):
		side_status["blue"] = "就绪待开战"
		side_status["red"] = "就绪待开战"


func _reset_spawn_row_timers(init_delay: float) -> void:
	for s in ["blue", "red"]:
		var arr: Array[float] = []
		for _y in range(GRID_ROWS):
			arr.append(init_delay)
		spawn_row_timers[s] = arr


func begin_battle_phase() -> void:
	match_phase = "battle"
	selected_building_id = -1
	rebuild_all_flow_fields()
	_reset_spawn_row_timers(0.15)
	side_status["blue"] = "激战中"
	side_status["red"] = "激战中"
	side_stats["blue"] = {"kills": 0, "razed": 0, "lost_buildings": 0, "base_dmg_dealt": 0}
	side_stats["red"] = {"kills": 0, "razed": 0, "lost_buildings": 0, "base_dmg_dealt": 0}

	# 释放准备阶段预约的双方 3x3 空袭打击
	for side in ["blue", "red"]:
		var p_tl: Vector2i = pending_airstrikes[side]
		if p_tl.x >= 0:
			pending_airstrikes[side] = Vector2i(-1, -1)
			launch_airstrike_for_side(side, p_tl)

	# 若双方均未派任何部队且无空袭，直接结束本回合避免空等
	var bq: Array = spawn_queues["blue"]
	var rq: Array = spawn_queues["red"]
	if bq.is_empty() and rq.is_empty() and active_airstrikes.is_empty():
		finish_battle_round()


func clamp_airstrike_top_left(attacker_side: String, target_cell: Vector2i) -> Vector2i:
	var opp: String = "red" if attacker_side == "blue" else "blue"
	var xr: Vector2i = ArenaData.get_side_build_range(opp)
	var x0: int = clampi(target_cell.x - 1, xr.x, xr.y - 2)
	var y0: int = clampi(target_cell.y - 1, 0, GRID_ROWS - 3)
	return Vector2i(x0, y0)


func can_use_airstrike(side: String) -> bool:
	return round_num >= 2 and int(side_airstrike_cd[side]) <= 0 and not bool(side_airstrike_used_round[side])


func schedule_airstrike_for_side(side: String, target_cell: Vector2i, silent: bool = false) -> bool:
	if not can_use_airstrike(side):
		if not silent:
			var cd_v: int = int(side_airstrike_cd[side])
			var msg: String = "第 2 回合起解锁空袭" if round_num < 2 else ("本回合已使用空袭" if bool(side_airstrike_used_round[side]) else "空袭冷却中 (剩余%d回合)" % cd_v)
			spawn_float_text(Vector2(VIEW_W * 0.5, 456.0), msg, Color("#f87171"))
		return false
	var opp: String = "red" if side == "blue" else "blue"
	if not ArenaData.is_valid_build_cell(opp, target_cell):
		if not silent:
			spawn_float_text(cell_center(target_cell), "请在敌方建造区选择 3×3 空袭目标", Color("#f87171"))
		return false
	var tl: Vector2i = clamp_airstrike_top_left(side, target_cell)
	pending_airstrikes[side] = tl
	if not silent:
		var center_pt: Vector2 = GRID_ORIGIN + Vector2((float(tl.x) + 1.5) * TILE_SIZE, (float(tl.y) + 1.5) * TILE_SIZE)
		spawn_float_text(center_pt, "已锁定 3×3 空袭区域！", Color("#fde047"))
	return true


func launch_airstrike_for_side(side: String, top_left: Vector2i) -> bool:
	if not can_use_airstrike(side):
		return false
	var opp: String = "red" if side == "blue" else "blue"
	side_airstrike_used_round[side] = true
	side_airstrike_cd[side] = 3
	var zone_center: Vector2 = GRID_ORIGIN + Vector2((float(top_left.x) + 1.5) * TILE_SIZE, (float(top_left.y) + 1.5) * TILE_SIZE)
	var fly_dx: float = 380.0 if side == "blue" else -380.0
	active_airstrikes.append({
		"side": side,
		"target_side": opp,
		"x0": top_left.x,
		"y0": top_left.y,
		"progress": 0.0,
		"detonated": false,
		"start_pos": zone_center + Vector2(-fly_dx, 140.0),
		"end_pos": zone_center + Vector2(fly_dx, -140.0),
	})
	var side_cn: String = "蓝方" if side == "blue" else "红方"
	spawn_float_text(zone_center + Vector2(0.0, -32.0), "%s呼叫 3×3 空中打击！" % side_cn, Color("#fde047"))
	return true


func update_airstrikes(dt: float) -> void:
	for i in range(active_airstrikes.size() - 1, -1, -1):
		var st: Dictionary = active_airstrikes[i]
		var prog: float = float(st["progress"]) + dt / 1.15
		st["progress"] = prog
		if not bool(st["detonated"]) and prog >= 0.52:
			st["detonated"] = true
			detonate_airstrike_zone(str(st["side"]), str(st["target_side"]), int(st["x0"]), int(st["y0"]))
		if prog >= 1.0:
			active_airstrikes.remove_at(i)


func detonate_airstrike_zone(attacker_side: String, def_side: String, x0: int, y0: int) -> void:
	var hit_cnt: int = 0
	var razed: int = 0
	for bi in range(buildings.size() - 1, -1, -1):
		var b: Dictionary = buildings[bi]
		if str(b["side"]) != def_side:
			continue
		var c: Vector2i = b["cell"]
		if c.x >= x0 and c.x <= x0 + 2 and c.y >= y0 and c.y <= y0 + 2:
			var strike_dmg: float = 260.0 + float(b["max_hp"]) * 0.35
			var will_die: bool = float(b["hp"]) <= strike_dmg
			damage_building_at(bi, strike_dmg, attacker_side)
			hit_cnt += 1
			if will_die:
				razed += 1

	var center_pt: Vector2 = GRID_ORIGIN + Vector2((float(x0) + 1.5) * TILE_SIZE, (float(y0) + 1.5) * TILE_SIZE)
	rings.append({"pos": center_pt, "max_r": TILE_SIZE * 1.9, "life": 0.40, "max_life": 0.40, "color": Color("#ef4444")})
	rings.append({"pos": center_pt, "max_r": TILE_SIZE * 1.2, "life": 0.28, "max_life": 0.28, "color": Color("#fef08a")})
	for dx in range(3):
		for dy in range(3):
			if (dx + dy) % 2 == 0:
				var p: Vector2 = cell_center(Vector2i(x0 + dx, y0 + dy))
				spawn_burst(p, Color("#f97316"), 4)
				spawn_burst(p, Color("#fef08a"), 3)
	shake_timer = maxf(shake_timer, 0.30)
	var side_cn: String = "蓝方" if attacker_side == "blue" else "红方"
	var strike_msg: String = "%s 3×3 空袭落空！" % side_cn
	if razed > 0:
		strike_msg = "%s 3×3 空袭命中 %d 座（炸毁 %d 座）！" % [side_cn, hit_cnt, razed]
	elif hit_cnt > 0:
		strike_msg = "%s 3×3 空袭重创 %d 座建筑！" % [side_cn, hit_cnt]
	spawn_float_text(center_pt, strike_msg, Color("#f87171"))


func finish_battle_round() -> void:
	if match_phase != "battle":
		return
	# 回合结束后存活建筑保留当前剩余血量（不自动回血），让多回合消耗与破口持续累积

	# 生成简短上回合战报供双方 AI 决策参考
	for side in ["blue", "red"]:
		var st: Dictionary = side_stats[side]
		last_round_summary[side] = "上回合击杀%d敌军、拆毁%d敌方建筑、损毁%d己方建筑、对敌基地造成%d伤害" % [
			int(st["kills"]), int(st["razed"]), int(st["lost_buildings"]), int(st["base_dmg_dealt"])
		]

	if int(side_base_hp["blue"]) <= 0 or int(side_base_hp["red"]) <= 0:
		match_phase = "gameover"
		if int(side_base_hp["blue"]) <= 0 and int(side_base_hp["red"]) <= 0:
			winner_side = "draw"
		elif int(side_base_hp["red"]) <= 0:
			winner_side = "blue"
		else:
			winner_side = "red"
		return

	begin_round_prep()


# ==============================================================================
# 网格、建筑与派兵基础操作
# ==============================================================================
func cell_center(cell: Vector2i) -> Vector2:
	return GRID_ORIGIN + Vector2((float(cell.x) + 0.5) * TILE_SIZE, (float(cell.y) + 0.5) * TILE_SIZE)


func pos_to_cell(pos: Vector2) -> Vector2i:
	var local: Vector2 = pos - GRID_ORIGIN
	return Vector2i(floori(local.x / TILE_SIZE), floori(local.y / TILE_SIZE))


func is_inside_grid(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.x < GRID_COLS and cell.y >= 0 and cell.y < GRID_ROWS


func get_grid_rect() -> Rect2:
	return Rect2(GRID_ORIGIN, Vector2(PLAYFIELD_W, PLAYFIELD_H))


func find_building_index_at_cell(cell: Vector2i) -> int:
	for i in range(buildings.size()):
		if buildings[i]["cell"] == cell:
			return i
	return -1


func find_building_index_by_id(bid: int) -> int:
	for i in range(buildings.size()):
		if int(buildings[i]["id"]) == bid:
			return i
	return -1


func find_unit_index_by_id(uid: int) -> int:
	for i in range(units.size()):
		if int(units[i]["id"]) == uid:
			return i
	return -1


func get_upgrade_cost(b: Dictionary) -> int:
	var def_idx: int = int(b["def_idx"])
	var lv: int = int(b["level"])
	var base_cost: int = int(building_defs[def_idx]["cost"])
	if lv == 1:
		return roundi(float(base_cost) * 0.6)
	if lv == 2:
		return roundi(float(base_cost) * 0.9)
	return 0


func get_sell_value(b: Dictionary) -> int:
	return roundi(float(b["total_spent"]) * 0.7)


func should_hide_side_in_prep(side: String) -> bool:
	if match_phase != "prep":
		return false
	var blue_h: bool = (str(side_configs["blue"]["controller"]) == "human")
	var red_h: bool = (str(side_configs["red"]["controller"]) == "human")
	if not blue_h and not red_h:
		return false
	if blue_h and not red_h:
		return side == "red"
	if red_h and not blue_h:
		return side == "blue"
	if bool(side_ready["blue"]) and bool(side_ready["red"]):
		return true
	return side != active_human_side


func place_building_for_side(side: String, cell: Vector2i, def_idx: int, silent: bool = false) -> bool:
	if def_idx < 0 or def_idx >= building_defs.size():
		return false
	var def: Dictionary = building_defs[def_idx]
	if bool(def["consumable"]):
		return false
	if not ArenaData.is_valid_build_cell(side, cell):
		return false
	if find_building_index_at_cell(cell) != -1:
		return false
	var cost: int = int(def["cost"])
	if int(side_gold[side]) < cost:
		if not silent:
			spawn_float_text(cell_center(cell), "金币不足 (需%dg)" % cost, Color("#f87171"))
		return false

	side_gold[side] = int(side_gold[side]) - cost
	var center: Vector2 = cell_center(cell)
	var bid: int = next_building_id
	next_building_id += 1
	var max_hp: float = float(def["hp"])
	buildings.append({
		"id": bid,
		"side": side,
		"type": str(def["id"]),
		"def_idx": def_idx,
		"mode": str(def["mode"]),
		"cell": cell,
		"pos": center,
		"level": 1,
		"hp": max_hp,
		"max_hp": max_hp,
		"dmg": float(def["dmg"]),
		"base_range": float(def["range"]),
		"range": float(def["range"]) * MAP_SCALE,
		"cooldown": float(def["cooldown"]),
		"cd_timer": 0.0,
		"proj_speed": float(def["proj_speed"]) * MAP_SCALE,
		"splash": float(def["splash"]) * MAP_SCALE,
		"slow_factor": float(def["slow_factor"]),
		"slow_dur": float(def["slow_dur"]),
		"poison_dps": float(def["poison_dps"]),
		"poison_dur": float(def["poison_dur"]),
		"reflect_dmg": float(def["reflect_dmg"]),
		"total_spent": cost,
		"color": def["color"],
		"angle": 0.0 if side == "blue" else PI,
		"pulse_visual": 0.0,
		"hit_flash": 0.0,
	})
	rebuild_side_flow_fields(side)
	if not should_hide_side_in_prep(side):
		spawn_burst(center, def["color"], 6)
	if not silent:
		spawn_float_text(center + Vector2(0.0, -14.0), "-%dg" % cost, Color("#fbbf24"))
	return true


func upgrade_building_by_index(idx: int, silent: bool = false) -> bool:
	if idx < 0 or idx >= buildings.size():
		return false
	var b: Dictionary = buildings[idx]
	var lv: int = int(b["level"])
	if lv >= ArenaData.MAX_BUILDING_LEVEL:
		return false
	var side: String = str(b["side"])
	var cost: int = get_upgrade_cost(b)
	if int(side_gold[side]) < cost:
		if not silent:
			spawn_float_text(b["pos"], "金币不足 (需%dg)" % cost, Color("#f87171"))
		return false

	side_gold[side] = int(side_gold[side]) - cost
	b["level"] = lv + 1
	var old_max: float = float(b["max_hp"])
	var new_max: float = old_max * 1.45
	b["max_hp"] = new_max
	b["hp"] = minf(new_max, float(b["hp"]) + (new_max - old_max))

	var mode: String = str(b["mode"])
	if mode == "furnace":
		b["dmg"] = float(b["dmg"]) * 1.275
		b["base_range"] = float(b["base_range"]) + 8.0
		b["range"] = float(b["base_range"]) * MAP_SCALE
	elif mode == "cheval":
		b["reflect_dmg"] = float(b["reflect_dmg"]) * 1.35
	elif mode != "wall":
		b["dmg"] = float(b["dmg"]) * 1.225
		b["base_range"] = float(b["base_range"]) + 9.0
		b["range"] = float(b["base_range"]) * MAP_SCALE
		b["cooldown"] = float(b["cooldown"]) * 0.93
		if float(b["poison_dps"]) > 0.0:
			b["poison_dps"] = float(b["poison_dps"]) * 1.225
			b["poison_dur"] = float(b["poison_dur"]) + 0.3

	b["total_spent"] = int(b["total_spent"]) + cost
	rebuild_side_flow_fields(side)
	if not should_hide_side_in_prep(side):
		spawn_burst(b["pos"], Color("#fde047"), 10)
	if not silent:
		spawn_float_text(b["pos"] + Vector2(0.0, -16.0), "LV %d!" % int(b["level"]), Color("#fde047"))
	return true


func sell_building_by_index(idx: int, silent: bool = false) -> void:
	if idx < 0 or idx >= buildings.size():
		return
	var b: Dictionary = buildings[idx]
	var side: String = str(b["side"])
	var refund: int = get_sell_value(b)
	side_gold[side] = int(side_gold[side]) + refund
	if int(b["id"]) == selected_building_id:
		selected_building_id = -1
	if not should_hide_side_in_prep(side):
		spawn_burst(b["pos"], Color("#94a3b8"), 8)
	if not silent:
		spawn_float_text(b["pos"] + Vector2(0.0, -14.0), "+%dg" % refund, Color("#4ade80"))
	buildings.remove_at(idx)
	rebuild_side_flow_fields(side)


func queue_unit_for_side(side: String, unit_id: String, row: int, silent: bool = false) -> bool:
	var udef: Dictionary = ArenaData.find_unit_def(unit_id)
	if udef.is_empty():
		return false
	var cost: int = int(udef["cost"])
	if int(side_gold[side]) < cost:
		if not silent:
			spawn_float_text(Vector2(VIEW_W * 0.5, 456.0), "金币不足 (需%dg)" % cost, Color("#f87171"))
		return false
	side_gold[side] = int(side_gold[side]) - cost
	var clamped_row: int = clampi(row, 0, GRID_ROWS - 1)
	var q: Array = spawn_queues[side]
	q.append({"unit": unit_id, "row": clamped_row, "cost": cost})
	return true


func clear_side_spawn_queue(side: String) -> void:
	var q: Array = spawn_queues[side]
	for item in q:
		side_gold[side] = int(side_gold[side]) + int(item["cost"])
	q.clear()


# ==============================================================================
# 共享加权流场（逆向 Dijkstra：最优决策绕路 vs 强拆路障/炮塔）
# ==============================================================================
func rebuild_all_flow_fields() -> void:
	rebuild_side_flow_fields("blue")
	rebuild_side_flow_fields("red")


func rebuild_side_flow_fields(defending_side: String) -> void:
	flow_fields[defending_side]["agile"] = _compute_flow_field(defending_side, 92.0 * MAP_SCALE, 27.0, false)
	flow_fields[defending_side]["siege"] = _compute_flow_field(defending_side, 36.0 * MAP_SCALE, 80.0, true)


func _compute_flow_field(defending_side: String, ref_speed: float, ref_dps: float, is_siege: bool = false) -> Dictionary:
	# 构建建筑占用查找表
	var b_map: Dictionary = {}
	for b in buildings:
		if str(b["side"]) == defending_side:
			b_map[b["cell"]] = b

	var min_x: int = ArenaData.BLUE_BASE_X if defending_side == "blue" else ArenaData.BLUE_SPAWN_X
	var max_x: int = ArenaData.RED_SPAWN_X if defending_side == "blue" else ArenaData.RED_BASE_X
	var goal_x: int = ArenaData.BLUE_BASE_X if defending_side == "blue" else ArenaData.RED_BASE_X
	var move_cost: float = TILE_SIZE / maxf(1.0, ref_speed)

	var dist_map: Dictionary = {}
	var next_map: Dictionary = {}
	var heap: Array[Dictionary] = []

	for y in range(GRID_ROWS):
		var gc := Vector2i(goal_x, y)
		dist_map[gc] = 0.0
		next_map[gc] = gc
		_heap_push(heap, {"cell": gc, "cost": 0.0})

	var dirs: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
	while not heap.is_empty():
		var top: Dictionary = _heap_pop(heap)
		var cur: Vector2i = top["cell"]
		var cur_d: float = float(top["cost"])
		if cur_d > float(dist_map.get(cur, 1e9)) + 0.0001:
			continue

		# 进入 cur 格所需的拆墙耗时（建筑在 cur 上时，从邻居走向 cur 必须先打通 cur）
		var enter_cur_cost: float = move_cost
		if b_map.has(cur):
			var b: Dictionary = b_map[cur]
			var b_mode: String = str(b["mode"])
			var mult: float = 1.25 if b_mode == "cheval" else 1.0
			if is_siege:
				# 攻城部队（坦克等）对路障/拒马拆障效率更高，对炮塔更偏谨慎绕行
				mult = (0.85 if b_mode == "cheval" else 0.70) if (b_mode == "wall" or b_mode == "cheval") else 1.35
			enter_cur_cost += (float(b["hp"]) / maxf(1.0, ref_dps)) * mult

		for d in dirs:
			var nb: Vector2i = cur + d
			if nb.x < min_x or nb.x > max_x or nb.y < 0 or nb.y >= GRID_ROWS:
				continue
			# 提高跨行横移权重，防止多路部队全部拐进同一行，同时保留小幅绕障能力
			var step_bias: float = 0.0 if d.y == 0 else (move_cost * 2.8)
			var cand: float = cur_d + enter_cur_cost + step_bias
			if cand < float(dist_map.get(nb, 1e9)) - 0.0001:
				dist_map[nb] = cand
				next_map[nb] = cur
				_heap_push(heap, {"cell": nb, "cost": cand})

	return next_map


func get_lane_sticky_next_cell(cur_cell: Vector2i, spawn_row: int, f_map: Dictionary, fallback_dx: int, max_drift: int = 1) -> Vector2i:
	var nxt: Vector2i = f_map.get(cur_cell, cur_cell + Vector2i(fallback_dx, 0))
	if absi(nxt.y - spawn_row) > max_drift and absi(nxt.y - spawn_row) > absi(cur_cell.y - spawn_row):
		return Vector2i(clampi(cur_cell.x + fallback_dx, 0, GRID_COLS - 1), cur_cell.y)
	return nxt


func _heap_push(heap: Array[Dictionary], item: Dictionary) -> void:
	heap.append(item)
	var idx: int = heap.size() - 1
	while idx > 0:
		var parent: int = (idx - 1) / 2
		if float(heap[idx]["cost"]) < float(heap[parent]["cost"]):
			var tmp: Dictionary = heap[idx]
			heap[idx] = heap[parent]
			heap[parent] = tmp
			idx = parent
		else:
			break


func _heap_pop(heap: Array[Dictionary]) -> Dictionary:
	var top: Dictionary = heap[0]
	var last: Dictionary = heap.pop_back()
	if not heap.is_empty():
		heap[0] = last
		var n: int = heap.size()
		var idx: int = 0
		while true:
			var left: int = idx * 2 + 1
			var right: int = idx * 2 + 2
			var smallest: int = idx
			if left < n and float(heap[left]["cost"]) < float(heap[smallest]["cost"]):
				smallest = left
			if right < n and float(heap[right]["cost"]) < float(heap[smallest]["cost"]):
				smallest = right
			if smallest != idx:
				var tmp: Dictionary = heap[idx]
				heap[idx] = heap[smallest]
				heap[smallest] = tmp
				idx = smallest
			else:
				break
	return top


# ==============================================================================
# 输入交互（手动布防、派兵、快捷键、设置弹窗）
# ==============================================================================
func _unhandled_input(event: InputEvent) -> void:
	if settings_panel != null and settings_panel.visible:
		return

	if event is InputEventMouseMotion:
		hover_pos = event.position
		return

	if event is InputEventKey and event.pressed and not event.echo:
		if chat_panel != null and chat_panel.visible:
			if event.physical_keycode == KEY_ESCAPE:
				chat_panel.visible = false
				return
			if chat_panel.is_typing():
				return

		if match_phase == "gameover":
			if event.physical_keycode == KEY_R or event.keycode == KEY_ENTER:
				start_new_match()
			return

		match event.physical_keycode:
			KEY_T:
				chat_panel.toggle_open(side_configs)
			KEY_F:
				cycle_speed()
			KEY_1:
				selected_build_idx = 0
				selected_building_id = -1
			KEY_2:
				selected_build_idx = 1
				selected_building_id = -1
			KEY_3:
				selected_build_idx = 2
				selected_building_id = -1
			KEY_4:
				selected_build_idx = 3
				selected_building_id = -1
			KEY_5:
				selected_build_idx = 4
				selected_building_id = -1
			KEY_6:
				selected_build_idx = 5
				selected_building_id = -1
			KEY_7:
				selected_build_idx = 6
				selected_building_id = -1
			KEY_8:
				selected_build_idx = 7
				selected_building_id = -1
			KEY_9:
				selected_build_idx = 8
				selected_building_id = -1
			KEY_0:
				selected_build_idx = 9
				selected_building_id = -1
			KEY_W, KEY_UP:
				selected_spawn_row = maxi(0, selected_spawn_row - 1)
			KEY_S, KEY_DOWN:
				selected_spawn_row = mini(GRID_ROWS - 1, selected_spawn_row + 1)
			KEY_U:
				if selected_building_id != -1 and match_phase == "prep":
					upgrade_building_by_index(find_building_index_by_id(selected_building_id), false)
			KEY_X, KEY_BACKSPACE, KEY_DELETE:
				if selected_building_id != -1 and match_phase == "prep":
					sell_building_by_index(find_building_index_by_id(selected_building_id), false)
			KEY_ESCAPE:
				selected_building_id = -1
			KEY_SPACE:
				if match_phase == "lobby":
					start_new_match()
				elif match_phase == "prep":
					if bool(side_ready["blue"]) and bool(side_ready["red"]):
						begin_battle_phase()
					else:
						commit_active_human_side()
		return

	if event is InputEventMouseButton and event.pressed:
		var mpos: Vector2 = event.position
		hover_pos = mpos
		if chat_panel != null and chat_panel.contains_point(mpos):
			return

		if event.button_index == MOUSE_BUTTON_RIGHT:
			selected_building_id = -1
			return
		if event.button_index != MOUSE_BUTTON_LEFT:
			return

		# 顶部常驻按钮
		if btn_settings.has_point(mpos):
			settings_panel.open_with_configs(side_configs)
			return
		if btn_chat.has_point(mpos):
			chat_panel.toggle_open(side_configs)
			return
		if btn_speed.has_point(mpos):
			cycle_speed()
			return
		if btn_restart.has_point(mpos):
			start_new_match()
			return

		if match_phase == "lobby":
			if btn_lobby_start.has_point(mpos):
				start_new_match()
			elif btn_lobby_settings.has_point(mpos):
				settings_panel.open_with_configs(side_configs)
			return

		if match_phase == "briefing":
			if btn_brief_skip.has_point(mpos):
				ai_client.cancel_all_requests()
				side_briefed["blue"] = true
				side_briefed["red"] = true
				begin_round_prep()
			return

		if match_phase == "gameover":
			if btn_lobby_start.has_point(mpos):
				start_new_match()
			elif btn_lobby_settings.has_point(mpos):
				settings_panel.open_with_configs(side_configs)
			return

		# 底部 9 个建筑按钮 + 第 10 个呼叫空袭按钮
		for i in range(btn_buildings.size()):
			if btn_buildings[i].has_point(mpos):
				selected_build_idx = i
				selected_building_id = -1
				return
		if btn_airstrike.has_point(mpos):
			selected_build_idx = 9
			selected_building_id = -1
			return

		if match_phase == "prep" and bool(side_ready["blue"]) and bool(side_ready["red"]):
			if btn_commit.has_point(mpos):
				begin_battle_phase()
				return

		var can_human_prep: bool = (match_phase == "prep" and str(side_configs[active_human_side]["controller"]) == "human" and not bool(side_ready[active_human_side]))
		if can_human_prep:
			if selected_building_id != -1:
				if btn_upgrade.has_point(mpos):
					upgrade_building_by_index(find_building_index_by_id(selected_building_id), false)
					return
				if btn_sell.has_point(mpos):
					sell_building_by_index(find_building_index_by_id(selected_building_id), false)
					return
			else:
				for ui in range(btn_units.size()):
					if btn_units[ui].has_point(mpos):
						var batch: int = 5 if event.shift_pressed else 1
						for _k in range(batch):
							if not queue_unit_for_side(active_human_side, str(unit_defs[ui]["id"]), selected_spawn_row, _k > 0):
								break
						return
				if btn_clear_queue.has_point(mpos):
					clear_side_spawn_queue(active_human_side)
					return
				if btn_commit.has_point(mpos):
					commit_active_human_side()
					return

		# 网格点击（手动布防、选行与 3x3 空袭呼叫）
		var cell: Vector2i = pos_to_cell(mpos)
		if not is_inside_grid(cell):
			return

		# 战斗中手动玩家可直接呼叫 3x3 空袭轰炸敌方半场
		if match_phase == "battle" and selected_build_idx == 9:
			var strike_side: String = ""
			if ArenaData.is_valid_build_cell("red", cell) and str(side_configs["blue"]["controller"]) == "human":
				strike_side = "blue"
			elif ArenaData.is_valid_build_cell("blue", cell) and str(side_configs["red"]["controller"]) == "human":
				strike_side = "red"
			if not strike_side.is_empty():
				if can_use_airstrike(strike_side):
					launch_airstrike_for_side(strike_side, clamp_airstrike_top_left(strike_side, cell))
					selected_build_idx = 0
				else:
					var cd_v: int = int(side_airstrike_cd[strike_side])
					var msg: String = "第 2 回合起解锁空袭" if round_num < 2 else ("本回合已使用空袭" if bool(side_airstrike_used_round[strike_side]) else "空袭冷却中 (剩余%d回合)" % cd_v)
					spawn_float_text(mpos, msg, Color("#f87171"))
			return

		if not can_human_prep:
			return

		# 准备阶段手动玩家锁定 3x3 空袭区域
		if selected_build_idx == 9:
			if schedule_airstrike_for_side(active_human_side, cell, false):
				selected_build_idx = 0
			return

		# 点击前线出兵列直接选择出兵行
		var my_spawn_x: int = ArenaData.BLUE_SPAWN_X if active_human_side == "blue" else ArenaData.RED_SPAWN_X
		if cell.x == my_spawn_x:
			selected_spawn_row = cell.y
			return

		var b_idx: int = find_building_index_at_cell(cell)
		if b_idx != -1 and str(buildings[b_idx]["side"]) == active_human_side:
			selected_building_id = int(buildings[b_idx]["id"])
			return

		if selected_building_id != -1:
			selected_building_id = -1
			return

		if ArenaData.is_valid_build_cell(active_human_side, cell):
			place_building_for_side(active_human_side, cell, selected_build_idx, false)


func commit_active_human_side() -> void:
	if match_phase != "prep":
		return
	if str(side_configs[active_human_side]["controller"]) != "human":
		return
	side_ready[active_human_side] = true
	side_status[active_human_side] = "已部署就绪"
	side_thought[active_human_side] = "指挥官已完成布阵与派兵！"
	selected_building_id = -1

	# 若另一侧也是人类（双人热座），切到另一侧继续布阵
	var other: String = "red" if active_human_side == "blue" else "blue"
	if str(side_configs[other]["controller"]) == "human" and not bool(side_ready[other]):
		active_human_side = other
		return
	check_both_sides_ready()


func cycle_speed() -> void:
	if speed_mult < 1.5:
		speed_mult = 2.0
	elif speed_mult < 4.0:
		speed_mult = 5.0
	else:
		speed_mult = 1.0


# ==============================================================================
# 主循环与战斗模拟（含 5 倍速子步长精度保障）
# ==============================================================================
func _process(delta: float) -> void:
	var raw_dt: float = minf(delta, 0.05)
	shake_timer = maxf(0.0, shake_timer - raw_dt)

	if match_phase == "prep":
		update_effects(raw_dt)
		queue_redraw()
		return

	if match_phase != "battle":
		update_effects(raw_dt)
		queue_redraw()
		return

	var remaining_dt: float = raw_dt * speed_mult
	while remaining_dt > 0.0:
		var dt: float = minf(remaining_dt, 0.033)
		remaining_dt -= dt
		step_battle(dt)
		if match_phase != "battle":
			break

	queue_redraw()


func step_battle(dt: float) -> void:
	update_effects(dt)

	# 双方各行并行从前线集结列释放已购部队（多路同步齐发，不再共用单队列排队）
	for side in ["blue", "red"]:
		var q: Array = spawn_queues[side]
		if q.is_empty():
			continue
		var r_timers: Array = spawn_row_timers[side]
		for row_i in range(GRID_ROWS):
			var found_idx: int = -1
			for qi in range(q.size()):
				if int(q[qi]["row"]) == row_i:
					found_idx = qi
					break
			if found_idx == -1:
				continue
			var st: float = float(r_timers[row_i]) - dt
			if st <= 0.0:
				var entry: Dictionary = q[found_idx]
				q.remove_at(found_idx)
				var u_kind: String = str(entry["unit"])
				spawn_unit(side, u_kind, row_i)
				r_timers[row_i] = 0.14 if u_kind == "infantry" else 0.34
			else:
				r_timers[row_i] = st

	update_airstrikes(dt)
	update_units(dt)
	update_buildings(dt)
	update_projectiles(dt)

	# 检测胜负或回合结束
	if int(side_base_hp["blue"]) <= 0 or int(side_base_hp["red"]) <= 0:
		finish_battle_round()
		return

	var bq: Array = spawn_queues["blue"]
	var rq: Array = spawn_queues["red"]
	if bq.is_empty() and rq.is_empty() and units.is_empty() and active_airstrikes.is_empty():
		finish_battle_round()


func spawn_unit(owner_side: String, kind: String, row: int, custom_pos: Vector2 = Vector2.INF) -> void:
	var udef: Dictionary = ArenaData.find_unit_def(kind)
	if udef.is_empty():
		return
	var target_side: String = "red" if owner_side == "blue" else "blue"
	var spawn_x: int = ArenaData.BLUE_SPAWN_X if owner_side == "blue" else ArenaData.RED_SPAWN_X
	var start_pos: Vector2 = custom_pos
	var clamped_row: int = clampi(row, 0, GRID_ROWS - 1)
	if start_pos == Vector2.INF:
		start_pos = cell_center(Vector2i(spawn_x, clamped_row))
		var y_jit: float = 10.0 if kind == "infantry" else 5.0
		start_pos += Vector2(randf_range(-4.0, 4.0), randf_range(-y_jit, y_jit))

	var tech_mult: float = ArenaData.get_attack_tech_mult(round_num)
	var max_hp: float = float(udef["hp"]) * tech_mult
	var shield_max: float = max_hp * 0.5 if kind == "boss" else 0.0
	var uid: int = next_unit_id
	next_unit_id += 1
	units.append({
		"id": uid,
		"side": owner_side,
		"target_side": target_side,
		"kind": kind,
		"flow_kind": str(udef["flow_kind"]),
		"spawn_row": clamped_row,
		"pos": start_pos,
		"angle": 0.0 if owner_side == "blue" else PI,
		"walk_phase": randf() * TAU,
		"hp": max_hp,
		"max_hp": max_hp,
		"shield_hp": shield_max,
		"shield_max": shield_max,
		"shield_flash": 0.0,
		"armor": float(udef["armor"]),
		"speed": float(udef["speed"]) * MAP_SCALE,
		"radius": float(udef["radius"]) * MAP_SCALE,
		"atk_dmg": float(udef["atk_dmg"]) * tech_mult,
		"atk_wall_dmg": float(udef.get("atk_wall_dmg", udef["atk_dmg"])) * tech_mult,
		"atk_range_px": float(udef.get("atk_range", 0.85)) * TILE_SIZE,
		"atk_cd": float(udef["atk_cd"]),
		"atk_timer": 0.0,
		"base_dmg": int(udef["base_dmg"]),
		"reward": maxi(2, roundi(float(udef["cost"]) * 0.25)),
		"color": udef["color"],
		"slow_timer": 0.0,
		"slow_factor": 1.0,
		"poison_timer": 0.0,
		"poison_dps": 0.0,
		"poison_tick": 0.0,
		"burn_timer": 0.0,
		"hit_flash": 0.0,
	})


func find_protecting_boss_index(u: Dictionary) -> int:
	var uid: int = int(u["id"])
	var u_side: String = str(u["side"])
	var u_pos: Vector2 = u["pos"]
	var half_len: float = 56.0 * MAP_SCALE + float(u["radius"])
	var half_w: float = 24.0 * MAP_SCALE + float(u["radius"])
	for bi in range(units.size()):
		var b: Dictionary = units[bi]
		if str(b["side"]) != u_side or float(b["shield_hp"]) <= 0.0:
			continue
		if int(b["id"]) == uid:
			return bi
		var b_pos: Vector2 = b["pos"]
		var b_dir: Vector2 = Vector2.from_angle(float(b["angle"]))
		var b_perp: Vector2 = Vector2(-b_dir.y, b_dir.x)
		var rel: Vector2 = u_pos - b_pos
		if absf(rel.dot(b_dir)) <= half_len and absf(rel.dot(b_perp)) <= half_w:
			return bi
	return -1


func update_units(dt: float) -> void:
	for i in range(units.size() - 1, -1, -1):
		var u: Dictionary = units[i]
		u["hit_flash"] = maxf(0.0, float(u["hit_flash"]) - dt)
		u["burn_timer"] = maxf(0.0, float(u["burn_timer"]) - dt)
		u["shield_flash"] = maxf(0.0, float(u["shield_flash"]) - dt)
		u["atk_timer"] = maxf(0.0, float(u["atk_timer"]) - dt)

		var slow_t: float = maxf(0.0, float(u["slow_timer"]) - dt)
		u["slow_timer"] = slow_t
		if slow_t <= 0.0:
			u["slow_factor"] = 1.0

		# 中毒持续扣血（每 0.5 秒结算，无视护甲）
		var p_timer: float = float(u["poison_timer"])
		if p_timer > 0.0:
			var tick_dt: float = minf(dt, p_timer)
			p_timer -= tick_dt
			u["poison_timer"] = p_timer
			var p_acc: float = float(u["poison_tick"]) + tick_dt
			var p_dps: float = float(u["poison_dps"])
			var died_poison: bool = false
			while p_acc >= 0.5:
				p_acc -= 0.5
				spawn_burst(u["pos"], Color("#a3e635"), 2)
				if damage_unit_at(i, p_dps * 0.5, 1.0, 0.0, 0.0, 0.0, false, true, false, false):
					died_poison = true
					break
			if died_poison:
				continue
			if p_timer <= 0.0:
				if p_acc > 0.0:
					if damage_unit_at(i, p_dps * p_acc, 1.0, 0.0, 0.0, 0.0, false, true, false, false):
						continue
				u["poison_tick"] = 0.0
				u["poison_dps"] = 0.0
			else:
				u["poison_tick"] = p_acc

		var u_pos: Vector2 = u["pos"]
		var u_side: String = str(u["side"])
		var t_side: String = str(u["target_side"])
		var cur_cell: Vector2i = pos_to_cell(u_pos)
		cur_cell.x = clampi(cur_cell.x, 0, GRID_COLS - 1)
		cur_cell.y = clampi(cur_cell.y, 0, GRID_ROWS - 1)

		var goal_x: int = ArenaData.RED_BASE_X if u_side == "blue" else ArenaData.BLUE_BASE_X
		if cur_cell.x == goal_x:
			var bdmg: int = int(u["base_dmg"])
			side_base_hp[t_side] = maxi(0, int(side_base_hp[t_side]) - bdmg)
			side_stats[u_side]["base_dmg_dealt"] = int(side_stats[u_side]["base_dmg_dealt"]) + bdmg
			spawn_float_text(u_pos + Vector2(0.0, -16.0), "基地 -%d!" % bdmg, Color("#f87171"))
			spawn_burst(u_pos, Color("#f87171"), 10)
			units.remove_at(i)
			continue

		var f_map: Dictionary = flow_fields[t_side][str(u["flow_kind"])]
		var fallback_dx: int = 1 if u_side == "blue" else -1
		var s_row: int = int(u.get("spawn_row", cur_cell.y))
		var next_cell: Vector2i = get_lane_sticky_next_cell(cur_cell, s_row, f_map, fallback_dx, 1)
		var atk_reach: float = float(u.get("atk_range_px", TILE_SIZE * 0.85))

		# 检查当前格或下一步格是否有敌方建筑阻挡；远程攻城单位（坦克/巨坦）沿前进路径提前 2~3 格开炮
		var block_idx: int = find_building_index_at_cell(next_cell)
		if block_idx == -1:
			block_idx = find_building_index_at_cell(cur_cell)
		if block_idx != -1 and str(buildings[block_idx]["side"]) != t_side:
			block_idx = -1

		if block_idx == -1 and atk_reach > TILE_SIZE * 1.1:
			var probe_c: Vector2i = next_cell
			for _step_ahead in range(2):
				probe_c = get_lane_sticky_next_cell(probe_c, s_row, f_map, fallback_dx, 1)
				var p_idx: int = find_building_index_at_cell(probe_c)
				if p_idx != -1 and str(buildings[p_idx]["side"]) == t_side:
					if buildings[p_idx]["pos"].distance_to(u_pos) <= atk_reach:
						block_idx = p_idx
					break
			# 也检查正前方 1~2 格同列建筑，避免远程坦克贴墙擦过不先清障
			if block_idx == -1:
				for dstep in range(1, 3):
					var fwd_c := Vector2i(clampi(cur_cell.x + fallback_dx * dstep, 0, GRID_COLS - 1), cur_cell.y)
					var f_idx: int = find_building_index_at_cell(fwd_c)
					if f_idx != -1 and str(buildings[f_idx]["side"]) == t_side and buildings[f_idx]["pos"].distance_to(u_pos) <= atk_reach:
						block_idx = f_idx
						break

		if block_idx != -1:
			var blk: Dictionary = buildings[block_idx]
			var b_pos: Vector2 = blk["pos"]
			var to_b: Vector2 = b_pos - u_pos
			var dist_b: float = to_b.length()
			if dist_b > 0.001:
				u["angle"] = to_b.angle()
			if dist_b > atk_reach:
				var move_spd: float = float(u["speed"]) * float(u["slow_factor"])
				u["pos"] = u_pos + (to_b / dist_b) * minf(move_spd * dt, dist_b - atk_reach * 0.85)
				u["walk_phase"] = float(u["walk_phase"]) + move_spd * dt * 0.28
			else:
				# 攻击建筑（自爆车贴身自爆；坦克/巨坦可远程开炮，不触发拒马近战反伤）
				if str(u["kind"]) == "bomber":
					# 自爆车撞上建筑触发满额自爆（享军工科技加成）
					var bp: Vector2 = u["pos"]
					units.remove_at(i)
					explode_bomber_against_buildings(bp, u_side, t_side, 400.0 * ArenaData.get_attack_tech_mult(round_num))
					continue
				if float(u["atk_timer"]) <= 0.0:
					u["atk_timer"] = float(u["atk_cd"])
					var blk_mode: String = str(blk["mode"])
					var is_wall_blk: bool = (blk_mode == "wall" or blk_mode == "cheval")
					var atk_d: float = float(u["atk_wall_dmg"]) if is_wall_blk else float(u["atk_dmg"])
					var is_ranged_shot: bool = (atk_reach > TILE_SIZE * 1.1)
					tracers.append({
						"from": u_pos,
						"to": b_pos,
						"life": 0.16 if is_ranged_shot else 0.12,
						"max_life": 0.16 if is_ranged_shot else 0.12,
						"color": Color("#fb923c") if is_ranged_shot else Color("#f8fafc"),
					})
					if is_ranged_shot:
						spawn_burst(b_pos, Color("#f97316"), 4)
					var is_cheval: bool = (blk_mode == "cheval")
					var reflect_d: float = float(blk["reflect_dmg"])
					damage_building_at(block_idx, atk_d, u_side)
					if is_cheval and reflect_d > 0.0 and dist_b <= TILE_SIZE * 1.15:
						# 仅近战贴脸攻击拒马时触发反伤与减速
						if damage_unit_at(i, reflect_d, 0.60, 1.6, 0.0, 0.0, true, true, false, false):
							continue
			continue

		# 无建筑阻挡：沿流场最优方向前进
		var target_pt: Vector2 = cell_center(next_cell)
		var to_pt: Vector2 = target_pt - u_pos
		var d_pt: float = to_pt.length()
		var spd: float = float(u["speed"]) * float(u["slow_factor"])

		# 护盾内友军小弟轻微协同阵型
		var u_kind: String = str(u["kind"])
		if u_kind != "boss" and u_kind != "bomber":
			var p_boss: int = find_protecting_boss_index(u)
			if p_boss != -1:
				var pb: Dictionary = units[p_boss]
				spd = minf(spd, float(pb["speed"]) * float(pb["slow_factor"]) + 6.0)

		if d_pt > 0.001:
			u["angle"] = to_pt.angle()
			var step: float = minf(spd * dt, d_pt)
			u["pos"] = u_pos + (to_pt / d_pt) * step
			u["walk_phase"] = float(u["walk_phase"]) + (step / MAP_SCALE) * 0.25


func damage_building_at(b_idx: int, dmg: float, attacker_side: String) -> void:
	if b_idx < 0 or b_idx >= buildings.size():
		return
	var b: Dictionary = buildings[b_idx]
	b["hit_flash"] = 0.08
	var new_hp: float = float(b["hp"]) - dmg
	b["hp"] = new_hp
	if new_hp <= 0.0:
		var def_side: String = str(b["side"])
		var bp: Vector2 = b["pos"]
		var bounty: int = maxi(5, roundi(float(b["total_spent"]) * 0.20))
		side_gold[attacker_side] = int(side_gold[attacker_side]) + bounty
		side_stats[attacker_side]["razed"] = int(side_stats[attacker_side]["razed"]) + 1
		side_stats[def_side]["lost_buildings"] = int(side_stats[def_side]["lost_buildings"]) + 1
		if int(b["id"]) == selected_building_id:
			selected_building_id = -1
		rings.append({"pos": bp, "max_r": 26.0, "life": 0.26, "max_life": 0.26, "color": Color("#f97316")})
		spawn_burst(bp, Color("#f97316"), 10)
		spawn_burst(bp, Color("#475569"), 6)
		buildings.remove_at(b_idx)
		rebuild_side_flow_fields(def_side)


func explode_bomber_against_buildings(blast_pos: Vector2, attacker_side: String, def_side: String, blast_dmg: float = 400.0) -> void:
	var blast_r: float = TILE_SIZE * 1.48
	var hit_cnt: int = 0
	for bi in range(buildings.size() - 1, -1, -1):
		var b: Dictionary = buildings[bi]
		if str(b["side"]) == def_side and b["pos"].distance_to(blast_pos) <= blast_r:
			damage_building_at(bi, blast_dmg, attacker_side)
			hit_cnt += 1
	rings.append({"pos": blast_pos, "max_r": blast_r, "life": 0.30, "max_life": 0.30, "color": Color("#ef4444")})
	rings.append({"pos": blast_pos, "max_r": blast_r * 0.5, "life": 0.18, "max_life": 0.18, "color": Color("#fef08a")})
	spawn_burst(blast_pos, Color("#ef4444"), 12)
	spawn_burst(blast_pos, Color("#fef08a"), 8)
	shake_timer = maxf(shake_timer, 0.18)
	if hit_cnt > 0:
		var msg: String = "自爆重创建筑!" if blast_dmg >= 300.0 else "殉爆波及建筑!"
		spawn_float_text(blast_pos + Vector2(0.0, -16.0), msg, Color("#ef4444"))


func update_buildings(dt: float) -> void:
	# 按 ID 快照遍历，防止火炉等即时击杀自爆车触发连锁炸塔时修改 buildings 数组
	var b_ids: Array[int] = []
	for item in buildings:
		b_ids.append(int(item["id"]))

	for bid in b_ids:
		var bi: int = find_building_index_by_id(bid)
		if bi == -1:
			continue
		var b: Dictionary = buildings[bi]
		b["hit_flash"] = maxf(0.0, float(b["hit_flash"]) - dt)
		b["pulse_visual"] = maxf(0.0, float(b["pulse_visual"]) - dt)
		var mode: String = str(b["mode"])
		if mode == "wall" or mode == "cheval":
			continue

		var cd_t: float = maxf(0.0, float(b["cd_timer"]) - dt)
		b["cd_timer"] = cd_t
		var b_side: String = str(b["side"])
		var b_pos: Vector2 = b["pos"]
		var b_range: float = float(b["range"])

		if mode == "furnace":
			if cd_t <= 0.0:
				var hit_any: bool = false
				var burn_dmg: float = float(b["dmg"])
				for ui in range(units.size() - 1, -1, -1):
					var u: Dictionary = units[ui]
					if str(u["target_side"]) != b_side:
						continue
					if b_pos.distance_to(u["pos"]) <= b_range + float(u["radius"]):
						hit_any = true
						damage_unit_at(ui, burn_dmg, 1.0, 0.0, 0.0, 0.0, false, true, false, true)
				if hit_any:
					b["cd_timer"] = float(b["cooldown"])
					b["pulse_visual"] = 0.36
					rings.append({"pos": b_pos, "max_r": b_range, "life": 0.30, "max_life": 0.30, "color": Color("#fb923c")})
					spawn_burst(b_pos, Color("#ef4444"), 5)
			continue

		# 索敌距离己方基地最近的来袭敌军
		var best_idx: int = -1
		var best_progress: float = -1e9
		for ui in range(units.size()):
			var u: Dictionary = units[ui]
			if str(u["target_side"]) != b_side:
				continue
			var u_pos: Vector2 = u["pos"]
			if b_pos.distance_to(u_pos) <= b_range:
				var progress: float = -u_pos.x if b_side == "blue" else u_pos.x
				if progress > best_progress:
					best_progress = progress
					best_idx = ui

		if best_idx != -1:
			var target: Dictionary = units[best_idx]
			var target_pos: Vector2 = target["pos"]
			var aim_vec: Vector2 = target_pos - b_pos
			var aim_dir: Vector2 = aim_vec.normalized() if aim_vec.length_squared() > 0.001 else Vector2.RIGHT
			b["angle"] = aim_dir.angle()
			if cd_t <= 0.0:
				b["cd_timer"] = float(b["cooldown"])
				if mode == "pierce":
					projectiles.append({
						"mode": "pierce",
						"owner_side": b_side,
						"pos": b_pos + aim_dir * (14.0 * MAP_SCALE),
						"dir": aim_dir,
						"speed": float(b["proj_speed"]),
						"dmg": float(b["dmg"]),
						"radius": 7.0 * MAP_SCALE,
						"traveled": 0.0,
						"max_dist": maxf(b_range * 1.9, 260.0 * MAP_SCALE),
						"hit_ids": {},
						"color": b["color"],
					})
				elif mode == "boomerang":
					projectiles.append({
						"mode": "boomerang",
						"owner_side": b_side,
						"pos": b_pos + aim_dir * (12.0 * MAP_SCALE),
						"origin_pos": b_pos,
						"dir": aim_dir,
						"speed": float(b["proj_speed"]),
						"dmg": float(b["dmg"]),
						"radius": 10.0 * MAP_SCALE,
						"traveled": 0.0,
						"max_dist": b_range * 1.15,
						"returning": false,
						"spin": 0.0,
						"hit_out_ids": {},
						"hit_back_ids": {},
						"color": b["color"],
					})
				else:
					projectiles.append({
						"mode": "homing",
						"owner_side": b_side,
						"pos": b_pos + aim_dir * (12.0 * MAP_SCALE),
						"last_pos": target_pos,
						"target_id": int(target["id"]),
						"speed": float(b["proj_speed"]),
						"dmg": float(b["dmg"]),
						"splash": float(b["splash"]),
						"slow_factor": float(b["slow_factor"]),
						"slow_dur": float(b["slow_dur"]),
						"poison_dps": float(b["poison_dps"]),
						"poison_dur": float(b["poison_dur"]),
						"color": b["color"],
					})


func hit_units_along_segment(
	owner_side: String,
	seg_a: Vector2,
	seg_b: Vector2,
	proj_rad: float,
	dmg: float,
	col: Color,
	hit_ids: Dictionary,
	armor_pierce: bool
) -> void:
	for ui in range(units.size() - 1, -1, -1):
		var u: Dictionary = units[ui]
		if str(u["target_side"]) != owner_side:
			continue
		var uid: int = int(u["id"])
		if hit_ids.has(uid):
			continue
		var u_pos: Vector2 = u["pos"]
		var closest: Vector2 = Geometry2D.get_closest_point_to_segment(u_pos, seg_a, seg_b)
		if u_pos.distance_to(closest) <= float(u["radius"]) + proj_rad:
			hit_ids[uid] = true
			spawn_burst(u_pos, col, 4)
			damage_unit_at(ui, dmg, 1.0, 0.0, 0.0, 0.0, true, armor_pierce, false, false)


func update_projectiles(dt: float) -> void:
	var grid_bounds: Rect2 = get_grid_rect().grow(30.0)
	for pi in range(projectiles.size() - 1, -1, -1):
		var p: Dictionary = projectiles[pi]
		var mode: String = str(p["mode"])
		var owner_side: String = str(p["owner_side"])

		if mode == "pierce":
			var old_pos: Vector2 = p["pos"]
			var dir: Vector2 = p["dir"]
			var step: float = float(p["speed"]) * dt
			var new_pos: Vector2 = old_pos + dir * step
			var traveled: float = float(p["traveled"]) + step
			hit_units_along_segment(owner_side, old_pos, new_pos, float(p["radius"]), float(p["dmg"]), p["color"], p["hit_ids"], true)
			p["pos"] = new_pos
			p["traveled"] = traveled
			if traveled >= float(p["max_dist"]) or not grid_bounds.has_point(new_pos):
				projectiles.remove_at(pi)
			continue

		if mode == "boomerang":
			p["spin"] = float(p["spin"]) + dt * 18.0
			var old_pos: Vector2 = p["pos"]
			var step: float = float(p["speed"]) * dt
			var proj_rad: float = float(p["radius"])
			var dmg: float = float(p["dmg"])
			var col: Color = p["color"]
			if not bool(p["returning"]):
				var dir: Vector2 = p["dir"]
				var traveled: float = float(p["traveled"])
				var max_dist: float = float(p["max_dist"])
				var remain: float = max_dist - traveled
				if step >= remain:
					var turn_pos: Vector2 = old_pos + dir * remain
					hit_units_along_segment(owner_side, old_pos, turn_pos, proj_rad, dmg, col, p["hit_out_ids"], false)
					p["pos"] = turn_pos
					p["traveled"] = max_dist
					p["returning"] = true
					spawn_burst(turn_pos, col, 3)
				else:
					var new_pos: Vector2 = old_pos + dir * step
					hit_units_along_segment(owner_side, old_pos, new_pos, proj_rad, dmg, col, p["hit_out_ids"], false)
					p["pos"] = new_pos
					p["traveled"] = traveled + step
			else:
				var origin_pos: Vector2 = p["origin_pos"]
				var to_origin: Vector2 = origin_pos - old_pos
				var dist_back: float = to_origin.length()
				if dist_back <= maxf(8.0, step):
					hit_units_along_segment(owner_side, old_pos, origin_pos, proj_rad, dmg, col, p["hit_back_ids"], false)
					projectiles.remove_at(pi)
				else:
					var new_pos: Vector2 = old_pos + (to_origin / dist_back) * step
					hit_units_along_segment(owner_side, old_pos, new_pos, proj_rad, dmg, col, p["hit_back_ids"], false)
					p["pos"] = new_pos
			continue

		var target_idx: int = find_unit_index_by_id(int(p["target_id"]))
		var dest: Vector2 = p["last_pos"]
		if target_idx != -1:
			dest = units[target_idx]["pos"]
			p["last_pos"] = dest

		var pos: Vector2 = p["pos"]
		var to_dest: Vector2 = dest - pos
		var dist: float = to_dest.length()
		var step: float = float(p["speed"]) * dt
		if dist <= maxf(7.0, step):
			detonate_projectile(p, dest, target_idx)
			projectiles.remove_at(pi)
		else:
			p["pos"] = pos + (to_dest / dist) * step


func detonate_projectile(p: Dictionary, hit_pos: Vector2, direct_idx: int) -> void:
	var owner_side: String = str(p["owner_side"])
	var dmg: float = float(p["dmg"])
	var splash: float = float(p["splash"])
	var slow_factor: float = float(p["slow_factor"])
	var slow_dur: float = float(p["slow_dur"])
	var poison_dps: float = float(p["poison_dps"])
	var poison_dur: float = float(p["poison_dur"])
	var col: Color = p["color"]

	if splash > 0.0:
		rings.append({"pos": hit_pos, "max_r": splash, "life": 0.24, "max_life": 0.24, "color": col})
		for ui in range(units.size() - 1, -1, -1):
			var u: Dictionary = units[ui]
			if str(u["target_side"]) != owner_side:
				continue
			if u["pos"].distance_to(hit_pos) <= splash + float(u["radius"]):
				damage_unit_at(ui, dmg, slow_factor, slow_dur, poison_dps, poison_dur, true, false, false, false)
	else:
		if direct_idx != -1 and direct_idx < units.size():
			damage_unit_at(direct_idx, dmg, slow_factor, slow_dur, poison_dps, poison_dur, true, false, false, false)
		spawn_burst(hit_pos, col, 4)


func damage_unit_at(
	ui: int,
	dmg: float,
	slow_factor: float,
	slow_dur: float,
	poison_dps: float,
	poison_dur: float,
	flash_white: bool,
	armor_pierce: bool,
	from_nuke: bool,
	apply_burn: bool
) -> bool:
	var u: Dictionary = units[ui]
	var remaining_dmg: float = dmg

	if not from_nuke:
		var boss_idx: int = find_protecting_boss_index(u)
		if boss_idx != -1:
			var boss: Dictionary = units[boss_idx]
			var s_hp: float = float(boss["shield_hp"])
			boss["shield_flash"] = 0.16
			if boss_idx != ui:
				tracers.append({"from": boss["pos"], "to": u["pos"], "life": 0.15, "max_life": 0.15, "color": Color("#38bdf8")})
				rings.append({"pos": u["pos"], "max_r": float(u["radius"]) + 6.0, "life": 0.15, "max_life": 0.15, "color": Color("#38bdf8")})
			if remaining_dmg <= s_hp:
				boss["shield_hp"] = s_hp - remaining_dmg
				spawn_burst(u["pos"], Color("#38bdf8"), 3)
				return false
			else:
				remaining_dmg -= s_hp
				boss["shield_hp"] = 0.0
				spawn_burst(boss["pos"], Color("#38bdf8"), 14)
				spawn_float_text(boss["pos"] + Vector2(0.0, -20.0), "护盾击破!", Color("#38bdf8"))
	else:
		var own_s: float = float(u["shield_hp"])
		if own_s > 0.0:
			if remaining_dmg <= own_s:
				u["shield_hp"] = own_s - remaining_dmg
				return false
			remaining_dmg -= own_s
			u["shield_hp"] = 0.0

	var effective_dmg: float = remaining_dmg
	if not armor_pierce and not from_nuke:
		effective_dmg = remaining_dmg * (1.0 - float(u["armor"]))

	var new_hp: float = float(u["hp"]) - effective_dmg
	u["hp"] = new_hp
	if flash_white:
		u["hit_flash"] = 0.08
	if apply_burn:
		u["burn_timer"] = 0.55
	if slow_dur > 0.0:
		u["slow_factor"] = minf(float(u["slow_factor"]), slow_factor)
		u["slow_timer"] = maxf(float(u["slow_timer"]), slow_dur)
	if poison_dur > 0.0 and poison_dps > 0.0:
		u["poison_dps"] = maxf(float(u["poison_dps"]), poison_dps)
		u["poison_timer"] = maxf(float(u["poison_timer"]), poison_dur)

	if new_hp <= 0.0:
		var u_pos: Vector2 = u["pos"]
		var u_kind: String = str(u["kind"])
		var u_side: String = str(u["side"])
		var def_side: String = str(u["target_side"])
		var reward: int = int(u["reward"])
		side_gold[def_side] = int(side_gold[def_side]) + reward
		side_stats[def_side]["kills"] = int(side_stats[def_side]["kills"]) + 1
		spawn_burst(u_pos, u["color"], 12 if u_kind == "boss" else 7)
		units.remove_at(ui)

		if u_kind == "apc" and not from_nuke:
			var apc_row: int = int(u.get("spawn_row", clampi(pos_to_cell(u_pos).y, 0, GRID_ROWS - 1)))
			spawn_unit(u_side, "infantry", apc_row, u_pos + Vector2(0.0, -10.0))
			spawn_unit(u_side, "infantry", apc_row, u_pos)
			spawn_unit(u_side, "infantry", apc_row, u_pos + Vector2(0.0, 10.0))
		elif u_kind == "bomber" and not from_nuke:
			explode_bomber_against_buildings(u_pos, u_side, def_side, 200.0 * ArenaData.get_attack_tech_mult(round_num))
		return true
	return false


func spawn_burst(pos: Vector2, color: Color, count: int) -> void:
	for i in range(count):
		var ang: float = randf() * TAU
		var spd: float = randf_range(35.0, 125.0)
		var life: float = randf_range(0.18, 0.38)
		particles.append({
			"pos": pos,
			"vel": Vector2.from_angle(ang) * spd,
			"life": life,
			"max_life": life,
			"color": color,
		})


func spawn_float_text(pos: Vector2, text: String, color: Color) -> void:
	float_texts.append({
		"pos": pos,
		"text": text,
		"life": 1.0,
		"max_life": 1.0,
		"color": color,
	})


func update_effects(dt: float) -> void:
	for i in range(particles.size() - 1, -1, -1):
		var p: Dictionary = particles[i]
		var life: float = float(p["life"]) - dt
		if life <= 0.0:
			particles.remove_at(i)
		else:
			p["life"] = life
			p["pos"] = p["pos"] + p["vel"] * dt
			p["vel"] = p["vel"] * 0.92

	for i in range(rings.size() - 1, -1, -1):
		var r: Dictionary = rings[i]
		var life: float = float(r["life"]) - dt
		if life <= 0.0:
			rings.remove_at(i)
		else:
			r["life"] = life

	for i in range(float_texts.size() - 1, -1, -1):
		var f: Dictionary = float_texts[i]
		var life: float = float(f["life"]) - dt
		if life <= 0.0:
			float_texts.remove_at(i)
		else:
			f["life"] = life
			f["pos"] = f["pos"] + Vector2(0.0, -24.0 * dt)

	for i in range(tracers.size() - 1, -1, -1):
		var tr: Dictionary = tracers[i]
		var life: float = float(tr["life"]) - dt
		if life <= 0.0:
			tracers.remove_at(i)
		else:
			tr["life"] = life


# ==============================================================================
# 绘制系统
# ==============================================================================
func _draw() -> void:
	var font: Font = ui_font if ui_font != null else ThemeDB.fallback_font
	draw_rect(Rect2(0.0, 0.0, VIEW_W, VIEW_H), Color("#070d1a"), true)

	if shake_timer > 0.0:
		var amp: float = shake_timer * 12.0
		draw_set_transform(Vector2(randf_range(-amp, amp), randf_range(-amp, amp)))

	draw_arena_grid(font)
	draw_buildings_layer()
	draw_prep_fog_and_overlays(font)
	draw_units_layer()
	draw_effects_layer(font)

	draw_set_transform(Vector2.ZERO)
	draw_hud(font)

	if match_phase == "lobby":
		draw_lobby_overlay(font)
	elif match_phase == "briefing":
		draw_briefing_overlay(font)
	elif match_phase == "gameover":
		draw_gameover_overlay(font)


func draw_arena_grid(font: Font) -> void:
	for cy in range(GRID_ROWS):
		# 左右两侧行号标尺（方便对照 AI 决策坐标）
		var ry: float = GRID_ORIGIN.y + (float(cy) + 0.5) * TILE_SIZE + 5.0
		draw_string(font, Vector2(0.0, ry), str(cy), HORIZONTAL_ALIGNMENT_CENTER, 30.0, 12, Color("#64748b"))
		draw_string(font, Vector2(VIEW_W - 30.0, ry), str(cy), HORIZONTAL_ALIGNMENT_CENTER, 30.0, 12, Color("#64748b"))

		for cx in range(GRID_COLS):
			var rect := Rect2(GRID_ORIGIN + Vector2(float(cx) * TILE_SIZE, float(cy) * TILE_SIZE), Vector2(TILE_SIZE, TILE_SIZE))
			var col: Color
			if cx == ArenaData.BLUE_BASE_X:
				col = Color("#0c2d48") if cy % 2 == 0 else Color("#0a253c")
			elif cx == ArenaData.RED_BASE_X:
				col = Color("#45101b") if cy % 2 == 0 else Color("#380c15")
			elif cx == ArenaData.BLUE_SPAWN_X:
				col = Color("#162338")
			elif cx == ArenaData.RED_SPAWN_X:
				col = Color("#2b1824")
			elif cx <= ArenaData.BLUE_MAX_X:
				col = Color("#0f1b2e") if (cx + cy) % 2 == 0 else Color("#0c1626")
			else:
				col = Color("#1f131b") if (cx + cy) % 2 == 0 else Color("#190f16")
			draw_rect(rect, col, true)
			draw_rect(rect, Color("#1e293b"), false, 1.0)

	# 阵营分界与大本营标识
	var mid_x: float = GRID_ORIGIN.x + float(ArenaData.RED_SPAWN_X) * TILE_SIZE
	draw_line(Vector2(mid_x, GRID_ORIGIN.y), Vector2(mid_x, GRID_ORIGIN.y + PLAYFIELD_H), Color("#475569"), 2.0)
	var blue_chars: Array[String] = ["蓝", "方", "基", "地"]
	var red_chars: Array[String] = ["红", "方", "基", "地"]
	for ci in range(4):
		var cy_pos: float = GRID_ORIGIN.y + PLAYFIELD_H * 0.5 - 32.0 + float(ci) * 22.0
		draw_string(font, Vector2(GRID_ORIGIN.x + 2.0, cy_pos), blue_chars[ci], HORIZONTAL_ALIGNMENT_CENTER, TILE_SIZE - 4.0, 14, Color("#38bdf8"))
		draw_string(font, Vector2(GRID_ORIGIN.x + PLAYFIELD_W - TILE_SIZE + 2.0, cy_pos), red_chars[ci], HORIZONTAL_ALIGNMENT_CENTER, TILE_SIZE - 4.0, 14, Color("#f87171"))

	# 准备阶段显示可见阵营的前线已部署兵力数量（受迷雾隐藏的一方不显示）
	if match_phase == "prep":
		for side in ["blue", "red"]:
			if should_hide_side_in_prep(side):
				continue
			var row_cnts: Dictionary = {}
			var q: Array = spawn_queues[side]
			for item in q:
				var r: int = int(item["row"])
				row_cnts[r] = int(row_cnts.get(r, 0)) + 1
			var sx: int = ArenaData.BLUE_SPAWN_X if side == "blue" else ArenaData.RED_SPAWN_X
			var badge_col: Color = Color("#38bdf8") if side == "blue" else Color("#f87171")
			for r_key in row_cnts.keys():
				var r_i: int = int(r_key)
				var pt: Vector2 = cell_center(Vector2i(sx, r_i))
				draw_circle(pt, 12.0, Color(badge_col.r, badge_col.g, badge_col.b, 0.30))
				draw_arc(pt, 12.0, 0.0, TAU, 18, badge_col, 1.5)
				draw_string(font, Vector2(pt.x - 16.0, pt.y + 4.0), "x%d" % int(row_cnts[r_key]), HORIZONTAL_ALIGNMENT_CENTER, 32.0, 11, Color("#f8fafc"))

		# 手动玩家选中的出兵行高亮
		if str(side_configs[active_human_side]["controller"]) == "human" and not bool(side_ready[active_human_side]):
			var my_sx: int = ArenaData.BLUE_SPAWN_X if active_human_side == "blue" else ArenaData.RED_SPAWN_X
			var row_rect := Rect2(GRID_ORIGIN + Vector2(float(my_sx) * TILE_SIZE, float(selected_spawn_row) * TILE_SIZE), Vector2(TILE_SIZE, TILE_SIZE))
			draw_rect(row_rect, Color(0.99, 0.88, 0.28, 0.25), true)
			draw_rect(row_rect, Color("#fde047"), false, 2.0)

			var hcell: Vector2i = pos_to_cell(hover_pos)
			if is_inside_grid(hcell) and selected_building_id == -1 and selected_build_idx != 9:
				var hrect := Rect2(GRID_ORIGIN + Vector2(float(hcell.x) * TILE_SIZE, float(hcell.y) * TILE_SIZE), Vector2(TILE_SIZE, TILE_SIZE))
				var def: Dictionary = building_defs[selected_build_idx]
				var ok: bool = ArenaData.is_valid_build_cell(active_human_side, hcell) and find_building_index_at_cell(hcell) == -1 and int(side_gold[active_human_side]) >= int(def["cost"])
				var hc: Color = Color(0.13, 0.77, 0.37, 0.28) if ok else Color(0.94, 0.27, 0.27, 0.25)
				draw_rect(hrect, hc, true)
				if ok and float(def["range"]) > 0.0:
					var rng: float = float(def["range"]) * MAP_SCALE
					draw_circle(cell_center(hcell), rng, Color(0.28, 0.87, 0.50, 0.08))
					draw_arc(cell_center(hcell), rng, 0.0, TAU, 40, Color("#4ade80"), 1.3)


func draw_prep_fog_and_overlays(font: Font) -> void:
	# 玩家操控一方时，回合开始前将对手半场完全笼罩在战争迷雾中
	if match_phase == "prep":
		for side in ["blue", "red"]:
			if should_hide_side_in_prep(side):
				var fx0: int = ArenaData.BLUE_MIN_X if side == "blue" else ArenaData.RED_SPAWN_X
				var fcols: int = (ArenaData.BLUE_SPAWN_X - ArenaData.BLUE_MIN_X + 1) if side == "blue" else (ArenaData.RED_MAX_X - ArenaData.RED_SPAWN_X + 1)
				var fog_rect := Rect2(GRID_ORIGIN + Vector2(float(fx0) * TILE_SIZE, 0.0), Vector2(float(fcols) * TILE_SIZE, PLAYFIELD_H))
				draw_rect(fog_rect, Color(0.03, 0.06, 0.12, 0.86), true)
				draw_rect(fog_rect, Color(0.35, 0.45, 0.60, 0.45), false, 1.5)
				draw_string(font, Vector2(fog_rect.position.x, fog_rect.position.y + fog_rect.size.y * 0.5 - 8.0), "对方布置保密中", HORIZONTAL_ALIGNMENT_CENTER, fog_rect.size.x, 22, Color("#94a3b8"))
				draw_string(font, Vector2(fog_rect.position.x, fog_rect.position.y + fog_rect.size.y * 0.5 + 20.0), "本回合开始后揭晓全部防御与兵力", HORIZONTAL_ALIGNMENT_CENTER, fog_rect.size.x, 13, Color("#64748b"))

		# 绘制己方（或双 AI 观战时双方）已锁定的 3x3 空袭区域
		for side in ["blue", "red"]:
			if should_hide_side_in_prep(side):
				continue
			var ptl: Vector2i = pending_airstrikes[side]
			if ptl.x >= 0:
				var prect := Rect2(GRID_ORIGIN + Vector2(float(ptl.x) * TILE_SIZE, float(ptl.y) * TILE_SIZE), Vector2(TILE_SIZE * 3.0, TILE_SIZE * 3.0))
				var pcol: Color = Color("#38bdf8") if side == "blue" else Color("#f87171")
				draw_rect(prect, Color(pcol.r, pcol.g, pcol.b, 0.16), true)
				draw_rect(prect, pcol, false, 2.0)
				draw_string(font, Vector2(prect.position.x, prect.position.y + prect.size.y * 0.5 + 5.0), "已锁定 3×3 空袭", HORIZONTAL_ALIGNMENT_CENTER, prect.size.x, 12, Color("#fde047"))

		# 手动玩家选中呼叫空袭时，在迷雾上层显示 3x3 瞄准预览
		if str(side_configs[active_human_side]["controller"]) == "human" and not bool(side_ready[active_human_side]) and selected_build_idx == 9 and selected_building_id == -1:
			var hcell: Vector2i = pos_to_cell(hover_pos)
			var opp_s: String = "red" if active_human_side == "blue" else "blue"
			if is_inside_grid(hcell) and ArenaData.is_valid_build_cell(opp_s, hcell):
				var tl: Vector2i = clamp_airstrike_top_left(active_human_side, hcell)
				var zrect := Rect2(GRID_ORIGIN + Vector2(float(tl.x) * TILE_SIZE, float(tl.y) * TILE_SIZE), Vector2(TILE_SIZE * 3.0, TILE_SIZE * 3.0))
				var ready_air: bool = can_use_airstrike(active_human_side)
				var zc: Color = Color("#facc15") if ready_air else Color("#f87171")
				draw_rect(zrect, Color(zc.r, zc.g, zc.b, 0.22), true)
				draw_rect(zrect, zc, false, 2.2)
				var z_lbl: String = "3×3 空袭范围" if ready_air else ("第2回合解锁" if round_num < 2 else "空袭冷却中")
				draw_string(font, Vector2(zrect.position.x, zrect.position.y + zrect.size.y * 0.5 + 5.0), z_lbl, HORIZONTAL_ALIGNMENT_CENTER, zrect.size.x, 13, zc)
	elif match_phase == "battle" and selected_build_idx == 9:
		# 战斗中手动玩家瞄准 3x3 空袭预览
		var hcell: Vector2i = pos_to_cell(hover_pos)
		if is_inside_grid(hcell):
			var b_side: String = ""
			if ArenaData.is_valid_build_cell("red", hcell) and str(side_configs["blue"]["controller"]) == "human":
				b_side = "blue"
			elif ArenaData.is_valid_build_cell("blue", hcell) and str(side_configs["red"]["controller"]) == "human":
				b_side = "red"
			if not b_side.is_empty():
				var tl: Vector2i = clamp_airstrike_top_left(b_side, hcell)
				var zrect := Rect2(GRID_ORIGIN + Vector2(float(tl.x) * TILE_SIZE, float(tl.y) * TILE_SIZE), Vector2(TILE_SIZE * 3.0, TILE_SIZE * 3.0))
				var ready_air: bool = can_use_airstrike(b_side)
				var zc: Color = Color("#facc15") if ready_air else Color("#f87171")
				draw_rect(zrect, Color(zc.r, zc.g, zc.b, 0.22), true)
				draw_rect(zrect, zc, false, 2.2)
				var z_lbl: String = "点击轰炸 3×3" if ready_air else ("第2回合解锁" if round_num < 2 else "空袭冷却中")
				draw_string(font, Vector2(zrect.position.x, zrect.position.y + zrect.size.y * 0.5 + 5.0), z_lbl, HORIZONTAL_ALIGNMENT_CENTER, zrect.size.x, 13, zc)


func draw_buildings_layer() -> void:
	# 火炉常驻热浪圈（受迷雾隐藏的一方不绘制）
	for b in buildings:
		if should_hide_side_in_prep(str(b["side"])):
			continue
		if str(b["mode"]) == "furnace":
			var bp: Vector2 = b["pos"]
			var br: float = float(b["range"])
			draw_circle(bp, br, Color(0.94, 0.27, 0.27, 0.07 + float(b["pulse_visual"]) * 0.22))
			draw_arc(bp, br, 0.0, TAU, 36, Color(0.98, 0.45, 0.25, 0.35), 1.2)

	if selected_building_id != -1:
		var sidx: int = find_building_index_by_id(selected_building_id)
		if sidx != -1 and not should_hide_side_in_prep(str(buildings[sidx]["side"])):
			var sb: Dictionary = buildings[sidx]
			if float(sb["range"]) > 0.0:
				var sc: Color = sb["color"]
				draw_circle(sb["pos"], float(sb["range"]), Color(sc.r, sc.g, sc.b, 0.10))
				draw_arc(sb["pos"], float(sb["range"]), 0.0, TAU, 44, sc, 1.6)

	for b in buildings:
		if should_hide_side_in_prep(str(b["side"])):
			continue
		draw_building(b)


func draw_building(b: Dictionary) -> void:
	var bp: Vector2 = b["pos"]
	var bc: Color = b["color"]
	var btype: String = str(b["type"])
	var lv: int = int(b["level"])
	var ang: float = float(b["angle"])
	var is_sel: bool = int(b["id"]) == selected_building_id
	var side_col: Color = Color("#38bdf8") if str(b["side"]) == "blue" else Color("#f87171")
	var s: float = MAP_SCALE
	var half_b: float = 18.0 * s

	var base_fill: Color = Color("#ffffff") if float(b["hit_flash"]) > 0.0 else Color("#1e293b")
	draw_rect(Rect2(bp - Vector2(half_b, half_b), Vector2(half_b * 2.0, half_b * 2.0)), base_fill, true)
	draw_rect(Rect2(bp - Vector2(half_b, half_b), Vector2(half_b * 2.0, half_b * 2.0)), Color("#fde047") if is_sel else side_col, false, 2.0 if is_sel else 1.5)

	var dir: Vector2 = Vector2.from_angle(ang)
	var perp: Vector2 = Vector2(-dir.y, dir.x)

	match btype:
		"barricade":
			# 厚重沙袋/钢板路障
			draw_rect(Rect2(bp - Vector2(14.0 * s, 14.0 * s), Vector2(28.0 * s, 28.0 * s)), Color("#475569"), true)
			draw_rect(Rect2(bp - Vector2(11.0 * s, 11.0 * s), Vector2(22.0 * s, 22.0 * s)), Color("#64748b"), true)
			draw_line(bp + Vector2(-11.0 * s, -11.0 * s), bp + Vector2(11.0 * s, 11.0 * s), Color("#cbd5e1"), 2.0)
			draw_line(bp + Vector2(11.0 * s, -11.0 * s), bp + Vector2(-11.0 * s, 11.0 * s), Color("#cbd5e1"), 2.0)
		"cheval":
			# 拒马反装甲刺障
			draw_line(bp + Vector2(-13.0 * s, -13.0 * s), bp + Vector2(13.0 * s, 13.0 * s), Color("#e2e8f0"), 3.2)
			draw_line(bp + Vector2(13.0 * s, -13.0 * s), bp + Vector2(-13.0 * s, 13.0 * s), Color("#e2e8f0"), 3.2)
			draw_line(bp + Vector2(-14.0 * s, 0.0), bp + Vector2(14.0 * s, 0.0), Color("#facc15"), 2.4)
			draw_circle(bp, 4.0 * s, Color("#ef4444"))
		"rapid":
			draw_circle(bp, 11.0 * s, bc)
			draw_line(bp + perp * (3.0 * s), bp + perp * (3.0 * s) + dir * (17.0 * s), Color("#f8fafc"), 2.2 * s)
			draw_line(bp - perp * (3.0 * s), bp - perp * (3.0 * s) + dir * (17.0 * s), Color("#f8fafc"), 2.2 * s)
		"cannon":
			draw_circle(bp, 12.0 * s, bc)
			draw_line(bp, bp + dir * (17.0 * s), Color("#f8fafc"), 5.5 * s)
		"frost":
			draw_circle(bp, 11.5 * s, bc)
			draw_line(bp, bp + dir * (16.0 * s), Color("#e0f2fe"), 3.4 * s)
		"poison":
			draw_circle(bp, 11.5 * s, bc)
			draw_line(bp, bp + dir * (16.0 * s), Color("#d9f99d"), 3.4 * s)
		"pierce":
			draw_circle(bp, 11.0 * s, bc)
			draw_line(bp + perp * (4.0 * s), bp + perp * (4.0 * s) + dir * (19.0 * s), Color("#fae8ff"), 2.2 * s)
			draw_line(bp - perp * (4.0 * s), bp - perp * (4.0 * s) + dir * (19.0 * s), Color("#fae8ff"), 2.2 * s)
		"boomerang":
			draw_circle(bp, 11.0 * s, bc)
			var ta: Vector2 = bp + Vector2.from_angle(ang + 0.85) * (13.0 * s)
			var tb: Vector2 = bp + Vector2.from_angle(ang - 0.85) * (13.0 * s)
			draw_polyline(PackedVector2Array([ta, bp + dir * (13.0 * s), tb]), Color("#fefce8"), 3.2 * s)
		"furnace":
			var glow: float = 1.0 + float(b["pulse_visual"]) * 0.45
			draw_circle(bp, 13.0 * s, Color("#7f1d1d"))
			draw_circle(bp, 8.2 * s * glow, Color("#ef4444"))
			draw_circle(bp, 4.5 * s * glow, Color("#fef08a"))

	# 等级星点
	for li in range(lv):
		var px: float = bp.x + (-8.0 + float(li) * 8.0) * s
		draw_circle(Vector2(px, bp.y + 13.0 * s), 2.1 * s, Color("#fde047"))

	# 建筑血条（受损时显示）
	var mhp: float = float(b["max_hp"])
	var chp: float = float(b["hp"])
	if chp < mhp:
		var bw: float = 30.0 * s
		var bx: float = bp.x - bw * 0.5
		var by: float = bp.y - half_b - 5.0
		var ratio: float = clampf(chp / mhp, 0.0, 1.0)
		draw_rect(Rect2(bx, by, bw, 3.5), Color("#0f172a"), true)
		draw_rect(Rect2(bx, by, bw * ratio, 3.5), Color("#4ade80") if ratio > 0.45 else Color("#f87171"), true)


func draw_local_poly(origin: Vector2, dir: Vector2, perp: Vector2, local_pts: Array[Vector2], col: Color) -> void:
	var pts := PackedVector2Array()
	for lp in local_pts:
		pts.append(origin + dir * lp.x + perp * lp.y)
	draw_colored_polygon(pts, col)


func draw_local_rect(origin: Vector2, dir: Vector2, perp: Vector2, cx: float, cy: float, hw: float, hh: float, col: Color) -> void:
	draw_local_poly(origin, dir, perp, [
		Vector2(cx - hw, cy - hh),
		Vector2(cx + hw, cy - hh),
		Vector2(cx + hw, cy + hh),
		Vector2(cx - hw, cy + hh),
	], col)


func draw_units_layer() -> void:
	for u in units:
		draw_unit(u)

	# 叠绘 Boss 巨坦长条范围能量护盾
	var bounds: Rect2 = get_grid_rect()
	for u in units:
		var s_hp: float = float(u["shield_hp"])
		if s_hp <= 0.0:
			continue
		var up: Vector2 = u["pos"]
		var dir: Vector2 = Vector2.from_angle(float(u["angle"]))
		var perp: Vector2 = Vector2(-dir.y, dir.x)
		var hl: float = 56.0 * MAP_SCALE
		var hw: float = 22.0 * MAP_SCALE
		var raw_pts: Array[Vector2] = [
			up - dir * hl + perp * hw,
			up + dir * hl + perp * hw,
			up + dir * hl - perp * hw,
			up - dir * hl - perp * hw,
		]
		var poly := PackedVector2Array()
		for pt in raw_pts:
			poly.append(Vector2(
				clampf(pt.x, bounds.position.x + 2.0, bounds.end.x - 2.0),
				clampf(pt.y, bounds.position.y + 2.0, bounds.end.y - 2.0)
			))
		var fl: float = float(u["shield_flash"])
		var fill_c: Color = Color(0.22, 0.74, 0.97, 0.22 + fl * 1.4)
		var line_c: Color = Color("#e0f2fe") if fl > 0.0 else Color(0.22, 0.85, 1.0, 0.80)
		draw_colored_polygon(poly, fill_c)
		var out_p := PackedVector2Array(poly)
		out_p.append(poly[0])
		draw_polyline(out_p, line_c, 2.0)


func draw_unit(u: Dictionary) -> void:
	var up: Vector2 = u["pos"]
	var ur: float = float(u["radius"])
	var ang: float = float(u["angle"])
	var dir: Vector2 = Vector2.from_angle(ang)
	var perp: Vector2 = Vector2(-dir.y, dir.x)
	var s: float = MAP_SCALE
	var s_dir: Vector2 = dir * s
	var s_perp: Vector2 = perp * s
	var kind: String = str(u["kind"])
	var side_ring: Color = Color("#38bdf8") if str(u["side"]) == "blue" else Color("#fb7185")
	var ec: Color = u["color"]

	if float(u["hit_flash"]) > 0.0:
		ec = Color("#ffffff")
	elif float(u["burn_timer"]) > 0.0:
		ec = ec.lerp(Color("#fb923c"), 0.55)
	elif float(u["poison_timer"]) > 0.0:
		ec = ec.lerp(Color("#a3e635"), 0.50)
	elif float(u["slow_timer"]) > 0.0:
		ec = ec.lerp(Color("#7dd3fc"), 0.55)

	# 阵营底圈（一眼区分蓝军/红军）
	draw_arc(up, ur + 1.5, 0.0, TAU, 18, side_ring, 1.6)

	var tread_col: Color = Color("#0f172a")
	var shade_col: Color = ec.darkened(0.28)
	var accent_col: Color = ec.lightened(0.22)

	match kind:
		"infantry":
			var sway: float = sin(float(u["walk_phase"])) * 1.5
			var bp: Vector2 = up + s_perp * (sway * 0.35)
			draw_line(bp + s_dir * 2.0 + s_perp * 3.0, bp + s_dir * 12.0 + s_perp * 2.2, Color("#cbd5e1"), 2.0 * s)
			draw_circle(bp, 5.4 * s, ec)
			draw_circle(bp + s_dir * 1.4, 2.2 * s, accent_col)
		"recon":
			draw_local_rect(up, s_dir, s_perp, 6.0, -7.5, 3.0, 2.0, tread_col)
			draw_local_rect(up, s_dir, s_perp, 6.0, 7.5, 3.0, 2.0, tread_col)
			draw_local_rect(up, s_dir, s_perp, -6.0, -7.5, 3.0, 2.0, tread_col)
			draw_local_rect(up, s_dir, s_perp, -6.0, 7.5, 3.0, 2.0, tread_col)
			draw_local_rect(up, s_dir, s_perp, 0.0, 0.0, 10.5, 6.0, ec)
			draw_line(up - s_dir * 2.0, up + s_dir * 11.5, Color("#f8fafc"), 1.8 * s)
		"bomber":
			draw_local_rect(up, s_dir, s_perp, 0.0, 0.0, 11.5, 6.5, Color("#27272a"))
			draw_local_rect(up, s_dir, s_perp, 6.5, 0.0, 2.4, 6.0, Color("#facc15"))
			draw_local_rect(up, s_dir, s_perp, -1.5, 0.0, 5.0, 5.0, ec)
			var blink: bool = (Time.get_ticks_msec() / 160) % 2 == 0
			draw_circle(up - s_dir * 1.5, 3.4 * s, Color("#fef08a") if blink else Color("#991b1b"))
		"apc":
			draw_local_rect(up, s_dir, s_perp, 0.0, 0.0, 13.0, 7.8, ec)
			draw_circle(up + s_dir * 2.0, 4.8 * s, accent_col)
			draw_line(up + s_dir * 2.0, up + s_dir * 14.5, Color("#e2e8f0"), 2.5 * s)
		"tank":
			draw_local_rect(up, s_dir, s_perp, 0.0, -11.0, 14.0, 3.2, tread_col)
			draw_local_rect(up, s_dir, s_perp, 0.0, 11.0, 14.0, 3.2, tread_col)
			draw_local_rect(up, s_dir, s_perp, 0.0, 0.0, 13.0, 8.8, ec)
			draw_local_rect(up, s_dir, s_perp, 1.0, 0.0, 6.5, 5.5, accent_col)
			draw_line(up + s_dir * 3.0, up + s_dir * 19.5, Color("#e2e8f0"), 3.4 * s)
		"boss":
			draw_local_rect(up, s_dir, s_perp, 0.0, -14.5, 18.0, 4.2, tread_col)
			draw_local_rect(up, s_dir, s_perp, 0.0, 14.5, 18.0, 4.2, tread_col)
			draw_local_rect(up, s_dir, s_perp, 0.0, 0.0, 17.5, 11.5, ec)
			draw_local_rect(up, s_dir, s_perp, 7.5, 0.0, 2.2, 9.5, Color("#facc15"))
			draw_local_rect(up, s_dir, s_perp, -1.0, 0.0, 8.5, 7.0, shade_col)
			draw_line(up + s_dir * 4.0 + s_perp * 3.0, up + s_dir * 23.0 + s_perp * 3.0, Color("#f8fafc"), 3.6 * s)
			draw_line(up + s_dir * 4.0 - s_perp * 3.0, up + s_dir * 23.0 - s_perp * 3.0, Color("#f8fafc"), 3.6 * s)
			draw_circle(up - s_dir * 10.5, 4.0 * s, Color("#38bdf8") if float(u["shield_hp"]) > 0.0 else Color("#475569"))

	# 血条与护盾条
	var mhp: float = float(u["max_hp"])
	var chp: float = float(u["hp"])
	var bw: float = ur * 2.2
	var bx: float = up.x - bw * 0.5
	var by: float = up.y - ur - 7.0
	if chp < mhp or kind == "boss":
		var ratio: float = clampf(chp / mhp, 0.0, 1.0)
		draw_rect(Rect2(bx, by, bw, 3.5), Color("#0f172a"), true)
		draw_rect(Rect2(bx, by, bw * ratio, 3.5), Color("#4ade80") if ratio > 0.45 else Color("#f87171"), true)
	if float(u["shield_max"]) > 0.0 and float(u["shield_hp"]) > 0.0:
		var sr: float = clampf(float(u["shield_hp"]) / float(u["shield_max"]), 0.0, 1.0)
		draw_rect(Rect2(bx, by - 4.8, bw, 3.5), Color("#0f172a"), true)
		draw_rect(Rect2(bx, by - 4.8, bw * sr, 3.5), Color("#38bdf8"), true)


func draw_effects_layer(font: Font) -> void:
	for tr in tracers:
		var a: float = clampf(float(tr["life"]) / float(tr["max_life"]), 0.0, 1.0)
		var tc: Color = tr["color"]
		tc.a = a * 0.9
		draw_line(tr["from"], tr["to"], tc, 2.2)

	for p in projectiles:
		var pp: Vector2 = p["pos"]
		var pc: Color = p["color"]
		var mode: String = str(p["mode"])
		if mode == "pierce":
			var dir: Vector2 = p["dir"]
			draw_line(pp - dir * 18.0, pp + dir * 3.0, Color(pc.r, pc.g, pc.b, 0.45), 5.5)
			draw_line(pp - dir * 15.0, pp + dir * 2.0, Color("#fdf4ff"), 2.2)
		elif mode == "boomerang":
			var spin: float = float(p["spin"])
			var a1: Vector2 = pp + Vector2.from_angle(spin) * 8.0
			var a2: Vector2 = pp + Vector2.from_angle(spin + 2.2) * 8.0
			var el: Vector2 = pp + Vector2.from_angle(spin + 1.1) * 3.2
			draw_polyline(PackedVector2Array([a1, el, a2]), pc, 3.4)
		else:
			draw_circle(pp, 3.8, Color(pc.r, pc.g, pc.b, 0.45))
			draw_circle(pp, 2.2, Color("#f8fafc"))

	for r in rings:
		var ratio: float = 1.0 - clampf(float(r["life"]) / float(r["max_life"]), 0.0, 1.0)
		var rc: Color = r["color"]
		rc.a = (1.0 - ratio) * 0.78
		draw_arc(r["pos"], float(r["max_r"]) * (0.20 + 0.80 * ratio), 0.0, TAU, 36, rc, 2.4)

	for pt in particles:
		var pr: float = clampf(float(pt["life"]) / float(pt["max_life"]), 0.0, 1.0)
		var ptc: Color = pt["color"]
		ptc.a = pr
		draw_circle(pt["pos"], 3.2 * pr, ptc)

	# 绘制进行中的 3x3 空袭预警框与战机影子
	for st in active_airstrikes:
		var prog: float = clampf(float(st["progress"]), 0.0, 1.0)
		var x0: int = int(st["x0"])
		var y0: int = int(st["y0"])
		if not bool(st["detonated"]):
			var zrect := Rect2(GRID_ORIGIN + Vector2(float(x0) * TILE_SIZE, float(y0) * TILE_SIZE), Vector2(TILE_SIZE * 3.0, TILE_SIZE * 3.0))
			var pulse: float = 0.55 + 0.45 * sin(float(Time.get_ticks_msec()) * 0.025)
			draw_rect(zrect, Color(0.96, 0.25, 0.25, 0.18 * pulse), true)
			draw_rect(zrect, Color(0.99, 0.88, 0.28, pulse), false, 2.2)
		var spos: Vector2 = st["start_pos"].lerp(st["end_pos"], prog)
		var sdir: Vector2 = (st["end_pos"] - st["start_pos"]).normalized()
		var sperp: Vector2 = Vector2(-sdir.y, sdir.x)
		var wing_p: Array[Vector2] = [
			Vector2(20.0, 0.0), Vector2(-10.0, -64.0), Vector2(-28.0, -58.0),
			Vector2(-16.0, -12.0), Vector2(-16.0, 12.0), Vector2(-28.0, 58.0), Vector2(-10.0, 64.0),
		]
		var body_p: Array[Vector2] = [
			Vector2(58.0, 0.0), Vector2(34.0, -8.0), Vector2(-44.0, -9.0),
			Vector2(-58.0, -4.0), Vector2(-58.0, 4.0), Vector2(-44.0, 9.0), Vector2(34.0, 8.0),
		]
		draw_local_poly(spos, sdir * 1.08, sperp * 1.08, wing_p, Color(0.0, 0.0, 0.0, 0.18))
		draw_local_poly(spos, sdir * 1.08, sperp * 1.08, body_p, Color(0.0, 0.0, 0.0, 0.18))
		draw_local_poly(spos, sdir, sperp, wing_p, Color(0.0, 0.0, 0.0, 0.44))
		draw_local_poly(spos, sdir, sperp, body_p, Color(0.0, 0.0, 0.0, 0.44))

	for ft in float_texts:
		var fr: float = clampf(float(ft["life"]) / float(ft["max_life"]), 0.0, 1.0)
		var ftc: Color = ft["color"]
		ftc.a = fr
		draw_string(font, ft["pos"], ft["text"], HORIZONTAL_ALIGNMENT_CENTER, -1.0, 13, ftc)


func draw_hud(font: Font) -> void:
	# 顶部双阵营信息栏
	draw_rect(Rect2(0.0, 0.0, VIEW_W, 46.0), Color("#020617"), true)
	draw_rect(Rect2(0.0, 46.0, VIEW_W, 36.0), Color("#0b1324"), true)
	draw_line(Vector2(0.0, 46.0), Vector2(VIEW_W, 46.0), Color("#1e293b"), 1.0)
	draw_line(Vector2(0.0, 82.0), Vector2(VIEW_W, 82.0), Color("#1e293b"), 1.5)

	var b_hide: bool = should_hide_side_in_prep("blue")
	var r_hide: bool = should_hide_side_in_prep("red")
	var b_name: String = str(side_configs["blue"]["name"]).left(12)
	var r_name: String = str(side_configs["red"]["name"]).left(12)
	var b_air: String = "空袭就绪" if can_use_airstrike("blue") else ("空袭已用" if bool(side_airstrike_used_round["blue"]) else "空袭CD%d" % int(side_airstrike_cd["blue"]))
	var r_air: String = "空袭就绪" if can_use_airstrike("red") else ("空袭已用" if bool(side_airstrike_used_round["red"]) else "空袭CD%d" % int(side_airstrike_cd["red"]))
	var b_gold_txt: String = "???" if b_hide else str(int(side_gold["blue"]))
	var r_gold_txt: String = "???" if r_hide else str(int(side_gold["red"]))
	var b_info: String = "【蓝】%s 基地%d 金%s %s" % [b_name, int(side_base_hp["blue"]), b_gold_txt, b_air]
	var r_info: String = "%s 金%s 基地%d %s【红】" % [r_air, r_gold_txt, int(side_base_hp["red"]), r_name]
	draw_string(font, Vector2(12.0, 29.0), b_info, HORIZONTAL_ALIGNMENT_LEFT, 456.0, 13, Color("#7dd3fc"))
	draw_string(font, Vector2(812.0, 29.0), r_info, HORIZONTAL_ALIGNMENT_RIGHT, 456.0, 13, Color("#fca5a5"))

	# 顶部中央按钮
	draw_button(font, btn_settings, "AI 设置", Color("#1e293b"), Color("#38bdf8"), 13)
	var chat_open: bool = (chat_panel != null and chat_panel.visible)
	draw_button(font, btn_chat, "AI 对话(T)", Color("#0369a1") if chat_open else Color("#1e293b"), Color("#4ade80") if chat_open else Color("#38bdf8"), 13)
	var spd_txt: String = "1倍(F)"
	var spd_bg: Color = Color("#1e293b")
	var spd_bd: Color = Color("#38bdf8")
	if speed_mult > 4.0:
		spd_txt = "5倍(F)"
		spd_bg = Color("#b45309")
		spd_bd = Color("#fde047")
	elif speed_mult > 1.5:
		spd_txt = "2倍(F)"
		spd_bg = Color("#0284c7")
	draw_button(font, btn_speed, spd_txt, spd_bg, spd_bd, 13)
	draw_button(font, btn_restart, "重开", Color("#334155"), Color("#94a3b8"), 13)

	# 第二行：蓝红 AI 战术思路与回合播报（受迷雾隐藏的一方思路保密）
	var both_ready_now: bool = (match_phase == "prep" and bool(side_ready["blue"]) and bool(side_ready["red"]))
	var phase_cn: String = "双方已就绪" if both_ready_now else ("准备布阵" if match_phase == "prep" else ("激战中" if match_phase == "battle" else ("规则下发" if match_phase == "briefing" else "大厅")))
	var b_thought_show: String = "对方正在隐蔽部署（开战后揭晓）" if b_hide else str(side_thought["blue"])
	var r_thought_show: String = "对方正在隐蔽部署（开战后揭晓）" if r_hide else str(side_thought["red"])
	var tech_bonus_pct: int = roundi((ArenaData.get_attack_tech_mult(round_num) - 1.0) * 100.0)
	var mid_lbl: String = "第%d回合·%s" % [round_num, phase_cn] if tech_bonus_pct <= 0 else "第%d回合·军工+%d%%" % [round_num, tech_bonus_pct]
	draw_string(font, Vector2(14.0, 69.0), "蓝方思路：%s" % b_thought_show, HORIZONTAL_ALIGNMENT_LEFT, 540.0, 12, Color("#64748b") if b_hide else Color("#bae6fd"))
	draw_string(font, Vector2(552.0, 69.0), mid_lbl, HORIZONTAL_ALIGNMENT_CENTER, 176.0, 13, Color("#4ade80") if both_ready_now else Color("#fde047"))
	draw_string(font, Vector2(726.0, 69.0), "红方思路：%s" % r_thought_show, HORIZONTAL_ALIGNMENT_RIGHT, 540.0, 12, Color("#64748b") if r_hide else Color("#fecaca"))

	# 底部控制栏（y=470..600：第1行建筑与空袭 | 第2行点击建筑独立属性框 | 第3行兵种卡片与操作按钮）
	draw_rect(Rect2(0.0, 470.0, VIEW_W, VIEW_H - 470.0), Color("#020617"), true)
	draw_line(Vector2(0.0, 470.0), Vector2(VIEW_W, 470.0), Color("#1e293b"), 1.5)

	var my_human_prep: bool = (match_phase == "prep" and str(side_configs[active_human_side]["controller"]) == "human" and not bool(side_ready[active_human_side]))
	var ref_gold: int = int(side_gold[active_human_side]) if my_human_prep else int(side_gold["blue"])

	# 底部第 1 行：9 种建筑 + 第 10 格呼叫空袭按钮
	for i in range(building_defs.size()):
		var d: Dictionary = building_defs[i]
		var rect: Rect2 = btn_buildings[i]
		var active: bool = (selected_building_id == -1 and selected_build_idx == i)
		var col: Color = d["color"]
		var bg: Color = Color("#0f172a") if active else Color("#1e293b")
		var bd: Color = col if active else Color("#334155")
		draw_rect(rect, bg, true)
		draw_rect(Rect2(rect.position.x, rect.position.y, rect.size.x, 3.0), col, true)
		draw_rect(rect, bd, false, 2.0 if active else 1.1)
		draw_string(font, Vector2(rect.position.x, rect.position.y + 16.0), "[%s]%s" % [d["hotkey"], d["name"]], HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, 12, Color("#f8fafc"))
		var p_col: Color = Color("#fde047") if ref_gold >= int(d["cost"]) else Color("#f87171")
		draw_string(font, Vector2(rect.position.x, rect.position.y + 31.0), "%dg" % int(d["cost"]), HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, 11, p_col)

	# 第 10 格：呼叫空袭（第 2 回合起解锁，每回合限 1 次，CD 2 回合，炸 3x3）
	var air_side: String = active_human_side if (str(side_configs[active_human_side]["controller"]) == "human") else "blue"
	var air_ready: bool = can_use_airstrike(air_side)
	var air_active: bool = (selected_building_id == -1 and selected_build_idx == 9)
	var air_queued: bool = (pending_airstrikes[air_side].x >= 0)
	var air_col: Color = Color("#ef4444") if air_ready else Color("#64748b")
	var air_bg: Color = Color("#450a0a") if air_active else (Color("#271319") if air_ready else Color("#0f172a"))
	draw_rect(btn_airstrike, air_bg, true)
	draw_rect(Rect2(btn_airstrike.position.x, btn_airstrike.position.y, btn_airstrike.size.x, 3.0), air_col, true)
	draw_rect(btn_airstrike, Color("#fde047") if air_active else air_col, false, 2.0 if air_active else 1.2)
	draw_string(font, Vector2(btn_airstrike.position.x, btn_airstrike.position.y + 16.0), "[0]呼叫空袭", HORIZONTAL_ALIGNMENT_CENTER, btn_airstrike.size.x, 12, Color("#f8fafc") if air_ready else Color("#64748b"))
	var air_sub: String = "已锁定3×3" if air_queued else ("3×3 就绪" if air_ready else ("第2回合解锁" if round_num < 2 else ("本回合已用" if bool(side_airstrike_used_round[air_side]) else "CD %d回合" % int(side_airstrike_cd[air_side]))))
	var air_sub_col: Color = Color("#fde047") if (air_queued or air_ready) else Color("#94a3b8")
	draw_string(font, Vector2(btn_airstrike.position.x, btn_airstrike.position.y + 31.0), air_sub, HORIZONTAL_ALIGNMENT_CENTER, btn_airstrike.size.x, 10, air_sub_col)

	# 底部第 2 行：独立的炮塔/路障/空袭属性信息框（点哪个显示哪个）
	draw_selected_building_info_box(font)

	# 底部第 3 行：兵种按钮（每个兵种下方显示血量与攻击力）+ 右侧操作区
	if my_human_prep and selected_building_id != -1:
		var sidx: int = find_building_index_by_id(selected_building_id)
		if sidx != -1:
			var sb: Dictionary = buildings[sidx]
			var lv: int = int(sb["level"])
			draw_string(font, Vector2(14.0, 575.0), "已选中场上建筑（详细属性见上方信息框）  |  [U] 升级  |  [X] 出售  |  右键取消选中", HORIZONTAL_ALIGNMENT_LEFT, 780.0, 13, Color("#94a3b8"))
			var up_txt: String = "已满级" if lv >= ArenaData.MAX_BUILDING_LEVEL else "[U] 升级 (%dg)" % get_upgrade_cost(sb)
			draw_button(font, btn_upgrade, up_txt, Color("#854d0e") if lv < ArenaData.MAX_BUILDING_LEVEL else Color("#334155"), Color("#facc15"), 13)
			draw_button(font, btn_sell, "[X] 出售(+%dg)" % get_sell_value(sb), Color("#7f1d1d"), Color("#f87171"), 13)
	else:
		draw_unit_cards(font, my_human_prep)
		if my_human_prep:
			draw_button(font, btn_clear_queue, "清空派兵", Color("#334155"), Color("#94a3b8"), 13)
			var side_lbl: String = "蓝方" if active_human_side == "blue" else "红方"
			draw_button(font, btn_commit, "%s就绪 · 释放部队 (Space)" % side_lbl, Color("#15803d"), Color("#4ade80"), 14)
		elif both_ready_now:
			draw_string(font, Vector2(812.0, 567.0), "双方已就绪", HORIZONTAL_ALIGNMENT_CENTER, 108.0, 12, Color("#4ade80"))
			draw_string(font, Vector2(812.0, 585.0), "按 T 先聊天", HORIZONTAL_ALIGNMENT_CENTER, 108.0, 11, Color("#94a3b8"))
			var pulse_col: Color = Color("#16a34a") if (Time.get_ticks_msec() / 450) % 2 == 0 else Color("#15803d")
			draw_button(font, btn_commit, "确认开始本回合战斗 (Space)", pulse_col, Color("#4ade80"), 15)
		else:
			draw_string(font, Vector2(816.0, 567.0), "点击上方炮塔/路障可切换属性详情", HORIZONTAL_ALIGNMENT_LEFT, 450.0, 12, Color("#cbd5e1"))
			draw_string(font, Vector2(816.0, 586.0), "顶部【AI设置】换模型  |  [T] 与 AI 对话  |  [F] 切换 1x/2x/5x", HORIZONTAL_ALIGNMENT_LEFT, 450.0, 11, Color("#94a3b8"))


func draw_selected_building_info_box(font: Font) -> void:
	var box := Rect2(14.0, 514.0, 1252.0, 29.0)
	var accent: Color = Color("#38bdf8")
	var title_txt: String = ""
	var stat_txt: String = ""

	if selected_building_id != -1:
		var sidx: int = find_building_index_by_id(selected_building_id)
		if sidx != -1:
			var sb: Dictionary = buildings[sidx]
			var sdef: Dictionary = building_defs[int(sb["def_idx"])]
			accent = sdef["color"]
			var lv: int = int(sb["level"])
			var mode: String = str(sb["mode"])
			var rng_tiles: float = float(sb["base_range"]) / 50.0
			title_txt = "【场上 %s Lv.%d】" % [str(sdef["name"]), lv]
			if mode == "wall":
				stat_txt = "血量 %d/%d  |  攻击 0  |  已投入 %dg  —  %s" % [roundi(float(sb["hp"])), roundi(float(sb["max_hp"])), int(sb["total_spent"]), str(sdef["desc"])]
			elif mode == "cheval":
				stat_txt = "血量 %d/%d  |  反伤 %d(无视护甲) + 减速 40%%  |  已投入 %dg  —  %s" % [roundi(float(sb["hp"])), roundi(float(sb["max_hp"])), roundi(float(sb["reflect_dmg"])), int(sb["total_spent"]), str(sdef["desc"])]
			elif mode == "furnace":
				stat_txt = "血量 %d/%d  |  烫伤 %d/秒(无视护甲)  |  射程 %.1f格  |  已投入 %dg" % [roundi(float(sb["hp"])), roundi(float(sb["max_hp"])), roundi(float(sb["dmg"])), rng_tiles, int(sb["total_spent"])]
			elif float(sb["poison_dps"]) > 0.0:
				stat_txt = "血量 %d/%d  |  攻击 %d + 毒伤 %d/s(%.1fs破甲)  |  射程 %.1f格  |  已投入 %dg" % [roundi(float(sb["hp"])), roundi(float(sb["max_hp"])), roundi(float(sb["dmg"])), roundi(float(sb["poison_dps"])), float(sb["poison_dur"]), rng_tiles, int(sb["total_spent"])]
			elif mode == "boomerang":
				stat_txt = "血量 %d/%d  |  攻击 %d×2(往返)  |  冷却 %.2fs  |  射程 %.1f格  |  已投入 %dg" % [roundi(float(sb["hp"])), roundi(float(sb["max_hp"])), roundi(float(sb["dmg"])), float(sb["cooldown"]), rng_tiles, int(sb["total_spent"])]
			else:
				stat_txt = "血量 %d/%d  |  攻击 %d  |  冷却 %.2fs  |  射程 %.1f格  |  已投入 %dg" % [roundi(float(sb["hp"])), roundi(float(sb["max_hp"])), roundi(float(sb["dmg"])), float(sb["cooldown"]), rng_tiles, int(sb["total_spent"])]

	if title_txt.is_empty():
		if selected_build_idx >= 0 and selected_build_idx < building_defs.size():
			var d: Dictionary = building_defs[selected_build_idx]
			accent = d["color"]
			var mode: String = str(d["mode"])
			var rng_tiles: float = float(d["range"]) / 50.0
			title_txt = "【%s】" % str(d["name"])
			if mode == "wall":
				stat_txt = "造价 %dg  |  血量 %d  |  攻击 0  —  %s" % [int(d["cost"]), roundi(float(d["hp"])), str(d["desc"])]
			elif mode == "cheval":
				stat_txt = "造价 %dg  |  血量 %d  |  反伤 %d(破甲)+减速40%%  —  %s" % [int(d["cost"]), roundi(float(d["hp"])), roundi(float(d["reflect_dmg"])), str(d["desc"])]
			elif mode == "furnace":
				stat_txt = "造价 %dg  |  血量 %d  |  攻击 %d/秒(范围破甲)  |  射程 %.1f格  —  %s" % [int(d["cost"]), roundi(float(d["hp"])), roundi(float(d["dmg"])), rng_tiles, str(d["desc"])]
			elif float(d["poison_dps"]) > 0.0:
				stat_txt = "造价 %dg  |  血量 %d  |  攻击 %d+%d/s毒伤(破甲)  |  射程 %.1f格  —  %s" % [int(d["cost"]), roundi(float(d["hp"])), roundi(float(d["dmg"])), roundi(float(d["poison_dps"])), rng_tiles, str(d["desc"])]
			elif mode == "boomerang":
				stat_txt = "造价 %dg  |  血量 %d  |  攻击 %d×2(往返)  |  冷却 %.2fs  |  射程 %.1f格  —  %s" % [int(d["cost"]), roundi(float(d["hp"])), roundi(float(d["dmg"])), float(d["cooldown"]), rng_tiles, str(d["desc"])]
			elif mode == "pierce":
				stat_txt = "造价 %dg  |  血量 %d  |  攻击 %d(直线破甲)  |  冷却 %.2fs  |  射程 %.1f格  —  %s" % [int(d["cost"]), roundi(float(d["hp"])), roundi(float(d["dmg"])), float(d["cooldown"]), rng_tiles, str(d["desc"])]
			else:
				stat_txt = "造价 %dg  |  血量 %d  |  攻击 %d  |  冷却 %.2fs  |  射程 %.1f格  —  %s" % [int(d["cost"]), roundi(float(d["hp"])), roundi(float(d["dmg"])), float(d["cooldown"]), rng_tiles, str(d["desc"])]
		else:
			accent = Color("#ef4444")
			title_txt = "【呼叫空袭】"
			stat_txt = "免费(第2回合解锁，CD 2回合)  |  范围 3×3  |  伤害 260+35%最大生命  —  可摧毁1~2级塔/路障/拒马，重创3级核心塔"

	draw_rect(box, Color("#0b1324"), true)
	draw_rect(Rect2(box.position.x, box.position.y, 4.0, box.size.y), accent, true)
	draw_rect(box, Color(accent.r, accent.g, accent.b, 0.72), false, 1.3)
	draw_string(font, Vector2(box.position.x + 12.0, box.position.y + 19.0), title_txt + stat_txt, HORIZONTAL_ALIGNMENT_LEFT, box.size.x - 20.0, 12, accent.lightened(0.28))


func draw_unit_cards(font: Font, interactive: bool) -> void:
	var bg_col: Color = (Color("#172554") if active_human_side == "blue" else Color("#450a0a")) if interactive else Color("#0f172a")
	var tech_m: float = ArenaData.get_attack_tech_mult(round_num)
	var stat_col: Color = Color("#fde68a") if tech_m > 1.0 else Color("#cbd5e1")
	for ui in range(unit_defs.size()):
		var ud: Dictionary = unit_defs[ui]
		var r: Rect2 = btn_units[ui]
		var ucol: Color = ud["color"]
		var uid: String = str(ud["id"])
		draw_rect(r, bg_col, true)
		draw_rect(Rect2(r.position.x, r.position.y, r.size.x, 3.0), ucol, true)
		draw_rect(r, ucol if interactive else Color("#334155"), false, 1.6 if interactive else 1.1)
		draw_string(font, Vector2(r.position.x, r.position.y + 20.0), "%s %dg" % [str(ud["name"]), int(ud["cost"])], HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 13, Color("#f8fafc"))
		var hp_v: int = roundi(float(ud["hp"]) * tech_m)
		var atk_v: int = roundi(float(ud["atk_dmg"]) * tech_m)
		var stat_line: String = "血%d 攻%d" % [hp_v, atk_v]
		if uid == "tank":
			var wall_v: int = roundi(float(ud.get("atk_wall_dmg", ud["atk_dmg"])) * tech_m)
			stat_line = "血%d 墙%d/塔%d" % [hp_v, wall_v, atk_v]
		elif uid == "bomber":
			stat_line = "血%d 爆%d" % [hp_v, atk_v]
		elif uid == "boss":
			stat_line = "血%d+%d 攻%d" % [hp_v, roundi(float(ud["hp"]) * 0.5 * tech_m), atk_v]
		draw_string(font, Vector2(r.position.x, r.position.y + 38.0), stat_line, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 10, stat_col)


func draw_lobby_overlay(font: Font) -> void:
	draw_rect(Rect2(0.0, 0.0, VIEW_W, VIEW_H), Color(0.0, 0.0, 0.0, 0.70), true)
	var box := Rect2(310.0, 118.0, 660.0, 326.0)
	draw_rect(box, Color("#0b1324"), true)
	draw_rect(box, Color("#38bdf8"), false, 2.0)
	draw_string(font, Vector2(box.position.x, box.position.y + 46.0), "双边自由塔防 · AI 对垒竞技场", HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 30, Color("#f8fafc"))
	draw_string(font, Vector2(box.position.x, box.position.y + 82.0), "32×10 宽幅战场 · 全图自由放塔/路障/拒马 · 智能流场绕路或强拆 · 双方士兵不互打", HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 14, Color("#94a3b8"))

	var b_ctrl: String = _ctrl_cn(str(side_configs["blue"]["controller"]))
	var r_ctrl: String = _ctrl_cn(str(side_configs["red"]["controller"]))
	var b_card := Rect2(box.position.x + 32.0, box.position.y + 110.0, 284.0, 116.0)
	var r_card := Rect2(box.position.x + 344.0, box.position.y + 110.0, 284.0, 116.0)
	draw_rect(b_card, Color("#0f213b"), true)
	draw_rect(b_card, Color("#38bdf8"), false, 1.5)
	draw_string(font, Vector2(b_card.position.x + 12.0, b_card.position.y + 30.0), "蓝方（左侧）", HORIZONTAL_ALIGNMENT_LEFT, 260.0, 16, Color("#38bdf8"))
	draw_string(font, Vector2(b_card.position.x + 12.0, b_card.position.y + 60.0), "名称：" + str(side_configs["blue"]["name"]), HORIZONTAL_ALIGNMENT_LEFT, 260.0, 14, Color("#f1f5f9"))
	draw_string(font, Vector2(b_card.position.x + 12.0, b_card.position.y + 88.0), "控制：" + b_ctrl, HORIZONTAL_ALIGNMENT_LEFT, 260.0, 13, Color("#fde047"))

	draw_rect(r_card, Color("#2c121b"), true)
	draw_rect(r_card, Color("#f87171"), false, 1.5)
	draw_string(font, Vector2(r_card.position.x + 12.0, r_card.position.y + 30.0), "红方（右侧）", HORIZONTAL_ALIGNMENT_LEFT, 260.0, 16, Color("#f87171"))
	draw_string(font, Vector2(r_card.position.x + 12.0, r_card.position.y + 60.0), "名称：" + str(side_configs["red"]["name"]), HORIZONTAL_ALIGNMENT_LEFT, 260.0, 14, Color("#f1f5f9"))
	draw_string(font, Vector2(r_card.position.x + 12.0, r_card.position.y + 88.0), "控制：" + r_ctrl, HORIZONTAL_ALIGNMENT_LEFT, 260.0, 13, Color("#fde047"))

	draw_button(font, btn_lobby_start, "开始对垒 (Space)", Color("#15803d"), Color("#4ade80"), 16)
	draw_button(font, btn_lobby_settings, "AI 设置 / 填写 API", Color("#0369a1"), Color("#38bdf8"), 15)


func draw_briefing_overlay(font: Font) -> void:
	draw_rect(Rect2(0.0, 0.0, VIEW_W, VIEW_H), Color(0.0, 0.0, 0.0, 0.68), true)
	var box := Rect2(340.0, 158.0, 600.0, 275.0)
	draw_rect(box, Color("#0b1324"), true)
	draw_rect(box, Color("#fde047"), false, 2.0)
	draw_string(font, Vector2(box.position.x, box.position.y + 42.0), "开局前：正在向 AI 下发《规则说明书》", HORIZONTAL_ALIGNMENT_CENTER, box.size.x, 22, Color("#fde047"))
	draw_string(font, Vector2(box.position.x + 24.0, box.position.y + 92.0), "蓝方 [%s]：%s" % [str(side_configs["blue"]["name"]), str(side_status["blue"])], HORIZONTAL_ALIGNMENT_LEFT, box.size.x - 48.0, 15, Color("#7dd3fc"))
	draw_string(font, Vector2(box.position.x + 24.0, box.position.y + 118.0), "宣言：%s" % str(side_thought["blue"]), HORIZONTAL_ALIGNMENT_LEFT, box.size.x - 48.0, 13, Color("#e2e8f0"))
	draw_string(font, Vector2(box.position.x + 24.0, box.position.y + 158.0), "红方 [%s]：%s" % [str(side_configs["red"]["name"]), str(side_status["red"])], HORIZONTAL_ALIGNMENT_LEFT, box.size.x - 48.0, 15, Color("#fca5a5"))
	draw_string(font, Vector2(box.position.x + 24.0, box.position.y + 184.0), "宣言：%s" % str(side_thought["red"]), HORIZONTAL_ALIGNMENT_LEFT, box.size.x - 48.0, 13, Color("#e2e8f0"))
	draw_button(font, btn_brief_skip, "跳过等待直接开局", Color("#334155"), Color("#94a3b8"), 13)


func draw_gameover_overlay(font: Font) -> void:
	draw_rect(Rect2(0.0, 0.0, VIEW_W, VIEW_H), Color(0.0, 0.0, 0.0, 0.72), true)
	var title: String = "双方同归于尽！"
	var tcol: Color = Color("#fde047")
	if winner_side == "blue":
		title = "蓝方【%s】获胜！" % str(side_configs["blue"]["name"])
		tcol = Color("#38bdf8")
	elif winner_side == "red":
		title = "红方【%s】获胜！" % str(side_configs["red"]["name"])
		tcol = Color("#f87171")
	draw_string(font, Vector2(0.0, 225.0), title, HORIZONTAL_ALIGNMENT_CENTER, VIEW_W, 40, tcol)
	var sub: String = "共激战 %d 回合   |   蓝方基地 %d   vs   红方基地 %d" % [round_num, int(side_base_hp["blue"]), int(side_base_hp["red"])]
	draw_string(font, Vector2(0.0, 285.0), sub, HORIZONTAL_ALIGNMENT_CENTER, VIEW_W, 20, Color("#f1f5f9"))
	draw_button(font, btn_lobby_start, "再来一局 (R)", Color("#15803d"), Color("#4ade80"), 16)
	draw_button(font, btn_lobby_settings, "AI 设置 / 换模型", Color("#0369a1"), Color("#38bdf8"), 15)


func _ctrl_cn(ctrl: String) -> String:
	if ctrl == "api":
		return "外部大模型 API"
	if ctrl == "human":
		return "玩家手动操作"
	return "内置脚本 AI（铁桶防反）"


func draw_button(font: Font, rect: Rect2, label: String, bg: Color, border: Color, font_size: int = 14) -> void:
	draw_rect(rect, bg, true)
	draw_rect(rect, border, false, 2.0)
	draw_string(font, Vector2(rect.position.x, rect.position.y + rect.size.y * 0.5 + 5.0), label, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, font_size, Color("#f8fafc"))
