extends Node

signal test_finished(side: String, ok: bool, message: String)
signal briefing_finished(side: String, ok: bool, declaration: String)
signal decision_finished(side: String, ok: bool, payload: Dictionary, error_msg: String)
signal chat_finished(side: String, ok: bool, reply: String)

const CONFIG_PATH_PRIMARY: String = "res://ai_config.json"
const CONFIG_PATH_FALLBACK: String = "user://ai_config.json"

var active_requests: Dictionary = {}
var request_meta: Dictionary = {}
var request_seq: int = 0


static func get_default_side_config(side: String) -> Dictionary:
	if side == "blue":
		return {
			"controller": "local_ai",
			"name": "蓝方本地AI",
			"protocol": "openai",
			"base_url": "https://api.deepseek.com/v1",
			"api_key": "",
			"model": "deepseek-flash",
			"proxy": "",
		}
	return {
		"controller": "local_ai",
		"name": "红方本地AI",
		"protocol": "openai",
		"base_url": "https://dashscope.aliyuncs.com/compatible-mode/v1",
		"api_key": "",
		"model": "qwen4-max",
		"proxy": "",
	}


static func load_all_configs() -> Dictionary:
	var result: Dictionary = {
		"blue": get_default_side_config("blue"),
		"red": get_default_side_config("red"),
	}
	var path: String = CONFIG_PATH_PRIMARY if FileAccess.file_exists(CONFIG_PATH_PRIMARY) else CONFIG_PATH_FALLBACK
	if not FileAccess.file_exists(path):
		return result
	var f: FileAccess = FileAccess.open(path, FileAccess.READ)
	if f == null:
		return result
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if not (parsed is Dictionary):
		return result
	var data: Dictionary = parsed
	for side in ["blue", "red"]:
		if data.has(side) and data[side] is Dictionary:
			var src: Dictionary = data[side]
			var dst: Dictionary = result[side]
			for k in dst.keys():
				if src.has(k):
					dst[k] = str(src[k])
	return result


static func save_all_configs(configs: Dictionary) -> void:
	var txt: String = JSON.stringify(configs, "\t")
	var f: FileAccess = FileAccess.open(CONFIG_PATH_PRIMARY, FileAccess.WRITE)
	if f == null:
		f = FileAccess.open(CONFIG_PATH_FALLBACK, FileAccess.WRITE)
	if f != null:
		f.store_string(txt)
		f.close()


func cancel_all_requests() -> void:
	for key in active_requests.keys():
		var req: HTTPRequest = active_requests[key]
		if is_instance_valid(req):
			req.cancel_request()
			req.queue_free()
	active_requests.clear()
	request_meta.clear()


func cancel_side_request(slot_key: String) -> void:
	if active_requests.has(slot_key):
		var old_req: HTTPRequest = active_requests[slot_key]
		if is_instance_valid(old_req):
			old_req.cancel_request()
			old_req.queue_free()
		active_requests.erase(slot_key)
		request_meta.erase(slot_key)


func test_connection(side: String, cfg: Dictionary) -> void:
	var sys_prompt: String = "你是一个连通性测试助手，请用不超过12个字的中文简短回复。"
	var user_prompt: String = "请回复：已连接就绪"
	_dispatch_llm_call("test_" + side, side, "test", cfg, sys_prompt, user_prompt, 0)


func send_rules_briefing(side: String, cfg: Dictionary, rules_manual: String) -> void:
	var user_prompt: String = """请仔细阅读 system 中的《双边自由塔防对垒规则说明书》。
如果你已完全理解规则，请严格返回如下 JSON（不要输出多余解释）：
{"ready": true, "declaration": "一句不超过28字的霸气中文开局宣言"}"""
	_dispatch_llm_call("match_" + side, side, "briefing", cfg, rules_manual, user_prompt, 0)


func request_round_decision(
	side: String,
	cfg: Dictionary,
	rules_manual: String,
	state_json: String
) -> void:
	var user_prompt: String = "以下是当前回合战局 JSON，请根据规则说明书自主给出本回合最优攻防指令（只返回纯 JSON）：\n" + state_json
	_dispatch_llm_call("match_" + side, side, "decision", cfg, rules_manual, user_prompt, 0)


func send_chat_message(
	side: String,
	cfg: Dictionary,
	chat_context_line: String,
	recent_history: Array,
	user_text: String
) -> void:
	var side_cn: String = "蓝方" if side == "blue" else "红方"
	var chat_sys: String = """你正在这局塔防对战中操控【%s】，现在用户来直接向你提问或聊天。
请严格遵守以下回复准则：
1. 必须直接、如实、无条件地正面回答用户提出的任何问题，绝对不要回避、不要敷衍、不要插科打诨、不要开玩笑扯闲篇。
2. 语气平实、坦诚、直截了当，像正常人认真聊天一样回答；不要输出 JSON，不要端着军官架子，也不要在用户没问时主动列点长篇大论分析战术。
3. 当用户问你“这一会儿在想什么 / 为什么这么放 / 接下来怎么打算”时，请结合你当前的真实局势和刚才的想法如实说明；如果用户问的是游戏之外的问题，也请直接、认真地回答。
（你当前的真实局势参考：%s）""" % [side_cn, chat_context_line]

	var prompt: String = user_text
	if not recent_history.is_empty():
		var hist_lines: Array[String] = []
		var start_i: int = maxi(0, recent_history.size() - 8)
		for i in range(start_i, recent_history.size()):
			var item: Dictionary = recent_history[i]
			hist_lines.append("%s：%s" % [str(item["speaker"]), str(item["text"])])
		prompt = "（此前对话记录：\n" + "\n".join(hist_lines) + "\n）\n用户现在问：" + user_text

	_dispatch_llm_call("chat_" + side, side, "chat", cfg, chat_sys, prompt, 0)


func _dispatch_llm_call(
	slot_key: String,
	side: String,
	kind: String,
	cfg: Dictionary,
	sys_prompt: String,
	user_prompt: String,
	retry_count: int
) -> void:
	cancel_side_request(slot_key)

	var protocol: String = str(cfg.get("protocol", "openai")).strip_edges().to_lower()
	var base_url: String = str(cfg.get("base_url", "")).replace("\r", "").replace("\n", "").strip_edges().trim_suffix("/")
	var api_key: String = str(cfg.get("api_key", "")).replace("\r", "").replace("\n", "").strip_edges()
	if api_key.to_lower().begins_with("bearer "):
		api_key = api_key.substr(7).strip_edges()
	var model: String = str(cfg.get("model", "")).replace("\r", "").replace("\n", "").strip_edges()
	var proxy_str: String = str(cfg.get("proxy", "")).replace("\r", "").replace("\n", "").strip_edges()
	if proxy_str.is_empty():
		proxy_str = OS.get_environment("HTTPS_PROXY").strip_edges()
	if proxy_str.is_empty():
		proxy_str = OS.get_environment("HTTP_PROXY").strip_edges()

	if base_url.is_empty() or model.is_empty():
		_emit_failure(side, kind, "API 地址或模型名称不能为空")
		return

	var url: String = ""
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Accept: application/json",
		"User-Agent: TowerDefenseArena/1.0",
	])
	var body_dict: Dictionary = {}

	var temp: float = 0.45 if kind == "chat" else 0.4
	if protocol == "gemini":
		if base_url.contains(":generateContent"):
			url = base_url
		else:
			url = "%s/models/%s:generateContent" % [base_url, model]
		if not api_key.is_empty() and not url.contains("key="):
			url += ("&key=" if url.contains("?") else "?key=") + api_key
		body_dict = {
			"system_instruction": {"parts": [{"text": sys_prompt}]},
			"contents": [{"role": "user", "parts": [{"text": user_prompt}]}],
			"generationConfig": {"temperature": temp},
		}
	elif protocol == "claude":
		url = base_url if base_url.ends_with("/messages") else (base_url + "/messages")
		if not api_key.is_empty():
			headers.append("x-api-key: " + api_key)
		headers.append("anthropic-version: 2023-06-01")
		body_dict = {
			"model": model,
			"max_tokens": 1024,
			"temperature": temp,
			"system": sys_prompt,
			"messages": [{"role": "user", "content": user_prompt}],
		}
	else:
		url = base_url if base_url.ends_with("/chat/completions") else (base_url + "/chat/completions")
		if not api_key.is_empty():
			headers.append("Authorization: Bearer " + api_key)
		body_dict = {
			"model": model,
			"temperature": temp,
			"messages": [
				{"role": "system", "content": sys_prompt},
				{"role": "user", "content": user_prompt},
			],
		}

	var req := HTTPRequest.new()
	req.timeout = 45.0
	_apply_proxy_if_needed(req, proxy_str)
	add_child(req)

	request_seq += 1
	var my_seq: int = request_seq
	active_requests[slot_key] = req
	request_meta[slot_key] = {
		"seq": my_seq,
		"side": side,
		"kind": kind,
		"protocol": protocol,
		"cfg": cfg.duplicate(true),
		"sys_prompt": sys_prompt,
		"user_prompt": user_prompt,
		"retry_count": retry_count,
		"start_ms": Time.get_ticks_msec(),
	}

	req.request_completed.connect(_on_request_completed.bind(slot_key, my_seq))
	var err: Error = req.request(url, headers, HTTPClient.METHOD_POST, JSON.stringify(body_dict))
	if err != OK:
		cancel_side_request(slot_key)
		_emit_failure(side, kind, "请求发送失败（错误码 %d）" % int(err))


func _on_request_completed(
	result: int,
	response_code: int,
	_headers: PackedStringArray,
	body: PackedByteArray,
	slot_key: String,
	my_seq: int
) -> void:
	if not request_meta.has(slot_key):
		return
	var meta: Dictionary = request_meta[slot_key]
	if int(meta["seq"]) != my_seq:
		return

	var req: HTTPRequest = active_requests.get(slot_key, null)
	active_requests.erase(slot_key)
	request_meta.erase(slot_key)
	if is_instance_valid(req):
		req.queue_free()

	var side: String = str(meta["side"])
	var kind: String = str(meta["kind"])
	var protocol: String = str(meta["protocol"])
	var elapsed_ms: int = Time.get_ticks_msec() - int(meta["start_ms"])

	if result != HTTPRequest.RESULT_SUCCESS:
		var reason: String = _explain_http_result(result)
		push_warning("[AIClient] side=%s kind=%s result=%d (%s)" % [side, kind, result, reason])
		_emit_failure(side, kind, reason)
		return

	var body_str: String = body.get_string_from_utf8()
	if response_code < 200 or response_code >= 300:
		var detail: String = _explain_http_status(response_code, body_str)
		push_warning("[AIClient] side=%s kind=%s HTTP %d: %s" % [side, kind, response_code, body_str.left(240)])
		_emit_failure(side, kind, detail)
		return

	var text_reply: String = _extract_provider_text(protocol, body_str)
	if text_reply.is_empty():
		_emit_failure(side, kind, "接口返回内容为空或格式不匹配")
		return

	if kind == "test":
		var clean_msg: String = _strip_think_tags(text_reply).strip_edges().left(36)
		test_finished.emit(side, true, "连接成功 (%dms) 回复: %s" % [elapsed_ms, clean_msg])
		return

	if kind == "chat":
		var clean_chat: String = _strip_think_tags(text_reply).strip_edges()
		if clean_chat.is_empty():
			clean_chat = "收到，前线继续按计划推进！"
		chat_finished.emit(side, true, clean_chat)
		return

	var parsed_obj: Variant = extract_json_object(text_reply)
	if kind == "briefing":
		var decl: String = "规则已收到，全军听令！"
		if parsed_obj is Dictionary:
			var d: Dictionary = parsed_obj
			var raw_decl: String = str(d.get("declaration", "")).strip_edges()
			if not raw_decl.is_empty():
				decl = raw_decl.left(34)
		else:
			var fallback_line: String = _strip_think_tags(text_reply).strip_edges().replace("\n", " ")
			if not fallback_line.is_empty():
				decl = fallback_line.left(34)
		briefing_finished.emit(side, true, decl)
		return

	# 回合战术决策：若 JSON 解析失败，自动带错重问一次
	if not (parsed_obj is Dictionary):
		var retries: int = int(meta["retry_count"])
		if retries < 1:
			var fix_prompt: String = str(meta["user_prompt"]) + "\n\n【格式纠正】你刚才的回复无法解析为合法 JSON。请不要写任何解释文字或代码块标记，只返回严格合法的单个 JSON 对象，包含 thought 和 actions 字段。"
			_dispatch_llm_call(slot_key, side, kind, meta["cfg"], str(meta["sys_prompt"]), fix_prompt, retries + 1)
			return
		_emit_failure(side, kind, "AI 返回内容无法解析为 JSON，本回合由内置策略接管")
		return

	decision_finished.emit(side, true, parsed_obj, "")


func _apply_proxy_if_needed(req: HTTPRequest, proxy_str: String) -> void:
	if proxy_str.is_empty():
		return
	var cleaned: String = proxy_str.strip_edges()
	for prefix in ["https://", "http://", "socks5://"]:
		if cleaned.to_lower().begins_with(prefix):
			cleaned = cleaned.substr(prefix.length())
	cleaned = cleaned.trim_suffix("/")
	var parts: PackedStringArray = cleaned.split(":")
	if parts.size() >= 2:
		var host: String = parts[0].strip_edges()
		var port: int = int(parts[1].strip_edges())
		if not host.is_empty() and port > 0:
			req.set_http_proxy(host, port)
			req.set_https_proxy(host, port)


static func _explain_http_result(result: int) -> String:
	match result:
		HTTPRequest.RESULT_CANT_RESOLVE:
			return "无法解析域名(code=3)：请检查 API 地址拼写或网络"
		HTTPRequest.RESULT_CANT_CONNECT:
			return "无法连接服务器(code=4)：如访问海外 API 请在设置中填写本地代理(如 127.0.0.1:7890)"
		HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
			return "HTTPS/TLS 握手失败(code=5)：请检查代理设置或接口地址是否为 https"
		HTTPRequest.RESULT_TIMEOUT:
			return "请求超时(code=12)：45秒无响应，请检查网络/代理或换更快的模型"
		HTTPRequest.RESULT_CONNECTION_ERROR:
			return "连接中断(code=6)：请检查网络或代理端口"
		_:
			return "网络请求异常(code=%d)：请检查地址、网络或代理" % result


static func _explain_http_status(code: int, body_str: String) -> String:
	var snippet: String = body_str.left(110).replace("\n", " ").replace("\r", " ")
	match code:
		401:
			return "HTTP 401 密钥无效或与当前 API 地址不匹配（请核对 API 地址与 Key 是否属于同一平台）"
		402:
			return "HTTP 402 账户余额不足：%s" % snippet
		403:
			return "HTTP 403 拒绝访问（地区限制/无权访问该模型）：%s" % snippet
		404:
			return "HTTP 404 接口路径或模型名错误（请检查 API 地址与模型名称）：%s" % snippet
		429:
			return "HTTP 429 请求限流或额度已耗尽：%s" % snippet
		_:
			return "HTTP %d: %s" % [code, snippet]


func _emit_failure(side: String, kind: String, msg: String) -> void:
	if kind == "test":
		test_finished.emit(side, false, msg)
	elif kind == "briefing":
		briefing_finished.emit(side, false, msg)
	elif kind == "chat":
		chat_finished.emit(side, false, msg)
	else:
		decision_finished.emit(side, false, {}, msg)


static func _extract_provider_text(protocol: String, body_str: String) -> String:
	var parsed: Variant = JSON.parse_string(body_str)
	if not (parsed is Dictionary):
		return ""
	var data: Dictionary = parsed

	if protocol == "gemini":
		var cands: Variant = data.get("candidates", [])
		if cands is Array and not cands.is_empty():
			var c0: Variant = cands[0]
			if c0 is Dictionary and c0.has("content"):
				var content: Variant = c0["content"]
				if content is Dictionary and content.has("parts"):
					var parts: Variant = content["parts"]
					if parts is Array and not parts.is_empty() and parts[0] is Dictionary:
						return str(parts[0].get("text", ""))
		return ""

	if protocol == "claude":
		var blocks: Variant = data.get("content", [])
		if blocks is Array:
			for blk in blocks:
				if blk is Dictionary and str(blk.get("type", "")) == "text":
					return str(blk.get("text", ""))
		return ""

	# OpenAI 兼容格式
	var choices: Variant = data.get("choices", [])
	if choices is Array and not choices.is_empty():
		var ch0: Variant = choices[0]
		if ch0 is Dictionary and ch0.has("message"):
			var msg: Variant = ch0["message"]
			if msg is Dictionary:
				var content: Variant = msg.get("content", "")
				if content is String:
					return content
				if content is Array:
					var joined: String = ""
					for item in content:
						if item is Dictionary and item.has("text"):
							joined += str(item["text"])
					return joined
	return ""


static func _strip_think_tags(s: String) -> String:
	var out: String = s
	while true:
		var start_idx: int = out.find("<think>")
		if start_idx == -1:
			break
		var end_idx: int = out.find("</think>", start_idx)
		if end_idx == -1:
			out = out.left(start_idx)
			break
		out = out.left(start_idx) + out.substr(end_idx + 8)
	return out


static func extract_json_object(raw_text: String) -> Variant:
	var cleaned: String = _strip_think_tags(raw_text).strip_edges()
	var direct: Variant = JSON.parse_string(cleaned)
	if direct is Dictionary:
		return direct

	# 提取最外层花括号 JSON（忽略字符串内部的花括号）
	var start: int = cleaned.find("{")
	if start == -1:
		return null
	var depth: int = 0
	var in_str: bool = false
	var escaped: bool = false
	for i in range(start, cleaned.length()):
		var ch: String = cleaned.substr(i, 1)
		if in_str:
			if escaped:
				escaped = false
			elif ch == "\\":
				escaped = true
			elif ch == "\"":
				in_str = false
		else:
			if ch == "\"":
				in_str = true
			elif ch == "{":
				depth += 1
			elif ch == "}":
				depth -= 1
				if depth == 0:
					var slice: String = cleaned.substr(start, i - start + 1)
					var obj: Variant = JSON.parse_string(slice)
					if obj is Dictionary:
						return obj
					return null
	return null
