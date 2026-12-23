extends CanvasLayer

signal settings_saved(configs: Dictionary, start_new_match: bool)
signal test_requested(side: String, cfg: Dictionary)
signal panel_closed()

const PRESETS: Array[Dictionary] = [
	{"label": "— 快捷填入最新模型模板 —", "protocol": "", "base_url": "", "model": ""},
	{"label": "DeepSeek V4.1 Flash-1214 (官方)", "protocol": "openai", "base_url": "https://api.deepseek.com/v1", "model": "deepseek-flash"},
	{"label": "通义千问 4 Max (百炼最新旗舰)", "protocol": "openai", "base_url": "https://dashscope.aliyuncs.com/compatible-mode/v1", "model": "qwen4-max"},
	{"label": "OpenAI GPT-6.3 Astra (最新旗舰)", "protocol": "openai", "base_url": "https://api.openai.com/v1", "model": "gpt-6.3-astra"},
	{"label": "OpenAI GPT-6.2 Sol (均衡主力)", "protocol": "openai", "base_url": "https://api.openai.com/v1", "model": "gpt-6.2-sol"},
	{"label": "Gemini 3.8 Flash (原生最新)", "protocol": "gemini", "base_url": "https://generativelanguage.googleapis.com/v1beta", "model": "gemini-3.8-flash"},
	{"label": "Gemini 3.8 Flash (OpenAI兼容)", "protocol": "openai", "base_url": "https://generativelanguage.googleapis.com/v1beta/openai", "model": "gemini-3.8-flash"},
	{"label": "Claude Opus 5.6 (原生旗舰)", "protocol": "claude", "base_url": "https://api.anthropic.com/v1", "model": "claude-opus-5-6"},
	{"label": "Claude Sonnet 5.6 (原生均衡)", "protocol": "claude", "base_url": "https://api.anthropic.com/v1", "model": "claude-sonnet-5-6"},
	{"label": "硅基流动 DeepSeek-V4.1-Flash", "protocol": "openai", "base_url": "https://api.siliconflow.cn/v1", "model": "deepseek-ai/DeepSeek-V4.1-Flash"},
	{"label": "硅基流动 DeepSeek-V4-Pro", "protocol": "openai", "base_url": "https://api.siliconflow.cn/v1", "model": "deepseek-ai/DeepSeek-V4-Pro"},
	{"label": "本地 Ollama (qwen3:8b)", "protocol": "openai", "base_url": "http://127.0.0.1:11434/v1", "model": "qwen3:8b"},
]

var side_widgets: Dictionary = {}
var root_control: Control = null


func setup_ui(font: Font) -> void:
	layer = 20
	visible = false

	var ui_theme := Theme.new()
	if font != null:
		ui_theme.default_font = font
	ui_theme.default_font_size = 14

	root_control = Control.new()
	root_control.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_control.mouse_filter = Control.MOUSE_FILTER_STOP
	root_control.theme = ui_theme
	add_child(root_control)

	var backdrop := ColorRect.new()
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.0, 0.0, 0.0, 0.74)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	root_control.add_child(backdrop)

	var panel := PanelContainer.new()
	panel.position = Vector2(110.0, 18.0)
	panel.size = Vector2(1060.0, 564.0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color("#0b1324")
	sb.border_color = Color("#38bdf8")
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(14)
	panel.add_theme_stylebox_override("panel", sb)
	root_control.add_child(panel)

	var outer_vbox := VBoxContainer.new()
	outer_vbox.add_theme_constant_override("separation", 8)
	panel.add_child(outer_vbox)

	# 顶部标题与说明
	var title_lbl := Label.new()
	title_lbl.text = "AI 指挥官与 API 接口设置（支持游戏内随时填写，开局前自动下发完整规则说明书）"
	title_lbl.add_theme_font_size_override("font_size", 18)
	title_lbl.add_theme_color_override("font_color", Color("#f8fafc"))
	outer_vbox.add_child(title_lbl)

	var note_lbl := Label.new()
	note_lbl.text = "支持蓝红双边独立配置：内置本地AI（离线可用）、外部大模型API（支持 Ctrl+V 粘贴 Key）、或玩家手动操作。API Key 仅保存在本机 ai_config.json。"
	note_lbl.add_theme_font_size_override("font_size", 12)
	note_lbl.add_theme_color_override("font_color", Color("#94a3b8"))
	note_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	outer_vbox.add_child(note_lbl)

	# 中部左右分栏：蓝方 vs 红方
	var cols_hbox := HBoxContainer.new()
	cols_hbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols_hbox.add_theme_constant_override("separation", 18)
	outer_vbox.add_child(cols_hbox)

	cols_hbox.add_child(_build_side_column("blue", "蓝方指挥官（左侧阵营）", Color("#38bdf8"), Color("#0f1f38")))
	cols_hbox.add_child(_build_side_column("red", "红方指挥官（右侧阵营）", Color("#f87171"), Color("#26121b")))

	# 底部操作栏
	var btn_bar := HBoxContainer.new()
	btn_bar.alignment = BoxContainer.ALIGNMENT_END
	btn_bar.add_theme_constant_override("separation", 12)
	outer_vbox.add_child(btn_bar)

	var btn_cancel := Button.new()
	btn_cancel.text = "取消关闭"
	btn_cancel.custom_minimum_size = Vector2(110.0, 38.0)
	btn_cancel.pressed.connect(_on_cancel_pressed)
	btn_bar.add_child(btn_cancel)

	var btn_save := Button.new()
	btn_save.text = "保存设置"
	btn_save.custom_minimum_size = Vector2(120.0, 38.0)
	btn_save.pressed.connect(_on_save_pressed.bind(false))
	btn_bar.add_child(btn_save)

	var btn_save_start := Button.new()
	btn_save_start.text = "保存并开始新对垒"
	btn_save_start.custom_minimum_size = Vector2(170.0, 38.0)
	var start_sb := StyleBoxFlat.new()
	start_sb.bg_color = Color("#15803d")
	start_sb.border_color = Color("#4ade80")
	start_sb.set_border_width_all(1)
	start_sb.set_corner_radius_all(4)
	btn_save_start.add_theme_stylebox_override("normal", start_sb)
	btn_save_start.pressed.connect(_on_save_pressed.bind(true))
	btn_bar.add_child(btn_save_start)


func _build_side_column(side: String, title: String, accent: Color, bg_col: Color) -> PanelContainer:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg_col
	sb.border_color = accent
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(14)
	card.add_theme_stylebox_override("panel", sb)

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	card.add_child(vb)

	var header := Label.new()
	header.text = title
	header.add_theme_font_size_override("font_size", 16)
	header.add_theme_color_override("font_color", accent)
	vb.add_child(header)

	# 操控方式
	var opt_ctrl := OptionButton.new()
	opt_ctrl.add_item("内置本地 AI（离线可用）", 0)
	opt_ctrl.add_item("外部大模型 API", 1)
	opt_ctrl.add_item("玩家手动操作", 2)
	opt_ctrl.item_selected.connect(_on_controller_changed.bind(side))
	vb.add_child(_labeled_row("操控方式：", opt_ctrl))

	# 显示名称
	var edt_name := LineEdit.new()
	edt_name.placeholder_text = "例如：DeepSeek-V3 / Gemini"
	vb.add_child(_labeled_row("显示名称：", edt_name))

	# 快捷模板
	var opt_preset := OptionButton.new()
	for i in range(PRESETS.size()):
		opt_preset.add_item(str(PRESETS[i]["label"]), i)
	opt_preset.item_selected.connect(_on_preset_selected.bind(side))
	vb.add_child(_labeled_row("快捷模板：", opt_preset))

	# 接口协议
	var opt_proto := OptionButton.new()
	opt_proto.add_item("OpenAI 兼容 (/chat/completions)", 0)
	opt_proto.add_item("Gemini 原生 (:generateContent)", 1)
	opt_proto.add_item("Claude 原生 (/messages)", 2)
	vb.add_child(_labeled_row("接口协议：", opt_proto))

	# Base URL
	var edt_url := LineEdit.new()
	edt_url.placeholder_text = "https://api.deepseek.com/v1"
	vb.add_child(_labeled_row("API 地址：", edt_url))

	# API Key + 显隐按钮
	var key_box := HBoxContainer.new()
	key_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	key_box.add_theme_constant_override("separation", 6)
	var edt_key := LineEdit.new()
	edt_key.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edt_key.secret = true
	edt_key.placeholder_text = "粘贴 API Key（本地 Ollama 可留空）"
	key_box.add_child(edt_key)
	var btn_eye := Button.new()
	btn_eye.text = "显示"
	btn_eye.custom_minimum_size = Vector2(54.0, 0.0)
	btn_eye.pressed.connect(func() -> void:
		edt_key.secret = not edt_key.secret
		btn_eye.text = "显示" if edt_key.secret else "隐藏"
	)
	key_box.add_child(btn_eye)
	vb.add_child(_labeled_row("API Key：", key_box))

	# 模型名称
	var edt_model := LineEdit.new()
	edt_model.placeholder_text = "例如：deepseek-chat / gemini-2.5-flash"
	vb.add_child(_labeled_row("模型名称：", edt_model))

	# 本地代理（可选，解决 Godot 4 默认不走系统代理的问题）
	var edt_proxy := LineEdit.new()
	edt_proxy.placeholder_text = "可选，如 127.0.0.1:7890（直连留空）"
	vb.add_child(_labeled_row("本地代理：", edt_proxy))

	# 测试连通按钮与状态
	var test_row := HBoxContainer.new()
	test_row.add_theme_constant_override("separation", 10)
	var btn_test := Button.new()
	btn_test.text = "测试 API 连通性"
	btn_test.custom_minimum_size = Vector2(140.0, 34.0)
	btn_test.pressed.connect(_on_test_pressed.bind(side))
	test_row.add_child(btn_test)
	vb.add_child(test_row)

	var status_lbl := Label.new()
	status_lbl.text = "当前状态：就绪"
	status_lbl.add_theme_font_size_override("font_size", 12)
	status_lbl.add_theme_color_override("font_color", Color("#94a3b8"))
	status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_lbl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(status_lbl)

	side_widgets[side] = {
		"opt_ctrl": opt_ctrl,
		"edt_name": edt_name,
		"opt_preset": opt_preset,
		"opt_proto": opt_proto,
		"edt_url": edt_url,
		"edt_key": edt_key,
		"btn_eye": btn_eye,
		"edt_model": edt_model,
		"edt_proxy": edt_proxy,
		"btn_test": btn_test,
		"status_lbl": status_lbl,
	}
	return card


func _labeled_row(lbl_text: String, ctrl: Control) -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = lbl_text
	lbl.custom_minimum_size = Vector2(78.0, 0.0)
	lbl.add_theme_color_override("font_color", Color("#cbd5e1"))
	hb.add_child(lbl)
	ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(ctrl)
	return hb


func open_with_configs(configs: Dictionary) -> void:
	for side in ["blue", "red"]:
		var cfg: Dictionary = configs[side]
		var w: Dictionary = side_widgets[side]
		var ctrl_str: String = str(cfg.get("controller", "local_ai"))
		var opt_ctrl: OptionButton = w["opt_ctrl"]
		if ctrl_str == "api":
			opt_ctrl.select(1)
		elif ctrl_str == "human":
			opt_ctrl.select(2)
		else:
			opt_ctrl.select(0)

		var edt_name: LineEdit = w["edt_name"]
		edt_name.text = str(cfg.get("name", ""))
		var opt_preset: OptionButton = w["opt_preset"]
		opt_preset.select(0)

		var proto_str: String = str(cfg.get("protocol", "openai"))
		var opt_proto: OptionButton = w["opt_proto"]
		if proto_str == "gemini":
			opt_proto.select(1)
		elif proto_str == "claude":
			opt_proto.select(2)
		else:
			opt_proto.select(0)

		var edt_url: LineEdit = w["edt_url"]
		edt_url.text = str(cfg.get("base_url", ""))
		var edt_key: LineEdit = w["edt_key"]
		edt_key.text = str(cfg.get("api_key", ""))
		var edt_model: LineEdit = w["edt_model"]
		edt_model.text = str(cfg.get("model", ""))
		var edt_proxy: LineEdit = w["edt_proxy"]
		edt_proxy.text = str(cfg.get("proxy", ""))
		var status_lbl: Label = w["status_lbl"]
		status_lbl.text = "当前状态：就绪"
		status_lbl.add_theme_color_override("font_color", Color("#94a3b8"))
		_refresh_side_enabled(side)
	visible = true


func _refresh_side_enabled(side: String) -> void:
	var w: Dictionary = side_widgets[side]
	var opt_ctrl: OptionButton = w["opt_ctrl"]
	var is_api: bool = (opt_ctrl.selected == 1)
	var opt_preset: OptionButton = w["opt_preset"]
	var opt_proto: OptionButton = w["opt_proto"]
	var edt_url: LineEdit = w["edt_url"]
	var edt_key: LineEdit = w["edt_key"]
	var btn_eye: Button = w["btn_eye"]
	var edt_model: LineEdit = w["edt_model"]
	var edt_proxy: LineEdit = w["edt_proxy"]
	var btn_test: Button = w["btn_test"]

	opt_preset.disabled = not is_api
	opt_proto.disabled = not is_api
	edt_url.editable = is_api
	edt_key.editable = is_api
	btn_eye.disabled = not is_api
	edt_model.editable = is_api
	edt_proxy.editable = is_api
	btn_test.disabled = not is_api


func _on_controller_changed(_idx: int, side: String) -> void:
	var w: Dictionary = side_widgets[side]
	var opt_ctrl: OptionButton = w["opt_ctrl"]
	var edt_name: LineEdit = w["edt_name"]
	var edt_model: LineEdit = w["edt_model"]
	var prefix: String = "蓝方" if side == "blue" else "红方"
	if opt_ctrl.selected == 0:
		edt_name.text = prefix + "本地AI"
	elif opt_ctrl.selected == 2:
		edt_name.text = prefix + "玩家"
	elif opt_ctrl.selected == 1:
		var cur: String = edt_name.text.strip_edges()
		if cur.is_empty() or cur.ends_with("本地AI") or cur.ends_with("玩家"):
			var mdl: String = edt_model.text.strip_edges()
			edt_name.text = mdl.split("/")[-1] if not mdl.is_empty() else (prefix + "API")
	_refresh_side_enabled(side)


func _on_preset_selected(idx: int, side: String) -> void:
	if idx <= 0 or idx >= PRESETS.size():
		return
	var preset: Dictionary = PRESETS[idx]
	var w: Dictionary = side_widgets[side]
	var opt_proto: OptionButton = w["opt_proto"]
	var proto_str: String = str(preset["protocol"])
	if proto_str == "gemini":
		opt_proto.select(1)
	elif proto_str == "claude":
		opt_proto.select(2)
	else:
		opt_proto.select(0)
	var edt_url: LineEdit = w["edt_url"]
	edt_url.text = str(preset["base_url"])
	var edt_model: LineEdit = w["edt_model"]
	edt_model.text = str(preset["model"])
	var edt_name: LineEdit = w["edt_name"]
	edt_name.text = str(preset["model"]).split("/")[-1]


func collect_side_config(side: String) -> Dictionary:
	var w: Dictionary = side_widgets[side]
	var opt_ctrl: OptionButton = w["opt_ctrl"]
	var ctrl_str: String = "local_ai"
	if opt_ctrl.selected == 1:
		ctrl_str = "api"
	elif opt_ctrl.selected == 2:
		ctrl_str = "human"

	var opt_proto: OptionButton = w["opt_proto"]
	var proto_str: String = "openai"
	if opt_proto.selected == 1:
		proto_str = "gemini"
	elif opt_proto.selected == 2:
		proto_str = "claude"

	var edt_name: LineEdit = w["edt_name"]
	var edt_url: LineEdit = w["edt_url"]
	var edt_key: LineEdit = w["edt_key"]
	var edt_model: LineEdit = w["edt_model"]
	var edt_proxy: LineEdit = w["edt_proxy"]
	var name_clean: String = edt_name.text.strip_edges()
	if name_clean.is_empty():
		name_clean = ("蓝方" if side == "blue" else "红方") + ("API" if ctrl_str == "api" else ("玩家" if ctrl_str == "human" else "本地AI"))

	return {
		"controller": ctrl_str,
		"name": name_clean,
		"protocol": proto_str,
		"base_url": edt_url.text.strip_edges(),
		"api_key": edt_key.text.strip_edges(),
		"model": edt_model.text.strip_edges(),
		"proxy": edt_proxy.text.strip_edges(),
	}


func set_test_status(side: String, ok: bool, msg: String, pending: bool = false) -> void:
	if not side_widgets.has(side):
		return
	var status_lbl: Label = side_widgets[side]["status_lbl"]
	status_lbl.text = msg
	if pending:
		status_lbl.add_theme_color_override("font_color", Color("#fde047"))
	elif ok:
		status_lbl.add_theme_color_override("font_color", Color("#4ade80"))
	else:
		status_lbl.add_theme_color_override("font_color", Color("#f87171"))


func _on_test_pressed(side: String) -> void:
	var cfg: Dictionary = collect_side_config(side)
	set_test_status(side, true, "正在连接测试，请稍候...", true)
	test_requested.emit(side, cfg)


func _on_cancel_pressed() -> void:
	visible = false
	panel_closed.emit()


func _on_save_pressed(start_new: bool) -> void:
	var configs: Dictionary = {
		"blue": collect_side_config("blue"),
		"red": collect_side_config("red"),
	}
	visible = false
	settings_saved.emit(configs, start_new)
