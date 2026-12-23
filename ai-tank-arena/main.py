"""AI 坦克动荡脚本擂台 FastAPI 服务入口（Phase 3：双模式混编、并发流式调度、SSE 进度推送与回放）。"""

from __future__ import annotations

import asyncio
import json
import sys
import threading
import time
import uuid
import webbrowser
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

# 打包为单文件 .exe 时，优先拦截 --sandbox-worker 参数直接进入极速沙盒子进程（不加载 FastAPI）
if "--sandbox-worker" in sys.argv:
    _res_root = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent))
    if str(_res_root) not in sys.path:
        sys.path.insert(0, str(_res_root))
    from sandbox.worker import run_sandbox_worker_stdio

    run_sandbox_worker_stdio()
    sys.exit(0)

from fastapi import FastAPI, HTTPException, WebSocket, WebSocketDisconnect
from fastapi.responses import FileResponse, StreamingResponse
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, Field

IS_FROZEN = bool(getattr(sys, "frozen", False))
BUNDLE_ROOT = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parent))
DATA_ROOT = (Path(sys.executable).resolve().parent / "tank_arena_data") if IS_FROZEN else Path(__file__).resolve().parent
ROOT = BUNDLE_ROOT
if str(BUNDLE_ROOT) not in sys.path:
    sys.path.insert(0, str(BUNDLE_ROOT))

from engine.live_session import mouse_input_to_action, prepare_live_match
from engine.map_gen import generate_map, save_map
from engine.runner import run_match, save_replay
from llm.client import API_PRESETS, generate_slot_script
from sandbox.validator import validate_bot_code
from sandbox.worker import BotWorkerPool

STATIC_DIR = BUNDLE_ROOT / "static"
BOTS_DIR = BUNDLE_ROOT / "bots"
PROMPT_TEMPLATE_PATH = BUNDLE_ROOT / "llm" / "prompt_template.md"
MAPS_DIR = DATA_ROOT / "maps"
REPLAYS_DIR = DATA_ROOT / "replays"

for _d in (MAPS_DIR, REPLAYS_DIR):
    _d.mkdir(parents=True, exist_ok=True)
if not IS_FROZEN:
    for _d in (STATIC_DIR, BOTS_DIR):
        _d.mkdir(parents=True, exist_ok=True)

app = FastAPI(title="AI Tank Arena", version="0.3.0")
app.mount("/static", StaticFiles(directory=str(STATIC_DIR)), name="static")


def build_prompt_for_map(map_data: dict[str, Any]) -> str:
    """将当前地图 JSON 与规则参数注入统一参赛 Prompt 模板。"""
    template = PROMPT_TEMPLATE_PATH.read_text(encoding="utf-8")
    rules = map_data.get("rules", {})
    zone = map_data.get("zone", {})
    replacements = {
        "{{MATCH_DURATION}}": str(rules.get("match_duration", 150)),
        "{{TICK_RATE}}": str(rules.get("tick_rate", 60)),
        "{{MAX_ACTIVE_BULLETS}}": str(rules.get("max_active_bullets", 5)),
        "{{FIRE_COOLDOWN}}": str(rules.get("fire_cooldown", 0.28)),
        "{{BULLET_SPEED}}": str(rules.get("bullet_speed", 320)),
        "{{MAX_BOUNCES}}": str(rules.get("max_bounces", 7)),
        "{{BULLET_LIFE}}": str(rules.get("bullet_life", 8.0)),
        "{{ZONE_START_TIME}}": str(zone.get("start_time", 60)),
        "{{ZONE_SHRINK_SPEED}}": str(zone.get("shrink_speed", 5.5)),
        "{{TANK_SPEED}}": str(rules.get("tank_speed", 135)),
        "{{TANK_TURN_SPEED}}": str(rules.get("tank_turn_speed", 3.2)),
        "{{MAP_JSON}}": json.dumps(map_data, ensure_ascii=False, indent=2),
    }
    out = template
    for k, v in replacements.items():
        out = out.replace(k, v)
    return out


def _safe_json_file(directory: Path, item_id: str) -> Path:
    if not item_id or "/" in item_id or "\\" in item_id or ".." in item_id:
        raise HTTPException(status_code=400, detail="非法 ID")
    fp = directory / f"{item_id}.json"
    if not fp.exists():
        raise HTTPException(status_code=404, detail=f"未找到文件: {item_id}")
    return fp


# ==============================================================================
# 并发 API 脚本生成任务与 SSE 事件推送管理器
# ==============================================================================
@dataclass
class GenerationJob:
    job_id: str
    created_at: float
    timer_mode: str
    time_limit_sec: float
    done: bool = False
    cancel_event: asyncio.Event = field(default_factory=asyncio.Event)
    history: list[dict[str, Any]] = field(default_factory=list)
    results: dict[str, dict[str, Any]] = field(default_factory=dict)
    subscribers: list[asyncio.Queue[dict[str, Any] | None]] = field(default_factory=list)

    async def publish(self, event_type: str, data: dict[str, Any]) -> None:
        msg = {"event": event_type, "data": data}
        self.history.append(msg)
        for q in list(self.subscribers):
            await q.put(msg)

    async def finish(self) -> None:
        self.done = True
        await self.publish("job_done", {"job_id": self.job_id, "results": self.results})
        for q in list(self.subscribers):
            await q.put(None)


GENERATION_JOBS: dict[str, GenerationJob] = {}


class NewMapRequest(BaseModel):
    cols: int = Field(default=10, ge=6, le=16)
    rows: int = Field(default=8, ge=6, le=14)
    num_tanks: int = Field(default=4, ge=2, le=8)
    loop_ratio: float = Field(default=0.25, ge=0.15, le=0.35)
    seed: int | None = None
    zone_enabled: bool = True
    zone_start_time: float = Field(default=60.0, ge=10.0, le=140.0)
    match_duration: float = Field(default=150.0, ge=15.0, le=300.0)
    tick_rate: int = Field(default=60)


class ValidateRequest(BaseModel):
    raw_text: str
    map_id: str | None = None
    map_data: dict[str, Any] | None = None
    step_timeout_ms: float = Field(default=20.0, ge=5.0, le=100.0)


class StartJobRequest(BaseModel):
    map_id: str | None = None
    map_data: dict[str, Any] | None = None
    slots: list[dict[str, Any]]
    timer_mode: str = Field(default="loose")  # "loose" | "strict"
    time_limit_sec: float = Field(default=300.0, ge=5.0, le=600.0)
    grace_sec: float = Field(default=20.0, ge=0.0, le=60.0)


class RunMatchRequest(BaseModel):
    map_id: str | None = None
    map_data: dict[str, Any] | None = None
    slots: list[dict[str, Any]]
    timeout_policy: str = Field(default="dnf")
    net_score_mode: bool = False
    step_timeout_ms: float = Field(default=18.0, ge=5.0, le=100.0)
    replay_sample_stride: int = Field(default=2, ge=1, le=6)


@app.get("/")
def serve_index() -> FileResponse:
    return FileResponse(str(STATIC_DIR / "index.html"))


@app.get("/api/health")
def health_check() -> dict[str, Any]:
    return {"ok": True, "service": "ai-tank-arena", "phase": 3}


@app.get("/api/presets")
def api_get_presets() -> dict[str, Any]:
    return {"presets": API_PRESETS}


@app.post("/api/maps/new")
def api_new_map(req: NewMapRequest) -> dict[str, Any]:
    tick_rate = 30 if req.tick_rate == 30 else 60
    try:
        map_data = generate_map(
            cols=req.cols,
            rows=req.rows,
            num_tanks=req.num_tanks,
            loop_ratio=req.loop_ratio,
            seed=req.seed,
            zone_enabled=req.zone_enabled,
            zone_start_time=req.zone_start_time,
            match_duration=req.match_duration,
            tick_rate=tick_rate,
        )
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    save_map(map_data, MAPS_DIR)
    prompt = build_prompt_for_map(map_data)
    return {"map": map_data, "prompt": prompt}


@app.get("/api/maps/{map_id}/prompt")
def api_get_map_prompt(map_id: str) -> dict[str, Any]:
    fp = _safe_json_file(MAPS_DIR, map_id)
    map_data = json.loads(fp.read_text(encoding="utf-8"))
    return {"map_id": map_id, "prompt": build_prompt_for_map(map_data)}


@app.get("/api/bots/builtin")
def api_list_builtin_bots() -> dict[str, Any]:
    items: list[dict[str, Any]] = []
    for py_file in sorted(BOTS_DIR.glob("*.py")):
        if py_file.name.startswith("_"):
            continue
        items.append({
            "id": py_file.stem,
            "name": py_file.stem,
            "filename": py_file.name,
            "code": py_file.read_text(encoding="utf-8"),
        })
    return {"bots": items}


@app.post("/api/validate")
async def api_validate_script(req: ValidateRequest) -> dict[str, Any]:
    sample_map = req.map_data
    if sample_map is None and req.map_id:
        fp = _safe_json_file(MAPS_DIR, req.map_id)
        sample_map = json.loads(fp.read_text(encoding="utf-8"))
    result = await asyncio.to_thread(
        validate_bot_code,
        req.raw_text,
        sample_map,
        10,
        req.step_timeout_ms,
    )
    return result


@app.post("/api/jobs/start")
async def api_start_generation_job(req: StartJobRequest) -> dict[str, Any]:
    """并发启动所有 API 槽位的流式脚本生成任务，返回 job_id 供前端订阅 SSE 进度。"""
    map_data = req.map_data
    if map_data is None and req.map_id:
        fp = _safe_json_file(MAPS_DIR, req.map_id)
        map_data = json.loads(fp.read_text(encoding="utf-8"))
    if map_data is None:
        raise HTTPException(status_code=400, detail="缺少 map_data 或 map_id")

    api_slots = [s for s in req.slots if str(s.get("source_mode", "manual")) == "api"]
    if not api_slots:
        raise HTTPException(status_code=400, detail="当前没有处于 API 模式的槽位")

    # 清理过旧历史任务防止内存增长
    if len(GENERATION_JOBS) > 30:
        old_keys = sorted(GENERATION_JOBS.keys(), key=lambda k: GENERATION_JOBS[k].created_at)[:15]
        for k in old_keys:
            if GENERATION_JOBS[k].done:
                GENERATION_JOBS.pop(k, None)

    job_id = f"job_{uuid.uuid4().hex[:10]}"
    timer_mode = "strict" if req.timer_mode == "strict" else "loose"
    job = GenerationJob(
        job_id=job_id,
        created_at=time.time(),
        timer_mode=timer_mode,
        time_limit_sec=req.time_limit_sec,
    )
    GENERATION_JOBS[job_id] = job
    prompt = build_prompt_for_map(map_data)

    async def _run_all() -> None:
        async def _run_one(slot: dict[str, Any]) -> None:
            async def _on_prog(ev_data: dict[str, Any]) -> None:
                await job.publish("slot_progress", ev_data)

            res = await generate_slot_script(
                slot=slot,
                prompt=prompt,
                map_data=map_data,
                timer_mode=timer_mode,
                time_limit_sec=req.time_limit_sec,
                grace_sec=req.grace_sec,
                cancel_event=job.cancel_event,
                on_progress=_on_prog,
            )
            job.results[str(res["slot_id"])] = res
            await job.publish("slot_result", res)

        try:
            await asyncio.gather(*[_run_one(s) for s in api_slots])
        finally:
            await job.finish()

    asyncio.create_task(_run_all())
    return {
        "job_id": job_id,
        "api_slot_ids": [str(s.get("slot_id")) for s in api_slots],
        "timer_mode": timer_mode,
        "time_limit_sec": req.time_limit_sec,
    }


@app.get("/api/jobs/{job_id}/stream")
async def api_stream_generation_job(job_id: str) -> StreamingResponse:
    job = GENERATION_JOBS.get(job_id)
    if job is None:
        raise HTTPException(status_code=404, detail="未找到生成任务")

    async def _event_gen():
        q: asyncio.Queue[dict[str, Any] | None] = asyncio.Queue()
        job.subscribers.append(q)
        try:
            # 先补发已产生的历史进度事件（防前端订阅稍晚丢失前几条）
            for item in list(job.history):
                yield f"event: {item['event']}\ndata: {json.dumps(item['data'], ensure_ascii=False)}\n\n"
            if job.done:
                return
            while True:
                try:
                    msg = await asyncio.wait_for(q.get(), timeout=15.0)
                except asyncio.TimeoutError:
                    yield ": keepalive\n\n"
                    continue
                if msg is None:
                    break
                yield f"event: {msg['event']}\ndata: {json.dumps(msg['data'], ensure_ascii=False)}\n\n"
        finally:
            if q in job.subscribers:
                job.subscribers.remove(q)

    return StreamingResponse(
        _event_gen(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "Connection": "keep-alive",
            "X-Accel-Buffering": "no",
        },
    )


@app.get("/api/jobs/{job_id}")
def api_get_generation_job(job_id: str) -> dict[str, Any]:
    job = GENERATION_JOBS.get(job_id)
    if job is None:
        raise HTTPException(status_code=404, detail="未找到生成任务")
    return {
        "job_id": job.job_id,
        "done": job.done,
        "timer_mode": job.timer_mode,
        "time_limit_sec": job.time_limit_sec,
        "results": job.results,
    }


@app.post("/api/jobs/{job_id}/cancel")
def api_cancel_generation_job(job_id: str) -> dict[str, Any]:
    job = GENERATION_JOBS.get(job_id)
    if job is None:
        raise HTTPException(status_code=404, detail="未找到生成任务")
    job.cancel_event.set()
    return {"ok": True, "job_id": job_id}


@app.post("/api/matches/run")
async def api_run_match(req: RunMatchRequest) -> dict[str, Any]:
    map_data = req.map_data
    if map_data is None and req.map_id:
        fp = _safe_json_file(MAPS_DIR, req.map_id)
        map_data = json.loads(fp.read_text(encoding="utf-8"))
    if map_data is None:
        raise HTTPException(status_code=400, detail="缺少 map_data 或 map_id")
    if len(req.slots) < 2 or len(req.slots) > 8:
        raise HTTPException(status_code=400, detail="槽位数量必须在 2 到 8 之间")

    policy = req.timeout_policy if req.timeout_policy in ("dnf", "idle", "fallback") else "dnf"
    try:
        replay = await asyncio.to_thread(
            run_match,
            map_data,
            req.slots,
            timeout_policy=policy,
            net_score_mode=req.net_score_mode,
            step_timeout_ms=req.step_timeout_ms,
            replay_sample_stride=req.replay_sample_stride,
            out_dir=REPLAYS_DIR,
        )
    except Exception as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    return replay


@app.get("/api/replays")
def api_list_replays() -> dict[str, Any]:
    summaries: list[dict[str, Any]] = []
    files = sorted(REPLAYS_DIR.glob("*.json"), key=lambda p: p.stat().st_mtime, reverse=True)
    for fp in files[:50]:
        try:
            data = json.loads(fp.read_text(encoding="utf-8"))
            res = data.get("result", {})
            summaries.append({
                "match_id": data.get("match_id", fp.stem),
                "created_at": data.get("created_at", int(fp.stat().st_mtime)),
                "headline": res.get("headline", fp.stem),
                "finish_reason": res.get("finish_reason", ""),
                "duration_sec": res.get("duration_sec", 0.0),
                "player_count": len(data.get("rankings", [])),
            })
        except Exception:
            continue
    return {"replays": summaries}


@app.get("/api/replays/{match_id}")
def api_get_replay(match_id: str) -> dict[str, Any]:
    fp = _safe_json_file(REPLAYS_DIR, match_id)
    return json.loads(fp.read_text(encoding="utf-8"))


@app.websocket("/ws/live")
async def ws_live_match(ws: WebSocket) -> None:
    """
    60Hz 实时人机对战 WebSocket 房间：
    - 客户端首包发送 {"type": "start", "map_data": ..., "slots": ..., "timeout_policy": ..., "net_score_mode": ...}
    - 对战期间持续发送 {"type": "input", "mx": float, "my": float, "lmb": bool, "rmb": bool, "mmb": bool, "kb_move": int}
    - 服务端 60Hz 驱动 PhysicsWorld + AI 沙盒进程，30Hz 推送实时画面帧，结束后自动落盘 replay.json。
    """
    await ws.accept()
    try:
        init_msg = await asyncio.wait_for(ws.receive_json(), timeout=15.0)
    except Exception:
        await ws.close()
        return

    if not isinstance(init_msg, dict) or init_msg.get("type") != "start":
        await ws.send_json({"type": "error", "detail": "首包必须为 start 指令"})
        await ws.close()
        return

    map_data = init_msg.get("map_data")
    slots = init_msg.get("slots") or []
    timeout_policy = str(init_msg.get("timeout_policy", "dnf"))
    net_score_mode = bool(init_msg.get("net_score_mode", False))
    step_timeout_ms = float(init_msg.get("step_timeout_ms", 18.0))

    try:
        match_id, world, ai_scripts, human_slot_id = prepare_live_match(
            map_data,
            slots,
            timeout_policy=timeout_policy,
            net_score_mode=net_score_mode,
        )
    except Exception as exc:
        await ws.send_json({"type": "error", "detail": str(exc)})
        await ws.close()
        return

    meta = {
        t.id: {
            "display_name": t.display_name,
            "color": t.color,
            "status_badge": t.status_badge,
            "source_mode": t.source_mode,
        }
        for t in world.tanks
    }
    await ws.send_json({
        "type": "init",
        "match_id": match_id,
        "human_id": human_slot_id,
        "map": map_data,
        "meta": meta,
    })

    human_input: dict[str, Any] = {"lmb": False, "rmb": False, "mmb": False, "kb_move": 0}
    if human_slot_id and human_slot_id in world.tank_by_id:
        ht = world.tank_by_id[human_slot_id]
        human_input["mx"] = ht.x + 60.0
        human_input["my"] = ht.y
    abort_flag = {"stop": False}

    async def _recv_loop() -> None:
        try:
            while True:
                msg = await ws.receive_json()
                if not isinstance(msg, dict):
                    continue
                mtype = msg.get("type")
                if mtype == "input":
                    human_input["mx"] = msg.get("mx", human_input.get("mx", 0.0))
                    human_input["my"] = msg.get("my", human_input.get("my", 0.0))
                    human_input["lmb"] = bool(msg.get("lmb", False))
                    human_input["rmb"] = bool(msg.get("rmb", False))
                    human_input["mmb"] = bool(msg.get("mmb", False))
                    human_input["kb_move"] = int(msg.get("kb_move", 0) or 0)
                elif mtype == "abort":
                    abort_flag["stop"] = True
                    break
        except WebSocketDisconnect:
            abort_flag["stop"] = True
        except Exception:
            abort_flag["stop"] = True

    recv_task = asyncio.create_task(_recv_loop())
    frames: list[dict[str, Any]] = [world.snapshot_frame()]
    consecutive_timeouts: dict[str, int] = {t.id: 0 for t in world.tanks}
    max_ticks = int(round(world.match_duration * world.tick_rate)) + int(round(world.posthumous_grace_sec * world.tick_rate)) + 5

    try:
        with BotWorkerPool(ai_scripts, step_timeout_ms=step_timeout_ms) as pool:
            def _step_one_tick() -> tuple[list[dict[str, Any]], dict[str, Any]]:
                actions: dict[str, Any] = {}
                states_by_id: dict[str, dict[str, Any]] = {}
                for t in world.tanks:
                    if not t.alive or t.is_dnf or t.is_idle_penalty:
                        continue
                    if t.id == human_slot_id:
                        actions[t.id] = mouse_input_to_action(t, human_input)
                    elif t.id in ai_scripts:
                        states_by_id[t.id] = world.build_state_for(t.id)

                if states_by_id:
                    bot_results = pool.step_all(states_by_id)
                    for tid, (act, flag) in bot_results.items():
                        t = world.tank_by_id[tid]
                        if flag == "ok":
                            consecutive_timeouts[tid] = 0
                            actions[tid] = act
                        elif flag == "timeout":
                            t.timeout_count += 1
                            consecutive_timeouts[tid] += 1
                            actions[tid] = {"move": 0, "turn": 0, "fire": False}
                            if consecutive_timeouts[tid] >= 120:
                                t.alive = False
                                t.survival_time = world.elapsed
                        else:
                            t.error_count += 1
                            actions[tid] = {"move": 0, "turn": 0, "fire": False}
                evs = world.step(actions)
                return evs, world.snapshot_frame()

            next_ts = time.perf_counter()
            while not world.finished and not abort_flag["stop"] and world.tick < max_ticks:
                tick_events, snap = await asyncio.to_thread(_step_one_tick)
                if (world.tick % 2 == 0) or tick_events or world.finished:
                    frames.append(snap)
                    try:
                        await ws.send_json({
                            "type": "frame",
                            "frame": snap,
                            "events": tick_events,
                            "time_remaining": round(max(0.0, world.match_duration - world.elapsed), 1),
                        })
                    except Exception:
                        abort_flag["stop"] = True
                        break
                next_ts += world.dt
                sleep_dur = next_ts - time.perf_counter()
                if sleep_dur > 0.0:
                    await asyncio.sleep(sleep_dur)
                else:
                    # 防止单帧轻微抖动导致时间债务堆积
                    next_ts = time.perf_counter()

        rankings = world.get_rankings()
        winner_name = rankings[0]["display_name"] if rankings and not rankings[0]["dnf"] else "无"
        replay = {
            "match_id": match_id,
            "created_at": int(time.time()),
            "map": map_data,
            "config": {
                "timeout_policy": timeout_policy,
                "net_score_mode": net_score_mode,
                "step_timeout_ms": step_timeout_ms,
                "replay_sample_stride": 2,
                "live_human": True,
            },
            "result": {
                "status": "aborted" if abort_flag["stop"] and not world.finished else "completed",
                "finish_reason": world.finish_reason or "aborted_by_player",
                "headline": f"实时对战胜者：{winner_name}" if world.finished else "玩家提前结束了实时对战",
                "duration_sec": round(world.elapsed, 2),
                "total_ticks": world.tick,
                "sim_wall_ms": round(world.elapsed * 1000.0, 1),
            },
            "rankings": rankings,
            "events": world.events,
            "frames": frames,
        }
        save_replay(replay, REPLAYS_DIR)
        try:
            await ws.send_json({"type": "finished", "replay": replay})
        except Exception:
            pass
    except WebSocketDisconnect:
        pass
    finally:
        recv_task.cancel()
        try:
            await ws.close()
        except Exception:
            pass


if __name__ == "__main__":
    import uvicorn

    port = 8765
    for idx, arg in enumerate(sys.argv):
        if arg == "--port" and idx + 1 < len(sys.argv):
            try:
                port = int(sys.argv[idx + 1])
            except ValueError:
                pass
    url = f"http://127.0.0.1:{port}"
    print(f"=== AI 坦克动荡脚本擂台已启动：{url} ===")
    print("（关闭本窗口即可停止服务）")
    if "--no-browser" not in sys.argv:
        threading.Timer(1.0, lambda: webbrowser.open(url)).start()
    uvicorn.run(app, host="127.0.0.1", port=port, reload=False, log_level="warning")
