"""Phase 3 验收测试：本地 Mock OpenAI 流式服务器验证并发 SSE、ERR 重试、SYN 自修、TLE 与混编全流程。"""

from __future__ import annotations

import asyncio
import json
import socket
import sys
import threading
import time
from pathlib import Path
from typing import Any

import httpx
import uvicorn
from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse, StreamingResponse

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from engine.map_gen import generate_map
from llm.client import generate_slot_script
from main import app as arena_app

VALID_BOT_MD = """```python
import math

def decide(state):
    me = state["self"]
    enemies = [e for e in state["enemies"] if e["alive"]]
    if not enemies:
        return {"move": 0, "turn": 0, "fire": False}
    t = enemies[0]
    desired = math.atan2(t["y"] - me["y"], t["x"] - me["x"])
    diff = (desired - me["angle"] + math.pi) % math.tau - math.pi
    turn = 1 if diff > 0.1 else (-1 if diff < -0.1 else 0)
    return {"move": 1, "turn": turn, "fire": abs(diff) < 0.2 and me["cooldown"] <= 0}
```
后置思路说明：追踪最近敌人并直瞄射击。"""

BROKEN_SYN_MD = """```python
def wrong_fn_name(state):
    return {"move": 1}
```"""


def _build_mock_openai_app() -> FastAPI:
    mock = FastAPI()
    retry_counter = {"retry500": 0}

    async def _sse_chunks(text: str, delay: float = 0.01):
        step = 36
        for i in range(0, len(text), step):
            chunk = {"choices": [{"delta": {"content": text[i : i + step]}}]}
            yield f"data: {json.dumps(chunk, ensure_ascii=False)}\n\n"
            await asyncio.sleep(delay)
        yield "data: [DONE]\n\n"

    @mock.post("/good/v1/chat/completions")
    async def good_endpoint(_req: Request):
        return StreamingResponse(_sse_chunks(VALID_BOT_MD, delay=0.005), media_type="text/event-stream")

    @mock.post("/repair/v1/chat/completions")
    async def repair_endpoint(req: Request):
        body = await req.json()
        msgs = body.get("messages", [])
        # 第 1 轮故意输出缺少 decide 的坏代码，第 2 轮收到报错回传后返回修复代码
        if len(msgs) <= 2:
            return StreamingResponse(_sse_chunks(BROKEN_SYN_MD, delay=0.005), media_type="text/event-stream")
        assert "decide" in msgs[-1]["content"], "修稿提示词应包含报错信息"
        return StreamingResponse(_sse_chunks(VALID_BOT_MD, delay=0.005), media_type="text/event-stream")

    @mock.post("/retry500/v1/chat/completions")
    async def retry500_endpoint(_req: Request):
        retry_counter["retry500"] += 1
        if retry_counter["retry500"] == 1:
            return JSONResponse({"error": "temporary 500"}, status_code=500)
        return StreamingResponse(_sse_chunks(VALID_BOT_MD, delay=0.005), media_type="text/event-stream")

    @mock.post("/fail500/v1/chat/completions")
    async def fail500_endpoint(_req: Request):
        return JSONResponse({"error": "persistent 500"}, status_code=500)

    @mock.post("/slow/v1/chat/completions")
    async def slow_endpoint(_req: Request):
        async def _slow_gen():
            yield f"data: {json.dumps({'choices': [{'delta': {'content': '```python\ndef decide(state):\n'}}]})}\n\n"
            for _ in range(40):
                await asyncio.sleep(0.35)
                yield f"data: {json.dumps({'choices': [{'delta': {'content': '    # thinking...\n'}}]})}\n\n"
            yield "data: [DONE]\n\n"

        return StreamingResponse(_slow_gen(), media_type="text/event-stream")

    return mock


def _find_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


def _start_server_thread(app_obj: FastAPI, port: int) -> tuple[uvicorn.Server, threading.Thread]:
    cfg = uvicorn.Config(app_obj, host="127.0.0.1", port=port, log_level="error")
    server = uvicorn.Server(cfg)
    th = threading.Thread(target=server.run, daemon=True)
    th.start()
    # 等待端口就绪
    deadline = time.time() + 5.0
    while time.time() < deadline:
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                break
        except OSError:
            time.sleep(0.05)
    return server, th


async def _run_all_phase3_tests() -> None:
    mock_port = _find_free_port()
    arena_port = _find_free_port()
    mock_srv, _ = _start_server_thread(_build_mock_openai_app(), mock_port)
    arena_srv, _ = _start_server_thread(arena_app, arena_port)

    mock_base = f"http://127.0.0.1:{mock_port}"
    arena_base = f"http://127.0.0.1:{arena_port}"

    try:
        m = generate_map(cols=10, rows=8, num_tanks=2, seed=202603)
        prompt = "请生成测试脚本"

        # 1. 测试流式正常成功
        r_good = await generate_slot_script(
            slot={"slot_id": "t_good", "api_config": {"base_url": f"{mock_base}/good/v1", "model": "mock-good", "api_key": ""}},
            prompt=prompt, map_data=m, time_limit_sec=15.0,
        )
        assert r_good["status"] == "ready" and "def decide" in r_good["cleaned_code"], r_good
        print(f"[PASS] 1. OpenAI 流式正常生成与校验通过 ({r_good['status_badge']})")

        # 2. 测试 SYN 报错回传自动修稿
        r_rep = await generate_slot_script(
            slot={"slot_id": "t_rep", "api_config": {"base_url": f"{mock_base}/repair/v1", "model": "mock-repair", "api_key": ""}},
            prompt=prompt, map_data=m, time_limit_sec=15.0,
        )
        assert r_rep["status"] == "ready" and r_rep["meta"]["repair_count"] == 1 and "修1次" in r_rep["status_badge"], r_rep
        print(f"[PASS] 2. SYN 报错回传自动修稿通过 ({r_rep['status_badge']})")

        # 3. 测试 ERR 自动重试 1 次后恢复
        r_retry = await generate_slot_script(
            slot={"slot_id": "t_retry", "api_config": {"base_url": f"{mock_base}/retry500/v1", "model": "mock-retry", "api_key": ""}},
            prompt=prompt, map_data=m, time_limit_sec=15.0,
        )
        assert r_retry["status"] == "ready" and r_retry["meta"]["retry_count"] == 1, r_retry
        print("[PASS] 3. ERR(500) 自动重试 1 次成功恢复")

        # 4. 测试持续 500 返回 ERR
        r_err = await generate_slot_script(
            slot={"slot_id": "t_err", "api_config": {"base_url": f"{mock_base}/fail500/v1", "model": "mock-fail", "api_key": ""}},
            prompt=prompt, map_data=m, time_limit_sec=15.0,
        )
        assert r_err["status"] == "ERR" and r_err["meta"]["retry_count"] == 1, r_err
        print("[PASS] 4. 持续异常准确归类为 ERR（且已执行 1 次重试）")

        # 5. 测试严格模式超时未闭合代码块 -> 归类 TLE 且不拼补残缺代码
        r_tle = await generate_slot_script(
            slot={"slot_id": "t_tle", "api_config": {"base_url": f"{mock_base}/slow/v1", "model": "mock-slow", "api_key": ""}},
            prompt=prompt, map_data=m, timer_mode="strict", time_limit_sec=5.0, grace_sec=0.0,
        )
        assert r_tle["status"] == "TLE" and r_tle["cleaned_code"] == "", r_tle
        print("[PASS] 5. 严格模式超时未闭合代码块准确归类 TLE（绝不强行拼补残缺代码）")

        # 6. 端到端混编全流程：1 手动导入槽位 + 1 API 流式槽位（经 /api/jobs/start -> SSE -> /api/matches/run）
        async with httpx.AsyncClient(timeout=30.0, trust_env=False) as client:
            r_pres = await client.get(f"{arena_base}/api/presets")
            assert r_pres.status_code == 200 and len(r_pres.json()["presets"]) >= 5

            r_job = await client.post(
                f"{arena_base}/api/jobs/start",
                json={
                    "map_data": m,
                    "timer_mode": "loose",
                    "time_limit_sec": 20.0,
                    "grace_sec": 5.0,
                    "slots": [
                        {
                            "slot_id": "tank_1",
                            "display_name": "ManualSpinner",
                            "source_mode": "manual",
                        },
                        {
                            "slot_id": "tank_2",
                            "display_name": "MockRepairAI",
                            "source_mode": "api",
                            "api_config": {
                                "base_url": f"{mock_base}/repair/v1",
                                "model": "mock-repair",
                                "api_key": "",
                            },
                        },
                    ],
                },
            )
            assert r_job.status_code == 200, r_job.text
            job_id = r_job.json()["job_id"]

            # 订阅 SSE 流并收集实时事件
            seen_events: list[str] = []
            api_slot_res: dict[str, Any] | None = None
            async with client.stream("GET", f"{arena_base}/api/jobs/{job_id}/stream") as sse_resp:
                assert sse_resp.status_code == 200
                cur_ev = ""
                async for line in sse_resp.aiter_lines():
                    if line.startswith("event:"):
                        cur_ev = line[6:].strip()
                        seen_events.append(cur_ev)
                    elif line.startswith("data:") and cur_ev == "slot_result":
                        api_slot_res = json.loads(line[5:].strip())
                    elif cur_ev == "job_done" and line.startswith("data:"):
                        break

            assert "slot_progress" in seen_events and "slot_result" in seen_events and "job_done" in seen_events
            assert api_slot_res is not None and api_slot_res["status"] == "ready"

            manual_code = (ROOT / "bots" / "dummy_spinner.py").read_text(encoding="utf-8")
            r_match = await client.post(
                f"{arena_base}/api/matches/run",
                json={
                    "map_data": m,
                    "timeout_policy": "dnf",
                    "slots": [
                        {
                            "slot_id": "tank_1",
                            "display_name": "ManualSpinner",
                            "source_mode": "manual",
                            "status": "ready",
                            "status_badge": "[手动导入 · 12s]",
                            "script_code": manual_code,
                        },
                        {
                            "slot_id": "tank_2",
                            "display_name": "MockRepairAI",
                            "source_mode": "api",
                            "status": api_slot_res["status"],
                            "status_badge": api_slot_res["status_badge"],
                            "script_code": api_slot_res["cleaned_code"],
                        },
                    ],
                },
            )
            assert r_match.status_code == 200, r_match.text
            rep = r_match.json()
            badges = [r["status_badge"] for r in rep["rankings"]]
            assert any("手动导入" in b for b in badges) and any("API" in b and "修1次" in b for b in badges), badges
            print(
                f"[PASS] 6. 手动+API 混编全流程通过（SSE 事件={len(seen_events)} 条，"
                f"{rep['result']['headline']}，角标={badges}）"
            )
            print("\n=== ALL PHASE 3 ACCEPTANCE TESTS PASSED ===")
    finally:
        mock_srv.should_exit = True
        arena_srv.should_exit = True


if __name__ == "__main__":
    asyncio.run(_run_all_phase3_tests())
