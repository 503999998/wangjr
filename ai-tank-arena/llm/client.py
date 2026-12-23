"""OpenAI 兼容流式调度客户端：支持并发流式生成、300s 截止/缓冲、ERR 重试与 SYN 自动修稿。"""

from __future__ import annotations

import asyncio
import json
import os
import time
from collections.abc import Awaitable, Callable
from pathlib import Path
from typing import Any

import httpx

from sandbox.validator import extract_python_code, validate_bot_code

ProgressCallback = Callable[[dict[str, Any]], Awaitable[None]]

# 常用 OpenAI 兼容模型预设（不含任何硬编码 API Key）
API_PRESETS: list[dict[str, str]] = [
    {"label": "— 选择快捷模型预设 —", "base_url": "", "model": ""},
    {"label": "DeepSeek 官方 (deepseek-chat)", "base_url": "https://api.deepseek.com/v1", "model": "deepseek-chat"},
    {"label": "DeepSeek 官方 (deepseek-flash)", "base_url": "https://api.deepseek.com/v1", "model": "deepseek-flash"},
    {"label": "通义千问 DashScope (qwen4-max)", "base_url": "https://dashscope.aliyuncs.com/compatible-mode/v1", "model": "qwen4-max"},
    {"label": "OpenAI (gpt-4o / gpt-6.2)", "base_url": "https://api.openai.com/v1", "model": "gpt-4o"},
    {"label": "Gemini OpenAI兼容 (gemini-2.5-flash)", "base_url": "https://generativelanguage.googleapis.com/v1beta/openai", "model": "gemini-2.5-flash"},
    {"label": "硅基流动 (DeepSeek-V3)", "base_url": "https://api.siliconflow.cn/v1", "model": "deepseek-ai/DeepSeek-V3"},
    {"label": "本地 Ollama (qwen3.5:4b)", "base_url": "http://127.0.0.1:11434/v1", "model": "qwen3.5:4b"},
]


def load_dotenv_key(env_name: str = "OPENAI_API_KEY", root_dir: Path | None = None) -> str:
    """可选从本地 .env 读取密钥（仅在前端未传 Key 时作为本地兜底）。"""
    if env_name in os.environ and os.environ[env_name].strip():
        return os.environ[env_name].strip()
    env_path = (root_dir or Path(__file__).resolve().parent.parent) / ".env"
    if not env_path.exists():
        return ""
    for line in env_path.read_text(encoding="utf-8", errors="ignore").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        if k.strip() == env_name:
            return v.strip().strip('"').strip("'")
    return ""


def _build_chat_url(base_url: str) -> str:
    clean = base_url.strip().rstrip("/")
    if clean.endswith("/chat/completions"):
        return clean
    return f"{clean}/chat/completions"


def _is_local_url(base_url: str) -> bool:
    low = base_url.lower()
    return "127.0.0.1" in low or "localhost" in low


def _has_closed_python_block(text: str) -> bool:
    code, unclosed = extract_python_code(text)
    if unclosed or not code:
        return False
    return text.count("```") >= 2 and "def decide" in code


def _is_in_unclosed_code_block(text: str) -> bool:
    _, unclosed = extract_python_code(text)
    return unclosed


class StreamNetworkError(Exception):
    """表示 HTTP 429/5xx、断流、鉴权失败等可归类为 ERR 的接口异常。"""


class StreamTimeoutError(Exception):
    """表示超时未完成输出闭合代码块（TLE）。"""


async def _stream_once(
    *,
    base_url: str,
    api_key: str,
    model: str,
    messages: list[dict[str, str]],
    deadline: float,
    grace_sec: float,
    cancel_event: asyncio.Event,
    on_chunk: Callable[[int, str], Awaitable[None]],
    proxy: str = "",
) -> str:
    """
    执行单次 OpenAI 兼容流式请求（强制 stream=true）。
    到达 deadline 时：
    - 若已有闭合代码块，立即收尾返回；
    - 若处于宽松缓冲模式 (grace_sec > 0) 且正在收尾未闭合代码块，额外给予 +grace_sec；
    - 否则抛出 StreamTimeoutError（绝不拼补残缺代码）。
    """
    url = _build_chat_url(base_url)
    headers: dict[str, str] = {
        "Content-Type": "application/json",
        "Accept": "text/event-stream",
    }
    clean_key = api_key.strip()
    if clean_key.lower().startswith("bearer "):
        clean_key = clean_key[7:].strip()
    if clean_key:
        headers["Authorization"] = f"Bearer {clean_key}"
    elif _is_local_url(base_url):
        # Ollama 等本地 OpenAI 兼容服务允许无 Key 或占位 Key
        headers["Authorization"] = "Bearer ollama"

    payload: dict[str, Any] = {
        "model": model.strip(),
        "messages": messages,
        "stream": True,
        "temperature": 0.35,
    }

    client_kwargs: dict[str, Any] = {
        "timeout": httpx.Timeout(connect=15.0, read=45.0, write=15.0, pool=15.0),
        "follow_redirects": True,
    }
    if proxy.strip():
        px = proxy.strip()
        if not px.startswith("http://") and not px.startswith("https://"):
            px = "http://" + px
        client_kwargs["proxy"] = px
    elif _is_local_url(base_url):
        # 本地服务（如 Ollama 127.0.0.1:11434）强制直连，避免被系统代理环境变量劫持超时
        client_kwargs["trust_env"] = False

    collected: list[str] = []
    char_count = 0
    last_emit_ts = 0.0
    grace_granted = False
    eff_deadline = deadline

    try:
        async with httpx.AsyncClient(**client_kwargs) as client:
            async with client.stream("POST", url, headers=headers, json=payload) as resp:
                if resp.status_code >= 400:
                    body = (await resp.aread()).decode("utf-8", errors="replace")[:260]
                    raise StreamNetworkError(f"HTTP {resp.status_code}: {body}")

                line_iter = resp.aiter_lines()
                while True:
                    if cancel_event.is_set():
                        raise StreamTimeoutError("已到达全局倒计时或被手动取消")

                    now = time.monotonic()
                    rem = eff_deadline - now
                    if rem <= 0.0:
                        full_so_far = "".join(collected)
                        if _has_closed_python_block(full_so_far):
                            return full_so_far
                        if not grace_granted and grace_sec > 0.0 and _is_in_unclosed_code_block(full_so_far):
                            grace_granted = True
                            eff_deadline = now + grace_sec
                            rem = grace_sec
                        else:
                            raise StreamTimeoutError("超过限定时间仍未输出闭合代码块")

                    try:
                        line = await asyncio.wait_for(line_iter.__anext__(), timeout=min(rem, 1.0))
                    except StopAsyncIteration:
                        break
                    except asyncio.TimeoutError:
                        continue

                    if not line:
                        continue
                    s = line.strip()
                    if not s.startswith("data:"):
                        continue
                    data_str = s[5:].strip()
                    if data_str == "[DONE]":
                        break

                    try:
                        chunk_obj = json.loads(data_str)
                    except json.JSONDecodeError:
                        continue

                    choices = chunk_obj.get("choices") or []
                    if not choices:
                        continue
                    delta = choices[0].get("delta") or {}
                    piece = delta.get("content") or ""
                    if piece:
                        collected.append(piece)
                        char_count += len(piece)
                        now_t = time.monotonic()
                        if now_t - last_emit_ts >= 0.15:
                            last_emit_ts = now_t
                            await on_chunk(char_count, piece)
                        # 若已收到完整闭合的 python 代码块且超出时间，立即收尾
                        if grace_granted and _has_closed_python_block("".join(collected)):
                            break
    except (StreamNetworkError, StreamTimeoutError):
        raise
    except httpx.HTTPError as exc:
        raise StreamNetworkError(f"网络/连接异常: {type(exc).__name__}: {exc}") from exc
    except Exception as exc:
        raise StreamNetworkError(f"流式读取异常: {type(exc).__name__}: {exc}") from exc

    full_text = "".join(collected)
    if not full_text.strip():
        raise StreamNetworkError("接口返回空内容")
    return full_text


async def generate_slot_script(
    *,
    slot: dict[str, Any],
    prompt: str,
    map_data: dict[str, Any],
    timer_mode: str = "loose",  # "loose" | "strict"
    time_limit_sec: float = 300.0,
    grace_sec: float = 20.0,
    max_err_retries: int = 1,
    max_syn_repairs: int = 2,
    cancel_event: asyncio.Event | None = None,
    on_progress: ProgressCallback | None = None,
) -> dict[str, Any]:
    """
    为单个 API 槽位完成「流式生成 -> 校验 -> ERR 重试(1次) / SYN 报错回传自修」完整状态机。
    """
    slot_id = str(slot.get("slot_id", "tank_1"))
    api_cfg = slot.get("api_config") or {}
    base_url = str(api_cfg.get("base_url", "")).strip()
    model = str(api_cfg.get("model", "")).strip()
    api_key = str(api_cfg.get("api_key", "")).strip() or load_dotenv_key("OPENAI_API_KEY")
    proxy = str(api_cfg.get("proxy", "")).strip()

    cancel_ev = cancel_event or asyncio.Event()
    t0 = time.monotonic()
    deadline = t0 + max(5.0, float(time_limit_sec))
    eff_grace = float(grace_sec) if timer_mode == "loose" else 0.0

    # 记录上一版通过校验的代码（用于严格模式中途二次修稿超时时回退锁定）
    last_valid_code: str = str(slot.get("cleaned_code") or "").strip()

    async def emit(status: str, detail: str, chars: int = 0, retry_cnt: int = 0, repair_cnt: int = 0, extra: dict[str, Any] | None = None) -> None:
        if on_progress is None:
            return
        payload: dict[str, Any] = {
            "slot_id": slot_id,
            "status": status,
            "detail": detail,
            "chars": chars,
            "elapsed_sec": round(time.monotonic() - t0, 1),
            "retry_count": retry_cnt,
            "repair_count": repair_cnt,
        }
        if extra:
            payload.update(extra)
        await on_progress(payload)

    if not base_url or not model:
        msg = "请先填写 API 地址 (Base URL) 与模型名称 (Model)"
        await emit("ERR", msg)
        return {
            "slot_id": slot_id,
            "status": "ERR",
            "error": msg,
            "cleaned_code": last_valid_code,
            "raw_text": "",
            "meta": {"gen_time_sec": 0.0, "retry_count": 0, "repair_count": 0, "fail_reason": msg},
            "status_badge": "[ERR]",
        }

    messages: list[dict[str, str]] = [
        {
            "role": "system",
            "content": "你是顶尖游戏策略与 Python 算法工程师。严格遵守：第一行直接输出完整可运行的 ```python 代码块，不要在代码块前写任何文字；说明一律放在闭合代码块之后。策略上必须把预测子弹反弹轨迹与主动规避炮弹（含防反弹自杀）作为最高优先级。",
        },
        {"role": "user", "content": prompt},
    ]

    err_retries = 0
    syn_repairs = 0
    last_raw = ""
    last_err = ""

    while True:
        if cancel_ev.is_set() or time.monotonic() >= deadline:
            # 严格模式若已有上一版通过校验代码，锁定该版本
            if last_valid_code:
                elapsed = round(time.monotonic() - t0, 1)
                badge = f"[API · {elapsed:.0f}s]" if syn_repairs == 0 else f"[API · {elapsed:.0f}s · 修{syn_repairs}次]"
                await emit("ready", "到点锁定已通过校验版本", retry_cnt=err_retries, repair_cnt=syn_repairs)
                return {
                    "slot_id": slot_id,
                    "status": "ready",
                    "error": "",
                    "cleaned_code": last_valid_code,
                    "raw_text": last_raw,
                    "meta": {"gen_time_sec": elapsed, "retry_count": err_retries, "repair_count": syn_repairs, "fail_reason": None},
                    "status_badge": badge,
                }
            elapsed = round(time.monotonic() - t0, 1)
            msg = last_err or "超时未交卷 (TLE)"
            await emit("TLE", msg, retry_cnt=err_retries, repair_cnt=syn_repairs)
            return {
                "slot_id": slot_id,
                "status": "TLE",
                "error": msg,
                "cleaned_code": "",
                "raw_text": last_raw,
                "meta": {"gen_time_sec": elapsed, "retry_count": err_retries, "repair_count": syn_repairs, "fail_reason": msg},
                "status_badge": "[超时未交卷 (TLE)]",
            }

        stage_txt = (
            f"正在流式生成脚本 ({model})..."
            if (err_retries == 0 and syn_repairs == 0)
            else (f"自动修稿第 {syn_repairs} 次..." if syn_repairs > 0 else f"接口重试第 {err_retries} 次...")
        )
        await emit("generating", stage_txt, chars=0, retry_cnt=err_retries, repair_cnt=syn_repairs)

        async def _on_chunk(chars: int, _piece: str) -> None:
            await emit("generating", stage_txt, chars=chars, retry_cnt=err_retries, repair_cnt=syn_repairs)

        try:
            raw_text = await _stream_once(
                base_url=base_url,
                api_key=api_key,
                model=model,
                messages=messages,
                deadline=deadline,
                grace_sec=eff_grace,
                cancel_event=cancel_ev,
                on_chunk=_on_chunk,
                proxy=proxy,
            )
            last_raw = raw_text
        except StreamTimeoutError as exc:
            elapsed = round(time.monotonic() - t0, 1)
            msg = str(exc)
            if last_valid_code:
                badge = f"[API · {elapsed:.0f}s]" if syn_repairs == 0 else f"[API · {elapsed:.0f}s · 修{syn_repairs}次]"
                await emit("ready", "超时回退至上一通过版本", retry_cnt=err_retries, repair_cnt=syn_repairs)
                return {
                    "slot_id": slot_id,
                    "status": "ready",
                    "error": "",
                    "cleaned_code": last_valid_code,
                    "raw_text": last_raw,
                    "meta": {"gen_time_sec": elapsed, "retry_count": err_retries, "repair_count": syn_repairs, "fail_reason": None},
                    "status_badge": badge,
                }
            await emit("TLE", msg, retry_cnt=err_retries, repair_cnt=syn_repairs)
            return {
                "slot_id": slot_id,
                "status": "TLE",
                "error": msg,
                "cleaned_code": "",
                "raw_text": last_raw,
                "meta": {"gen_time_sec": elapsed, "retry_count": err_retries, "repair_count": syn_repairs, "fail_reason": msg},
                "status_badge": "[超时未交卷 (TLE)]",
            }
        except StreamNetworkError as exc:
            last_err = str(exc)
            if err_retries < max_err_retries and not cancel_ev.is_set() and (deadline - time.monotonic()) > 4.0:
                err_retries += 1
                await emit("generating", f"遇到接口异常，自动重试 ({err_retries}/{max_err_retries}): {last_err[:80]}", retry_cnt=err_retries, repair_cnt=syn_repairs)
                await asyncio.sleep(min(1.2, max(0.1, deadline - time.monotonic() - 1.0)))
                continue
            elapsed = round(time.monotonic() - t0, 1)
            await emit("ERR", last_err, retry_cnt=err_retries, repair_cnt=syn_repairs)
            return {
                "slot_id": slot_id,
                "status": "ERR",
                "error": last_err,
                "cleaned_code": "",
                "raw_text": last_raw,
                "meta": {"gen_time_sec": elapsed, "retry_count": err_retries, "repair_count": syn_repairs, "fail_reason": last_err},
                "status_badge": "[ERR]",
            }

        # 流式收齐：进入统一 AST + 10 帧空跑校验管道
        await emit("validating", "代码收齐，正在执行 AST 安全与 10 帧沙盒空跑校验...", chars=len(raw_text), retry_cnt=err_retries, repair_cnt=syn_repairs)
        val = await asyncio.to_thread(validate_bot_code, raw_text, map_data, 10, 20.0)

        if val["ok"]:
            elapsed = round(time.monotonic() - t0, 1)
            badge = f"[API · {elapsed:.0f}s]" if syn_repairs == 0 else f"[API · {elapsed:.0f}s · 修{syn_repairs}次]"
            await emit(
                "ready",
                f"校验通过 ({val['avg_ms']}ms)",
                chars=len(raw_text),
                retry_cnt=err_retries,
                repair_cnt=syn_repairs,
                extra={"avg_ms": val["avg_ms"], "status_badge": badge, "cleaned_code": val["cleaned_code"]},
            )
            return {
                "slot_id": slot_id,
                "status": "ready",
                "error": "",
                "cleaned_code": val["cleaned_code"],
                "raw_text": raw_text,
                "avg_ms": val["avg_ms"],
                "meta": {"gen_time_sec": elapsed, "retry_count": err_retries, "repair_count": syn_repairs, "fail_reason": None},
                "status_badge": badge,
            }

        # 未通过校验：区分未闭合代码块 (TLE) vs 语法/契约/运行错误 (SYN)
        err_type = str(val.get("error_type") or "SYN")
        err_msg = str(val.get("error") or "脚本校验失败")
        last_err = err_msg

        if err_type == "TLE" and "未闭合" in err_msg:
            elapsed = round(time.monotonic() - t0, 1)
            await emit("TLE", err_msg, chars=len(raw_text), retry_cnt=err_retries, repair_cnt=syn_repairs)
            return {
                "slot_id": slot_id,
                "status": "TLE",
                "error": err_msg,
                "cleaned_code": "",
                "raw_text": raw_text,
                "meta": {"gen_time_sec": elapsed, "retry_count": err_retries, "repair_count": syn_repairs, "fail_reason": err_msg},
                "status_badge": "[超时未交卷 (TLE)]",
            }

        # 若仍在剩余时间内且未超修稿上限，把精确报错回传给模型自动修稿！
        rem_sec = deadline - time.monotonic()
        if syn_repairs < max_syn_repairs and rem_sec > 5.0 and not cancel_ev.is_set():
            syn_repairs += 1
            messages.append({"role": "assistant", "content": raw_text})
            messages.append({
                "role": "user",
                "content": (
                    f"你刚才提交的代码未通过沙盒校验，报错信息如下：\n{err_msg}\n\n"
                    "请立刻修复该错误并从第一行直接重新输出完整可运行的 ```python 代码块（禁止导入 os/sys/subprocess/socket/open 等危险模块，必须实现 def decide(state: dict) -> dict 且单帧耗时 <15ms）。"
                ),
            })
            await emit(
                "generating",
                f"校验失败（{err_msg[:60]}），自动回传修稿第 {syn_repairs} 次...",
                chars=len(raw_text),
                retry_cnt=err_retries,
                repair_cnt=syn_repairs,
            )
            continue

        elapsed = round(time.monotonic() - t0, 1)
        final_type = "TLE" if err_type == "TLE" else "SYN"
        await emit(final_type, err_msg, chars=len(raw_text), retry_cnt=err_retries, repair_cnt=syn_repairs)
        return {
            "slot_id": slot_id,
            "status": final_type,
            "error": err_msg,
            "cleaned_code": val.get("cleaned_code", ""),
            "raw_text": raw_text,
            "meta": {"gen_time_sec": elapsed, "retry_count": err_retries, "repair_count": syn_repairs, "fail_reason": err_msg},
            "status_badge": f"[{final_type}]",
        }
