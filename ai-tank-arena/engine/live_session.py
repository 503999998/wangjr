"""实时人机对战会话辅助模块（将鼠标坐标与按键转为坦克指令，并与 AI 沙盒同场 60Hz 运行）。"""

from __future__ import annotations

import math
import time
from typing import Any

from engine.physics import PhysicsWorld, TankState, _normalize_angle
from engine.runner import DEFAULT_COLORS, FALLBACK_BOT_CODE


def mouse_input_to_action(tank: TankState, inp: dict[str, Any]) -> dict[str, Any]:
    """
    纯单手鼠标自动跟随操控映射：
    - 移动鼠标：车体自动转向并自动朝鼠标位置前进（鼠标靠近坦克 <= 24px 时自动停稳）
    - 左键 (lmb)：开火
    - 右键 (rmb)：原地刹车停住（只转向瞄准，方便卡掩体架枪）
    - 中键 (mmb) / 可选键盘 W/S (kb_move)：后退或手动微调
    """
    if not tank.alive or tank.is_dnf:
        return {"move": 0, "turn": 0, "fire": False}

    mx = float(inp.get("mx", tank.x))
    my = float(inp.get("my", tank.y))
    lmb = bool(inp.get("lmb", False))
    rmb = bool(inp.get("rmb", False))
    mmb = bool(inp.get("mmb", False))
    try:
        kb_move = int(inp.get("kb_move", 0))
    except (TypeError, ValueError):
        kb_move = 0

    dx = mx - tank.x
    dy = my - tank.y
    dist = math.hypot(dx, dy)

    turn = 0
    diff = 0.0
    if dist > 3.5:
        desired = math.atan2(dy, dx)
        diff = _normalize_angle(desired - tank.angle)
        if diff > 0.045:
            turn = 1
        elif diff < -0.045:
            turn = -1

    if kb_move != 0:
        move = 1 if kb_move > 0 else -1
    elif mmb:
        move = -1
    elif rmb:
        # 右键按住原地刹车架枪
        move = 0
    else:
        # 无需点击：鼠标在哪坦克自动往哪走，靠近鼠标自动停稳
        move = 1 if (abs(diff) < 1.50 and dist > 18.0) else 0

    return {"move": move, "turn": turn, "fire": lmb}


def prepare_live_match(
    map_data: dict[str, Any],
    slots: list[dict[str, Any]],
    *,
    timeout_policy: str = "dnf",
    net_score_mode: bool = False,
) -> tuple[str, PhysicsWorld, dict[str, str], str | None]:
    """
    构建实时人机对战世界。
    返回 (match_id, world, ai_scripts, human_slot_id)。
    """
    spawns = map_data["spawns"]
    if len(slots) > len(spawns):
        raise ValueError(f"参赛槽位数({len(slots)})超过地图出生点数({len(spawns)})")

    match_id = f"live_{int(time.time())}_{map_data.get('seed', 0) % 100000}"
    tanks: list[TankState] = []
    ai_scripts: dict[str, str] = {}
    human_slot_id: str | None = None

    for idx, slot in enumerate(slots):
        sid = str(slot.get("slot_id", f"tank_{idx + 1}"))
        name = str(slot.get("display_name", sid))
        mode = str(slot.get("source_mode", "manual"))
        status = str(slot.get("status", "ready"))
        color = str(slot.get("color", DEFAULT_COLORS[idx % len(DEFAULT_COLORS)]))
        sp = spawns[idx]

        if mode == "human":
            human_slot_id = sid
            tanks.append(
                TankState(
                    id=sid,
                    display_name=name,
                    x=float(sp["x"]),
                    y=float(sp["y"]),
                    angle=float(sp["angle"]),
                    color=color,
                    source_mode="human",
                    status_badge="[玩家鼠标]",
                )
            )
            continue

        is_ok = (status == "ready" and bool(str(slot.get("script_code", "")).strip()))
        badge = str(slot.get("status_badge", "[手动导入]" if mode == "manual" else "[API]"))
        if is_ok:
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
            ai_scripts[sid] = str(slot["script_code"])
        else:
            fail_tag = status if status in ("TLE", "ERR", "SYN") else "TLE"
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
                ai_scripts[sid] = FALLBACK_BOT_CODE

    active_entrants = [t for t in tanks if not t.is_dnf]
    if len(active_entrants) < 2:
        raise ValueError("有效参赛车辆少于 2 辆，请至少准备 1 个玩家槽位 + 1 个就绪 AI 槽位")

    world = PhysicsWorld(map_data, tanks, net_score_mode=net_score_mode)
    return (match_id, world, ai_scripts, human_slot_id)
