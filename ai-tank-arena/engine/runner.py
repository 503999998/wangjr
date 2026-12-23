"""无界面 150s 模拟主循环与 replay.json 战报导出。"""

from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Any

from engine.physics import PhysicsWorld, TankState
from sandbox.worker import BotWorkerPool

DEFAULT_COLORS: list[str] = [
    "#38bdf8",  # 蓝
    "#f87171",  # 红
    "#4ade80",  # 绿
    "#facc15",  # 黄
    "#c084fc",  # 紫
    "#fb923c",  # 橙
    "#2dd4bf",  # 青
    "#f472b6",  # 粉
]

# 内置极简保底脚本（当房间策略设为 fallback 时顶替超时槽位）
FALLBACK_BOT_CODE: str = """import math

def decide(state):
    me = state["self"]
    enemies = [e for e in state["enemies"] if e["alive"]]
    if not enemies:
        return {"move": 0, "turn": 0, "fire": False}
    target = min(enemies, key=lambda e: math.hypot(e["x"] - me["x"], e["y"] - me["y"]))
    desired = math.atan2(target["y"] - me["y"], target["x"] - me["x"])
    diff = (desired - me["angle"] + math.pi) % (2.0 * math.pi) - math.pi
    turn = 1 if diff > 0.12 else (-1 if diff < -0.12 else 0)
    fire = abs(diff) < 0.25 and me["cooldown"] <= 0.0 and me["active_bullets"] < 2
    return {"move": 1 if abs(diff) < 0.7 else 0, "turn": turn, "fire": fire}
"""


def run_match(
    map_data: dict[str, Any],
    slots: list[dict[str, Any]],
    *,
    timeout_policy: str = "dnf",  # "dnf" | "idle" | "fallback"
    net_score_mode: bool = False,
    step_timeout_ms: float = 18.0,
    max_consecutive_timeouts: int = 120,
    replay_sample_stride: int = 2,  # 60Hz 模拟下默认每 2 tick 录 1 帧 (30fps)，兼顾丝滑与体积
    out_dir: str | Path | None = None,
) -> dict[str, Any]:
    """
    执行一场完整的无界面模拟对战并返回 replay 字典（可选写入 replay.json）。

    slots 每项示例：
    {
        "slot_id": "tank_1",
        "display_name": "ChaserBot",
        "source_mode": "manual",
        "status": "ready",            # ready / TLE / ERR / SYN
        "status_badge": "[手动导入]",
        "script_code": "def decide(state): ...",
        "color": "#38bdf8",
    }
    """
    spawns = map_data["spawns"]
    if len(slots) > len(spawns):
        raise ValueError(f"参赛槽位数({len(slots)})超过地图出生点数({len(spawns)})")

    match_id = f"match_{int(time.time())}_{map_data.get('seed', 0) % 100000}"

    # 1. 根据超时/失败进场策略解析各槽位状态
    tanks: list[TankState] = []
    runnable_scripts: dict[str, str] = {}
    ready_count = 0
    failed_slots: list[dict[str, Any]] = []

    for idx, slot in enumerate(slots):
        sid = str(slot.get("slot_id", f"tank_{idx + 1}"))
        name = str(slot.get("display_name", sid))
        mode = str(slot.get("source_mode", "manual"))
        status = str(slot.get("status", "ready"))
        badge = str(slot.get("status_badge", "[手动导入]" if mode == "manual" else "[API]"))
        color = str(slot.get("color", DEFAULT_COLORS[idx % len(DEFAULT_COLORS)]))
        sp = spawns[idx]

        is_ok = (status == "ready" and bool(str(slot.get("script_code", "")).strip()))
        if is_ok:
            ready_count += 1
            tanks.append(
                TankState(
                    id=sid,
                    display_name=name,
                    x=float(sp["x"]),
                    y=float(sp["y"]),
                    angle=float(sp["angle"]),
                    color=color,
                    source_mode=mode,
                    status_badge=badge,
                )
            )
            runnable_scripts[sid] = str(slot["script_code"])
        else:
            fail_tag = status if status in ("TLE", "ERR", "SYN") else "TLE"
            failed_slots.append({"slot_id": sid, "status": fail_tag})
            if timeout_policy == "dnf":
                tanks.append(
                    TankState(
                        id=sid,
                        display_name=name,
                        x=float(sp["x"]),
                        y=float(sp["y"]),
                        angle=float(sp["angle"]),
                        color="#64748b",
                        source_mode=mode,
                        status_badge=f"[超时未交卷 ({fail_tag})]" if fail_tag == "TLE" else f"[{fail_tag}]",
                        alive=False,
                        is_dnf=True,
                    )
                )
            elif timeout_policy == "idle":
                tanks.append(
                    TankState(
                        id=sid,
                        display_name=name,
                        x=float(sp["x"]),
                        y=float(sp["y"]),
                        angle=float(sp["angle"]),
                        color="#94a3b8",
                        source_mode=mode,
                        status_badge=f"[原地罚站 · {fail_tag}]",
                        alive=True,
                        is_idle_penalty=True,
                    )
                )
            else:
                # fallback 保底脚本
                tanks.append(
                    TankState(
                        id=sid,
                        display_name=name,
                        x=float(sp["x"]),
                        y=float(sp["y"]),
                        angle=float(sp["angle"]),
                        color=color,
                        source_mode=mode,
                        status_badge=f"[保底脚本 · {fail_tag}]",
                        alive=True,
                    )
                )
                runnable_scripts[sid] = FALLBACK_BOT_CODE

    active_entrants = [t for t in tanks if not t.is_dnf]

    # 2. 校验 1v1 TLE 直接判胜 & 多人有效车辆少于 2 辆终止
    if len(slots) == 2 and timeout_policy == "dnf" and len(active_entrants) == 1:
        winner = active_entrants[0]
        world = PhysicsWorld(map_data, tanks, net_score_mode=net_score_mode)
        world.finished = True
        world.finish_reason = "win_by_tle"
        rankings = world.get_rankings()
        replay = {
            "match_id": match_id,
            "created_at": int(time.time()),
            "map": map_data,
            "config": {
                "timeout_policy": timeout_policy,
                "net_score_mode": net_score_mode,
                "step_timeout_ms": step_timeout_ms,
                "replay_sample_stride": replay_sample_stride,
            },
            "result": {
                "status": "completed",
                "finish_reason": "win_by_tle",
                "headline": f"{winner.display_name} WIN by TLE",
                "duration_sec": 0.0,
                "total_ticks": 0,
            },
            "rankings": rankings,
            "events": [
                {
                    "tick": 0,
                    "time": 0.0,
                    "type": "win_by_tle",
                    "winner": winner.id,
                    "detail": f"对手超时/失败退赛，{winner.display_name} 直接获胜 (WIN by TLE)",
                }
            ],
            "frames": [world.snapshot_frame()],
        }
        if out_dir is not None:
            save_replay(replay, out_dir)
        return replay

    if len(active_entrants) < 2:
        world = PhysicsWorld(map_data, tanks, net_score_mode=net_score_mode)
        world.finished = True
        world.finish_reason = "aborted_insufficient_players"
        replay = {
            "match_id": match_id,
            "created_at": int(time.time()),
            "map": map_data,
            "config": {
                "timeout_policy": timeout_policy,
                "net_score_mode": net_score_mode,
            },
            "result": {
                "status": "aborted",
                "finish_reason": "aborted_insufficient_players",
                "headline": "有效参赛车辆少于 2 辆，本局终止，请重新开赛",
                "duration_sec": 0.0,
                "total_ticks": 0,
            },
            "rankings": world.get_rankings(),
            "events": [],
            "frames": [world.snapshot_frame()],
        }
        if out_dir is not None:
            save_replay(replay, out_dir)
        return replay

    # 3. 正式进入无界面模拟主循环
    world = PhysicsWorld(map_data, tanks, net_score_mode=net_score_mode)
    frames: list[dict[str, Any]] = [world.snapshot_frame()]
    consecutive_timeouts: dict[str, int] = {t.id: 0 for t in tanks}
    max_ticks = int(round(world.match_duration * world.tick_rate)) + int(round(world.posthumous_grace_sec * world.tick_rate)) + 5

    t_start = time.perf_counter()
    with BotWorkerPool(runnable_scripts, step_timeout_ms=step_timeout_ms) as pool:
        while not world.finished and world.tick < max_ticks:
            states_by_id: dict[str, dict[str, Any]] = {}
            for t in world.tanks:
                if not t.alive or t.is_dnf or t.is_idle_penalty:
                    continue
                if t.id in runnable_scripts:
                    states_by_id[t.id] = world.build_state_for(t.id)

            bot_results = pool.step_all(states_by_id)
            actions: dict[str, Any] = {}
            for tid, (act, status_flag) in bot_results.items():
                t = world.tank_by_id[tid]
                if status_flag == "ok":
                    consecutive_timeouts[tid] = 0
                    actions[tid] = act
                elif status_flag == "timeout":
                    t.timeout_count += 1
                    consecutive_timeouts[tid] += 1
                    actions[tid] = {"move": 0, "turn": 0, "fire": False}
                    if consecutive_timeouts[tid] >= max_consecutive_timeouts:
                        t.alive = False
                        t.survival_time = world.elapsed
                        world.events.append({
                            "tick": world.tick,
                            "time": round(world.elapsed, 3),
                            "type": "dq_timeout",
                            "victim": tid,
                            "killer": None,
                            "x": round(t.x, 2),
                            "y": round(t.y, 2),
                        })
                else:
                    t.error_count += 1
                    actions[tid] = {"move": 0, "turn": 0, "fire": False}

            tick_events = world.step(actions)
            if (world.tick % max(1, replay_sample_stride) == 0) or tick_events or world.finished:
                frames.append(world.snapshot_frame())

    sim_wall_ms = round((time.perf_counter() - t_start) * 1000.0, 1)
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
            "replay_sample_stride": replay_sample_stride,
        },
        "result": {
            "status": "completed",
            "finish_reason": world.finish_reason,
            "headline": f"胜者：{winner_name}",
            "duration_sec": round(world.elapsed, 2),
            "total_ticks": world.tick,
            "sim_wall_ms": sim_wall_ms,
        },
        "rankings": rankings,
        "events": world.events,
        "frames": frames,
    }

    if out_dir is not None:
        save_replay(replay, out_dir)
    return replay


def save_replay(replay: dict[str, Any], out_dir: str | Path) -> Path:
    """将 replay.json 写入本地目录。"""
    out_path = Path(out_dir)
    out_path.mkdir(parents=True, exist_ok=True)
    file_path = out_path / f"{replay['match_id']}.json"
    file_path.write_text(json.dumps(replay, ensure_ascii=False), encoding="utf-8")
    return file_path
