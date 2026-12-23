extends CanvasLayer

signal message_submitted(side: String, text: String)
signal history_cleared(side: String)
signal panel_closed()

var panel: PanelContainer = null
var btn_tab_blue: Button = null
var btn_tab_red: Button = null
var lbl_subtitle: Label = null
var log_view: RichTextLabel = null
var input_edit: LineEdit = null
var btn_send: Button = null
var lbl_status: Label = null

var active_side: String = "blue"
var side_logs: Dictionary = {"blue": "", "red": ""}
var side_busy: Dictionary = {"blue": false, "red": false}
var side_configs_cache: Dictionary = {}


func setup_ui(font: Font) -> void:
	layer = 18
	visible = false

	var ui_theme := Theme.new()
	if font != null:
		ui_theme.default_font = font
	ui_theme.default_font_size = 13

	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	# 允许背景透传点击，仅弹窗本体拦截鼠标，方便一边观战一边和 AI 聊天
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = ui_theme
	add_child(root)

	panel = PanelContainer.new()
	panel.position = Vector2(764.0, 52.0)
	panel.size = Vector2(502.0, 488.0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.08, 0.16, 0.94)
	sb.border_color = Color("#38bdf8")
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(12)
	panel.add_theme_stylebox_override("panel", sb)
	root.add_child(panel)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	panel.add_child(vb)

	# 顶部栏：切换蓝方/红方 + 清空 + 关闭
	var top_hb := HBoxContainer.new()
	top_hb.add_theme_constant_override("separation", 6)
	vb.add_child(top_hb)

	btn_tab_blue = Button.new()
	btn_tab_blue.text = "对话蓝方"
	btn_tab_blue.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_tab_blue.custom_minimum_size = Vector2(0.0, 32.0)
	btn_tab_blue.pressed.connect(func() -> void: select_side("blue"))
	top_hb.add_child(btn_tab_blue)

	btn_tab_red = Button.new()
	btn_tab_red.text = "对话红方"
	btn_tab_red.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_tab_red.custom_minimum_size = Vector2(0.0, 32.0)
	btn_tab_red.pressed.connect(func() -> void: select_side("red"))
	top_hb.add_child(btn_tab_red)

	var btn_clear := Button.new()
	btn_clear.text = "清空"
	btn_clear.custom_minimum_size = Vector2(56.0, 32.0)
	btn_clear.pressed.connect(_on_clear_pressed)
	top_hb.add_child(btn_clear)

	var btn_close := Button.new()
	btn_close.text = "关闭"
	btn_close.custom_minimum_size = Vector2(56.0, 32.0)
	btn_close.pressed.connect(_on_close_pressed)
	top_hb.add_child(btn_close)

	# 副标题：显示当前对话 AI 类型与说明
	lbl_subtitle = Label.new()
	lbl_subtitle.text = "和正在打比赛的 AI 随便聊聊天，也可以问问它这一会儿在想什么"
	lbl_subtitle.add_theme_font_size_override("font_size", 12)
	lbl_subtitle.add_theme_color_override("font_color", Color("#94a3b8"))
	lbl_subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(lbl_subtitle)

	# 聊天记录区
	var log_bg := PanelContainer.new()
	log_bg.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var log_sb := StyleBoxFlat.new()
	log_sb.bg_color = Color("#070d1a")
	log_sb.border_color = Color("#1e293b")
	log_sb.set_border_width_all(1)
	log_sb.set_corner_radius_all(4)
	log_sb.set_content_margin_all(8)
	log_bg.add_theme_stylebox_override("panel", log_sb)
	vb.add_child(log_bg)

	log_view = RichTextLabel.new()
	log_view.bbcode_enabled = true
	log_view.scroll_following = true
	log_view.selection_enabled = true
	log_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	log_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	log_bg.add_child(log_view)

	# 状态提示行
	lbl_status = Label.new()
	lbl_status.text = "提示：按 Enter 发送，Esc 关闭（纯闲聊，不干扰 AI 自主下棋）"
	lbl_status.add_theme_font_size_override("font_size", 12)
	lbl_status.add_theme_color_override("font_color", Color("#64748b"))
	vb.add_child(lbl_status)

	# 底部输入与发送行
	var input_hb := HBoxContainer.new()
	input_hb.add_theme_constant_override("separation", 6)
	vb.add_child(input_hb)

	input_edit = LineEdit.new()
	input_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	input_edit.custom_minimum_size = Vector2(0.0, 36.0)
	input_edit.placeholder_text = "随便聊聊，比如：你这会儿在想啥？觉得这把能赢吗？"
	input_edit.text_submitted.connect(_on_text_submitted)
	input_hb.add_child(input_edit)

	btn_send = Button.new()
	btn_send.text = "发送"
	btn_send.custom_minimum_size = Vector2(74.0, 36.0)
	btn_send.pressed.connect(_on_send_pressed)
	input_hb.add_child(btn_send)


func toggle_open(configs: Dictionary) -> void:
	side_configs_cache = configs
	visible = not visible
	if visible:
		refresh_ui()
		input_edit.grab_focus()
	else:
		input_edit.release_focus()
		panel_closed.emit()


func update_configs(configs: Dictionary) -> void:
	side_configs_cache = configs
	if visible:
		refresh_ui()


func select_side(side: String) -> void:
	active_side = side
	refresh_ui()
	if visible:
		input_edit.grab_focus()


func refresh_ui() -> void:
	if side_configs_cache.has("blue") and side_configs_cache.has("red"):
		btn_tab_blue.text = "蓝方：%s" % str(side_configs_cache["blue"]["name"]).left(10)
		btn_tab_red.text = "红方：%s" % str(side_configs_cache["red"]["name"]).left(10)

	var blue_sb := StyleBoxFlat.new()
	blue_sb.bg_color = Color("#0369a1") if active_side == "blue" else Color("#1e293b")
	blue_sb.border_color = Color("#38bdf8")
	blue_sb.set_border_width_all(2 if active_side == "blue" else 1)
	blue_sb.set_corner_radius_all(4)
	btn_tab_blue.add_theme_stylebox_override("normal", blue_sb)

	var red_sb := StyleBoxFlat.new()
	red_sb.bg_color = Color("#b91c1c") if active_side == "red" else Color("#1e293b")
	red_sb.border_color = Color("#f87171")
	red_sb.set_border_width_all(2 if active_side == "red" else 1)
	red_sb.set_corner_radius_all(4)
	btn_tab_red.add_theme_stylebox_override("normal", red_sb)

	if side_configs_cache.has(active_side):
		var cfg: Dictionary = side_configs_cache[active_side]
		var ctrl: String = str(cfg.get("controller", "local_ai"))
		var mode_txt: String = "外部大模型 API (%s)" % str(cfg.get("model", "")) if ctrl == "api" else ("内置本地 AI" if ctrl == "local_ai" else "玩家手动操作")
		lbl_subtitle.text = "正在和 %s 聊天  |  问问它这会儿在想什么吧" % mode_txt

	log_view.text = str(side_logs[active_side])
	var busy: bool = bool(side_busy[active_side])
	btn_send.disabled = busy
	if busy:
		lbl_status.text = "对方正在打字回复..."
		lbl_status.add_theme_color_override("font_color", Color("#fde047"))
	else:
		lbl_status.text = "提示：按 Enter 发送，Esc 关闭（纯日常对话，不影响 AI 自主操作）"
		lbl_status.add_theme_color_override("font_color", Color("#64748b"))


func append_line(side: String, speaker: String, color_hex: String, body: String) -> void:
	var safe_body: String = body.replace("[", "[lb]")
	var line: String = "[color=%s][b]%s：[/b][/color]%s\n" % [color_hex, speaker, safe_body]
	side_logs[side] = str(side_logs[side]) + line
	if side == active_side and log_view != null:
		log_view.text = str(side_logs[side])


func set_busy(side: String, busy: bool) -> void:
	side_busy[side] = busy
	if side == active_side and visible:
		refresh_ui()


func clear_side_log(side: String) -> void:
	side_logs[side] = ""
	if side == active_side and log_view != null:
		log_view.text = ""


func is_typing() -> bool:
	return visible and input_edit != null and input_edit.has_focus()


func contains_point(pos: Vector2) -> bool:
	return visible and panel != null and panel.get_rect().has_point(pos)


func _on_text_submitted(_txt: String) -> void:
	_on_send_pressed()


func _on_send_pressed() -> void:
	if bool(side_busy[active_side]):
		return
	var txt: String = input_edit.text.strip_edges()
	if txt.is_empty():
		return
	input_edit.text = ""
	message_submitted.emit(active_side, txt)


func _on_clear_pressed() -> void:
	clear_side_log(active_side)
	history_cleared.emit(active_side)


func _on_close_pressed() -> void:
	visible = false
	input_edit.release_focus()
	panel_closed.emit()
